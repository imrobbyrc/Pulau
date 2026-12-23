import Foundation

/// A login cipher from the Bitwarden vault, decoded from the subset of
/// `bw list items --json` that the island needs. Non-login ciphers (notes,
/// cards, identities) are skipped — they have no copyable login fields.
struct BitwardenVaultItem: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let username: String?
    let password: String?
    let totp: TOTPGenerator.Configuration?
    let uri: String?
    let isFavorite: Bool
}

/// Tolerant decoding of the Bitwarden CLI's JSON: unknown fields are ignored,
/// missing login fields stay nil, so a schema tweak on their side degrades to
/// fewer copyable fields instead of an empty list.
enum BitwardenVaultMapper {
    static func items(from data: Data) throws -> [BitwardenVaultItem] {
        let decoder = JSONDecoder()
        let payloads = try decoder.decode([CipherPayload].self, from: data)
        return payloads.compactMap(\.item)
    }

    struct CipherPayload: Decodable {
        let id: String?
        let name: String?
        let favorite: Bool?
        let login: LoginPayload?

        var item: BitwardenVaultItem? {
            guard let id, !id.isEmpty, let name, !name.isEmpty, let login else { return nil }
            let seed = login.totp.flatMap { $0.isEmpty ? nil : $0 }.flatMap(TOTPGenerator.parse)
            return BitwardenVaultItem(
                id: id,
                name: name,
                username: login.username.flatMap { $0.isEmpty ? nil : $0 },
                password: login.password.flatMap { $0.isEmpty ? nil : $0 },
                totp: seed,
                uri: login.uris?.compactMap { $0.uri }.first.flatMap { $0.isEmpty ? nil : $0 },
                isFavorite: favorite ?? false
            )
        }
    }

    struct LoginPayload: Decodable {
        let username: String?
        let password: String?
        let totp: String?
        let uris: [URIPayload]?
    }

    struct URIPayload: Decodable {
        let uri: String?
    }
}

/// `bw status --json` projection: the only thing the island needs is where the
/// vault stands (signed out, locked, unlocked) and which account it is.
struct BitwardenStatus: Equatable, Sendable {
    enum VaultState: Equatable, Sendable {
        case loggedOut
        case locked
        case unlocked
    }

    let state: VaultState
    let email: String?

    static func parse(_ data: Data) -> BitwardenStatus? {
        struct Payload: Decodable {
            let status: String?
            let email: String?
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let raw = payload.status?.lowercased(),
              let state = state(for: raw) else { return nil }
        return BitwardenStatus(state: state, email: payload.email)
    }

    /// Older CLI builds report "loggedout"; newer ones "unauthenticated".
    private static func state(for raw: String) -> VaultState? {
        switch raw {
        case "loggedout", "unauthenticated": .loggedOut
        case "locked": .locked
        case "unlocked": .unlocked
        default: nil
        }
    }
}
