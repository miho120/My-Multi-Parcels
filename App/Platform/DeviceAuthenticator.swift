import Foundation
import LocalAuthentication
import ParcelKit
import ParcelAppCore

/// Potwierdzenie tożsamości przez Face ID, Touch ID albo kod urządzenia.
enum DeviceAuthenticator {
    /// Czym to urządzenie potwierdza tożsamość w tej chwili.
    static func kind() -> BiometryKind {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .unavailable
        }
        var biometryError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &biometryError) else {
            return .passcode
        }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .passcode
        }
    }

    /// Pokazuje systemowe okno potwierdzenia. Po nieudanej biometrii system sam proponuje kod urządzenia.
    static func authenticate(reason: String) async -> AppLockOutcome {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .unavailable
        }
        do {
            let confirmed: Bool = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return confirmed ? .success : .failed(L("Nie udało się potwierdzić tożsamości."))
        } catch let failure as LAError {
            switch failure.code {
            case .userCancel, .appCancel, .systemCancel:
                return .cancelled
            case .passcodeNotSet:
                return .unavailable
            default:
                return .failed(L("Nie udało się potwierdzić tożsamości."))
            }
        } catch {
            return .failed(L("Nie udało się potwierdzić tożsamości."))
        }
    }
}
