import AppKit
import SwiftUI

private let accent = Color(red: 0.09, green: 0.39, blue: 0.34)
private let ink = Color(red: 0.12, green: 0.18, blue: 0.16)
private let muted = Color(red: 0.32, green: 0.37, blue: 0.34)
private let paper = Color(red: 0.979, green: 0.976, blue: 0.957)
private let rule = Color(red: 0.84, green: 0.86, blue: 0.82)

private struct SmallButton: View {
    let symbol: String
    let label: String
    var text = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                if text { Text(label).font(.system(size: 11, weight: .medium)) }
            }
            .padding(.horizontal, 7).frame(height: 26)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? accent.opacity(0.10) : .clear))
        }
        .buttonStyle(.plain).foregroundStyle(accent)
        .onHover { hover = $0 }.help(label).accessibilityLabel(label)
    }
}

private struct NativeEditor: NSViewRepresentable {
    @ObservedObject var reader: Reader
    final class Coordinator: NSObject, NSTextViewDelegate {
        let reader: Reader
        var version = -1
        init(_ reader: Reader) { self.reader = reader }
        func textDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextView, !field.hasMarkedText() else { return }
            if field.string != reader.input { reader.setInput(field.string, fromEditor: true) }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(reader) }
    func makeNSView(context: Context) -> NSScrollView {
        let box = NSScrollView()
        box.drawsBackground = false
        box.hasVerticalScroller = true
        box.autohidesScrollers = true
        let editor = NSTextView(frame: .zero)
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = .zero
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.textColor = NSColor(ink)
        editor.insertionPointColor = NSColor(accent)
        editor.font = .systemFont(ofSize: 17)
        editor.delegate = context.coordinator
        editor.setAccessibilityLabel("翻译原文")
        box.documentView = editor
        reader.editor = editor
        return box
    }
    func updateNSView(_ box: NSScrollView, context: Context) {
        guard let field = box.documentView as? NSTextView, context.coordinator.version != reader.editorVersion else { return }
        context.coordinator.version = reader.editorVersion
        if field.string != reader.input {
            field.unmarkText()
            field.string = reader.input
            field.setSelectedRange(NSRange(location: (reader.input as NSString).length, length: 0))
            field.scrollRangeToVisible(field.selectedRange())
            field.undoManager?.removeAllActions(withTarget: field)
        }
    }
}

struct ReaderView: View {
    @ObservedObject var reader: Reader
    var permission: () -> Void
    var dismiss: () -> Void
    private var english: String { reader.pair == .enzh ? reader.input : reader.output }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white).frame(width: 31, height: 31)
                    .background(RoundedRectangle(cornerRadius: 9).fill(accent))
                Text("轻译点读").font(.system(size: 19, weight: .semibold))
                Spacer()
                SmallButton(symbol: "xmark", label: "收起窗口（Esc）", action: dismiss)
            }
            HStack(spacing: 8) {
                Text(reader.pair.source)
                Image(systemName: "arrow.right").font(.system(size: 10))
                Text(reader.pair.target)
                SmallButton(symbol: "arrow.left.arrow.right", label: "交换翻译方向", action: reader.reverse)
                Spacer()
                Image(systemName: "internaldrive").font(.system(size: 11))
                Text("本机翻译").font(.system(size: 11))
            }.font(.system(size: 13, weight: .medium)).foregroundStyle(muted)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("原文").font(.system(size: 12, weight: .semibold)).foregroundStyle(muted)
                    Spacer()
                    if !reader.input.isEmpty { SmallButton(symbol: "xmark.circle", label: "清空原文", action: reader.clear) }
                }.frame(height: 22)
                ZStack(alignment: .topLeading) {
                    if reader.input.isEmpty {
                        Text("输入中文或英文…").font(.system(size: 17)).foregroundStyle(muted.opacity(0.75))
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    NativeEditor(reader: reader)
                }.frame(minHeight: 64, maxHeight: 110)
            }.padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 11).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(rule))

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("译文").font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
                    Spacer()
                    if !reader.output.isEmpty {
                        SmallButton(symbol: reader.copied ? "checkmark" : "doc.on.doc", label: reader.copied ? "已复制" : "复制译文", text: reader.copied, action: reader.copyResult)
                    }
                }.frame(height: 22)
                if reader.busy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在翻译…").font(.system(size: 14))
                    }.foregroundStyle(muted)
                    Spacer(minLength: 0)
                } else if !reader.output.isEmpty {
                    ScrollView {
                        Text(reader.output).font(.system(size: 18)).lineSpacing(4).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text(reader.note.isEmpty ? "译文会随输入自动更新" : reader.note)
                        .font(.system(size: 14)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    if reader.note.hasPrefix("本机翻译失败") { Button("重试", action: reader.retry) }
                    Spacer(minLength: 0)
                }
            }.padding(.horizontal, 14).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 100, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color(red: 0.915, green: 0.945, blue: 0.914)))

            HStack(spacing: 8) {
                Button {
                    if reader.speaking { reader.stop() } else { reader.read(english) }
                } label: {
                    Label(reader.speaking ? "停止朗读" : "朗读英文", systemImage: reader.speaking ? "stop.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).frame(height: 31)
                        .foregroundStyle(.white).background(RoundedRectangle(cornerRadius: 7).fill(accent))
                }.buttonStyle(.plain).disabled(english.isEmpty && !reader.speaking)
                    .opacity(english.isEmpty && !reader.speaking ? 0.50 : 1)
                Spacer()
                if !reader.trusted {
                    SmallButton(symbol: "hand.point.up.left", label: "启用跨应用划词", text: true, action: permission)
                } else {
                    Text("⌃ ⌥ 空格  唤起").font(.system(size: 11)).foregroundStyle(muted)
                }
            }
        }
        .padding(20).frame(minWidth: 400, minHeight: 365)
        .background(paper).foregroundStyle(ink).tint(accent).environment(\.colorScheme, .light)
    }
}

struct SelectionBar: View {
    let read: () -> Void
    let translate: () -> Void
    var body: some View {
        HStack(spacing: 1) {
            SmallButton(symbol: "speaker.wave.2.fill", label: "朗读", text: true, action: read)
            Divider().frame(height: 12)
            SmallButton(symbol: "character.bubble", label: "翻译", text: true, action: translate)
        }.padding(4).background(RoundedRectangle(cornerRadius: 9).fill(paper))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(rule)).environment(\.colorScheme, .light)
    }
}
