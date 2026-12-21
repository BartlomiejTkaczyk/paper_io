using System;
using System.IO;
using System.Text;

namespace PaperIo.Host.Protocol;

internal enum FrameKind : byte
{
    Json = 1,
    Binary = 2,
}

internal sealed class Frame
{
    public Frame(FrameKind kind, byte[] payload)
    {
        Kind = kind;
        Payload = payload;
    }

    public FrameKind Kind { get; }
    public byte[] Payload { get; }

    public string Text => Encoding.UTF8.GetString(Payload);
}

/// <summary>The byte stream does not follow the framing rules. The connection cannot recover.</summary>
internal sealed class FramingException : Exception
{
    public FramingException(string message) : base(message)
    {
    }
}

/// <summary>
/// Frame layout: payload length (uint32, little endian), kind (1 byte), payload.
/// </summary>
internal static class FrameFormat
{
    public const int HeaderSize = 5;

    /// <summary>Control messages are small. A larger one means the stream is corrupt.</summary>
    public const int MaxJsonPayload = 1024 * 1024;
}

internal sealed class FrameReader
{
    private readonly Stream _input;
    private readonly byte[] _header = new byte[FrameFormat.HeaderSize];

    public FrameReader(Stream input)
    {
        _input = input;
    }

    /// <summary>Reads the next frame. Returns null when the stream ended between frames.</summary>
    public Frame? Read()
    {
        int got = ReadUpTo(_header, FrameFormat.HeaderSize);
        if (got == 0) return null;
        if (got < FrameFormat.HeaderSize) throw new FramingException("Stream ended inside a frame header.");

        uint length = BitConverter.ToUInt32(_header, 0);
        if (!BitConverter.IsLittleEndian) length = Swap(length);
        byte kind = _header[4];
        if (kind != (byte) FrameKind.Json && kind != (byte) FrameKind.Binary)
            throw new FramingException($"Unknown frame kind {kind}.");
        if (kind == (byte) FrameKind.Json && length > FrameFormat.MaxJsonPayload)
            throw new FramingException($"JSON frame of {length} bytes exceeds the limit.");
        if (length > int.MaxValue)
            throw new FramingException($"Frame of {length} bytes is too large to buffer.");

        var payload = new byte[length];
        if (ReadUpTo(payload, payload.Length) < payload.Length)
            throw new FramingException("Stream ended inside a frame payload.");
        return new Frame((FrameKind) kind, payload);
    }

    private int ReadUpTo(byte[] buffer, int count)
    {
        int total = 0;
        while (total < count)
        {
            int n = _input.Read(buffer, total, count - total);
            if (n <= 0) break;
            total += n;
        }
        return total;
    }

    private static uint Swap(uint v) =>
        (v >> 24) | ((v >> 8) & 0xFF00) | ((v << 8) & 0xFF0000) | (v << 24);
}

/// <summary>Not thread safe: one thread writes all frames.</summary>
internal sealed class FrameWriter
{
    private readonly Stream _output;
    private readonly byte[] _copyBuffer = new byte[81920];

    public FrameWriter(Stream output)
    {
        _output = output;
    }

    public void WriteJson(string json)
    {
        var payload = Encoding.UTF8.GetBytes(json);
        if (payload.Length > FrameFormat.MaxJsonPayload)
            throw new FramingException($"JSON frame of {payload.Length} bytes exceeds the limit.");
        WriteHeader(FrameKind.Json, (uint) payload.Length);
        _output.Write(payload, 0, payload.Length);
        _output.Flush();
    }

    public void WriteBinary(byte[] payload)
    {
        WriteHeader(FrameKind.Binary, (uint) payload.Length);
        _output.Write(payload, 0, payload.Length);
        _output.Flush();
    }

    /// <summary>Streams exactly <paramref name="length"/> bytes from <paramref name="source"/>.</summary>
    public void WriteBinary(Stream source, long length)
    {
        if (length < 0 || length > uint.MaxValue)
            throw new FramingException($"Binary frame of {length} bytes does not fit the length field.");
        WriteHeader(FrameKind.Binary, (uint) length);
        long left = length;
        while (left > 0)
        {
            int n = source.Read(_copyBuffer, 0, (int) Math.Min(_copyBuffer.Length, left));
            if (n <= 0) throw new EndOfStreamException("Page data ended before the announced length.");
            _output.Write(_copyBuffer, 0, n);
            left -= n;
        }
        _output.Flush();
    }

    private void WriteHeader(FrameKind kind, uint length)
    {
        var header = BitConverter.GetBytes(length);
        if (!BitConverter.IsLittleEndian) Array.Reverse(header);
        _output.Write(header, 0, 4);
        _output.WriteByte((byte) kind);
    }
}
