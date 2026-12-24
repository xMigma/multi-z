@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 >nul

echo ===============================================================================
echo   Multi-Z - Instalador para Windows (Pokemon Z / Pokemon Essentials)
echo ===============================================================================
echo.

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "REPO_ROOT=%%~fI"
set "MOD_SRC=%REPO_ROOT%\mod\MultiZ"

if not exist "%MOD_SRC%\preload.rb" (
    echo ERROR: No se encontro la carpeta del mod en:
    echo   %MOD_SRC%
    goto :fail
)

set "MULTIZ_SELF=%~f0"
set "MULTIZ_GAME_DIR=%~1"
set "MULTIZ_MOD_SRC=%MOD_SRC%"

powershell -NoProfile -ExecutionPolicy Bypass -STA -Command "$c = [System.IO.File]::ReadAllText($env:MULTIZ_SELF, [System.Text.Encoding]::UTF8); $m = '#__MULTIZ_' + 'PS_BEGIN__'; $idx = $c.IndexOf($m); if ($idx -lt 0) { exit 1 }; Invoke-Expression ($c.Substring($idx + $m.Length))"
if errorlevel 1 goto :fail

echo.
echo Multi-Z instalado correctamente!
echo Abre Pokemon Z normalmente y entra a "PvP" desde el menu de pausa (o pulsa F7).
echo.
if "%MULTIZ_NO_PAUSE%"=="" pause
exit /b 0

:fail
echo.
echo La instalacion fallo. Revisa los mensajes anteriores.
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
    if ($cand -and (Test-Path -LiteralPath (Join-Path $cand 'Game.exe')) -and (Test-Path -LiteralPath (Join-Path $cand 'mkxp.json'))) {
      Write-Host "Pokemon Z detectado automaticamente en:"
      Write-Host "  $cand"
      return $cand
    }
  }

  # Open standard Windows folder picker dialog
  try {
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Selecciona la carpeta de Pokemon Z (donde esta Game.exe)'
    $dlg.ShowNewFolderButton = $false
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and $dlg.SelectedPath) {
      return $dlg.SelectedPath.TrimEnd('\')
    }
  } catch {
    # Fallback to console prompt
  }

  Write-Host 'No se detecto automaticamente. Arrastra la carpeta del juego aqui o pega la ruta:'
  $typed = Read-Host 'Ruta de la carpeta de Pokemon Z'
  if (-not $typed) { throw 'Instalacion cancelada (no se selecciono ninguna carpeta).' }
  return $typed.Trim().Trim('"').TrimEnd('\')
}

try {
  $gameDir   = Find-GameDir $env:MULTIZ_GAME_DIR
  $modSrc    = $env:MULTIZ_MOD_SRC
  $mkxpPath  = Join-Path $gameDir 'mkxp.json'
  $bakPath   = Join-Path $gameDir 'mkxp.json.multiz.bak'
  $targetMod = Join-Path $gameDir 'MultiZ'

  if (-not (Test-Path -LiteralPath (Join-Path $gameDir 'Game.exe'))) {
    throw "No se encontro Game.exe en: $gameDir"
  }
  if (-not (Test-Path -LiteralPath $mkxpPath)) {
    throw "No se encontro mkxp.json en: $gameDir"
  }

  # 1. Backup original mkxp.json (only if backup does not exist yet)
  if (-not (Test-Path -LiteralPath $bakPath)) {
    Copy-Item -LiteralPath $mkxpPath -Destination $bakPath -Force
    Write-Host "[1/3] Backup original creado: $bakPath"
  } else {
    Write-Host "[1/3] Backup original ya existe (conservado): $bakPath"
  }

  # 2. Copy mod/MultiZ -> <GameDir>/MultiZ preserving config.json and logs/
  $stashDir = Join-Path ([System.IO.Path]::GetTempPath()) ('multiz_stash_' + [System.Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $stashDir | Out-Null
  $hasCfg = $false
  $hasLogs = $false

  try {
    if (Test-Path -LiteralPath $targetMod) {
      $cfgFile = Join-Path $targetMod 'config.json'
      $logsDir = Join-Path $targetMod 'logs'
      if (Test-Path -LiteralPath $cfgFile) {
        Copy-Item -LiteralPath $cfgFile -Destination (Join-Path $stashDir 'config.json') -Force
        $hasCfg = $true
      }
      if (Test-Path -LiteralPath $logsDir) {
        Copy-Item -LiteralPath $logsDir -Destination (Join-Path $stashDir 'logs') -Recurse -Force
        $hasLogs = $true
      }
      Remove-Item -LiteralPath $targetMod -Recurse -Force
    }

    Copy-Item -LiteralPath $modSrc -Destination $targetMod -Recurse -Force

    if ($hasCfg) {
      Copy-Item -LiteralPath (Join-Path $stashDir 'config.json') -Destination (Join-Path $targetMod 'config.json') -Force
    }
    if ($hasLogs) {
      $dstLogs = Join-Path $targetMod 'logs'
      if (-not (Test-Path -LiteralPath $dstLogs)) {
        New-Item -ItemType Directory -Path $dstLogs | Out-Null
      }
      Get-ChildItem -LiteralPath (Join-Path $stashDir 'logs') -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $dstLogs -Recurse -Force
      }
    }
    # Copy auto-updater + 1-click launcher (Jugar-MultiZ.bat) into game folder
    $updSrc = Join-Path (Split-Path $modSrc -Parent) '..\installers\update.bat'
    if (Test-Path -LiteralPath $updSrc) {
      Copy-Item -LiteralPath $updSrc -Destination (Join-Path $targetMod 'update.bat') -Force
    }
    $launcherPath = Join-Path $gameDir 'Jugar-MultiZ.bat'
    $launcherContent = "@echo off`r`ncall `"%~dp0MultiZ\update.bat`" --launch `"%~dp0`"`r`n"
    $utf8NoBomL = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($launcherPath, $launcherContent, $utf8NoBomL)
  } finally {
    if (Test-Path -LiteralPath $stashDir) {
      Remove-Item -LiteralPath $stashDir -Recurse -Force
    }
  }

  Write-Host "[2/3] Archivos de Multi-Z copiados en: $targetMod"
  Write-Host "      Creado lanzador auto-actualizable: $gameDir\Jugar-MultiZ.bat"
  if ($hasCfg -or $hasLogs) {
    Write-Host '      (Se conservaron config.json y/o logs existentes)'
  }

  # 3. Safely patch mkxp.json preserving all JSONC '//' comments
  function Split-InlineComment([string]$line) {
    $inStr = $false
    $esc = $false
    for ($i = 0; $i -lt $line.Length; $i++) {
      $ch = $line[$i]
      if ($inStr) {
        if ($esc) {
          $esc = $false
        } elseif ($ch -eq '\') {
          $esc = $true
        } elseif ($ch -eq '"') {
          $inStr = $false
        }
      } else {
        if ($ch -eq '"') {
          $inStr = $true
        } elseif ($ch -eq '/' -and ($i + 1) -lt $line.Length -and $line[$i + 1] -eq '/') {
          return @($line.Substring(0, $i), $line.Substring($i))
        }
      }
    }
    return @($line, '')
  }

  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  $text = [System.IO.File]::ReadAllText($mkxpPath, [System.Text.Encoding]::UTF8)
  if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) {
    $text = $text.Substring(1)
  }

  $eol = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
  $endsWithNl = $text.EndsWith("`n") -or $text.EndsWith("`r")
  $lines = New-Object 'System.Collections.Generic.List[string]'
  foreach ($l in ($text -split "`r?`n")) {
    $lines.Add($l)
  }
  if ($endsWithNl -and $lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') {
    $lines.RemoveAt($lines.Count - 1)
  }

  # Remove any legacy MultiZ customScript line from earlier installs
  for ($i = $lines.Count - 1; $i -ge 0; $i--) {
    if ($lines[$i] -match '^\s*"customScript"\s*:\s*"MultiZ/boot\.rb"\s*,?\s*$') {
      $lines.RemoveAt($i)
    }
  }

  $patched = $false
  $activeRe = '^(\s*"preloadScript"\s*:\s*\[)([^\]]*)(\].*)$'

  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^\s*//') { continue }
    $parts = Split-InlineComment $lines[$i]
    if ($parts[0] -match $activeRe) {
      $inner = $Matches[2].Trim()
      if ($inner -notlike '*"MultiZ/preload.rb"*') {
        $newInner = if ($inner -ne '') { $inner + ', "MultiZ/preload.rb"' } else { '"MultiZ/preload.rb"' }
        $lines[$i] = $Matches[1] + $newInner + $Matches[3] + $parts[1]
      }
      $patched = $true
      break
    }
  }

  if (-not $patched) {
    $closeIdx = -1
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
      $parts = Split-InlineComment $lines[$i]
      if ($parts[0].Trim() -eq '}') {
        $closeIdx = $i
        break
      }
    }
    if ($closeIdx -lt 0) {
      throw "No se encontro la llave de cierre '}' en mkxp.json."
    }

    for ($i = $closeIdx - 1; $i -ge 0; $i--) {
      $parts = Split-InlineComment $lines[$i]
      if ($parts[0].Trim() -ne '') {
        $rstripped = $parts[0].TrimEnd()
        $lastCh = $rstripped[$rstripped.Length - 1]
        if ($lastCh -ne '{' -and $lastCh -ne ',') {
          $ws = $parts[0].Substring($rstripped.Length)
          $lines[$i] = $rstripped + ',' + $ws + $parts[1]
        }
        break
      }
    }

    $lines.Insert($closeIdx, '    "preloadScript": ["MultiZ/preload.rb"]')
  }

  $out = [string]::Join($eol, $lines) + $(if ($endsWithNl) { $eol } else { '' })
  [System.IO.File]::WriteAllText($mkxpPath, $out, $utf8NoBom)
  Write-Host '[3/3] mkxp.json parcheado con "preloadScript": ["MultiZ/preload.rb"] (comentarios conservados).'
  exit 0
} catch {
  [Console]::Error.WriteLine("ERROR: $($_.Exception.Message)")
  exit 1
}
