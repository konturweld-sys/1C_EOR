using System.Security.Cryptography;
using Xunit;

public sealed class JcsProcessorUnitTests
{
    private readonly JcsProcessor processor = new();

    [Fact]
    public void Canonicalization_IsIndependentOfPropertyOrderAndWhitespace()
    {
        var a = processor.Compute(System.Text.Encoding.UTF8.GetBytes("{ \"b\" : 2, \"a\":1 }"));
        var b = processor.Compute(System.Text.Encoding.UTF8.GetBytes("{\"a\":1,\"b\":2}"));

        Assert.True(a.Success);
        Assert.True(b.Success);
        Assert.Equal(a.Sha256, b.Sha256);
        Assert.Equal("43258cff783fe7036d8a43033f830adfc60ec037382473548ac742b888292777", a.Sha256);
    }

    [Fact]
    public void Utf8Bom_IsAcceptedAndRemoved()
    {
        var bytes = new byte[] { 0xEF, 0xBB, 0xBF, (byte)'{', (byte)'}' };
        var result = processor.Compute(bytes);
        Assert.True(result.Success);
    }

    [Fact]
    public void DuplicateProperty_IsRejected()
    {
        var result = processor.Compute(System.Text.Encoding.UTF8.GetBytes("{\"x\":1,\"x\":2}"));
        Assert.False(result.Success);
        Assert.Equal("DUPLICATE_PROPERTY", result.ErrorCode);
    }

    [Fact]
    public void InvalidUtf8_IsRejected()
    {
        var result = processor.Compute(new byte[] { 0x7B, 0x22, 0x78, 0x22, 0x3A, 0xFF, 0x7D });
        Assert.False(result.Success);
        Assert.Equal("INVALID_UNICODE", result.ErrorCode);
    }

    [Fact]
    public void EcmaScriptNumberFormatting_IsApplied()
    {
        var result = processor.Compute(System.Text.Encoding.UTF8.GetBytes("333333333.33333329"));
        Assert.True(result.Success);
        Assert.Equal("6bd9be1c141028789cc35db62f1b43e80d5d4ee24d6d542e775deb16799ff4c7", result.Sha256);
    }

    [Fact]
    public void SelfCheck_UsesKnownCanonicalBytesAndSha256()
    {
        Assert.True(processor.RunSelfCheck());
    }
}
