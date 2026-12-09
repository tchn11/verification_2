param([string]$Python = 'python')

$ErrorActionPreference = 'Stop'
& $Python (Join-Path $PSScriptRoot 'run_tests.py')
exit $LASTEXITCODE
