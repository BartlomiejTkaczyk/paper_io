using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using Newtonsoft.Json.Linq;
using PaperIo.Host.Protocol;
using Xunit;

namespace PaperIo.Host.Tests;

/// <summary>
/// Compares the names the helper uses in messages with the list in protocol_fixtures/names.json.
/// The Dart tests (protocol_names_test.dart) compare the client's names with the same list, so a
/// name spelled differently on one side fails there.
///
/// The example messages cannot do that: they do not carry every name. None of them has a
/// "warmingUp" error, for one.
/// </summary>
public sealed class ProtocolNamesTests
{
    private static readonly Dictionary<string, IEnumerable<string>> Own = new Dictionary<string, IEnumerable<string>>
    {
        ["methods"] = Constants(typeof(Methods)),
        ["events"] = Constants(typeof(EventNames)),
        ["technologies"] = ProtocolNames.Technologies.AllNames,
        ["paperSources"] = ProtocolNames.PaperSources.AllNames,
        ["colorModes"] = ProtocolNames.ColorModes.AllNames,
        ["unsupportedResolutionPolicies"] = ProtocolNames.ResolutionPolicies.AllNames,
        ["oversizedPagePolicies"] = ProtocolNames.PagePolicies.AllNames,
        ["formats"] = ProtocolNames.Formats.AllNames,
        ["errorCategories"] = ProtocolNames.Categories.AllNames,
        ["responseErrorCategories"] = Constants(typeof(ProtocolErrors)),
    };

    public static IEnumerable<object[]> Lists() => Own.Keys.Select(list => new object[] { list });

    [Fact]
    public void The_shared_file_has_the_lists_this_test_compares_and_no_other()
    {
        Assert.Equal(Sorted(Own.Keys), Sorted(Shared().Properties().Select(p => p.Name)));
    }

    [Theory]
    [MemberData(nameof(Lists))]
    public void The_names_of_the_helper_are_the_names_of_the_shared_list(string list)
    {
        var shared = Shared()[list]?.Values<string>().Select(name => name!) ?? Enumerable.Empty<string>();
        Assert.Equal(Sorted(shared), Sorted(Own[list]));
    }

    private static JObject Shared() =>
        JObject.Parse(File.ReadAllText(Path.Combine(TestPaths.ProtocolFixtures, "names.json")));

    /// <summary>The names a class holds as text constants.</summary>
    private static IEnumerable<string> Constants(Type type) =>
        type.GetFields(BindingFlags.Public | BindingFlags.Static)
            .Where(f => f.IsLiteral && f.FieldType == typeof(string))
            .Select(f => (string) f.GetRawConstantValue()!)
            .ToList();

    private static List<string> Sorted(IEnumerable<string> names) =>
        names.OrderBy(n => n, StringComparer.Ordinal).ToList();
}
