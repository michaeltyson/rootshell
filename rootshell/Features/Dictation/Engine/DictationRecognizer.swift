#if canImport(Speech) && !CHINA_BUILD
@preconcurrency import AVFoundation
import Speech

nonisolated enum DictationError: LocalizedError {
    case unavailable, microphoneDenied
    case audioUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "Apple Speech is unavailable for this device or language.")
        case .microphoneDenied: String(localized: "Microphone access is off for Rootshell.")
        case .audioUnavailable(let reason): reason
        }
    }
}

@MainActor
final class DictationRecognizer {
    enum Event {
        case partial(String), phrase(String), silenceTimeout, failed(String)
    }

    let (events, output) = AsyncStream<Event>.makeStream()
    private var results: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var finishAnalysis: (() async throws -> Void)?
    private var cancelAnalysis: (() async -> Void)?

    @available(iOS 26, macCatalyst 26, visionOS 26, *)
    func start(language: String, terms: [DictationVocabulary.Entry], silence: Double,
               capture: DictationAudioCapture, activate: () throws -> Void) async throws {
        let requested = language.isEmpty ? Locale.current : Locale(identifier: language)
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
            throw DictationError.unavailable
        }
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw DictationError.unavailable
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        if !terms.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = terms.map(\.term)
            try await analyzer.setContext(context)
        }
        let (input, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: input)
        cancelAnalysis = {
            continuation.finish()
            await analyzer.cancelAndFinishNow()
        }
        finishAnalysis = {
            continuation.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        try Task.checkCancellation()
        try activate()
        try capture.start(format: format) { buffer in
            continuation.yield(AnalyzerInput(buffer: buffer))
        }
        let aliases = DictationVocabulary.Aliases(terms)
        results = Task { [weak self, output] in
            defer { output.finish() }
            do {
                for try await result in module.results {
                    guard !Task.isCancelled else { return }
                    let raw = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let text = aliases?.applying(to: raw) ?? raw
                    output.yield(result.isFinal ? .phrase(text) : .partial(text))
                    self?.resetTimeout(silence)
                }
            } catch {
                if !Task.isCancelled { output.yield(.failed(error.localizedDescription)) }
            }
        }
        resetTimeout(silence)
    }

    private func resetTimeout(_ seconds: Double) {
        timeout?.cancel()
        guard seconds > 0, finishAnalysis != nil else { return }
        timeout = Task { [output] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { output.yield(.silenceTimeout) }
        }
    }

    func finish() async {
        timeout?.cancel()
        let finish = finishAnalysis
        finishAnalysis = nil
        do { try await finish?() }
        catch { output.yield(.failed(error.localizedDescription)); await cancel() }
    }

    func cancel() async {
        timeout?.cancel()
        results?.cancel()
        output.finish()
        await cancelAnalysis?()
    }
}
#endif
