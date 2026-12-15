import Foundation
import CryptoKit
import Security

enum Setup {
    static let executable = "/Library/PrivilegedHelperTools/" + serviceName
    static let enginePath = "/Library/PrivilegedHelperTools/local.zapret.mac.utunws"
    static var engineSource: URL { source.deletingLastPathComponent().appendingPathComponent("utunws") }
    static let plist = "/Library/LaunchDaemons/" + serviceName + ".plist"
    static var source: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/ZapretEngine") }

    static var signature: String? {
        var code: SecCode?
        var signed: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &signed) == errSecSuccess, let signed,
              SecCodeCopySigningInformation(signed, [], &info) == errSecSuccess,
              let map = info as? [String: Any], let hash = map[kSecCodeInfoUnique as String] as? Data,
              hash.count == 20 else { return nil }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    static func manifest(hash: String) throws -> Data {
        let config: [String: Any] = [
            "Label": serviceName, "ProgramArguments": [executable, String(getuid()), hash],
            "MachServices": [serviceName: true], "ProcessType": "Background"
        ]
        return try PropertyListSerialization.data(fromPropertyList: config, format: .xml, options: 0)
    }

    static var installed: Bool {
        guard let hash = signature, let expected = try? manifest(hash: hash),
              let actual = FileManager.default.contents(atPath: plist), actual == expected else { return false }
        return FileManager.default.contentsEqual(atPath: source.path, andPath: executable)
            && FileManager.default.contentsEqual(atPath: engineSource.path, andPath: enginePath)
    }

    static var present: Bool { FileManager.default.fileExists(atPath: plist) }

    static func script(remove: Bool) throws -> String {
        let unload = """
        if /bin/launchctl print system/\(serviceName) >/dev/null 2>&1; then
          /bin/launchctl bootout system/\(serviceName)
        fi
        """
        if remove {
            return "set -eu\n" + unload + "\n/bin/rm -f '\(plist)' '\(executable)' '\(enginePath)'"
        }
        guard let hash = signature else { throw CocoaError(.executableNotLoadable) }
        let encoded = try manifest(hash: hash).base64EncodedString()
        let digest = SHA256.hash(data: try Data(contentsOf: source)).map { String(format: "%02x", $0) }.joined()
        let engine = engineSource.path.replacingOccurrences(of: "'", with: "'\\''")
        let path = source.path.replacingOccurrences(of: "'", with: "'\\''")
        return """
        set -eu
        umask 077
        dir=$(/usr/bin/mktemp -d /private/var/root/zapret.XXXXXXXX)
        trap '/bin/rm -f "$dir/helper" "$dir/utunws" "$dir/service.plist"; /bin/rmdir "$dir"' EXIT
        /usr/bin/install -o root -g wheel -m 755 '\(path)' "$dir/helper"
        test "$(/usr/bin/shasum -a 256 "$dir/helper" | /usr/bin/cut -d' ' -f1)" = '\(digest)'
        /usr/bin/codesign --verify --strict "$dir/helper"
        /usr/bin/install -o root -g wheel -m 755 '\(engine)' "$dir/utunws"
        test "$(/usr/bin/shasum -a 256 "$dir/utunws" | /usr/bin/cut -d' ' -f1)" = 'a9661969ff6fe401f764559102d13a58f04d226633080a080067510f946a9ef0'
        /usr/bin/codesign --verify --strict "$dir/utunws"
        printf '%s' '\(encoded)' | /usr/bin/base64 -D > "$dir/service.plist"
        /usr/bin/plutil -lint "$dir/service.plist" >/dev/null
        /bin/chmod 644 "$dir/service.plist"
        /bin/mkdir -p /Library/PrivilegedHelperTools
        \(unload)
        /bin/mv -f "$dir/utunws" '\(enginePath)'
        /bin/mv -f "$dir/helper" '\(executable)'
        /bin/mv -f "$dir/service.plist" '\(plist)'
        /bin/launchctl enable system/\(serviceName)
        /bin/launchctl bootstrap system '\(plist)'
        """
    }

    static func configure(remove: Bool) -> String? {
        do {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", "on run argv\ndo shell script (item 1 of argv) with administrator privileges\nend run", try script(remove: remove)]
            let errors = Pipe()
            process.standardError = errors
            try process.run()
            let detail = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return String(decoding: detail.suffix(360), as: UTF8.self) }
            return installed == !remove ? nil : "Не удалось подтвердить состояние службы."
        } catch { return error.localizedDescription }
    }
}
