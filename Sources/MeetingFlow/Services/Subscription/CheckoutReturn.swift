import Foundation

/// Coming back from Stripe checkout through a `meetingflow://subscription/...` link.
enum CheckoutReturn {
    enum Outcome: Equatable {
        case subscriptionStarted
        case creditPackBought
        case cancelled
        case ignored
    }

    static func outcome(of url: URL) -> Outcome {
        let path = url.path
        if path.hasPrefix("/success") {
            let isPack = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.contains { $0.name == "purchase" && $0.value == "pack" } == true
            return isPack ? .creditPackBought : .subscriptionStarted
        }
        return path.hasPrefix("/cancel") ? .cancelled : .ignored
    }
}

/// What the app reads and refreshes while it waits for a purchase to show on the account.
@MainActor
protocol CheckoutAccount: AnyObject {
    var planId: String { get }
    var planName: String { get }
    var packCreditsAvailable: Double { get }
    /// Asks the server to reconcile with Stripe. `false` when it could not confirm.
    func syncSubscription() async -> Bool
    func refresh() async
}

extension SubscriptionService: CheckoutAccount {
    var planName: String { currentPlan?.name ?? planId.capitalized }
}

struct SubscriptionUpgrade: Equatable {
    let previousPlan: String
    let planName: String
}

/// Waits for a purchase to reach the account. The webhook that grants it is not instant, so the
/// app asks the server to reconcile and, failing that, polls — a bounded number of times, so a
/// webhook that never lands does not hold the app.
@MainActor
struct CheckoutCompletion {
    let account: any CheckoutAccount
    /// Seconds to wait between looks; replaceable so tests do not sleep.
    var wait: (Int) async -> Void = { seconds in try? await Task.sleep(for: .seconds(seconds)) }

    private static let subscriptionPollDelays = [2, 3, 4, 5]
    private static let creditPackPollDelays = [1, 2, 3, 4, 5]

    func completeSubscription() async -> SubscriptionUpgrade {
        let previousPlan = account.planId
        await wait(2)
        if await account.syncSubscription() {
            AppLogger.app.info("Subscription synced via edge function. New plan: \(account.planId)")
        } else {
            await pollForPlanChange(from: previousPlan)
        }
        return SubscriptionUpgrade(previousPlan: previousPlan, planName: account.planName)
    }

    private func pollForPlanChange(from previousPlan: String) async {
        AppLogger.app.info("Sync-subscription returned false, polling DB...")
        for (attempt, delay) in Self.subscriptionPollDelays.enumerated() {
            await wait(delay)
            await account.refresh()
            let newPlan = account.planId
            guard newPlan == previousPlan || newPlan == "free" else {
                AppLogger.app.info("Subscription updated to '\(newPlan)' on poll attempt \(attempt + 1)")
                return
            }
        }
    }

    /// A pack changes the balance, not the plan: poll until the webhook's grant shows. Returns the
    /// credits it added.
    func completeCreditPack() async -> Int {
        let before = account.packCreditsAvailable
        for delay in Self.creditPackPollDelays {
            await wait(delay)
            await account.refresh()
            if account.packCreditsAvailable > before { break }
        }
        return Int(max(0, account.packCreditsAvailable - before).rounded())
    }
}
