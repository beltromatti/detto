import Foundation
import FluidAudio

struct LiveTranscript {
    private static let rate = 16_000.0
    private var windowStart = 0
    private var committed = ""
    private var seam = 0.0
    private var words: [WordTiming] = []
    private var lastDecoded = 0

    mutating func nextWindow(end: Int) -> Range<Int>? {
        let minimum = lastDecoded == 0 ? 11_200 : 7_200
        guard end - lastDecoded >= minimum else { return nil }
        if end - windowStart > 166_400 {
            let newStart = end - 124_800
            let cutoff = Double(newStart) / Self.rate + 0.5
            let stable = words.prefix { $0.startTime < cutoff }
            committed = Self.join(committed, stable.map(\.word).joined(separator: " "))
            seam = max(cutoff, stable.last.map { $0.startTime + 0.28 } ?? cutoff)
            words = Array(words.dropFirst(stable.count))
            windowStart = newStart
        }
        lastDecoded = end
        return windowStart..<end
    }

    mutating func accept(_ result: ASRResult, start: Int) -> String {
        guard !result.text.isEmpty else { return current }
        let offset = Double(start) / Self.rate
        let timings = buildWordTimings(from: result.tokenTimings ?? [])
        if !timings.isEmpty {
            words = timings.compactMap { timing in
                guard timing.startTime + offset >= seam else { return nil }
                return WordTiming(word: timing.word, startTime: timing.startTime + offset, endTime: timing.endTime + offset)
            }
        }
        guard !timings.isEmpty else { return start == 0 ? result.text : current }
        // The newest acoustic edge is often a half-word with invented punctuation. Keep it
        // revisable internally and show words with a little right context.
        let cutoff = Double(lastDecoded) / Self.rate - 0.30
        let readable = words.prefix { $0.startTime < cutoff }.map(\.word).joined(separator: " ")
        if readable.isEmpty, committed.isEmpty { return result.text.split(separator: " ").first.map(String.init) ?? "" }
        return Self.join(committed, readable)
    }

    private var current: String { Self.join(committed, words.map(\.word).joined(separator: " ")) }

    private static func join(_ prefix: String, _ tail: String) -> String {
        [prefix, tail].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
