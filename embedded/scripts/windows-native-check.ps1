# Wrapper — run node harness with exit-code propagation.
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $MyInvocation.MyCommand.Path)
try {
  node .\windows-native-check.cjs
  exit $LASTEXITCODE
} finally {
  Pop-Location
}