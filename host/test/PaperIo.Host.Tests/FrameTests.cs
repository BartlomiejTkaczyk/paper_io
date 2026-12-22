using System;
using System.IO;
using System.Text;
using PaperIo.Host.Protocol;
using Xunit;

namespace PaperIo.Host.Tests;

public sealed class FrameTests
{
    [Fact]
    public void Frames_round_trip_in_order()
    {
        var stream = new MemoryStream();
        var writer = new FrameWriter(stream);
        writer.WriteJson("{\"a\":\"zażółć\"}");
        writer.WriteBinary(new byte[] { 1, 2, 3 });
        writer.WriteBinary(new MemoryStream(new byte[] { 9, 8, 7, 6 }), 4);
        writer.WriteJson("{}");

        stream.Position = 0;
        var reader = new FrameReader(stream);
        var first = reader.Read()!;
        Assert.Equal(FrameKind.Json, first.Kind);
        Assert.Equal("{\"a\":\"zażółć\"}", first.Text);
        Assert.Equal(new byte[] { 1, 2, 3 }, reader.Read()!.Payload);
        var third = reader.Read()!;
        Assert.Equal(FrameKind.Binary, third.Kind);
        Assert.Equal(new byte[] { 9, 8, 7, 6 }, third.Payload);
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
        new FrameWriter(stream).WriteBinary(new byte[0]);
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

    [Fact]
    public void An_unknown_kind_is_an_error()
    {
        var bytes = new byte[] { 0, 0, 0, 0, 7 };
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
    public void A_source_shorter_than_announced_is_an_error()
    {
        var writer = new FrameWriter(new MemoryStream());
        Assert.Throws<EndOfStreamException>(() => writer.WriteBinary(new MemoryStream(Encoding.ASCII.GetBytes("ab")), 5));
    }

    [Fact]
    public void Frames_round_trip_through_a_stream_that_delivers_a_few_bytes_at_a_time()
    {
        var large = new byte[200_000]; // larger than FrameWriter's 80 KB copy buffer
        for (int i = 0; i < large.Length; i++) large[i] = (byte) (i * 31);

        var wire = new MemoryStream();
        var writer = new FrameWriter(wire);
        writer.WriteJson(@"{""id"":1}");
        writer.WriteBinary(new TrickleStream(new MemoryStream(large), maxBytesPerRead: 4096), large.Length);
        writer.WriteJson(@"{""id"":2}");

        wire.Position = 0;
        var reader = new FrameReader(new TrickleStream(wire, maxBytesPerRead: 3));
        Assert.Equal(@"{""id"":1}", reader.Read()!.Text);
        var binary = reader.Read()!;
        Assert.Equal(FrameKind.Binary, binary.Kind);
        Assert.Equal(large, binary.Payload);
        Assert.Equal(@"{""id"":2}", reader.Read()!.Text);
        Assert.Null(reader.Read());
    }

    [Fact]
    public void Oversized_or_invalid_binary_frame_lengths_are_refused()
    {
        var header = BitConverter.GetBytes((uint) int.MaxValue + 1);
        var oversized = new byte[] { header[0], header[1], header[2], header[3], (byte) FrameKind.Binary };
        Assert.Throws<FramingException>(() => new FrameReader(new MemoryStream(oversized)).Read());

        var writer = new FrameWriter(new MemoryStream());
        Assert.Throws<FramingException>(() => writer.WriteBinary(new MemoryStream(), -1));
        Assert.Throws<FramingException>(() => writer.WriteBinary(new MemoryStream(), (long) uint.MaxValue + 1));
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
