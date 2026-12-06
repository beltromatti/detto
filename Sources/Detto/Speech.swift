import Accelerate
import AVFoundation
import CoreML
import FluidAudio
import Foundation
import OSLog

actor Speech {
    private let directory: URL
    private var opening: Task<AsrManager, Error>?

    init(directory: URL) { self.directory = directory }

    func prepare() async throws {
        _ = try await manager()
    }

    private func manager() async throws -> AsrManager {
        if let opening { return try await opening.value }
        let load = Task.detached(priority: .userInitiated) { [directory] in
            AppLogger.minimumLevel = .error
            AppLogger.mirrorsToConsole = false
            ModelHub.offlineMode = true
            let models = try Self.loadBundledModels(from: directory)
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            // Run one prediction up front so the first real dictation uses warmed graphs.
            var decoder = try TdtDecoderState()
            _ = try? await manager.transcribe([Float](repeating: 0, count: 16_000), decoderState: &decoder)
            return manager
        }
        opening = load
        do {
            return try await load.value
        } catch {
            opening = nil
            throw error
        }
    }

    private static func loadBundledModels(from directory: URL) throws -> AsrModels {
        func model(_ name: String, on computeUnits: MLComputeUnits) throws -> MLModel {
            let config = MLModelConfiguration()
            config.computeUnits = computeUnits
            config.allowLowPrecisionAccumulationOnGPU = true
            return try MLModel(contentsOf: directory.appending(path: name + ".mlmodelc"), configuration: config)
        }
        let encoder: MLModel
        do {
            encoder = try model("Encoder", on: .cpuAndNeuralEngine)
        } catch {
            encoder = try model("Encoder", on: .cpuAndGPU)
        }
        let vocabulary = try JSONDecoder().decode([Int: String].self,
            from: Data(contentsOf: directory.appending(path: "parakeet_v3_vocab.json")))
        return try AsrModels(encoder: encoder, preprocessor: model("Preprocessor", on: .cpuOnly),
                             decoder: model("Decoder", on: .cpuAndNeuralEngine),
                             joint: model("JointDecisionv3", on: .cpuAndNeuralEngine),
                             configuration: AsrModels.defaultConfiguration(), vocabulary: vocabulary, version: .ultra)
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        try await recognize(samples).text
    }

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        try await transcribe(audio.recognitionSamples)
    }

    func recognize(_ samples: [Float]) async throws -> ASRResult {
        let engine = try await manager()
        let regions = SpeechSegments.ranges(in: samples)
        if !regions.isEmpty {
            do {
                if let switched = try await recognizeLanguageSwitches(samples, in: regions, using: engine) {
                    return switched
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A failed probe must not block the ordinary decoding path.
            }
        }
        return try await Self.decode(samples, using: engine)
    }

    private static func decode(_ samples: [Float], using engine: AsrManager) async throws -> ASRResult {
        try Task.checkCancellation()
        var decoder = try TdtDecoderState()
        // A non-nil hint filters token scripts. Each window must remain independent of UI locale.
        return try await engine.transcribe(samples, decoderState: &decoder, language: nil)
    }

    private func recognizeLanguageSwitches(
        _ samples: [Float], in regions: [Range<Int>], using engine: AsrManager
    ) async throws -> ASRResult? {
        var segments: [(region: Range<Int>, result: ASRResult)] = []
        for region in regions {
            let result = try await Self.decode(Array(samples[region]), using: engine)
            guard !result.text.isEmpty else { return nil }
            segments.append((region, result))
        }
        let languages = Set(segments.compactMap { SpeechLanguages.confidentLanguage(in: $0.result.text) })
        guard languages.count > 1 else { return nil }

        let timings = segments.flatMap { region, result in
            let offset = Double(region.lowerBound) / 16_000
            return (result.tokenTimings ?? []).map {
                TokenTiming(token: $0.token, tokenId: $0.tokenId, startTime: $0.startTime + offset,
                            endTime: $0.endTime + offset, confidence: $0.confidence)
            }
        }
        return ASRResult(text: segments.map { $0.result.text }.joined(separator: " "),
                         confidence: segments.reduce(0) { $0 + $1.result.confidence } / Float(segments.count),
                         duration: Double(samples.count) / 16_000,
                         processingTime: segments.reduce(0) { $0 + $1.result.processingTime },
                         tokenTimings: timings)
    }

    func transcribe(file: URL) async throws -> String {
        let audioFile = try AVAudioFile(forReading: file)
        if Double(audioFile.length) / audioFile.processingFormat.sampleRate <= 90 {
            return try await transcribe(AudioConverter().resampleAudioFile(file))
        }
        let engine = try await manager()
        var decoder = try TdtDecoderState()
        return try await engine.transcribe(file, decoderState: &decoder, language: nil).text
    }

}

struct CapturedAudio: Sendable {
    let samples: [Float]
    let voicedFrames: Int
    let voicedRange: Range<Int>?

    var hasSpeech: Bool { samples.count >= 3_200 && voicedFrames >= 2 }

    var recognitionSamples: [Float] {
        guard let voicedRange, voicedRange.upperBound <= samples.count else { return samples }
        let start = max(0, voicedRange.lowerBound - 5_120)
        let end = min(samples.count, voicedRange.upperBound + 7_680)
        // Keep the entire utterance, including any pauses between its first and last voiced frames.
        return start == 0 && end == samples.count ? samples : Array(samples[start..<end])
    }
}

enum RecorderError: LocalizedError {
    case invalidInput
    var errorDescription: String? { L10n.tr("error.audioInput") }
}

@MainActor
final class Recorder {
    private var engine: AVAudioEngine?
    private var capture: CaptureBuffer?

    func start(onInputLost: @escaping @MainActor () -> Void) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let capture = CaptureBuffer(input: format) else { throw RecorderError.invalidInput }
        input.installTap(onBus: 0, bufferSize: 1_024, format: format, block: capture.tap())
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.capture = capture
        self.engine = engine
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { _ in
            Task { @MainActor in onInputLost() }
        }
    }

    private var configurationObserver: NSObjectProtocol?

    func stop() -> CapturedAudio? {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
            self.configurationObserver = nil
        }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        let result = capture?.finish()
        capture = nil
        return result
    }

    var meter: AudioMeter { capture?.meterSnapshot ?? AudioMeter() }
    func samples(in range: Range<Int>) -> [Float] { capture?.snapshot(in: range) ?? [] }
}

struct AudioMeter {
    var count = 0
    var voiceAt = 0
    var voicedFrames = 0
    var level = 0.0

    var silence: TimeInterval { Double(count - voiceAt) / 16_000 }
}


private final class CaptureBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AVAudioConverter
    private let output: AVAudioFormat
    private var samples: [Float] = []
    private var voicedFrames = 0
    private var meter: Double = 0
    private var firstVoiceSample: Int?
    private var lastVoiceSample = 0
    private var outputBuffer: AVAudioPCMBuffer?

    init?(input: AVAudioFormat) {
        guard let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        self.output = output
        self.converter = converter
        samples.reserveCapacity(160_000)
    }

    func tap() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in append(buffer) }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate) + 32)
            guard let converted = reusableOutput(capacity: capacity) else { return }
            // AVAudioConverter invokes this input block synchronously.
            let chunk = ConverterInput(buffer)
            let status = converter.convert(to: converted, error: nil) { _, flag in
                chunk.next(flag)
            }
            let count = Int(converted.frameLength)
            guard status != .error, count > 0, let data = converted.floatChannelData?[0] else { return }
            let values = UnsafeBufferPointer(start: data, count: count)
            samples.append(contentsOf: values)
            var rms: Float = 0
            vDSP_rmsqv(data, 1, &rms, vDSP_Length(count))
            if rms > 0.003 {
                if firstVoiceSample == nil { firstVoiceSample = samples.count - count }
                voicedFrames += 1
                lastVoiceSample = samples.count
            }
            meter = max(min(1, Double(rms) * 12), meter * 0.78)
        }
    }

    private func reusableOutput(capacity: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        if let outputBuffer, outputBuffer.frameCapacity >= capacity {
            outputBuffer.frameLength = 0
            return outputBuffer
        }
        let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity)
        outputBuffer = buffer
        return buffer
    }

    func finish() -> CapturedAudio {
        lock.withLock {
            let voicedRange = firstVoiceSample.map { $0..<lastVoiceSample }
            return CapturedAudio(samples: samples, voicedFrames: voicedFrames, voicedRange: voicedRange)
        }
    }

    var meterSnapshot: AudioMeter {
        lock.withLock { AudioMeter(count: samples.count, voiceAt: lastVoiceSample, voicedFrames: voicedFrames, level: meter) }
    }

    func snapshot(in range: Range<Int>) -> [Float] {
        lock.withLock {
            guard range.upperBound <= samples.count else { return [] }
            return Array(samples[range])
        }
    }
}

// The converter pulls input synchronously within one tap callback.
private final class ConverterInput: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioPCMBuffer? {
        guard let buffer else {
            status.pointee = .noDataNow
            return nil
        }
        self.buffer = nil
        status.pointee = .haveData
        return buffer
    }
}
