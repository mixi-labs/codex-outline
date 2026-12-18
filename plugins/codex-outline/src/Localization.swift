import Foundation

enum Language: String {
    case en, zh

    // Locale identifiers can use either BCP 47 or macOS separators.
    init?(tag: String) {
        let parts = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().replacingOccurrences(of: "_", with: "-")
            .components(separatedBy: "-")
        guard let first = parts.first, parts.dropFirst().allSatisfy({ part in
            (1...8).contains(part.count) && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }) else { return nil }
        self.init(rawValue: first)
    }

    static func system(preferences: [String] = Locale.preferredLanguages) -> Language {
        preferences.lazy.compactMap(Language.init(tag:)).first ?? .en
    }

    func text(_ english: String, _ chinese: String) -> String {
        self == .zh ? chinese : english
    }
}

// One MCP session per stdio process. Keep per-request hints out of the
// shared outline cache. The iframe may receive a more specific UI locale.
struct ClientLanguage {
    private var initialTag: String?
    private var initialDesktop: Language?

    mutating func resolve(method: String, params: [String: Any], system: Language, desktop: Language?) -> Language {
        let meta = params["_meta"] as? [String: Any]
        let tag = meta?["openai/locale"] as? String ?? meta?["webplus/i18n"] as? String
        if method == "initialize" {
            initialTag = tag
            initialDesktop = desktop
        } else if initialDesktop != desktop {
            // A later Desktop preference supersedes the startup hint.
            initialTag = nil
        }
        if let hint = tag ?? initialTag { return Language(tag: hint) ?? system }
        return desktop ?? system
    }
}

// The shortcut is built from tools/list before the iframe gets hostContext.
// Read only the desktop language override from Codex's user configuration.
final class DesktopLanguage {
    private let file: URL
    private let queue: DispatchQueue
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private(set) var current: Language?
    var onChange: (() -> Void)?

    init(queue: DispatchQueue) {
        self.queue = queue
        let env = ProcessInfo.processInfo.environment
        let home = env["HOME"] ?? NSHomeDirectory()
        let codexHome = env["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.codex"
        file = URL(fileURLWithPath: codexHome).appendingPathComponent("config.toml")
    }

    // Match the simple TOML string emitted by Desktop. Ignore other sections,
    // comments, malformed values and unsupported languages.
    private func read() -> Language? {
        guard let input = fopen(file.path, "r") else { return nil }
        defer { fclose(input) }
        var line: UnsafeMutablePointer<CChar>?
        var size = 0
        defer { free(line) }
        var desktop = false
        while getline(&line, &size, input) != -1, let line {
            let text = String(cString: line).prefix { $0 != "#" }.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("[") {
                if desktop { break }
                desktop = text == "[desktop]"
                continue
            }
            guard desktop, let equals = text.firstIndex(of: "="),
                  text[..<equals].trimmingCharacters(in: .whitespaces) == "localeOverride" else { continue }
            let value = text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            guard value.count >= 2, value.first == value.last,
                  value.first == "\"" || value.first == "'" else { return nil }
            return Language(tag: String(value.dropFirst().dropLast()))
        }
        return nil
    }

    // Watch the file itself, or its parent while the file is absent. Reopen
    // after atomic replacements. All handlers run on the serial MCP queue.
    func refresh() {
        source?.cancel()
        source = nil
        let fd = open(file.path, O_EVTONLY)
        let target = fd >= 0 ? fd : open(file.deletingLastPathComponent().path, O_EVTONLY)
        if target >= 0 {
            let watch = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: target, eventMask: [.write, .rename, .delete, .revoke], queue: queue)
            watch.setCancelHandler { close(target) }
            watch.setEventHandler { [weak self] in
                guard let self else { return }
                pending?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    let previous = current
                    refresh()
                    if current != previous { onChange?() }
                }
                pending = work
                queue.asyncAfter(deadline: .now() + .milliseconds(150), execute: work)
            }
            source = watch
            watch.resume()
        }
        current = read()
    }
}
