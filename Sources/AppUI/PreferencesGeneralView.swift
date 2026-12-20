import AppKit
import Permissions
import SettingsStore
import WritingStyle

final class PreferencesGeneralView: NSView {
    private static let hotkeyHelpLines = [
        "Press and hold: Record until release.",
        "Double-tap: Record until you tap again.",
    ]

    private static let styleHelpLines = [
        "Formal leaves text as spoken.",
        "Casual drops the final period.",
        "Very Casual also lowercases everything.",
    ]

    private let hotkeyLabel = NSTextField(labelWithString: "")
    private let microphoneLabel = NSTextField(labelWithString: "")
    private let accessibilityLabel = NSTextField(labelWithString: "")
    private let microphoneButton = NSButton(title: "Grant Access…", target: nil, action: nil)
    private let accessibilityButton = NSButton(title: "Grant Access…", target: nil, action: nil)
    private let hotkeyButton = NSButton(title: "Set Hotkey…", target: nil, action: nil)
    private let offloadPopup = NSPopUpButton()
    private let maxRecordingPopup = NSPopUpButton()
    private let stylePopup = NSPopUpButton()
    private let stylePreviewLabel = NSTextField(labelWithString: "")
    private let appStylesLabel = NSTextField(labelWithString: "")
    private let appStylesButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private var appStyles: [String: WritingStyle] = [:]
    private var defaultStyle: WritingStyle = .formal
    private let clipboardHistoryCheckbox = NSButton(checkboxWithTitle: "Keep transcripts in clipboard history", target: nil, action: nil)
    private let launchAtLoginCheckbox = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
    private let setHotkey: () -> Void
    private let requestMicrophone: () -> Void
    private let requestAccessibility: () -> Void
    private let setModelOffloadPolicy: (ModelOffloadPolicy) -> Void
    private let setWritingStyle: (WritingStyle) -> Void
    private let setAppWritingStyle: (String, WritingStyle?) -> Void
    private let setMaxRecordingDuration: (MaxRecordingDuration) -> Void
    private let setKeepTranscriptsInClipboardHistory: (Bool) -> Void
    private let setLaunchAtLogin: (Bool) -> Void

    var modelOffloadChoices: [String] {
        offloadPopup.itemTitles
    }

    var selectedModelOffloadPolicy: ModelOffloadPolicy? {
        guard offloadPopup.indexOfSelectedItem >= 0 else { return nil }
        return ModelOffloadPolicy.allCases[offloadPopup.indexOfSelectedItem]
    }

    init(
        setHotkey: @escaping () -> Void,
        requestMicrophone: @escaping () -> Void,
        requestAccessibility: @escaping () -> Void,
        setModelOffloadPolicy: @escaping (ModelOffloadPolicy) -> Void,
        setWritingStyle: @escaping (WritingStyle) -> Void = { _ in },
        setAppWritingStyle: @escaping (String, WritingStyle?) -> Void = { _, _ in },
        setMaxRecordingDuration: @escaping (MaxRecordingDuration) -> Void = { _ in },
        setKeepTranscriptsInClipboardHistory: @escaping (Bool) -> Void = { _ in },
        setLaunchAtLogin: @escaping (Bool) -> Void = { _ in }
    ) {
        self.setHotkey = setHotkey
        self.requestMicrophone = requestMicrophone
        self.requestAccessibility = requestAccessibility
        self.setModelOffloadPolicy = setModelOffloadPolicy
        self.setWritingStyle = setWritingStyle
        self.setAppWritingStyle = setAppWritingStyle
        self.setMaxRecordingDuration = setMaxRecordingDuration
        self.setKeepTranscriptsInClipboardHistory = setKeepTranscriptsInClipboardHistory
        self.setLaunchAtLogin = setLaunchAtLogin
        super.init(frame: .zero)

        PreferencesPageSupport.configureSecondaryButton(microphoneButton)
        PreferencesPageSupport.configureSecondaryButton(accessibilityButton)
        PreferencesPageSupport.configureSecondaryButton(hotkeyButton)

        microphoneButton.target = self
        microphoneButton.action = #selector(requestMicrophoneAccess(_:))
        // The two grant buttons share a title, so tests address them by identifier.
        microphoneButton.identifier = NSUserInterfaceItemIdentifier("grant-microphone-access")
        accessibilityButton.target = self
        accessibilityButton.action = #selector(requestAccessibilityAccess(_:))
        accessibilityButton.identifier = NSUserInterfaceItemIdentifier("grant-accessibility-access")
        hotkeyButton.target = self
        hotkeyButton.action = #selector(setHotkeyAction(_:))
        let hotkeyUsageHint = "Hold to dictate. Double-tap to lock recording."
        hotkeyButton.toolTip = hotkeyUsageHint
        hotkeyLabel.toolTip = hotkeyUsageHint
        stylePopup.addItems(withTitles: WritingStyle.allCases.map(\.displayName))
        stylePopup.controlSize = .small
        stylePopup.target = self
        stylePopup.action = #selector(writingStyleChanged(_:))
        stylePopup.toolTip = "Casual styles tidy punctuation after transcription."
        appStylesButton.controlSize = .small
        appStylesButton.bezelStyle = .push
        appStylesButton.toolTip = "Give an app its own style. Other apps use the writing style above."
        appStylesLabel.lineBreakMode = .byTruncatingTail
        appStylesLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        offloadPopup.addItems(withTitles: ModelOffloadPolicy.allCases.map(\.displayName))
        offloadPopup.controlSize = .small
        offloadPopup.target = self
        offloadPopup.action = #selector(modelOffloadChanged(_:))
        offloadPopup.toolTip = "Frees memory by unloading the idle model after this long. The next dictation loads it again."

        maxRecordingPopup.addItems(withTitles: MaxRecordingDuration.allCases.map(\.displayName))
        maxRecordingPopup.controlSize = .small
        maxRecordingPopup.target = self
        maxRecordingPopup.action = #selector(maxRecordingChanged(_:))
        maxRecordingPopup.toolTip = "Recordings stop automatically after this long, so a missed release can't record forever."

        // Each popup sizes to its own widest menu item ("10 minutes" vs "15 minutes"),
        // which leaves the stacked pair at visibly different widths; pin both to the wider.
        let popupWidth = ceil(max(offloadPopup.intrinsicContentSize.width, maxRecordingPopup.intrinsicContentSize.width))
        for popup in [offloadPopup, maxRecordingPopup, stylePopup] {
            popup.translatesAutoresizingMaskIntoConstraints = false
            popup.widthAnchor.constraint(equalToConstant: popupWidth).isActive = true
        }

        clipboardHistoryCheckbox.target = self
        clipboardHistoryCheckbox.action = #selector(clipboardHistoryChanged(_:))
        clipboardHistoryCheckbox.font = .systemFont(ofSize: 13)
        clipboardHistoryCheckbox.toolTip = "Allows clipboard managers to save your dictations."
        let clipboardRow = Self.makeCompactCheckboxRow(clipboardHistoryCheckbox)

        launchAtLoginCheckbox.target = self
        launchAtLoginCheckbox.action = #selector(launchAtLoginChanged(_:))
        launchAtLoginCheckbox.font = .systemFont(ofSize: 13)
        launchAtLoginCheckbox.toolTip = "Start Scrawl automatically when you sign in."
        let launchAtLoginRow = Self.makeCompactCheckboxRow(launchAtLoginCheckbox)

        let page = PreferencesPageSupport.makePage(
            content: [
                PreferencesPageSupport.makeGroup(header: "Transcription", rows: [
                    PreferencesPageSupport.makeSettingRow(
                        title: "Hotkey",
                        detail: hotkeyLabel,
                        action: hotkeyButton,
                        helpLines: Self.hotkeyHelpLines
                    ),
                    PreferencesPageSupport.makeSettingControlRow(title: "Max recording length", control: maxRecordingPopup),
                    PreferencesPageSupport.makeSettingControlRow(title: "Offload model after", control: offloadPopup),
                    PreferencesPageSupport.makeSettingControlRow(title: "Writing style", control: stylePopup),
                    PreferencesPageSupport.makeSettingRow(
                        title: "Preview",
                        detail: stylePreviewLabel,
                        helpLines: Self.styleHelpLines
                    ),
                    PreferencesPageSupport.makeSettingRow(
                        title: "Per-app styles",
                        detail: appStylesLabel,
                        action: appStylesButton
                    ),
                ]),
                PreferencesPageSupport.makeGroup(header: "Permissions", rows: [
                    PreferencesPageSupport.makeSettingRow(title: "Microphone", detail: microphoneLabel, action: microphoneButton),
                    PreferencesPageSupport.makeSettingRow(title: "Accessibility", detail: accessibilityLabel, action: accessibilityButton),
                ]),
                PreferencesPageSupport.makeGroup(header: "Options", rows: [
                    clipboardRow,
                    launchAtLoginRow,
                ]),
            ]
        )
        PreferencesPageSupport.fill(self, with: page)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        settings: AppSettings,
        microphoneStatus: PermissionStatus,
        accessibilityStatus: PermissionStatus,
        isCapturingHotkey: Bool,
        launchAtLoginEnabled: Bool
    ) {
        hotkeyLabel.stringValue = isCapturingHotkey ? "Waiting for input…" : settings.hotkey.displayName
        hotkeyButton.title = isCapturingHotkey ? "Cancel Capture" : "Set Hotkey…"
        updatePermissionLabel(microphoneLabel, status: microphoneStatus)
        updatePermissionLabel(accessibilityLabel, status: accessibilityStatus)

        microphoneButton.isHidden = microphoneStatus == .authorized
        accessibilityButton.isHidden = accessibilityStatus == .authorized
        offloadPopup.selectItem(at: ModelOffloadPolicy.allCases.firstIndex(of: settings.modelOffloadPolicy) ?? 0)
        stylePopup.selectItem(at: WritingStyle.allCases.firstIndex(of: settings.writingStyle) ?? 0)
        refreshStylePreview(settings.writingStyle)
        defaultStyle = settings.writingStyle
        appStyles = settings.appWritingStyles
        rebuildAppStylesMenu()
        maxRecordingPopup.selectItem(at: MaxRecordingDuration.allCases.firstIndex(of: settings.maxRecordingDuration) ?? 0)
        clipboardHistoryCheckbox.state = settings.keepTranscriptsInClipboardHistory ? .on : .off
        launchAtLoginCheckbox.state = launchAtLoginEnabled ? .on : .off
    }

    func selectModelOffloadPolicy(_ policy: ModelOffloadPolicy) {
        offloadPopup.selectItem(at: ModelOffloadPolicy.allCases.firstIndex(of: policy) ?? 0)
        setModelOffloadPolicy(policy)
    }

    var writingStyleChoices: [String] {
        stylePopup.itemTitles
    }

    var stylePreviewText: String {
        stylePreviewLabel.stringValue
    }

    func selectWritingStyle(_ style: WritingStyle) {
        stylePopup.selectItem(at: WritingStyle.allCases.firstIndex(of: style) ?? 0)
        refreshStylePreview(style)
        setWritingStyle(style)
    }

    var appStylesSummary: String {
        appStylesLabel.stringValue
    }

    /// Pull-down menu: one submenu per app with an override, then "Add App…".
    private func rebuildAppStylesMenu() {
        // Overrides for apps that aren't installed (like an unused seed) stay stored but hidden.
        let entries = appStyles
            .compactMap { bundleID, style in Self.appName(for: bundleID).map { (bundleID: bundleID, name: $0, style: style) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        appStylesLabel.stringValue = entries.isEmpty
            ? "Every app uses \(defaultStyle.displayName)"
            : entries.map { "\($0.name): \($0.style.displayName)" }.joined(separator: ", ")
        appStylesLabel.toolTip = appStylesLabel.stringValue

        let menu = NSMenu()
        menu.addItem(withTitle: "Edit…", action: nil, keyEquivalent: "")
        for entry in entries {
            let item = NSMenuItem(title: entry.name, action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for style in WritingStyle.allCases {
                let choice = NSMenuItem(title: style.displayName, action: #selector(appStyleChosen(_:)), keyEquivalent: "")
                choice.target = self
                choice.representedObject = [entry.bundleID, style.rawValue]
                choice.state = style == entry.style ? .on : .off
                submenu.addItem(choice)
            }
            submenu.addItem(.separator())
            let remove = NSMenuItem(title: "Use Default", action: #selector(appStyleChosen(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = [entry.bundleID]
            submenu.addItem(remove)
            item.submenu = submenu
            menu.addItem(item)
        }
        if !entries.isEmpty {
            menu.addItem(.separator())
        }
        let add = NSMenuItem(title: "Add App…", action: #selector(addAppStyle(_:)), keyEquivalent: "")
        add.target = self
        menu.addItem(add)
        appStylesButton.menu = menu
    }

    private static func appName(for bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    func setAppStyle(_ style: WritingStyle?, for bundleID: String) {
        appStyles[bundleID] = style
        rebuildAppStylesMenu()
        setAppWritingStyle(bundleID, style)
    }

    @objc private func appStyleChosen(_ sender: NSMenuItem) {
        guard let values = sender.representedObject as? [String], let bundleID = values.first else { return }
        setAppStyle(values.count > 1 ? WritingStyle(rawValue: values[1]) : nil, for: bundleID)
    }

    @objc private func addAppStyle(_: NSMenuItem) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choose"
        panel.message = "Choose an app to give its own writing style."
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier
        else { return }
        // A new override starts on the style that differs from the default, so adding one does something.
        setAppStyle(appStyles[bundleID] ?? (defaultStyle == .formal ? .casual : .formal), for: bundleID)
    }

    private func refreshStylePreview(_ style: WritingStyle) {
        stylePreviewLabel.stringValue = WritingStyleFormatter.apply(style: style, to: WritingStyle.previewSource)
    }

    private func updatePermissionLabel(_ label: NSTextField, status: PermissionStatus) {
        switch status {
        case .authorized:
            label.stringValue = "Authorized"
            label.textColor = Self.authorizedStatusColor
        case .denied:
            label.stringValue = "Denied"
            label.textColor = PreferencesPageSupport.accentColor
        case .notDetermined:
            label.stringValue = "Not Requested"
            label.textColor = .secondaryLabelColor
        }
    }

    private static var authorizedStatusColor: NSColor {
        NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(srgbRed: 0.42, green: 0.78, blue: 0.48, alpha: 1)
            }
            return NSColor(srgbRed: 0.14, green: 0.48, blue: 0.24, alpha: 1)
        }
    }

    private static func makeCompactCheckboxRow(_ checkbox: NSButton) -> NSView {
        checkbox.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView(views: [checkbox, NSView()])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 0
        row.edgeInsets = NSEdgeInsets(
            top: 8,
            left: PreferencesPageSupport.rowInset,
            bottom: 8,
            right: PreferencesPageSupport.rowInset
        )
        return row
    }

    var isClipboardHistoryEnabled: Bool {
        clipboardHistoryCheckbox.state == .on
    }

    var isLaunchAtLoginEnabled: Bool {
        launchAtLoginCheckbox.state == .on
    }

    @objc private func setHotkeyAction(_: NSButton) {
        setHotkey()
    }

    @objc private func requestMicrophoneAccess(_: NSButton) {
        requestMicrophone()
    }

    @objc private func requestAccessibilityAccess(_: NSButton) {
        requestAccessibility()
    }

    @objc private func writingStyleChanged(_ sender: NSPopUpButton) {
        guard sender.indexOfSelectedItem >= 0 else { return }
        selectWritingStyle(WritingStyle.allCases[sender.indexOfSelectedItem])
    }

    @objc private func modelOffloadChanged(_ sender: NSPopUpButton) {
        guard sender.indexOfSelectedItem >= 0 else { return }
        setModelOffloadPolicy(ModelOffloadPolicy.allCases[sender.indexOfSelectedItem])
    }

    @objc private func maxRecordingChanged(_ sender: NSPopUpButton) {
        guard sender.indexOfSelectedItem >= 0 else { return }
        setMaxRecordingDuration(MaxRecordingDuration.allCases[sender.indexOfSelectedItem])
    }

    @objc private func clipboardHistoryChanged(_ sender: NSButton) {
        setKeepTranscriptsInClipboardHistory(sender.state == .on)
    }

    @objc private func launchAtLoginChanged(_ sender: NSButton) {
        setLaunchAtLogin(sender.state == .on)
    }
}
