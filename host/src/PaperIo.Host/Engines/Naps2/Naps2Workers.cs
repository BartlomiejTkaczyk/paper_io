using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;
using NAPS2.Images.Gdi;
using NAPS2.Remoting.Worker;
using NAPS2.Scan;
using PaperIo.Host.Logging;

namespace PaperIo.Host.Engines.Naps2;

[Flags]
internal enum TwainWorkers
{
    None = 0,
    X86 = 1,
    X64 = 2,
}

/// <summary>
/// Sets up the worker processes in which NAPS2.Sdk runs TWAIN drivers, so that no driver is ever
/// loaded into the helper itself.
///
/// 32-bit drivers run in NAPS2.Worker.exe, which ships with NAPS2.Sdk. For 64-bit drivers the
/// library expects a worker named NAPS2.exe and offers no public way to name another one, so the
/// factory is created through reflection with this program as the 64-bit worker. Running 64-bit
/// drivers inside the helper is not an option: in NAPS2.Sdk 1.6.1 the second TWAIN operation in
/// the same process hangs.
/// </summary>
internal static class Naps2Workers
{
    /// <summary>First command-line argument NAPS2.Sdk passes to a 64-bit worker.</summary>
    public const string WorkerArgument = "worker";

    /// <summary>Tells a 64-bit worker where to append its log lines.</summary>
    public const string LogFileVariable = "PAPER_IO_HOST_WORKER_LOG";

    private const string X86WorkerFileName = "NAPS2.Worker.exe";

    public static string HostExePath => typeof(Naps2Workers).Assembly.Location;

    public static string X86WorkerPath =>
        Path.Combine(Path.GetDirectoryName(HostExePath) ?? "", X86WorkerFileName);

    /// <summary>
    /// The 64-bit TWAIN manager, through which every 64-bit TWAIN driver is reached. Windows does
    /// not have it; drivers install it. This is where the library looks for it.
    /// </summary>
    public static string Twain64ManagerPath => Path.Combine(Environment.SystemDirectory, "twaindsm.dll");

    public static TwainWorkers SetUp(ScanningContext context, ILog log) =>
        SetUp(context, log, HostExePath, X86WorkerPath, Twain64ManagerPath);

    internal static TwainWorkers SetUp(ScanningContext context, ILog log, string hostPath, string? x86Path,
        string twain64ManagerPath)
    {
        if (!File.Exists(x86Path))
        {
            log.Warn("Missing " + x86Path + ". Only 64-bit TWAIN drivers can be used.");
            x86Path = null;
        }
        // Without the manager a 64-bit worker of NAPS2.Sdk 1.6.1 logs that the library is missing
        // and never answers. A listing would then end only when the helper gives up and exits.
        bool twain64 = File.Exists(twain64ManagerPath);
        if (!twain64)
            log.Info("No 64-bit TWAIN manager at " + twain64ManagerPath + ". 64-bit TWAIN drivers are not asked.");

        var environment = new Dictionary<string, string>();
        if (log is HostLog host && host.FilePath != null)
            environment[LogFileVariable] = WorkerLogPath(host.FilePath);
        try
        {
            AttachWorkers(context, hostPath, x86Path, environment);
            return (x86Path == null ? TwainWorkers.None : TwainWorkers.X86)
                   | (twain64 ? TwainWorkers.X64 : TwainWorkers.None);
        }
        catch (Exception e)
        {
            log.Error("Could not set up the 64-bit TWAIN worker.", e);
        }
        if (x86Path != null)
        {
            try
            {
                context.SetUpWin32Worker();
                return TwainWorkers.X86;
            }
            catch (Exception e)
            {
                log.Error("Could not set up the 32-bit TWAIN worker.", e);
            }
        }
        return TwainWorkers.None;
    }

    /// <summary>"host.log" gives "host.worker64.log", next to it.</summary>
    internal static string WorkerLogPath(string hostLogPath) =>
        Path.Combine(Path.GetDirectoryName(hostLogPath) ?? "",
            Path.GetFileNameWithoutExtension(hostLogPath) + ".worker64" + Path.GetExtension(hostLogPath));

    /// <summary>The reflection part, on its own so a test can tell when a library update breaks it.</summary>
    internal static void AttachWorkers(ScanningContext context, string worker64Path, string? worker32Path,
        Dictionary<string, string>? environment = null)
    {
        if (worker32Path != null && !File.Exists(worker32Path)) throw new FileNotFoundException("Missing " + worker32Path);

        var assembly = typeof(ScanningContext).Assembly;
        var factoryType = assembly.GetType("NAPS2.Remoting.Worker.WorkerFactory", true)!;
        var optionsType = assembly.GetType("NAPS2.Remoting.Worker.WorkerFactoryInitOptions", true)!;
        var contextProperty = typeof(ScanningContext).GetProperty("WorkerFactory",
                                  BindingFlags.Instance | BindingFlags.NonPublic | BindingFlags.Public)
                              ?? throw new MissingMemberException("ScanningContext.WorkerFactory");
        var spareProperty = optionsType.GetProperty("StartSpareWorkers")
                            ?? throw new MissingMemberException("WorkerFactoryInitOptions.StartSpareWorkers");
        var init = factoryType.GetMethod("Init") ?? throw new MissingMemberException("WorkerFactory.Init");

        object factory = Activator.CreateInstance(factoryType, worker64Path, worker32Path, environment)!;
        object options = Activator.CreateInstance(optionsType)!;
        // Workers start on demand; idle spare processes are not worth their memory here.
        spareProperty.SetValue(options, false);
        init.Invoke(factory, new[] { context, options });
        contextProperty.SetValue(context, factory);
    }

    /// <summary>Entry point when NAPS2.Sdk starts this program as "worker &lt;parent pid&gt;".</summary>
    public static int RunWorker(string[] args)
    {
        // NAPS2.Sdk waits for the line "ready" on standard output and reads nothing after it.
        // Keep the pipe for that line, and keep drivers from writing into it. When the worker
        // cannot start, the library reads the reason from the same pipe instead.
        var ready = new HandshakeWriter(Console.OpenStandardOutput());
        NativeStdio.Detach(keepInput: false);
        Console.SetOut(ready);
        Console.SetError(TextWriter.Null);

        var log = new HostLog();
        string? logFile = Environment.GetEnvironmentVariable(LogFileVariable);
        if (!string.IsNullOrEmpty(logFile)) log.Open(logFile);
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
            log.Error("[worker64] Unhandled exception.", e.ExceptionObject as Exception);

        if (args.Length > 1 && int.TryParse(args[1], out int parentId)) ExitWithParent(parentId);

        int exitCode = 0;
        // TWAIN needs a message loop on a single-threaded apartment; WorkerServer runs it here.
        var thread = new Thread(() =>
        {
            try
            {
                using var context = new ScanningContext(new GdiImageContext())
                {
                    Logger = new Naps2Logger(log, "[worker64] "),
                };
                WorkerServer.Run(context).GetAwaiter().GetResult();
            }
            catch (Exception e)
            {
                log.Error("[worker64] The worker failed.", e);
                exitCode = 1;
            }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        log.Dispose();
        return exitCode;
    }

    private static void ExitWithParent(int parentId)
    {
        var watcher = new Thread(() =>
        {
            try
            {
                using var parent = Process.GetProcessById(parentId);
                parent.WaitForExit();
            }
            catch (Exception)
            {
                // The parent is already gone or cannot be watched: do not outlive it.
            }
            Environment.Exit(0);
        }) { IsBackground = true };
        watcher.Start();
    }

    /// <summary>
    /// Lets the first line through. After "ready" everything else is dropped, because nobody
    /// reads it and a full pipe would block the worker. After any other first line, which is how
    /// a start-up failure is announced, the rest goes through too: it is the reason.
    /// </summary>
    internal sealed class HandshakeWriter : TextWriter
    {
        private readonly Stream _output;
        private readonly StringBuilder _firstLine = new StringBuilder();
        private bool _firstLineDone;
        private bool _dropRest;

        public HandshakeWriter(Stream output)
        {
            _output = output;
        }

        public override Encoding Encoding => Encoding.ASCII;

        public override void Write(char value)
        {
            lock (_output)
            {
                if (_dropRest) return;
                _output.WriteByte(value < 128 ? (byte) value : (byte) '?');
                if (!_firstLineDone) _firstLine.Append(value);
                if (value != '\n') return;
                _output.Flush();
                if (_firstLineDone) return;
                _firstLineDone = true;
                _dropRest = _firstLine.ToString().Trim() == "ready";
            }
        }
    }
}
