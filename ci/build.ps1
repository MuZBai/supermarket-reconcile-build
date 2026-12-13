# CI 构建脚本：全流程日志落盘，任何一步失败都不中断，便于排查
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force logs | Out-Null
New-Item -ItemType Directory -Force dist | Out-Null
Start-Transcript -Path logs\transcript.txt -Force

Write-Host "===== pwd: $(Get-Location)"
Write-Host "===== files:"; Get-ChildItem | Select-Object Name

function Step([string]$name, [scriptblock]$block) {
    Write-Host ""
    Write-Host "===== STEP START: $name"
    try {
        & $block 2>&1 | ForEach-Object { Write-Host $_ }
    } catch {
        Write-Host "===== STEP EXCEPTION: $name -> $($_.Exception.Message)"
    }
    $code = $LASTEXITCODE
    Write-Host "===== STEP END: $name exit=$code"
    Add-Content -Path logs\summary.txt -Value "$name exit=$code"
    $global:LASTEXITCODE = 0
}

$env:CI = "true"
$env:FLUTTER_SUPPRESS_ANALYTICS = "true"

Step "env" {
    flutter --version
    flutter doctor -v
    java -version
    Get-Command java | Select-Object -ExpandProperty Source
    Write-Host "ANDROID_HOME=$env:ANDROID_HOME"
    Write-Host "ANDROID_SDK_ROOT=$env:ANDROID_SDK_ROOT"
}

Step "bootstrap" {
    powershell -ExecutionPolicy Bypass -File scripts\bootstrap.ps1
}

Step "pubget" {
    flutter pub get
}

Step "windows" {
    flutter build windows --release
}

Step "apk" {
    flutter build apk --release --target-platform android-arm64
}

Write-Host "===== package"
try {
    $rel = "build\windows\x64\runner\Release"
    if (Test-Path $rel) {
        Compress-Archive -Path "$rel\*" -DestinationPath dist\supermarket-windows-x64.zip -Force
    } else {
        Write-Host "windows build output missing"
    }
    $apk = "build\app\outputs\flutter-apk\app-release.apk"
    if (Test-Path $apk) {
        Copy-Item $apk dist\supermarket-android.apk -Force
    } else {
        Write-Host "apk output missing"
    }
    Get-ChildItem dist | Format-Table Name, Length
} catch {
    Write-Host "package error: $($_.Exception.Message)"
}

Stop-Transcript
exit 0
