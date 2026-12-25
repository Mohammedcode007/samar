# Puts a new version of Samar everywhere in one go:
#   1) opens the newest samar-full-v*.zip in Downloads
#   2) copies it into Downloads\samar-repo and pushes it to GitHub
#   3) updates the server (samar update) and checks it answers
#   4) builds the app, installs it on the phone and uploads it to the download link
# Use:  double-click samar-update.bat   (or .\8-update-all.bat inside samar-repo)
# Options: -Zip "C:\path\file.zip"  -SkipServer  -SkipApp  -NoInstall  -NoUpload
param(
  [string]$Zip = '',
  [string]$Repo = (Join-Path $HOME 'Downloads\samar-repo'),
  [string]$Server = 'root@2.24.75.147',
  [string]$Api = 'https://api.2-24-75-147.sslip.io',
  [string]$GitHub = 'https://github.com/Mohammedcode007/samar.git',
  [switch]$SkipServer,
  [switch]$SkipApp,
  [switch]$NoInstall,
  [switch]$NoUpload
)
$ErrorActionPreference = 'Continue'
# Windows PowerShell shows git's normal progress lines as red errors; they are not.
$env:GIT_REDIRECT_STDERR = '2>&1'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
$started = Get-Date
function Step($n, $text) { Write-Host "`n[$n/5] $text" -ForegroundColor Cyan }
function Ok($text) { Write-Host "  ✓ $text" -ForegroundColor Green }
function Warn($text) { Write-Host "  ! $text" -ForegroundColor Yellow }
function Fail($text) {
  Write-Host "`n✗ $text" -ForegroundColor Red
  Write-Host 'ابعت آخر سطور الشاشة دي لو محتاج مساعدة.' -ForegroundColor Red
  exit 1
}
foreach ($tool in 'git', 'ssh') {
  if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { Fail "$tool مش متسطب على الجهاز ده." }
}

# The key's password once for the whole run, when Windows' ssh-agent can hold it.
$agent = Get-Service ssh-agent -ErrorAction SilentlyContinue
if ($agent -and $agent.Status -ne 'Running' -and $agent.StartType -ne 'Disabled') { Start-Service ssh-agent -ErrorAction SilentlyContinue; $agent.Refresh() }
if ($agent -and $agent.Status -eq 'Running') {
  ssh-add -l *> $null
  if ($LASTEXITCODE) {
    Write-Host 'اكتب كلمة سر مفتاح SSH مرة واحدة، ومش هيسألك تاني في التشغيل ده:' -ForegroundColor Cyan
    ssh-add
  }
} else {
  Warn 'هيسألك عن كلمة سر مفتاح SSH أكتر من مرة. علشان يسأل مرة واحدة بس، شغّل مرة واحدة PowerShell كمسؤول (Run as administrator) واكتب:'
  Write-Host '    Set-Service ssh-agent -StartupType Automatic; Start-Service ssh-agent' -ForegroundColor Yellow
}

# ---------- 1) the zip ----------
Step 1 'فك الضغط'
$downloads = Join-Path $HOME 'Downloads'
if (-not $Zip) {
  $found = Get-ChildItem $downloads -Filter 'samar-full-v*.zip' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if (-not $found) { Fail "مفيش ملف samar-full-v*.zip في $downloads. نزّل النسخة الأول." }
  $Zip = $found.FullName
}
if (-not (Test-Path $Zip)) { Fail "الملف مش موجود: $Zip" }
Write-Host "  الملف: $(Split-Path $Zip -Leaf)  ($((Get-Item $Zip).LastWriteTime))"
$temp = Join-Path $env:TEMP ("samar-update-" + (Get-Date -Format 'yyyyMMddHHmmss'))
try { Expand-Archive -LiteralPath $Zip -DestinationPath $temp -Force } catch { Fail "فك الضغط فشل: $($_.Exception.Message)" }
$source = Join-Path $temp 'samar'
if (-not (Test-Path (Join-Path $source 'mobile-app\pubspec.yaml'))) { Fail 'الملف ده مش نسخة سمر كاملة.' }
$version = (Select-String -Path (Join-Path $source 'mobile-app\pubspec.yaml') -Pattern '^version:\s*(.+)$').Matches[0].Groups[1].Value.Trim()
Ok "النسخة $version"

# ---------- 2) GitHub ----------
Step 2 'التحديث على GitHub'
if (-not (Test-Path (Join-Path $Repo '.git'))) {
  Warn "مفيش $Repo، هعمله من GitHub."
  git clone $GitHub $Repo
  if ($LASTEXITCODE) { Fail 'git clone فشل.' }
}
Set-Location $Repo
git pull --rebase --autostash
if ($LASTEXITCODE) {
  # The zip has the whole code, so GitHub's copy is only a starting point.
  git rebase --abort 2>$null | Out-Null
  Warn 'git pull ماعرفش يدمج؛ هبدأ من نسخة GitHub والملف المضغوط فيه الكود كله.'
  git fetch origin
  git reset --hard origin/main
  if ($LASTEXITCODE) { Fail 'مقدرتش أجيب نسخة GitHub.' }
}
robocopy $source $Repo /E /NFL /NDL /NJH /NJS /NP /XD .git node_modules .next .dart_tool build /XF env.json .env .env.local | Out-Null
if ($LASTEXITCODE -ge 8) { Fail 'نسخ الملفات للـ repo فشل.' }
# Line-ending notes from git are not problems: hidden.
git -c core.safecrlf=false add -A 2>$null
git diff --cached --quiet
if ($LASTEXITCODE) {
  git commit -m "v$version" | Out-Null
  git push
  if ($LASTEXITCODE) { Fail 'git push فشل. اتأكد من النت ومن تسجيل الدخول في GitHub.' }
  Ok "اترفع على GitHub (v$version)"
} else {
  Ok 'GitHub عنده نفس النسخة بالفعل'
}
Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue

# ---------- 3) the server ----------
if ($SkipServer) {
  Step 3 'السيرفر (اتخطّى)'
} else {
  Step 3 'تحديث السيرفر (ممكن يسألك عن كلمة سر مفتاح SSH)'
  # </dev/null answers the server's question about team accounts with no, so it never waits for a key.
  ssh -o ServerAliveInterval=15 -o ServerAliveCountMax=8 $Server 'samar update </dev/null'
  if ($LASTEXITCODE) { Fail 'samar update فشل على السيرفر.' }
  Ok 'السيرفر اتحدث'

  Step 4 'التأكد إن السيرفر شغال'
  $okServer = $false
  for ($i = 1; $i -le 12 -and -not $okServer; $i++) {
    try {
      $r = Invoke-WebRequest -UseBasicParsing -Method Head -TimeoutSec 10 "$Api/art/vip/vip1-crest.json"
      if ($r.StatusCode -eq 200) { $okServer = $true }
    } catch { Start-Sleep -Seconds 5 }
  }
  if ($okServer) { Ok 'السيرفر بيرد، والملفات المتحركة موجودة' } else { Warn 'السيرفر لسه مش بيرد. ممكن يكون لسه بيقوم؛ جرّب الرابط بعد دقيقة.' }
}

# ---------- 5) the app ----------
if ($SkipApp) {
  Step 5 'التطبيق (اتخطّى)'
} else {
  Step 5 'بناء التطبيق وتثبيته ورفعه'
  $build = Join-Path $Repo 'tools\build-app.ps1'
  if (-not (Test-Path $build)) { Fail 'tools\build-app.ps1 مش موجود في الـ repo.' }
  $flags = @{ Server = $Server }
  if ($NoInstall) { $flags.NoInstall = $true }
  if ($NoUpload) { $flags.NoUpload = $true }
  & $build @flags
  if ($LASTEXITCODE) { Fail 'بناء التطبيق فشل.' }
}

$took = [int]((Get-Date) - $started).TotalMinutes
$where = @('GitHub')
if (-not $SkipServer) { $where += 'السيرفر' }
if (-not $SkipApp) { $where += 'الموبايل ورابط التحميل' }
Write-Host "`n✓ خلصت: سمر $version اتحدثت على $($where -join ' و') ($took دقيقة)." -ForegroundColor Green
