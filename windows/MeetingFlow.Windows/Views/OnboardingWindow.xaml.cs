using System.Windows;
using MeetingFlow.Windows.ViewModels;

namespace MeetingFlow.Windows.Views;

public partial class OnboardingWindow : Window
{
    public OnboardingWindow(OnboardingViewModel viewModel)
    {
        InitializeComponent();
        viewModel.OnComplete += () => DialogResult = true;
        DataContext = viewModel;
    }
}
