import Foundation
import LocalAuthentication

/// LocalAuthentication plumbing for Touch ID vault unlock. The master password
/// lives in a device-only Keychain item; Pulau runs this evaluation before it
/// reads and uses that item.
enum BitwardenBiometry {
    /// Whether biometric unlock (Touch ID / Face ID) is enrolled and usable
    /// right now.
    static func isAvailable() -> Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// Runs the biometric evaluation. Callers only read the stored master
    /// password after this returns successfully.
    static func authenticate(reason: String) async throws {
        let context = LAContext()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: reason
            ) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? LAError(.authenticationFailed))
                }
            }
        }
    }

    /// Human-readable message for a failed Touch ID attempt.
    static func message(for error: Error) -> String {
        if let laError = error as? LAError {
            switch laError.code {
            case .authenticationFailed: return "Touch ID did not match. Try again or use the master password."
            case .userCancel, .userFallback, .systemCancel, .appCancel: return "Touch ID was canceled."
            case .biometryNotAvailable: return "Touch ID is not available on this Mac."
            case .biometryNotEnrolled: return "Touch ID is not set up on this Mac."
            case .biometryLockout: return "Touch ID is locked out; use the master password instead."
            case .passcodeNotSet: return "Set a device passcode to use Touch ID unlock."
            default: return error.localizedDescription
            }
        }
        return error.localizedDescription
    }
}
