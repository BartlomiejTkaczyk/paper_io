using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;

namespace PaperIo.Host.Logging;

internal interface ILog
{
    void Debug(string message);
    void Info(string message);
    void Warn(string message);
    void Error(string message, Exception? exception = null);
}

internal sealed class NullLog : ILog
{
    public static readonly NullLog Instance = new NullLog();

    public void Debug(string message)
    {
    }

    public void Info(string message)
    {
    }

    public void Warn(string message)
    {
    }

    public void Error(string message, Exception? exception = null)
    {
    }
}

/// <summary>
/// Diagnostic log of the helper. The file is named by the client in <c>hello</c>, so lines written
/// earlier are kept in memory and flushed once the file is known. Logging never throws.
/// </summary>
internal sealed class HostLog : ILog, IDisposable
{
    private const int MaxPendingLines = 500;
    private const long RotateAboveBytes = 5 * 1024 * 1024;

    private readonly object _gate = new object();
    private List<string>? _pending = new List<string>();
    private StreamWriter? _writer;

    /// <summary>The file being written, or null while lines are still kept in memory.</summary>
    public string? FilePath { get; private set; }

    /// <summary>Starts writing to <paramref name="path"/>. Returns false if the file cannot be opened.</summary>
    public bool Open(string path)
    {
        lock (_gate)
        {
            try
            {
                var directory = Path.GetDirectoryName(Path.GetFullPath(path));
                if (!string.IsNullOrEmpty(directory)) Directory.CreateDirectory(directory);
                Rotate(path);
                var stream = new FileStream(path, FileMode.Append, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete);
                _writer?.Dispose();
                _writer = new StreamWriter(stream, new UTF8Encoding(false)) { AutoFlush = true };
                FilePath = Path.GetFullPath(path);
                if (_pending != null)
                {
                    foreach (var line in _pending) _writer.WriteLine(line);
                    _pending = null;
                }
                return true;
            }
            catch (Exception)
            {
                return false;
            }
        }
    }

    public void Debug(string message) => Write("DEBUG", message, null);

    public void Info(string message) => Write("INFO ", message, null);

    public void Warn(string message) => Write("WARN ", message, null);

    public void Error(string message, Exception? exception = null) => Write("ERROR", message, exception);

    public void Dispose()
    {
        lock (_gate)
        {
            _writer?.Dispose();
            _writer = null;
        }
    }

    private void Write(string level, string message, Exception? exception)
    {
        var line = DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture) +
                   " " + level + " " + message;
        if (exception != null) line += Environment.NewLine + exception;
        lock (_gate)
        {
            try
            {
                if (_writer != null) _writer.WriteLine(line);
                else if (_pending != null && _pending.Count < MaxPendingLines) _pending.Add(line);
            }
            catch (Exception)
            {
                // A failing log must not take the scan down with it.
            }
        }
    }

    private static void Rotate(string path)
    {
        try
        {
            var info = new FileInfo(path);
            if (!info.Exists || info.Length < RotateAboveBytes) return;
            var old = path + ".old";
            File.Delete(old);
            File.Move(path, old);
        }
        catch (Exception)
        {
            // Keep appending to the current file if it or the previous one is still held open.
        }
    }
}
