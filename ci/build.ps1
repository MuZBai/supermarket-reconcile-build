$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force logs | Out-Null
New-Item -ItemType Directory -Force dist | Out-Null
Start-Transcript -Path logs\transcript.txt -Force

$fbin = Join-Path (Get-Location) "flutter-sdk\flutter\bin"
if (Test-Path $fbin) { $env:Path = "$fbin;$env:Path" }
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
    flutter --version
    java -version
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

Step "androidsdk" {
    $root = "android\build.gradle.kts"
    if (-not (Test-Path $root)) { throw "android/build.gradle.kts missing" }
    $snippet = @'

subprojects {
    project.plugins.withId("com.android.library") {
        val androidExt = project.extensions.findByName("android")
        if (androidExt != null) {
            try {
                androidExt.javaClass.getMethod("setCompileSdkVersion", Int::class.java).invoke(androidExt, 36)
            } catch (e: Exception) {
                project.logger.lifecycle("compileSdk override failed: " + project.name)
            }
        }
    }
}
'@
    Add-Content -Path $root -Value $snippet -Encoding UTF8
    Get-Content $root | Select-Object -Last 20 | Out-String | Write-Host
}

Step "gradleprops" {
    $gp = "android\gradle.properties"
    if (-not (Test-Path $gp)) { New-Item -ItemType File -Path $gp | Out-Null }
    $extra = @(
        "org.gradle.parallel=false",
        "org.gradle.workers.max=2",
        "org.gradle.jvmargs=-Xmx3072m -XX:MaxMetaspaceSize=1024m",
        "kotlin.incremental=false"
    )
    $cur = Get-Content $gp -Raw
    foreach ($line in $extra) {
        $key = ($line -split "=")[0]
        if ($cur -notmatch [regex]::Escape($key + "=")) { Add-Content -Path $gp -Value $line }
    }
    Get-Content $gp | Out-String | Write-Host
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
    }
}

Step "pubget" { flutter pub get }
Step "windows" { flutter build windows --release }
Step "apk" { flutter build apk --release }

Write-Host "===== package"
try {
    $rel = "build\windows\x64\runner\Release"
    if (Test-Path $rel) { Compress-Archive -Path "$rel\*" -DestinationPath dist\supermarket-windows-x64.zip -Force }
    else { Write-Host "windows build output missing" }
    $apk = "build\app\outputs\flutter-apk\app-release.apk"
    if (Test-Path $apk) { Copy-Item $apk dist\supermarket-android.apk -Force }
    else { Write-Host "apk output missing" }
    Get-ChildItem dist | Select-Object Name, Length | Out-String | Write-Host
} catch {
    Write-Host "package error: $($_.Exception.Message)"
}

Write-Host "===== failed steps: $($script:failed -join ', ')"
Stop-Transcript
if ($script:failed -contains "windows") { exit 1 }
exit 0
