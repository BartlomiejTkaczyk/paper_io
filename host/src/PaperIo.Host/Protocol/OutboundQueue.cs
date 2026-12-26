using System;
using System.Collections.Concurrent;
using System.IO;
using System.Threading;
using PaperIo.Host.Logging;

namespace PaperIo.Host.Protocol;

/// <summary>
/// Everything the helper sends goes through this queue and is written by one thread, in order.
/// A slow client only delays this thread, and the scan keeps going.
/// </summary>
internal sealed class OutboundQueue : IDisposable
{
    private readonly BlockingCollection<Action> _items = new BlockingCollection<Action>();
    private readonly FrameWriter _writer;
    private readonly ILog _log;
    private readonly Action _onBroken;
    private readonly Thread _thread;
    private volatile bool _broken;
    private int _pending;

    /// <param name="onBroken">Called once, on the writer thread, when the client can no longer be reached.</param>
    public OutboundQueue(Stream output, ILog log, Action onBroken)
    {
        _writer = new FrameWriter(output);
        _log = log;
        _onBroken = onBroken;
        _thread = new Thread(Run) { IsBackground = true, Name = "paper_io outbound" };
        _thread.Start();
    }

    public void Send(string json) => TryEnqueue(() => Write(() => _writer.WriteJson(json)));

    /// <summary>True while something queued has not been written yet.</summary>
    public bool IsBusy => Volatile.Read(ref _pending) > 0;

    /// <summary>Waits until everything queued so far was handled. Returns false on timeout.</summary>
    public bool Drain(TimeSpan timeout)
    {
        if (Thread.CurrentThread == _thread) return true;
        using (var done = new ManualResetEventSlim(false))
        {
            // ReSharper disable once AccessToDisposedClosure
            Action signal = () =>
            {
                try
                {
                    done.Set();
                }
                catch (ObjectDisposedException)
                {
                }
            };
            if (!TryEnqueue(signal)) return true;
            return done.Wait(timeout);
        }
    }

    public void Dispose()
    {
        _items.CompleteAdding();
    }

    private bool TryEnqueue(Action item)
    {
        Interlocked.Increment(ref _pending);
        try
        {
            _items.Add(item);
            return true;
        }
        catch (InvalidOperationException)
        {
            Interlocked.Decrement(ref _pending);
            return false; // shutting down
        }
    }

    private void Run()
    {
        foreach (var item in _items.GetConsumingEnumerable())
        {
            try
            {
                item();
            }
            catch (Exception e)
            {
                _log.Error("Outbound action failed.", e);
            }
            finally
            {
                Interlocked.Decrement(ref _pending);
            }
        }
    }

    private void Write(Action write)
    {
        if (_broken) return;
        try
        {
            write();
        }
        catch (Exception e)
        {
            // After a partial frame the stream is unusable, whatever the cause.
            _broken = true;
            _log.Error("Could not write to the client; the connection is considered lost.", e);
            _onBroken();
        }
    }
}
