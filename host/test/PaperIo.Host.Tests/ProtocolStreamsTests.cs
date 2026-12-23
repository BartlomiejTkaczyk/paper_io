using System;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
using Xunit;

namespace PaperIo.Host.Tests;

/// <summary>
/// The other tests start the helper with .NET's Process class, which gives it ordinary pipes. The
/// Dart runtime gives pipes opened for overlapped I/O, so these tests open both kinds by hand.
/// </summary>
public sealed class ProtocolStreamsTests
{
    private static readonly TimeSpan Limit = TimeSpan.FromSeconds(10);
    private static readonly TimeSpan LongEnoughToBeWaiting = TimeSpan.FromMilliseconds(300);

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void The_stream_works_in_the_mode_the_pipe_was_opened_in(bool overlapped)
    {
        using var pipe = new TestPipe(PipeDirection.Out, overlapped);
        var input = ProtocolStreams.ForPipe(pipe.ChildHandle, FileAccess.Read);
        Assert.NotNull(input);
        Assert.Equal(overlapped, input!.IsAsync);
    }

    /// <summary>The helper answered the first request and never saw the second one.</summary>
    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Every_read_that_has_to_wait_gets_its_data(bool overlapped)
    {
        using var pipe = new TestPipe(PipeDirection.Out, overlapped);
        var input = ProtocolStreams.ForPipe(pipe.ChildHandle, FileAccess.Read)!;

        foreach (byte round in new byte[] { 1, 2, 3 })
        {
            var buffer = new byte[5];
            var read = Task.Run(() => input.Read(buffer, 0, buffer.Length));
            Assert.False(await EndsWithin(read, LongEnoughToBeWaiting));

            pipe.Parent.Write(new byte[] { round, 2, 3, 4, 5 }, 0, 5);

            Assert.True(await EndsWithin(read, Limit), $"Read {round} did not end.");
            Assert.Equal(5, await read);
            Assert.Equal(new byte[] { round, 2, 3, 4, 5 }, buffer);
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task A_read_that_is_waiting_ends_when_the_other_side_closes_the_pipe(bool overlapped)
    {
        using var pipe = new TestPipe(PipeDirection.Out, overlapped);
        var input = ProtocolStreams.ForPipe(pipe.ChildHandle, FileAccess.Read)!;
        var read = Task.Run(() => input.Read(new byte[5], 0, 5));
        Assert.False(await EndsWithin(read, LongEnoughToBeWaiting));

        pipe.Parent.Dispose();

        Assert.True(await EndsWithin(read, Limit));
        Assert.Equal(0, await read);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task What_is_written_reaches_the_other_side_after_a_flush(bool overlapped)
    {
        using var pipe = new TestPipe(PipeDirection.In, overlapped);
        var output = ProtocolStreams.ForPipe(pipe.ChildHandle, FileAccess.Write)!;

        output.Write(new byte[] { 1, 2, 3, 4 }, 0, 4);
        output.WriteByte(5);
        output.Flush();

        var buffer = new byte[5];
        var read = Task.Run(() =>
        {
            int total = 0;
            while (total < buffer.Length)
            {
                int n = pipe.Parent.Read(buffer, total, buffer.Length - total);
                if (n <= 0) break;
                total += n;
            }
            return total;
        });
        Assert.True(await EndsWithin(read, Limit));
        Assert.Equal(new byte[] { 1, 2, 3, 4, 5 }, buffer);
    }

    [Fact]
    public void A_handle_that_is_not_a_pipe_is_left_to_the_console_streams()
    {
        using var dir = new TempDir();
        using var file = new FileStream(dir.File("not-a-pipe"), FileMode.Create);
        Assert.Null(ProtocolStreams.ForPipe(file.SafeFileHandle.DangerousGetHandle(), FileAccess.Read));
        Assert.Null(ProtocolStreams.ForPipe(IntPtr.Zero, FileAccess.Read));
        Assert.Null(ProtocolStreams.ForPipe(new IntPtr(-1), FileAccess.Read));
    }

    private static async Task<bool> EndsWithin(Task task, TimeSpan limit) =>
        await Task.WhenAny(task, Task.Delay(limit)) == task;

    /// <summary>
    /// A pipe between the test, which plays the application, and a handle like the one the helper
    /// gets as its standard input or output.
    /// </summary>
    private sealed class TestPipe : IDisposable
    {
        private const uint GenericRead = 0x80000000;
        private const uint GenericWrite = 0x40000000;
        private const uint OpenExisting = 3;
        private const uint FileFlagOverlapped = 0x40000000;
        private const int BufferSize = 65536;

        private readonly SafeFileHandle _child;

        /// <param name="parentDirection">Out when the application writes and the helper reads.</param>
        public TestPipe(PipeDirection parentDirection, bool overlapped)
        {
            string name = "paper_io_tests_" + Guid.NewGuid().ToString("N");
            // With a buffer, as the pipes of an application have: without one a write would wait
            // for the other side to read.
            Parent = new NamedPipeServerStream(name, parentDirection, 1, PipeTransmissionMode.Byte,
                PipeOptions.None, BufferSize, BufferSize);
            _child = CreateFileW(@"\\.\pipe\" + name,
                parentDirection == PipeDirection.Out ? GenericRead : GenericWrite, 0, IntPtr.Zero, OpenExisting,
                overlapped ? FileFlagOverlapped : 0, IntPtr.Zero);
            if (_child.IsInvalid)
                throw new IOException("Cannot open the test pipe, error " + Marshal.GetLastWin32Error() + ".");
            Parent.WaitForConnection();
        }

        public NamedPipeServerStream Parent { get; }

        public IntPtr ChildHandle => _child.DangerousGetHandle();

        public void Dispose()
        {
            Parent.Dispose();
            _child.Dispose();
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security,
            uint disposition, uint flags, IntPtr template);
    }
}
