import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 6, let raw = Data(base64Encoded: args[1]) else { exit(1) }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
for index in [2, 4] {
    let data = try Data(contentsOf: URL(fileURLWithPath: args[index]))
    guard let signature = Data(base64Encoded: args[index + 1]), key.isValidSignature(signature, for: data) else {
        print("Invalid Sparkle signature for \(args[index])")
        exit(1)
    }
}
