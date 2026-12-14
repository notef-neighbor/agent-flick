import Foundation

/// Converts Japanese text (Kanji, Katakana, Hiragana, Japanese punctuation) into
/// unambiguous ASCII romaji suitable for typing through a Bluetooth HID keyboard
/// into iOS's Japanese Romaji IME.
enum JapaneseRomaji {
    enum Segment: Equatable, Sendable {
        case ascii(String)
        case japanese(original: String, hiragana: String, romaji: String, needsConvert: Bool)
        case newline
    }

    static func containsJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isJapaneseScalar)
    }

    static func isPureASCII(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value <= 0x7E }
    }

    /// True when the Japanese text contains Kanji or Katakana (so pressing Space in iOS IME
    /// should convert the hiragana reading into Kanji/Katakana). Pure hiragana does not need Space.
    static func needsConversion(_ text: String) -> Bool {
        text.unicodeScalars.contains { isKanji($0) || isKatakana($0) }
    }

    /// Converts Kanji (via Foundation `CFStringTokenizer` ja_JP) and Katakana into Hiragana,
    /// keeping `ー` (prolonged sound mark) and non-Japanese characters intact.
    static func toHiragana(_ text: String) -> String {
        let withReadings = kanjiToHiragana(text)
        return katakanaToHiragana(withReadings)
    }

    /// Converts Japanese text into unambiguous ASCII romaji for Apple's Japanese Romaji hardware IME.
    /// Every `ん` is emitted as `nn`, `っ` doubles the next consonant (or `xtu`), and `ー` becomes `-`.
    static func toRomaji(_ text: String) -> String {
        let hira = toHiragana(text)
        let chars = Array(hira)
        var out = ""
        var i = 0
        while i < chars.count {
            let c = chars[i]

            // Small っ (sokuon): double the following consonant when possible, else "xtu".
            if c == "っ" {
                if i + 1 < chars.count, let nextRomaji = kanaRomajiAt(chars, index: i + 1)?.romaji,
                   let first = nextRomaji.first,
                   "bcdfghjkmprstvwyz".contains(first) {
                    out.append(first)
                } else {
                    out += "xtu"
                }
                i += 1
                continue
            }

            if let match = kanaRomajiAt(chars, index: i) {
                out += match.romaji
                i += match.length
                continue
            }

            if let punct = punctuationMap[c] {
                out += punct
                i += 1
                continue
            }

            // Full-width ASCII (！..～) and full-width space -> half-width ASCII.
            if let scalar = c.unicodeScalars.first, c.unicodeScalars.count == 1 {
                if scalar.value == 0x3000 {
                    out.append(" ")
                    i += 1
                    continue
                }
                if scalar.value >= 0xFF01 && scalar.value <= 0xFF5E,
                   let half = UnicodeScalar(scalar.value - 0xFEE0) {
                    out.append(Character(half))
                    i += 1
                    continue
                }
                if scalar.value >= 0x20 && scalar.value <= 0x7E {
                    out.append(c)
                    i += 1
                    continue
                }
            }

            // Unsupported character (e.g., emoji): skip in romaji output.
            i += 1
        }
        return out
    }

    /// Splits input into ordered typing segments: newlines, ASCII letter runs, and Japanese runs.
    /// Digits and punctuation stay attached to an active Japanese run (e.g. "明日10時に会おう" is 1 run).
    static func segments(of text: String) -> [Segment] {
        var result = [Segment]()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (lineIdx, rawLine) in lines.enumerated() {
            if lineIdx > 0 { result.append(.newline) }
            let line = String(rawLine)
            guard !line.isEmpty else { continue }
            if !containsJapanese(line) {
                let ascii = asciiSanitized(line)
                if !ascii.isEmpty { result.append(.ascii(ascii)) }
                continue
            }

            // Split only when a contiguous ASCII-letter run (e.g. "LINE") sits next to Japanese,
            // so Japanese IME does not turn "LINE" into "りね".
            var current = ""
            var currentIsASCIILetters = false

            func flush() {
                guard !current.isEmpty else { return }
                if currentIsASCIILetters {
                    result.append(.ascii(current))
                } else if containsJapanese(current) {
                    let hira = toHiragana(current)
                    let rom = toRomaji(current)
                    if !rom.isEmpty {
                        result.append(.japanese(
                            original: current,
                            hiragana: hira,
                            romaji: rom,
                            needsConvert: needsConversion(current)
                        ))
                    }
                } else {
                    let ascii = asciiSanitized(current)
                    if !ascii.isEmpty { result.append(.ascii(ascii)) }
                }
                current = ""
            }

            for ch in line {
                let isASCIILetter = ch.isASCII && ch.isLetter
                if current.isEmpty {
                    current.append(ch)
                    currentIsASCIILetters = isASCIILetter
                } else if isASCIILetter == currentIsASCIILetters {
                    current.append(ch)
                } else if currentIsASCIILetters && ch.isASCII && (ch.isNumber || ch == " " || ch == "-" || ch == "_" || ch == ".") {
                    // Keep multi-word ASCII phrases like "Adv Pilot" or "iOS 27" together in one ASCII segment.
                    current.append(ch)
                } else {
                    flush()
                    current.append(ch)
                    currentIsASCIILetters = isASCIILetter
                }
            }
            flush()
        }
        return result
    }

    // MARK: - Helpers

    private static func isKanji(_ s: UnicodeScalar) -> Bool {
        (s.value >= 0x4E00 && s.value <= 0x9FFF) ||
        (s.value >= 0x3400 && s.value <= 0x4DBF) ||
        (s.value >= 0xF900 && s.value <= 0xFAFF)
    }

    private static func isHiragana(_ s: UnicodeScalar) -> Bool {
        s.value >= 0x3040 && s.value <= 0x309F
    }

    private static func isKatakana(_ s: UnicodeScalar) -> Bool {
        (s.value >= 0x30A0 && s.value <= 0x30FF) || (s.value >= 0xFF66 && s.value <= 0xFF9F)
    }

    private static func isJapaneseScalar(_ s: UnicodeScalar) -> Bool {
        isKanji(s) || isHiragana(s) || isKatakana(s) || (s.value >= 0x3000 && s.value <= 0x303F)
    }

    private static func asciiSanitized(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0.value >= 0x20 && $0.value <= 0x7E }.map(Character.init))
    }

    private static func kanjiToHiragana(_ input: String) -> String {
        guard input.unicodeScalars.contains(where: isKanji) else { return input }
        let ns = input as NSString
        let cfStr = input as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cfStr))
        let locale = Locale(identifier: "ja_JP") as CFLocale
        guard let tok = CFStringTokenizerCreate(kCFAllocatorDefault, cfStr, range, kCFStringTokenizerUnitWord, locale) else {
            return input
        }
        var out = ""
        var pos = 0
        while CFStringTokenizerAdvanceToNextToken(tok) != [] {
            let r = CFStringTokenizerGetCurrentTokenRange(tok)
            if r.location > pos {
                out += ns.substring(with: NSRange(location: pos, length: r.location - pos))
            }
            let tokenStr = ns.substring(with: NSRange(location: r.location, length: r.length))
            if tokenStr.unicodeScalars.contains(where: isKanji),
               let latin = CFStringTokenizerCopyCurrentTokenAttribute(tok, kCFStringTokenizerAttributeLatinTranscription) as? String {
                let m = NSMutableString(string: latin)
                CFStringTransform(m, nil, kCFStringTransformLatinHiragana, false)
                out += m as String
            } else {
                out += tokenStr
            }
            pos = r.location + r.length
        }
        if pos < CFStringGetLength(cfStr) {
            out += ns.substring(from: pos)
        }
        return out
    }

    private static func katakanaToHiragana(_ input: String) -> String {
        var out = ""
        out.reserveCapacity(input.count)
        for s in input.unicodeScalars {
            // ァ (0x30A1) .. ヶ (0x30F6) -> ぁ (0x3041) .. ゖ (0x3096); keep ー (0x30FC)
            if s.value >= 0x30A1 && s.value <= 0x30F6, let h = UnicodeScalar(s.value - 0x60) {
                out.append(Character(h))
            } else {
                out.append(Character(s))
            }
        }
        return out
    }

    private static func kanaRomajiAt(_ chars: [Character], index i: Int) -> (romaji: String, length: Int)? {
        if i + 1 < chars.count {
            let pair = String([chars[i], chars[i + 1]])
            if let r = digraphMap[pair] { return (r, 2) }
        }
        if let r = singleKanaMap[chars[i]] { return (r, 1) }
        return nil
    }

    private static let digraphMap: [String: String] = [
        "きゃ": "kya", "きゅ": "kyu", "きょ": "kyo",
        "しゃ": "sha", "しゅ": "shu", "しょ": "sho", "しぇ": "she",
        "ちゃ": "cha", "ちゅ": "chu", "ちょ": "cho", "ちぇ": "che",
        "にゃ": "nya", "にゅ": "nyu", "にょ": "nyo",
        "ひゃ": "hya", "ひゅ": "hyu", "ひょ": "hyo",
        "みゃ": "mya", "みゅ": "myu", "みょ": "myo",
        "りゃ": "rya", "りゅ": "ryu", "りょ": "ryo",
        "ぎゃ": "gya", "ぎゅ": "gyu", "ぎょ": "gyo",
        "じゃ": "ja",  "じゅ": "ju",  "じょ": "jo",  "じぇ": "je",
        "びゃ": "bya", "びゅ": "byu", "びょ": "byo",
        "ぴゃ": "pya", "ぴゅ": "pyu", "ぴょ": "pyo",
        "ふぁ": "fa",  "ふぃ": "fi",  "ふぇ": "fe",  "ふぉ": "fo",
        "てぃ": "thi", "でぃ": "dhi", "てゅ": "thu", "でゅ": "dhu",
        "うぃ": "wi",  "うぇ": "we",  "うぉ": "who",
        "ゔぁ": "va",  "ゔぃ": "vi",  "ゔぇ": "ve",  "ゔぉ": "vo",
        "つぁ": "tsa", "つぃ": "tsi", "つぇ": "tse", "つぉ": "tso",
        "とぅ": "twu", "どぅ": "dwu",
    ]

    private static let singleKanaMap: [Character: String] = [
        "あ": "a", "い": "i", "う": "u", "え": "e", "お": "o",
        "か": "ka", "き": "ki", "く": "ku", "け": "ke", "こ": "ko",
        "さ": "sa", "し": "shi", "す": "su", "せ": "se", "そ": "so",
        "た": "ta", "ち": "chi", "つ": "tsu", "て": "te", "と": "to",
        "な": "na", "に": "ni", "ぬ": "nu", "ね": "ne", "の": "no",
        "は": "ha", "ひ": "hi", "ふ": "fu", "へ": "he", "ほ": "ho",
        "ま": "ma", "み": "mi", "む": "mu", "め": "me", "も": "mo",
        "や": "ya", "ゆ": "yu", "よ": "yo",
        "ら": "ra", "り": "ri", "る": "ru", "れ": "re", "ろ": "ro",
        "わ": "wa", "を": "wo", "ん": "nn",
        "が": "ga", "ぎ": "gi", "ぐ": "gu", "げ": "ge", "ご": "go",
        "ざ": "za", "じ": "ji", "ず": "zu", "ぜ": "ze", "ぞ": "zo",
        "だ": "da", "ぢ": "di", "づ": "du", "で": "de", "ど": "do",
        "ば": "ba", "び": "bi", "ぶ": "bu", "べ": "be", "ぼ": "bo",
        "ぱ": "pa", "ぴ": "pi", "ぷ": "pu", "ぺ": "pe", "ぽ": "po",
        "ゔ": "vu",
        "ぁ": "xa", "ぃ": "xi", "ぅ": "xu", "ぇ": "xe", "ぉ": "xo",
        "ゃ": "xya", "ゅ": "xyu", "ょ": "xyo", "ゎ": "xwa", "っ": "xtu",
        "ー": "-",
    ]

    private static let punctuationMap: [Character: String] = [
        "。": ".", "、": ",", "「": "[", "」": "]", "・": "/",
        "！": "!", "？": "?", "（": "(", "）": ")",
    ]
}
