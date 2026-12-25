#if canImport(Speech) && !CHINA_BUILD
import Foundation

/// The retired speech library kept all its downloads under Application Support.
/// Identify its recognition, vocabulary and voice detection bundles by their
/// contents. A standalone Mac can share this directory with unrelated apps.
nonisolated enum LegacyDictationCleanup {
    static var root: URL {
        URL.applicationSupportDirectory.appending(path: "FluidAudio/Models", directoryHint: .isDirectory)
    }

    static func downloads(in directory: URL = root) throws -> [URL] {
        let files = FileManager.default
        guard files.fileExists(atPath: directory.path),
              try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              try directory.deletingLastPathComponent().resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { return [] }
        return try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey])
            .filter { folder in
                guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { return false }
                func contains(_ file: String) -> Bool {
                    files.fileExists(atPath: folder.appending(path: file).path)
                }
                return ((contains("JointDecision.mlmodelc") || contains("JointDecisionv3.mlmodelc"))
                        && contains("Decoder.mlmodelc"))
                    || (contains("AudioEncoder.mlmodelc") && contains("MelSpectrogram.mlmodelc"))
                    || contains("SenseVoicePreprocessor.mlmodelc")
                    || contains("silero-vad-unified-256ms-v6.2.1.mlmodelc")
            }
    }

    static func removeDownloads(in directory: URL = root) throws {
        for folder in try downloads(in: directory) {
            try FileManager.default.removeItem(at: folder)
        }
    }
}
#endif
