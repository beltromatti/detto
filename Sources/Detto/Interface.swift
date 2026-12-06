import AppKit
import SwiftUI

enum Route: String, CaseIterable, Identifiable {
    case dettatura = "dictation", contesto = "context", dizionario = "dictionary", cronologia = "history", impostazioni = "settings"
    var title: String { L10n.tr("nav.\(rawValue)") }
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .dettatura: "waveform"
        case .contesto: "text.bubble"
        case .dizionario: "character.book.closed"
        case .cronologia: "clock.arrow.circlepath"
        case .impostazioni: "slider.horizontal.3"
        }
    }
}

struct WorkspaceView: View {
    @ObservedObject var dictation: Dictation
    @State private var route: Route = .dettatura
    @State private var correction: Transcript?
    @State private var addingRule = false
    @State private var clearHistory = false
    @State private var appBrief: AppBrief?
    @State private var showVoiceCommands = false
    @Environment(\.colorScheme) private var colorScheme

    private var tint: Color {
        colorScheme == .dark ? Color(red: 0.46, green: 0.82, blue: 0.70) : Color(red: 0.12, green: 0.47, blue: 0.39)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .padding(.leading, 12)
                .padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch route {
                    case .dettatura: home
                    case .contesto: context
                    case .dizionario: dictionary
                    case .cronologia: history
                    case .impostazioni: settings
                    }
                    if dictation.storeError {
                        Label(L10n.tr("storage.error"), systemImage: "externaldrive.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, 34)
                .padding(.vertical, 30)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .padding(.top, 29)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(tint)
        .environment(\.locale, L10n.locale)
        .sheet(isPresented: $addingRule) { RuleSheet(dictation: dictation) }
        .sheet(item: $correction) { CorrectionSheet(dictation: dictation, item: $0) }
        .sheet(item: $appBrief) { BriefSheet(dictation: dictation, destination: $0) }
        .confirmationDialog(L10n.tr("history.deleteConfirmation"), isPresented: $clearHistory) {
            Button(L10n.tr("history.delete"), role: .destructive) { dictation.clearHistory() }
        }
        .frame(minWidth: 760, minHeight: 535)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Detto", systemImage: "waveform")
                .font(.system(size: 21, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.primary)
                .padding(.bottom, 18)
                .padding(.leading, 8)
            ForEach(Route.allCases) { item in
                Button {
                    route = item
                } label: {
                    Label(item.title, systemImage: item.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 13, weight: item == route ? .semibold : .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .foregroundStyle(item == route ? (colorScheme == .dark ? .mint : tint) : .secondary)
                        .background(.primary.opacity(item == route ? 0.08 : 0), in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == route ? .isSelected : [])
            }
            Spacer()
            HStack(spacing: 7) {
                Circle().fill(dictation.ready ? .mint : (dictation.modelError == nil ? .yellow : .orange))
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(dictation.ready ? L10n.tr("status.ready") : (dictation.modelError == nil ? L10n.tr("status.starting") : L10n.tr("status.modelError")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 18)
        .frame(width: 162)
        .modifier(WorkspaceGlass(shape: RoundedRectangle(cornerRadius: 23)))
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.tr("workspace.title"))
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.tr("workspace.shortcutHint"))
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                Text(dictation.shortcut.title)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .modifier(WorkspaceGlass(shape: RoundedRectangle(cornerRadius: 11)))
            }
            .padding(.vertical, 8)
            if let error = dictation.modelError {
                settingRow(L10n.tr("workspace.localModel"), detail: error) { Button(L10n.tr("action.retry")) { dictation.preload() } }.card()
            }
            if dictation.shortcutError {
                settingRow(L10n.tr("workspace.shortcutTaken"), detail: L10n.tr("workspace.shortcutTakenDetail")) {
                    Button(L10n.tr("nav.settings")) { route = .impostazioni }
                }.card()
            }

            if dictation.microphone != .authorized || !dictation.accessibility
                || (dictation.shortcut == .function && !dictation.functionStatus && !dictation.functionSeen) {
                VStack(alignment: .leading, spacing: 11) {
                    Text(L10n.tr("workspace.setup")).font(.headline)
                    if dictation.microphone != .authorized {
                        settingRow(L10n.tr("workspace.microphone"), detail: L10n.tr("workspace.microphoneDetail")) {
                            Button(dictation.microphone == .notDetermined ? L10n.tr("action.allow") : L10n.tr("action.openSettings")) {
                                dictation.allowMicrophone()
                            }.buttonStyle(.borderedProminent)
                        }
                    }
                    if !dictation.accessibility {
                        settingRow(L10n.tr("workspace.accessibility"), detail: L10n.tr("workspace.accessibilityDetail")) {
                            Button(L10n.tr("action.openSettings")) { TextTarget.showPermission() }
                        }
                    }
                    if dictation.shortcut == .function && !dictation.functionStatus && !dictation.functionSeen {
                        settingRow(L10n.tr("workspace.fn"), detail: L10n.tr("workspace.fnDetail")) {
                            Button(L10n.tr("workspace.enableFn")) { dictation.allowKeyboardMonitoring() }
                        }
                    }
                }
                .card()
            }

            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(L10n.tr("workspace.tryHere")).font(.headline)
                    Spacer()
                    Button(dictation.phase == .listening ? L10n.tr("action.stop") : L10n.tr("action.dictate"), systemImage: dictation.phase == .listening ? "stop.fill" : "mic") {
                        if dictation.phase != .listening { focusPractice = true }
                        dictation.togglePractice()
                    }
                    .modifier(PrimaryGlassButton())
                    .disabled(dictation.phase == .transcribing || dictation.phase == .refining)
                }
                TextEditor(text: $dictation.practiceText)
                    .focused($focusPractice)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel(L10n.tr("workspace.practiceField"))
                    .frame(minHeight: 92)
                    .overlay(alignment: .topLeading) {
                        if dictation.practiceText.isEmpty {
                            Text(L10n.tr("workspace.practicePlaceholder"))
                                .foregroundStyle(.secondary).font(.system(size: 14))
                                .padding(.leading, 5).padding(.top, 1)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
            }
            .card()

            if dictation.phase.busy { PracticePreview(live: dictation.live) }

            DisclosureGroup(L10n.tr("workspace.voiceCommands"), isExpanded: $showVoiceCommands) {
                Text(L10n.tr("workspace.voiceCommandExamples"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 4)

            if let item = dictation.last {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(L10n.tr("history.last")).font(.headline)
                        Spacer()
                        Button(L10n.tr("action.correct")) { correction = item }
                        Button(L10n.tr("action.copy"), systemImage: "doc.on.doc") { dictation.copy(item.text) }
                    }
                    Text(item.text).font(.system(size: 14)).foregroundStyle(.secondary)
                        .lineLimit(4).textSelection(.enabled)
                }
                .card()
            }
        }
    }

    @FocusState private var focusPractice: Bool

    private var context: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageTitle(L10n.tr("nav.context"), L10n.tr("context.intro")) { EmptyView() }
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("context.writing")).font(.headline)
                Text(L10n.tr("context.writingDetail")).font(.caption).foregroundStyle(.secondary)
                TextEditor(text: Binding(get: { dictation.personalBrief }, set: { dictation.personalBrief = String($0.prefix(600)) }))
                    .scrollContentBackground(.hidden).font(.system(size: 14))
                    .accessibilityLabel(L10n.tr("context.preferences"))
                    .frame(minHeight: 84)
                    .overlay(alignment: .topLeading) {
                        if dictation.personalBrief.isEmpty {
                            Text(L10n.tr("context.example"))
                                .font(.system(size: 13)).foregroundStyle(.secondary).padding(.leading, 5)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }.card()
            VStack(alignment: .leading, spacing: 11) {
                Text(L10n.tr("context.perApp")).font(.headline)
                let apps = observedApplications
                if apps.isEmpty {
                    Text(L10n.tr("context.appsEmpty"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(apps, id: \.bundle) { item in
                    settingRow(item.name, detail: dictation.library.briefs?[item.bundle]) {
                        Button(dictation.library.briefs?[item.bundle] == nil ? L10n.tr("action.add") : L10n.tr("action.edit")) {
                            appBrief = AppBrief(id: item.bundle, name: item.name, text: dictation.library.briefs?[item.bundle] ?? "")
                        }
                    }
                }
            }.card()
        }
    }

    private var dictionary: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageTitle(L10n.tr("nav.dictionary"), L10n.tr("dictionary.intro")) {
                Button(L10n.tr("action.add"), systemImage: "plus") { addingRule = true }.buttonStyle(.borderedProminent)
            }
            if dictation.library.rules.isEmpty {
                empty(L10n.tr("dictionary.empty"), icon: "character.book.closed",
                      detail: L10n.tr("dictionary.emptyDetail"))
            }
            ForEach(dictation.library.rules) { rule in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rule.written).font(.headline).textSelection(.enabled)
                        Text(rule.app.map { "\(rule.heard) · \($0)" } ?? rule.heard)
                            .foregroundStyle(.secondary).font(.caption)
                    }
                    Spacer()
                    Button(L10n.tr("action.remove"), systemImage: "trash", role: .destructive) { dictation.removeRule(rule.id) }
                        .labelStyle(.iconOnly)
                        .help(L10n.tr("dictionary.removeRule"))
                }
                .card()
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageTitle(L10n.tr("nav.history"), dictation.keepHistory ? L10n.tr("history.retention") : L10n.tr("history.disabled")) {
                if !dictation.library.history.isEmpty { Button(L10n.tr("history.clear")) { clearHistory = true } }
            }
            if dictation.library.history.isEmpty {
                empty(L10n.tr("history.empty"), icon: "clock.arrow.circlepath",
                      detail: L10n.tr("history.emptyDetail"))
            }
            ForEach(dictation.library.history) { item in
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(item.app).font(.caption.weight(.semibold))
                        Text(item.created, format: .dateTime.day().month().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.tr("action.correct")) { correction = item }
                        Button(L10n.tr("action.copy"), systemImage: "doc.on.doc") { dictation.copy(item.text) }
                            .labelStyle(.iconOnly).help(L10n.tr("history.copy"))
                    }
                    Text(item.text).lineLimit(5).textSelection(.enabled)
                }
                .card()
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 17) {
            pageTitle(L10n.tr("nav.settings"), "") { EmptyView() }
            VStack(alignment: .leading, spacing: 13) {
                settingRow(L10n.tr("settings.globalShortcut"), detail: L10n.tr("settings.shortcutDetail")) {
                    Picker(L10n.tr("settings.shortcut"), selection: Binding(get: { dictation.shortcut }, set: { value, _ in dictation.makeShortcut(value) })) {
                        ForEach(Shortcut.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 145)
                }
                if dictation.shortcutError {
                    Text(L10n.tr("settings.shortcutError")).font(.caption).foregroundStyle(.orange)
                }
                if dictation.shortcut == .function {
                    Text(L10n.tr("settings.globeHint"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                settingRow(L10n.tr("settings.nearCaret"), detail: L10n.tr("settings.nearCaretDetail")) {
                    Toggle(L10n.tr("settings.nearCaret"), isOn: $dictation.nearCaret).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                settingRow(L10n.tr("settings.autoPaste"), detail: L10n.tr("settings.autoPasteDetail")) {
                    Toggle(L10n.tr("settings.autoPaste"), isOn: $dictation.automaticPaste).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                settingRow(L10n.tr("settings.login")) {
                    Toggle(L10n.tr("settings.login"), isOn: Binding(get: { dictation.loginEnabled }, set: { value, _ in dictation.setLogin(value) }))
                        .labelsHidden().toggleStyle(.switch)
                }
                if let error = dictation.loginError { Text(error).font(.caption).foregroundStyle(.secondary) }
            }
            .card()
            VStack(alignment: .leading, spacing: 13) {
                settingRow(L10n.tr("settings.defaultStyle"), detail: L10n.tr("settings.defaultStyleDetail")) {
                    Picker(L10n.tr("settings.style"), selection: $dictation.defaultStyle) {
                        ForEach(WritingStyle.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 145)
                }
                let applications = observedApplications
                if !applications.isEmpty {
                    Divider()
                    Text(L10n.tr("context.perApp")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(applications, id: \.bundle) { item in
                        settingRow(item.name) {
                            Picker(L10n.tr("settings.styleForApp", item.name), selection: Binding(
                                get: { dictation.library.styles[item.bundle] ?? .automatico },
                                set: { dictation.setStyle($0, for: item.bundle) }
                            )) {
                                Text(L10n.tr("settings.inheritedStyle")).tag(WritingStyle.automatico)
                                ForEach(WritingStyle.allCases.filter { $0 != .automatico }) { Text($0.title).tag($0) }
                            }.labelsHidden().frame(width: 145)
                        }
                    }
                }
                Divider()
                settingRow(L10n.tr("settings.refinement"), detail: dictation.editor.available
                           ? L10n.tr("settings.refinementDetail")
                           : L10n.tr("settings.refinementUnavailable")) {
                    Toggle(L10n.tr("settings.refinement"), isOn: $dictation.useLocalEditor).labelsHidden().toggleStyle(.switch)
                        .disabled(!dictation.editor.available)
                }
                Divider()
                settingRow(L10n.tr("settings.keepHistory"), detail: L10n.tr("settings.keepHistoryDetail")) {
                    Toggle(L10n.tr("settings.keepHistory"), isOn: $dictation.keepHistory).labelsHidden().toggleStyle(.switch)
                }
            }
            .card()
            VStack(alignment: .leading, spacing: 10) {
                settingRow(L10n.tr("settings.voiceFormatting"), detail: L10n.tr("settings.voiceFormattingDetail")) { EmptyView() }
                Divider()
                settingRow(L10n.tr("settings.engine"), detail: L10n.tr("settings.engineDetail")) { EmptyView() }
                Divider()
                settingRow(L10n.tr("settings.permissions"), detail: dictation.accessibility ? L10n.tr("settings.accessibilityOn") : L10n.tr("settings.accessibilityOff")) {
                    Button(L10n.tr("workspace.accessibility")) { TextTarget.showPermission() }
                }
            }
            .card()
        }
    }

    private var observedApplications: [(bundle: String, name: String)] {
        let keys = Set(dictation.library.styles.keys).union(dictation.library.briefs?.keys.map { $0 } ?? [])
        var names = Dictionary(uniqueKeysWithValues: keys.map { ($0, $0) })
        for item in dictation.library.history where !item.bundle.isEmpty { names[item.bundle] = item.app }
        if let item = dictation.last, !item.bundle.isEmpty { names[item.bundle] = item.app }
        return names.map { (bundle: $0.key, name: $0.value) }.sorted { $0.name < $1.name }.prefix(8).map { $0 }
    }

    private func pageTitle<Control: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.system(size: 34, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                if !detail.isEmpty { Text(detail).foregroundStyle(.secondary).font(.system(size: 14)) }
            }
            Spacer()
            control()
        }
    }

    private func empty(_ title: String, icon: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.title2).foregroundStyle(tint).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

private struct WorkspaceGlass<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(.background, in: shape)
                .overlay(shape.stroke(.primary.opacity(0.12)))
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

private struct PrimaryGlassButton: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(macOS 26, *), !reduceTransparency {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

private struct PracticePreview: View {
    @ObservedObject var live: LiveReadout

    var body: some View {
        if !live.text.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.tr("live.draft")).font(.caption.weight(.semibold)).foregroundStyle(.teal)
                Text(live.text).font(.system(size: 14))
                    .accessibilityLabel(L10n.tr("live.preview")).accessibilityValue(live.text)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }
}

private struct AppBrief: Identifiable {
    let id: String
    let name: String
    let text: String
}

private struct BriefSheet: View {
    @ObservedObject var dictation: Dictation
    let destination: AppBrief
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(dictation: Dictation, destination: AppBrief) {
        self.dictation = dictation
        self.destination = destination
        _text = State(initialValue: destination.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L10n.tr("context.appTitle", destination.name)).font(.title2.weight(.semibold))
            TextEditor(text: $text).font(.body).accessibilityLabel(L10n.tr("context.appInstructions")).frame(height: 110).card()
            HStack {
                Spacer()
                Button(L10n.tr("action.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.tr("action.save")) {
                    dictation.setBrief(text, for: destination.id)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(23)
        .frame(width: 455)
    }
}

private func settingRow<Control: View>(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) -> some View {
    HStack(spacing: 15) {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold))
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        Spacer()
        control()
    }
}

private extension View {
    func card() -> some View {
        padding(15)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)))
    }
}

private struct RuleSheet: View {
    @ObservedObject var dictation: Dictation
    @State private var heard = ""
    @State private var written = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(L10n.tr("dictionary.add")).font(.title2.weight(.semibold))
            TextField(L10n.tr("dictionary.written"), text: $written)
            TextField(L10n.tr("dictionary.heard"), text: $heard)
            Text(L10n.tr("dictionary.example")).font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.tr("action.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.tr("action.save")) {
                    dictation.addRule(DictionaryRule(heard: TextEditing.trim(heard).isEmpty ? written : heard, written: written))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(TextEditing.trim(written).isEmpty || written.count > 180 || heard.count > 90 || (TextEditing.trim(heard).isEmpty && written.count > 90))
            }
        }
        .padding(23)
        .frame(width: 420)
    }
}

private struct CorrectionSheet: View {
    @ObservedObject var dictation: Dictation
    let item: Transcript
    @State private var text: String
    @State private var learn = true
    @State private var global = false
    @State private var original = false
    @Environment(\.dismiss) private var dismiss

    init(dictation: Dictation, item: Transcript) {
        self.dictation = dictation
        self.item = item
        _text = State(initialValue: item.text)
    }

    private var candidates: [DictionaryRule] {
        TextEditing.learnedRules(before: item.text, after: text, scope: global || item.bundle.isEmpty ? nil : item.bundle,
                                 app: global || item.bundle.isEmpty ? nil : item.app)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L10n.tr("correction.title")).font(.title2.weight(.semibold))
            TextEditor(text: $text).font(.body).accessibilityLabel(L10n.tr("correction.text")).frame(height: 110).card()
            DisclosureGroup(L10n.tr("correction.original"), isExpanded: $original) {
                ScrollView { Text(item.original).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }.frame(maxHeight: 110)
            }
            if !candidates.isEmpty {
                Toggle(L10n.tr("correction.learn"), isOn: $learn).disabled(dictation.storeError)
                if learn && !dictation.storeError {
                    if !item.bundle.isEmpty { Toggle(L10n.tr("correction.global"), isOn: $global) }
                    Text(candidates.map { "\($0.heard) → \($0.written)" }.joined(separator: "  ·  "))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(4)
                }
            }
            HStack {
                Spacer()
                Button(L10n.tr("action.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.tr("correction.saveCopy")) {
                    let result = TextEditing.trim(text)
                    dictation.revise(item, as: result, rules: learn ? candidates : [])
                    dictation.copy(result)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(TextEditing.trim(text).isEmpty)
            }
        }
        .padding(23)
        .frame(width: 515)
    }
}
