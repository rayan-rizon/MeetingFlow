using System;
using System.Collections.Generic;
using System.Linq;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;

namespace MeetingFlow.WinUI.Views;

// Settings › Shortcuts (macOS ShortcutsSettingsContent + ShortcutRecorderRow).
//
//  - A master switch: off, Meeting Flow registers no global key, so it can never take one from another app.
//  - Every built-in shortcut, grouped by when it works. Click its keys, press the ones you want. Esc cancels,
//    Delete puts the default back. A key Windows or another shortcut already uses is refused, with the reason.
//  - "Your shortcuts": a name, a prompt and a key. Pressing it in a meeting sends the prompt as a note — it steers
//    the answer on screen, or is asked as a new question.
//
// Everything comes from ShortcutCatalog (the list the Ctrl+Alt+/ cheat sheet draws) and ShortcutBindingStore, so
// Settings, the cheat sheet and the registrations cannot disagree. The section is built here rather than in XAML:
// its rows change with every key the user records.
public sealed partial class SettingsWindow
{
    private const string NewShortcutId = "new";

    private string? _recordingId;
    private string? _editingId;
    private string _draftName = "";
    private string _draftPrompt = "";
    private bool _rebuildingShortcuts;
    private TextBlock? _recordingLabel;
    private readonly Dictionary<string, string> _shortcutErrors = [];
    private readonly Dictionary<string, Button> _keyCaps = [];
    private readonly Dictionary<string, string> _shortcutAvailability = [];

    private void InitializeShortcuts()
    {
        ShortcutBindingStore.Current.Changed += OnShortcutBindingsChanged;
        Closed += (_, _) =>
        {
            ShortcutBindingStore.Current.Changed -= OnShortcutBindingsChanged;
            if (_recordingId is not null) App.Current?.SetShortcutRecording(false);
            _recordingId = null;
        };
        CheckShortcutConflicts();
    }

    private void OnShortcutBindingsChanged() => DispatcherQueue.TryEnqueue(CheckShortcutConflicts);

    private void CheckShortcutConflicts()
    {
        _shortcutAvailability.Clear();
        if (ShortcutBindingStore.Current.IsEnabled && _recordingId is null)
            foreach (var entry in ShortcutCatalog.All)
                CheckShortcutEntry(entry);
        RebuildShortcuts();
    }

    private void CheckShortcutEntry(ShortcutEntry entry)
    {
        foreach (var key in entry.VirtualKeys)
        {
            var chord = new ShortcutChord(entry.Modifiers, key);
            if (App.Current?.CheckShortcutAvailability(chord) is not { } reason) continue;
            _shortcutAvailability[entry.Id] = $"{chord.Label} · {reason}";
            return;
        }
    }

    // ── Brushes ──────────────────────────────────────────────

    private Brush ShortcutBrush(string key, Color fallback) =>
        RootGrid.Resources.TryGetValue(key, out var found) && found is Brush brush ? brush : new SolidColorBrush(fallback);

    private Brush Primary => ShortcutBrush("TextPrimary", Color.FromArgb(255, 0xF5, 0xF5, 0xF7));
    private Brush Muted => ShortcutBrush("TextMuted", Color.FromArgb(0xA6, 255, 255, 255));
    private SolidColorBrush White(byte alpha) => RootGrid?.ActualTheme == ElementTheme.Light
        ? new(Color.FromArgb(alpha, 17, 24, 39))
        : new(Color.FromArgb(alpha, 255, 255, 255));
    private static readonly Color Orange = Color.FromArgb(255, 0xFF, 0x55, 0x00);

    // ── Build ────────────────────────────────────────────────

    private void RebuildShortcuts()
    {
        _rebuildingShortcuts = true;
        try
        {
            ShortcutsHost.Children.Clear();
            _keyCaps.Clear();
            _recordingLabel = null;
            var store = ShortcutBindingStore.Current;

            ShortcutsHost.Children.Add(BuildMasterCard(store));
            var presetCard = BuildPresetCard();
            presetCard.Opacity = store.IsEnabled ? 1 : 0.4;
            presetCard.IsHitTestVisible = store.IsEnabled;
            ShortcutsHost.Children.Add(presetCard);

            var body = new StackPanel { Spacing = 16 };
            var check = new Button { Content = "Check for conflicts", IsEnabled = store.IsEnabled && _recordingId is null };
            check.Click += (_, _) => CheckShortcutConflicts();
            body.Children.Add(check);
            body.Children.Add(BuildHintRow(store));
            foreach (var group in ShortcutCatalog.Groups(includeUnbound: true))
                body.Children.Add(BuildGroup(group));
            body.Children.Add(BuildCustomSection());
            // Off, nothing here does anything: say so by dimming it, and stop it taking clicks.
            body.Opacity = store.IsEnabled ? 1 : 0.4;
            body.IsHitTestVisible = store.IsEnabled;
            ShortcutsHost.Children.Add(body);

            // A refused key keeps recording, so the second try is one key press, not two clicks.
            if (_recordingId is not null && _keyCaps.TryGetValue(_recordingId, out var cap))
                cap.Focus(FocusState.Programmatic);
        }
        finally { _rebuildingShortcuts = false; }
    }

    private FrameworkElement BuildMasterCard(ShortcutBindingStore store)
    {
        var toggle = new ToggleSwitch { IsOn = store.IsEnabled, OnContent = "", OffContent = "", MinWidth = 0, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(toggle, "Global shortcuts");
        toggle.Toggled += (_, _) =>
        {
            if (!_rebuildingShortcuts) ShortcutBindingStore.Current.SetEnabled(toggle.IsOn);
        };

        var text = new StackPanel { Spacing = 2 };
        text.Children.Add(new TextBlock { Text = "Global shortcuts", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Primary });
        text.Children.Add(new TextBlock
        {
            Text = store.IsEnabled
                ? "Shortcuts work even when another app is focused."
                : "Off — Meeting Flow claims no keys. Use the buttons and the tray icon.",
            FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = Muted,
        });

        var grid = new Grid { ColumnSpacing = 16 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(text);
        Grid.SetColumn(toggle, 1);
        grid.Children.Add(toggle);

        return new Border
        {
            Child = grid, CornerRadius = new CornerRadius(12), Padding = new Thickness(14, 12, 14, 12),
            Background = White(0x0D), BorderBrush = White(0x14), BorderThickness = new Thickness(1),
        };
    }

    /// <summary>Keys a preset could not set, because one of the user's own shortcuts has them.</summary>
    private IReadOnlyList<string> _presetConflicts = [];

    /// <summary>One click from Ctrl+Alt chords to function keys and back (macOS presetCard). "Custom" once a key is changed by hand.</summary>
    private FrameworkElement BuildPresetCard()
    {
        var current = ShortcutPresets.Current();
        var picker = new Controls.RoundedComboBox { MinWidth = 170, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(picker, "Key style");
        foreach (var preset in Enum.GetValues<ShortcutPreset>())
            picker.Items.Add(new ComboBoxItem { Content = ShortcutPresets.Title(preset), Tag = preset });
        if (current is null) picker.Items.Add(new ComboBoxItem { Content = "Custom", IsEnabled = false });
        picker.SelectedIndex = current is { } selected ? (int)selected : picker.Items.Count - 1;
        picker.SelectionChanged += (_, _) =>
        {
            if (_rebuildingShortcuts || picker.SelectedItem is not ComboBoxItem { Tag: ShortcutPreset preset }) return;
            _presetConflicts = ShortcutPresets.Apply(preset);
        };

        var text = new StackPanel { Spacing = 2 };
        text.Children.Add(new TextBlock { Text = "Key style", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Primary });
        text.Children.Add(new TextBlock
        {
            Text = current is { } matched ? ShortcutPresets.Detail(matched) : "You have changed some keys yourself.",
            FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = Muted,
        });
        if (_presetConflicts.Count > 0)
        {
            var names = string.Join(", ", _presetConflicts.Select(id => ShortcutCatalog.All.FirstOrDefault(e => e.Id == id)?.Title ?? id));
            text.Children.Add(new TextBlock
            {
                Text = $"Kept the default for {names}: one of your shortcuts uses that key.",
                FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = new SolidColorBrush(Color.FromArgb(255, 0xFF, 0xB0, 0x20)),
            });
        }

        var grid = new Grid { ColumnSpacing = 16 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(text);
        Grid.SetColumn(picker, 1);
        grid.Children.Add(picker);

        return new Border
        {
            Child = grid, CornerRadius = new CornerRadius(12), Padding = new Thickness(14, 12, 14, 12),
            Background = White(0x0D), BorderBrush = White(0x14), BorderThickness = new Thickness(1),
        };
    }

    private FrameworkElement BuildHintRow(ShortcutBindingStore store)
    {
        var grid = new Grid { ColumnSpacing = 8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(new TextBlock
        {
            Text = "Click a key to change it. Esc cancels; Delete restores the default.",
            FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = Muted, VerticalAlignment = VerticalAlignment.Center,
        });
        if (store.HasAnyOverride)
        {
            var restore = PillButton("Restore defaults", "");
            restore.Click += (_, _) => ShortcutBindingStore.Current.ResetAll();
            AutomationProperties.SetHelpText(restore, "Puts every built-in shortcut back to its default key");
            Grid.SetColumn(restore, 1);
            grid.Children.Add(restore);
        }
        return grid;
    }

    private FrameworkElement BuildGroup(ShortcutGroup group)
    {
        var panel = new StackPanel { Spacing = 2 };
        var heading = new StackPanel { Spacing = 2, Margin = new Thickness(8, 0, 0, 4) };
        heading.Children.Add(new TextBlock { Text = group.Title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Primary });
        heading.Children.Add(new TextBlock { Text = group.Caption, FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = Muted });
        panel.Children.Add(heading);
        foreach (var entry in group.Entries.Where(entry => !entry.IsCustom))
            panel.Children.Add(BuildRow(entry));
        return panel;
    }

    // ── One shortcut ─────────────────────────────────────────

    private FrameworkElement BuildRow(ShortcutEntry entry)
    {
        var store = ShortcutBindingStore.Current;
        var recording = _recordingId == entry.Id;

        var grid = new Grid { ColumnSpacing = 10, MinHeight = 34 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        grid.Children.Add(IconTile(GlyphFor(entry)));

        var title = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        title.Children.Add(new TextBlock { Text = entry.Title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.Medium, TextWrapping = TextWrapping.Wrap, Foreground = Primary });
        if (entry.IsCustom && store.Find(entry.Id) is { } custom)
            title.Children.Add(new TextBlock { Text = custom.Prompt, FontSize = 11.5, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = Muted });
        Grid.SetColumn(title, 1);
        grid.Children.Add(title);

        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        if (entry.IsCustom)
        {
            right.Children.Add(IconButton("", $"Edit {entry.Title}", () => BeginEditing(entry.Id)));
            right.Children.Add(IconButton("", $"Delete {entry.Title}", () => DeleteCustom(entry.Id)));
        }
        else if (store.IsCustomized(entry.Id) && !recording)
        {
            right.Children.Add(IconButton("", $"Reset {entry.Title} to {entry.Default?.Label ?? "default"}", () =>
            {
                _shortcutErrors.Remove(entry.Id);
                ShortcutBindingStore.Current.Reset(entry.Id);
            }));
        }

        if (entry.Rebindable || entry.IsCustom)
            right.Children.Add(BuildKeyCap(entry, recording));
        else
            right.Children.Add(new Border { Opacity = 0.7, Child = KeyCaps(entry.Keys) });
        Grid.SetColumn(right, 2);
        grid.Children.Add(right);

        var row = new StackPanel { Spacing = 3, Margin = new Thickness(0, 0, 0, 2) };
        row.Children.Add(grid);
        AddShortcutStatus(row, entry);
        return row;
    }

    private void AddShortcutStatus(StackPanel row, ShortcutEntry entry)
    {
        var problem = _shortcutErrors.GetValueOrDefault(entry.Id) ?? _shortcutAvailability.GetValueOrDefault(entry.Id);
        var overlap = ShortcutBindingStore.Current.IsEnabled ? KnownShortcutOverlap(entry) : null;
        if ((problem ?? overlap) is not { } detail) return;

        var message = new TextBlock
        {
            Text = detail, FontSize = 11, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(34, 0, 0, 0),
            Foreground = problem is null ? Muted : new SolidColorBrush(Orange),
        };
        AutomationProperties.SetLiveSetting(message, AutomationLiveSetting.Polite);
        row.Children.Add(message);
    }

    private static string? KnownShortcutOverlap(ShortcutEntry entry) => entry.Label switch
    {
        "Ctrl+K" => "Some apps use this for search or inserting a link.",
        "Ctrl+J" => "Some browsers use this to open downloads.",
        "Alt+Enter" => "Some apps use this to open properties.",
        _ => null,
    };

    private Button BuildKeyCap(ShortcutEntry entry, bool recording)
    {
        FrameworkElement content;
        if (recording)
        {
            _recordingLabel = new TextBlock { Text = "Press keys…", FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(Orange) };
            content = new Border
            {
                Child = _recordingLabel, CornerRadius = new CornerRadius(5), Padding = new Thickness(9, 3, 9, 3),
                Background = new SolidColorBrush(Color.FromArgb(0x1A, 0xFF, 0x55, 0x00)),
                BorderBrush = new SolidColorBrush(Orange), BorderThickness = new Thickness(1),
            };
        }
        else if (entry.HasKey)
        {
            content = KeyCaps(entry.Keys);
        }
        else
        {
            content = new Border
            {
                CornerRadius = new CornerRadius(5), Padding = new Thickness(9, 3, 9, 3),
                BorderBrush = White(0x38), BorderThickness = new Thickness(1),
                Child = new TextBlock { Text = "Set key", FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Muted },
            };
        }

        var cap = new Button
        {
            Content = content, Padding = new Thickness(0), MinWidth = 0, MinHeight = 0, BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), IsTabStop = true,
        };
        AutomationProperties.SetName(cap, $"{entry.Title} shortcut, {(entry.HasKey ? entry.Label : "no key set")}");
        AutomationProperties.SetHelpText(cap, "Click, then press the keys you want");
        ToolTipService.SetToolTip(cap, recording
            ? $"Esc cancels · Delete {(entry.Default is null ? "clears the key" : $"restores {entry.Default.Label}")}"
            : "Click, then press the keys you want");

        cap.Click += (_, _) =>
        {
            if (_recordingId == entry.Id) StopRecording();
            else StartRecording(entry.Id);
        };
        cap.PreviewKeyDown += (_, e) => OnRecordKeyDown(entry, e);
        cap.PreviewKeyUp += (_, e) => { if (_recordingId == entry.Id) e.Handled = true; };
        cap.LostFocus += (_, _) =>
        {
            // The rebuild after a refused key moves focus on purpose; only a real click away cancels.
            if (!_rebuildingShortcuts && _recordingId == entry.Id) StopRecording();
        };
        _keyCaps[entry.Id] = cap;
        return cap;
    }

    // ── Recording ────────────────────────────────────────────

    private void StartRecording(string id)
    {
        _shortcutErrors.Remove(id);
        _recordingId = id;
        // A registered combination is taken by Windows before any window sees it, so release them all first.
        App.Current?.SetShortcutRecording(true);
        RebuildShortcuts();
    }

    private void StopRecording()
    {
        if (_recordingId is null) return;
        _recordingId = null;
        App.Current?.SetShortcutRecording(false);
        RebuildShortcuts();
    }

    private static uint HeldModifiers()
    {
        static bool Down(VirtualKey key) =>
            InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);
        uint mods = 0;
        if (Down(VirtualKey.Control)) mods |= ShortcutChord.Ctrl;
        if (Down(VirtualKey.Menu)) mods |= ShortcutChord.Alt;
        if (Down(VirtualKey.Shift)) mods |= ShortcutChord.Shift;
        if (Down(VirtualKey.LeftWindows) || Down(VirtualKey.RightWindows)) mods |= ShortcutChord.Win;
        return mods;
    }

    private void OnRecordKeyDown(ShortcutEntry entry, KeyRoutedEventArgs e)
    {
        if (_recordingId != entry.Id) return;
        e.Handled = true;

        var vk = (uint)e.Key;
        var mods = HeldModifiers();

        // Modifiers alone are never the key; show what is held so the press is seen to land.
        if (KeyNames.IsModifier(vk))
        {
            if (_recordingLabel is not null)
            {
                var held = new ShortcutChord(mods, 0).Keys.SkipLast(1).ToArray();
                _recordingLabel.Text = held.Length == 0 ? "Press keys…" : string.Join("+", held) + "+ …";
            }
            return;
        }

        if (mods == 0 && e.Key == VirtualKey.Escape) { StopRecording(); return; }
        if (mods == 0 && e.Key is VirtualKey.Delete or VirtualKey.Back)
        {
            _shortcutErrors.Remove(entry.Id);
            if (entry.IsCustom) ShortcutBindingStore.Current.SetCustomChord(entry.Id, null);
            else ShortcutBindingStore.Current.Reset(entry.Id);
            StopRecording();
            return;
        }

        var chord = new ShortcutChord(mods, vk);
        var error = RecordedShortcutError(entry, chord);
        if (error is null)
        {
            ShortcutCatalog.TrySetChord(entry.Id, chord);
            _shortcutErrors.Remove(entry.Id);
            StopRecording();
            return;
        }
        // Stay in recording so a second try is one key press, not two clicks.
        _shortcutErrors[entry.Id] = error;
        RebuildShortcuts();
    }

    private static string? RecordedShortcutError(ShortcutEntry entry, ShortcutChord chord) =>
        ShortcutCatalog.Validate(entry.Id, chord)?.Message ?? App.Current?.CheckShortcutAvailability(chord);

    // ── Your shortcuts ───────────────────────────────────────

    private static readonly (string Name, string Prompt)[] Starters =
    [
        ("Shorter", "Make it shorter and keep only the key point."),
        ("Add an example", "Add one concrete example I can say aloud."),
        ("Simpler", "Say it in simpler words for someone who is not technical."),
        ("Clarify", "One question to clarify what they just asked."),
    ];

    private FrameworkElement BuildCustomSection()
    {
        var store = ShortcutBindingStore.Current;
        var custom = ShortcutCatalog.EntriesIn(ShortcutScope.Meeting, includeUnbound: true).Where(entry => entry.IsCustom).ToList();
        var isFull = custom.Count >= ShortcutBindingStore.MaxCustom;

        var panel = new StackPanel { Spacing = 4 };

        var header = new Grid { ColumnSpacing = 12, Margin = new Thickness(8, 0, 0, 2) };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var heading = new StackPanel { Spacing = 2 };
        heading.Children.Add(new TextBlock { Text = "Your shortcuts", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Primary });
        heading.Children.Add(new TextBlock
        {
            Text = "Give a key to something you ask often. It runs on the answer on screen — or asks it as a new question — and works only during a meeting. Uses credits like any request.",
            FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = Muted,
        });
        header.Children.Add(heading);
        var add = PillButton("New", "");
        add.IsEnabled = !isFull && _editingId != NewShortcutId;
        ToolTipService.SetToolTip(add, isFull ? $"You can have up to {ShortcutBindingStore.MaxCustom} shortcuts" : "Create a shortcut");
        AutomationProperties.SetName(add, "New shortcut");
        add.Click += (_, _) => BeginEditing(NewShortcutId);
        Grid.SetColumn(add, 1);
        header.Children.Add(add);
        panel.Children.Add(header);

        if (_editingId == NewShortcutId) panel.Children.Add(BuildEditor(null));

        foreach (var entry in custom)
            panel.Children.Add(_editingId == entry.Id ? BuildEditor(entry.Id) : BuildRow(entry));

        if (custom.Count == 0 && _editingId != NewShortcutId)
            panel.Children.Add(new TextBlock
            {
                Text = "None yet. Tap New — “Shorter” and “Add an example” are one click away.",
                FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = Muted, Margin = new Thickness(8, 4, 0, 4),
            });
        return panel;
    }

    private void BeginEditing(string id)
    {
        _editingId = id;
        if (id == NewShortcutId)
        {
            _draftName = "";
            _draftPrompt = "";
        }
        else if (ShortcutBindingStore.Current.Find(id) is { } existing)
        {
            _draftName = existing.Name;
            _draftPrompt = existing.Prompt;
        }
        RebuildShortcuts();
    }

    private void DeleteCustom(string id)
    {
        if (_recordingId == id) StopRecording();
        _shortcutErrors.Remove(id);
        ShortcutBindingStore.Current.Delete(id);
    }

    private FrameworkElement BuildEditor(string? shortcutId)
    {
        var stack = new StackPanel { Spacing = 10 };

        if (shortcutId is null)
        {
            var starters = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            foreach (var (name, prompt) in Starters)
            {
                var starter = PillButton(name, null);
                starter.Click += (_, _) =>
                {
                    _draftName = name;
                    _draftPrompt = prompt;
                    RebuildShortcuts();
                };
                starters.Children.Add(starter);
            }
            stack.Children.Add(new ScrollViewer
            {
                Content = starters, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
                VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, HorizontalScrollMode = ScrollMode.Auto,
            });
        }

        var nameBox = new TextBox
        {
            Text = _draftName, PlaceholderText = "Name", MaxLength = ShortcutBindingStore.MaxNameLength,
        };
        AutomationProperties.SetName(nameBox, "Name");
        stack.Children.Add(nameBox);

        var promptBox = new TextBox
        {
            Text = _draftPrompt, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 64, MaxHeight = 140,
            MaxLength = ShortcutBindingStore.MaxPromptLength,
            PlaceholderText = "What should the AI do? e.g. Make it half as long and add one number.",
        };
        AutomationProperties.SetName(promptBox, "Prompt");
        stack.Children.Add(promptBox);

        var counter = new TextBlock
        {
            Text = $"{_draftPrompt.Length}/{ShortcutBindingStore.MaxPromptLength}", FontSize = 10.5, FontFamily = new FontFamily("Consolas"),
            Foreground = Muted, HorizontalAlignment = HorizontalAlignment.Right,
        };
        stack.Children.Add(counter);

        var cancel = PillButton("Cancel", null);
        var save = PillButton("Save", null);
        save.IsEnabled = _draftPrompt.Trim().Length > 0;
        save.Background = new SolidColorBrush(Orange);
        save.Foreground = new SolidColorBrush(Microsoft.UI.Colors.White);

        nameBox.TextChanged += (_, _) => _draftName = nameBox.Text;
        promptBox.TextChanged += (_, _) =>
        {
            _draftPrompt = promptBox.Text;
            counter.Text = $"{_draftPrompt.Length}/{ShortcutBindingStore.MaxPromptLength}";
            save.IsEnabled = _draftPrompt.Trim().Length > 0;
        };
        cancel.Click += (_, _) =>
        {
            _editingId = null;
            RebuildShortcuts();
        };
        save.Click += (_, _) =>
        {
            var store = ShortcutBindingStore.Current;
            _editingId = null;
            var saved = shortcutId is null ? store.Add(_draftName, _draftPrompt) is not null : store.Update(shortcutId, _draftName, _draftPrompt);
            // The store raises Changed on success, which rebuilds; a refusal still has to close the editor.
            if (!saved) RebuildShortcuts();
        };

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
        if (shortcutId is null)
            buttons.Children.Add(new TextBlock { Text = "Then click Set key on its row.", FontSize = 11.5, Foreground = Muted, VerticalAlignment = VerticalAlignment.Center });
        buttons.Children.Add(cancel);
        buttons.Children.Add(save);
        stack.Children.Add(buttons);

        return new Border
        {
            Child = stack, CornerRadius = new CornerRadius(12), Padding = new Thickness(12),
            Background = White(0x0D), BorderBrush = White(0x1A), BorderThickness = new Thickness(1),
        };
    }

    // ── Small pieces ─────────────────────────────────────────

    private static string GlyphFor(ShortcutEntry entry)
    {
        if (entry.IsCustom) return "";
        return entry.Id switch
        {
            "toggle" or "toggleApp" => "",
            "startStop" => "",
            "capture" => "",
            "recapture" => "",
            "answerNow" => "",
            "copy" => "",
            "note" => "",
            "pause" => "",
            _ => "",
        };
    }

    private FrameworkElement IconTile(string glyph) => new Border
    {
        Width = 24, Height = 24, CornerRadius = new CornerRadius(7), Background = White(0x10), VerticalAlignment = VerticalAlignment.Center,
        Child = new FontIcon { Glyph = glyph, FontFamily = new FontFamily("Segoe Fluent Icons"), FontSize = 12, Foreground = Muted },
    };

    /// <summary>The key caps of one shortcut, drawn as in the cheat sheet.</summary>
    private FrameworkElement KeyCaps(IEnumerable<string> keys)
    {
        var caps = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        foreach (var key in keys)
            caps.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(5), Padding = new Thickness(7, 3, 7, 3), MinWidth = 22,
                Background = White(0x14), BorderBrush = White(0x33), BorderThickness = new Thickness(1),
                Child = new TextBlock
                {
                    Text = key, FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, FontFamily = new FontFamily("Consolas"),
                    Foreground = ShortcutBrush("TextSecondary", Color.FromArgb(0xD1, 255, 255, 255)), HorizontalAlignment = HorizontalAlignment.Center,
                },
            });
        AutomationProperties.SetName(caps, string.Join(" ", keys));
        return caps;
    }

    private Button PillButton(string text, string? glyph)
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        if (glyph is not null)
            content.Children.Add(new FontIcon { Glyph = glyph, FontFamily = new FontFamily("Segoe Fluent Icons"), FontSize = 11 });
        content.Children.Add(new TextBlock { Text = text, FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.Medium });
        return new Button
        {
            Content = content, CornerRadius = new CornerRadius(14), Padding = new Thickness(12, 5, 12, 5),
            Background = White(0x1F), BorderBrush = White(0x24), BorderThickness = new Thickness(1),
        };
    }

    private Button IconButton(string glyph, string name, Action onClick)
    {
        var button = new Button
        {
            Content = new FontIcon { Glyph = glyph, FontFamily = new FontFamily("Segoe Fluent Icons"), FontSize = 11, Foreground = Muted },
            Width = 26, Height = 26, Padding = new Thickness(0), CornerRadius = new CornerRadius(13),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
        };
        AutomationProperties.SetName(button, name);
        ToolTipService.SetToolTip(button, name);
        button.Click += (_, _) => onClick();
        return button;
    }
}
