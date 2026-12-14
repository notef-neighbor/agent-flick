#if !LAB_PAD
import SwiftUI

/// The basic health check: the pointer is sent to the red area and clicks once; the area turns green when the
/// click arrives, and the screen capture has to see that change too.
@MainActor
struct ClickTestView: View {
    @ObservedObject var session: PilotSession
    @State private var tapped = false
    @State private var armed = false
    @State private var region = CGRect.zero

    var body: some View {
        VStack(spacing: 16) {
            Button {
                if armed { tapped = true }
            } label: {
                VStack(spacing: 10) {
                    Image(systemName: tapped ? "checkmark.circle.fill" : "scope").font(.system(size: 37))
                    Text(tapped ? "クリックを検出" : "テスト領域").font(.title2.bold())
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tapped ? Color(red: 0.01, green: 0.68, blue: 0.25) : Color(red: 0.71, green: 0.12, blue: 0.14))
                .clipShape(RoundedRectangle(cornerRadius: 22))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("probe-target")
            .frame(height: 240)
            .background(GeometryReader { proxy in
                Color.clear.onAppear { region = proxy.frame(in: .global) }
                    .onChange(of: proxy.frame(in: .global)) { _, frame in region = frame }
            })
            Text(session.note).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("click-test-note")
            Button("クリックテストを実行") {
                tapped = false; armed = true
                session.clickTest(region: region) { tapped }
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.busy)
            .accessibilityIdentifier("click-test-run")
            Text("準備（接続・画面収録・ポインタの調整）が済んでいなければ先に行い、そのあと赤い領域の中央を1回だけクリックします。")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(20)
        .navigationTitle("クリックテスト")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
