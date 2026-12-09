<#
.SYNOPSIS
    Actualiza RH-HorasExtras en Windows Server 2019 tras cambios en Git.
#>
param(
    [string]$PhpDir = "C:\php84"
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$PhpExe = Join-Path $PhpDir "php.exe"

$env:PHPRC = $PhpDir
if ($env:Path -notlike "*$PhpDir*") {
    $env:Path = "$PhpDir;$env:Path"
}

Push-Location $ProjectRoot
try {
    & $PhpExe artisan down
    git pull
    composer install --no-dev --no-interaction --optimize-autoloader
    npm install
    npm run build
    & $PhpExe artisan migrate --force
    & $PhpExe artisan config:cache
    & $PhpExe artisan route:cache
    & $PhpExe artisan view:cache
    & $PhpExe artisan up
    Write-Host "Actualización completada." -ForegroundColor Green
}
finally {
    Pop-Location
}
