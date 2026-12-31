// Running a model with llama.cpp is adapted from Yorin (https://github.com/yorinapp/yorin),
// Apache License 2.0. Changed for AniNext: its own queue, and it stops when the app leaves
// the screen. See App/PageTranslationLicenses.txt.

import Foundation
#if canImport(UIKit)
import UIKit
#endif
#if canImport(os)
import os
#endif
import AnimeCore
#if canImport(llama)
import llama

/// Runs one downloaded model at a time. It's loaded with the first balloon and put away
/// again soon after the last, when memory runs low, and when the app leaves the screen.
final class PageLocalModelEngine: @unchecked Sendable {
    static let shared = PageLocalModelEngine()
    /// Everything below is only touched here: it takes a while, and one after the other.
    private let queue = DispatchQueue(label: "page-local-model", qos: .userInitiated)
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var loaded: String?
    private var used = 0
    private static let room: UInt32 = 2048

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        var isOn: Bool { lock.withLock { on } }
        func set(_ value: Bool) { lock.withLock { on = value } }
    }
    /// iOS doesn't let an app use the graphics chip once it has left the screen.
    private let away = Flag()

    private init() {
        #if canImport(UIKit)
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in self?.away.set(true); self?.putAway() }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in self?.away.set(false) }
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in self?.putAway() }
        #endif
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }
    func putAway() { queue.async { self.unload() } }

    func reply(_ id: String, file: String, bytes: Int64, turns: [(role: String, text: String)], longest: Int) async throws -> String {
        let cancelled = Flag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    let result = Result { try self.run(id, file: file, bytes: bytes, turns: turns, longest: longest) { cancelled.isOn || self.away.isOn } }
                    self.rest()
                    continuation.resume(with: result)
                }
            }
        } onCancel: { cancelled.set(true) }
    }

    private func rest() {
        used += 1
        let now = used
        queue.asyncAfter(deadline: .now() + 45) { if self.used == now { self.unload() } }
    }
    private func unload() {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        context = nil; model = nil; loaded = nil
    }
    private func load(_ id: String, file: String, bytes: Int64) throws {
        guard loaded != id else { return }
        unload()
        let short = PageTranslationError.unavailable(L("There isn't enough free memory for this model right now. Close other apps, or choose a smaller one."))
        #if os(iOS) && !targetEnvironment(simulator)
        // iOS ends an app that takes too much, so it isn't tried.
        guard Int64(os_proc_available_memory()) > bytes + 400_000_000 else { throw short }
        #endif
        var wanted = llama_model_default_params()
        #if targetEnvironment(simulator) || !canImport(UIKit)
        wanted.n_gpu_layers = 0
        #else
        wanted.n_gpu_layers = 99
        #endif
        guard let model = llama_model_load_from_file(file, wanted) else {
            throw PageTranslationError.unavailable(L("This model couldn't be opened. Delete it and download it again."))
        }
        var settings = llama_context_default_params()
        settings.n_ctx = Self.room; settings.n_batch = 512; settings.n_ubatch = 512
        let threads = Int32(max(2, min(6, ProcessInfo.processInfo.activeProcessorCount - 2)))
        settings.n_threads = threads; settings.n_threads_batch = threads
        guard let context = llama_init_from_model(model, settings) else { llama_model_free(model); throw short }
        self.model = model; self.context = context; loaded = id
    }

    private func run(_ id: String, file: String, bytes: Int64, turns: [(role: String, text: String)], longest: Int, stopped: () -> Bool) throws -> String {
        if stopped() { throw CancellationError() }
        try load(id, file: file, bytes: bytes)
        guard let model, let context, let words = llama_model_get_vocab(model) else { return "" }
        let failed = PageTranslationError.unavailable(L("The model stopped unexpectedly."))
        func feed(_ tokens: inout [llama_token]) throws {
            var start = 0
            while start < tokens.count {
                if stopped() { throw CancellationError() }
                let count = min(512, tokens.count - start)
                let status = tokens.withUnsafeMutableBufferPointer { llama_decode(context, llama_batch_get_one($0.baseAddress! + start, Int32(count))) }
                guard status == 0 else { if stopped() { throw CancellationError() }; throw failed }
                start += count
            }
        }
        var tokens = Self.tokens(Self.prompt(model, turns), words)
        let left = Int(Self.room) - tokens.count - 1
        guard !tokens.isEmpty, left > 16 else { return "" }

        llama_memory_clear(llama_get_memory(context), true)
        // Always the likeliest word, but not the same few over and over.
        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else { throw failed }
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_penalties(llama_vocab_n_tokens(words), 64, 1.1, 0, 0))
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy())

        try feed(&tokens)
        var answer: [UInt8] = [], piece = [CChar](repeating: 0, count: 256)
        for _ in 0..<min(longest, left) {
            let next = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(words, next) { break }
            let count = llama_token_to_piece(words, next, &piece, Int32(piece.count), 0, false)
            if count > 0 { answer += piece[0..<Int(count)].map { UInt8(bitPattern: $0) } }
            var one = [next]
            try feed(&one)
        }
        return String(decoding: answer, as: UTF8.self)
    }

    /// The turns as this model was taught to read them.
    private static func prompt(_ model: OpaquePointer, _ turns: [(role: String, text: String)]) -> String {
        let roles = turns.map { strdup($0.role) }, texts = turns.map { strdup($0.text) }
        defer { (roles + texts).forEach { free($0) } }
        let messages = zip(roles, texts).map { llama_chat_message(role: $0.map { UnsafePointer($0) }, content: $1.map { UnsafePointer($0) }) }
        var size = turns.reduce(1024) { $0 + $1.text.utf8.count * 2 }
        for _ in 0..<2 {
            var buffer = [CChar](repeating: 0, count: size)
            let count = Int(llama_chat_apply_template(llama_model_chat_template(model, nil), messages, messages.count, true, &buffer, Int32(size)))
            if count <= 0 { break }
            if count > size { size = count + 1; continue }
            return String(decoding: buffer[0..<count].map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return turns.map { "<|im_start|>\($0.role)\n\($0.text)<|im_end|>\n" }.joined() + "<|im_start|>assistant\n"
    }
    private static func tokens(_ text: String, _ words: OpaquePointer) -> [llama_token] {
        let length = Int32(text.utf8.count), needed = -llama_tokenize(words, text, length, nil, 0, true, true)
        guard needed > 0 else { return [] }
        var tokens = [llama_token](repeating: 0, count: Int(needed))
        return Array(tokens.prefix(Int(max(0, llama_tokenize(words, text, length, &tokens, needed, true, true)))))
    }
}
#endif

/// Translates with a downloaded model, one balloon after the other.
struct LocalPageTranslator: PageTranslator {
    let model: PageLocalModel
    let file: URL
    var name: String { "local:" + model.id }
    var title: String { model.name }

    /// nil when models can run here, otherwise why not.
    static var obstacle: String? {
        #if canImport(llama)
        // Left out by some way of signing: everything else still works.
        #if os(iOS)
        guard let folder = Bundle.main.privateFrameworksURL, FileManager.default.fileExists(atPath: folder.appendingPathComponent("llama.framework/llama").path) else {
            return L("This copy of AniNext can't run downloaded models")
        }
        #endif
        return PageLocalModel.all.contains { $0.runs(on: ProcessInfo.processInfo.physicalMemory) } ? nil : L("Needs a device with at least 6 GB of memory")
        #else
        return L("Doesn't work in the simulator")
        #endif
    }

    func translate(_ job: PageTranslationJob) async throws -> [String] {
        if let obstacle = Self.obstacle { throw PageTranslationError.unavailable(obstacle) }
        #if canImport(llama)
        var found: [String] = []
        for text in job.texts {
            var answer: String?
            for again in [false, true] where answer == nil {
                try Task.checkCancellation()
                let reply = try await PageLocalModelEngine.shared.reply(model.id, file: file.path, bytes: model.bytes, turns: model.turns(text, job, again: again), longest: PageLocalModel.longest(text))
                answer = PlainPageTranslation.clean(reply, of: text, job)
            }
            // Empty: this balloon keeps its own words.
            found.append(answer ?? "")
        }
        if !job.texts.isEmpty, found.allSatisfy(\.isEmpty) { throw PageTranslationError.unreadable(title) }
        return found
        #else
        return []
        #endif
    }
}
