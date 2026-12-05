# Compila o APK, assina com a chave própria (com rotação a partir da chave de
# debug, para atualizar sem desinstalar) e publica.
#
#   .\scripts\release.ps1 -Notes 'Novidade 1','Correção 2'  -> compila, assina e publica
#   .\scripts\release.ps1 -NoGitHub                        -> só o backup no servidor
#   .\scripts\release.ps1 -NoUpload                        -> só compila e assina
#
# Publica em dois lugares:
#   - GitHub:   release vX.XX.XX com o APK e o latest.json, de onde o app se
#               atualiza (precisa do gh logado e do código já commitado; o
#               script faz o push);
#   - servidor: ~/clei-server-mobile no homelab (alias SSH "homelab"), só como
#               backup pessoal de cada versão.
#
# A chave fica FORA do projeto, em %USERPROFILE%\.clei-signing:
#   release.jks   chave própria (RSA 4096)
#   password.txt  senha da chave (gerada aleatoriamente)
#   lineage.bin   prova de rotação: debug -> chave própria
# Faça backup dessa pasta: sem ela não dá para publicar atualizações.
param([switch]$NoUpload, [switch]$NoGitHub, [string[]]$Notes = @())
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

# O GitHub precisa do código commitado (a release aponta para o commit atual).
$gh = 'C:\Program Files\GitHub CLI\gh.exe'
if (-not (Test-Path $gh)) { $gh = 'gh' }
if (-not $NoUpload -and -not $NoGitHub) {
    $dirty = git -C $root status --porcelain
    if ($dirty) { throw "Há mudanças sem commit no projeto. Faça o commit antes de publicar (ou use -NoGitHub)." }
}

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
if ($NoUpload) { return }

$name = "clei-server-$version.apk"
$size = (Get-Item $out).Length
$json = [ordered]@{ version = $version; file = $name; sha256 = $hash; size = $size; notes = @($Notes); date = (Get-Date).ToString('s') } |
    ConvertTo-Json -Depth 3
$stage = Join-Path $env:TEMP "clei-release-$version"
New-Item -ItemType Directory -Force $stage | Out-Null
$jsonFile = Join-Path $stage 'latest.json'
[IO.File]::WriteAllText($jsonFile, $json, (New-Object Text.UTF8Encoding $false))

# 1) Servidor: backup pessoal de cada versão (o app se atualiza só pelo GitHub)
$dir = 'clei-server-mobile'
ssh -o BatchMode=yes homelab "mkdir -p ~/$dir"
if ($LASTEXITCODE -ne 0) { throw 'ssh falhou' }
scp -o BatchMode=yes $out "homelab:$dir/$name"
if ($LASTEXITCODE -ne 0) { throw 'scp falhou' }
$remote = (ssh -o BatchMode=yes homelab "sha256sum ~/$dir/$name").Split(' ')[0]
if ($remote -ne $hash) { throw "hash diferente no servidor: $remote" }
# latest.json junto, para saber qual é a última do backup.
scp -o BatchMode=yes $jsonFile "homelab:$dir/latest.json.tmp"
ssh -o BatchMode=yes homelab "mv ~/$dir/latest.json.tmp ~/$dir/latest.json"
if ($LASTEXITCODE -ne 0) { throw 'falha ao publicar latest.json no servidor' }
Write-Host "Backup no servidor: ~/$dir/$name"

# 2) GitHub
if (-not $NoGitHub) {
    # git e gh escrevem progresso no stderr: não tratar isso como erro.
    $ErrorActionPreference = 'Continue'
    cmd /c "git -C `"$root`" push -q origin HEAD 2>&1" | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'git push falhou' }
    $body = "## O que mudou`n`n" + (($Notes | ForEach-Object { "- $_" }) -join "`n") +
        "`n`nAPK assinado com a chave do Clei Server. sha256: ``$hash``"
    $notesFile = Join-Path $stage 'notes.md'
    [IO.File]::WriteAllText($notesFile, $body, (New-Object Text.UTF8Encoding $false))
    $apkCopy = Join-Path $stage $name
    Copy-Item $out $apkCopy -Force
    & $gh release create "v$version" $apkCopy $jsonFile --title "Clei Server $version" --notes-file $notesFile `
        --target (git -C $root rev-parse HEAD) 2>&1 | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'gh release create falhou' }
    $ErrorActionPreference = 'Stop'
    Write-Host "GitHub: release v$version publicada"
}
Remove-Item -Recurse -Force $stage
