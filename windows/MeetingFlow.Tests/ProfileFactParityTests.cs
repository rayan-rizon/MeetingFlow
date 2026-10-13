using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.Tests;

public class ProfileFactParityTests
{
    [Theory]
    [InlineData("I reduced latency by 50%.", "What was the impact?", "Reduced latency by 30%.", "", true)]
    [InlineData("I reduced latency by 30.00%.", "What was the impact?", "Reduced latency by 30%.", "", false)]
    [InlineData("I made it 4x faster.", "Tell me about your work", "", "Made it 2x faster.", true)]
    [InlineData("It took five years and 20 ms.", "What were the results?", "5 years and 20 milliseconds.", "", false)]
    [InlineData("It took six years.", "What were the results?", "5 years.", "", true)]
    [InlineData("It was much faster.", "Quantify the result", "30% faster.", "", true)]
    [InlineData("It was much faster.", "What were the results?", "Software engineer.", "", false)]
    public void ExactProfileMetricGuardMatchesMacPolicy(string response, string question, string resume, string context, bool conflict) =>
        Assert.Equal(conflict, MeetingFlowCoreMethods.HasProfileFactConflict(response, question, resume, context));
}
