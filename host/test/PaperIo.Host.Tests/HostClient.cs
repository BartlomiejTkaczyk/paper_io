using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Threading;
using Newtonsoft.Json.Linq;
using PaperIo.Host.Protocol;

namespace PaperIo.Host.Tests;

/// <summary>An event as the client received it, with the page bytes when there were any.</summary>
internal sealed class ReceivedEvent
{
    public ReceivedEvent(EventMessage message, byte[]? data)
    {
        Message = message;
        Data = data;
    }

    public EventMessage Message { get; }
    public byte[]? Data { get; }
}

/// <summary>
/// Starts the real helper executable and talks to it over its standard streams, the way the Dart
/// client will.
/// </summary>
internal sealed class HostClient : IDisposable
{
    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(20);

    private readonly Process _process;
    private readonly FrameWriter _writer;
    private readonly BlockingCollection<ReceivedEvent> _events = new BlockingCollection<ReceivedEvent>();
    private readonly BlockingCollection<string> _responses = new BlockingCollection<string>();
    private readonly ManualResetEventSlim _reading = new ManualResetEventSlim(true);
    private readonly Thread _readerThread;
    private int _nextId;

    public HostClient(params string[] arguments)
    {
        _process = Process.Start(new ProcessStartInfo
        {
            FileName = TestPaths.HostExe,
            Arguments = string.Join(" ", Array.ConvertAll(arguments, a => "\"" + a + "\"")),
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        })!;
        _writer = new FrameWriter(_process.StandardInput.BaseStream);
        _readerThread = new Thread(ReadLoop) { IsBackground = true };
        _readerThread.Start();
    }

    /// <summary>Set when the helper's output could not be understood.</summary>
    public Exception? ReadError { get; private set; }

    public int ProcessId => _process.Id;

    public bool HasExited => _process.HasExited;

    public int ExitCode => _process.ExitCode;

    public static HostClient StartVirtual(string? scenarioFile = null)
    {
        return scenarioFile == null
            ? new HostClient("--engine=virtual")
            : new HostClient("--engine=virtual", "--virtual-scenario=" + scenarioFile);
    }

    public HelloResult Hello(string? tempDir = null, string? logFile = null, int? idleTimeoutSeconds = null,
        int? parentProcessId = null)
    {
        var response = Call(new HelloParams
        {
            ProtocolVersion = ProtocolVersion.Current,
            TempDir = tempDir,
            LogFile = logFile,
            IdleTimeoutSeconds = idleTimeoutSeconds,
            ParentProcessId = parentProcessId,
        });
        if (response.Error != null)
            throw new InvalidOperationException($"hello failed: {response.Error.Category}: {response.Error.Message}");
        return (HelloResult) response.Result!;
    }

    public Response Call(RequestParams parameters, TimeSpan? timeout = null)
    {
        int id = Send(parameters);
        return ReadResponse(parameters.Method, id, timeout);
    }

    /// <summary>Sends a request without waiting for its response.</summary>
    public int Send(RequestParams parameters)
    {
        int id = ++_nextId;
        SendRaw(MessageSerializer.Serialize(new Request(id, parameters)));
        return id;
    }

    public void SendRaw(string json)
    {
        lock (_writer) _writer.WriteJson(json);
    }

    public void SendBytes(byte[] bytes)
    {
        lock (_writer)
        {
            _process.StandardInput.BaseStream.Write(bytes, 0, bytes.Length);
            _process.StandardInput.BaseStream.Flush();
        }
    }

    public Response ReadResponse(string method, int? expectedId, TimeSpan? timeout = null)
    {
        var json = ReadRawResponse(timeout);
        var response = MessageSerializer.ParseResponse(json, method);
        if (response.Id != expectedId)
            throw new InvalidOperationException($"Expected a response to {expectedId}, got one to {response.Id}.");
        return response;
    }

    public string ReadRawResponse(TimeSpan? timeout = null)
    {
        if (!_responses.TryTake(out var json, timeout ?? DefaultTimeout))
            throw new TimeoutException("No response from the helper. " + ReadError);
        return json;
    }

    public ReceivedEvent NextEvent(TimeSpan? timeout = null)
    {
        if (!_events.TryTake(out var e, timeout ?? DefaultTimeout))
            throw new TimeoutException("No event from the helper. " + ReadError);
        return e;
    }

    /// <summary>Reads events up to and including the one that ends the scan.</summary>
    public List<ReceivedEvent> ReadScan(int scanId, TimeSpan? timeout = null)
    {
        var deadline = Stopwatch.StartNew();
        var limit = timeout ?? DefaultTimeout;
        var result = new List<ReceivedEvent>();
        while (true)
        {
            var left = limit - deadline.Elapsed;
            if (left <= TimeSpan.Zero) throw new TimeoutException("The scan did not end in time.");
            var e = NextEvent(left);
            if (e.Message.ScanId != scanId)
                throw new InvalidOperationException($"Event for scan {e.Message.ScanId}, expected {scanId}.");
            result.Add(e);
            if (e.Message is FinishedEvent || e.Message is ErrorEvent) return result;
        }
    }

    /// <summary>Stops taking the helper's output, like an application that is busy.</summary>
    public void PauseReading() => _reading.Reset();

    public void ResumeReading() => _reading.Set();

    /// <summary>Closes the helper's standard input, like a client that went away.</summary>
    public void CloseInput() => _process.StandardInput.Close();

    public bool WaitForExit(TimeSpan timeout) => _process.WaitForExit((int) timeout.TotalMilliseconds);

    public void Kill()
    {
        try
        {
            if (!_process.HasExited) _process.Kill();
        }
        catch (Exception)
        {
            // Already gone.
        }
    }

    public void Dispose()
    {
        _reading.Set();
        Kill();
        _process.WaitForExit(5000);
        _process.Dispose();
    }

    private void ReadLoop()
    {
        try
        {
            var reader = new FrameReader(_process.StandardOutput.BaseStream);
            while (true)
            {
                _reading.Wait();
                var frame = reader.Read();
                if (frame == null) break;
                if (frame.Kind != FrameKind.Json) throw new FramingException("Unexpected binary frame.");
                string json = frame.Text;
                if (!JObject.Parse(json).ContainsKey("event"))
                {
                    _responses.Add(json);
                    continue;
                }
                var message = MessageSerializer.ParseEvent(json);
                byte[]? data = null;
                if (message is PageEvent page && page.ByteLength != null)
                {
                    var dataFrame = reader.Read() ?? throw new FramingException("Missing page data.");
                    if (dataFrame.Kind != FrameKind.Binary) throw new FramingException("Page data is not binary.");
                    if (dataFrame.Payload.Length != page.ByteLength)
                        throw new FramingException("Page data length differs from the announced length.");
                    data = dataFrame.Payload;
                }
                _events.Add(new ReceivedEvent(message, data));
            }
        }
        catch (Exception e)
        {
            ReadError = e;
        }
    }
}
