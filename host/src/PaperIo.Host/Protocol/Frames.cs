using System;
using System.IO;
using System.Text;

namespace PaperIo.Host.Protocol;

/// <summary>One message, as JSON text in UTF-8.</summary>
internal sealed class Frame
{
    public Frame(byte[] payload)
    {
        Payload = payload;
    }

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

    /// <summary>The only kind of frame there is.</summary>
    public const byte JsonKind = 1;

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
        if (kind != FrameFormat.JsonKind)
            throw new FramingException($"Unknown frame kind {kind}.");
        if (length > FrameFormat.MaxJsonPayload)
            throw new FramingException($"JSON frame of {length} bytes exceeds the limit.");

        var payload = new byte[length];
        if (ReadUpTo(payload, payload.Length) < payload.Length)
            throw new FramingException("Stream ended inside a frame payload.");
        return new Frame(payload);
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

    public FrameWriter(Stream output)
    {
        _output = output;
    }

    public void WriteJson(string json)
    {
        var payload = Encoding.UTF8.GetBytes(json);
        if (payload.Length > FrameFormat.MaxJsonPayload)
            throw new FramingException($"JSON frame of {payload.Length} bytes exceeds the limit.");
        var header = BitConverter.GetBytes((uint) payload.Length);
        if (!BitConverter.IsLittleEndian) Array.Reverse(header);
        _output.Write(header, 0, 4);
        _output.WriteByte(FrameFormat.JsonKind);
        _output.Write(payload, 0, payload.Length);
        _output.Flush();
    }
}
