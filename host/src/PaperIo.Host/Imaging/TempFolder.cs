using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using PaperIo.Host.Logging;

namespace PaperIo.Host.Imaging;

/// <summary>
/// The helper's own folder for temporary page files, inside a root shared by all helper instances.
/// A lock file held open marks the folder as in use, so a later instance can remove what a crashed
/// one left behind without touching a live one. Only folders named exactly as this class names them
/// are ever removed, because the root may be a folder the application shares with other data.
/// </summary>
internal sealed class TempFolder : IDisposable
{
    private const string LockFileName = ".lock";
    private const string FolderPrefix = "host-";
    private static readonly TimeSpan UnlockedGrace = TimeSpan.FromMinutes(1);
    private static readonly Regex OwnName = new Regex("^" + FolderPrefix + "[0-9]+-[0-9a-f]{8}$",
        RegexOptions.CultureInvariant);

    private readonly ILog _log;
    private FileStream? _lock;

    public TempFolder(string root, ILog log)
    {
        _log = log;
        Directory.CreateDirectory(root);
        RemoveStale(root);
        Path = System.IO.Path.Combine(root,
            FolderPrefix + Process.GetCurrentProcess().Id + "-" + Guid.NewGuid().ToString("N").Substring(0, 8));
        Directory.CreateDirectory(Path);
        _lock = new FileStream(System.IO.Path.Combine(Path, LockFileName), FileMode.CreateNew,
            FileAccess.ReadWrite, FileShare.None);
    }

    public static string DefaultRoot => System.IO.Path.Combine(System.IO.Path.GetTempPath(), "paper_io_host");

    public string Path { get; }

    public void Dispose()
    {
        _lock?.Dispose();
        _lock = null;
        TryDelete(Path);
    }

    private void RemoveStale(string root)
    {
        string[] folders;
        try
        {
            folders = Directory.GetDirectories(root, FolderPrefix + "*");
        }
        catch (Exception e)
        {
            _log.Warn("Could not list temporary folders: " + e.Message);
            return;
        }
        foreach (var folder in folders)
        {
            if (!OwnName.IsMatch(System.IO.Path.GetFileName(folder)) || !IsAbandoned(folder)) continue;
            _log.Info("Removing temporary files left by an earlier run: " + folder);
            TryDelete(folder);
        }
    }

    private static bool IsAbandoned(string folder)
    {
        var lockPath = System.IO.Path.Combine(folder, LockFileName);
        try
        {
            if (!File.Exists(lockPath))
            {
                // A crash between creating the folder and locking it leaves it empty. Anything
                // else without a lock is not ours to remove. Another instance may also be
                // between those two steps right now.
                return !Directory.EnumerateFileSystemEntries(folder).Any()
                       && DateTime.UtcNow - Directory.GetCreationTimeUtc(folder) > UnlockedGrace;
            }
            using (new FileStream(lockPath, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            {
                return true;
            }
        }
        catch (IOException)
        {
            return false; // still locked by its owner
        }
        catch (UnauthorizedAccessException)
        {
            return false;
        }
    }

    private void TryDelete(string folder)
    {
        try
        {
            if (Directory.Exists(folder)) Directory.Delete(folder, true);
        }
        catch (Exception e)
        {
            _log.Warn($"Could not delete temporary folder {folder}: {e.Message}");
        }
    }
}
