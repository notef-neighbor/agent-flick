#if !LAB_PAD
import UIKit

extension ShareStartup.Layout {
    @MainActor static var current: Self? {
        var info = utsname()
        let app = UIApplication.shared
        guard uname(&info) == 0, UIDevice.current.userInterfaceIdiom == .phone,
              app.connectedScenes.count == 1, let scene = app.connectedScenes.first as? UIWindowScene,
              scene.effectiveGeometry.interfaceOrientation == .portrait,
              let language = Locale.preferredLanguages.first else { return nil }
        let screen = scene.screen
        let model = withUnsafeBytes(of: info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let category = app.preferredContentSizeCategory
        return Self(model: model, system: UIDevice.current.systemVersion, build: ProcessInfo.processInfo.operatingSystemVersionString,
                    screen: screen.bounds.size, scale: screen.scale, nativeScale: screen.nativeScale,
                    language: language, text: category == .large ? "L" : category.rawValue, bold: UIAccessibility.isBoldTextEnabled)
    }

    private static let key = "sharePickerMeasurement.v1"

    var measurement: ShareStartup.Measurement? {
        guard let data = UserDefaults.standard.data(forKey: Self.key),
              let value = try? JSONDecoder().decode(ShareStartup.Measurement.self, from: data),
              value.layout == self else { return nil }
        return value
    }

    private static let learnedKey = "sharePickerLearned.v1"

    private var learned: [ShareStartup.Learned] {
        guard let data = UserDefaults.standard.data(forKey: Self.learnedKey) else { return [] }
        return (try? JSONDecoder().decode([ShareStartup.Learned].self, from: data)) ?? []
    }

    var registeredPoint: CGPoint? { target(measurement, learned: learned) }

    @MainActor func remember(first: CGPoint, second: CGPoint) {
        guard Self.current == self, registeredPoint == nil,
              let entry = learn(first: first, second: second) else { return }
        let entries = learned.filter { $0.layout != self } + [entry]
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: Self.learnedKey)
        IntentTrace.note("picker learned")
    }

    @MainActor func forget() {
        let kept = learned.filter { $0.layout != self }
        guard kept.count != learned.count, let data = try? JSONEncoder().encode(kept) else { return }
        UserDefaults.standard.set(data, forKey: Self.learnedKey)
        IntentTrace.note("picker forgot")
    }

    #if DEBUG
    // The system picker belongs to SpringBoard. Only the UI test can measure its button before consent.
    @MainActor static func measure(_ session: PilotSession) async -> String {
        let env = ProcessInfo.processInfo.environment
        let defaults = UserDefaults.standard
        let pending = key + ".pending"
        guard let token = env["PICKER_RUN"], UUID(uuidString: token) != nil else { return "invalid run" }
        for _ in 0..<50 where UIApplication.shared.applicationState != .active { await session.clock.sleep(0.1) }
        guard UIApplication.shared.applicationState == .active, let layout = current else { return "no layout" }
        if let raw = env["PICKER_FRAME"] {
            defer { defaults.removeObject(forKey: pending) }
            guard let saved = defaults.dictionary(forKey: pending), saved["run"] as? String == token,
                  let data = saved["layout"] as? Data, (try? JSONDecoder().decode(Self.self, from: data)) == layout,
                  let frame = try? JSONDecoder().decode(CGRect.self, from: Data(raw.utf8)),
                  let stop = env["PICKER_STOP"], !stop.isEmpty else { return "layout changed" }
            let value = ShareStartup.Measurement(layout: layout, button: frame, stop: stop)
            guard layout.target(value) != nil, let encoded = try? JSONEncoder().encode(value) else { return "invalid frame" }
            defaults.set(encoded, forKey: key)
            return "picker saved"
        }
        guard let data = try? JSONEncoder().encode(layout) else { return "no layout" }
        defaults.set(["run": token, "layout": data], forKey: pending)
        session.screen.start()
        return "picker presented"
    }
    #endif
}
#endif
