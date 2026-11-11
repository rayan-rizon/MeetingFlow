using System.Threading;
using System.Threading.Tasks;
using System;
using System.ComponentModel;
using System.Linq;
using System.Text;
using UglyToad.PdfPig;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Pickers;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class SettingsWindow
{

    private void MicTestButton_Click(object sender, RoutedEventArgs e)
    {
        if (_micTest is not null || App.Current?.IsMicrophoneCapturing == true) return;
        try
        {
            NAudio.CoreAudioApi.WasapiCapture capture;
            using (var enumerator = new NAudio.CoreAudioApi.MMDeviceEnumerator())
            {
                var preferred = MicrophoneRouting.PreferredCaptureDevice(enumerator);
                capture = preferred is null ? new NAudio.CoreAudioApi.WasapiCapture() : new NAudio.CoreAudioApi.WasapiCapture(preferred);
            }
            // Sound above the room's background, not raw loudness: a fan used
            // to fill the bar (shared core level_meter.rs, macOS parity).
            var meter = new uniffi.meeting_flow_core.SpeechLevelMeter();
            var format = capture.WaveFormat;
            capture.DataAvailable += (_, args) =>
            {
                var (rms, seconds) = ChannelZeroRms(args.Buffer, args.BytesRecorded, format);
                var reading = meter.Push(rms, seconds);
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_micTest is null) return;
                    MicTestLevel.Value = reading.level;
                    if (reading.isSpeech && !_micTestHeard)
                    {
                        _micTestHeard = true;
                        MicTestLabel.Text = "Hearing you";
                        MicTestLabel.Foreground = SafeBrush("StatusSuccess");
                    }
                });
            };
            _micTest = capture;
            _micTestHeard = false;
            MicTestLabel.Text = "Say something…";
            MicTestLabel.Foreground = SafeBrush("TextSecondary");
            MicTestLevel.Visibility = Visibility.Visible;
            MicTestPanel.Visibility = Visibility.Visible;
            MicTestButton.Visibility = Visibility.Collapsed;
            capture.StartRecording();

            _micTestTimer = DispatcherQueue.CreateTimer();
            _micTestTimer.Interval = TimeSpan.FromSeconds(6);
            _micTestTimer.IsRepeating = false;
            _micTestTimer.Tick += (_, _) => StopMicTest();
            _micTestTimer.Start();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Microphone test failed: {ex.Message}");
            StopMicTest();
            // The message replaces the Test button for a few seconds, without a level bar that has nothing to show.
            MicTestLabel.Text = "Couldn't open the microphone";
            MicTestLabel.Foreground = SafeBrush("StatusWarning");
            MicTestLevel.Visibility = Visibility.Collapsed;
            MicTestPanel.Visibility = Visibility.Visible;
            MicTestButton.Visibility = Visibility.Collapsed;
            _micTestTimer = DispatcherQueue.CreateTimer();
            _micTestTimer.Interval = TimeSpan.FromSeconds(4);
            _micTestTimer.IsRepeating = false;
            _micTestTimer.Tick += (_, _) => StopMicTest();
            _micTestTimer.Start();
        }
    }

    /// <summary>
    /// RMS of channel 0 and the seconds the buffer covers. Never converts, so a
    /// multi-channel input cannot zero it.
    /// </summary>
    private static bool IsFloatFormat(NAudio.Wave.WaveFormat format) =>
        format.Encoding == NAudio.Wave.WaveFormatEncoding.IeeeFloat
            || (format is NAudio.Wave.WaveFormatExtensible ext && ext.SubFormat == NAudio.Dmo.AudioMediaSubtypes.MEDIASUBTYPE_IEEE_FLOAT);

    private static (float Rms, float Seconds) ChannelZeroRms(byte[] buffer, int bytes, NAudio.Wave.WaveFormat format)
    {
        var isFloat = IsFloatFormat(format);
        var bytesPerSample = Math.Max(1, format.BitsPerSample / 8);
        var frame = bytesPerSample * Math.Max(1, format.Channels);
        double sum = 0;
        var count = 0;
        for (var offset = 0; offset + bytesPerSample <= bytes; offset += frame)
        {
            double sample = isFloat && bytesPerSample == 4
                ? BitConverter.ToSingle(buffer, offset)
                : bytesPerSample == 2 ? BitConverter.ToInt16(buffer, offset) / 32768.0 : 0;
            sum += sample * sample;
            count++;
        }
        var rms = count == 0 ? 0 : (float)Math.Sqrt(sum / count);
        var seconds = format.SampleRate > 0 ? (float)count / format.SampleRate : 0f;
        return (rms, seconds);
    }

    /// <summary>"System default (name)" then every active microphone; the saved pick is selected.</summary>
    private void FillMicPicker()
    {
        _fillingMicPicker = true;
        try
        {
            _micPickerDevices = MicrophoneRouting.InputDevices().ToList();
            MicPickerBox.Items.Clear();
            var defaultName = MicrophoneRouting.DefaultInputName();
            MicPickerBox.Items.Add(defaultName is null ? "System default" : $"{defaultName} (default)");
            foreach (var device in _micPickerDevices) MicPickerBox.Items.Add(device.Name);
            var picked = AppPreferences.Shared.PickedMicrophoneId;
            var index = _micPickerDevices.FindIndex(d => d.Id == picked);
            MicPickerBox.SelectedIndex = index < 0 ? 0 : index + 1;
        }
        finally
        {
            _fillingMicPicker = false;
        }
    }

    /// <summary>Follows a headset connecting while Settings is open (macOS AudioRouteObserver).</summary>
    private void StartAudioRouteWatcher()
    {
        if (_audioRouteWatcher is not null) return;
        try
        {
            _audioRouteWatcher = new MicrophoneRouteWatcher(() =>
            {
                // A connecting headset reports several changes in a row: refresh once.
                if (Interlocked.Exchange(ref _audioRouteRefreshPending, 1) != 0) return;
                _ = Task.Delay(400).ContinueWith(_ => DispatcherQueue.TryEnqueue(() =>
                {
                    Interlocked.Exchange(ref _audioRouteRefreshPending, 0);
                    FillMicPicker();
                    RefreshAudioRouteLabels();
                }));
            }, includesOutput: true);
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"Audio route tracking unavailable in Settings: {ex.Message}");
        }
    }

    /// <summary>The "using the built-in mic" note and the headphones line.</summary>
    private void RefreshAudioRouteLabels()
    {
        var recordingId = MicrophoneRouting.RecordingInsteadId();
        MicRecordingNote.Visibility = AudioRouteSummaryPolicy.RecordsAnotherMicrophone(AppPreferences.Shared.PickedMicrophoneId, recordingId)
            ? Visibility.Visible : Visibility.Collapsed;

        bool headphones = MicrophoneRouting.DefaultOutputIsHeadphones();
        HeadphonesConnectedText.Visibility = headphones ? Visibility.Visible : Visibility.Collapsed;
        HeadphonesAdviceText.Visibility = headphones ? Visibility.Collapsed : Visibility.Visible;
    }

    private void MicPickerBox_DropDownOpened(object? sender, object e)
    {
        if (MicPickerBox.Items.Count != _micPickerDevices.Count + 1) FillMicPicker();
    }

    private void MicPickerBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_fillingMicPicker || MicPickerBox.SelectedIndex < 0) return;
        var index = MicPickerBox.SelectedIndex;
        AppPreferences.Shared.PickedMicrophoneId = index == 0 ? null : _micPickerDevices[index - 1].Id;
        if (_micTest is not null)
        {
            StopMicTest();
            MicTestButton_Click(MicTestButton, new RoutedEventArgs());
        }
    }

    /// <summary>
    /// Plays three short tones and listens to the playback device the way a
    /// meeting hears the other side (macOS SpeakerTestMeter), so a wrong output
    /// device shows before the call instead of during it.
    /// </summary>
    private void SpeakerTestButton_Click(object sender, RoutedEventArgs e)
    {
        if (_speakerTest is not null || App.Current?.IsMicrophoneCapturing == true) return;
        try
        {
            var meter = new uniffi.meeting_flow_core.SpeechLevelMeter();
            var capture = new NAudio.Wave.WasapiLoopbackCapture();
            var format = capture.WaveFormat;
            capture.DataAvailable += (_, args) =>
            {
                var (rms, seconds) = ChannelZeroRms(args.Buffer, args.BytesRecorded, format);
                var reading = meter.Push(rms, seconds);
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_speakerTest is null) return;
                    SpeakerTestLevel.Value = reading.level;
                    if (reading.isSpeech) _speakerTestHeard = true;
                });
            };
            _speakerTest = capture;
            _speakerTestHeard = false;
            capture.StartRecording();

            // Three short tones: 0.35 s each, 0.65 s apart.
            static NAudio.Wave.ISampleProvider Beep(int delayMs) =>
                new NAudio.Wave.SampleProviders.OffsetSampleProvider(new NAudio.Wave.SampleProviders.SignalGenerator(48000, 1)
                {
                    Frequency = 880,
                    Gain = 0.25,
                    Type = NAudio.Wave.SampleProviders.SignalGeneratorType.Sin,
                })
                {
                    DelayBy = TimeSpan.FromMilliseconds(delayMs),
                    Take = TimeSpan.FromMilliseconds(350),
                };
            var beeps = new NAudio.Wave.SampleProviders.ConcatenatingSampleProvider(new[] { Beep(400), Beep(650), Beep(650) });
            _speakerTone = new NAudio.Wave.WasapiOut();
            _speakerTone.Init(new NAudio.Wave.SampleProviders.SampleToWaveProvider(beeps));
            _speakerTone.Play();

            SpeakerTestLabel.Visibility = Visibility.Collapsed;
            SpeakerTestPanel.Visibility = Visibility.Visible;
            SpeakerTestButton.Visibility = Visibility.Collapsed;

            _speakerTestTimer = DispatcherQueue.CreateTimer();
            _speakerTestTimer.Interval = TimeSpan.FromSeconds(3.6);
            _speakerTestTimer.IsRepeating = false;
            _speakerTestTimer.Tick += (_, _) =>
            {
                var heard = _speakerTestHeard;
                StopSpeakerTest();
                ShowSpeakerTestResult(heard ? "Heard it" : "Nothing came through", heard ? "StatusSuccess" : "StatusWarning");
            };
            _speakerTestTimer.Start();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Speaker test failed: {ex.Message}");
            StopSpeakerTest();
            ShowSpeakerTestResult("Couldn't open the speaker audio", "StatusWarning");
        }
    }

    private void ShowSpeakerTestResult(string text, string brushKey)
    {
        SpeakerTestLabel.Text = text;
        SpeakerTestLabel.Foreground = SafeBrush(brushKey);
        SpeakerTestLabel.Visibility = Visibility.Visible;
    }

    private void StopSpeakerTest()
    {
        _speakerTestTimer?.Stop();
        _speakerTestTimer = null;
        var tone = _speakerTone;
        _speakerTone = null;
        if (tone is not null)
        {
            try { tone.Stop(); } catch { }
            tone.Dispose();
        }
        var capture = _speakerTest;
        _speakerTest = null;
        if (capture is not null)
        {
            try { capture.StopRecording(); } catch { }
            capture.Dispose();
        }
        SpeakerTestLevel.Value = 0;
        SpeakerTestPanel.Visibility = Visibility.Collapsed;
        SpeakerTestButton.Visibility = Visibility.Visible;
    }

    /// <summary>A themed brush that never throws when the key is missing.</summary>
    private static Brush SafeBrush(string key)
    {
        if (Application.Current.Resources.TryGetValue(key, out var value) && value is Brush brush) return brush;
        return new SolidColorBrush(Microsoft.UI.Colors.Gray);
    }

    private void StopMicTest()
    {
        _micTestTimer?.Stop();
        _micTestTimer = null;
        var capture = _micTest;
        _micTest = null;
        if (capture is not null)
        {
            try { capture.StopRecording(); } catch { }
            capture.Dispose();
        }
        MicTestLevel.Value = 0;
        MicTestPanel.Visibility = Visibility.Collapsed;
        MicTestButton.Visibility = Visibility.Visible;
    }
}
