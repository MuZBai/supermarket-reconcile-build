# CI 构建脚本：全流程日志落盘，任何一步失败都不中断，便于排查
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force logs | Out-Null
New-Item -ItemType Directory -Force dist | Out-Null
Start-Transcript -Path logs\transcript.txt -Force

Write-Host "===== pwd: $(Get-Location)"
Get-ChildItem | Select-Object Name | Out-String | Write-Host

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
    java -version
    Write-Host "ANDROID_HOME=$env:ANDROID_HOME"
    Write-Host "ANDROID_SDK_ROOT=$env:ANDROID_SDK_ROOT"
    Write-Host "JAVA_HOME=$env:JAVA_HOME"
}

Step "scaffold" {
    Copy-Item pubspec.yaml pubspec.keep.yaml -Force
    if (Test-Path lib\main.dart) { Copy-Item lib\main.dart lib\main.keep.dart -Force }
    flutter create --platforms=android,windows --org com.mubai --project-name supermarket_reconcile .
    Copy-Item pubspec.keep.yaml pubspec.yaml -Force
    if (Test-Path lib\main.keep.dart) { Copy-Item lib\main.keep.dart lib\main.dart -Force }
    Write-Host "windows folder exists: $(Test-Path windows)"
    Write-Host "android folder exists: $(Test-Path android)"
}

Step "permissions" {
    $manifest = "android\app\src\main\AndroidManifest.xml"
    if (Test-Path $manifest) {
        $xml = Get-Content $manifest -Raw
        if ($xml -notmatch "android.permission.CAMERA") {
            $perms = @'
    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.CAMERA" />
    <uses-permission android:name="android.permission.READ_MEDIA_IMAGES" />
    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />
    <uses-feature android:name="android.hardware.camera" android:required="false" />
'@
            $perms = ($perms -replace "`r`n", "`n") -replace "`n", "`r`n"
            $perms = $perms + "`r`n    "
            $xml = $xml -replace "<application", ($perms + "<application")
            Set-Content $manifest $xml -Encoding UTF8 -NoNewline
            Write-Host "permissions injected"
        } else {
            Write-Host "permissions already present"
        }
        Get-Content $manifest | Select-Object -First 30 | Out-String | Write-Host
    } else {
        Write-Host "AndroidManifest.xml missing"
    }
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
    Get-ChildItem dist | Select-Object Name, Length | Out-String | Write-Host
} catch {
    Write-Host "package error: $($_.Exception.Message)"
}

Stop-Transcript
exit 0
