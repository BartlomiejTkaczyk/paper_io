using System;
using System.IO;
using System.Linq;
using System.Reflection;

namespace PaperIo.Host.Tests;

internal static class TestPaths
{
    public static string HostExe => Path.GetFullPath(Metadata("HostExe"));

    public static string ProtocolFixtures => Path.GetFullPath(Metadata("ProtocolFixtures"));

    private static string Metadata(string key) =>
        typeof(TestPaths).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
            .First(a => a.Key == key).Value!;
}

/// <summary>A folder that exists for one test.</summary>
internal sealed class TempDir : IDisposable
{
    public TempDir()
    {
        Path = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "paper_io_tests",
            Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(Path);
    }

    public string Path { get; }

    public string File(string name) => System.IO.Path.Combine(Path, name);

    public void Dispose()
    {
        try
        {
            Directory.Delete(Path, true);
        }
        catch (Exception)
        {
            // Leftovers in the system temp folder do not fail a test.
        }
    }
}
