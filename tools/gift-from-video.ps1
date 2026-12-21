# Turns a green-screen video into a gift: a moving picture with a clear background (WebP) and its sound (m4a).
# Use:  .\6-gift-from-video.bat "C:\path\lion.mp4"
# Options: -Seconds 6  -Size 512  -Similarity 0.13 (raise it if green is left around the animal, lower it if parts of the animal vanish)
param(
  [Parameter(Mandatory = $true)][string]$Video,
  [int]$Seconds = 6,
  [int]$Size = 512,
  [double]$Similarity = 0.13
)
$ErrorActionPreference = 'Continue'
if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
  Write-Host "ffmpeg مش متسطب. اكتب الأمر ده، واقفل PowerShell وافتحه تاني، وجرب تاني:" -ForegroundColor Yellow
  Write-Host "  winget install Gyan.FFmpeg"
  exit 1
}
if (-not (Test-Path $Video)) { Write-Host "الملف مش موجود: $Video" -ForegroundColor Red; exit 1 }
$in = (Resolve-Path $Video).Path
$dir = Split-Path $in
$name = [IO.Path]::GetFileNameWithoutExtension($in)
$culture = [Globalization.CultureInfo]::InvariantCulture
$sim = $Similarity.ToString($culture)

# 1) The background color, read from the top-left corner of the video.
$tmp = Join-Path $env:TEMP 'samar-key.rgb'
& ffmpeg -loglevel error -y -ss 0.3 -i $in -vf "crop=8:8:4:4,scale=1:1" -frames:v 1 -f rawvideo -pix_fmt rgb24 $tmp
$b = [IO.File]::ReadAllBytes($tmp)
$key = '0x{0:X2}{1:X2}{2:X2}' -f $b[0], $b[1], $b[2]
Write-Host "لون الخلفية: $key"
$keyf = "chromakey=${key}:${sim}:0.06,despill=type=green"

# 2) Where the animal is, over the whole clip, so the picture is cut tight around it.
$log = cmd /c "ffmpeg -hide_banner -t $Seconds -i `"$in`" -vf `"$keyf,alphaextract,cropdetect=limit=0.08:round=2:reset=0`" -f null - 2>&1" | Out-String
$m = [regex]::Matches($log, 'crop=\d+:\d+:\d+:\d+')
$crop = if ($m.Count) { $m[$m.Count - 1].Value + ',' } else { '' }

# 3) The moving picture: clear background, 20 frames a second, plays forever.
$webp = Join-Path $dir "$name.webp"
& ffmpeg -loglevel error -y -t $Seconds -i $in -vf "$keyf,${crop}scale='min($Size,iw)':-2:flags=lanczos,fps=20,format=yuva420p" -c:v libwebp_anim -lossless 0 -quality 75 -loop 0 -an $webp
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $webp)) { Write-Host "ما قدرتش أعمل الصورة المتحركة." -ForegroundColor Red; exit 1 }

# 4) The sound, at an even loudness.
$m4a = Join-Path $dir "$name.m4a"
& ffmpeg -loglevel error -y -t $Seconds -i $in -vn -af "loudnorm=I=-16:TP=-1.5" -ac 1 -c:a aac -b:a 96k $m4a 2>$null
$hasSound = ($LASTEXITCODE -eq 0) -and (Test-Path $m4a)

$mb = [math]::Round((Get-Item $webp).Length / 1MB, 2)
Write-Host ""
Write-Host "تم:" -ForegroundColor Green
Write-Host "  الصورة المتحركة: $webp  ($mb ميجا)"
if ($hasSound) { Write-Host "  الصوت:           $m4a" } else { Write-Host "  الفيديو مفيهوش صوت." }
if ($mb -gt 3) { Write-Host "  الملف كبير. جرب: -Size 384 أو -Seconds 4" -ForegroundColor Yellow }
Write-Host ""
Write-Host "في الداشبورد: الهدايا ← الهدية ← ارفع الـ webp في «الصورة» والـ m4a في «صوت خاص» ← احفظ."
