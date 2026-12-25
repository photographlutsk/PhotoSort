param(
    [string]$Password = $(if ($env:WIN_CERT_PASSWORD) { $env:WIN_CERT_PASSWORD } else { "PhotoSort-Local-2026" }),
    [string]$OutputDir = $PSScriptRoot
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$CerPath = Join-Path $OutputDir "PhotoSort-LocalCert.cer"
$PfxPath = Join-Path $OutputDir "PhotoSort-LocalCert.pfx"

Write-Host "Створення локального сертифіката підпису коду PhotoSort (RSA 4096, 10 років)..."

$cert = New-SelfSignedCertificate `
    -Type CodeSigningCert `
    -Subject "CN=PhotoSort Local Code Signing, O=PhotoSort, C=UA" `
    -FriendlyName "PhotoSort Local Code Signing" `
    -KeyAlgorithm RSA `
    -KeyLength 4096 `
    -HashAlgorithm SHA256 `
    -KeyUsage DigitalSignature, CertSign `
    -TextExtension @("2.5.29.19={critical}{text}CA=true&pathlength=0") `
    -NotAfter (Get-Date).AddYears(10) `
    -KeyExportPolicy Exportable `
    -CertStoreLocation "Cert:\CurrentUser\My"

$securePassword = ConvertTo-SecureString -String $Password -Force -AsPlainText

Export-Certificate -Cert $cert -FilePath $CerPath -Type CERT | Out-Null
Export-PfxCertificate -Cert $cert -FilePath $PfxPath -Password $securePassword | Out-Null

# Прибираємо тимчасовий сертифікат із CurrentUser\My, щоб не засмічувати сховище
Remove-Item -Path "Cert:\CurrentUser\My\$($cert.Thumbprint)" -ErrorAction SilentlyContinue

Write-Host "Готово!"
Write-Host "  Публічний сертифікат (CER): $CerPath"
Write-Host "  Приватний ключ (PFX):       $PfxPath"
Write-Host "  Відбиток (Thumbprint):      $($cert.Thumbprint)"
