import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@main
struct WorkbenchApp: App {
    @StateObject private var studio = Studio()
    @StateObject private var trendCenter = TrendCenter()
    @StateObject private var giftCenter = GiftCenter()
    @AppStorage(DeckFinish.preference) private var finish = DeckFinish.initial
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.openProfessional) private var openProfessional
    @NSApplicationDelegateAdaptor(WorkbenchLifecycle.self) private var lifecycle
    var body: some Scene {
        Window("CueSpool", id: "workbench") {
            WorkbenchView(studio: studio, finish: $finish)
                .onAppear { lifecycle.studio = studio }
                .onReceive(studio.$take) { giftCenter.observe(take: $0) }
                .task { await trendCenter.pollLocalInbox() }
                .background { DeckWindow().frame(width: 1, height: 1) }
                .environment(\.deckFinish, finish)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: WorkbenchView.homeWidth, height: WorkbenchView.homeHeight)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("外观") {
                Picker("机身外观", selection: $finish) {
                    ForEach(DeckFinish.allCases) { Text($0.title).tag($0) }
                }
            }
            CommandMenu("配乐") {
                Button("专业调整…") { openProfessional?() }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(openProfessional == nil)
                Button("热门 BGM 追踪与查找…") { openWindow(id: "trends") }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("写给你的音乐…") { openWindow(id: "gifts") }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Divider()
                SettingsLink { Text("连接 Stability…") }
            }
        }
        Window("热门 BGM 追踪与查找", id: "trends") {
            TrendPage(center: trendCenter, studio: studio, finish: $finish)
                .task { await trendCenter.pollLocalInbox() }
                .background { DeckWindow().frame(width: 1, height: 1) }
                .environment(\.deckFinish, finish)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 780, height: 585)
        .windowResizability(.contentMinSize)
        Window("写给你的音乐", id: "gifts") {
            GiftPage(center: giftCenter, studio: studio, finish: $finish)
                .background { DeckWindow().frame(width: 1, height: 1) }
                .environment(\.deckFinish, finish)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 560, height: 520)
        .windowResizability(.contentSize)
        Settings { CloudSettings() }
    }
}

private struct CloudSettings: View {
    @AppStorage(Studio.cloudCandidatesPreference) private var moreCandidates = false
    @State private var key = ""
    @State private var connected = false
    @State private var error: String?
    @State private var balance: Double?
    @State private var checking = false

    var body: some View {
        Form {
            Section("连接 Stability") {
                Text("在 Stability 注册并创建个人 API 密钥。验证后，CueSpool 会将密钥保存到你的 Mac 钥匙串。")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Link("申请 Stability API 密钥", destination: URL(string: "https://platform.stability.ai/dashboard/api-keys")!)
                    Spacer()
                    Link("服务费率", destination: URL(string: "https://docs.stability.ai/pricing")!)
                }
                SecureField(connected ? "粘贴新密钥以替换" : "粘贴 Stability API 密钥", text: $key)
                    .disabled(checking)
                    .accessibilityIdentifier("stability-key")
                HStack {
                    Button("验证并保存", action: saveKey)
                        .disabled(checking || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("stability-save-verified")
                    if checking { ProgressView().controlSize(.small).accessibilityLabel("正在验证 Stability") }
                    Spacer()
                }
                Text("验证只查询 Stability 账户余额。音乐和配图由你自己的 Stability 账户计费。")
                    .font(.caption).foregroundStyle(.secondary)
                if connected {
                    HStack {
                        Label("密钥已保存", systemImage: "checkmark.circle")
                        Spacer()
                        Button("查询余额", action: checkBalance)
                            .disabled(checking)
                            .accessibilityIdentifier("stability-check-balance")
                        Button("移除密钥", role: .destructive, action: removeKey)
                            .disabled(checking)
                    }
                    if let balance {
                        Text("Stability 余额 \(balance.formatted(.number.precision(.fractionLength(0...2)))) 积分")
                            .monospacedDigit()
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            Toggle("每项生成两个候选", isOn: $moreCandidates)
            Text("会增加等待时间和额度消耗。应用会筛除无效媒体，并按技术指标挑选一个。")
                .font(.caption).foregroundStyle(.secondary)
            Section("Claude 提示词优化") {
                Text("可选。保存 Anthropic API 密钥后，可在主页点「优化」让 Claude 改写配乐说明。验证后密钥保存到你的 Mac 钥匙串，改写按你的 Anthropic 账户费率计费。")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Link("申请 Anthropic API 密钥", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                    Spacer()
                    Link("账单说明", destination: URL(string: "https://console.anthropic.com/settings/billing")!)
                }
                SecureField(claudeConnected ? "已保存密钥；粘贴新密钥以替换" : "粘贴 Anthropic API 密钥", text: $claudeKey)
                    .disabled(claudeChecking)
                    .accessibilityIdentifier("anthropic-key")
                HStack {
                    Button("验证并保存", action: saveClaudeKey)
                        .disabled(claudeChecking || claudeKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("anthropic-save-verified")
                    if claudeChecking { ProgressView().controlSize(.small).accessibilityLabel("正在验证 Anthropic") }
                    Spacer()
                }
                Text("验证只发送一条最小请求。留空输入框可继续查看已保存状态。")
                    .font(.caption).foregroundStyle(.secondary)
                if claudeConnected {
                    HStack {
                        Label("密钥已保存", systemImage: "checkmark.circle")
                        Spacer()
                        Button("移除密钥", role: .destructive, action: removeClaudeKey)
                            .disabled(claudeChecking)
                            .accessibilityIdentifier("anthropic-remove")
                    }
                }
                if let claudeError { Text(claudeError).foregroundStyle(.red) }
            }
        }
        .padding(20).frame(width: 480)
        .onAppear {
            connected = CloudKey.read() != nil
            claudeConnected = AnthropicKey.read() != nil
        }
    }

    @State private var claudeKey = ""
    @State private var claudeConnected = false
    @State private var claudeError: String?
    @State private var claudeChecking = false

    private func saveClaudeKey() {
        let candidate = claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, !candidate.contains(where: \.isWhitespace) else {
            claudeError = "请粘贴完整的 Anthropic API 密钥。"
            return
        }
        claudeChecking = true
        claudeError = nil
        Task {
            defer { claudeChecking = false }
            do {
                try await ClaudePromptClient.verify(key: candidate)
                try AnthropicKey.save(candidate)
                claudeKey = ""
                claudeConnected = true
            } catch {
                self.claudeError = error.localizedDescription
            }
        }
    }

    private func removeClaudeKey() {
        do {
            try AnthropicKey.remove()
            claudeConnected = false
            claudeError = nil
        } catch {
            self.claudeError = error.localizedDescription
        }
    }

    private func removeKey() {
        do {
            try CloudKey.remove()
            connected = false
            error = nil
            balance = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func saveKey() {
        let candidate = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, !candidate.contains(where: \.isWhitespace) else {
            error = "请粘贴完整的 Stability API 密钥。"
            return
        }
        verify(candidate, saving: true)
    }

    private func checkBalance() {
        guard let saved = CloudKey.read() else {
            connected = false
            error = CloudError.missingKey.localizedDescription
            return
        }
        verify(saved, saving: false)
    }

    private func verify(_ candidate: String, saving: Bool) {
        checking = true
        balance = nil
        error = nil
        Task {
            defer { checking = false }
            do {
                let credits = try await StabilityMedia().balance(key: candidate)
                if saving {
                    try CloudKey.save(candidate)
                    key = ""
                    connected = true
                }
                balance = credits
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

@MainActor
final class WorkbenchLifecycle: NSObject, NSApplicationDelegate {
    weak var studio: Studio?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleURL.pathExtension != "app" {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let studio, studio.busy else { return .terminateNow }
        studio.cancel()
        Task { @MainActor in
            while studio.busy { try? await Task.sleep(for: .milliseconds(60)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { studio?.releaseSession() }
}
