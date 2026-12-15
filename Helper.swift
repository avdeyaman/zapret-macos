import Foundation

final class Session: NSObject, EngineService {
    let owner: pid_t
    init(owner: pid_t) { self.owner = owner }

    func run(_ payload: Data, block: Bool, id: String, reply: @escaping (String) -> Void) {
        guard payload.count <= 256000, let input = try? JSONDecoder().decode(StrategyInput.self, from: payload),
              let uuid = UUID(uuidString: id),
              uuid.uuidString == id, owner > 1,
              let script = try? Command.command(input: input, run: uuid, block: block, owner: owner) else { reply("Недопустимый профиль или идентификатор."); return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/var/root", "LC_ALL": "C"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
            let detail = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus == 0 { reply("") }
            else { reply(detail.isEmpty ? "Движок не запущен." : String(decoding: detail.suffix(450), as: UTF8.self)) }
        } catch { reply(error.localizedDescription) }
    }
}

#if !SERVICE_TEST
@main final class Helper: NSObject, NSXPCListenerDelegate {
    private static let delegate = Helper()
    private static let listener = NSXPCListener(machServiceName: serviceName)

    static func main() {
        let args = CommandLine.arguments
        guard geteuid() == 0, args.count == 3, let uid = uid_t(args[1]), uid > 0,
              args[2].range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil else { exit(1) }
        listener.setConnectionCodeSigningRequirement("cdhash H\"\(args[2])\"")
        listener.delegate = delegate
        listener.resume()
        dispatchMain()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == uid_t(CommandLine.arguments[1]) else { return false }
        connection.exportedInterface = NSXPCInterface(with: EngineService.self)
        connection.exportedObject = Session(owner: connection.processIdentifier)
        connection.resume()
        return true
    }
}
#endif
