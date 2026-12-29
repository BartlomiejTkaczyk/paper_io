using System;
using System.IO;
using PaperIo.Host.Protocol;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class FrameCodecTests
{
    [Fact]
    public void Frames_round_trip_in_order()
    {
        var stream = new MemoryStream();
        var writer = new FrameWriter(stream);
        writer.WriteJson("{\"a\":\"zażółć\"}");
        writer.WriteJson("{\"b\":2}");
        writer.WriteJson("{}");

        stream.Position = 0;
        var reader = new FrameReader(stream);
        Assert.Equal("{\"a\":\"zażółć\"}", reader.Read()!.Text);
        Assert.Equal("{\"b\":2}", reader.Read()!.Text);
        Assert.Equal("{}", reader.Read()!.Text);
        Assert.Null(reader.Read());
    }

    [Fact]
    public void The_header_is_length_in_little_endian_then_kind()
    {
        var stream = new MemoryStream();
        new FrameWriter(stream).WriteJson("{}");
        Assert.Equal(new byte[] { 2, 0, 0, 0, 1, (byte) '{', (byte) '}' }, stream.ToArray());
    }

    [Fact]
    public void An_empty_payload_is_a_valid_frame()
    {
        var stream = new MemoryStream();
        new FrameWriter(stream).WriteJson("");
        stream.Position = 0;
        Assert.Empty(new FrameReader(stream).Read()!.Payload);
    }

    [Theory]
    [InlineData(new byte[] { 2, 0 })] // inside the header
    [InlineData(new byte[] { 5, 0, 0, 0, 1, (byte) '{' })] // inside the payload
    public void A_stream_that_ends_inside_a_frame_is_an_error(byte[] bytes)
    {
        Assert.Throws<FramingException>(() => new FrameReader(new MemoryStream(bytes)).Read());
    }

    [Theory]
    [InlineData(0)]
    [InlineData(2)]
    [InlineData(7)]
    public void A_kind_other_than_json_is_an_error(byte kind)
    {
        var bytes = new byte[] { 0, 0, 0, 0, kind };
        Assert.Throws<FramingException>(() => new FrameReader(new MemoryStream(bytes)).Read());
    }

    [Fact]
    public void An_oversized_json_frame_is_refused_without_reading_it()
    {
        var header = BitConverter.GetBytes((uint) FrameFormat.MaxJsonPayload + 1);
        var bytes = new byte[] { header[0], header[1], header[2], header[3], 1 };
        Assert.Throws<FramingException>(() => new FrameReader(new MemoryStream(bytes)).Read());
        Assert.Throws<FramingException>(() =>
            new FrameWriter(new MemoryStream()).WriteJson(new string('x', FrameFormat.MaxJsonPayload + 1)));
    }

    [Fact]
    public void Frames_round_trip_through_a_stream_that_delivers_a_few_bytes_at_a_time()
    {
        string large = @"{""text"":""" + new string('x', 200_000) + @"""}";

        var wire = new MemoryStream();
        var writer = new FrameWriter(wire);
        writer.WriteJson(@"{""id"":1}");
        writer.WriteJson(large);
        writer.WriteJson(@"{""id"":2}");

        wire.Position = 0;
        var reader = new FrameReader(new TrickleStream(wire, maxBytesPerRead: 3));
        Assert.Equal(@"{""id"":1}", reader.Read()!.Text);
        Assert.Equal(large, reader.Read()!.Text);
        Assert.Equal(@"{""id"":2}", reader.Read()!.Text);
        Assert.Null(reader.Read());
    }

    private sealed class TrickleStream : Stream
    {
        private readonly Stream _inner;
        private readonly int _maxBytesPerRead;

        public TrickleStream(Stream inner, int maxBytesPerRead)
        {
            _inner = inner;
            _maxBytesPerRead = maxBytesPerRead;
        }

        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }

        public override int Read(byte[] buffer, int offset, int count) =>
            _inner.Read(buffer, offset, Math.Min(count, _maxBytesPerRead));

        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }
}
