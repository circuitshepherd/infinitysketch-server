import Foundation

/// The last `seq` each document reached here (`.revisions.json`: documentId → seq).
///
/// A `DocumentSession` counts its writes in `seq`, and a session ends when nobody has the document
/// open for a while — so the count started again at 1 after every pause, and the one number a
/// client has for "is this newer than what I saw" went backwards (the drawing agents' note B6,
/// 2026-11-24 and again 2026-11-29: seventeen writes counted to 17, the next batch answered
/// `seq 1`). A session now starts from the number recorded here, and every accepted write records
/// its own, so a document's `seq` only grows — across sessions and server restarts. `list_docs`
/// reports it as `revision`, which answers "has this document been written since I looked?"
/// without reading it (S19).
///
/// Never removed: a deleted document's id is not reused, and one a device re-creates goes on
/// counting. An unreadable file is treated as empty (the counts start again, as they always did).
///
/// `DocumentBirths`' shape: one small JSON file, read once, a lock for the writers.
final class DocumentRevisions: @unchecked Sendable {
    static let fileName = ".revisions.json"
    private let url: URL
    private let lock = NSLock()
    private var cache: [String: Int]?

    init(directory: URL) {
        url = directory.appendingPathComponent(Self.fileName)
    }

    func revision(of docId: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return loaded()[docId]
    }

    func all() -> [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return loaded()
    }

    /// Records `revision` when it is higher than what is recorded; a lower one changes nothing.
    func record(_ revision: Int, for docId: String) {
        lock.lock(); defer { lock.unlock() }
        var revisions = loaded()
        guard (revisions[docId] ?? 0) < revision else { return }
        revisions[docId] = revision
        cache = revisions
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do { try encoder.encode(revisions).write(to: url, options: .atomic) } catch {
            ServerLog.error("could not write the documents' revisions at \(url.path): \(error)")
        }
    }

    private func loaded() -> [String: Int] {
        if let cache { return cache }
        let read = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
        cache = read
        return read
    }
}
