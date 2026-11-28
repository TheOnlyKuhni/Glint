import Foundation
import ImageIO
import Security
import SystemConfiguration

/// Glint Cloud (Beta): the client for Glint's share-link service (the Worker in `Cloud/`).
///
/// Each Mac registers once and gets an install token, kept in the Keychain. There are no accounts: the token is what
/// owns the uploads and counts against the per-install storage quota.
enum GlintCloud {
    /// The service's address: the `GlintCloudURL` Info.plist key, or a `cloud.serverURL` default (to try a Worker
    /// running on this Mac). nil = Glint Cloud isn't available in this build.
    static var serverURL: URL? {
        let override = UserDefaults.standard.string(forKey: "cloud.serverURL")
        let value = override?.isEmpty == false ? override : Bundle.main.object(forInfoDictionaryKey: "GlintCloudURL") as? String
        guard let value, let url = URL(string: value), url.scheme?.hasPrefix("http") == true, url.host != nil else { return nil }
        return url
    }

    static var isAvailable: Bool { serverURL != nil }

    /// Whether this Mac has registered (it does with its first upload).
    static var isRegistered: Bool { serverURL.map { Keychain.token(for: $0) != nil } ?? false }

    struct Usage: Decodable, Equatable {
        let used: Int64
        let quota: Int64
        let uploads: Int
        /// The biggest file this Mac has stored right now.
        let largestUpload: Int64
        /// When this Mac last asked for more space (nil = never).
        let spaceRequestedAt: Date?
        let maxFileSize: Int64
        let keepDays: Int
        let uploadsEnabled: Bool
    }

    struct Uploaded: Decodable {
        let id: String
        let url: URL
        let fileURL: URL
        let expiresAt: Date
    }

    /// One of this Mac's uploads, as the service lists it.
    struct RemoteUpload: Decodable, Identifiable, Equatable {
        let id: String
        let name: String
        let size: Int64
        let url: URL
        let fileURL: URL
        let createdAt: Date
        let expiresAt: Date
        let views: Int
        let visibility: CloudVisibility
    }

    /// What the service said went wrong, in words for the user.
    struct Failure: LocalizedError {
        let code: String
        let message: String
        var errorDescription: String? { message }
        var isQuotaExceeded: Bool { code == "quota_exceeded" }
    }

    // MARK: Requests

    /// Storage used by this Mac. nil before the first upload (nothing is registered just to look).
    static func usage() async throws -> Usage? {
        guard isRegistered else { return nil }
        return try decode(Usage.self, from: await send(path: "v1/usage"))
    }

    /// Uploads a file and returns its link. `progress` gets 0…1 on the main actor while it's sent.
    static func upload(_ file: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> Uploaded {
        // Asking first means a full quota or a too-large file is refused before anything is sent.
        if let usage = try await usage() {
            let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            if !usage.uploadsEnabled {
                throw Failure(code: "uploads_paused", message: "Glint Cloud isn't taking new uploads right now. Existing links still work.")
            }
            if size > usage.maxFileSize {
                throw Failure(code: "file_too_large", message: "Files can be up to \(bytes(usage.maxFileSize)) during the Glint Cloud beta. This one is \(bytes(size)).")
            }
            if usage.used + size > usage.quota {
                let free = max(0, usage.quota - usage.used)
                let state = usage.used >= usage.quota
                    ? "Your Glint Cloud storage is full (\(bytes(usage.quota)))."
                    : "This file (\(bytes(size))) doesn't fit in your Glint Cloud storage: \(bytes(free)) of \(bytes(usage.quota)) is free."
                throw Failure(code: "quota_exceeded", message: state + " Delete some uploads or request more space in Settings › Cloud, or wait until older ones expire.")
            }
        }
        let name = file.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "capture"
        var headers = ["X-Glint-Filename": name, "X-Glint-Scale": String(scale(of: file))]
        switch Defaults[Prefs.cloudDefaultVisibility] {
        case .onlyMe: headers["X-Glint-Visibility"] = "private"
        case .password:
            // Without a usable password the service makes the upload private, never public.
            headers["X-Glint-Visibility"] = "password"
            headers["X-Glint-Password"] = defaultPassword?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        case .everyone, .invite: break
        }
        let data = try await send(path: "v1/uploads", method: "POST", headers: headers, file: file, progress: progress)
        return try decode(Uploaded.self, from: data)
    }

    /// 2 for a Retina screenshot (144 dpi), so the share page shows it at its size on screen. Videos are 1.
    private static func scale(of file: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let dpi = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue else { return 1 }
        return abs(dpi - 144) < 2 ? 2 : (abs(dpi - 216) < 2 ? 3 : 1)
    }

    /// Deletes one upload. One that's already gone counts as deleted.
    static func delete(id: String) async throws {
        _ = try await send(path: "v1/uploads/\(id)", method: "DELETE")
    }

    /// This Mac's uploads, newest first (empty before the first upload).
    static func uploads() async throws -> [RemoteUpload] {
        guard isRegistered else { return [] }
        struct List: Decodable { let uploads: [RemoteUpload] }
        return try decode(List.self, from: await send(path: "v1/uploads")).uploads
    }

    /// The uploads whose name or text has every word of `query` (searched on the server, so uploads from this
    /// account's other devices are found too).
    /// nil when the service can't search yet.
    static func uploads(matching query: String) async throws -> [RemoteUpload]? {
        guard isRegistered else { return [] }
        struct List: Decodable { let uploads: [RemoteUpload]; let searched: Bool? }
        let list = try decode(List.self, from: await send(path: "v1/uploads", query: [URLQueryItem(name: "q", value: query)]))
        return list.searched == true ? list.uploads : nil
    }

    /// Stores the text found in an upload, for searching.
    static func setText(id: String, text: String) async throws {
        let body = try JSONEncoder().encode(["text": text])
        _ = try await send(path: "v1/uploads/\(id)/text", method: "PUT", headers: ["Content-Type": "application/json"], body: body)
    }

    /// Asks the owner for more storage for this Mac ("Request More Space"). Once a day.
    static func requestSpace(message: String) async throws {
        let body = try JSONEncoder().encode(["message": message])
        _ = try await send(path: "v1/space-request", method: "POST", headers: ["Content-Type": "application/json"], body: body)
    }

    // MARK: Account

    /// One device of the account: a Mac with Glint, or a browser showing the library.
    struct Device: Decodable, Identifiable, Equatable {
        let id: String
        let kind: String
        let name: String
        let current: Bool
        let addedAt: Date
        let lastSeen: Date
        var isMac: Bool { kind == "mac" }
    }

    struct Account: Decodable, Equatable {
        let devices: [Device]
        let passkeys: Int
        let recoveryKeyCreatedAt: Date?
    }

    /// A one-time code for "Add a Device": `url` for the QR code (a browser), the code itself for another Mac.
    struct Pairing: Decodable, Equatable {
        let code: String
        let url: URL
        let expiresAt: Date
    }

    /// The account this Mac belongs to (nil before the first upload).
    static func account() async throws -> Account? {
        guard isRegistered else { return nil }
        return try decode(Account.self, from: await send(path: "v1/account"))
    }

    static func createPairing() async throws -> Pairing {
        try decode(Pairing.self, from: await send(path: "v1/account/pairing", method: "POST"))
    }

    /// A one-click link that signs this Mac's browser in to the web library (two minutes, once). A browser that's
    /// already signed in just opens the library, or `item`'s page (for ones that aren't public).
    static func libraryLink(opening item: CloudItem? = nil) async throws -> URL {
        struct Link: Decodable { let url: URL }
        let url = try decode(Link.self, from: await send(path: "v1/account/web-login", method: "POST")).url
        guard let item, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.queryItems = [URLQueryItem(name: "next", value: item.pagePath)]
        return parts.url ?? url
    }

    // MARK: Who can see

    /// Something that has its own "who can see": an upload or a collection.
    enum CloudItem: Hashable {
        case upload(String)
        case collection(String)

        var apiPath: String {
            switch self {
            case let .upload(id): "uploads/\(id)"
            case let .collection(id): "collections/\(id)"
            }
        }

        /// Its page on the service ("/<id>" or "/c/<id>").
        var pagePath: String {
            switch self {
            case let .upload(id): "/\(id)"
            case let .collection(id): "/c/\(id)"
            }
        }
    }

    struct Invite: Decodable, Identifiable, Equatable {
        let id: String
        let label: String
        let createdAt: Date
        let claimedAt: Date?
        let claimedBy: String?
    }

    struct Access: Decodable, Equatable {
        let visibility: CloudVisibility
        let hasPassword: Bool
        let invites: [Invite]
    }

    static func access(_ item: CloudItem) async throws -> Access {
        try decode(Access.self, from: await send(path: "v1/\(item.apiPath)/access"))
    }

    /// `password` is needed when switching to `.password` without one set, and replaces the old one when given.
    static func setAccess(_ item: CloudItem, visibility: CloudVisibility, password: String? = nil) async throws -> Access {
        var body = ["visibility": visibility.rawValue]
        if let password, !password.isEmpty { body["password"] = password }
        return try decode(Access.self, from: await send(path: "v1/\(item.apiPath)/access", method: "PUT",
                                                       headers: ["Content-Type": "application/json"], body: JSONEncoder().encode(body)))
    }

    /// A new invite link: it works in the first browser that opens it. The service keeps only its hash, so this is the
    /// only time it's shown.
    static func createInvite(_ item: CloudItem, label: String) async throws -> URL {
        struct Created: Decodable { let url: URL }
        let body = try JSONEncoder().encode(["label": label])
        return try decode(Created.self, from: await send(path: "v1/\(item.apiPath)/invites", method: "POST",
                                                         headers: ["Content-Type": "application/json"], body: body)).url
    }

    static func revokeInvite(_ item: CloudItem, inviteID: String) async throws {
        _ = try await send(path: "v1/\(item.apiPath)/invites/\(inviteID)", method: "DELETE")
    }

    // MARK: Collections

    /// Several uploads behind one link.
    struct Collection: Decodable, Identifiable, Equatable {
        let id: String
        let name: String
        let url: URL
        let count: Int
        let views: Int
        let visibility: CloudVisibility
        let createdAt: Date
    }

    static func collections() async throws -> [Collection] {
        guard isRegistered else { return [] }
        struct List: Decodable { let collections: [Collection] }
        return try decode(List.self, from: await send(path: "v1/collections")).collections
    }

    /// A new collection with these uploads (an empty name gets a dated one).
    static func createCollection(name: String, uploadIDs: [String]) async throws -> Collection {
        struct Body: Encodable { let name: String; let uploadIDs: [String] }
        return try decode(Collection.self, from: await send(path: "v1/collections", method: "POST", headers: ["Content-Type": "application/json"],
                                                           body: JSONEncoder().encode(Body(name: name, uploadIDs: uploadIDs))))
    }

    static func addToCollection(id: String, uploadIDs: [String]) async throws -> Collection {
        let body = try JSONEncoder().encode(["uploadIDs": uploadIDs])
        return try decode(Collection.self, from: await send(path: "v1/collections/\(id)/items", method: "POST",
                                                           headers: ["Content-Type": "application/json"], body: body))
    }

    /// The ids of a collection's files, in its order.
    static func collectionUploadIDs(id: String) async throws -> [String] {
        struct Detail: Decodable { let uploadIDs: [String] }
        return try decode(Detail.self, from: await send(path: "v1/collections/\(id)")).uploadIDs
    }

    static func renameCollection(id: String, name: String) async throws {
        let body = try JSONEncoder().encode(["name": name])
        _ = try await send(path: "v1/collections/\(id)", method: "PUT", headers: ["Content-Type": "application/json"], body: body)
    }

    /// Takes a file out of a collection (the upload stays).
    static func removeFromCollection(id: String, uploadID: String) async throws {
        _ = try await send(path: "v1/collections/\(id)/items/\(uploadID)", method: "DELETE")
    }

    /// One of this account's files, whatever its access (for thumbnails).
    static func fileData(uploadID: String) async throws -> Data {
        try await send(path: "v1/uploads/\(uploadID)/file")
    }

    /// Deletes the collection (its files stay).
    static func deleteCollection(id: String) async throws {
        _ = try await send(path: "v1/collections/\(id)", method: "DELETE")
    }

    /// A new recovery key; the previous one stops working. The service only keeps its hash.
    static func createRecoveryKey() async throws -> String {
        struct Key: Decodable { let key: String }
        return try decode(Key.self, from: await send(path: "v1/account/recovery-key", method: "POST")).key
    }

    /// This Mac joins another account (code from one of its devices, or its recovery key) and takes its uploads along.
    static func join(code: String? = nil, recoveryKey: String? = nil) async throws {
        guard let server = serverURL else { return }
        let body = try JSONEncoder().encode(code.map { ["code": $0] } ?? ["recoveryKey": recoveryKey ?? ""])
        struct Joined: Decodable { let token: String }
        let data = try await send(path: "v1/account/join", method: "POST", headers: ["Content-Type": "application/json"], body: body)
        Keychain.setToken(try decode(Joined.self, from: data).token, for: server)
    }

    static func removeDevice(id: String) async throws {
        _ = try await send(path: "v1/account/devices/\(id)", method: "DELETE")
    }

    /// The Mac's name as set in System Settings › General › Sharing.
    static var deviceName: String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    }

    /// Deletes every upload from this Mac.
    static func deleteAll() async throws {
        guard isRegistered else { return }
        _ = try await send(path: "v1/uploads", method: "DELETE")
    }

    static func bytes(_ count: Int64) -> String { byteFormatter.string(fromByteCount: count) }

    /// "0 KB" rather than "Zero KB".
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter
    }()

    /// Forgets this Mac's install tokens (Uninstall Glint). Uploads stay until they expire.
    static func forgetTokens() { Keychain.deleteAll() }

    /// The password new uploads get when "New uploads can be seen by" is People with a password. Kept in the Keychain.
    static var defaultPassword: String? {
        get { Keychain.secret(account: "default-password") }
        set { Keychain.setSecret(newValue, account: "default-password") }
    }

    // MARK: Plumbing

    /// Sends an authorized request (registering first when needed) and returns the body of a successful answer.
    /// A token the service doesn't know (its database was reset) is replaced once.
    private static func send(path: String, method: String = "GET", query: [URLQueryItem] = [], headers: [String: String] = [:], body: Data? = nil,
                             file: URL? = nil, progress: (@MainActor (Double) -> Void)? = nil, retry: Bool = true) async throws -> Data {
        guard let server = serverURL else { throw Failure(code: "unavailable", message: "Glint Cloud isn't available in this version of Glint.") }
        let token: String
        if let saved = Keychain.token(for: server) { token = saved } else { token = try await register(at: server) }
        var request = URLRequest(url: query.isEmpty ? server.appending(path: path) : server.appending(path: path).appending(queryItems: query))
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("Glint/\(Bundle.main.shortVersion)", forHTTPHeaderField: "User-Agent")
        // Shown in the account's device list ("MacBook Pro").
        request.setValue(deviceName.addingPercentEncoding(withAllowedCharacters: .alphanumerics), forHTTPHeaderField: "X-Glint-Device")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = body

        let (data, response): (Data, URLResponse)
        if let file {
            request.timeoutInterval = 600
            (data, response) = try await URLSession.shared.upload(for: request, fromFile: file, delegate: progress.map(ProgressDelegate.init))
        } else {
            (data, response) = try await URLSession.shared.data(for: request)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, retry {
            Keychain.setToken(nil, for: server)
            return try await send(path: path, method: method, query: query, headers: headers, body: body, file: file, progress: progress, retry: false)
        }
        guard (200..<300).contains(status) else { throw failure(from: data, status: status) }
        return data
    }

    /// The registration in flight, so two uploads started together share one token.
    private static var registering: Task<String, Error>?

    private static func register(at server: URL) async throws -> String {
        if let registering { return try await registering.value }
        let task = Task { try await requestToken(at: server) }
        registering = task
        defer { registering = nil }
        return try await task.value
    }

    private static func requestToken(at server: URL) async throws -> String {
        var request = URLRequest(url: server.appending(path: "v1/register"))
        request.httpMethod = "POST"
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw failure(from: data, status: status) }
        struct Registered: Decodable { let token: String }
        let token = try decode(Registered.self, from: data).token
        Keychain.setToken(token, for: server)
        return token
    }

    private static func failure(from data: Data, status: Int) -> Failure {
        struct Body: Decodable { let error: String; let message: String }
        if let body = try? JSONDecoder().decode(Body.self, from: data) { return Failure(code: body.error, message: body.message) }
        return Failure(code: "http_\(status)", message: "Glint Cloud didn't answer as expected (error \(status)). Please try again later.")
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let parser = ISO8601DateFormatter()
            parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = parser.date(from: text) ?? ISO8601DateFormatter().date(from: text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(text)"))
            }
            return date
        }
        return try decoder.decode(type, from: data)
    }
}

/// Reports how much of an upload was sent.
private nonisolated final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @MainActor (Double) -> Void

    init(_ onProgress: @escaping @MainActor (Double) -> Void) { self.onProgress = onProgress }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        let fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        Task { @MainActor [onProgress] in onProgress(fraction) }
    }
}

/// The install token, one per service address (so a Worker on this Mac doesn't replace the real one).
private enum Keychain {
    private static let service = "Glint Cloud"

    private static func query(_ server: URL) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: server.host.map { h in server.port.map { "\(h):\($0)" } ?? h } ?? server.absoluteString]
    }

    static func token(for server: URL) -> String? {
        var query = query(server)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Other secrets of Glint Cloud (the default password), under the same service as the tokens.
    static func secret(account: String) -> String? {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
                                      kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func setSecret(_ value: String?, account: String) {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(query as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var item = query
        item[kSecValueData] = Data(value.utf8)
        item[kSecAttrLabel] = "Glint Cloud password for new uploads"
        SecItemAdd(item as CFDictionary, nil)
    }

    static func deleteAll() {
        // One per call on macOS's file-based keychain, so repeat until none is left.
        let query = [kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary
        for _ in 0..<20 where SecItemDelete(query) == errSecSuccess {}
    }

    static func setToken(_ token: String?, for server: URL) {
        SecItemDelete(query(server) as CFDictionary)
        guard let token else { return }
        var item = query(server)
        item[kSecValueData] = Data(token.utf8)
        item[kSecAttrLabel] = "Glint Cloud install token"
        SecItemAdd(item as CFDictionary, nil)
    }
}
