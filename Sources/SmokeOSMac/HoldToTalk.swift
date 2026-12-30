@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech
import SmokeOSCore

enum SpeechInputError: Error, LocalizedError, Sendable {
    case microphoneDenied
    case speechDenied
    case onDeviceUnavailable
    case whisperFailed(String)
    case emptyTranscript
    case engineFailed
    case recordingLimit

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Microphone access is required for dictation."
        case .speechDenied:
            return "Speech recognition permission is required for the on-device fallback."
        case .onDeviceUnavailable:
            return "On-device speech recognition is unavailable. smokeOS will not use cloud speech recognition."
        case .whisperFailed(let reason):
            return "Local whisper.cpp failed (\(reason))."
        case .emptyTranscript:
            return "No speech was recognized."
        case .engineFailed:
            return "The Mac microphone could not start."
        case .recordingLimit:
            return "Recording stopped at the \(Int(SmokeConfig.recordingMaxSeconds))-second limit."
        }
    }
}

struct TranscriptPreview: Equatable, Sendable {
    var text: String
    var engine: String
}

@MainActor
protocol VoiceRecorder: AnyObject {
    var engineName: String { get }
    func start() async throws
    func finish() async throws -> TranscriptPreview
    func cancel()
}

/// Mac microphone capture. Prefers whisper.cpp, then Apple on-device Speech. Never uses cloud recognition.
@MainActor
final class HoldToTalk: NSObject, SFSpeechRecognizerDelegate, VoiceRecorder {
    private let audioEngine = AVAudioEngine()
    private var appleRequest: SFSpeechAudioBufferRecognitionRequest?
    private var appleTask: SFSpeechRecognitionTask?
    private var appleRecognizer: SFSpeechRecognizer?
    private let sampleSink = SampleSink()
    private var speechSink: SpeechRequestSink?
    private var recordingForWhisper = false
    private var latestAppleText = ""
    private var cancelled = false

    var isListening = false
    var previewText = ""
    var engineName = ""

    func start() async throws {
        cancelled = false
        stopEngine()
        previewText = ""
        latestAppleText = ""
        sampleSink.reset()

        let mic = await requestMicrophone()
        guard !cancelled else { throw CancellationError() }
        guard mic else { throw SpeechInputError.microphoneDenied }

        if WhisperLocator.find() != nil {
            recordingForWhisper = true
            engineName = "whisper.cpp"
            try startEngine(whisperMode: true)
            isListening = true
            return
        }

        let speech = await requestSpeech()
        guard !cancelled else { throw CancellationError() }
        guard speech else { throw SpeechInputError.speechDenied }
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
            throw SpeechInputError.onDeviceUnavailable
        }
        recognizer.delegate = self
        appleRecognizer = recognizer
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        appleRequest = request
        speechSink = SpeechRequestSink(request)
        recordingForWhisper = false
        engineName = "Apple on-device Speech"
        try startEngine(whisperMode: false)
        appleTask = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, _ in
            let text = result?.bestTranscription.formattedString
            Task { @MainActor in
                guard let text else { return }
                self?.latestAppleText = text
                self?.previewText = text
            }
        }
        isListening = true
    }

    func finish() async throws -> TranscriptPreview {
        isListening = false
        if recordingForWhisper {
            stopEngine()
            guard let whisper = WhisperLocator.find() else {
                throw SpeechInputError.whisperFailed("binary disappeared")
            }
            let samples = sampleSink.snapshot()
            let wav = try WAVWriter.writeTempWAV(samples: samples, sampleRate: 16_000)
            defer { try? FileManager.default.removeItem(at: wav) }
            let binary = whisper.binary
            let model = whisper.model
            let text = try await Task.detached {
                try WhisperLocator.transcribe(binary: binary, model: model, wav: wav)
            }.value
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw SpeechInputError.emptyTranscript }
            previewText = trimmed
            return TranscriptPreview(text: trimmed, engine: "whisper.cpp")
        }

        appleRequest?.endAudio()
        stopEngine()
        try await Task.sleep(nanoseconds: 400_000_000)
        appleTask?.cancel()
        appleTask = nil
        let trimmed = latestAppleText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SpeechInputError.emptyTranscript }
        previewText = trimmed
        return TranscriptPreview(text: trimmed, engine: "Apple on-device Speech")
    }

    func cancel() {
        cancelled = true
        isListening = false
        appleTask?.cancel()
        appleTask = nil
        stopEngine()
        previewText = ""
    }

    private func startEngine(whisperMode: Bool) throws {
        let input = audioEngine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else { throw SpeechInputError.engineFailed }

        input.removeTap(onBus: 0)
        if whisperMode {
            input.installTap(
                onBus: 0,
                bufferSize: 1024,
                format: inputFormat,
                block: Self.makeWhisperTap(sampleRate: inputFormat.sampleRate, sink: sampleSink)
            )
        } else if let speechSink {
            input.installTap(
                onBus: 0,
                bufferSize: 1024,
                format: inputFormat,
                block: Self.makeSpeechTap(sink: speechSink)
            )
        } else {
            throw SpeechInputError.engineFailed
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            throw SpeechInputError.engineFailed
        }
    }

    private func stopEngine() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        appleRequest = nil
        speechSink = nil
    }

    private func requestMicrophone() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { @Sendable granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private func requestSpeech() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    /// Built off the main actor so the realtime tap does not inherit MainActor isolation.
    nonisolated private static func makeWhisperTap(
        sampleRate: Double,
        sink: SampleSink
    ) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { @Sendable buffer, _ in
            let converted = AudioConvert.toMono16k(buffer: buffer, sourceRate: sampleRate, targetRate: 16_000)
            sink.append(converted)
        }
    }

    nonisolated private static func makeSpeechTap(
        sink: SpeechRequestSink
    ) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { @Sendable buffer, _ in
            sink.append(buffer)
        }
    }
}

/// Lock-protected sample store filled from the realtime audio thread.
final class SampleSink: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []

    func reset() {
        lock.withLock {
            samples.removeAll(keepingCapacity: true)
        }
    }

    func append(_ chunk: [Float]) {
        lock.withLock {
            let limit = Int(SmokeConfig.recordingMaxSeconds * 16_000)
            guard samples.count < limit else { return }
            let remaining = limit - samples.count
            samples.append(contentsOf: chunk.prefix(remaining))
        }
    }

    func snapshot() -> [Float] {
        lock.withLock { samples }
    }
}

/// Forwards audio buffers to Apple's on-device speech request from the tap thread.
final class SpeechRequestSink: @unchecked Sendable {
    private let request: SFSpeechAudioBufferRecognitionRequest

    init(_ request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
    }
}

enum WhisperLocator {
    struct Installation: Sendable {
        var binary: URL
        var model: URL
    }

    static func find() -> Installation? {
        let binaries = [
            "/opt/homebrew/bin/whisper-cli",
            "/usr/local/bin/whisper-cli",
            "/opt/homebrew/bin/whisper-cpp",
            "/usr/local/bin/whisper-cpp",
            "/opt/homebrew/bin/whisper",
        ].map(URL.init(fileURLWithPath:))
        guard let binary = binaries.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            return nil
        }
        let modelDirs = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/whisper"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/smokeOS/whisper"),
            URL(fileURLWithPath: "/opt/homebrew/share/whisper-cpp"),
            URL(fileURLWithPath: "/usr/local/share/whisper-cpp"),
        ]
        for directory in modelDirs {
            if let model = firstModel(in: directory) {
                return Installation(binary: binary, model: model)
            }
        }
        return nil
    }

    static func transcribe(binary: URL, model: URL, wav: URL) throws -> String {
        let process = Process()
        process.executableURL = binary
        process.arguments = ["-m", model.path, "-f", wav.path, "-nt", "-np"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw SpeechInputError.whisperFailed("could not launch")
        }
        let limit = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: limit)
        defer { limit.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 {
            throw SpeechInputError.whisperFailed("exit \(process.terminationStatus)")
        }
        return text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[") }
            .joined(separator: " ")
    }

    private static func firstModel(in directory: URL) -> URL? {
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return nil
        }
        return items.first { $0.pathExtension == "bin" && $0.lastPathComponent.contains("ggml") }
            ?? items.first { $0.pathExtension == "bin" }
    }
}

enum AudioConvert {
    static func toMono16k(buffer: AVAudioPCMBuffer, sourceRate: Double, targetRate: Double) -> [Float] {
        guard let channel = buffer.floatChannelData?[0] else { return [] }
        let frameCount = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        var mono = [Float](repeating: 0, count: frameCount)
        if channels <= 1 {
            for i in 0..<frameCount {
                mono[i] = channel[i]
            }
        } else {
            for i in 0..<frameCount {
                var sum: Float = 0
                for c in 0..<channels {
                    sum += buffer.floatChannelData![c][i]
                }
                mono[i] = sum / Float(channels)
            }
        }
        if abs(sourceRate - targetRate) < 1 {
            return mono
        }
        let ratio = sourceRate / targetRate
        let outCount = Int(Double(frameCount) / ratio)
        var output = [Float](repeating: 0, count: max(outCount, 0))
        for i in 0..<output.count {
            let src = Double(i) * ratio
            let left = Int(src)
            let right = min(left + 1, frameCount - 1)
            let frac = Float(src - Double(left))
            if left < frameCount {
                output[i] = mono[left] * (1 - frac) + mono[right] * frac
            }
        }
        return output
    }
}

enum WAVWriter {
    static func writeTempWAV(samples: [Float], sampleRate: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("smokeos-\(UUID().uuidString).wav")
        try data(samples: samples, sampleRate: sampleRate).write(to: url, options: .atomic)
        return url
    }

    static func data(samples: [Float], sampleRate: Int) -> Data {
        var data = Data()
        let byteRate = sampleRate * 2
        let dataSize = samples.count * 2
        func appendASCII(_ string: String) { data.append(contentsOf: string.utf8) }
        func appendUInt16(_ value: UInt16) {
            var v = value.littleEndian
            data.append(Data(bytes: &v, count: 2))
        }
        func appendUInt32(_ value: UInt32) {
            var v = value.littleEndian
            data.append(Data(bytes: &v, count: 4))
        }
        appendASCII("RIFF")
        appendUInt32(UInt32(36 + dataSize))
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendUInt32(16)
        appendUInt16(1)
        appendUInt16(1)
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(byteRate))
        appendUInt16(2)
        appendUInt16(16)
        appendASCII("data")
        appendUInt32(UInt32(dataSize))
        for sample in samples {
            let clipped = max(-1, min(1, sample))
            var value = Int16(clipped * 32767).littleEndian
            data.append(Data(bytes: &value, count: 2))
        }
        return data
    }
}

/// Recognize the clock's validated file without starting the Mac microphone.
@MainActor
final class ClockTranscriber {
    private var task: SFSpeechRecognitionTask?
    private var pending: CheckedContinuation<String, Error>?

    func transcribe(_ audio: Data) async throws -> TranscriptPreview {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("smokeOS-\(UUID()).wav")
        guard FileManager.default.createFile(atPath: url.path, contents: audio,
                                             attributes: [.posixPermissions: 0o600]) else {
            throw SpeechInputError.engineFailed
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let text: String
        let engine: String
        if let whisper = WhisperLocator.find() {
            engine = "TC002 · whisper.cpp"
            text = try await Task.detached {
                try WhisperLocator.transcribe(binary: whisper.binary, model: whisper.model, wav: url)
            }.value
        } else {
            let allowed = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { @Sendable status in
                    continuation.resume(returning: status == .authorized)
                }
            }
            guard allowed else { throw SpeechInputError.speechDenied }
            guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
                throw SpeechInputError.onDeviceUnavailable
            }
            engine = "TC002 · Apple on-device Speech"
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            let timeout = Task {
                try await Task.sleep(for: .seconds(45))
                finish(nil)
            }
            defer { timeout.cancel(); task?.cancel(); task = nil }
            text = try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
                    guard result?.isFinal == true || error != nil else { return }
                    let value = error == nil ? result?.bestTranscription.formattedString : nil
                    Task { @MainActor in self?.finish(value) }
                }
            }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SpeechInputError.emptyTranscript }
        return TranscriptPreview(text: trimmed, engine: engine)
    }

    private func finish(_ value: String?) {
        guard let pending else { return }
        self.pending = nil
        if let value { pending.resume(returning: value) }
        else { pending.resume(throwing: SpeechInputError.emptyTranscript) }
    }
}
