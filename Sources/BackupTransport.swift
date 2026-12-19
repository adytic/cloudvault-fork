import Foundation
import UIKit

struct UploadTicket: Codable {
    let item: UUID
    let channel: String
    let index: Int
    let paired: Bool
    let size: Int64
    let bot: String
    let username: String?
    let fingerprint: String?
    let body: String
    let wifiOnly: Bool
}

struct UploadReceipt: Codable {
    let ticket: UploadTicket
    let message: Int
    let file: String
    let thumbnail: String?
}

final class BackupAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackupTransport.identifier else { completionHandler(); return }
        BackupTransport.shared.connect(completionHandler)
    }

    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        Store.shared.unlockUploads()
    }
}

// A single, stable session lets iOS own in-flight files while Swift tasks are
// suspended. All delegate events and queue mutations are serialized on main.
@MainActor
final class BackupTransport: NSObject, @preconcurrency URLSessionDataDelegate {
    static let shared = BackupTransport()
    static let identifier = "com.adit.cloudvaultfork.media-upload"
    private var wake: (() -> Void)?
    private var waiting = [Int: CheckedContinuation<TelegramMessage, Error>]()
    private var progress = [Int: (Int64, Int64) -> Void]()
    private var responses = [Int: Data]()
    private var restored = [Int: UUID]()
    private var finishedWhileConnecting = Set<Int>()
    private(set) var ready = false
    var hasRestored: Bool { !restored.isEmpty }
    func owns(_ id: UUID) -> Bool { restored.values.contains(id) }

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForResource = 3600
        config.httpShouldSetCookies = false
        config.urlCache = nil
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    func connect(_ completion: @escaping () -> Void) {
        wake = completion
        _ = session
    }

    func restore() async {
        let tasks = await session.allTasks
        for task in tasks where !finishedWhileConnecting.contains(task.taskIdentifier) {
            guard let ticket = ticket(task) else { task.cancel(); continue }
            restored[task.taskIdentifier] = ticket.item
        }
        finishedWhileConnecting.removeAll()
        ready = true
        if Store.shared.uploadPaused { cancelRestored() }
        for id in Set(restored.values) where Store.shared.item(id: id)?.status == .paused {
            cancelRestored(id)
        }
        Store.shared.unlockUploads()
    }

    private func ticket(_ task: URLSessionTask) -> UploadTicket? {
        guard let description = task.taskDescription else { return nil }
        return try? JSONDecoder().decode(UploadTicket.self, from: Data(description.utf8))
    }

    func cancelRestored(_ id: UUID? = nil) {
        let keys = Set(restored.filter { id == nil || $0.value == id }.keys)
        Task {
            for task in await session.allTasks where keys.contains(task.taskIdentifier) { task.cancel() }
        }
    }

    func upload(_ prepared: PreparedDocumentUpload, api: TelegramAPI, ticket: UploadTicket,
                report: @escaping (Int64, Int64) -> Void) async throws -> TelegramMessage {
        try Task.checkCancellation()
        let description = String(decoding: try JSONEncoder().encode(ticket), as: UTF8.self)
        var request = api.documentRequest(prepared)
        request.allowsCellularAccess = !ticket.wifiOnly
        let task = session.uploadTask(with: request, fromFile: prepared.bodyURL)
        task.taskDescription = description
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting[task.taskIdentifier] = continuation
                progress[task.taskIdentifier] = report
                task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent sent: Int64, totalBytesExpectedToSend total: Int64) {
        progress[task.taskIdentifier]?(sent, total)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = dataTask.taskIdentifier
        guard (responses[id]?.count ?? 0) + data.count <= 2_000_000 else { dataTask.cancel(); return }
        responses[id, default: Data()].append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let id = task.taskIdentifier
        if !ready { finishedWhileConnecting.insert(id) }
        let continuation = waiting.removeValue(forKey: id)
        progress[id] = nil
        restored[id] = nil
        let bytes = responses.removeValue(forKey: id) ?? Data()
        let context = ticket(task)
        defer {
            if continuation == nil, let name = context?.body, name.hasPrefix("multipart-"),
               name == (name as NSString).lastPathComponent {
                try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(name))
            }
            if continuation == nil && ready { Store.shared.unlockUploads() }
        }
        do {
            if let error { throw error }
            let message = try TelegramAPI.decodeDocument(bytes)
            guard let context else { throw UploadReceiptError.missingTicket }
            let file = try message.backupFile(expectedSize: context.size)
            let receipt = UploadReceipt(ticket: context, message: message.messageId, file: file.fileId,
                                        thumbnail: file.thumbnail?.fileId)
            Store.shared.acceptReceipt(receipt)
            continuation?.resume(returning: message)
        } catch {
            // Restored URLSession tasks have no in-memory upload worker.
            if continuation == nil, let context, let issue = error as? UploadReceiptError {
                Store.shared.rejectRestoredReceipt(context, issue: issue)
            }
            continuation?.resume(throwing: error)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let completion = wake
        wake = nil
        BackupActivity.shared.refresh(Store.shared)
        completion?()
    }
}
