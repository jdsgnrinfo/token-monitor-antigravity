$ErrorActionPreference = 'Stop'

$repoZipUrl = 'https://github.com/jdsgnrinfo/token-monitor-antigravity/archive/refs/heads/main.zip'
$targetDir = Join-Path $env:USERPROFILE '.gemini\config\plugins\token-monitor'

Write-Host "`nToken Monitor para Google Antigravity — Instalador" -ForegroundColor Cyan

$localPluginDir = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'plugin' } else { '' }
$tempRoot = $null

try {
  if ($localPluginDir -and (Test-Path (Join-Path $localPluginDir 'plugin.json'))) {
    $sourcePluginDir = $localPluginDir
    Write-Host "1/2 Copiando plugin desde carpeta local..." -ForegroundColor Cyan
  } else {
    Write-Host "1/2 Descargando última versión desde GitHub..." -ForegroundColor Cyan
    $tempRoot = Join-Path $env:TEMP ("token-monitor-install-" + [Guid]::NewGuid().ToString('N'))
    $zipPath = "$tempRoot.zip"
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
    Invoke-WebRequest -Uri $repoZipUrl -OutFile $zipPath -UseBasicParsing -TimeoutSec 30
    Expand-Archive -Path $zipPath -DestinationPath $tempRoot -Force
    Remove-Item $zipPath -Force -ErrorAction SilentlyContinue

    $extractedRoot = Get-ChildItem -Path $tempRoot -Directory | Select-Object -First 1
    if (-not $extractedRoot) {
      throw 'No se pudo extraer el paquete descargado.'
    }
    $sourcePluginDir = Join-Path $extractedRoot.FullName 'plugin'
    if (-not (Test-Path (Join-Path $sourcePluginDir 'plugin.json'))) {
      throw 'Estructura del repositorio inválida: falta plugin/plugin.json.'
    }
  }

  Write-Host "2/2 Instalando en $targetDir..." -ForegroundColor Cyan
  $pluginsParent = Split-Path -Parent $targetDir
  if (-not (Test-Path $pluginsParent)) {
    New-Item -ItemType Directory -Path $pluginsParent -Force | Out-Null
  }
  if (Test-Path $targetDir) {
    Remove-Item -Path $targetDir -Recurse -Force
  }
  Copy-Item -Path $sourcePluginDir -Destination $targetDir -Recurse -Force

  Write-Host "`n¡Instalación completada!" -ForegroundColor Green
  Write-Host "`nCómo activarlo en Google Antigravity:" -ForegroundColor Yellow
  Write-Host "  1. En el panel lateral derecho, haz clic en '+' y selecciona 'Token Monitor'."
  Write-Host "  2. Si no aparece de inmediato, ve a Settings -> MCP Servers y reinicia 'token-monitor_token_monitor' (o reinicia Antigravity).`n"
} finally {
  if ($tempRoot -and (Test-Path $tempRoot)) {
    Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}
