$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force logs | Out-Null
New-Item -ItemType Directory -Force dist | Out-Null
Start-Transcript -Path logs\transcript.txt -Force

Write-Host "===== pwd: $(Get-Location)"
Get-ChildItem | Select-Object Name | Out-String | Write-Host

$fbin = Join-Path (Get-Location) "flutter-sdk\flutter\bin"
if (Test-Path $fbin) {
    $env:Path = "$fbin;$env:Path"
    Write-Host "flutter bin: $fbin"
} else {
    Write-Host "flutter bin missing: $fbin"
}
if (-not $env:JAVA_HOME) {
    if ($env:JAVA_HOME_17_X64) { $env:JAVA_HOME = $env:JAVA_HOME_17_X64 }
    elseif ($env:JAVA_HOME_21_X64) { $env:JAVA_HOME = $env:JAVA_HOME_21_X64 }
}
$env:CI = "true"
$env:FLUTTER_SUPPRESS_ANALYTICS = "true"

$script:failed = @()
function Step([string]$name, [scriptblock]$block) {
    Write-Host ""
    Write-Host "===== STEP START: $name"
    try {
        & $block 2>&1 | ForEach-Object { Write-Host $_ }
    } catch {
        Write-Host "===== STEP EXCEPTION: $name -> $($_.Exception.Message)"
        $script:failed += $name
    }
    $code = $LASTEXITCODE
    Write-Host "===== STEP END: $name exit=$code"
    Add-Content -Path logs\summary.txt -Value "$name exit=$code"
    if ($code -ne 0) { $script:failed += $name }
    $global:LASTEXITCODE = 0
}

Step "env" {
    Get-Command flutter | Select-Object -ExpandProperty Source
    flutter --version
    Get-Command java | Select-Object -ExpandProperty Source
    java -version
    Write-Host "ANDROID_HOME=$env:ANDROID_HOME"
    Write-Host "JAVA_HOME=$env:JAVA_HOME"
}

Step "scaffold" {
    Copy-Item pubspec.yaml pubspec.keep.yaml -Force
    if (Test-Path lib\main.dart) { Copy-Item lib\main.dart lib\main.keep.dart -Force }
    flutter create --platforms=android,windows --org com.mubai --project-name supermarket_reconcile .
    Copy-Item pubspec.keep.yaml pubspec.yaml -Force
    if (Test-Path lib\main.keep.dart) { Copy-Item lib\main.keep.dart lib\main.dart -Force }
    if (-not (Test-Path windows)) { throw "windows folder not created" }
    if (-not (Test-Path android)) { throw "android folder not created" }
    Write-Host "platform folders ok"
}

Step "permissions" {
    $manifest = "android\app\src\main\AndroidManifest.xml"
    if (-not (Test-Path $manifest)) { throw "AndroidManifest.xml missing" }
    $xml = Get-Content $manifest -Raw
    if ($xml -notmatch "android.permission.CAMERA") {
        $perms = @'
    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.CAMERA" />
    <uses-permission android:name="android.permission.READ_MEDIA_IMAGES" />
    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />
    <uses-feature android:name="android.hardware.camera" android:required="false" />
'@
        $nl = [Environment]::NewLine
        $perms = (($perms -replace "`r`n", "`n") -replace "`n", $nl) + $nl + "    "
        $xml = $xml -replace "<application", ($perms + "<application")
        Set-Content $manifest $xml -Encoding UTF8 -NoNewline
        Write-Host "permissions injected"
    } else {
        Write-Host "permissions already present"
    }
    Get-Content $manifest | Select-Object -First 25 | Out-String | Write-Host
}

Step "pubget" {
    flutter pub get
}

Step "windows" {
    flutter build windows --release
}

Step "apk" {
    flutter build apk --release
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

Write-Host "===== failed steps: $($script:failed -join ', ')"
Stop-Transcript
if ($script:failed -contains "windows") { exit 1 }
exit 0
