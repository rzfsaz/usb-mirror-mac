import CoreImage
import ImageIO

enum Snapshot {
    /// Rotates by the same quarter turns as the preview (counterclockwise).
    static func rotated(_ image: CIImage, quarterTurns: Int) -> CIImage {
        image.oriented([.up, .left, .down, .right][quarterTurns % 4])
    }

    static func write(_ image: CIImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try CIContext().writePNGRepresentation(of: image, to: url, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
}
