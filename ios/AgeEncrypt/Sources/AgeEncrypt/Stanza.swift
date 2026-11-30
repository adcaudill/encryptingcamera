import Foundation

/// A recipient stanza in the age header.
struct Stanza {
    let type: String
    let args: [String]
    let body: [UInt8]

    /// Serializes the stanza: `-> type args...\n` followed by the body in unpadded
    /// base64, wrapped at 64 columns. The final body line is always shorter than
    /// 64 columns, possibly empty.
    func encoded() -> String {
        var out = "-> " + ([type] + args).joined(separator: " ") + "\n"
        let b64 = Array(base64NoPad(body).utf8)
        var i = 0
        while b64.count - i >= 64 {
            out += String(decoding: b64[i..<(i + 64)], as: UTF8.self) + "\n"
            i += 64
        }
        out += String(decoding: b64[i...], as: UTF8.self) + "\n"
        return out
    }
}

/// Standard base64 without `=` padding, as age uses throughout the header.
func base64NoPad<D: DataProtocol>(_ bytes: D) -> String {
    var s = Data(bytes).base64EncodedString()
    while s.hasSuffix("=") {
        s.removeLast()
    }
    return s
}
