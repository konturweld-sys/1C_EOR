using System.Buffers;
using System.Diagnostics;
using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Corvus.Text.Json;
using Corvus.Text.Json.Canonicalization;
using Microsoft.AspNetCore.Server.Kestrel.Core;

var builder = WebApplication.CreateBuilder(args);
builder.Logging.ClearProviders();
builder.Host.UseWindowsService(o => o.ServiceName = "EOR.JcsService");
builder.Services.Configure<HostOptions>(o => o.ShutdownTimeout = TimeSpan.FromSeconds(5));

var section = builder.Configuration.GetSection("JcsService");
var settings = new JcsOptions(
    section["ListenAddress"] ?? "127.0.0.1",
    section.GetValue("Port", 5085),
    section.GetValue("MaxRequestBodyBytes", 5 * 1024 * 1024),
    section["LogDirectory"] ?? @"C:\ProgramData\EOR\JcsService\Logs",
    section.GetValue("LogRetentionDays", 14),
    section.GetValue("MaxLogFileBytes", 50L * 1024 * 1024));

if (!IPAddress.TryParse(settings.ListenAddress, out var ip) || !IPAddress.IsLoopback(ip) ||
    settings.Port is < 1 or > 65535 || settings.MaxRequestBodyBytes is < 1 or > 5 * 1024 * 1024 ||
    settings.LogRetentionDays < 1 || settings.MaxLogFileBytes < 1024)
    throw new InvalidOperationException("Invalid JcsService configuration.");

builder.WebHost.ConfigureKestrel(k =>
{
    k.AddServerHeader = false;
    k.Limits.MaxRequestBodySize = settings.MaxRequestBodyBytes;
    k.Limits.RequestHeadersTimeout = TimeSpan.FromSeconds(5);
    k.Limits.MinRequestBodyDataRate = new MinDataRate(240, TimeSpan.FromSeconds(5));
    k.Listen(ip, settings.Port);
});

builder.Services.AddSingleton(settings);
builder.Services.AddSingleton<IAuditLogger, SafeAuditLogger>();
builder.Services.AddSingleton<JcsProcessor>();

var app = builder.Build();
var serviceVersion = typeof(Program).Assembly.GetName().Version?.ToString() ?? "1.0.0";
const string libraryVersion = "5.8.14";
var versionHeader = serviceVersion + "+corvus-" + libraryVersion;

app.Use(async (ctx, next) =>
{
    ctx.Response.Headers["X-Jcs-Version"] = versionHeader;
    var hasHeader = ctx.Request.Headers.ContainsKey("X-Correlation-Id");
    var correlationId = hasHeader ? ctx.Request.Headers["X-Correlation-Id"].ToString() : Guid.NewGuid().ToString("D");

    if (!Regex.IsMatch(correlationId, @"^[a-zA-Z0-9_-]{1,64}$", RegexOptions.CultureInvariant))
    {
        ctx.Response.Headers["X-Correlation-Id"] = Guid.NewGuid().ToString("D");
        ctx.Response.StatusCode = 400;
        await ctx.Response.WriteAsJsonAsync(new ErrorResponse("INVALID_CORRELATION_ID", "The correlation identifier is invalid."));
        return;
    }

    ctx.Response.Headers["X-Correlation-Id"] = correlationId;
    ctx.Items["CorrelationId"] = correlationId;
    var timer = Stopwatch.StartNew();
    try
    {
        await next();
    }
    catch (OperationCanceledException) when (ctx.RequestAborted.IsCancellationRequested)
    {
        // Client disconnected; no response is guaranteed to be writable.
    }
    catch (Exception)
    {
        if (!ctx.Response.HasStarted)
        {
            ctx.Response.Clear();
            ctx.Response.Headers["X-Jcs-Version"] = versionHeader;
            ctx.Response.Headers["X-Correlation-Id"] = correlationId;
            ctx.Response.StatusCode = 500;
            await ctx.Response.WriteAsJsonAsync(new ErrorResponse("INTERNAL_ERROR", "The request could not be processed."));
        }
    }
    finally
    {
        timer.Stop();
    }
});

app.MapGet("/health", (JcsProcessor processor, IAuditLogger audit) =>
{
    var healthy = audit.IsHealthy && processor.RunSelfCheck();
    return Results.Json(
        new HealthResponse(healthy ? "Healthy" : "Unhealthy", serviceVersion,
            "Corvus.Text.Json " + libraryVersion, healthy ? "Passed" : "Failed"),
        statusCode: healthy ? 200 : 503);
});

app.MapPost("/jcs-hash", async (HttpContext ctx, JcsProcessor processor, IAuditLogger audit, JcsOptions cfg) =>
{
    var operationTimer = Stopwatch.StartNew();
    var cid = (string)ctx.Items["CorrelationId"]!;
    if (!audit.IsHealthy)
        return Results.Json(new ErrorResponse("SERVICE_UNAVAILABLE", "The service is temporarily unavailable."), statusCode: 503);

    if (!IsJsonContentType(ctx.Request.ContentType))
        return Results.Json(new ErrorResponse("UNSUPPORTED_MEDIA_TYPE", "Content-Type must be application/json with optional UTF-8 charset."), statusCode: 415);

    if (ctx.Request.ContentLength > cfg.MaxRequestBodyBytes)
        return Results.Json(new ErrorResponse("PAYLOAD_TOO_LARGE", "The request body exceeds the permitted size."), statusCode: 413);

    var rented = ArrayPool<byte>.Shared.Rent(32 * 1024);
    byte[] payload;
    try
    {
        using var stream = new MemoryStream();
        while (true)
        {
            var count = await ctx.Request.Body.ReadAsync(rented.AsMemory(), ctx.RequestAborted);
            if (count == 0) break;
            if (stream.Length + count > cfg.MaxRequestBodyBytes)
                return Results.Json(new ErrorResponse("PAYLOAD_TOO_LARGE", "The request body exceeds the permitted size."), statusCode: 413);
            stream.Write(rented, 0, count);
        }
        payload = stream.ToArray();
    }
    finally
    {
        ArrayPool<byte>.Shared.Return(rented, clearArray: true);
    }

    if (payload.Length == 0)
        return Results.Json(new ErrorResponse("EMPTY_PAYLOAD", "The request body is empty."), statusCode: 400);

    var result = processor.Compute(payload);
    if (!result.Success)
        return Results.Json(new ErrorResponse(result.ErrorCode!, ErrorMessage(result.ErrorCode!)), statusCode: 400);

    operationTimer.Stop();
    audit.Write(new AuditRecord(DateTimeOffset.UtcNow, "Information", cid, "/jcs-hash",
        payload.Length, 200, null, operationTimer.Elapsed.TotalMilliseconds));
    if (!audit.IsHealthy)
        return Results.Json(new ErrorResponse("SERVICE_UNAVAILABLE", "The service is temporarily unavailable."), statusCode: 503);

    return Results.Json(new HashResponse("SHA-256", "RFC-8785", result.Sha256!));
});

app.Run();

static bool IsJsonContentType(string? value)
{
    if (!MediaTypeHeaderValue.TryParse(value, out var parsed) ||
        !string.Equals(parsed.MediaType, "application/json", StringComparison.OrdinalIgnoreCase))
        return false;

    foreach (var parameter in parsed.Parameters)
    {
        if (!parameter.Name.Equals("charset", StringComparison.OrdinalIgnoreCase))
            return false;
        var charset = parameter.Value?.Trim('"');
        if (!string.Equals(charset, "utf-8", StringComparison.OrdinalIgnoreCase))
            return false;
    }
    return true;
}

static string ErrorMessage(string code) => code switch
{
    "EMPTY_PAYLOAD" => "The request body is empty.",
    "INVALID_UNICODE" => "The request contains invalid Unicode data.",
    "DUPLICATE_PROPERTY" => "The JSON object contains a duplicate property name.",
    _ => "The request body is not valid JSON for RFC 8785 canonicalization."
};

public partial class Program { }

public sealed record JcsOptions(string ListenAddress, int Port, int MaxRequestBodyBytes,
    string LogDirectory, int LogRetentionDays, long MaxLogFileBytes);
public sealed record HashResponse(string Algorithm, string Standard, string Sha256);
public sealed record ErrorResponse(string ErrorCode, string Message);
public sealed record HealthResponse(string Status, string ServiceVersion, string LibraryVersion, string SelfCheck);
public sealed record JcsResult(bool Success, string? Sha256, string? ErrorCode);
public sealed record AuditRecord(DateTimeOffset Timestamp, string Level, string CorrelationId,
    string Endpoint, int PayloadBytes, int HttpStatus, string? ErrorCode, double DurationMs);

public interface IAuditLogger
{
    bool IsHealthy { get; }
    void Write(AuditRecord record);
}

public sealed class SafeAuditLogger : IAuditLogger
{
    private readonly JcsOptions options;
    private readonly object gate = new();
    private bool healthy = true;

    public SafeAuditLogger(JcsOptions options)
    {
        this.options = options;
        try
        {
            Directory.CreateDirectory(options.LogDirectory);
            var probe = Path.Combine(options.LogDirectory, ".write-test-" + Guid.NewGuid().ToString("N"));
            using (File.Create(probe)) { }
            File.Delete(probe);
        }
        catch
        {
            healthy = false;
        }
    }

    public bool IsHealthy { get { lock (gate) return healthy; } }

    public void Write(AuditRecord record)
    {
        lock (gate)
        {
            try
            {
                Directory.CreateDirectory(options.LogDirectory);
                var prefix = Path.Combine(options.LogDirectory, "jcs-" + record.Timestamp.UtcDateTime.ToString("yyyyMMdd"));
                var line = JsonSerializer.Serialize(record) + Environment.NewLine;
                var bytes = Encoding.UTF8.GetByteCount(line);
                var index = 0;
                string path;
                while (true)
                {
                    path = prefix + "-" + index.ToString("000") + ".jsonl";
                    if (!File.Exists(path) || new FileInfo(path).Length + bytes <= options.MaxLogFileBytes)
                        break;
                    index++;
                    if (index > 9999) throw new IOException("Log rotation limit exceeded.");
                }
                File.AppendAllText(path, line, new UTF8Encoding(false));

                foreach (var old in Directory.EnumerateFiles(options.LogDirectory, "jcs-*.jsonl"))
                    if (File.GetLastWriteTimeUtc(old) < DateTime.UtcNow.AddDays(-options.LogRetentionDays))
                        File.Delete(old);
            }
            catch
            {
                healthy = false;
            }
        }
    }
}

public sealed class JcsProcessor
{
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    private static readonly System.Text.Json.JsonDocumentOptions ValidationOptions = new()
    {
        AllowTrailingCommas = false,
        CommentHandling = System.Text.Json.JsonCommentHandling.Disallow,
        MaxDepth = 64
    };

    public JcsResult Compute(byte[] input)
    {
        if (input.Length >= 3 && input[0] == 0xEF && input[1] == 0xBB && input[2] == 0xBF)
            input = input.AsSpan(3).ToArray();
        if (input.Length == 0) return new(false, null, "EMPTY_PAYLOAD");

        try { _ = StrictUtf8.GetCharCount(input); }
        catch (DecoderFallbackException) { return new(false, null, "INVALID_UNICODE"); }

        try
        {
            using var validation = System.Text.Json.JsonDocument.Parse(input, ValidationOptions);
            var error = ValidateElement(validation.RootElement);
            if (error is not null) return new(false, null, error);

            using var parsed = ParsedJsonDocument<Corvus.Text.Json.JsonElement>.Parse(
                input.AsMemory(), new Corvus.Text.Json.JsonDocumentOptions());
            var canonical = JsonCanonicalizer.Canonicalize(parsed.RootElement);
            var hash = Convert.ToHexString(SHA256.HashData(canonical)).ToLowerInvariant();
            return new(true, hash, null);
        }
        catch (System.Text.Json.JsonException) { return new(false, null, "INVALID_JSON"); }
        catch (Corvus.Text.Json.JsonException) { return new(false, null, "INVALID_JSON"); }
        catch (ArgumentException) { return new(false, null, "INVALID_JSON"); }
        catch (FormatException) { return new(false, null, "INVALID_JSON"); }
        catch (OverflowException) { return new(false, null, "INVALID_JSON"); }
        catch (InvalidOperationException) { return new(false, null, "INVALID_JSON"); }
    }

    public bool RunSelfCheck()
    {
        var vectors = new (string Json, string Sha256)[]
        {
            ("{\"b\":2,\"a\":1}", "43258cff783fe7036d8a43033f830adfc60ec037382473548ac742b888292777"),
            ("333333333.33333329", "6bd9be1c141028789cc35db62f1b43e80d5d4ee24d6d542e775deb16799ff4c7"),
            ("{\"\":2,\"𐀀\":1}", "4045c21a23c8ae8f8d9add81f54bd506bee65885099876fb4afb378b1f2c3516"),
            ("{\"s\":\"\\n\\\"\\\\/\"}", "4364e9721a7ddbed8cf4b33dd8635ecf93714c2f40c78ef02a20287e1c079628")
        };

        foreach (var vector in vectors)
        {
            var result = Compute(Encoding.UTF8.GetBytes(vector.Json));
            if (!result.Success || result.Sha256 != vector.Sha256) return false;
        }
        return true;
    }

    private static string? ValidateElement(System.Text.Json.JsonElement element)
    {
        switch (element.ValueKind)
        {
            case System.Text.Json.JsonValueKind.Object:
                var names = new HashSet<string>(StringComparer.Ordinal);
                foreach (var property in element.EnumerateObject())
                {
                    if (!names.Add(property.Name)) return "DUPLICATE_PROPERTY";
                    if (!IsWellFormedUtf16(property.Name)) return "INVALID_UNICODE";
                    var nested = ValidateElement(property.Value);
                    if (nested is not null) return nested;
                }
                break;
            case System.Text.Json.JsonValueKind.Array:
                foreach (var item in element.EnumerateArray())
                {
                    var nested = ValidateElement(item);
                    if (nested is not null) return nested;
                }
                break;
            case System.Text.Json.JsonValueKind.String:
                if (!IsWellFormedUtf16(element.GetString() ?? string.Empty)) return "INVALID_UNICODE";
                break;
        }
        return null;
    }

    private static bool IsWellFormedUtf16(string value)
    {
        for (var i = 0; i < value.Length; i++)
        {
            if (char.IsHighSurrogate(value[i]))
            {
                if (++i >= value.Length || !char.IsLowSurrogate(value[i])) return false;
            }
            else if (char.IsLowSurrogate(value[i])) return false;
        }
        return true;
    }
}
