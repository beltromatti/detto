import AppKit
import AVFoundation
import OSLog
import ServiceManagement
import SwiftUI

@MainActor
final class LiveReadout: ObservableObject {
    @Published var text = ""
    @Published var level = 0.0
    @Published var intent: SpeechDraft.Intent = .dictation
    @Published var handsFree = false
}

@MainActor
final class Dictation: ObservableObject {
    enum Phase: Equatable {
        case idle, listening, transcribing, refining, notice(Notice)
        var busy: Bool { self == .listening || self == .transcribing || self == .refining }
    }

    enum Notice: String, Equatable {
        case protectedField, microphoneUnavailable, noSpeech, noWords, selectForRewrite
        case rewriteUnavailable, enableRefinement, inserted, readyToCopy, failed, cancelled, copied

        var title: String { L10n.tr("notice.\(rawValue)") }
    }

    private struct Recording {
        let target: TextTarget.Location?
        let practice: Bool
        let rules: [DictionaryRule]
        let style: WritingStyle
        let context: String
        let id: UUID
    }

    private let logger = Logger(subsystem: "it.beltrami.detto", category: "Dictation")
    @Published private(set) var phase: Phase = .idle
    @Published var practiceText = ""
    @Published private(set) var ready = false
    @Published private(set) var modelError: String?
    @Published private(set) var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published private(set) var accessibility = TextTarget.authorized
    @Published private(set) var shortcut: Shortcut
    @Published private(set) var shortcutError = false
    @Published private(set) var storeError = false
    @Published private(set) var functionStatus = false
    @Published private(set) var functionSeen = false
    @Published private(set) var last: Transcript?
    @Published private(set) var library = LibraryState()
    @Published private(set) var loginEnabled = SMAppService.mainApp.status == .enabled
    @Published private(set) var loginError: String?
    @Published var automaticPaste: Bool { didSet { defaults.set(automaticPaste, forKey: "automaticPaste") } }
    @Published var keepHistory: Bool { didSet { defaults.set(keepHistory, forKey: "keepHistory") } }
    @Published var useLocalEditor: Bool { didSet { defaults.set(useLocalEditor, forKey: "smartEditor") } }
    @Published var nearCaret: Bool { didSet { defaults.set(nearCaret, forKey: "nearCaret") } }
    @Published var personalBrief: String { didSet { defaults.set(personalBrief, forKey: "personalBrief") } }
    @Published var defaultStyle: WritingStyle { didSet { defaults.set(defaultStyle.rawValue, forKey: "style") } }

    let editor = LocalEditor()
    let live = LiveReadout()
    private(set) var caretAnchor: CGRect?
    var showWindow: () -> Void = {}
    private let recorder = Recorder()
    private let hotkeys = Hotkeys()
    private let storage = LocalLibrary()
    private let speech: Speech
    private let defaults = UserDefaults.standard
    private var recording: Recording?
    private var meter: Timer?
    private var hideTask: Task<Void, Never>?
    private var processing: Task<Void, Never>?
    private var prepareTask: Task<Void, Never>?
    private var pendingWork: UUID?
    private var pressedAt: ContinuousClock.Instant?
    private var secondPress = false
    private var previewTask: Task<Void, Never>?
    private var liveEditTask: Task<Void, Never>?
    private var liveDraft: SpeechDraft?
    private var liveRevision: (draft: SpeechDraft, text: String)?
    private var previewSelectedText: String?
    private var checkedSelection = false
    private var nextRefinement = ContinuousClock.now
    private var lastOfferedDraft: SpeechDraft?

    init(model: URL) {
        speech = Speech(directory: model)
        defaults.register(defaults: ["automaticPaste": true, "keepHistory": true, "smartEditor": true,
                                    "nearCaret": true])
        automaticPaste = defaults.bool(forKey: "automaticPaste")
        keepHistory = defaults.bool(forKey: "keepHistory")
        useLocalEditor = defaults.bool(forKey: "smartEditor")
        nearCaret = defaults.bool(forKey: "nearCaret")
        personalBrief = defaults.string(forKey: "personalBrief") ?? ""
        defaultStyle = defaults.string(forKey: "style").flatMap(WritingStyle.init(rawValue:)) ?? .automatico
        shortcut = defaults.string(forKey: "shortcutV2").flatMap(Shortcut.init(rawValue:)) ?? .function
        do {
            library = try storage.load()
            last = library.history.first
        } catch {
            storeError = true
        }
        hotkeys.onFunctionSeen = { [weak self] in
            if self?.functionSeen == false { self?.functionSeen = true }
        }
        hotkeys.onPress = { [weak self] in self?.press() }
        hotkeys.onRelease = { [weak self] in self?.release() }
        hotkeys.onCancel = { [weak self] in self?.cancel() }
        hotkeys.onInterrupt = { [weak self] in self?.interruptShortcut() }
        shortcutError = !hotkeys.register(shortcut)
    }

    func preload() {
        guard prepareTask == nil, !ready else { return }
        modelError = nil
        prepareTask = Task { [weak self] in
            guard let self else { return }
            defer { prepareTask = nil }
            do {
                try await speech.prepare()
                ready = true
                if useLocalEditor { editor.warm() }
            } catch {
                modelError = L10n.tr("error.modelLoad")
                NSLog("Detto: model load failed: %@", error.localizedDescription)
            }
        }
    }

    func refreshPermissions() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        accessibility = TextTarget.authorized
        loginEnabled = SMAppService.mainApp.status == .enabled
        hotkeys.refreshFunctionMonitoring()
        let newStatus = hotkeys.usingEventTap
        if newStatus != functionStatus { functionStatus = newStatus }
    }

    func allowKeyboardMonitoring() {
        if !CGRequestListenEventAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    func allowMicrophone() {
        if microphone == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor in self?.refreshPermissions() }
            }
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    func makeShortcut(_ proposed: Shortcut) {
        if proposed == shortcut && !shortcutError { return }
        shortcutError = !hotkeys.register(proposed)
        if !shortcutError {
            shortcut = proposed
            defaults.set(proposed.rawValue, forKey: "shortcutV2")
            refreshPermissions()
        }
    }

    func setLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = L10n.tr("settings.loginError")
        }
        refreshPermissions()
        if SMAppService.mainApp.status == .requiresApproval {
            loginError = L10n.tr("settings.loginApproval")
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func press() {
        guard pressedAt == nil else { return }
        pressedAt = .now
        secondPress = recording != nil
        logger.debug("Global shortcut pressed")
        if !secondPress { start() }
    }

    private func release() {
        guard let pressedAt else { return }
        let held = pressedAt.duration(to: .now) >= .milliseconds(260)
        self.pressedAt = nil
        if secondPress || held { finish() }
        else if recording != nil { live.handsFree = true }
    }

    private func interruptShortcut() {
        guard pressedAt != nil else { return }
        pressedAt = nil
        if !secondPress { cancel() }
    }

    func toggleRecording() {
        if recording != nil { finish() } else { start(handsFree: true) }
    }

    func togglePractice() {
        if recording != nil { finish() } else { start(practice: true, handsFree: true) }
    }

    private func start(practice: Bool = false, handsFree: Bool = false) {
        guard !phase.busy else { return }
        refreshPermissions()
        guard microphone == .authorized else {
            showWindow()
            allowMicrophone()
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        guard !TextTarget.isSecure(nil) else {
            notice(.protectedField)
            return
        }
        if modelError != nil { preload() }
        do {
            let sessionID = UUID()
            try recorder.start { [weak self] in
                guard self?.recording?.id == sessionID else { return }
                self?.finish()
            }
            // Start the audio graph before querying the active editor.
            let target = front.map { TextTarget.location(for: $0) }
            guard !TextTarget.isSecure(target?.element) else {
                _ = recorder.stop()
                notice(.protectedField)
                return
            }
            let appID = target?.bundle ?? ""
            let session = Recording(target: target, practice: practice,
                                    rules: library.rules.filter { $0.scope == nil || $0.scope == appID },
                                    style: (library.styles[appID] ?? defaultStyle).resolved(for: appID),
                                    context: [personalBrief, library.briefs?[appID] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"),
                                    id: sessionID)
            caretAnchor = nearCaret ? target?.caret : nil
            recording = session
            live.handsFree = handsFree
            checkedSelection = false
            previewSelectedText = nil
            liveDraft = nil
            liveRevision = nil
            lastOfferedDraft = nil
            live.text = ""
            live.level = 0
            live.intent = .dictation
            nextRefinement = .now
            phase = .listening
            startPreview(session)
            logger.debug("Recording started")
            hotkeys.captureEscape(true)
            meter = Timer.scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.recording?.id == sessionID else { return }
                    let audio = self.recorder.meter
                    if abs(self.live.level - audio.level) > 0.008 { self.live.level = audio.level }
                }
            }
        } catch {
            NSLog("Detto: recorder failed: %@", error.localizedDescription)
            notice(.microphoneUnavailable)
        }
    }

    private func stopRecording() -> CapturedAudio? {
        meter?.invalidate()
        meter = nil
        recording = nil
        live.handsFree = false
        live.level = 0
        return recorder.stop()
    }

    private func startPreview(_ session: Recording) {
        previewTask = Task { [weak self] in
            var accumulator = LiveTranscript()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(220))
                guard let self, !Task.isCancelled, self.recording?.id == session.id else { return }
                let meter = recorder.meter
                let visibleEnd = min(meter.count, meter.voiceAt + 6_400)
                if meter.silence >= 0.26, let next = liveDraft { scheduleRefinement(next, session: session) }
                guard meter.voicedFrames >= 2, ready, let range = accumulator.nextWindow(end: visibleEnd) else { continue }
                let samples = recorder.samples(in: range)
                guard !samples.isEmpty, let recognized = try? await speech.recognize(samples),
                      !Task.isCancelled, self.recording?.id == session.id else { continue }
                let raw = accumulator.accept(recognized, start: range.lowerBound)
                present(raw, session: session)
            }
        }
    }

    private func draft(_ raw: String, for session: Recording) -> SpeechDraft {
        let preliminary = SpeechDraft.make(raw, style: session.style, rules: session.rules,
                                           context: String(session.context.prefix(1_200)))
        guard preliminary.intent == .rewrite else { return preliminary }
        if !checkedSelection {
            checkedSelection = true
            previewSelectedText = TextTarget.selectedText(at: session.target)
        }
        return SpeechDraft.make(raw, style: session.style, rules: session.rules,
                                context: String(session.context.prefix(1_200)), selection: previewSelectedText)
    }

    private func present(_ raw: String, session: Recording) {
        let next = draft(raw, for: session)
        guard !next.fallback.isEmpty, next != liveDraft else { return }
        liveDraft = next
        live.intent = next.intent
        live.text = liveRevision.flatMap { $0.draft == next ? $0.text : nil } ?? next.fallback
        if next.evidence.hasSuffix(".") { scheduleRefinement(next, session: session) }
    }

    private func scheduleRefinement(_ next: SpeechDraft, session: Recording) {
        guard useLocalEditor, liveEditTask == nil, next != lastOfferedDraft,
              ContinuousClock.now >= nextRefinement, editor.eligible(next) else { return }
        lastOfferedDraft = next
        nextRefinement = .now.advanced(by: .milliseconds(1_250))
        liveEditTask = Task { [weak self] in
            guard let self else { return }
            let candidate = await editor.compose(next, rules: session.rules, within: .seconds(3))
            guard !Task.isCancelled, recording?.id == session.id else { return }
            liveEditTask = nil
            guard let candidate, liveDraft == next else { return }
            liveRevision = (next, candidate)
            live.text = candidate
        }
    }

    private func finish() {
        guard let recording, let audio = stopRecording() else { return }
        let preview = previewTask
        preview?.cancel()
        previewTask = nil
        let composing = liveEditTask
        composing?.cancel()
        liveEditTask = nil
        guard audio.hasSpeech else {
            logger.debug("Audio rejected by speech threshold (samples: \(audio.samples.count), voiced: \(audio.voicedFrames))")
            hotkeys.captureEscape(false)
            notice(.noSpeech)
            return
        }
        let bundle = recording.target?.bundle ?? ""
        let app = recording.target?.name ?? L10n.tr("nav.dictation")
        let id = UUID()
        pendingWork = id
        phase = .transcribing
        processing = Task { [weak self] in
            guard let self else { return }
            do {
                let started = Date()
                await preview?.value
                guard pendingWork == id else { return }
                let original = try await speech.transcribe(audio)
                guard pendingWork == id else { return }
                let finalDraft = draft(original, for: recording)
                var text = finalDraft.fallback
                if text.isEmpty {
                    endProcessing()
                    notice(.noWords)
                    return
                }
                if !finalDraft.canCompose {
                    endProcessing()
                    notice(.selectForRewrite)
                    return
                }
                live.intent = finalDraft.intent
                live.text = text
                if let revision = liveRevision, revision.draft == finalDraft {
                    text = revision.text
                } else if useLocalEditor, editor.eligible(finalDraft) {
                    phase = .refining
                    let budget: Duration = finalDraft.intent == .dictation ? .milliseconds(740) : .milliseconds(3_200)
                    if let result = await editor.compose(finalDraft, rules: recording.rules, within: budget) {
                        text = result
                    } else if finalDraft.intent == .rewrite {
                        guard pendingWork == id else { return }
                        endProcessing()
                        notice(.rewriteUnavailable)
                        return
                    }
                } else if finalDraft.intent == .rewrite {
                    endProcessing()
                    notice(.enableRefinement)
                    return
                }
                guard pendingWork == id else { return }
                live.text = text
                let item = Transcript(text: text, original: original, bundle: bundle, app: app,
                                      seconds: Double(audio.samples.count) / 16_000)
                last = item
                let delivery: TextTarget.Delivery
                if recording.practice {
                    if !practiceText.isEmpty && practiceText.last?.isWhitespace == false { practiceText += " " }
                    practiceText += text
                    delivery = .pasted
                } else {
                    delivery = TextTarget.deliver(text, to: recording.target, autoPaste: automaticPaste, replacing: finalDraft.selection)
                }
                let elapsed = Date().timeIntervalSince(started)
                logger.notice("Completed \(item.seconds, privacy: .public)s audio in \(elapsed, privacy: .public)s, delivery: \(String(describing: delivery), privacy: .public)")
                if keepHistory {
                    library.history.insert(item, at: 0)
                    library.history = Array(library.history.prefix(60))
                    persist()
                }
                endProcessing()
                switch delivery {
                case .pasted: notice(.inserted, seconds: 0.9)
                case .kept: notice(.readyToCopy, seconds: 5)
                }
                if useLocalEditor { editor.warm() }
            } catch {
                guard pendingWork == id else { return }
                endProcessing()
                NSLog("Detto: dictation failed: %@", error.localizedDescription)
                notice(.failed)
            }
        }
    }

    private func endProcessing() {
        pendingWork = nil
        processing = nil
        hotkeys.captureEscape(false)
    }

    func cancel() {
        guard phase.busy else { return }
        _ = stopRecording()
        previewTask?.cancel()
        previewTask = nil
        liveEditTask?.cancel()
        liveEditTask = nil
        processing?.cancel()
        endProcessing()
        notice(.cancelled, seconds: 0.8)
    }

    func copy(_ text: String) {
        if TextTarget.copy(text), !phase.busy { notice(.copied, seconds: 0.9) }
    }

    private func notice(_ message: Notice, seconds: Double = 2.4) {
        hideTask?.cancel()
        phase = .notice(message)
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, self?.phase == .notice(message) else { return }
            self?.phase = .idle
        }
    }

    func addRule(_ rule: DictionaryRule) {
        if storeRule(rule) { persist() }
    }

    private func storeRule(_ rule: DictionaryRule) -> Bool {
        let heard = TextEditing.trim(rule.heard)
        let written = TextEditing.trim(rule.written)
        guard !storeError, !heard.isEmpty, !written.isEmpty, heard.count <= 90, written.count <= 180 else { return false }
        library.rules.removeAll { $0.scope == rule.scope && $0.heard.compare(heard, options: [.caseInsensitive]) == .orderedSame }
        library.rules.insert(DictionaryRule(heard: heard, written: written, scope: rule.scope, app: rule.app), at: 0)
        library.rules = Array(library.rules.prefix(200))
        return true
    }

    func removeRule(_ id: UUID) {
        library.rules.removeAll { $0.id == id }
        persist()
    }

    func revise(_ item: Transcript, as text: String, rules: [DictionaryRule]) {
        var changed = false
        for rule in rules {
            if storeRule(rule) { changed = true }
        }
        var replacement = item
        replacement.text = text
        if last?.id == item.id { last = replacement }
        if let index = library.history.firstIndex(where: { $0.id == item.id }) {
            library.history[index] = replacement
            changed = true
        }
        if changed { persist() }
    }

    func setStyle(_ style: WritingStyle, for bundle: String) {
        library.styles[bundle] = style == .automatico ? nil : style
        persist()
    }

    func setBrief(_ text: String, for bundle: String) {
        var briefs = library.briefs ?? [:]
        let value = TextEditing.trim(String(text.prefix(600)))
        briefs[bundle] = value.isEmpty ? nil : value
        library.briefs = briefs
        persist()
    }

    func clearHistory() {
        last = nil
        library.history.removeAll()
        persist()
    }

    private func persist() {
        // Preserve the on-disk file if it could not be decoded at launch.
        guard !storeError else { return }
        do { try storage.save(library) }
        catch {
            NSLog("Detto: library save failed: %@", error.localizedDescription)
            storeError = true
        }
    }
}
