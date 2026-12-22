// Maintainer-only utility. Neither the signer nor the signing credential ships in the app.
import CryptoKit
import Foundation
import Security

func stop(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
let identity: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "aussuacha release signing",
    kSecAttrAccount as String: "GitHub Releases",
]
let request = identity.merging([kSecReturnData as String: true]) { _, new in new }
var result: CFTypeRef?
let status = SecItemCopyMatching(request as CFDictionary, &result)
let key: Curve25519.Signing.PrivateKey
if status == errSecItemNotFound && arguments == ["--setup"] {
    key = Curve25519.Signing.PrivateKey()
    let item = identity.merging([kSecValueData as String: key.rawRepresentation]) { _, new in new }
    let saved = SecItemAdd(item as CFDictionary, nil)
    guard saved == errSecSuccess else { stop("Could not save release key (\(saved)).") }
} else if status == errSecSuccess, let bytes = result as? Data {
    key = try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
} else {
    stop("Release key unavailable (\(status)). Use the original signing Mac.")
}
let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
if arguments == ["--setup"] {
    print(publicKey)
    exit(0)
}

guard arguments.count == 2, arguments[0] == publicKey else {
    stop("Refusing to sign with an unexpected key. Check SUPublicEDKey.")
}
let file = URL(fileURLWithPath: arguments[1])
guard ["aussuacha.dmg", "appcast.xml"].contains(file.lastPathComponent) else {
    stop("Expected an update archive or feed.")
}

// Only the pinned Sparkle tool can receive the dedicated release key. Use
// an anonymous pipe, never a command-line argument, file or environment variable.
let tool = URL(fileURLWithPath: ".build/artifacts/aussuacha/Sparkle/bin/sign_update").standardizedFileURL
let hash = SHA256.hash(data: try Data(contentsOf: tool)).map { String(format: "%02x", $0) }.joined()
guard hash == "43c249771bafc3aa581228abae00731a012d324691b8292860896635050be76b" else {
    stop("Unexpected Sparkle signing tool. Verify the pinned Sparkle release.")
}
let pipe = Pipe()
let toolProcess = Process()
toolProcess.executableURL = tool
toolProcess.arguments = ["--ed-key-file", "-", "-p", file.path]
toolProcess.standardInput = pipe
try toolProcess.run()
try pipe.fileHandleForWriting.write(contentsOf: key.rawRepresentation.base64EncodedData())
try pipe.fileHandleForWriting.close()
toolProcess.waitUntilExit()
exit(toolProcess.terminationStatus)
