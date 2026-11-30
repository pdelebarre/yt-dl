<#
  Downloads the tools Guitar Downloader for Windows carries with it:
    yt-dlp.exe (official build), deno.exe (YouTube's JS checks),
    ffmpeg.exe + ffprobe.exe (yt-dlp's own Windows builds).
  Every download is checked against its published SHA-256.
  They go to windows\Tools and are copied next to the app when it is built.

    .\Scripts\fetch-tools.ps1            download if missing
    .\Scripts\fetch-tools.ps1 -Force     download again (newest versions)
    $env:YTDLP_TAG / $env:DENO_TAG       pin exact releases (used by CI)
#>
param([switch]$Force)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # the progress bar makes Invoke-WebRequest very slow

$root  = Split-Path -Parent $PSScriptRoot  # ...\windows
$out   = Join-Path $root 'Tools'
$tools = 'yt-dlp.exe', 'deno.exe', 'ffmpeg.exe', 'ffprobe.exe'

$missing = $tools | Where-Object { -not (Test-Path (Join-Path $out $_)) }
if (-not $Force -and -not $missing) {
    Write-Host 'Guitar Downloader tools already present.'
    exit 0
}

function Get-ReleaseUrl([string]$Repo, [string]$Tag, [string]$File) {
    if ($Tag) { "https://github.com/$Repo/releases/download/$Tag/$File" }
    else { "https://github.com/$Repo/releases/latest/download/$File" }
}

function Save-Url([string]$Url, [string]$Path) {
    Write-Host "  downloading $(Split-Path $Url -Leaf)"
    Invoke-WebRequest -Uri $Url -OutFile $Path -UseBasicParsing
}

function Assert-Hash([string]$Expected, [string]$Path) {
    if ($Expected -notmatch '^[0-9A-Fa-f]{64}$') { throw "No checksum found for $(Split-Path $Path -Leaf)" }
    $actual = (Get-FileHash $Path -Algorithm SHA256).Hash
    if ($actual -ne $Expected.ToUpperInvariant()) { throw "Checksum mismatch for $(Split-Path $Path -Leaf)" }
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('gdtools-' + [guid]::NewGuid())
New-Item -ItemType Directory $tmp | Out-Null
try {
    Write-Host 'Fetching Guitar Downloader tools for Windows...'

    # yt-dlp
    Save-Url (Get-ReleaseUrl 'yt-dlp/yt-dlp' $env:YTDLP_TAG 'yt-dlp.exe') "$tmp\yt-dlp.exe"
    Save-Url (Get-ReleaseUrl 'yt-dlp/yt-dlp' $env:YTDLP_TAG 'SHA2-256SUMS') "$tmp\SUMS"
    $line = Get-Content "$tmp\SUMS" | Where-Object { $_ -match '\s+yt-dlp\.exe$' } | Select-Object -First 1
    Assert-Hash (($line -split '\s+')[0]) "$tmp\yt-dlp.exe"

    # deno (its checksum file is PowerShell output: pick the 64-hex hash out of it)
    $zip = 'deno-x86_64-pc-windows-msvc.zip'
    Save-Url (Get-ReleaseUrl 'denoland/deno' $env:DENO_TAG $zip) "$tmp\$zip"
    Save-Url (Get-ReleaseUrl 'denoland/deno' $env:DENO_TAG "$zip.sha256sum") "$tmp\deno.sha"
    Assert-Hash ([regex]::Match((Get-Content "$tmp\deno.sha" -Raw), '[0-9A-Fa-f]{64}').Value) "$tmp\$zip"
    Expand-Archive "$tmp\$zip" "$tmp\deno" -Force

    # ffmpeg + ffprobe
    $ff = 'ffmpeg-master-latest-win64-gpl.zip'
    Save-Url "https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/$ff" "$tmp\$ff"
    Save-Url 'https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/checksums.sha256' "$tmp\ff.sha"
    $line = Get-Content "$tmp\ff.sha" | Where-Object { $_ -match ([regex]::Escape($ff) + '$') } | Select-Object -First 1
    Assert-Hash (($line -split '\s+')[0]) "$tmp\$ff"
    Expand-Archive "$tmp\$ff" "$tmp\ff" -Force

    New-Item -ItemType Directory $out -Force | Out-Null
    Copy-Item "$tmp\yt-dlp.exe" $out -Force
    Copy-Item "$tmp\deno\deno.exe" $out -Force
    Get-ChildItem "$tmp\ff" -Recurse -Include 'ffmpeg.exe', 'ffprobe.exe' | Copy-Item -Destination $out -Force

    foreach ($t in $tools) {
        if (-not (Test-Path (Join-Path $out $t))) { throw "$t is missing after download" }
    }

    $versions = @(
        "yt-dlp  $(& "$out\yt-dlp.exe" --version)"
        "deno    $((& "$out\deno.exe" --version) | Select-Object -First 1)"
        "ffmpeg  $((& "$out\ffmpeg.exe" -version) | Select-Object -First 1)"
    )
    $versions | Set-Content (Join-Path $out 'VERSIONS.txt') -Encoding utf8
    $versions | ForEach-Object { Write-Host $_ }
    Write-Host "Tools ready in $out"
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
