import Foundation
import Testing

@Suite("maxbright CLI")
struct MaxBrightCLITests {
    private static var scriptURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MaxBrightTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("Resources/maxbright")
    }

    private func runCLI(_ arguments: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [Self.scriptURL.path] + arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        process.waitUntilExit()

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        return (
            process.terminationStatus,
            String(decoding: stdoutData, as: UTF8.self),
            String(decoding: stderrData, as: UTF8.self)
        )
    }

    @Test("help flags print usage to stdout and exit 0")
    func helpFlags() throws {
        for flag in ["--help", "-h", "help"] {
            let result = try runCLI([flag])
            #expect(result.status == 0)
            #expect(result.stdout.contains("usage: maxbright"))
            #expect(result.stderr.isEmpty)
        }
    }

    @Test("empty, multi-arg, and non-numeric arguments fail with usage on stderr")
    func invalidArguments() throws {
        for args in [[""], ["on", "off"], ["abc"], ["-10"], ["60%"]] {
            let result = try runCLI(args)
            #expect(result.status == 1)
            #expect(result.stdout.isEmpty)
            #expect(result.stderr.contains("usage: maxbright"))
        }
    }

    @Test("boost percentages above 100 fail with upper-bound error on stderr")
    func boostOutOfRange() throws {
        for arg in ["101", "00101", "9999"] {
            let result = try runCLI([arg])
            #expect(result.status == 1)
            #expect(result.stdout.isEmpty)
            #expect(result.stderr.contains("the boost goes up to 100"))
        }
    }

    @Test("status clamps corrupted boost values into +0%...+100%")
    func statusClampsCorruptedBoost() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("MaxBrightCLITest-\(UUID().uuidString)")
        let resourcesDir = tempRoot.appendingPathComponent("Contents/Resources")
        try fm.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let prefsPath = tempRoot.appendingPathComponent("Contents/Prefs.plist")
        let prefs: [String: Any] = ["enabled": 1, "boost": 0.0]
        let prefsData = try PropertyListSerialization.data(fromPropertyList: prefs, format: .xml, options: 0)
        try prefsData.write(to: prefsPath)

        let plistURL = tempRoot.appendingPathComponent("Contents/Info.plist")
        let plist: [String: Any] = ["CFBundleIdentifier": prefsPath.path]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: plistURL)

        let copiedScript = resourcesDir.appendingPathComponent("maxbright")
        try fm.copyItem(at: Self.scriptURL, to: copiedScript)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copiedScript.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [copiedScript.path, "status"]
        let out = Pipe()
        proc.standardOutput = out
        try proc.run()
        proc.waitUntilExit()

        let stdout = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(proc.terminationStatus == 0)
        #expect(stdout.contains("+0%"))
        #expect(!stdout.contains("+-"))
    }
}
