import Foundation

enum ShareStartup {
    struct Measurement: Codable {
        let layout: Layout
        let button: CGRect
        let stop: String
    }

    struct Learned: Codable, Equatable {
        let layout: Layout
        let stop: CGPoint
    }

    struct Layout: Codable, Equatable {
        var model, system, build: String
        var screen: CGSize
        var scale, nativeScale: CGFloat
        var language, text: String
        var bold: Bool

        private func position(_ stop: CGPoint) -> CGPoint? {
            guard ShareStartup.backdrop(screen: screen, stop: stop) != nil else { return nil }
            let point = CGPoint(x: stop.x * screen.width, y: stop.y * screen.height)
            // Use the same 4 pt centring tolerance as the measured button.
            return abs(point.x - screen.width / 2) <= 4 ? point : nil
        }

        func learn(first: CGPoint, second: CGPoint) -> Learned? {
            // Allow 3 pt of OCR jitter between frames, well below the pointer's scatter.
            guard let a = position(first), let b = position(second),
                  hypot(a.x - b.x, a.y - b.y) <= 3 else { return nil }
            return Learned(layout: self, stop: second)
        }

        func target(_ measured: Measurement?, learned: [Learned] = []) -> CGPoint? {
            guard screen.width > 0, screen.height > screen.width else { return nil }
            if let measured, measured.layout == self {
                let b = measured.button
                // Keep at least 22 pt clearance for the calibrated pointer's 10–15 pt scatter.
                guard b.size.width >= screen.width * 0.4, b.size.height >= 44,
                      CGRect(origin: .zero, size: screen).contains(b),
                      abs(b.midX - screen.width / 2) <= 4,
                      (0.4...0.75).contains(b.midY / screen.height) else { return nil }
                return CGPoint(x: b.midX, y: b.midY)
            }
            guard model == "iPhone14,7", system == "27.2.1", screen == CGSize(width: 390, height: 844),
                  scale == 3, nativeScale == 3, language.split(separator: "-").first == "en",
                  text == "L", !bold else {
                guard let match = learned.first(where: { $0.layout == self }) else { return nil }
                return position(match.stop)
            }
            return CGPoint(x: 195, y: 496)
        }
    }

    static func backdrop(screen: CGSize, stop: CGPoint) -> CGPoint? {
        // Only the centred, compact sheet leaves a known margin below the last button.
        guard (0.42...0.58).contains(stop.x), (0.54...0.64).contains(stop.y),
              screen.height > screen.width, screen.height >= 640 else { return nil }
        return CGPoint(x: screen.width / 2, y: (screen.height * 0.9).rounded())
    }
}

extension ShareStartup {
    struct Readiness {
        let sharing, calibrated, hid, paired: Bool
        var canWait: Bool { sharing && calibrated }
        var canControl: Bool { canWait && hid && paired }
    }

    enum Picker { case finished, missing, presented }
    static func picker(awaiting: Bool, foregroundInactive: Bool, pickerActive: Bool = true) -> Picker {
        guard awaiting else { return .finished }
        return foregroundInactive && pickerActive ? .presented : .missing
    }

    static func clickMissed(awaiting: Bool, choosing: Bool, sharing: Bool) -> Bool {
        // A chosen display keeps `choosing` true until its capture has started; a cancel clears it at once.
        awaiting || !(choosing || sharing)
    }

    enum Preflight { case offline, calibrate, unmeasured, automatic }
    static func preflight(connected: Bool, calibrated: Bool, target: Bool) -> Preflight {
        guard connected else { return .offline }
        guard calibrated else { return .calibrate }
        return target ? .automatic : .unmeasured
    }
}
