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

:: Remove surrounding quotes if pasted
set "GAME_DIR=%GAME_DIR:"=%"
:: Remove trailing backslash
if "%GAME_DIR:~-1%"=="\" set "GAME_DIR=%GAME_DIR:~0,-1%"

if not exist "%GAME_DIR%\Game.exe" (
    echo ERROR: No se encontro Game.exe en:
    echo   %GAME_DIR%
    echo Asegurate de indicar la carpeta raiz de Pokemon Z.
    goto :fail
)

if not exist "%GAME_DIR%\mkxp.json" (
    echo ERROR: No se encontro mkxp.json en:
    echo   %GAME_DIR%
    goto :fail
)

set "MULTIZ_SELF=%~f0"
set "MULTIZ_GAME_DIR=%GAME_DIR%"
set "MULTIZ_MOD_SRC=%MOD_SRC%"

powershell -NoProfile -ExecutionPolicy Bypass -Command "$c = [System.IO.File]::ReadAllText($env:MULTIZ_SELF, [System.Text.Encoding]::UTF8); $m = '#__MULTIZ_' + 'PS_BEGIN__'; $idx = $c.IndexOf($m); if ($idx -lt 0) { exit 1 }; Invoke-Expression ($c.Substring($idx + $m.Length))"
if errorlevel 1 goto :fail

echo.
echo Multi-Z instalado correctamente!
echo Abre el juego normalmente y entra a "PvP" desde el menu de pausa (o pulsa F7).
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

try {
  $gameDir   = $env:MULTIZ_GAME_DIR
  $modSrc    = $env:MULTIZ_MOD_SRC
  $mkxpPath  = Join-Path $gameDir 'mkxp.json'
  $bakPath   = Join-Path $gameDir 'mkxp.json.multiz.bak'
  $targetMod = Join-Path $gameDir 'MultiZ'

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
  } finally {
    if (Test-Path -LiteralPath $stashDir) {
      Remove-Item -LiteralPath $stashDir -Recurse -Force
    }
  }

  Write-Host "[2/3] Archivos de Multi-Z copiados en: $targetMod"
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
