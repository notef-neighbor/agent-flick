#if !LAB_PAD
import AppIntents
import Foundation

/// What shortcut presses and the session around them did: intent modes, routes, why sharing or the Cardputer stopped,
/// audio errors. Debug builds keep the last lines in Caches/intent-trace.txt for device tests; flags, enum names, error
/// codes and function names only, nothing from the screen.
enum IntentTrace {
    static func note(_ line: String) {
        #if DEBUG
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("intent-trace.txt")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let lines = old.split(separator: "\n").suffix(49).map(String.init) + ["\(Date().ISO8601Format()) \(line)"]
        try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        #endif
    }
}

#endif
