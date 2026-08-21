@preconcurrency import AVFoundation
@preconcurrency import Speech
@preconcurrency import Vision
import CryptoKit
import PDFKit
import UIKit

@MainActor
final class SpeechInputService: ObservableObject {
    @Published private(set) var transcript = ""
    @Published private(set) var isRecording = false
    @Published var errorMessage: String?

    private let audioEngine = AVAudioEngine()
    /// 每次录音都按当前界面语言重新取识别器：写成 `let` 常量的话，用户切到
    /// 英文之后对着麦克风说英文，仍然会被中文识别器转成一串错字。
    private var recognizer: SFSpeechRecognizer? {
        SFSpeechRecognizer(
            locale: Locale(identifier: LocalizationStore.shared.current.speechLanguageTag)
        )
    }
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func toggle() async {
        if isRecording {
            stop()
            return
        }
        let speechAuthorized = await requestSpeechAuthorization()
        guard speechAuthorized else {
            errorMessage = L("svc.input.speechPermissionDenied")
            return
        }
        let microphoneAuthorized = await AVAudioApplication.requestRecordPermission()
        guard microphoneAuthorized else {
            errorMessage = L("svc.input.microphonePermissionDenied")
            return
        }
        start()
    }

    func stop() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        isRecording = false
        // 录音期间是独占的 .record 会话，不还回去别人的音乐就一直哑着。
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
    }

    private func start() {
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = L("svc.input.speechUnavailable")
            return
        }
        stop()
        transcript = ""
        errorMessage = nil

        // 必须先把会话切成可录音再去碰 inputNode。默认 category 是
        // .soloAmbient、呼吸引导用完还会留成 .playback，两者都不允许输入：
        // 这时 inputNode 的硬件格式是 sampleRate 0 / channelCount 0，
        // installTap 撞上 CoreAudio 的断言直接 abort——是闪退，不是抛错。
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = L("svc.input.microphoneStartFailed", error.localizedDescription)
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.request = request
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        // 会话设成功了硬件格式仍可能是空的（被通话、其他 app 占用麦克风）。
        // 断言级的崩溃不值得赌，这里自己拦一道。
        guard format.sampleRate > 0, format.channelCount > 0 else {
            errorMessage = L("svc.input.speechUnavailable")
            stop()
            return
        }
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) {
            buffer,
            _ in
            request.append(buffer)
        }

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                if let result {
                    self?.transcript = result.bestTranscription.formattedString
                    if result.isFinal {
                        self?.stop()
                    }
                }
                if error != nil {
                    self?.stop()
                }
            }
        }

        do {
            try audioEngine.start()
            isRecording = true
        } catch {
            errorMessage = L("svc.input.microphoneStartFailed", error.localizedDescription)
            stop()
        }
    }

    private func requestSpeechAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization {
                continuation.resume(returning: $0 == .authorized)
            }
        }
    }
}

struct RecognizedTextLine: Equatable, Sendable {
    let text: String
    let confidence: Float
}

enum OnDeviceTextRecognizer {
    static func recognize(_ image: UIImage) async throws -> String {
        try await recognizeLines(image).map(\.text).joined(separator: "\n")
    }

    /// 化验单要按行确认，所以除了文字还要把每行的识别置信度带出来——
    /// 低置信度的行在确认界面上要显眼，不能和文本层读出来的行一样待遇。
    static func recognizeLines(_ image: UIImage) async throws -> [RecognizedTextLine] {
        guard let cgImage = image.cgImage else { return [] }
        return try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let lines = (request.results as? [VNRecognizedTextObservation])?
                    .compactMap { observation -> RecognizedTextLine? in
                        guard let candidate = observation.topCandidates(1).first else {
                            return nil
                        }
                        return RecognizedTextLine(
                            text: candidate.string,
                            confidence: candidate.confidence
                        )
                    } ?? []
                continuation.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try VNImageRequestHandler(cgImage: cgImage).perform([request])
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

enum MedicalDocumentReadError: Error {
    case unreadable
    case encrypted
    case tooManySelectedScanPages
    case pageRenderFailed(Int)
}

struct MedicalDocumentInspection: Sendable {
    let textLines: [LabSourceLine]
    let pagesNeedingOCR: [Int]
    let sha256: String
}

/// 先吃文本层，扫描页交给用户挑。两个方法都只收 `Data`、不认识任何
/// AI provider——体检报告的解析路径从类型上就出不了这台设备。
enum MedicalDocumentReader {
    static func inspectPDF(_ data: Data) throws -> MedicalDocumentInspection {
        guard let document = PDFDocument(data: data) else {
            throw MedicalDocumentReadError.unreadable
        }
        guard !document.isEncrypted else {
            throw MedicalDocumentReadError.encrypted
        }
        var lines: [LabSourceLine] = []
        var pagesNeedingOCR: [Int] = []
        for index in 0..<document.pageCount {
            let pageNumber = index + 1
            guard let page = document.page(at: index) else {
                pagesNeedingOCR.append(pageNumber)
                continue
            }
            let text = page.string?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if text.isEmpty {
                pagesNeedingOCR.append(pageNumber)
            } else {
                lines.append(contentsOf: text.split(separator: "\n").map {
                    LabSourceLine(pageNumber: pageNumber, text: String($0), confidence: 1)
                })
            }
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return MedicalDocumentInspection(
            textLines: lines,
            pagesNeedingOCR: pagesNeedingOCR,
            sha256: digest
        )
    }

    static func ocrPDF(
        _ data: Data,
        selectedPages: Set<Int>
    ) async throws -> [LabSourceLine] {
        guard selectedPages.count <= 30 else {
            throw MedicalDocumentReadError.tooManySelectedScanPages
        }
        var output: [LabSourceLine] = []
        for pageNumber in selectedPages.sorted() {
            try Task.checkCancellation()
            let image: UIImage = try autoreleasepool {
                guard
                    let document = PDFDocument(data: data),
                    let page = document.page(at: pageNumber - 1)
                else {
                    throw MedicalDocumentReadError.pageRenderFailed(pageNumber)
                }
                let bounds = page.bounds(for: .mediaBox)
                let renderer = UIGraphicsImageRenderer(size: bounds.size)
                return renderer.image { context in
                    UIColor.white.setFill()
                    context.cgContext.fill(bounds)
                    context.cgContext.translateBy(x: 0, y: bounds.height)
                    context.cgContext.scaleBy(x: 1, y: -1)
                    page.draw(with: .mediaBox, to: context.cgContext)
                }
            }
            let recognized = try await OnDeviceTextRecognizer.recognizeLines(image)
            output.append(contentsOf: recognized.map {
                LabSourceLine(
                    pageNumber: pageNumber,
                    text: $0.text,
                    confidence: $0.confidence
                )
            })
        }
        return output
    }
}
