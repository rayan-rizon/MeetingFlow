using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// DPAPI-backed authenticated protection for local meeting and profile files.
/// Optional entropy binds each payload to its account and record context, so a
/// protected file cannot be moved into another scope and accepted there.
/// </summary>
internal static class LocalDataProtection
{
    private static readonly byte[] Magic = Encoding.ASCII.GetBytes("MFDPAPI1:");

    internal readonly record struct Opened(byte[] Data, bool WasPlaintext);

    internal static byte[] Seal(byte[] plaintext, string context)
    {
        var protectedBytes = ProtectedData.Protect(
            plaintext,
            ContextEntropy(context),
            DataProtectionScope.CurrentUser);
        var payload = new byte[Magic.Length + protectedBytes.Length];
        Buffer.BlockCopy(Magic, 0, payload, 0, Magic.Length);
        Buffer.BlockCopy(protectedBytes, 0, payload, Magic.Length, protectedBytes.Length);
        return payload;
    }

    internal static Opened Open(byte[] payload, string context)
    {
        if (!payload.AsSpan().StartsWith(Magic))
            return new Opened(payload, WasPlaintext: true);

        var protectedBytes = payload.AsSpan(Magic.Length).ToArray();
        var plaintext = ProtectedData.Unprotect(
            protectedBytes,
            ContextEntropy(context),
            DataProtectionScope.CurrentUser);
        return new Opened(plaintext, WasPlaintext: false);
    }

    internal static Opened ReadFile(string path, string context) =>
        Open(File.ReadAllBytes(path), context);

    internal static void WriteFile(string path, byte[] plaintext, string context)
    {
        var directory = Path.GetDirectoryName(path)
            ?? throw new InvalidOperationException("Protected file has no parent directory.");
        Directory.CreateDirectory(directory);

        var temporaryPath = $"{path}.{Guid.NewGuid():N}.tmp";
        try
        {
            File.WriteAllBytes(temporaryPath, Seal(plaintext, context));
            File.Move(temporaryPath, path, overwrite: true);
        }
        finally
        {
            try
            {
                if (File.Exists(temporaryPath)) File.Delete(temporaryPath);
            }
            catch { }
        }
    }

    private static byte[] ContextEntropy(string context) =>
        SHA256.HashData(Encoding.UTF8.GetBytes($"MeetingFlow|local-data|v1|{context}"));
}
