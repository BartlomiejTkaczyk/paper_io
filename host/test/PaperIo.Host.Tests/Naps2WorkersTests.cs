using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;
using NAPS2.Images.Gdi;
using NAPS2.Scan;
using PaperIo.Host.Engines.Naps2;
using PaperIo.Host.Logging;
using Xunit;

namespace PaperIo.Host.Tests;

/// <summary>
/// The 64-bit TWAIN worker is attached through members of NAPS2.Sdk that are not public. These
/// tests fail when an update of the library renames or removes them, instead of the helper
/// quietly losing 64-bit TWAIN drivers.
/// </summary>
public sealed class Naps2WorkersTests
{
    /// <summary>
    /// How long the library may take to list. A listing normally takes a second or two; on a
    /// computer whose drivers hang it never ends.
    /// </summary>
    private static readonly TimeSpan ListLimit = TimeSpan.FromSeconds(60);

    [Fact]
    public void Both_workers_can_be_attached_to_a_scanning_context()
    {
        using var context = new ScanningContext(new GdiImageContext());
        Naps2Workers.AttachWorkers(context, TestPaths.HostExe,
            Path.Combine(Path.GetDirectoryName(TestPaths.HostExe)!, "NAPS2.Worker.exe"));

        var factory = typeof(ScanningContext)
            .GetProperty("WorkerFactory", BindingFlags.Instance | BindingFlags.NonPublic | BindingFlags.Public)!
            .GetValue(context);
        Assert.NotNull(factory);
        Assert.Equal("NAPS2.Remoting.Worker.WorkerFactory", factory!.GetType().FullName);
    }

    [Twain64ManagerFact]
    public async Task The_library_starts_the_helper_as_its_64_bit_worker_and_tells_it_where_to_log()
    {
        // The whole way: the worker is found, started, announces itself, answers over the
        // library's pipe and got the variables it was to be started with. No scanner is needed.
        using var dir = new TempDir();
        string workerLog = dir.File("worker64.log");
        using var context = new ScanningContext(new GdiImageContext());
        Naps2Workers.AttachWorkers(context, TestPaths.HostExe,
            Path.Combine(Path.GetDirectoryName(TestPaths.HostExe)!, "NAPS2.Worker.exe"),
            new Dictionary<string, string> { { Naps2Workers.LogFileVariable, workerLog } });

        var options = new ScanOptions { Driver = Driver.Twain };
        options.TwainOptions.Dsm = TwainDsm.NewX64;
        var devices = await Listed(new ScanController(context).GetDeviceList(options));

        Assert.NotNull(devices);
        Assert.True(File.Exists(workerLog), "The worker did not open the log file it was given.");
        Assert.Null(Environment.GetEnvironmentVariable(Naps2Workers.LogFileVariable));
    }

    [Twain64ManagerFact]
    public async Task Native_worker_answers_when_the_x86_executable_is_missing()
    {
        using var dir = new TempDir();
        using var context = new ScanningContext(new GdiImageContext());
        var workers = Naps2Workers.SetUp(context, NullLog.Instance, TestPaths.HostExe, dir.File("missing.exe"),
            Naps2Workers.Twain64ManagerPath);
        Assert.Equal(TwainWorkers.X64, workers);
        var options = new ScanOptions { Driver = Driver.Twain };
        options.TwainOptions.Dsm = TwainDsm.NewX64;
        Assert.NotNull(await Listed(new ScanController(context).GetDeviceList(options)));
    }

    [Fact]
    public void Without_the_64_bit_TWAIN_manager_the_64_bit_worker_is_not_used()
    {
        // On such a computer the worker of the library logs the missing manager and never answers.
        using var dir = new TempDir();
        string x86 = Path.Combine(Path.GetDirectoryName(TestPaths.HostExe)!, "NAPS2.Worker.exe");
        string noManager = dir.File("no-manager.dll");
        string manager = dir.File("twaindsm.dll");
        File.WriteAllText(manager, "");

        Assert.Equal(TwainWorkers.X86 | TwainWorkers.X64, WorkersWith(x86, manager));
        Assert.Equal(TwainWorkers.X86, WorkersWith(x86, noManager));
        Assert.Equal(TwainWorkers.None, WorkersWith(dir.File("missing.exe"), noManager));
    }

    private static TwainWorkers WorkersWith(string x86Path, string twain64ManagerPath)
    {
        using var context = new ScanningContext(new GdiImageContext());
        return Naps2Workers.SetUp(context, NullLog.Instance, TestPaths.HostExe, x86Path, twain64ManagerPath);
    }

    /// <summary>
    /// The result of a listing by the real library. One that does not end fails its test; without
    /// the limit it would hold the whole test run, with nothing to say which test it was.
    /// </summary>
    private static async Task<T> Listed<T>(Task<T> listing)
    {
        var first = await Task.WhenAny(listing, Task.Delay(ListLimit));
        Assert.True(first == listing,
            $"The library did not list the scanners within {ListLimit.TotalSeconds} seconds.");
        return await listing;
    }

    [Fact]
    public void After_ready_the_worker_writes_nothing_more_to_its_parent()
    {
        var pipe = new MemoryStream();
        var writer = new Naps2Workers.HandshakeWriter(pipe);
        writer.WriteLine("ready");
        writer.WriteLine("a driver printing something");
        Assert.Equal("ready" + Environment.NewLine, Encoding.ASCII.GetString(pipe.ToArray()));
    }

    [Fact]
    public void A_worker_that_cannot_start_passes_the_reason_to_its_parent()
    {
        var pipe = new MemoryStream();
        var writer = new Naps2Workers.HandshakeWriter(pipe);
        writer.WriteLine("error");
        writer.WriteLine("System.IO.IOException: za\u017c\u00f3\u0142\u0107");
        Assert.Equal("error" + Environment.NewLine + "System.IO.IOException: za????" + Environment.NewLine,
            Encoding.ASCII.GetString(pipe.ToArray()));
    }

    [Fact]
    public void A_log_line_that_only_repeats_is_counted_instead_of_written()
    {
        var log = new RecordingLog();
        ILogger logger = new Naps2Logger(log, "[t] ");
        for (int i = 0; i < 400; i++) logger.LogDebug("NAPS2.TW - DataTransferred");
        logger.LogDebug("NAPS2.TW - TransferReady");
        // Warnings and errors are never folded.
        logger.LogError("bad");
        logger.LogError("bad");

        Assert.Equal(new[]
        {
            "DEBUG [t] NAPS2.TW - DataTransferred",
            "DEBUG [t] NAPS2.TW - DataTransferred (repeated 399 more times)",
            "DEBUG [t] NAPS2.TW - TransferReady",
            "ERROR [t] bad",
            "ERROR [t] bad",
        }, log.Lines);
    }

    [Fact]
    public void Log_lines_carrying_an_exception_flush_repeats_and_are_promoted_to_warnings()
    {
        var log = new RecordingLog();
        ILogger logger = new Naps2Logger(log, "[t] ");
        logger.LogDebug("tick");
        logger.LogDebug("tick");
        logger.LogInformation(new IOException("pipe broken"), "io");
        logger.LogInformation(new IOException("pipe broken"), "io");

        Assert.Equal(4, log.Lines.Count);
        Assert.Equal("DEBUG [t] tick", log.Lines[0]);
        Assert.Equal("DEBUG [t] tick (repeated 1 more times)", log.Lines[1]);
        Assert.StartsWith("WARN [t] io System.IO.IOException: pipe broken", log.Lines[2]);
        Assert.StartsWith("WARN [t] io System.IO.IOException: pipe broken", log.Lines[3]);
    }

    private sealed class RecordingLog : ILog
    {
        public List<string> Lines { get; } = new List<string>();

        public void Debug(string message) => Lines.Add("DEBUG " + message);

        public void Info(string message) => Lines.Add("INFO " + message);

        public void Warn(string message) => Lines.Add("WARN " + message);

        public void Error(string message, Exception? exception = null) => Lines.Add("ERROR " + message);
    }

    [Fact]
    public void The_32_bit_worker_ships_next_to_the_helper()
    {
        Assert.True(File.Exists(Path.Combine(Path.GetDirectoryName(TestPaths.HostExe)!, "NAPS2.Worker.exe")));
    }

    [Fact]
    public void The_worker_log_sits_next_to_the_helper_log()
    {
        Assert.Equal(@"C:\logs\paper_io_host.worker64.log", Naps2Workers.WorkerLogPath(@"C:\logs\paper_io_host.log"));
        Assert.Equal(@"C:\logs\host.worker64", Naps2Workers.WorkerLogPath(@"C:\logs\host"));
    }

    [Fact]
    public async Task Started_as_a_worker_the_helper_announces_itself_and_ends_with_its_parent()
    {
        // NAPS2.Sdk starts a worker as "<exe> worker <parent pid>" and waits for the line "ready".
        using var parent = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
        {
            FileName = "cmd.exe", Arguments = "/c pause", UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true,
        })!;
        using var worker = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
        {
            FileName = TestPaths.HostExe,
            Arguments = Naps2Workers.WorkerArgument + " " + parent.Id,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
        })!;
        try
        {
            var line = worker.StandardOutput.ReadLineAsync();
            var first = await Task.WhenAny(line, Task.Delay(TimeSpan.FromSeconds(20)));
            Assert.True(first == line, "The worker did not announce itself.");
            Assert.Equal("ready", await line);
            Assert.False(worker.HasExited);

            parent.Kill();
            Assert.True(worker.WaitForExit(15000), "The worker outlived its parent.");
        }
        finally
        {
            if (!parent.HasExited) parent.Kill();
            if (!worker.HasExited) worker.Kill();
        }
    }
}

/// <summary>
/// A test that reaches 64-bit TWAIN drivers through the real library. That needs the 64-bit TWAIN
/// manager, which drivers install and Windows does not have; without it the library never answers.
/// On a computer without the manager the test is reported as skipped, with the reason.
/// </summary>
public sealed class Twain64ManagerFactAttribute : FactAttribute
{
    public Twain64ManagerFactAttribute()
    {
        if (!File.Exists(Naps2Workers.Twain64ManagerPath))
            Skip = "The 64-bit TWAIN manager is not installed: " + Naps2Workers.Twain64ManagerPath;
    }
}
