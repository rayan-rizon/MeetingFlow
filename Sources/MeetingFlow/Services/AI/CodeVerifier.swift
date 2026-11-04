import Foundation
import MeetingFlowCore

/// Runs a solution against the examples shown on screen, so the Examples badge
/// reports what happened rather than what the model said happened.
///
/// The shared core decides what to run and what the output means
/// (`planCodeVerification` / `finishCodeVerification`, identical on Windows).
/// This type only does what the core cannot: find an interpreter, start it in
/// an empty folder with a clean environment and a time limit, and collect the
/// output. If anything about that is unavailable the solution comes back
/// unchanged and the panel keeps saying the checks were traced by the model.
enum CodeVerifier {
    static let defaultsKey = "verifySolutionsByRunning"

    /// On unless the user turned it off in Settings.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// What a check did: the solution (with real results when it ran), and when
    /// it could have run but could not, why, in words for the panel.
    struct Check {
        var solution: CodeSolution
        var note: String?
    }

    /// Runs the solution's examples. Never throws: a run that cannot happen is
    /// simply a solution that stays unverified.
    static func verify(_ solution: CodeSolution) async -> CodeSolution {
        await check(solution).solution
    }

    /// `force` is a deliberate request (the run-again key), which ignores the Settings switch.
    static func check(_ solution: CodeSolution, force: Bool = false) async -> Check {
        guard force || isEnabled, let plan = MeetingFlowCore.planCodeVerification(solution: solution.toRust()) else {
            return Check(solution: solution, note: nil)
        }
        if findInterpreter(plan.interpreter) == nil {
            return Check(solution: solution, note: MeetingFlowCore.verificationMissingInterpreterMessage(interpreter: plan.interpreter))
        }
        let job = Job(interpreter: plan.interpreter, fileName: plan.fileName, source: plan.source, timeout: TimeInterval(plan.timeoutSecs))
        let outcome = await Task.detached(priority: .userInitiated) { execute(job) }.value
        guard let outcome else { return Check(solution: solution, note: nil) }
        let run = MeetingFlowCore.VerificationRun(
            toolchain: outcome.toolchain, exitCode: outcome.exitCode, stdout: outcome.stdout,
            stderr: outcome.stderr, timedOut: outcome.timedOut
        )
        let verified = MeetingFlowCore.finishCodeVerification(solution: solution.toRust(), run: run).toSwift()
        AppLogger.ai.info("Solution run: \(verified.verifiedBy.isEmpty ? "not verified" : verified.verifiedBy) — \(verified.passingCheckCount)/\(verified.checks.count) pass")
        return Check(solution: verified, note: nil)
    }

    // MARK: - Running

    /// Cap on what a run may print. A solution that prints in a loop must not
    /// fill memory before the time limit stops it.
    fileprivate static let outputLimit = 256 * 1024

    private struct Job: Sendable {
        let interpreter: String
        let fileName: String
        let source: String
        let timeout: TimeInterval
    }

    private struct Outcome: Sendable {
        let toolchain: String
        let exitCode: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
    }

    private static func execute(_ plan: Job) -> Outcome? {
        guard let interpreter = findInterpreter(plan.interpreter) else {
            AppLogger.ai.info("Solution not run: no \(plan.interpreter) interpreter found")
            return nil
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mf-verify-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try plan.source.write(to: folder.appendingPathComponent(plan.fileName), atomically: true, encoding: .utf8)
        } catch {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: folder) }

        // Isolated Python ignores PYTHON* variables, the user's site-packages
        // and the working folder on sys.path.
        let scriptArguments = plan.interpreter == "python" ? ["-I", "-B", plan.fileName] : [plan.fileName]
        var result = launch(interpreter.path, scriptArguments, in: folder, timeout: plan.timeout, sandboxed: true)
        // The kernel sandbox is a bonus. If it cannot start (some hosts forbid
        // nesting one), run without it rather than not at all.
        if result?.sandboxRefused == true {
            result = launch(interpreter.path, scriptArguments, in: folder, timeout: plan.timeout, sandboxed: false)
        }
        guard let result else { return nil }
        return Outcome(toolchain: interpreter.version, exitCode: result.exitCode, stdout: result.stdout,
                       stderr: result.stderr, timedOut: result.timedOut)
    }

    /// Output gathered off the pipes' reader threads.
    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func add(_ chunk: Data) {
            lock.lock(); defer { lock.unlock() }
            if data.count < CodeVerifier.outputLimit { data.append(chunk) }
        }
        var text: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }

    private struct LaunchResult {
        var exitCode: Int32
        var stdout: String
        var stderr: String
        var timedOut: Bool
        var sandboxRefused: Bool
    }

    private static func launch(_ executable: String, _ arguments: [String], in folder: URL, timeout: TimeInterval, sandboxed: Bool) -> LaunchResult? {
        let process = Process()
        if sandboxed {
            // No network, and nothing written outside the run's own folder.
            let profile = "(version 1)(allow default)(deny network*)(deny file-write* (require-all (require-not (subpath \"\(folder.resolvingSymlinksInPath().path)\")) (require-not (literal \"/dev/null\"))))"
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = ["-p", profile, executable] + arguments
        } else {
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
        }
        process.currentDirectoryURL = folder
        process.environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": folder.path,
            "TMPDIR": folder.path,
            "LANG": "en_US.UTF-8",
            "PYTHONIOENCODING": "utf-8",
        ]
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let stdout = Collected(), stderr = Collected()
        out.fileHandleForReading.readabilityHandler = { stdout.add($0.availableData) }
        err.fileHandleForReading.readabilityHandler = { stderr.add($0.availableData) }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }

        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 0.5) == .timedOut { kill(process.processIdentifier, SIGKILL) }
            _ = finished.wait(timeout: .now() + 1)
        }
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        // Whatever the process wrote before it ended and the handler had not read yet.
        stdout.add(out.fileHandleForReading.readDataToEndOfFile())
        stderr.add(err.fileHandleForReading.readDataToEndOfFile())
        let errorText = stderr.text
        return LaunchResult(
            exitCode: process.terminationStatus,
            stdout: stdout.text,
            stderr: errorText,
            timedOut: timedOut,
            sandboxRefused: sandboxed && errorText.contains("sandbox_apply")
        )
    }

    // MARK: - Finding an interpreter

    private struct Interpreter: Sendable {
        let path: String
        let version: String
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var interpreterCache: [String: Interpreter] = [:]

    private static func findInterpreter(_ kind: String) -> Interpreter? {
        cacheLock.lock()
        if let cached = interpreterCache[kind] { cacheLock.unlock(); return cached }
        cacheLock.unlock()
        let found = locate(kind)
        // Only a hit is remembered, so installing Python mid-session works.
        if let found {
            cacheLock.lock(); interpreterCache[kind] = found; cacheLock.unlock()
        }
        return found
    }

    private static func locate(_ kind: String) -> Interpreter? {
        // A Finder-launched app has a bare PATH, so look where developers install.
        let home = NSHomeDirectory()
        var candidates: [String]
        if kind == "python" {
            candidates = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3",
                          "/Library/Frameworks/Python.framework/Versions/Current/bin/python3"]
            candidates += glob("\(home)/.pyenv/versions/*/bin/python3")
            // /usr/bin/python3 is a stub that opens an install dialog when the
            // Command Line Tools are missing, so only trust it when they exist.
            if commandLineToolsInstalled() { candidates.append("/usr/bin/python3") }
        } else {
            candidates = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/opt/homebrew/opt/node/bin/node"]
            candidates += glob("/opt/homebrew/opt/node@*/bin/node")
            candidates += glob("\(home)/.nvm/versions/node/*/bin/node").reversed()
            candidates += glob("\(home)/.volta/bin/node")
        }
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            if let version = versionLine(path, kind: kind) { return Interpreter(path: path, version: version) }
        }
        return nil
    }

    private static func commandLineToolsInstalled() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func glob(_ pattern: String) -> [String] {
        var results = glob_t()
        defer { globfree(&results) }
        guard Foundation.glob(pattern, 0, nil, &results) == 0 else { return [] }
        return (0..<Int(results.gl_pathc)).compactMap { results.gl_pathv[$0].map { String(cString: $0) } }.sorted()
    }

    /// "Python 3.12.4" or "Node 22.1.0", or nil when the binary does not behave.
    private static func versionLine(_ path: String, kind: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning { process.terminate(); return nil }
        guard process.terminationStatus == 0 else { return nil }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == "python" { return text.hasPrefix("Python 3") ? text : nil }
        return text.hasPrefix("v") ? "Node " + text.dropFirst() : nil
    }
}
