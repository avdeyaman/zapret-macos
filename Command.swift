import Foundation

enum Command {
    static let profiles = Embedded.data.keys.filter { $0.hasSuffix(".conf") }
        .map { String($0.dropLast(5)) }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    static func command(input: StrategyInput, run: UUID, block: Bool, owner: pid_t = getpid()) throws -> String {
        var lines = ""
        for (target, bytes) in try input.files().sorted(by: { $0.key < $1.key }) {
            let value = bytes.base64EncodedString()
            lines += "printf '%s' '\(value)' | /usr/bin/base64 -D > \(target)\n"
        }
        let script = String(decoding: Data(base64Encoded: Embedded.script)!, as: UTF8.self)
        let vars = "run=\(run.uuidString)\nowner=\(owner)\nblock=\(block ? 1 : 0)\n"
        return vars + script.replacingOccurrences(of: "# EMBED_DATA", with: lines)
    }

}
