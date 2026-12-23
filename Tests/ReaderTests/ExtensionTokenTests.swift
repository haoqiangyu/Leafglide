import XCTest

@testable import ReaderCore

extension DocumentTests {
    func testEscapedJSONArraysStayMarkdown() throws {
        let raw = #"""
            "chapters": \[

            \{

            "no": 1,

            "sections": \[\{"title": "示例"\}\]

            \}

            \],

            "tags": \["甲", "乙"\],

            "items": \[1, 2, 3\], "empty": \[\]

            后续 \[x^2\]
            """#
        let doc = try parse(raw)
        XCTAssertEqual(doc.objects.map(\.1), ["x^2"])
        XCTAssertTrue(doc.copy().contains(#""sections": [{"title": "示例"}]"#))
        XCTAssertTrue(doc.copy().contains(#""tags": ["甲", "乙"]"#))
        XCTAssertTrue(doc.copy().contains(#""items": [1, 2, 3], "empty": []"#))
        XCTAssertEqual(Search.matches(in: doc.body, query: "示例").count, 1)
    }

    func testBracketMathStopsAtBlankLinesAndRecovers() throws {
        for eol in ["\n", "\r", "\r\n"] {
            let raw = ["前 \\[开始", " \t ", "结束\\] $a$", "", "\\[", "x+y", "\\]", "", "$$a", "", "b$$"]
                .joined(separator: eol)
            let doc = try parse(raw)
            XCTAssertEqual(doc.objects.map(\.1), ["a", eol + "x+y" + eol, "a" + eol + eol + "b"])
            XCTAssertTrue(doc.copy().contains("[开始\n结束]"))
        }
    }

    func testAmbiguousBracketEscapesFallBackWithoutHidingMath() throws {
        let raw = #"""
            版本 \[**v1\.0**\] 和 \[ \] 与 \[\]，后面 \[y\]

            "结果": \[\{x \mid x > 0\}\] 和 \(a\) 以及 $b$

            \[\begin{aligned}a &= b \\[2pt] c &= d\end{aligned}\]
            """#
        let doc = try parse(raw)
        XCTAssertEqual(
            doc.objects.map(\.1),
            [
                "y", #"\{x \mid x > 0\}"#, "a", "b", #"\begin{aligned}a &= b \\[2pt] c &= d\end{aligned}"#,
            ])
        XCTAssertTrue(doc.copy().contains("版本 [v1.0] 和 [ ] 与 []"))
    }

    func testBracketMathBesideQuotedLabelsAndEscapedObjects() throws {
        let doc = try parse(
            #"""
            "point": \[1, \sqrt{2}\] and \[1,2\]

            \[\{"x", "y"\}\] and \[\{"id": 1\}\]

            \[unclosed \[\frac{1}{2}\] and \[\unknown{x}\]
            """#)
        XCTAssertEqual(
            doc.objects.map(\.1),
            [
                #"1, \sqrt{2}"#, "1,2", #"\{"x", "y"\}"#, #"\frac{1}{2}"#, #"\unknown{x}"#,
            ])
        XCTAssertTrue(doc.copy().contains(#"[{"id": 1}]"#))
    }

    func testLargeDollarFormulaDoesNotHideTheRestOfTheDocument() throws {
        for fragment in ["x", "α ", #"\$"#] {
            let tex = String(repeating: fragment, count: 100_000) + "y"
            let raw = "前👩🏽‍💻 $" + tex + "$\r\n\r\n$z$ [^n]\r\n\r\n[^n]: 后\r\n\r\n## GLIDE-END"
            let doc = try parse(raw)
            XCTAssertEqual(doc.objects.count, 2)
            XCTAssertTrue(doc.objects.first?.1.utf8.elementsEqual(tex.utf8) == true)
            XCTAssertEqual(doc.objects.last?.1.utf8.count, 1)
            XCTAssertNotNil(doc.targets["fn-1"])
            XCTAssertEqual(Search.matches(in: doc.body, query: "GLIDE-END").count, 1)
            XCTAssertTrue(doc.copy().utf8.elementsEqual(("前👩🏽‍💻 " + tex + "\nz [1]\n[1] 后\nGLIDE-END").utf8))
            let block = try XCTUnwrap(doc.blocks.last)
            XCTAssertEqual(block.source.lowerBound, raw.utf8.count - "## GLIDE-END".utf8.count)
        }
    }

    func testUnclosedFootnotesAndBackticksDoNotBlockFollowingTokens() throws {
        let unclosed = String(repeating: "[^x", count: 480) + String(repeating: "a", count: 60_000)
        let ticks = "例子 " + String(repeating: "`", count: 4096) + String(repeating: "b", count: 12_000)
        let raw = ticks + " $n$\n\n" + unclosed + "\n\n[^yes] $end$\n\n[^yes]: 末尾"
        let doc = try parse(raw)
        XCTAssertEqual(doc.objects.map(\.1), ["n", "end"])
        XCTAssertTrue(doc.copy().utf8.elementsEqual((ticks + " n\n" + unclosed + "\n[1] end\n[1] 末尾").utf8))
        XCTAssertNotNil(doc.targets["fn-1"])
    }

    func testCodeUsesExactDelimiterAndPreservesEmbeddedMathSyntax() throws {
        let code = "``a ` $hidden$ [^fn] \\(z\\) ` b``"
        let doc = try parse("先 " + code + " 末 $shown$\n\n[^fn]: not referenced")
        XCTAssertEqual(doc.objects.map(\.1), ["shown"])
        XCTAssertTrue(doc.copy().contains("a ` $hidden$ [^fn] \\(z\\) ` b"))
        XCTAssertNil(doc.targets["fn-1"])
        let escaped = try parse(#"a \` $visible$ ` end"#)
        XCTAssertEqual(escaped.objects.map(\.1), ["visible"])
        let mismatch = try parse("a ``text ` $x$ ` $y$")
        XCTAssertEqual(mismatch.objects.map(\.1), ["y"])
        XCTAssertTrue(mismatch.copy().contains("$x$"))
    }

    func testDollarAndWhitespaceBoundariesAreUnicodeAware() throws {
        let raw =
            "$5 and $10 $2.00 USD $３, $４ and $８\n\n$a$١\n\n$bad\u{a0}space$\n\n"
            + #"\$literal\$ and $a\$b$ \(x\) \[y\] $$z$$"#
        let doc = try parse(raw)
        XCTAssertEqual(doc.objects.map(\.1), [#"a\$b"#, "x", "y", "z"])
        XCTAssertTrue(doc.copy().contains("$5 and $10 $2.00 USD $３, $４ and $８"))
    }

    func testExtensionScanCancellationBeforeMarkdown() throws {
        let raw = "$x$ " + String(repeating: "普通文字", count: 100_000) + " $end$"
        let source = try Source(Data(raw.utf8), url: path)
        var checks = 0
        XCTAssertThrowsError(
            try Protection(
                source,
                cancelled: {
                    checks += 1
                    return checks == 3
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 3)
    }
}
