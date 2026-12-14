#if !LAB_PAD
import UIKit

/// Learns where the pointer lands for a given move by clicking on a cover over our own app:
/// there every click arrives as a touch whose position is exact, so no picture has to be interpreted.
@MainActor
final class PointerCalibrator {
    enum Failure: Error, Equatable { case notFrontmost, noClick, inputFailed, implausible }

    private var window: UIWindow?
    private var touches = [CGPoint]()

    func run(hands: PilotHands, clock: PilotClock) async -> Result<PointerCalibration, Failure> {
        guard UIApplication.shared.applicationState == .active,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })
        else { return .failure(.notFrontmost) }
        cover(scene)
        defer { window?.isHidden = true; window = nil }
        await clock.sleep(0.35)
        let size = scene.screen.bounds.size
        do {
            // Two short probes give a first idea of the gain; they start well below the status bar,
            // whose recording indicator would open a system prompt if clicked.
            let near = try await probe(hands, clock, down: false, dx: 45, dy: 180)
            let far = try await probe(hands, clock, down: false, dx: 135, dy: 360)
            let gx = (far.landed.x - near.landed.x) / 90, gy = (far.landed.y - near.landed.y) / 180
            guard (0.2...3.0).contains(gx), (0.2...3.0).contains(gy) else { return .failure(.implausible) }
            let homeX = near.landed.x - gx * 45
            func units(_ points: Double, _ gain: Double) -> Int { max(0, Int((points / gain / 9).rounded())) * 9 }
            let wide = try await probe(hands, clock, down: false, dx: units(size.width * 0.72 - homeX, gx), dy: units(size.height * 0.70, gy))
            let low = try await probe(hands, clock, down: true, dx: units(size.width * 0.50 - homeX, gx), dy: -units(size.height * 0.22, gy))
            guard let fit = PointerMath.fit([near, far, wide, low], screen: size) else { return .failure(.implausible) }
            return .success(fit)
        } catch let failure as Failure {
            return .failure(failure)
        } catch {
            return .failure(.inputFailed)
        }
    }

    private func probe(_ hands: PilotHands, _ clock: PilotClock, down: Bool, dx: Int, dy: Int) async throws -> PointerMath.Probe {
        // A click anywhere but on our cover would press something we cannot see.
        guard !Task.isCancelled, UIApplication.shared.applicationState == .active, window?.isKeyWindow == true else { throw Failure.notFrontmost }
        let before = touches.count
        do {
            try await hands.send(down ? "home down" : "home")
            if dx != 0 { try await hands.send("move \(dx) 0 \(PointerCalibration.speed)") }
            if dy != 0 { try await hands.send("move 0 \(dy) \(PointerCalibration.speed)") }
            await clock.sleep(0.12)
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active, window?.isKeyWindow == true else { throw Failure.notFrontmost }
            try await hands.send("click")
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.inputFailed
        }
        for _ in 0..<24 where touches.count == before { await clock.sleep(0.05) }
        guard touches.count > before, let landed = touches.last else { throw Failure.noClick }
        return .init(fromHomeDown: down, dx: dx, dy: dy, landed: landed)
    }

    private func cover(_ scene: UIWindowScene) {
        let catcher = TouchCatcher()
        catcher.backgroundColor = UIColor(white: 0.08, alpha: 0.96)
        catcher.onTouch = { [weak self] point in self?.touches.append(point) }
        let label = UILabel()
        label.text = "ポインタを調整しています\n画面に触れずにお待ちください"
        label.numberOfLines = 0; label.textAlignment = .center; label.textColor = .white
        label.font = .preferredFont(forTextStyle: .headline)
        label.translatesAutoresizingMaskIntoConstraints = false
        catcher.addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: catcher.centerXAnchor),
                                     label.centerYAnchor.constraint(equalTo: catcher.centerYAnchor)])
        let host = UIViewController()
        host.view = catcher
        let cover = UIWindow(windowScene: scene)
        cover.windowLevel = .alert + 1
        cover.rootViewController = host
        cover.makeKeyAndVisible()
        touches = []
        window = cover
    }
}

private final class TouchCatcher: UIView {
    var onTouch: ((CGPoint) -> Void)?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first { onTouch?(touch.location(in: nil)) }
    }
}
#endif
