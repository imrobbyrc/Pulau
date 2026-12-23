import Foundation
import LocalAuthentication
import Security

/// LocalAuthentication plumbing for Touch ID vault unlock. The master password
/// lives in a biometry-protected Keychain item; a successful evaluation here
/// is what allows the read without a second prompt.
enum BitwardenBiometry {
    private final class ContextBox: @unchecked Sendable {
        let context: LAContext
        init(_ context: LAContext) { self.context = context }
    }

    /// Whether biometric unlock (Touch ID / Face ID) is enrolled and usable
    /// right now.
    static func isAvailable() -> Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// Runs the biometric evaluation and returns the used context, which the
    /// caller must hand to the Keychain read.
    static func authenticate(reason: String) async throws -> LAContext {
        let box = ContextBox(LAContext())
        let resumed: ContextBox = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ContextBox, Error>) in
            box.context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: reason
            ) { success, error in
                if success {
                    continuation.resume(returning: box)
                } else {
                    continuation.resume(throwing: error ?? LAError(.authenticationFailed))
                }
            }
        }
        return resumed.context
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
