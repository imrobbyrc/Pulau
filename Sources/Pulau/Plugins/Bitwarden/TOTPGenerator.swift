import CryptoKit
import Foundation

/// RFC 6238 TOTP codes generated locally from the stored seed, so the island
/// can show a live countdown without spawning `bw` every tick. Seeds come from
/// `bw list items` either as an `otpauth://` URI or a raw Base32 secret.
enum TOTPGenerator {
    enum Algorithm: String {
        case SHA1, SHA256, SHA512

        var hmac: (SymmetricKey, Data) -> Data {
            switch self {
            case .SHA1: { key, data in HMAC<Insecure.SHA1>.authenticationCode(for: data, using: key).withUnsafeBytes(Data.init) }
            case .SHA256: { key, data in HMAC<SHA256>.authenticationCode(for: data, using: key).withUnsafeBytes(Data.init) }
            case .SHA512: { key, data in HMAC<SHA512>.authenticationCode(for: data, using: key).withUnsafeBytes(Data.init) }
            }
        }
    }

    struct Configuration: Equatable {
        var secret: [UInt8]
        var digits: Int = 6
        var period: Int = 30
        var algorithm: Algorithm = .SHA1
    }

    /// Parses both accepted Bitwarden seed forms: a raw Base32 secret and a
    /// full `otpauth://totp/…` URI with `secret`, `digits`, `period`, and
    /// `algorithm` parameters. Returns nil for seeds Pulau cannot render.
    static func parse(_ raw: String) -> Configuration? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("otpauth://") {
            return parseOTPAuth(trimmed)
        }
        guard let secret = Base32.decode(trimmed), !secret.isEmpty else { return nil }
        return Configuration(secret: secret)
    }

    private static func parseOTPAuth(_ uri: String) -> Configuration? {
        guard let url = URL(string: uri.replacingOccurrences(of: " ", with: "%20")),
              let host = url.host?.lowercased(), host == "totp",
              let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let rawSecret = queryItems.first(where: { $0.name.lowercased() == "secret" })?.value,
              let secret = Base32.decode(rawSecret), !secret.isEmpty else { return nil }
        let digits = queryItems.first(where: { $0.name.lowercased() == "digits" })?.value.flatMap(Int.init) ?? 6
        let period = queryItems.first(where: { $0.name.lowercased() == "period" })?.value.flatMap(Int.init) ?? 30
        let algorithm = queryItems.first(where: { $0.name.lowercased() == "algorithm" })?.value
            .flatMap { Algorithm(rawValue: $0.uppercased()) } ?? .SHA1
        return Configuration(
            secret: secret,
            digits: (6...8).contains(digits) ? digits : 6,
            period: period > 0 ? period : 30,
            algorithm: algorithm
        )
    }

    /// The current RFC 4226/6238 code, zero-padded to the configured length.
    static func code(for configuration: Configuration, at date: Date = Date()) -> String? {
        let period = max(configuration.period, 1)
        let seconds = max(0, date.timeIntervalSince1970)
        let counter = UInt64(seconds / Double(period))
        return code(for: configuration, counter: counter)
    }

    static func code(for configuration: Configuration, counter: UInt64) -> String? {
        guard !configuration.secret.isEmpty else { return nil }
        var bigEndianCounter = counter.bigEndian
        let counterData = withUnsafeBytes(of: &bigEndianCounter) { Data($0) }
        let digest = configuration.algorithm.hmac(
            SymmetricKey(data: Data(configuration.secret)), counterData
        )
        let offset = Int(digest[digest.count - 1] & 0x0F)
        let binary = (UInt32(digest[offset]) & 0x7F) << 24
            | UInt32(digest[offset + 1]) << 16
            | UInt32(digest[offset + 2]) << 8
            | UInt32(digest[offset + 3])
        let scale = UInt32(pow(10.0, Double(configuration.digits)))
        let value = binary % scale
        return String(value).leftPad(toLength: configuration.digits, with: "0")
    }

    /// Seconds left in the current window, for the countdown ring/chip.
    static func secondsRemaining(period: Int, at date: Date = Date()) -> Int {
        let period = max(period, 1)
        let seconds = max(0, date.timeIntervalSince1970)
        return period - Int(seconds.truncatingRemainder(dividingBy: Double(period)))
    }
}

/// RFC 4648 Base32 (A–Z, 2–7), case-insensitive, tolerant of spaces and
/// standard `=` padding — the shape Bitwarden seeds actually arrive in.
enum Base32 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    static func decode(_ raw: String) -> [UInt8]? {
        let cleaned = raw.uppercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        var values: [UInt8] = []
        for character in cleaned {
            if character == "=" { break }
            guard let index = alphabet.firstIndex(of: character) else { return nil }
            values.append(UInt8(index))
        }
        var output: [UInt8] = []
        var buffer = 0
        var bits = 0
        for value in values {
            buffer = (buffer << 5) | Int(value)
            bits += 5
            if bits >= 8 {
                bits -= 8
                output.append(UInt8((buffer >> bits) & 0xFF))
            }
        }
        return output
    }
}

private extension String {
    func leftPad(toLength length: Int, with character: Character) -> String {
        guard count < length else { return self }
        return String(repeating: character, count: length - count) + self
    }
}
