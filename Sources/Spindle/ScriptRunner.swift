import AppKit

struct ScriptError: Error {
    let code: Int
    let message: String

    /// The user said no to (or has not yet allowed) Automation for this player.
    var isNotAuthorized: Bool { code == -1743 }
}

/// Compiles each AppleScript once and reuses it. NSAppleScript is not thread
/// safe, so everything here stays on the main actor; the scripts are tiny and
/// return in a few milliseconds.
@MainActor
final class ScriptRunner {
    private var cache: [String: NSAppleScript] = [:]

    func run(_ source: String) throws -> NSAppleEventDescriptor {
        let script: NSAppleScript
        if let cached = cache[source] {
            script = cached
        } else {
            guard let created = NSAppleScript(source: source) else {
                throw ScriptError(code: -1, message: "Could not create script")
            }
            var compileError: NSDictionary?
            created.compileAndReturnError(&compileError)
            if let compileError { throw Self.error(from: compileError) }
            cache[source] = created
            script = created
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error { throw Self.error(from: error) }
        return result
    }

    private static func error(from dict: NSDictionary) -> ScriptError {
        ScriptError(
            code: dict[NSAppleScript.errorNumber] as? Int ?? 0,
            message: dict[NSAppleScript.errorMessage] as? String ?? "Unknown AppleScript error"
        )
    }
}
