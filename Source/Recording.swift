@preconcurrency import AVFoundation

enum Recording {
    static func isNewer(_ tag: String, than current: String) -> Bool {
        tag.trimmingCharacters(in: CharacterSet(charactersIn: "v")).compare(current, options: .numeric) == .orderedDescending
    }

    /// YouTube and most players use only the first audio track, so merge iPhone audio and narration.
    /// The original file is replaced only after the merged copy is complete.
    static func mixAudio(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        guard audio.count > 1, let video = try await asset.loadTracks(withMediaType: .video).first else { return }
        let output = url.deletingPathExtension().appendingPathExtension("mix.mov")
        try? FileManager.default.removeItem(at: output)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        let videoOut = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        let audioOut = AVAssetReaderAudioMixOutput(audioTracks: audio, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        // Video is copied as is; only audio is re-encoded.
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: try await video.load(.formatDescriptions).first)
        videoIn.transform = try await video.load(.preferredTransform)
        let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000])
        reader.add(videoOut); reader.add(audioOut)
        writer.add(videoIn); writer.add(audioIn)
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        async let videoDone: Void = copy(videoOut, to: videoIn)
        async let audioDone: Void = copy(audioOut, to: audioIn)
        _ = await (videoDone, audioDone)
        await writer.finishWriting()
        guard reader.status == .completed, writer.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw reader.error ?? writer.error ?? CocoaError(.fileWriteUnknown)
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: output)
    }

    private static func copy(_ output: AVAssetReaderOutput, to input: AVAssetWriterInput) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "USBMirror.mix")) {
                while input.isReadyForMoreMediaData {
                    if let buffer = output.copyNextSampleBuffer(), input.append(buffer) { continue }
                    input.markAsFinished()
                    done.resume()
                    return
                }
            }
        }
    }
}
