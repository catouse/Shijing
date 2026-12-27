import SwiftUI
import AVKit
import UniformTypeIdentifiers

private let lime = Color(red:0.839,green:0.98,blue:0.412)
private let base = Color(red:0.098,green:0.102,blue:0.106)
private let deep = Color(red:0.055,green:0.059,blue:0.064)
private let line = Color.white.opacity(0.105)
private let dim = Color(white:0.67)

private struct ButtonSurface: ButtonStyle {
    var primary = false
    var quiet = false
    var h: CGFloat = 30
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        let hot = configuration.isPressed || hover
        configuration.label
            .font(.system(size:13,weight:primary ? .semibold : .medium))
            .padding(.horizontal,quiet ? 7 : 13).frame(height:h)
            .foregroundStyle(primary ? Color.black : Color.white.opacity(hot ? 1:0.89))
            .background(primary ? lime.opacity(hot ? 0.85:1) : Color.white.opacity(hot ? 0.15:(quiet ? 0:0.085)),
                        in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.7:1):0.36)
            .onHover { hover = $0 }
    }
}
private struct Tool: View {
    let name: String
    let symbol: String
    var visible = false
    var action: ()->Void
    init(_ name: String,_ symbol: String,_ visible: Bool = false, action: @escaping ()->Void) {
        self.name = name; self.symbol = symbol; self.visible = visible; self.action = action
    }
    var body: some View {
        Button(action:action) {
            HStack(spacing:6) {
                Image(systemName:symbol).frame(width:16)
                if visible { Text(name) }
            }
        }.buttonStyle(ButtonSurface(quiet:!visible)).accessibilityLabel(name).help(name)
    }
}

private struct Thumb: View {
    let sample: Sample
    var body: some View {
        GeometryReader { g in
            if let image = NSImage(data:sample.jpeg) {
                Image(nsImage:image).resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped()
            }
        }.background(deep)
    }
}
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    final class Surface: NSView {
        let video = AVPlayerLayer()
        override init(frame r:NSRect) {
            super.init(frame:r)
            wantsLayer = true
            video.videoGravity = .resizeAspect
            layer?.addSublayer(video)
        }
        required init?(coder:NSCoder) { fatalError() }
        override func layout() {
            super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true)
            video.frame = bounds
            CATransaction.commit()
        }
    }
    func makeNSView(context:Context)->Surface {
        let view = Surface(frame:.zero); view.video.player = player; return view
    }
    func updateNSView(_ view: Surface, context:Context) { if view.video.player != player { view.video.player = player } }
}

private struct Transport: View {
    @ObservedObject var studio: Studio
    @ObservedObject var clock: Playback
    @State private var mute = false
    var body: some View {
        VStack(spacing:5) {
            GeometryReader { g in
                let w = g.size.width
                let x = min(1, max(0,clock.position / max(clock.duration,0.001))) * w
                ZStack(alignment:.leading) {
                    Capsule().fill(Color.white.opacity(0.2)).frame(height:4)
                    Capsule().fill(lime).frame(width:x,height:4)
                    if studio.viewing == nil && studio.length > 0 {
                        ForEach(studio.shots.indices.dropFirst(), id:\.self) { i in
                            let part = studio.shots.prefix(i).reduce(0) { $0+$1.take.duration }
                            Rectangle().fill(deep).frame(width:2,height:5).offset(x:w*part/studio.length)
                        }
                    }
                    Circle().fill(Color.white).frame(width:10,height:10).offset(x:x-5)
                }
                .frame(width:w,height:18,alignment:.leading).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { value in
                    clock.pause(); clock.seek(max(0,min(1,value.location.x/max(1,w))) * clock.duration)
                })
            }.frame(height:18)
            ZStack {
                HStack(spacing:8) {
                    Text(timecode(clock.position,precise:true)).foregroundStyle(.white)
                    Text("/").foregroundStyle(.tertiary)
                    Text(timecode(clock.duration,precise:true)).foregroundStyle(dim)
                    Spacer()
                    if studio.viewing != nil && !studio.shots.isEmpty {
                        Tool("回到成片","arrow.uturn.backward",true) { studio.refresh() }
                    } else {
                        if let shot = studio.current, studio.viewing == nil {
                            Text("原片 " + timecode(shot.take.start,precise:true))
                                .foregroundStyle(dim).help(shot.take.reel.url.lastPathComponent)
                        } else {
                            Text("原片").foregroundStyle(dim)
                        }
                    }
                    Tool(mute ? "开启声音":"静音",mute ? "speaker.slash.fill":"speaker.wave.2.fill") {
                        mute.toggle(); clock.player.isMuted = mute
                    }
                }.font(.system(size:12,design:.monospaced))
                HStack(spacing:14) {
                    Tool("上一个镜头","backward.end.fill") { studio.select(studio.selected-1) }
                        .disabled(studio.selected < 1 || studio.viewing != nil)
                    Button(action:clock.toggle) {
                        Image(systemName:clock.isPlaying ? "pause.fill":"play.fill")
                            .font(.system(size:18)).frame(width:34,height:34)
                    }.buttonStyle(.plain).keyboardShortcut(.space,modifiers:[])
                     .help(clock.isPlaying ? "暂停（空格）":"播放（空格）")
                    Tool("下一个镜头","forward.end.fill") { studio.select(studio.selected+1) }
                        .disabled(studio.selected+1 >= studio.shots.count || studio.viewing != nil)
                }
            }
        }.disabled(!clock.ready)
    }
}

private struct Monitor: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(spacing:6) {
            if studio.reels.isEmpty {
                VStack(spacing:14) {
                    if !studio.busy {
                        Image(systemName:"film.stack").font(.system(size:34,weight:.light)).foregroundStyle(dim)
                        Text("把视频拖到这里").font(.system(size:16,weight:.medium))
                        Button("选择视频…",action:studio.choose).buttonStyle(ButtonSurface())
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                PlayerSurface(player:studio.playback.player)
                    .frame(minWidth:0,maxWidth:.infinity,minHeight:0,maxHeight:.infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { studio.playback.toggle() }
                Transport(studio:studio,clock:studio.playback)
            }
        }.padding(.horizontal,24).padding(.top,18).padding(.bottom,10).background(deep)
    }
}

private struct Library: View {
    @ObservedObject var studio: Studio
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                Text("素材").font(.system(size:15,weight:.semibold))
                Text("\(studio.reels.count)").foregroundStyle(dim).font(.system(size:12))
                Spacer()
                Button(action:studio.choose) { Label("导入视频",systemImage:"plus") }
                    .buttonStyle(ButtonSurface(h:29))
            }.padding(.bottom,12)
            if studio.reels.isEmpty {
                Text("支持 MP4、MOV 等本机可播放的视频").foregroundStyle(dim).font(.caption)
            } else {
                ScrollView {
                    LazyVStack(spacing:8) {
                        ForEach(studio.reels) { reel in
                            HStack(spacing:10) {
                                Button { studio.watch(reel) } label: {
                                    HStack(spacing:10) {
                                        Thumb(sample:reel.samples[0]).frame(width:72,height:44)
                                            .clipShape(RoundedRectangle(cornerRadius:5))
                                        VStack(alignment:.leading,spacing:5) {
                                            Text(studio.example ? "自然之旅" : reel.url.lastPathComponent)
                                                .lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                                            Text(timecode(reel.length) + (studio.example ? "   ·   示例视频":""))
                                                .font(.system(size:11)).monospacedDigit().foregroundStyle(dim)
                                        }
                                        Spacer(minLength:0)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain).help("播放原片")
                                if studio.example {
                                    Tool("素材来源","info.circle") {
                                        if let url = Bundle.main.url(forResource:"Credits",withExtension:"txt") { NSWorkspace.shared.open(url) }
                                    }
                                } else {
                                    Tool("移除素材","xmark") { studio.remove(reel) }
                                }
                            }.frame(height:46)
                        }
                    }
                }.frame(height:min(138,CGFloat(studio.reels.count)*54-8))
            }
            Rectangle().fill(line).frame(height:1).padding(.vertical,19)
            HStack {
                Text("分镜脚本").font(.system(size:15,weight:.semibold))
                Spacer()
                Text("每行一个镜头").font(.system(size:12)).foregroundStyle(dim)
            }.padding(.bottom,12)
            ZStack(alignment:.topLeading) {
                RoundedRectangle(cornerRadius:9).fill(deep)
                if studio.script.isEmpty {
                    Text("例如\n穿过森林的小路\n路边的咖啡店\n落日下的海岸")
                        .foregroundStyle(Color(white:0.51)).padding(.horizontal,15).padding(.vertical,12)
                        .allowsHitTesting(false)
                }
                TextEditor(text:$studio.script)
                    .focused($typing)
                    .scrollContentBackground(.hidden).padding(.vertical,12).padding(.horizontal,10)
            }
            .font(.system(size:15)).lineSpacing(9)
            .overlay(RoundedRectangle(cornerRadius:9).stroke(typing ? lime.opacity(0.6):line,lineWidth:1))
            .frame(minHeight:90,maxHeight:.infinity)
            HStack {
                Text("每镜时长").foregroundStyle(dim)
                Picker("每镜时长",selection:$studio.seconds) {
                    ForEach(1...10,id:\.self) { t in Text("\(t) 秒").tag(t) }
                }.labelsHidden().frame(width:72)
                Spacer()
                Text("约 \(studio.scriptLines.count * studio.seconds) 秒")
                    .font(.system(size:12)).monospacedDigit().foregroundStyle(dim)
            }.padding(.vertical,15)
            Button { typing = false; studio.make() } label: {
                HStack(spacing:7) {
                    Image(systemName:"wand.and.stars")
                    Text("生成粗剪")
                }.frame(maxWidth:.infinity)
            }.buttonStyle(ButtonSurface(primary:true,h:39)).keyboardShortcut(.return,modifiers:.command)
                .disabled(studio.scriptLines.isEmpty || studio.reels.isEmpty)
        }.padding(20)
    }
}

private struct Trimmer: View {
    @State var draft: Take
    let apply: (Take) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var exact: CGImage?
    private func adjust(_ label: String, value: Binding<Double>, from: Double, to: Double, isLength: Bool) -> some View {
        HStack(spacing:11) {
            Text(label).foregroundStyle(dim)
            Slider(value:value,in:from...max(from+0.0001,to))
            Stepper(value:value,in:from...max(from,to),step:0.1) {
                Text(isLength ? String(format:"%.1f 秒",value.wrappedValue) : timecode(value.wrappedValue,precise:true))
                    .font(.system(size:12,design:.monospaced)).frame(minWidth:64,alignment:.trailing)
            }.fixedSize()
        }.disabled(to <= from)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Text("调整镜头").font(.headline); Spacer()
                Text(draft.reel.url.lastPathComponent).font(.caption).foregroundStyle(dim).lineLimit(1).truncationMode(.middle)
            }
            ZStack {
                Color.black
                if let exact {
                    Image(decorative:exact,scale:1).resizable().scaledToFit()
                } else {
                    Thumb(sample:draft.reel.nearest(draft.start))
                }
            }.frame(width:388,height:218).clipShape(RoundedRectangle(cornerRadius:6))
                .task(id:draft.start) {
                    let g = AVAssetImageGenerator(asset:AVURLAsset(url:draft.reel.url))
                    g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width:780,height:780)
                    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = CMTime(seconds:0.04,preferredTimescale:600)
                    do {
                        try await Task.sleep(for:.milliseconds(65))
                        let f = try await g.image(at:CMTime(seconds:draft.start,preferredTimescale:6000))
                        try Task.checkCancellation()
                        exact = f.image
                    } catch { if !Task.isCancelled { exact = nil } }
                }
            adjust("起点", value:$draft.start, from:draft.reel.start,to:draft.reel.end-draft.duration,isLength:false)
            adjust("时长", value:$draft.duration, from:min(0.3,draft.duration),to:min(30,draft.reel.end-draft.start),isLength:true)
            HStack {
                Text("结束于 " + timecode(draft.start+draft.duration,precise:true)).font(.caption).foregroundStyle(dim)
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(ButtonSurface(quiet:true))
                Button("应用") { dismiss(); apply(draft) }.buttonStyle(ButtonSurface(primary:true))
            }
        }.padding(20).tint(lime)
    }
}
private struct Options: View {
    let shot: Shot
    let apply: (Take)->Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("替换「\(shot.caption)」").font(.headline).lineLimit(1)
            ScrollView {
                LazyVGrid(columns:Array(repeating:GridItem(.fixed(158),spacing:12),count:3),spacing:12) {
                    ForEach(Array(shot.alternatives.enumerated()),id:\.offset) { _, candidate in
                        let take = candidate.resized(to:shot.take.duration)
                        let active = take.reel.id == shot.take.reel.id && abs(take.start-shot.take.start) < 0.01
                        Button {
                            dismiss(); apply(take)
                        } label: {
                            VStack(alignment:.leading,spacing:5) {
                                Thumb(sample:take.middle).frame(width:158,height:89)
                                    .clipShape(RoundedRectangle(cornerRadius:6))
                                    .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(active ? lime:.clear,lineWidth:2))
                                HStack {
                                    Text(take.reel.url.lastPathComponent).truncationMode(.middle)
                                    Spacer()
                                    Text(timecode(take.start,precise:true)).monospacedDigit()
                                }.frame(width:158).font(.caption).foregroundStyle(active ? lime:dim).lineLimit(1)
                            }
                        }.buttonStyle(.plain).help("从 \(timecode(take.start,precise:true)) 开始")
                    }
                }
            }.frame(height:CGFloat((shot.alternatives.count+2)/3)*122)
        }.padding(18).frame(width:542)
    }
}

private struct Timeline: View {
    @ObservedObject var studio: Studio
    @State private var trimming = false
    @State private var picking = false

    private var toolbar: some View {
        HStack(spacing:5) {
            Text("时间线").font(.system(size:15,weight:.semibold))
            if !studio.shots.isEmpty {
                Text("\(studio.shots.count) 个镜头  ·  \(timecode(studio.length,precise:true))  ·  \(studio.orientation)")
                    .font(.system(size:12)).monospacedDigit().foregroundStyle(dim).padding(.leading,6)
            }
            Spacer()
            Tool("撤销剪辑","arrow.uturn.backward") { studio.undo() }.disabled(!studio.canUndo)
            if let shot = studio.current {
                Divider().frame(height:16).padding(.horizontal,6)
                Tool("前移","chevron.left") { studio.shift(-1) }.disabled(studio.selected==0)
                Tool("后移","chevron.right") { studio.shift(1) }.disabled(studio.selected==studio.shots.count-1)
                Tool("换镜头","rectangle.2.swap",true) { studio.playback.pause(); picking = true }
                    .disabled(shot.alternatives.count < 2)
                    .popover(isPresented:$picking,arrowEdge:.top) { Options(shot:shot,apply:studio.replace) }
                Tool("调整","scissors",true) { studio.playback.pause(); trimming = true }
                    .popover(isPresented:$trimming,arrowEdge:.top) { Trimmer(draft:shot.take,apply:studio.replace) }
                Tool("移除镜头","trash") { studio.discard() }
            }
        }.frame(height:32)
    }

    private func tile(_ shot: Shot, at i:Int, width:CGFloat) -> some View {
        let active = i == studio.selected && studio.viewing == nil
        return Button { studio.select(i) } label: {
            VStack(alignment:.leading,spacing:7) {
                ZStack(alignment:.bottomLeading) {
                    Thumb(sample:shot.take.middle)
                    LinearGradient(colors:[.clear,.black.opacity(0.58)],startPoint:.center,endPoint:.bottom)
                    HStack {
                        Text(String(format:"%02d",i+1)).fontWeight(.bold)
                        Spacer()
                        if shot.weak { Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.yellow).help("可能不匹配或与其他镜头重叠，请检查画面。") }
                        Text(String(format:"%.1f s",shot.take.duration))
                    }.font(.system(size:11,design:.monospaced)).padding(.horizontal,9).padding(.vertical,7).foregroundStyle(.white)
                }.frame(width:width,height:90).clipShape(RoundedRectangle(cornerRadius:7))
                    .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(active ? lime:line,lineWidth:active ? 2:1))
                Text(shot.caption).font(.system(size:13,weight:active ? .semibold:.regular))
                    .foregroundStyle(active ? lime:.white.opacity(0.86)).lineLimit(1).padding(.horizontal,1)
            }.frame(width:width,alignment:.leading)
        }.buttonStyle(.plain).help("\(shot.take.reel.url.lastPathComponent)   \(timecode(shot.take.start,precise:true)) – \(timecode(shot.take.start+shot.take.duration,precise:true))")
    }
    var body: some View {
        VStack(spacing:12) {
            toolbar
            if studio.shots.isEmpty {
                Text("写好分镜脚本后，点击「生成粗剪」").font(.system(size:13)).foregroundStyle(dim)
                    .frame(maxWidth:.infinity).frame(height:76).background(deep,in:RoundedRectangle(cornerRadius:8))
            } else {
                GeometryReader { g in
                    let n = CGFloat(max(1,studio.shots.count))
                    let width = min(270,max(154,(g.size.width - (n-1)*10)/n))
                    ScrollViewReader { reader in
                        ScrollView(.horizontal,showsIndicators:false) {
                            HStack(alignment:.top,spacing:10) {
                                ForEach(Array(studio.shots.enumerated()),id:\.element.id) { i, shot in
                                    tile(shot,at:i,width:width)
                                }
                            }
                        }.onChange(of:studio.selected) { _,index in
                            guard studio.shots.indices.contains(index) else { return }
                            withAnimation(.easeOut(duration:0.14)) { reader.scrollTo(studio.shots[index].id,anchor:.center) }
                        }
                    }
                }.frame(height:116)
            }
        }.padding(.horizontal,20).padding(.top,12).padding(.bottom,18)
    }
}

struct Workspace: View {
    @ObservedObject var studio: Studio
    @State private var targeted = false
    private var header: some View {
        HStack(spacing:12) {
            Text("拾镜").font(.system(size:17,weight:.bold))
            Divider().frame(height:16)
            if studio.example {
                Text("自然之旅 · 示例").foregroundStyle(dim)
            } else if !studio.reels.isEmpty {
                Text(studio.reels[0].url.deletingPathExtension().lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(dim)
            }
            Spacer()
            if let url = studio.exported {
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                    Label("在访达中查看",systemImage:"checkmark.circle.fill").foregroundStyle(lime)
                }.buttonStyle(.plain)
            }
            Menu {
                Button("打开工程…",action:studio.openProject)
                Button("保存工程…",action:studio.saveProject).disabled(studio.reels.isEmpty)
                Divider()
                Button("载入示例",action:studio.showExample)
            } label: { Image(systemName:"ellipsis.circle").font(.system(size:16)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:25).help("工程")
            Button(action:studio.export) { Label("导出 MP4",systemImage:"square.and.arrow.up") }
                .buttonStyle(ButtonSurface(primary:true,h:32)).disabled(studio.shots.isEmpty)
        }.padding(.leading,85).padding(.trailing,20).frame(height:56)
            .background(WindowDragGestureSurface())
    }

    var body: some View {
        ZStack {
            base.ignoresSafeArea()
            VStack(spacing:0) {
                header
                Rectangle().fill(line).frame(height:1)
                GeometryReader { geo in
                    HStack(spacing:0) {
                        Library(studio:studio).frame(width:min(358,max(288,geo.size.width*0.267)))
                        Rectangle().fill(line).frame(width:1)
                        Monitor(studio:studio)
                    }
                }
                Rectangle().fill(line).frame(height:1)
                Timeline(studio:studio)
            }.ignoresSafeArea(.container,edges:.top).disabled(studio.busy)
            if targeted {
                RoundedRectangle(cornerRadius:14).strokeBorder(lime,lineWidth:3).background(lime.opacity(0.08))
                    .padding(5).allowsHitTesting(false)
            }
            if studio.busy {
                Color.black.opacity(0.46).ignoresSafeArea()
                VStack(alignment:.leading,spacing:16) {
                    HStack {
                        Text(studio.status).font(.headline).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if studio.fraction > 0 { Text("\(Int(studio.fraction*100))%").monospacedDigit().foregroundStyle(dim) }
                    }
                    ProgressView(value:studio.fraction > 0 ? studio.fraction:nil).progressViewStyle(.linear).tint(lime)
                    HStack { Spacer(); Button("取消",action:studio.cancel).buttonStyle(ButtonSurface()) }
                }.padding(22).frame(width:350).background(base,in:RoundedRectangle(cornerRadius:14))
                    .overlay(RoundedRectangle(cornerRadius:14).stroke(line))
            }
        }
        .frame(minWidth:925,minHeight:680)
        .preferredColorScheme(.dark)
        .tint(lime)
        .onAppear { studio.begin() }
        .onDisappear { studio.playback.pause() }
        .dropDestination(for:URL.self) { urls, _ in
            guard !studio.busy, !urls.isEmpty else { return false }
            studio.add(urls); return true
        } isTargeted: { targeted = $0 }
        .alert("拾镜",isPresented:Binding(get:{ studio.message != nil },set:{ if !$0 { studio.message = nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(studio.message ?? "") }
    }
}
private struct WindowDragGestureSurface: View {
    var body: some View { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
}

@main struct Shijing: App {
    @StateObject private var studio = Studio()
    var body: some Scene {
        Window("拾镜",id:"editor") { Workspace(studio:studio) }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width:1160,height:764)
            .windowResizability(.contentMinSize)
            .commands {
                CommandGroup(replacing:.newItem) {
                    Button("导入视频…",action:studio.choose).keyboardShortcut("i").disabled(studio.busy)
                    Button("打开工程…",action:studio.openProject).keyboardShortcut("o").disabled(studio.busy)
                    Button("保存工程…",action:studio.saveProject).keyboardShortcut("s").disabled(studio.busy || studio.reels.isEmpty)
                    Button("载入示例",action:studio.showExample).disabled(studio.busy)
                    Divider()
                    Button("导出 MP4…",action:studio.export).keyboardShortcut("e").disabled(studio.busy || studio.shots.isEmpty)
                }
                CommandMenu("剪辑") {
                    Button("撤销剪辑",action:studio.undo).keyboardShortcut("z",modifiers:[.command,.option]).disabled(!studio.canUndo || studio.busy)
                    Button("前移镜头") { studio.shift(-1) }.keyboardShortcut(.leftArrow,modifiers:.option)
                        .disabled(studio.selected<1 || studio.busy)
                    Button("后移镜头") { studio.shift(1) }.keyboardShortcut(.rightArrow,modifiers:.option)
                        .disabled(studio.selected+1 >= studio.shots.count || studio.busy)
                }
            }
    }
}
