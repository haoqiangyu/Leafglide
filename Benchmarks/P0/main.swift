// Standalone probe compiled against either the frozen or candidate ReaderCore.
// No foreground UI, application preferences or real user files.
import CryptoKit
import Foundation

let args = CommandLine.arguments

func tick() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func ms(_ start: UInt64) -> Double { Double(tick() - start) / 1e6 }
func emit(_ value: [String: Any]) throws {
    print(String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self))
}
func digest(_ data: Data) -> String { Data(SHA256.hash(data: data)).base64EncodedString() }
func footprint() -> Double {
    var info = task_vm_info_data_t()
    var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / 4)
    let status = withUnsafeMutablePointer(to: &info) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
        }
    }
    precondition(status == KERN_SUCCESS)
    return Double(info.ledger_phys_footprint_peak) / 1048576
}

// Instrumented copies only write these counters during serial core trials.
let serialTrial = args.count > 1 && args[1] == "core"
var phases = [String: Double]()
func stage(_ name: String, _ start: UInt64) {
    if serialTrial { phases[name, default: 0] += ms(start) }
}

if args.count == 1 || args.dropFirst().elementsEqual(["--refresh"]) { ParserService.runWorker() }
let url = URL(fileURLWithPath: args[2])
switch args[1] {
case "core", "open", "check":
    for i in 0..<Int(args[3])! {
        try autoreleasepool {
            phases = [:]
            let start = tick()
            let source = try args[1] == "open" ? FileReader.read(url) : Source(Data(contentsOf: url), url: url)
            phases["source"] = ms(start)
            let doc: Snapshot
            if args[1] == "open", source.prefersWorker {
                doc = try ParserService.parse(source, preserveBreaks: false, executable: URL(fileURLWithPath: args[0]),
                                              cancelled: { false }) { phases["childMiB"] = $0 }
            } else {
                #if LEAF_CHECK_REFRESH
                    if args[1] == "check" && source.prefersWorker
                        && ProcessInfo.processInfo.environment["LEAF_CHECK_REFRESH"] == "1" {
                        doc = try MarkdownAdapter.parse(source, preserveBreaks: i == 1, compact: true, refreshing: true)
                    } else {
                        doc = try MarkdownAdapter.parse(source, preserveBreaks: args[1] == "check" && i == 1)
                    }
                #else
                    doc = try MarkdownAdapter.parse(source, preserveBreaks: args[1] == "check" && i == 1)
                #endif
            }
            phases["total"] = ms(start)
            phases["peakMiB"] = footprint()
            if args[1] == "check" {
                let packet = try SnapshotPacket()
                try packet.encode(doc)
                var hash = SHA256()
                packet.send { hash.update(bufferPointer: $0) }
                try emit(["packet": Data(hash.finalize()).base64EncodedString(),
                          "copy": digest(Data(doc.copy().utf8)), "blocks": doc.blocks.count])
            } else {
                precondition(doc.body.length > 0)
                try emit(phases)
            }
        }
    }
case "stress":
    let lanes = Int(args[3])!
    let small = URL(fileURLWithPath: args[4])
    let scope = FolderTextSearch.Scope.folder(url, hidden: false)
    let queue = DispatchQueue(label: "p0.search", qos: .utility)
    for round in 0..<100 {
        let ready = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let stop = Operation()
        queue.async {
            defer { done.signal() }
            var announced = false
            let cancelled = {
                if !announced { ready.signal(); announced = true }
                return stop.isCancelled
            }
            do {
                #if FROZEN_CORE
                try FolderTextSearch.scan(scope, query: "absent", exact: true, preserve: false, language: .english,
                                          cancelled: cancelled) { _ in preconditionFailure() }
                #else
                try FolderTextSearch.scan(scope, query: "absent", exact: true, preserve: false, language: .english,
                                          lanes: lanes, cancelled: cancelled) { _ in preconditionFailure() }
                #endif
                preconditionFailure("scan finished before cancellation")
            } catch is CancellationError {
            } catch { fatalError("unexpected scan error") }
        }
        precondition(ready.wait(timeout: .now() + 5) == .success)
        usleep(8000)
        let start = tick()
        let opening = try autoreleasepool { try MarkdownAdapter.parse(FileReader.read(small)).body.length }
        precondition(opening > 0)
        let elapsed = ms(start)
        let cancel = tick()
        stop.cancel()
        precondition(done.wait(timeout: .now() + 5) == .success)
        let delay = ms(cancel)
        try emit(["trial": round, "opening": elapsed, "cancel": delay, "peakMiB": footprint()])
    }
case "folder":
    let cpu = clock()
    let start = tick()
    var first: Double?
    var hits = 0, skipped = 0, truncated = false
    var groups = [FolderTextSearch.Group]()
    let lanes = Int(args[3])!
    let scope = FolderTextSearch.Scope.folder(url, hidden: false)
    func collect(_ batch: FolderTextSearch.Batch) {
        if first == nil && !batch.groups.isEmpty { first = ms(start) }
        groups += batch.groups
        skipped += batch.skipped
        truncated = truncated || batch.truncated
    }
    #if FROZEN_CORE
    try FolderTextSearch.scan(scope, query: args[4], exact: true, preserve: false, language: .english,
                              cancelled: { false }, deliver: collect)
    #else
    try FolderTextSearch.scan(scope, query: args[4], exact: true, preserve: false, language: .english,
                              lanes: lanes, cancelled: { false }, deliver: collect)
    #endif
    var row: [String: Any] = ["total": ms(start), "peakMiB": footprint(), "skipped": skipped, "truncated": truncated]
    row["cpuMs"] = Double(clock() - cpu) * 1000 / Double(CLOCKS_PER_SEC)
    if let first { row["first"] = first }
    var bytes = Data()
    for group in groups {
        bytes.append(group.digest)
        bytes.append(contentsOf: group.url.lastPathComponent.utf8)
        for h in group.hits {
            let e = h.excerpt
            bytes.append(try JSONEncoder().encode([NSStringFromRange(h.range), e.section, e.before, e.match, e.after]))
        }
        hits += group.hits.count
    }
    row["hits"] = hits
    row["ordered"] = digest(bytes)
    try emit(row)
default: fatalError("unknown mode")
}
