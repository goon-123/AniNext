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
    /// It thinks aloud unless it's told not to.
    var thinks = false

    public func runs(on physicalMemory: UInt64) -> Bool { physicalMemory >= memory }
}

public extension PageLocalModel {
    // Devices report a little less than what they're sold with.
    private static let sixGB: UInt64 = 5_400_000_000, eightGB: UInt64 = 7_200_000_000
    /// The first one that runs is the one to start with. The files, their sizes and sums
    /// are those of Yorin's list (https://github.com/yorinapp/yorin, Apache License 2.0).
    static let all = [
        PageLocalModel(id: "qwen3-4b", name: "Qwen 3 · 4B",
                       url: URL(string: "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-Q4_K_M.gguf")!,
                       bytes: 2_497_281_120, sha256: "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597", license: "Apache 2.0", memory: eightGB),
        PageLocalModel(id: "qwen3-1.7b", name: "Qwen 3 · 1.7B",
                       url: URL(string: "https://huggingface.co/unsloth/Qwen3-1.7B-GGUF/resolve/main/Qwen3-1.7B-Q4_K_M.gguf")!,
                       bytes: 1_107_409_472, sha256: "b139949c5bd74937ad8ed8c8cf3d9ffb1e99c866c823204dc42c0d91fa181897", license: "Apache 2.0", memory: sixGB, thinks: true)
    ]
    static func find(_ id: String?) -> PageLocalModel? { all.first { $0.id == id } }

    /// What it's told for one balloon, by role. The second try is stricter.
    func turns(_ text: String, _ job: PageTranslationJob, again: Bool) -> [(role: String, text: String)] {
        var instructions = PlainPageTranslation.instructions(job)
        if again { instructions += " Write in \(PageTranslationLanguage.promptName(job.target)) only." }
        if thinks { instructions += " /no_think" }
        return [("system", instructions), ("user", text)]
    }
    /// Enough for a long-winded translation, and an end to one that repeats itself.
    static func longest(_ text: String) -> Int { 48 + text.count * 4 }
}
