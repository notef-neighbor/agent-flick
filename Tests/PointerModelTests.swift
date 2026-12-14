import Foundation
import CoreGraphics

/// Runs a group of checks where it is written, so that none can be defined and then left out of the run, and names the
/// group when one of its checks fails (a failed expectation only gives its line).
func rule(_ name: String, _ checks: () -> Void) {
    let failedBefore = Check.failures
    checks()
    if Check.failures > failedBefore { FileHandle.standardError.write(Data("  ^ \(name)\n".utf8)) }
}

// MARK: Fixtures

func probe(_ fromHomeDown: Bool, _ dx: Int, _ dy: Int, _ x: Double, _ y: Double) -> PointerMath.Probe {
    PointerMath.Probe(fromHomeDown: fromHomeDown, dx: dx, dy: dy, landed: CGPoint(x: x, y: y))
}

/// Clicks measured on the test device (iPhone 14, 390 x 844 pt): units moved from `home` / `home down`, and where the click landed.
enum DeviceClicks {
    static let screen = CGSize(width: 390, height: 844)
    static let fromHome = [
        probe(false, 90, 90, 119.7, 69.0), probe(false, 180, 270, 178.7, 207.0), probe(false, 270, 540, 260.7, 415.7),
        probe(false, 90, 720, 119.7, 561.0), probe(false, 333, 900, 305.3, 699.7), probe(false, 0, 450, 47.3, 354.7),
        probe(false, 369, 90, 332.0, 72.3),
    ]
    static let fromHomeDown = [
        probe(true, 180, -270, 188.7, 633.7), probe(true, 90, -90, 119.7, 775.0), probe(true, 270, -540, 257.7, 423.7),
        probe(true, 0, -450, 47.3, 492.7),
    ]
    static let all = fromHome + fromHomeDown
}

func calibration(homeX: Double = 47, homeY: Double = 0, homeDownY: Double = 844, gainX: Double = 0.78, gainY: Double = 0.78)
    -> PointerCalibration {
    PointerCalibration(screen: DeviceClicks.screen, home: CGPoint(x: homeX, y: homeY), homeDown: CGPoint(x: homeX, y: homeDownY),
                       gainX: gainX, gainY: gainY)
}

func landing(_ fromHomeDown: Bool, _ dx: Int, _ dy: Int, _ c: PointerCalibration) -> CGPoint {
    let corner = fromHomeDown ? c.homeDown : c.home
    return CGPoint(x: corner.x + c.gainX * Double(dx), y: corner.y + c.gainY * Double(dy))
}

/// Probes that land exactly where `c` says, so that `fit` has one right answer.
func exact(_ moves: [(Bool, Int, Int)], _ c: PointerCalibration) -> [PointerMath.Probe] {
    moves.map { PointerMath.Probe(fromHomeDown: $0.0, dx: $0.1, dy: $0.2, landed: landing($0.0, $0.1, $0.2, c)) }
}

func gap(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

func same(_ a: PointerCalibration?, _ b: PointerCalibration) -> Bool {
    guard let a else { return false }
    return a.screen == b.screen && gap(a.home, b.home) < 1e-6 && gap(a.homeDown, b.homeDown) < 1e-6
        && abs(a.gainX - b.gainX) < 1e-9 && abs(a.gainY - b.gainY) < 1e-9
}

// MARK: fit

rule("fit: the device rows") {
    let home = DeviceClicks.fromHome, down = DeviceClicks.fromHomeDown
    let picks: [(name: String, rows: [PointerMath.Probe])] = [
        ("3 home rows + 1 home down row", [home[0], home[1], home[2], down[0]]),
        ("2 home rows + 1 home down row", [home[0], home[4], down[1]]),
        ("rows near the screen edges", [home[3], home[5], home[6], down[2]]),
        ("every row", DeviceClicks.all),
    ]
    for (name, rows) in picks {
        guard let c = PointerMath.fit(rows, screen: DeviceClicks.screen) else { expect(false, "\(name): no calibration"); continue }
        expectEqual(c.screen, DeviceClicks.screen, name)
        expect((40...55).contains(c.home.x), "\(name): home.x \(c.home.x)")
        expectEqual(c.homeDown.x, c.home.x, "\(name): the corners share x")
        expect(abs(c.home.y) <= 8, "\(name): home.y \(c.home.y)")
        expect(abs(c.homeDown.y - 844) <= 8, "\(name): homeDown.y \(c.homeDown.y)")
        expect((0.72...0.84).contains(c.gainX), "\(name): gainX \(c.gainX)")
        expect((0.72...0.84).contains(c.gainY), "\(name): gainY \(c.gainY)")
        for row in DeviceClicks.all {
            let miss = gap(landing(row.fromHomeDown, row.dx, row.dy, c), row.landed)
            expect(miss <= 20, "\(name): row \(row.dx) \(row.dy) predicted \(miss) pt away")
        }
    }
}

rule("fit: least squares") {
    // x pools all five probes; y gives each corner its own offset and both one slope: (16200 + 17000) / (20000 + 20000).
    let probes = [probe(false, 0, 0, 50, 2), probe(false, 100, 100, 130, 80), probe(false, 200, 200, 206, 164),
                  probe(true, 100, -100, 128, 770), probe(true, 100, -300, 128, 600)]
    let want = PointerCalibration(screen: DeviceClicks.screen, home: CGPoint(x: 50.4, y: -1), homeDown: CGPoint(x: 50.4, y: 851),
                                  gainX: 0.78, gainY: 0.83)
    expect(same(PointerMath.fit(probes, screen: DeviceClicks.screen), want), "hand-computed")
    expect(same(PointerMath.fit(probes.reversed(), screen: DeviceClicks.screen), want), "probe order does not matter")
}

rule("fit: two home probes that differ in dx and in dy, and a home down probe") {
    let c = calibration()
    let cases: [(name: String, moves: [(Bool, Int, Int)], determined: Bool)] = [
        ("no probes", [], false),
        ("no home down probe", [(false, 90, 90), (false, 180, 270), (false, 270, 540)], false),
        ("no home probe", [(true, 90, -90), (true, 180, -270), (true, 270, -540)], false),
        ("one home probe", [(false, 90, 90), (true, 180, -270)], false),
        ("home probes share dx", [(false, 90, 90), (false, 90, 270), (true, 180, -270)], false),
        ("home probes share dy", [(false, 90, 90), (false, 180, 90), (true, 180, -270)], false),
        ("the same home probe twice", [(false, 90, 90), (false, 90, 90), (true, 180, -270), (true, 270, -540)], false),
        ("only home down probes differ in dx", [(false, 90, 90), (false, 90, 270), (true, 180, -270), (true, 270, -540)], false),
        ("only home down probes differ in dy", [(false, 90, 90), (false, 180, 90), (true, 180, -270), (true, 270, -540)], false),
        ("two home probes + one home down probe", [(false, 90, 90), (false, 180, 270), (true, 180, -270)], true),
        ("dx and dy differ on different pairs", [(false, 90, 90), (false, 180, 90), (false, 90, 270), (true, 0, -90)], true),
    ]
    for (name, moves, determined) in cases {
        let fitted = PointerMath.fit(exact(moves, c), screen: DeviceClicks.screen)
        expect(determined ? same(fitted, c) : fitted == nil, name)
    }
}

rule("fit: implausible calibrations") {
    let moves = [(false, 9, 18), (false, 45, 90), (false, 90, 180), (true, 45, -90), (true, 18, -180)]
    let cases: [(name: String, c: PointerCalibration, plausible: Bool)] = [
        ("measured values", calibration(), true),
        ("gainX 0.21", calibration(gainX: 0.21), true), ("gainX 0.19", calibration(gainX: 0.19), false),
        ("gainX 2.99", calibration(gainX: 2.99), true), ("gainX 3.01", calibration(gainX: 3.01), false),
        ("gainY 0.21", calibration(gainY: 0.21), true), ("gainY 0.19", calibration(gainY: 0.19), false),
        ("gainY 2.99", calibration(gainY: 2.99), true), ("gainY 3.01", calibration(gainY: 3.01), false),
        ("mirrored x", calibration(gainX: -0.78), false), ("mirrored y", calibration(gainY: -0.78), false),
        ("home.x 0.5", calibration(homeX: 0.5), true), ("home.x -0.5", calibration(homeX: -0.5), false),
        ("home.x 97", calibration(homeX: 97), true), ("home.x 98", calibration(homeX: 98), false),
        ("home.y -7.5", calibration(homeY: -7.5), true), ("home.y -8.5", calibration(homeY: -8.5), false),
        ("home.y 84", calibration(homeY: 84), true), ("home.y 85", calibration(homeY: 85), false),
        ("homeDown.y 760", calibration(homeDownY: 760), true), ("homeDown.y 759", calibration(homeDownY: 759), false),
        ("homeDown.y 851.5", calibration(homeDownY: 851.5), true), ("homeDown.y 852.5", calibration(homeDownY: 852.5), false),
    ]
    for (name, c, plausible) in cases {
        let fitted = PointerMath.fit(exact(moves, c), screen: DeviceClicks.screen)
        expect(plausible ? same(fitted, c) : fitted == nil, name)
    }
}

rule("fit: a probe more than 20 pt from the model") {
    let c = calibration()
    // Probes 2 and 5 sit at the mean dx of all six, probe 2 also at the mean dy of the five home probes. There the slopes
    // do not react and the offset takes up 1/6 of an x shift and 1/5 of a y shift, which leaves 5/6 and 4/5 as residual.
    func fitted(probe index: Int, movedBy x: Double, _ y: Double) -> PointerCalibration? {
        var probes = exact([(false, 0, 0), (false, 90, 180), (false, 180, 360), (false, 270, 540), (false, 360, 720),
                            (true, 180, -360)], c)
        let was = probes[index]
        probes[index] = probe(was.fromHomeDown, was.dx, was.dy, was.landed.x + x, was.landed.y + y)
        return PointerMath.fit(probes, screen: DeviceClicks.screen)
    }
    expect(same(fitted(probe: 2, movedBy: 0, 0), c), "no residual")
    expect(fitted(probe: 2, movedBy: 23, 0) != nil, "19.2 pt in x")
    expect(fitted(probe: 2, movedBy: 25, 0) == nil, "20.8 pt in x")
    expect(fitted(probe: 2, movedBy: 0, -24) != nil, "19.2 pt in y")
    expect(fitted(probe: 2, movedBy: 0, -26) == nil, "20.8 pt in y")
    expect(fitted(probe: 2, movedBy: 17, 17) != nil, "14.2 and 13.6 pt: 19.6 pt away")
    expect(fitted(probe: 2, movedBy: 19, 19) == nil, "15.8 and 15.2 pt: 21.9 pt away")
    expect(fitted(probe: 5, movedBy: -23, 0) != nil, "home down probe 19.2 pt in x")
    expect(fitted(probe: 5, movedBy: -25, 0) == nil, "home down probe 20.8 pt in x")
}

rule("fit: input that is no measurement") {
    let good = exact([(false, 90, 90), (false, 180, 270), (true, 180, -270)], calibration())
    expect(PointerMath.fit(good, screen: .zero) == nil, "no screen")
    expect(PointerMath.fit(good, screen: CGSize(width: -390, height: -844)) == nil, "negative screen")
    expect(PointerMath.fit(good, screen: CGSize(width: Double.nan, height: 844)) == nil, "screen width is not a number")
    expect(PointerMath.fit(good, screen: CGSize(width: Double.infinity, height: 844)) == nil, "endlessly wide screen")
    expect(PointerMath.fit(good, screen: CGSize(width: 390, height: Double.infinity)) == nil, "endlessly tall screen")
    expect(PointerMath.fit(good + [probe(false, 45, 45, .nan, 35)], screen: DeviceClicks.screen) == nil, "a landing is not a number")
    expect(PointerMath.fit(good + [probe(false, 45, 45, 82, .infinity)], screen: DeviceClicks.screen) == nil, "a landing is infinite")
}

// MARK: approach, correction

rule("approach: from the vertically nearer corner") {
    let c = calibration()
    func fromHomeDown(_ y: Double, _ c: PointerCalibration) -> Bool { PointerMath.approach(to: CGPoint(x: 200, y: y), c).fromHomeDown }
    expect(!fromHomeDown(100, c), "high target")
    expect(fromHomeDown(700, c), "low target")
    expect(!fromHomeDown(421, c), "just above the middle")
    expect(fromHomeDown(423, c), "just below the middle")
    expect(!fromHomeDown(422, c), "equally far from both")
    expect(!fromHomeDown(435, calibration(homeY: 40)), "the corners decide, not the middle of the screen")
    expect(fromHomeDown(415, calibration(homeDownY: 800)), "the calibrated home down, not the bottom of the screen")
}

rule("approach: back to where the device rows landed") {
    let high = PointerMath.approach(to: CGPoint(x: 119.7, y: 69.0), calibration())
    expectEqual([high.dx, high.dy], [90, 90], "home, 90, 90 landed at (119.7, 69.0)")
    expect(!high.fromHomeDown && gap(high.lands, CGPoint(x: 47 + 0.78 * 90, y: 0.78 * 90)) < 1e-9, "lands (117.2, 70.2)")
    let low = PointerMath.approach(to: CGPoint(x: 188.7, y: 633.7), calibration())
    expectEqual([low.dx, low.dy], [180, -270], "home down, 180, -270 landed at (188.7, 633.7)")
    expect(low.fromHomeDown && gap(low.lands, CGPoint(x: 47 + 0.78 * 180, y: 844 - 0.78 * 270)) < 1e-9, "lands (187.4, 633.4)")

    guard let fitted = PointerMath.fit(DeviceClicks.all, screen: DeviceClicks.screen) else { expect(false, "no calibration"); return }
    var fromTheNearerCorner = 0
    for row in DeviceClicks.all {
        let way = PointerMath.approach(to: row.landed, fitted)
        guard way.fromHomeDown == row.fromHomeDown else { continue }
        fromTheNearerCorner += 1
        expect(abs(way.dx - row.dx) <= 9 && abs(way.dy - row.dy) <= 9, "\(row.dx) \(row.dy) landed where \(way.dx) \(way.dy) aims")
    }
    expectEqual(fromTheNearerCorner, 9, "device rows that started from the nearer corner")
}

rule("approach: whole reports, away from the corner, to where the model lands within half a report of the target") {
    let c = calibration(homeX: 47.3, homeY: -1.2, homeDownY: 845.1, gainX: 0.76, gainY: 0.81)
    var targets = 0, partReports = 0, intoTheCorner = 0, offTheModel = 0, farFromTarget = 0
    for x in stride(from: 48.0, through: 390, by: 7.3) {
        for y in stride(from: 0.0, through: 844, by: 9.7) {
            let way = PointerMath.approach(to: CGPoint(x: x, y: y), c)
            targets += 1
            if way.dx % 9 != 0 || way.dy % 9 != 0 { partReports += 1 }
            if way.dx < 0 || (way.fromHomeDown ? way.dy > 0 : way.dy < 0) { intoTheCorner += 1 }
            if gap(way.lands, landing(way.fromHomeDown, way.dx, way.dy, c)) > 1e-9 { offTheModel += 1 }
            if abs(way.lands.x - x) > 4.5 * c.gainX + 1e-9 || abs(way.lands.y - y) > 4.5 * c.gainY + 1e-9 { farFromTarget += 1 }
        }
    }
    expect(targets > 4000, "targets all over the screen")
    expectEqual(partReports, 0, "units that are not multiples of 9")
    expectEqual(intoTheCorner, 0, "dx < 0, or dy pointing out of the screen")
    expectEqual(offTheModel, 0, "lands != corner + gain * units")
    expectEqual(farFromTarget, 0, "lands more than 4.5 * gain from the target")
}

rule("approach: targets beyond a corner") {
    let c = calibration(homeY: 20, homeDownY: 830)
    let left = PointerMath.approach(to: CGPoint(x: 10, y: 100), c)
    expect(left.dx == 0 && left.lands.x == 47, "target left of the corner")
    let above = PointerMath.approach(to: CGPoint(x: 200, y: 2), c)
    expect(!above.fromHomeDown && above.dy == 0 && above.lands.y == 20, "target above home")
    let below = PointerMath.approach(to: CGPoint(x: 200, y: 843), c)
    expect(below.fromHomeDown && below.dy == 0 && below.lands.y == 830, "target below home down")
}

rule("correction: the nearest whole report on each axis") {
    func units(_ x: Double, _ y: Double, _ c: PointerCalibration) -> [Int] {
        let fix = PointerMath.correction(from: CGPoint(x: 100, y: 300), to: CGPoint(x: 100 + x, y: 300 + y), c)
        return [fix.dx, fix.dy]
    }
    let c = calibration(gainX: 0.5, gainY: 1)
    expectEqual(units(0, 0, c), [0, 0], "already there")
    expectEqual(units(45, 45, c), [90, 45], "each axis has its own gain")
    expectEqual(units(-45, -45, c), [-90, -45], "left and up are negative")
    expectEqual(units(2, 4, c), [0, 0], "under half a report")
    expectEqual(units(2.5, 5, c), [9, 9], "over half a report")
    expectEqual(units(2.25, 4.5, c), [9, 9], "half a report rounds away from zero")
    expectEqual(units(-2.25, -4.5, c), [-9, -9], "half a report rounds away from zero, both ways")
    expectEqual(units(70.2, -35.1, calibration()), [90, -45], "0.78 pt per unit")
    expectEqual(units(31, -64, calibration()), [36, -81], "nearest report: 39.7 -> 36, -82.1 -> -81")
    let across = PointerMath.correction(from: .zero, to: CGPoint(x: 390, y: 844), calibration(gainX: 0.2, gainY: 0.2))
    expectEqual([across.dx, across.dy], [1953, 4221], "corner to corner at the lowest plausible gain")
}

rule("approach, correction: numbers that are no distance move nothing") {
    let stuck = calibration(gainX: 0, gainY: 0), target = CGPoint(x: 200, y: 300)
    let fix = PointerMath.correction(from: CGPoint(x: 100, y: 100), to: target, stuck)
    expectEqual([fix.dx, fix.dy], [0, 0], "zero gain")
    let way = PointerMath.approach(to: target, stuck)
    expectEqual([way.dx, way.dy], [0, 0], "zero gain from a corner")
    let lost = PointerMath.correction(from: CGPoint(x: Double.nan, y: .infinity), to: target, calibration())
    expectEqual([lost.dx, lost.dy], [0, 0], "unknown position")
    let far = PointerMath.correction(from: .zero, to: CGPoint(x: 1e300, y: -1e300), calibration())
    expectEqual([far.dx, far.dy], [0, 0], "a distance no screen has")
    let unit = calibration(gainX: 1, gainY: 1)
    let longest = PointerMath.correction(from: .zero, to: CGPoint(x: 90_000, y: -90_000), unit)
    expectEqual([longest.dx, longest.dy], [90_000, -90_000], "10 000 reports are still a move")
    let beyond = PointerMath.correction(from: .zero, to: CGPoint(x: 90_005, y: -90_005), unit)
    expectEqual([beyond.dx, beyond.dy], [0, 0], "10 001 reports are not")
}

// MARK: pointerShift

typealias Patch = (x: Int, y: Int, w: Int, h: Int)

/// Synthetic 96 x 208 frames: dark background, lit patches. Positions are in cells; a cell spans index ..< index + 1.
enum Frames {
    static let columns = 96, rows = 208
    static func frame(_ lit: [Patch], level: UInt8 = 110) -> ProbeLogic.Grid {
        var gray = [UInt8](repeating: 24, count: columns * rows)
        for patch in lit {
            for y in patch.y..<(patch.y + patch.h) { for x in patch.x..<(patch.x + patch.w) { gray[y * columns + x] = level } }
        }
        return ProbeLogic.Grid(width: columns, height: rows, gray: gray)
    }
    static func spot(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x / Double(columns), y: y / Double(rows)) }
    static func reach(_ x: Double, _ y: Double) -> CGSize { CGSize(width: x / Double(columns), height: y / Double(rows)) }
}

func pointer(_ x: Int, _ y: Int) -> Patch { (x, y, 6, 6) }

func shift(_ before: [Patch], _ after: [Patch], from start: (Double, Double), to end: (Double, Double),
           reach: (Double, Double) = (8, 8), level: UInt8 = 110) -> (start: CGPoint, end: CGPoint)? {
    PointerMath.pointerShift(before: Frames.frame(before, level: level), after: Frames.frame(after, level: level),
                             expectedStart: Frames.spot(start.0, start.1), expectedEnd: Frames.spot(end.0, end.1),
                             radius: Frames.reach(reach.0, reach.1))
}

func found(_ shift: (start: CGPoint, end: CGPoint)?, _ start: (Double, Double), _ end: (Double, Double)) -> Bool {
    guard let shift else { return false }
    return gap(shift.start, Frames.spot(start.0, start.1)) < 1e-9 && gap(shift.end, Frames.spot(end.0, end.1)) < 1e-9
}

rule("pointerShift: a 6 x 6 pointer that moved") {
    let dot = [pointer(30, 100)]
    expect(found(shift(dot, [pointer(41, 100)], from: (33, 103), to: (44, 103)), (33, 103), (44, 103)), "11 cells right")
    expect(found(shift(dot, [pointer(41, 100)], from: (35, 101), to: (42, 106)), (33, 103), (44, 103)), "expected a few cells off")
    expect(found(shift(dot, [pointer(19, 100)], from: (33, 103), to: (22, 103)), (33, 103), (22, 103)), "11 cells left")
    expect(found(shift(dot, [pointer(30, 89)], from: (33, 103), to: (33, 92)), (33, 103), (33, 92)), "11 cells up")
    expect(found(shift(dot, [pointer(38, 108)], from: (33, 103), to: (41, 111)), (33, 103), (41, 111)), "8 right, 8 down")
    expect(shift(dot, dot, from: (33, 103), to: (44, 103)) == nil, "the pointer did not move")
    expect(shift([], [], from: (33, 103), to: (44, 103)) == nil, "nothing on the screen changed")
}

rule("pointerShift: only what changed inside the windows") {
    let dot = [pointer(30, 100)], banner: Patch = (50, 20, 40, 60), wall: Patch = (36, 60, 40, 80)
    expect(found(shift(dot, [pointer(41, 100), banner], from: (33, 103), to: (44, 103)), (33, 103), (44, 103)),
           "a 40 x 60 change elsewhere")
    expect(shift(dot, dot + [banner], from: (33, 103), to: (44, 103)) == nil, "only something else changed")
    expect(found(shift(dot, [pointer(19, 100), wall], from: (28, 103), to: (22, 103)), (33, 103), (22, 103)),
           "a change that touches the pointer from outside its window")
    // Windows that end where the pointer's picture ends, and a change that begins in the very next row or column.
    let slabs: [(side: String, slab: Patch, reach: (Double, Double))] = [
        ("below", (10, 106, 60, 40), (8, 3)), ("above", (10, 60, 60, 40), (8, 3)),
        ("the left of", (5, 80, 25, 50), (3, 8)), ("the right of", (47, 80, 30, 50), (3, 8)),
    ]
    for (side, slab, reach) in slabs {
        expect(found(shift(dot, [pointer(41, 100), slab], from: (33, 103), to: (44, 103), reach: reach), (33, 103), (44, 103)),
               "a change that touches the pointer from \(side) its window")
    }
    expect(shift(dot, [pointer(41, 100)], from: (33, 150), to: (44, 150)) == nil, "a move outside both windows")

    expect(shift(dot, [pointer(41, 100)], from: (33, 103), to: (73, 103), reach: (20, 20)) == nil, "end outside the end window")
    expect(shift(dot, [pointer(41, 100)], from: (4, 103), to: (44, 103), reach: (20, 20)) == nil, "start outside the start window")
    expect(shift(dot, [pointer(41, 100)], from: (33, 103), to: (44, 103), reach: (20, 20)) != nil, "both inside")

    let wide = (14.0, 5.0), tall = (5.0, 14.0)
    expect(found(shift(dot, [pointer(50, 100)], from: (41, 103), to: (61, 103), reach: wide), (33, 103), (53, 103)),
           "expected 8 cells to the side, wide windows")
    expect(shift(dot, [pointer(50, 100)], from: (41, 103), to: (61, 103), reach: tall) == nil,
           "expected 8 cells to the side, tall windows")
    expect(found(shift(dot, [pointer(41, 100)], from: (33, 112), to: (44, 112), reach: tall), (33, 103), (44, 103)),
           "expected 9 cells below, tall windows")
    expect(shift(dot, [pointer(41, 100)], from: (33, 112), to: (44, 112), reach: wide) == nil,
           "expected 9 cells below, wide windows")
}

rule("pointerShift: within 60 degrees of the expected direction") {
    // Windows wide enough to hold both blobs wherever the pointer went, so that only the direction can reject.
    func moved(_ dx: Int, _ dy: Int, to end: (Double, Double) = (44, 103)) -> (start: CGPoint, end: CGPoint)? {
        shift([pointer(30, 100)], [pointer(30 + dx, 100 + dy)], from: (33, 103), to: end, reach: (30, 30))
    }
    expect(moved(11, 0) != nil, "as expected")
    expect(moved(-11, 0) == nil, "backwards")
    expect(moved(-11, 0, to: (22, 103)) != nil, "the same frames when that way was expected")
    expect(moved(0, 11) == nil, "sideways")
    expect(moved(6, 10) != nil && moved(6, -10) != nil, "59 degrees off")
    expect(moved(6, 11) == nil && moved(6, -11) == nil, "61 degrees off")
    expect(moved(11, 0, to: (33, 103)) == nil, "no expected direction")
}

rule("pointerShift: blobs of 4...120 cells, 2...16 on each side, 8-connected") {
    func seen(_ shape: [Patch]) -> (start: CGPoint, end: CGPoint)? {
        func placed(_ x: Int, _ y: Int) -> [Patch] { shape.map { ($0.x + x, $0.y + y, $0.w, $0.h) } }
        return shift(placed(10, 80), placed(50, 80), from: (19, 89), to: (59, 89), reach: (14, 14))
    }
    let cases: [(name: String, shape: [Patch], pointerSized: Bool)] = [
        ("4 cells", [(0, 0, 2, 2)], true), ("3 cells", [(0, 0, 2, 1), (0, 1, 1, 1)], false),
        ("120 cells", [(0, 0, 10, 12)], true), ("121 cells", [(0, 0, 11, 11)], false),
        ("16 wide", [(0, 0, 16, 2)], true), ("17 wide", [(0, 0, 17, 2)], false),
        ("16 tall", [(0, 0, 2, 16)], true), ("17 tall", [(0, 0, 2, 17)], false),
        ("1 wide", [(0, 0, 1, 8)], false), ("1 tall", [(0, 0, 8, 1)], false),
        ("16 wide, widest below its first cell", [(14, 0, 2, 1), (0, 1, 16, 1)], true),
        ("17 wide, widest below its first cell", [(15, 0, 2, 1), (0, 1, 17, 1)], false),
    ]
    for (name, shape, pointerSized) in cases { expect((seen(shape) != nil) == pointerSized, name) }
    expect(found(seen([(0, 0, 2, 1), (2, 1, 2, 1)]), (12, 81), (52, 81)), "cells that touch at a corner are one blob")
    expect(found(seen([(0, 0, 1, 3), (1, 2, 2, 1), (3, 0, 1, 3)]), (12, 81.75), (52, 81.75)), "a U is one blob, up its second arm too")
}

rule("pointerShift: changes of 16 gray levels") {
    func seen(level: UInt8) -> Bool {
        shift([pointer(30, 100)], [pointer(41, 100)], from: (33, 103), to: (44, 103), level: level) != nil
    }
    expect(!seen(level: 24 + 15), "15 levels brighter")
    expect(seen(level: 24 + 16), "16 levels brighter")
    expect(!seen(level: 24 - 15), "15 levels darker")
    expect(seen(level: 24 - 16), "16 levels darker")
}

rule("pointerShift: the blob nearest the expected start, then the other blob nearest the expected end") {
    let before = [pointer(30, 100), (22, 96, 3, 3)], after = [pointer(41, 100), (50, 104, 3, 3)]
    expect(found(shift(before, after, from: (33, 103), to: (44, 103), reach: (12, 12)), (33, 103), (44, 103)),
           "other blobs farther from the expected spots")
    expect(found(shift(before, after, from: (25, 98), to: (44, 103), reach: (12, 12)), (23.5, 97.5), (44, 103)),
           "another blob nearer to the expected start")
    expect(found(shift([(30, 100, 4, 4)], [(36, 100, 4, 4)], from: (32, 102), to: (34.5, 102)), (32, 102), (38, 102)),
           "the start blob is also the nearest to the expected end: the other one is the end")
    expect(found(shift([pointer(30, 100)], [pointer(19, 100), (37, 110, 4, 4)], from: (39, 103), to: (28, 103), reach: (12, 12)),
                 (33, 103), (22, 103)), "6 cells to the side is nearer than 9 cells below, though not in screen fractions")
    expect(found(shift([(36, 100, 2, 2), (28, 106, 2, 2)], [(50, 103, 2, 2)], from: (33, 104), to: (51, 104), reach: (20, 8)),
                 (37, 101), (51, 104)), "equally near blobs: the first in row order, here the upper one")

    let narrow = (4.0, 16.0)
    expect(shift([(39, 102, 2, 2), (32, 114, 2, 2)], [(42, 110, 2, 2)], from: (33, 103), to: (43, 103), reach: narrow) == nil,
           "the nearest to the expected start is outside the start window: a farther blob inside it does not stand in")
    expect(shift([(32, 102, 2, 2)], [(35, 102, 2, 2), (42, 113, 2, 2)], from: (33, 103), to: (43, 103), reach: narrow) == nil,
           "the nearest to the expected end is outside the end window: a farther blob inside it does not stand in")
}

rule("pointerShift: at least 2 cells of travel") {
    // A block inside a ring: two blobs whose centres are as close as the ring's tail lets them be.
    let core: [Patch] = [(42, 102, 2, 2)], ring: [Patch] = [(40, 100, 6, 1), (40, 105, 6, 1), (40, 101, 1, 4), (45, 101, 1, 4)]
    func travel(tail: Patch...) -> (start: CGPoint, end: CGPoint)? { shift(core, ring + tail, from: (43, 103), to: (46, 103)) }
    expect(travel(tail: (46, 100, 2, 6)) == nil, "centres 1.5 cells apart")
    expect(travel(tail: (46, 98, 2, 9), (46, 107, 1, 2)) == nil, "centres 1.98 cells apart")
    expect(found(travel(tail: (46, 98, 2, 10)), (43, 103), (45, 103)), "centres 2 cells apart")
    expect(found(travel(tail: (46, 100, 3, 6)), (43, 103), (45 + 5.0 / 38, 103)), "centres 2.13 cells apart")
}

rule("pointerShift: the centroid of the changed cells, also where they are only part of the pointer") {
    let dot = [pointer(30, 100)]
    // Old and new picture share four columns, which do not change. What is left are the strip the pointer gave up and the
    // strip it took: the very cells a 2 x 6 pointer changes by moving 6, so the frames cannot tell the two apart.
    expect(found(shift(dot, [pointer(32, 100)], from: (33, 103), to: (35, 103)), (31, 103), (37, 103)),
           "a move of 2 cells, shorter than the pointer is wide: the two strips, not its centres 33 and 35")
    expect(found(shift(dot, [pointer(50, 100)], from: (33, 103), to: (44, 103), reach: (11, 8)), (33, 103), (52.5, 103)),
           "a pointer whose last column is outside the end window: the centre of the five inside, not its centre 53")
}

rule("pointerShift: frames and windows it cannot use") {
    let frame = Frames.frame([pointer(30, 100)]), moved = Frames.frame([pointer(41, 100)])
    let small = ProbeLogic.Grid(width: 48, height: 104, gray: [UInt8](repeating: 24, count: 48 * 104))
    let turned = ProbeLogic.Grid(width: 208, height: 96, gray: moved.gray)
    let short = ProbeLogic.Grid(width: 96, height: 208, gray: [UInt8](repeating: 24, count: 96))
    let empty = ProbeLogic.Grid(width: 0, height: 0, gray: [])
    func seen(_ a: ProbeLogic.Grid, _ b: ProbeLogic.Grid, from start: CGPoint = Frames.spot(33, 103), reach: CGSize = Frames.reach(8, 8))
        -> Bool {
        PointerMath.pointerShift(before: a, after: b, expectedStart: start, expectedEnd: Frames.spot(44, 103), radius: reach) != nil
    }
    expect(seen(frame, moved), "two frames of one size")
    expect(!seen(frame, small) && !seen(small, moved), "frames of different sizes")
    expect(!seen(frame, turned) && !seen(turned, moved), "as many cells in another shape")
    expect(!seen(frame, short) && !seen(short, moved), "a frame with bytes missing")
    expect(!seen(empty, empty), "frames without cells")
    expect(!seen(frame, moved, from: CGPoint(x: Double.nan, y: 0.5)), "unknown expected start")
    expect(!seen(frame, moved, reach: .zero), "windows without size")
    expect(!seen(frame, moved, reach: Frames.reach(-8, -8)), "windows of negative size")

    // Sizes no frame has. Every byte changes and the windows take in every cell whichever sign the size has, so that
    // only the size itself can turn these frames down.
    func unusable(_ width: Int, _ height: Int, bytes: Int) -> Bool {
        let dark = ProbeLogic.Grid(width: width, height: height, gray: [UInt8](repeating: 24, count: bytes))
        let lit = ProbeLogic.Grid(width: width, height: height, gray: [UInt8](repeating: 110, count: bytes))
        return [9.0, -9.0].allSatisfy { !seen(dark, lit, reach: CGSize(width: $0, height: $0)) }
    }
    expect(unusable(-4, -6, bytes: 24), "a negative width and height whose product is the number of bytes")
    expect(unusable(.max, 2, bytes: 0), "more cells than can be counted")
    expect(unusable((1 << 62) + 1, 4, bytes: 4), "more cells than can be counted, wrapping round to the number of bytes")
}

// MARK: Shape of the module

rule("types: sendable, equatable values with settable calibration fields") {
    func isValue<T: Sendable & Equatable>(_: T.Type) {}
    isValue(PointerCalibration.self); isValue(PointerMath.Probe.self); isValue(PointerMath.Approach.self)
    expectEqual(PointerCalibration.speed, 9, "units per report")
    var c = calibration()
    (c.screen, c.home, c.homeDown, c.gainX, c.gainY) = (.zero, CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4), 5, 6)
    expectEqual(c, PointerCalibration(screen: .zero, home: CGPoint(x: 1, y: 2), homeDown: CGPoint(x: 3, y: 4), gainX: 5, gainY: 6),
                "every field of a calibration can be set")
}

finish("PointerModelTests")
