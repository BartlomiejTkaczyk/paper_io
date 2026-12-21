using System;
using Microsoft.Extensions.Logging;
using PaperIo.Host.Logging;

namespace PaperIo.Host.Engines.Naps2;

/// <summary>Sends NAPS2.Sdk's own log lines to the helper's log.</summary>
internal sealed class Naps2Logger : ILogger
{
    private readonly ILog _log;
    private readonly string _prefix;

    public Naps2Logger(ILog log, string prefix = "[naps2] ")
    {
        _log = log;
        _prefix = prefix;
    }

    public IDisposable BeginScope<TState>(TState state) where TState : notnull => NoScope.Instance;

    public bool IsEnabled(LogLevel logLevel) => logLevel != LogLevel.None;

    public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception,
        Func<TState, Exception?, string> formatter)
    {
        string message = _prefix + formatter(state, exception);
        if (logLevel >= LogLevel.Error) _log.Error(message, exception);
        else if (exception != null) _log.Warn(message + " " + exception);
        else if (logLevel == LogLevel.Warning) _log.Warn(message);
        else if (logLevel == LogLevel.Information) _log.Info(message);
        else _log.Debug(message);
    }

    private sealed class NoScope : IDisposable
    {
        public static readonly NoScope Instance = new NoScope();

        public void Dispose()
        {
        }
    }
}
