using System.Net;
using System.Net.Http.Headers;
using System.Text;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.Configuration;
using Xunit;

public sealed class ServiceIntegrationTests : IClassFixture<JcsFactory>
{
    private readonly HttpClient client;
    public ServiceIntegrationTests(JcsFactory factory) => client = factory.CreateClient();

    [Fact]
    public async Task Health_ReturnsHealthy_AndVersionHeader()
    {
        var response = await client.GetAsync("/health");
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Contains("corvus-5.8.14", response.Headers.GetValues("X-Jcs-Version").Single());
    }

    [Fact]
    public async Task Hash_CanonicalizesPropertyOrder()
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, "/jcs-hash")
        {
            Content = new ByteArrayContent(Encoding.UTF8.GetBytes("{\"b\":2,\"a\":1}"))
        };
        request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
        var response = await client.SendAsync(request);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Contains("43258cff783fe7036d8a43033f830adfc60ec037382473548ac742b888292777",
            await response.Content.ReadAsStringAsync());
    }

    [Theory]
    [InlineData("{\"a\":1,\"a\":2}", "DUPLICATE_PROPERTY")]
    [InlineData("{bad}", "INVALID_JSON")]
    public async Task Hash_RejectsInvalidJson(string json, string expectedCode)
    {
        using var content = new StringContent(json, Encoding.UTF8, "application/json");
        var response = await client.PostAsync("/jcs-hash", content);
        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Contains(expectedCode, await response.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task Hash_RejectsUnsupportedMediaType()
    {
        using var content = new StringContent("{}", Encoding.UTF8, "text/plain");
        var response = await client.PostAsync("/jcs-hash", content);
        Assert.Equal(HttpStatusCode.UnsupportedMediaType, response.StatusCode);
    }

    [Fact]
    public async Task Hash_RejectsInvalidCorrelationId()
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, "/jcs-hash")
        {
            Content = new StringContent("{}", Encoding.UTF8, "application/json")
        };
        request.Headers.Add("X-Correlation-Id", "bad id");
        var response = await client.SendAsync(request);
        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Contains("INVALID_CORRELATION_ID", await response.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task Hash_RejectsEmptyBody()
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, "/jcs-hash")
        {
            Content = new ByteArrayContent(Array.Empty<byte>())
        };
        request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
        var response = await client.SendAsync(request);
        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Contains("EMPTY_PAYLOAD", await response.Content.ReadAsStringAsync());
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Hash_RejectsBodyLargerThanFiveMiB(bool omitContentLength)
    {
        var payload = new byte[5 * 1024 * 1024 + 1];
        using HttpContent content = omitContentLength
            ? new UnknownLengthContent(payload)
            : new ByteArrayContent(payload);
        content.Headers.ContentType = new MediaTypeHeaderValue("application/json");

        var response = await client.PostAsync("/jcs-hash", content);

        Assert.Equal(HttpStatusCode.RequestEntityTooLarge, response.StatusCode);
        Assert.Contains("PAYLOAD_TOO_LARGE", await response.Content.ReadAsStringAsync());
    }
}

internal sealed class UnknownLengthContent : HttpContent
{
    private readonly byte[] payload;

    public UnknownLengthContent(byte[] payload) => this.payload = payload;

    protected override Task SerializeToStreamAsync(Stream stream, TransportContext? context)
        => stream.WriteAsync(payload, 0, payload.Length);

    protected override bool TryComputeLength(out long length)
    {
        length = 0;
        return false;
    }
}

public sealed class JcsFactory : WebApplicationFactory<Program>
{
    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.ConfigureAppConfiguration((_, config) =>
        {
            config.AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["JcsService:ListenAddress"] = "127.0.0.1",
                ["JcsService:Port"] = "5085",
                ["JcsService:LogDirectory"] = Path.Combine(Path.GetTempPath(), "EorJcsServiceTests", Guid.NewGuid().ToString("N"))
            });
        });
    }
}
