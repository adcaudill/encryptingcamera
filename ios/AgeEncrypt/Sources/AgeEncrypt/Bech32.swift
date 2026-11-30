/// Bech32 (BIP-173 checksum, not bech32m) as used by age for keys.
///
/// Unlike BIP-173, there is no 90-character length limit: age does not enforce
/// one, and post-quantum recipients are far longer than 90 characters.
enum Bech32 {
    enum Error: Swift.Error, Equatable {
        case invalidCharacter
        case mixedCase
        case missingSeparator
        case emptyHRP
        case checksumTooShort
        case invalidChecksum
        case invalidPadding
    }

    private static let charset = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l".utf8)

    private static let reverseCharset: [Int8] = {
        var table = [Int8](repeating: -1, count: 128)
        for (i, c) in charset.enumerated() {
            table[Int(c)] = Int8(i)
        }
        return table
    }()

    private static let generator: [UInt32] = [
        0x3b6a_57b2, 0x2650_8e6d, 0x1ea1_19fa, 0x3d42_33dd, 0x2a14_62b3,
    ]

    private static func polymod(_ values: [UInt8]) -> UInt32 {
        var chk: UInt32 = 1
        for v in values {
            let top = chk >> 25
            chk = ((chk & 0x1ff_ffff) << 5) ^ UInt32(v)
            for i in 0..<5 where (top >> UInt32(i)) & 1 == 1 {
                chk ^= generator[i]
            }
        }
        return chk
    }

    private static func hrpExpand(_ hrp: [UInt8]) -> [UInt8] {
        hrp.map { $0 >> 5 } + [0] + hrp.map { $0 & 31 }
    }

    /// Decodes a bech32 string into its lowercase HRP and 5-bit data values
    /// (checksum removed). Accepts all-lowercase or all-uppercase input.
    static func decodeRaw(_ string: String) throws(Error) -> (hrp: String, values: [UInt8]) {
        let bytes = Array(string.utf8)
        var hasLower = false
        var hasUpper = false
        for b in bytes {
            guard b >= 33, b <= 126 else { throw .invalidCharacter }
            if b >= 97, b <= 122 { hasLower = true }
            if b >= 65, b <= 90 { hasUpper = true }
        }
        guard !(hasLower && hasUpper) else { throw .mixedCase }

        let lower = bytes.map { ($0 >= 65 && $0 <= 90) ? $0 + 32 : $0 }
        guard let sep = lower.lastIndex(of: UInt8(ascii: "1")) else { throw .missingSeparator }
        guard sep > 0 else { throw .emptyHRP }
        guard lower.count - sep - 1 >= 6 else { throw .checksumTooShort }

        let hrp = Array(lower[..<sep])
        var values = [UInt8]()
        values.reserveCapacity(lower.count - sep - 1)
        for c in lower[(sep + 1)...] {
            let v = reverseCharset[Int(c)]
            guard v >= 0 else { throw .invalidCharacter }
            values.append(UInt8(v))
        }

        guard polymod(hrpExpand(hrp) + values) == 1 else { throw .invalidChecksum }

        return (String(decoding: hrp, as: UTF8.self), Array(values.dropLast(6)))
    }

    /// Decodes a bech32 string into its lowercase HRP and 8-bit data.
    static func decode(_ string: String) throws(Error) -> (hrp: String, data: [UInt8]) {
        let (hrp, values) = try decodeRaw(string)
        return (hrp, try convertBits(values, from: 5, to: 8, pad: false))
    }

    /// Encodes 8-bit data as a lowercase bech32 string. `hrp` must be lowercase ASCII.
    static func encode(hrp: String, data: [UInt8]) -> String {
        let hrpBytes = Array(hrp.utf8)
        // Converting 8 -> 5 bits with padding cannot fail.
        let values = (try? convertBits(data, from: 8, to: 5, pad: true)) ?? []
        let mod = polymod(hrpExpand(hrpBytes) + values + [0, 0, 0, 0, 0, 0]) ^ 1
        let checksum = (0..<6).map { UInt8((mod >> UInt32(5 * (5 - $0))) & 31) }
        let chars = (values + checksum).map { charset[Int($0)] }
        return hrp + "1" + String(decoding: chars, as: UTF8.self)
    }

    private static func convertBits(
        _ data: [UInt8], from: Int, to: Int, pad: Bool
    ) throws(Error) -> [UInt8] {
        var acc: UInt32 = 0
        var bits = 0
        let maxValue: UInt32 = (1 << UInt32(to)) - 1
        let maxAcc: UInt32 = (1 << UInt32(from + to - 1)) - 1
        var out = [UInt8]()
        out.reserveCapacity(data.count * from / to + 1)
        for value in data {
            acc = ((acc << UInt32(from)) | UInt32(value)) & maxAcc
            bits += from
            while bits >= to {
                bits -= to
                out.append(UInt8((acc >> UInt32(bits)) & maxValue))
            }
        }
        if pad {
            if bits > 0 {
                out.append(UInt8((acc << UInt32(to - bits)) & maxValue))
            }
        } else if bits >= from || ((acc << UInt32(to - bits)) & maxValue) != 0 {
            throw .invalidPadding
        }
        return out
    }
}
