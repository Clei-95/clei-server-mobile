# Compila o APK, assina com a chave própria (com rotação a partir da chave de
# debug, para atualizar sem desinstalar) e envia para o homelab.
#
#   .\scripts\release.ps1            -> compila, assina e envia (versão lida de lib/version.dart)
#   .\scripts\release.ps1 -NoUpload  -> só compila e assina
#
# A chave fica FORA do projeto, em %USERPROFILE%\.clei-signing:
#   release.jks   chave própria (RSA 4096)
#   password.txt  senha da chave (gerada aleatoriamente)
#   lineage.bin   prova de rotação: debug -> chave própria
# Faça backup dessa pasta: sem ela não dá para publicar atualizações.
param([switch]$NoUpload, [string[]]$Notes = @())
$ErrorActionPreference = 'Stop'

$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$env:ANDROID_HOME = [Environment]::GetEnvironmentVariable('ANDROID_HOME', 'User')
$env:Path = "$env:JAVA_HOME\bin;$env:Path"

$root = Split-Path $PSScriptRoot -Parent
$app = Join-Path $root 'app'
$sign = Join-Path $env:USERPROFILE '.clei-signing'
$apksigner = Get-ChildItem "$env:ANDROID_HOME\build-tools" -Directory | Sort-Object { [version]$_.Name } |
    Select-Object -Last 1 | ForEach-Object { Join-Path $_.FullName 'apksigner.bat' }

foreach ($f in 'release.jks', 'password.txt', 'lineage.bin') {
    if (-not (Test-Path (Join-Path $sign $f))) { throw "Falta $sign\$f" }
}

$version = (Select-String -Path "$app\lib\version.dart" -Pattern "appVersion = '([^']+)'").Matches[0].Groups[1].Value
Write-Host "Versao $version"

Push-Location $app
try {
    flutter build apk --release --target-platform android-arm64
    if ($LASTEXITCODE -ne 0) { throw 'flutter build falhou' }
} finally { Pop-Location }

$in = "$app\build\app\outputs\flutter-apk\app-release.apk"
$out = "$app\build\app\outputs\flutter-apk\clei-server-$version.apk"
& $apksigner sign `
    --ks "$env:USERPROFILE\.android\debug.keystore" --ks-key-alias androiddebugkey --ks-pass pass:android `
    --next-signer --ks "$sign\release.jks" --ks-key-alias clei --ks-pass "file:$sign\password.txt" `
    --lineage "$sign\lineage.bin" --rotation-min-sdk-version 28 --out $out $in
if ($LASTEXITCODE -ne 0) { throw 'apksigner falhou' }
& $apksigner verify --min-sdk-version 28 --print-certs $out | Select-String 'DN:'

$hash = (Get-FileHash $out -Algorithm SHA256).Hash.ToLower()
Write-Host "sha256 $hash"
if (-not $NoUpload) {
    $dir = 'clei-server-mobile'
    $name = "clei-server-$version.apk"
    ssh -o BatchMode=yes homelab "mkdir -p ~/$dir"
    if ($LASTEXITCODE -ne 0) { throw 'ssh falhou' }
    scp -o BatchMode=yes $out "homelab:$dir/$name"
    if ($LASTEXITCODE -ne 0) { throw 'scp falhou' }
    $remote = (ssh -o BatchMode=yes homelab "sha256sum ~/$dir/$name").Split(' ')[0]
    if ($remote -ne $hash) { throw "hash diferente no servidor: $remote" }

    # latest.json por último: o app só vê a versão nova quando o APK já está lá.
    $json = [ordered]@{ version = $version; file = $name; sha256 = $hash; notes = @($Notes); date = (Get-Date).ToString('s') } |
        ConvertTo-Json -Depth 3
    $tmp = Join-Path $env:TEMP 'clei-latest.json'
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $false))
    scp -o BatchMode=yes $tmp "homelab:$dir/latest.json.tmp"
    ssh -o BatchMode=yes homelab "mv ~/$dir/latest.json.tmp ~/$dir/latest.json"
    if ($LASTEXITCODE -ne 0) { throw 'falha ao publicar latest.json' }
    Remove-Item $tmp
    Write-Host "Publicado: ~/$dir/$name (+ latest.json)"
}
