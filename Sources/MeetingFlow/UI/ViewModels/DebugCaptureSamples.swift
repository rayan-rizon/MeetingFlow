#if DEBUG
import Foundation

/// Model responses in the exact shapes the capture prompts ask for, used by
/// `meetingflow://debug/seed-capture` to check the panel without a screenshot
/// or a billable request.
enum DebugCaptureSamples {
    static let codeReading = """
    KIND: code
    HEADLINE: Merge Intervals problem open in LeetCode
    POINTS:
    - Input is an array of [start, end] pairs
    - Overlapping intervals must be merged
    - 1 <= intervals.length <= 10^4
    SAY: I'd sort by start time, then sweep once and merge anything that overlaps the last kept interval.
    ASK: none
    WATCH: none
    TYPE: algorithm
    PROBLEM: Given an array of intervals, merge all overlapping intervals and return the non-overlapping intervals.
    LANGUAGE: Python
    CONSTRAINTS: 1 <= intervals.length <= 10^4, 0 <= start <= end <= 10^4
    EXAMPLES: [[1,3],[2,6],[8,10],[15,18]] -> [[1,6],[8,10],[15,18]] | [[1,4],[4,5]] -> [[1,5]]
    CODE:
    class Solution:
        def merge(self, intervals: List[List[int]]) -> List[List[int]]:
    """

    static let codeSolution = """
    APPROACH: Sort the intervals by start, then walk them once: extend the last merged interval when the next one overlaps, otherwise start a new one.
    TIME_COMPLEXITY: O(n log n)
    SPACE_COMPLEXITY: O(n)
    CHANGES: none
    CODE:
    ```python
    class Solution:
        def merge(self, intervals: List[List[int]]) -> List[List[int]]:
            intervals.sort(key=lambda pair: pair[0])
            merged = [intervals[0]]
            for start, end in intervals[1:]:
                if start <= merged[-1][1]:
                    # Touching ends count as overlapping.
                    merged[-1][1] = max(merged[-1][1], end)
                else:
                    merged.append([start, end])
            return merged
    ```
    TESTS:
    - Solution().merge([[1,3],[2,6],[8,10],[15,18]]) ==> [[1,6],[8,10],[15,18]]
    - Solution().merge([[1,4],[4,5]]) ==> [[1,5]]
    CHECKS:
    - Example 1: [[1,3],[2,6],[8,10],[15,18]] → [[1,6],[8,10],[15,18]] (expected [[1,6],[8,10],[15,18]]) ✓
    - Example 2: [[1,4],[4,5]] → [[1,5]] (expected [[1,5]]) ✓
    EDGE_CASES:
    - A single interval is returned as it is
    - Touching ends like [1,4],[4,5] merge because of <=
    - Unsorted input is handled by the sort
    EXPLANATION: Sorting puts every overlap next to each other.
    One pass then either extends the last interval or appends a new one.
    Each interval is visited once after the sort.
    """

    /// The sample solution with the classic bug (`<` where `<=` belongs). The
    /// model's own checks still say ✓, which is exactly the case running the
    /// examples exists to catch.
    static var codeWrongSolution: String {
        codeSolution.replacingOccurrences(of: "if start <= merged[-1][1]:", with: "if start < merged[-1][1]:")
    }

    static let codeNote = """
    - sort → [[1,3],[2,6],[8,10],[15,18]]
    - merged = [[1,3]]
    - [2,6]: 2 <= 3, extend → [[1,6]]
    - [8,10]: 8 > 6, append → [[1,6],[8,10]]
    - [15,18]: 15 > 10, append → [[1,6],[8,10],[15,18]]
    - returns [[1,6],[8,10],[15,18]] — matches
    """

    static let fixReading = """
    KIND: diagnostic
    HEADLINE: IndexError in sum_until on the last loop iteration
    POINTS:
    - IndexError: list index out of range at line 4
    - Loop runs to len(values) + 1
    SAY: The loop runs one step past the end of the list; the range bound is off by one.
    ASK: none
    WATCH: none
    TYPE: debugging
    PROBLEM: IndexError: list index out of range at line 4 in sum_until
    LANGUAGE: Python
    CONSTRAINTS: none
    EXAMPLES: sum_until([1, 2, 3]) -> 6
    CODE:
    def sum_until(values):
        total = 0
        for i in range(len(values) + 1):
            total += values[i]
        return total
    """

    static let fixSolution = """
    APPROACH: The loop's upper bound is one past the last index; iterate over the values directly so it cannot overrun.
    TIME_COMPLEXITY: O(n)
    SPACE_COMPLEXITY: O(1)
    CHANGES: Replaced range(len(values) + 1) with a direct loop over values, removing the out-of-range index on the final step.
    CODE:
    ```python
    def sum_until(values):
        total = 0
        for value in values:
            total += value
        return total
    ```
    CHECKS:
    - Example 1: sum_until([1, 2, 3]) → 6 (expected 6) ✓
    EDGE_CASES:
    - Empty list returns 0
    EXPLANATION: The old loop asked for values[3] on a list of length 3.
    Looping over the values removes the index entirely.
    """

    static let chartReading = """
    KIND: chart
    HEADLINE: Weekly signups fell 31% after the pricing change
    POINTS:
    - Signups 1,240 in week 12, 860 in week 14
    - Pricing change marked at week 13
    - Paid conversion rose from 3.1% to 4.4%
    - Lowest week: 812 (week 15)
    SAY: Signups dropped about 31% after the price change, but conversion to paid went up from 3.1% to 4.4%.
    ASK: Is revenue per new signup up enough to cover the 380 fewer signups a week?
    WATCH: Only five weeks after the change are shown
    """

    static let chartNote = """
    - Signups fell from 1,240 to 860 a week, but paid conversion rose to 4.4%.
    - Net paid signups went from about 38 to 38 a week — flat, not down.
    - I'd want two more weeks before calling it a loss.
    """

    static let diagramReading = """
    KIND: diagram
    HEADLINE: Checkout flow routes every order through Kafka
    POINTS:
    - API Gateway → Order Service: create order
    - Order Service → Kafka: order.created event
    - Kafka → Billing: charge the card
    - Billing → Postgres: write invoice
    - Order Service → Redis: idempotency key
    SAY: Billing is asynchronous here — the order is accepted before the card is charged.
    ASK: What does the customer see if Billing fails after the order is accepted?
    WATCH: No retry or dead-letter path is drawn for failed charges
    """

    static let diagramNote = """
    - No dead-letter queue: a failed charge has nowhere to go.
    - Redis holds the idempotency key, but nothing says how long it lives.
    - Postgres is written only by Billing; refunds have no path.
    """

    static let reportReading = """
    KIND: report
    HEADLINE: Q3 OKRs: two of three key results hit
    POINTS:
    - NPS 41 against a target of 45
    - Activation 62% against 60% target
    - Churn 2.1% against 2.5% ceiling
    SAY: We hit activation and churn, and missed NPS by 4 points.
    ASK: What drove the NPS miss — a segment, or the support backlog?
    WATCH: none
    """
}
#endif
