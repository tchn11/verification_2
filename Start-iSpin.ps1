param(
    [string]$Model = (Join-Path $PSScriptRoot 'properties.pml'),
    [string]$Wish = 'wish'
)

$ErrorActionPreference = 'Stop'
if (-not $env:ISPIN_TCL -or -not (Test-Path -LiteralPath $env:ISPIN_TCL -PathType Leaf)) {
    throw 'Set ISPIN_TCL to the path to ispin.tcl.'
}

$env:ISPIN_TCL = (Resolve-Path -LiteralPath $env:ISPIN_TCL).Path
$modelPath = (Resolve-Path -LiteralPath $Model).Path
Push-Location -LiteralPath (Split-Path -Parent $modelPath)
try {
    & $Wish (Join-Path $PSScriptRoot 'tools\launch_ispin.tcl') (Split-Path -Leaf $modelPath)
    $result = $LASTEXITCODE
} finally {
    Pop-Location
}
exit $result
