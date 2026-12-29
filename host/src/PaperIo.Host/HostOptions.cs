using System;
using System.Globalization;

namespace PaperIo.Host;

internal enum EngineKind
{
    Naps2,
    Virtual,

    /// <summary>The scanners of both in one list.</summary>
    Naps2AndVirtual,
}

/// <summary>
/// Engine selection, diagnostic switches and optional overrides for scan supervision.
/// </summary>
internal sealed class HostOptions
{
    public const string EngineOption = "--engine=";
    public const string ScenarioOption = "--virtual-scenario=";
    public const string PreferTwain64Option = "--prefer-twain64";

    private const string ScanMemoryOption = "--scan-memory-mib=";
    private const string ScanTimeoutOption = "--scan-timeout-seconds=";
    private const string ListTimeoutOption = "--list-timeout-seconds=";
    private const string CapsTimeoutOption = "--caps-timeout-seconds=";

    public static readonly TimeSpan DefaultListTimeout = TimeSpan.FromSeconds(20);

    public long ScanMemoryBytes { get; private set; } = 1536L << 20;

    /// <summary>How long a scan without a driver window may go without progress or a new page.</summary>
    public TimeSpan ScanTimeout { get; private set; } = TimeSpan.FromSeconds(120);

    /// <summary>How long each source of scanners (TWAIN x86, TWAIN x64, WIA) may take to list them.</summary>
    public TimeSpan ListTimeout { get; private set; } = DefaultListTimeout;

    /// <summary>How long reading capabilities may take, not counting the lookup of the scanner id.</summary>
    public TimeSpan CapsTimeout { get; private set; } = TimeSpan.FromSeconds(30);

    public EngineKind Engine { get; private set; } = EngineKind.Naps2;

    /// <summary>
    /// JSON file describing the virtual scanners. Null selects the built-in ones. Without virtual
    /// scanners it is not read.
    /// </summary>
    public string? VirtualScenario { get; private set; }

    /// <summary>
    /// For a TWAIN driver installed in both versions, use the 64-bit one instead of the 32-bit one.
    /// A diagnostic aid: it lets a scanner be tried with its other driver.
    /// </summary>
    public bool PreferTwain64 { get; private set; }

    public static HostOptions Parse(string[] args)
    {
        var options = new HostOptions();
        foreach (var arg in args)
        {
            if (arg.StartsWith(EngineOption, StringComparison.Ordinal))
            {
                string value = arg.Substring(EngineOption.Length);
                if (value == "naps2") options.Engine = EngineKind.Naps2;
                else if (value == "virtual") options.Engine = EngineKind.Virtual;
                else if (value == "naps2+virtual") options.Engine = EngineKind.Naps2AndVirtual;
                else throw new ArgumentException($"Unknown engine '{value}'.");
            }
            else if (arg.StartsWith(ScenarioOption, StringComparison.Ordinal))
            {
                options.VirtualScenario = arg.Substring(ScenarioOption.Length);
            }
            else if (TryPositive(arg, ScanMemoryOption, out int mib))
            {
                options.ScanMemoryBytes = (long) mib << 20;
            }
            else if (TryPositive(arg, ScanTimeoutOption, out int scanSeconds))
            {
                options.ScanTimeout = TimeSpan.FromSeconds(scanSeconds);
            }
            else if (TryPositive(arg, ListTimeoutOption, out int listSeconds))
            {
                options.ListTimeout = TimeSpan.FromSeconds(listSeconds);
            }
            else if (TryPositive(arg, CapsTimeoutOption, out int capsSeconds))
            {
                options.CapsTimeout = TimeSpan.FromSeconds(capsSeconds);
            }
            else if (arg == PreferTwain64Option)
            {
                options.PreferTwain64 = true;
            }
            else
            {
                throw new ArgumentException($"Unknown argument '{arg}'.");
            }
        }
        return options;
    }

    /// <summary>False when <paramref name="arg"/> is another option. Throws when its value is not a positive whole number.</summary>
    private static bool TryPositive(string arg, string option, out int value)
    {
        value = 0;
        if (!arg.StartsWith(option, StringComparison.Ordinal)) return false;
        string text = arg.Substring(option.Length);
        if (!int.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out value) || value <= 0)
            throw new ArgumentException($"'{option}' needs a positive whole number, not '{text}'.");
        return true;
    }
}
