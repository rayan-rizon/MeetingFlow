using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Core = uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Runs a solution against the examples shown on screen, so the Examples badge
/// reports what happened rather than what the model said happened
/// (macOS CodeVerifier).
///
/// The shared core decides what to run and what the output means
/// (<c>PlanCodeVerification</c> / <c>FinishCodeVerification</c>, identical on
/// macOS). This type only does what the core cannot: find an interpreter, start
/// it in an empty folder with a clean environment and a time limit, and collect
/// the output. If any of that is unavailable the solution comes back unchanged
/// and the panel keeps saying the checks were traced by the model.
///
/// Deliberately free of WinUI types so the real-interpreter tests can compile
/// it on any machine.
/// </summary>
internal static class CodeVerifier
{
    /// <summary>Cap on what a run may print, so a loop that prints cannot fill memory before the time limit.</summary>
    private const int OutputLimit = 256 * 1024;

    private static readonly object CacheLock = new();
    private static readonly Dictionary<string, Interpreter> Found = new();

    private sealed record Interpreter(string Path, string[] LeadingArguments, string Version);

    /// <summary>
    /// Runs the solution's examples. Never throws: a run that cannot happen is
    /// a solution that stays unverified.
    /// </summary>
    internal static async Task<Core.CodeSolution> VerifyAsync(Core.CodeSolution solution, Action<string>? log = null, CancellationToken ct = default) =>
        (await CheckAsync(solution, log, ct)).Solution;

    /// <summary>
    /// The solution after a run, plus, when the run could have happened but the
    /// interpreter is not installed, a line saying so for the panel.
    /// </summary>
    internal static async Task<(Core.CodeSolution Solution, string? Note)> CheckAsync(
        Core.CodeSolution solution, Action<string>? log = null, CancellationToken ct = default)
    {
        try
        {
            var plan = Core.MeetingFlowCoreMethods.PlanCodeVerification(solution);
            if (plan is null) return (solution, null);
            if (FindInterpreter(plan.interpreter) is null)
                return (solution, Core.MeetingFlowCoreMethods.VerificationMissingInterpreterMessage(plan.interpreter));
            var run = await Task.Run(() => Execute(plan, log), ct);
            if (run is null) return (solution, null);
            var verified = Core.MeetingFlowCoreMethods.FinishCodeVerification(solution, run);
            log?.Invoke(string.IsNullOrEmpty(verified.verifiedBy)
                ? "Solution run proved nothing; keeping the model's checks"
                : $"Solution run: {verified.verifiedBy}");
            return (verified, null);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            log?.Invoke($"Solution run failed to start: {ex.Message}");
            return (solution, null);
        }
    }

    private static Core.VerificationRun? Execute(Core.VerificationPlan plan, Action<string>? log)
    {
        var interpreter = FindInterpreter(plan.interpreter);
        if (interpreter is null)
        {
            log?.Invoke($"Solution not run: no {plan.interpreter} interpreter found");
            return null;
        }

        var folder = Path.Combine(Path.GetTempPath(), "mf-verify-" + Guid.NewGuid().ToString("N"));
        try
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(Path.Combine(folder, plan.fileName), plan.source, new UTF8Encoding(false));

            // Isolated Python ignores PYTHON* variables, the user's site-packages
            // and the working folder on sys.path.
            var arguments = new List<string>(interpreter.LeadingArguments);
            if (plan.interpreter == "python") { arguments.Add("-I"); arguments.Add("-B"); }
            arguments.Add(plan.fileName);

            var start = new ProcessStartInfo(interpreter.Path)
            {
                WorkingDirectory = folder,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                RedirectStandardInput = true,
                UseShellExecute = false,
                CreateNoWindow = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8,
            };
            foreach (var argument in arguments) start.ArgumentList.Add(argument);

            // A clean environment: nothing of the user's tokens or paths leaks in.
            start.Environment.Clear();
            start.Environment["PATH"] = OperatingSystem.IsWindows()
                ? Environment.GetFolderPath(Environment.SpecialFolder.System)
                : "/usr/bin:/bin";
            start.Environment["TEMP"] = folder;
            start.Environment["TMP"] = folder;
            start.Environment["TMPDIR"] = folder;
            start.Environment["HOME"] = folder;
            start.Environment["PYTHONIOENCODING"] = "utf-8";
            if (OperatingSystem.IsWindows())
            {
                // Python and Node need these to start on Windows.
                start.Environment["SystemRoot"] = Environment.GetEnvironmentVariable("SystemRoot") ?? @"C:\Windows";
                start.Environment["USERPROFILE"] = folder;
            }

            using var process = new Process { StartInfo = start };
            var stdout = new StringBuilder();
            var stderr = new StringBuilder();
            process.OutputDataReceived += (_, e) => Append(stdout, e.Data);
            process.ErrorDataReceived += (_, e) => Append(stderr, e.Data);
            process.Start();
            process.StandardInput.Close();
            process.BeginOutputReadLine();
            process.BeginErrorReadLine();

            bool timedOut = false;
            if (!process.WaitForExit(checked((int)plan.timeoutSecs * 1000)))
            {
                timedOut = true;
                try { process.Kill(entireProcessTree: true); } catch { /* already gone */ }
                process.WaitForExit(1000);
            }
            else
            {
                process.WaitForExit(); // drains the asynchronous readers
            }

            return new Core.VerificationRun(
                toolchain: interpreter.Version,
                exitCode: timedOut ? -1 : process.ExitCode,
                stdout: Snapshot(stdout),
                stderr: Snapshot(stderr),
                timedOut: timedOut);
        }
        catch (Exception ex)
        {
            log?.Invoke($"Solution not run: {ex.Message}");
            return null;
        }
        finally
        {
            try { Directory.Delete(folder, recursive: true); } catch { /* temp folder; the OS cleans it up */ }
        }
    }

    private static void Append(StringBuilder builder, string? line)
    {
        if (line is null) return;
        lock (builder)
        {
            if (builder.Length < OutputLimit) builder.Append(line).Append('\n');
        }
    }

    private static string Snapshot(StringBuilder builder)
    {
        lock (builder) return builder.ToString();
    }

    // ── Finding an interpreter ───────────────────────────────

    private static Interpreter? FindInterpreter(string kind)
    {
        lock (CacheLock)
        {
            if (Found.TryGetValue(kind, out var cached)) return cached;
        }
        var located = Locate(kind);
        // Only a hit is remembered, so installing Python mid-session works.
        if (located is not null) lock (CacheLock) Found[kind] = located;
        return located;
    }

    private static Interpreter? Locate(string kind)
    {
        foreach (var (path, leading) in Candidates(kind))
        {
            var version = VersionOf(path, leading, kind);
            if (version is not null) return new Interpreter(path, leading, version);
        }
        return null;
    }

    private static IEnumerable<(string Path, string[] Leading)> Candidates(string kind)
    {
        var none = Array.Empty<string>();
        if (OperatingSystem.IsWindows())
        {
            var local = Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? "";
            var programFiles = Environment.GetEnvironmentVariable("ProgramFiles") ?? @"C:\Program Files";
            if (kind == "python")
            {
                // The launcher picks an installed Python 3 and is not the Store stub.
                var launcher = Path.Combine(Environment.GetEnvironmentVariable("SystemRoot") ?? @"C:\Windows", "py.exe");
                if (File.Exists(launcher)) yield return (launcher, new[] { "-3" });
                foreach (var root in new[] { Path.Combine(local, "Programs", "Python"), programFiles, @"C:\" })
                    foreach (var exe in Matching(root, "Python3*", "python.exe")) yield return (exe, none);
            }
            else
            {
                yield return (Path.Combine(programFiles, "nodejs", "node.exe"), none);
                yield return (Path.Combine(local, "Programs", "nodejs", "node.exe"), none);
                yield return (Path.Combine(local, "Volta", "bin", "node.exe"), none);
            }
        }
        foreach (var exe in OnPath(kind == "python" ? new[] { "python3", "python" } : new[] { "node" }))
            yield return (exe, none);
    }

    private static IEnumerable<string> Matching(string root, string folderPattern, string file)
    {
        if (!Directory.Exists(root)) yield break;
        string[] folders;
        try { folders = Directory.GetDirectories(root, folderPattern); } catch { yield break; }
        foreach (var folder in folders.OrderByDescending(f => f, StringComparer.OrdinalIgnoreCase))
        {
            var candidate = Path.Combine(folder, file);
            if (File.Exists(candidate)) yield return candidate;
        }
    }

    private static IEnumerable<string> OnPath(string[] names)
    {
        var separator = OperatingSystem.IsWindows() ? ';' : ':';
        var directories = (Environment.GetEnvironmentVariable("PATH") ?? "").Split(separator, StringSplitOptions.RemoveEmptyEntries);
        foreach (var directory in directories)
        {
            // The Store's python.exe in WindowsApps is a stub that opens the
            // Microsoft Store instead of running anything.
            if (OperatingSystem.IsWindows() && directory.Contains("WindowsApps", StringComparison.OrdinalIgnoreCase)) continue;
            foreach (var name in names)
            {
                var candidate = Path.Combine(directory, OperatingSystem.IsWindows() ? name + ".exe" : name);
                if (File.Exists(candidate)) yield return candidate;
            }
        }
        // A Mac or Linux dev machine whose PATH is bare.
        if (!OperatingSystem.IsWindows())
            foreach (var directory in new[] { "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin" })
                foreach (var name in names)
                {
                    var candidate = Path.Combine(directory, name);
                    if (File.Exists(candidate)) yield return candidate;
                }
    }

    /// <summary>"Python 3.12.4" or "Node 22.1.0", or null when the binary does not behave.</summary>
    private static string? VersionOf(string path, string[] leading, string kind)
    {
        try
        {
            if (!File.Exists(path)) return null;
            var start = new ProcessStartInfo(path)
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
            };
            foreach (var argument in leading) start.ArgumentList.Add(argument);
            start.ArgumentList.Add("--version");
            using var process = Process.Start(start);
            if (process is null) return null;
            var output = process.StandardOutput.ReadToEndAsync();
            var error = process.StandardError.ReadToEndAsync();
            if (!process.WaitForExit(3000)) { try { process.Kill(); } catch { } return null; }
            if (process.ExitCode != 0) return null;
            var text = (output.Result + error.Result).Trim();
            if (kind == "python") return text.StartsWith("Python 3", StringComparison.Ordinal) ? text : null;
            return text.StartsWith('v') ? "Node " + text[1..] : null;
        }
        catch
        {
            return null;
        }
    }
}
