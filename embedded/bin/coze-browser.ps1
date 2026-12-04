#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$binDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$cliScript = Resolve-Path (Join-Path $binDir '..\src\cli.cjs')
$portableDir = Resolve-Path (Join-Path $binDir '..\..\..')
$exe = Join-Path $portableDir 'CozeAccountBrowser.exe'
if ($env:COZE_BROWSER_APP -and (Test-Path -LiteralPath $env:COZE_BROWSER_APP)) {
  $exe = $env:COZE_BROWSER_APP
} elseif (-not (Test-Path -LiteralPath $exe)) {
  Write-Error '智进化 AI 聚合工作台尚未安装。'
}
$cli = $cliScript.Path
if (-not (Test-Path -LiteralPath $cli)) {
  $cli = Join-Path $portableDir 'resources\app\src\cli.cjs'
}
$savedNode = $env:ELECTRON_RUN_AS_NODE
$savedGui = $env:COZE_BROWSER_APP
$savedEncoding = [Console]::OutputEncoding
$savedPipelineEncoding = $OutputEncoding
try {
  [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
  $OutputEncoding = [Console]::OutputEncoding
  $env:ELECTRON_RUN_AS_NODE = '1'
  $env:COZE_BROWSER_APP = $exe
  & $exe $cli @args
  exit $LASTEXITCODE
} finally {
  [Console]::OutputEncoding = $savedEncoding
  $OutputEncoding = $savedPipelineEncoding
  if ($null -eq $savedGui) { Remove-Item Env:COZE_BROWSER_APP -ErrorAction SilentlyContinue }
  else { $env:COZE_BROWSER_APP = $savedGui }
  if ($null -eq $savedNode) { Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue }
  else { $env:ELECTRON_RUN_AS_NODE = $savedNode }
}