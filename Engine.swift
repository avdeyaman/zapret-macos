import Foundation
import Combine

final class Engine: ObservableObject {
    @Published var installed = Setup.installed
    @Published var installing = false

    func configure(remove: Bool = false, then action: (() -> Void)? = nil) {
        guard !active, !installing else { return }
        installing = true
        error = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let failure = Setup.configure(remove: remove)
            DispatchQueue.main.async {
                self.installing = false
                self.installed = Setup.installed
                self.error = failure
                if failure == nil && self.installed { action?() }
            }
        }
    }

    static func title(_ id: String) -> String {
        if id == "general" { return "General" }
        return id.dropFirst(8).replacingOccurrences(of: "-", with: " ").uppercased()
    }

    @Published var active = false
    @Published var ready = false
    @Published var stopping = false
    @Published var error: String?
    var onStopped: (() -> Void)?
    private var task: NSXPCConnection?
    private var timer: Timer?
    private var flag: URL?

    func start(_ profile: String, block: Bool) {
        guard !active, !installing else { return }
        let payload: Data
        do {
            let input = try Updates.shared.history.current.input(profile)
            _ = try input.files()
            payload = try JSONEncoder().encode(input)
        } catch {
            self.error = error.localizedDescription
            return
        }
        error = nil
        let run = UUID()
        let marker = URL(fileURLWithPath: "/private/tmp/zapret-" + run.uuidString)
        guard installed else {
            configure { [weak self] in self?.start(profile, block: block) }
            return
        }
        let connection = NSXPCConnection(machServiceName: serviceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: EngineService.self)
        let finish: (String) -> Void = { [weak self, weak connection] detail in
            DispatchQueue.main.async {
                guard let self, let connection, self.task === connection else { return }
                self.timer?.invalidate()
                self.timer = nil
                self.task = nil
                connection.invalidate()
                self.active = false
                self.ready = false
                self.stopping = false
                try? FileManager.default.removeItem(at: marker)
                self.flag = nil
                if !detail.isEmpty { self.error = String(detail.suffix(450)) }
                let completion = self.onStopped
                self.onStopped = nil
                completion?()
            }
        }
        let lost = "Нет связи со службой. Переустановите её через меню Zapret."
        connection.invalidationHandler = { finish(lost) }
        connection.interruptionHandler = { finish(lost) }
        do {
            try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
            flag = marker
            task = connection
            active = true
            connection.resume()
            guard let remote = connection.remoteObjectProxyWithErrorHandler({ _ in finish(lost) }) as? EngineService
            else { finish(lost); return }
            remote.run(payload, block: block, id: run.uuidString, reply: finish)
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self, !self.stopping else { return }
                let up = FileManager.default.fileExists(atPath: "/var/run/localzapret-\(run.uuidString).ready")
                if up != self.ready { self.ready = up }
            }
        } catch {
            connection.invalidate()
            if flag != nil { try? FileManager.default.removeItem(at: marker); flag = nil }
            self.error = error.localizedDescription
        }
    }

    func stop() {
        guard let flag else { return }
        do {
            try FileManager.default.removeItem(at: flag)
            self.flag = nil
            stopping = true
            ready = false
        } catch let failure as CocoaError where failure.code == .fileNoSuchFile {
            self.flag = nil
            stopping = true
            ready = false
        } catch { self.error = error.localizedDescription }
    }
}
