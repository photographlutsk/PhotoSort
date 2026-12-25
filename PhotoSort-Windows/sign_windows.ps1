param(
    [Parameter(Mandatory = $true)]
    [string[]]$TargetPaths,

    [string]$PfxPath = (Join-Path $PSScriptRoot "certs\PhotoSort-LocalCert.pfx"),
    [string]$Password = $(if ($env:WIN_CERT_PASSWORD) { $env:WIN_CERT_PASSWORD } else { "PhotoSort-Local-2026" }),
    [string]$TimestampUrl = "http://timestamp.digicert.com"
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $PfxPath)) {
    throw "Не знайдено PFX-файл сертифіката: $PfxPath"
}

function Find-SignTool {
    $cmd = Get-Command signtool.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $kitsRoot = Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10\bin"
    if (Test-Path $kitsRoot) {
        $candidates = @()
        $candidates += Get-ChildItem -Path $kitsRoot -Filter "signtool.exe" -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match '\\(x64|arm64)\\signtool\.exe$' }
        if ($candidates.Count -gt 0) {
            return ($candidates | Sort-Object FullName -Descending | Select-Object -First 1).FullName
        }
    }
    return $null
}

$signtool = Find-SignTool
$securePassword = ConvertTo-SecureString -String $Password -Force -AsPlainText
$certObj = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($PfxPath, $Password)

foreach ($rawPath in $TargetPaths) {
    if (-not (Test-Path $rawPath)) {
        Write-Warning "Пропущено (файл не знайдено): $rawPath"
        continue
    }
    $file = (Resolve-Path $rawPath).Path
    Write-Host "Підписування: $file"

    $signed = $false
    if ($signtool) {
        & $signtool sign /fd SHA256 /f $PfxPath /p $Password /tr $TimestampUrl /td SHA256 /d "PhotoSort" $file
        if ($LASTEXITCODE -eq 0) {
            $signed = $true
        } else {
            Write-Warning "Не вдалося додати мітку часу ($TimestampUrl), повторний підпис без неї..."
            & $signtool sign /fd SHA256 /f $PfxPath /p $Password /d "PhotoSort" $file
            if ($LASTEXITCODE -eq 0) {
                $signed = $true
            }
        }
    }

    if (-not $signed) {
        Write-Host "Використовується PowerShell Set-AuthenticodeSignature..."
        $res = Set-AuthenticodeSignature -FilePath $file -Certificate $certObj -HashAlgorithm SHA256 -TimestampServer $TimestampUrl
        if ($res.Status -eq "NotSigned" -or $res.Status -eq "HashMismatch") {
            $res = Set-AuthenticodeSignature -FilePath $file -Certificate $certObj -HashAlgorithm SHA256
        }
        if ($res.SignerCertificate -eq $null) {
            throw "Не вдалося підписати файл: $file (статус: $($res.StatusMessage))"
        }
    }

    $verify = Get-AuthenticodeSignature -FilePath $file
    if (-not $verify.SignerCertificate) {
        throw "Перевірка підпису не пройдена: $file"
    }
    Write-Host "  OK | Підписант: $($verify.SignerCertificate.Subject)"
    Write-Host "     | Thumbprint: $($verify.SignerCertificate.Thumbprint)"
    Write-Host "     | Статус у цій системі: $($verify.Status)"
}
