import Foundation
import Security

@main struct ServiceTests {
    static func main() throws {
        guard let hash = Setup.signature else { fatalError("Missing code hash") }
        var requirement: SecRequirement?
        let rule = "cdhash H\"\(hash)\""
        precondition(SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess)
        var code: SecCode?
        precondition(SecCodeCopySelf([], &code) == errSecSuccess)
        precondition(SecCodeCheckValidity(code!, [], requirement!) == errSecSuccess)
        let config = try Setup.manifest(hash: hash)
        let parsed = try PropertyListSerialization.propertyList(from: config, format: nil) as! [String: Any]
        precondition(parsed["ProgramArguments"] as! [String] == [Setup.executable, String(getuid()), hash])
        for remove in [false, true] {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = ["-n", "-c", try Setup.script(remove: remove)]
            try proc.run()
            proc.waitUntilExit()
            precondition(proc.terminationStatus == 0)
        }
        let session = Session(owner: getpid())
        var rejected = 0
        session.run(Data(), block: false, id: UUID().uuidString) { if !$0.isEmpty { rejected += 1 } }
        session.run(try JSONEncoder().encode(StrategyInput(recipe: Recipe(template: "general"), assets: [:])), block: false, id: "invalid") { if !$0.isEmpty { rejected += 1 } }
        precondition(rejected == 2)
        print("Service checks OK")
    }
}
