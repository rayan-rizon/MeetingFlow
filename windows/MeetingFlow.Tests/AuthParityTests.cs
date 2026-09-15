using System.Collections.Generic;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Sign-in surface parity with macOS <c>UI/Auth/AuthFormCard.swift</c> and
/// <c>UI/Auth/AuthGateView.swift</c>.
/// </summary>
public sealed class AuthParityTests
{
    // macOS `passwordScore`: below 8 characters scores 0 ("Too short");
    // >= 14 with >= 3 character classes scores 3; >= 10 with >= 2 scores 2;
    // anything else that clears the minimum scores 1.
    [Theory]
    [InlineData("", 0)]
    [InlineData("short", 0)]
    [InlineData("sevench", 0)]
    [InlineData("password", 1)]           // 8 chars, one class
    [InlineData("passwordxx", 1)]         // 10 chars, still one class
    [InlineData("Password12", 2)]         // 10 chars, three classes
    [InlineData("passwords1", 2)]         // 10 chars, two classes
    [InlineData("Password12345", 2)]      // 13 chars, three classes â€” not yet 14
    [InlineData("Password123456", 3)]     // 14 chars, three classes
    [InlineData("correcthorse!!!", 2)]    // 15 chars, two classes only
    public void PasswordScore_MatchesMacScoringTable(string password, int expected)
        => Assert.Equal(expected, AuthViewModel.ScorePassword(password));

    [Theory]
    [InlineData(3, 0, "Too short")]
    [InlineData(9, 1, "Weak")]
    [InlineData(11, 2, "Good")]
    [InlineData(16, 3, "Strong")]
    public void PasswordStrengthLabel_MatchesMacWording(int length, int score, string expected)
        => Assert.Equal(expected, AuthViewModel.DescribePasswordStrength(length, score));

    [Fact]
    public void StrengthMeter_IsHiddenUntilSignUpPasswordHasContent()
    {
        var vm = new AuthViewModel();

        Assert.False(vm.ShowPasswordStrength);

        vm.Password = "hunter22";
        Assert.False(vm.ShowPasswordStrength); // still sign-in

        vm.IsSignUp = true;
        Assert.True(vm.ShowPasswordStrength);

        vm.Password = string.Empty;
        Assert.False(vm.ShowPasswordStrength); // macOS hides three empty segments
    }

    [Fact]
    public void PasswordPlaceholder_StatesTheMinimumOnSignUpOnly()
    {
        var vm = new AuthViewModel { IsSignUp = false };
        Assert.Equal("Password", vm.PasswordPlaceholder);

        vm.IsSignUp = true;
        Assert.Equal("At least 8 characters", vm.PasswordPlaceholder);
    }

    [Fact]
    public void SubmitButtonText_MatchesMacSentenceCasing()
    {
        var vm = new AuthViewModel { IsSignUp = false };
        Assert.Equal("Sign in", vm.SubmitButtonText);

        vm.IsSignUp = true;
        Assert.Equal("Create account", vm.SubmitButtonText);
    }

    /// <summary>
    /// The sign-in-only and sign-up-only surfaces are bound to computed
    /// getters. Without these notifications the XAML compiler emits WMC1506
    /// and the forgot-password link stays on screen in sign-up mode.
    /// </summary>
    [Fact]
    public void ModeChange_NotifiesEveryDerivedBindingSource()
    {
        var vm = new AuthViewModel();
        var seen = new List<string?>();
        ((INotifyPropertyChanged)vm).PropertyChanged += (_, e) => seen.Add(e.PropertyName);

        vm.IsSignUp = true;

        Assert.Contains(nameof(AuthViewModel.IsSignIn), seen);
        Assert.Contains(nameof(AuthViewModel.PasswordPlaceholder), seen);
        Assert.Contains(nameof(AuthViewModel.ShowPasswordStrength), seen);
        Assert.Contains(nameof(AuthViewModel.SubmitButtonText), seen);
        Assert.False(vm.IsSignIn);
    }

    [Fact]
    public void PasswordChange_NotifiesStrengthMeterSources()
    {
        var vm = new AuthViewModel { IsSignUp = true };
        var seen = new List<string?>();
        ((INotifyPropertyChanged)vm).PropertyChanged += (_, e) => seen.Add(e.PropertyName);

        vm.Password = "Password123456";

        Assert.Contains(nameof(AuthViewModel.PasswordScore), seen);
        Assert.Contains(nameof(AuthViewModel.PasswordLength), seen);
        Assert.Contains(nameof(AuthViewModel.ShowPasswordStrength), seen);
        Assert.Equal(3, vm.PasswordScore);
        Assert.Equal(14, vm.PasswordLength);
    }
}

/// <summary>
/// Model-identity parity: the shared core, macOS and Windows must agree on
/// which variant a model id names, and what one answer on it costs.
/// </summary>
public sealed class GeminiModelParityTests
{
    [Theory]
    [InlineData("gemini-2.5-flash")]
    [InlineData("gemini-2.5-pro")]
    [InlineData("gemini-2.0-flash")]
    [InlineData("gemini-2.5-flash-lite")]
    [InlineData("gemini-3.0-flash")]
    [InlineData("gemini-3.0-pro")]
    public void ModelId_RoundTripsThroughTheCoreEnum(string modelId)
        => Assert.Equal(modelId, CoreMappings.ParseGeminiModel(modelId).ToModelId());

    [Fact]
    public void ProModels_DoNotCollapseOntoFlash()
    {
        Assert.NotEqual(
            CoreMappings.ParseGeminiModel("gemini-2.5-flash"),
            CoreMappings.ParseGeminiModel("gemini-2.5-pro"));
        Assert.NotEqual(
            CoreMappings.ParseGeminiModel("gemini-3.0-flash"),
            CoreMappings.ParseGeminiModel("gemini-3.0-pro"));
    }

    [Theory]
    [InlineData("deepseek/deepseek-v4-flash-0731", 0.5)]
    [InlineData("gemini-2.5-flash-lite", 0.5)]
    [InlineData("gemini-2.0-flash", 1.5)]
    [InlineData("gemini-2.5-flash", 1.5)]
    [InlineData("gemini-3.0-flash", 1.5)]
    [InlineData("gemini-2.5-pro", 6.0)]
    [InlineData("gemini-3.0-pro", 6.0)]
    public void CreditCost_MatchesMacModelTiers(string model, double expected)
        => Assert.Equal(expected, SubscriptionService.CreditCostForModel(model));
}
