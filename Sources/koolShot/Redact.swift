import AppKit
import Vision

/// Finds text in a picture that looks private (email addresses, keys, passwords, long numbers) so it can be blurred. Runs on this Mac only.
enum Redact {
    struct Found: Equatable { let text: String; let kind: String; let box: CGRect }

    private static let patterns: [(kind: String, pattern: String, group: Int)] = [
        ("password", #"(?i)\b(?:password|passwd|pwd|secret|token|api[ _-]?key|access[ _-]?key)\b\s*[:=]\s*(\S+)"#, 1),
        ("email", #"(?i)[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, 0),
        ("key", #"\b(?:sk|pk|rk)[-_][A-Za-z0-9_-]{16,}"#, 0),
        ("key", #"\bgh[pousr]_[A-Za-z0-9]{20,}"#, 0),
        ("key", #"\bAKIA[0-9A-Z]{16}\b"#, 0),
        ("key", #"\bxox[baprs]-[A-Za-z0-9-]{10,}"#, 0),
        ("key", #"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}"#, 0),
        ("key", #"\b[A-Za-z0-9_-]{32,}\b"#, 0),
        ("phone", #"(?:\+\d{1,3}[ .-]?)?\(?\d{3}\)?[ .-]\d{3}[ .-]\d{4}\b"#, 0),
        ("number", #"\b(?:\d[ -]?){8,18}\d\b"#, 0),
        ("address", #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, 0)]
    private static let compiled = patterns.compactMap { p in (try? NSRegularExpression(pattern: p.pattern)).map { (p.kind, $0, p.group) } }

    /// The parts of a line that look private, left to right, with none overlapping.
    static func matches(in s: String) -> [(range: Range<String.Index>, kind: String)] {
        var out: [(Range<String.Index>, String)] = []
        let all = NSRange(s.startIndex..., in: s)
        for (kind, re, group) in compiled {
            for m in re.matches(in: s, range: all) {
                guard let r = Range(m.range(at: group), in: s), !r.isEmpty else { continue }
                let text = s[r]
                // A long run of letters alone is a word, not a key.
                if kind == "key", !(text.contains(where: \.isNumber) && text.contains(where: \.isLetter)) { continue }
                if kind == "address", !text.split(separator: ".").allSatisfy({ (Int($0) ?? 999) <= 255 }) { continue }
                if out.contains(where: { $0.0.overlaps(r) }) { continue } // the first pattern to claim it wins
                out.append((r, kind))
            }
        }
        return out.sorted { $0.0.lowerBound < $1.0.lowerBound }
    }

    /// What looks private in a picture, with where it is in the picture's own pixels (y down).
    static func find(in image: CGImage) throws -> [Found] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false // keys and numbers aren't words
        try VNImageRequestHandler(cgImage: image).perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        var out: [Found] = []
        for line in request.results ?? [] {
            guard let c = line.topCandidates(1).first else { continue }
            for (range, kind) in matches(in: c.string) {
                guard let b = try? c.boundingBox(for: range)?.boundingBox else { continue }
                // Vision measures from the bottom left, in fractions of the picture.
                let r = CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
                out.append(Found(text: String(c.string[range]), kind: kind, box: r.insetBy(dx: -r.height * 0.2, dy: -r.height * 0.18)))
            }
        }
        return out
    }
    static func summary(_ found: [Found]) -> String {
        guard !found.isEmpty else { return "No private text found" }
        return "Blurred \(found.count) private \(found.count == 1 ? "item" : "items")"
    }
}
