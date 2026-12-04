param([string]$DataRoot = "$env:TEMP\native-compare-harness-$PID")
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
& "$root/scripts/build.ps1"
$exe = Join-Path $root "dist/app/智进化AI聚合工作台-原生对照版.exe"
$cli = Join-Path $root "dist/cli/zhijinhua-native-compare.exe"
New-Item -ItemType Directory -Force -Path $DataRoot | Out-Null
@{ runId = "win-harness-$PID"; paths = @($DataRoot) } | ConvertTo-Json | Set-Content (Join-Path $DataRoot "ownership-manifest.json")
$p = Start-Process -FilePath $exe -ArgumentList @("--data-root", $DataRoot) -PassThru
Start-Sleep -Seconds 3
& $cli --data-root $DataRoot status
& $cli --data-root $DataRoot accounts
Stop-Process -Id $p.Id -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force $DataRoot
Write-Host "Windows harness done."