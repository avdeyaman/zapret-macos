import Foundation
import CryptoKit

enum UpdateError: LocalizedError {
    case invalid, github(Int), incompatible, rejected(String)
    var errorDescription: String? {
        switch self {
        case .invalid: return "Проверка данных Flowseal не пройдена."
        case .github(let code): return "GitHub · HTTP \(code)"
        case .incompatible: return "Нет совместимых профилей."
        case .rejected(let id): return "utunws отклонил профиль \(id)."
        }
    }
}

// Only these scalar overrides can cross the service boundary. The original
// configuration and every filename are supplied by the signed helper.
struct Recipe: Codable, Equatable {
    let template: String
    var edits: [String: String] = [:]

    func render() throws -> Data {
        guard Command.profiles.contains(template),
              let data = Data(base64Encoded: Embedded.data[template + ".conf"]!) else { throw UpdateError.invalid }
        var groups = String(decoding: data, as: UTF8.self).components(separatedBy: "--new\n")
        for (key, value) in edits {
            let pair = key.split(separator: ".")
            guard pair.count == 2, let index = Int(pair[0]), groups.indices.contains(index),
                  key == "\(index).\(pair[1])", value.count <= 80 else { throw UpdateError.invalid }
            let option: String
            switch pair[1] {
            case "repeats":
                guard let n = Int(value), (1...16).contains(n), value == String(n) else { throw UpdateError.invalid }
                option = "--dpi-desync-repeats="
            case "pos":
                let points = value.components(separatedBy: ",")
                guard points.count <= 8, points.allSatisfy({
                    $0.range(of: #"\A(?:[1-9][0-9]{0,2}|(?:sld|midsld|endhost|host|sni)(?:[+-][0-9]{1,2})?)\z"#, options: .regularExpression) != nil
                }) else { throw UpdateError.invalid }
                option = "--dpi-desync-split-pos="
            default: throw UpdateError.invalid
            }
            var lines = groups[index].components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.hasPrefix(option) }) else { throw UpdateError.invalid }
            lines[i] = option + value
            groups[index] = lines.joined(separator: "\n")
        }
        return Data(groups.joined(separator: "--new\n").utf8)
    }
}

struct StrategyInput: Codable {
    let recipe: Recipe
    let assets: [String: Data]

    static let names = Embedded.data.keys.filter { !$0.hasSuffix(".conf") }.sorted()

    func files() throws -> [String: Data] {
        let config = try recipe.render()
        var files = ["profile.conf": config]
        let text = String(decoding: config, as: UTF8.self)
        guard assets.keys.allSatisfy(Self.names.contains) else { throw UpdateError.invalid }
        for name in Self.names {
            let data = assets[name] ?? Data(base64Encoded: Embedded.data[name]!)!
            guard !data.isEmpty, data.count <= 16384 else { throw UpdateError.invalid }
            if name.hasSuffix(".txt") {
                let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-.^:/\r\n")
                guard let list = String(data: data, encoding: .ascii),
                      list.unicodeScalars.allSatisfy(allowed.contains),
                      list.split(whereSeparator: \.isNewline).allSatisfy({ $0.count <= 254 }) else { throw UpdateError.invalid }
            }
            if text.contains("=" + name + "\n") { files[name] = data }
        }
        guard files.values.reduce(0, { $0 + $1.count }) < 80000 else { throw UpdateError.invalid }
        return files
    }
}

enum Flowseal {
    struct Mapping: Decodable {
        let blob, shape: String
        let fields: [[String]]
    }
    static let mappings = try! JSONDecoder().decode([String: Mapping].self, from: Data(base64Encoded: Embedded.mapping)!)
    static func gitHash(_ data: Data) -> String {
        let object = Data("blob \(data.count)\0".utf8) + data
        return Insecure.SHA1.hash(data: object).map { String(format: "%02x", $0) }.joined()
    }

    static func identifier(_ path: String) -> String? {
        if path == "general.bat" { return "general" }
        guard path.range(of: #"\Ageneral \([A-Za-z0-9]+(?: [A-Za-z0-9]+)*\)\.bat\z"#, options: .regularExpression) != nil,
              path.count < 90 else { return nil }
        return "general-" + path.dropFirst(9).dropLast(5).lowercased().replacingOccurrences(of: " ", with: "-")
    }

    // Fingerprint only the supported domain sections. A different Lua action
    // or a new directive changes the fingerprint and requires a reviewed port.
    static func convert(_ bat: Data) throws -> Recipe {
        guard bat.count <= 65536, let source = String(data: bat, encoding: .utf8),
              let start = source.range(of: "--name=") else { throw UpdateError.invalid }
        let body = source[start.lowerBound...].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let boundary = body.range(of: #"--name="(?:IP |GameFilter )"#, options: .regularExpression)
        let section = String(body[..<(boundary?.lowerBound ?? body.endIndex)]).trimmingCharacters(in: .whitespaces)
        let regex = try NSRegularExpression(pattern: #":(repeats|pos)=([^:\s]+)"#)
        let range = NSRange(section.startIndex..., in: section)
        let shape = regex.stringByReplacingMatches(in: section, range: range, withTemplate: ":$1=#")
        let digest = SHA256.hash(data: Data(shape.utf8)).map { String(format: "%02x", $0) }.joined()
        let matches = regex.matches(in: section, range: range)
        guard let (id, mapping) = mappings.first(where: { $0.value.shape == digest }),
              matches.count == mapping.fields.count else { throw UpdateError.incompatible }
        var recipe = Recipe(template: id)
        var values = [String: Set<String>]()
        for (match, field) in zip(matches, mapping.fields) {
            let kind = (section as NSString).substring(with: match.range(at: 1))
            let value = (section as NSString).substring(with: match.range(at: 2))
            if field[1].isEmpty {
                guard value == field[0] else { throw UpdateError.incompatible }
                continue
            }
            let key = field[1] + "." + kind
            values[key, default: []].insert(value)
            if value != field[0] { recipe.edits[key] = value }
        }
        guard values.values.allSatisfy({ $0.count == 1 }) else { throw UpdateError.incompatible }
        _ = try recipe.render()
        return recipe
    }
}
