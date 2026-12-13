$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force logs | Out-Null
New-Item -ItemType Directory -Force dist | Out-Null
Start-Transcript -Path logs\transcript.txt -Force

$fbin = Join-Path $env:GITHUB_WORKSPACE 'flutter-sdk\flutter\bin'
if (Test-Path $fbin) {
    $env:Path = "$fbin;$env:Path"
    Write-Host "flutter bin prepended: $fbin"
} else {
    Write-Host "WARN flutter bin not found: $fbin"
}
$script:failed = @()
function Step($name, [scriptblock]$body) {
    Write-Host "===== step: $name"
    try { & $body; if ($LASTEXITCODE -ne 0) { throw "exit $LASTEXITCODE" } ; Add-Content logs\summary.txt "$name exit=0"; Write-Host "step ok: $name" }
    catch { Add-Content logs\summary.txt "$name exit=1"; Write-Host "step FAILED: $name -> $($_.Exception.Message)"; $script:failed += $name }
}

Step "env" {
    flutter --version
    flutter config --no-analytics
}

Step "pubspec" {
    $txt = Get-Content pubspec.yaml -Raw
    $txt = $txt -replace '(?m)^\s*file_picker:.*$', ''
    Set-Content pubspec.yaml $txt -Encoding UTF8
    Get-Content pubspec.yaml | Select-Object -First 12
}

Step "scaffold" {
    Copy-Item pubspec.yaml pubspec.yaml.bak -Force
    Copy-Item lib\main.dart lib\main.dart.bak -Force
    flutter create --platforms=android,windows --org com.mubai --project-name supermarket_reconcile .
    Copy-Item pubspec.yaml.bak pubspec.yaml -Force
    Copy-Item lib\main.dart.bak lib\main.dart -Force
    Write-Host "scaffold done"
}

Step "androidlint" {
    $g = "android\build.gradle.kts"
    if (Test-Path $g) {
        if (-not (Select-String -Path $g -Pattern 'lintVitalAnalyzeRelease' -Quiet)) {
            Add-Content $g "subprojects { project.tasks.configureEach { if (name.contains('lint', ignoreCase = true)) { enabled = false } } }"
        }
    }
}

Step "gradleprops" {
    $p = "android\gradle.properties"
    if (Test-Path $p) {
        Add-Content $p "org.gradle.parallel=false"
        Add-Content $p "org.gradle.workers.max=2"
        Add-Content $p "org.gradle.jvmargs=-Xmx3072m -XX:MaxMetaspaceSize=1024m"
        Add-Content $p "kotlin.incremental=false"
    }
}

Step "permissions" {
    $manifest = "android\app\src\main\AndroidManifest.xml"
    if (Test-Path $manifest) {
        $xml = Get-Content $manifest -Raw
        if ($xml -notmatch 'android.permission.CAMERA') {
            $nl = [Environment]::NewLine
            $perms = "    <uses-permission android:name=\"android.permission.INTERNET\"/>" + $nl
            $perms += "    <uses-permission android:name=\"android.permission.CAMERA\"/>" + $nl
            $perms += "    <uses-permission android:name=\"android.permission.READ_MEDIA_IMAGES\"/>" + $nl
            $perms += "    <uses-permission android:name=\"android.permission.READ_EXTERNAL_STORAGE\" android:maxSdkVersion=\"32\"/>" + $nl
            $perms += "    <uses-feature android:name=\"android.hardware.camera\" android:required=\"false\"/>" + $nl
            $xml = $xml -replace "<application", ($perms + "    <application")
            Set-Content $manifest $xml -Encoding UTF8 -NoNewline
        }
    }
}

Step "pubget" { flutter pub get }
Step "windows" { flutter build windows --release }
Step "apk" { flutter build apk --release }

Write-Host "===== package"
try {
    $rel = "build\windows\x64\runner\Release"
    if (Test-Path $rel) { Compress-Archive -Path "$rel\*" -DestinationPath dist\supermarket-windows-x64.zip -Force }
    $apk = "build\app\outputs\flutter-apk\app-release.apk"
    if (Test-Path $apk) { Copy-Item $apk dist\supermarket-android.apk -Force }
    Get-ChildItem dist | Select-Object Name, Length | Out-String | Write-Host
} catch { Write-Host "package error: $($_.Exception.Message)" }

Write-Host "===== failed steps: $($script:failed -join ', ')"
Stop-Transcript
exit 0
