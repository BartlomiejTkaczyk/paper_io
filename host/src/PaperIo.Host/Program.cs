using System;
using System.IO;
using PaperIo.Host.Engines;
using PaperIo.Host.Engines.Naps2;
using PaperIo.Host.Engines.Virtual;
using PaperIo.Host.Logging;

namespace PaperIo.Host;

internal static class Program
{
    private static int Main(string[] args)
    {
        // NAPS2.Sdk starts this same program as its 64-bit worker process.
        if (args.Length > 0 && args[0] == Naps2Workers.WorkerArgument)
            return Naps2Workers.RunWorker(args);

        HostOptions options;
        try
        {
            options = HostOptions.Parse(args);
        }
        catch (ArgumentException)
        {
            return 64;
        }

        var log = new HostLog();
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
            log.Error("Unhandled exception; the helper is going down.", e.ExceptionObject as Exception);

        // Take the protocol streams first, then hide the standard handles from everything else.
        Stream input = ProtocolStreams.OpenInput();
        Stream output = ProtocolStreams.OpenOutput();
        NativeStdio.Detach(keepInput: false);
        Console.SetOut(TextWriter.Null);
        Console.SetError(TextWriter.Null);
        Console.SetIn(TextReader.Null);

        var server = new HostServer(input, output, l => CreateEngine(options, l), log, Environment.Exit, options);
        server.Run();
        return 0;
    }

    private static IScanEngine CreateEngine(HostOptions options, ILog log) => options.Engine switch
    {
        EngineKind.Virtual => CreateVirtualEngine(options, log),
        EngineKind.Naps2AndVirtual =>
            new CombinedEngine(CreateNaps2Engine(options, log), CreateVirtualEngine(options, log), log),
        _ => CreateNaps2Engine(options, log),
    };

    private static Naps2Engine CreateNaps2Engine(HostOptions options, ILog log) =>
        new Naps2Engine(log, options.PreferTwain64, options.ListTimeout);

    private static VirtualEngine CreateVirtualEngine(HostOptions options, ILog log) =>
        new VirtualEngine(options.VirtualScenario == null
            ? VirtualScenario.BuiltIn()
            : VirtualScenario.Load(options.VirtualScenario), log);
}
