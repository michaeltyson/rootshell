#if canImport(Speech) && !CHINA_BUILD
//
//  DictationSettingsView.swift
//  rootshell
//
//  On-device dictation: language, how text reaches the terminal, formatting,
//  agent prompt helpers, voice commands, and advanced recognition tuning.
//

import SwiftUI
import Speech

struct DictationSettingsView: View {
    @Setting(Settings.Dictation.enabled) private var enabled
    @State private var hasLegacyDownloads = false
    @State private var confirmCleanup = false
    @State private var cleanupError: String?
    @State private var locales: [String] = []
    @Setting(Settings.Dictation.language) private var language
    @Setting(Settings.Dictation.commitMode) private var commitMode
    @Setting(Settings.Dictation.formatting) private var formatting
    @Setting(Settings.Dictation.vocabularyEnabled) private var vocabularyEnabled
    @Setting(Settings.Dictation.autoStopSilence) private var autoStopSilence

    var body: some View {
        List {
            if hasLegacyDownloads {
                Section {
                    Button("Delete Legacy Dictation Downloads", role: .destructive) {
                        confirmCleanup = true
                    }
                    .confirmationDialog("Delete old dictation files?", isPresented: $confirmCleanup) {
                        Button("Delete", role: .destructive) {
                            Task {
                                do {
                                    try await Task.detached { try LegacyDictationCleanup.removeDownloads() }.value
                                    hasLegacyDownloads = false
                                } catch {
                                    cleanupError = error.localizedDescription
                                }
                            }
                        }
                    } message: {
                        Text("This removes the previous speech models. Apple Speech and your vocabulary are unaffected.")
                    }
                    if let cleanupError { Text(cleanupError).foregroundStyle(.red) }
                } footer: {
                    #if targetEnvironment(macCatalyst)
                    Text("Other apps on this Mac may share these downloads.")
                    #endif
                }
            }
            if DictationSupport.isCompiled {
                enableSection
            } else {
                Text("Apple Speech requires OS version 26 or later.")
            }
            if enabled && DictationSupport.isCompiled {
                languageSection
                #if targetEnvironment(macCatalyst) || os(visionOS)
                commitSection
                #endif
                formattingSection
                agentSection
                #if targetEnvironment(macCatalyst) || os(visionOS)
                commandsSection
                #endif
                vocabularySection
                advancedSection
            }
        }
        .themedList()
        .navigationTitle("Dictation")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            hasLegacyDownloads = await Task.detached {
                (try? LegacyDictationCleanup.downloads().isEmpty) == false
            }.value
            if #available(iOS 26, macCatalyst 26, visionOS 26, *) {
                locales = await SpeechTranscriber.supportedLocales.map(\.identifier).sorted()
            }
        }
    }

    // MARK: - Sections

    private var enableSection: some View {
        Section {
            SettingToggle(Settings.Dictation.enabled, title: "Dictation", icon: "mic")
                .themedRow()
        } footer: {
            Text(enableFooter)
        }
    }

    private var enableFooter: String {
        let service = "Apple Speech"
        let chord = KeybindManager.shared.sequence(for: .toggle_dictation)?.symbolDescription
        #if targetEnvironment(macCatalyst)
        if let chord {
            return String(localized: "Speech is recognized by \(service) on this Mac; audio never leaves it. Press \(chord) or choose Shell › Dictation.")
        }
        return String(localized: "Speech is recognized by \(service) on this Mac; audio never leaves it. Choose Shell › Dictation to start.")
        #elseif os(visionOS)
        if let chord {
            return String(localized: "\(service) recognizes speech locally. Audio never leaves this device. Tap the Dictation mic in the toolbar, choose Dictation from the terminal context menu, or press \(chord) on a hardware keyboard.")
        }
        return String(localized: "\(service) recognizes speech locally. Audio never leaves this device. Tap the Dictation mic in the toolbar or choose Dictation from the terminal context menu.")
        #else
        if let chord {
            return String(localized: "Speech is recognized by \(service) on this device; audio never leaves it. Tap the Dictation toolbar key or press \(chord) on a hardware keyboard.")
        }
        return String(localized: "Speech is recognized by \(service) on this device; audio never leaves it. Tap the Dictation toolbar key to edit above the keyboard. Hold the up arrow to insert and press Return.")
        #endif
    }

    private var languageSection: some View {
        Section {
            Picker("Dictation Language", selection: $language) {
                Text("System Language").tag("")
                if !language.isEmpty && !locales.contains(language) {
                    Text(Locale.current.localizedString(forIdentifier: language) ?? language).tag(language)
                }
                ForEach(locales, id: \.self) { id in
                    Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                }
            }
            .themedRow()
        } footer: {
            Text("Apple Speech downloads language files on first use and transcribes on this device.")
        }
    }

    private var commitSection: some View {
        Section {
            Picker(selection: $commitMode) {
                ForEach(DictationCommitMode.allCases, id: \.self) { mode in
                    VStack(alignment: .leading) {
                        Text(mode.displayName)
                        Text(mode.summary).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(mode)
                }
            } label: {
                Text("Insert Text").settingRow(Settings.Dictation.commitMode)
            }
            .pickerStyle(.inline)
            .themedRow()
        } header: {
            SettingGroupHeader("Insert Text", group: .dictation)
        } footer: {
            if commitMode == .handsFree {
                Text("Hands-Free runs every phrase as soon as you pause. A misheard shell command runs too, so prefer it for conversations with a coding agent.")
            }
        }
    }

    private var formattingSection: some View {
        Section {
            Picker(selection: $formatting) {
                ForEach(DictationFormatting.allCases, id: \.self) { value in
                    VStack(alignment: .leading) {
                        Text(value.displayName)
                        Text(value.summary).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(value)
                }
            } label: {
                Text("Formatting").settingRow(Settings.Dictation.formatting)
            }
            .pickerStyle(.inline)
            .themedRow()
        } header: {
            SettingGroupHeader("Formatting", group: .dictation)
        } footer: {
            Text("In Command formatting say “dash”, “dot”, “slash”, “pipe”, “tilde”, “quote”, “dollar home” or “and and” for shell symbols.")
        }
    }

    private var agentSection: some View {
        Section {
            SettingDescribedToggle(Settings.Dictation.removeFillers, title: "Remove Filler Words",
                                   description: "Drops “um” and “uh” from prose and prompts.")
                .themedRow()
            SettingDescribedToggle(Settings.Dictation.spokenCode, title: "Spoken Code Idioms",
                                   description: "“camel case user id” → userId, “snake case”, “backtick … backtick”, “at file main dot swift” → @main.swift, and “slash compact” → /compact.")
                .themedRow()
            SettingDescribedToggle(Settings.Dictation.quickReplies, title: "Agent Quick Replies",
                                   description: "Saying only “one” to “nine”, “yes” or “no” answers an agent's menu with that key.")
                .themedRow()
        } header: {
            SettingGroupHeader("Agent Prompts", group: .dictation)
        } footer: {
            Text("Prompts are sent with bracketed paste, so “new line” and “new paragraph” add line breaks without submitting. Return is pressed only when you choose Run or say “press enter”.")
        }
    }

    private var commandsSection: some View {
        Section {
            SettingToggle(Settings.Dictation.voiceCommands, title: "Voice Commands", icon: "command")
                .themedRow()
        } header: {
            SettingGroupHeader("Voice Commands", group: .dictation)
        } footer: {
            Text("When a phrase is only a command it acts instead of typing: “press enter”, “scratch that”, “escape”, “tab”, “control C”, “up arrow”, “clear line”. Ending a phrase with “…and press enter” types it, then runs it.")
        }
    }

    private var vocabularySection: some View {
        Section {
            NavigationLink {
                DictationVocabularyView()
                    .settingsCloseItem()
            } label: {
                LabeledContent {
                    Text(vocabularyEnabled ? String(localized: "On") : String(localized: "Off"))
                } label: {
                    Text("Vocabulary Boost").settingRow(Settings.Dictation.vocabularyEnabled)
                }
            }
            .themedRow()
        } footer: {
            Text("Teach dictation words it would otherwise mishear, like kubectl, hostnames, and identifiers on screen.")
        }
    }

    private var advancedSection: some View {
        Section {
            Picker(selection: $autoStopSilence) {
                Text("Never").tag(0.0)
                ForEach([2.0, 4.0, 8.0, 15.0], id: \.self) { seconds in
                    Text(Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .abbreviated))).tag(seconds)
                }
            } label: {
                Text("Stop After Silence").settingRow(Settings.Dictation.autoStopSilence)
            }
            .themedRow()

        }
    }
}
#endif
