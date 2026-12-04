param([string]$Configuration = "Release", [string]$DistId = ("local-" + [guid]::NewGuid().ToString("N")))
$ErrorActionPreference = "Stop"
if ($DistId -notmatch '^[A-Za-z0-9_-]+$') { throw "Invalid owned dist ID" }
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$dist = Join-Path $root "dist/$DistId"
if (Test-Path $dist) { throw "Dist directory must be newly created" }
New-Item -ItemType Directory $dist | Out-Null
@{ scope = 'native-comparison-build'; root = $dist; id = $DistId } | ConvertTo-Json | Set-Content (Join-Path $dist 'ownership-manifest.json')
Push-Location $root
try {
  dotnet restore ZhijinhuaNativeCompare.sln | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "restore failed $LASTEXITCODE" }
  dotnet test tests/ZhijinhuaNativeCompare.Core.Tests/ZhijinhuaNativeCompare.Core.Tests.csproj -c $Configuration --no-restore | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "unit tests failed $LASTEXITCODE" }
  dotnet publish src/ZhijinhuaNativeCompare.App/ZhijinhuaNativeCompare.App.csproj -c $Configuration -r win-x64 --self-contained true -o (Join-Path $dist "app") | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "app publish failed $LASTEXITCODE" }
  dotnet publish src/ZhijinhuaNativeCompare.Cli/ZhijinhuaNativeCompare.Cli.csproj -c $Configuration -r win-x64 --self-contained true -o (Join-Path $dist "cli") | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "CLI publish failed $LASTEXITCODE" }
} finally { Pop-Location }
Write-Host "Owned output: $dist"
Write-Output $dist
