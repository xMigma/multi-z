@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 >nul

echo ===============================================================================
echo   Multi-Z - Desinstalador para Windows (Pokemon Z / Pokemon Essentials)
echo ===============================================================================
echo.

set "MULTIZ_SELF=%~f0"
set "MULTIZ_GAME_DIR=%~1"

powershell -NoProfile -ExecutionPolicy Bypass -STA -Command "$c = [System.IO.File]::ReadAllText($env:MULTIZ_SELF, [System.Text.Encoding]::UTF8); $m = '#__MULTIZ_' + 'PS_BEGIN__'; $idx = $c.IndexOf($m); if ($idx -lt 0) { exit 1 }; Invoke-Expression ($c.Substring($idx + $m.Length))"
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

function Find-GameDir([string]$explicitDir) {
  if ($explicitDir) {
    return $explicitDir.Trim().Trim('"').TrimEnd('\')
  }

  $candidates = @(
    (Join-Path $env:USERPROFILE 'LostieLauncher\Pokémon Z'),
    (Join-Path $env:USERPROFILE 'LostieLauncher\Pokemon Z'),
    (Join-Path $env:LOCALAPPDATA 'LostieLauncher\Pokémon Z'),
    (Join-Path $env:LOCALAPPDATA 'LostieLauncher\Pokemon Z')
  )
  foreach ($cand in $candidates) {
    if ($cand -and (Test-Path -LiteralPath (Join-Path $cand 'Game.exe'))) {
      Write-Host "Pokemon Z detectado automaticamente en:"
      Write-Host "  $cand"
      return $cand
    }
  }

  try {
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Selecciona la carpeta de Pokemon Z (donde esta Game.exe)'
    $dlg.ShowNewFolderButton = $false
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and $dlg.SelectedPath) {
      return $dlg.SelectedPath.TrimEnd('\')
    }
  } catch {
  }

  $typed = Read-Host 'Ruta de la carpeta de Pokemon Z'
  if (-not $typed) { throw 'Desinstalacion cancelada (no se selecciono ninguna carpeta).' }
  return $typed.Trim().Trim('"').TrimEnd('\')
}

try {
  $gameDir   = Find-GameDir $env:MULTIZ_GAME_DIR
  $mkxpPath  = Join-Path $gameDir 'mkxp.json'
  $bakPath   = Join-Path $gameDir 'mkxp.json.multiz.bak'
  $targetMod = Join-Path $gameDir 'MultiZ'

  if (-not (Test-Path -LiteralPath (Join-Path $gameDir 'Game.exe'))) {
    throw "No se encontro Game.exe en: $gameDir"
  }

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

  # 2. Remove <GameDir>/MultiZ and Jugar-MultiZ.bat
  $launcherPath = Join-Path $gameDir 'Jugar-MultiZ.bat'
  if (Test-Path -LiteralPath $launcherPath) {
    Remove-Item -LiteralPath $launcherPath -Force
  }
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
