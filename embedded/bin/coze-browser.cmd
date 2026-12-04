@echo off
setlocal EnableExtensions
set "BIN_DIR=%~dp0"
for %%I in ("%BIN_DIR%..\src\cli.cjs") do set "CLI_SCRIPT=%%~fI"
for %%I in ("%BIN_DIR%..\..\..") do set "PORTABLE_DIR=%%~fI"
set "COZE_BROWSER_EXE=%PORTABLE_DIR%\CozeAccountBrowser.exe"
if not exist "%COZE_BROWSER_EXE%" if defined COZE_BROWSER_APP set "COZE_BROWSER_EXE=%COZE_BROWSER_APP%"
if not exist "%COZE_BROWSER_EXE%" (
  echo 智进化 AI 聚合工作台尚未安装。 1>&2
  exit /b 1
)
if not exist "%CLI_SCRIPT%" set "CLI_SCRIPT=%PORTABLE_DIR%\resources\app\src\cli.cjs"
set "COZE_BROWSER_APP=%COZE_BROWSER_EXE%"
set "ELECTRON_RUN_AS_NODE=1"
"%COZE_BROWSER_EXE%" "%CLI_SCRIPT%" %*
set "EC=%ERRORLEVEL%"
endlocal & exit /b %EC%