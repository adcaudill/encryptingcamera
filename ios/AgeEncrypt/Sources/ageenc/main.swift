// Test tool for the interop harness. Not shipped.
//
//   ageenc [--seed HEX] -r RECIPIENT [-r RECIPIENT ...] < plaintext > ciphertext
//   ageenc fingerprint RECIPIENT
//   ageenc parse < hex-lines          # batch recipient parsing (differential fuzzing)

import AgeEncrypt
import AgeEncryptTestSupport
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("ageenc: \(message)\n".utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())

if args.first == "fingerprint" {
    guard args.count == 2 else { fail("usage: ageenc fingerprint RECIPIENT") }
    do {
        print(try AgeRecipient(args[1]).fingerprint)
    } catch {
        fail("\(error)")
    }
    exit(0)
}

// Batch parse mode for differential fuzzing: each stdin line is a hex-encoded
// UTF-8 string; each output line is "ok <canonical>" or "err".
if args.first == "parse" {
    var out = ""
    while let line = readLine(strippingNewline: true) {
        guard let bytes = [UInt8](hex: line) else { fail("parse: invalid hex input line") }
        if let r = try? AgeRecipient(String(decoding: bytes, as: UTF8.self)) {
            out += "ok \(r.string)\n"
        } else {
            out += "err\n"
        }
        if out.utf8.count > 1 << 16 {
            FileHandle.standardOutput.write(Data(out.utf8))
            out = ""
        }
    }
    FileHandle.standardOutput.write(Data(out.utf8))
    exit(0)
}

var recipients = [AgeRecipient]()
var seed: String?
while !args.isEmpty {
    let flag = args.removeFirst()
    guard !args.isEmpty else { fail("missing value for \(flag)") }
    let value = args.removeFirst()
    switch flag {
    case "-r":
        do {
            recipients.append(try AgeRecipient(value))
        } catch {
            fail("invalid recipient \(value): \(error)")
        }
    case "--seed":
        seed = value
    default:
        fail("unknown flag \(flag)")
    }
}

let plaintext = FileHandle.standardInput.readDataToEndOfFile()
do {
    let ciphertext: Data
    if let seed {
        guard var rng = SeededRandomSource(hexSeed: seed) else { fail("invalid hex seed") }
        ciphertext = try Age.encrypt(plaintext, to: recipients, using: &rng)
    } else {
        ciphertext = try Age.encrypt(plaintext, to: recipients)
    }
    FileHandle.standardOutput.write(ciphertext)
} catch {
    fail("\(error)")
}
