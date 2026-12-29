# Runs every test of the repository: the C# tests of the helper program,
# the Dart tests, then the tests of the example. The last of those open its
# window.
#
# The C# tests go first because running them builds paper_io_host.exe,
# which the Dart tests in test/host/ and the example start. A set of tests
# does not run when the one before it fails, or when the build does.
#
# Usage, from any folder:  .\tool\test.ps1

# A tool that is not installed ends the script with an error. Without this
# the script would go on and report the exit code of the tool before it.
$ErrorActionPreference = 'Stop'

$repository = Split-Path -Parent $PSScriptRoot
Push-Location $repository
try {
    dotnet test host/PaperIo.Host.sln
    $code = $LASTEXITCODE
    if ($code -eq 0) {
        flutter test
        $code = $LASTEXITCODE
    }
    if ($code -eq 0) {
        Set-Location example
        flutter test
        $code = $LASTEXITCODE
    }
    if ($code -eq 0) {
        # What example/run.ps1 passes to the example.
        $helper = Join-Path $repository 'host\src\PaperIo.Host\bin\Debug\net462\paper_io_host.exe'
        $scenario = Join-Path $repository 'example\virtual_scenario.json'
        # One file at a time: given several, flutter test starts the example
        # for the first one only.
        foreach ($test in Get-ChildItem integration_test -Filter *_test.dart) {
            flutter test "integration_test/$($test.Name)" -d windows `
                "--dart-define=PAPER_IO_HOST_EXECUTABLE=$helper" `
                "--dart-define=PAPER_IO_VIRTUAL_SCENARIO=$scenario"
            $code = $LASTEXITCODE
            if ($code -ne 0) { break }
        }
    }
}
finally {
    Pop-Location
}
exit $code
