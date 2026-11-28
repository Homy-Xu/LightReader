import Foundation
import JavaScriptCore

struct InterpreterError: LocalizedError {
    let detail: String
    var errorDescription: String? { detail }
}

// Access each instance only from its dedicated serial operation queue.
final class LocalEngine {
    private let context: JSContext

    init(resources: URL) throws {
        guard let js = JSContext() else { throw InterpreterError(detail: "无法启动本机翻译引擎。") }
        context = js
        let randomByte: @convention(block) () -> UInt32 = { arc4random_uniform(256) }
        js.setObject(randomByte, forKeyedSubscript: "randomByte" as NSString)
        let read: @convention(block) (String) -> JSValue? = { [weak js] name in
            guard let js, !name.contains("/"), !name.contains("..") else { return nil }
            do {
                let bytes = try NSData(contentsOf: resources.appendingPathComponent(name), options: .mappedIfSafe)
                let owner = Unmanaged.passRetained(bytes).toOpaque()
                guard let object = JSObjectMakeArrayBufferWithBytesNoCopy(js.jsGlobalContextRef,
                    UnsafeMutableRawPointer(mutating: bytes.bytes), bytes.length,
                    { _, owner in if let owner { Unmanaged<NSData>.fromOpaque(owner).release() } }, owner, nil)
                else { throw InterpreterError(detail: "翻译资源读取失败。") }
                return JSValue(jsValueRef: object, in: js)
            } catch {
                js.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: js)
                return nil
            }
        }
        js.setObject(read, forKeyedSubscript: "readAsset" as NSString)
        for file in ["bootstrap.js", "bergamot-translator-worker.js", "translate.js"] {
            let url = resources.appendingPathComponent(file)
            js.evaluateScript(try String(contentsOf: url, encoding: .utf8), withSourceURL: url)
            try check()
        }
    }

    private func check() throws {
        if let problem = context.exception {
            let text = problem.toString() ?? "未知错误"
            context.exception = nil
            throw InterpreterError(detail: text)
        }
    }

    func translate(_ text: String, pair: String) throws -> String {
        let result = context.objectForKeyedSubscript("translateText")?.call(withArguments: [text, pair])
        try check()
        guard let result, result.isString, let value = result.toString(), !value.isEmpty else {
            throw InterpreterError(detail: "翻译引擎没有返回译文。")
        }
        return value
    }
}
