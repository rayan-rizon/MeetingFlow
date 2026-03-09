using System;
using System.IO;
using System.Linq;

namespace MeetingFlow.Windows.Services;

internal static class LocalDataScope
{
    internal const string SignedOutScope = "signed_out";

    internal static string ScopeIdFor(string? userId)
    {
        if (string.IsNullOrWhiteSpace(userId))
        {
            return SignedOutScope;
        }

        var sanitized = new string(userId
            .Trim()
            .Select(ch => char.IsLetterOrDigit(ch) || ch == '-' || ch == '_' ? ch : '_')
            .ToArray());

        return string.IsNullOrWhiteSpace(sanitized) ? SignedOutScope : sanitized;
    }

    internal static string AccountsDirectory =>
        Path.Combine(AppConfig.AppDataDirectory, "accounts");

    internal static string ScopedDirectory(string? userId) =>
        Path.Combine(AccountsDirectory, ScopeIdFor(userId));

    internal static string ScopedDirectoryForScopeId(string scopeId) =>
        Path.Combine(AccountsDirectory, ScopeIdFor(scopeId));

    internal static string ScopedSessionsDirectory(string? userId) =>
        Path.Combine(ScopedDirectory(userId), "sessions");

    internal static string ScopedSessionsDirectoryForScopeId(string scopeId) =>
        Path.Combine(ScopedDirectoryForScopeId(scopeId), "sessions");

    internal static string ScopedCacheFilePath(string? userId) =>
        Path.Combine(ScopedDirectory(userId), "cache", "responses.json");

    internal static string ScopedCacheFilePathForScopeId(string scopeId) =>
        Path.Combine(ScopedDirectoryForScopeId(scopeId), "cache", "responses.json");

    internal static string ScopedProfilesFilePath(string? userId) =>
        Path.Combine(ScopedDirectory(userId), "profiles", "profiles.json");

    internal static string ScopedProfilesFilePathForScopeId(string scopeId) =>
        Path.Combine(ScopedDirectoryForScopeId(scopeId), "profiles", "profiles.json");

    internal static string ScopedActiveProfilePath(string? userId) =>
        Path.Combine(ScopedDirectory(userId), "profiles", "active_profile.txt");

    internal static string ScopedActiveProfilePathForScopeId(string scopeId) =>
        Path.Combine(ScopedDirectoryForScopeId(scopeId), "profiles", "active_profile.txt");

    internal static string LegacySessionsDirectory =>
        AppConfig.SessionsDirectory;

    internal static string LegacyCacheFilePath =>
        Path.Combine(AppConfig.CacheDirectory, "responses.json");

    internal static string LegacyProfilesFilePath =>
        AppConfig.ProfilesFilePath;

    internal static string LegacyActiveProfilePath =>
        Path.Combine(AppConfig.AppDataDirectory, "active_profile.txt");
}
