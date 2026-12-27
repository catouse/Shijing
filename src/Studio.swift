import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

func timecode(_ t: Double, precise: Bool = false) -> String {
    let d = Int((max(0, t.isFinite ? t : 0) * 10 + 0.0001).rounded(.down))
    let head = d >= 36000 ? String(format: "%d:",d/36000) : ""
    return head + String(format: "%02d:%02d", d/600 % 60, d/10 % 60) + (precise ? ".\(d%10)" : "")
}

@MainActor final class Playback: ObservableObject {
    let player = AVPlayer()
    @Published var position = 0.0
    @Published var isPlaying = false
    @Published var ready = false
    var duration = 0.0
    private var tick: Any?
    private var ended: NSObjectProtocol?
    private var observer: NSKeyValueObservation?
    private var pending: Task<Void,Never>?
    var current: (Double)->Void = { _ in }
    var failure: (String)->Void = { _ in }

    init() {
        tick = player.addPeriodicTimeObserver(forInterval: CMTime(value:1,timescale:15),queue:.main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, t.seconds.isFinite, self.isPlaying else { return }
                self.position = t.seconds
                self.current(t.seconds)
            }
        }
        ended = NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:nil,queue:.main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let item = note.object as? AVPlayerItem, self.player.currentItem == item else { return }
                self.isPlaying = false; self.position = self.duration
            }
        }
    }
    deinit {
        if let tick { player.removeTimeObserver(tick) }
        if let ended { NotificationCenter.default.removeObserver(ended) }
    }

    func pause() { isPlaying = false; player.pause() }
    func toggle() {
        if isPlaying { pause(); return }
        guard ready else { return }
        if position >= duration - 0.04 { seek(0) }
        isPlaying = true; player.play()
    }
    func seek(_ seconds: Double) {
        position = min(max(seconds,0),duration)
        current(position)
        player.seek(to: CMTime(seconds: min(position,max(0,duration-0.025)),preferredTimescale:60000),
                    toleranceBefore:.zero,toleranceAfter:.zero)
    }
    func display(_ parts: [CutPart], original: Reel?, at seconds: Double) {
        pause()
        pending?.cancel()
        observer = nil; ready = false
        position = seconds
        duration = parts.isEmpty ? (original?.end ?? 0) : parts.reduce(0) { $0 + $1.duration }
        if parts.isEmpty && original == nil { player.replaceCurrentItem(with:nil); return }
        pending = Task { [self] in
            do {
                let item: AVPlayerItem
                if parts.isEmpty, let original { item = AVPlayerItem(url:original.url) }
                else { item = try await CutRenderer.preview(parts) }
                try Task.checkCancellation()
                player.replaceCurrentItem(with:item)
                observer = item.observe(\.status,options:[.initial,.new]) { [weak self] obj,_ in
                    Task { @MainActor in
                        guard let self, self.player.currentItem == obj else { return }
                        if obj.status == .failed { self.failure(obj.error?.localizedDescription ?? "预览加载失败。") }
                        if obj.status == .readyToPlay { self.ready = true; self.seek(self.position) }
                    }
                }
            } catch { if !Task.isCancelled { failure(error.localizedDescription) } }
        }
    }
}

private struct Edit {
    let shots: [Shot]
    let index: Int
    let script: String
}
private struct Project: Codable {
    struct Segment: Codable {
        let title: String
        let path: String
        let start, duration: Double
    }
    let sources: [String]
    let script: String
    let seconds: Int
    let segments: [Segment]
}

@MainActor final class Studio: ObservableObject {
    let playback = Playback()
    private let home = Bundle.main.resourceURL!
    private lazy var director = Director(home)
    static let example = "山谷里的瀑布\n草地上的棕熊\n水鸟和幼鸟\n夕阳下的海滩\n夜空中的极光"
    @Published var reels: [Reel] = []
    @Published var script = ""
    @Published var seconds = 3
    @Published var shots: [Shot] = []
    @Published var selected = 0
    @Published var example = false
    @Published var message: String?
    @Published var status = ""
    @Published var fraction = 0.0
    @Published var exported: URL?
    @Published var canUndo = false
    @Published var viewing: URL?
    private var job: Task<Void,Never>?
    private var history = [Edit]()
    private var hasStarted = false
    private var operationID = UUID()
    var busy: Bool { !status.isEmpty }
    var current: Shot? { shots.indices.contains(selected) ? shots[selected] : nil }
    var length: Double { shots.reduce(0) { $0+$1.take.duration } }
    var orientation: String { shots.first?.take.reel.portrait == true ? "9∶16" : "16∶9" }
    var scriptLines: [String] { Director.lines(script) }

    init() {
        playback.current = { [weak self] time in
            guard let self, !self.shots.isEmpty, self.viewing == nil else { return }
            var end = 0.0
            for (i,shot) in self.shots.enumerated() {
                end += shot.take.duration
                if time < end - 0.00001 || i == self.shots.count-1 {
                    if i != self.selected { self.selected = i }
                    break
                }
            }
        }
        playback.failure = { [weak self] text in self?.message = text }
    }
    func begin() { if !hasStarted { hasStarted = true; showExample() } }

    private func run(_ label: String, _ task: @escaping @MainActor (UUID) async throws -> Void) {
        guard !busy else { return }
        playback.pause(); exported = nil; fraction = 0; status = label
        let id = UUID(); operationID = id
        job = Task {
            defer { if id == operationID { status = ""; job = nil; operationID = UUID() } }
            do { try await task(id) }
            catch { if !Task.isCancelled && !(error is CancellationError) { message = error.localizedDescription } }
        }
    }
    func cancel() { job?.cancel() }
    private func reset() { history.removeAll(); canUndo = false; selected = 0; viewing = nil }
    private func remember() {
        history.append(Edit(shots:shots,index:selected,script:script))
        if history.count > 20 { history.removeFirst() }
        canUndo = true; exported = nil
    }
    func undo() {
        guard !busy, let previous = history.popLast() else { return }
        canUndo = !history.isEmpty
        script = previous.script; shots = previous.shots; selected = previous.index
        refresh()
    }

    func showExample() {
        guard permitReplacement() else { return }
        run("正在匹配示例分镜") { [self] _ in
            let url = home.appendingPathComponent("Journey.mp4")
            let samples = try PropertyListDecoder().decode([Sample].self,from:Data(contentsOf:home.appendingPathComponent("Journey.index")))
            guard !samples.isEmpty else { throw Issue("缺少示例索引。") }
            let reel = Reel(url:url,start:0,end:56,samples:samples,portrait:false)
            let montage = try await director.make(Director.lines(Self.example),reels:[reel],duration:3)
            try Task.checkCancellation()
            reset(); example = true; reels = [reel]; script = Self.example; seconds = 3
            shots = montage; refresh()
        }
    }
    private func permitReplacement() -> Bool {
        if busy { return false }
        if example || reels.isEmpty { return true }
        playback.pause()
        let dialog = NSAlert()
        dialog.messageText = "替换当前剪辑？"
        dialog.informativeText = "未保存的调整将丢失。可以先在「文件」菜单中保存工程。"
        dialog.addButton(withTitle:"取消"); dialog.addButton(withTitle:"替换")
        return dialog.runModal() == .alertSecondButtonReturn
    }

    func choose() {
        guard !busy else { return }
        playback.pause()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        panel.prompt = "导入"
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func add(_ urls: [URL]) {
        guard !busy else { return }
        var known = Set(example ? [] : reels.map(\.url))
        let fresh = urls.filter { $0.isFileURL && known.insert($0).inserted }
        guard !fresh.isEmpty else { message = "这些视频已在素材中。"; return }
        run("正在分析视频") { [self] id in
            let incoming = try await read(fresh,id:id)
            guard !incoming.isEmpty else { return }
            if example {
                reset(); shots = []; reels = []; example = false
                if script == Self.example { script = "" }
            }
            reels += incoming
            if shots.isEmpty { watch(incoming[0]) }
        }
    }
    private func read(_ urls: [URL], id: UUID) async throws -> [Reel] {
        var loaded = [Reel](), errors = [String]()
        for (i,url) in urls.enumerated() {
            try Task.checkCancellation()
            status = "分析 \(i+1)/\(urls.count)  ·  \(url.lastPathComponent)"
            do {
                let r = try await director.index(url) { [weak self] part in
                    Task { @MainActor in
                        if self?.operationID == id { self?.fraction = (Double(i)+part)/Double(urls.count) }
                    }
                }
                loaded.append(r)
            } catch { errors.append("\(url.lastPathComponent)  ·  \(error.localizedDescription)") }
        }
        try Task.checkCancellation()
        if !errors.isEmpty { message = errors.prefix(4).joined(separator:"\n") }
        return loaded
    }
    func remove(_ reel: Reel) {
        if shots.contains(where: { $0.take.reel.id == reel.id }) {
            let alert = NSAlert()
            alert.messageText = "从工程移除「\(reel.url.lastPathComponent)」？"
            alert.informativeText = "时间线上使用这份素材的镜头会一起移除。原文件会保留。"
            alert.addButton(withTitle:"取消"); alert.addButton(withTitle:"移除")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        let old = shots.count
        reset()
        reels.removeAll { $0.id == reel.id }
        shots.removeAll { $0.take.reel.id == reel.id }
        for i in shots.indices { shots[i].alternatives.removeAll { $0.reel.id == reel.id } }
        if old != shots.count && !shots.isEmpty { syncScript() }
        refresh()
    }
    func make() {
        let lines = scriptLines
        let list = reels, span = Double(seconds)
        run("正在按分镜选择画面") { [self] _ in
            let new = try await director.make(lines,reels:list,duration:span)
            try Task.checkCancellation()
            remember(); shots = new; selected = 0; refresh()
        }
    }
    private func syncScript() { script = shots.map(\.caption).joined(separator:"\n") }
    private func offset(_ i: Int) -> Double { shots.prefix(i).reduce(0) { $0 + $1.take.duration } }
    func refresh() {
        if shots.isEmpty, let first = reels.first { watch(first); return }
        viewing = nil
        playback.display(shots.map { $0.take.part }, original:nil, at:offset(selected))
    }
    func watch(_ reel: Reel) {
        viewing = reel.id
        playback.display([],original:reel,at:reel.start)
    }
    func select(_ index: Int) {
        guard shots.indices.contains(index) else { return }
        playback.pause()
        selected = index
        if viewing != nil { refresh() } else { playback.seek(offset(index)) }
    }
    func shift(_ delta: Int) {
        let next = selected+delta
        guard shots.indices.contains(next) else { return }
        remember()
        let sync = scriptLines == shots.map(\.caption)
        shots.swapAt(selected,next); selected = next
        if sync { syncScript() }
        refresh()
    }
    func discard() {
        guard current != nil else { return }
        remember()
        let sync = scriptLines == shots.map(\.caption)
        shots.remove(at:selected); selected = max(0,min(selected,shots.count-1))
        if sync && !shots.isEmpty { syncScript() }
        refresh()
    }
    func replace(with take: Take) {
        guard current != nil else { return }
        remember()
        shots[selected].take = take; shots[selected].weak = false
        refresh()
    }

    func export() {
        guard !busy, !shots.isEmpty else { return }
        playback.pause()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = example ? "自然之旅.mp4" : "拾镜粗剪.mp4"
        panel.prompt = "导出"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard !reels.contains(where: { $0.url.resolvingSymlinksInPath().standardizedFileURL == url.resolvingSymlinksInPath().standardizedFileURL }) else {
            message = "请另选保存位置，以免覆盖原素材。"; return
        }
        let parts = shots.map { $0.take.part }
        run("正在导出 MP4") { [self] id in
            try await CutRenderer.render(parts,to:url) { [weak self] value in
                Task { @MainActor in if self?.operationID == id { self?.fraction = value } }
            }
            exported = url
        }
    }
    func saveProject() {
        guard !busy, !reels.isEmpty else { return }
        playback.pause()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "拾镜工程.json"; panel.prompt = "保存工程"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let p = Project(sources:reels.map { $0.url.path },script:script,seconds:seconds,
                        segments:shots.map { .init(title:$0.caption,path:$0.take.reel.url.path,start:$0.take.start,duration:$0.take.duration) })
        do { try JSONEncoder().encode(p).write(to:url,options:.atomic) } catch { message = error.localizedDescription }
    }
    func openProject() {
        guard !busy else { return }
        playback.pause()
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, permitReplacement() else { return }
        run("正在打开工程") { [self] id in
            let project = try JSONDecoder().decode(Project.self,from:Data(contentsOf:url))
            let invalid = Issue("无法读取工程，请检查源文件和剪辑时间。")
            guard !project.sources.isEmpty, project.segments.count <= 80,
                  (1...10).contains(project.seconds), Set(project.sources).count == project.sources.count,
                  project.sources.allSatisfy({ $0.hasPrefix("/") }) else { throw invalid }
            let list = try await read(project.sources.map { URL(fileURLWithPath:$0) },id:id)
            guard list.count == project.sources.count else { return }
            var restored = [Shot]()
            for seg in project.segments {
                guard let reel = list.first(where:{ $0.url.path == seg.path }),
                      seg.start >= reel.start-0.001, seg.duration > 0, seg.start+seg.duration <= reel.end+0.001 else { throw invalid }
                let take = Take(reel:reel,start:seg.start,duration:seg.duration)
                let alternatives = try await director.make([seg.title],reels:list,duration:seg.duration)[0].alternatives
                restored.append(Shot(caption:seg.title,take:take,alternatives:alternatives,weak:false))
            }
            try Task.checkCancellation()
            reset(); example = false; reels = list; script = project.script; seconds = project.seconds
            shots = restored; refresh()
        }
    }
}
