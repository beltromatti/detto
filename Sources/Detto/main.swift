import AppKit
import Combine
import FluidAudio
import SwiftUI

@MainActor
private final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let dictation: Dictation
    private var window: NSWindow?
    private var status: NSStatusItem?
    private let overlay: NSPanel
    private var phaseObserver: AnyCancellable?
    private var previewObserver: AnyCancellable?
    private var displayedPhase: Dictation.Phase = .idle
    private var displayScreen: NSScreen?
    private var permissionsTimer: Timer?

    init(model: URL) {
        dictation = Dictation(model: model)
        overlay = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 252, height: 48),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Detto")
        item.button?.image?.isTemplate = true
        item.button?.toolTip = L10n.tr("menu.tooltip")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        status = item

        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.level = .floating
        overlay.hasShadow = true
        overlay.hidesOnDeactivate = false
        overlay.isMovable = false
        overlay.isFloatingPanel = true
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        overlay.contentView = NSHostingView(rootView: LiveOverlay(dictation: dictation, live: dictation.live))

        phaseObserver = dictation.$phase.removeDuplicates().sink { [weak self] phase in self?.updateOverlay(phase) }
        previewObserver = dictation.live.$text.map { !$0.isEmpty }.removeDuplicates().sink { [weak self] hasText in
            guard let self, overlay.isVisible else { return }
            positionOverlay(expanded: hasText && displayedPhase.busy)
        }
        dictation.showWindow = { [weak self] in self?.showWorkspace() }
        dictation.preload()
        dictation.refreshPermissions()
        if !UserDefaults.standard.bool(forKey: "seenWelcomeV2") {
            UserDefaults.standard.set(true, forKey: "seenWelcomeV2")
            showWorkspace()
        }

        permissionsTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.window?.isVisible == true { self?.dictation.refreshPermissions() }
            }
        }
        let root = NSMenu()
        let application = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L10n.tr("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        application.submenu = appMenu
        root.addItem(application)
        let edit = NSMenuItem()
        let editMenu = NSMenu(title: L10n.tr("action.edit"))
        editMenu.addItem(withTitle: L10n.tr("menu.undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: L10n.tr("menu.redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.tr("menu.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.tr("action.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.tr("menu.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.tr("menu.selectAll"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = editMenu
        root.addItem(edit)
        NSApp.mainMenu = root
    }

    func applicationWillTerminate(_ notification: Notification) { TextTarget.restoreClipboard() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWorkspace()
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state = dictation.ready ? L10n.tr("status.ready") : (dictation.modelError == nil ? L10n.tr("status.loadingModel") : L10n.tr("status.modelUnavailable"))
        menu.addItem(withTitle: state, action: nil, keyEquivalent: "")
        let start = add(dictation.phase == .listening ? L10n.tr("menu.stop") : L10n.tr("menu.start"), #selector(record), to: menu)
        start.isEnabled = dictation.phase != .transcribing && dictation.phase != .refining
        if let _ = dictation.last { _ = add(L10n.tr("menu.copyLast"), #selector(copyLast), to: menu) }
        if dictation.phase.busy { _ = add(L10n.tr("menu.cancel"), #selector(cancel), to: menu) }
        menu.addItem(.separator())
        _ = add(L10n.tr("menu.open"), #selector(showWorkspace), to: menu)
        _ = menu.addItem(withTitle: L10n.tr("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func record() { dictation.toggleRecording() }
    @objc private func cancel() { dictation.cancel() }
    @objc private func copyLast() {
        if let text = dictation.last?.text { dictation.copy(text) }
    }

    @objc private func showWorkspace() {
        if window == nil {
            let view = WorkspaceView(dictation: dictation)
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 590),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                 backing: .buffered, defer: false)
            panel.identifier = NSUserInterfaceItemIdentifier("DettoWorkspace")
            panel.title = "Detto"
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.titlebarSeparatorStyle = .none
            panel.isReleasedWhenClosed = false
            panel.contentViewController = NSHostingController(rootView: view)
            panel.minSize = NSSize(width: 760, height: 535)
            panel.setFrameAutosaveName("DettoWorkspace")
            if !panel.setFrameUsingName("DettoWorkspace") { panel.center() }
            window = panel
        }
        dictation.refreshPermissions()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func updateOverlay(_ phase: Dictation.Phase) {
        let listening = phase == .listening
        status?.button?.image = NSImage(systemSymbolName: listening ? "mic.fill" : "waveform", accessibilityDescription: "Detto")
        status?.button?.image?.isTemplate = true
        displayedPhase = phase
        guard phase != .idle else {
            overlay.orderOut(nil)
            displayScreen = nil
            return
        }
        if listening || displayScreen == nil {
            let origin = caretRect()?.origin ?? NSEvent.mouseLocation
            displayScreen = NSScreen.screens.first { $0.frame.contains(origin) } ?? NSScreen.main
        }
        positionOverlay(expanded: phase.busy && !dictation.live.text.isEmpty)
        if !overlay.isVisible { overlay.orderFrontRegardless() }
    }

    private func caretRect() -> CGRect? {
        guard let rect = dictation.caretAnchor, let primary = NSScreen.screens.first else { return nil }
        return CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private func positionOverlay(expanded: Bool) {
        guard let screen = displayScreen else { return }
        let bounds = screen.visibleFrame.insetBy(dx: 10, dy: 8)
        let wideNotice: Bool
        if case let .notice(message) = displayedPhase { wideNotice = message.title.count > 23 }
        else { wideNotice = false }
        let width: CGFloat = expanded ? 438 : (wideNotice ? 276 : 224)
        let height: CGFloat = expanded ? 112 : 55
        var position = CGPoint(x: bounds.midX - width / 2, y: bounds.minY + 28)
        if let caret = caretRect(), screen.frame.contains(caret.origin) {
            position.x = min(max(caret.minX - 18, bounds.minX), bounds.maxX - width)
            let below = caret.minY - height - 12
            position.y = below >= bounds.minY ? below : min(caret.maxY + 12, bounds.maxY - height)
        }
        let rect = CGRect(origin: position, size: CGSize(width: width, height: height))
        if overlay.frame != rect { overlay.setFrame(rect, display: true) }
    }
}

@MainActor
private func runUtility(_ arguments: [String]) -> Never {
    Task { @MainActor in
        do {
            switch arguments.first {
            case "--benchmark":
                guard arguments.count >= 3 else { throw UtilityError.usage }
                let speech = Speech(directory: URL(fileURLWithPath: arguments[1]))
                let start = Date()
                try await speech.prepare()
                print(String(format: "warmup %.3f s", Date().timeIntervalSince(start)))
                for path in arguments.dropFirst(2) {
                    let started = Date()
                    let result = try await speech.transcribe(file: URL(fileURLWithPath: path))
                    print(String(format: "%.3f s", Date().timeIntervalSince(started)) + "\t" + URL(fileURLWithPath: path).lastPathComponent + "\t" + result)
                }
            case "--live-check":
                guard arguments.count >= 3 else { throw UtilityError.usage }
                let speech = Speech(directory: URL(fileURLWithPath: arguments[1]))
                try await speech.prepare()
                for path in arguments.dropFirst(2) {
                    let samples = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: path))
                    print("== " + URL(fileURLWithPath: path).lastPathComponent)
                    var stream = LiveTranscript()
                    var previous = ""
                    for end in stride(from: 4_000, through: samples.count, by: 4_000) {
                        guard let window = stream.nextWindow(end: end) else { continue }
                        let start = Date()
                        let result = try await speech.recognize(Array(samples[window]))
                        let draft = SpeechDraft.make(stream.accept(result, start: window.lowerBound), style: .naturale, rules: [])
                        if !draft.fallback.isEmpty, draft.fallback != previous {
                            print(String(format: "%.2fs  %.0fms  ", Double(end) / 16_000,
                                         1000 * Date().timeIntervalSince(start)) + draft.fallback)
                            previous = draft.fallback
                        }
                    }
                    try expect(!previous.isEmpty, "anteprima dal vivo assente")
                    let final = try await speech.transcribe(samples)
                    print("Finale: " + SpeechDraft.make(final, style: .naturale, rules: []).fallback)
                }
            case "--compose-check":
                let editor = LocalEditor()
                editor.warm()
                let samples: [(String, String?)] = [
                    ("Scrivi un’email a Luca, diciamo che la consegna di Aurora slitta a lunedì perché Chiara deve verificare il preventivo, chiedigli se per lui va bene.", nil),
                    ("Detto, appunti. Primo, sentire Chiara entro venerdì. Secondo, verificare il preventivo per Aurora. Terzo, chiamare Luca.", nil),
                    ("Detto, riscrivi in forma più breve.", "Ciao Luca, ti scrivo per dirti che la presentazione del progetto Aurora è prevista per lunedì alle 14. Se non riesci a esserci, fammi sapere."),
                    ("Ehm possiamo rivedere la bozza oggi pomeriggio? Non cambiare il prezzo di 480 euro, solo l’introduzione.", nil)
                ]
                for (raw, selected) in samples {
                    let draft = SpeechDraft.make(raw, style: .naturale, rules: [], context: "Uso il tu. Preferisco frasi brevi.", selection: selected)
                    let started = Date()
                    let result = await editor.compose(draft, rules: [], within: .seconds(5))
                    print(draft.intent.title + String(format: " %.2fs", Date().timeIntervalSince(started)) + " | " + (result ?? "(bozza immediata) " + draft.fallback) + "\n")
                }
            case "--locale-check":
                try expect(L10n.resourceBundle(for: L10n.language, in: .main) != nil, "localization resources are bundled")
                print([L10n.language, L10n.tr("workspace.title"), L10n.tr("menu.start"),
                       L10n.tr("context.appTitle", "TextEdit")].joined(separator: "\t"))
            case "--self-check":
                try selfCheck()
            default:
                throw UtilityError.usage
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data(("Detto: \(error)\n").utf8))
            exit(1)
        }
    }
    dispatchMain()
}

private enum UtilityError: Error { case usage, check(String) }

private func expect(_ result: Bool, _ label: String) throws {
    if !result { throw UtilityError.check(label) }
}

@MainActor
private func selfCheck() throws {
    let rules = [
        DictionaryRule(heard: "alfa beta", written: "AlphaBeta"),
        DictionaryRule(heard: "alpha beta", written: "Altro"),
        DictionaryRule(heard: "alfa", written: "Alfa", scope: "test"),
        DictionaryRule(heard: "x", written: "A$1"),
        DictionaryRule(heard: "prima", written: "dopo", scope: "test")
    ]
    try expect(TextEditing.applyRules(rules, to: "ALFA beta, alfa x. Prima secondo.") == "AlphaBeta, Alfa A$1. dopo secondo.", "dizionario, priorità e caratteri speciali")
    let revised = TextEditing.learnedRules(before: "Scrivi ad Alfa Beta entro domani.", after: "Scrivi ad AlphaBeta entro domani.", scope: "test", app: "Test")
    try expect(revised.count == 1 && revised.first?.heard == "Alfa Beta" && revised.first?.written == "AlphaBeta", "apprendimento")
    let inserted = TextEditing.learnedRules(before: "Il progetto parte lunedì.", after: "Il progetto Aurora parte lunedì.", scope: "test", app: "Test")
    try expect(inserted.count == 1 && inserted[0].heard == "progetto parte" && inserted[0].written == "progetto Aurora parte",
               "nome omesso tra parole conservate")
    try expect(TextEditing.learnedRules(before: "Il progetto parte lunedì.", after: "Il progetto forse parte lunedì.", scope: nil, app: nil).isEmpty,
               "inserimento lessicale non appreso automaticamente")
    try expect(TextEditing.learnedRules(before: "Ciao mondo", after: "Ciao, mondo!", scope: nil, app: nil).isEmpty, "interpunzione")
    try expect(TextEditing.normalize("Ehm oggi, comando a capo domani.", style: .naturale, rules: []) == "Oggi,\ndomani.", "comando vocale e intercalare")
    try expect(TextEditing.normalize("Ehm oggi, comando a capo domani.", style: .letterale, rules: []) == "Ehm oggi, comando a capo domani.", "stile letterale")
    try expect(TextEditing.acceptsRevision("Non chiamare Luca alle 12.", of: "Non chiamare Luca alle 12, ehm.", protected: []), "pulizia conservativa")
    try expect(!TextEditing.acceptsRevision("Chiamare Luca alle 12.", of: "Non chiamare Luca alle 12.", protected: []), "negazione protetta")
    try expect(!TextEditing.acceptsRevision("Chiamare Luca alle 13.", of: "Chiamare Luca alle 12.", protected: []), "orario protetto")
    try expect(!TextEditing.acceptsRevision("Chiamare Marco alle 12.", of: "Chiamare Luca alle 12.", protected: []), "nome protetto")
    var fn = GlobeGesture()
    try expect(fn.receive(isFlags: true, isGlobe: true, fnDown: true, otherModifiers: false) == .press, "Fn giù")
    try expect(fn.receive(isFlags: false, isGlobe: false, fnDown: true, otherModifiers: false) == .interrupt, "Fn più altro tasto")
    try expect(fn.receive(isFlags: true, isGlobe: true, fnDown: false, otherModifiers: false) == nil, "rilascio dopo combinazione")
    try expect(fn.receive(isFlags: true, isGlobe: true, fnDown: true, otherModifiers: false) == .press &&
               fn.receive(isFlags: true, isGlobe: true, fnDown: false, otherModifiers: false) == .release, "pressione e rilascio Fn")
    try expect(SpeechEditing.repair("Vediamoci alle quattro, anzi alle cinque.") == "Vediamoci alle cinque.", "autoriparazione dell’orario")
    try expect(SpeechEditing.repair("Partiamo lunedì, anzi martedì.") == "Partiamo martedì.", "autoriparazione del giorno")
    try expect(SpeechEditing.repair("Ci vediamo alle quattro. Anzi, rimandiamo.") == "Ci vediamo alle quattro. Anzi, rimandiamo.", "ripensamento ambiguo")
    let notes = SpeechDraft.make("Detto, appunti. Primo, sentire Chiara. Secondo, sentire Luca.", style: .naturale, rules: [])
    try expect(notes.intent == .notes && notes.fallback == "• sentire Chiara\n• sentire Luca.", "intento appunti e punti")
    try expect(SpeechDraft.make("Scrivi un’email a Chiara.", style: .naturale, rules: []).intent == .email, "intento email")
    try expect(SpeechDraft.make("Detto, riscrivi meglio.", style: .naturale, rules: []).canCompose == false, "riscrittura senza selezione")
    try expect(SpeechDraft.make("Detto, appunti.", style: .letterale, rules: []).intent == .dictation, "stile letterale")
    try expect(notes.accepts("• Sentire Chiara.\n• Sentire Luca.", rules: []), "gli ordinali degli appunti non sono nomi")
    try expect(!notes.accepts("• Sentire Chiara.", rules: []), "gli appunti preservano le persone")
    let email = SpeechDraft.make("Scrivi un’email a Luca, digli che la consegna di Aurora slitta a lunedì, chiedigli se per lui va bene.",
                                 style: .naturale, rules: [])
    try expect(email.fallback == "Ciao Luca,\n\nLa consegna di Aurora slitta a lunedì. Per te va bene?", "bozza email immediata")
    try expect(!email.accepts("Ciao Luca, Aurora slitta a lunedì. [Your Name]", rules: []), "firma segnaposto")
    let samples = Array(repeating: Float(0), count: 8_000)
        + Array(repeating: Float(1), count: 3_000)
        + Array(repeating: Float(0), count: 18_000)
        + Array(repeating: Float(2), count: 3_000)
        + Array(repeating: Float(0), count: 15_000)
    let audio = CapturedAudio(samples: samples, voicedFrames: 6, voicedRange: 8_000..<32_000)
    try expect(audio.recognitionSamples == Array(samples[2_880..<39_680]), "edge trim preserves the interior pause")
    try expect(audio.hasSpeech, "paused recording still contains speech")
    let silent = CapturedAudio(samples: Array(repeating: 0, count: 16_000), voicedFrames: 0, voicedRange: nil)
    try expect(!silent.hasSpeech, "manually stopped silent recording has no transcript")
    try expect(L10n.resolve(preferred: "it-CH", available: ["en", "it"]) == "it", "Italian regional fallback")
    try expect(L10n.resolve(preferred: "en-GB", available: ["it", "en"]) == "en", "English regional fallback")
    try expect(L10n.resolve(preferred: "fr-FR", available: ["it", "en"]) == "en", "unsupported system language")
    try expect(L10n.resolve(preferred: "zh-Hant-HK", available: ["en", "zh-Hant"]) == "zh-Hant", "future script localizations")
    try expect(TextEditing.normalize("First line, command new line second line.", style: .naturale, rules: []) == "First line,\nsecond line.", "English spoken formatting")
    let englishMail = SpeechDraft.make("Draft an email to Luca, tell him that the report is ready.", style: .naturale, rules: [])
    try expect(englishMail.intent == .email && englishMail.fallback == "Hi Luca,\n\nThe report is ready.", "English email intent")
    try expect(SpeechDraft.make("Detto, notes. First, call Luca.", style: .naturale, rules: []).intent == .notes, "English notes intent")
    let bilingual = "Il treno parte domani mattina dalla stazione. Please bring the signed copy of the contract."
    try expect(SpeechLanguages.confidentLanguages(in: bilingual) == [.italian, .english], "detect clear text language switches")
    try expect(!SpeechLanguages.preservesSwitches(from: bilingual, to: "Il treno parte domani dalla stazione. Porta una copia del contratto."), "avoid silently translating mixed dictation")
    let separatedSpeech = [Float](repeating: 0.02, count: 32_000)
        + [Float](repeating: 0, count: 9_600) + [Float](repeating: 0.02, count: 32_000)
    try expect(SpeechSegments.ranges(in: separatedSpeech) == [0..<36_800, 36_800..<73_600], "new context at a spoken phrase boundary")
    let briefPause = [Float](repeating: 0.02, count: 32_000)
        + [Float](repeating: 0, count: 3_200) + [Float](repeating: 0.02, count: 32_000)
    try expect(SpeechSegments.ranges(in: briefPause).isEmpty, "short pauses keep acoustic context")
    print("40 regression checks passed.")
}

let arguments = Array(CommandLine.arguments.dropFirst())
if let command = arguments.first, ["--benchmark", "--self-check", "--live-check", "--compose-check", "--locale-check"].contains(command) {
    runUtility(arguments)
}
let resources = Bundle.main.resourceURL ?? Bundle.main.bundleURL
private let delegate = Application(model: resources.appending(path: "Models/parakeet-ultra-coreml"))
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
