#if !LAB_PAD
import SwiftUI

@MainActor
struct MainView: View {
    @ObservedObject var session: PilotSession
    @ObservedObject private var link: AdvLink
    @ObservedObject private var screen: ScreenFeed
    @ObservedObject private var bridge: RelayBridge
    @ObservedObject private var muse: MuseBridge
    @ObservedObject private var keyboard: KeyboardBridgeServer
    @ObservedObject private var talker: TalkController
    @ObservedObject private var bubble: AgentBubble
    @ObservedObject private var showAgent = ShowAgentRequests.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var planText = PlanText.render(PilotSession.batteryPlan)
    @State private var planProblem: String?
    @State private var showBridge = false
    @State private var showMuse = false

    init(session: PilotSession) {
        self.session = session
        link = session.link
        screen = session.screen
        bridge = session.bridge
        muse = session.muse
        keyboard = session.keyboard
        talker = session.talker
        bubble = session.bubble
    }

    private var active: Bool { session.phase != .idle && session.phase != .ready }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { talker.talk() } label: {
                        Label("話しかける", systemImage: "mic.circle.fill")
                            .font(.title2.bold())
                            .frame(maxWidth: .infinity, minHeight: 64)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("talk")
                    Text(talker.status).font(.subheadline).accessibilityIdentifier("talk-status")
                    if !talker.heard.isEmpty { Text("聞き取り: \(talker.heard)").font(.footnote).foregroundStyle(.secondary) }
                    if !talker.reply.isEmpty { Text("Muse: \(talker.reply)").font(.footnote) }
                } footer: {
                    Text("AssistiveTouch のシングルタップに「話しかける」を割り当てると、ほかの画面でも丸ボタンで呼べます。")
                }
                Section {
                    status("HID デバイス", link.label, ok: link.hid)
                    status("画面収録", screen.message, ok: screen.isSharing)
                    status("ポインタ", session.calibration == nil ? "未調整" : "調整済み", ok: session.calibration != nil)
                    status("Muse", muse.status, ok: muse.connected)
                    status("自動入力キーボード", keyboard.lastStatus, ok: keyboard.extensionSeen)
                }
                Section {
                    Button(active ? "止める" : "準備して待機する") {
                        if active { session.stop() } else { session.prepareAndWait() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(active ? .red : .accentColor)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("primary-action")
                    Text(phaseText).font(.subheadline).accessibilityIdentifier("phase")
                    Text(session.note).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("note")
                    if let problem = session.bridgeProblem {
                        Text("連携サービス: \(problem)").font(.footnote).foregroundStyle(.orange)
                    }
                }
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "face.smiling.inverse").font(.system(size: 44)).foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 6) {
                            Button(bubble.active ? "アバターをしまう" : "アバターを出す") {
                                if bubble.active { bubble.hide() } else { Task { await bubble.show() } }
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("bubble")
                            if bubble.active, !talker.preparedHere, !session.busy {
                                Button("準備し直す") { Task { await bubble.prepareAgain() } }
                                    .accessibilityIdentifier("bubble-prepare")
                            }
                            Text(bubble.status).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("bubble-status")
                        }
                    }
                } header: {
                    Text("浮かぶ Agent")
                } footer: {
                    Text("Agent の顔が小さな窓になり、どのアプリの上にも残ります。窓をタップして ▶ で話しかけ、⏸ で送ります（話し終われば自動でも送ります）。出している間はマイクが開いたままです（画面上部のオレンジの点）。Agent のポインタが窓に重なると押せないので、窓は画面の端へ寄せて隠すのがおすすめです。")
                }
                Section("待ち方") {
                    Picker("待機する時間", selection: $session.waitSeconds) {
                        Text("90秒").tag(90)
                        Text("10分").tag(600)
                        Text("止めるまで").tag(0)
                    }
                    Toggle("Muse からの指示を受ける", isOn: $session.listenToMuse)
                    Toggle("連携サービスからの指示を受ける", isOn: $session.listenToBridge)
                    Toggle("Cardputer からの指示を受ける", isOn: $session.listenToBoard)
                    Button("Muse連携の設定") { showMuse = true }.disabled(active)
                    Button("連携サービスの設定") { showBridge = true }.disabled(active)
                    Text("待機中は画面をペアリング済みの AI エージェント（Muse 等）へ共有して操作できます。「設定 → 一般 → キーボード → キーボード → 新しいキーボードを追加 → AgentFlick（フルアクセス許可）」をオンにすると、日本語入力もアプリ切替ゼロで行えます。")
                        .font(.caption).foregroundStyle(.secondary)
                }.disabled(active)
                Section("この iPhone から試す") {
                    Button("バッテリー画面を開く") { session.runLocally(PilotSession.batteryPlan) }
                        .accessibilityIdentifier("run-battery")
                    TextEditor(text: $planText)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if let planProblem { Text(planProblem).font(.caption).foregroundStyle(.red) }
                    Button("この手順を実行") { runTypedPlan() }
                }.disabled(active)
                Section("実行の記録") {
                    if session.history.isEmpty { Text("まだありません").foregroundStyle(.secondary) }
                    ForEach(session.history) { record in RecordRow(record: record) }
                }
                Section("診断") {
                    NavigationLink("クリックテスト") { ClickTestView(session: session) }
                    Button("ポインタを調整し直す") { session.recalibrate() }
                }.disabled(active)
            }
            // The agent's picture lives here, always on screen while it is out: iOS floats the window from it only
            // when it is visible, and a row of the list may be scrolled away.
            .overlay(alignment: .bottomTrailing) {
                if bubble.active {
                    AgentBubbleView(bubble: bubble)
                        .frame(width: 120, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("Adv Pilot")
            .onChange(of: scenePhase == .active && showAgent.pending, initial: true) { _, requested in
                guard requested else { return }
                showAgent.pending = false
                Task { await bubble.show() }
            }
            .sheet(isPresented: $showBridge) { BridgeSheet(bridge: bridge) }
            .sheet(isPresented: $showMuse) { MuseSheet(muse: muse) }
        }
        .overlay {
            if talker.state != .idle {
                TalkView(session: session, talker: talker)
            }
        }
    }

    private var phaseText: String {
        switch session.phase {
        case .idle: "停止中"
        case .preparing(let what): what
        case .ready: "準備完了"
        case .waiting:
            session.waitEnds.map { "指示を待っています（\($0.formatted(date: .omitted, time: .standard)) まで）" } ?? "指示を待っています"
        case .running(let what): "実行中 \(what)"
        }
    }

    private func status(_ title: String, _ detail: String, ok: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? .green : .secondary)
            Text(title)
            Spacer()
            Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private func runTypedPlan() {
        do {
            let plan = try PlanText.parse(planText)
            let refused = SafetyPolicy(allowTyping: session.allowTyping).violations(in: plan)
            if let first = refused.first {
                planProblem = "手順 \(first.step + 1) は実行しません（\(first.rule.explanation)）"
                return
            }
            planProblem = nil
            session.runLocally(plan)
        } catch let error as PlanText.ParseError {
            planProblem = (error.line > 0 ? "\(error.line) 行目: " : "") + error.reason.explanation
        } catch {
            planProblem = "手順を読み取れません"
        }
    }
}

private struct MuseSheet: View {
    @ObservedObject var muse: MuseBridge
    @Environment(\.dismiss) private var dismiss
    @State private var pairingJSON = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("状態") {
                    Text(muse.status)
                    if !muse.nodeId.isEmpty {
                        Text("Node ID: \(muse.nodeId)").font(.caption).foregroundStyle(.secondary)
                    }
                    if !muse.lastCommand.isEmpty {
                        Text("最後のコマンド: \(muse.lastCommand)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("ペアリング情報（JSON）を取り込む") {
                    TextEditor(text: $pairingJSON)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
                    Button("保存する") {
                        problem = muse.importPairingJSON(pairingJSON)
                        if problem == nil { pairingJSON = "" }
                    }
                    .disabled(pairingJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if muse.paired {
                    Section {
                        Button("接続テスト") { muse.connect() }
                        Button("ペアリングを解除", role: .destructive) { muse.forget() }
                    }
                }
            }
            .navigationTitle("Muse 連携")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
    }
}

private struct RecordRow: View {
    let record: PilotSession.Record

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: record.report.outcome == .verified ? "checkmark.seal.fill" : "xmark.octagon.fill")
                    .foregroundStyle(record.report.outcome == .verified ? .green : .orange)
                Text(record.at.formatted(date: .omitted, time: .standard))
                Text(record.source).foregroundStyle(.secondary)
            }.font(.footnote)
            Text(PlanText.oneLine(record.plan)).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            if let failed = record.report.failedStep {
                Text("手順 \(failed + 1) で中止: \(record.report.reason.explanation)").font(.caption)
            } else if record.report.outcome == .blocked {
                Text("実行しませんでした: \(record.report.reason.explanation)").font(.caption)
            }
        }
    }
}

extension SafetyPolicy.Rule {
    var explanation: String {
        switch self {
        case .emptyPlan: "手順がありません"
        case .forbiddenLabel: "送信・購入・削除などにつながる文字は押しません"
        case .typingNotAllowed: "文字入力が許可されていません"
        }
    }
}

extension PlanText.Reason {
    var explanation: String {
        switch self {
        case .empty: "手順がありません"
        case .missingHeader: "最初の行は ADVPILOT 1 にしてください"
        case .unsupportedVersion: "対応していない版です"
        case .missingEnd: "最後の行は END にしてください"
        case .textAfterEnd: "END の後に行があります"
        case .unknownVerb: "使えない命令です"
        case .missingArgument: "命令の後ろに対象が必要です"
        case .unexpectedArgument: "この命令に対象は付けられません"
        case .tooManySteps: "手順が多すぎます（16 まで）"
        case .labelLength: "文字は 1〜40 文字にしてください"
        case .tooManyAlternatives: "言い換えは 4 つまでです"
        case .badNumber: "秒数は 0.2〜5 にしてください"
        case .notTypeable: "キーボードで打てない文字が含まれています"
        }
    }
}
#endif
