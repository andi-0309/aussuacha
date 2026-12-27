import CryptoKit
import Darwin
import Foundation

struct XMPState: Equatable, Codable {
    fileprivate(set) var rating: Int?
    fileprivate(set) var label: String?
    fileprivate(set) var date: Date?
    // Keep only a fingerprint in the gallery, never a copy of every develop preset.
    fileprivate var digest: Data?

    // A changed inode or status time also catches editors that restore
    // the modification date. Unsafe sidecars must go through Sidecar.bytes.
    static func revision(_ url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return errno == ENOENT ? "missing" : nil }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size <= 64 * 1024 * 1024, access(url.path, R_OK) == 0 else { return nil }
        let m = info.st_mtimespec, c = info.st_ctimespec
        return "\(info.st_ino):\(info.st_size):\(m.tv_sec):\(m.tv_nsec):\(c.tv_sec):\(c.tv_nsec)"
    }

    /// Never associate the result of our edit with a later writer's timestamp.
    func verifiedRevision(_ url: URL) -> String? {
        guard let before = Self.revision(url) else { return nil }
        do {
            let hash = try Sidecar.bytes(at: url).map { Data(SHA256.hash(data: $0)) }
            return hash == digest && Self.revision(url) == before ? before : nil
        } catch { return nil }
    }

    static func read(_ url: URL) throws -> XMPState {
        guard let bytes = try Sidecar.bytes(at: url) else { return XMPState() }
        return try Packet(bytes, url).state
    }
}

struct XMPEdit {
    let url: URL
    let expected: XMPState
    let rating: Int?
    let label: String?
    let date: Date?

    init(url: URL, expected: XMPState, rating: Int? = nil, label: String? = nil, date: Date? = nil) {
        self.url = url
        self.expected = expected
        self.rating = rating
        self.label = label
        self.date = date
    }
}

struct XMPBatch {
    let states: [URL: XMPState]
    fileprivate let changes: [Change]
}

private struct Sidecar: LocalizedError {
    let url: URL
    let problem: String
    init(_ url: URL, _ problem: String) {
        self.url = url
        self.problem = problem
    }
    var errorDescription: String? { "\(url.lastPathComponent) – \(problem)" }

    static func bytes(at url: URL, writing: Bool = false) throws -> Data? {
        guard url.isFileURL, url.pathExtension.lowercased() == "xmp" else {
            throw Sidecar(url, "Only separate XMP sidecars are allowed.")
        }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw Sidecar(url, String(cString: strerror(errno)))
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
            throw Sidecar(url, "Linked or invalid sidecar.")
        }
        guard !writing || (info.st_mode & 0o222 != 0 && access(url.path, W_OK) == 0) else {
            throw Sidecar(url, "No write permission.")
        }
        guard info.st_size <= 64 * 1024 * 1024 else { throw Sidecar(url, "XMP sidecar exceeds 64 MB.") }
        let data = try handle.readToEnd() ?? Data()
        guard info.st_size == data.count else { throw Sidecar(url, "File is being modified.") }
        return data
    }
}

private enum Property: String, CaseIterable {
    case rating = "Rating"
    case label = "Label"
    case original = "DateTimeOriginal"
    case created = "DateCreated"
    case digitized = "CreateDate"

    var prefix: String {
        switch self {
        case .original: return "exif"
        case .created: return "photoshop"
        default: return "xmp"
        }
    }

    var uri: String {
        switch self {
        case .original: return "http://ns.adobe.com/exif/1.0/"
        case .created: return "http://ns.adobe.com/photoshop/1.0/"
        default: return "http://ns.adobe.com/xap/1.0/"
        }
    }

    init?(_ local: String, _ namespace: String) {
        guard let property = Self(rawValue: local), property.uri == namespace else { return nil }
        self = property
    }
}

// Camera times are civil times. Keep the existing precision and timezone suffix
// without interpreting the clock in the Mac's timezone.
private enum CivilDate {
    static let pattern = try! NSRegularExpression(
        pattern:
            #"^([0-9]{4})[-:]([0-9]{2})[-:]([0-9]{2})[T ]([0-9]{2}):([0-9]{2}):([0-9]{2})((?:\.[0-9]+)?(?:Z|[+-][0-9]{2}:?[0-9]{2})?)$"#
    )
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }()
    static func parse(_ text: String?) -> (Date, String)? {
        guard let s = text?.trimmingCharacters(in: .whitespacesAndNewlines) as NSString?,
            let m = pattern.firstMatch(in: s as String, range: NSRange(location: 0, length: s.length))
        else { return nil }
        func number(_ i: Int) -> Int? { Int(s.substring(with: m.range(at: i))) }
        let parts = DateComponents(
            year: number(1), month: number(2), day: number(3),
            hour: number(4), minute: number(5), second: number(6))
        guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts) else { return nil }
        return (date, s.substring(with: m.range(at: 7)))
    }
    static func encode(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
    }
}

/// XMLParser validates the entire packet and resolves XML entities. Locate the
/// original spans alongside its callbacks so even opaque Camera Raw edit trees,
/// processing instructions, comments, whitespace and prefix choices survive.
private final class Packet: NSObject, XMLParserDelegate {
    static let skeleton = Data(
        """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""/>
         </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
    private static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    private static let tag = try! NSRegularExpression(
        pattern: #"<(?:!--.*?-->|\?.*?\?>|!\[CDATA\[.*?\]\]>|[^!?'"><](?:[^"'><]|"[^"]*"|'[^']*')*>)"#,
        options: .dotMatchesLineSeparators)
    private static let attribute = try! NSRegularExpression(
        pattern: #"\s+([^\s=/>]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)

    private struct Field {
        let outer: NSRange
        let value: NSRange?
        let raw: String
    }
    private struct Node {
        let scope: [String: String]
        let range: NSRange
        let empty: Bool
        var rdf = false
        var description = false
        var field: Property?
        var text = ""
    }

    private let source: NSString
    private let text: String
    private let url: URL
    private var stack: [Node] = []
    private var fields: [Property: Field] = [:]
    private var anchor: Node?
    private var subject: String?
    private var cursor = 0
    private var failed = false
    private var hasRDF = false
    private(set) var state = XMPState()

    init(_ data: Data, _ url: URL) throws {
        self.url = url
        guard let text = String(data: data, encoding: .utf8), !text.contains("<!DOCTYPE"),
            !text.contains("\0"), !text.contains("<!ENTITY")
        else {
            throw Sidecar(url, "Unsafe XML or non-UTF-8 encoding.")
        }
        if let decl = text.range(of: #"^\uFEFF?<\?xml\s+[^?]*\?>"#, options: .regularExpression) {
            let header = String(text[decl]).lowercased()
            if header.contains("encoding"),
                header.range(of: #"encoding\s*=\s*['"](?:utf-8|utf8|us-ascii)['"]"#, options: .regularExpression)
                    == nil
            {
                throw Sidecar(url, "Only UTF-8 XMP is supported.")
            }
        }
        self.text = text
        source = text as NSString
        super.init()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        guard parser.parse(), parser.parserError == nil, !failed, stack.isEmpty, anchor != nil else {
            throw Sidecar(url, "Damaged, ambiguous or unsupported XMP. The file is unchanged.")
        }
        if let value = fields[.rating]?.raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard let n = Double(value), (-1...5).contains(n), n.rounded() == n else {
                throw Sidecar(url, "The existing rating is unsupported.")
            }
            state.rating = Int(n)
        }
        if let label = fields[.label]?.raw, !label.isEmpty { state.label = label }
        for key in [Property.original, .created, .digitized] {
            if let date = CivilDate.parse(fields[key]?.raw)?.0 {
                state.date = date
                break
            }
        }
        state.digest = Data(SHA256.hash(data: data))
    }

    private func nextTag() -> NSRange? {
        while let m = Self.tag.firstMatch(
            in: text,
            range: NSRange(location: cursor, length: source.length - cursor))
        {
            cursor = NSMaxRange(m.range)
            let first = source.character(at: m.range.location + 1)
            if first != 33 && first != 63 { return m.range }  // skip comments, CDATA and processing instructions
        }
        return nil
    }

    private func fail(_ parser: XMLParser) {
        failed = true
        parser.abortParsing()
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes attrs: [String: String]
    ) {
        guard let span = nextTag(), stack.last?.field == nil, stack.count < 128 else { return fail(parser) }
        var scope = stack.last?.scope ?? ["xml": "http://www.w3.org/XML/1998/namespace"]
        for (k, v) in attrs {
            if k == "xmlns" { scope[""] = v } else if k.hasPrefix("xmlns:") { scope[String(k.dropFirst(6))] = v }
        }
        func expand(_ key: String, element: Bool) -> (String, String)? {
            let pair = key.split(separator: ":", omittingEmptySubsequences: false)
            if pair.count == 1 { return (key, element ? scope[""] ?? "" : "") }
            guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty,
                let uri = scope[String(pair[0])], !uri.isEmpty
            else { return nil }
            return (String(pair[1]), uri)
        }
        guard let (local, ns) = expand(name, element: true) else { return fail(parser) }
        var node = Node(scope: scope, range: span, empty: source.character(at: NSMaxRange(span) - 2) == 47)
        if ns == Self.rdf && local == "RDF" && stack.count <= 1 {
            guard !hasRDF else { return fail(parser) }
            node.rdf = true
            hasRDF = true
        } else if stack.isEmpty {
            guard ns == "adobe:ns:meta/" && ["xmpmeta", "xapmeta"].contains(local) else { return fail(parser) }
        } else if stack.last?.rdf == true {
            guard ns == Self.rdf, local == "Description" else { return fail(parser) }
            node.description = true
            if anchor == nil { anchor = node }
        } else if stack.last?.description == true {
            node.field = Property(local, ns)
        }
        var about = ""
        var seen = Set<String>()
        for (k, v) in attrs where k != "xmlns" && !k.hasPrefix("xmlns:") {
            guard let (a, uri) = expand(k, element: false), seen.insert(uri + "\0" + a).inserted,
                node.field == nil
            else { return fail(parser) }
            guard node.description else { continue }
            if uri == Self.rdf && a == "about" { about = v }
            guard let key = Property(a, uri) else { continue }
            guard fields[key] == nil,
                let attr = Self.attribute.matches(in: text, range: span)
                    .first(where: { source.substring(with: $0.range(at: 1)) == k })
            else { return fail(parser) }
            let value = attr.range(at: 2).location == NSNotFound ? attr.range(at: 3) : attr.range(at: 2)
            fields[key] = Field(outer: attr.range, value: value, raw: v)
        }
        if node.description {
            guard subject == nil || subject == about else { return fail(parser) }
            subject = about
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if stack.last?.field != nil { stack[stack.count - 1].text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let node = stack.popLast(), let end = node.empty ? node.range : nextTag() else {
            return fail(parser)
        }
        guard let key = node.field else { return }
        guard fields[key] == nil, node.empty || end.location >= NSMaxRange(node.range) else {
            return fail(parser)
        }
        let contents =
            node.empty
            ? nil : NSRange(location: NSMaxRange(node.range), length: end.location - NSMaxRange(node.range))
        if let contents, source.substring(with: contents).contains("<") { return fail(parser) }
        fields[key] = Field(outer: NSUnionRange(node.range, end), value: contents, raw: node.text)
    }

    func updated(_ edit: XMPEdit) throws -> Data {
        guard let anchor else { throw Sidecar(url, "Missing RDF description.") }
        var scope = anchor.scope
        var replacements: [(NSRange, String)] = []
        var extra = ""
        func set(_ key: Property, _ value: String) {
            let escaped = value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(
                of: "<", with: "&lt;"
            )
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
            if let old = fields[key] {
                if value.isEmpty {
                    replacements.append((old.outer, ""))
                    return
                }
                if let range = old.value {
                    replacements.append((range, escaped))
                    return
                }
                replacements.append((old.outer, ""))
            }
            guard !value.isEmpty else { return }
            var p = key.prefix
            while scope[p] != nil && scope[p] != key.uri { p += "_" }
            if scope[p] == nil {
                extra += "\n   xmlns:\(p)=\"\(key.uri)\""
                scope[p] = key.uri
            }
            extra += "\n   \(p):\(key.rawValue)=\"\(escaped)\""
        }
        if let n = edit.rating {
            guard (0...5).contains(n) else { throw Sidecar(url, "Invalid rating.") }
            set(.rating, String(n))
        }
        if let label = edit.label { set(.label, label) }
        if let date = edit.date {
            for key in [Property.original, .created] {
                let suffix =
                    CivilDate.parse(fields[key]?.raw)?.1 ?? CivilDate.parse(fields[.original]?.raw)?.1 ?? ""
                set(key, CivilDate.encode(date) + suffix)
            }
        }
        if !extra.isEmpty {
            let index = NSMaxRange(anchor.range) - (anchor.empty ? 2 : 1)
            replacements.append((NSRange(location: index, length: 0), extra))
        }
        let target = NSMutableString(string: source)
        for (range, value) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
            target.replaceCharacters(in: range, with: value)
        }
        return Data((target as String).utf8)
    }
}

/// Only edited sidecars are stored in the inverse operation. Compression keeps
/// large batches with complex Camera Raw settings affordable.
private struct Copy: Codable, Equatable {
    let digest: Data
    private let packed: Data
    init(_ bytes: Data) throws {
        digest = Data(SHA256.hash(data: bytes))
        packed = try (bytes as NSData).compressed(using: .lzfse) as Data
    }
    func bytes(_ url: URL) throws -> Data {
        let data = try (packed as NSData).decompressed(using: .lzfse) as Data
        guard Data(SHA256.hash(data: data)) == digest else { throw Sidecar(url, "Damaged backup.") }
        return data
    }
}

private struct Change: Codable {
    let url: URL
    let before: Copy?
    let after: Copy?
    var inverse: Change { Change(url: url, before: after, after: before) }

    func verify() throws {
        guard try Sidecar.bytes(at: url, writing: true) == before?.bytes(url) else {
            throw Sidecar(url, "Changed outside the app. Press ⌘R to rescan the folder.")
        }
    }

    /// The temporary file lives on the same volume. Exclusive rename prevents
    /// racing creators. Exchange keeps the previous inode available for the
    /// final comparison, even if a different writer ignored the lock.
    func install() throws {
        try verify()
        if before?.digest == after?.digest { return }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".aussuacha-\(UUID()).xmp")
        let exclusive = UInt32(RENAME_EXCL)
        let swap = UInt32(RENAME_SWAP)
        var clean = false
        defer { if clean { _ = unlink(temp.path) } }
        if let after {
            let fd = open(temp.path, O_WRONLY | O_CLOEXEC | O_CREAT | O_EXCL, 0o600)
            guard fd >= 0 else { throw Sidecar(url, String(cString: strerror(errno))) }
            clean = true
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: after.bytes(url))
            if before != nil {
                let old = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
                guard old >= 0 else { throw Sidecar(url, String(cString: strerror(errno))) }
                defer { _ = close(old) }
                var info = stat()
                let flags = copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)
                guard fstat(old, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                    fcopyfile(old, fd, nil, flags) == 0, fchmod(fd, info.st_mode & 0o777) == 0
                else {
                    throw Sidecar(url, "Could not preserve file attributes.")
                }
            }
            if before == nil { ProjectAccess.inheritGroup(fd, in: url.deletingLastPathComponent()) }
            try handle.synchronize()
            try handle.close()
            guard renamex_np(temp.path, url.path, before == nil ? exclusive : swap) == 0 else {
                throw Sidecar(url, "Atomic file replacement failed (\(String(cString: strerror(errno)))).")
            }
            clean = false
        } else {
            guard renamex_np(url.path, temp.path, exclusive) == 0 else {
                throw Sidecar(url, String(cString: strerror(errno)))
            }
        }
        if let before {
            // Never discard an unexpectedly exchanged third-party version.
            do {
                guard try Sidecar.bytes(at: temp) == before.bytes(url) else {
                    throw Sidecar(url, "Another app changed the file during saving.")
                }
                clean = true
            } catch {
                if (try? Sidecar.bytes(at: url)) == (try after?.bytes(url)),
                    renamex_np(temp.path, url.path, after == nil ? exclusive : swap) == 0
                {
                    clean = after != nil
                    throw error
                }
                throw Sidecar(url, "Conflict. Previous version saved at \(temp.path).")
            }
        }
    }
}

final class XMPStore {
    private let directory: URL
    private var journal: URL { directory.appendingPathComponent("XMP-Transaktion.plist") }
    private let fs = FileManager.default

    init(directory: URL) { self.directory = directory }

    private func locked<T>(_ action: () throws -> T) throws -> T {
        try fs.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let fd = open(
            directory.appendingPathComponent(".xmp-lock").path,
            O_RDWR | O_CLOEXEC | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Sidecar(directory, "Cannot access the XMP journal.") }
        defer { _ = close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Sidecar(directory, "The XMP journal is in use.") }
        return try action()
    }

    func apply(_ edits: [XMPEdit]) throws -> XMPBatch {
        try locked {
            var states = [URL: XMPState]()
            var paths = Set<String>()
            let changes = try edits.map { edit -> Change in
                try autoreleasepool {
                    let url = edit.url
                    guard paths.insert(url.standardizedFileURL.path.lowercased()).inserted else {
                        throw Sidecar(url, "Multiple edits to the same file.")
                    }
                    let data = try Sidecar.bytes(at: url, writing: true)
                    let packet = try Packet(data ?? Packet.skeleton, url)
                    guard (data == nil ? XMPState() : packet.state) == edit.expected else {
                        throw Sidecar(url, "Changed outside the app. Press ⌘R to rescan the folder.")
                    }
                    let replacement = try packet.updated(edit)
                    let updated = try Packet(replacement, url).state
                    guard updated.rating == (edit.rating ?? edit.expected.rating),
                        updated.label == (edit.label.map { $0.isEmpty ? nil : $0 } ?? edit.expected.label),
                        updated.date
                            == (edit.date.flatMap { CivilDate.parse(CivilDate.encode($0))?.0 }
                                ?? edit.expected.date)
                    else { throw Sidecar(url, "XMP validation failed before saving.") }
                    states[url] = updated
                    return try Change(url: url, before: data.map(Copy.init), after: Copy(replacement))
                }
            }
            return try commit(changes, states: states)
        }
    }

    func undo(_ batch: XMPBatch) throws -> XMPBatch {
        try locked {
            let changes = batch.changes.map(\.inverse)
            var states = [URL: XMPState]()
            for change in changes {
                try change.verify()
                states[change.url] =
                    try change.after.map { try Packet($0.bytes(change.url), change.url).state } ?? XMPState()
            }
            return try commit(changes, states: states)
        }
    }

    private func commit(_ changes: [Change], states: [URL: XMPState]) throws -> XMPBatch {
        guard !fs.fileExists(atPath: journal.path) else {
            throw Sidecar(journal, "Unfinished transaction. Recovery required.")
        }
        let data = try PropertyListEncoder().encode(changes)
        try data.write(to: journal, options: .atomic)
        var committed = 0
        do {
            let file = try FileHandle(forWritingTo: journal)
            try file.synchronize()
            try file.close()
            for item in changes {
                try autoreleasepool { try item.install() }
                committed += 1
            }
            try fs.removeItem(at: journal)
        } catch {
            let failure = error.localizedDescription
            do {
                for item in changes.prefix(committed).reversed() { try item.inverse.install() }
                try fs.removeItem(at: journal)
            } catch {
                throw Sidecar(
                    journal,
                    "\(failure) Rollback incomplete. See the journal at \(journal.path) (\(error.localizedDescription))"
                )
            }
            throw error
        }
        return XMPBatch(states: states, changes: changes)
    }

    /// A journal means the transaction did not finish. Restore only versions
    /// exactly matching what we installed. A third version always wins.
    func recover() throws {
        try locked {
            guard fs.fileExists(atPath: journal.path) else { return }
            let changes = try PropertyListDecoder().decode([Change].self, from: Data(contentsOf: journal))
            for change in changes.reversed() {
                guard fs.fileExists(atPath: change.url.deletingLastPathComponent().path) else {
                    throw Sidecar(
                        change.url,
                        "Photo folder unavailable for recovery. Reconnect the drive and rescan."
                    )
                }
                let current = try Sidecar.bytes(at: change.url)
                if current == (try change.before?.bytes(change.url)) { continue }
                guard current == (try change.after?.bytes(change.url)) else {
                    throw Sidecar(change.url, "External change after an interrupted save. Backup at \(journal.path).")
                }
                try change.inverse.install()
            }
            try fs.removeItem(at: journal)
        }
    }
}
