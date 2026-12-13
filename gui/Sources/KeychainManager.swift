// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group

import Foundation
import Security

/// Keychain service identifier for storing Wi-Fi credentials.
private let keychainService = "com.rtl8723be.macos.wifi.credentials"

/// Errors that can occur during keychain operations.
enum KeychainError: LocalizedError, Equatable {
    case itemNotFound
    case duplicateItem
    case invalidData
    case unexpectedStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .itemNotFound: return "No saved password found for this network."
        case .duplicateItem: return "A password for this network already exists."
        case .invalidData: return "The stored password data is invalid."
        case .unexpectedStatus(let status): return "Keychain error: \(status) (\(SecCopyErrorMessageString(status, nil) as String? ?? "unknown"))"
        }
    }
}

/// Manager for storing, retrieving, and removing Wi-Fi passwords in the macOS Keychain.
/// Uses `kSecClassGenericPassword` with the SSID as the account and BSSID as a label for uniqueness.
/// Plain class (no ObservableObject needed) for macOS 13+ compatibility.
@MainActor
final class KeychainManager {
    /// Shared instance for app-wide access.
    static let shared = KeychainManager()

    private init() {}

    /// Saves a password for the given network (SSID + BSSID).
    /// - Parameters:
    ///   - ssid: The network SSID.
    ///   - bssid: The network BSSID (MAC address) for uniqueness.
    ///   - password: The WPA2-PSK passphrase (8-63 characters).
    /// - Throws: `KeychainError` if the operation fails.
    func savePassword(ssid: String, bssid: String, password: String) throws {
        guard (8...63).contains(password.count) else {
            throw KeychainError.invalidData
        }

        let account = "\(ssid)|\(bssid)"
        let data = Data(password.utf8)

        // Delete any existing entry first to handle updates
        try? deletePassword(ssid: ssid, bssid: bssid)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Wi-Fi: \(ssid) (\(bssid))",
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false // Don't sync Wi-Fi passwords across devices
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            if status == errSecDuplicateItem {
                throw KeychainError.duplicateItem
            }
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Retrieves the saved password for the given network.
    /// - Parameters:
    ///   - ssid: The network SSID.
    ///   - bssid: The network BSSID.
    /// - Returns: The password string, or `nil` if not found.
    func getPassword(ssid: String, bssid: String) -> String? {
        let account = "\(ssid)|\(bssid)"

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess,
              let data = result as? Data,
              let password = String(data: data, encoding: .utf8) else {
            return nil
        }
        return password
    }

    /// Removes the saved password for the given network.
    /// - Parameters:
    ///   - ssid: The network SSID.
    ///   - bssid: The network BSSID.
    /// - Throws: `KeychainError` if the operation fails (except `itemNotFound` which is treated as success).
    func deletePassword(ssid: String, bssid: String) throws {
        let account = "\(ssid)|\(bssid)"

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Checks if a password is saved for the given network.
    /// - Parameters:
    ///   - ssid: The network SSID.
    ///   - bssid: The network BSSID.
    /// - Returns: `true` if a password exists in the keychain.
    func hasPassword(ssid: String, bssid: String) -> Bool {
        getPassword(ssid: ssid, bssid: bssid) != nil
    }

    /// Returns all saved network credentials (SSID, BSSID) for auto-reconnect support.
    /// - Returns: Array of (ssid, bssid) tuples.
    func allSavedNetworks() -> [(ssid: String, bssid: String)] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess,
              let items = result as? [[String: Any]] else {
            return []
        }

        return items.compactMap { item in
            guard let account = item[kSecAttrAccount as String] as? String else { return nil }
            let parts = account.split(separator: "|", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return (ssid: String(parts[0]), bssid: String(parts[1]))
        }
    }
}