import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@MainActor
@Suite struct SessionBackupTests {
    @Test func managerCheckRequiresTheFullGeneratedRecoveryKey() {
        let entry = BackupManagerEntry()
        let key = String(repeating: "AB23", count: 16)
        #expect(entry.name.hasPrefix("Multi Parcels Backup "))
        #expect(entry.name != BackupManagerEntry().name)
        #expect(!entry.matches("", expected: ""))
        #expect(!entry.matches("1234", expected: "1234"))
        #expect(!entry.matches(String(key.dropLast()), expected: key))
        #expect(!entry.matches(key + "A", expected: key))
        #expect(!entry.matches(String(repeating: "A", count: 64), expected: key))
        #expect(!entry.matches(String(repeating: "Z", count: 64), expected: String(repeating: "Z", count: 64)))
        #expect(entry.matches(key, expected: key))
    }

    @Test func registrationIsNotProofOfBackupEncryption() throws {
        let id = Data([4, 8])
        let rejected = try BackupPasskeyRegistration(id: id, supportsPRF: false)
        #expect(rejected == .unavailable)
        #expect(rejected.verificationID == nil)

        // A provider can omit the extension at registration. Only verify
        // the saved credential on explicit retry, without creating another.
        let unknown = try BackupPasskeyRegistration(id: id, supportsPRF: nil)
        #expect(unknown.needsAlternative)
        #expect(unknown.verificationID == id)
        let ready = try BackupPasskeyRegistration(id: id, supportsPRF: true)
        #expect(!ready.needsAlternative)
        #expect(ready.verificationID == id)
        #expect(throws: StoreError.importFailed) {
            try BackupPasskeyRegistration(id: Data(), supportsPRF: true)
        }
        let output = Data(0..<32)
        for missing in [nil, Data(), Data(0..<31), Data(0..<33)] {
            #expect(throws: BackupPasskeyRegistration.Failure.noPRF) {
                try BackupPasskeyRegistration.verifiedOutput(expected: id, returned: id, output: missing)
            }
        }
        #expect(throws: StoreError.importFailed) {
            try BackupPasskeyRegistration.verifiedOutput(expected: id, returned: Data([9]), output: output)
        }
        #expect(try BackupPasskeyRegistration.verifiedOutput(expected: id, returned: id, output: output) == output)
    }

    @Test func restoresSessionsWithoutExportingTheVault() throws {
        let source = Harness(providers: [FakeProvider(.inpost)])
        let store = source.makeStore()
        let account = try source.addAccount(store, carrier: .inpost)
        let session = AccountSecrets(accessToken: "access-123", refreshToken: "refresh-123",
                                     cookies: ["session": "cookie-123"])
        source.secrets.save(session, for: account.id)
        source.secrets.setSecretData(Data("excluded-123".utf8), for: "other")
        store.setAPIKeys(APIKeys(dhlAPIKey: "api-123"))
        let file = try store.backupForEncryption()
        #expect(!String(decoding: file, as: UTF8.self).contains("excluded-123"))
        let destination = Harness()
        let other = destination.makeStore()
        #expect(throws: StoreError.importFailed) { try other.importConfig(file) }
        #expect(other.profiles.isEmpty)
        let plain = try #require(store.exportConfig())
        try other.importConfig(plain)
        #expect(other.accounts.first?.state == .needsLogin)
        #expect(destination.secrets.keys.isEmpty)
        #expect(throws: StoreError.importFailed) { try other.restoreDecryptedBackup(plain) }
        try other.restoreDecryptedBackup(file)
        #expect(other.accounts.first?.state == .active)
        #expect(destination.secrets.secrets(for: account.id) == session)
        #expect(destination.makeStore().apiKeys == store.apiKeys)
        let ordinary = [plain, try #require(other.exportConfig()),
                        try #require(destination.files.read(AppStore.stateFile))] + destination.cloud.allValues
        for blob in ordinary {
            #expect(!String(decoding: blob, as: UTF8.self).contains("-123"))
        }
        let fresh = AccountSecrets(accessToken: "rotated")
        destination.secrets.save(fresh, for: account.id)
        try other.restoreDecryptedBackup(file)
        #expect(destination.secrets.secrets(for: account.id) == fresh)
        other.removeAccount(account.id)
        try other.restoreDecryptedBackup(file)
        #expect(other.accounts.isEmpty)
        #expect(destination.secrets.secrets(for: account.id) == nil)
    }

    @Test func invalidOrUnboundDataDoesNotChangeLocalState() throws {
        let source = Harness(providers: [FakeProvider(.inpost)])
        let store = source.makeStore()
        let account = try source.addAccount(store, carrier: .inpost)
        let target = Harness()
        let other = target.makeStore()
        let file = try store.backupForEncryption()
        let backup = try AppJSON.decode(SessionBackup.self, from: file)
        let previous = other.config
        var duplicated = backup.config
        duplicated.accounts.items.append(account)
        for invalid in [
            SessionBackup(version: 99, exportedAt: testNow, config: backup.config, sessions: [:], apiKeys: APIKeys()),
            SessionBackup(version: 2, exportedAt: testNow, config: backup.config,
                          sessions: ["unknown": AccountSecrets(accessToken: "wrong")], apiKeys: APIKeys()),
            SessionBackup(version: 2, exportedAt: testNow, config: duplicated, sessions: backup.sessions, apiKeys: APIKeys())
        ] {
            #expect(throws: StoreError.importFailed) { try other.restoreDecryptedBackup(AppJSON.encode(invalid)) }
            #expect(other.config == previous)
            #expect(target.secrets.keys.isEmpty)
        }
        try other.restoreDecryptedBackup(file)
        var conflict = backup.config
        conflict.accounts.items[0].carrier = .dpd
        let changed = SessionBackup(version: 2, exportedAt: testNow, config: conflict, sessions: backup.sessions, apiKeys: APIKeys())
        #expect(throws: StoreError.importFailed) { try other.restoreDecryptedBackup(AppJSON.encode(changed)) }
        #expect(other.accounts.first?.carrier == .inpost)
        #expect(throws: StoreError.importFailed) { try AppStore.demo().backupForEncryption() }
    }

    #if canImport(CommonCrypto) && canImport(CryptoKit)
    @Test func accountCloudDocumentRequiresDecryptionAndKeepsThePreviousCopyOnFailure() throws {
        let source = Harness(providers: [FakeProvider(.inpost)])
        let store = source.makeStore()
        let account = try source.addAccount(store, carrier: .inpost)
        let session = AccountSecrets(accessToken: "fixture-access", refreshToken: "fixture-refresh",
                                     cookies: ["session": "fixture-cookie"])
        source.secrets.save(session, for: account.id)
        store.setAPIKeys(APIKeys(dhlAPIKey: "fixture-api"))
        let code = try BackupCipher.recoveryKey()
        let prf = Data(0..<32)
        let key = try BackupCipher(mode: .recovery, input: code).addingPasskey(id: Data([9]), prf: prf)
        let record = try EncryptedAccountBackup(store: store, cipher: key)
        #expect(record.write(to: source.cloud, otherBytes: 0))
        store.syncWithCloud()
        let file = try #require(source.cloud.data(forKey: EncryptedAccountBackup.cloudKey))
        #expect(file == record.data)
        for value in source.cloud.allValues {
            #expect(!String(decoding: value, as: UTF8.self).contains("fixture-"))
        }
        let target = Harness()
        let restored = target.makeStore()
        #expect(throws: StoreError.importFailed) { try restored.importConfig(file) }
        let contents = try BackupCipher.open(file, prf: prf)
        #expect(try BackupCipher.open(file, input: code) == contents)
        try restored.restoreDecryptedBackup(contents)
        #expect(target.secrets.secrets(for: account.id) == session)
        #expect(restored.apiKeys == store.apiKeys)
        let rotated = AccountSecrets(accessToken: "fixture-next")
        source.secrets.save(rotated, for: account.id)
        let update = try EncryptedAccountBackup(store: store, cipher: key)
        #expect(!update.write(to: source.cloud, otherBytes: 950_000))
        #expect(source.cloud.data(forKey: EncryptedAccountBackup.cloudKey) == file)
        #expect(update.write(to: source.cloud, otherBytes: 0))
        let newer = try #require(source.cloud.data(forKey: EncryptedAccountBackup.cloudKey))
        let next = try BackupCipher.open(newer, prf: prf)
        #expect(try AppJSON.decode(SessionBackup.self, from: next).sessions[account.id] == rotated)
    }

    @Test func appleOpensTheSameFixturesAsAndroid() throws {
        let password = "Żółty rower i las 🌲"
        let fixtures = [
            (#""MPB1.AQABAgMEBQYHCAkKCwwNDg8AAQIDBAUGBwgJCgtkDx3pJCtzaOMrV8+cuU15Nkr/VV0gWzuWuadvGA==""#, password),
            (#""MPB1.AgABAgMEBQYHCAkKCwwNDg8AAQIDBAUGBwgJCgtcH7RyWNwR8ok29pFg9m7bsekRJilS1fmrvt3Z9g==""#,
             String(repeating: "0123456789ABCDEF", count: 4))
        ]
        let payload = Data(#"{"version":2}"#.utf8)
        for (text, secret) in fixtures {
            #expect(try BackupCipher.open(Data(text.utf8), input: secret) == payload)
        }
        let protected = Data(#""MPB1.AwABAgMEBQYHCAkKCwwNDg8ABHRlc3QAAQIDBAUGBwgJCgvRn2YBxvIaeVKmLGkvodJdceGHQOsOksPdywOoHrzMb46GW5aNn+o3u4r7qtclQWcBAgMEBQYHCAkKCwy4OBav8T6A+gmNrW0jt9UhNyHw6SE88dmmN5S4NQ==""#.utf8)
        let request = try BackupCipher.passkeyRequest(protected)
        let recovery = String(repeating: "0123456789ABCDEF", count: 4)
        #expect(request.id == Data("test".utf8))
        #expect(try BackupCipher.open(protected, prf: Data(0..<32)) == payload)
        #expect(try BackupCipher.open(protected, input: recovery) == payload)
        #expect(throws: (any Error).self) { try BackupCipher.open(protected, prf: Data(repeating: 1, count: 32)) }
        let base = try BackupCipher(mode: .recovery, input: recovery, salt: Data(0..<16))
        #expect(request.salt == base.prfSalt)
        let attached = try base.addingPasskey(id: request.id, prf: Data(0..<32))
        let second = try BackupCipher(localKey: attached.localKey).seal(payload)
        #expect(try BackupCipher.open(second, input: recovery) == payload)
        #expect(try BackupCipher.open(second, prf: Data(0..<32)) == payload)
        let cipher = try BackupCipher(mode: .password, input: password)
        let file = try cipher.seal(payload)
        #expect(try BackupCipher(localKey: cipher.localKey).seal(payload) != file)
        #expect(try BackupCipher.open(file, input: password.decomposedStringWithCanonicalMapping) == payload)
        #expect(throws: (any Error).self) { try BackupCipher.open(file, input: password + "x") }
        var modified = file
        modified[40] = modified[40] == 65 ? 66 : 65
        #expect(throws: (any Error).self) { try BackupCipher.open(modified, input: password) }
    }
    #endif
}
