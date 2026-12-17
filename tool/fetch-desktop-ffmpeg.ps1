# Fetch + stage a pinned LGPL FFmpeg for the Mm Speech Windows bundle.
# Stages into <DestDir>:
#   ffmpeg.exe          (ffprobe is NOT staged - the app never calls
#                        it, and it would roughly double the added
#                        bundle size)
#   ffmpeg-LICENSE.txt  (licence file from inside the archive)
#
# Source: FFmpeg-Builds (BtbN) static LGPL build, Windows x86_64.
# The pin is a month-end autobuild tag on purpose: upstream keeps
# only the last ~14 daily builds, but the last build of each month
# for two years, so a mid-month daily pin would rot within weeks.
# The sha256 below is from that release's checksums.sha256; a
# mismatch is a hard failure, never a silent swap.
#
# Re-pin deliberately: pick a newer month-end tag from
# https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases , update
# $Tag/$Asset/$Sha256 here and in fetch-desktop-ffmpeg.sh together
# (asset names embed FFmpeg's git-describe, so they change every
# build), and re-run to prove the new pin end to end.
#
# Usage: pwsh tool/fetch-desktop-ffmpeg.ps1 -DestDir <dir>
#        (in CI: the Release bundle dir, next to mm_speech.exe)
param(
    [Parameter(Mandatory = $true)]
    [string]$DestDir
)

$ErrorActionPreference = 'Stop'

$Tag    = 'autobuild-2026-11-30-12-45'
# FFmpeg n8.1.3-1018-g945159fc5b, LGPL static, 163.2 MiB archive
# (contains ffmpeg + ffprobe + ffplay; only ffmpeg.exe is staged).
$Asset  = 'ffmpeg-n8.1.3-1018-g945159fc5b-win64-lgpl-8.1.zip'
$Sha256 = 'a38f0e8a61686838186ac51e7b81afe3e23a5950b5e9346b38114689da8e02bc'
$Url    = "https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/$Tag/$Asset"

$work = Join-Path ([System.IO.Path]::GetTempPath()) ("mm-speech-ffmpeg-" + [System.Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $archive = Join-Path $work $Asset
    Write-Host "Downloading $Url"
    for ($i = 1; $i -le 6; $i++) {
        try {
            Invoke-WebRequest -Uri $Url -OutFile $archive
            break
        } catch {
            if ($i -eq 6) { throw }
            Write-Warning "FFmpeg download attempt $i failed, retrying"
            Start-Sleep -Seconds (15 * $i)
        }
    }

    $actual = (Get-FileHash -Path $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $Sha256) {
        throw "sha256 mismatch for $Asset`n  expected: $Sha256`n  actual:   $actual"
    }
    Write-Host "sha256 OK: $actual"

    $extract = Join-Path $work 'extract'
    Expand-Archive -Path $archive -DestinationPath $extract -Force

    # BtbN layout: <name>\bin\ffmpeg.exe plus <name>\LICENSE.txt.
    $ffmpegSrc = Get-ChildItem -Path $extract -Recurse -Filter 'ffmpeg.exe' |
        Where-Object { $_.Directory.Name -eq 'bin' } |
        Select-Object -First 1
    if (-not $ffmpegSrc) {
        $ffmpegSrc = Get-ChildItem -Path $extract -Recurse -Filter 'ffmpeg.exe' |
            Select-Object -First 1
    }
    if (-not $ffmpegSrc) {
        throw "No ffmpeg.exe inside $Asset"
    }

    $licenseSrc = Get-ChildItem -Path $extract -Recurse -Filter 'LICENSE*' |
        Select-Object -First 1
    if (-not $licenseSrc) {
        throw "No LICENSE file inside $Asset; refusing to stage FFmpeg without its licence."
    }

    New-Item -ItemType Directory -Path $DestDir -Force | Out-Null
    $ffmpegDest = Join-Path $DestDir 'ffmpeg.exe'
    Copy-Item -Path $ffmpegSrc.FullName -Destination $ffmpegDest -Force
    Copy-Item -Path $licenseSrc.FullName -Destination (Join-Path $DestDir 'ffmpeg-LICENSE.txt') -Force

    # Prove the staged binary is the one burn-in needs: libass
    # 'subtitles' filter present, and an LGPL-safe video encoder
    # (libopenh264 or built-in mpeg4; libx264 must NOT be required).
    $version = (& $ffmpegDest -hide_banner -version | Select-Object -First 1)
    Write-Host "Staged: $version"

    $filters = (& $ffmpegDest -hide_banner -filters) -join "`n"
    if ($filters -notmatch '(?m)\bsubtitles\b') {
        throw "Staged ffmpeg lacks the libass 'subtitles' filter; burn-in would fail."
    }
    $encoders = (& $ffmpegDest -hide_banner -encoders) -join "`n"
    if (($encoders -notmatch '(?m)\blibopenh264\b') -and ($encoders -notmatch '(?m)\bmpeg4\b')) {
        throw "Staged ffmpeg has neither libopenh264 nor mpeg4 encoder."
    }
    Write-Host "Filters/encoders OK: subtitles filter present."

    Get-ChildItem -Path $ffmpegDest, (Join-Path $DestDir 'ffmpeg-LICENSE.txt') |
        Format-Table Name, Length -AutoSize
    Write-Host "Done: $ffmpegDest (+ ffmpeg-LICENSE.txt) from $Tag"
} finally {
    Remove-Item -Path $work -Recurse -Force -ErrorAction SilentlyContinue
}
