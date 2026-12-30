import Foundation
import Testing
@testable import ManiaicCore

struct ConnectTests {
    private let server = "/Applications/MANIAIC.app/Contents/MacOS/maniaic-mcp", v = JSONEntry.value(command: "/a b/\"x\"", typed: false)
    private func folder() throws -> URL { let u = FileManager.default.temporaryDirectory.appendingPathComponent("connect-\(UUID())"); for a in ConnectApp.allCases { try FileManager.default.createDirectory(at: u.appendingPathComponent(a.sign), withIntermediateDirectories: true) }; return u }

    @Test(arguments: [
        "", "  \n", "{}", "{ }\n", #"{"mcpServers":{}}"#, #"{"a":1}"#, #"{"mcpServers":{"x":{"command":"y"}}}"#,
        "{\n\t// mine\n\t\"mcpServers\": {\n\t\t\"x\": { \"command\": \"}{,\" }, // keep\n\t},\n\t\"z\": [1, {\"q\": \"\\\"\"}] /* } */\n}\n",
        "{\n  \"preferences\": { \"mcpServers\": 3 },\n  \"path\": \"/Users/é\"\n}"
    ]) func jsonKeepsEverythingElse(_ s: String) throws {
        let on = try JSONEntry.put(s, "mcpServers", "maniaic", v), o = try #require(JSONEntry.object(on)), e = try #require((o["mcpServers"] as? [String: Any])?["maniaic"] as? [String: Any]); #expect(e["command"] as? String == "/a b/\"x\"")
        for piece in ["// mine", "// keep", "/* } */", "/Users/é", "\"}{,\""] where s.contains(piece) { #expect(on.contains(piece)) }
        #expect(try JSONEntry.put(on, "mcpServers", "maniaic", v) == on, "twice changes nothing")
        let off = try JSONEntry.remove(on, "mcpServers", "maniaic"), p = try #require(JSONEntry.object(off)); #expect((p["mcpServers"] as? [String: Any])?["maniaic"] == nil)
        if let was = JSONEntry.object(s) { for (k, x) in was { #expect((p[k] as? NSObject) == (x as? NSObject)) } }
    }
    @Test(arguments: ["[1]", "{", "{\"a\": }", "{\"mcpServers\": []}", "{\"mcpServers\": null}", "hello"]) func oddFilesAreLeftAlone(_ s: String) { #expect(throws: (any Error).self) { try JSONEntry.put(s, "mcpServers", "maniaic", v) } }
    @Test func removingFromTheMiddleAndEnd() throws {
        for s in [#"{"m":{"maniaic":{},"b":1}}"#, #"{"m":{"a":1,"maniaic":{}}}"#, #"{"m":{"a":1,"maniaic":{},"b":2}}"#, #"{"m":{"a":1,"maniaic":{},}}"#] { let o = try #require(JSONEntry.object(JSONEntry.remove(s, "m", "maniaic"))); #expect((o["m"] as? [String: Any])?["maniaic"] == nil && (o["m"] as? [String: Any])?.isEmpty == false) }
    }
    @Test func tomlKeepsEverythingElse() throws {
        let s = "model = \"x\" # mine\n\n[mcp_servers.other]\ncommand = \"o\"\nargs = [\n  \"a\",\n]\n\n[tools]\nweb = true"
        let on = try TOMLEntry.put(s, command: server); #expect(on.hasPrefix(s) && TOMLEntry.command(on) == server && TOMLEntry.command(s) == nil); #expect(try TOMLEntry.put(on, command: server) == on)
        let off = TOMLEntry.remove(on); #expect(off.trimmingCharacters(in: .newlines) == s)
        let mid = "[mcp_servers.\"maniaic\"]\ncommand = \"old\"\n[mcp_servers.maniaic.env]\nA = \"1\"\n[tools]\nweb = true\n"; #expect(TOMLEntry.command(mid) == "old"); #expect(TOMLEntry.remove(mid) == "[tools]\nweb = true\n")
        for bad in ["mcp_servers = { a = 1 }", "mcp_servers.maniaic = { command = \"a\" }"] { #expect(throws: (any Error).self) { try TOMLEntry.put(bad, command: server) } }
    }
    @Test(arguments: ConnectApp.allCases.filter { $0 != .claudeCode }) func onAndOffInAFolderOfItsOwn(_ a: ConnectApp) async throws {
        let h = try folder(); defer { try? FileManager.default.removeItem(at: h) }
        let c = Connector(server: server, home: h, backups: h.appendingPathComponent("b"), claudeCode: nil), f = h.appendingPathComponent(a.file); #expect(c.state(a) == .off && c.state(.claudeCode) == .missing)
        // A settings file kept somewhere else and linked to, as people with dotfiles do.
        let real = h.appendingPathComponent("dotfile"), was = a == .codex ? "model = \"m\"\n" : "{\n  \"keep\": \"me\"\n}\n"; try was.write(to: real, atomically: true, encoding: .utf8); try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: real.path); try FileManager.default.createSymbolicLink(at: f, withDestinationURL: real)
        try await c.connect(a); #expect(c.state(a) == .on); #expect(try FileManager.default.destinationOfSymbolicLink(atPath: f.path) == real.path); #expect(try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int == 0o640)
        let copy = try #require(FileManager.default.contentsOfDirectory(at: h.appendingPathComponent("b"), includingPropertiesForKeys: nil).first); #expect(try String(contentsOf: copy, encoding: .utf8) == was); #expect(try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? Int == 0o600)
        #expect(Connector(server: "/elsewhere", home: h, claudeCode: nil).state(a) == .old, "an older place is noticed")
        try await c.disconnect(a); #expect(c.state(a) == .off); #expect(try String(contentsOf: real, encoding: .utf8).contains(a == .codex ? "model = \"m\"" : "\"keep\": \"me\""))
    }
    @Test func notFromTheDownloadsHidingPlace() async throws {
        let h = try folder(); defer { try? FileManager.default.removeItem(at: h) }
        for s in ["/private/var/folders/x/AppTranslocation/y/MANIAIC.app/m", "/Volumes/MANIAIC/m"] { await #expect(throws: ManiaicError.self) { try await Connector(server: s, home: h, claudeCode: nil).connect(.cursor) } }
        await #expect(throws: ManiaicError.self) { try await Connector(server: server, home: h.appendingPathComponent("none"), claudeCode: nil).connect(.cursor) }
    }
}
