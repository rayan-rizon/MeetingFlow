using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Reference-document embeddings through the proxy (<c>openrouter_embed</c>).
/// Returns one base64 float32 vector per input, in order — the format the
/// shared core's <c>ReferenceLibrary</c> reads. Mirrors macOS
/// <c>GeminiAPIClient.generateEmbeddings</c>.
/// </summary>
internal static class ReferenceEmbeddingClient
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(40) };

    /// <param name="inputType"><c>query</c>: one question on the live path, not
    /// billed per call. <c>document</c>: a batch of chunks, billed on its cost.</param>
    internal static async Task<IReadOnlyList<string>> EmbedAsync(
        IReadOnlyList<string> inputs, string inputType, CancellationToken ct = default)
    {
        string token = await SupabaseService.Shared.GetAccessTokenAsync(false);
        using var request = new HttpRequestMessage(HttpMethod.Post, SupabaseService.ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add(DeviceIdentity.HeaderName, DeviceIdentity.Identifier);
        request.Headers.Add("x-request-type", "openrouter_embed");
        request.Headers.Add("x-model", CoreMethods.ReferenceEmbeddingModel());
        request.Content = new StringContent(
            JsonSerializer.Serialize(new { input_type = inputType, inputs }), Encoding.UTF8, "application/json");

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(inputType == "query" ? TimeSpan.FromSeconds(5) : TimeSpan.FromSeconds(40));
        using var response = await Http.SendAsync(request, timeout.Token);
        response.EnsureSuccessStatusCode();
        using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync(timeout.Token));
        var vectors = json.RootElement.GetProperty("vectors").EnumerateArray().Select(v => v.GetString() ?? string.Empty).ToList();
        if (vectors.Count != inputs.Count || vectors.Any(string.IsNullOrEmpty))
            throw new InvalidOperationException("Embedding response did not match its inputs.");
        return vectors;
    }
}

internal sealed partial class ReferenceQueryEmbedder
{
    internal static readonly ReferenceQueryEmbedder Shared = new(
        () => ReferenceDocumentStore.Shared.IsSemanticallyIndexed,
        async (text, token) => (await ReferenceEmbeddingClient.EmbedAsync(new[] { text }, "query", token))[0],
        message => AppLogger.AI.Info(message));
}
