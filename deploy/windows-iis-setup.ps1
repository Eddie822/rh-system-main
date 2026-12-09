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

Write-Host "=== 1. Validando prerrequisitos ===" -ForegroundColor Cyan
$PhpExe    = Join-Path $PhpDir "php.exe"
$PhpCgiExe = Join-Path $PhpDir "php-cgi.exe"

if (-not (Test-Path $PhpCgiExe)) {
    throw "No se encontró PHP en $PhpDir. Descomprime PHP 8.4 NTS x64 en $PhpDir primero."
}
if (-not (Test-Path "$env:windir\System32\inetsrv\rewrite.dll")) {
    throw "Falta instalar IIS URL Rewrite Module 2.1 (x64): https://www.iis.net/downloads/microsoft/url-rewrite"
}

Write-Host "=== 2. Configurando $PhpDir\php.ini ===" -ForegroundColor Cyan
$PhpIni = Join-Path $PhpDir "php.ini"
if (-not (Test-Path $PhpIni)) {
    Copy-Item (Join-Path $PhpDir "php.ini-production") $PhpIni -Force
}
$ini = Get-Content $PhpIni -Raw
$ini = $ini -replace ';?\s*extension_dir\s*=\s*"ext"', 'extension_dir = "ext"'
$ini = $ini -replace ';?\s*cgi\.force_redirect\s*=\s*1', 'cgi.force_redirect = 0'
$ini = $ini -replace ';?\s*cgi\.fix_pathinfo\s*=\s*0', 'cgi.fix_pathinfo = 1'
$ini = $ini -replace ';?\s*fastcgi\.impersonate\s*=\s*0', 'fastcgi.impersonate = 1'
$ini = $ini -replace 'memory_limit\s*=\s*\S+', 'memory_limit = 512M'
$ini = $ini -replace 'upload_max_filesize\s*=\s*\S+', 'upload_max_filesize = 10M'
$ini = $ini -replace 'post_max_size\s*=\s*\S+', 'post_max_size = 12M'
$ini = $ini -replace 'max_execution_time\s*=\s*\S+', 'max_execution_time = 120'
$ini = $ini -replace ';?\s*date\.timezone\s*=.*', 'date.timezone = America/Mexico_City'
foreach ($ext in 'bcmath','curl','exif','fileinfo','gd','intl','mbstring','openssl','pdo_mysql','zip') {
    $ini = $ini -replace ";\s*extension=$ext", "extension=$ext"
}
$ini = $ini -replace ';\s*zend_extension=opcache', 'zend_extension=opcache'
Set-Content $PhpIni $ini -Encoding ASCII

# Asegurar C:\php84 en PATH de la sesión actual
if ($env:Path -notlike "*$PhpDir*") {
    $env:Path = "$PhpDir;$env:Path"
}

Write-Host "=== 3. Creando base de datos MySQL '$DbName' si no existe ===" -ForegroundColor Cyan
$CreateDbPhp = @"
`$pdo = new PDO('mysql:host=$DbHost;port=$DbPort', '$DbUser', '$DbPassword', [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
`$pdo->exec('CREATE DATABASE IF NOT EXISTS ``$DbName`` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;');
echo "Base de datos verificada.\n";
"@
& $PhpExe -r $CreateDbPhp

Write-Host "=== 4. Instalando dependencias Composer y compilando frontend (Vite) ===" -ForegroundColor Cyan
Push-Location $ProjectRoot
try {
    composer install --no-dev --no-interaction --optimize-autoloader
    npm install
    npm run build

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
    $replacements = @{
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
            $envContent = [regex]::Replace($envContent, "(?m)^$key=.*$", "$key=$val")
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
        & $PhpExe artisan key:generate --force
    }
    & $PhpExe artisan config:clear
    & $PhpExe artisan migrate --force
    if ($SeedInitial) {
        & $PhpExe artisan db:seed --class=InitialAccessSeeder --force
    }
    & $PhpExe artisan storage:link --force
    & $PhpExe artisan config:cache
    & $PhpExe artisan route:cache
    & $PhpExe artisan view:cache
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

# Permitir HTTP_AUTHORIZATION en URL Rewrite si no está registrado
$allowedVars = Get-WebConfigurationProperty -pspath 'MACHINE/WEBROOT/APPHOST' -filter "system.webServer/rewrite/allowedServerVariables/add[@name='HTTP_AUTHORIZATION']" -name "name" -ErrorAction SilentlyContinue
if (-not $allowedVars) {
    Add-WebConfigurationProperty -pspath 'MACHINE/WEBROOT/APPHOST' -filter "system.webServer/rewrite/allowedServerVariables" -name "." -value @{name='HTTP_AUTHORIZATION'} -ErrorAction SilentlyContinue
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
    Set-WebBinding -Name $SiteName -BindingInformation "*:${Port}:" -PropertyName Port -Value $Port -ErrorAction SilentlyContinue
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
