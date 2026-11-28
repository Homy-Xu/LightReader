import AppKit
import AVFoundation
import Combine
import NaturalLanguage

enum Pair: String {
    case enzh, zhen
    var source: String { self == .enzh ? "英语" : "中文" }
    var target: String { self == .enzh ? "简体中文" : "英语" }

    static func detect(_ text: String) -> Pair {
        if !text.unicodeScalars.contains(where: { $0.properties.isIdeographic }) { return .enzh }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .simplifiedChinese, .traditionalChinese]
        recognizer.processString(String(text.prefix(1200)))
        return recognizer.dominantLanguage == .english ? .enzh : .zhen
    }
}

// The engine is confined to one operation at a time. New input drops queued
// work. Long selections yield between chunks so typing takes precedence.
final class TranslationQueue {
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "LightReader.offline"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInitiated
        return q
    }()
    private var engine: LocalEngine?
    func cancel() { queue.cancelAllOperations() }

    static func chunks(_ text: String) -> [String] {
        if text.count <= 320 { return [text] }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var chunks: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            var tail = text[range]
            while tail.count > 480 {
                let limit = tail.index(tail.startIndex, offsetBy: 480)
                let stop = tail[..<limit].lastIndex(where: { $0.isWhitespace })
                let end = stop.map { tail.index(after: $0) } ?? limit
                chunks.append(String(tail[..<end]))
                tail = tail[end...]
            }
            if !tail.isEmpty { chunks.append(String(tail)) }
            return true
        }
        return chunks.isEmpty ? [text] : chunks
    }

    func submit(_ text: String, pair: Pair, done: @escaping (Result<String, Error>) -> Void) {
        cancel()
        let job = BlockOperation()
        job.addExecutionBlock { [weak self, weak job] in
            guard let self, let job, !job.isCancelled else { return }
            let result = Result { () throws -> String in
                if self.engine == nil {
                    guard let dir = Bundle.main.resourceURL else { throw InterpreterError(detail: "找不到模型目录。") }
                    self.engine = try LocalEngine(resources: dir.appendingPathComponent("Engine"))
                }
                var lines = [String]()
                for paragraph in text.components(separatedBy: .newlines) {
                    var parts = [String]()
                    for chunk in Self.chunks(paragraph) where !chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if job.isCancelled { throw CancellationError() }
                        parts.append(try self.engine!.translate(chunk, pair: pair.rawValue).trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    lines.append(parts.joined(separator: pair == .enzh ? "" : " "))
                }
                return lines.joined(separator: "\n")
            }
            if case .failure = result, !job.isCancelled { engine = nil }
            if !job.isCancelled { DispatchQueue.main.async { done(result) } }
        }
        queue.addOperation(job)
    }
}

final class Reader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var input = ""
    @Published private(set) var output = ""
    @Published private(set) var pair = Pair.enzh
    @Published private(set) var busy = false
    @Published var note = ""
    @Published var trusted = AXIsProcessTrusted()
    @Published private(set) var speaking = false
    @Published var editorVersion = 0
    @Published var copied = false
    private let speech = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    private let translator = TranslationQueue()
    private var pending: DispatchWorkItem?
    private var revision = 0
    private var forced: Pair?
    var editor: NSTextView?
    var autoRead: Bool {
        get { UserDefaults.standard.object(forKey: "selectionVoice") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "selectionVoice") }
    }

    override init() {
        super.init()
        speech.delegate = self
    }

    func setInput(_ text: String, fromEditor: Bool = false, selection: Bool = false, forceVoice: Bool = false) {
        pending?.cancel()
        translator.cancel()
        revision &+= 1
        let ticket = revision
        if !fromEditor {
            forced = nil
            editorVersion &+= 1
        }
        input = text
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { forced = nil }
        pair = forced ?? Pair.detect(clean)
        output = ""
        copied = false
        note = ""
        busy = !clean.isEmpty
        guard !clean.isEmpty else { return }
        let direction = pair
        if selection && (autoRead || forceVoice) && direction == .enzh { read(clean) }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.revision == ticket else { return }
            self.translator.submit(clean, pair: direction) { [weak self] result in
                guard let self, self.revision == ticket else { return }
                self.busy = false
                switch result {
                case .success(let value):
                    self.output = value
                    if selection && (self.autoRead || forceVoice) && direction == .zhen { self.read(value) }
                case .failure(let error):
                    self.note = "本机翻译失败。请点重试。"
                    NSLog("Offline translation: %@", error.localizedDescription)
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (fromEditor ? 0.30 : 0), execute: work)
    }

    func retry() { setInput(input, fromEditor: true) }

    func reverse() {
        let newPair: Pair = pair == .enzh ? .zhen : .enzh
        if !output.isEmpty {
            let text = output
            forced = newPair
            editorVersion &+= 1
            setInput(text, fromEditor: true)
        } else {
            forced = newPair
            setInput(input, fromEditor: true)
        }
    }

    func clear() { stop(); setInput(""); editor?.window?.makeFirstResponder(editor) }

    func read(_ text: String) {
        stop()
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let item = AVSpeechUtterance(string: clean)
        item.voice = AVSpeechSynthesisVoice(language: "en-US")
        item.rate = 0.48
        utterance = item
        speaking = true
        speech.speak(item)
    }
    func stop() {
        utterance = nil
        speaking = false
        speech.stopSpeaking(at: .immediate)
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { finish(utterance) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finish(utterance) }
    private func finish(_ item: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, item === self.utterance else { return }
            self.speaking = false
            self.utterance = nil
        }
    }
    func copyResult() {
        guard !output.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(output, forType: .string)
        copied = true
        let ticket = revision
        DispatchQueue.main.asyncAfter(deadline: .now()+1.6) { [weak self] in
            if self?.revision == ticket { self?.copied = false }
        }
    }
}
