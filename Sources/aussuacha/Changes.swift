import Foundation

// Only immutable state crosses from the gallery to the directory reader.
private struct FileSnapshot {
    let source: Source
    let row: GalleryRow
    let issue: String?
    let failed: Bool

    init(_ shot: Shot) {
        source = shot.source
        row = GalleryRow(shot)
        issue = shot.issue
        failed = shot.unreadable
    }

    func matches(_ item: Source) -> Bool {
        guard item.sidecar == source.sidecar, item.issue == source.issue else { return false }
        if let revision = row.revision, issue == nil {
            return XMPState.revision(item.sidecar) == revision
        }
        do {
            let state = try XMPState.read(item.sidecar)
            return state == row.state && issue == item.issue
        } catch {
            return issue == error.localizedDescription
        }
    }
}

private struct FolderUpdate {
    var unchanged = Set<String>()
    var arrivals = [Record]()
    var skipped = Set<String>()
}

extension Session {
    private func snapshot() -> [String: FileSnapshot] {
        Dictionary(uniqueKeysWithValues: shots.map { ($0.id, FileSnapshot($0)) })
    }

    var canRescan: Bool { folder != nil && !scanning && !reloading && !busy && panel == nil }

    // Keep the photo on screen while the scan runs. Unchanged shots retain
    // their previews, in-flight analysis jobs, selection and undo references.
    func rescan() {
        guard canRescan, let folder else { return }
        guard notesReady else {
            open(folder)
            return
        }
        polling?.cancel()
        reloading = true
        let run = scan
        let version = writeVersion
        let before = snapshot()
        let op = BlockOperation()
        op.addExecutionBlock { [weak self, weak op, weak run] in
            guard let self, let op, let run else { return }
            let result = Result { () -> FolderUpdate in
                var update = FolderUpdate()
                let files = try Source.list(
                    folder, skipped: { update.skipped.insert($0.path) },
                    cancelled: { op.isCancelled })
                for file in files {
                    if op.isCancelled { throw CancellationError() }
                    autoreleasepool {
                        if let old = before[file.id], !old.failed, old.matches(file) {
                            update.unchanged.insert(file.id)
                        } else {
                            update.arrivals.append(self.cache.record(file, indexed: before[file.id]?.row))
                        }
                    }
                }
                return update
            }
            DispatchQueue.main.async {
                self.finishRescan(result, run: run, version: version)
            }
        }
        run.queue.addOperation(op)
    }

    private func finishRescan(_ result: Result<FolderUpdate, Error>, run: Scan, version: Int) {
        guard scan === run else { return }
        // Never replace a snapshot under a confirmation dialog or mix in
        // stale metadata if a rating was saved during the scan.
        if busy || panel != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.finishRescan(result, run: run, version: version)
            }
            return
        }
        reloading = false
        guard version == writeVersion else {
            rescan()
            return
        }
        switch result {
        case .failure(let error):
            needsReload = true
            problem(error.localizedDescription) { self.rescan() }
        case .success(let update):
            let oldPaths = Set(shots.map { $0.source.url })
            let newPaths = Set(update.arrivals.map { $0.source.url })
            let added = newPaths.subtracting(oldPaths).count
            let modified = update.arrivals.count - added
            let removed = shots.count - update.unchanged.count - modified
            let current = selected?.source.url
            let replaced = shots.filter { !update.unchanged.contains($0.id) }
            if !replaced.isEmpty {
                // Undo records hold concrete Shot and sidecar references.
                // Discard them when the corresponding files no longer match.
                let stale = Set(replaced.map(\.id))
                for id in stale { scan.jobs.removeValue(forKey: id)?.cancel() }
                let touchesStale: (ChangeSet) -> Bool = { change in
                    change.choices.contains { stale.contains($0.shot.id) }
                }
                if history.contains(where: touchesStale) || future.contains(where: touchesStale) {
                    history.removeAll()
                    future.removeAll()
                }
                shots.removeAll { stale.contains($0.id) }
                analyzed = shots.reduce(0) { $0 + (($1.analysis != nil || $1.unreadable) ? 1 : 0) }
                failed = shots.filter(\.unreadable).count
            }
            if update.skipped.isEmpty { forget(Set(replaced.map(\.name))) }
            appendRecords(update.arrivals)
            flushIndex()
            total = shots.count
            marked.formIntersection(shots.map(\.id))
            skippedPaths = update.skipped
            needsReload = false
            cameras = Set(shots.map(\.camera)).sorted()
            regroup(force: !replaced.isEmpty, prefer: shots.first { $0.source.url == current })
            scheduleCheck()
            var summary = [String]()
            if added > 0 { summary.append(added == 1 ? "1 new photo" : "\(added) new photos") }
            if modified > 0 { summary.append("\(modified) updated") }
            if removed > 0 { summary.append("\(removed) no longer in this folder") }
            notify(summary.isEmpty ? "Folder is up to date" : summary.joined(separator: " · "))
        }
    }

    // Network volumes do not reliably deliver vnode notifications. Compare a
    // fresh directory listing on the scan queue. Never interrupt an active edit.
    func scheduleCheck() {
        guard let folder, !scanning, !needsReload, !reloading else { return }
        let run = scan
        let tick = DispatchWorkItem { [weak self, weak run] in
            guard let self, let run, self.scan === run, !self.reloading else { return }
            if self.busy {
                self.scheduleCheck()
                return
            }
            let before = self.snapshot()
            let version = self.writeVersion
            let unreadable = self.skippedPaths
            run.queue.addOperation { [weak self, weak run] in
                guard let run else { return }
                let result: Bool
                do {
                    var skipped = Set<String>()
                    let files = try Source.list(folder, skipped: { skipped.insert($0.path) })
                    result =
                        skipped != unreadable || files.count != before.count
                        || files.contains { item in autoreleasepool { before[item.id]?.matches(item) != true } }
                } catch { result = true }
                DispatchQueue.main.async { [weak self] in
                    guard let self, run === self.scan, !self.reloading else { return }
                    if !self.busy && version == self.writeVersion && result {
                        self.needsReload = true
                    } else {
                        self.scheduleCheck()
                    }
                }
            }
        }
        polling = tick
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: tick)
    }
}
