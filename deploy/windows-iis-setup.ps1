<#
.SYNOPSIS
    Configura y publica automáticamente RH-HorasExtras en Windows Server 2019 (IIS + PHP 8.4 + MySQL 8.4).
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\deploy\windows-iis-setup.ps1 -DbPassword "TuPasswordMySQL" -SeedInitial
#>
param(
    [string]$PhpDir = "C:\php84",
    [string]$SiteName = "RH-HorasExtras",
    [int]$Port = 80,
    [string]$DbHost = "127.0.0.1",
    [int]$DbPort = 3306,
    [string]$DbName = "hr-extras",
    [string]$DbUser = "root",
    [Parameter(Mandatory = $true)]
    [string]$DbPassword,
    [string]$AppUrl = "",
    [switch]$SeedInitial
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$PublicPath  = Join-Path $ProjectRoot "public"

# Detiene el script si un comando externo (php, composer, npm) falla.
function Invoke-Step {
    param([string]$Description, [scriptblock]$Command)
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw "Falló: $Description (código de salida $LASTEXITCODE). Revisa el mensaje de arriba."
    }
}

Write-Host "=== 1. Validando prerrequisitos ===" -ForegroundColor Cyan
$PhpExe    = Join-Path $PhpDir "php.exe"
$PhpCgiExe = Join-Path $PhpDir "php-cgi.exe"
$ExtDir    = Join-Path $PhpDir "ext"

if (-not (Test-Path $PhpCgiExe)) {
    throw "No se encontró PHP en $PhpDir. Descomprime PHP 8.4 NTS x64 en $PhpDir primero."
}
if (-not (Test-Path (Join-Path $ExtDir "php_openssl.dll"))) {
    throw "No existe $ExtDir\php_openssl.dll. El .zip de PHP debe quedar descomprimido directo en $PhpDir (php.exe y la carpeta ext juntos)."
}
if (-not (Test-Path "$env:windir\System32\inetsrv\rewrite.dll")) {
    throw "Falta instalar IIS URL Rewrite Module 2.1 (x64): https://www.iis.net/downloads/microsoft/url-rewrite"
}
foreach ($tool in 'composer', 'npm', 'git') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "No se encontró '$tool' en el PATH. Instálalo y abre una PowerShell nueva."
    }
}

Write-Host "=== 2. Configurando $PhpDir\php.ini ===" -ForegroundColor Cyan
$PhpIni = Join-Path $PhpDir "php.ini"
Copy-Item (Join-Path $PhpDir "php.ini-production") $PhpIni -Force
$ini = Get-Content $PhpIni -Raw

# Ruta ABSOLUTA de extensiones: evita que PHP busque en C:\php\ext
$ini = [regex]::Replace($ini, '(?m)^\s*;?\s*extension_dir\s*=.*$', "extension_dir = `"$ExtDir`"")
$ini = $ini -replace '(?m)^\s*;?\s*cgi\.force_redirect\s*=.*$', 'cgi.force_redirect = 0'
$ini = $ini -replace '(?m)^\s*;?\s*cgi\.fix_pathinfo\s*=.*$', 'cgi.fix_pathinfo = 1'
$ini = $ini -replace '(?m)^\s*;?\s*fastcgi\.impersonate\s*=.*$', 'fastcgi.impersonate = 1'
$ini = $ini -replace '(?m)^\s*memory_limit\s*=.*$', 'memory_limit = 512M'
$ini = $ini -replace '(?m)^\s*upload_max_filesize\s*=.*$', 'upload_max_filesize = 10M'
$ini = $ini -replace '(?m)^\s*post_max_size\s*=.*$', 'post_max_size = 12M'
$ini = $ini -replace '(?m)^\s*max_execution_time\s*=.*$', 'max_execution_time = 120'
$ini = $ini -replace '(?m)^\s*;?\s*date\.timezone\s*=.*$', 'date.timezone = America/Mexico_City'
foreach ($ext in 'bcmath','curl','exif','fileinfo','gd','intl','mbstring','openssl','pdo_mysql','zip') {
    # \b + .* tolera comentarios al final de la línea (p. ej. ';extension=exif ; Must be after mbstring')
    $ini = $ini -replace "(?m)^\s*;\s*extension=$ext\b.*$", "extension=$ext"
}
$ini = $ini -replace '(?m)^\s*;\s*zend_extension=opcache\s*$', 'zend_extension=opcache'
Set-Content $PhpIni $ini -Encoding ASCII

# Forzar que ESTE php.ini sea el que se use en esta sesión (y por Composer)
$env:PHPRC = $PhpDir
if ($env:Path -notlike "*$PhpDir*") {
    $env:Path = "$PhpDir;$env:Path"
}

Write-Host "Verificando extensiones de PHP..." -ForegroundColor Cyan
$prevPref = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$phpOutput = & $PhpExe -m 2>&1 | Out-String
$ErrorActionPreference = $prevPref
$missing = @()
foreach ($m in 'bcmath','curl','exif','fileinfo','gd','intl','mbstring','openssl','pdo_mysql','zip') {
    if ($phpOutput -notmatch "(?im)^$m\s*$") { $missing += $m }
}
if ($missing.Count -gt 0) {
    Write-Host $phpOutput -ForegroundColor Yellow
    throw "PHP no pudo cargar: $($missing -join ', '). Revisa que la línea 'extension=<nombre>' esté activa (sin ;) en $PhpIni, que exista $ExtDir\php_<nombre>.dll, y que esté instalado VC++ Redistributable x64 (https://aka.ms/vs/17/release/vc_redist.x64.exe)."
}
Write-Host "Extensiones OK." -ForegroundColor Green

Write-Host "=== 3. Creando base de datos MySQL '$DbName' si no existe ===" -ForegroundColor Cyan
$env:RH_DB_HOST = $DbHost
$env:RH_DB_PORT = "$DbPort"
$env:RH_DB_USER = $DbUser
$env:RH_DB_PASS = $DbPassword
$env:RH_DB_NAME = $DbName
$CreateDbFile = Join-Path $env:TEMP "rh_create_db.php"
@'
<?php
$pdo = new PDO(
    'mysql:host=' . getenv('RH_DB_HOST') . ';port=' . getenv('RH_DB_PORT'),
    getenv('RH_DB_USER'),
    getenv('RH_DB_PASS'),
    [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
);
$db = str_replace('`', '``', getenv('RH_DB_NAME'));
$pdo->exec('CREATE DATABASE IF NOT EXISTS `' . $db . '` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci');
echo "Base de datos verificada.\n";
'@ | Set-Content $CreateDbFile -Encoding ASCII
try {
    Invoke-Step "crear la base de datos (revisa usuario/contraseña de MySQL y que el servicio esté iniciado)" { & $PhpExe $CreateDbFile }
}
finally {
    Remove-Item $CreateDbFile -Force -ErrorAction SilentlyContinue
    Remove-Item Env:\RH_DB_PASS -ErrorAction SilentlyContinue
}

Write-Host "=== 4. Instalando dependencias Composer y compilando frontend (Vite) ===" -ForegroundColor Cyan
Push-Location $ProjectRoot
try {
    Invoke-Step "composer install" { composer install --no-dev --no-interaction --optimize-autoloader }
    Invoke-Step "npm install" { npm install }
    Invoke-Step "npm run build" { npm run build }

    if (-not $AppUrl) {
        $LanIp = (Get-NetIPAddress -AddressFamily IPv4 |
            Where-Object { $_.IPAddress -notlike "127.*" -and $_.IPAddress -notlike "169.254.*" } |
            Select-Object -First 1).IPAddress
        if (-not $LanIp) { $LanIp = "localhost" }
        $AppUrl = if ($Port -eq 80) { "http://$LanIp" } else { "http://${LanIp}:$Port" }
    }

    $EnvFile = Join-Path $ProjectRoot ".env"
    if (-not (Test-Path $EnvFile)) {
        Copy-Item (Join-Path $ProjectRoot ".env.example") $EnvFile
    }
    $envContent = Get-Content $EnvFile -Raw
    $replacements = [ordered]@{
        "APP_NAME"               = '"RH Extras"'
        "APP_ENV"                = "production"
        "APP_DEBUG"              = "false"
        "APP_URL"                = $AppUrl
        "SESSION_SECURE_COOKIE"  = "false"
        "DB_CONNECTION"          = "mysql"
        "DB_HOST"                = $DbHost
        "DB_PORT"                = "$DbPort"
        "DB_DATABASE"            = $DbName
        "DB_USERNAME"            = $DbUser
        "DB_PASSWORD"            = "`"$DbPassword`""
    }
    foreach ($key in $replacements.Keys) {
        $val = $replacements[$key]
        if ($envContent -match "(?m)^$key=") {
            $envContent = [regex]::Replace($envContent, "(?m)^$key=.*$", { param($m) "$key=$val" })
        } else {
            $envContent += "`r`n$key=$val"
        }
    }
    Set-Content $EnvFile $envContent -Encoding UTF8

    # Limpiar symlink Linux previo si existiera
    $StorageLink = Join-Path $PublicPath "storage"
    if (Test-Path $StorageLink) {
        cmd /c rmdir "$StorageLink" 2>$null
        if (Test-Path $StorageLink) { Remove-Item $StorageLink -Force -Recurse }
    }

    if ($envContent -notmatch "(?m)^APP_KEY=base64:.+") {
        Invoke-Step "artisan key:generate" { & $PhpExe artisan key:generate --force }
    }
    Invoke-Step "artisan config:clear" { & $PhpExe artisan config:clear }
    Invoke-Step "artisan migrate (revisa la conexión a MySQL)" { & $PhpExe artisan migrate --force }
    if ($SeedInitial) {
        Invoke-Step "artisan db:seed" { & $PhpExe artisan db:seed --class=InitialAccessSeeder --force }
    }
    Invoke-Step "artisan storage:link" { & $PhpExe artisan storage:link --force }
    Invoke-Step "artisan config:cache" { & $PhpExe artisan config:cache }
    Invoke-Step "artisan route:cache" { & $PhpExe artisan route:cache }
    Invoke-Step "artisan view:cache" { & $PhpExe artisan view:cache }
}
finally {
    Pop-Location
}

Write-Host "=== 5. Asignando permisos NTFS para IIS ===" -ForegroundColor Cyan
icacls $ProjectRoot /grant "IIS_IUSRS:(OI)(CI)RX" "IUSR:(OI)(CI)RX" /T | Out-Null
icacls (Join-Path $ProjectRoot "storage") /grant "IIS_IUSRS:(OI)(CI)M" "IUSR:(OI)(CI)M" /T | Out-Null
icacls (Join-Path $ProjectRoot "bootstrap\cache") /grant "IIS_IUSRS:(OI)(CI)M" "IUSR:(OI)(CI)M" /T | Out-Null

Write-Host "=== 6. Configurando FastCGI y Sitio '$SiteName' en IIS (Puerto $Port) ===" -ForegroundColor Cyan
Import-Module WebAdministration

$existingFastCgi = Get-WebConfigurationProperty -pspath 'MACHINE/WEBROOT/APPHOST' -filter "system.webServer/fastCgi/application[@fullPath='$PhpCgiExe']" -name "fullPath" -ErrorAction SilentlyContinue
if (-not $existingFastCgi) {
    Add-WebConfigurationProperty -pspath 'MACHINE/WEBROOT/APPHOST' -filter "system.webServer/fastCgi" -name "." -value @{
        fullPath = $PhpCgiExe
        activityTimeout = 300
        requestTimeout  = 300
        instanceMaxRequests = 10000
    }
}

if (-not (Get-WebHandler -Name "PHP_via_FastCGI" -ErrorAction SilentlyContinue)) {
    New-WebHandler -Name "PHP_via_FastCGI" -Path "*.php" -Verb "*" -Modules "FastCgiModule" -ScriptProcessor $PhpCgiExe -ResourceType Either | Out-Null
}

if ($Port -eq 80 -and (Get-Website -Name "Default Web Site" -ErrorAction SilentlyContinue)) {
    Stop-Website -Name "Default Web Site" -ErrorAction SilentlyContinue
    Set-ItemProperty "IIS:\Sites\Default Web Site" -Name serverAutoStart -Value $false
}

if (Get-Website -Name $SiteName -ErrorAction SilentlyContinue) {
    Set-ItemProperty "IIS:\Sites\$SiteName" -Name physicalPath -Value $PublicPath
} else {
    New-Website -Name $SiteName -Port $Port -PhysicalPath $PublicPath | Out-Null
}
Start-Website -Name $SiteName

$RuleName = "RH Horas Extras HTTP $Port"
if (-not (Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName $RuleName -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow | Out-Null
}

iisreset /noforce | Out-Null
Write-Host ""
Write-Host "==========================================================" -ForegroundColor Green
Write-Host " DESPLIEGUE COMPLETADO EXITOSAMENTE" -ForegroundColor Green
Write-Host " URL en Red LAN: $AppUrl" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
