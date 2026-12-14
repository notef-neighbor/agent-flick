import Foundation

// Katakana and Hiragana -> unambiguous Romaji
expectEqual(JapaneseRomaji.toRomaji("テスト"), "tesuto", "katakana tesuto")
expectEqual(JapaneseRomaji.toRomaji("バッテリー"), "batteri-", "katakana sokuon and prolonged mark")
expectEqual(JapaneseRomaji.toRomaji("こんにちは"), "konnnichiha", "nn before ni")
expectEqual(JapaneseRomaji.toRomaji("ごめん"), "gomenn", "trailing nn")
expectEqual(JapaneseRomaji.toRomaji("ラーメン"), "ra-menn", "prolonged mark + trailing nn")
expectEqual(JapaneseRomaji.toRomaji("ちょっとまって"), "chottomatte", "digraph + sokuon")
expectEqual(JapaneseRomaji.toRomaji("しゃしゅしょ"), "shashusho", "digraphs")
expectEqual(JapaneseRomaji.toRomaji("あっ"), "axtu", "trailing sokuon")
expectEqual(JapaneseRomaji.toRomaji("ありがとう。"), "arigatou.", "japanese period")
expectEqual(JapaneseRomaji.toRomaji("「了解！」"), "[ryoukai!]", "brackets and exclamation")

// Kanji -> Hiragana -> Romaji
expectEqual(JapaneseRomaji.toRomaji("東京駅"), "toukyoueki", "kanji long vowels")
expectEqual(JapaneseRomaji.toRomaji("渋谷に着いたよ"), "shibuyanitsuitayo", "kanji + hiragana")
expectEqual(JapaneseRomaji.toRomaji("学校に行く"), "gakkouniiku", "kanji sokuon + long vowel")
expectEqual(JapaneseRomaji.toRomaji("今向かってるよ！"), "imamukatteruyo!", "casual kanji phrase")

// Conversion detection
expect(JapaneseRomaji.needsConversion("テスト"), "katakana needs Space conversion")
expect(JapaneseRomaji.needsConversion("東京駅"), "kanji needs Space conversion")
expect(!JapaneseRomaji.needsConversion("ありがとう"), "pure hiragana does not need Space conversion")

// Segmentation for mixed ASCII + Japanese + newlines
let mixed = JapaneseRomaji.segments(of: "LINE送ったよ\nありがとう")
expectEqual(mixed.count, 4, "LINE + okuttayo + newline + arigatou")
expectEqual(mixed[0], .ascii("LINE"), "first segment is ASCII LINE")
if case .japanese(_, _, let rom, let conv) = mixed[1] {
    expectEqual(rom, "okuttayo", "second segment romaji")
    expect(conv, "second segment contains kanji")
} else {
    expect(false, "second segment should be japanese")
}
expectEqual(mixed[2], .newline, "third segment is newline")
if case .japanese(_, _, let rom, let conv) = mixed[3] {
    expectEqual(rom, "arigatou", "fourth segment romaji")
    expect(!conv, "fourth segment is pure hiragana")
} else {
    expect(false, "fourth segment should be japanese")
}

// Pure ASCII stays a single ASCII segment
let asciiOnly = JapaneseRomaji.segments(of: "Hello World 123!")
expectEqual(asciiOnly, [.ascii("Hello World 123!")], "pure ASCII stays intact")

// Multi-word ASCII before Japanese preserves space inside ASCII segment
let withSpace = JapaneseRomaji.segments(of: "Adv Pilotから日本語")
expectEqual(withSpace.count, 2, "Adv Pilot + Japanese")
expectEqual(withSpace[0], .ascii("Adv Pilot"), "space preserved in Adv Pilot")

finish("JapaneseRomaji")
