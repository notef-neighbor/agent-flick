#if !LAB_PAD
import SwiftUI

/// Pairing with the owner's instruction relay (the service a remote agent posts its request to).
@MainActor
struct BridgeSheet: View {
    @ObservedObject var bridge: RelayBridge
    @Environment(\.dismiss) private var dismiss
    @State private var gateway = ""
    @State private var code = ""
    @State private var confirmForget = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Adv Pilot Bridge") {
                    Text(bridge.label)
                    if bridge.connected {
                        Button("この端末の連携を解除", role: .destructive) { confirmForget = true }
                    } else {
                        SecureField("接続キー", text: $gateway).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("ワンタイムコード", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("ペアリング") {
                            let (key, once) = (gateway, code)
                            gateway = ""; code = ""
                            Task { await bridge.pair(gateway: key, code: once) }
                        }.disabled(gateway.isEmpty || code.isEmpty)
                    }
                }
                Section {
                    Text("連携すると、待機中だけ指示を取りに行きます。相手に返すのは「確認できた／できなかった／実行しなかった」の一語だけで、画面の内容は送りません。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("連携サービス")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } } }
            .confirmationDialog("連携を解除すると、もう一度ペアリングが必要になります", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("解除する", role: .destructive) { bridge.forget() }
                Button("やめる", role: .cancel) {}
            }
        }
    }
}
#endif
