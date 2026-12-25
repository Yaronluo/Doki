import Foundation
import DokiCore
import DokiAppCore

@MainActor
enum TVCredentialStore {
    static var lastProvisioningError: String? {
        get { KeychainCredentialStore.tvShared.lastProvisioningError }
        set { KeychainCredentialStore.tvShared.lastProvisioningError = newValue }
    }

    #if DEBUG
    static var testingNamespace: String? {
        get { KeychainCredentialStore.tvShared.testingNamespace }
        set { KeychainCredentialStore.tvShared.testingNamespace = newValue }
    }
    #endif

    @discardableResult
    static func clearAll() -> Bool {
        KeychainCredentialStore.tvShared.clearAll()
    }

    static func read(_ name: String) -> Data? {
        KeychainCredentialStore.tvShared.read(name)
    }

    static func save(_ data: Data, name: String) throws {
        try KeychainCredentialStore.tvShared.save(data, name: name)
    }

    static func clear(_ name: String) {
        KeychainCredentialStore.tvShared.clear(name)
    }

    static var bangumiToken: String? {
        KeychainCredentialStore.tvShared.bangumiToken
    }

    @discardableResult
    static func importBangumiTokenProvisioningIfPresent() -> Bool {
        KeychainCredentialStore.tvShared.importBangumiTokenProvisioningIfPresent()
    }

    static func services(importProvisioning: Bool) -> TVServiceCredentials {
        KeychainCredentialStore.tvShared.services(importProvisioning: importProvisioning)
    }
}
