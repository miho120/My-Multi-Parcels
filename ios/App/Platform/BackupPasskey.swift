import AuthenticationServices
import CryptoKit
import ParcelAppCore
import UIKit

/// Local WebAuthn PRF operation only. No account login, assertion or passkey
/// data is sent to a server. A new credential must prove it can produce a
/// secret before we let it protect a backup.
@MainActor
final class BackupPasskey: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: "multiparcels.home-labs.pl")
    private var completion: CheckedContinuation<ASAuthorization, Error>?
    private var active: ASAuthorizationController?
    private let window: UIWindow

    init?(application: UIApplication) {
        guard let key = application.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow else { return nil }
        window = key
        super.init()
    }

    private func random() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    func register() async throws -> BackupPasskeyRegistration {
        let request = provider.createCredentialRegistrationRequest(challenge: random(),
            name: "Multi Parcels · " + UUID().uuidString.prefix(8), userID: random())
        request.userVerificationPreference = .required
        request.prf = .checkForSupport
        let result = try await perform(request)
        guard let credential = result.credential as? ASAuthorizationPlatformPublicKeyCredentialRegistration else {
            throw StoreError.importFailed
        }
        return try BackupPasskeyRegistration(id: credential.credentialID, supportsPRF: credential.prf?.isSupported)
    }

    func verify(id: Data, for key: BackupCipher) async throws -> BackupCipher {
        let prf = try await evaluate(id: id, salt: key.prfSalt)
        return try key.addingPasskey(id: id, prf: prf)
    }

    func unlock(_ file: Data) async throws -> Data {
        let input = try BackupCipher.passkeyRequest(file)
        let prf = try await evaluate(id: input.id, salt: input.salt)
        return try BackupCipher.open(file, prf: prf)
    }

    private func evaluate(id: Data, salt: Data) async throws -> Data {
        let request = provider.createCredentialAssertionRequest(challenge: random())
        request.userVerificationPreference = .required
        request.allowedCredentials = [ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: id)]
        request.prf = .inputValues(.saltInput1(salt), perCredentialInputValues: nil)
        let result = try await perform(request)
        guard let response = result.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion else {
            throw StoreError.importFailed
        }
        let secret = response.prf?.first
        return try BackupPasskeyRegistration.verifiedOutput(
            expected: id, returned: response.credentialID, output: secret?.withUnsafeBytes { Data($0) }
        )
    }

    private func perform(_ request: ASAuthorizationRequest) async throws -> ASAuthorization {
        try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            let controller = ASAuthorizationController(authorizationRequests: [request])
            active = controller
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { window }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization result: ASAuthorization) {
        active = nil
        completion?.resume(returning: result)
        completion = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        active = nil
        if (error as? ASAuthorizationError)?.code == .canceled {
            completion?.resume(throwing: CancellationError())
        } else {
            completion?.resume(throwing: StoreError.importFailed)
        }
        completion = nil
    }
}
