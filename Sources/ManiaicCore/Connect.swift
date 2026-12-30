import Foundation

/// An AI app that can edit MANIAIC projects through its own chat.
public enum ConnectApp: String, CaseIterable, Identifiable, Sendable {
    case claude, claudeCode, codex, cursor, vsCode
    public var id: String { rawValue }
    public var name: String { switch self { case .claude: "Claude"; case .claudeCode: "Claude Code"; case .codex: "Codex"; case .cursor: "Cursor"; case .vsCode: "VS Code" } }
    /// What to do in that app once it's connected.
    public var next: String {
        switch self {
        case .claude: "Quit Claude and open it again, then ask it to edit a MANIAIC project."
        case .claudeCode: "Start a new Claude Code session, then ask it to edit a MANIAIC project."
        case .codex: "Start a new Codex session, then ask it to edit a MANIAIC project."
        case .cursor: "Open Cursor's settings and check that maniaic is on under MCP."
        case .vsCode: "Open the chat in VS Code, pick Agent, and start maniaic if it asks."
        }
    }
    /// Its settings file, from the home folder.
    var file: String {
        switch self {
        case .claude: "Library/Application Support/Claude/claude_desktop_config.json"
        case .claudeCode: ".claude.json"
        case .codex: ".codex/config.toml"
        case .cursor: ".cursor/mcp.json"
        case .vsCode: "Library/Application Support/Code/User/mcp.json"
        }
    }
    /// A folder the app makes the first time it runs.
    var sign: String { switch self { case .claude: "Library/Application Support/Claude"; case .claudeCode: ".claude"; case .codex: ".codex"; case .cursor: ".cursor"; case .vsCode: "Library/Application Support/Code/User" } }
    var list: String { self == .vsCode ? "servers" : "mcpServers" }
}

/// Adds MANIAIC's tools to other AI apps, and takes them out again. Only MANIAIC's own entry is changed; the rest of the file stays exactly as it was, and a copy of it is kept.
public struct Connector: Sendable {
    public enum State: Equatable, Sendable { case missing, off, on, old }
    static let entry = "maniaic"
    public let home: URL, server: String, backups: URL
    /// Claude Code changes its own settings file all the time, so it's asked to make the change itself.
    let claudeCode: String?
    public init(server: String, home: URL? = nil, backups: URL? = nil, claudeCode: String? = Planner.claudePath()) {
        // Checks run with a home of their own, so they can't reach anyone's real settings.
        let own = ProcessInfo.processInfo.environment["MANIAIC_HOME"] == nil ? FileManager.default.homeDirectoryForCurrentUser : Library.support.appendingPathComponent("connect")
        self.home = home ?? own; self.server = server; self.backups = backups ?? Library.support.appendingPathComponent("Settings backups"); self.claudeCode = claudeCode
    }

    private func url(_ a: ConnectApp) -> URL { home.appendingPathComponent(a.file).resolvingSymlinksInPath() }
    private func read(_ a: ConnectApp) throws -> String {
        let u = url(a); guard FileManager.default.fileExists(atPath: u.path) else { return "" }
        guard let d = try? Data(contentsOf: u), let s = String(data: d, encoding: .utf8) else { throw ManiaicError("\(a.name)'s settings file can't be read, so nothing was changed.") }
        return s
    }

    public func state(_ a: ConnectApp) -> State {
        if a == .claudeCode ? claudeCode == nil : !FileManager.default.fileExists(atPath: home.appendingPathComponent(a.sign).path) { return .missing }
        guard let s = try? read(a) else { return .off }
        let c: String? = a == .codex ? TOMLEntry.command(s) : ((JSONEntry.object(s)?[a.list] as? [String: Any])?[Self.entry] as? [String: Any]).map { $0["command"] as? String ?? "" }
        guard let c else { return .off }; return c == server ? .on : .old
    }

    public func connect(_ a: ConnectApp) async throws {
        // A Mac runs a freshly downloaded app from a hidden place that changes every time.
        guard !server.contains("/AppTranslocation/"), !server.hasPrefix("/Volumes/") else { throw ManiaicError("Move MANIAIC to your Applications folder and open it from there first. Otherwise \(a.name) would lose it.") }
        guard state(a) != .missing else { throw ManiaicError("\(a.name) isn't on this Mac, or hasn't been opened yet.") }
        if a == .claudeCode {
            if state(a) != .off { try await claude(["mcp", "remove", "--scope", "user", Self.entry]) }
            try await claude(["mcp", "add", "--scope", "user", Self.entry, "--", server])
        } else { try change(a) { s in a == .codex ? try TOMLEntry.put(s, command: server) : try JSONEntry.put(s, a.list, Self.entry, JSONEntry.value(command: server, typed: a == .vsCode)) } }
        guard state(a) == .on else { throw ManiaicError("\(a.name) didn't keep the change. Try again, or add it by hand.") }
    }
    public func disconnect(_ a: ConnectApp) async throws {
        guard state(a) == .on || state(a) == .old else { return }
        if a == .claudeCode { try await claude(["mcp", "remove", "--scope", "user", Self.entry]) }
        else { try change(a) { s in a == .codex ? TOMLEntry.remove(s) : try JSONEntry.remove(s, a.list, Self.entry) } }
    }

    private func change(_ a: ConnectApp, _ f: (String) throws -> String) throws {
        let u = url(a), fm = FileManager.default, was = try read(a), now: String
        do { now = try f(was) } catch { throw ManiaicError("\(a.name)'s settings file is written in a way MANIAIC doesn't follow, so nothing was changed. Add it by hand: \(u.path)") }
        guard now != was else { return }
        let there = fm.fileExists(atPath: u.path), mode = (try? fm.attributesOfItem(atPath: u.path))?[.posixPermissions] ?? 0o600
        if there {
            try fm.createDirectory(at: backups, withIntermediateDirectories: true)
            let b = backups.appendingPathComponent("\(a.rawValue)-\(Int(Date().timeIntervalSince1970 * 1000)).\(u.pathExtension)")
            // These files can hold keys for other tools, so the copy is private too.
            guard fm.createFile(atPath: b.path, contents: Data(was.utf8), attributes: [.posixPermissions: 0o600]) else { throw ManiaicError("Couldn't keep a copy of \(a.name)'s settings, so nothing was changed.") }
        } else { try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true) }
        try Data(now.utf8).write(to: u, options: .atomic); try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: u.path)
    }

    private func claude(_ args: [String]) async throws {
        guard let claudeCode else { throw ManiaicError("Claude Code isn't on this Mac.") }
        let home = home, r = await Task.detached { () -> (Int32, String) in
            let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: claudeCode); p.arguments = args; p.standardOutput = o; p.standardError = o; p.standardInput = FileHandle.nullDevice; p.currentDirectoryURL = FileManager.default.temporaryDirectory
            var e = ProcessInfo.processInfo.environment; e["CLAUDECODE"] = nil; e["CLAUDE_CONFIG_DIR"] = nil; e["HOME"] = home.path
            e["PATH"] = [(claudeCode as NSString).deletingLastPathComponent, "/opt/homebrew/bin", "/usr/local/bin", e["PATH"] ?? "/usr/bin:/bin"].joined(separator: ":"); p.environment = e
            do { try p.run() } catch { return (-1, error.localizedDescription) }
            let late = DispatchWorkItem { if p.isRunning { p.terminate() } }; DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: late)
            let d = (try? o.fileHandleForReading.readToEnd()) ?? Data(); p.waitUntilExit(); late.cancel(); return (p.terminationStatus, String(decoding: d, as: UTF8.self))
        }.value
        guard r.0 == 0 else { throw ManiaicError("Claude Code said: " + r.1.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }
    }
}

/// Changes one entry of a JSON settings file as text, so comments, order and spacing stay.
enum JSONEntry {
    struct Odd: Error {}
    static func object(_ s: String) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(s.utf8), options: .json5Allowed)) as? [String: Any] }
    static func value(command: String, typed: Bool) -> String { "{ " + (typed ? "\"type\": \"stdio\", " : "") + "\"command\": \(quoted(command)), \"args\": [] }" }
    static func quoted(_ s: String) -> String { let e = JSONEncoder(); e.outputFormatting = .withoutEscapingSlashes; return String(decoding: (try? e.encode(s)) ?? Data("\"\"".utf8), as: UTF8.self) }

    static func put(_ s: String, _ list: String, _ name: String, _ v: String) throws -> String {
        if s.allSatisfy(\.isWhitespace) { return "{\n  \"\(list)\": {\n    \"\(name)\": \(v)\n  }\n}\n" }
        var b = Array(s.utf8); let root = try Scan(b).object(at: Scan(b).skip(0))
        func insert(_ text: String, into o: Scan.Object, _ indent: String, _ close: String) { b.insert(contentsOf: Array("\n\(indent)\(text)\(o.members.isEmpty ? "\n\(close)" : ",")".utf8), at: o.start + 1) }
        if let l = root.members.first(where: { $0.key == list }) {
            let o = try Scan(b).object(at: l.value.lowerBound), inner = o.indent(b) ?? (root.indent(b) ?? "  ") + "  "
            if let m = o.members.first(where: { $0.key == name }) { b.replaceSubrange(m.value, with: Array(v.utf8)) } else { insert("\"\(name)\": \(v)", into: o, inner, root.indent(b) ?? "  ") }
        } else { let i = root.indent(b) ?? "  "; insert("\"\(list)\": {\n\(i)\(i)\"\(name)\": \(v)\n\(i)}", into: root, i, "") }
        return try checked(s, b, list, name, there: true)
    }
    static func remove(_ s: String, _ list: String, _ name: String) throws -> String {
        var b = Array(s.utf8); let root = try Scan(b).object(at: Scan(b).skip(0))
        guard let l = root.members.first(where: { $0.key == list }) else { return s }
        let m = try Scan(b).object(at: l.value.lowerBound).members; guard let i = m.firstIndex(where: { $0.key == name }) else { return s }
        if i + 1 < m.count { b.removeSubrange(m[i].start..<m[i + 1].start) } else if i > 0 { b.removeSubrange(m[i - 1].value.upperBound..<m[i].value.upperBound) } else { b.removeSubrange(m[i].start..<m[i].value.upperBound) }
        return try checked(s, b, list, name, there: false)
    }
    /// The new text has to read back as the old one with only our entry different, or it isn't used.
    private static func checked(_ old: String, _ new: [UInt8], _ list: String, _ name: String, there: Bool) throws -> String {
        guard let s = String(bytes: new, encoding: .utf8), let a = object(old), let b = object(s) else { throw Odd() }
        func rest(_ d: [String: Any]) -> NSDictionary { var d = d, l = d[list] as? [String: Any] ?? [:]; l[name] = nil; d[list] = l; return d as NSDictionary }
        guard rest(a) == rest(b), ((b[list] as? [String: Any])?[name] != nil) == there else { throw Odd() }
        return s
    }

    /// Finds where things are in JSON text, stepping over strings and comments.
    struct Scan {
        struct Member { let key: String, start: Int, value: Range<Int> }
        struct Object { let start: Int, members: [Member]
            /// The spaces before the first entry, to line new ones up with it.
            func indent(_ b: [UInt8]) -> String? { guard let f = members.first else { return nil }; var i = f.start; while i > 0, b[i - 1] == 32 || b[i - 1] == 9 { i -= 1 }; return i > 0 && b[i - 1] == 10 ? String(decoding: b[i..<f.start], as: UTF8.self) : nil }
        }
        let b: [UInt8]
        init(_ b: [UInt8]) { self.b = b }
        func skip(_ i: Int) -> Int {
            var i = i
            while i < b.count {
                if [32, 9, 10, 13].contains(b[i]) { i += 1 }
                else if b[i] == 47, i + 1 < b.count, b[i + 1] == 47 { while i < b.count, b[i] != 10 { i += 1 } }
                else if b[i] == 47, i + 1 < b.count, b[i + 1] == 42 { i += 2; while i + 1 < b.count, !(b[i] == 42 && b[i + 1] == 47) { i += 1 }; i += 2 }
                else { break }
            }
            return i
        }
        func string(_ i: Int) throws -> Int { guard i < b.count, b[i] == 34 else { throw Odd() }; var i = i + 1; while i < b.count { if b[i] == 92 { i += 2 } else if b[i] == 34 { return i + 1 } else { i += 1 } }; throw Odd() }
        func end(_ i: Int) throws -> Int {
            guard i < b.count else { throw Odd() }
            if b[i] == 34 { return try string(i) }
            if b[i] == 123 || b[i] == 91 {
                var n = 0, i = i
                while i < b.count { i = skip(i); guard i < b.count else { break }; if b[i] == 34 { i = try string(i); continue }; if b[i] == 123 || b[i] == 91 { n += 1 }; if b[i] == 125 || b[i] == 93 { n -= 1; if n == 0 { return i + 1 } }; i += 1 }
                throw Odd()
            }
            var j = i; while j < b.count, ![44, 125, 93, 32, 9, 10, 13, 47].contains(b[j]) { j += 1 }; guard j > i else { throw Odd() }; return j
        }
        func object(at s: Int) throws -> Object {
            guard s < b.count, b[s] == 123 else { throw Odd() }
            var i = skip(s + 1), m: [Member] = []
            while i < b.count, b[i] != 125 {
                let k = i, e = try string(k); guard let name = try? JSONDecoder().decode(String.self, from: Data(b[k..<e])) else { throw Odd() }
                i = skip(e); guard i < b.count, b[i] == 58 else { throw Odd() }
                let v = skip(i + 1), w = try end(v); m.append(Member(key: name, start: k, value: v..<w)); i = skip(w)
                if i < b.count, b[i] == 44 { i = skip(i + 1) } else if i >= b.count || b[i] != 125 { throw Odd() }
            }
            guard i < b.count else { throw Odd() }; return Object(start: s, members: m)
        }
    }
}

/// The same for Codex, whose settings are TOML: a table of our own at the end of the file.
enum TOMLEntry {
    private static func ours(_ line: Substring) -> Bool { line.wholeMatch(of: #/\s*\[\s*mcp_servers\s*\.\s*["']?maniaic["']?\s*(\..*)?\]\s*(#.*)?/#) != nil }
    /// The lines of our table, and of any table inside it.
    private static func split(_ s: String) -> (rest: [Substring], ours: [Substring]) {
        var a: [Substring] = [], b: [Substring] = [], inside = false
        for l in s.split(separator: "\n", omittingEmptySubsequences: false) { if l.drop(while: \.isWhitespace).first == "[" { inside = ours(l) }; if inside { b.append(l) } else { a.append(l) } }
        return (a, b)
    }
    static func command(_ s: String) -> String? {
        let o = split(s).ours; guard !o.isEmpty else { return nil }
        for l in o { if let m = l.firstMatch(of: #/^\s*command\s*=\s*("(?:[^"\\]|\\.)*")/#) { return (try? JSONDecoder().decode(String.self, from: Data(m.1.utf8))) ?? "" } }
        return ""
    }
    static func remove(_ s: String) -> String { let r = split(s); guard !r.ours.isEmpty else { return s }; var t = r.rest.joined(separator: "\n"); while t.hasSuffix("\n\n") { t.removeLast() }; return t }
    static func put(_ s: String, command: String) throws -> String {
        // Written as one value, a table can't be added to it.
        guard s.firstMatch(of: #/(?m)^\s*mcp_servers\s*(=|\.\s*["']?maniaic["']?\s*[.=])/#) == nil else { throw JSONEntry.Odd() }
        var t = remove(s); if !t.isEmpty { t += t.hasSuffix("\n") ? "\n" : "\n\n" }
        return t + "[mcp_servers.maniaic]\ncommand = \(JSONEntry.quoted(command))\n"
    }
}
