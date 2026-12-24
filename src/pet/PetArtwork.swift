import AppKit

/// A pet drawn from picture frames instead of code (REQ-PET-03): a folder with
/// `motions.json` and one sub-folder of numbered PNGs per movement. Frames are
/// 400×400 px and fill the 200-pt pet canvas, so their ground line (y = 352)
/// lands on `PetSprite.feetBaseline`.
final class PetArtwork {
    struct Motion: Decodable, Equatable {
        let frames: Int
        let fps: Double
        let repeats: Bool
        /// 1-based first and last frame of the part that repeats while chat thinks.
        let loopFrames: [Int]?

        enum CodingKeys: String, CodingKey { case frames, fps, repeats, loopFrames = "loop_frames" }

        var seconds: CGFloat { CGFloat(Double(frames) / fps) }

        /// 0-based frame to show `time` seconds in.
        func index(at time: CGFloat, thinking: Bool = false) -> Int {
            let i = max(0, Int(Double(time) * fps + 0.001))
            if repeats { return i % frames }
            if thinking, let loop = loopFrames, i >= loop[0] - 1 {
                return loop[0] - 1 + (i - loop[0] + 1) % (loop[1] - loop[0] + 1)
            }
            return min(i, frames - 1)
        }

        fileprivate var isValid: Bool {
            guard frames > 0, fps > 0 else { return false }
            guard let loop = loopFrames else { return true }
            return loop.count == 2 && loop[0] >= 1 && loop[1] >= loop[0] && loop[1] <= frames
        }
    }

    static let required: [PetAnimationName] = [.idle, .walk, .run, .cute, .wave, .jump, .review,
                                               .expectant, .dragged, .falling]

    private let folder: URL
    let motions: [String: Motion]
    /// Decoded frames are 0.6 MB each, so only recent ones are kept.
    private let cache = NSCache<NSString, CGImage>()

    /// nil when anything is missing or damaged, so a broken pet is never offered.
    init?(folder: URL) {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("motions.json")),
              let motions = try? JSONDecoder().decode([String: Motion].self, from: data)
        else { return nil }
        self.folder = folder
        self.motions = motions
        cache.totalCostLimit = 40_000_000
        for name in Self.required {
            guard let m = motions[name.rawValue], m.isValid,
                  (0..<m.frames).allSatisfy({
                      FileManager.default.fileExists(atPath: url(name.rawValue, $0).path)
                  })
            else { return nil }
        }
    }

    private func url(_ motion: String, _ index: Int) -> URL {
        folder.appendingPathComponent(motion).appendingPathComponent(String(format: "%02d.png", index + 1))
    }

    /// Movement and 0-based frame for a pose. Landing and rising have no
    /// frames of their own: landing is the standing dog (the app squashes it),
    /// rising is the middle of the jump.
    func frame(for pose: PetPose) -> (motion: String, index: Int)? {
        switch pose.animation {
        case .hidden: return nil
        case .landed: return ("idle", 0)
        case .rising: return motions["jump"].map { ("jump", $0.frames / 2) }
        default:
            let name = pose.animation.rawValue
            return motions[name].map { (name, $0.index(at: pose.timeInAnimation, thinking: pose.thinking)) }
        }
    }

    func image(for pose: PetPose) -> CGImage? {
        guard let (motion, index) = frame(for: pose) else { return nil }
        let key = "\(motion)/\(index)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let source = CGImageSourceCreateWithURL(url(motion, index) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    /// Height added by the app during the one-shot jump: only while the drawn
    /// feet are off the ground, about the middle third of the movement.
    func jumpArc(at time: CGFloat) -> CGFloat {
        guard let seconds = motions["jump"]?.seconds else { return 0 }
        let progress = (time / seconds - 0.33) / 0.34
        return (0...1).contains(progress) ? sin(.pi * progress) * 34 : 0
    }

    // MARK: visible outline

    // Bounds are keyed by artwork coordinates, not CGImage identity. Keeping
    // CGImage objects here would defeat the decoded-frame cache's memory limit.
    private var boundsCache: [String: CGRect] = [:]

    /// Where the picture actually has pixels, in 200-pt canvas points (y up),
    /// so a bubble can sit on the pet itself instead of its empty margin.
    /// Measured on a 100x100 copy and cached per motion/frame.
    func opaqueBounds(for pose: PetPose) -> CGRect? {
        guard let (motion, index) = frame(for: pose),
              let image = image(for: pose) else { return nil }
        let key = "\(motion)/\(index)"
        if let hit = boundsCache[key] { return hit }
        let n = 100
        var pixels = [UInt8](repeating: 0, count: n * n)
        let measured: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                      bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard measured else { return nil }
        var minX = n, maxX = -1, minY = n, maxY = -1
        for row in 0..<n {                       // row 0 = top of the picture
            for col in 0..<n where pixels[row * n + col] > 24 {
                minX = min(minX, col); maxX = max(maxX, col)
                minY = min(minY, row); maxY = max(maxY, row)
            }
        }
        guard maxX >= 0 else { return nil }
        let k = PetSprite.canvasSize.width / CGFloat(n)
        let rect = CGRect(x: CGFloat(minX) * k, y: CGFloat(n - 1 - maxY) * k,
                          width: CGFloat(maxX - minX + 1) * k, height: CGFloat(maxY - minY + 1) * k)
        // Keep only small CGRect values; never retain decoded CGImage frames.
        if boundsCache.count >= 512 { boundsCache.removeAll() }
        boundsCache[key] = rect
        return rect
    }
}
