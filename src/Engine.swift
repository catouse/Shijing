import Foundation
import AVFoundation
import ImageIO
import Accelerate

struct Issue: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private final class Encoder {
    private let tokenizer: WordPiece
    private let pointer: OpaquePointer
    private var error = [CChar](repeating: 0, count: 512)
    private var buffer = [UInt8](repeating: 0, count: 224 * 224 * 4)
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init(_ root: URL) throws {
        tokenizer = try WordPiece(vocabURL: root.appendingPathComponent("vocab.txt"))
        var message = [CChar](repeating: 0, count: 512)
        guard let p = sj_open(root.appendingPathComponent("Vision.onnx").path,
                              root.appendingPathComponent("Text.onnx").path, &message) else {
            throw Issue("本机模型载入失败。\(String(cString: message))")
        }
        pointer = p
    }
    deinit { sj_close(pointer) }

    func vector(_ text: String) throws -> [Float] {
        let ids = tokenizer.encode(text)
        var v = [Float](repeating: 0, count: 512)
        guard sj_text(pointer, ids, Int32(ids.count), &v, &error) != 0 else { throw Issue(String(cString: error)) }
        return v
    }

    func vector(_ frame: CGImage) throws -> [Float] {
        try buffer.withUnsafeMutableBytes { bytes in
            guard let ctx = CGContext(data: bytes.baseAddress, width: 224, height: 224, bitsPerComponent: 8,
                                      bytesPerRow: 896, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { throw Issue("无法处理视频画面。") }
            ctx.interpolationQuality = .high
            ctx.draw(frame, in: CGRect(x: 0, y: 0, width: 224, height: 224))
        }
        var v = [Float](repeating: 0, count: 512)
        guard sj_image(pointer, buffer, &v, &error) != 0 else { throw Issue(String(cString: error)) }
        return v
    }
}

struct Sample: Sendable, Codable {
    let time: Double
    let embedding: [Float]
    let jpeg: Data
}
struct Reel: Identifiable, Sendable {
    var id: URL { url }
    let url: URL
    let start, end: Double
    let samples: [Sample]
    let portrait: Bool
    var length: Double { end - start }

    func nearest(_ time: Double) -> Sample {
        var low = 0, high = samples.count - 1
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].time < time { low = mid + 1 } else { high = mid }
        }
        if low > 0, time - samples[low - 1].time < samples[low].time - time { low -= 1 }
        return samples[low]
    }
}

struct Take: Sendable {
    let reel: Reel
    var start: Double
    var duration: Double
    var part: CutPart { CutPart(url: reel.url, start: start, duration: duration) }
    var middle: Sample { reel.nearest(start + duration / 2) }

    func resized(to requested: Double) -> Take {
        let length = min(requested,reel.length)
        return Take(reel:reel,start:max(reel.start,min(start,reel.end-length)),duration:length)
    }

    func overlap(_ other: Take) -> Double {
        guard reel.id == other.reel.id else { return 0 }
        return max(0, min(start+duration, other.start+other.duration) - max(start,other.start)) / min(duration, other.duration)
    }
}

struct Shot: Identifiable, Sendable {
    let id = UUID()
    let caption: String
    var take: Take
    var alternatives: [Take]
    var weak: Bool
}

actor Director {
    private let directory: URL
    private var cached: Encoder?
    init(_ directory: URL) { self.directory = directory }

    private func model() throws -> Encoder {
        if let cached { return cached }
        let loaded = try Encoder(directory)
        cached = loaded
        return loaded
    }

    func index(_ url: URL, progress: @Sendable (Double) -> Void) async throws -> Reel {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else { throw Issue("找不到「\(url.lastPathComponent)」，请重新导入。") }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw Issue("「\(url.lastPathComponent)」没有可读取的视频轨道。")
        }
        let range = try await track.load(.timeRange)
        let length = range.duration.seconds, start = range.start.seconds
        guard start.isFinite, length.isFinite, length > 0.03 else { throw Issue("视频时长无效或不足一帧。") }
        let encoder = try model()
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 400, height: 400)
        let interval = length <= 180 ? 1.0 : (length <= 1200 ? 1.5 : 2.5)
        let count = max(1, Int(ceil(length / interval)))
        let step = length / Double(count)
        let tolerance = CMTime(seconds: min(step * 0.32,0.18), preferredTimescale: 6000)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var samples = [Sample]()
        var portrait = false
        defer { generator.cancelAllCGImageGeneration() }
        // Bound AVFoundation's outstanding decode requests even for hour-long files.
        for base in stride(from: 0, to: count, by: 24) {
            try Task.checkCancellation()
            let times = (base..<min(count,base+24)).map {
                CMTime(seconds: start + (Double($0)+0.5)*step, preferredTimescale: 6000)
            }
            var processed = base
            for await result in generator.images(for: times) {
                try Task.checkCancellation()
                processed += 1
                if case let .success(_, image, actualTime) = result {
                    portrait = image.height > image.width
                    let sample = try autoreleasepool { () throws -> Sample in
                        let jpeg = NSMutableData()
                        guard let target = CGImageDestinationCreateWithData(jpeg, "public.jpeg" as CFString, 1, nil) else {
                            throw Issue("无法创建缩略图。")
                        }
                        CGImageDestinationAddImage(target,image,[kCGImageDestinationLossyCompressionQuality: 0.68] as CFDictionary)
                        guard CGImageDestinationFinalize(target) else { throw Issue("无法生成视频缩略图。") }
                        return Sample(time: actualTime.seconds, embedding: try encoder.vector(image), jpeg: jpeg as Data)
                    }
                    samples.append(sample)
                }
                if processed.isMultiple(of: 3) || processed == count { progress(Double(processed)/Double(count)) }
            }
        }
        try Task.checkCancellation()
        guard !samples.isEmpty else { throw Issue("无法解码「\(url.lastPathComponent)」，请使用 H.264 或 HEVC 视频。") }
        return Reel(url: url, start: start, end: start + length, samples: samples.sorted { $0.time < $1.time }, portrait: portrait)
    }

    static func lines(_ script: String) -> [String] {
        script.components(separatedBy: CharacterSet(charactersIn:"\r\n；;→、，,。"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    private struct Candidate {
        let take: Take
        let score: Float
        let raw: Float
    }
    private func rank(_ text: [Float], _ reel: Reel, _ duration: Double) -> [Candidate] {
        let frames = reel.samples, n = frames.count
        let span = min(duration, reel.length)
        let sims = frames.map { vDSP.dot(text,$0.embedding) }
        var cuts = [reel.start]
        for i in 1..<n {
            if vDSP.dot(frames[i-1].embedding, frames[i].embedding) < 0.72 {
                cuts.append(0.5 * (frames[i-1].time + frames[i].time))
            }
        }
        cuts.append(reel.end)
        var section = 0
        var candidates = [Candidate]()
        for i in frames.indices {
            let center = frames[i].time
            while section + 2 < cuts.count && cuts[section+1] <= center { section += 1 }
            let lo = cuts[section], hi = cuts[section+1]
            let margin = min(0.42, max(0,(hi-lo-span)/2))
            var start = min(max(reel.start, center - span/2),reel.end-span)
            if hi-lo >= span {
                start = min(max(lo+margin,start),hi-span-margin)
            }
            let take = Take(reel: reel, start: start, duration: span)
            // Reward a stable run of matching frames, with a small preference for the interior of a shot.
            var sum: Float = 0, hits: Float = 0
            var j = i
            while j > 0 && frames[j-1].time >= start { j -= 1 }
            while j < n && frames[j].time <= start+span {
                sum += sims[j]; hits += 1; j += 1
            }
            let average = hits > 0 ? sum / hits : sims[i]
            let border = min(start-lo,hi-start-span)
            let quality = Float(min(1.5,max(-2,border))) * 0.006
            let score = 0.4*sims[i] + 0.6*average + quality
            candidates.append(Candidate(take: take,score: score,raw: sims[i]))
        }
        return candidates
    }

    func make(_ prompts: [String], reels: [Reel], duration: Double) throws -> [Shot] {
        guard !reels.isEmpty else { throw Issue("请先导入视频。") }
        guard !prompts.isEmpty else { throw Issue("请写下想看到的画面。") }
        guard prompts.count <= 80 else { throw Issue("一次最多生成 80 个镜头，请缩短分镜脚本。") }
        let encoder = try model()
        var shots = [Shot]()
        for prompt in prompts {
            try Task.checkCancellation()
            let query = try encoder.vector(prompt)
            var pool = reels.flatMap { rank(query,$0,duration) }
            let used = shots.map(\.take)
            pool = pool.map { c in
                let overlap = used.map { $0.overlap(c.take) }.max() ?? 0
                return Candidate(take: c.take, score: c.score - 0.13 * Float(overlap), raw: c.raw)
            }.sorted { $0.score > $1.score }
            guard let best = pool.first else { throw Issue("没有可用的画面。") }
            var options = [best.take]
            for next in pool.dropFirst() {
                if options.count >= 9 { break }
                if !options.contains(where: { $0.overlap(next.take) > 0.18 ||
                    vDSP.dot($0.middle.embedding,next.take.middle.embedding) > 0.94 }) {
                    options.append(next.take)
                }
            }
            let repeated = used.contains { $0.overlap(best.take) > 0.25 }
            let low = best.raw < 0.18 || repeated
            shots.append(Shot(caption: prompt, take: best.take, alternatives: options, weak: low))
        }
        return shots
    }
}
