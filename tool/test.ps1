# Runs every test of the repository: the C# tests of the helper program,
# then the Dart tests.
#
# The C# tests go first because running them builds paper_io_host.exe,
# which the Dart tests in test/host/ start. The Dart tests do not run when
# a C# test fails or the build does.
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
}
finally {
    Pop-Location
}
exit $code
