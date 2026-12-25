#if os(iOS) && !targetEnvironment(macCatalyst) && canImport(Speech) && !CHINA_BUILD
import Combine
import Observation
import UIKit

/// Lives in the app window so swapping the terminal input view for the system
/// keyboard never removes the editor that requested focus.
final class DictationComposer: UIView, UITextViewDelegate, UIGestureRecognizerDelegate {
    private static weak var current: DictationComposer?

    static func toggleDraftMic() { current?.toggleMic() }

    static func toggle(in window: UIWindow, target: DictationTarget, agentHint: Bool = false,
                       sourceKeyboard: TerminalTouchKeyboardView? = nil) {
        if let current {
            let sameTarget = current.target === target
            current.dismiss()
            if sameTarget { return }
        }
        let composer = DictationComposer(target: target, agentHint: agentHint)
        composer.sourceKeyboard = sourceKeyboard
        current = composer
        composer.present(in: window)
    }

    private weak var target: DictationTarget?
    private weak var previousResponder: UIView?
    private var terminal: Ghostty.TerminalView? { target as? Ghostty.TerminalView }
    private let agentHint: Bool
    private let controller = DictationController.shared
    private let field = UITextView()
    private let placeholder = UILabel()
    private let close = UIButton(type: .system)
    private let mic = UIButton(type: .system)
    private let insert = UIButton(type: .system)
    private let waveform = DictationWaveform()
    private let elapsed = UILabel()
    private let status = UILabel()
    private var startTime: TimeInterval?
    private var ticker: Timer?
    private var toolbarLimit: NSLayoutConstraint!
    private var textHeight: NSLayoutConstraint!
    private var editing = false
    private weak var sourceKeyboard: TerminalTouchKeyboardView?
    private var activeKeyboard: TerminalTouchKeyboardView? {
        if editing { return TextFieldTouchKeyboard.shared.draftKeyboard }
        return terminal?.keyboardAccessoryController?.touchKeyboard ?? sourceKeyboard
    }
    private var themeSource: TerminalTouchKeyboardHost? { terminal ?? sourceKeyboard?.host }
    private let surface = UIVisualEffectView()
    private var palette: TerminalTouchKeyboardPalette?
    private var observations = Set<AnyCancellable>()
    private var composerWidth: NSLayoutConstraint!
    private var composerCenter: NSLayoutConstraint!
    private lazy var outsideTap: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(restoreKeyboard))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        return tap
    }()

    private init(target: DictationTarget, agentHint: Bool) {
        self.target = target
        self.agentHint = agentHint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.16
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 3)

        surface.layer.cornerRadius = 18
        surface.layer.cornerCurve = .continuous
        surface.clipsToBounds = true
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)

        field.backgroundColor = .clear
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.textContainerInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        field.textContainer.lineFragmentPadding = 0
        field.accessibilityLabel = String(localized: "Dictation draft")
        field.delegate = self
        placeholder.text = String(localized: "Type or dictate…")
        placeholder.font = field.font
        placeholder.textColor = .placeholderText
        placeholder.isUserInteractionEnabled = false
        placeholder.isAccessibilityElement = false
        field.addSubview(placeholder)

        close.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)), for: .normal)
        close.tintColor = .secondaryLabel
        close.accessibilityLabel = String(localized: "Close Dictation")
        close.addAction(UIAction { [weak self] _ in self?.dismiss() }, for: .touchUpInside)
        mic.addAction(UIAction { [weak self] _ in self?.toggleMic() }, for: .touchUpInside)
        insert.setImage(UIImage(systemName: "arrow.up.circle",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 27)), for: .normal)
        insert.accessibilityLabel = String(localized: "Insert")
        insert.accessibilityHint = String(localized: "Hold to insert and press Return.")
        insert.addAction(UIAction { [weak self] _ in self?.send(submit: false) }, for: .touchUpInside)
        let submitTitle = String(localized: "Insert and Press Return")
        insert.menu = UIMenu(children: [
            UIAction(title: submitTitle, image: UIImage(systemName: "return")) { [weak self] _ in
                self?.send(submit: true)
            }
        ])
        insert.accessibilityCustomActions = [UIAccessibilityCustomAction(name: submitTitle) { [weak self] _ in
            self?.send(submit: true)
            return true
        }]

        elapsed.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        elapsed.textColor = .secondaryLabel
        elapsed.setContentHuggingPriority(.required, for: .horizontal)
        elapsed.setContentCompressionResistancePriority(.required, for: .horizontal)
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel
        status.numberOfLines = 2
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let lane = UIView()
        waveform.isOpaque = false
        lane.addSubview(waveform)
        lane.addSubview(status)
        let row = UIStackView(arrangedSubviews: [close, lane, elapsed, mic, insert])
        row.alignment = .center
        row.spacing = 4
        for view in [field, row, status, waveform] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(field)
        addSubview(row)
        textHeight = field.heightAnchor.constraint(equalToConstant: 36)
        textHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            field.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            textHeight,
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            row.heightAnchor.constraint(equalToConstant: 44),
            lane.heightAnchor.constraint(equalTo: row.heightAnchor),
            waveform.leadingAnchor.constraint(equalTo: lane.leadingAnchor),
            waveform.trailingAnchor.constraint(equalTo: lane.trailingAnchor, constant: -6),
            waveform.centerYAnchor.constraint(equalTo: lane.centerYAnchor),
            waveform.heightAnchor.constraint(equalToConstant: 22),
            status.leadingAnchor.constraint(equalTo: lane.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: lane.trailingAnchor),
            status.centerYAnchor.constraint(equalTo: lane.centerYAnchor),
        ] + [close, mic, insert].flatMap { [
            $0.widthAnchor.constraint(equalToConstant: 44), $0.heightAnchor.constraint(equalToConstant: 44)
        ] })
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func present(in window: UIWindow) {
        // A UIWindow's own keyboard guide can remain at the safe area even
        // with a docked keyboard. Use the presenting controller's guide.
        var presenter = window.rootViewController
        while let next = presenter?.presentedViewController, !next.isBeingDismissed {
            presenter = next
        }
        guard let host = presenter?.view else { return }
        host.addSubview(self)
        let safe = host.safeAreaLayoutGuide
        composerWidth = widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -12)
        composerWidth.priority = UILayoutPriority(999)
        composerCenter = centerXAnchor.constraint(equalTo: safe.centerXAnchor)
        let resting = bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8)
        resting.priority = .defaultLow
        toolbarLimit = bottomAnchor.constraint(lessThanOrEqualTo: window.bottomAnchor, constant: -8)
        let topLimit = topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: 4)
        topLimit.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            composerWidth, composerCenter, topLimit,
            bottomAnchor.constraint(lessThanOrEqualTo: host.keyboardLayoutGuide.topAnchor, constant: -8),
            resting, toolbarLimit,
        ])
        updateTheme()
        ThemeManager.shared.themeDidChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.updateTheme()
        }.store(in: &observations)
        ThemeOverrideManager.shared.overridesDidChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.updateTheme()
        }.store(in: &observations)
        updateToolbarLimit()
        observe()
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.window != nil else { timer.invalidate(); return }
                self.tick()
            }
        }
        ticker = timer
        RunLoop.main.add(timer, forMode: .common)
        toggleMic()
    }

    private func updateTheme() {
        let colors = themeSource?.touchKeyboardThemeColors ?? ThemeManager.shared.currentThemeInfo?.colors
        palette = SettingsStore.shared.value(Settings.Keyboard.touchThemeAware)
            ? colors.flatMap { TerminalTouchKeyboardPalette(colors: $0) } : nil
        overrideUserInterfaceStyle = palette.map { $0.isLight ? .light : .dark } ?? .unspecified
        let base = palette?.background ?? TerminalTouchKeyboardAppearance.toolbar
        let ink = palette?.toolbarInk ?? .label
        if #available(iOS 26, *), !UIAccessibility.isReduceTransparencyEnabled {
            let glass = UIGlassEffect(style: .clear)
            glass.tintColor = base.withAlphaComponent(0.88)
            surface.effect = glass
            surface.contentView.backgroundColor = .clear
        } else {
            surface.effect = nil
            surface.contentView.backgroundColor = base
        }
        field.textColor = ink
        field.tintColor = ink
        field.keyboardAppearance = palette.map { $0.isLight ? .light : .dark } ?? .default
        placeholder.textColor = ink.withAlphaComponent(0.55)
        close.tintColor = ink.withAlphaComponent(0.75)
        insert.tintColor = ink
        elapsed.textColor = ink
        status.textColor = ink.withAlphaComponent(0.8)
        waveform.tintColor = ink
        waveform.setNeedsDisplay()
        mic.tintColor = controller.isListening ? .systemRed : ink
    }

    private func updateToolbarLimit() {
        guard let window else { return }
        let accessory = terminal?.keyboardAccessoryController
        var reserve = accessory?.reservedKeyboardToolbarHeightAtBottom ?? 0
        if let frame = accessory?.keyboardAccessoryFrameInScreen ?? accessory?.dockedTouchKeyboardFrameInScreen {
            let rect = window.convert(frame, from: window.screen.coordinateSpace)
            if rect.intersects(window.bounds) { reserve = max(reserve, window.bounds.maxY - rect.minY) }
        }
        // Use the same landscape insets and split-screen margins as the toolbar.
        if let host = superview {
            let safe = host.safeAreaLayoutGuide.layoutFrame
            let bar = activeKeyboard?.toolbarFrameInScreen.map { host.convert($0, from: window.screen.coordinateSpace) }
            let width = bar?.width ?? min(720, safe.width - 12)
            let inset = width - safe.width
            let offset = (bar?.midX ?? safe.midX) - safe.midX
            if composerWidth.constant != inset { composerWidth.constant = inset }
            if composerCenter.constant != offset { composerCenter.constant = offset }
        }
        let limit = -6 - reserve
        if toolbarLimit.constant != limit { toolbarLimit.constant = limit }
    }

    private func tick() {
        guard target != nil, terminal == nil || (terminal?.window === window && terminal?.isLogicallyFocused == true) else {
            dismiss()
            return
        }
        updateToolbarLimit()
        guard let startTime else { return }
        let seconds = Int(ProcessInfo.processInfo.systemUptime - startTime)
        elapsed.text = String(format: "%d:%02d", seconds / 60, seconds % 60)
        waveform.append(CGFloat(controller.level))
    }

    private func observe() {
        withObservationTracking {
            render()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observe() }
        }
    }

    private func render() {
        let phase = controller.phase
        let recording = phase == .listening
        if recording && startTime == nil {
            startTime = ProcessInfo.processInfo.systemUptime
            elapsed.text = "0:00"
            waveform.reset()
        }
        if !recording { startTime = nil }
        elapsed.isHidden = !recording
        waveform.isHidden = !recording
        mic.tintColor = recording ? .systemRed : (palette?.toolbarInk ?? .label)
        mic.setImage(UIImage(systemName: recording ? "stop.circle" : "mic",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: recording ? 26 : 19)), for: .normal)
        mic.isEnabled = phase != .finishing
        mic.accessibilityLabel = controller.isActive ? String(localized: "Stop Dictation") : String(localized: "Start Dictation")
        switch phase {
        case .preparing: status.text = String(localized: "Preparing Apple Speech…")
        case .finishing: status.text = String(localized: "Finishing…")
        case .failed(let message): status.text = message
        default: status.text = nil
        }
        let draft = DictationFormatter.joining(controller.previewText, controller.partial, style: controller.style)
        if field.text != draft && field.markedTextRange == nil {
            let selection = field.selectedRange
            let atEnd = NSMaxRange(selection) == field.text.utf16.count && selection.length == 0
            field.text = draft
            if field.isFirstResponder && !atEnd && NSMaxRange(selection) <= draft.utf16.count {
                field.selectedRange = selection
            } else {
                field.selectedRange = NSRange(location: draft.utf16.count, length: 0)
                field.scrollRangeToVisible(field.selectedRange)
            }
        }
        placeholder.isHidden = !field.text.isEmpty
        insert.isEnabled = !field.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        resize()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholder.frame = CGRect(x: 0, y: 6, width: field.bounds.width, height: field.font?.lineHeight ?? 22)
        resize()
    }

    private func resize() {
        guard field.bounds.width > 0, let font = field.font else { return }
        let measured = field.sizeThatFits(CGSize(width: field.bounds.width, height: .greatestFiniteMagnitude)).height
        let limit = ceil(font.lineHeight * 7 + 12)
        let height = min(limit, max(ceil(font.lineHeight + 12), ceil(measured)))
        if textHeight.constant != height { textHeight.constant = height }
        field.isScrollEnabled = measured > limit || measured > field.bounds.height + 1
    }

    func textViewShouldBeginEditing(_ textView: UITextView) -> Bool {
        guard !editing, let window else { return true }
        previousResponder = Ghostty.TerminalView.firstResponder(in: window)
        let keyboard = activeKeyboard
        let useTouch = terminal?.keyboardAccessoryController?.usesTouchKeyboard ?? (keyboard != nil)
        TextFieldTouchKeyboard.shared.prepareDraft(field, keyboard: keyboard, themeSource: themeSource,
                                                   useTouchKeyboard: useTouch)
        editing = true
        window.addGestureRecognizer(outsideTap)
        // Keep the old responder active until UIKit installs this field's input.
        terminal?.setDictationEditor(self)
        return true
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        // Place the initial caret after UIKit finishes handling the focus tap.
        // Do not defer the responder change itself.
        DispatchQueue.main.async { [weak textView] in
            guard let textView, textView.isFirstResponder else { return }
            textView.selectedRange = NSRange(location: textView.text.utf16.count, length: 0)
            textView.scrollRangeToVisible(textView.selectedRange)
        }
    }

    func textViewDidChange(_ textView: UITextView) {
        // Freeze the visible hypothesis on manual input. Late recognition
        // results must not overwrite user edits, including marked text.
        if controller.isActive { controller.cancel() }
        controller.replacePreview(with: textView.text)
        render()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = touch.view, !view.isDescendant(of: self) else { return false }
        if let keyboard = activeKeyboard, view.isDescendant(of: keyboard) { return false }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    func textViewDidEndEditing(_ textView: UITextView) {
        if editing { restoreKeyboard() }
    }

    @objc private func restoreKeyboard() {
        guard editing else { return }
        editing = false
        outsideTap.view?.removeGestureRecognizer(outsideTap)
        if let terminal {
            terminal.setDictationEditor(nil)
        } else {
            previousResponder?.becomeFirstResponder()
        }
        // No eligible destination (for example, a pane just closed).
        if field.isFirstResponder { field.resignFirstResponder() }
    }

    private func toggleMic() {
        if controller.isActive { controller.stop(); return }
        guard let target else { return }
        controller.dismissError()
        controller.start(target: target, agentHint: agentHint, owner: self, reviewBeforeSending: true)
    }

    private func send(submit: Bool) {
        guard let target, insert.isEnabled else { return }
        restoreKeyboard()
        guard target.dictationCanReceive else {
            status.text = String(localized: "Return to the original input to insert.")
            return
        }
        if controller.isActive { controller.cancel() }
        controller.replacePreview(with: field.text)
        controller.insert(submit: submit, into: target)
        dismiss()
    }

    private func dismiss() {
        ticker?.invalidate()
        controller.stop(ownedBy: self)
        restoreKeyboard()
        removeFromSuperview()
        if Self.current === self { Self.current = nil }
    }
}

private final class DictationWaveform: UIView {
    private var samples: [CGFloat] = []

    func reset() {
        samples.removeAll(keepingCapacity: true)
        setNeedsDisplay()
    }

    func append(_ level: CGFloat) {
        samples.append(level)
        if samples.count > 180 { samples.removeFirst() }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let count = Int(bounds.width / 4)
        let visible = samples.suffix(count)
        let bars = UIBezierPath()
        bars.lineWidth = 2
        bars.lineCapStyle = .round
        for index in 0..<count {
            let offset = index - (count - visible.count)
            let level = offset < 0 ? 0 : visible[visible.startIndex + offset]
            let half = 0.5 + min(1, max(0, level)) * 9
            let x = CGFloat(index) * 4 + 1
            bars.move(to: CGPoint(x: x, y: bounds.midY - half))
            bars.addLine(to: CGPoint(x: x, y: bounds.midY + half))
        }
        tintColor.setStroke()
        bars.stroke()
    }
}
#endif
