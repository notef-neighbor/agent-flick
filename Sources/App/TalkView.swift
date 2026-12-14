#if !LAB_PAD
import SwiftUI

struct TalkView: View {
    @ObservedObject var session: PilotSession
    @ObservedObject var talker: TalkController

    private var phase: TalkPhase { talker.state }
    private var listening: Bool { phase == .listening }
    private var tint: Color { listening ? .mint : .cyan }

    private var detail: String {
        if phase == .preparing, case .preparing(let step) = session.phase { return step }
        return talker.status
    }

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(spacing: 18) {
                    Text("Muse").font(.headline).foregroundStyle(tint)
                    Text(phase.title)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .minimumScaleFactor(0.75)
                        .accessibilityIdentifier("talk-status")
                    Text(detail).font(.headline).fixedSize(horizontal: false, vertical: true)
                    ZStack {
                        Circle().fill(tint.opacity(0.12))
                        Circle().stroke(tint.opacity(0.3), lineWidth: 4)
                        if listening {
                            Circle().trim(from: 0, to: talker.level)
                                .stroke(tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        Image(systemName: phase.symbol).font(.system(size: 60)).foregroundStyle(tint)
                    }
                    .frame(width: 148, height: 148)
                    .padding(.vertical, 12)
                    .accessibilityHidden(true)
                    if phase == .preparing { Text(phase.hint).foregroundStyle(.secondary) }
                    Button { talker.talk() } label: {
                        Label(listening ? "今すぐ送信" : "停止", systemImage: listening ? "arrow.up.circle.fill" : "stop.fill")
                            .font(.title3.bold()).frame(maxWidth: 240, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .tint(tint).foregroundStyle(.black)
                    .accessibilityIdentifier("talk-action")
                    if !talker.heard.isEmpty { Text(talker.heard).foregroundStyle(.secondary) }
                    if !talker.reply.isEmpty { Text(talker.reply).font(.title3) }
                }
                .multilineTextAlignment(.center)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: bounds.size.height, alignment: phase == .preparing ? .top : .center)
            }
        }
        .foregroundStyle(.white)
        .background(Color(red: 0.035, green: 0.075, blue: 0.14).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .accessibilityAddTraits(.isModal)
    }
}
#endif
