import Foundation
import CoreGraphics

// MARK: Fixtures

let phone = CGSize(width: 390, height: 844)
/// Clicks measured on the test device (iPhone 14): units moved from `home` / `home down`, and where they landed.
let measured = PointerMath.fit([
    PointerMath.Probe(fromHomeDown: false, dx: 90, dy: 90, landed: CGPoint(x: 119.7, y: 69.0)),
    PointerMath.Probe(fromHomeDown: false, dx: 180, dy: 270, landed: CGPoint(x: 178.7, y: 207.0)),
    PointerMath.Probe(fromHomeDown: false, dx: 270, dy: 540, landed: CGPoint(x: 260.7, y: 415.7)),
    PointerMath.Probe(fromHomeDown: true, dx: 180, dy: -270, landed: CGPoint(x: 188.7, y: 633.7)),
    PointerMath.Probe(fromHomeDown: true, dx: 90, dy: -90, landed: CGPoint(x: 119.7, y: 775.0)),
], screen: phone)!

// MARK: Kept between launches

expectEqual(SavedCalibration.decode(SavedCalibration.encode(measured), screen: phone), measured,
            "a saved calibration comes back as it was measured")

// MARK: Not trusted

expect(SavedCalibration.decode(SavedCalibration.encode(measured), screen: CGSize(width: 844, height: 390)) == nil,
       "measured on another screen size (here: turned sideways)")
expect(SavedCalibration.decode(SavedCalibration.encode(measured), screen: CGSize(width: 430, height: 932)) == nil,
       "measured on another phone")
expect(SavedCalibration.decode(nil, screen: phone) == nil, "nothing saved yet")
expect(SavedCalibration.decode(Data("not a calibration".utf8), screen: phone) == nil, "unreadable")
var wild = measured
wild.gainX = 50
expect(SavedCalibration.decode(SavedCalibration.encode(wild), screen: phone) == nil,
       "implausible, as no adjustment would have kept it")

finish("SavedCalibrationTests")
