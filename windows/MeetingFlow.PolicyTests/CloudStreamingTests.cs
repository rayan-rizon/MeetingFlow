using MeetingFlow.WinUI.Services;
using Xunit;
namespace MeetingFlow.PolicyTests;
public class CloudStreamingTests {
 [Fact] public void ResumeSkipsDigitalSilenceButPreservesSoftOnsetAndLaterPauses() {
  float[] speech = [.0001f, -.0001f, 0, .1f, 0, 0];
  float[] audio = [..new float[24_000], ..speech];
  float[] expected = [..new float[4_800], ..speech];
  Assert.Equal(expected, RecentSampleBuffer.ResumeAudio(audio));
  Assert.Equal(speech, RecentSampleBuffer.ResumeAudio(speech));
  Assert.Empty(RecentSampleBuffer.ResumeAudio([]));
  Assert.Equal(4_800, RecentSampleBuffer.ResumeAudio(new float[24_000]).Length);
 }

 [Theory]
 [InlineData("nova_3", "&engine=nova3")]
 [InlineData("soniox", "&engine=soniox&diarization=1")]
 [InlineData("deepgram_flux", "")]
 public void RelaySelectsTheProviderThatParsesItsFrames(string engine, string query) => Assert.Equal(query, DeepgramFluxProtocol.EngineQuery(engine));
 [Fact] public void SplitRemoteSegmentsDoNotCreateAnotherMicrophoneTurn() {
  string[] parts = ["Can you explain a process and a thread?", "Please give one simple example."];
  Assert.True(TranscriptSegmentReconciliation.MatchesCombined(string.Join(" ", parts), parts));
  Assert.False(TranscriptSegmentReconciliation.MatchesCombined("No, a process and thread are not the same.", parts));
  Assert.False(TranscriptSegmentReconciliation.MatchesCombined("Yes please", ["Yes", "please"]));
 }
 [Fact] public void NovaInterimsRenderAndEmptySpeechFinalFlushesAllStableWordsOnce() {
  var parser = new NovaTranscriptAssembler();
  string Frame(string text, bool final, bool end) => System.Text.Json.JsonSerializer.Serialize(new { type = "Results", is_final = final, speech_final = end, channel = new { alternatives = new[] { new { transcript = text, confidence = .97 } } } });
  Assert.Equal(DeepgramFluxEventType.Draft, parser.Parse(Frame("Can you explain", false, false))!.Type);
  parser.Parse(Frame("Can you explain", true, false));
  Assert.Equal("Can you explain a process and a thread?", parser.Parse(Frame("a process and a thread?", false, false))!.Text);
  parser.Parse(Frame("a process and a thread?", true, false));
  var ended = parser.Parse(Frame("", true, true));
  Assert.Equal(DeepgramFluxEventType.TurnEnded, ended!.Type);
  Assert.Equal("Can you explain a process and a thread?", ended.Text);
  Assert.Null(parser.Parse("{\"type\":\"UtteranceEnd\"}"));
 }
 [Fact] public void ResetDropsEarlierMeetingWords() {
  var parser = new NovaTranscriptAssembler();
  parser.Parse("{\"type\":\"Results\",\"is_final\":true,\"channel\":{\"alternatives\":[{\"transcript\":\"Earlier meeting\"}]}}");
  parser.Reset(); Assert.Null(parser.Parse("{\"type\":\"UtteranceEnd\"}"));
 }
}
