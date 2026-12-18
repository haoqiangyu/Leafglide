import XCTest

@testable import ReaderCore

extension DocumentTests {
    private func compareScan(_ text: String, compact: Bool, file: StaticString = #filePath, line: UInt = #line)
        throws
    {
        let source = try Source(Data(text.utf8), url: path)
        let small = ExtensionScan(source, start: 0, compact: true)
        XCTAssertEqual(small.text.utf8.count < source.size, compact, file: file, line: line)
        let actual = try Protection(source)
        let reference = try Protection(source, compactScan: false)
        XCTAssertTrue(actual.text.utf8.elementsEqual(reference.text.utf8), file: file, line: line)
        XCTAssertEqual(actual.metadata, reference.metadata, file: file, line: line)
        XCTAssertEqual(actual.notes, reference.notes, file: file, line: line)
        XCTAssertTrue(actual.starts == reference.starts, file: file, line: line)
        XCTAssertTrue(actual.changes.elementsEqual(reference.changes, by: ==), file: file, line: line)
        XCTAssertEqual(
            actual.tokens.map { String(describing: $0) }, reference.tokens.map { String(describing: $0) },
            file: file, line: line)
        XCTAssertTrue(
            actual.unprotect(actual.text).utf8.elementsEqual(reference.unprotect(reference.text).utf8),
            file: file, line: line)
    }

    func testMixedLineEndingsAndMultilineEquations() throws {
        let pad = String(repeating: "正文 🧑🏽‍💻 e\u{301}\r\n", count: 5400)
        let fragment =
            "---\r\nkey: $meta$\r\n---\r\n" + pad + #"""
                > ```md
                $skip$
                > ```

                > ~~~
                \[skip\]
                > ~~~

                $keep$ and [^fn].

                $$a
                β + 1
                b$$

                \[x
                多行内容
                y\]
                """# + "\n" + pad + "\n[^fn]: note $end$"
        try compareScan(fragment, compact: true)
        let rendered = try parse(fragment)
        XCTAssertTrue(rendered.objects.contains { $0.1.contains("β + 1") })
        XCTAssertTrue(rendered.objects.contains { $0.1.contains("多行内容") })
        XCTAssertFalse(rendered.objects.contains { $0.1.contains("skip") || $0.1.contains("meta") })
        XCTAssertNotNil(rendered.targets["fn-1"])
    }

    func testSparseFenceAndEscapeFuzz() throws {
        let pad = String(repeating: "Plain 🦉 text Ελληνικά 中文. \r\n", count: 4100)
        let units = [
            #"\("hello"\)"#, #"\[a\]"#, #"\["#, #"\]"#, #"\$x$"#,
            "```md", "```", "> ~~~", "~~~~", "`$inline$`", "  > ```", "   ~~~~",
            "    $indent$", "[^x]: yes", "[^x]", "\\\\", "$x$", "$50", "$a$\u{301}", "$y$😃",
            "hello\r$x$\r\n", "x\u{2028}~~~", "plain", "", "行尾", "a$$b", "a^2", "intro",
        ]
        var seed: UInt64 = 0x315858
        for _ in 0..<8 {
            var lines = [String]()
            for _ in 0..<150 {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                lines.append(units[Int(seed >> 32) % units.count])
            }
            try compareScan(pad + lines.joined(separator: "\n") + "\n" + pad + "$tail$", compact: true)
        }
    }

    func testDenseDisplayMathAndLongSpansKeepCompleteInput() throws {
        let pad = String(repeating: "plain words\n", count: 16000)
        try compareScan("$$\n" + pad + "$$", compact: false)
        try compareScan("\\[\n" + pad + "\\]", compact: false)
        try compareScan(String(repeating: "$a$ 条目\n", count: 18000), compact: false)
    }

    func testNoExtensionInPathsAndCaretExpressions() throws {
        let input = String(repeating: "C:\\Documents\\folder ^ 5\n", count: 7000)
        try compareScan(input, compact: true)
        let source = try Source(Data(input.utf8), url: path)
        XCTAssertTrue(ExtensionScan(source, start: 0, compact: true).text.isEmpty)
    }
}
