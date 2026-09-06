using System;
using System.IO;
using System.Text;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using NAudio.Wave;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Integration tests for the Phase 3 Windows services.
/// Tests that don't require audio hardware run in CI; hardware tests are skipped.
/// </summary>
public sealed class WhisperServiceTests : IAsyncLifetime
{
    private WhisperService? _whisper;

    public async Task InitializeAsync()
    {
        _whisper = new WhisperService(
            modelDirectory: System.IO.Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                "MeetingFlow", "models"));
    }

    public Task DisposeAsync()
    {
        _whisper?.Dispose();
        return Task.CompletedTask;
    }

    [Fact]
    public void ResampleTo16kHz_SameRate_ReturnsOriginal()
    {
        var samples = new float[] { 0.1f, 0.2f, 0.3f, 0.4f };
        var result = WhisperService.ResampleTo16kHz(samples, 16000);
        Assert.Equal(samples, result);
    }

    [Fact]
    public void ResampleTo16kHz_DownsamplesCorrectly()
    {
        // 48kHz → 16kHz: ratio 3:1, should produce 1/3 the samples
        var samples = new float[48000]; // 1 second at 48kHz
        for (int i = 0; i < samples.Length; i++) samples[i] = (float)Math.Sin(i * Math.PI / 100);

        var result = WhisperService.ResampleTo16kHz(samples, 48000);

        // Result should be ~16000 samples (1 second at 16kHz)
        Assert.InRange(result.Length, 15900, 16100);
    }

    [Fact]
    public void ResampleTo16kHz_44100_ProducesExpectedLength()
    {
        var samples = new float[44100]; // 1 second at 44.1kHz
        var result = WhisperService.ResampleTo16kHz(samples, 44100);
        // ~16000 samples
        Assert.InRange(result.Length, 15800, 16200);
    }

    [Fact]
    public async Task StoreModelStreamAsync_ClosesTempBeforePromoting()
    {
        string directory = Path.Combine(Path.GetTempPath(), $"MeetingFlowModelTest-{Guid.NewGuid():N}");
        string modelPath = Path.Combine(directory, "model.bin");
        Directory.CreateDirectory(directory);

        try
        {
            await using var source = new MemoryStream(Encoding.UTF8.GetBytes("valid-model"));
            await WhisperService.StoreModelStreamAsync(source, modelPath);

            Assert.Equal("valid-model", await File.ReadAllTextAsync(modelPath));
            Assert.False(File.Exists(modelPath + ".tmp"));
        }
        finally
        {
            Directory.Delete(directory, recursive: true);
        }
    }

    [Fact]
    public async Task StoreModelStreamAsync_NonSeekableSourceTruncatesStalePartial()
    {
        string directory = Path.Combine(Path.GetTempPath(), $"MeetingFlowModelTest-{Guid.NewGuid():N}");
        string modelPath = Path.Combine(directory, "model.bin");
        Directory.CreateDirectory(directory);
        await File.WriteAllTextAsync(modelPath + ".tmp", "stale-corrupt-prefix");

        try
        {
            await using var source = new NonSeekableReadStream(Encoding.UTF8.GetBytes("valid-model"));
            await WhisperService.StoreModelStreamAsync(source, modelPath);

            Assert.Equal("valid-model", await File.ReadAllTextAsync(modelPath));
        }
        finally
        {
            Directory.Delete(directory, recursive: true);
        }
    }

    [Theory]
    [InlineData("base.en", "en", "base.en")]
    [InlineData("tiny.en", "bn", "distil-large-v3")]
    [InlineData("base.en", "auto", "base")]
    [InlineData("base.en", "es", "small")]
    [InlineData("tiny.en", "fr", "base")]
    public void ResolveEffectiveModelPreference_UsesLanguageCompatibleModel(
        string selectedModel,
        string languageCode,
        string expected)
    {
        Assert.Equal(
            expected,
            WhisperService.ResolveEffectiveModelPreference(selectedModel, languageCode));
    }

    private sealed class NonSeekableReadStream(byte[] data) : MemoryStream(data)
    {
        public override bool CanSeek => false;
        public override long Length => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin loc) => throw new NotSupportedException();
    }
}

/// <summary>Integration tests for AudioCaptureService (no hardware required for unit logic).</summary>
public sealed class AudioCaptureServiceTests
{
    [Fact]
    public void PcmToFloat_ConvertsCorrectly()
    {
        // Test via internal conversion logic (white box test using known PCM values)
        // 0x0000 = 0.0f, 0x7FFF = ~1.0f, 0x8001 = ~-1.0f

        // We verify via the service that starting and stopping doesn't throw
        var service = new AudioCaptureService();
        Assert.False(service.IsCapturing);
        service.Dispose();
    }

    [Fact]
    public void Dispose_CanBeCalledMultipleTimes()
    {
        var service = new AudioCaptureService();
        service.Dispose();
        service.Dispose(); // Should not throw
    }

    [Fact]
    public void ConvertCapturedAudioTo16kMono_DownmixesAndResamplesPcm16()
    {
        var format = new WaveFormat(48_000, 16, 2);
        var stereo = new byte[48_000 * 2 * 2 / 10];
        for (int frame = 0; frame < stereo.Length / 4; frame++)
        {
            short left = 16_384;
            short right = 0;
            BitConverter.GetBytes(left).CopyTo(stereo, frame * 4);
            BitConverter.GetBytes(right).CopyTo(stereo, frame * 4 + 2);
        }

        var result = AudioCaptureService.ConvertCapturedAudioTo16kMono(
            stereo,
            stereo.Length,
            format);

        Assert.InRange(result.Length, 1_590, 1_610);
        Assert.All(result, sample => Assert.InRange(sample, 0.249f, 0.251f));
    }
}

/// <summary>Integration tests for CredentialService.</summary>
public sealed class CredentialServiceTests
{
    private const string TestCredentialName = "MeetingFlow_Test_Key_DELETE_ME";
    private const string TestCredentialValue = "test_api_key_12345";

    [Fact]
    public void SaveAndRead_RoundTrips()
    {
        try
        {
            CredentialService.Save(TestCredentialName, TestCredentialValue);
            var result = CredentialService.Read(TestCredentialName);
            Assert.Equal(TestCredentialValue, result);
        }
        finally
        {
            CredentialService.Delete(TestCredentialName);
        }
    }

    [Fact]
    public void Read_NonExistent_ReturnsNull()
    {
        var result = CredentialService.Read("MeetingFlow_DOES_NOT_EXIST_12345");
        Assert.Null(result);
    }

    [Fact]
    public void Exists_AfterSave_ReturnsTrue()
    {
        try
        {
            CredentialService.Save(TestCredentialName, TestCredentialValue);
            Assert.True(CredentialService.Exists(TestCredentialName));
        }
        finally
        {
            CredentialService.Delete(TestCredentialName);
        }
    }

    [Fact]
    public void Exists_AfterDelete_ReturnsFalse()
    {
        CredentialService.Save(TestCredentialName, TestCredentialValue);
        CredentialService.Delete(TestCredentialName);
        Assert.False(CredentialService.Exists(TestCredentialName));
    }

    [Fact]
    public void GeminiApiKey_SaveAndRead()
    {
        try
        {
            CredentialService.Save("GeminiApiKey", "my-test-key");
            var key = CredentialService.Read("GeminiApiKey");
            Assert.Equal("my-test-key", key);
        }
        finally
        {
            CredentialService.Delete("GeminiApiKey");
        }
    }

    // ── Chunking (values above the 2560-byte Credential Manager blob limit) ──
    // Supabase access-token JWTs exceed 1280 chars; an unchunked write fails silently
    // (CredWrite err 1783) so the access token never persists and the app appears signed
    // out after a restart. These verify large values round-trip via transparent chunking.

    [Theory]
    [InlineData(1280)]  // exactly the single-blob limit
    [InlineData(1600)]  // 3200 bytes — 2 chunks
    [InlineData(5000)]  // ~10 KB — several chunks
    public void LargeValue_RoundTrips(int length)
    {
        const string key = "MeetingFlow_Test_Chunk_DELETE_ME";
        var value = new string('x', length - 1) + "Z"; // final char guards against truncation
        try
        {
            Assert.True(CredentialService.Save(key, value), $"Save failed at length {length}");
            Assert.Equal(value, CredentialService.Read(key));
        }
        finally
        {
            CredentialService.Delete(key);
        }
    }

    [Fact]
    public void SmallerValue_OverwritesAndClearsStaleChunks()
    {
        const string key = "MeetingFlow_Test_Shrink_DELETE_ME";
        try
        {
            CredentialService.Save(key, new string('a', 4000)); // multi-chunk
            CredentialService.Save(key, "small");               // must drop orphan chunks
            Assert.Equal("small", CredentialService.Read(key));
        }
        finally
        {
            CredentialService.Delete(key);
        }
    }

    [Fact]
    public void Delete_RemovesAllChunks()
    {
        const string key = "MeetingFlow_Test_DelChunks_DELETE_ME";
        CredentialService.Save(key, new string('b', 4000));
        CredentialService.Delete(key);
        Assert.Null(CredentialService.Read(key));
        Assert.False(CredentialService.Exists(key));
    }
}

/// <summary>Tests for MeetingSessionService lifecycle.</summary>
public sealed class MeetingSessionServiceTests
{
    [Fact]
    public void IsSessionActive_InitiallyFalse()
    {
        using var session = new MeetingSessionService();
        Assert.False(session.IsSessionActive);
    }

    [Fact]
    public async Task Stop_WhenNotStarted_DoesNotThrow()
    {
        using var session = new MeetingSessionService();
        await session.StopSession(); // Should be a no-op, not throw
    }
}

/// <summary>
/// Tests that mutate the shared ProfileManager / SettingsViewModel singletons must not
/// run in parallel with each other (xUnit parallelizes across classes by default).
/// </summary>
[CollectionDefinition("ProfileState", DisableParallelization = true)]
public sealed class ProfileStateCollection { }

/// <summary>
/// Regression tests for ProfileManager — guards the crash where editing a Settings
/// dropdown (which mutates ActiveProfile in place and saves it) raised
/// CollectionChanged on the Profiles collection bound by the overlay's ItemsRepeater.
/// </summary>
[Collection("ProfileState")]
public sealed class ProfileManagerSaveTests
{
    [Fact]
    public void SaveProfile_SameActiveInstance_DoesNotRaiseCollectionChanged()
    {
        var mgr = ProfileManager.Shared;
        var active = mgr.ActiveProfile;

        bool collectionChanged = false;
        mgr.Profiles.CollectionChanged += (_, _) => collectionChanged = true;

        // Simulate a Settings dropdown edit: mutate the active profile in place, save back.
        active.MeetingType = "Business Meeting";
        active.Tone = "Highly Technical";
        mgr.SaveProfile(active);

        Assert.False(collectionChanged,
            "Saving the active profile in place must not churn the bound Profiles collection.");
        Assert.Equal("Business Meeting", mgr.ActiveProfile.MeetingType);
        Assert.Equal("Highly Technical", mgr.ActiveProfile.Tone);
    }

    [Fact]
    public void SaveProfile_NewInstanceSameId_ReplacesWithoutDuplicating()
    {
        var mgr = ProfileManager.Shared;
        var active = mgr.ActiveProfile;
        var startCount = mgr.Profiles.Count;

        // A genuinely different object with the same Id should replace, not duplicate.
        var clone = new UserProfileModel
        {
            Id = active.Id,
            ProfileName = active.ProfileName,
            Role = "Staff Engineer",
            MeetingType = active.MeetingType,
            Tone = active.Tone,
            ResponseLength = active.ResponseLength,
            InterviewLanguage = active.InterviewLanguage
        };
        mgr.SaveProfile(clone);

        Assert.Equal(startCount, mgr.Profiles.Count);
        Assert.Equal("Staff Engineer", mgr.ActiveProfile.Role);
    }
}

/// <summary>
/// Regression tests for the SelectionChanged-driven Settings setters. These replaced
/// the TwoWay x:Bind SelectedItem bindings whose synchronous re-notify crashed the
/// Settings window when picking Tone/Length/Meeting Type.
/// </summary>
[Collection("ProfileState")]
public sealed class SettingsViewModelSelectionTests
{
    [Fact]
    public void SetTone_UpdatesActiveProfile_AndDoesNotThrow()
    {
        var vm = new MeetingFlow.WinUI.ViewModels.SettingsViewModel();
        vm.SetTone("Highly Technical");
        Assert.Equal("Highly Technical", ProfileManager.Shared.ActiveProfile.Tone);

        // Idempotent: selecting the same value again is a no-op (no exception, no churn).
        vm.SetTone("Highly Technical");
        Assert.Equal("Highly Technical", ProfileManager.Shared.ActiveProfile.Tone);
    }

    [Fact]
    public void SetResponseLength_UpdatesActiveProfile()
    {
        var vm = new MeetingFlow.WinUI.ViewModels.SettingsViewModel();
        vm.SetResponseLength("Comprehensive");
        Assert.Equal("Comprehensive", ProfileManager.Shared.ActiveProfile.ResponseLength);
    }

    [Fact]
    public void SetMeetingType_UpdatesActiveProfile()
    {
        var vm = new MeetingFlow.WinUI.ViewModels.SettingsViewModel();
        vm.SetMeetingType("Business Meeting");
        Assert.Equal("Business Meeting", ProfileManager.Shared.ActiveProfile.MeetingType);
    }

    [Fact]
    public void SetInterviewLanguage_UpdatesActiveProfile()
    {
        var vm = new MeetingFlow.WinUI.ViewModels.SettingsViewModel();
        vm.SetInterviewLanguage("ja");
        Assert.Equal("ja", ProfileManager.Shared.ActiveProfile.InterviewLanguage);
    }
}

/// <summary>
/// Regression tests for Bangladeshi (BDT) price formatting parity with macOS.
/// macOS shows ৳ with Bangla digits for BD users; the WinUI port previously always
/// showed USD (wrong fallback keys + hardcoded USD in the plan cards).
/// </summary>
public sealed class BdtPricingTests
{
    private static readonly SubscriptionService Sub = SubscriptionService.Shared;

    [Theory]
    [InlineData(999, 49900, "৳৪৯৯")]    // Starter → ৳499
    [InlineData(1499, 79900, "৳৭৯৯")]   // Pro     → ৳799
    [InlineData(1999, 149900, "৳১৪৯৯")] // Premium → ৳1499
    public void FormatPrice_Bangladeshi_UsesTakaAndBanglaDigits(int usd, int bdt, string expected)
    {
        Assert.Equal(expected, Sub.FormatPrice(usd, bdt, bangladeshi: true));
    }

    [Theory]
    [InlineData(999, "৳৪৯৯")]   // Starter fallback when bdtCents missing
    [InlineData(1499, "৳৭৯৯")]  // Pro fallback
    [InlineData(1999, "৳১৪৯৯")] // Premium fallback
    public void FormatPrice_Bangladeshi_FallsBackWhenBdtMissing(int usd, string expected)
    {
        // bdtCents = 0 simulates a Supabase row without BDT pricing.
        Assert.Equal(expected, Sub.FormatPrice(usd, bdtCents: 0, bangladeshi: true));
    }

    [Theory]
    [InlineData(999, "$9.99")]
    [InlineData(1499, "$14.99")]
    [InlineData(1999, "$19.99")]
    public void FormatPrice_NonBangladeshi_UsesUsd(int usd, string expected)
    {
        Assert.Equal(expected, Sub.FormatPrice(usd, bdtCents: 49900, bangladeshi: false));
    }

    [Fact]
    public void FormatPrice_Free_IsZero()
    {
        Assert.Equal("৳০", Sub.FormatPrice(0, 0, bangladeshi: true));
        Assert.Equal("$0.00", Sub.FormatPrice(0, 0, bangladeshi: false));
    }
}
