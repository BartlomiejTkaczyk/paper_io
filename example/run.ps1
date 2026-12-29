# Builds the scanner helper and runs the example with it.
#
# The example lists the scanners of this computer and, after them, the virtual
# ones of virtual_scenario.json, so it can be tried without a scanner.
#
# Usage, from any folder:
#   .\example\run.ps1             real and virtual scanners
#   .\example\run.ps1 -RealOnly   only the scanners of this computer
param(
    [switch] $RealOnly
)

# A tool that is not installed ends the script with an error.
$ErrorActionPreference = 'Stop'

$repository = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repository 'host\src\PaperIo.Host'

# Built every time, so the helper is never older than its sources.
dotnet build $project --nologo --verbosity quiet
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$helper = Join-Path $project 'bin\Debug\net462\paper_io_host.exe'
$defines = @("--dart-define=PAPER_IO_HOST_EXECUTABLE=$helper")
if (-not $RealOnly) {
    $scenario = Join-Path $PSScriptRoot 'virtual_scenario.json'
    $defines += "--dart-define=PAPER_IO_VIRTUAL_SCENARIO=$scenario"
}

Push-Location $PSScriptRoot
try {
    flutter run -d windows @defines
    $code = $LASTEXITCODE
}
finally {
    Pop-Location
}
exit $code
