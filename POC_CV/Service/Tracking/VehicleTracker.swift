import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import os
import Vision

/// The lightweight, per-frame tracker that runs at the full 30 FPS render rate.
///
/// It uses Apple's built-in object tracker (`VNTrackObjectRequest` driven by a
/// `VNSequenceRequestHandler`), which follows image-point features via optical
/// flow and automatically translates *and scales* each bounding box — so a
/// vehicle box grows smoothly as the vehicle approaches, even on frames the YOLO
/// detector never sees (`t + n`).
///
/// The slower detector thread calls `reconcile(...)` to correct drift and to
/// issue new `Vehicle_ID`s. Every method must be invoked on a single serial
/// queue (owned by `TrackingEngine`); the class holds no internal locks.
///
/// Tracker lifecycle: Vision caps the number of live trackers per tracker type,
/// and a tracker is only released when its request is performed one last time
/// with `isLastFrame = true`. Every request this class stops using therefore
/// goes through `retire(_:)`, and retired requests are flushed at the start of
/// the next `track(...)` call — before any new tracker is started.
final class VehicleTracker {
    private enum Constants {
        /// Below this Vision tracking confidence a track is considered lost.
        static let minTrackingConfidence: Float = 0.30
        /// IoU above which a detection is treated as the *same* vehicle.
        static let associationIoU: CGFloat = 0.30
        /// Stricter IoU when the detection's class differs from the track's, so
        /// e.g. a motorbike passing through a car's box cannot inherit its ID
        /// (and plate) while a car/truck class flip on one vehicle still matches.
        static let crossClassAssociationIoU: CGFloat = 0.60
        /// Re-seed the optical-flow tracker only when its box overlaps the
        /// matching detection less than this. Detections are computed on an
        /// older frame than the tracker's current box, so re-seeding on every
        /// detection would snap boxes backwards (visible lag).
        static let reseedIoU: CGFloat = 0.50
        /// An unconfirmed track overlapping a confirmed same-class track by more
        /// than this IoU is the same vehicle tracked twice.
        static let duplicateIoU: CGFloat = 0.45
        /// Detector passes a track may survive without a matching detection.
        static let maxMissedDetections = 4
        /// Detector passes a track *leaving the frame* (see `isLeavingFrame`)
        /// may survive without a matching detection — such vehicles expire
        /// quickly instead of leaving a ghost box pinned to the edge.
        static let maxMissedDetectionsAtEdge = 1
        /// Hard cap on frames tracked by optical flow alone before expiry (~3s).
        static let maxFramesSinceCorrection = 90
        /// Upper bound on simultaneously tracked vehicles, kept well below
        /// Vision's per-type tracker limit.
        static let maxActiveTracks = 10
        /// A box within this fraction of the frame size from an edge touches it.
        static let edgeMarginFraction: CGFloat = 0.01
    }

    private static let log = Logger(subsystem: "com.poccv.tracking", category: "VehicleTracker")

    private var vehicles: [UUID: TrackedVehicle] = [:]
    private let sequenceHandler = VNSequenceRequestHandler()
    /// Requests whose Vision tracker must be released on the next frame.
    private var retiringRequests: [VNTrackObjectRequest] = []
    /// Logs a tracking failure once per failing streak instead of every frame.
    private var isTrackingFailing = false

    // MARK: - Per-frame tracking (30 FPS)

    /// Advances every active track by one frame of optical flow and returns the
    /// updated set. Tracks that Vision loses (or that have drifted too long
    /// without a detection correction) are dropped. `pixelBuffer` is the raw,
    /// *unrotated* frame straight from the video output — Vision applies
    /// `orientation` internally, so no `CGImage`/`CIImage` conversion is needed.
    @discardableResult
    func track(in pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, timestamp: CMTime) -> [TrackedVehicle] {
        // Free trackers first so the active set never competes with them for
        // Vision's tracker budget.
        releaseRetiredTrackers(on: pixelBuffer, orientation: orientation)

        guard vehicles.isEmpty == false else { return [] }

        let imageSize = VisionGeometry.orientedImageSize(of: pixelBuffer, orientation: orientation)
        let requests: [VNRequest] = vehicles.values.map { $0.trackingRequest }

        do {
            try sequenceHandler.perform(requests, on: pixelBuffer, orientation: orientation)
            if isTrackingFailing {
                isTrackingFailing = false
                Self.log.info("Vision tracking recovered")
            }
        } catch {
            if isTrackingFailing == false {
                isTrackingFailing = true
                Self.log.error("Vision tracking pass failed: \(error.localizedDescription, privacy: .public)")
            }
            // A failed sequence pass shouldn't nuke state; keep the last boxes.
            return Array(vehicles.values)
        }

        var expired: [(UUID, String)] = []
        for vehicle in vehicles.values {
            guard let observation = vehicle.trackingRequest.results?.first as? VNDetectedObjectObservation else {
                expired.append((vehicle.id, "no tracking result"))
                continue
            }

            vehicle.framesSinceCorrection += 1

            if observation.confidence < Constants.minTrackingConfidence {
                expired.append((vehicle.id, "tracking confidence \(observation.confidence)"))
                continue
            }
            if vehicle.framesSinceCorrection > Constants.maxFramesSinceCorrection {
                expired.append((vehicle.id, "no detector correction for \(vehicle.framesSinceCorrection) frames"))
                continue
            }

            vehicle.boundingBox = VisionGeometry.imageRect(
                fromNormalizedRect: observation.boundingBox,
                imageSize: imageSize
            )
            vehicle.confidence = observation.confidence
            vehicle.lastUpdated = timestamp
            // Feed this frame's result back in as next frame's seed.
            vehicle.trackingRequest.inputObservation = observation
        }

        expired.forEach { remove(id: $0.0, reason: $0.1) }
        return Array(vehicles.values)
    }

    // MARK: - Detector correction (10–20 FPS)

    struct ReconcileResult {
        /// Vehicles that received a brand-new `Vehicle_ID` this pass.
        let newVehicleIDs: [UUID]
        /// Every track confirmed by a detection this pass, with that detection's
        /// box. The box is exactly aligned with the detector's frame, unlike the
        /// track's own box, which can lag a fast-moving vehicle.
        let confirmedDetectionRects: [UUID: CGRect]
    }

    /// Associates fresh YOLO detections with existing tracks (greedy IoU),
    /// correcting drift on matches and spawning new tracks for unmatched
    /// detections. `detectionImageSize` is the pixel size of the frame the
    /// detections were computed on.
    @discardableResult
    func reconcile(
        detections: [VehicleDetection],
        detectionImageSize: CGSize,
        timestamp: CMTime
    ) -> ReconcileResult {
        var unmatchedVehicleIDs = Set(vehicles.keys)
        var confirmedRects: [UUID: CGRect] = [:]
        var unmatchedDetections: [VehicleDetection] = []

        // Greedy match: strongest detections first.
        for detection in detections.sorted(by: { $0.confidence > $1.confidence }) {
            if let match = bestMatch(for: detection, among: unmatchedVehicleIDs) {
                correct(vehicle: match, with: detection, imageSize: detectionImageSize, timestamp: timestamp)
                unmatchedVehicleIDs.remove(match.id)
                confirmedRects[match.id] = detection.rect
            } else {
                unmatchedDetections.append(detection)
            }
        }

        // Age out tracks that no detection backed this pass (before spawning new
        // ones, so stale tracks don't hold the tracker budget).
        for id in unmatchedVehicleIDs {
            guard let vehicle = vehicles[id] else { continue }
            vehicle.missedDetections += 1
            let atEdge = isLeavingFrame(vehicle.boundingBox, imageSize: detectionImageSize)
            let limit = atEdge ? Constants.maxMissedDetectionsAtEdge : Constants.maxMissedDetections
            if vehicle.missedDetections > limit {
                remove(id: id, reason: "missed \(vehicle.missedDetections) detections\(atEdge ? " at frame edge" : "")")
            }
        }

        // Spawn tracks for new vehicles, largest first — those are the ones
        // close enough for OCR — within the tracker budget.
        var newVehicleIDs: [UUID] = []
        for detection in unmatchedDetections.sorted(by: { area($0.rect) > area($1.rect) }) {
            guard vehicles.count < Constants.maxActiveTracks else { break }
            let vehicle = makeVehicle(from: detection, imageSize: detectionImageSize, timestamp: timestamp)
            vehicles[vehicle.id] = vehicle
            newVehicleIDs.append(vehicle.id)
            confirmedRects[vehicle.id] = detection.rect
            Self.log.debug("t=\(timestamp.seconds, format: .fixed(precision: 2)) track \(vehicle.id.logID, privacy: .public) created class=\(detection.classIndex) rect=\(Self.describe(detection.rect), privacy: .public)")
        }

        // A surviving duplicate inherits the confirming box of the track it absorbed.
        for (survivorID, absorbedID) in mergeDuplicates(confirmedIDs: Set(confirmedRects.keys)) {
            confirmedRects[survivorID] = confirmedRects.removeValue(forKey: absorbedID)
        }
        confirmedRects = confirmedRects.filter { vehicles[$0.key] != nil }

        return ReconcileResult(newVehicleIDs: newVehicleIDs, confirmedDetectionRects: confirmedRects)
    }

    // MARK: - Accessors (tracking queue only)

    func snapshot() -> [TrackedVehicle] { Array(vehicles.values) }

    func activeIDs() -> Set<UUID> { Set(vehicles.keys) }

    func vehicle(for id: UUID) -> TrackedVehicle? { vehicles[id] }

    func setPlateState(_ state: PlateState, for id: UUID) {
        vehicles[id]?.plateState = state
    }

    /// Drops every track. Their Vision trackers are released on the next
    /// `track(...)` call.
    func reset() {
        vehicles.values.forEach { retire($0.trackingRequest) }
        vehicles.removeAll()
    }

    // MARK: - Private

    private func bestMatch(for detection: VehicleDetection, among ids: Set<UUID>) -> TrackedVehicle? {
        var best: TrackedVehicle?
        var bestIoU: CGFloat = 0
        for id in ids {
            guard let vehicle = vehicles[id] else { continue }
            let threshold = vehicle.classIndex == detection.classIndex
                ? Constants.associationIoU
                : Constants.crossClassAssociationIoU
            let iou = VisionGeometry.iou(detection.rect, vehicle.boundingBox)
            if iou >= threshold, iou > bestIoU {
                bestIoU = iou
                best = vehicle
            }
        }
        return best
    }

    private func correct(
        vehicle: TrackedVehicle,
        with detection: VehicleDetection,
        imageSize: CGSize,
        timestamp: CMTime
    ) {
        vehicle.confidence = detection.confidence
        vehicle.classIndex = detection.classIndex
        vehicle.lastUpdated = timestamp
        vehicle.missedDetections = 0
        vehicle.framesSinceCorrection = 0

        // The tracker still agrees with the detector: keep it, its box is newer.
        let iou = VisionGeometry.iou(vehicle.boundingBox, detection.rect)
        guard iou < Constants.reseedIoU else { return }

        // Drifted: re-seed from the authoritative detection box. That starts a
        // new Vision tracker, so the old one must be released.
        Self.log.debug("t=\(timestamp.seconds, format: .fixed(precision: 2)) track \(vehicle.id.logID, privacy: .public) reseeded iou=\(Double(iou), format: .fixed(precision: 2)) \(Self.describe(vehicle.boundingBox), privacy: .public) -> \(Self.describe(detection.rect), privacy: .public)")
        retire(vehicle.trackingRequest)
        vehicle.boundingBox = detection.rect
        vehicle.trackingRequest = makeRequest(for: detection.rect, imageSize: imageSize)
    }

    /// Folds an unconfirmed track into a confirmed track it overlaps heavily —
    /// the same vehicle tracked twice. The identity already carrying plate
    /// information survives and adopts the confirmed geometry and tracker.
    /// - Returns: `(survivor, absorbed)` pairs where the survivor took over the
    ///   absorbed confirmed track's geometry and tracker.
    private func mergeDuplicates(confirmedIDs: Set<UUID>) -> [(UUID, UUID)] {
        var adoptions: [(UUID, UUID)] = []
        for staleID in Array(vehicles.keys) where confirmedIDs.contains(staleID) == false {
            guard let stale = vehicles[staleID] else { continue }
            let duplicateOf = vehicles.values.first { other in
                guard other.id != staleID, confirmedIDs.contains(other.id) else { return false }
                let threshold = other.classIndex == stale.classIndex
                    ? Constants.duplicateIoU
                    : Constants.crossClassAssociationIoU
                return VisionGeometry.iou(other.boundingBox, stale.boundingBox) > threshold
            }
            guard let fresh = duplicateOf else { continue }

            if stale.hasPlateInfo, fresh.hasPlateInfo == false {
                retire(stale.trackingRequest)
                stale.boundingBox = fresh.boundingBox
                stale.confidence = fresh.confidence
                stale.classIndex = fresh.classIndex
                stale.lastUpdated = fresh.lastUpdated
                stale.missedDetections = 0
                stale.framesSinceCorrection = fresh.framesSinceCorrection
                // The request (and its live tracker) changes owner: not retired.
                stale.trackingRequest = fresh.trackingRequest
                vehicles[fresh.id] = nil
                adoptions.append((staleID, fresh.id))
                Self.log.debug("track \(fresh.id.logID, privacy: .public) merged into \(staleID.logID, privacy: .public)")
            } else {
                remove(id: staleID, reason: "duplicate of \(fresh.id.logID)")
            }
        }
        return adoptions
    }

    private func makeVehicle(
        from detection: VehicleDetection,
        imageSize: CGSize,
        timestamp: CMTime
    ) -> TrackedVehicle {
        TrackedVehicle(
            boundingBox: detection.rect,
            confidence: detection.confidence,
            lastUpdated: timestamp,
            classIndex: detection.classIndex,
            trackingRequest: makeRequest(for: detection.rect, imageSize: imageSize)
        )
    }

    private func makeRequest(for imageRect: CGRect, imageSize: CGSize) -> VNTrackObjectRequest {
        let normalized = VisionGeometry.normalizedRect(fromImageRect: imageRect, imageSize: imageSize)
        let observation = VNDetectedObjectObservation(boundingBox: normalized)
        let request = VNTrackObjectRequest(detectedObjectObservation: observation)
        request.trackingLevel = .accurate
        return request
    }

    private func remove(id: UUID, reason: String) {
        guard let vehicle = vehicles.removeValue(forKey: id) else { return }
        retire(vehicle.trackingRequest)
        Self.log.debug("track \(id.logID, privacy: .public) removed: \(reason, privacy: .public)")
    }

    static func describe(_ rect: CGRect) -> String {
        String(format: "(%.0f,%.0f %.0fx%.0f)", rect.minX, rect.minY, rect.width, rect.height)
    }

    /// Queues `request` so its Vision tracker is released on the next frame.
    private func retire(_ request: VNTrackObjectRequest) {
        // A request that was never performed owns no tracker yet.
        guard request.results != nil else { return }
        request.isLastFrame = true
        retiringRequests.append(request)
    }

    /// Performs every retired request once with `isLastFrame = true`, which is
    /// what makes Vision free the tracker behind it.
    private func releaseRetiredTrackers(on pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) {
        guard retiringRequests.isEmpty == false else { return }
        let requests = retiringRequests
        retiringRequests.removeAll()
        do {
            try sequenceHandler.perform(requests, on: pixelBuffer, orientation: orientation)
        } catch {
            Self.log.error("Releasing \(requests.count) Vision tracker(s) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// `true` when the box touches the left, right or bottom frame edge — where
    /// vehicles exit a road-facing view. The top edge is excluded: distant
    /// vehicles near the horizon sit there while still in view, and their
    /// detections are flaky, so they must not be expired early.
    private func isLeavingFrame(_ rect: CGRect, imageSize: CGSize) -> Bool {
        guard imageSize.width > 0, imageSize.height > 0 else { return false }
        let marginX = imageSize.width * Constants.edgeMarginFraction
        let marginY = imageSize.height * Constants.edgeMarginFraction
        return rect.minX <= marginX
            || rect.maxX >= imageSize.width - marginX
            || rect.maxY >= imageSize.height - marginY
    }

    private func area(_ rect: CGRect) -> CGFloat {
        rect.width * rect.height
    }
}
