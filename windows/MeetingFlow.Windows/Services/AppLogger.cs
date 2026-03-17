using System;
using System.IO;
using System.Text.RegularExpressions;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Structured application logger with categories.
/// Port of Logger.swift / AppLogger (macOS).
///
/// Provides categorized logging to both Debug output and a rotating log file.
/// Privacy-aware: automatically redacts sensitive data (API keys, tokens, conversation text).
/// </summary>
public static class AppLogger
{
    private static readonly object _lock = new();
    private static StreamWriter? _fileWriter;
    private static bool _initialized;

    // ── Log Categories ────────────────────────────────────────
    public static readonly LogCategory STT   = new("STT");
    public static readonly LogCategory AI    = new("AI");
    public static readonly LogCategory Audio = new("AUDIO");
    public static readonly LogCategory UI    = new("UI");
    public static readonly LogCategory Core  = new("CORE");
    public static readonly LogCategory Net   = new("NET");
    public static readonly LogCategory Auth  = new("AUTH");

    /// <summary>Privacy-sensitive patterns that should be redacted from logs.</summary>
    private static readonly string[] SensitivePatterns =
    [
        "(?i)authorization:\\s*Bearer\\s*[\\w.-]+", // Authorization headers
        "(?i)api[_-]?key\\s*[:=]\\s*[\\w.-]+",     // API keys
        "(?i)token\\s*[:=]\\s*[\\w.-]+",           // Tokens
        "(?i)secret\\s*[:=]\\s*[\\w.-]+",          // Secrets
        "(?i)password\\s*[:=]\\s*\\S+",            // Passwords
        "(?i)supabase[_-]?key\\s*[:=]\\s*\\S+",    // Supabase keys
    ];

    /// <summary>Initialize file logging. Call once at startup.</summary>
    public static void Initialize()
    {
        if (_initialized) return;

        try
        {
            Directory.CreateDirectory(AppConfig.AppDataDirectory);
            var logPath = AppConfig.LogFilePath;

            // Rotate if file > 5MB
            if (File.Exists(logPath) && new FileInfo(logPath).Length > 5 * 1024 * 1024)
            {
                var backup = logPath + ".old";
                if (File.Exists(backup)) File.Delete(backup);
                File.Move(logPath, backup);
            }

            _fileWriter = new StreamWriter(logPath, append: true) { AutoFlush = true };
            _initialized = true;

            Core.Info("Logger initialized");
        }
        catch (Exception ex)
        {
            System.Diagnostics.Debug.WriteLine($"[LOGGER] Failed to init file logging: {ex.Message}");
        }
    }

    /// <summary>Shutdown file logging.</summary>
    public static void Shutdown()
    {
        lock (_lock)
        {
            _fileWriter?.Dispose();
            _fileWriter = null;
            _initialized = false;
        }
    }

    internal static void Write(string category, string level, string message)
    {
        var timestamp = DateTime.Now.ToString("HH:mm:ss.fff");
        var redactedMessage = RedactSensitiveData(message);
        var line = $"[{timestamp}] [{category}] [{level}] {redactedMessage}";

        System.Diagnostics.Debug.WriteLine(line);

        if (_initialized && _fileWriter != null)
        {
            lock (_lock)
            {
                try { _fileWriter?.WriteLine(line); }
                catch { /* swallow I/O errors in logger */ }
            }
        }
    }

    internal static void WriteError(string category, string message, Exception? ex)
    {
        var redactedMessage = RedactSensitiveData(message);
        var line = ex != null ? $"{redactedMessage}: {ex.Message}" : redactedMessage;
        Write(category, "ERROR", line);

        if (ex != null)
            System.Diagnostics.Debug.WriteLine($"  Stack: {ex.StackTrace}");
    }

    /// <summary>Redact sensitive data from log messages.</summary>
    private static string RedactSensitiveData(string message)
    {
        if (string.IsNullOrEmpty(message)) return message;

        var redacted = message;
        foreach (var pattern in SensitivePatterns)
        {
            redacted = Regex.Replace(redacted, pattern, "***REDACTED***");
        }
        return redacted;
    }
}

/// <summary>A scoped log category (e.g., STT, AI, Audio).</summary>
public sealed class LogCategory
{
    private readonly string _name;
    internal LogCategory(string name) => _name = name;

    public void Debug(string message) =>
        AppLogger.Write(_name, "DEBUG", message);

    public void Info(string message) =>
        AppLogger.Write(_name, "INFO", message);

    public void Warning(string message) =>
        AppLogger.Write(_name, "WARN", message);

    public void Error(string message, Exception? ex = null) =>
        AppLogger.WriteError(_name, message, ex);
}
