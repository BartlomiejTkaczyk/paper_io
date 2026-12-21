using System;
using System.Runtime.InteropServices;

namespace PaperIo.Host;

/// <summary>
/// Keeps the standard handles out of reach of drivers and child processes. The protocol owns
/// standard output: a driver or library that prints to it would corrupt the stream, and a child
/// that inherits the pipes would keep them open after the helper is gone.
/// </summary>
internal static class NativeStdio
{
    private const int StdInput = -10;
    private const int StdOutput = -11;
    private const int StdError = -12;
    private const uint HandleFlagInherit = 1;
    private const uint GenericReadWrite = 0x80000000 | 0x40000000;
    private const uint FileShareReadWrite = 1 | 2;
    private const uint OpenExisting = 3;
    private static readonly IntPtr InvalidHandle = new IntPtr(-1);

    /// <summary>
    /// Call after the managed streams for the protocol were opened. From then on the process-wide
    /// standard handles point at the null device, and the original pipes are not inherited.
    /// </summary>
    public static void Detach(bool keepInput)
    {
        try
        {
            foreach (int which in new[] { StdInput, StdOutput, StdError })
            {
                IntPtr original = GetStdHandle(which);
                if (original != IntPtr.Zero && original != InvalidHandle)
                    SetHandleInformation(original, HandleFlagInherit, 0);
            }

            IntPtr nul = CreateFileW("NUL", GenericReadWrite, FileShareReadWrite, IntPtr.Zero, OpenExisting, 0,
                IntPtr.Zero);
            if (nul == InvalidHandle) return;
            SetStdHandle(StdOutput, nul);
            SetStdHandle(StdError, nul);
            if (!keepInput) SetStdHandle(StdInput, nul);
        }
        catch (Exception)
        {
            // Best effort: the helper still works without this protection.
        }
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GetStdHandle(int which);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetStdHandle(int which, IntPtr handle);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetHandleInformation(IntPtr handle, uint mask, uint flags);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security,
        uint disposition, uint flags, IntPtr template);
}
