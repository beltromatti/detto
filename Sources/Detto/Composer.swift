import Foundation

struct SpeechDraft: Equatable, Sendable {
    enum Intent: String, Sendable {
        case dictation, message, email, notes, rewrite
        var title: String {
            switch self {
            case .dictation: L10n.tr("nav.dictation")
            case .message: L10n.tr("intent.message")
            case .email: L10n.tr("intent.email")
            case .notes: L10n.tr("intent.notes")
            case .rewrite: L10n.tr("intent.rewrite")
            }
        }

        var instructions: String {
            switch self {
            case .dictation: "Edit the speech into natural written prose. Preserve its meaning and tone."
            case .message: "Draft the message itself, addressing the intended recipient directly. Do not retain the spoken drafting instruction."
            case .email: "Write the email itself with a natural greeting and short paragraphs. Ask questions directly. Do not invent a signature, subject, name, or facts."
            case .notes: "Organize the actual notes as concise bullet points. Preserve decisions, questions and concrete next steps."
            case .rewrite: "Rewrite the selected text. Follow the Requested edit as an editing instruction and make the requested change. Return only the replacement."
            }
        }
    }

    let intent: Intent
    let evidence: String
    let fallback: String
    let style: WritingStyle
    let selection: String?
    let context: String

    var canCompose: Bool { intent != .rewrite || selection != nil }

    static func make(_ raw: String, style: WritingStyle, rules: [DictionaryRule], context: String = "",
                     selection: String? = nil) -> Self {
        let cleaned = TextEditing.normalize(raw, style: style, rules: rules)
        guard style != .letterale else {
            return Self(intent: .dictation, evidence: cleaned, fallback: cleaned, style: style, selection: nil, context: "")
        }

        let natural = SpeechEditing.repair(cleaned)
        let markers: [(Intent, String, Bool)] = [
            (.rewrite, #"^detto[,.:]?\s+(?:riscrivi|riformula|rewrite|rephrase)\b[\s,:.]*"#, true),
            (.notes, #"^detto[,.:]?\s+(?:appunti|in elenco|prendi nota|notes|take notes)\b[\s,:.]*"#, true),
            (.email, #"^detto[,.:]?\s+(?:mail|email)\b[\s,:.]*"#, true),
            (.message, #"^detto[,.:]?\s+(?:messaggio|scrivi|message)\b[\s,:.]*"#, true),
            (.email, #"^(?:(?:mi\s+)?(?:scrivi|prepara|componi)\s+(?:un(?:a)?\s+|un['’]|l['’])(?:email|e-mail|mail))\b"#, false),
            (.message, #"^(?:(?:mi\s+)?(?:scrivi|prepara|componi)\s+un\s+messaggio)\b"#, false),
            (.email, #"^(?:please\s+)?(?:draft|write|compose)\s+an?\s+(?:email|e-mail)\b"#, false),
            (.message, #"^(?:please\s+)?(?:draft|write|compose)\s+a\s+message\b"#, false)
        ]

        for (intent, pattern, remove) in markers {
            guard let match = natural.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { continue }
            let body = TextEditing.trim(remove ? String(natural[match.upperBound...]) : natural)
            let fallback: String
            switch intent {
            case .notes: fallback = SpeechEditing.bullets(body)
            case .email, .message: fallback = SpeechEditing.message(body, intent: intent)
            case .rewrite: fallback = selection ?? body
            case .dictation: fallback = body
            }
            return Self(intent: intent, evidence: body, fallback: fallback, style: style,
                        selection: intent == .rewrite ? selection : nil, context: context)
        }

        return Self(intent: .dictation, evidence: natural, fallback: natural, style: style, selection: nil, context: context)
    }

    func accepts(_ revised: String, rules: [DictionaryRule]) -> Bool {
        let candidate = TextEditing.trim(revised)
        guard !candidate.isEmpty, !candidate.hasPrefix("```"), candidate.count <= max(320, evidence.count * 2 + (selection?.count ?? 0)),
              !candidate.localizedCaseInsensitiveContains("ecco il testo"),
              !candidate.localizedCaseInsensitiveContains("here is the") else { return false }
        let source = selection ?? evidence
        let placeholders = candidate.range(of: #"(?i)\[(?:nome|firma|your name|signature)[^\]]*\]"#, options: .regularExpression)
        guard placeholders == nil else { return false }
        if intent == .rewrite && candidate == TextEditing.trim(source) { return false }
        if intent == .rewrite && evidence.range(of: #"(?i)breve|accorci|concis|sinteti|shorter|shorten|brief"#, options: .regularExpression) != nil,
           candidate.count > source.count - min(20, max(4, source.count / 9)) { return false }
        if (intent == .email || intent == .message) &&
            TextEditing.words(candidate).count > max(36, TextEditing.words(fallback).count + 12) { return false }
        let protected = rules.map(\.written).filter { source.contains($0) || evidence.contains($0) }
        if intent == .dictation {
            return TextEditing.acceptsRevision(candidate, of: evidence, protected: protected)
        }
        let mustKeep = TextEditing.numericAnchors(source)
        let outputAnchors = TextEditing.numericAnchors(candidate)
        let permitsNewFormat = intent == .rewrite && evidence.range(of: #"(?i)\b(?:traduc\w*|translat\w*)\b"#, options: .regularExpression) != nil
        guard mustKeep.allSatisfy(outputAnchors.contains), outputAnchors.allSatisfy(mustKeep.contains),
              protected.allSatisfy({ candidate.contains($0) }) else { return false }
        if permitsNewFormat { return true }
        guard SpeechLanguages.preservesSwitches(from: source, to: candidate) else { return false }
        if intent == .email || intent == .message || intent == .notes {
            let structuralWords: Set<String> = ["primo", "secondo", "terzo", "quarto", "quinto", "first", "second",
                                                       "third", "fourth", "fifth", "poi", "infine", "punto"]
            let names = TextEditing.words(source).dropFirst().filter {
                $0.count > 2 && $0.first?.isUppercase == true && !structuralWords.contains($0.lowercased())
            }
            let candidateWords = Set(TextEditing.words(candidate))
            guard names.allSatisfy(candidateWords.contains) else { return false }
        }
        let sourceWords = SpeechEditing.significantWords(source)
        let outputWords = SpeechEditing.significantWords(candidate)
        let shared = sourceWords.intersection(outputWords).count
        let required = intent == .rewrite ? min(2, sourceWords.count) : min(3, sourceWords.count)
        return shared >= required
    }
}

enum SpeechEditing {
    private static let explicitCorrection = try! NSRegularExpression(
        pattern: #"(?i)\b(alle|dalle|verso le|il giorno|per il|a|da|con|per|ore|at|on|to|with|for)\s+([\p{L}\p{N}:’'-]+(?:\s+[\p{L}\p{N}:’'-]+){0,3})\s*[,.;—–-]\s*(?:anzi|no[ ,]+scusa|no[ ,]+volevo dire|sorry[ ,]+i mean|actually|make that)\s*[,.:—–-]?\s*\1\s+([\p{L}\p{N}:’'-]+)"#
    )
    private static let standaloneCorrection = try! NSRegularExpression(
        pattern: #"(?i)\b(lunedì|martedì|mercoledì|giovedì|venerdì|sabato|domenica|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\s*[,.;—–-]\s*(?:anzi|no[ ,]+scusa|volevo dire|actually|i mean|make that)\s*[,.:—–-]?\s*(lunedì|martedì|mercoledì|giovedì|venerdì|sabato|domenica|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#
    )
    private static let fillers = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{N}])(?:ehm|uhm|umm|erm|ehmm)(?![\p{L}\p{N}])(?:[ ,;:]*) "#
            .trimmingCharacters(in: .whitespaces)
    )
    private static let repeated = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}’'])\b(il|lo|la|le|gli|i|un|una|di|da|che|per|con|nel|nella|the|a|to|that|and)\s+\1\b"#
    )
    private static let sentenceStart = try! NSRegularExpression(pattern: #"(?:^|[.!?]\s+)(\p{Ll})"#)
    private static let items = try! NSRegularExpression(
        pattern: #"(?i)(?:^|[,.!?:;]\s+)(?:primo(?: punto)?|secondo(?: punto)?|terzo(?: punto)?|quarto(?: punto)?|quinto(?: punto)?|first|second|third|fourth|fifth)[,.:]\s*"#
    )

    static func repair(_ text: String) -> String {
        var rendered = replacing(fillers, text, with: "")
        rendered = replacing(repeated, rendered, with: "$1")
        rendered = replacing(standaloneCorrection, rendered, with: "$2")
        // Limit automatic self-correction to a clear marker and the same grammatical anchor.
        rendered = replacing(explicitCorrection, rendered, with: "$1 $3")
        rendered = rendered.replacingOccurrences(of: #"\s+([.,;!?])"#, with: "$1", options: .regularExpression)
        rendered = TextEditing.trim(rendered)
        let ranges = sentenceStart.matches(in: rendered, range: NSRange(rendered.startIndex..., in: rendered))
        let capitalized = NSMutableString(string: rendered)
        for match in ranges.reversed() {
            let range = match.range(at: 1)
            capitalized.replaceCharacters(in: range, with: capitalized.substring(with: range).uppercased())
        }
        return capitalized as String
    }

    static func bullets(_ text: String) -> String {
        let numbered = replacing(items, text, with: "\n• ")
        let trimmed = TextEditing.trim(numbered)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("• ") { return trimmed }
        return "• " + trimmed
    }

    static func message(_ original: String, intent: SpeechDraft.Intent) -> String {
        let header = #"(?i)^(?:(?:mi\s+)?(?:scrivi|prepara|componi)\s+(?:un(?:a)?\s+|un['’]|l['’])(?:email|e-mail|mail|messaggio)\s+|(?:please\s+)?(?:draft|write|compose)\s+an?\s+(?:email|e-mail|message)\s+)"#
        let body = TextEditing.trim(original.replacingOccurrences(of: header, with: "", options: .regularExpression))
        guard let separator = body.firstIndex(where: { ",:.".contains($0) }) else { return body }
        let recipientPart = String(body[..<separator])
        var message = TextEditing.trim(String(body[body.index(after: separator)...]))
        guard !message.isEmpty else { return body }

        let englishRecipient = recipientPart.range(of: #"(?i)^(?:to|for)\s+"#, options: .regularExpression) != nil
        let recipient = recipientPart.replacingOccurrences(of: #"(?i)^(?:a|per|to|for)\s+"#, with: "", options: .regularExpression)
        guard recipient != recipientPart, (1...3).contains(TextEditing.words(recipient).count),
              !recipient.contains(where: \.isNumber) else { return body }
        message = message.replacingOccurrences(of: #"(?i)^(?:(?:digli|dille|di'|scrivigli|scrivile|diciamo|fammi dire)\s+che|tell (?:them|him|her) that|say that)\s+"#,
                                               with: "", options: .regularExpression)
        message = message.replacingOccurrences(of: #"(?i)[,;.]\s*chiedi(?:gli|le)\s+se\s+per\s+(?:lui|lei)\s+va\s+bene[.!]?$"#,
                                               with: ". Per te va bene?", options: .regularExpression)
        let greeting = (englishRecipient ? "Hi " : "Ciao ") + recipient + ","
        return greeting + (intent == .email ? "\n\n" : " ") + repair(message)
    }

    static func shortenSelection(_ selection: String, instruction: String) -> String? {
        guard instruction.range(of: #"(?i)breve|accorci|concis|sinteti|shorter|shorten|brief"#, options: .regularExpression) != nil else { return nil }
        let rendered = selection.replacingOccurrences(of: #"(?i)\b(?:ti scrivo per dirti che|volevo farti sapere che|con la presente ti comunico che)\s+"#,
                                                       with: "", options: .regularExpression)
        return rendered == selection ? nil : repair(rendered)
    }

    static func significantWords(_ text: String) -> Set<String> {
        Set(TextEditing.words(text).map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            .filter { $0.count > 3 && !["scrivi", "prepara", "componi", "messaggio", "detto", "email", "mail", "meglio"].contains($0) })
    }

    private static func replacing(_ expression: NSRegularExpression, _ text: String, with template: String) -> String {
        expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
