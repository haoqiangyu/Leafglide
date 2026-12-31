import CImageHTTP
import Foundation

/// Each download occupies one of the three decoding slots. Stream chunks
/// rather than buffering an unbounded response or iterating byte by byte.
final class ImageDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit = 12 << 20
    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var task: URLSessionDataTask?
    private var stopped = false
    // One writer per transfer: the HTTPS delegate queue or the synchronous HTTP worker.
    private var buffer = Data()
    private var accepted = false
    private var complete = false

    func cancel() {
        let active = lock.withLock {
            stopped = true
            return task
        }
        active?.cancel()
    }
    func fetch(_ url: URL, configuration: URLSessionConfiguration) -> Data? {
        guard let site = RemoteImageSite(url) else { return nil }
        if !site.secure {
            // Rebuild the authority from the validated origin so Foundation and
            // the HTTP client cannot disagree about which site was approved.
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            let target = "http://" + site.address + parts.percentEncodedPath
                + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
            let context = Unmanaged.passUnretained(self).toOpaque()
            let ok = leaf_image_http(target, limit, context, { context, bytes, count in
                guard let context, let bytes else { return false }
                let job = Unmanaged<ImageDownload>.fromOpaque(context).takeUnretainedValue()
                job.buffer.append(bytes.assumingMemoryBound(to: UInt8.self), count: count)
                return true
            }, { context in
                guard let context else { return true }
                let job = Unmanaged<ImageDownload>.fromOpaque(context).takeUnretainedValue()
                return job.lock.withLock { job.stopped }
            })
            return ok ? buffer : nil
        }
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 12
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer {
            lock.withLock { task = nil }
            session.invalidateAndCancel()
        }
        let request = session.dataTask(with: url)
        let allowed = lock.withLock {
            task = request
            return !stopped
        }
        guard allowed else { return nil }
        request.resume()
        guard done.wait(timeout: .now() + 14) == .success, complete else { return nil }
        return buffer
    }
    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        accepted =
            (response as? HTTPURLResponse)?.statusCode == 200
            && response.expectedContentLength <= limit
        completionHandler(accepted ? .allow : .cancel)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard accepted, data.count <= limit - buffer.count else {
            accepted = false
            dataTask.cancel()
            return
        }
        buffer.append(data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        complete = accepted && error == nil
        done.signal()
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
