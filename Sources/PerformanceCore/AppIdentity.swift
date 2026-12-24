import Foundation

/// What a person would call the thing that is running.
public struct AppIdentity: Hashable, Codable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A normal app, including all its helpers.
        case app
        /// Something started from a terminal or by a developer tool.
        case command
        /// A third-party process with no app or terminal behind it.
        case background
        /// Part of macOS.
        case system
    }

    public var id: String
    public var name: String
    public var kind: Kind
    /// The app bundle for apps, the executable for everything else.
    public var path: String
    /// For commands, the app they were started from.
    public var host: String?
    /// A plain description, for things most people won't recognise.
    public var summary: String?

    public init(id: String, name: String, kind: Kind, path: String = "", host: String? = nil, summary: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.path = path
        self.host = host
        self.summary = summary
    }

    /// CPU time that no visible process accounts for, mostly the macOS kernel.
    public static let kernel = AppIdentity(
        id: "kernel", name: "macOS kernel", kind: .system,
        summary: "The core of macOS, plus anything too brief to identify"
    )
}

/// Decides which app each process belongs to.
public struct Grouper: Sendable {
    private var processes: [Int32: ProcessReading]

    public init(_ readings: [ProcessReading]) {
        processes = Dictionary(readings.map { ($0.key.pid, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func identity(of process: ProcessReading) -> AppIdentity {
        identity(of: process, depth: 0)
    }

    private func identity(of process: ProcessReading, depth: Int) -> AppIdentity {
        if let app = Self.app(at: process.path) { return app }

        // Services macOS runs on behalf of an app, such as Safari's web pages.
        if Self.isService(process.path), process.responsible != process.key.pid, depth < 4,
           let owner = processes[process.responsible] {
            let owner = identity(of: owner, depth: depth + 1)
            if owner.kind != .system { return owner }
        }

        // Walk up to the command that started the work, so a build owns its compilers.
        var top = process
        var current = process
        var host: String?
        for _ in 0..<32 {
            guard current.parent > 1, let parent = processes[current.parent] else { break }
            if let app = Self.app(at: parent.path) {
                if app.kind == .app { host = app.name }
                break
            }
            let name = Self.executableName(parent)
            if Self.multiplexers.contains(name) {
                host = name
                break
            }
            if !Self.shells.contains(name) { top = parent }
            current = parent
        }

        let name = Self.executableName(top)
        if let host {
            return AppIdentity(id: "command:\(name)@\(host)", name: name, kind: .command, path: top.path, host: host)
        }
        let known = SystemCatalog.entry(for: name)
        if Self.isPartOfMacOS(top.path) || (top.path.isEmpty && known != nil) {
            return AppIdentity(
                id: "system:\(name)", name: known?.name ?? name, kind: .system, path: top.path, summary: known?.summary
            )
        }
        return AppIdentity(id: "background:\(top.path.isEmpty ? name : top.path)", name: name, kind: .background, path: top.path)
    }

    // MARK: - Paths

    static func app(at path: String) -> AppIdentity? {
        let parts = path.split(separator: "/")
        guard let index = parts.firstIndex(where: { $0.hasSuffix(".app") }),
              !parts[..<index].contains(where: { $0.hasSuffix(".framework") })
        else { return nil }
        let bundle = "/" + parts[...index].joined(separator: "/")
        let name = String(parts[index].dropLast(4))
        let known = SystemCatalog.entry(for: name)
        let isSystem = bundle.hasPrefix("/System/Library/") || bundle.hasPrefix("/Library/Apple/")
        return AppIdentity(
            id: "app:\(bundle)", name: isSystem ? known?.name ?? name : name,
            kind: isSystem ? .system : .app, path: bundle, summary: isSystem ? known?.summary : nil
        )
    }

    /// The executable's name, skipping version-numbered files such as `claude/versions/2.1.0`.
    static func executableName(_ process: ProcessReading) -> String {
        let parts = process.path.split(separator: "/").map(String.init)
        guard let last = parts.last else { return process.name }
        func isVersion(_ s: String) -> Bool {
            s.first?.isNumber == true && s.allSatisfy { $0.isNumber || $0 == "." || $0 == "-" }
        }
        guard isVersion(last) else { return last }
        if !process.name.isEmpty, !isVersion(process.name) { return process.name }
        return parts.last { !isVersion($0) && $0 != "versions" && $0 != "bin" } ?? last
    }

    static func isPartOfMacOS(_ path: String) -> Bool {
        let roots = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"]
        return roots.contains { path.hasPrefix($0) }
    }

    static func isService(_ path: String) -> Bool {
        path.hasPrefix("/System/") || path.contains(".xpc/") || path.contains(".appex/")
    }

    static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "tcsh", "csh", "ksh", "nu", "login", "sudo", "env"]
    static let multiplexers: Set<String> = ["tmux", "screen", "zellij"]
}
