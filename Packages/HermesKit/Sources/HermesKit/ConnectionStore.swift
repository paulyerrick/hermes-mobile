import Foundation
import Security

/// The paired backends and which one is in use.
public struct SavedConnections: Codable, Sendable, Hashable {
    public var connections: [HermesConnection]
    public var selectedID: UUID?

    public init(connections: [HermesConnection] = [], selectedID: UUID? = nil) {
        self.connections = connections
        self.selectedID = selectedID
    }

    /// The connection in use: the selected one, else the first.
    public var selected: HermesConnection? {
        connections.first { $0.id == selectedID } ?? connections.first
    }

    /// Adds a connection, or replaces the one for the same Mac, and selects it.
    /// Returns the id the connection is saved under.
    ///
    /// Re-pairing the same Mac (any address in common, or the same Hermes install)
    /// replaces the old entry rather than piling up duplicates with dead tokens.
    /// A different Mac is added beside the others.
    @discardableResult
    public mutating func upsert(_ connection: HermesConnection) -> UUID {
        var connection = connection
        if let index = connections.firstIndex(where: { Self.isSameMac($0, connection) }) {
            connection.id = connections[index].id
            if connection.installID == nil { connection.installID = connections[index].installID }
            connections[index] = connection
        } else {
            connections.append(connection)
        }
        selectedID = connection.id
        return connection.id
    }

    /// The saved connection that `connection` would replace, if any.
    public func existing(matching connection: HermesConnection) -> HermesConnection? {
        connections.first { Self.isSameMac($0, connection) }
    }

    /// Records the install id a connection's Mac reported. Returns the ids of other
    /// saved connections to the same install (pairings of one Mac made under
    /// addresses that have nothing in common), which the caller may forget.
    @discardableResult
    public mutating func recordInstallID(_ installID: String, for id: UUID) -> [UUID] {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return [] }
        connections[index].installID = installID
        return connections.filter { $0.id != id && $0.installID == installID }.map(\.id)
    }

    private static func isSameMac(_ saved: HermesConnection, _ new: HermesConnection) -> Bool {
        if saved.id == new.id { return true }
        if let a = saved.installID, let b = new.installID, a == b { return true }
        return !Set(saved.baseURLs).isDisjoint(with: new.baseURLs)
    }

    public mutating func remove(id: UUID) {
        connections.removeAll { $0.id == id }
        if selectedID == id { selectedID = connections.first?.id }
    }

    public mutating func select(id: UUID) {
        if connections.contains(where: { $0.id == id }) { selectedID = id }
    }
}

/// Where paired connections are kept. They hold access tokens, so the real store is the Keychain.
public protocol ConnectionStore: Sendable {
    func load() throws -> SavedConnections
    func save(_ saved: SavedConnections) throws
}

extension ConnectionStore {
    /// Loads, applies a change and saves. Returns the new state.
    @discardableResult
    public func update(_ change: (inout SavedConnections) -> Void) throws -> SavedConnections {
        var saved = try load()
        change(&saved)
        try save(saved)
        return saved
    }
}

public enum ConnectionStoreError: Error, LocalizedError, Sendable, Hashable {
    case keychain(OSStatus)
    case corrupted

    public var errorDescription: String? {
        switch self {
        case .keychain(let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            return "Couldn't use the Keychain to keep your Mac's access code (\(detail)). Unlock the phone and try again."
        case .corrupted:
            return "The saved connection couldn't be read. Pair with your Mac again."
        }
    }
}

/// Keeps connections in one Keychain item, readable after the first unlock and never synced or restored to another device.
public struct KeychainConnectionStore: ConnectionStore {
    public let service: String
    public let account: String

    public init(service: String = "HermesMobile.connections", account: String = "default") {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func load() throws -> SavedConnections {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { throw ConnectionStoreError.corrupted }
            do {
                return try JSONDecoder().decode(SavedConnections.self, from: data)
            } catch {
                throw ConnectionStoreError.corrupted
            }
        case errSecItemNotFound:
            return SavedConnections()
        default:
            throw ConnectionStoreError.keychain(status)
        }
    }

    public func save(_ saved: SavedConnections) throws {
        if saved.connections.isEmpty {
            let status = SecItemDelete(baseQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw ConnectionStoreError.keychain(status) }
            return
        }
        let data = try JSONEncoder().encode(saved)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(baseQuery.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ConnectionStoreError.keychain(status) }
    }
}

/// Keeps connections in memory, for previews and tests.
public final class InMemoryConnectionStore: ConnectionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: SavedConnections

    public init(_ saved: SavedConnections = SavedConnections()) {
        self.saved = saved
    }

    public func load() throws -> SavedConnections {
        lock.lock()
        defer { lock.unlock() }
        return saved
    }

    public func save(_ saved: SavedConnections) throws {
        lock.lock()
        defer { lock.unlock() }
        self.saved = saved
    }
}
