using System;
using System.Numerics;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;

namespace MeetingFlow.WinUI.Views;

public sealed partial class SettingsWindow
{
    private bool IsKeyPoints(string format) => format == "Talking points";

    private void AnswerFormat_Checked(object sender, RoutedEventArgs e)
    {
        if (sender is RadioButton { Tag: string choice } && ViewModel.SelectedAnswerFormat != choice)
            ViewModel.SelectedAnswerFormat = choice;
    }

    private void AnimateAnswerFormatSelection(bool animate = true)
    {
        if (AnswerFormatSelection is null) return;
        ElementCompositionPreview.SetIsTranslationEnabled(AnswerFormatSelection, true);
        var visual = ElementCompositionPreview.GetElementVisual(AnswerFormatSelection);
        // Track items are 110px wide with 2px spacing -> thumb x = 0 or 112.
        var target = new Vector3(IsKeyPoints(ViewModel.AnswerFormat) ? 112f : 0f, 0f, 0f);
        if (!animate || AnimationHelper.ReducedMotion)
        {
            visual.Properties.StopAnimation("Translation");
            visual.Properties.InsertVector3("Translation", target);
            return;
        }
        var spring = visual.Compositor.CreateSpringVector3Animation();
        spring.FinalValue = target;
        spring.DampingRatio = 1f;
        // WinUI Spring Period is oscillation period (2π/ω), NOT total duration (~4.2× period to settle).
        // 32ms settles critically damped in ~135ms, matching Emil's <=200ms responsive tab curve.
        spring.Period = TimeSpan.FromMilliseconds(32);
        visual.Properties.StartAnimation("Translation", spring);
    }
}
