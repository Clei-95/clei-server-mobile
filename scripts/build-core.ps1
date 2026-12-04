# Compila o núcleo Go (core/) como .aar para o app Android.
# Uso: .\scripts\build-core.ps1            (arm64 = celulares)
#      .\scripts\build-core.ps1 -Emulator  (inclui x86_64 para emulador)
param([switch]$Emulator)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$out  = Join-Path $root 'app\android\app\libs'
New-Item -ItemType Directory -Force $out | Out-Null

$targets = 'android/arm64'
if ($Emulator) { $targets += ',android/amd64' }

Push-Location (Join-Path $root 'core')
try {
    gomobile bind -target $targets -androidapi 26 -javapkg com.clei `
        -ldflags '-s -w' -trimpath `
        -o (Join-Path $out 'core.aar') .
    if ($LASTEXITCODE -ne 0) { throw "gomobile bind falhou" }
    Write-Host "OK -> $out\core.aar"
} finally { Pop-Location }
