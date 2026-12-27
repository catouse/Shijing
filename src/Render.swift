import Foundation
import AVFoundation

struct CutPart: Sendable {
    let url: URL
    let start: Double
    let duration: Double
}

enum CutRenderer {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static func fill(_ source: CGSize, orientation: CGAffineTransform, into canvas: CGSize) -> CGAffineTransform {
        let bounds = CGRect(origin: .zero, size: source).applying(orientation)
        let scale = max(canvas.width / bounds.width, canvas.height / bounds.height)
        return orientation
            .concatenating(CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: canvas.width / 2, y: canvas.height / 2))
    }

    private struct Timeline {
        let asset: AVComposition
        let video: AVVideoComposition
        let sound: AVAudioMix?
        let duration: CMTime
    }

    private static func assemble(_ parts: [CutPart], progress: @Sendable (Double) -> Void) async throws -> Timeline {
        try Task.checkCancellation()
        guard !parts.isEmpty else { throw Failure("请先添加镜头。") }
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw Failure("无法创建视频轨道。")
        }

        var audio: AVMutableCompositionTrack?
        var instructions: [AVMutableVideoCompositionInstruction] = []
        var canvas = CGSize(width: 1920, height: 1080)
        var cursor = CMTime.zero
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            let name = part.url.lastPathComponent
            guard part.start.isFinite, part.start >= 0, part.duration.isFinite, part.duration > 0 else {
                throw Failure("第 \(index + 1) 个镜头的时间范围无效。")
            }
            let asset = AVURLAsset(url: part.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            do {
                guard let source = try await asset.loadTracks(withMediaType: .video).first else {
                    throw Failure("「\(name)」中没有可用的视频轨道。")
                }
                let (size, transform, available) = try await source.load(.naturalSize, .preferredTransform, .timeRange)
                let dimensions = CGRect(origin: .zero, size: size).applying(transform)
                guard dimensions.width > 0, dimensions.height > 0 else { throw Failure("「\(name)」的画面尺寸无效。") }
                if index == 0 && dimensions.height > dimensions.width {
                    canvas = CGSize(width: 1080, height: 1920)
                }

                let requested = CMTimeRange(start: CMTime(seconds: part.start, preferredTimescale: 60000),
                                            duration: CMTime(seconds: part.duration, preferredTimescale: 60000))
                let range = requested.intersection(available)
                guard range.isValid, range.duration.isNumeric, range.duration > .zero else {
                    throw Failure("第 \(index + 1) 个镜头超出了「\(name)」的可用范围。")
                }
                try video.insertTimeRange(range, of: source, at: cursor)
                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
                layer.setTransform(fill(size, orientation: transform, into: canvas), at: cursor)
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = CMTimeRange(start: cursor, duration: range.duration)
                instruction.layerInstructions = [layer]
                instructions.append(instruction)

                // Preserve any delay between the beginning of a shot and its first audio sample.
                if let sound = try await asset.loadTracks(withMediaType: .audio).first {
                    let overlap = range.intersection(try await sound.load(.timeRange))
                    if overlap.isValid && overlap.duration > .zero {
                        if audio == nil {
                            audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                        }
                        guard let audio else { throw Failure("无法创建音频轨道。") }
                        try audio.insertTimeRange(overlap, of: sound, at: cursor + (overlap.start - range.start))
                    }
                }
                cursor = cursor + range.duration
            } catch let error as Failure {
                throw error
            } catch {
                try Task.checkCancellation()
                throw Failure("无法读取第 \(index + 1) 个镜头「\(name)」。\(error.localizedDescription)")
            }
            progress(Double(index + 1) / Double(parts.count))
        }
        try Task.checkCancellation()
        let montage = AVMutableVideoComposition()
        montage.frameDuration = CMTime(value: 1, timescale: 30)
        montage.renderSize = canvas
        montage.instructions = instructions
        // Force a continuous mix across gaps so players do not collapse silent shots.
        let mix = audio.map { audio -> AVAudioMix in
            let result = AVMutableAudioMix()
            let settings = AVMutableAudioMixInputParameters(track: audio)
            settings.setVolume(1, at: .zero)
            result.inputParameters = [settings]
            return result
        }
        return Timeline(asset: composition, video: montage, sound: mix, duration: cursor)
    }

    @MainActor static func preview(_ parts: [CutPart]) async throws -> AVPlayerItem {
        let timeline = try await assemble(parts) { _ in }
        let item = AVPlayerItem(asset: timeline.asset)
        item.videoComposition = timeline.video
        item.audioMix = timeline.sound
        item.forwardPlaybackEndTime = timeline.duration
        return item
    }

    static func render(_ parts: [CutPart], to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        let destination = output.resolvingSymlinksInPath().standardizedFileURL
        guard output.isFileURL, !output.hasDirectoryPath,
              !parts.contains(where: { $0.url.resolvingSymlinksInPath().standardizedFileURL == destination }) else {
            throw Failure("请另选保存位置，以免覆盖原素材。")
        }
        progress(0)
        let timeline = try await assemble(parts) { progress(0.1 * $0) }
        guard let exporter = AVAssetExportSession(asset: timeline.asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw Failure("当前素材无法合成为 MP4。")
        }
        exporter.videoComposition = timeline.video
        exporter.audioMix = timeline.sound
        exporter.timeRange = CMTimeRange(start: .zero, duration: timeline.duration)
        let temporary = output.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let monitor = Task {
            for await state in exporter.states(updateInterval: 0.15) {
                if case .exporting(let fraction) = state {
                    progress(0.1 + 0.89 * fraction.fractionCompleted)
                }
            }
        }
        defer { monitor.cancel() }
        do {
            try await exporter.export(to: temporary, as: .mp4)
            monitor.cancel()
            await monitor.value
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath: output.path) {
                _ = try FileManager.default.replaceItemAt(output, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: output)
            }
            progress(1)
        } catch {
            try Task.checkCancellation()
            throw Failure("无法导出「\(output.lastPathComponent)」。\(error.localizedDescription)")
        }
    }
}
