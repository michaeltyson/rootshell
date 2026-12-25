#if canImport(Speech) && !CHINA_BUILD
//
//  DictationDisplayNames.swift
//  rootshell
//

import Foundation

extension DictationCommitMode {
    var displayName: String {
        switch self {
        case .preview: String(localized: "Preview")
        case .live: String(localized: "Live")
        case .handsFree: String(localized: "Hands-Free")
        }
    }

    var summary: String {
        switch self {
        case .preview: String(localized: "Review what you said, then tap Insert or Run. Nothing reaches the terminal on its own.")
        case .live: String(localized: "Each phrase is typed when you pause. Return is never pressed for you.")
        case .handsFree: String(localized: "Each phrase is typed and submitted with Return when you pause. Best for chatting with a coding agent.")
        }
    }
}

extension DictationFormatting {
    var displayName: String {
        switch self {
        case .auto: String(localized: "Automatic")
        case .command: String(localized: "Command")
        case .prose: String(localized: "Prose")
        case .agent: String(localized: "Agent Prompt")
        }
    }

    var summary: String {
        switch self {
        case .auto: String(localized: "Agent Prompt when a coding agent is running or the Agent preset is selected, otherwise Command.")
        case .command: String(localized: "Shell input: spoken symbols like “dash dash help” become --help, lowercase, no trailing period.")
        case .prose: String(localized: "Sentences exactly as recognized, with punctuation.")
        case .agent: String(localized: "Prompts for coding agents: filler words removed, “new line” breaks lines without submitting, and code idioms like “camel case user id”.")
        }
    }
}

extension DictationFormatter.Style {
    var displayName: String {
        switch self {
        case .command: String(localized: "Command")
        case .prose: String(localized: "Prose")
        case .agent: String(localized: "Agent Prompt")
        }
    }
}

#endif
