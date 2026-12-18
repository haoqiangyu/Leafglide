import CryptoKit
import Foundation
import ReaderCore

let repeats = Int(ProcessInfo.processInfo.environment["REPEATS"] ?? "1") ?? 1
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    var times = [Double]()
    var searches = [Double]()
    for trial in 0..<repeats {
        do {
            let t = Date()
            let s = try Source(Data(contentsOf: url), url: url)
            let d = try MarkdownAdapter.parse(s)
            let t2 = Date()
            let hits = Search.matches(in: d.body, query: "GLIDE-END")
            let t3 = Date()
            times.append(t2.timeIntervalSince(t) * 1000)
            searches.append(t3.timeIntervalSince(t2) * 1000)
            if trial == 0 {
                print(
                    "\(url.lastPathComponent) \(s.size) bytes \(d.blocks.count) blocks \(d.headings.count) headings \(hits.count) hits \(d.copy().utf8.count) copy bytes"
                )
                if s.size < 2048 { print(d.copy()) }
            }
        } catch {
            print("\(url.lastPathComponent) \(error)")
            break
        }
    }
    for (k, v) in [("core", times), ("search", searches)] where !v.isEmpty {
        let a = v.sorted()
        print(
            String(
                format: "%@ n %d P50 %.2f P95 %.2f max %.2f ms", k, a.count, a[(a.count - 1) / 2],
                a[Int(ceil(Double(a.count) * 0.95)) - 1], a.last!))
    }
}
