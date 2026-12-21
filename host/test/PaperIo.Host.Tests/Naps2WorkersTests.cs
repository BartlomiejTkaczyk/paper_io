using System;
using System.IO;
using System.Reflection;
using System.Threading.Tasks;
using NAPS2.Images.Gdi;
using NAPS2.Scan;
using PaperIo.Host.Engines.Naps2;
using Xunit;

namespace PaperIo.Host.Tests;

/// <summary>
/// The 64-bit TWAIN worker is attached through members of NAPS2.Sdk that are not public. These
/// tests fail when an update of the library renames or removes them, instead of the helper
/// quietly losing 64-bit TWAIN drivers.
/// </summary>
public sealed class Naps2WorkersTests
{
    [Fact]
    public void Both_workers_can_be_attached_to_a_scanning_context()
    {
        using var context = new ScanningContext(new GdiImageContext());
        Naps2Workers.AttachBothWorkers(context, TestPaths.HostExe,
            Path.Combine(Path.GetDirectoryName(TestPaths.HostExe)!, "NAPS2.Worker.exe"));

        var factory = typeof(ScanningContext)
            .GetProperty("WorkerFactory", BindingFlags.Instance | BindingFlags.NonPublic | BindingFlags.Public)!
            .GetValue(context);
        Assert.NotNull(factory);
        Assert.Equal("NAPS2.Remoting.Worker.WorkerFactory", factory!.GetType().FullName);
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
