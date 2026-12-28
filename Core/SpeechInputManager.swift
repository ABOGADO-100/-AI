import AVFoundation
import Foundation
import Speech

@MainActor
final class SpeechInputManager: NSObject, ObservableObject {
    @Published var isListening = false
    @Published var transcript = ""
    @Published var errorMessage: String?
    @Published private(set) var permissionsGranted = false
    @Published private(set) var isFinalizingSpeakerAnalysis = false
    @Published private(set) var sessionSpeakerRecognition: SpeakerRecognition?
    @Published private(set) var speakerRecognitionStatus = "話者確認はマイク入力中だけ行います。"

    var completedSpeakerWindowCount: Int { speakerWindowResults.count }

    var nonAdministratorSpeakerWindowCount: Int {
        speakerWindowResults.filter { $0 != .administrator }.count
    }

    var distinctRegisteredSpeakerCount: Int { detectedParticipantLabels.count }

    private let audioEngine = AVAudioEngine()
    private var recognitionTask: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var speakerWindowHandler: (@MainActor ([Float], Double) -> SpeakerRecognition)?
    private var speakerWindowCollector: VoiceWindowCollector?
    private var pendingSpeakerAnalysisCollector: VoiceWindowCollector?
    private var inputTapInstalled = false
    private var audioSessionActivated = false
    private var speakerSessionID: UUID?
    private let silenceDetector = SpeechSilenceDetector()
    private var onSilenceDetected: (@MainActor () -> Void)?
    private var speakerWindowResults: [SpeakerRecognition] = []
    private var detectedParticipantLabels: [String: String] = [:]
    private var sawUnknownSpeakerWindow = false
    private var sawAmbiguousSpeakerWindow = false

    // Longer windows reduce accidental matches from brief background sounds.
    private let speakerWindowDuration: TimeInterval = 2.5
    private let maximumStoredWindows = 20

    override init() {
        super.init()
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ja-JP"))
    }

    func requestPermissions() async -> Bool {
        permissionsGranted = false
        let speechAuthorized = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }

        guard speechAuthorized else {
            errorMessage = "音声認識の許可が必要です。iPhoneの設定でSTLAの音声認識を有効にしてください。"
            return false
        }

        let microphoneAuthorized = await AVAudioApplication.requestRecordPermission()
        guard microphoneAuthorized else {
            errorMessage = "マイクの許可が必要です。iPhoneの設定でSTLAのマイクを有効にしてください。"
            return false
        }

        permissionsGranted = true
        errorMessage = nil
        return true
    }

    func startListening(
        onSpeakerWindow: @escaping @MainActor ([Float], Double) -> SpeakerRecognition,
        onSilenceDetected: @escaping @MainActor () -> Void = {}
    ) {
        guard !isListening else { return }
        guard permissionsGranted else {
            errorMessage = "音声入力の許可がまだありません。設定を確認してください。"
            return
        }
        guard !isFinalizingSpeakerAnalysis else {
            errorMessage = "話者確認を整理しています。少し待ってからもう一度お試しください。"
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "音声認識を利用できません。"
            return
        }

        recognitionTask?.cancel()
        recognitionTask = nil
        transcript = ""
        errorMessage = nil
        speakerWindowHandler = onSpeakerWindow
        self.onSilenceDetected = onSilenceDetected
        silenceDetector.reset()
        speakerWindowResults = []
        detectedParticipantLabels.removeAll(keepingCapacity: false)
        sawUnknownSpeakerWindow = false
        sawAmbiguousSpeakerWindow = false
        sessionSpeakerRecognition = .ambiguous
        speakerRecognitionStatus = "録音中：声の特徴を端末内で短い区間ごとに確認しています。"
        let sessionID = UUID()
        speakerSessionID = sessionID

        let audioSession = AVAudioSession.sharedInstance()

        do {
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
            audioSessionActivated = true

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true

            let inputNode = audioEngine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            guard recordingFormat.sampleRate > 0 else {
                throw NSError(
                    domain: "STLASpeechInput",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "マイクの音声形式を取得できませんでした。"]
                )
            }

            let sampleRate = recordingFormat.sampleRate
            let collector = VoiceWindowCollector(
                windowSize: max(16_000, Int(sampleRate * speakerWindowDuration))
            )
            speakerWindowCollector = collector

            inputNode.removeTap(onBus: 0)
            let silenceDetector = self.silenceDetector
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
                request.append(buffer)

                guard let channel = buffer.floatChannelData?[0] else { return }
                let count = Int(buffer.frameLength)
                let samples = Array(UnsafeBufferPointer(start: channel, count: count))
                let windows = collector.append(samples)

                if silenceDetector.consume(samples) {
                    Task { @MainActor [weak self] in
                        guard let self,
                              self.speakerSessionID == sessionID,
                              self.isListening else { return }
                        if self.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.silenceDetector.rearm()
                        } else {
                            self.onSilenceDetected?()
                        }
                    }
                }

                for window in windows {
                    Task { @MainActor [weak self, window, collector] in
                        defer { collector.markWindowProcessed() }
                        guard let self, self.speakerSessionID == sessionID else { return }
                        self.recordSpeakerWindow(window, sampleRate: sampleRate)
                    }
                }
            }

            inputTapInstalled = true
            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.speakerSessionID == sessionID, self.isListening else { return }

                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                    }
                    if error != nil {
                        self.errorMessage = "音声認識が中断されました。"
                        self.stopListening()
                    }
                }
            }

            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
        } catch {
            errorMessage = error.localizedDescription
            isListening = false
            stopAudioCapture()
            speakerSessionID = nil
            speakerWindowCollector?.clear()
            speakerWindowCollector = nil
            speakerWindowHandler = nil
            onSilenceDetected = nil
            silenceDetector.reset()
            speakerWindowResults.removeAll(keepingCapacity: false)
            detectedParticipantLabels.removeAll(keepingCapacity: false)
            sawUnknownSpeakerWindow = false
            sawAmbiguousSpeakerWindow = false
            sessionSpeakerRecognition = .ambiguous
        }
    }

    func stopListening() {
        isListening = false
        onSilenceDetected = nil
        stopAudioCapture()

        // Discard any incomplete sample window. Only complete windows are used
        // for recognition so short or mixed speech is treated conservatively.
        let stoppedCollector = speakerWindowCollector
        stoppedCollector?.seal()
        let pendingWindows = stoppedCollector?.pendingWindowCount ?? 0
        pendingSpeakerAnalysisCollector = pendingWindows > 0 ? stoppedCollector : nil
        speakerWindowCollector = nil
        isFinalizingSpeakerAnalysis = pendingWindows > 0

        // Keep the handler and session identifier until queued complete windows
        // have finished their local classification.
        updateSpeakerRecognitionSummary()
    }

    /// Waits for all complete speaker windows from the stopped session.
    /// If classification does not settle promptly, the session stays untrusted.
    func waitForSpeakerAnalysisToFinish() async {
        guard let collector = pendingSpeakerAnalysisCollector else {
            isFinalizingSpeakerAnalysis = false
            return
        }
        let sessionID = speakerSessionID

        let deadline = Date().addingTimeInterval(3)
        while collector.pendingWindowCount > 0 && Date() < deadline && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        guard speakerSessionID == sessionID else { return }

        if collector.pendingWindowCount > 0 || Task.isCancelled {
            // Invalidate every queued window so a late result cannot upgrade
            // this timed-out session from ambiguous to a recognized speaker.
            speakerSessionID = nil
            speakerWindowHandler = nil
            speakerWindowResults.removeAll(keepingCapacity: false)
            detectedParticipantLabels.removeAll(keepingCapacity: false)
            sawUnknownSpeakerWindow = false
            sawAmbiguousSpeakerWindow = false
            sessionSpeakerRecognition = .ambiguous
            speakerRecognitionStatus = "話者確認が完了しなかったため、第三者として扱います。"
        } else {
            updateSpeakerRecognitionSummary()
        }

        if pendingSpeakerAnalysisCollector === collector {
            pendingSpeakerAnalysisCollector = nil
        }
        isFinalizingSpeakerAnalysis = false
    }

    private func stopAudioCapture() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if inputTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            inputTapInstalled = false
        }
        recognitionTask?.cancel()
        recognitionTask = nil
        if audioSessionActivated {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioSessionActivated = false
        }
    }

    /// Discards in-flight speech and transcript data when the conversation
    /// changes identity scope. Queued recognition windows are invalidated.
    func discardCurrentSession() {
        stopListening()
        speakerSessionID = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        speakerWindowCollector?.clear()
        speakerWindowCollector = nil
        pendingSpeakerAnalysisCollector = nil
        isFinalizingSpeakerAnalysis = false
        speakerWindowHandler = nil
        onSilenceDetected = nil
        silenceDetector.reset()
        speakerWindowResults.removeAll(keepingCapacity: false)
        detectedParticipantLabels.removeAll(keepingCapacity: false)
        sawUnknownSpeakerWindow = false
        sawAmbiguousSpeakerWindow = false
        transcript = ""
        sessionSpeakerRecognition = nil
        speakerRecognitionStatus = "話者確認はマイク入力中だけ行います。"
        errorMessage = nil
    }

    private func recordSpeakerWindow(_ samples: [Float], sampleRate: Double) {
        guard let speakerWindowHandler else { return }
        let result = speakerWindowHandler(samples, sampleRate)
        switch result {
        case .administrator:
            detectedParticipantLabels["administrator"] = "管理者"
        case .knownPerson(let person):
            detectedParticipantLabels[person.id.uuidString] =
                "(person.displayName)（(person.relationship.displayName)）"
        case .unknown:
            sawUnknownSpeakerWindow = true
        case .ambiguous:
            sawAmbiguousSpeakerWindow = true
        }
        speakerWindowResults.append(result)

        if speakerWindowResults.count > maximumStoredWindows {
            speakerWindowResults.removeFirst(speakerWindowResults.count - maximumStoredWindows)
        }

        updateSpeakerRecognitionSummary()
    }

    private func updateSpeakerRecognitionSummary() {
        guard !speakerWindowResults.isEmpty else {
            sessionSpeakerRecognition = .ambiguous
            speakerRecognitionStatus = "十分な音声区間を取得できませんでした。第三者として扱います。"
            return
        }

        let participants = detectedParticipantLabels.values.sorted()
        if participants.count > 1 {
            let participantList = participants.joined(separator: "・")
            sessionSpeakerRecognition = .ambiguous
            speakerRecognitionStatus = "複数の登録者の声を検出しました（\(participantList)）。発言者と文章の対応は未確定のため、会話全体を第三者として扱います。"
            return
        }

        if sawAmbiguousSpeakerWindow || (sawUnknownSpeakerWindow && !participants.isEmpty) {
            sessionSpeakerRecognition = .ambiguous
            speakerRecognitionStatus = "声が混在しているか、一部の区間を判定できませんでした。第三者として扱います。"
            return
        }

        if participants.isEmpty && sawUnknownSpeakerWindow {
            sessionSpeakerRecognition = .unknown
            speakerRecognitionStatus = "登録済みの声とは一致しません。第三者として扱います。"
            return
        }

        guard speakerWindowResults.count >= 2,
              let first = speakerWindowResults.first,
              first != .unknown,
              first != .ambiguous,
              speakerWindowResults.allSatisfy({ $0 == first }) else {
            sessionSpeakerRecognition = .ambiguous
            speakerRecognitionStatus = "声の一致を複数区間で確認できませんでした。第三者として扱います。"
            return
        }

        sessionSpeakerRecognition = first
        switch first {
        case .administrator:
            speakerRecognitionStatus = "複数区間で管理者の声と一致する候補を確認しました。"
        case .knownPerson(let person):
            speakerRecognitionStatus = "\(person.displayName)さん（\(person.relationship.displayName)）の声と複数区間で一致する候補を確認しました。"
        case .unknown, .ambiguous:
            speakerRecognitionStatus = "第三者として扱います。"
        }
    }
}

/// Detects a one-second quiet interval after speech using short RMS windows.
/// Audio samples are processed in memory only; no recording is persisted.
private final class SpeechSilenceDetector: @unchecked Sendable {
    private let lock = NSLock()
    private var hasDetectedSpeech = false
    private var lastSpeechTime: TimeInterval = 0
    private var didTrigger = false
    private let speechThreshold: Float = 0.012

    func reset() {
        lock.withLock {
            hasDetectedSpeech = false
            lastSpeechTime = 0
            didTrigger = false
        }
    }

    func rearm() {
        lock.withLock {
            didTrigger = false
            lastSpeechTime = ProcessInfo.processInfo.systemUptime
        }
    }

    func consume(_ samples: [Float]) -> Bool {
        guard !samples.isEmpty else { return false }
        let meanSquare = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        let rms = sqrt(meanSquare)
        let now = ProcessInfo.processInfo.systemUptime

        return lock.withLock {
            if rms >= speechThreshold {
                hasDetectedSpeech = true
                lastSpeechTime = now
                didTrigger = false
                return false
            }

            guard hasDetectedSpeech,
                  !didTrigger,
                  now - lastSpeechTime >= 1.0 else { return false }
            didTrigger = true
            return true
        }
    }
}

/// A bounded in-memory accumulator for short audio windows.
/// It is cleared when the user stops speech input and is never persisted.
private final class VoiceWindowCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var pendingSamples: [Float] = []
    private var pendingWindowCountStorage = 0
    private var isSealed = false
    private let windowSize: Int

    init(windowSize: Int) {
        self.windowSize = windowSize
    }

    var pendingWindowCount: Int {
        lock.withLock { pendingWindowCountStorage }
    }

    func append(_ samples: [Float]) -> [[Float]] {
        lock.withLock {
            guard !isSealed else { return [] }
            pendingSamples.append(contentsOf: samples)
            var windows: [[Float]] = []

            while pendingSamples.count >= windowSize {
                windows.append(Array(pendingSamples.prefix(windowSize)))
                pendingSamples.removeFirst(windowSize)
            }

            pendingWindowCountStorage += windows.count
            return windows
        }
    }

    func markWindowProcessed() {
        lock.withLock {
            pendingWindowCountStorage = max(0, pendingWindowCountStorage - 1)
        }
    }

    func seal() {
        lock.withLock {
            isSealed = true
            pendingSamples.removeAll(keepingCapacity: false)
        }
    }

    func clear() {
        seal()
    }
}
