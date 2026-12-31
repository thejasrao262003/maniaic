import Foundation
import Testing
@testable import ManiaicCore

struct TinySpeechTests {
    private func code(_ s: String) -> String? { TinySpeech.language(Locale(identifier: s))?.code }
    @Test func findsTheModelForALanguage() {
        for (a, b) in ["hi_IN": "hi", "kn-IN": "kn", "kn_IN": "kn", "bn_IN": "bn", "ru": "ru", "ru_RU": "ru", "en_US": "en", "pt_BR": "pt", "nb": "no", "nb_NO": "no", "nn_NO": "no-Nynorsk", "uz": "uz-Latn", "uz_Cyrl": "uz-Cyrl", "ku": "ku-Kurmanji", "ckb": "ku-Sorani", "sr": "sr", "sr_Latn": "sr_latn", "ar_EG": "ar-EG", "ar_SA": "ar", "zh_CN": "zh-Hans", "zh_TW": "zh-Hant", "yue_CN": "yue"] { #expect(code(a) == b, "\(a): \(code(a) ?? "none")") }
        #expect(code("tlh") == nil)
    }
    @Test func appleGoesFirst() {
        func takes(_ s: String, _ apple: Bool, _ c: SpeechChoice = .best) -> Bool { TinySpeech.takes(Locale(identifier: s), apple: apple, c) }
        #expect(TinySpeech.available); #expect(!takes("en_US", true) && !takes("fr_FR", true) && !takes("ja_JP", true)); #expect(takes("hi_IN", true) && takes("kn_IN", true) && takes("ta_IN", true)); #expect(takes("ru", false))
        #expect(!takes("hi_IN", true, .apple) && takes("ru", false, .apple) && takes("en_US", true, .tiny)); #expect(!takes("mai_IN", true, .tiny) && !takes("tlh", false))
    }
    @Test func everyExtraLanguageCanBeUsed() {
        let l = TinySpeech.extra(besides: ["en_US", "hi_IN", "fr_FR"]); #expect(l.contains("ru") && l.contains("ar") && l.contains("nb") && !l.contains("en") && !l.contains("hi") && !l.contains("fr") && Set(l).count == l.count)
        for x in l { #expect(code(x) != nil && Languages.name(x) != x, "\(x): \(Languages.name(x))") }
        for m in TinySpeech.models { #expect(m.sha.count == 64 && m.size > 20_000_000 && !m.codes.isEmpty) }
    }
    @Test func wordsGetTheirLengthAndNeverOverlap() {
        let w = TinySpeech.spread([Word("a", 0.01, 0.05), Word("b", 0.1, 0.14), Word("c", 1, 1.04), Word("d", 1.02, 1.06)])
        #expect(w[0].start == 0 && w[2].end - w[2].start < 0.13); for (a, b) in zip(w, w.dropFirst()) { #expect(a.end <= b.start && a.start <= a.end) }; #expect(abs(w[1].end - 0.23) < 1e-9 || w[1].end - w[1].start >= 0.12)
    }
    @Test func unpacksOnlyWholeFiles() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("tiny-\(UUID()).txt"), text = Data(String(repeating: "speech ", count: 5000).utf8); try text.write(to: u); let z = u.appendingPathExtension("gz"); defer { try? FileManager.default.removeItem(at: z); try? FileManager.default.removeItem(at: u) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/gzip"); p.arguments = ["-k", u.path]; try p.run(); p.waitUntilExit(); let packed = try Data(contentsOf: z)
        #expect(try TinySpeech.unpack(packed) == text); #expect(throws: (any Error).self) { try TinySpeech.unpack(packed.dropLast(40)) }; #expect(throws: (any Error).self) { try TinySpeech.unpack(text) }
    }
    @Test func theChoiceIsKept() throws { var p = Preferences(); p.speech = .tiny; #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p)) == p); #expect(try JSONDecoder().decode(Preferences.self, from: Data(#"{"rules":[],"putBack":{}}"#.utf8)).speech == nil) }
}
