import SwiftUI

/// 「写给你的音乐」：每天一首歌的 V1 页面。
/// 流程：输入今日线索 → 本机整理提示词（可预览修改）→ 生成 → 落进生活 OST 时间线。
/// 时间线条目可试听、查看来源、纠偏重写、删除；赠歌可暂停/恢复。
struct GiftPage: View {
    @ObservedObject var center: GiftCenter
    @ObservedObject var studio: Studio
    @Binding var finish: DeckFinish

    @State private var clue = ""
    @State private var polished = ""
    @State private var showPolished = false
    @State private var sourceEntry: GiftEntry?
    @State private var rewriteEntry: GiftEntry?
    @State private var rewriteNote = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(deckLine)
            inputSection
            Divider().overlay(deckLine)
            timeline
        }
        .frame(width: 560, height: 520)
        .onReceive(studio.$take) { center.observe(take: $0) }
        .sheet(item: $sourceEntry) { entry in sourceSheet(entry) }
        .sheet(item: $rewriteEntry) { entry in rewriteSheet(entry) }
    }

    private var header: some View {
        HStack(spacing: 9) {
            Text("写给你的音乐").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(finish.palette.nameplateInk)
            Text("生活 OST").font(.system(size: 11)).foregroundStyle(deckMuted)
            Spacer()
            if let notice = center.notice {
                Text(notice).font(.system(size: 10)).foregroundStyle(deckMuted).lineLimit(1)
            }
            Toggle("暂停写歌", isOn: $center.paused)
                .toggleStyle(.switch).controlSize(.small)
                .accessibilityIdentifier("gift-pause")
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
    }

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("今天发生了什么？一句话告诉我", text: $clue)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(deckInk)
                    .accessibilityIdentifier("gift-clue")
                    .disabled(studio.working)
                    .onSubmit { polish() }
                Button("整理提示词") { polish() }
                    .buttonStyle(KeyFace(small: true))
                    .disabled(clue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || studio.working)
                    .accessibilityIdentifier("gift-polish")
                Button("写今天的歌") {
                    center.beginGift(clue: clue, prompt: polished.isEmpty ? center.polish(clue) : polished, studio: studio)
                }
                .buttonStyle(KeyFace(emphasis: true, small: true))
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(clue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || studio.working || center.paused)
                .accessibilityIdentifier("gift-write")
            }
            .padding(.horizontal, 9).frame(height: 32).deckWell()
            Text(center.paused
                 ? "已暂停 · 想听的时候叫我"
                 : "线索在本机整理成提示词，不联网；生成时只发送文字。V1 暂支持文字线索，相册线索按隐私边界后置。")
                .font(.system(size: 10)).foregroundStyle(deckMuted).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if showPolished, !polished.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("整理后的提示词（可直接编辑）").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(deckMuted)
                        Spacer()
                        Button("收起") { showPolished = false }.buttonStyle(TextKey())
                    }
                    TextEditor(text: $polished)
                        .font(.system(size: 12)).frame(minHeight: 84, maxHeight: 120)
                        .scrollContentBackground(.hidden).padding(6).deckWell()
                }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
    }

    private var timeline: some View {
        ScrollView {
            if center.entries.isEmpty {
                VStack(spacing: 6) {
                    Spacer().frame(height: 40)
                    Image(systemName: "gift").font(.system(size: 22)).foregroundStyle(deckAmber)
                    Text("还没有写给你的歌").font(.system(size: 13, weight: .semibold))
                    Text("写下今天的一句线索，开始你的生活 OST")
                        .font(.system(size: 11)).foregroundStyle(deckMuted)
                }
                .frame(maxWidth: .infinity)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(center.entries) { entry in
                        entryRow(entry)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
            }
        }
    }

    private func entryRow(_ entry: GiftEntry) -> some View {
        let take = studio.history.takes.first { $0.id == entry.takeID }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(GiftCenter.dayFormatter.string(from: entry.date))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(deckAmber)
                Text(entry.clue).font(.system(size: 12)).foregroundStyle(deckInk).lineLimit(1)
                Text(entry.source).font(.system(size: 10)).foregroundStyle(deckMuted).lineLimit(1)
            }
            Spacer(minLength: 0)
            if take != nil {
                Button { studio.select(take!); studio.loadSettings(take!) } label: {
                    Label("载入", systemImage: "arrow.down.circle")
                }
                .buttonStyle(KeyFace(small: true))
                .accessibilityIdentifier("gift-load-\(entry.id.uuidString.prefix(6))")
            } else {
                Text("音轨已清理").font(.system(size: 10)).foregroundStyle(deckMuted)
            }
            Button("来源") { sourceEntry = entry }.buttonStyle(KeyFace(small: true))
            Button("不像") { rewriteEntry = entry; rewriteNote = "" }.buttonStyle(KeyFace(small: true))
                .accessibilityIdentifier("gift-feedback-\(entry.id.uuidString.prefix(6))")
            Button(role: .destructive) { center.remove(entry) } label: {
                Image(systemName: "xmark").font(.system(size: 10))
            }
            .buttonStyle(KeyFace(small: true))
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .deckWell(finish.palette.tray, radius: 7)
    }

    private func sourceSheet(_ entry: GiftEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("这首歌与哪段日常有关").font(.headline)
            Text("来源：\(entry.source)").font(.system(size: 12)).foregroundStyle(deckMuted)
            VStack(alignment: .leading, spacing: 6) {
                Text("你的线索").font(.system(size: 11, weight: .semibold)).foregroundStyle(deckMuted)
                Text(entry.clue).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8).deckWell()
                Text("整理后的提示词（发送给音乐服务的全部内容）").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(deckMuted)
                ScrollView {
                    Text(entry.prompt).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }.frame(maxHeight: 120).deckWell()
                if !entry.feedback.isEmpty {
                    Text("你的纠正（\(entry.feedback.count) 条）").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(deckMuted)
                    ForEach(entry.feedback, id: \.self) { note in
                        Text("· \(note)").font(.system(size: 11)).foregroundStyle(deckMuted)
                    }
                }
            }
            HStack {
                Spacer()
                Button("关闭") { sourceEntry = nil }.keyboardShortcut(.defaultAction)
                    .buttonStyle(KeyFace(emphasis: true, small: true))
            }
        }.padding(18).frame(width: 440).deckSheet()
    }

    private func rewriteSheet(_ entry: GiftEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("哪里不像？").font(.headline)
            Text("写一句你的纠正（例如「太悲了，今天其实挺开心」），会记进这首歌，并按同一份提示词重写一首——风格理解只影响你自己的账本。")
                .font(.system(size: 11)).foregroundStyle(deckMuted).fixedSize(horizontal: false, vertical: true)
            TextField("你的纠正", text: $rewriteNote)
                .textFieldStyle(.plain).padding(7).deckWell()
            HStack {
                Spacer()
                Button("取消") { rewriteEntry = nil }.keyboardShortcut(.cancelAction)
                Button("记住并重写") {
                    let note = rewriteNote.trimmingCharacters(in: .whitespacesAndNewlines)
                    rewriteEntry = nil
                    center.rewrite(entry, note: note.isEmpty ? "不像，重写" : note, studio: studio)
                }
                .buttonStyle(KeyFace(emphasis: true, small: true))
                .keyboardShortcut(.defaultAction)
                .disabled(studio.working)
            }
        }.padding(18).frame(width: 400).deckSheet()
    }

    private func polish() {
        let text = clue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        polished = center.polish(text)
        showPolished = true
    }
}
