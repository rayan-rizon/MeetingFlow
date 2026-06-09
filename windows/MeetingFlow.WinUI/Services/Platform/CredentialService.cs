using System;
using System.Runtime.InteropServices;
using System.Text;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Secure credential storage using the Windows Credential Manager (DPAPI-backed).
/// Windows equivalent of KeychainService.swift (SecItem APIs) on macOS.
///
/// The Credential Manager caps each credential blob at 2560 bytes (1280 UTF-16 chars).
/// Supabase access-token JWTs exceed that, so values are stored in chunks: chunk 0 under
/// "key", chunk i under "key#i". Read() reassembles until a chunk is absent. This keeps the
/// macOS Keychain parity (which has no such limit) — without it, large tokens silently fail
/// to persist (CredWrite err 1783) and sessions don't survive a restart.
/// </summary>
public sealed class CredentialService
{
    private const string TargetPrefix = "MeetingFlow_";

    // 1280 chars (2560 bytes) is the hard limit; 1200 leaves headroom for safety.
    private const int MaxChunkChars = 1200;

    public static bool Save(string key, string value)
    {
        // Clear any previous value (which may have spanned more chunks than this one).
        DeleteChunks(key);

        int chunkCount = Math.Max(1, (value.Length + MaxChunkChars - 1) / MaxChunkChars);
        for (int i = 0; i < chunkCount; i++)
        {
            int start = i * MaxChunkChars;
            var part = value.Substring(start, Math.Min(MaxChunkChars, value.Length - start));
            if (!SaveRaw(ChunkKey(key, i), part))
            {
                DeleteChunks(key); // don't leave a half-written value
                return false;
            }
        }
        return true;
    }

    public static string? Read(string key)
    {
        var first = ReadRaw(ChunkKey(key, 0));
        if (first is null) return null;

        var sb = new StringBuilder(first);
        for (int i = 1; ReadRaw(ChunkKey(key, i)) is string next; i++)
            sb.Append(next);
        return sb.ToString();
    }

    public static bool Delete(string key) => DeleteChunks(key);

    public static bool Exists(string key) => ReadRaw(ChunkKey(key, 0)) is not null;

    // ── Chunking helpers ────────────────────────────────────

    // Chunk 0 keeps the plain key (so non-chunked legacy values still read); i>0 gets a suffix.
    private static string ChunkKey(string key, int index) => index == 0 ? key : $"{key}#{index}";

    private static bool DeleteChunks(string key)
    {
        bool any = false;
        for (int i = 0; NativeMethods.CredDelete(TargetPrefix + ChunkKey(key, i), CredType.Generic, 0); i++)
            any = true;
        return any;
    }

    // ── Single-blob primitives ──────────────────────────────

    private static bool SaveRaw(string key, string value)
    {
        var cred = new NativeCredential
        {
            Type = CredType.Generic,
            TargetName = TargetPrefix + key,
            CredentialBlobSize = (uint)(value.Length * 2),
            CredentialBlob = Marshal.StringToCoTaskMemUni(value),
            Persist = CredPersist.LocalMachine,
            UserName = Environment.UserName,
        };

        bool result = NativeMethods.CredWrite(ref cred, 0);
        Marshal.FreeCoTaskMem(cred.CredentialBlob);
        return result;
    }

    private static string? ReadRaw(string key)
    {
        if (!NativeMethods.CredRead(TargetPrefix + key, CredType.Generic, 0, out IntPtr credPtr))
            return null;

        try
        {
            var cred = Marshal.PtrToStructure<NativeCredential>(credPtr);
            if (cred.CredentialBlob == IntPtr.Zero || cred.CredentialBlobSize == 0)
                return null;

            return Marshal.PtrToStringUni(cred.CredentialBlob, (int)cred.CredentialBlobSize / 2);
        }
        finally
        {
            NativeMethods.CredFree(credPtr);
        }
    }

    // ── Native Interop ──────────────────────────────────────

    private enum CredType : uint { Generic = 1 }
    private enum CredPersist : uint { Session = 1, LocalMachine = 2, Enterprise = 3 }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NativeCredential
    {
        public uint Flags;
        public CredType Type;
        [MarshalAs(UnmanagedType.LPWStr)] public string TargetName;
        [MarshalAs(UnmanagedType.LPWStr)] public string? Comment;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
        public uint CredentialBlobSize;
        public IntPtr CredentialBlob;
        public CredPersist Persist;
        public uint AttributeCount;
        public IntPtr Attributes;
        [MarshalAs(UnmanagedType.LPWStr)] public string? TargetAlias;
        [MarshalAs(UnmanagedType.LPWStr)] public string UserName;
    }

    private static class NativeMethods
    {
        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        internal static extern bool CredWrite([In] ref NativeCredential userCredential, [In] uint flags);

        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        internal static extern bool CredRead(string target, CredType type, int flags, out IntPtr credentialPtr);

        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        internal static extern bool CredDelete(string target, CredType type, int flags);

        [DllImport("advapi32.dll", SetLastError = true)]
        internal static extern void CredFree([In] IntPtr buffer);
    }
}
