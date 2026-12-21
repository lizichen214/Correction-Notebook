import SwiftUI
import WebKit

/// 不吞滚轮事件的 WKWebView：滚轮落在它身上时，转交给外层的 NSScrollView（SwiftUI ScrollView/Form）。
/// 否则指针停在 Markdown 上时只会试着滚 WebView 内部，整页纹丝不动。
final class ScrollPassthroughWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if let outer = enclosingScrollView {
            outer.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// 用离线打包在 `Web/` 里的 marked + KaTeX 渲染 AI 回复（Markdown + LaTeX）。
/// 做法：WKWebView 加载本地 `answer.html`（folder reference 进 bundle，
/// 不访问网络），`window.renderAnswer(markdown)` 渲染，再把正文高度回调出来给 SwiftUI。
struct MarkdownWebView: NSViewRepresentable {
    let markdown: String
    /// 正文字号（pt）；nil = 用 answer.css 的 13.5px
    var fontSize: CGFloat? = nil
    /// 渲染完成后回报正文内容高度（pt），用来让 WKWebView 自适应高度
    var onHeightChange: ((CGFloat) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = ScrollPassthroughWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsMagnification = false
        webView.setValue(false, forKey: "drawsBackground")   // 透明底，露出气泡底色

        context.coordinator.webView = webView
        context.coordinator.loadAssets()
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.requestRenderIfNeeded(markdown)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: MarkdownWebView
        weak var webView: WKWebView?
        private var isLoaded = false
        private var lastRenderKey: String?

        init(_ parent: MarkdownWebView) {
            self.parent = parent
        }

        func loadAssets() {
            guard let webView else { return }
            guard let base = Bundle.main.url(forResource: "Web", withExtension: nil) else {
                NSLog("MarkdownWebView: Web folder missing from bundle")
                return
            }
            webView.loadFileURL(base.appendingPathComponent("answer.html"), allowingReadAccessTo: base)
        }

        func requestRenderIfNeeded(_ text: String) {
            guard isLoaded, let webView else { return }
            renderIfNeeded(text, in: webView)
        }

        private func renderIfNeeded(_ text: String, in webView: WKWebView) {
            // 字号变了也要重渲染：先改 body 的 inline font-size，再交给 marked + KaTeX
            let key = "\(parent.fontSize.map { String(format: "%.1f", $0) } ?? "-")|\(text)"
            guard lastRenderKey != key else { return }
            lastRenderKey = key
            let style = parent.fontSize.map {
                "document.body.style.fontSize='\(String(format: "%.1f", $0))px';"
            } ?? ""
            let script = style + "window.renderAnswer(\(Self.jsStringLiteral(text)))"
            webView.evaluateJavaScript(script) { [weak self] _, error in
                if let error {
                    NSLog("MarkdownWebView render error: \(error.localizedDescription)")
                }
                self?.measureHeight(in: webView)
            }
        }

        /// 量出正文实际高度并回调（渲染完成后异步量，拿到的才是新内容高度）
        private func measureHeight(in webView: WKWebView) {
            guard parent.onHeightChange != nil else { return }
            let script = "(function(){var c=document.getElementById('content');return c?Math.ceil(c.getBoundingClientRect().height):0;})()"
            webView.evaluateJavaScript(script) { [weak self] result, _ in
                guard let self, let number = result as? NSNumber else { return }
                let height = CGFloat(number.doubleValue)
                guard height > 0 else { return }
                let callback = self.parent.onHeightChange
                DispatchQueue.main.async {
                    callback?(height)
                }
            }
        }

        /// Swift 字符串 → 可安全嵌进 JS 的双引号字面量
        static func jsStringLiteral(_ value: String) -> String {
            if let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
               let array = String(data: data, encoding: .utf8) {
                return String(array.dropFirst().dropLast())
            }
            return "\"\""
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoaded = true
            Self.disableInnerScrolling(in: webView)
            renderIfNeeded(parent.markdown, in: webView)
        }

        /// WKWebView 内部自带一层 NSScrollView：关掉它的滚动条和橡皮筋回弹，
        /// 滚轮才会顺着响应链传到外层的 SwiftUI ScrollView（高度本来就跟内容等身，不需要内滚）。
        private static func disableInnerScrolling(in view: NSView) {
            for sub in view.subviews {
                if let scroll = sub as? NSScrollView {
                    scroll.hasVerticalScroller = false
                    scroll.hasHorizontalScroller = false
                    scroll.verticalScrollElasticity = .none
                    scroll.horizontalScrollElasticity = .none
                    scroll.drawsBackground = false
                }
                disableInnerScrolling(in: sub)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

/// 自适应高度的 Markdown + KaTeX 视图：先按 44pt 占位，量到真实高度后改 frame，
/// 外层 ScrollView 就能正常滚动。
struct SelfSizingMarkdownView: View {
    let markdown: String
    var fontSize: CGFloat? = nil
    @State private var height: CGFloat = 44

    var body: some View {
        MarkdownWebView(markdown: markdown, fontSize: fontSize) { newHeight in
            guard newHeight > 0, abs(newHeight - height) > 0.5 else { return }
            height = newHeight
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(height, 24), alignment: .top)
        .onChange(of: markdown) { _, _ in
            height = 44
        }
        .onChange(of: fontSize) { _, _ in
            height = 44
        }
    }
}

// MARK: - 判断要不要走 WebKit + 纯文本兜底

/// Markdown/LaTeX 是否「值得」交给 marked + KaTeX：
/// 只有带标记（\( \)、\[ \]、$...$、**、代码、列表…）才起 WKWebView；
/// 普通纯文字继续走原生 Text（零开销，字体/颜色也和别的字段一致）。
enum MarkdownSyntax {
    static func looksRich(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        if t.contains("\\(") || t.contains("\\[") || t.contains("$$") { return true }
        if t.contains("\\frac") || t.contains("\\sqrt") || t.contains("\\begin") { return true }
        if t.contains("**") || t.contains("__") || t.contains("`") { return true }
        if t.range(of: #"(?<!\\)\$(?!\$)[^$\n]+?\$"#, options: .regularExpression) != nil { return true }
        for line in t.split(separator: "\n") {
            let s = line.drop(while: { $0 == " " || $0 == "\t" })
            if s.hasPrefix("# ") || s.hasPrefix("## ") || s.hasPrefix("### ") { return true }
            if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("+ ") || s.hasPrefix("> ") { return true }
            if let dot = s.firstIndex(of: "."), dot > s.startIndex,
               s[s.startIndex..<dot].allSatisfy({ $0.isNumber }) { return true }
        }
        return false
    }

    /// 列表行 / 导出这种不适合起 WKWebView 的地方：把 Markdown/LaTeX 粗转成可读纯文本
    /// （\frac → a/b、\sqrt → √(...)、常见符号换 Unicode、去掉 ** 与 $）。不是完整排版，只求不露源码。
    static func plain(_ raw: String) -> String {
        guard !raw.isEmpty, looksRich(raw) else { return raw }
        var s = raw
        for token in ["\\(", "\\)", "\\[", "\\]", "$$"] {
            s = s.replacingOccurrences(of: token, with: "")
        }
        let map: [(String, String)] = [
            ("\\leq", "≤"), ("\\geq", "≥"), ("\\neq", "≠"), ("\\ne", "≠"), ("\\le", "≤"), ("\\ge", "≥"),
            ("\\times", "×"), ("\\div", "÷"), ("\\cdot", "·"), ("\\pm", "±"), ("\\mp", "∓"),
            ("\\approx", "≈"), ("\\infty", "∞"), ("\\pi", "π"), ("\\alpha", "α"), ("\\beta", "β"),
            ("\\theta", "θ"), ("\\Delta", "Δ"), ("\\angle", "∠"), ("\\triangle", "△"),
            ("\\in", "∈"), ("\\to", "→"), ("\\Rightarrow", "⇒"), ("\\left", ""), ("\\right", ""),
            ("\\,", " "), ("\\;", " "), ("\\!", ""), ("\\quad", " "), ("\\qquad", " "),
            ("\\{", "{"), ("\\}", "}")
        ]
        for (k, v) in map { s = s.replacingOccurrences(of: k, with: v) }
        s = replace(#"\\(?:text|mathrm|mathbf|operatorname|overline|vec)\{([^{}]*)\}"#, in: s, template: "$1")
        // \frac{a}{b} → a/b、\sqrt{x} → √(x)：交替循环几轮，由内向外处理嵌套的大括号
        for _ in 0..<4 {
            s = replace(#"\\sqrt\{([^{}]*)\}"#, in: s, template: "√($1)")
            s = replace(#"\\frac\{([^{}]*)\}\{([^{}]*)\}"#, in: s, template: "$1/$2")
        }
        s = replace(#"\\([A-Za-z]+)"#, in: s, template: "$1")
        s = s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        s = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "$", with: "")
        // 行首 markdown 标记
        let lines = s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var l = String(line)
            while let r = l.range(of: #"^\s*#+\s*"#, options: .regularExpression) { l.removeSubrange(r) }
            if let r = l.range(of: #"^\s*>\s?"#, options: .regularExpression) { l.removeSubrange(r) }
            l = l.replacingOccurrences(of: #"^(\s*)[-*+]\s"#, with: "$1• ", options: .regularExpression)
            return l
        }
        return lines.joined(separator: "\n")
    }

    private static func replace(_ pattern: String, in text: String, template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return re.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}

/// 展示 Markdown + LaTeX 的统一入口：
/// 含标记 → marked + KaTeX（WKWebView）；纯文字 → 原生 Text，保留原来字号/颜色/行距。
struct MarkdownText: View {
    let text: String
    var fontSize: CGFloat = 13.5
    var weight: Font.Weight = .regular
    var color: Color? = nil
    var lineSpacing: CGFloat = 4

    var body: some View {
        if MarkdownSyntax.looksRich(text) {
            SelfSizingMarkdownView(markdown: text, fontSize: fontSize)
        } else {
            Text(text)
                .font(.system(size: fontSize, weight: weight))
                .lineSpacing(lineSpacing)
                .foregroundStyle(color ?? Color.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
