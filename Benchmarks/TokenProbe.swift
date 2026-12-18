import CryptoKit
import Darwin
import Foundation

// Compile into ReaderCore to compare the same packet that the worker sends.
// Never start AppKit or write a pasteboard. Digests are consumed in-memory
// by the parent and are excluded from the archived benchmark.
@main
struct TokenProbe {
    static func peak(current: Bool = false) -> Int64 {
        var stats = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        precondition(result == KERN_SUCCESS)
        return current ? Int64(stats.phys_footprint) : stats.ledger_phys_footprint_peak
    }

    static var stages = [[UInt64]]()
    static var previous: UInt64 = 0
    static func checkpoint(_ id: UInt64) {
        let now = DispatchTime.now().uptimeNanoseconds
        if previous != 0 { stages.append([id, now - previous, UInt64(peak())]) }
        previous = now
    }

    static func main() {
        // Mirror the reader's off-main parse lane when comparing worker
        // handoff times. A child has no arguments and runs directly.
        if CommandLine.arguments.count > 1,
            let mode = ProcessInfo.processInfo.environment["LEAF_PROBE_QUEUE"],
            mode == "automatic" || mode == "forced"
        {
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            queue.qualityOfService = .userInitiated
            queue.addOperation {
                precondition(!Thread.isMainThread)
                runOrExit()
            }
            queue.waitUntilAllOperationsAreFinished()
            return
        }
        runOrExit()
    }

    static func runOrExit() {
        do {
            try run()
        } catch {
            fputs("Parser probe failed to read or process input.\n", stderr)
            exit(65)
        }
    }

    static func run() throws {
        if CommandLine.arguments.count == 1 {
            if CommandLine.arguments[0].hasSuffix("-worker") { ParserService.runWorker() }
            exit(64)
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let automatic = ProcessInfo.processInfo.environment["LEAF_PROBE_QUEUE"] == "automatic"
        let configured = ProcessInfo.processInfo.environment["LEAF_CORE_WORKER"]
        var workerMiB = 0.0
        let start = DispatchTime.now().uptimeNanoseconds
        previous = start
        let source = try Source(Data(contentsOf: url), url: url)
        let worker = automatic && !source.prefersWorker ? nil : configured
        if let worker, ProcessInfo.processInfo.environment["LEAF_PROBE_CYCLES"] == "100" {
            try cycles(source, executable: URL(fileURLWithPath: worker))
            return
        }
        let snapshot: Snapshot
        if let worker {
            snapshot = try ParserService.parse(
                source, preserveBreaks: false, executable: URL(fileURLWithPath: worker),
                cancelled: { false }, measured: { workerMiB = $0 })
        } else {
            if automatic { checkpoint(10) }
            snapshot = try MarkdownAdapter.parse(source)
            if automatic { checkpoint(11) }
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        let parsePeak = peak()
        let copied = snapshot.copy()
        let copyPeak = peak()
        let packet = try SnapshotPacket()
        if worker != nil {
            // The child has a clean environment and random hash seed.
            // Canonicalize only the verification packet, after measurement.
            let destinations = snapshot.targets
            let targets = Dictionary(
                uniqueKeysWithValues: destinations.keys.sorted().map {
                    ($0, destinations[$0]!)
                })
            try packet.encode(
                Snapshot(
                    source: source, body: snapshot.body, blocks: snapshot.blocks, headings: snapshot.headings,
                    metadata: snapshot.metadata, targets: targets, objects: snapshot.objects,
                    imageFallbacks: snapshot.imageFallbacks, indexAnchors: false))
        } else {
            try packet.encode(snapshot)
        }
        var digest = Data()
        packet.send { digest = Data(SHA256.hash(data: $0)) }
        var record: [String: Any] = [
            "ns": elapsed, "parsePeak": parsePeak, "copyPeak": copyPeak, "bytes": source.size,
            "blocks": snapshot.blocks.count, "objects": snapshot.objects.count,
            "copyBytes": copied.utf8.count, "bodyUnits": snapshot.body.length,
            "marker": Search.matches(in: snapshot.body, query: "GLIDE-END").count,
            "modelDigest": digest.base64EncodedString(),
            "copyDigest": Data(SHA256.hash(data: Data(copied.utf8))).base64EncodedString(),
        ]
        if worker != nil { record["workerMiB"] = workerMiB }
        if !stages.isEmpty { record["stages"] = stages }
        print(String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self))
    }
}

extension TokenProbe {
    // One receiver, a fresh parser on every request. Sample after releasing
    // each response. No path, digest or copied document enters the record.
    static func cycles(_ source: Source, executable: URL) throws {
        var expected: Data?
        var log = [[String: Int64]]()
        for _ in 0..<100 {
            stages.removeAll(keepingCapacity: true)
            previous = DispatchTime.now().uptimeNanoseconds
            var worker = 0.0
            let elapsed = try autoreleasepool { () throws -> Int64 in
                let start = previous
                let doc = try ParserService.parse(
                    source, preserveBreaks: false, executable: executable,
                    cancelled: { false }, measured: { worker = $0 })
                let time = DispatchTime.now().uptimeNanoseconds - start
                let copy = Data(SHA256.hash(data: Data(doc.copy().utf8)))
                if let expected { precondition(copy == expected) } else { expected = copy }
                return Int64(time)
            }
            let handles = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
            log.append([
                "ns": elapsed, "descriptors": Int64(handles),
                "current": peak(current: true), "peak": peak(),
                "worker": Int64(worker * 1048576),
            ])
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: log), as: UTF8.self))
    }
}
