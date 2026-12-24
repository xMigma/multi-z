@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 >nul

echo ===============================================================================
echo   Multi-Z - Desinstalador para Windows (Pokemon Z / Pokemon Essentials)
echo ===============================================================================
echo.

set "GAME_DIR=%~1"
if "%GAME_DIR%"=="" (
    echo Arrastra la carpeta del juego sobre este archivo .bat o escribe la ruta aqui.
    echo Ejemplo: C:\Users\TuUsuario\LostieLauncher\Pokemon Z
    echo.
    set /p "GAME_DIR=Ruta de la carpeta del juego: "
)

if "%GAME_DIR%"=="" (
    echo ERROR: No se indico ninguna carpeta.
    goto :fail
)

set "GAME_DIR=%GAME_DIR:"=%"
if "%GAME_DIR:~-1%"=="\" set "GAME_DIR=%GAME_DIR:~0,-1%"

if not exist "%GAME_DIR%\Game.exe" (
    echo ERROR: No se encontro Game.exe en:
    echo   %GAME_DIR%
    goto :fail
)

set "MULTIZ_SELF=%~f0"
set "MULTIZ_GAME_DIR=%GAME_DIR%"

powershell -NoProfile -ExecutionPolicy Bypass -Command "$c = [System.IO.File]::ReadAllText($env:MULTIZ_SELF, [System.Text.Encoding]::UTF8); $m = '#__MULTIZ_' + 'PS_BEGIN__'; $idx = $c.IndexOf($m); if ($idx -lt 0) { exit 1 }; Invoke-Expression ($c.Substring($idx + $m.Length))"
if errorlevel 1 goto :fail

echo.
echo Multi-Z desinstalado correctamente. Tu partida y Data\Scripts.rxdata estan intactos.
echo.
if "%MULTIZ_NO_PAUSE%"=="" pause
exit /b 0

:fail
echo.
echo La desinstalacion fallo. Revisa los mensajes anteriores.
echo.
if "%MULTIZ_NO_PAUSE%"=="" pause
exit /b 1

#__MULTIZ_PS_BEGIN__
$ErrorActionPreference = 'Stop'

try {
  $gameDir   = $env:MULTIZ_GAME_DIR
  $mkxpPath  = Join-Path $gameDir 'mkxp.json'
  $bakPath   = Join-Path $gameDir 'mkxp.json.multiz.bak'
  $targetMod = Join-Path $gameDir 'MultiZ'

  # 1. Restore mkxp.json
  if (Test-Path -LiteralPath $bakPath) {
    Move-Item -LiteralPath $bakPath -Destination $mkxpPath -Force
    Write-Host '[1/2] mkxp.json restaurado desde mkxp.json.multiz.bak.'
  } elseif (Test-Path -LiteralPath $mkxpPath) {
    Write-Host 'AVISO: No se encontro mkxp.json.multiz.bak; limpiando entrada de MultiZ en mkxp.json...'
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $text = [System.IO.File]::ReadAllText($mkxpPath, [System.Text.Encoding]::UTF8)
    $eol = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $endsWithNl = $text.EndsWith("`n") -or $text.EndsWith("`r")
    $lines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in ($text -split "`r?`n")) {
      $lines.Add($l)
    }
    if ($endsWithNl -and $lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') {
      $lines.RemoveAt($lines.Count - 1)
    }
    $kept = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in $lines) {
      if ($l -notmatch '^\s*"customScript"\s*:\s*"MultiZ/boot\.rb"\s*,?\s*$' -and $l -notmatch '^\s*"preloadScript"\s*:\s*\[\s*"MultiZ/preload\.rb"\s*\]\s*,?\s*$') {
        $kept.Add($l)
      }
    }
    $out = [string]::Join($eol, $kept) + $(if ($endsWithNl) { $eol } else { '' })
    [System.IO.File]::WriteAllText($mkxpPath, $out, $utf8NoBom)
    Write-Host '[1/2] Entrada de Multi-Z eliminada de mkxp.json.'
  } else {
    Write-Host '[1/2] No se encontro mkxp.json ni backup.'
  }

  # 2. Remove <GameDir>/MultiZ
  if (Test-Path -LiteralPath $targetMod) {
    Remove-Item -LiteralPath $targetMod -Recurse -Force
    Write-Host "[2/2] Carpeta eliminada: $targetMod"
  } else {
    Write-Host '[2/2] La carpeta MultiZ no estaba presente.'
  }

  exit 0
} catch {
  [Console]::Error.WriteLine("ERROR: $($_.Exception.Message)")
  exit 1
}
