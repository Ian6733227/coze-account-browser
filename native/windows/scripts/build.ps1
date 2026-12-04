param(
  [string]$Configuration = "Release"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Push-Location $root
dotnet restore ZhijinhuaNativeCompare.sln
dotnet test tests/ZhijinhuaNativeCompare.Core.Tests/ZhijinhuaNativeCompare.Core.Tests.csproj -c $Configuration --no-restore
dotnet publish src/ZhijinhuaNativeCompare.App/ZhijinhuaNativeCompare.App.csproj -c $Configuration -r win-x64 --self-contained true -o dist/app
dotnet publish src/ZhijinhuaNativeCompare.Cli/ZhijinhuaNativeCompare.Cli.csproj -c $Configuration -r win-x64 --self-contained true -o dist/cli
Pop-Location
Write-Host "Output: $root/dist"