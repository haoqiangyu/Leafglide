import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor private func settleCode() async throws {
        let deadline = Date().addingTimeInterval(3)
        repeat {
            try await Task.sleep(nanoseconds: 1_000_000)
            if Syntax.queue.count == 0 { return }
        } while deadline > Date()
        XCTFail("Code jobs did not finish")
    }

    @MainActor func testCodeColorAtVisiblePosition() async throws {
        let view = reader()
        defer { view.closeDocument() }
        let repeatLines = String(repeating: "a b first 👋🏽\n", count: 700)
        let cases: [(String, String, String, String)] = [
            ("swift", "/* start\n" + repeatLines + "let hidden = 1\n*/", "let", "comment"),
            ("swift", "let message = \"\"\"\n" + repeatLines + "class\n\"\"\"", "class", "string"),
            ("swift", "let str = #\"test\"#; return str", "return", "keyword"),
            ("rust", "#[derive(Debug)] pub struct Example;", "struct", "keyword"),
            ("rust", "/* outer /* inside */ fn hidden() {} */", "fn", "comment"),
            ("rust", "fn first<'a>(s: &'a str) -> &'a str { s }", "str", "type"),
            ("python", "count = 12 // 5 + 42 # comment", "42", "number"),
            ("py", "x = '''text\n" + repeatLines + "def\n'''", "def", "string"),
            ("python", "x = 2; const = 1", "const", "plain"),
            ("js", "const text = `line\n" + repeatLines + "return`;", "return", "string"),
            ("javascript", "let r = /[/*]true/; const next = 1", "true", "string"),
            ("typescript", "interface Point { x: number }", "number", "type"),
            ("ts", "class C { #id = 1; getId() { return this.#id } }", "return", "keyword"),
            ("json", "{\"id\":1e-12,\"valid\":true}", "12", "number"),
            ("json", "{\"id\":1,\"valid\":false}", "valid", "key"),
            ("bash", "echo ${#items[@]} && echo 45", "45", "number"),
            ("sh", "cat <<'TEXT'\n" + repeatLines + "echo\nTEXT\n", "echo", "string"),
            ("go", "var text = `hello\n" + repeatLines + "func`", "func", "string"),
            ("go", "func sum(a int) int { return a + 0xFF }", "0xFF", "number"),
            ("notalanguage", "let q = 0", "let", "plain"),
            ("python", String(repeating: "if 1:\n", count: 10001), "if", "plain"),
            ("swift", String(repeating: "let v = \"中文内容中文内容中文内容\"\n", count: 7000), "let", "plain"),
        ]
        for (index, item) in cases.enumerated() {
            let (language, code, word, expected) = item
            let doc = try parse("```\(language)\n" + code + "\n```\n")
            let point = doc.body.range(of: word).location
            XCTAssertNotEqual(point, NSNotFound)
            let style = ReadingStyle()
            view.show(doc, source: false, style: style, anchor: nil)
            view.jump(to: point, flash: false)
            try await settleCode()
            let run = try XCTUnwrap(view.tiles[view.model.index(point)]?.texts.first)
            let key = point - run.range.location
            let color = try XCTUnwrap(
                run.original.attribute(.foregroundColor, at: key, effectiveRange: nil) as? NSColor)
            let palette =
                [(style.ink, "plain")]
                + CodeRole.allCases.map {
                    ($0.color(dark: style.dark), String(describing: $0))
                }
            let found = palette.first(where: { $0.0 == color })?.1 ?? "unknown"
            print("LEXICAL", index, language, expected, found)
            XCTAssertEqual(found, expected, "\(index) \(language)")
            XCTAssertTrue(view.usesTextKit2)
        }
    }
}

extension RenderingTests {
    @MainActor func testSyntaxPaletteContrast() throws {
        func luminance(_ value: NSColor) throws -> CGFloat {
            let rgb = try XCTUnwrap(value.usingColorSpace(.sRGB))
            func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
                + 0.0722 * linear(rgb.blueComponent)
        }
        for dark in [false, true] {
            var style = ReadingStyle()
            style.dark = dark
            let surface = try luminance(style.tint)
            for role in CodeRole.allCases {
                let ink = try luminance(role.color(dark: dark))
                let ratio = (max(surface, ink) + 0.05) / (min(surface, ink) + 0.05)
                XCTAssertGreaterThanOrEqual(ratio, 4.5)
                print("CONTRAST", dark ? "dark" : "light", role, ratio)
            }
        }
    }

    func testSyntaxBoundedLexingAndBrokenInput() throws {
        let cases = [
            "let message = \"hello 🍂\"; return x // hello\n",
            "/* /** nested */ not finished", "`unclosed", "a = '\\\\'\n",
            "/* \n" + String(repeating: "x", count: 65000), "x = /[a/]/ig; y = 4 / 2",
            "123.45e-10 true & 0xDEAD", "x = 1.2e+3\n", "cat <<-EOF\n\t🚀\n\tEOF\n",
            String(repeating: "#", count: 23000), "''''echo", "2..<15", "r###\"Hi\"###",
            "a = \"\"\"hello\n\"\"\"; print('world')\n", "🇨🇳e\u{301}👨‍👩‍👧‍👦",
        ]
        XCTAssertEqual(MemoryLayout<CodeToken>.stride, 8)
        for name in ["swift", "rust", "python", "typescript", "js", "json", "go", "bash"] {
            let lang = try XCTUnwrap(CodeLanguage(label: name))
            for input in cases {
                let raw = input as NSString
                var lexer = CodeLexer(lang, body: raw, range: NSRange(location: 0, length: raw.length))
                var last = 0
                for token in try XCTUnwrap(lexer.scan()) {
                    XCTAssertGreaterThanOrEqual(token.lower, last)
                    XCTAssertGreaterThan(token.upper, token.lower)
                    XCTAssertLessThanOrEqual(token.upper, raw.length)
                    XCTAssertFalse(
                        raw.substring(with: NSRange(location: token.lower, length: token.upper - token.lower))
                            .contains("\u{fffd}"))
                    last = token.upper
                }
            }
        }
        let raw = String(repeating: "0 ", count: 100000) as NSString
        var lexer = CodeLexer(.json, body: raw, range: NSRange(location: 0, length: raw.length))
        var checks = 0
        XCTAssertNil(
            lexer.scan {
                checks += 1
                return checks > 3
            })
        XCTAssertEqual(checks, 4)
    }

    @MainActor func testSyntaxBlockLimitsAndLiteralCopy() async throws {
        let label = String(repeating: "x", count: 150000)
        for (info, expected) in [("swift\tgroup=notes", "swift"), (label, String(label.prefix(48)) + "…")] {
            let raw = "```" + info + "\nlet v = 42\n```"
            let doc = try parse(raw)
            guard case .code(let lang) = doc.blocks[0].kind else { return XCTFail("Expected code") }
            XCTAssertEqual(lang, expected)
            XCTAssertEqual(doc.source.text, raw)
        }
        for (code, plain) in [
            (String(repeating: "a\n", count: 10000), false),
            (String(repeating: "a\n", count: 10001), true),
            (String(repeating: "汉", count: 87381) + "\n", false),
            (String(repeating: "汉", count: 87381) + "a\n", true),
        ] {
            let doc = try parse("```swift\n" + code + "```\n")
            let view = reader()
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            XCTAssertEqual(view.model.plainCode.contains(0), plain)
            XCTAssertEqual(doc.body.substring(with: doc.blocks[0].range), code)
            let header = view.tiles[0]?.subviews.compactMap { ($0 as? ReadingLabel)?.text }.first
            XCTAssertEqual(header?.contains("未高亮"), plain)
            view.selectAll(true)
            XCTAssertEqual(view.selectedText, code)
            view.closeDocument()
        }
        try await settleCode()
    }
}

extension RenderingTests {
    @MainActor func testSyntaxTwoWindowsShareAndPreserveSelection() async throws {
        let source =
            "```swift\n// 阅读进度 · Reading progress\nstruct Chapter {\n    let title = \"September 🍂\"\n    let pages = 42\n}\n```\n\n```json\n{\"title\": \"September\", \"published\": true, \"pages\": 42}\n```\n"
        let doc = try parse(source)
        let other = reader()
        let view = reader()
        view.setFrameSize(NSSize(width: 640, height: 440))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            other.closeDocument()
            window.contentView = nil
        }
        Syntax.clear()
        var style = ReadingStyle()
        style.width = 560
        view.show(doc, source: false, style: style, anchor: nil)
        other.show(doc, source: false, style: style, anchor: nil)
        XCTAssertEqual(Syntax.queue.count, 2)
        other.closeDocument()
        let selection = doc.body.range(of: "September 🍂")
        view.base = selection.location
        view.focus = NSMaxRange(selection)
        view.changedSelection()
        let matches = Search.matches(in: doc.body, query: "Chapter")
        view.search(matches, index: 0, jump: false)
        try await settleCode()
        XCTAssertEqual(Syntax.count, 2)
        XCTAssertGreaterThan(Syntax.cost, 0)
        XCTAssertEqual(view.selectedText, "September 🍂")
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        for point in [selection.location, matches[0].location] {
            XCTAssertNotNil(run.textStorage?.attribute(.backgroundColor, at: point, effectiveRange: nil))
        }
        view.search([], index: -1, jump: false)
        view.base = 0
        view.focus = 0
        view.changedSelection()
        for dark in [false, true] {
            style.dark = dark
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            view.show(doc, source: false, style: style, anchor: nil)
            XCTAssertEqual(Syntax.queue.count, 0)
            try await settleCode()
            window.display()
            let run = try XCTUnwrap(view.tiles[0]?.texts.first)
            let position = doc.body.range(of: "struct").location
            let color =
                run.textStorage?.attribute(.foregroundColor, at: position, effectiveRange: nil) as? NSColor
            XCTAssertEqual(color, CodeRole.keyword.color(dark: dark))
            if let root = ProcessInfo.processInfo.environment["LEAF_CODE_SNAPSHOT"] {
                let bitmap = try XCTUnwrap(view.scrollView.bitmapImageRepForCachingDisplay(in: view.scrollView.bounds))
                view.scrollView.cacheDisplay(in: view.scrollView.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: root + (dark ? "/dark.png" : "/light.png")))
            }
        }
    }

    @MainActor func testSyntaxBoundedSharedCacheAndPressure() async throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        Syntax.clear()
        let view = reader()
        defer {
            view.closeDocument()
            Resources.shared.applyPressure(.normal)
        }
        let dense = String(repeating: "0,", count: 120000)
        for i in 0..<6 {
            let doc = try parse("```json\n[" + dense + String(i) + "]\n```\n")
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            try await settleCode()
            XCTAssertGreaterThan(Syntax.cost, 0)
            XCTAssertLessThanOrEqual(Syntax.cost, 2 << 20)
            XCTAssertLessThanOrEqual(Syntax.count, 2)
        }
        print("CODECACHE", Syntax.count, Syntax.cost)
        Resources.shared.applyPressure(.warning)
        XCTAssertEqual(Syntax.cost, 0)
        XCTAssertEqual(Syntax.count, 0)
        view.show(try parse("```swift\nlet keep = 0\n```"), source: false, style: ReadingStyle(), anchor: nil)
        try await settleCode()
        XCTAssertEqual(Syntax.count, 0)
        Resources.shared.applyPressure(.normal)
        for i in 0..<105 {
            view.show(try parse("```swift\nlet v = \(i)\n```"), source: false, style: ReadingStyle(), anchor: nil)
            try await settleCode()
        }
        XCTAssertEqual(Syntax.count, 96)
        Resources.shared.clear()
        XCTAssertEqual(Syntax.cost, 0)
    }

    @MainActor func testSyntaxCancelPendingAndReadyRequests() async throws {
        let doc = try parse("```swift\nlet value = 0\n```")
        Syntax.clear()
        var delivered = 0
        let one = Syntax.highlight(doc, block: 0, language: .swift) { _ in XCTFail("Cancelled request") }
        let two = Syntax.highlight(doc, block: 0, language: .swift) { _ in delivered += 1 }
        one.cancel()
        try await settleCode()
        withExtendedLifetime(two) { XCTAssertEqual(delivered, 1) }
        let cached = Syntax.highlight(doc, block: 0, language: .swift) { _ in XCTFail("Cancelled cache hit") }
        cached.cancel()
        try await settleCode()
        withExtendedLifetime(cached) { XCTAssertEqual(delivered, 1) }
    }
}
