@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 >nul

:: =============================================================================
:: Multi-Z Auto-Updater & Launcher for Windows
:: Checks GitHub for new commits (<0.5s when up to date), updates MultiZ/
:: preserving config.json & logs/, and optionally launches Game.exe.
:: Usage:
::   update.bat                 -> Updates Multi-Z in detected/current game dir
::   update.bat --launch        -> Updates if needed, then launches Game.exe
::   update.bat "C:\...\Pokemon Z" [--launch]
:: =============================================================================

set "MULTIZ_SELF=%~f0"
set "MULTIZ_LAUNCH=0"
set "MULTIZ_GAME_DIR="

:parse_args
if "%~1"=="" goto :args_done
if /I "%~1"=="--launch" (
    set "MULTIZ_LAUNCH=1"
) else if /I "%~1"=="--force" (
    set "MULTIZ_FORCE=1"
) else if "%MULTIZ_GAME_DIR%"=="" (
    set "MULTIZ_GAME_DIR=%~1"
)
shift
goto :parse_args
:args_done

:: If placed directly inside the game folder next to Game.exe, use that folder
if "%MULTIZ_GAME_DIR%"=="" (
    if exist "%~dp0Game.exe" (
        set "MULTIZ_GAME_DIR=%~dp0"
    )
)

powershell -NoProfile -ExecutionPolicy Bypass -STA -Command "$c = [System.IO.File]::ReadAllText($env:MULTIZ_SELF, [System.Text.Encoding]::UTF8); $m = '#__MULTIZ_' + 'PS_BEGIN__'; $idx = $c.IndexOf($m); if ($idx -lt 0) { exit 1 }; Invoke-Expression ($c.Substring($idx + $m.Length))"
set "UPD_RC=%ERRORLEVEL%"

if "%MULTIZ_LAUNCH%"=="1" (
    if exist "%~dp0Game.exe" (
        pushd "%~dp0"
        start "" "Game.exe"
        popd
        exit /b 0
    )
    if not "%MULTIZ_GAME_DIR%"=="" if exist "%MULTIZ_GAME_DIR%\Game.exe" (
        pushd "%MULTIZ_GAME_DIR%"
        start "" "Game.exe"
        popd
        exit /b 0
    )
)

if not "%UPD_RC%"=="0" (
    echo.
    echo No se pudo completar la actualizacion. Revisa el mensaje anterior.
    if "%MULTIZ_NO_PAUSE%"=="" pause
    exit /b 1
)

if "%MULTIZ_NO_PAUSE%"=="" if not "%MULTIZ_LAUNCH%"=="1" pause
exit /b 0

#__MULTIZ_PS_BEGIN__
$ErrorActionPreference = 'Stop'

$repoOwner = 'xMigma'
$repoName  = 'multi-z'
$branch    = 'main'
$commitUrl = "https://api.github.com/repos/$repoOwner/$repoName/commits/$branch"
$zipUrl    = "https://github.com/$repoOwner/$repoName/archive/refs/heads/$branch.zip"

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
      return $cand
    }
  }
  throw 'No se encontro la carpeta de Pokemon Z. Ejecuta primero installers\install.bat.'
}

function Ensure-PreloadHook([string]$mkxpPath) {
  if (-not (Test-Path -LiteralPath $mkxpPath)) { return }
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  $text = [System.IO.File]::ReadAllText($mkxpPath, [System.Text.Encoding]::UTF8)
  if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
  $eol = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
  $endsWithNl = $text.EndsWith("`n") -or $text.EndsWith("`r")
  $lines = New-Object 'System.Collections.Generic.List[string]'
  foreach ($l in ($text -split "`r?`n")) { $lines.Add($l) }
  if ($endsWithNl -and $lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') {
    $lines.RemoveAt($lines.Count - 1)
  }

  for ($i = $lines.Count - 1; $i -ge 0; $i--) {
    if ($lines[$i] -match '^\s*"customScript"\s*:\s*"MultiZ/boot\.rb"\s*,?\s*$') {
      $lines.RemoveAt($i)
    }
  }

  $already = $false
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -notmatch '^\s*//' -and $lines[$i] -match '"MultiZ/preload\.rb"') {
      $already = $true
      break
    }
  }
  if ($already) {
    $out = [string]::Join($eol, $lines) + $(if ($endsWithNl) { $eol } else { '' })
    [System.IO.File]::WriteAllText($mkxpPath, $out, $utf8NoBom)
    return
  }

  $closeIdx = -1
  for ($i = $lines.Count - 1; $i -ge 0; $i--) {
    if ($lines[$i].Trim() -eq '}') { $closeIdx = $i; break }
  }
  if ($closeIdx -ge 0) {
    for ($i = $closeIdx - 1; $i -ge 0; $i--) {
      $s = ($lines[$i] -replace '//.*$', '').Trim()
      if ($s -ne '') {
        if (-not $s.EndsWith('{') -and -not $s.EndsWith(',')) {
          $lines[$i] = $lines[$i].TrimEnd() + ','
        }
        break
      }
    }
    $lines.Insert($closeIdx, '    "preloadScript": ["MultiZ/preload.rb"]')
    $out = [string]::Join($eol, $lines) + $(if ($endsWithNl) { $eol } else { '' })
    [System.IO.File]::WriteAllText($mkxpPath, $out, $utf8NoBom)
  }
}

try {
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $gameDir   = Find-GameDir $env:MULTIZ_GAME_DIR
  $targetMod = Join-Path $gameDir 'MultiZ'
  $shaFile   = Join-Path $targetMod '.commit_sha'
  $mkxpPath  = Join-Path $gameDir 'mkxp.json'
  $launchMode = ($env:MULTIZ_LAUNCH -eq '1')
  $forceMode  = ($env:MULTIZ_FORCE -eq '1')

  $localSha = ''
  if (Test-Path -LiteralPath $shaFile) {
    $localSha = ([System.IO.File]::ReadAllText($shaFile)).Trim()
  }

  Write-Host 'Comprobando actualizaciones de Multi-Z...'
  $remoteSha = ''
  try {
    $headers = @{ 'User-Agent' = 'MultiZ-Updater' }
    $resp = Invoke-RestMethod -Uri $commitUrl -Headers $headers -TimeoutSec 4
    if ($resp -and $resp.sha) { $remoteSha = $resp.sha.Trim() }
  } catch {
    if ($launchMode) {
      Write-Host 'Sin conexion para comprobar actualizaciones. Abriendo Pokemon Z...'
      exit 0
    }
    throw "No se pudo conectar con GitHub: $($_.Exception.Message)"
  }

  if (-not $forceMode -and $remoteSha -and $localSha -and ($remoteSha -eq $localSha) -and (Test-Path -LiteralPath (Join-Path $targetMod 'loader.rb'))) {
    Write-Host "Multi-Z ya esta actualizado ($($remoteSha.Substring(0,7)))."
    exit 0
  }

  Write-Host "Descargando nueva version de Multi-Z ($($remoteSha.Substring(0,7)))..."
  $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('multiz_upd_' + [System.Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmpDir | Out-Null

  try {
    $zipPath = Join-Path $tmpDir 'main.zip'
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing -TimeoutSec 20
    $extractDir = Join-Path $tmpDir 'extracted'
    Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force

    $repoDir = Get-ChildItem -LiteralPath $extractDir -Directory | Select-Object -First 1
    if (-not $repoDir) { throw 'El archivo descargado no contiene la carpeta del repositorio.' }
    $newModSrc = Join-Path $repoDir.FullName 'mod\MultiZ'
    if (-not (Test-Path -LiteralPath (Join-Path $newModSrc 'preload.rb'))) {
      throw 'No se encontro mod\MultiZ\preload.rb en la descarga.'
    }

    # Preserve config.json and logs/
    $stashDir = Join-Path $tmpDir 'stash'
    New-Item -ItemType Directory -Path $stashDir | Out-Null
    $hasCfg = $false
    $hasLogs = $false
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

    Copy-Item -LiteralPath $newModSrc -Destination $targetMod -Recurse -Force
    if ($hasCfg) {
      Copy-Item -LiteralPath (Join-Path $stashDir 'config.json') -Destination (Join-Path $targetMod 'config.json') -Force
    }
    if ($hasLogs) {
      $dstLogs = Join-Path $targetMod 'logs'
      if (-not (Test-Path -LiteralPath $dstLogs)) { New-Item -ItemType Directory -Path $dstLogs | Out-Null }
      Get-ChildItem -LiteralPath (Join-Path $stashDir 'logs') -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $dstLogs -Recurse -Force
      }
    }

    Ensure-PreloadHook $mkxpPath

    if ($remoteSha) {
      $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
      [System.IO.File]::WriteAllText($shaFile, $remoteSha, $utf8NoBom)
    }

    # Refresh helper copy of update.bat inside MultiZ/
    $newUpd = Join-Path $repoDir.FullName 'installers\update.bat'
    if (Test-Path -LiteralPath $newUpd) {
      Copy-Item -LiteralPath $newUpd -Destination (Join-Path $targetMod 'update.bat') -Force
    }

    Write-Host "Multi-Z actualizado correctamente a $($remoteSha.Substring(0,7))!"
  } finally {
    if (Test-Path -LiteralPath $tmpDir) {
      Remove-Item -LiteralPath $tmpDir -Recurse -Force
    }
  }
  exit 0
} catch {
  [Console]::Error.WriteLine("AVISO Multi-Z updater: $($_.Exception.Message)")
  if ($env:MULTIZ_LAUNCH -eq '1') { exit 0 }
  exit 1
}
