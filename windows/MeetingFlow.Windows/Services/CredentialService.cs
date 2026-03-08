using System;
using System.Runtime.InteropServices;
using System.Text;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Secure credential storage using the Windows Credential Manager (DPAPI-backed).
/// Windows equivalent of KeychainService.swift (SecItem APIs) on macOS.
/// Stores sensitive data like API keys encrypted at rest.
/// </summary>
public sealed class CredentialService
{
    private const string TargetPrefix = "MeetingFlow_";



    // ── Public API ──────────────────────────────────────────

    /// <summary>Save a value to Windows Credential Manager.</summary>
    public static bool Save(string key, string value)
    {
        var target = TargetPrefix + key;
        var valueBytes = Encoding.UTF8.GetBytes(value);

        var cred = new NativeCredential
        {
            Type = CredType.Generic,
            TargetName = target,
            CredentialBlobSize = (uint)(value.Length * 2), // Unicode bytes (2 per char)
            CredentialBlob = Marshal.StringToCoTaskMemUni(value),
            Persist = CredPersist.LocalMachine,
            UserName = Environment.UserName,
        };

        bool result = NativeMethods.CredWrite(ref cred, 0);
        Marshal.FreeCoTaskMem(cred.CredentialBlob);
        return result;
    }

    /// <summary>Read a value from Windows Credential Manager. Returns null if not found.</summary>
    public static string? Read(string key)
    {
        var target = TargetPrefix + key;

        if (!NativeMethods.CredRead(target, CredType.Generic, 0, out IntPtr credPtr))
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

    /// <summary>Delete a credential from Windows Credential Manager.</summary>
    public static bool Delete(string key)
    {
        return NativeMethods.CredDelete(TargetPrefix + key, CredType.Generic, 0);
    }

    /// <summary>Check if a credential exists.</summary>
    public static bool Exists(string key) => Read(key) is not null;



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
