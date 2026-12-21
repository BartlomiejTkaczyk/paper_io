using System;

namespace PaperIo.Host;

internal enum EngineKind
{
    Naps2,
    Virtual,
}

/// <summary>
/// Command line of the helper. Everything a normal client needs travels in <c>hello</c>; the
/// command line only selects the engine, which tests use to scan without a driver, and holds
/// one switch for diagnosing drivers.
/// </summary>
internal sealed class HostOptions
{
    public const string EngineOption = "--engine=";
    public const string ScenarioOption = "--virtual-scenario=";
    public const string PreferTwain64Option = "--prefer-twain64";

    public EngineKind Engine { get; private set; } = EngineKind.Naps2;

    /// <summary>JSON file describing the virtual scanners. Null selects the built-in ones.</summary>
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
                else throw new ArgumentException($"Unknown engine '{value}'.");
            }
            else if (arg.StartsWith(ScenarioOption, StringComparison.Ordinal))
            {
                options.VirtualScenario = arg.Substring(ScenarioOption.Length);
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
}
