# Builds the phone app from this copy of the code, installs it on the phone, and puts it behind the download link.
# Use:  .\7-build-app.bat            (builds in Downloads\samar-git and keeps env.json and your signing key there)
# Options: -Build "C:\path\to\folder"  -NoInstall  -NoUpload  -AllPhones (also very old phones; a bigger file)
param(
  [string]$Build = (Join-Path $HOME 'Downloads\samar-git'),
  [string]$Server = 'root@2.24.75.147',
  [switch]$NoInstall,
  [switch]$NoUpload,
  [switch]$AllPhones
)
$ErrorActionPreference = 'Continue'
$source = (Resolve-Path (Join-Path $PSScriptRoot '..\mobile-app')).Path
function Step($text) { Write-Host "`n== $text" -ForegroundColor Cyan }
function Fail($text) { Write-Host $text -ForegroundColor Red; exit 1 }

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { Fail 'Flutter مش متسطب.' }
$dart = Join-Path (Split-Path (Get-Command flutter).Source) 'dart.bat'

Step "نسخ الكود إلى $Build"
New-Item -ItemType Directory -Force $Build | Out-Null
# Only the top android folder is skipped: tool\android holds the background service, the tones and the icon.
robocopy $source $Build /E /NFL /NDL /NJH /NJS /XD (Join-Path $source 'android') (Join-Path $source 'build') (Join-Path $source '.dart_tool') /XF env.json | Out-Null
if ($LASTEXITCODE -ge 8) { Fail 'النسخ فشل.' }

Set-Location $Build
if (-not (Test-Path env.json)) {
  Fail "ملف env.json مش موجود في $Build. اعمله الأول (فيه API_URL وقيم Firebase) وشغّل الأمر تاني."
}
if ((Get-Content env.json -Raw) -match '127\.0\.0\.1|10\.0\.2\.2') {
  Fail 'env.json فيه عنوان الكمبيوتر بدل السيرفر. خلّي API_URL = https://api.2-24-75-147.sslip.io'
}

Step 'تجهيز أندرويد'
$fresh = $false
if (Test-Path android) {
  # A folder made by an older Flutter cannot be built: make it again.
  $kotlin = Get-ChildItem android\app\src\main -Recurse -Filter MainActivity.kt -ErrorAction SilentlyContinue
  if (-not (Test-Path android\app\build.gradle.kts) -or -not $kotlin) {
    Remove-Item android -Recurse -Force
  }
}
if (-not (Test-Path android)) {
  flutter create --org com.samar --project-name samar --platforms android,ios . | Out-Null
  if ($LASTEXITCODE) { Fail 'flutter create فشل.' }
  $fresh = $true
}
flutter pub get | Out-Null
if ($LASTEXITCODE) { Fail 'flutter pub get فشل.' }
Copy-Item tool\setup_platforms.dart (Join-Path $env:TEMP 'samar_setup_platforms.dart') -Force
& $dart (Join-Path $env:TEMP 'samar_setup_platforms.dart')
if ($LASTEXITCODE) { Fail 'تجهيز ملفات أندرويد فشل.' }
if ($fresh) { Write-Host 'فولدر android اتعمل من جديد. لو التطبيق كان متسطب من بناء تاني، ممكن تحتاج تمسحه من الموبايل الأول.' -ForegroundColor Yellow }

Step 'البناء (أول مرة بياخد وقت)'
$target = if ($AllPhones) { @() } else { @('--target-platform', 'android-arm64') }
flutter build apk --release @target --dart-define-from-file=env.json
if ($LASTEXITCODE) { Fail 'البناء فشل. ابعت آخر سطور من الرسالة.' }
$apk = Join-Path $Build 'build\app\outputs\flutter-apk\app-release.apk'
$version = (Select-String -Path pubspec.yaml -Pattern '^version:\s*(.+)$').Matches[0].Groups[1].Value
Write-Host ("تم: النسخة {0}، الحجم {1:N0} ميجا" -f $version, ((Get-Item $apk).Length / 1MB)) -ForegroundColor Green

if (-not $NoInstall) {
  Step 'التركيب على الموبايل'
  $adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
  if (-not (Test-Path $adb)) { $adb = 'adb' }
  & $adb install -r $apk
  if ($LASTEXITCODE) {
    Write-Host 'التركيب فشل. لو الرسالة فيها INSTALL_FAILED_UPDATE_INCOMPATIBLE امسح التطبيق من الموبايل وشغّل الأمر تاني.' -ForegroundColor Yellow
  }
}

if (-not $NoUpload) {
  Step 'الرفع على رابط التحميل'
  # Up to three tries, to a side name first: a cut connection never leaves a broken file on the link.
  $keep = @('-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=8')
  $sent = $false
  for ($try = 1; $try -le 3 -and -not $sent; $try++) {
    if ($try -gt 1) { Write-Host "الاتصال اتقطع. محاولة $try من 3..." -ForegroundColor Yellow }
    scp @keep $apk "${Server}:/opt/samar/backend/downloads/samar.apk.part"
    $sent = ($LASTEXITCODE -eq 0)
  }
  if (-not $sent) { Fail 'الرفع فشل 3 مرات. النسخة القديمة لسه على الرابط زي ما هي. جرّب تاني بعد شوية.' }
  # One command: the new file takes the old one's place in one step. Tried again if the connection drops.
  $placed = $false
  for ($try = 1; $try -le 3 -and -not $placed; $try++) {
    if ($try -gt 1) { Write-Host "تسمية الملف على السيرفر ماتمتش. محاولة $try من 3 (اكتب كلمة سر المفتاح لو سألك)..." -ForegroundColor Yellow }
    ssh @keep $Server 'cd /opt/samar/backend/downloads && chmod 644 samar.apk.part && mv -f samar.apk.part samar.apk && ls -l samar.apk'
    $placed = ($LASTEXITCODE -eq 0)
  }
  if (-not $placed) {
    Fail "الملف اترفع بس ماتسمّاش. ادخل السيرفر واكتب:`n  cd /opt/samar/backend/downloads && chmod 644 samar.apk.part && mv -f samar.apk.part samar.apk"
  }
  Write-Host 'الرابط: https://api.2-24-75-147.sslip.io/download/samar.apk' -ForegroundColor Green
}
