using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace MeetingFlow.WinUI.Services;

/// <summary>What the paired phone can ask for (macOS CompanionCommand).</summary>
public abstract record CompanionCommand
{
    public sealed record AnswerNow : CompanionCommand;
    public sealed record Refine(int Index) : CompanionCommand;
    public sealed record Ask(string Text) : CompanionCommand;
    public sealed record CaptureScreen : CompanionCommand;
    public sealed record ClearAttachment : CompanionCommand;
    /// <summary>Read the screenshot stack as one screen.</summary>
    public sealed record ReadStack : CompanionCommand;
    /// <summary>Run the capture follow-up at a 1-based position (keys 1–6 on the computer).</summary>
    public sealed record CaptureFollowUp(int Index) : CompanionCommand;
}

/// <summary>Client → server WebSocket frames (macOS WebSocketFrameReader).</summary>
public static class WebSocketFrameReader
{
    public const int MaximumPayload = 64 * 1024;
    public sealed record Frame(byte Opcode, byte[] Payload);

    /// <summary>
    /// Removes and returns the first complete frame from <paramref name="buffer"/>, null when
    /// more bytes are needed. Throws for unmasked or oversized frames.
    /// </summary>
    public static Frame? Next(List<byte> buffer)
    {
        if (buffer.Count < 2) return null;
        byte opcode = (byte)(buffer[0] & 0x0F);
        bool masked = (buffer[1] & 0x80) != 0;
        long length = buffer[1] & 0x7F;
        int offset = 2;
        if (length == 126)
        {
            if (buffer.Count < 4) return null;
            length = (buffer[2] << 8) | buffer[3];
            offset = 4;
        }
        else if (length == 127)
        {
            if (buffer.Count < 10) return null;
            length = 0;
            for (int i = 2; i < 10; i++) length = (length << 8) | buffer[i];
            offset = 10;
        }
        if (length < 0 || length > MaximumPayload) throw new InvalidOperationException("Frame too large");
        if (!masked) throw new InvalidOperationException("Client frames must be masked");
        if (buffer.Count < offset + 4 + length) return null;
        var mask = buffer.GetRange(offset, 4).ToArray();
        offset += 4;
        var payload = new byte[length];
        for (int i = 0; i < length; i++) payload[i] = (byte)(buffer[offset + i] ^ mask[i % 4]);
        buffer.RemoveRange(0, offset + (int)length);
        return new Frame(opcode, payload);
    }
}

/// <summary>
/// Verifies, decrypts and parses a command envelope from the phone (macOS
/// CompanionCommandDecoder): the pairing key with command-only labels, a fresh send time
/// and a never-seen id.
/// </summary>
public sealed class CompanionCommandDecoder
{
    public const string TagLabel = "mf-v1-command";
    public const string StreamLabel = "mf-v1-command-stream";
    public static readonly TimeSpan MaximumAge = TimeSpan.FromSeconds(60);
    private const int RememberedIds = 256;
    private readonly Queue<string> _seen = new();

    public CompanionCommand? Decode(string text, byte[] key, DateTimeOffset? now = null)
    {
        try
        {
            using var envelope = JsonDocument.Parse(text);
            var root = envelope.RootElement;
            if (root.GetProperty("type").GetString() != "encrypted_command") return null;
            var iv = Base64UrlDecode(root.GetProperty("iv").GetString());
            var ciphertext = Base64UrlDecode(root.GetProperty("ciphertext").GetString());
            var tag = Base64UrlDecode(root.GetProperty("tag").GetString());
            if (iv is not { Length: 16 } || ciphertext is null || tag is null) return null;

            var expected = HMACSHA256.HashData(key, Concat(Encoding.UTF8.GetBytes(TagLabel), iv, ciphertext));
            if (!CryptographicOperations.FixedTimeEquals(expected, tag)) return null;

            using var body = JsonDocument.Parse(KeystreamXor(ciphertext, key, iv));
            var command = body.RootElement;
            var id = command.GetProperty("id").GetString();
            var sent = DateTimeOffset.FromUnixTimeMilliseconds((long)command.GetProperty("sent").GetDouble());
            if (string.IsNullOrEmpty(id)) return null;
            var age = (now ?? DateTimeOffset.UtcNow) - sent;
            if (age > MaximumAge || age < -MaximumAge) return null;
            if (_seen.Contains(id)) return null;
            _seen.Enqueue(id);
            while (_seen.Count > RememberedIds) _seen.Dequeue();
            return Parse(command);
        }
        catch
        {
            return null;
        }
    }

    private static CompanionCommand? Parse(JsonElement command)
    {
        switch (command.TryGetProperty("command", out var name) ? name.GetString() : null)
        {
            case "answer_now": return new CompanionCommand.AnswerNow();
            case "refine":
                return command.TryGetProperty("index", out var index) && index.TryGetInt32(out var i) && i is >= 0 and < 10
                    ? new CompanionCommand.Refine(i) : null;
            case "ask":
                var text = command.TryGetProperty("text", out var t) ? (t.GetString() ?? string.Empty).Trim() : string.Empty;
                return new CompanionCommand.Ask(text.Length > 2000 ? text[..2000] : text);
            case "capture_screen": return new CompanionCommand.CaptureScreen();
            case "clear_attachment": return new CompanionCommand.ClearAttachment();
            case "read_stack": return new CompanionCommand.ReadStack();
            case "capture_follow_up":
                return command.TryGetProperty("index", out var position) && position.TryGetInt32(out var p) && p is >= 1 and <= 6
                    ? new CompanionCommand.CaptureFollowUp(p) : null;
            default: return null;
        }
    }

    public static byte[] KeystreamXor(byte[] input, byte[] key, byte[] nonce)
    {
        var output = new byte[input.Length];
        int offset = 0;
        uint counter = 0;
        while (offset < input.Length)
        {
            var counterBytes = new[] { (byte)(counter >> 24), (byte)(counter >> 16), (byte)(counter >> 8), (byte)counter };
            var block = HMACSHA256.HashData(key, Concat(Encoding.UTF8.GetBytes(StreamLabel), nonce, counterBytes));
            for (int i = 0; i < block.Length && offset < input.Length; i++, offset++)
                output[offset] = (byte)(input[offset] ^ block[i]);
            counter++;
        }
        return output;
    }

    public static byte[]? Base64UrlDecode(string? value)
    {
        if (value is null) return null;
        var base64 = value.Replace('-', '+').Replace('_', '/');
        base64 += new string('=', (4 - base64.Length % 4) % 4);
        try { return Convert.FromBase64String(base64); } catch { return null; }
    }

    private static byte[] Concat(params byte[][] parts) => parts.SelectMany(part => part).ToArray();
}
