import Foundation
@main struct CheckEngine {
    static func main() throws {
        precondition(Command.profiles.count == 24)
        for id in Command.profiles {
            let code = try Command.command(input: StrategyInput(recipe: Recipe(template: id), assets: [:]), run: UUID(), block: true)
            let data = code.components(separatedBy: "cd \"$dir\"\n").last!.components(separatedBy: "chmod 711").first!
            let shell = Process()
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            shell.arguments = ["-n", "-c", code]
            try shell.run()
            shell.waitUntilExit()
            precondition(shell.terminationStatus == 0)
            let dir = URL(fileURLWithPath: "build/verify")
            let unpack = Process()
            unpack.currentDirectoryURL = dir
            unpack.executableURL = URL(fileURLWithPath: "/bin/sh")
            unpack.arguments = ["-ec", data]
            try unpack.run()
            unpack.waitUntilExit()
            precondition(unpack.terminationStatus == 0)
            let result = try Data(contentsOf: dir.appendingPathComponent("profile.conf"))
            precondition(result == Data(base64Encoded: Embedded.data[id + ".conf"]!)!)
        }
        print("24 commands OK")
        try checkUpdates()
    }

    static func checkUpdates() throws {
        precondition(Set(Flowseal.mappings.keys) == Set(Command.profiles))
        precondition(Flowseal.identifier("general (ALT15).bat") == "general-alt15")
        precondition(Flowseal.identifier("../general.bat") == nil)
        precondition(Flowseal.identifier("service.bat") == nil)
        precondition((try? Flowseal.convert(Data("unknown".utf8))) == nil)
        let updated = Recipe(template: "general", edits: ["0.repeats": "7", "4.pos": "2"])
        let rendered = try updated.render()
        precondition(String(decoding: rendered, as: UTF8.self).contains("--dpi-desync-repeats=7"))
        let invalid = Recipe(template: "general", edits: ["4.pos": "1\n--user=root"])
        precondition((try? invalid.render()) == nil)
        let bad = StrategyInput(recipe: updated, assets: ["../file": Data([1])])
        precondition((try? bad.files()) == nil)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("cache.json")
        var state = History()
        var candidate = Catalog()
        candidate.profiles["general-alt15"] = updated
        candidate.assets["list-general.txt"] = Data("example.com\n".utf8)
        try candidate.verify()
        state.apply(candidate)
        state.apply(candidate)
        try state.save(to: path)
        let cached = History.read(from: path)
        precondition(cached.current.profiles["general-alt15"] == updated)
        precondition(cached.current.assets == candidate.assets)
        precondition(cached.previous != nil)
        precondition(cached.restored(builtIn: false).current.profiles.count == 24)
        try Data("broken".utf8).write(to: path)
        precondition(History.read(from: path).current.profiles.count == 24)
        print("Update, validation and rollback checks OK")
    }
}
