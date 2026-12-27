import Foundation

/// A replacement installed under the legacy name moves itself once, before
/// NSApplication starts. Never search for or move a different installation.
/// DockPinRepair handles the old tile in the relaunched process.
/// Not `#if DEBUG`: `make selftest-bundled` runs the release binary.
enum BundleRename {
    static let oldLeaf = "Syrtis.app"
    static let newLeaf = "TokenBar.app"

    /// Pure decision: the URL to move the bundle to, or nil to launch in place.
    static func destination(
        bundleURL: URL,
        arguments: [String],
        exists: (String) -> Bool,
        writable: (String) -> Bool
    ) -> URL? {
        // A demo/selftest launch of an installed bundle is not a user session.
        guard !BuildIdentity.isNonUserRuntime(arguments),
              bundleURL.lastPathComponent == oldLeaf,
              // A translocated copy is a read-only mirror; moving it is meaningless.
              !bundleURL.path.contains("/AppTranslocation/")
        else { return nil }
        let parent = bundleURL.deletingLastPathComponent()
        let target = parent.appendingPathComponent(newLeaf, isDirectory: true)
        // Never replace an existing TokenBar.app; a standard user cannot write
        // /Applications and keeps the old name.
        guard !exists(target.path), writable(parent.path) else { return nil }
        return target
    }

    private static func openArguments(target: URL, arguments: [String]) -> [String] {
        var result = ["-n", target.path]
        if arguments.count > 1 {
            result.append("--args")
            result.append(contentsOf: arguments.dropFirst())
        }
        return result
    }

    /// Returns only if the app should keep launching from where it is.
    static func runIfNeeded() {
        let fm = FileManager.default
        let old = Bundle.main.bundleURL
        guard let target = destination(
            bundleURL: old, arguments: CommandLine.arguments,
            exists: { fm.fileExists(atPath: $0) }, writable: { fm.isWritableFile(atPath: $0) })
        else { return }
        do {
            try fm.moveItem(at: old, to: target)
        } catch {
            NSLog("TokenBar: bundle rename skipped: \(error)")
            return
        }
        // -n: this process holds the same bundle id, so without it Launch
        // Services may hand back this instance instead of starting a new one.
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = openArguments(target: target, arguments: CommandLine.arguments)
        var relaunched = false
        do {
            try open.run()
            open.waitUntilExit()
            relaunched = open.terminationStatus == 0
        } catch {
            NSLog("TokenBar: relaunch after bundle rename failed: \(error)")
        }
        if relaunched { exit(0) }
        // Put the bundle back so this process's resource paths resolve again.
        do {
            try fm.moveItem(at: target, to: old)
        } catch {
            NSLog("TokenBar: could not restore bundle after failed relaunch: \(error)")
        }
    }

    static func selfTest(_ expect: (Bool, String) -> Void) {
        let old = URL(fileURLWithPath: "/Applications/Syrtis.app", isDirectory: true)
        let target = URL(fileURLWithPath: "/Applications/TokenBar.app", isDirectory: true)
        let executable = "/Applications/Syrtis.app/Contents/MacOS/TokenBar"
        func decide(
            _ url: URL = old, args: [String] = [executable],
            exists: Bool = false, writable: Bool = true
        ) -> URL? {
            destination(bundleURL: url, arguments: args,
                        exists: { _ in exists }, writable: { _ in writable })
        }
        expect(decide()?.path == target.path,
               "BUNDLE-RENAME control: Syrtis.app in a writable folder moves to TokenBar.app beside it")
        expect(decide(URL(fileURLWithPath: "/Users/a/Apps/Syrtis.app"))?.path == "/Users/a/Apps/TokenBar.app",
               "BUNDLE-RENAME the new bundle stays in the folder the user installed to")
        expect(decide(target) == nil,
               "BUNDLE-RENAME an already renamed bundle launches in place")
        expect(decide(URL(fileURLWithPath: "/Applications/Syrtis Dev.app")) == nil,
               "BUNDLE-RENAME only the exact old file name is renamed")
        expect(decide(exists: true) == nil,
               "BUNDLE-RENAME an existing TokenBar.app is never replaced")
        expect(decide(writable: false) == nil,
               "BUNDLE-RENAME an unwritable folder (standard user) keeps the old name")
        expect(decide(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1/d/Syrtis.app")) == nil,
               "BUNDLE-RENAME a translocated copy is not moved")
        for flag in BuildIdentity.nonUserRuntimeFlags {
            expect(decide(args: [executable, flag]) == nil,
                   "BUNDLE-RENAME \(flag) never moves the installed bundle")
        }
        expect(openArguments(target: target, arguments: [executable, "--settings", "-AppleLanguages", "(en)"])
                == ["-n", target.path, "--args", "--settings", "-AppleLanguages", "(en)"],
               "BUNDLE-RENAME relaunch preserves launch options without forwarding the old executable")
        SnapshotStore.selfTestMigration(expect)
    }
}
