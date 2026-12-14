import Foundation
import CoreGraphics

func line(_ text: String, _ x: Double, _ y: Double, _ w: Double = 0.2, _ h: Double = 0.02) -> TextBox {
    TextBox(text, CGRect(x: x, y: y, width: w, height: h))
}

// A label on one line, spelled exactly.
var found = ScreenText.hits(in: [line("Battery", 0.2, 0.3), line("Wi-Fi", 0.2, 0.4)], wanted: ["battery"])
expectEqual(found.hits.count, 1)
expectEqual(found.others, 1)
expect(found.hits.first?.exact == true, "a line that spells the label is exact")

// Recognised through a tolerance: may be looked at, never clicked.
found = ScreenText.hits(in: [line("Q Search", 0.43, 0.83)], wanted: ["search"])
expectEqual(found.hits.first?.text, "search")
expect(found.hits.first?.exact == false, "an icon read as a letter in front of the label is not exact")

// An icon read as a symbol stuck to the label does not make the label inexact; a letter in front of it does.
found = ScreenText.hits(in: [line("♥ポインタ", 0.2, 0.36), line("General >", 0.2, 0.5), line("• Wi-Fi", 0.2, 0.6)], wanted: ["ポインタ", "general", "wi-fi"])
expectEqual(found.hits.map(\.text), ["ポインタ", "general", "wi-fi"])
expect(found.hits.allSatisfy(\.exact), "symbols at the ends carry no meaning")
found = ScreenText.hits(in: [line("No Wi-Fi", 0.2, 0.6)], wanted: ["wi-fi"])
expect(found.hits.allSatisfy { !$0.exact }, "a word in front of the label is never an exact match")
expectEqual(ScreenText.withoutEdgeSymbols("• sounds & haptics >"), "sounds & haptics", "symbols inside the label stay")
expectEqual(ScreenText.withoutEdgeSymbols("♥"), "♥", "a line of marks only is left as it is")
// A name cut short, or another name that only adds a sign, is not the label spelled out.
for other in ["Calculator…", "Calculator...", "Calculator+", "Yahoo!", "#Calculator", "+Calculator"] {
    found = ScreenText.hits(in: [line(other, 0.1, 0.2)], wanted: ["calculator", "yahoo"])
    expect(found.hits.allSatisfy { !$0.exact }, "\(other) is not an exact match")
}

// What stood in front of the label on its line: the Home Screen's Search button is told by the icon in front of its word.
found = ScreenText.hits(in: [line("Q Search", 0.43, 0.1), line("♥ポインタ", 0.2, 0.2), line("General >", 0.2, 0.3), line("Wi-Fi", 0.2, 0.4),
                             line("No Battery", 0.2, 0.5), line("Calculator…", 0.2, 0.6)],
                        wanted: ["search", "ポインタ", "general", "wi-fi", "battery", "calculator"])
expectEqual(found.hits.map(\.front), [.icon, .icon, .nothing, .nothing, .more, .nothing],
            "one stray letter or a symbol is an icon; a mark after the label, a word before it and a cut label are not")

// What sits to the left on the same row is counted, so that only the first card of a row is taken for the Top Hit.
found = ScreenText.hits(in: [line("Google Maps", 0.05, 0.2, 0.2), line("Maps", 0.35, 0.201, 0.1), line("Maps", 0.05, 0.4, 0.1)], wanted: ["maps"])
expectEqual(found.hits.map(\.rowLead), [1, 0], "one line precedes the first hit on its row, none the second")

// A label wrapped onto two lines of a tile is one box around both.
found = ScreenText.hits(in: [line("Low Power", 0.55, 0.12, 0.2), line("Mode", 0.60, 0.145, 0.1)], wanted: ["low power mode"])
expectEqual(found.hits.count, 1, "centred second line")
if let box = found.hits.first?.rect {
    expect(abs(box.minX - 0.55) < 1e-9 && abs(box.minY - 0.12) < 1e-9 && abs(box.maxX - 0.75) < 1e-9 && abs(box.maxY - 0.165) < 1e-9,
           "the box spans both lines")
}
expectEqual(found.others, 0)
found = ScreenText.hits(in: [line("Battery", 0.1, 0.12), line("Percentage", 0.1, 0.145)], wanted: ["battery percentage"])
expectEqual(found.hits.count, 1, "left-aligned second line")

// Lines that merely sit near each other are not one label.
found = ScreenText.hits(in: [line("Low Power", 0.1, 0.12), line("Mode", 0.1, 0.30)], wanted: ["low power mode"])
expectEqual(found.hits.count, 0, "too far apart")
found = ScreenText.hits(in: [line("Low Power", 0.1, 0.12), line("Mode", 0.7, 0.145, 0.1)], wanted: ["low power mode"])
expectEqual(found.hits.count, 0, "neither left-aligned nor centred")

// Japanese wraps without a space; words never do.
found = ScreenText.hits(in: [line("バッテリーの", 0.1, 0.12), line("状態", 0.1, 0.145)], wanted: ["バッテリーの状態"])
expectEqual(found.hits.count, 1, "spaceless scripts join directly")
found = ScreenText.hits(in: [line("Sign", 0.1, 0.12), line("Out", 0.1, 0.145)], wanted: ["signout"])
expectEqual(found.hits.count, 0, "two words must not join into a label the forbidden-word rule lets through")
found = ScreenText.hits(in: [line("Sign", 0.1, 0.12), line("Out", 0.1, 0.145)], wanted: ["sign out"])
expectEqual(found.hits.count, 1)

// No hardcoded forbidden-word risky flags: user and AI agent decide what to tap.
func read(_ spellings: [String], _ x: Double, _ y: Double, _ w: Double = 0.2, _ h: Double = 0.02) -> ReadLine {
    ReadLine(spellings: spellings, rect: CGRect(x: x, y: y, width: w, height: h))
}
expectEqual(ScreenText.risky([]), [])
expectEqual(ScreenText.risky([read(["Battery", "Batterv"], 0.1, 0.2)]), [false])
expectEqual(ScreenText.risky([read(["Sender", "Send"], 0.1, 0.2), read(["送信"], 0.1, 0.4)]), [false, false],
            "Send and 送信 are not flagged risky")
found = ScreenText.hits(in: [TextBox("Sender", CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.02), risky: true), line("Battery", 0.1, 0.4)],
                        wanted: ["sender", "battery"])
expectEqual(found.hits.map(\.risky), [true, false], "explicit risky flag is still preserved when set")
found = ScreenText.hits(in: [TextBox("Q Sender", CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.02), risky: true)], wanted: ["sender"])
expectEqual(found.hits.map(\.risky), [true], "so does a hit that was recognised through a tolerance")
found = ScreenText.hits(in: [line("Low Power", 0.55, 0.12, 0.2), TextBox("Mode", CGRect(x: 0.60, y: 0.145, width: 0.1, height: 0.02), risky: true)],
                        wanted: ["low power mode"])
expectEqual(found.hits.map(\.risky), [true], "a label over two lines is risky when either line is")

// Two readings of the same resting screen agree; a moved label or a different picture does not.
func reading(_ hits: [TextBox], shade: UInt8 = 40) -> ScreenReading {
    ScreenReading(frameAt: 1, isNewest: true, hits: hits, others: 3,
                  grid: ProbeLogic.Grid(width: 96, height: 208, gray: [UInt8](repeating: shade, count: 96 * 208)))
}
let still = reading([line("battery", 0.2, 0.3)])
expect(still.agrees(with: reading([line("battery", 0.203, 0.302)])), "reader jitter")
expect(!still.agrees(with: reading([line("battery", 0.2, 0.35)])), "the label moved")
expect(!still.agrees(with: reading([])), "the label is gone")
expect(!still.agrees(with: reading([line("battery", 0.2, 0.3)], shade: 200)), "the picture changed")
finish("ScreenLines")
