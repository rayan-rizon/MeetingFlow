using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class PlanBillingTransitionTests : IClassFixture<WindowsAppRuntimeFixture>
{
    [Fact]
    public void BillingSwitchPreservesCardsAndRestoresMonthlyPrice()
    {
        var monthly = PlanCardModel.Build(SubscriptionService.Shared, false);
        var annual = PlanCardModel.Build(SubscriptionService.Shared, true);
        Assert.Equal(monthly.Select(c => c.Id), annual.Select(c => c.Id));
        foreach (var card in monthly)
        {
            var price = card.PriceText;
            var current = card.IsCurrent;
            var counterpart = annual.Single(c => c.Id == card.Id);
            var notifications = new List<string?>();
            card.PropertyChanged += (_, e) => notifications.Add(e.PropertyName);
            card.UpdateBilling(counterpart);
            Assert.Equal(current, card.IsCurrent);
            if (card.Id == "free") Assert.Empty(notifications);
            else
            {
                Assert.NotEqual(price, card.PriceText);
                Assert.Contains("/yr billed annually", card.BillingDetailText);
                Assert.Contains(nameof(PlanCardModel.PriceText), notifications);
                Assert.Contains(nameof(PlanCardModel.ShowBillingDetail), notifications);
            }
            card.UpdateBilling(PlanCardModel.Build(SubscriptionService.Shared, false).Single(c => c.Id == card.Id));
            Assert.Equal(price, card.PriceText);
            Assert.Empty(card.BillingDetailText);
        }
    }
}
