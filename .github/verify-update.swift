// Checks an update's EdDSA signature against the public key built into the app (SUPublicEDKey in
// Info.plist), the same check installed copies make. Catches a release signed with the wrong key.
// Usage: swift verify-update.swift Info.plist FILE SIGNATURE
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 4,
      let plist = NSDictionary(contentsOfFile: args[1]),
      let publicKey = (plist["SUPublicEDKey"] as? String).flatMap({ Data(base64Encoded: $0) }),
      let file = FileManager.default.contents(atPath: args[2]),
      let signature = Data(base64Encoded: args[3]) else {
    print("usage: verify-update.swift Info.plist FILE SIGNATURE")
    exit(2)
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
if key.isValidSignature(signature, for: file) {
    print("The update's signature matches the app's update key.")
} else {
    print("The update's signature doesn't match SUPublicEDKey in Info.plist: installed copies would refuse it.")
    exit(1)
}
