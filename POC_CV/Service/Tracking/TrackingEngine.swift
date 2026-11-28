import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import QuartzCore
import os

/// Facade that fuses the fast Vision tracker (30 FPS) with the slow asynchronous
/// CoreML detector, exposing a tiny surface to the presentation layer.
///
/// Threading model — everything that touches the tracker or the per-vehicle
/// bookkeeping runs on a single serial `trackingQueue`:
///
/// ```
/// render tick (30 FPS) ─► processRenderFrame ─► [trackingQueue]
/// │                                              ├─ tracker.track()            (optical flow)
/// │                                              ├─ build + emit overlay        (reads plate store)
/// │                                              └─ submit frame to detector    (dropped if busy)
/// detector queue (async, ~10–20 FPS) ─► results ─► [trackingQueue]
///                                                ├─ tracker.reconcile()         (correct + new IDs)
///                                                └─ submit plate OCR on demand  (detector frame + box)
/// plate job done ─────────────────────────────────► [trackingQueue]
///                                                └─ plate store update
/// ```
final class TrackingEngine {
    /// Emitted every render frame with the boxes+labels to draw. Delivered on
    /// `trackingQueue`; the presentation layer should hop to main.
    var onOverlayItems: (([VehicleOverlayItem]) -> Void)?
    var onError: ((Error) -> Void)?

    private enum Constants {
        /// Don't OCR until the vehicle box is at least this tall (fraction of the
        /// frame height) — small/distant plates are unreadable and waste battery.
        static let minVehicleHeightFraction: CGFloat = 0.10
        static let minVehicleHeightPixels: CGFloat = 64
        /// Re-read a plate once the vehicle has grown this much since last OCR.
        static let reocrGrowthFactor: CGFloat = 1.4
        /// After a failed read, retry once this much video time has passed —
        /// without waiting for growth. A plate occluded or blurred on the first
        /// attempt is often readable a few frames later, and a vehicle crossing
        /// close to the camera may never grow 1.4x before leaving the frame.
        static let ocrRetryInterval: Double = 0.25
        /// Retries allowed without growth (growth grants a fresh budget), so
        /// vehicles with no readable plate (e.g. motorbikes seen from the
        /// front) cannot flood the OCR queue.
        static let maxOCRAttemptsWithoutGrowth = 4
        /// Mean per-character OCR probability required to accept a reading.
        /// Measured on test.MOV: correct reads 0.83–1.00 (median 0.965),
        /// misreads that still match the plate regex 0.66–0.96 (median 0.84).
        static let minPlateConfidence: Float = 0.85
        /// Minimum spacing between vehicle-detection submissions (battery cap).
        static let detectionMinInterval: CFTimeInterval = 1.0 / 30.0
        /// Render frames admitted onto `trackingQueue` but not yet processed.
        /// Each enqueued frame retains a full pixel buffer, so when optical-flow
        /// tracking runs slower than the render cadence the backlog must be
        /// bounded — excess frames are dropped, never queued.
        static let maxQueuedRenderFrames = 2
    }

    private static let log = Logger(subsystem: "com.poccv.tracking", category: "TrackingEngine")

    private let trackingQueue = DispatchQueue(label: "com.poccv.tracking.engine", qos: .userInitiated)
    private let tracker = VehicleTracker()
    private let plateStore = VehiclePlateStore()
    private let coordinator: AsyncDetectionCoordinator

    private var pendingOCR: Set<UUID> = []
    private var lastOCRHeight: [UUID: CGFloat] = [:]
    /// Video time (seconds) of the latest OCR submission per vehicle.
    private var lastOCRAttemptTime: [UUID: Double] = [:]
    /// Completed OCR attempts per vehicle since its last growth-triggered
    /// attempt. Jobs evicted from the queue before running don't count.
    private var ocrAttempts: [UUID: Int] = [:]
    private var lastDetectionSubmit: CFTimeInterval = 0

    /// Guards `queuedRenderFrames` — touched from the render tick (state queue)
    /// and from `trackingQueue`.
    private let queueDepthLock = NSLock()
    private var queuedRenderFrames = 0

    init() {
        coordinator = AsyncDetectionCoordinator(callbackQueue: trackingQueue)
        coordinator.onVehiclesDetected = { [weak self] detections, frame in
            self?.handleDetections(detections, frame: frame)
        }
        coordinator.onPlateResolved = { [weak self] resolution, id, timestamp in
            self?.handlePlateResolution(resolution, for: id, timestamp: timestamp)
        }
        coordinator.onPlateJobDropped = { [weak self] id in
            self?.handlePlateJobDropped(id)
        }
        coordinator.onError = { [weak self] error in
            self?.onError?(error)
        }
    }

    // MARK: - Render loop entry point (30 FPS)

    /// Feed one frame from the render loop. `pixelBuffer` is the raw,
    /// *unrotated* buffer straight from the video output; `orientation` tells
    /// Vision/CoreML how to interpret it upright. No `CGImage` conversion
    /// happens here — that only happens deep inside the async detector path,
    /// and only at its own throttled cadence.
    func processRenderFrame(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, timestamp: CMTime) {
        // Back-pressure: if tracking is already behind, drop the frame *now*
        // instead of enqueuing it — a queued block retains the pixel buffer,
        // and an unbounded backlog of full frames is a memory kill on
        // constrained devices. Optical flow tolerates skipped frames.
        queueDepthLock.lock()
        guard queuedRenderFrames < Constants.maxQueuedRenderFrames else {
            queueDepthLock.unlock()
            return
        }
        queuedRenderFrames += 1
        queueDepthLock.unlock()

        trackingQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.queueDepthLock.lock()
                self.queuedRenderFrames -= 1
                self.queueDepthLock.unlock()
            }

            // 1. Advance optical-flow tracks (handles the missing t+n frames).
            let vehicles = self.tracker.track(in: pixelBuffer, orientation: orientation, timestamp: timestamp)

            // 2. Emit overlay immediately so the UI never stalls on detection.
            self.emitOverlay(for: vehicles)

            let frame = AsyncDetectionCoordinator.Frame(pixelBuffer: pixelBuffer, orientation: orientation, timestamp: timestamp)

            // 3. Keep the detector fed with the freshest frame (self-throttling).
            let now = CACurrentMediaTime()
            if now - self.lastDetectionSubmit >= Constants.detectionMinInterval {
                self.lastDetectionSubmit = now
                self.coordinator.submitDetection(frame: frame)
            }

        }
    }

    func reset() {
        trackingQueue.async { [weak self] in
            guard let self else { return }
            self.tracker.reset()
            self.plateStore.removeAll()
            self.coordinator.reset()
            self.pendingOCR.removeAll()
            self.lastOCRHeight.removeAll()
            self.lastOCRAttemptTime.removeAll()
            self.ocrAttempts.removeAll()
            self.lastDetectionSubmit = 0
            self.emitOverlay(for: [])
        }
    }

    // MARK: - Detector callbacks (trackingQueue)

    private func handleDetections(_ detections: [VehicleDetection], frame: AsyncDetectionCoordinator.Frame) {
        let result = tracker.reconcile(detections: detections, detectionImageSize: frame.imageSize, timestamp: frame.timestamp)
        // Drop bookkeeping for vehicles that no longer exist.
        let active = tracker.activeIDs()
        plateStore.retain(ids: active)
        pendingOCR.formIntersection(active)
        lastOCRHeight = lastOCRHeight.filter { active.contains($0.key) }
        lastOCRAttemptTime = lastOCRAttemptTime.filter { active.contains($0.key) }
        ocrAttempts = ocrAttempts.filter { active.contains($0.key) }
        coordinator.cancelPlateJobs(notIn: active)

        // Lazily OCR plates that are now large enough — on the detector's own
        // frame and box. The track's box can lag a fast-moving vehicle by a
        // few frames; cropping the current render frame with it clipped the
        // plate (a vehicle crossing near the camera moves ~1,400 px/s).
        scheduleOCRIfNeeded(confirmed: result.confirmedDetectionRects, frame: frame)
    }

    /// The job never ran: free the slot without counting an attempt, so the
    /// vehicle is resubmitted after the normal cooldown.
    private func handlePlateJobDropped(_ id: UUID) {
        pendingOCR.remove(id)
        if tracker.vehicle(for: id)?.plateState == .pending {
            tracker.setPlateState(.failed, for: id)
        }
    }

    private func handlePlateResolution(_ resolution: PlateResolution?, for id: UUID, timestamp: CMTime) {
        pendingOCR.remove(id)
        ocrAttempts[id, default: 0] += 1

        // Only readings that look like a plate *and* are confident enough are
        // kept; anything else counts as a failed attempt and is retried.
        var accepted: PlateResolution?
        if let resolution {
            let plate = PlateValidator.cleanAndValidatePlate(rawText: resolution.text)
            let verdict: String
            if plate == nil {
                verdict = "rejected (not a plate)"
            } else if resolution.confidence < Constants.minPlateConfidence {
                verdict = "rejected (low confidence)"
            } else {
                verdict = "accepted"
                accepted = resolution
            }
            Self.log.debug("t=\(timestamp.seconds, format: .fixed(precision: 2)) OCR result \(id.logID, privacy: .public): '\(resolution.text, privacy: .public)' conf=\(Double(resolution.confidence), format: .fixed(precision: 3)) -> \(verdict, privacy: .public) plateH=\(Double(resolution.sourceHeight), format: .fixed(precision: 0))")
        } else {
            Self.log.debug("t=\(timestamp.seconds, format: .fixed(precision: 2)) OCR result \(id.logID, privacy: .public): no reading (no plate found or plate at frame edge)")
        }

        guard let accepted else {
            if tracker.vehicle(for: id)?.plateState == .pending {
                tracker.setPlateState(.failed, for: id)
            }
            return
        }

        // Note: `lastOCRHeight` is recorded at submit time (vehicle-box height).
        // `resolution.sourceHeight` is the *plate* height — comparing that with
        // vehicle heights made `grewEnough` always true and re-OCR'd endlessly.
        plateStore.store(accepted, for: id, at: timestamp)
        // Always surface the *best* stored reading (may be an earlier, sharper one).
        if let best = plateStore.record(for: id) {
            tracker.setPlateState(.resolved(text: best.text), for: id)
        }
    }

    // MARK: - OCR scheduling (trackingQueue)

    /// `confirmed` maps each track confirmed by this detection pass to the
    /// detection box that confirmed it, in `frame`'s image space.
    private func scheduleOCRIfNeeded(confirmed: [UUID: CGRect], frame: AsyncDetectionCoordinator.Frame) {
        let minHeight = max(Constants.minVehicleHeightPixels, frame.imageSize.height * Constants.minVehicleHeightFraction)
        let now = frame.timestamp.seconds

        // Largest first, matching the plate queue's priority.
        for (id, rect) in confirmed.sorted(by: { $0.value.height > $1.value.height }) {
            guard let vehicle = tracker.vehicle(for: id) else { continue }
            guard rect.height >= minHeight else { continue }
            guard pendingOCR.contains(vehicle.id) == false else { continue }

            let grewEnough: Bool
            if let previous = lastOCRHeight[vehicle.id] {
                grewEnough = rect.height > previous * Constants.reocrGrowthFactor
            } else {
                grewEnough = true
            }

            let needsRead: Bool
            switch vehicle.plateState {
            case .resolved:
                // Upgrade a good reading only once the vehicle is meaningfully closer.
                needsRead = grewEnough
            case .failed:
                // Retry after a short cooldown, with a bounded budget — retrying
                // every frame would flood the OCR queue, delay detection passes
                // and destabilise the tracker.
                let cooledDown = now - (lastOCRAttemptTime[vehicle.id] ?? -.infinity) >= Constants.ocrRetryInterval
                let budgetLeft = ocrAttempts[vehicle.id, default: 0] < Constants.maxOCRAttemptsWithoutGrowth
                needsRead = grewEnough || (cooledDown && budgetLeft)
            case .unknown:
                needsRead = true
            case .pending:
                needsRead = false
            }
            guard needsRead else { continue }

            Self.log.debug("t=\(frame.timestamp.seconds, format: .fixed(precision: 2)) OCR submit \(vehicle.id.logID, privacy: .public) state=\(String(describing: vehicle.plateState), privacy: .public) box=\(VehicleTracker.describe(rect), privacy: .public)")
            // Upgrades of a resolved plate and re-reads after a completed failed
            // attempt yield to vehicles that have no reading attempt yet (a
            // first attempt evicted from the queue is not a retry).
            let isRetry = vehicle.plateState.isResolved || ocrAttempts[vehicle.id, default: 0] > 0

            pendingOCR.insert(vehicle.id)
            // Record the vehicle height this attempt was made at, so a growth
            // retry requires real growth; growth also refreshes the retry budget.
            lastOCRHeight[vehicle.id] = rect.height
            if grewEnough { ocrAttempts[vehicle.id] = 0 }
            lastOCRAttemptTime[vehicle.id] = now
            if case .unknown = vehicle.plateState {
                tracker.setPlateState(.pending, for: vehicle.id)
            }
            coordinator.submitPlateResolution(id: vehicle.id, vehicleRect: rect, frame: frame, isRetry: isRetry)
        }
    }

    // MARK: - Overlay

    private func emitOverlay(for vehicles: [TrackedVehicle]) {
        // Only surface vehicles whose license plate has actually been read.
        let items = vehicles.compactMap { vehicle -> VehicleOverlayItem? in
            guard let plateText = plateStore.text(for: vehicle.id), plateText.isEmpty == false else {
                return nil
            }
            guard let pt = PlateValidator.cleanAndValidatePlate(rawText: plateText) else {
                return nil
            }
            return VehicleOverlayItem(
                id: vehicle.id,
                rect: vehicle.boundingBox,
                plateText: pt,
                confidence: vehicle.confidence,
                isPredicted: vehicle.framesSinceCorrection > 0
            )
        }
        onOverlayItems?(items)
    }
}
