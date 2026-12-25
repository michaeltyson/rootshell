#if canImport(Speech) && !CHINA_BUILD
import SwiftUI

// MARK: - Dictation HUD

extension MainView {
    var dictationTarget: DictationTarget? {
        guard terminals.indices.contains(selectedTabIndex) else { return nil }
        return terminals[selectedTabIndex].focusedTerminal
    }

    /// First press opens the HUD and starts listening; a second press dismisses
    /// it, like the other HUDs. Dismissal stops listening via `onChange`.
    func toggleDictationHUD(from terminal: Ghostty.TerminalView?) {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        guard let terminal = terminal ?? (dictationTarget as? Ghostty.TerminalView),
              let window = terminal.window else { return }
        DictationComposer.toggle(in: window, target: terminal)
        #else
        if showDictationHUD {
            showDictationHUD = false
            return
        }
        let controller = DictationController.shared
        let terminal = terminal ?? (terminals.indices.contains(selectedTabIndex) ? terminals[selectedTabIndex].focusedTerminal : nil)
        let target: DictationTarget? = terminal
        showDictationHUD = true
        guard let target, !controller.isActive else { return }
        controller.dismissError()
        controller.start(target: target, owner: DictationController.hudOwner)
        #endif
    }
}
#endif
