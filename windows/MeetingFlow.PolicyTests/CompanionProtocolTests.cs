using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>macOS CompanionProtocolTests parity: phone commands are signed, fresh and used once.</summary>
public sealed class CompanionProtocolTests
{
    private static readonly byte[] Key = Enumerable.Range(0, 32).Select(i => (byte)i).ToArray();

    private static string Envelope(object body, byte[] key, bool tamper = false)
    {
        var iv = Enumerable.Range(0, 16).Select(i => (byte)(200 - i)).ToArray();
        var ciphertext = CompanionCommandDecoder.KeystreamXor(JsonSerializer.SerializeToUtf8Bytes(body), key, iv);
        var tag = HMACSHA256.HashData(key, Encoding.UTF8.GetBytes(CompanionCommandDecoder.TagLabel).Concat(iv).Concat(ciphertext).ToArray());
        if (tamper) ciphertext[0] ^= 1;
        static string B64(byte[] b) => Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');
        return JsonSerializer.Serialize(new { type = "encrypted_command", iv = B64(iv), ciphertext = B64(ciphertext), tag = B64(tag) });
    }

    [Fact]
    public void SignedCommandsAreAcceptedOnce()
    {
        var decoder = new CompanionCommandDecoder();
        var now = DateTimeOffset.UtcNow;
        var refine = Envelope(new { id = "a1", sent = now.ToUnixTimeMilliseconds(), command = "refine", index = 2 }, Key);
        Assert.Equal(new CompanionCommand.Refine(2), decoder.Decode(refine, Key, now));
        Assert.Null(decoder.Decode(refine, Key, now));
    }

    [Fact]
    public void ForgedStaleOrTamperedCommandsAreRefused()
    {
        var decoder = new CompanionCommandDecoder();
        var now = DateTimeOffset.UtcNow;
        var sent = now.ToUnixTimeMilliseconds();
        Assert.Null(decoder.Decode(Envelope(new { id = "b1", sent, command = "answer_now" }, new byte[32]), Key, now));
        Assert.Null(decoder.Decode(Envelope(new { id = "b2", sent = sent - 120_000, command = "answer_now" }, Key), Key, now));
        Assert.Null(decoder.Decode(Envelope(new { id = "b3", sent, command = "answer_now" }, Key, tamper: true), Key, now));
        Assert.IsType<CompanionCommand.CaptureScreen>(decoder.Decode(Envelope(new { id = "b4", sent, command = "capture_screen" }, Key), Key, now));
        Assert.IsType<CompanionCommand.ReadStack>(decoder.Decode(Envelope(new { id = "b5", sent, command = "read_stack" }, Key), Key, now));
        Assert.Equal(new CompanionCommand.CaptureFollowUp(3), decoder.Decode(Envelope(new { id = "b6", sent, command = "capture_follow_up", index = 3 }, Key), Key, now));
        Assert.Null(decoder.Decode(Envelope(new { id = "b7", sent, command = "capture_follow_up", index = 7 }, Key), Key, now));
    }

    /// <summary>Produced by companion.html's own JavaScript with key bytes 0…31.</summary>
    [Fact]
    public void ACommandEncryptedByThePhonePageIsAccepted()
    {
        const string envelope = @"{""type"":""encrypted_command"",""iv"":""yMfGxcTDwsHAv769vLu6uQ"",""ciphertext"":""-ixFyFN96BG0keT53InnyBmxHUOuNwdhT3fWw9X56s_-qs0eD2OmNRWhI_gOQt5X8OtxuFzy2dMBjukEyrg"",""tag"":""6yADVZJrnZhwWnj2JrK-ppqDwKhOr6BO0x53ezm7eyE""}";
        var decoder = new CompanionCommandDecoder();
        Assert.Equal(new CompanionCommand.Refine(3), decoder.Decode(envelope, Key, DateTimeOffset.FromUnixTimeMilliseconds(1760745600000)));
    }

    [Fact]
    public void FramesArrivingSplitOrTogetherAreAllRead()
    {
        static List<byte> Masked(string text)
        {
            var payload = Encoding.UTF8.GetBytes(text);
            var mask = new byte[] { 0x12, 0x34, 0x56, 0x78 };
            var frame = new List<byte> { 0x81 };
            if (payload.Length < 126) frame.Add((byte)(0x80 | payload.Length));
            else { frame.Add(0x80 | 126); frame.Add((byte)(payload.Length >> 8)); frame.Add((byte)(payload.Length & 0xFF)); }
            frame.AddRange(mask);
            frame.AddRange(payload.Select((b, i) => (byte)(b ^ mask[i % 4])));
            return frame;
        }
        var buffer = Masked("one").Concat(Masked(new string('x', 300))).ToList();
        var partial = buffer.Take(4).ToList();
        Assert.Null(WebSocketFrameReader.Next(partial));
        Assert.Equal("one", Encoding.UTF8.GetString(WebSocketFrameReader.Next(buffer)!.Payload));
        Assert.Equal(300, WebSocketFrameReader.Next(buffer)!.Payload.Length);
        Assert.Empty(buffer);
        var unmasked = new List<byte> { 0x81, 0x03, 0x61, 0x62, 0x63 };
        Assert.Throws<InvalidOperationException>(() => WebSocketFrameReader.Next(unmasked));
    }
}
