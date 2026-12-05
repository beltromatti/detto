import AppKit
import SwiftUI

enum Route: String, CaseIterable, Identifiable {
    case dettatura = "Dettatura", contesto = "Contesto", dizionario = "Dizionario", cronologia = "Cronologia", impostazioni = "Impostazioni"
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
                        Label("Problema con l’archivio locale. Le modifiche potrebbero non essere salvate.", systemImage: "externaldrive.badge.exclamationmark")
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
        .sheet(isPresented: $addingRule) { RuleSheet(dictation: dictation) }
        .sheet(item: $correction) { CorrectionSheet(dictation: dictation, item: $0) }
        .sheet(item: $appBrief) { BriefSheet(dictation: dictation, destination: $0) }
        .confirmationDialog("Eliminare tutte le dettature salvate?", isPresented: $clearHistory) {
            Button("Elimina cronologia", role: .destructive) { dictation.clearHistory() }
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
                    Label(item.rawValue, systemImage: item.symbol)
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
                Text(dictation.ready ? "Offline · Pronto" : (dictation.modelError == nil ? "Avvio in corso" : "Modello da verificare"))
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
                    Text("Scrivi a voce")
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    Text("Tieni premuto per dettare. Tocca una volta per iniziare a mani libere e ancora per terminare.")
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
                settingRow("Modello locale", detail: error) { Button("Riprova") { dictation.preload() } }.card()
            }
            if dictation.shortcutError {
                settingRow("Scorciatoia occupata", detail: "Scegli una combinazione disponibile.") {
                    Button("Impostazioni") { route = .impostazioni }
                }.card()
            }

            if dictation.microphone != .authorized || !dictation.accessibility
                || (dictation.shortcut == .function && !dictation.functionStatus && !dictation.functionSeen) {
                VStack(alignment: .leading, spacing: 11) {
                    Text("Configurazione").font(.headline)
                    if dictation.microphone != .authorized {
                        settingRow("Microfono", detail: "Per registrare quando avvii la dettatura.") {
                            Button(dictation.microphone == .notDetermined ? "Consenti" : "Apri impostazioni") {
                                dictation.allowMicrophone()
                            }.buttonStyle(.borderedProminent)
                        }
                    }
                    if !dictation.accessibility {
                        settingRow("Accessibilità", detail: "Per inserire il testo nell’app che stai usando.") {
                            Button("Apri impostazioni") { TextTarget.showPermission() }
                        }
                    }
                    if dictation.shortcut == .function && !dictation.functionStatus && !dictation.functionSeen {
                        settingRow("Tasto Fn", detail: "Se Fn non risponde, abilita Monitoraggio input. ⌃⌥ Spazio è disponibile come alternativa.") {
                            Button("Abilita Fn") { dictation.allowKeyboardMonitoring() }
                        }
                    }
                }
                .card()
            }

            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Prova qui").font(.headline)
                    Spacer()
                    Button(dictation.phase == .listening ? "Termina" : "Detta", systemImage: dictation.phase == .listening ? "stop.fill" : "mic") {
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
                    .accessibilityLabel("Campo di prova")
                    .frame(minHeight: 92)
                    .overlay(alignment: .topLeading) {
                        if dictation.practiceText.isEmpty {
                            Text("Metti il cursore qui e parla. La bozza compare mentre detti.")
                                .foregroundStyle(.secondary).font(.system(size: 14))
                                .padding(.leading, 5).padding(.top, 1)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
            }
            .card()

            if dictation.phase.busy { PracticePreview(live: dictation.live) }

            DisclosureGroup("Comandi vocali", isExpanded: $showVoiceCommands) {
                Text("«Detto, appunti…» raccoglie i punti. «Scrivi un’email…» prepara una bozza. Per modificare un testo, selezionalo e di’ «Detto, riscrivi…».")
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
                        Text("Ultima dettatura").font(.headline)
                        Spacer()
                        Button("Correggi") { correction = item }
                        Button("Copia", systemImage: "doc.on.doc") { dictation.copy(item.text) }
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
            pageTitle("Contesto", "Scegli cosa Detto deve ricordare quando organizza una bozza.") { EmptyView() }
            VStack(alignment: .leading, spacing: 8) {
                Text("Come scrivi").font(.headline)
                Text("Tono, progetti e convenzioni da usare in tutte le app.").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: Binding(get: { dictation.personalBrief }, set: { dictation.personalBrief = String($0.prefix(600)) }))
                    .scrollContentBackground(.hidden).font(.system(size: 14))
                    .accessibilityLabel("Preferenze personali")
                    .frame(minHeight: 84)
                    .overlay(alignment: .topLeading) {
                        if dictation.personalBrief.isEmpty {
                            Text("Per esempio, «Uso il tu. Preferisco frasi brevi. Il progetto si chiama Aurora.»")
                                .font(.system(size: 13)).foregroundStyle(.secondary).padding(.leading, 5)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }.card()
            VStack(alignment: .leading, spacing: 11) {
                Text("Per app").font(.headline)
                let apps = observedApplications
                if apps.isEmpty {
                    Text("Le app compaiono qui dopo la prima dettatura.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(apps, id: \.bundle) { item in
                    settingRow(item.name, detail: dictation.library.briefs?[item.bundle]) {
                        Button(dictation.library.briefs?[item.bundle] == nil ? "Aggiungi" : "Modifica") {
                            appBrief = AppBrief(id: item.bundle, name: item.name, text: dictation.library.briefs?[item.bundle] ?? "")
                        }
                    }
                }
            }.card()
        }
    }

    private var dictionary: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageTitle("Dizionario", "Insegna a Detto come scrivere i tuoi nomi, progetti e termini tecnici.") {
                Button("Aggiungi", systemImage: "plus") { addingRule = true }.buttonStyle(.borderedProminent)
            }
            if dictation.library.rules.isEmpty {
                empty("Il dizionario è vuoto", icon: "character.book.closed",
                      detail: "Aggiungi una parola o correggi una dettatura per imparare la grafia.")
            }
            ForEach(dictation.library.rules) { rule in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rule.written).font(.headline).textSelection(.enabled)
                        Text(rule.app.map { "\(rule.heard) · \($0)" } ?? rule.heard)
                            .foregroundStyle(.secondary).font(.caption)
                    }
                    Spacer()
                    Button("Rimuovi", systemImage: "trash", role: .destructive) { dictation.removeRule(rule.id) }
                        .labelStyle(.iconOnly)
                        .help("Rimuovi la regola")
                }
                .card()
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageTitle("Cronologia", dictation.keepHistory ? "Le ultime 60 dettature restano su questo Mac." : "Il salvataggio delle nuove dettature è disattivato.") {
                if !dictation.library.history.isEmpty { Button("Svuota") { clearHistory = true } }
            }
            if dictation.library.history.isEmpty {
                empty("Nessuna dettatura salvata", icon: "clock.arrow.circlepath",
                      detail: "Le dettature salvate possono essere copiate e corrette da qui.")
            }
            ForEach(dictation.library.history) { item in
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(item.app).font(.caption.weight(.semibold))
                        Text(item.created, format: .dateTime.day().month().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Correggi") { correction = item }
                        Button("Copia", systemImage: "doc.on.doc") { dictation.copy(item.text) }
                            .labelStyle(.iconOnly).help("Copia dettatura")
                    }
                    Text(item.text).lineLimit(5).textSelection(.enabled)
                }
                .card()
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 17) {
            pageTitle("Impostazioni", "") { EmptyView() }
            VStack(alignment: .leading, spacing: 13) {
                settingRow("Scorciatoia globale", detail: "Tieni premuto o tocca per avviare e fermare. Esc annulla.") {
                    Picker("Scorciatoia", selection: Binding(get: { dictation.shortcut }, set: { value, _ in dictation.makeShortcut(value) })) {
                        ForEach(Shortcut.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 145)
                }
                if dictation.shortcutError {
                    Text("Scorciatoia già in uso o riservata da macOS.").font(.caption).foregroundStyle(.orange)
                }
                if dictation.shortcut == .function {
                    Text("Se macOS apre Emoji o cambia tastiera, imposta il tasto Globo su «Nessuna azione» in Tastiera.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                settingRow("Bozza vicino al cursore", detail: "Usa il bordo inferiore se l’app non indica la posizione.") {
                    Toggle("Bozza vicino al cursore", isOn: $dictation.nearCaret).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                settingRow("Inserimento automatico", detail: "Se cambi campo, il testo resta pronto da copiare.") {
                    Toggle("Inserimento automatico", isOn: $dictation.automaticPaste).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                settingRow("Apri al login") {
                    Toggle("Apri al login", isOn: Binding(get: { dictation.loginEnabled }, set: { value, _ in dictation.setLogin(value) }))
                        .labelsHidden().toggleStyle(.switch)
                }
                if let error = dictation.loginError { Text(error).font(.caption).foregroundStyle(.secondary) }
            }
            .card()
            VStack(alignment: .leading, spacing: 13) {
                settingRow("Stile predefinito", detail: "Automatico sceglie lo stile in base all’app.") {
                    Picker("Stile", selection: $dictation.defaultStyle) {
                        ForEach(WritingStyle.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 145)
                }
                let applications = observedApplications
                if !applications.isEmpty {
                    Divider()
                    Text("Per app").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(applications, id: \.bundle) { item in
                        settingRow(item.name) {
                            Picker("Stile per \(item.name)", selection: Binding(
                                get: { dictation.library.styles[item.bundle] ?? .automatico },
                                set: { dictation.setStyle($0, for: item.bundle) }
                            )) {
                                Text("Predefinito").tag(WritingStyle.automatico)
                                ForEach(WritingStyle.allCases.filter { $0 != .automatico }) { Text($0.title).tag($0) }
                            }.labelsHidden().frame(width: 145)
                        }
                    }
                }
                Divider()
                settingRow("Rifinitura intelligente", detail: dictation.editor.available
                           ? "Apple Intelligence rivede le esitazioni, in locale."
                           : "Richiede Apple Intelligence attivo. La pulizia di base è disponibile.") {
                    Toggle("Rifinitura intelligente", isOn: $dictation.useLocalEditor).labelsHidden().toggleStyle(.switch)
                        .disabled(!dictation.editor.available)
                }
                Divider()
                settingRow("Conserva cronologia", detail: "Mantiene le ultime 60 dettature su questo Mac.") {
                    Toggle("Conserva cronologia", isOn: $dictation.keepHistory).labelsHidden().toggleStyle(.switch)
                }
            }
            .card()
            VStack(alignment: .leading, spacing: 10) {
                settingRow("Formattazione a voce", detail: "Di’ «comando a capo», «comando nuovo paragrafo» o «comando punto elenco».") { EmptyView() }
                Divider()
                settingRow("Motore", detail: "Parakeet Ultra · 25 lingue · Core ML") { EmptyView() }
                Divider()
                settingRow("Permessi", detail: dictation.accessibility ? "Accessibilità attiva" : "Accessibilità da consentire") {
                    Button("Accessibilità") { TextTarget.showPermission() }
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
                Text("Bozza dal vivo").font(.caption.weight(.semibold)).foregroundStyle(.teal)
                Text(live.text).font(.system(size: 14))
                    .accessibilityLabel("Anteprima").accessibilityValue(live.text)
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
            Text("Contesto per \(destination.name)").font(.title2.weight(.semibold))
            TextEditor(text: $text).font(.body).accessibilityLabel("Istruzioni per l’app").frame(height: 110).card()
            HStack {
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Salva") {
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
            Text("Aggiungi al dizionario").font(.title2.weight(.semibold))
            TextField("Come vuoi che sia scritto", text: $written)
            TextField("Come viene trascritto oggi (facoltativo)", text: $heard)
            Text("Per correggere «alfa beta» in «AlphaBeta», inserisci entrambe le forme.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Salva") {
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
            Text("Correggi dettatura").font(.title2.weight(.semibold))
            TextEditor(text: $text).font(.body).accessibilityLabel("Testo corretto").frame(height: 110).card()
            DisclosureGroup("Trascrizione originale", isExpanded: $original) {
                ScrollView { Text(item.original).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }.frame(maxHeight: 110)
            }
            if !candidates.isEmpty {
                Toggle("Impara le sostituzioni", isOn: $learn).disabled(dictation.storeError)
                if learn && !dictation.storeError {
                    if !item.bundle.isEmpty { Toggle("Usale in tutte le app", isOn: $global) }
                    Text(candidates.map { "\($0.heard) → \($0.written)" }.joined(separator: "  ·  "))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(4)
                }
            }
            HStack {
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Salva e copia") {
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
