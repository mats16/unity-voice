import AppKit
import WebKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 160),
                      styleMask: .titled, backing: .buffered, defer: false)
window.title = "Unity Voice 自動入力テスト"
window.center()
let frame = window.contentView!.bounds
if CommandLine.arguments.last == "web" {
    let web = WKWebView(frame: frame)
    window.contentView = web
    web.loadHTMLString("""
        <textarea id="field">aBCd</textarea>
        <script>field.focus(); field.setSelectionRange(1, 3)</script>
        """, baseURL: nil)
    window.makeFirstResponder(web)
} else {
    let editor = NSTextView(frame: frame)
    window.contentView = editor
    if CommandLine.arguments.last == "context" {
        editor.font = .systemFont(ofSize: 26)
        editor.string = "useTaskStore\n佐藤さん"
        editor.setSelectedRange(NSRange(location: 0, length: 0))
    } else {
        editor.string = "aBCd"
        editor.setSelectedRange(NSRange(location: 1, length: 2))
    }
    window.makeFirstResponder(editor)
}
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { app.terminate(nil) }
app.run()
