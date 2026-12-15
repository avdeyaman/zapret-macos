import Foundation
import Combine
import CryptoKit

struct Catalog: Codable {
    var revision = ""
    var profiles = Dictionary(uniqueKeysWithValues: Command.profiles.map { ($0, Recipe(template: $0)) })
    var assets = [String: Data]()
    var skipped = [String]()

    func input(_ id: String) throws -> StrategyInput {
        guard let recipe = profiles[id] else { throw UpdateError.incompatible }
        return StrategyInput(recipe: recipe, assets: assets)
    }

    func validate() throws {
        guard profiles.count <= 96, Set(Command.profiles).isSubset(of: profiles.keys),
              profiles.keys.allSatisfy({ $0.range(of: #"\Ageneral(?:-[a-z0-9]+)*\z"#, options: .regularExpression) != nil }) else {
            throw UpdateError.invalid
        }
        for id in profiles.keys { _ = try input(id).files() }
    }

    func verify() throws {
        try validate()
        #if ENGINE_TEST
        let engine = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TEST_ZAPRET_ENGINE"]!)
        #else
        let engine = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/utunws")
        #endif
        let digest = SHA256.hash(data: try Data(contentsOf: engine)).map { String(format: "%02x", $0) }.joined()
        guard digest == "a9661969ff6fe401f764559102d13a58f04d226633080a080067510f946a9ef0" else {
            throw UpdateError.rejected("utunws")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        for id in profiles.keys {
            var files = try input(id).files()
            files["profile.conf"] = Data("--dry-run\n".utf8) + files["profile.conf"]!
            for (file, data) in files { try data.write(to: folder.appendingPathComponent(file)) }
            let proc = Process()
            proc.executableURL = engine
            proc.currentDirectoryURL = folder
            proc.arguments = ["@profile.conf"]
            let output = Pipe()
            proc.standardOutput = output
            proc.standardError = output
            try proc.run()
            let log = output.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0, log.range(of: Data("parameters verified".utf8)) != nil else {
                throw UpdateError.rejected(id)
            }
        }
    }
}

struct History: Codable {
    var current = Catalog()
    var previous: Catalog?
    var checked: Date?
    static let directory = URL.applicationSupportDirectory.appendingPathComponent("ZapretMac", isDirectory: true)
    static let path = directory.appendingPathComponent("strategies-v1.json")

    static func read(from path: URL = path) -> History {
        guard let data = try? Data(contentsOf: path), data.count < 2_000_000,
              let value = try? JSONDecoder().decode(History.self, from: data),
              (try? value.current.validate()) != nil else { return History() }
        var result = value
        if let backup = result.previous, (try? backup.validate()) == nil { result.previous = nil }
        return result
    }

    func save(to path: URL = path) throws {
        let data = try JSONEncoder().encode(self)
        guard data.count < 2_000_000 else { throw UpdateError.invalid }
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: path, options: .atomic)
    }

    func restored(builtIn: Bool) -> History {
        var result = History()
        if !builtIn, let old = previous { result.current = old }
        return result
    }

    mutating func apply(_ next: Catalog) {
        if next.profiles != current.profiles || next.assets != current.assets { previous = current }
        current = next
        checked = Date()
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum GitHub {
    struct Tree: Decodable {
        struct Entry: Decodable { let path, type, mode, sha: String; let size: Int? }
        let tree: [Entry]
        let truncated: Bool
    }
    static let repo = "Flowseal/zapret-discord-youtube"
    static let api = "https://api.github.com/repos/" + repo
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 30
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    static func get(_ path: String, limit: Int = 2_000_000) async throws -> Data {
        guard let url = URL(string: path) else { throw UpdateError.invalid }
        var request = URLRequest(url: url)
        request.setValue("ZapretMac/1", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdateError.invalid }
        guard http.statusCode == 200 else { throw UpdateError.github(http.statusCode) }
        guard response.expectedContentLength <= limit else { throw UpdateError.invalid }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw UpdateError.invalid }
            data.append(byte)
        }
        return data
    }

    static func refresh(_ old: Catalog) async throws -> Catalog {
        struct Commit: Decodable { let sha: String }
        let head = try await get(api + "/commits?per_page=1")
        guard let sha = try JSONDecoder().decode([Commit].self, from: head).first?.sha,
              sha.range(of: #"\A[a-f0-9]{40}\z"#, options: .regularExpression) != nil else { throw UpdateError.invalid }
        if old.revision == sha { return old }
        let data = try await get(api + "/git/trees/\(sha)?recursive=1")
        let tree = try JSONDecoder().decode(Tree.self, from: data)
        guard !tree.truncated else { throw UpdateError.invalid }
        var next = Catalog()
        next.revision = sha
        let entries = tree.tree.filter { $0.type == "blob" && $0.mode == "100644" }
        func download(_ entry: Tree.Entry, limit: Int) async throws -> Data {
            guard let size = entry.size, size > 0, size <= limit else { throw UpdateError.invalid }
            let url = URL(string: "https://raw.githubusercontent.com/\(repo)/\(sha)")!.appendingPathComponent(entry.path)
            let data = try await get(url.absoluteString, limit: limit)
            guard size == data.count, Flowseal.gitHash(data) == entry.sha else { throw UpdateError.invalid }
            return data
        }
        for name in StrategyInput.names {
            let path = (name.hasSuffix(".bin") ? "bin/" : "lists/") + name
            guard let entry = entries.first(where: { $0.path == path }) else { throw UpdateError.invalid }
            let local = Data(base64Encoded: Embedded.data[name]!)!
            let normalized = name.hasSuffix(".txt") ? Data(String(decoding: local, as: UTF8.self)
                .replacingOccurrences(of: "\r\n", with: "\n").utf8) : local
            if [Flowseal.gitHash(local), Flowseal.gitHash(normalized)].contains(entry.sha) { continue }
            if let cached = old.assets[name], Flowseal.gitHash(cached) == entry.sha { next.assets[name] = cached }
            else { next.assets[name] = try await download(entry, limit: 16384) }
        }
        var seen = Set<String>()
        for entry in entries {
            guard let id = Flowseal.identifier(entry.path) else { continue }
            guard seen.insert(id).inserted, seen.count <= 96 else { throw UpdateError.invalid }
            if let known = Flowseal.mappings.first(where: { $0.value.blob == entry.sha }) {
                next.profiles[id] = Recipe(template: known.key)
            } else {
                let batch = try await download(entry, limit: 65536)
                do { next.profiles[id] = try Flowseal.convert(batch) }
                catch {
                    next.skipped.append(id)
                    if let previous = old.profiles[id] { next.profiles[id] = previous }
                }
            }
        }
        guard seen.count > next.skipped.count else { throw UpdateError.incompatible }
        try next.verify()
        return next
    }
}

final class Updates: ObservableObject {
    static let shared = Updates()
    static let key = "autoUpdateStrategies"
    private let defaults = UserDefaults.standard
    private var timer: Timer?
    @Published private(set) var history = History.read()
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    var profiles: [String] {
        history.current.profiles.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func schedule() {
        defaults.register(defaults: [Self.key: true])
        normalizeSelection()
        check(manual: false)
        timer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            self?.check(manual: false)
        }
    }

    private func normalizeSelection() {
        if let id = defaults.string(forKey: "packetProfile"), history.current.profiles[id] == nil {
            defaults.set("general-fake-tls-auto", forKey: "packetProfile")
        }
    }

    func check(manual: Bool) {
        guard !busy else { return }
        let last = defaults.object(forKey: "lastStrategyAttempt") as? Date ?? .distantPast
        guard manual || (defaults.bool(forKey: Self.key) && Date().timeIntervalSince(last) >= 21600) else { return }
        defaults.set(Date(), forKey: "lastStrategyAttempt")
        let current = history.current
        message = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let next = try await GitHub.refresh(current)
                var updated = history
                updated.apply(next)
                try updated.save()
                history = updated
                normalizeSelection()
                if next.profiles != current.profiles || next.assets != current.assets {
                    message = "Обновлено · со следующего запуска движка"
                } else if manual { message = "Совместимых изменений нет" }
            } catch { message = "Обновление не удалось · " + error.localizedDescription }
        }
    }

    func rollback(builtIn: Bool = false) {
        guard !busy, builtIn || history.previous != nil else { return }
        let restored = history.restored(builtIn: builtIn)
        do {
            try restored.save()
            history = restored
            defaults.set(false, forKey: Self.key)
            normalizeSelection()
            message = "Версия восстановлена · автообновление выключено"
        } catch { message = error.localizedDescription }
    }
}
