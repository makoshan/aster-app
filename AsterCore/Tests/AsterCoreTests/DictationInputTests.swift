import Testing
@testable import AsterCore

@Suite("Dictation input")
struct DictationInputTests {
    @Test("speaking after typing appends instead of replacing what was typed")
    func appendsToExistingText() {
        #expect(
            DictationInput.merged(base: "昨晚忘戴手表", dictation: "11 点半睡的")
                == "昨晚忘戴手表11 点半睡的"
        )
    }

    @Test("an empty field takes the transcript as-is")
    func startsFromEmpty() {
        #expect(DictationInput.merged(base: "", dictation: "分析昨晚睡眠") == "分析昨晚睡眠")
    }

    @Test("a latin word keeps a separator so two words do not fuse")
    func separatesLatinBoundary() {
        #expect(DictationInput.merged(base: "HRV", dictation: "怎么看") == "HRV 怎么看")
        #expect(DictationInput.merged(base: "昨晚睡了 7", dictation: "小时") == "昨晚睡了 7 小时")
    }

    @Test("punctuation and spaces are left alone")
    func keepsExplicitPunctuation() {
        #expect(DictationInput.merged(base: "今天很累，", dictation: "要不要休息") == "今天很累，要不要休息")
        #expect(DictationInput.merged(base: "记一下 ", dictation: "午饭") == "记一下 午饭")
    }
}
