using System;
using System.Security.Cryptography;
using System.Text;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class LocalDataProtectionTests
{
    [Fact]
    public void Seal_EncryptsSensitiveMarker_AndRoundTrips()
    {
        var marker = Encoding.UTF8.GetBytes("private transcript and resume marker");
        var sealedBytes = LocalDataProtection.Seal(marker, "test:account-a:record-1");

        Assert.DoesNotContain("private transcript", Encoding.UTF8.GetString(sealedBytes));
        var opened = LocalDataProtection.Open(sealedBytes, "test:account-a:record-1");
        Assert.Equal(marker, opened.Data);
        Assert.False(opened.WasPlaintext);
    }

    [Fact]
    public void Open_RejectsAnotherAccountContext()
    {
        var sealedBytes = LocalDataProtection.Seal(
            Encoding.UTF8.GetBytes("sensitive"),
            "test:account-a:record-1");

        Assert.ThrowsAny<CryptographicException>(() =>
            LocalDataProtection.Open(sealedBytes, "test:account-b:record-1"));
    }

    [Fact]
    public void Open_RejectsTamperedCiphertext()
    {
        var sealedBytes = LocalDataProtection.Seal(
            Encoding.UTF8.GetBytes("sensitive"),
            "test:tamper");
        sealedBytes[^1] ^= 0x01;

        Assert.ThrowsAny<CryptographicException>(() =>
            LocalDataProtection.Open(sealedBytes, "test:tamper"));
    }

    [Fact]
    public void Open_IdentifiesLegacyPlaintextForMigration()
    {
        var legacy = Encoding.UTF8.GetBytes("{\"legacy\":true}");

        var opened = LocalDataProtection.Open(legacy, "test:legacy");

        Assert.Equal(legacy, opened.Data);
        Assert.True(opened.WasPlaintext);
    }
}
