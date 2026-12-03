import AppKit
import AVFoundation
import SwiftUI

private struct OpenProfessionalKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var openProfessional: (() -> Void)? {
        get { self[OpenProfessionalKey.self] }
        set { self[OpenProfessionalKey.self] = newValue }
    }
}

struct WorkbenchView: View {
    static let homeWidth: CGFloat = 528
    static let homeHeight: CGFloat = 420
    static let proWidth: CGFloat = 616
    static let proHeight: CGFloat = 648

    @ObservedObject var studio: Studio
    @Binding var finish: DeckFinish
    @State private var professional: Bool
    @State private var hoveringFile = false

    init(studio: Studio, showProfessional: Bool = false, finish: Binding<DeckFinish> = .constant(.initial)) {
        self.studio = studio
        _finish = finish
        _professional = State(initialValue: showProfessional)
    }

    var body: some View {
        Group {
            if professional {
                ProPage(studio: studio, finish: $finish) { professional = false }
                    .frame(width: Self.proWidth, height: Self.proHeight)
            } else {
                HomePanel(studio: studio, hover: $hoveringFile, finish: $finish) { professional = true }
                    .frame(width: Self.homeWidth, height: Self.homeHeight)
                    .dropDestination(for: URL.self) { files, _ in
                        guard !studio.working, files.count == 1, let file = files.first, file.isFileURL else { return false }
                        studio.openVideo(file)
                        return true
                    } isTargeted: { hoveringFile = $0 }
            }
        }
        .background(DeckShell(usesWindowMaterial: true))
        .foregroundStyle(deckInk)
        .tint(deckAmber)
        .environment(\.deckFinish, finish)
        .preferredColorScheme(.dark)
        .focusedSceneValue(\.openProfessional, { professional.toggle() })
    }
}

private struct HomePanel: View {
    @ObservedObject var studio: Studio
    @Binding var hover: Bool
    @Binding var finish: DeckFinish
    @Environment(\.openWindow) private var openWindow
    @State private var showBriefOptions = false
    @State private var showRevision = false
    @State private var showOptimizeConfirm = false
    let openProfessional: () -> Void

    private var rewritePresented: Binding<Bool> {
        Binding(get: { studio.pendingRewrite != nil },
                set: { if !$0 { studio.discardRewrite() } })
    }

    private var inputText: Binding<String> {
        Binding(get: { studio.editablePrompt }, set: { studio.editablePrompt = $0 })
    }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Text("配乐台")
                    .font(.system(size: 17, weight: .bold)).tracking(1.8)
                    .foregroundStyle(finish.palette.nameplateInk)
                Spacer()
                SettingsLink { Label("云端 API", systemImage: "link") }
                    .buttonStyle(TextKey())
                    .fixedSize()
                    .accessibilityIdentifier("cloud-settings")
                FinishMenu(selection: $finish)
                ChoiceBar(selection: studio.mode, choices: InputMode.allCases, name: \.rawValue) { studio.setMode($0) }
                    .frame(width: 150).disabled(studio.working)
            }
            CassetteChamber(studio: studio, highlighted: hover)
                .aspectRatio(2.74, contentMode: .fit)
            PlayerDisplay(studio: studio)
            input
            transport
        }
        .padding(.horizontal, 15).padding(.vertical, 12)
        .frame(maxHeight: .infinity, alignment: .center)
        .sheet(isPresented: $showOptimizeConfirm) { optimizeSheet }
        .sheet(isPresented: rewritePresented) { rewriteSheet }
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(studio.mode == .text ? "配乐说明" : "画面要素")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(deckMuted)
                TextField(studio.mode == .text ? "例如：雨后散步，轻吉他，适合旁白" : "导入视频后可编辑",
                          text: inputText)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(deckInk)
                    .accessibilityLabel(studio.mode == .text ? "一句话配乐提示词" : "修改已提取的画面要素")
                    .accessibilityIdentifier("music-brief")
                    .disabled(studio.working || (studio.mode == .video && studio.videoAnalysis == nil))
                    .onSubmit { if studio.canGenerate { studio.create() } }
                Button {
                    if Studio.hasClaudeKey {
                        showOptimizeConfirm = true
                    } else {
                        studio.refinePrompt(studio.editablePrompt, preview: true, allowLocalFallback: true)
                    }
                } label: {
                    Image(systemName: studio.polishing ? "ellipsis.circle" : "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(studio.polishing ? deckMuted : deckAmber)
                }
                .buttonStyle(.plain)
                .disabled(studio.polishing || studio.working || studio.editablePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || studio.editablePrompt.utf8.count > 4_000
                          || (studio.mode == .video && studio.videoAnalysis == nil))
                .accessibilityLabel("优化提示词")
                .accessibilityIdentifier("optimize-prompt")
                .help(Studio.hasClaudeKey ? "让 Claude 改写配乐说明，采用前可预览" : "用本机规则扩充配乐说明，不联网，采用前可预览")
            }
            .padding(.horizontal, 9).frame(height: 32).deckWell()
            HStack(spacing: 8) {
                if studio.editablePrompt.utf8.count > 4_000 {
                    Text("配乐说明太长，请缩短一些。")
                        .foregroundStyle(finish == .sage ? Color(red: 0.36, green: 0.09, blue: 0.06) : deckError)
                } else if studio.mode == .video, let video = studio.video, let report = studio.videoAnalysis {
                    Text(video.url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(video.url.lastPathComponent)
                    Spacer(minLength: 0)
                    Text("建议 \(report.suggestion.rawValue)").fixedSize()
                } else {
                    Text(studio.mode == .text ? "回车直接生成" : "导入视频后可生成配乐")
                }
            }
            .font(.system(size: 10)).foregroundStyle(finish.palette.nameplateInk).lineLimit(1)
            .frame(height: 13, alignment: .leading)
            .padding(.horizontal, 2)
        }
    }

    private var optimizeSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("使用 Claude 优化提示词？").font(.headline)
            Text("将把当前配乐说明发送至 Anthropic，按你的账户费率计费。视频和音轨留在本机。改写结果先预览，由你决定是否采用。")
                .foregroundStyle(deckMuted).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(studio.editablePrompt)
                    .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }.frame(maxHeight: 120).deckWell()
            HStack {
                Spacer()
                Button("取消") { showOptimizeConfirm = false }.keyboardShortcut(.cancelAction)
                Button("发送并优化") {
                    showOptimizeConfirm = false
                    studio.refinePrompt(studio.editablePrompt, preview: true)
                }
                .buttonStyle(KeyFace(emphasis: true, small: true))
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("optimize-send")
            }
        }.padding(18).frame(width: 400).deckSheet()
    }

    private var rewriteSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Claude 改写建议").font(.headline)
            ScrollView {
                Text(studio.pendingRewrite ?? "")
                    .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }.frame(maxHeight: 160).deckWell()
            Text("采用后会替换输入框中的内容，仍可继续编辑。原提示词不会被保留。")
                .font(.caption).foregroundStyle(deckMuted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("放弃", action: studio.discardRewrite).keyboardShortcut(.cancelAction)
                Button("采用提示词", action: studio.acceptRewrite)
                    .buttonStyle(KeyFace(emphasis: true, small: true))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("optimize-accept")
            }
        }.padding(18).frame(width: 420).deckSheet()
    }

    private var transport: some View {
        HStack(spacing: 4) {
            key(studio.working ? "取消" : studio.canRetryGeneration ? "重试" : "生成",
                studio.working ? "stop.fill" : "circle.fill", emphasis: true) {
                if studio.working { studio.cancel() }
                else if studio.canRetryGeneration { studio.retryGeneration() }
                else if studio.mode == .text { showBriefOptions = true }
                else { studio.create() }
            }
            .disabled(!studio.working && !studio.canGenerate && !studio.canRetryGeneration)
            .accessibilityLabel(studio.working ? "取消当前操作" : studio.canRetryGeneration ? "重试生成" : "生成 BGM")
            .keyboardShortcut(.return, modifiers: [.command])
            .popover(isPresented: $showBriefOptions, arrowEdge: .bottom) {
                BriefOptionsPanel(studio: studio, redo: false) { _, style in
                    showBriefOptions = false
                    studio.create(styleChoice: style)
                }
            }
            if studio.mode == .video {
                key(studio.playing ? "暂停" : "试听", studio.playing ? "pause.fill" : "play.fill", action: studio.togglePlay)
                    .disabled(studio.take == nil && studio.video == nil)
                    .accessibilityLabel(studio.playing ? "暂停试听" : "播放试听")
            }
            key("重做", "arrow.clockwise") {
                if studio.mode == .text { showRevision = true }
                else { studio.regenerate() }
            }
            .disabled(studio.mode == .text
                      ? (!studio.hasBriefResult || (!studio.canGenerate && !studio.canRedrawCover))
                      : (!studio.canGenerate || studio.take == nil))
            .accessibilityLabel("重新生成")
            .popover(isPresented: $showRevision, arrowEdge: .bottom) {
                BriefOptionsPanel(studio: studio, redo: true) { revision, style in
                    showRevision = false
                    studio.reworkBrief(revision, style: style)
                }
            }
            if studio.mode == .video {
                key("上一版", "backward.end.fill", action: studio.previousTake)
                    .disabled(studio.history.takes.count < 2 || studio.working)
            }
            key("专业", "slider.horizontal.3", action: openProfessional)
                .accessibilityLabel("专业调整")
            if studio.mode == .video {
                key("曲库", "music.note.list") { openWindow(id: "trends") }
                    .accessibilityLabel("热门追踪与免费曲库")
            }
        }
        .padding(5)
        .deckWell(Color.black.opacity(0.80), radius: 7)
    }

    private func key(_ name: String, _ icon: String, emphasis: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if emphasis && finish == .black {
                        Image(systemName: icon).foregroundStyle(deckAmber)
                    } else {
                        Image(systemName: icon)
                    }
                }.font(.system(size: 13, weight: .semibold)).accessibilityHidden(true)
                Text(name).lineLimit(1)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(KeyFace(emphasis: emphasis, transport: true))
            .accessibilityIdentifier("transport-\(name)")
    }
}

private struct CassetteChamber: View {
    @ObservedObject var studio: Studio
    @Environment(\.deckFinish) private var finish
    let highlighted: Bool

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            ZStack(alignment: .topLeading) {
                if let artwork = DeckArtwork.chamber(finish) {
                    Image(nsImage: artwork).resizable()
                        .frame(width: width, height: height)
                        .accessibilityHidden(true)
                }
                if studio.mode == .text && studio.hasBriefResult {
                    cassetteLabel(in: geometry.size) { briefAperture }
                } else if studio.video == nil || studio.mode == .text {
                    cassetteLabel(in: geometry.size) { emptyTray }
                } else {
                    cassetteLabel(in: geometry.size) { aperture }
                    Button("换片", action: studio.chooseVideo)
                        .buttonStyle(KeyFace(small: true)).disabled(studio.working)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, 16).padding(.bottom, 12)
                }
            }
            .clipped()
            .deckWell(.black, radius: 10)
            .overlay {
                if highlighted {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(deckAmber, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func cassetteLabel<Content: View>(in size: CGSize, @ViewBuilder content: () -> Content) -> some View {
        let frame = CassetteLabelMask.frame(in: size)
        return content()
            .frame(width: frame.width, height: frame.height)
            .clipShape(CassetteLabelMask())
            .position(x: frame.midX, y: frame.midY)
    }

    @ViewBuilder
    private var briefAperture: some View {
        if let cover = studio.currentBriefCover {
            Image(decorative: cover.image, scale: 1)
                .resizable().scaledToFill()
                .accessibilityLabel("磁带封签配图")
        } else {
            Text("配图待补 · 可继续试听")
                .font(.system(size: 11)).foregroundStyle(deckMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
        }
    }

    private var emptyTray: some View {
        VStack(spacing: 3) {
            Image(systemName: studio.mode == .video ? "film" : "waveform")
                .font(.system(size: 15, weight: .light)).foregroundStyle(deckAmber)
                .accessibilityHidden(true)
            Text(studio.openingVideo ? "正在读取视频" : studio.mode == .video ? "拖入或选择视频" : "一句话配乐")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(deckInk)
            if studio.mode == .video && !studio.openingVideo {
                HStack(spacing: 6) {
                    if studio.analysisURL != nil {
                        Button("重试解析", action: studio.retryVideo).buttonStyle(KeyFace(small: true))
                    }
                    Button(studio.analysisURL == nil ? "选择视频" : "换片", action: studio.chooseVideo)
                        .buttonStyle(KeyFace(small: true))
                        .accessibilityIdentifier("select-video")
                }
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.088, green: 0.079, blue: 0.067))
    }

    private var aperture: some View {
        ZStack {
            Color.black
            if studio.playing {
                VideoSurface(player: studio.player)
            } else if let cover = studio.videoCover {
                Image(decorative: cover, scale: 1).resizable().scaledToFit()
            } else if let source = studio.video {
                Text(source.url.lastPathComponent).font(.caption)
                    .lineLimit(1).truncationMode(.middle).padding(.horizontal, 8)
            }
        }
        .accessibilityLabel("磁带封签中的视频画面")
    }
}

struct CassetteLabelMask: Shape {
    // All three finishes share the same label opening on the 1110 × 405 artwork.
    private static let opening = CGRect(x: 111, y: 75, width: 887, height: 159)

    static func frame(in size: CGSize) -> CGRect {
        opening.applying(CGAffineTransform(scaleX: size.width / 1110, y: size.height / 405))
    }

    func path(in rect: CGRect) -> Path {
        let opening = Self.opening
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - opening.minX) / opening.width * rect.width,
                    y: rect.minY + (y - opening.minY) / opening.height * rect.height)
        }
        var path = Path()
        path.move(to: point(129, 75))
        path.addLine(to: point(980, 75))
        path.addQuadCurve(to: point(998, 93), control: point(998, 75))
        path.addLine(to: point(998, 216))
        path.addQuadCurve(to: point(980, 234), control: point(998, 234))
        path.addLine(to: point(826, 234))
        path.addCurve(to: point(769, 204), control1: point(811, 215), control2: point(793, 204))
        path.addQuadCurve(to: point(732, 212), control: point(750, 204))
        path.addLine(to: point(377, 212))
        path.addQuadCurve(to: point(338, 204), control: point(357, 204))
        path.addCurve(to: point(280, 234), control1: point(315, 204), control2: point(295, 215))
        path.addLine(to: point(129, 234))
        path.addQuadCurve(to: point(111, 216), control: point(111, 234))
        path.addLine(to: point(111, 93))
        path.addQuadCurve(to: point(129, 75), control: point(111, 75))
        path.closeSubpath()
        return path
    }
}

private struct PlayerDisplay: View {
    @ObservedObject var studio: Studio
    @State private var showingCover = false

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                StatusLine(studio: studio)
                if studio.keptPreviousAudio {
                    Text("上一版").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(deckError).fixedSize()
                }
                if let seconds = studio.take?.duration ?? studio.video?.seconds {
                    Text(clock(seconds)).font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(deckAmber).fixedSize()
                }
                if studio.mode == .video {
                    videoStyleMenu
                } else if studio.hasBriefResult {
                    if let artwork = studio.currentBriefCover {
                        Button { showingCover = true } label: {
                            Label("配图", systemImage: "photo")
                        }
                        .buttonStyle(KeyFace(small: true))
                        .accessibilityIdentifier("cover-preview")
                        .help("查看完整配图")
                        .popover(isPresented: $showingCover) {
                            Image(decorative: artwork.image, scale: 1)
                                .resizable().scaledToFit()
                                .frame(width: 436)
                                .padding(10).deckSheet()
                                .accessibilityLabel("完整配图")
                        }
                    }
                    Button(action: studio.togglePlay) {
                        Image(systemName: studio.playing ? "pause.fill" : "play.fill")
                    }
                    .buttonStyle(KeyFace(small: true))
                    .accessibilityLabel(studio.playing ? "暂停试听" : "播放试听")
                }
                if studio.take != nil {
                    Menu {
                        Button("保存音乐 WAV", action: studio.exportTake)
                        if studio.mode == .text, studio.currentBriefCover != nil {
                            Button("保存配图 PNG", action: studio.exportCover)
                        }
                    } label: {
                        Label("保存", systemImage: "arrow.down.to.line").labelStyle(.iconOnly)
                    }
                    .fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .accessibilityLabel("保存结果").accessibilityIdentifier("save-result")
                    .disabled(studio.working)
                }
            }
            ProgressStrip(phase: studio.phase, progress: studio.progress)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .deckWell(deckDisplay, radius: 6)
    }

    private var videoStyleMenu: some View {
        Menu {
                    MusicStyleItems(presets: studio.presets, automatic: false, choose: studio.selectMusicStyle)
                } label: {
                    Label {
                        Text((studio.presetModified ? "• " : "") + studio.baselineName).lineLimit(1)
                    } icon: {
                        Image(systemName: "chevron.down")
                    }
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(deckAmber)
                    .padding(.horizontal, 6).frame(height: 23)
                    .deckWell(Color.white.opacity(0.07), radius: 4)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(maxWidth: 135).accessibilityLabel("切换风格预设")
                .help(studio.baselineName).disabled(studio.working)
    }
}

struct StatusLine: View {
    @ObservedObject var studio: Studio

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color)
                .frame(width: 5, height: 5)
                .shadow(color: color.opacity(studio.phase == .idle ? 0 : 0.65), radius: 3)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                .lineLimit(2).layoutPriority(1)
            Spacer(minLength: 0)
            if studio.working, let fraction = studio.progress {
                Text("\(Int(min(1, max(0, fraction)) * 100))%")
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(deckAmber)
            }
            switch studio.cloudFailure {
            case .missingKey, .http(401):
                SettingsLink { Text(studio.cloudFailure == .missingKey ? "连接 Stability" : "更换密钥") }
                    .buttonStyle(TextKey()).fixedSize()
                    .accessibilityIdentifier("connect-cloud")
            case .http(402):
                Link("查看余额", destination: StabilityMedia.creditsPage)
                    .buttonStyle(TextKey()).fixedSize()
                    .accessibilityIdentifier("stability-balance-link")
            default:
                EmptyView()
            }
        }.frame(minHeight: 23, alignment: .leading)
    }

    private var title: String {
        switch studio.phase {
        case .idle: return studio.mode == .text ? "输入一句配乐描述" : "等待视频"
        case .analysing: return "正在解析视频"
        case .generating: return studio.generationLabel
        case .ready: return "可以生成配乐"
        case .success: return studio.notice?.hasPrefix("已保存") == true ? "已保存" : "配乐已就绪"
        case .failed: return studio.failureSummary
        case .cancelled: return "已取消"
        }
    }

    private var color: Color {
        switch studio.phase {
        case .failed: deckError
        case .cancelled, .idle: deckMuted
        default: deckAmber
        }
    }
}

private struct ProgressStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var phase: StudioPhase
    var progress: Double?

    var body: some View {
        if phase == .analysing || phase == .generating {
            if let progress {
                GeometryReader { proxy in
                    Capsule().fill(.white.opacity(0.15))
                        .overlay(alignment: .leading) {
                            Capsule().fill(deckAmber).frame(width: proxy.size.width * min(1, max(0, progress)))
                        }
                }.frame(height: 3)
                    .accessibilityLabel("操作进度").accessibilityValue("\(Int(progress * 100))%")
            } else if reduceMotion {
                Capsule().fill(deckAmber.opacity(0.28)).frame(height: 3)
                    .accessibilityLabel("进行中，进度暂未确定")
            } else {
                ProgressView().progressViewStyle(.linear).scaleEffect(x: 1, y: 0.55)
                    .frame(height: 3).accessibilityLabel("操作进度暂未确定")
            }
        } else {
            Capsule().fill(.white.opacity(0.09)).frame(height: 3).accessibilityHidden(true)
        }
    }
}

struct ChoiceBar<Value: Hashable>: View {
    @Environment(\.deckFinish) private var finish
    var selection: Value
    var choices: [Value]
    var name: KeyPath<Value, String>
    var select: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.self) { option in
                Button { select(option) } label: {
                    Text(option[keyPath: name]).lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(KeyFace(small: true, selected: selection == option, recessed: true))
                .accessibilityAddTraits(selection == option ? .isSelected : [])
                .accessibilityIdentifier("mode-\(option[keyPath: name])")
            }
        }.padding(2).deckWell(finish.palette.tray, radius: 5)
    }
}

struct KeyFace: ButtonStyle {
    @Environment(\.deckFinish) private var finish
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var emphasis = false
    var small = false
    var transport = false
    var selected = false
    var recessed = false

    func makeBody(configuration: Configuration) -> some View {
        let palette = finish.palette
        let down = configuration.isPressed || selected
        let colors = emphasis ? palette.recordKey : palette.key
        let flat = recessed && !selected && !configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: transport ? 4 : 5)
        let ledge: CGFloat = down ? 1 : 3
        return configuration.label
            .font(.system(size: small ? 11 : 12, weight: .semibold))
            .foregroundStyle(flat ? deckMuted : emphasis ? palette.recordInk : palette.keyInk)
            .padding(.horizontal, transport ? 3 : small ? 7 : 9)
            .frame(height: transport ? 47 : small ? 24 : 32)
            .padding(.bottom, flat ? 0 : ledge)
            .background {
                if !flat {
                    shape.fill(palette.keyFoot)
                    shape.fill(LinearGradient(colors: configuration.isPressed ? Array(colors.reversed()) : colors,
                                              startPoint: .top, endPoint: .bottom))
                        .overlay(alignment: .top) {
                            RoundedRectangle(cornerRadius: 1).fill(palette.keyEdge.opacity(configuration.isPressed ? 0.2 : 0.7))
                                .frame(height: 1).padding(.horizontal, 3).padding(.top, 1)
                        }
                        .overlay(shape.strokeBorder(palette.keyEdge.opacity(0.42)))
                        .padding(.bottom, ledge)
                }
            }
            .frame(height: transport ? 50 : small ? 27 : 35)
            .contentShape(shape)
            .shadow(color: .black.opacity(flat || down ? 0 : 0.52), radius: 2, y: 2)
            .offset(y: configuration.isPressed && !reduceMotion ? 1 : 0)
            .opacity(enabled ? 1 : 0.49)
    }
}

struct TextKey: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium)).foregroundStyle(deckAmber)
            .opacity(enabled ? (configuration.isPressed ? 0.66 : 1) : 0.48)
            .padding(.horizontal, 3).frame(minHeight: 23)
    }
}

func clock(_ seconds: Double) -> String {
    let count = Int(seconds)
    return String(format: "%02d:%02d", count / 60, count % 60)
}

struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let surface = AVPlayerLayer(player: player)
        surface.videoGravity = .resizeAspect
        surface.backgroundColor = NSColor.black.cgColor
        view.layer = surface
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let surface = view.layer as? AVPlayerLayer, surface.player !== player else { return }
        surface.player = player
    }
}
