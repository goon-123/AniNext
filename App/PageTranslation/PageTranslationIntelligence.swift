import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif
import AnimeCore

/// The language model that comes with Apple Intelligence (iOS 26): nothing to download
/// here, no key, and nothing leaves the device.
struct IntelligencePageTranslator: PageTranslator {
    let name = "intelligence"
    let title = "Apple Intelligence"

    /// nil when it can be used, otherwise why not.
    static var obstacle: String? {
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return L("Needs iOS 26") }
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return L("This device doesn't have Apple Intelligence")
        case .unavailable(.appleIntelligenceNotEnabled): return L("Turn on Apple Intelligence in the Settings app")
        case .unavailable(.modelNotReady): return L("Apple Intelligence is still downloading")
        case .unavailable: return L("Apple Intelligence isn't available right now")
        }
        #else
        return L("Needs iOS 26")
        #endif
    }

    func translate(_ job: PageTranslationJob) async throws -> [String] {
        if let obstacle = Self.obstacle { throw PageTranslationError.unavailable(obstacle) }
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return [] }
        // Meant for rewriting what someone else wrote, which a translation is.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        guard [job.source, job.target].compactMap({ $0 }).allSatisfy({ model.supportsLocale(Locale(identifier: $0)) }) else {
            throw PageTranslationError.unavailable(L("Apple Intelligence can't translate between these two languages. Choose another translator."))
        }
        // A model this small mixes balloons up when it gets several at once.
        var found: [String] = [], failed = 0
        for text in job.texts {
            try Task.checkCancellation()
            var answer: String?
            do {
                let session = LanguageModelSession(model: model, instructions: PlainPageTranslation.instructions(job))
                let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 60 + text.count * 4)
                answer = PlainPageTranslation.clean(try await session.respond(to: text, options: options).content, of: text, job)
            } catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation() }
            if answer == nil { failed += 1 }
            found.append(answer ?? "")
        }
        // Mostly refused: better done by someone else as a whole.
        if failed * 2 > job.texts.count { throw PageTranslationError.declined(title) }
        return found
        #else
        return []
        #endif
    }
}
