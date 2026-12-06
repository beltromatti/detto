import Accelerate
import Foundation

enum SpeechSegments {
    private static let frameSize = 320
    private static let minimumPause = 8_000
    private static let minimumSpeech = 19_200

    /// Split at long, quiet boundaries so an encoder window can start fresh when the language changes.
    static func ranges(in samples: [Float]) -> [Range<Int>] {
        guard samples.count >= minimumSpeech * 2 + minimumPause else { return [] }
        return samples.withUnsafeBufferPointer { audio in
            guard let base = audio.baseAddress else { return [] }
            var boundaries = [Int]()
            var phraseStart: Int?
            var lastSpeechEnd: Int?
            for start in stride(from: 0, to: audio.count, by: frameSize) {
                let count = min(frameSize, audio.count - start)
                var level: Float = 0
                vDSP_rmsqv(base + start, 1, &level, vDSP_Length(count))
                guard level > 0.003 else { continue }
                if let first = phraseStart, let last = lastSpeechEnd,
                   last - first >= minimumSpeech, start - last >= minimumPause {
                    boundaries.append(last + (start - last) / 2)
                    phraseStart = start
                } else if phraseStart == nil {
                    phraseStart = start
                }
                lastSpeechEnd = start + count
            }
            if let phraseStart, let lastSpeechEnd, lastSpeechEnd - phraseStart < minimumSpeech, !boundaries.isEmpty {
                boundaries.removeLast()
            }
            guard !boundaries.isEmpty else { return [] }
            return zip([0] + boundaries, boundaries + [audio.count]).map { $0..<$1 }
        }
    }

}
