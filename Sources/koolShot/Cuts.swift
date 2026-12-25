import AVFoundation

/// Parts cut out of the middle of a recording. Times are the recording's own; the saved video simply leaves these parts out.
enum Cuts {
    /// The shortest part that can be cut, or left between cuts.
    static let least = 0.2
    /// In order, inside what's kept, with any that touch or overlap joined.
    static func tidy(_ cuts: [ClosedRange<Double>], in kept: ClosedRange<Double>) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for c in cuts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let a = max(c.lowerBound, kept.lowerBound), b = min(c.upperBound, kept.upperBound)
            guard b - a > 0.001 else { continue }
            if let l = out.last, a <= l.upperBound + 0.001 { out[out.count - 1] = l.lowerBound...max(l.upperBound, b) } else { out.append(a...b) }
        }
        return out
    }
    /// The stretches that are left, in order.
    static func segments(_ kept: ClosedRange<Double>, _ cuts: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = [], at = kept.lowerBound
        for c in tidy(cuts, in: kept) {
            if c.lowerBound - at > 0.001 { out.append(at...c.lowerBound) }
            at = c.upperBound
        }
        if kept.upperBound - at > 0.001 { out.append(at...kept.upperBound) }
        return out
    }
    static func length(_ kept: ClosedRange<Double>, _ cuts: [ClosedRange<Double>]) -> Double { segments(kept, cuts).reduce(0) { $0 + $1.upperBound - $1.lowerBound } }
    /// Where a moment of the recording lands in the saved video. A moment inside a cut lands where the cut was made.
    static func saved(_ t: Double, _ kept: ClosedRange<Double>, _ cuts: [ClosedRange<Double>]) -> Double {
        var out = 0.0
        for s in segments(kept, cuts) {
            if t <= s.lowerBound { break }
            out += min(t, s.upperBound) - s.lowerBound
        }
        return out
    }
    /// The moment of the recording shown at a moment of the saved video.
    static func source(_ t: Double, _ kept: ClosedRange<Double>, _ cuts: [ClosedRange<Double>]) -> Double {
        var left = t
        let all = segments(kept, cuts)
        for s in all {
            let d = s.upperBound - s.lowerBound
            if left < d { return s.lowerBound + max(0, left) }
            left -= d
        }
        return all.last?.upperBound ?? kept.upperBound
    }
    /// A new cut around a moment: a sixth of what's left, between half a second and three, clear of the ends and of other cuts.
    static func new(at t: Double, in kept: ClosedRange<Double>, with cuts: [ClosedRange<Double>]) -> ClosedRange<Double>? {
        let room = segments(kept, cuts).first { $0.contains(t) } ?? segments(kept, cuts).max { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }
        guard let room, room.upperBound - room.lowerBound >= least * 3 else { return nil }
        let a = room.lowerBound + least, b = room.upperBound - least
        let w = min(b - a, min(3, max(0.5, length(kept, cuts) / 6)))
        let start = min(max(t - w / 2, a), b - w)
        return start...(start + w)
    }

    /// The recording with the cut parts left out, for saving. Sounds stay separate tracks in the same order.
    static func joined(_ asset: AVAsset, _ kept: ClosedRange<Double>, _ cuts: [ClosedRange<Double>]) async throws -> AVMutableComposition {
        let out = AVMutableComposition()
        let tracks = try await asset.loadTracks(withMediaType: .video) + asset.loadTracks(withMediaType: .audio)
        for t in tracks {
            guard let to = out.addMutableTrack(withMediaType: t.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileWriteUnknown) }
            if t.mediaType == .video { to.preferredTransform = try await t.load(.preferredTransform) }
            var at = CMTime.zero
            for s in segments(kept, cuts) {
                let r = CMTimeRange(start: CMTime(seconds: s.lowerBound, preferredTimescale: 6000), end: CMTime(seconds: s.upperBound, preferredTimescale: 6000))
                try to.insertTimeRange(r, of: t, at: at)
                at = at + r.duration
            }
        }
        return out
    }
}
