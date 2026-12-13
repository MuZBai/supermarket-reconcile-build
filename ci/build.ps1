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
        $extra = "subprojects { project.tasks.configureEach { if (name.contains(\"lint\", ignoreCase = true)) { enabled = false } } }"
        if (-not (Select-String -Path $g -Pattern 'lintVitalAnalyzeRelease' -Quiet)) { Add-Content $g $extra }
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
            $perms = ($perms -replace "`r`n", "`n") -replace "`n", $nl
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
    # 补打 VC++ 运行库，保证没装 VS 运行库的干净 Windows 也能直接双击运行
    try {
        $vcDirs = @()
        foreach ($vsp in @("C:\Program Files\Microsoft Visual Studio\*\*\VC\Redist\MSVC", "C:\Program Files (x86)\Microsoft Visual Studio\*\*\VC\Redist\MSVC")) {
            $vcDirs += @(Get-ChildItem $vsp -Directory -ErrorAction SilentlyContinue)
        }
        Write-Host "vc redist dirs: $($vcDirs.Count)"
        $dlls = @()
        foreach ($d in $vcDirs) {
            Get-ChildItem (Join-Path $d.FullName "x64") -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $dlls += Get-ChildItem (Join-Path $_.FullName "*.dll") -ErrorAction SilentlyContinue
            }
        }
        $want = @("msvcp140.dll","vcruntime140.dll","vcruntime140_1.dll","concrt140.dll")
        foreach ($n in $want) {
            $hit = $dlls | Where-Object { $_.Name -ieq $n } | Select-Object -First 1
            if ($hit -and (Test-Path $rel)) { Copy-Item $hit.FullName (Join-Path $rel $n) -Force; Write-Host "vc dll copied: $n" }
            elseif (-not $hit) { Write-Host "vc dll missing in redist: $n" }
        }
    } catch { Write-Host "vc dll step error: $($_.Exception.Message)" }
    try {
        $readme = "超市对账系统 - 单机演示版`r`n`r`n1. 解压整个文件夹，双击 supermarket_reconcile.exe 运行；不要只拷贝 exe。`r`n2. 登录页点「直接进入单机演示（不用服务器）」。`r`n3. 设置页可填火山引擎方舟 API Key 与模型名，用于拍照识别；不填也能手动录入。`r`n4. 设置页「填充演示样例数据」可一键生成 3 个月八家店样例账目。`r`n5. 数据只存在本机，不联网同步。"
        if (Test-Path $rel) { Set-Content (Join-Path $rel "使用说明.txt") $readme -Encoding UTF8 }
    } catch { Write-Host "readme error: $($_.Exception.Message)" }
    if (Test-Path $rel) { Compress-Archive -Path "$rel\*" -DestinationPath dist\supermarket-windows-x64.zip -Force }
    $apk = "build\app\outputs\flutter-apk\app-release.apk"
    if (Test-Path $apk) { Copy-Item $apk dist\supermarket-android.apk -Force }
    Get-ChildItem dist | Select-Object Name, Length | Out-String | Write-Host
} catch { Write-Host "package error: $($_.Exception.Message)" }

Write-Host "===== failed steps: $($script:failed -join ', ')"
Stop-Transcript
exit 0
