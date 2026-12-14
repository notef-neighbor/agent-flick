import SwiftUI

// 別のバンドルIDでビルドする開発用の的（README「別アプリでの試験」）。Adv Pilot 本体には含まれない。
#if LAB_PAD
@main
struct TestPadApp: App {
    var body: some Scene { WindowGroup { TestPad() } }
}
struct TestPad: View {
    @State private var challenge: Int?
    @State private var done = false
    @State private var useText = false
    @State private var labelPad = false
    @State private var stage = 0
    private let paint: [Color] = [.yellow, .cyan, Color(red: 0.92, green: 0.05, blue: 0.95), .white]
    var body: some View {
        GeometryReader { g in
            if labelPad {
                ZStack {
                    Color(red: 0.10, green: 0.13, blue: 0.18)
                    TimelineView(.periodic(from: .now, by: 0.17)) { ctx in
                        Rectangle().fill(.white).opacity(Int(ctx.date.timeIntervalSince1970*6).isMultiple(of: 2) ? 0.35 : 0.08)
                            .frame(width: 8, height: 8)
                    }.position(x:g.size.width*0.03,y:g.size.height*0.94).allowsHitTesting(false)
                    Text("ADV CONTROL PANEL").font(.title2.bold()).foregroundStyle(.white)
                        .position(x:g.size.width*0.5,y:g.size.height*0.28)
                    Button {
                        done = true
                    } label: {
                        Text(done ? "LAMP IS ON" : "TOGGLE LAMP").font(.headline.bold())
                            .foregroundStyle(.white).padding(18)
                            .background(done ? Color.green.opacity(0.75) : Color.blue)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain)
                        .position(x:g.size.width*0.68,y:g.size.height*0.66)
                }
            } else { ZStack {
                Button {
                    guard challenge != nil && !done else { return }
                    if useText {
                        stage = min(stage + 1, ProbeLogic.labels.count - 1)
                        done = stage == ProbeLogic.labels.count - 1
                    } else { done = true }
                } label: {
                    (done ? Color(red: 0.01, green: 0.65, blue: 0.19) : Color(red: 0.75, green: 0.10, blue: 0.12))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(Text(useText ? ProbeLogic.labels[stage] : (done ? "ADV TEST PAD  /  CLICK RECEIVED" : "ADV TEST PAD  /  WAITING"))
                            .font(useText ? .title2.bold() : .caption.bold()).foregroundStyle(.white).allowsHitTesting(false))
                }.buttonStyle(.plain)
                if let code = challenge {
                    TimelineView(.periodic(from: .now, by: 0.2)) { context in
                        Circle().fill(.black).opacity(Int(context.date.timeIntervalSince1970 * 5).isMultiple(of: 2) ? 0.3 : 0.04)
                            .frame(width: 14, height: 14)
                    }.position(x: g.size.width * 0.5, y: g.size.height * 0.17).allowsHitTesting(false)
                    ForEach(0..<4, id: \.self) { i in
                        Rectangle().fill(paint[(code >> (6 - i * 2)) & 3])
                            .frame(width: g.size.width * 0.20, height: g.size.height * 0.14)
                            .position(x: g.size.width * (i % 2 == 0 ? 0.25 : 0.75),
                                      y: g.size.height * (i < 2 ? 0.68 : 0.32))
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        }
        .ignoresSafeArea()
        .onOpenURL { url in
            let code = Int(url.lastPathComponent)
            challenge = code.flatMap { (0...255).contains($0) ? $0 : nil }
            done = false; stage = 0; useText = url.host == "text"; labelPad = url.host == "label"
        }
    }
}
#endif
