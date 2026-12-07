using System.Security.Cryptography;
using System.Text;
using Xunit;

public sealed class JcsProcessorUnitTests
{
    private readonly JcsProcessor processor = new();

    [Fact]
    public void Canonicalization_IsIndependentOfPropertyOrderAndWhitespace()
    {
        var a = processor.Compute(Encoding.UTF8.GetBytes("{ \"b\" : 2, \"a\":1 }"));
        var b = processor.Compute(Encoding.UTF8.GetBytes("{\"a\":1,\"b\":2}"));

        Assert.True(a.Success);
        Assert.True(b.Success);
        Assert.Equal(a.Sha256, b.Sha256);
        Assert.Equal("43258cff783fe7036d8a43033f830adfc60ec037382473548ac742b888292777", a.Sha256);
    }

    [Theory]
    [InlineData("0", "0")]
    [InlineData("-0", "0")]
    [InlineData("5e-324", "5e-324")]
    [InlineData("-5e-324", "-5e-324")]
    [InlineData("1.7976931348623157e+308", "1.7976931348623157e+308")]
    [InlineData("-1.7976931348623157e+308", "-1.7976931348623157e+308")]
    [InlineData("9007199254740992", "9007199254740992")]
    [InlineData("-9007199254740992", "-9007199254740992")]
    [InlineData("295147905179352830000", "295147905179352830000")]
    [InlineData("9.999999999999997e+22", "9.999999999999997e+22")]
    [InlineData("1e+23", "1e+23")]
    [InlineData("1.0000000000000001e+23", "1.0000000000000001e+23")]
    [InlineData("999999999999999700000", "999999999999999700000")]
    [InlineData("999999999999999900000", "999999999999999900000")]
    [InlineData("1e+21", "1e+21")]
    [InlineData("9.999999999999997e-7", "9.999999999999997e-7")]
    [InlineData("0.000001", "0.000001")]
    [InlineData("333333333.3333332", "333333333.3333332")]
    [InlineData("333333333.33333325", "333333333.33333325")]
    [InlineData("333333333.3333333", "333333333.3333333")]
    [InlineData("333333333.3333334", "333333333.3333334")]
    [InlineData("333333333.33333343", "333333333.33333343")]
    [InlineData("-0.0000033333333333333333", "-0.0000033333333333333333")]
    [InlineData("1424953923781206.25", "1424953923781206.2")]
    public void AppendixB_NumberSerialization_MatchesExpectedCanonicalBytes(
        string inputNumber, string expectedCanonicalNumber)
    {
        var result = processor.Compute(Encoding.UTF8.GetBytes(inputNumber));

        Assert.True(result.Success, result.ErrorCode);
        Assert.Equal(HashCanonical(expectedCanonicalNumber), result.Sha256);
    }

    [Fact]
    public void UnicodePropertyNames_AreSortedByUtf16CodeUnits()
    {
        const string input = "{\"\\uE000\":2,\"\\uD800\\uDC00\":1}";
        var result = processor.Compute(Encoding.UTF8.GetBytes(input));

        Assert.True(result.Success, result.ErrorCode);
        Assert.Equal(
            "4045c21a23c8ae8f8d9add81f54bd506bee65885099876fb4afb378b1f2c3516",
            result.Sha256);
    }

    [Fact]
    public void UnicodeString_IsEscapedAccordingToJcs()
    {
        const string input = "{\"s\":\"€$\\u000f\\nA'B\\\"\\\\/\"}";
        var result = processor.Compute(Encoding.UTF8.GetBytes(input));

        Assert.True(result.Success, result.ErrorCode);
        Assert.Equal(
            "dc48b3bb33748c3a5017f9595cd29cc1fd59004d391a1306b78847866876b817",
            result.Sha256);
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
        var result = processor.Compute(Encoding.UTF8.GetBytes("{\"x\":1,\"x\":2}"));
        Assert.False(result.Success);
        Assert.Equal("DUPLICATE_PROPERTY", result.ErrorCode);
    }

    [Fact]
    public void DuplicateProperty_WithEscapedEquivalentName_IsRejected()
    {
        var result = processor.Compute(Encoding.UTF8.GetBytes("{\"a\":1,\"\\u0061\":2}"));
        Assert.False(result.Success);
        Assert.Equal("DUPLICATE_PROPERTY", result.ErrorCode);
    }

    [Fact]
    public void NestedDuplicateProperty_IsRejected()
    {
        var result = processor.Compute(Encoding.UTF8.GetBytes("{\"outer\":{\"x\":1,\"x\":2}}"));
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

    [Theory]
    [InlineData("{\"n\":NaN}")]
    [InlineData("{\"n\":Infinity}")]
    [InlineData("{\"n\":-Infinity}")]
    [InlineData("{\"n\":01}")]
    [InlineData("{\"a\":1,}")]
    [InlineData("{\"a\":1} // comment")]
    [InlineData("{\"s\":\"\\uD800\"}")]
    public void InvalidJsonAndNonUnicodeScalarValues_AreRejected(string json)
    {
        var result = processor.Compute(Encoding.UTF8.GetBytes(json));
        Assert.False(result.Success);
    }

    [Fact]
    public void JsonDepth_AtLimit64_IsAccepted()
    {
        var json = new string('[', 64) + "0" + new string(']', 64);
        var result = processor.Compute(Encoding.UTF8.GetBytes(json));

        Assert.True(result.Success, result.ErrorCode);
    }

    [Fact]
    public void JsonDepth_AboveLimit64_IsRejected()
    {
        var json = new string('[', 65) + "0" + new string(']', 65);
        var result = processor.Compute(Encoding.UTF8.GetBytes(json));

        Assert.False(result.Success);
        Assert.Equal("INVALID_JSON", result.ErrorCode);
    }

    [Fact]
    public void SelfCheck_UsesKnownCanonicalBytesAndSha256()
    {
        Assert.True(processor.RunSelfCheck());
    }

    private static string HashCanonical(string canonical)
    {
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(canonical)))
            .ToLowerInvariant();
    }
}
