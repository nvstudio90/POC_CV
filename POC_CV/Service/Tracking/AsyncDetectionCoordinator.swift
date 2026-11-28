import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import os

/// The asynchronous half of the "tracking-by-detection" design. It owns a single
/// serial queue on which the (expensive) hierarchical CoreML pipeline runs,
/// completely decoupled from the 30 FPS render/tracking loop.
///
/// Back-pressure is handled by *dropping stale work* rather than queuing it:
/// - Only the most recent full-frame is ever kept for vehicle detection, so the
///   detector always works on the freshest frame and its effective rate self-
///   limits to whatever the NPU sustains (~10–20 FPS).
/// - Plate OCR jobs are coalesced per `Vehicle_ID` (latest rect wins) and run
///   in priority order: larger (closer) vehicles first, then first attempts
///   before retries. When the bounded queue overflows the lowest-priority job
///   is dropped and reported through `onPlateJobDropped`.
///
/// Results are delivered on `callbackQueue` (the engine's tracking queue) so all
/// tracker mutations remain serialised.
final class AsyncDetectionCoordinator {
    private enum Constants {
        /// Every queued plate job retains the full video frame it was submitted
        /// with, so in dense traffic an uncapped queue pins one full-resolution
        /// buffer per vehicle — enough to get the app jetsam-killed. The
        /// lowest-priority jobs beyond this cap are dropped and reported via
        /// `onPlateJobDropped`; the engine resubmits them later.
        static let maxQueuedPlateJobs = 3
    }

    struct Frame {
        let pixelBuffer: CVPixelBuffer
        let orientation: CGImagePropertyOrientation
        let timestamp: CMTime
        var imageSize: CGSize { VisionGeometry.orientedImageSize(of: pixelBuffer, orientation: orientation) }
    }

    /// Detections plus the exact frame they were computed on.
    var onVehiclesDetected: (([VehicleDetection], Frame) -> Void)?
    var onPlateResolved: ((PlateResolution?, UUID, CMTime) -> Void)?
    /// A queued plate job was evicted before it ran (not an OCR failure).
    var onPlateJobDropped: ((UUID) -> Void)?
    var onError: ((Error) -> Void)?

    private static let log = Logger(subsystem: "com.poccv.tracking", category: "AsyncDetectionCoordinator")

    private let pipeline: HierarchicalDetectionPipeline
    private let callbackQueue: DispatchQueue
    private let workQueue = DispatchQueue(label: "com.poccv.tracking.detector", qos: .userInitiated)

    private let lock = NSLock()
    private var isBusy = false
    private var pendingFrame: Frame?
    private struct PlateJob {
        let rect: CGRect
        let frame: Frame
        let isRetry: Bool
        let sequence: Int

        /// Higher runs first and is evicted last: the larger, closer vehicle
        /// (most readable, and soonest to leave the frame), then first attempts
        /// before retries, then the older job. Ranking first attempts above
        /// size let a stream of small, distant vehicles starve retries for the
        /// one vehicle actually close enough to read.
        var rank: (CGFloat, Int, Int) { (rect.height, isRetry ? 0 : 1, -sequence) }
    }

    private var pendingPlateJobs: [UUID: PlateJob] = [:]
    private var plateJobSequence = 0
    private var lastWorkWasDetection = false

    init(
        pipeline: HierarchicalDetectionPipeline = HierarchicalDetectionPipeline(),
        callbackQueue: DispatchQueue
    ) {
        self.pipeline = pipeline
        self.callbackQueue = callbackQueue
    }

    // MARK: - Submission (called from the tracking queue)

    /// Offers a frame for vehicle detection. If the detector is busy the frame
    /// simply replaces any previously pending one.
    func submitDetection(frame: Frame) {
        lock.lock()
        pendingFrame = frame
        lock.unlock()
        drain()
    }

    /// Requests plate location + OCR for a specific tracked vehicle. `isRetry`
    /// lowers the job's priority below first attempts.
    func submitPlateResolution(id: UUID, vehicleRect: CGRect, frame: Frame, isRetry: Bool) {
        var droppedIDs: [UUID] = []
        lock.lock()
        plateJobSequence += 1
        pendingPlateJobs[id] = PlateJob(rect: vehicleRect, frame: frame, isRetry: isRetry, sequence: plateJobSequence)
        while pendingPlateJobs.count > Constants.maxQueuedPlateJobs,
              let lowest = pendingPlateJobs.min(by: { $0.value.rank < $1.value.rank })?.key {
            pendingPlateJobs[lowest] = nil
            droppedIDs.append(lowest)
        }
        lock.unlock()

        // Dropped jobs must still be reported, otherwise their vehicles stay
        // `.pending` forever and are never re-submitted.
        if droppedIDs.isEmpty == false {
            Self.log.debug("plate queue full: dropped \(droppedIDs.map(\.logID).joined(separator: ","), privacy: .public)")
            callbackQueue.async { [weak self] in
                guard let self else { return }
                for droppedID in droppedIDs {
                    self.onPlateJobDropped?(droppedID)
                }
            }
        }
        drain()
    }

    /// Drops queued plate jobs whose vehicle no longer exists — OCR on a dead
    /// track is wasted work and its result would be discarded anyway.
    func cancelPlateJobs(notIn active: Set<UUID>) {
        lock.lock()
        pendingPlateJobs = pendingPlateJobs.filter { active.contains($0.key) }
        lock.unlock()
    }

    func reset() {
        lock.lock()
        pendingFrame = nil
        pendingPlateJobs.removeAll()
        lock.unlock()
        // Hop to the detector queue — the pipeline is confined to it.
        workQueue.async { [weak self] in
            self?.pipeline.releaseCachedFrame()
        }
    }

    // MARK: - Work scheduling

    private enum Work {
        case detect(Frame)
        case plate(id: UUID, rect: CGRect, frame: Frame)
    }

    private func drain() {
        lock.lock()
        guard isBusy == false, let work = nextWorkLocked() else {
            lock.unlock()
            return
        }
        isBusy = true
        lock.unlock()

        workQueue.async { [weak self] in
            self?.execute(work)
        }
    }

    /// Detection is preferred (fresh vehicle positions keep the tracker honest)
    /// but must not monopolise the queue: the render loop replaces
    /// `pendingFrame` every ~33 ms, so whenever one detection pass takes longer
    /// than a frame interval there is *always* a fresh frame waiting — a strict
    /// detection-first policy then starves plate OCR forever and no plate is
    /// ever read. Alternate instead: after a detection slot, a waiting plate
    /// job gets the next slot.
    private func nextWorkLocked() -> Work? {
        if lastWorkWasDetection, let plateJob = nextPlateJobLocked() {
            lastWorkWasDetection = false
            return plateJob
        }
        if let frame = pendingFrame {
            pendingFrame = nil
            lastWorkWasDetection = true
            return .detect(frame)
        }
        lastWorkWasDetection = false
        return nextPlateJobLocked()
    }

    private func nextPlateJobLocked() -> Work? {
        guard let id = pendingPlateJobs.max(by: { $0.value.rank < $1.value.rank })?.key,
              let job = pendingPlateJobs.removeValue(forKey: id) else {
            return nil
        }
        return .plate(id: id, rect: job.rect, frame: job.frame)
    }

    private func execute(_ work: Work) {
        // The CoreML/Vision/CoreImage stack autoreleases sizeable intermediates
        // (full-frame CGImages, feature buffers); drain them per work item so
        // they never pile up on this long-lived queue.
        autoreleasepool {
            switch work {
            case .detect(let frame):
                do {
                    let detections = try pipeline.detectVehicles(in: frame.pixelBuffer, orientation: frame.orientation)
                    callbackQueue.async { [weak self] in
                        self?.onVehiclesDetected?(detections, frame)
                    }
                } catch {
                    deliver(error)
                }

            case .plate(let id, let rect, let frame):
                do {
                    let resolution = try pipeline.resolvePlate(forVehicleRect: rect, in: frame.pixelBuffer, orientation: frame.orientation)
                    callbackQueue.async { [weak self] in
                        self?.onPlateResolved?(resolution, id, frame.timestamp)
                    }
                } catch {
                    callbackQueue.async { [weak self] in
                        self?.onPlateResolved?(nil, id, frame.timestamp)
                    }
                    deliver(error)
                }
            }
        }

        lock.lock()
        isBusy = false
        let idle = pendingFrame == nil && pendingPlateJobs.isEmpty
        lock.unlock()

        if idle {
            // No follow-up work queued — release the cached full-frame
            // buffer + CGImage so a paused/idle app drops ~2 frames of memory.
            // (Still on the detector queue, so this is safe.)
            pipeline.releaseCachedFrame()
        }
        drain()
    }

    private func deliver(_ error: Error) {
        callbackQueue.async { [weak self] in
            self?.onError?(error)
        }
    }
}
