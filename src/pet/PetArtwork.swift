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
        /// Size of the picture in 200-pt canvases, for activities whose prop
        /// needs more room. The ground line and centre stay where they are.
        let canvas: Double?
        /// Where the pet ends up, in canvas points from where it started
        /// (right, up): the top of the hill, the height of the swing.
        let exit: [Double]?
        /// The furthest anything is drawn behind and in front of the pet's
        /// middle over the whole movement, in canvas points.
        let reach: [Double]?

        enum CodingKeys: String, CodingKey { case frames, fps, repeats, loopFrames = "loop_frames", canvas, exit, reach }

        var canvasScale: CGFloat { CGFloat(canvas ?? 1) }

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
            guard frames > 0, fps > 0, (1...3).contains(canvas ?? 1), exit == nil || exit?.count == 2,
                  reach == nil || reach?.count == 2 else { return false }
            guard let loop = loopFrames else { return true }
            return loop.count == 2 && loop[0] >= 1 && loop[1] >= loop[0] && loop[1] <= frames
        }
    }

    static let required: [PetAnimationName] = [.idle, .walk, .run, .cute, .wave, .jump, .review,
                                               .expectant, .dragged, .falling]

    private let folder: URL
    let motions: [String: Motion]
    /// Activities this pet has complete pictures for. Missing or damaged ones
    /// are left out; they never stop the pet itself from being offered.
    let activities: [Activity]
    /// Decoded frames are 0.6 MB each, so only recent ones are kept.
    private let cache = NSCache<NSString, CGImage>()

    /// nil when anything is missing or damaged, so a broken pet is never offered.
    init?(folder: URL) {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("motions.json")),
              let motions = try? JSONDecoder().decode([String: Motion].self, from: data)
        else { return nil }
        func isComplete(_ name: String) -> Bool {
            guard let m = motions[name], m.isValid else { return false }
            return (0..<m.frames).allSatisfy {
                FileManager.default.fileExists(atPath: Self.url(folder, name, $0).path)
            }
        }
        guard Self.required.allSatisfy({ isComplete($0.rawValue) }) else { return nil }
        self.folder = folder
        self.motions = motions
        activities = Activity.allCases.filter { isComplete($0.rawValue) }
        cache.totalCostLimit = 40_000_000
    }

    private static func url(_ folder: URL, _ motion: String, _ index: Int) -> URL {
        folder.appendingPathComponent(motion).appendingPathComponent(String(format: "%02d.png", index + 1))
    }

    /// Where the whole picture goes, in 200-pt canvas points: wider pictures
    /// grow around the pet's feet.
    func canvasRect(for pose: PetPose) -> CGRect {
        let k = frame(for: pose).flatMap { motions[$0.motion]?.canvasScale } ?? 1
        let w = PetSprite.canvasSize.width, h = PetSprite.canvasSize.height
        return CGRect(x: w / 2 * (1 - k), y: PetSprite.feetBaseline * (1 - k), width: w * k, height: h * k)
    }

    private func url(_ motion: String, _ index: Int) -> URL {
        Self.url(folder, motion, index)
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
        let canvas = canvasRect(for: pose)
        let k = canvas.width / CGFloat(n)
        let rect = CGRect(x: canvas.minX + CGFloat(minX) * k, y: canvas.minY + CGFloat(n - 1 - maxY) * k,
                          width: CGFloat(maxX - minX + 1) * k, height: CGFloat(maxY - minY + 1) * k)
        // Keep only small CGRect values; never retain decoded CGImage frames.
        if boundsCache.count >= 512 { boundsCache.removeAll() }
        boundsCache[key] = rect
        return rect
    }
}
