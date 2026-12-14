import Foundation

let phone = CGSize(width: 390, height: 844)
let standard = ShareStartup.Layout(model: "iPhone14,7", system: "27.2.1", build: "A", screen: phone,
                                   scale: 3, nativeScale: 3, language: "en-US", text: "L", bold: false)
expectEqual(standard.target(nil), CGPoint(x: 195, y: 496))
var other = standard
other.model = "iPhone18,2"
other.system = "28.1"
other.screen = CGSize(width: 375, height: 812)
other.nativeScale = 3.12
other.language = "ja-JP"
other.text = "AX2"
expectEqual(other.target(nil), nil)
let frame = CGRect(x: 47.5, y: 480, width: 280, height: 58)
func profile(_ rect: CGRect) -> ShareStartup.Measurement {
    .init(layout: other, button: rect, stop: "共有を停止")
}
let measured = profile(frame)
let roundTrip = try JSONDecoder().decode(ShareStartup.Measurement.self, from: JSONEncoder().encode(measured))
expectEqual(other.target(roundTrip), CGPoint(x: 187.5, y: 509))
var landscape = other
landscape.screen = CGSize(width: 812, height: 375)
expectEqual(landscape.target(.init(layout: landscape, button: CGRect(x: 106, y: 160, width: 600, height: 52), stop: "Stop Sharing")), nil)
var untested = standard
untested.language = "ja-JP"
expectEqual(untested.target(nil), nil)
untested = standard
untested.bold = true
expectEqual(untested.target(nil), nil)
untested = standard
untested.system = "27.2.2"
expectEqual(untested.target(nil), nil)
untested = standard
untested.text = "XL"
expectEqual(untested.target(nil), nil)
expectEqual(other.target(measured), CGPoint(x: 187.5, y: 509))
for change in 0..<9 {
    var stale = other
    switch change {
    case 0: stale.model += "x"
    case 1: stale.system += ".1"
    case 2: stale.build += "x"
    case 3: stale.screen.width += 1
    case 4: stale.scale = 2
    case 5: stale.nativeScale = 3
    case 6: stale.language = "de"
    case 7: stale.text = "L"
    default: stale.bold.toggle()
    }
    expectEqual(stale.target(measured), nil)
}
for bad in [CGRect.zero, frame.offsetBy(dx: 35, dy: 0), frame.offsetBy(dx: 0, dy: -400),
            frame.offsetBy(dx: 0, dy: 310), frame.insetBy(dx: 0, dy: 12)] {
    expectEqual(other.target(profile(bad)), nil)
}
expectEqual(ShareStartup.backdrop(screen: phone, stop: CGPoint(x: 0.5, y: 0.59)), CGPoint(x: 195, y: 760))
expectEqual(ShareStartup.backdrop(screen: phone, stop: CGPoint(x: 0.5, y: 0.81)), nil)
expectEqual(ShareStartup.backdrop(screen: phone, stop: CGPoint(x: 0.15, y: 0.59)), nil)

let disconnected = ShareStartup.Readiness(sharing: true, calibrated: true, hid: false, paired: true)
expectEqual(disconnected.canWait, true)
expectEqual(disconnected.canControl, false)
expectEqual(ShareStartup.Readiness(sharing: true, calibrated: true, hid: true, paired: false).canControl, false)
expectEqual(ShareStartup.Readiness(sharing: true, calibrated: true, hid: true, paired: true).canControl, true)
expectEqual(ShareStartup.Readiness(sharing: false, calibrated: true, hid: true, paired: true).canWait, false)
expectEqual(ShareStartup.Readiness(sharing: true, calibrated: false, hid: true, paired: true).canWait, false)
expectEqual(ShareStartup.picker(awaiting: true, foregroundInactive: false), .missing)
expectEqual(ShareStartup.picker(awaiting: false, foregroundInactive: false), .finished)
expectEqual(ShareStartup.picker(awaiting: true, foregroundInactive: true), .presented)
expectEqual(ShareStartup.picker(awaiting: true, foregroundInactive: false, pickerActive: false), .missing)
expectEqual(ShareStartup.picker(awaiting: true, foregroundInactive: true, pickerActive: false), .missing)
expectEqual(ShareStartup.preflight(connected: true, calibrated: false, target: false), .calibrate)
expectEqual(ShareStartup.preflight(connected: true, calibrated: false, target: true), .calibrate)
expectEqual(ShareStartup.preflight(connected: true, calibrated: true, target: false), .unmeasured)
expectEqual(ShareStartup.preflight(connected: false, calibrated: false, target: true), .offline)
expectEqual(ShareStartup.preflight(connected: true, calibrated: true, target: true), .automatic)
let stopCenter = CGPoint(x: 0.497, y: 0.59)
let second = CGPoint(x: 0.498, y: 0.591)
let learned = other.learn(first: stopCenter, second: second)
expectEqual(learned?.layout, other)
let saved = try JSONDecoder().decode([ShareStartup.Learned].self, from: JSONEncoder().encode([learned!]))
expectEqual(other.target(nil, learned: saved), CGPoint(x: second.x * 375, y: second.y * 812))
expectEqual(other.target(measured, learned: saved), CGPoint(x: 187.5, y: 509))
expectEqual(standard.target(nil, learned: saved), CGPoint(x: 195, y: 496))
expectEqual(landscape.learn(first: stopCenter, second: second), nil)
for bad in [CGPoint(x: 0.52, y: 0.59), CGPoint(x: 0.497, y: 0.53),
            CGPoint(x: 0.497, y: 0.65), CGPoint(x: CGFloat.nan, y: 0.59)] {
    expectEqual(other.learn(first: bad, second: bad), nil)
    expectEqual(other.target(nil, learned: [.init(layout: other, stop: bad)]), nil)
}
expectEqual(other.learn(first: stopCenter, second: CGPoint(x: 0.497, y: 0.60)), nil)
var changed = other
changed.bold.toggle()
expectEqual(changed.target(nil, learned: saved), nil)
let both = saved + [changed.learn(first: stopCenter, second: second)!]
expectEqual(other.target(nil, learned: both), other.target(nil, learned: saved))
expectEqual(changed.target(nil, learned: both), other.target(nil, learned: saved))
expectEqual(ShareStartup.clickMissed(awaiting: true, choosing: true, sharing: false), true)
expectEqual(ShareStartup.clickMissed(awaiting: false, choosing: false, sharing: false), true)
expectEqual(ShareStartup.clickMissed(awaiting: false, choosing: true, sharing: false), false)
expectEqual(ShareStartup.clickMissed(awaiting: false, choosing: false, sharing: true), false)
finish("ShareStartup")
