import Foundation

// Replacements in a Markdown text node can number in the millions. Keep
// sparse checkpoints and replay at most one short slice for either direction.
// The parser supplies the decoded text. This cursor never changes that text.
struct LiteralCursor {
    static let stride = 256
    let raw, plain: UnsafeBufferPointer<UInt8>
    var byte: Int
    let limit: Int
    var escapes = true
    var rendered = 0
    var rawUnits = 0
    var units = 0
    var hasChanges = false

    var more: Bool { rendered < plain.count && byte < limit }

    private mutating func advanceText() {
        units += plain[rendered] >= 240 ? 2 : 1
        rendered += 1
        while rendered < plain.count, plain[rendered] & 192 == 128 { rendered += 1 }
    }

    // HTML named references that expand to two Unicode scalars. Numeric
    // references and all other supported names emit a single scalar.
    private static let doubleNames: Set<String> = [
        "acE", "bne", "bnequiv", "caps", "cups", "fjlig", "gesl", "gvertneqq", "gvnE", "lates", "lesg",
        "lvertneqq", "lvnE", "nang", "napE", "napid", "nbump", "nbumpe", "ncongdot", "nedot", "nesim", "ngE",
        "ngeqq", "ngeqslant", "nges", "nGg", "nGt", "nGtv", "nlE", "nleqq", "nleqslant", "nles", "nLl", "nLt",
        "nLtv", "NotEqualTilde", "NotGreaterFullEqual", "NotGreaterGreater", "NotGreaterSlantEqual",
        "NotHumpDownHump", "NotHumpEqual", "notindot", "notinE", "NotLeftTriangleBar", "NotLessLess",
        "NotLessSlantEqual", "NotNestedGreaterGreater", "NotNestedLessLess", "NotPrecedesEqual",
        "NotRightTriangleBar", "NotSquareSubset", "NotSquareSuperset", "NotSubset", "NotSucceedsEqual",
        "NotSucceedsTilde", "NotSuperset", "nparsl", "npart", "npre", "npreceq", "nrarrc", "nrarrw", "nsce",
        "nsubE", "nsubset", "nsubseteqq", "nsucceq", "nsupE", "nsupset", "nsupseteqq", "nvap", "nvge", "nvgt",
        "nvle", "nvlt", "nvltrie", "nvrtrie", "nvsim", "race", "smtes", "sqcaps", "sqcups", "ThickSpace",
        "varsubsetneq", "varsubsetneqq", "varsupsetneq", "varsupsetneqq", "vnsub", "vnsup", "vsubnE", "vsubne",
        "vsupnE", "vsupne",
    ]

    private func entityEnd() -> Int? {
        guard let semi = raw[byte..<min(byte + 34, limit)].firstIndex(of: 59),
            semi > byte + 1,
            raw[(byte + 1)..<semi].allSatisfy({
                $0 == 35 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
            })
        else { return nil }
        if plain[rendered] == 38, plain[rendered...].starts(with: raw[byte...semi]),
            raw[byte + 1] != 35, !raw[byte + 1..<semi].elementsEqual("amp".utf8),
            !raw[byte + 1..<semi].elementsEqual("AMP".utf8)
        {
            return nil
        }
        return semi + 1
    }

    mutating func advance() {
        let c = raw[byte]
        let v = plain[rendered]
        if escapes, c == 92, byte + 1 < limit, raw[byte + 1] == v,
            (33...47).contains(v) || (58...64).contains(v) || (91...96).contains(v) || (123...126).contains(v)
        {
            byte += 1
            rawUnits += 1
            hasChanges = true
        } else if c == 38, let end = entityEnd() {
            advanceText()
            if rendered < plain.count, raw[byte + 1] != 35,
                plain[rendered] >= 192 || plain[rendered] == 106,
                Self.doubleNames.contains(String(decoding: raw[byte + 1..<end - 1], as: UTF8.self))
            {
                advanceText()
            }
            rawUnits += end - byte
            byte = end
            hasChanges = true
            return
        }
        let old = rendered
        let start = units
        advanceText()
        byte = min(limit, byte + rendered - old)
        rawUnits += units - start
    }
}

extension Snapshot {
    func replay(_ m: Mapping, kind: Kind, offset: Int, fromRaw: Bool) -> Int {
        if case .code = kind { return CodeLineCursor.replay(source, m, offset: offset, fromRaw: fromRaw) }
        var original = source.text
        var visible = body.substring(with: m.logical)
        return original.withUTF8 { raw in
            visible.withUTF8 { plain in
                var cursor = LiteralCursor(
                    raw: raw, plain: plain, byte: m.bytes.lowerBound, limit: m.bytes.upperBound)
                switch kind {
                case .raw, .summary: cursor.escapes = false
                default: break
                }
                while cursor.more {
                    let src = cursor.rawUnits
                    let dst = cursor.units
                    let byte = cursor.byte
                    cursor.advance()
                    if fromRaw, offset < cursor.rawUnits {
                        return dst + min(cursor.units - dst - 1, max(0, offset - src))
                    }
                    if !fromRaw, offset < cursor.units {
                        let prefix = raw[byte] == 92 && cursor.rawUnits - src == 2 ? 1 : 0
                        return src + prefix + max(0, offset - dst)
                    }
                }
                return fromRaw ? cursor.units : cursor.rawUnits
            }
        }
    }
}
