using MeetingFlow.WinUI.Models;
using Xunit;
namespace MeetingFlow.Tests;
public sealed class ReportCategoryGroupingTests
{
    [Fact] public void AliasesAndUnknownIntentLabelsCannotDuplicateVisibleCategoryBars()
    {
        var report = new MeetingReportModel { CategoryBreakdown = new() { ["technical"] = 1, ["Technical"] = 2, ["Quick Reply"] = 1, ["General"] = 2 } };
        Assert.Equal(2, report.SortedCategories.Count);
        Assert.All(report.SortedCategories, category => Assert.Equal(3, category.Count));
        Assert.Equal(1, report.CategoryFraction(3));
    }
}
