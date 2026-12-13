import Foundation
import ParcelAppCore
import ParcelKit

/// Two-phase foreground refresh. Return to the Android caller at the first page
/// that needs WebView, then continue with the matching webResult. The shared
/// refresh engine already queues web trackers one at a time.
@ParcelStoreActor
final class AndroidBrowser: WebPageCapture {
    private struct Capture {
        var id: String
        var request: WebCaptureRequest
        var reply: CheckedContinuation<WebCaptureResult, Error>
    }

    private var active = false
    private var queued: [@ParcelStoreActor () async -> Void] = []
    private var pending: Capture?
    private var checkpoint: CheckedContinuation<Void, Never>?
    private var timer: Task<Void, Never>?

    var next: Object? {
        guard let pending else { return nil }
        return ["id": pending.id, "pageURL": pending.request.pageURL.absoluteString,
                "responseMarker": pending.request.responseMarker, "timeout": pending.request.timeout]
    }

    func run(_ operation: @escaping @ParcelStoreActor () async -> Void) async {
        queued.append(operation)
        guard !active else { return }
        active = true
        Task { @ParcelStoreActor in
            while !self.queued.isEmpty {
                let nextOperation = self.queued.removeFirst()
                await nextOperation()
            }
            self.active = false
            self.signal()
        }
        await waitForCheckpoint()
    }

    func capture(_ request: WebCaptureRequest) async throws -> WebCaptureResult {
        guard active, pending == nil else { throw WebCaptureError.unavailable }
        let id = UUID().uuidString
        return try await withCheckedThrowingContinuation { continuation in
            pending = Capture(id: id, request: request, reply: continuation)
            timer = Task { @ParcelStoreActor in
                do { try await Task.sleep(for: .seconds(request.timeout + 5)) }
                catch { return }
                self.resolve(id, result: .failure(WebCaptureError.unavailable))
            }
            signal()
        }
    }

    func respond(_ args: Object) async {
        let id = args.string("id")
        guard pending?.id == id else { return }
        let body = args.string("body")
        if args.bool("unavailable") {
            resolve(id, result: .failure(WebCaptureError.unavailable))
        } else if body.utf8.count > 4_194_304 || body.isEmpty {
            resolve(id, result: .failure(WebCaptureError.noData(L("strona nie odpowiedziała"))))
        } else {
            let code = args["status"] as? Int ?? 0
            resolve(id, result: .success(WebCaptureResult(status: code, body: Data(body.utf8))))
        }
        await waitForCheckpoint()
    }

    private func resolve(_ id: String, result: Result<WebCaptureResult, Error>) {
        guard let current = pending, current.id == id else { return }
        timer?.cancel()
        timer = nil
        pending = nil
        current.reply.resume(with: result)
    }

    private func waitForCheckpoint() async {
        if active, pending == nil {
            await withCheckedContinuation { checkpoint = $0 }
        }
    }

    private func signal() {
        let waiting = checkpoint
        checkpoint = nil
        waiting?.resume()
    }
}
