using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace PaperIo.Host;

/// <summary>
/// Opens standard input and output for the protocol.
///
/// The Dart runtime gives a child process pipes opened for overlapped I/O; .NET, Python and a
/// command line give ordinary ones. The stream from Console.OpenStandardInput never wakes up on
/// an overlapped pipe once it has to wait for data, so the helper answered only a request that
/// was already there when it started reading. A pipe is therefore read and written through a
/// FileStream in the mode the pipe was opened in.
/// </summary>
internal static class ProtocolStreams
{
    private const int StdInput = -10;
    private const int StdOutput = -11;
    private const int FileTypePipe = 3;
    private const int FileModeInformation = 16;

    // FILE_SYNCHRONOUS_IO_ALERT and FILE_SYNCHRONOUS_IO_NONALERT.
    private const uint SynchronousIo = 0x10 | 0x20;
    private const int BufferSize = 4096;
    private static readonly IntPtr InvalidHandle = new IntPtr(-1);

    public static Stream OpenInput() =>
        ForPipe(GetStdHandle(StdInput), FileAccess.Read) ?? Console.OpenStandardInput();

    public static Stream OpenOutput() =>
        ForPipe(GetStdHandle(StdOutput), FileAccess.Write) ?? Console.OpenStandardOutput();

    /// <summary>
    /// Null when <paramref name="handle"/> is not a pipe. The stream does not close the handle.
    /// </summary>
    internal static FileStream? ForPipe(IntPtr handle, FileAccess access)
    {
        if (handle == IntPtr.Zero || handle == InvalidHandle || GetFileType(handle) != FileTypePipe) return null;
        return new FileStream(new SafeFileHandle(handle, ownsHandle: false), access, BufferSize,
            IsOverlapped(handle));
    }

    /// <summary>
    /// When the system does not tell, the pipe is taken for an ordinary one: a FileStream that is
    /// not asynchronous works on both kinds.
    /// </summary>
    private static bool IsOverlapped(IntPtr handle) =>
        NtQueryInformationFile(handle, out _, out uint mode, sizeof(uint), FileModeInformation) == 0 &&
        (mode & SynchronousIo) == 0;

    [StructLayout(LayoutKind.Sequential)]
    private struct IoStatusBlock
    {
        public IntPtr Status;
        public IntPtr Information;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GetStdHandle(int which);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern int GetFileType(IntPtr handle);

    [DllImport("ntdll.dll")]
    private static extern int NtQueryInformationFile(IntPtr handle, out IoStatusBlock status, out uint mode,
        int length, int informationClass);
}
