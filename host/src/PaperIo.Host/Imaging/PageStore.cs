using System;
using System.Globalization;
using System.IO;
using PaperIo.Host.Engines;
using PaperIo.Host.Logging;

namespace PaperIo.Host.Imaging;

/// <summary>An encoded page on disk.</summary>
internal sealed class StoredPage
{
    public int Index { get; set; }
    public string Path { get; set; } = "";
    public long ByteLength { get; set; }

    /// <summary>True for memory delivery: the file is deleted once its bytes are sent.</summary>
    public bool IsTemporary { get; set; }

    public ImageFormatKind Format { get; set; }
    public PageInfo Info { get; set; } = new PageInfo();
}

/// <summary>
/// Encodes the pages of one scan and puts each on disk before anything is sent: into the
/// application's folder for file delivery, or into the temporary folder for memory delivery.
/// </summary>
internal sealed class PageStore
{
    private const int ErrorDiskFull = unchecked((int) 0x80070070);
    private const int ErrorHandleDiskFull = unchecked((int) 0x80070027);

    private readonly OutputSettings _output;
    private readonly string _folder;
    private readonly string _namePrefix;
    private readonly ILog _log;

    public PageStore(OutputSettings output, string tempFolder, int scanId, DateTime startedUtc, ILog log)
    {
        _output = output;
        _log = log;
        if (output.Delivery == Delivery.File)
        {
            _folder = output.Directory ?? throw new ArgumentException("File delivery needs a directory.");
            // The timestamp keeps two scans into the same folder from colliding.
            _namePrefix = output.FileNamePrefix + "-" +
                          startedUtc.ToString("yyyyMMdd'T'HHmmssfff", CultureInfo.InvariantCulture) + "-";
        }
        else
        {
            _folder = Path.Combine(tempFolder, "scan-" + scanId.ToString(CultureInfo.InvariantCulture));
            _namePrefix = "";
        }
    }

    public bool IsTemporary => _output.Delivery == Delivery.Memory;

    /// <summary>Creates the folder pages go to. Throws if it cannot be created.</summary>
    public void Prepare() => Directory.CreateDirectory(_folder);

    public StoredPage Save(ScannedPage page, int index)
    {
        var info = PageEncoder.Describe(page.Image);
        string? path = null;
        try
        {
            var (file, createdPath) = Create(index);
            path = createdPath;
            long byteLength;
            using (file)
            using (var recorder = new RecordingStream(file))
            {
                try
                {
                    PageEncoder.Encode(page.Image, _output.Format, _output.JpegQuality, recorder);
                    recorder.Flush();
                    byteLength = file.Length;
                }
                catch (Exception) when (recorder.WriteFailure != null)
                {
                    // GDI+ hides the real cause behind a generic error; the stream remembers it.
                    throw recorder.WriteFailure;
                }
            }
            return new StoredPage
            {
                Index = index,
                Path = path,
                ByteLength = byteLength,
                IsTemporary = IsTemporary,
                Format = _output.Format,
                Info = info,
            };
        }
        catch (Exception e)
        {
            if (path != null) TryDelete(path);
            if (e is OutOfMemoryException)
                throw new ScanFailureException(ErrorCategory.OutOfResources, "Out of memory while encoding a page.", e);
            if (e is IOException io && (io.HResult == ErrorDiskFull || io.HResult == ErrorHandleDiskFull))
                throw new ScanFailureException(ErrorCategory.OutOfResources,
                    "Out of disk space while writing a page to " + _folder + ".", e);
            throw new ScanFailureException(ErrorCategory.Unknown,
                "Could not write a page to " + _folder + ": " + e.Message, e);
        }
    }

    /// <summary>Removes a temporary page file after its bytes were delivered.</summary>
    public void Delivered(StoredPage page)
    {
        if (page.IsTemporary) TryDelete(page.Path);
    }

    /// <summary>Removes a page file that was written after the scan had already ended.</summary>
    public void Discard(StoredPage page) => TryDelete(page.Path);

    /// <summary>Removes whatever temporary files of this scan are still on disk.</summary>
    public void Cleanup()
    {
        if (!IsTemporary) return;
        try
        {
            if (Directory.Exists(_folder)) Directory.Delete(_folder, true);
        }
        catch (Exception e)
        {
            _log.Warn($"Could not delete temporary files in {_folder}: {e.Message}");
        }
    }

    private (FileStream File, string Path) Create(int index)
    {
        string baseName = _namePrefix + (index + 1).ToString("0000", CultureInfo.InvariantCulture);
        string extension = "." + PageEncoder.Extension(_output.Format);
        for (int attempt = 1;; attempt++)
        {
            string name = attempt == 1 ? baseName : baseName + "-" + attempt.ToString(CultureInfo.InvariantCulture);
            string path = Path.Combine(_folder, name + extension);
            try
            {
                var stream = new FileStream(path, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.Read);
                return (stream, path);
            }
            catch (IOException) when (File.Exists(path) && attempt < 100)
            {
                // Never overwrite an existing file; pick the next free name.
            }
        }
    }

    private void TryDelete(string path)
    {
        try
        {
            File.Delete(path);
        }
        catch (Exception e)
        {
            _log.Warn($"Could not delete {path}: {e.Message}");
        }
    }

    /// <summary>Passes everything through and remembers the first write failure.</summary>
    private sealed class RecordingStream : Stream
    {
        private readonly Stream _inner;

        public RecordingStream(Stream inner)
        {
            _inner = inner;
        }

        public Exception? WriteFailure { get; private set; }

        public override bool CanRead => _inner.CanRead;
        public override bool CanSeek => _inner.CanSeek;
        public override bool CanWrite => _inner.CanWrite;
        public override long Length => _inner.Length;

        public override long Position
        {
            get => _inner.Position;
            set => _inner.Position = value;
        }

        public override void Flush() => Guarded(() => _inner.Flush());

        public override int Read(byte[] buffer, int offset, int count) => _inner.Read(buffer, offset, count);

        public override long Seek(long offset, SeekOrigin origin) => _inner.Seek(offset, origin);

        public override void SetLength(long value) => Guarded(() => _inner.SetLength(value));

        public override void Write(byte[] buffer, int offset, int count) =>
            Guarded(() => _inner.Write(buffer, offset, count));

        private void Guarded(Action action)
        {
            try
            {
                action();
            }
            catch (Exception e)
            {
                WriteFailure ??= e;
                throw;
            }
        }
    }
}
