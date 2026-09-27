using System;
using System.IO;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Identifies this PC to the AI endpoints, which admit one Free account per
/// device each month (<c>admit_free_usage</c>). Paid plans are unaffected.
/// The machine identity survives reinstalls and new accounts; only its hash is
/// stored server-side. When it cannot be read, a GUID persisted under
/// LocalAppData stands in, so the device keeps one identity rather than a new
/// one per launch.
/// </summary>
public static class DeviceIdentity
{
    public const string HeaderName = "x-device-id";

    public static string Identifier { get; } = Resolve();

    private static string Resolve()
    {
        try
        {
            var systemId = Windows.System.Profile.SystemIdentification.GetSystemIdForPublisher();
            if (systemId?.Id is { Length: > 0 } buffer)
            {
                var reader = Windows.Storage.Streams.DataReader.FromBuffer(buffer);
                var bytes = new byte[buffer.Length];
                reader.ReadBytes(bytes);
                return BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant();
            }
        }
        catch { /* fall through */ }

        try
        {
            using var key = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Cryptography");
            var id = key?.GetValue("MachineGuid")?.ToString();
            if (!string.IsNullOrEmpty(id)) return id;
        }
        catch { /* fall through */ }

        try
        {
            var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MeetingFlow");
            var file = Path.Combine(dir, "device-id");
            if (File.Exists(file))
            {
                var stored = File.ReadAllText(file).Trim();
                if (stored.Length > 0) return stored;
            }
            Directory.CreateDirectory(dir);
            var generated = Guid.NewGuid().ToString();
            File.WriteAllText(file, generated);
            return generated;
        }
        catch
        {
            return Guid.NewGuid().ToString();
        }
    }
}
