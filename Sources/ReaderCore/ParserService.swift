import Darwin
import Foundation

// The main process owns the coordinated file and the original Source. Each
// large parse starts a single-use, sandbox-inheriting child with two pipes.
// In particular the child never needs a file URL or bookmark.
public enum ParserService {
    static let maximumInput = FileReader.snapshotBudget
    public static let threshold = 3 << 20
    public static var bundledWorker: URL? {
        Bundle.main.url(forAuxiliaryExecutable: "LeafglideParser")
    }
    static func write(_ fd: Int32, _ bytes: UnsafeRawBufferPointer) throws {
        var i = 0
        while i < bytes.count {
            let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: i), bytes.count - i)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw Failure.unreadable }
            i += n
        }
    }
    static func read(_ fd: Int32, _ bytes: UnsafeMutableRawBufferPointer) throws {
        var i = 0
        while i < bytes.count {
            let n = Darwin.read(fd, bytes.baseAddress!.advanced(by: i), bytes.count - i)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw Failure.unreadable }
            i += n
        }
    }
    static func number(_ fd: Int32) throws -> UInt64 {
        var v: UInt64 = 0
        try withUnsafeMutableBytes(of: &v) { try read(fd, $0) }
        return v
    }
    static func sendNumber(_ fd: Int32, _ value: UInt64) throws {
        try withUnsafeBytes(of: value) { try write(fd, $0) }
    }
    private static func peak() -> UInt64 {
        var stats = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &stats) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
            }
        }
        return status == KERN_SUCCESS ? UInt64(max(0, stats.ledger_phys_footprint_peak)) : 0
    }
    // A fixed hint for the single-use child. No file identity or document
    // data in argv. Older helpers can ignore it and use the same wire format.
    private static let refreshArgument = "--refresh"
    public static func runWorker() -> Never {
        // An extra resource ceiling for unexpected non-cooperative parser work.
        let guardTimer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        guardTimer.setEventHandler {
            if peak() > 384 << 20 { _exit(65) }
        }
        guardTimer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(25))
        guardTimer.resume()
        defer { guardTimer.cancel() }
        do {
            let header = try number(STDIN_FILENO)
            if header == RasterService.command {
                try RasterService.runWorker()
                try sendNumber(STDOUT_FILENO, peak())
                _exit(0)
            }
            guard header >> 1 <= maximumInput else { throw Failure.complexity }
            let size = Int(header >> 1)
            let packet = try autoreleasepool {
                var input = Data(count: size)
                try input.withUnsafeMutableBytes { try read(STDIN_FILENO, $0) }
                let source = try Source(input, url: URL(fileURLWithPath: "/snapshot.md"))
                input = Data()
                #if LEAF_BENCH
                    MarkdownAdapter.willParse = { _ in try? sendNumber(STDOUT_FILENO, UInt64.max) }
                #endif
                // The worker only writes the packet. Its receiver builds the
                // positioning index directly over the final UTF-16 buffer.
                let snapshot = try MarkdownAdapter.parse(
                    source, preserveBreaks: header & 1 != 0,
                    compact: true, indexAnchors: false,
                    refreshing: CommandLine.arguments.dropFirst().elementsEqual([refreshArgument]))
                if size >= threshold { _ = malloc_zone_pressure_relief(nil, 0) }
                return try SnapshotPacket.Response(snapshot)
            }
            try sendNumber(STDOUT_FILENO, UInt64(packet.count))
            try packet.send { try write(STDOUT_FILENO, $0) }
            try sendNumber(STDOUT_FILENO, peak())
            _exit(0)
        } catch Failure.complexity { _exit(65) } catch { _exit(66) }
    }

    // Both protocols use a single request per child. Cancellation, timeouts,
    // pipe lifetime and reaping must apply to image work as well as Markdown.
    static func exchange<T>(
        executable: URL, cancelled: @escaping () -> Bool, measured: ((Double) -> Void)?,
        refreshing: Bool = false, request: (Int32, Int32, FileHandle) throws -> T
    ) throws -> T {
        if cancelled() { throw CancellationError() }
        let proc = Process()
        let input = Pipe()
        let output = Pipe()
        proc.executableURL = executable
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = FileHandle.nullDevice
        proc.environment = [:]
        if refreshing { proc.arguments = [refreshArgument] }
        let fromChild = output.fileHandleForReading.fileDescriptor
        let toChild = input.fileHandleForWriting.fileDescriptor
        guard fcntl(toChild, F_SETNOSIGPIPE, 1) != -1 else { throw Failure.parser }
        // Wait for the actual exit notification. Process.waitUntilExit()
        // spins the caller's run loop and can leave a work lane occupied
        // long after the last response byte. Arm before run for fast exits.
        let exited = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in exited.signal() }
        do { try proc.run() } catch { throw Failure.parser }
        let deadline = DispatchTime.now() + 15
        let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        watchdog.setEventHandler {
            if (cancelled() || DispatchTime.now() > deadline) && proc.isRunning { proc.terminate() }
        }
        watchdog.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(15))
        watchdog.resume()
        defer {
            watchdog.cancel()
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
        }
        let result: T
        let peakBytes: UInt64
        do {
            result = try request(toChild, fromChild, input.fileHandleForWriting)
            peakBytes = try number(fromChild)
        } catch {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            exited.wait()
            if cancelled() { throw CancellationError() }
            if proc.terminationStatus == 65 || DispatchTime.now() >= deadline { throw Failure.complexity }
            throw Failure.parser
        }
        exited.wait()
        if cancelled() { throw CancellationError() }
        guard proc.terminationStatus == 0 else { throw Failure.parser }
        measured?(Double(peakBytes) / 1_048_576)
        return result
    }

    public static func parse(
        _ source: Source, preserveBreaks: Bool, executable: URL, refreshing: Bool = false,
        cancelled: @escaping () -> Bool, measured: ((Double) -> Void)? = nil
    ) throws -> Snapshot {
        let packet = try exchange(
            executable: executable, cancelled: cancelled, measured: measured, refreshing: refreshing
        ) {
            toChild, fromChild, handle in
            try sendNumber(toChild, UInt64(source.size) * 2 + (preserveBreaks ? 1 : 0))
            var text = source.text
            if text.utf8.count != source.size {
                try [UInt8(239), 187, 191].withUnsafeBytes { try write(toChild, $0) }
            }
            try text.withUTF8 { try write(toChild, UnsafeRawBufferPointer($0)) }
            try handle.close()
            #if LEAF_BENCH
                PipelineClock.mark("inputSent")
            #endif
            var size = try number(fromChild)
            #if LEAF_BENCH
                if size == UInt64.max {
                    PipelineClock.mark("workerReady")
                    MarkdownAdapter.willParse?(source.url)
                    size = try number(fromChild)
                }
            #endif

            #if LEAF_BENCH
                PipelineClock.mark("workerEncoded")
            #endif
            guard size > 0 && size <= SnapshotPacket.limit else { throw Failure.complexity }
            let packet = try SnapshotPacket(capacity: Int(size))
            try packet.receive { try read(fromChild, $0) }
            #if LEAF_BENCH
                PipelineClock.mark("received")
            #endif
            return packet
        }
        return try packet.decodeOnce(source, cancelled: cancelled)
    }
}
