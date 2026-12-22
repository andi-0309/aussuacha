// Verify the exact bytes that will be served to Sparkle. No access to Keychain is needed.
import CryptoKit
import Foundation

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 1 || args.count == 2,
    let configuration = NSDictionary(contentsOfFile: "Tools/Info.plist"),
    let key = configuration["SUPublicEDKey"] as? String,
    let raw = Data(base64Encoded: key)
else { fail("Expected appcast.xml and optionally aussuacha.dmg.") }
let verifier = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
let bytes = try Data(contentsOf: URL(fileURLWithPath: args[0]))
guard let mark = bytes.range(of: Data("<!-- sparkle-signatures:".utf8), options: .backwards),
    let trailer = String(data: bytes[mark.lowerBound...], encoding: .utf8) else { fail("Unsigned feed.") }
let attributes = trailer.split(separator: "\n")
guard attributes.count == 4, attributes.last == "-->",
    attributes[1].hasPrefix("edSignature: "), attributes[2] == "length: \(mark.lowerBound)",
    let signature = Data(base64Encoded: String(attributes[1].dropFirst("edSignature: ".count))),
    verifier.isValidSignature(signature, for: bytes.prefix(mark.lowerBound))
else { fail("Feed signature does not match.") }
let doc = try XMLDocument(data: bytes, options: [.nodeLoadExternalEntitiesNever])
func value(_ path: String) throws -> String {
    let matches = try doc.nodes(forXPath: path)
    guard matches.count == 1, let text = matches[0].stringValue else { fail("Missing or repeated \(path)") }
    return text
}
let item = "/rss/channel/item/"
let enclosure = item + "enclosure/@"
let version = try value(item + "sparkle:shortVersionString")
let build = try value(item + "sparkle:version")
let url = "https://github.com/andi-0309/aussuacha/releases/download/v\(version)/aussuacha.dmg"
guard try value("/rss/channel/sparkle:bundleIdentifier") == configuration["CFBundleIdentifier"] as? String,
    try value(enclosure + "url") == url,
    let archiveSignature = try Data(base64Encoded: value(enclosure + "sparkle:edSignature"))
else { fail("Unexpected bundle, location or signature.") }
if args.count == 2 {
    let archive = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    guard version == configuration["CFBundleShortVersionString"] as? String,
        build == configuration["CFBundleVersion"] as? String,
        try value(enclosure + "length") == String(archive.count),
        verifier.isValidSignature(archiveSignature, for: archive)
    else { fail("The release does not match the signed feed.") }
}
print("Verified aussuacha \(version) (\(build))")
