import Foundation

/// A language model the person downloads once. It runs on the device, so nothing is sent
/// anywhere, and nobody else decides what may be translated.
public struct PageLocalModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// Always one exact file, checked after the download.
    public let url: URL
    public let bytes: Int64
    public let sha256: String
    public let license: String
    /// The least memory a device needs to run it beside the reader.
    public let memory: UInt64
    /// What it was made for, which decides how it's asked.
    enum Kind: Sendable { case translator, chat }
    let kind: Kind

    public func runs(on physicalMemory: UInt64) -> Bool { physicalMemory >= memory }
}

public extension PageLocalModel {
    // Devices report a little less than what they're sold with.
    private static let sixGB: UInt64 = 5_400_000_000, eightGB: UInt64 = 7_200_000_000
    /// The first one that runs is the one to start with. Qwen's file, size and
    /// sum are those of Yorin's list (https://github.com/yorinapp/yorin, Apache License 2.0).
    static let all = [
        PageLocalModel(id: "hy-mt3-1.8b", name: "Hy-MT3 · 1.8B",
                       url: URL(string: "https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF/resolve/main/Hy-MT3-1.8B-Q4_K_M.gguf")!,
                       bytes: 1_348_432_160, sha256: "bae6e591103654ff43ef0de7d1492f6e6df1f955505f6bb2cc52e86fc399a942", license: "Apache 2.0", memory: sixGB, kind: .translator),
        PageLocalModel(id: "qwen3-4b", name: "Qwen 3 · 4B",
                       url: URL(string: "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-Q4_K_M.gguf")!,
                       bytes: 2_497_281_120, sha256: "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597", license: "Apache 2.0", memory: eightGB, kind: .chat)
    ]
    static func find(_ id: String?) -> PageLocalModel? { all.first { $0.id == id } }

    /// What it's sent for one balloon, exactly as it was taught to read it. llama.cpp's own
    /// guess at that is wrong for Hy-MT3. The second try is stricter.
    func prompt(_ text: String, _ job: PageTranslationJob, again: Bool) -> String {
        // Nothing on a page can pass for one of the marks below.
        let turns = turns(text, job, again: again).map { ($0.role, $0.text.replacingOccurrences(of: "<[|｜]", with: "", options: .regularExpression)) }
        switch kind {
        case .translator: return "<｜hy_begin▁of▁sentence｜>" + turns.map { "<｜hy_User｜>" + $0.1 }.joined() + "<｜hy_Assistant｜>"
        case .chat: return turns.map { "<|im_start|>\($0.0)\n\($0.1)<|im_end|>\n" }.joined() + "<|im_start|>assistant\n"
        }
    }
    internal func turns(_ text: String, _ job: PageTranslationJob, again: Bool) -> [(role: String, text: String)] {
        // Made to translate, and asked the way its makers say: without instructions first.
        if kind == .translator {
            let target = PageTranslationLanguage.promptName(job.target)
            return [("user", "Translate the following text into \(target). Note that you should only output the translated result\(again ? " in \(target)" : "") without any additional explanation:\n\n\(text)")]
        }
        var instructions = PlainPageTranslation.instructions(job)
        if again { instructions += " Write in \(PageTranslationLanguage.promptName(job.target)) only." }
        return [("system", instructions), ("user", text)]
    }
    /// Enough for a long-winded translation, and an end to one that repeats itself.
    static func longest(_ text: String) -> Int { 48 + text.count * 4 }
}
