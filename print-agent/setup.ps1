# SahilPrint Print Agent — Windows 10/11 Setup Script
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

Write-Host "=== SahilPrint Print Agent Setup ===" -ForegroundColor Cyan

function Download-FileWithProgress([string]$Url, [string]$OutFile) {
  $curl = Join-Path $env:SystemRoot "System32\curl.exe"
  if (Test-Path $curl) {
    & $curl -fL --progress-bar -A "Mozilla/5.0" -o $OutFile $Url
    if ($LASTEXITCODE -ne 0) { throw "Download failed from $Url" }
  } else {
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -UserAgent "Mozilla/5.0"
  }
}

# 1. Check for a real Python 3.10+ interpreter (ignore Microsoft Store stub)
function Find-Python {
  $candidates = @()
  $candidates += Get-ChildItem "$env:LOCALAPPDATA\Programs\Python\Python3*\python.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -ExpandProperty FullName
  $candidates += Get-ChildItem "C:\Program Files\Python3*\python.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -ExpandProperty FullName
  foreach ($cmd in @("py", "python")) {
    $found = Get-Command $cmd -ErrorAction SilentlyContinue
    if ($found -and $found.Source -notmatch "WindowsApps") { $candidates += $found.Source }
  }
  foreach ($exe in $candidates) {
    try {
      $ver = & $exe -c "import sys; print(1 if sys.version_info >= (3, 10) else 0)" 2>$null
      if ($LASTEXITCODE -eq 0 -and "$ver".Trim() -eq "1") { return $exe }
    } catch {}
  }
  return $null
}

$py = Find-Python
if (-not $py) {
  Write-Host "Downloading official Python 3.12 installer..." -ForegroundColor Yellow
  $pySetup = Join-Path $env:TEMP "python-3.12.8-amd64.exe"
  Download-FileWithProgress -Url "https://www.python.org/ftp/python/3.12.8/python-3.12.8-amd64.exe" -OutFile $pySetup
  Write-Host "Installing Python 3.12 (takes ~20-30 seconds)..." -ForegroundColor Yellow
  Start-Process -FilePath $pySetup -ArgumentList "/quiet InstallAllUsers=0 PrependPath=1 Include_test=0" -Wait
  Remove-Item $pySetup -Force -ErrorAction SilentlyContinue
  $py = Find-Python
  if (-not $py) {
    Write-Host "Download Python 3.12 from https://www.python.org/downloads/ (check 'Add python.exe to PATH')." -ForegroundColor Yellow
    exit 1
  }
}

Write-Host "Using Python: $py" -ForegroundColor Green

# 2. Create virtual environment & install dependencies
if (-not (Test-Path ".venv")) {
  Write-Host "Creating virtual environment (.venv)..." -ForegroundColor Cyan
  & $py -m venv .venv
}

Write-Host "Installing Python dependencies..." -ForegroundColor Cyan
.\.venv\Scripts\python.exe -m pip install --disable-pip-version-check --no-input -r requirements.txt

# 3. Check for SumatraPDF (required for real physical printing; optional for --simulate)
$sumatraPaths = @(
  ".\SumatraPDF.exe",
  "$env:APPDATA\SahilPrintAgent\SumatraPDF.exe",
  "$env:LOCALAPPDATA\SumatraPDF\SumatraPDF.exe",
  "C:\Program Files\SumatraPDF\SumatraPDF.exe"
)
$hasSumatra = $sumatraPaths | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $hasSumatra) {
  Write-Host "`nSumatraPDF not detected (needed for real printers, NOT needed for --simulate)." -ForegroundColor Yellow
  $ans = Read-Host "Download portable SumatraPDF now? [Y/n]"
  if ($ans -eq "" -or $ans -match "^[Yy]") {
    $zipPath = Join-Path $env:TEMP "SumatraPDF-portable.zip"
    $tmpDir = Join-Path $env:TEMP "SumatraPDF-extract"
    foreach ($u in @("https://www.sumatrapdfreader.org/dl/rel/3.5.2/SumatraPDF-3.5.2-64.zip", "https://www.sumatrapdfreader.org/dl/rel/3.6.1/SumatraPDF-3.6.1-64.zip")) {
      try {
        if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force }
        Download-FileWithProgress -Url $u -OutFile $zipPath
        Expand-Archive -Path $zipPath -DestinationPath $tmpDir -Force
        $exe = Get-ChildItem $tmpDir -Filter "SumatraPDF*.exe" | Select-Object -First 1
        if ($exe) { Copy-Item $exe.FullName ".\SumatraPDF.exe" -Force; $hasSumatra = ".\SumatraPDF.exe"; break }
      } catch {}
    }
    Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
    Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
  }
} else {
  Write-Host "Found SumatraPDF: $hasSumatra" -ForegroundColor Green
}

Write-Host "`nSetup complete!" -ForegroundColor Green
Write-Host "Next steps:"
Write-Host "  1. Open http://localhost:3000/shop-admin/printers and click 'Generate pairing code'"
Write-Host "  2. Pair (real printer):    .\.venv\Scripts\python.exe agent.py --pair --auto-printer"
Write-Host "     Pair (test simulator):  .\.venv\Scripts\python.exe agent.py --pair --simulate"
Write-Host "  3. Start agent:            .\.venv\Scripts\python.exe agent.py"
Write-Host "     (or with simulator):    .\.venv\Scripts\python.exe agent.py --simulate"
