import Foundation
import AVFoundation

@main enum Test {
    @MainActor static func main() async throws {
        let studio = Studio()
        func waitForJob() async throws {
            for _ in 0..<2400 {
                if !studio.busy { break }
                try await Task.sleep(for:.milliseconds(100))
            }
            guard !studio.busy, studio.message == nil else { throw Issue(studio.message ?? "Timeout") }
        }
        studio.begin()
        try await waitForJob()
        precondition(studio.shots.count == 5)
        studio.select(1)
        var trim = studio.shots[1].take
        trim.duration = 2.9
        studio.replace(with:trim)
        let alt = studio.shots[1].alternatives[1].resized(to:trim.duration)
        studio.replace(with:alt)
        precondition(abs(studio.length-14.9)<0.001)
        studio.shift(1)
        precondition(studio.shots[2].take.start == alt.start)
        studio.undo(); studio.undo()
        precondition(studio.shots[1].take.start == trim.start)
        studio.script = "喷发的火山\n白雪覆盖的山谷\n一只美洲狮"
        studio.make()
        try await waitForJob()
        precondition(studio.shots.map {Int($0.take.start/7)} == [0,1,2])
        print("Example, trim, replace, reorder, undo, re-query pass")
        let paths = CommandLine.arguments.dropFirst().map{ URL(fileURLWithPath:$0) }
        let start = Date()
        studio.add(paths)
        try await waitForJob()
        precondition(!studio.example && studio.shots.isEmpty && studio.reels.count == 2)
        print("Imported two videos:", studio.reels.map { $0.samples.count }, -start.timeIntervalSinceNow)
        studio.script = "极光，狮子"
        studio.make()
        try await waitForJob()
        print("Takes:",studio.shots.map { $0.take.reel.url.lastPathComponent })
        precondition(studio.shots.map { $0.take.reel.url } == [paths[1],paths[0]])
        studio.select(0); studio.discard(); studio.undo()
        precondition(studio.shots.count == 2)
        for _ in 0..<100 {
            if studio.playback.ready { break }
            try await Task.sleep(for:.milliseconds(100))
        }
        precondition(studio.playback.ready)
        print("Two-source retrieval, remove, undo, AVPlayer ready pass")
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mp4")
        try await CutRenderer.render(studio.shots.map { $0.take.part }, to:target) { _ in }
        let out = AVURLAsset(url:target)
        let duration = try await out.load(.duration).seconds
        precondition(abs(duration-6) < 0.04)
        print("Export duration",duration)
    }
}
