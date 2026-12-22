import CryptoKit
import Foundation

func runXMPTests(_ directory: URL) throws {
    struct Failure: LocalizedError {
        let line: Int
        var errorDescription: String? { "XMP-Test fehlgeschlagen, Zeile \(line)." }
    }
    func check(_ result: Bool, line: Int = #line) throws {
        if !result { throw Failure(line: line) }
    }
    func fails(line: Int = #line, _ operation: () throws -> Void) throws {
        do { try operation() } catch { return }
        throw Failure(line: line)
    }
    let folder = directory.appendingPathComponent("XMP-\(UUID())")
    let journal = folder.appendingPathComponent("journal")
    let fs = FileManager.default
    try fs.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = XMPStore(directory: journal)
    try store.recover()
    let a = folder.appendingPathComponent("Nikon.xmp")
    let b = folder.appendingPathComponent("Fuji.XMP")
    let c = folder.appendingPathComponent("test.xmp")
    let raw = folder.appendingPathComponent("Nikon.NEF")
    let source = Data("Probe".utf8)
    try source.write(to: raw)
    let settings = """
            <!-- <xmp:Rating>42</xmp:Rating> -->
            <crs:ToneCurvePV2012>
               <r:Seq><r:li>0, 3</r:li><r:li>255, 254</r:li></r:Seq>
            </crs:ToneCurvePV2012>
            <crs:Note><![CDATA[<🇩🇪> & <t:Rating>3</t:Rating>]]></crs:Note>
            <crs:History><r:Description t:Rating='1'/></crs:History>
        """
    let xml = """
        <?xpacket begin="﻿" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
        <r:RDF xmlns:r="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
         <r:Description r:about="" xmlns:t="http://ns.adobe.com/xap/1.0/"
            xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
            xmlns:exif="http://ns.adobe.com/exif/1.0/"
            t:Rating = '4.0' crs:Exposure2012="+0.70"
            exif:DateTimeOriginal="2026-04-04T23:59:50.567+02:00">
            <t:Label>Rot &amp; Grün</t:Label>
        \(settings)
         </r:Description>
        </r:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """
    let original = Data(xml.utf8)
    try original.write(to: a)
    let first = try XMPState.read(a)
    try check(first.rating == 4 && first.label == "Rot & Grün")
    try check(first.date == ISO8601DateFormatter().date(from: "2026-04-04T23:59:50Z"))
    let later = first.date!.addingTimeInterval(93)
    let mark = "A > B & C 'D' \"E\""
    let batch = try store.apply([
        XMPEdit(url: a, expected: first, rating: 0, label: "", date: later),
        XMPEdit(url: b, expected: XMPState(), rating: 5, label: mark, date: first.date),
    ])
    let updated = try XMPState.read(a)
    let other = try XMPState.read(b)
    try check(batch.states[a] == updated && batch.states[b] == other)
    try check(updated.rating == 0 && updated.label == nil && updated.date == later)
    try check(other.rating == 5 && other.label == mark && other.date == first.date)
    let saved = try String(contentsOf: a, encoding: .utf8)
    try check(saved.contains(settings) && saved.contains("crs:Exposure2012=\"+0.70\""))
    try check(saved.contains("2026-04-05T00:01:23.567+02:00"))
    let repeatBatch = try store.apply([XMPEdit(url: a, expected: updated, date: later)])
    try check(repeatBatch.states[a] == updated)
    let inverse = try store.undo(batch)
    try check(try Data(contentsOf: a) == original)
    try check(!fs.fileExists(atPath: b.path))
    let redone = try store.undo(inverse)
    try check(redone.states == batch.states)
    try check(try XMPState.read(b) == other)
    try fails { _ = try store.apply([XMPEdit(url: a, expected: first, rating: 2)]) }
    try fails { _ = try store.apply([XMPEdit(url: raw, expected: XMPState(), rating: 3)]) }
    try check(try Data(contentsOf: raw) == source)
    let symlink = folder.appendingPathComponent("link.xmp")
    try fs.createSymbolicLink(at: symlink, withDestinationURL: raw)
    try fails { _ = try store.apply([XMPEdit(url: symlink, expected: XMPState(), rating: 3)]) }
    try check(try Data(contentsOf: raw) == source)
    try fs.setAttributes([.posixPermissions: 0o400], ofItemAtPath: b.path)
    try fails {
        _ = try store.apply([
            XMPEdit(url: a, expected: updated, rating: 2), XMPEdit(url: b, expected: other, rating: 3),
        ])
    }
    try check(try XMPState.read(a) == updated)
    try fs.setAttributes([.posixPermissions: 0o600], ofItemAtPath: b.path)
    for invalid in [
        "", "<broken>", "<other/>",
        xml.replacingOccurrences(of: "t:Rating = '4.0'", with: "t:Rating='2' t:Rating='3'"),
        xml.replacingOccurrences(of: "<t:Label>", with: "<t:Rating>1</t:Rating><t:Label>"),
        "<!DOCTYPE foo><foo/>",
    ] {
        try Data(invalid.utf8).write(to: c)
        try fails { _ = try XMPState.read(c) }
        try fails { _ = try store.apply([XMPEdit(url: c, expected: XMPState(), rating: 1)]) }
        try check(try Data(contentsOf: c) == Data(invalid.utf8))
    }
    // A kill after installing a subset leaves the complete write-ahead journal.
    struct Backup: Encodable {
        let digest: Data
        let packed: Data
        init(_ bytes: Data) throws {
            digest = Data(SHA256.hash(data: bytes))
            packed = try (bytes as NSData).compressed(using: .lzfse) as Data
        }
    }
    struct Entry: Encodable {
        let url: URL
        let before: Backup?
        let after: Backup?
    }
    let pending = journal.appendingPathComponent("XMP-Transaktion.plist")
    let payload = try PropertyListEncoder().encode([
        Entry(url: a, before: Backup(original), after: Backup(Data(contentsOf: a))),
        Entry(url: b, before: nil, after: Backup(Data(contentsOf: b))),
    ])
    try payload.write(to: pending)
    try original.write(to: b)
    try fails { try store.recover() }
    try check(try Data(contentsOf: b) == original)
    try fs.removeItem(at: b)
    try store.recover()
    try check(try Data(contentsOf: a) == original)
    try check(!fs.fileExists(atPath: pending.path))
    try check(try Data(contentsOf: raw) == source)
    print(
        "XMP ✓  Attribute, Elemente, Zeit, Entwicklung, Undo/Redo, Konflikte, Berechtigungen, Wiederherstellung")
}
