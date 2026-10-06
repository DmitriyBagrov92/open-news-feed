import CoreModels
import Foundation
import Testing

/// Nothing the network, the stored preferences or a layout pass hands over may end the app.
@Suite("Safety")
struct SafetyTests {
    @Test("a floating value becomes an Int without the trap: NaN is 0, infinities and huge values clamp")
    func clampedInt() {
        #expect(Double.nan.clampedInt == 0)
        #expect(Double.infinity.clampedInt == .max)
        #expect((-Double.infinity).clampedInt == .min)
        #expect(1e30.clampedInt == .max)
        #expect((-1e30).clampedInt == .min)
        #expect(3.9.clampedInt == 3)
        #expect((-3.9).clampedInt == -3)
        #expect(CGFloat(1280.5).clampedInt == 1280)
    }

    @Test("a comment whose author key is not a valid key decodes with none")
    func invalidAuthorKey() throws {
        let json = #"{"id":"c1","body":"hi","createdAt":"2026-09-26T12:00:00.000Z","authorKey":"not a key"}"#
        let comment = try JSONDecoder().decode(CoreModels.Comment.self, from: Data(json.utf8))
        #expect(comment.authorKey == "")
    }
}

@Suite("Hidden comments (Guideline 1.2: a reader removes a post from their view at once)")
struct HiddenCommentsTests {
    @Test("once each, newest last, the latest 1000 kept; tolerant decoding")
    func hide() throws {
        var prefs = Preferences()
        prefs.hideComment("a")
        prefs.hideComment("a")
        prefs.hideComment("")
        #expect(prefs.hiddenComments == ["a"])
        for i in 0..<1005 { prefs.hideComment("c\(i)") }
        #expect(prefs.hiddenComments.count == 1000)
        #expect(prefs.hiddenComments.last == "c1004")
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data(#"{"hiddenComments":["x","",7]}"#.utf8))
        #expect(decoded.hiddenComments.isEmpty, "a corrupt list falls back to none")
        let kept = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        #expect(kept.hiddenComments == prefs.hiddenComments)
    }
}
