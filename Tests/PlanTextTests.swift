import Foundation

func planText(_ steps: [String]) -> String {
    (["ADVPILOT 1"] + steps + ["END"]).joined(separator: "\n")
}

func planText(_ steps: String...) -> String { planText(steps) }

func parseFailure(_ text: String) -> PlanText.ParseError? {
    do { _ = try PlanText.parse(text); return nil } catch { return error as? PlanText.ParseError }
}

func expectPlan(_ text: String, _ plan: PilotPlan, _ message: String, line: UInt = #line) {
    expectEqual(try? PlanText.parse(text), plan, message, line: line)
}

func expectSteps(_ text: String, _ steps: [PilotPlan.Step], _ message: String, line: UInt = #line) {
    expectPlan(text, PilotPlan(steps: steps), message, line: line)
}

func expectFailure(_ text: String, line errorLine: Int, _ reason: PlanText.Reason, _ message: String, at line: UInt = #line) {
    expectEqual(parseFailure(text), PlanText.ParseError(line: errorLine, reason: reason), message, line: line)
}

func violations(tapping label: String) -> [SafetyPolicy.Violation] {
    SafetyPolicy().violations(in: PilotPlan(steps: [.tap(labels: [label])]))
}

let exampleText = """
    ADVPILOT 1
    OPEN Settings | 設定
    TAP Battery | バッテリー
    SEE Battery Health | バッテリーの状態 | Low Power Mode
    END
    """
let exampleOneLine = "ADVPILOT 1; OPEN Settings | 設定; TAP Battery | バッテリー; SEE Battery Health | バッテリーの状態 | Low Power Mode; END"
let examplePlan = PilotPlan(steps: [
    .open(names: ["Settings", "設定"]),
    .tap(labels: ["Battery", "バッテリー"]),
    .see(labels: ["Battery Health", "バッテリーの状態", "Low Power Mode"]),
])

expectPlan(exampleText, examplePlan, "the spec's example")
expectPlan(exampleOneLine, examplePlan, "the same plan on one line")

expectSteps(planText("HOME", "OPEN App Store", "TAP Developer", "SEE Battery Health", "BACK", "SCROLL DOWN", "SCROLL UP",
                     "WAIT 2", "WAIT 0.5", "TYPE hello", "ENTER"),
            [.home, .open(names: ["App Store"]), .tap(labels: ["Developer"]), .see(labels: ["Battery Health"]), .back,
             .scroll(.down), .scroll(.up), .wait(seconds: 2), .wait(seconds: 0.5), .type(text: "hello"), .enter],
            "every verb")
expectSteps("advpilot 1\nhome\nOpen Settings\ntAp Battery\nsee Battery\nBack\nscroll Down\nScRoLl up\nwait 1\nType hi\nenter\nend",
            [.home, .open(names: ["Settings"]), .tap(labels: ["Battery"]), .see(labels: ["Battery"]), .back,
             .scroll(.down), .scroll(.up), .wait(seconds: 1), .type(text: "hi"), .enter],
            "header, verbs, directions and END in any case")
for line in ["FOO", "CLICK Battery", "SWIPE UP", "TAP: Battery", "OPEN|Settings", "ＨＯＭＥ", "ſee Battery", "wa\u{131}t 1", "BAC\u{212A}"] {
    expectFailure(planText("HOME", line), line: 3, .unknownVerb, "not a verb: \(line)")
}
expectSteps("ADVPILOT \t 1\nWAIT   2\nSCROLL \t\u{3000}DOWN\nTYPE   hi\nEND", [.wait(seconds: 2), .scroll(.down), .type(text: "hi")],
            "any run of spaces and tabs separates a keyword from its argument")

expectPlan(exampleText.replacingOccurrences(of: "\n", with: "\r\n"), examplePlan, "CRLF")
expectPlan(exampleText.replacingOccurrences(of: "\n", with: "\r"), examplePlan, "CR alone")
expectPlan("\n\n \t" + exampleText.replacingOccurrences(of: "\n", with: " \t\n\n;;\r\n\u{3000} ") + " \n;\n", examplePlan,
           "blank pieces are dropped and every piece is trimmed")
expectPlan("ADVPILOT 1;OPEN Settings | 設定\nTAP Battery | バッテリー;;SEE Battery Health | バッテリーの状態 | Low Power Mode\r\nEND;",
           examplePlan, "line breaks and semicolons can be mixed")
let otherLineEnds: [Unicode.Scalar] = ["\u{B}", "\u{C}", "\u{85}", "\u{2028}", "\u{2029}"]
for scalar in otherLineEnds {
    expectFailure("ADVPILOT 1\(scalar)HOME\(scalar)END", line: 1, .unsupportedVersion,
                  "U+\(String(scalar.value, radix: 16, uppercase: true)) is a space, not a line break")
}

expectPlan("1. ADVPILOT 1\n2. OPEN Settings | 設定\n3. TAP Battery | バッテリー\n4. SEE Battery Health | バッテリーの状態 | Low Power Mode\n5. END",
           examplePlan, "a numbered list")
for number in ["1.", "2)", "3:", "4", "12.", "07)", "9. \t"] {
    expectSteps(planText("\(number) TAP Battery"), [.tap(labels: ["Battery"])], "step number \(number)")
}
expectSteps(planText("3. WAIT 2", "4 wait 0.5", "TAP 1. Battery", "SEE 2 | 3) x"),
            [.wait(seconds: 2), .wait(seconds: 0.5), .tap(labels: ["1. Battery"]), .see(labels: ["2", "3) x"])],
            "only a number that leads the line is dropped")
for line in ["123. HOME", "1.HOME", "1.. HOME", "1 2 HOME", "1. 2. HOME", "3.", "2 0.5", "4) | x", "5- HOME", "１. HOME", "1. 設定", "6. ```"] {
    expectFailure(planText(line), line: 2, .unknownVerb, "not a step number: \(line)")
}

expectPlan("```\n\(exampleText)\n```", examplePlan, "inside a code fence")
expectPlan("```text\n\(exampleText)\n```\n", examplePlan, "a fence with an info string")
expectPlan("  ```advpilot  \r\n\(exampleText)\r\n  ```  ", examplePlan, "an indented fence")
expectPlan("```; \(exampleOneLine); ```", examplePlan, "a fence around the one-line form")
expectFailure("```\nADVPILOT 1\nHOME\nTAP\nEND\n```", line: 3, .missingArgument, "fence lines are not counted")
expectFailure("```\nADVPILOT 1\nHOME\n```", line: 0, .missingEnd, "a closing fence is not END")
expectFailure("```\nADVPILOT 1\nHOME\nEND\n```\nDone.", line: 4, .textAfterEnd, "text after the closing fence")
expectFailure("```\n```", line: 0, .empty, "nothing but a fence")
expectFailure("Here is the plan:\n```\nADVPILOT 1\nHOME\nEND\n```", line: 1, .missingHeader, "prose before the fence")

expectFailure("", line: 0, .empty, "no text")
expectFailure(" \n\r\n ; \t", line: 0, .empty, "nothing but separators")
expectFailure("HOME\nEND", line: 1, .missingHeader, "no header")
expectFailure("\n\nOPEN Settings\nADVPILOT 1\nEND", line: 1, .missingHeader, "the header must come first")
expectFailure("ADVPILOT1\nHOME\nEND", line: 1, .missingHeader, "header glued to its version")
expectFailure("ＡＤＶＰＩＬＯＴ 1\nHOME\nEND", line: 1, .missingHeader, "full-width header")
for version in ["2", "0", "1.0", "01", "1 2", "v1", "one", "１", ""] {
    expectFailure("ADVPILOT \(version)\nHOME\nEND", line: 1, .unsupportedVersion, "version '\(version)'")
}
expectFailure("1. ADVPILOT 2\nHOME\nEND", line: 1, .unsupportedVersion, "numbered header with another version")
expectFailure(planText("HOME", "ADVPILOT 1"), line: 3, .unknownVerb, "a second header")

expectFailure("ADVPILOT 1\nHOME", line: 0, .missingEnd, "no END")
expectFailure("ADVPILOT 1", line: 0, .missingEnd, "header only")
expectFailure("ADVPILOT 1\nHOME\nEND\nBACK", line: 4, .textAfterEnd, "a step after END")
expectFailure("ADVPILOT 1\nHOME\nEND\n\nEND", line: 4, .textAfterEnd, "a second END")
expectFailure("ADVPILOT 1\nHOME\nEND\n???\nBACK", line: 4, .textAfterEnd, "the first line after END is the one reported")
expectFailure("ADVPILOT 1\nHOME\nEND now", line: 3, .unexpectedArgument, "END takes no argument")
expectFailure("ADVPILOT 1\nHOME\nENDED", line: 3, .unknownVerb, "END must be the whole word")

expectEqual(PilotPlan.maxSteps, 16, "step limit")
expectFailure("ADVPILOT 1\nEND", line: 0, .empty, "no steps")
expectEqual((try? PlanText.parse(planText(Array(repeating: "HOME", count: 16))))?.steps.count, 16, "16 steps")
expectFailure(planText(Array(repeating: "HOME", count: 17)), line: 0, .tooManySteps, "17 steps")
expectFailure("ADVPILOT 1\n" + Array(repeating: "HOME", count: 17).joined(separator: "\n"), line: 0, .missingEnd,
              "17 steps and no END: a plan that was cut short is reported as cut short")

expectFailure(planText("HOME", "FOO", "TAP"), line: 3, .unknownVerb, "the first broken line is the one reported")
expectFailure("ADVPILOT 1\n\n  \nHOME\n\n\nFOO\nEND", line: 3, .unknownVerb, "blank lines are not counted")
expectFailure("ADVPILOT 1; HOME; BACK; TAP; END", line: 4, .missingArgument, "pieces of one line count as lines")
expectFailure("ADVPILOT 1\r\nHOME\r\nFOO\r\nEND\r\n", line: 3, .unknownVerb, "CRLF is one line break")
expectFailure("ADVPILOT 1\nFOO", line: 2, .unknownVerb, "a broken step is reported before the missing END")

for verb in ["HOME", "BACK", "ENTER"] {
    expectFailure(planText("HOME", "\(verb) now"), line: 3, .unexpectedArgument, "\(verb) takes no argument")
}
for verb in ["OPEN", "TAP", "SEE", "SCROLL", "WAIT", "TYPE"] {
    expectFailure(planText("HOME", "BACK", verb), line: 4, .missingArgument, "\(verb) needs an argument")
}

let longestLabel = String(repeating: "x", count: 40)
let longestKanaLabel = String(repeating: "ｶﾞ", count: 40)
expectSteps(planText("SEE a|b |  c  |d"), [.see(labels: ["a", "b", "c", "d"])], "four alternatives, each trimmed")
expectSteps(planText("TAP ab | 設定", "OPEN X"), [.tap(labels: ["ab", "設定"]), .open(names: ["X"])],
            "two characters are enough to click on; an app may have a one-letter name")
for argument in ["+", "Battery | x", "設 | Battery", "\"x\""] {
    expect((try? PlanText.parse(planText("TAP \(argument)"))) != nil, "TAP \(argument): single-character labels are allowed")
}
expectSteps(planText("SEE \(longestLabel) | \(longestKanaLabel)"), [.see(labels: [longestLabel, longestKanaLabel])],
            "40 characters; a kana with its voicing mark is one character, whatever it takes to encode")
for verb in ["OPEN", "TAP", "SEE"] {
    expectFailure(planText("\(verb) a | b | c | d | e"), line: 2, .tooManyAlternatives, "\(verb) with five alternatives")
    expectFailure(planText("\(verb) a | b | c | d | \(longestLabel)x"), line: 2, .tooManyAlternatives,
                  "\(verb) with five alternatives, one of them too long: the count is checked first")
    expectFailure(planText("\(verb) a | \(longestLabel)x"), line: 2, .labelLength, "\(verb) with 41 characters")
    expectFailure(planText("\(verb) a | \(longestKanaLabel)ｶﾞ"), line: 2, .labelLength, "\(verb) with 41 voiced kana")
    expectFailure(planText("\(verb) a | | b"), line: 2, .labelLength, "\(verb) with an empty alternative")
    expectFailure(planText("\(verb) a |"), line: 2, .labelLength, "\(verb) ending in a bar")
    expectFailure(planText("\(verb) |"), line: 2, .labelLength, "\(verb) with nothing but a bar")
}

expectSteps(planText("TAP Ｂａｔｔｅｒｙ　１００％ | ﾊﾞｯﾃﾘｰ | BaTTery  Health"),
            [.tap(labels: ["Ｂａｔｔｅｒｙ　１００％", "ﾊﾞｯﾃﾘｰ", "BaTTery  Health"])], "labels are stored as written")
expectSteps(planText("TAP \"Battery\"", "SEE \"a\" | \"b\"", "OPEN \"App Store\""),
            [.tap(labels: ["Battery"]), .see(labels: ["a", "b"]), .open(names: ["App Store"])],
            "a pair of quotes around a label is how it was written, not part of what the screen shows")
expectSteps(planText("TAP \"Battery", "SEE 5\" | \""), [.tap(labels: ["\"Battery"]), .see(labels: ["5\"", "\""])],
            "a quote that is not one of a pair stays")
expectSteps(planText("SEE 設定｜一般；情報"), [.see(labels: ["設定｜一般；情報"])], "a full-width bar or semicolon is label text")
expectSteps(planText("TAP\u{3000}設定\u{3000}|\u{3000}一般\u{3000}", "TAP\tBattery"), [.tap(labels: ["設定", "一般"]), .tap(labels: ["Battery"])],
            "an ideographic space or a tab separates and pads like a space")
expectSteps(planText("SEE か |\u{3099}き"), [.see(labels: ["か", "\u{3099}き"])], "a combining mark cannot hide the bar")

for argument in ["LEFT", "DOWN UP", "DOWN 3", "DOWN|UP", "ｄｏｗｎ", "下"] {
    expectFailure(planText("SCROLL \(argument)"), line: 2, .missingArgument, "SCROLL \(argument)")
}
expectFailure(planText("SCROLLDOWN"), line: 2, .unknownVerb, "SCROLL glued to its direction")

let acceptedWaits: [(String, Double)] = [("0.2", 0.2), ("5", 5), ("5.0", 5), ("2", 2), ("0.50", 0.5), ("1.25", 1.25)]
for (text, seconds) in acceptedWaits {
    expectSteps(planText("WAIT \(text)"), [.wait(seconds: seconds)], "WAIT \(text)")
}
for text in ["0", "0.1", "0.19", "5.01", "6", "60", "-1", "+1", "1e0", "0x1", "nan", "inf", "2s", "2 s", "1,5", ".5", "5.", "1.2.3", "２", "two"] {
    expectFailure(planText("WAIT \(text)"), line: 2, .badNumber, "WAIT \(text)")
}

let longestText = String(repeating: "a", count: 200)
let printable = String((UInt8(0x21)...0x7E).map { Character(Unicode.Scalar($0)) }).filter { $0 != ";" }
expectSteps(planText("TYPE hello world", "TYPE \"hello world\"", "TYPE \"  padded \"", "TYPE \"say \"hi\"\"", "TYPE \"a\" + \"b", "TYPE \"", "TYPE \"x"),
            [.type(text: "hello world"), .type(text: "hello world"), .type(text: "  padded "), .type(text: "say \"hi\""),
             .type(text: "\"a\" + \"b"), .type(text: "\""), .type(text: "\"x")],
            "one pair of surrounding quotes is stripped")
expectSteps(planText("TYPE " + printable.prefix(48), "TYPE " + printable.dropFirst(48)),
            [.type(text: String(printable.prefix(48))), .type(text: String(printable.dropFirst(48)))],
            "every printable ASCII character but the semicolon")
expectSteps(planText("TYPE \(longestText)", "TYPE \"\(longestText)\""), [.type(text: longestText), .type(text: longestText)], "200 characters")
expectFailure(planText("TYPE \(longestText)a"), line: 2, .notTypeable, "201 characters")
expectFailure(planText("TYPE \"\""), line: 2, .notTypeable, "empty quoted text")
expectSteps(planText("TYPE こんにちは😊", "TYPE café", "TYPE \"おはよう LINE\""),
            [.type(text: "こんにちは😊"), .type(text: "café"), .type(text: "おはよう LINE")],
            "Unicode and Japanese text are typeable")
for text in ["a\tb", "a\u{7F}b"] {
    expectFailure(planText("TYPE \(text)"), line: 2, .notTypeable, "TYPE rejects control characters")
}
expectFailure(planText("TYPE a;b"), line: 3, .unknownVerb, "a semicolon ends the line even inside TYPE")

expectEqual(PlanText.searchQuery(for: ["App Store"]), "AppStore", "measured: Spotlight's Top Hit for AppStore is App Store")
expectEqual(PlanText.searchQuery(for: ["Settings", "設定"]), "Settings", "first name")
expectEqual(PlanText.searchQuery(for: ["設定", "Settings"]), "設定", "non-ASCII name is preserved when first")
expectEqual(PlanText.searchQuery(for: ["Wi-Fi 6", "Settings"]), "WiFi6", "spaces and punctuation are removed from ASCII")
expectEqual(PlanText.searchQuery(for: ["Adv Pilot"]), "AdvPilot", "case is kept")
expectEqual(PlanText.searchQuery(for: ["設定 2"]), "2", "a digit is enough")
expectEqual(PlanText.searchQuery(for: ["Ｓｅｔｔｉｎｇｓ"]), "Ｓｅｔｔｉｎｇｓ", "non-ASCII fallback preserves written name")
for name in ["Caf\u{E9}", "Cafe\u{301}"] {
    expectEqual(PlanText.searchQuery(for: [name]), "Caf", "ASCII letters extracted when present")
}
expectEqual(PlanText.searchQuery(for: []), nil, "no names")
expectSteps(planText("OPEN 設定 | Settings", "OPEN 設定", "TAP 設定", "SEE 設定"),
            [.open(names: ["設定", "Settings"]), .open(names: ["設定"]), .tap(labels: ["設定"]), .see(labels: ["設定"])],
            "OPEN accepts both ASCII and non-ASCII app names")

let everyStep = PilotPlan(steps: [
    .home, .open(names: ["設定", "App Store"]), .tap(labels: ["Ｂａｔｔｅｒｙ　１００％", "a  b", "1. Battery", "END"]),
    .see(labels: [longestLabel, longestKanaLabel, "\u{3099}き"]), .back, .scroll(.down), .scroll(.up),
    .wait(seconds: 0.2), .wait(seconds: 5), .wait(seconds: 0.1 + 0.2),
    .type(text: "  \"quoted\" | #1  "), .type(text: "\""), .type(text: "\"\""), .type(text: " "), .type(text: longestText), .enter,
])
expectEqual(everyStep.steps.count, PilotPlan.maxSteps, "the round-trip plan is as long as a plan may be")
for plan in [examplePlan, everyStep] {
    expectPlan(PlanText.render(plan), plan, "render round trip")
    expectPlan(PlanText.oneLine(plan), plan, "oneLine round trip")
    expectEqual(PlanText.oneLine(plan), PlanText.render(plan).replacingOccurrences(of: "\n", with: "; "), "oneLine is render on one line")
}
expect((2...50).allSatisfy { tenths in
    let plan = PilotPlan(steps: [.wait(seconds: Double(tenths) / 10)])
    return (try? PlanText.parse(PlanText.render(plan))) == plan
}, "every tenth of a second from 0.2 to 5 survives the round trip")
expectEqual(PlanText.render(examplePlan), exampleText, "canonical text of the example")
expectEqual(PlanText.oneLine(examplePlan), exampleOneLine, "canonical one-line text of the example")
expectEqual(PlanText.render(PilotPlan(steps: [.home, .back, .scroll(.down), .scroll(.up), .wait(seconds: 2), .wait(seconds: 0.5),
                                              .type(text: "hello world"), .enter])),
            "ADVPILOT 1\nHOME\nBACK\nSCROLL DOWN\nSCROLL UP\nWAIT 2\nWAIT 0.5\nTYPE \"hello world\"\nENTER\nEND",
            "canonical spelling of the verbs without labels")
expectEqual((try? PlanText.parse("```\n1. advpilot 1\n2. open  Settings|設定 \n3. wait 2.50\n4. type hi\n5. end\n```")).map(PlanText.render),
            "ADVPILOT 1\nOPEN Settings | 設定\nWAIT 2.5\nTYPE \"hi\"\nEND", "loosely written text renders canonically")

expectEqual(SafetyPolicy.forbiddenWords, [], "no hardcoded forbidden words; user and AI agent decide")
expectEqual(SafetyPolicy.forbiddenLabels, [], "no hardcoded forbidden labels; user and AI agent decide")
for label in ["Send", "送信", "OK", "はい", "LINE", "Battery"] {
    expectEqual(violations(tapping: label), [], "\(label) is allowed")
}

let actionPlan = PilotPlan(steps: [
    .open(names: ["LINE"]), .tap(labels: ["送信"]), .type(text: "こんにちは"), .enter, .see(labels: ["こんにちは"]),
])
expectEqual(SafetyPolicy().allowTyping, true, "typing is enabled by default")
expectEqual(SafetyPolicy().violations(in: actionPlan), [], "universal actions including send and typing are allowed")
expectEqual(SafetyPolicy().violations(in: PilotPlan(steps: [])), [.init(step: 0, rule: .emptyPlan)], "empty plan still rejected")
expectEqual(SafetyPolicy().violations(in: examplePlan), [], "the spec's example is valid")

finish("PlanTextTests")
