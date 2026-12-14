import Foundation
import CoreGraphics

extension PlanExecutor {
    /// One click on a label, sent only after the pointer has been seen resting on it and the label is still where
    /// it was found.
    func click(_ rect: CGRect, seenOn reference: ProbeLogic.Grid?, labels: [String], within region: CGRect) async throws {
        let size = calibration.screen
        let goal = CGPoint(x: rect.midX * size.width, y: rect.midY * size.height)
        // Inside the label's own box with a margin; never looser than a list row is tall.
        let slack = CGSize(width: max(6, min(rect.width * size.width / 2 - 3, 16)),
                           height: max(5, min(rect.height * size.height / 2 - 1, 10)))
        // The last move onto the target is always the same sideways step, so its two ends can be read off the screen.
        let reach = Double(tuning.probeUnits) * calibration.gainX
        let fromLeft = goal.x - reach >= calibration.home.x + 4
        let step = fromLeft ? tuning.probeUnits : -tuning.probeUnits
        var expected = try await park(at: CGPoint(x: goal.x - (fromLeft ? reach : -reach), y: goal.y))
        var located: (pointer: CGPoint, on: ProbeLogic.Grid)?
        for round in 0...tuning.maxCorrections {
            let before = try await resting()
            try await command("move \(step) 0 \(PointerCalibration.speed)")
            let after = try await resting()
            let landing = CGPoint(x: expected.x + Double(step) * calibration.gainX, y: expected.y)
            guard let a = before.grid, let b = after.grid,
                  let seen = PointerMath.pointerShift(before: a, after: b,
                                                      expectedStart: CGPoint(x: expected.x / size.width, y: expected.y / size.height),
                                                      expectedEnd: CGPoint(x: landing.x / size.width, y: landing.y / size.height),
                                                      radius: tuning.pointerWindow) else {
                // Not seen where it should be: start over from the corner once, then give up without clicking.
                trace?(String(format: "click: round %d pointer not seen near (%.0f, %.0f)", round, landing.x, landing.y))
                guard round == 0 else { throw Stop(reason: .pointerNotConfirmed) }
                expected = try await park(at: CGPoint(x: goal.x - (fromLeft ? reach : -reach), y: goal.y))
                continue
            }
            let at = CGPoint(x: seen.end.x * size.width, y: seen.end.y * size.height)
            trace?(String(format: "click: round %d pointer (%.0f, %.0f) goal (%.0f, %.0f) slack (%.0f, %.0f)",
                          round, at.x, at.y, goal.x, goal.y, slack.width, slack.height))
            if abs(goal.x - at.x) <= slack.width, abs(goal.y - at.y) <= slack.height { located = (seen.end, b); break }
            guard round < tuning.maxCorrections else { break }
            let fix = PointerMath.correction(from: at, to: goal, calibration)
            try await command("move \(fix.dx - step) \(fix.dy) \(PointerCalibration.speed)")
            expected = CGPoint(x: at.x + Double(fix.dx - step) * calibration.gainX, y: at.y + Double(fix.dy) * calibration.gainY)
        }
        guard let located else { throw Stop(reason: .pointerNotConfirmed) }
        try await confirmUnmoved(rect, reference: reference, located: located, labels: labels, within: region)
        try await command("click")
        // A pointer that moves off right after the button comes up can turn the tap into a drag; iOS needs to see it finished.
        await clock.sleep(tuning.tapGap)
        try await rest()
    }

    /// The pointer is still where it was located, and the label still where it was found.
    ///
    /// Where the pointer is was read off the difference of two frames. If anything its size still changes around it
    /// a moment later, either that difference was not the pointer's alone or the frames are not what is on the
    /// screen now; then nothing is clicked.
    ///
    /// The pointer rests on the label and may hide it from the text reader, so an unchanged picture counts as proof
    /// of the label: little changed on the whole screen, and nothing in the label's own row other than the pointer
    /// itself. A share of the whole screen alone would overlook one row that moved or was replaced. Failing that,
    /// the label has to be read again, spelled out, in the same place.
    private func confirmUnmoved(_ rect: CGRect, reference: ProbeLogic.Grid?, located: (pointer: CGPoint, on: ProbeLogic.Grid),
                                labels: [String], within region: CGRect) async throws {
        let now = try await resting()
        let pointer = located.pointer
        guard let grid = now.grid,
              let stir = PointerMath.largestChange(around: pointer, before: located.on, after: grid, radius: tuning.pointerWindow) else {
            throw Stop(reason: .pointerNotConfirmed)
        }
        if stir >= PointerMath.smallestMark {
            trace?("click: \(stir) cells still changing around the pointer")
            throw Stop(reason: .targetMoved)
        }
        if let reference {
            // The reference frame was read with the pointer at rest in its corner.
            let share = ScreenRules.changed(reference, grid)
            let stray = ScreenRules.changedCells(reference, grid, around: rect, except: [pointer, corner])
            trace?(String(format: "click: since the label was found the screen changed %.3f, %d cells in its row", share, stray ?? -1))
            if share <= tuning.screenChanged, let stray, stray <= tuning.strayCells { return }
        }
        guard case .one(let again) = ScreenRules.label(now.hits.filter(\.exact), labels: labels, within: region),
              abs(again.midX - rect.midX) < 0.015, abs(again.midY - rect.midY) < 0.012 else {
            throw Stop(reason: .targetMoved)
        }
        try mustNotBeRisky(again, on: now)
    }
}
