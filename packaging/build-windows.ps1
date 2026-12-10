# build-windows.ps1 - compile Kato for Windows with Nuitka, and make Kato-Setup.exe. One script for Bob (a `command`
# build in recipe.vml, run on the Windows machine) and for a PowerShell window; it follows the Windows job in
# .github/workflows/release.yml step for step, without the Store package (that stays with GitHub's clean build).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File packaging\build-windows.ps1 [-Version 1.2.2]
#
# Result: packaging\Output\Kato-Setup.exe
# Python 3.12 and Inno Setup are installed for this user the first time, if they aren't there. The build tools live
# in a venv of their own (%USERPROFILE%\.cache\kato-build\venv, or $env:KATO_BUILD_VENV).
param([string]$Version = "")
$ErrorActionPreference = "Continue"       # (Nuitka writes its progress to stderr: each step's exit code is checked instead)
Set-Location (Join-Path $PSScriptRoot "..")

function Step($t) { Write-Host "==> $t" }
function Fail($t) { Write-Host "FAILED: $t"; exit 1 }
function Check($what) { if ($LASTEXITCODE -ne 0) { Fail $what } }

if (-not $Version) {
    $m = Select-String -Path kato.py -Pattern '^VERSION = "(.*)"' | Select-Object -First 1
    if ($m) { $Version = $m.Matches[0].Groups[1].Value }
}
if (-not $Version) { Fail "can't read the version from kato.py" }
Step "Kato ${Version}: Windows build on $env:COMPUTERNAME"

function Find-Python {
    foreach ($p in "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe", "$env:ProgramFiles\Python312\python.exe") {
        if (Test-Path $p) { return $p }
    }
    $p = & py -3.12 -c "import sys; print(sys.executable)" 2>$null
    if ($LASTEXITCODE -eq 0 -and $p) { return $p.Trim() }
    return $null
}
function Find-Iscc {
    foreach ($p in "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
                   "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") {
        if (Test-Path $p) { return $p }
    }
    return $null
}
$python = Find-Python
if (-not $python) {
    Step "Installing Python 3.12 (first time only)"
    winget install -e --id Python.Python.3.12 --scope user --silent --accept-package-agreements --accept-source-agreements | Out-Host
    $python = Find-Python
    if (-not $python) { Fail "Python 3.12 isn't installed and winget couldn't install it: install it by hand (python.org), then build again" }
}
$iscc = Find-Iscc
if (-not $iscc) {
    Step "Installing Inno Setup (first time only)"
    winget install -e --id JRSoftware.InnoSetup --silent --accept-package-agreements --accept-source-agreements | Out-Host
    $iscc = Find-Iscc
    if (-not $iscc) { Fail "Inno Setup isn't installed and winget couldn't install it: install it by hand (jrsoftware.org), then build again" }
}
Write-Host "    python: $python"
Write-Host "    inno setup: $iscc"

# Defender scans every file the C compiler writes, which makes a Nuitka build several times slower: leave this
# folder and Nuitka's own out of the scan. Needs admin; quietly skipped without.
try { Add-MpPreference -ExclusionPath (Get-Location).Path, "$env:LOCALAPPDATA\Nuitka" -ErrorAction Stop } catch { }

$venv = if ($env:KATO_BUILD_VENV) { $env:KATO_BUILD_VENV } else { Join-Path $HOME ".cache\kato-build\venv" }
$py = Join-Path $venv "Scripts\python.exe"
if (-not (Test-Path $py)) {
    Step "Making the build venv ($venv)"
    & $python -m venv $venv; Check "making the build venv"
}

Step "The build tools"
& $py -m pip install -q --upgrade pip; Check "upgrading pip"
& $py -m pip install -q -r requirements.txt nuitka ordered-set zstandard pywin32; Check "installing the build tools"

Step "Making the icon"
& $py packaging/make_icon.py packaging/kato.ico; Check "making the icon"

Step "Compiling Kato with Nuitka (the first time takes a while)"
foreach ($d in "build\kato.dist", "build\kato_service.dist", "packaging\Output") { if (Test-Path $d) { Remove-Item -Recurse -Force $d } }
& $py -m nuitka --standalone --assume-yes-for-downloads --enable-plugin=pyside6 `
    --windows-console-mode=disable --windows-icon-from-ico=packaging/kato.ico `
    --include-module=pynput.keyboard._win32 --include-module=pynput.mouse._win32 `
    --company-name=Wallisoft --product-name=Kato `
    --file-version=$Version --product-version=$Version `
    --output-dir=build kato.py
Check "compiling Kato"

Step "Compiling the secure-desktop service with Nuitka"
& $py -m nuitka --standalone --assume-yes-for-downloads `
    --include-module=win32timezone --include-module=servicemanager `
    --include-module=ntsecuritycon --include-module=win32security `
    --include-module=win32service --include-module=win32file --include-module=win32pipe `
    --output-filename=kato-service.exe `
    --company-name=Wallisoft --product-name="Kato Input Service" `
    --file-version=$Version --product-version=$Version `
    --output-dir=build packaging/kato_service.py
Check "compiling the input service"

Step "Making Kato-Setup.exe"
& $iscc "/DAppVersion=$Version" packaging\kato.iss; Check "making Kato-Setup.exe"
if (-not (Test-Path packaging\Output\Kato-Setup.exe)) { Fail "Inno Setup ran, but packaging\Output\Kato-Setup.exe isn't there" }

$size = [math]::Round((Get-Item packaging\Output\Kato-Setup.exe).Length / 1MB, 1)
Step "Kato $Version for Windows: packaging\Output\Kato-Setup.exe ($size MB)"
exit 0
