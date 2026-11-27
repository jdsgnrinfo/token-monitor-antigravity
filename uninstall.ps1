$ErrorActionPreference = 'Stop'

$targetDir = Join-Path $env:USERPROFILE '.gemini\config\plugins\token-monitor'

if (Test-Path $targetDir) {
  Remove-Item -Path $targetDir -Recurse -Force
  Write-Host "Token Monitor desinstalado correctamente de $targetDir." -ForegroundColor Green
  Write-Host "Reinicia Google Antigravity (o cierra la pestaña del panel lateral) para completar la limpieza." -ForegroundColor Yellow
} else {
  Write-Host "Token Monitor no estaba instalado en $targetDir." -ForegroundColor Yellow
}
