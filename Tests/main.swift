import Foundation
import CoreGraphics
import CoreImage
import AVFoundation

let desktop = CGSize(width: 1200, height: 720)
for source in [CGSize(width: 1179, height: 2556), CGSize(width: 2556, height: 1179), CGSize(width: 1920, height: 1080)] {
    let fitted = MirrorGeometry.fittedSize(source: source, available: desktop)!
    assert(fitted.width <= desktop.width && fitted.height <= desktop.height)
    assert(abs(fitted.width / fitted.height - source.width / source.height) < 0.00001)
    assert((fitted.width > fitted.height) == (source.width > source.height))
}
assert(MirrorGeometry.fittedSize(source: .zero, available: desktop) == nil)
assert(MirrorGeometry.fittedSize(source: CGSize(width: CGFloat.nan, height: 100), available: desktop) == nil)
print("Portrait, landscape, bounds, aspect ratio, and invalid-input checks passed.")

for (key, translations) in L10n.strings {
    assert(translations.count == 3, "Missing translations: \(key)")
    for language in AppLanguage.allCases {
        let value = L10n.text(key, language: language)
        assert(!value.isEmpty)
        assert(value.components(separatedBy: "%@").count == key.components(separatedBy: "%@").count)
    }
}
assert(L10n.text("Mulai mirroring", language: .english) == "Start mirroring")
assert(L10n.text("Gelap", language: .japanese) == "ダーク")
assert(L10n.text("Bahasa", language: .chinese) == "语言")
assert(L10n.text("USB Mirror", language: .english) == "USB Mirror")
print("All four languages have complete translations and matching format placeholders.")

// Snapshot rotation must match the preview's counterclockwise quarter turns.
let red = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
let blue = CIImage(color: .blue).cropped(to: CGRect(x: 1, y: 0, width: 1, height: 1))
let pair = red.composited(over: blue)
// Where the red (left) pixel lands after 0...3 counterclockwise quarter turns.
for (turns, expected) in [(0, CGPoint(x: 0, y: 0)), (1, CGPoint(x: 0, y: 0)), (2, CGPoint(x: 1, y: 0)), (3, CGPoint(x: 0, y: 1))] {
    let image = Snapshot.rotated(pair, quarterTurns: turns)
    var pixel = [UInt8](repeating: 0, count: 4)
    CIContext().render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: image.extent.minX + expected.x, y: image.extent.minY + expected.y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    assert(pixel[0] > 200 && pixel[2] < 50, "Wrong snapshot rotation for \(turns) turns")
}
print("Snapshot rotation checks passed.")

assert(Recording.isNewer("v1.10.0", than: "1.9.0"))
assert(!Recording.isNewer("v1.3.0", than: "1.3.0"))
assert(!Recording.isNewer("v1.2.1", than: "1.3.0"))

// Two audio tracks must become one, keeping video and duration.
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }

let videoURL = folder.appendingPathComponent("video.mov")
let writer = try AVAssetWriter(outputURL: videoURL, fileType: .mov)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
writer.add(input)
assert(writer.startWriting())
writer.startSession(atSourceTime: .zero)
var frame: CVPixelBuffer?
CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &frame)
for index in 0..<30 {
    while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
    assert(adaptor.append(frame!, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 30)))
}
input.markAsFinished()
await writer.finishWriting()

let toneURL = folder.appendingPathComponent("tone.caf")
do {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    let file = try AVAudioFile(forWriting: toneURL, settings: format.settings)
    let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
    samples.frameLength = 48000
    for i in 0..<48000 { samples.floatChannelData![0][i] = sin(Float(i) * 0.05) * 0.3 }
    try file.write(from: samples)
}

let composition = AVMutableComposition()
let second = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
for (url, type) in [(videoURL, AVMediaType.video), (toneURL, .audio), (toneURL, .audio)] {
    let asset = AVURLAsset(url: url) // A track does not keep its asset alive.
    let source = try await asset.loadTracks(withMediaType: type)[0]
    try withExtendedLifetime(asset) { _ = try composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(second, of: source, at: .zero) }
}
let movieURL = folder.appendingPathComponent("both.mov")
let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)!
export.outputURL = movieURL
export.outputFileType = .mov
await export.export()
let before = try await AVURLAsset(url: movieURL).loadTracks(withMediaType: .audio).count
assert(before == 2, "Fixture should have two audio tracks")

try await Recording.mixAudio(movieURL)
let mixed = AVURLAsset(url: movieURL)
let audioCount = try await mixed.loadTracks(withMediaType: .audio).count
let videoCount = try await mixed.loadTracks(withMediaType: .video).count
let length = try await mixed.load(.duration).seconds
assert(audioCount == 1 && videoCount == 1 && abs(length - 1) < 0.1, "Bad mix: \(audioCount) audio, \(videoCount) video, \(length)s")
print("Version comparison and narration mixing checks passed.")
