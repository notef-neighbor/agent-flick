import Foundation
import CoreGraphics

/// A pointer calibration kept between launches, so the pointer adjustment runs once rather than on every start.
/// Trusted only for the screen size it was measured on. A changed pointer speed in Settings cannot be seen from
/// here; it shows as missed clicks, and 「ポインタを調整し直す」 measures again.
enum SavedCalibration {
    private struct Stored: Codable {
        let width, height, homeX, homeY, homeDownX, homeDownY, gainX, gainY: Double
    }

    static func encode(_ c: PointerCalibration) -> Data? {
        try? JSONEncoder().encode(Stored(width: c.screen.width, height: c.screen.height, homeX: c.home.x, homeY: c.home.y,
                                         homeDownX: c.homeDown.x, homeDownY: c.homeDown.y, gainX: c.gainX, gainY: c.gainY))
    }

    static func decode(_ data: Data?, screen: CGSize) -> PointerCalibration? {
        guard let data, let s = try? JSONDecoder().decode(Stored.self, from: data),
              s.width == screen.width, s.height == screen.height else { return nil }
        let c = PointerCalibration(screen: screen, home: CGPoint(x: s.homeX, y: s.homeY),
                                   homeDown: CGPoint(x: s.homeDownX, y: s.homeDownY), gainX: s.gainX, gainY: s.gainY)
        return PointerMath.isPlausible(c) ? c : nil
    }
}
