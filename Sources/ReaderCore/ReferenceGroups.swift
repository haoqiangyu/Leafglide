import Foundation
import Markdown

extension Protection {
    // Only copy isolated groups of top-level, single-line definitions.
    // cmark still parses the original labels, destinations and titles, in
    // document order. No custom Unicode folding or URL decoding here.
    struct ReferenceGroups {
        struct Prefix {
            let text: String
            let rows: Int
        }
        private var contents = [UInt8]()
        private var rows = 0
        private var largest = 0

        // Return the first blank line after the group (or EOF). The caller
        // has already ruled out an enclosing literal or a lazy continuation.
        mutating func collect(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> Int? {
            var cursor = start
            while cursor < bytes.count && bytes[cursor] != 13 && bytes[cursor] != 10 {
                guard bytes[cursor] == 91, rows < 512 else { return nil }
                let begin = cursor
                cursor += 1
                let label = cursor
                while cursor < bytes.count, bytes[cursor] != 93 {
                    let c = bytes[cursor]
                    guard cursor - label < 999, c >= 32, c != 91, c != 92 else { return nil }
                    cursor += 1
                }
                guard cursor > label, bytes[label] != 94, cursor + 1 < bytes.count, bytes[cursor + 1] == 58
                else { return nil }
                cursor += 2
                while cursor < bytes.count && (bytes[cursor] == 32 || bytes[cursor] == 9) {
                    guard cursor - begin < 4096 else { return nil }
                    cursor += 1
                }
                let target = cursor
                var entities = false
                while cursor < bytes.count && bytes[cursor] != 13 && bytes[cursor] != 10 {
                    guard cursor - begin < 4096 else { return nil }
                    if bytes[cursor] == 38 { entities = true }
                    cursor += 1
                }
                guard cursor > target, contents.count + cursor - begin + 2 <= 32768 else { return nil }
                // The raw suffix includes quotes and whitespace. Allow for
                // expansion by named character references in URL or title.
                largest = max(largest, (cursor - target) * (entities ? 2 : 1))
                contents.append(contentsOf: bytes[begin..<cursor])
                contents.append(10)
                rows += 1
                if cursor < bytes.count && bytes[cursor] == 13 { cursor += 1 }
                if cursor < bytes.count && bytes[cursor] == 10 { cursor += 1 }
            }
            contents.append(10)
            rows += 1
            return cursor
        }

        func distribute(_ bytes: UnsafeBufferPointer<UInt8>, to parts: inout [Section],
                        cancelled: () -> Bool) throws -> Bool {
            guard !contents.isEmpty else { return true }
            // Bound both the repeated prefix work and cumulative expansion.
            // swift-cmark charges URL + title per successful lookup against
            // max(100000, input bytes). Each ']' can issue at most one lookup.
            // Never rely on the extra allowance from duplicating definitions.
            guard contents.count * parts.count <= bytes.count / 2 else { return false }
            let text = String(decoding: contents, as: UTF8.self)
            guard Document(parsing: text, options: [.disableSmartOpts]).childCount == 0 else { return false }
            let prefix = Prefix(text: text, rows: rows)
            var total = 0
            for index in parts.indices {
                let range = parts[index].bytes
                var cost = 0
                for i in range {
                    if i & 0x1FFFF == 0, cancelled() { throw CancellationError() }
                    if bytes[i] == 93 { cost += largest }
                }
                total += cost
                guard cost <= max(100000, range.count), total <= bytes.count else { return false }
                parts[index].references = prefix
            }
            return true
        }
    }
}
