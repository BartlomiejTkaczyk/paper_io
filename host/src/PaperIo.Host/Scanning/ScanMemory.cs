using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace PaperIo.Host.Scanning;

/// <summary>
/// The TWAIN sender and receiver can both buffer images. Count private bytes across this host
/// and its direct workers only. A worker can disappear at any point during a sample.
/// </summary>
internal static class ScanMemory
{
    private const uint SnapshotProcesses = 2;

    public static long PrivateBytes()
    {
        using var host = Process.GetCurrentProcess();
        long bytes = host.PrivateMemorySize64;
        // The 64-bit worker is a copy of this program, whatever its file is called.
        string hostName = host.ProcessName;
        using var snapshot = CreateToolhelp32Snapshot(SnapshotProcesses, 0);
        if (snapshot.IsInvalid) throw new Win32Exception();
        var entry = new ProcessEntry { Size = (uint) Marshal.SizeOf<ProcessEntry>() };
        if (!Process32FirstW(snapshot, ref entry)) throw new Win32Exception();
        do
        {
            if (entry.ParentId != host.Id || !IsWorker(entry.Name, hostName)) continue;
            try
            {
                using var worker = Process.GetProcessById(entry.Id);
                if (worker.StartTime >= host.StartTime) bytes += worker.PrivateMemorySize64;
            }
            catch (Exception ex) when (ex is ArgumentException or InvalidOperationException or Win32Exception)
            {
                // A short-lived worker may already be gone.
            }
        } while (Process32NextW(snapshot, ref entry));
        return bytes;
    }

    /// <param name="exeName">File name from the process snapshot, with its extension.</param>
    /// <param name="hostName">This process's name, without the extension.</param>
    internal static bool IsWorker(string exeName, string hostName)
    {
        string name = Path.GetFileNameWithoutExtension(exeName);
        return string.Equals(name, "NAPS2.Worker", StringComparison.OrdinalIgnoreCase) ||
               string.Equals(name, hostName, StringComparison.OrdinalIgnoreCase);
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ProcessEntry
    {
        public uint Size, Usage;
        public int Id;
        public UIntPtr HeapId;
        public uint ModuleId, Threads;
        public int ParentId, Priority;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern SafeFileHandle CreateToolhelp32Snapshot(uint flags, uint processId);

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    private static extern bool Process32FirstW(SafeFileHandle snapshot, ref ProcessEntry entry);

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    private static extern bool Process32NextW(SafeFileHandle snapshot, ref ProcessEntry entry);
}
