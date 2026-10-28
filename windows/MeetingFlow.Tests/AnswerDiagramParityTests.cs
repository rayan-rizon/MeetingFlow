using System.Linq;
using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>Parity with macOS AnswerDiagramTests.</summary>
public sealed class AnswerDiagramParityTests
{
    private const string Answer = "I'd put a gateway in front of two services.\n\n```mermaid\nflowchart LR\n  C[Client] --> G[API Gateway]\n  G --> O[Orders] --> DB[(Postgres)]\n  G -.-> Q[Kafka]\n```";

    [Fact]
    public void ABlock_BecomesADiagramAndLeavesTheProse()
    {
        var split = MeetingFlowCoreMethods.SplitAnswerDiagram(Answer);
        Assert.Equal("I'd put a gateway in front of two services.", split.prose);
        Assert.NotNull(split.diagram);
        Assert.Equal(5, split.diagram!.nodes.Count);
        Assert.Equal(DiagramShape.Database, split.diagram.nodes.First(n => n.id == "DB").shape);
        Assert.True(MeetingFlowCoreMethods.SplitAnswerDiagram(Answer[..70]).drawing);
    }

    [Fact]
    public void ThePipeline_NeverTrimsOrRetriesBecauseOfTheBlock()
    {
        Assert.False(MeetingFlowCoreMethods.QualityIsLikelyCutOff(Answer, 6, false, false, true));
        Assert.EndsWith("G -.-> Q[Kafka]\n```", MeetingFlowCoreMethods.TruncateToLastCompleteSentence(Answer));
    }
}
