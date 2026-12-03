import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

enum InputMode: String, CaseIterable {
    case text = "一句话"
    case video = "视频解析"
}

enum StudioPhase: String {
    case idle = "空闲"
    case analysing = "解析中"
    case generating = "生成中"
    case ready = "就绪"
    case success = "成功"
    case failed = "失败"
    case cancelled = "已取消"
}

@MainActor
final class Studio: ObservableObject {
    private struct BriefResult {
        var cover: BriefCover?
        let choice: BriefStyleChoice
    }

    private struct BriefArrangement {
        var request: MusicRequest
        let baseline: Recipe
        let name: String
        let choice: BriefStyleChoice
    }

    @Published var prompt = ""
    @Published var videoBrief = ""
    @Published var mode: InputMode = .text
    @Published var videoAnalysis: VideoAnalysis?
    @Published private(set) var phase: StudioPhase = .idle
    @Published private(set) var progress: Double?
    @Published private(set) var analysisURL: URL?
    @Published private(set) var presets: [UserPreset] = []
    @Published private(set) var baseline = Recipe(style: .warm)
    @Published private(set) var baselineName = Style.warm.rawValue
    @Published var style: Style = .warm
    @Published var bpm = 88
    @Published var seconds = 15
    @Published var seed = 42
    @Published var fixedSeed = false
    @Published var loop = false
    @Published var engine: RenderEngine = .cloud
    @Published var modelFolder: URL?
    @Published var history = TakeHistory()
    @Published var take: Take?
    @Published var video: VideoSource?
    @Published private(set) var videoCover: CGImage?
    @Published var videoStart = 0.0
    @Published var volume = 0.30
    @Published var busy = false
    @Published var openingVideo = false
    @Published var playing = false
    @Published var notice: String?
    @Published var isError = false
    @Published private(set) var generationLabel = "正在生成配乐"
    @Published private(set) var failureSummary = "操作失败，请重试"
    @Published private(set) var cloudFailure: CloudError?
    @Published private(set) var keptPreviousAudio = false
    @Published var cacheBytes: UInt64 = 0
    @Published var polishing = false
    @Published var pendingRewrite: String?
    @Published var lastOrigin: String?
    @Published private(set) var textStyleChoice: BriefStyleChoice = .automatic
    @Published private var briefResults: [UUID: BriefResult] = [:]

    let player = AVPlayer()
    private var storage: PreviewStorage?
    private var cancellation: Cancellation?
    private var playbackTask: Task<Void, Never>?
    private var openRevision = UUID()
    private var openingTask: Task<Void, Never>?
    private var generationTask: Task<Void, Never>?
    private var retryAction: (() -> Void)?
    private var presetLoadFailed = false
    private var observation: NSKeyValueObservation?
    private var claudeKey: String?

    var editablePrompt: String {
        get { mode == .video ? videoBrief : prompt }
        set {
            if mode == .video { videoBrief = newValue } else { prompt = newValue }
        }
    }

    var envelope: MusicRequest {
        MusicRequest(prompt: editablePrompt.trimmingCharacters(in: .whitespacesAndNewlines),
                     style: style, bpm: bpm, seconds: seconds, seed: seed, loop: loop)
    }

    var recipe: Recipe { Recipe(style: style, bpm: bpm, seconds: seconds, seed: seed, loop: loop) }
    var presetModified: Bool { recipe != baseline }
    var working: Bool { busy || openingVideo }
    var canRetryGeneration: Bool { isError && !working && retryAction != nil }
    var canGenerate: Bool {
        !working && (mode == .text || videoAnalysis != nil) && !envelope.prompt.isEmpty && recipe.isValid &&
            envelope.prompt.utf8.count <= 4_000
    }

    var currentBriefCover: BriefCover? { take.flatMap { briefResults[$0.id]?.cover } }
    var hasBriefResult: Bool { take.map { briefResults[$0.id] != nil } ?? false }
    var canRedrawCover: Bool { mode == .text && !working && hasBriefResult && prompt.utf8.count <= 4_000 }

    private let presetsURL: URL?
    private let previewRoot: URL?
    private let cloud: StabilityMedia
    private let cloudKey: () -> String?
    private let localComparison: Bool

    static let cloudCandidatesPreference = "media-cloud-two-candidates"

    static var hasClaudeKey: Bool { AnthropicKey.read() != nil || ClaudePromptClient.localKey() != nil }

    init(presetsURL: URL? = nil, previewRoot: URL? = nil, cloud: StabilityMedia = StabilityMedia(),
         cloudKey: (() -> String?)? = nil, localComparison: Bool = false) {
        self.presetsURL = presetsURL
        self.previewRoot = previewRoot
        self.cloud = cloud
        self.cloudKey = cloudKey ?? { CloudKey.read() }
        #if LEGACY_AUDIO_COMPARISON
        self.localComparison = localComparison
        if localComparison { engine = .sketch }
        #else
        self.localComparison = false
        #endif
        do { presets = try PresetFile.loadStore(at: presetsURL) }
        catch {
            presetLoadFailed = true
            notice = "自定义预设未能读取，已保留原文件。"
        }
        observation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let active = player.timeControlStatus == .playing
            Task { @MainActor [weak self] in self?.playing = active }
        }
    }

    func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "载入"
        present(panel) { [weak self] result in
            if result == .OK, let url = panel.url { self?.openVideo(url) }
        }
    }

    func openVideo(_ url: URL) {
        guard !busy, url.isFileURL else { return }
        openingTask?.cancel()
        openRevision = UUID()
        let revision = openRevision
        analysisURL = url
        mode = .video
        video = nil
        videoCover = nil
        videoAnalysis = nil
        videoBrief = ""
        refreshPlayback()
        openingVideo = true
        progress = nil
        publish("读取视频轨与时长", phase: .analysing)
        openingTask = Task {
            do {
                let opened = try await VideoSource.open(url)
                try Task.checkCancellation()
                guard openRevision == revision else { return }
                progress = 0
                publish("抽取画面变化与明暗", phase: .analysing)
                let report = try await VideoAnalysis.inspect(opened) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.openRevision == revision, self.openingVideo, self.progress != nil else { return }
                        self.progress = fraction
                    }
                }
                try Task.checkCancellation()
                guard openRevision == revision else { return }
                progress = nil
                publish("准备磁带封签", phase: .analysing)
                let cover = await opened.coverFrame()
                try Task.checkCancellation()
                guard openRevision == revision else { return }
                videoCover = cover
                video = opened
                videoAnalysis = report
                videoBrief = report.brief
                videoStart = 0
                let followDuration = seconds == baseline.seconds
                chooseStyle(report.suggestion)
                if followDuration { seconds = report.seconds }
                refreshPlayback()
                publish("确认或修改画面要素，再生成", phase: .ready)
            } catch is CancellationError {
                guard openRevision == revision else { return }
                publish("视频解析已取消，可重新解析", phase: .cancelled)
            } catch {
                guard openRevision == revision else { return }
                if Task.isCancelled { publish("视频解析已取消，可重新解析", phase: .cancelled) }
                else {
                    let reason: String
                    if let known = error as? WorkbenchError { reason = known.localizedDescription }
                    else if !FileManager.default.fileExists(atPath: url.path) { reason = "文件已移动或删除" }
                    else { reason = "文件损坏、不可读取或编码不受支持。可换用常见编码的 MP4/MOV" }
                    publish("无法解析视频：\(reason)", error: true, summary: "视频无法读取，请重试或更换视频")
                }
            }
            if openRevision == revision {
                openingVideo = false
                openingTask = nil
                progress = nil
            }
        }
    }

    func retryVideo() {
        if let analysisURL { openVideo(analysisURL) } else { chooseVideo() }
    }

    func removeVideo() {
        openRevision = UUID()
        openingTask?.cancel()
        openingTask = nil
        openingVideo = false
        video = nil
        videoCover = nil
        videoAnalysis = nil
        videoBrief = ""
        analysisURL = nil
        videoStart = 0
        progress = nil
        publish("可拖入或选择另一段视频", phase: .idle)
        refreshPlayback()
    }

    func setMode(_ next: InputMode) {
        guard !working else { return }
        mode = next
        let nextPhase: StudioPhase = next == .video && videoAnalysis != nil ? .ready : .idle
        publish(nil, phase: nextPhase)
    }

    func chooseStyle(_ value: Style) {
        if bpm == baseline.bpm { bpm = value.bpm }
        if seconds == baseline.seconds { seconds = value.defaultSeconds }
        style = value
        baseline = Recipe(style: value)
        baselineName = value.rawValue
        if mode == .text { textStyleChoice = .builtIn(value) }
    }

    func useAutomaticTextStyle() { textStyleChoice = .automatic }

    func selectMusicStyle(_ choice: BriefStyleChoice) {
        switch choice {
        case .automatic: useAutomaticTextStyle()
        case .builtIn(let style): chooseStyle(style)
        case .preset(let id):
            if let preset = presets.first(where: { $0.id == id }) { applyPreset(preset) }
        }
    }

    @discardableResult
    func useTrendReference(_ features: TrendFeatures) -> Bool {
        guard !working, let reference = features.generationPrompt else { return false }
        let original = editablePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let composed = original.contains(reference) ? original : [original, reference].filter { !$0.isEmpty }.joined(separator: "\n")
        guard composed.utf8.count <= 4_000 else {
            publish("当前提示词太长。缩短后可再加入风格参考。", error: true)
            return false
        }
        if let genre = features.genre { chooseStyle(genre.style) }
        if let target = features.bpm, Recipe.tempos.contains(target) { bpm = target }
        if features.structure == .loop { loop = true }
        editablePrompt = composed
        publish("已加入通用风格参考，可编辑后生成。")
        return true
    }

    func applyRecipe(_ value: Recipe) {
        style = value.style
        bpm = value.bpm
        seconds = value.seconds
        seed = value.seed
        loop = value.loop
    }

    func applyPreset(_ preset: UserPreset) {
        baseline = preset.recipe
        baselineName = preset.name
        applyRecipe(preset.recipe)
        if mode == .text { textStyleChoice = .preset(preset.id) }
        publish("已使用自定义预设「\(preset.name)」")
    }

    func savePreset(named name: String) {
        let entry = UserPreset(name: name, recipe: recipe)
        do { try storePreset(entry); applyPreset(entry); publish("已保存预设「\(entry.name)」") }
        catch { publish(error.localizedDescription, error: true) }
    }

    private func storePreset(_ entry: UserPreset) throws {
        guard !presetLoadFailed else { throw WorkbenchError.message("预设存储暂不可写。可使用导出保存当前参数。") }
        guard entry.isValid else { throw WorkbenchError.message("预设名称须为 1–40 字且不含控制字符，参数须在支持范围内。") }
        var next = presets
        if let position = next.firstIndex(where: { $0.name == entry.name || $0.id == entry.id }) {
            next[position] = entry
        } else {
            guard next.count < PresetFile.maxCount else { throw WorkbenchError.message("最多保留 24 个自定义预设。") }
            next.append(entry)
        }
        try PresetFile.saveStore(next, at: presetsURL)
        presets = next
    }

    func deletePreset(_ preset: UserPreset) {
        do {
            let next = presets.filter { $0.id != preset.id }
            try PresetFile.saveStore(next, at: presetsURL)
            presets = next
            if baselineName == preset.name { baseline = Recipe(style: style); baselineName = style.rawValue }
            publish("已移除预设")
        } catch { publish(error.localizedDescription, error: true) }
    }

    func importPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.prompt = "导入"
        present(panel) { [weak self] result in
            guard result == .OK, let url = panel.url, let self else { return }
            do {
                let incoming = try JSONDecoder().decode(UserPreset.self, from: PresetFile.read(url))
                guard incoming.isValid else { throw WorkbenchError.message("预设版本或参数超出支持范围。") }
                let label = presets.contains(where: { $0.name == incoming.name && $0.recipe != incoming.recipe })
                    ? String(incoming.name.prefix(29)) + " · " + String(UUID().uuidString.prefix(5)) : incoming.name
                let entry = UserPreset(name: label, recipe: incoming.recipe)
                try storePreset(entry)
                applyPreset(entry)
                publish("已导入「\(entry.name)」")
            } catch { publish("预设导入失败：\(error.localizedDescription)", error: true) }
        }
    }

    func exportPreset(named name: String) {
        let entry = UserPreset(name: name, recipe: recipe)
        guard entry.isValid else { publish("请填写有效的预设名称和参数。", error: true); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "bgm-preset.json"
        present(panel) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            do { try PresetFile.write(entry, to: url); self?.publish("已导出预设 JSON") }
            catch { self?.publish(error.localizedDescription, error: true) }
        }
    }

    func chooseModel() {
        let panel = NSOpenPanel()
        panel.title = "选择已安装的 Stable Audio optimized/mlx 文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "使用文件夹"
        present(panel) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            self?.modelFolder = url
            self?.engine = .stableAudio
            self?.publish("已选择本地模型文件夹。生成时检查环境和权重。")
        }
    }

    func refinePrompt(_ input: String, preview: Bool = false, allowLocalFallback: Bool = false) {
        guard !polishing else { return }
        if let key = claudeKey ?? AnthropicKey.read() ?? ClaudePromptClient.localKey() {
            requestClaude(input, key: key, preview: preview)
            return
        }
        if allowLocalFallback {
            polishPromptLocally(input, preview: preview)
            return
        }
        let panel = NSOpenPanel()
        panel.title = "选择包含 ANTHROPIC_API_KEY 的本地配置（仅本次启动使用）"
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        panel.prompt = "使用并发送提示词"
        present(panel) { [weak self] result in
            guard result == .OK, let url = panel.url, let self else { return }
            do {
                let key = try ClaudePromptClient.readConfiguration(url)
                claudeKey = key
                requestClaude(input, key: key, preview: preview)
            } catch { publish(error.localizedDescription, error: true) }
        }
    }

    private func requestClaude(_ input: String, key: String, preview: Bool) {
        let target = mode
        let previous = editablePrompt
        polishing = true
        Task {
            defer { polishing = false }
            do {
                let revised = try await ClaudePromptClient.refine(input, key: key)
                guard mode == target, editablePrompt == previous else {
                    publish("提示词已经修改，可对新版本重新请求 Claude。")
                    return
                }
                if preview {
                    pendingRewrite = revised
                    publish("Claude 已给出改写建议 · 预览后可采用或放弃")
                } else {
                    editablePrompt = revised
                    publish("Claude 已改写提示词 · 可以继续编辑")
                }
            } catch { publish(error.localizedDescription, error: true) }
        }
    }

    private func polishPromptLocally(_ input: String, preview: Bool) {
        let target = mode
        let previous = editablePrompt
        let revised = LocalPromptPolisher.polish(input)
        guard revised != previous else {
            publish("本机优化没有需要补充的内容。")
            return
        }
        guard mode == target, editablePrompt == previous else {
            publish("提示词已经修改，可在新版本上重新优化。")
            return
        }
        if preview {
            pendingRewrite = revised
            publish("已用本机规则扩充提示词 · 未联网，可采用或放弃")
        } else {
            editablePrompt = revised
            publish("已用本机规则扩充提示词 · 可以继续编辑")
        }
    }

    func acceptRewrite() {
        guard let revised = pendingRewrite else { return }
        pendingRewrite = nil
        guard !working else { return }
        editablePrompt = revised
        publish("已采用 Claude 改写 · 可以继续编辑或生成")
    }

    func discardRewrite() {
        guard pendingRewrite != nil else { return }
        pendingRewrite = nil
        publish("已保留原提示词。")
    }

    func create(patch: ClosedRange<Double>? = nil, styleChoice: BriefStyleChoice? = nil, keepCover: Bool = false) {
        guard !working else { return }
        guard canGenerate else {
            publish("请填写配乐说明（最多 4,000 字节），并确认时长和 BPM 范围。", error: true)
            return
        }
        let isBrief = mode == .text
        lastOrigin = isBrief ? "来自：你的描述「\(String(envelope.prompt.prefix(min(18, envelope.prompt.count))))\(envelope.prompt.count > 18 ? "…" : "")」" : nil
        let reading = isBrief ? BriefReading(envelope.prompt) : nil
        let arrangement = patch == nil ? reading.map { arrangeBrief($0, selection: styleChoice ?? textStyleChoice) } : nil
        var settings = arrangement?.request ?? envelope
        let selectedEngine: RenderEngine = localComparison ? engine : .cloud
        let selectedFolder = modelFolder
        let retry: () -> Void = { [weak self] in
            self?.create(patch: patch, styleChoice: styleChoice, keepCover: keepCover)
        }
        let key = selectedEngine == .cloud ? cloudKey() : nil
        if selectedEngine == .cloud && key == nil {
            let reason = CloudError.missingKey.localizedDescription
            publish(reason, error: true, summary: "尚未连接 Stability", cloudFailure: .missingKey, retry: retry)
            return
        }
        let candidateCount = UserDefaults.standard.bool(forKey: Self.cloudCandidatesPreference) ? 2 : 1
        let edit: AudioEdit?
        if let patch, let current = take {
            let length = min(120, Int(current.duration.rounded()))
            settings.seconds = length
            guard current.engine == .stableAudio, selectedEngine == .stableAudio,
                  patch.lowerBound >= 0, patch.upperBound <= Double(length),
                  patch.upperBound - patch.lowerBound >= 0.5 else {
                publish("请选择 Stable Audio 生成的音轨和有效的修改区间。", error: true); return
            }
            edit = AudioEdit(source: current.file, from: patch.lowerBound, to: patch.upperBound)
        } else {
            edit = nil
        }
        if patch == nil && !fixedSeed {
            let roll = Int.random(in: Recipe.seeds)
            settings.seed = roll == take?.request.seed ? (roll == Recipe.seeds.upperBound ? 0 : roll + 1) : roll
        }
        let request = settings
        let inherited = take.flatMap { briefResults[$0.id] }
        let shouldDraw = isBrief && patch == nil && !keepCover
        let imageWork = shouldDraw ? reading.map {
            CoverWork(prompt: request.prompt, reading: $0, music: request.style)
        } : nil
        let workspace: PreviewStorage
        do { workspace = try storage ?? PreviewStorage(root: previewRoot); storage = workspace }
        catch { publish(error.localizedDescription, error: true); return }

        let token = Cancellation()
        cancellation = token
        busy = true
        player.pause()
        progress = selectedEngine == .sketch ? 0 : nil
        let message = patch != nil ? "正在重新生成所选片段" : shouldDraw ? "正在生成音乐与配图" : "正在生成纯音乐"
        generationLabel = shouldDraw ? "正在生成配乐和配图" : "正在生成配乐"
        publish(message, phase: .generating)
        generationTask = Task {
            do {
                async let renderedCover = resolveCover(imageWork, key: key, count: candidateCount, token: token)
                let progressHandler: @Sendable (Double) -> Void = { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.cancellation === token, !token.isCancelled else { return }
                        self.progress = fraction
                    }
                }
                let next: Take
                if let key {
                    next = try await cloud.track(request, storage: workspace, key: key, count: candidateCount, token: token)
                } else {
                    next = try await Task.detached(priority: .userInitiated) {
                        try TakeFactory.generate(request, engine: selectedEngine, modelFolder: selectedFolder,
                                                 edit: edit, storage: workspace, cancellation: token, progress: progressHandler)
                    }.value
                }
                if imageWork != nil { generationLabel = "正在完成配图"; progress = nil }
                let cover = await renderedCover
                if token.isCancelled {
                    workspace.discard(next.file)
                    publish("生成已取消，已有试听保留", phase: .cancelled)
                } else {
                    player.pause()
                    player.replaceCurrentItem(with: nil)
                    let evicted = history.append(next)
                    if isBrief {
                        briefResults[next.id] = BriefResult(cover: shouldDraw ? try? cover.get() : inherited?.cover,
                                                            choice: arrangement?.choice ?? inherited?.choice ?? textStyleChoice)
                    }
                    for item in evicted {
                        briefResults[item.id] = nil
                        workspace.discard(item.file)
                    }
                    if let arrangement {
                        baseline = arrangement.baseline
                        baselineName = arrangement.name
                        textStyleChoice = arrangement.choice
                        applyRecipe(Recipe(style: request.style, bpm: request.bpm, seconds: request.seconds,
                                           seed: next.request.seed, loop: request.loop))
                    } else if patch == nil {
                        seed = next.request.seed
                    }
                    take = next
                    refreshPlayback()
                    if shouldDraw, case .failure(let error) = cover {
                        publish(error.localizedDescription, error: true,
                                summary: "音乐可试听 · 配图未生成。\(error.localizedDescription)",
                                cloudFailure: error as? CloudError,
                                retry: { [weak self] in self?.redrawCover() })
                    } else {
                        publish(nil, phase: .success)
                    }
                }
            } catch is CancellationError {
                publish("生成已取消，已有试听保留", phase: .cancelled)
            } catch {
                if token.isCancelled { publish("生成已取消，已有试听保留", phase: .cancelled) }
                else {
                    publish(error.localizedDescription, error: true,
                            summary: "未生成新音乐 · \(error.localizedDescription)",
                            previousAudio: take != nil, cloudFailure: error as? CloudError, retry: retry)
                }
            }
            cacheBytes = (try? workspace.ownedBytes()) ?? 0
            cancellation = nil
            generationTask = nil
            progress = nil
            busy = false
        }
    }

    private func arrangeBrief(_ reading: BriefReading, selection: BriefStyleChoice) -> BriefArrangement {
        var request = envelope
        if case .preset(let id) = selection {
            guard let preset = presets.first(where: { $0.id == id }) else {
                return arrangeBrief(reading, selection: .automatic)
            }
            let recipe = preset.recipe
            if textStyleChoice != selection || baselineName != preset.name {
                request = MusicRequest(prompt: request.prompt, style: recipe.style, bpm: recipe.bpm,
                                       seconds: recipe.seconds, seed: recipe.seed, loop: recipe.loop)
            }
            request.style = recipe.style
            return BriefArrangement(request: request, baseline: recipe, name: preset.name, choice: selection)
        }
        let effective: Style
        if case .builtIn(let explicit) = selection { effective = explicit }
        else { effective = reading.style }
        request.style = effective
        if request.bpm == baseline.bpm { request.bpm = effective.bpm }
        if request.seconds == baseline.seconds { request.seconds = effective.defaultSeconds }
        return BriefArrangement(request: request, baseline: Recipe(style: effective), name: effective.rawValue, choice: selection)
    }

    func reworkBrief(_ revision: BriefRevision, style: BriefStyleChoice) {
        guard mode == .text, hasBriefResult, !working else { return }
        if revision == .artwork {
            redrawCover()
        } else {
            create(styleChoice: style, keepCover: revision == .music)
        }
    }

    private func redrawCover() {
        guard canRedrawCover, let current = take, let existing = briefResults[current.id] else { return }
        let written = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = written.isEmpty ? current.request.prompt : written
        let imageWork = CoverWork(prompt: text, reading: BriefReading(text), music: current.request.style)
        let key = localComparison ? nil : cloudKey()
        if !localComparison && key == nil {
            let reason = CloudError.missingKey.localizedDescription
            publish(reason, error: true, summary: "配图未生成 · 尚未连接 Stability",
                    cloudFailure: .missingKey, retry: { [weak self] in self?.redrawCover() })
            return
        }
        let count = UserDefaults.standard.bool(forKey: Self.cloudCandidatesPreference) ? 2 : 1
        let token = Cancellation()
        cancellation = token
        busy = true
        progress = nil
        generationLabel = "正在生成配图"
        publish("正在重做配图", phase: .generating)
        generationTask = Task {
            let result = await resolveCover(imageWork, key: key, count: count, token: token)
            if token.isCancelled {
                publish("配图重做已取消，原结果保留", phase: .cancelled)
            } else if case .success(let artwork) = result {
                briefResults[current.id] = BriefResult(cover: artwork, choice: existing.choice)
                publish(nil, phase: .success)
            } else {
                let error: Error
                if case .failure(let cause) = result { error = cause }
                else { error = CloudError.incompatibleImage }
                publish(error.localizedDescription, error: true,
                        summary: "配图未更新 · \(error.localizedDescription)", cloudFailure: error as? CloudError,
                        retry: { [weak self] in self?.redrawCover() })
            }
            cancellation = nil
            generationTask = nil
            busy = false
        }
    }

    private func resolveCover(_ work: CoverWork?, key: String?, count: Int, token: Cancellation) async -> Result<BriefCover?, Error> {
        guard let work else { return .success(nil) }
        do {
            if let key { return .success(try await cloud.cover(work, key: key, count: count)) }
            if localComparison, let image = await work.draw(token) { return .success(image) }
            return .failure(CloudError.incompatibleImage)
        } catch {
            return .failure(error)
        }
    }

    func cancel() {
        if openingVideo { openingTask?.cancel() }
        else { cancellation?.cancel(); generationTask?.cancel() }
    }

    func retryGeneration() {
        guard canRetryGeneration else { return }
        retryAction?()
    }

    func regenerate() {
        guard canGenerate else { return }
        create()
    }

    func previousTake() {
        guard !working, let other = history.takes.first(where: { $0.id != take?.id }) else { return }
        select(other)
        loadSettings(other)
    }

    func releaseSession() {
        openingTask?.cancel()
        cancellation?.cancel()
        generationTask?.cancel()
        playbackTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        storage = nil
    }

    func select(_ next: Take) {
        take = next
        refreshPlayback()
    }

    func loadSettings(_ next: Take) {
        editablePrompt = next.request.prompt
        applyRecipe(Recipe(style: next.request.style, bpm: next.request.bpm, seconds: next.request.seconds,
                           seed: next.request.seed, loop: next.request.loop))
        engine = next.engine
        if mode == .text, let result = briefResults[next.id] {
            textStyleChoice = result.choice
            if case .preset(let id) = result.choice, let preset = presets.first(where: { $0.id == id }) {
                baseline = preset.recipe
                baselineName = preset.name
            } else {
                baseline = Recipe(style: next.request.style)
                baselineName = next.request.style.rawValue
            }
        }
        publish("已恢复此版本的参数，可修改一项后重新生成。")
    }

    func clearTakes() {
        guard !busy else { return }
        playbackTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        take = nil
        briefResults.removeAll()
        for item in history.clear() { storage?.discard(item.file) }
        cacheBytes = (try? storage?.ownedBytes()) ?? 0
        refreshPlayback()
        publish("已清理试听版本。")
    }

    func refreshPlayback() {
        playbackTask?.cancel()
        player.pause()
        guard let video, let take else {
            if let url = take?.file ?? video?.url {
                player.replaceCurrentItem(with: AVPlayerItem(url: url))
            } else { player.replaceCurrentItem(with: nil) }
            return
        }
        let start = videoStart
        let gain = Float(volume)
        playbackTask = Task {
            do {
                let item = try await previewMix(video: video, take: take, start: start, volume: gain)
                guard !Task.isCancelled else { return }
                player.replaceCurrentItem(with: item)
            } catch {
                guard !Task.isCancelled else { return }
                player.replaceCurrentItem(with: AVPlayerItem(url: take.file))
                publish("叠加试听失败，当前可单独试听音乐。", error: true)
            }
        }
    }

    func togglePlay() {
        if playing { player.pause() }
        else {
            if let duration = player.currentItem?.duration.seconds, duration.isFinite,
               player.currentTime().seconds >= duration - 0.08 {
                player.seek(to: .zero)
            }
            player.play()
        }
    }

    func exportTake() {
        guard let take else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        panel.nameFieldStringValue = "vlog-bgm-\(take.id.uuidString.prefix(8).lowercased()).wav"
        if take.engine == .cloud {
            panel.message = "由 Stability 云端生成。使用须遵守该服务的条款。"
        }
        present(panel) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            do {
                try exportWAV(from: take.file, to: url)
                self?.publish("已保存音乐")
            } catch { self?.publish(error.localizedDescription, error: true, summary: "音乐未能保存，请换个位置重试") }
        }
    }

    func exportCover() {
        guard let cover = currentBriefCover else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "cover-\(cover.id.uuidString.prefix(8).lowercased()).png"
        present(panel) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            do {
                guard let png = NSBitmapImageRep(cgImage: cover.image).representation(using: .png, properties: [:]) else {
                    throw WorkbenchError.message("封面无法转换为 PNG。")
                }
                try png.write(to: url, options: .atomic)
                self?.publish("已保存配图")
            } catch { self?.publish(error.localizedDescription, error: true, summary: "配图未能保存，请换个位置重试") }
        }
    }

    private func publish(_ message: String?, error: Bool = false, phase next: StudioPhase? = nil, summary: String? = nil,
                         previousAudio: Bool = false, cloudFailure: CloudError? = nil, retry: (() -> Void)? = nil) {
        notice = message
        retryAction = retry
        keptPreviousAudio = previousAudio
        self.cloudFailure = cloudFailure
        isError = error
        if error {
            phase = .failed
            failureSummary = summary ?? message ?? "操作失败，请重试"
        }
        else if let next { phase = next }
        else if phase == .failed { phase = take == nil ? .idle : .success }
    }

    private func present(_ panel: NSSavePanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        panel.appearance = NSAppearance(named: .darkAqua)
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }
}
