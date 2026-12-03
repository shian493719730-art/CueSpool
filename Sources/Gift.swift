import Foundation
import SwiftUI

/// 「写给你的音乐」（Photogragh 每日一首歌）的本地账本。
/// V1 边界：线索以文字输入为主；相册线索按概念稿的隐私边界（原始照片不出设备）后置。
/// 所有数据只存在本机 application support 目录，不上传。
struct GiftEntry: Codable, Identifiable {
    let schema: Int
    let id: UUID
    let date: Date
    let clue: String
    let prompt: String
    let source: String
    var takeID: UUID?
    var feedback: [String]

    init(clue: String, prompt: String, source: String, takeID: UUID?) {
        schema = 1
        id = UUID()
        date = Date()
        self.clue = clue
        self.prompt = prompt
        self.source = source
        self.takeID = takeID
        feedback = []
    }
}

enum GiftFile {
    static let maxCount = 30

    static func storeURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("local.bgm-workbench", isDirectory: true)
            .appendingPathComponent("gifts.json")
    }

    static func load() throws -> [GiftEntry] {
        let file = try storeURL()
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 1_048_577) ?? Data()
        guard data.count <= 1_048_576 else { throw WorkbenchError.message("赠歌账本文件过大。") }
        let entries = try JSONDecoder().decode([GiftEntry].self, from: data)
        guard entries.count <= maxCount else { throw WorkbenchError.message("赠歌账本数据无效。") }
        return entries
    }

    static func save(_ entries: [GiftEntry]) throws {
        let file = try storeURL()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PresetFile.write(entries, to: file)
    }
}

@MainActor
final class GiftCenter: ObservableObject {
    static let pausedPreference = "photogragh-gift-paused"

    @Published var entries: [GiftEntry] = []
    @Published var storeFailed = false
    @AppStorage(pausedPreference) var paused = false {
        didSet { notice = paused ? "已暂停 · 想听的时候叫我" : "已恢复，继续给你写" }
    }
    @Published var notice: String?

    /// 进行中的一次赠歌：等待 studio 生成出新 take 后落账。
    private var pending: (clue: String, prompt: String, previousTake: UUID?)?

    init() {
        do { entries = try GiftFile.load() }
        catch {
            storeFailed = true
            notice = "赠歌账本未能读取，已保留原文件。"
        }
    }

    func polish(_ clue: String) -> String { LocalPromptPolisher.polish(clue) }

    /// 用户确认提示词后发起生成。create() 的参数合成是同步的，因此可以先暂存用户原提示词再写入。
    func beginGift(clue: String, prompt: String, studio: Studio) {
        guard !paused, !studio.working, !prompt.isEmpty else { return }
        let originalPrompt = studio.prompt
        if studio.mode != .text { studio.setMode(.text) }
        pending = (clue, prompt, studio.take?.id)
        studio.prompt = prompt
        studio.create(styleChoice: .automatic)
        studio.prompt = originalPrompt
        studio.lastOrigin = "来自：写给你的音乐 · 今日线索「\(short(clue))」"
    }

    /// 由页面在 studio.take 变化时调用；命中 pending 则完成入账。
    func observe(take: Take?) {
        guard let flow = pending, let take, take.id != flow.previousTake else { return }
        let source = "今日线索「\(short(flow.clue))」 · \(Self.dayFormatter.string(from: Date()))"
        var entry = GiftEntry(clue: flow.clue, prompt: flow.prompt, source: source, takeID: take.id)
        entry.feedback = []
        entries.insert(entry, at: 0)
        if entries.count > GiftFile.maxCount { entries = Array(entries.prefix(GiftFile.maxCount)) }
        persist("今天这首歌已放进你的生活 OST。")
        pending = nil
    }

    /// 纠偏：记录用户反馈并重写一首（自动换种子，保留同一份提示词）。
    func rewrite(_ entry: GiftEntry, note: String, studio: Studio) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].feedback.append(note)
        let originalPrompt = studio.prompt
        if studio.mode != .text { studio.setMode(.text) }
        studio.prompt = entries[index].prompt
        studio.create(styleChoice: .automatic)
        studio.prompt = originalPrompt
        studio.lastOrigin = "来自：写给你的音乐 · 重写「\(short(entry.clue))」"
        persist("已记下你的纠正，正在重写。")
    }

    func remove(_ entry: GiftEntry) {
        entries.removeAll { $0.id == entry.id }
        persist("已删除这条记录。")
    }

    private func persist(_ message: String?) {
        do { try GiftFile.save(entries); notice = message }
        catch { storeFailed = true; notice = error.localizedDescription }
    }

    private func short(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 18 ? String(trimmed.prefix(18)) + "…" : trimmed
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日"
        return formatter
    }()
}
