import Foundation

/// Only immutable snapshots leave the main queue. A scan that gets
/// cancelled cannot remove entries that it never reached.
struct IndexChanges {
    var rows = [String: (Source, GalleryRow)]()
    var removed = Set<String>()
    var empty: Bool { rows.isEmpty && removed.isEmpty }
}

extension Session {
    func index(_ shot: Shot) {
        indexChanges.removed.remove(shot.name)
        indexChanges.rows[shot.name] = (shot.source, GalleryRow(shot))
    }

    func forget(_ names: Set<String>) {
        for name in names { indexChanges.rows.removeValue(forKey: name) }
        indexChanges.removed.formUnion(names)
    }

    // Coalesce Vision completions and rapid rating changes into short transactions.
    // Always drain on folder switches and quit, including a partially analyzed folder.
    func scheduleIndexWrite() {
        guard !indexChanges.empty else { return }
        if indexChanges.rows.count >= 128 { flushIndex(); return }
        guard indexWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.flushIndex() }
        indexWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }

    // Only the next folder open and quit wait for the writer. XMP edits
    // during review stay independent of database latency on a shared drive.
    func finishIndex() {
        flushIndex()
        let writer = indexQueue
        io.async { writer.sync {} }
    }

    func flushIndex() {
        indexWork?.cancel()
        indexWork = nil
        guard let folder, !indexChanges.empty else { return }
        let changes = indexChanges
        indexChanges = IndexChanges()
        let run = scan
        indexQueue.async { [weak self] in
            do {
                let db = try GalleryDatabase(GalleryDatabase.location(folder), create: true)
                try db.write(changes.rows, removing: changes.removed)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.scan === run else { return }
                    self.indexUnavailable = true
                }
            }
        }
    }

    var indexHelp: String {
        if indexUnavailable {
            return "Could not update the shared gallery index. Local caching still works. Check folder permissions."
        }
        if scanning { return "Checking photos and XMP sidecars in this folder and its subfolders." }
        let count = restoredRecords == 1 ? "1 photo" : "\(restoredRecords) photos"
        return "\(count) restored from the gallery index on open. "
            + "Press ⌘R to check for other reviewers’ changes."
    }
}
