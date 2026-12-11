# Linux half of the tigr-process tests (a Windows host with WSL; on Linux run the same steps by hand):
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\linux\run_linux.ps1 -Daomai <daomai.exe> -Posix <tigr-posix folder> [-Go] [-Rust] [-Record]
#
#   1. tests/test_unix_core.tg      sans-IO Unix core (environment block, status text), as a linux-x64 build
#   2. tests/linux/golden_runner.tg the 90 cases of tests/linux/cases.txt through tigr-process (libc posix_spawn path
#                                   and, again, the fork path), compared line by line with the recorded output of
#                                   Rust std::process (golden/rust.txt) and Go os/exec (golden/go.txt)
#   3. tests/linux/lookup_runner.tg proc_find_program against Go's exec.LookPath on a fixture (absolute and relative PATH)
#   4. tests/linux/test_adapter.tg  process trees, groups, signals, descriptors, limits, concurrency, speed
# -Go / -Rust rebuild the Go and Rust drivers and check they still print the recorded files; -Record rewrites the files.
# Every program runs with a fixed environment (env -i PATH=/usr/bin:/bin DMV_PARENT="parent value"), so results do not
# depend on the machine. Rust is built for x86_64-unknown-linux-musl with rust-lld (no C linker needed).
param(
    [string]$Daomai = $(if ($env:DAOMAI) { $env:DAOMAI } else { 'daomai' }),
    [string]$Posix = $(if ($env:TIGR_POSIX) { $env:TIGR_POSIX } else { 'E:\github\tigr-posix' }),
    [string]$Distro = 'Debian',
    [switch]$Go, [switch]$Rust, [switch]$Record
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$work = Join-Path $root 'work'
$golden = Join-Path $PSScriptRoot 'golden'
$null = New-Item -ItemType Directory -Force $work, $golden
$failed = 0
function ToWsl([string]$p) { '/mnt/' + $p.Substring(0, 1).ToLower() + ($p.Substring(2) -replace '\\', '/') }
function Invoke-Wsl([string]$cmd) { $o = wsl -d $Distro -- bash -c $cmd; $script:wslExit = $LASTEXITCODE; return $o }
function Build([string]$source, [string]$exe) {
    & $Daomai build $source --target=linux-x64 --path $root --path (Join-Path $root 'tests') --path $Posix -o $exe
    if ($LASTEXITCODE -ne 0) { throw "build of $source failed" }
}
$wroot = ToWsl $root
$envi = "env -i PATH=/usr/bin:/bin DMV_PARENT='parent value'"

& (Join-Path $PSScriptRoot 'make_cases.ps1') | Out-Null
$cases = "$wroot/tests/linux/cases.txt"

# -- drivers
if ($Go) {
    Push-Location (Join-Path $root 'tests\golden_go')
    $env:GOOS = 'linux'; $env:GOARCH = 'amd64'; $env:CGO_ENABLED = '0'
    & go build -o (Join-Path $work 'golden_go_linux') ./linux
    $env:GOOS = $null
    Pop-Location
    $goLines = Invoke-Wsl "$envi '$wroot/work/golden_go_linux' '$cases'"
    if ($Record) { [IO.File]::WriteAllLines((Join-Path $golden 'go.txt'), $goLines) }
    elseif (Compare-Object $goLines (Get-Content (Join-Path $golden 'go.txt'))) { Write-Host 'Go driver output differs from golden/go.txt'; $failed++ }
}
if ($Rust) {
    $env:RUSTUP_HOME = 'e:\github\Tigr\work\rust\rustup'; $env:CARGO_HOME = 'e:\github\Tigr\work\rust\cargo'
    $env:CARGO_TARGET_DIR = (Join-Path $work 'rust-target')
    $tc = 'e:\github\Tigr\work\rust\rustup\toolchains\stable-x86_64-pc-windows-gnu'
    $env:CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER = (Get-ChildItem $tc -Recurse -Filter 'rust-lld.exe' | Select-Object -First 1).FullName
    $env:RUSTFLAGS = '-C link-self-contained=yes -C linker-flavor=ld.lld'
    $saved = $env:PATH; $env:PATH = "$tc\bin;$saved"
    Push-Location (Join-Path $root 'tests\golden_rust')
    $ErrorActionPreference = 'Continue'
    & 'e:\github\Tigr\work\rust\cargo\bin\cargo.exe' build --release --target x86_64-unknown-linux-musl --bin golden_linux 2>&1 | Out-Host
    $ErrorActionPreference = 'Stop'
    Pop-Location
    $env:PATH = $saved
    $rustLines = Invoke-Wsl "$envi '$wroot/work/rust-target/x86_64-unknown-linux-musl/release/golden_linux' '$cases'"
    if ($Record) { [IO.File]::WriteAllLines((Join-Path $golden 'rust.txt'), $rustLines) }
    elseif (Compare-Object $rustLines (Get-Content (Join-Path $golden 'rust.txt'))) { Write-Host 'Rust driver output differs from golden/rust.txt'; $failed++ }
}

# -- 1. Unix core
Write-Host '== test_unix_core (linux-x64 in WSL)'
Build (Join-Path $root 'tests\test_unix_core.tg') (Join-Path $work 'test_unix_core_linux')
$o = Invoke-Wsl "cd '$wroot' && work/test_unix_core_linux"
$o | ForEach-Object { Write-Host $_ }
if (($o -join "`n") -notmatch ': passed=\d+ failed=0') { Write-Host 'unix core did not pass'; $failed++ }

# -- 2. golden comparison
function Compare-Golden([string]$what, [string[]]$got, [string]$file, [string[]]$skip) {
    $want = Get-Content $file -Encoding UTF8
    $map = @{}; foreach ($l in $got) { $map[($l -split ':')[0]] = $l }
    $bad = 0; $n = 0
    foreach ($w in $want) {
        $name = ($w -split ':')[0]
        if ($skip -contains $name) { continue }
        $n++
        if (-not $map.ContainsKey($name)) { Write-Host "MISSING $what $name"; $bad++; continue }
        if ($map[$name] -ne $w) { Write-Host "DIFF $what"; Write-Host "  tigr: $($map[$name].Substring(0, [Math]::Min(300, $map[$name].Length)))"; Write-Host "  want: $($w.Substring(0, [Math]::Min(300, $w.Length)))"; $bad++ }
    }
    if ($bad -eq 0) { Write-Host "$what : $n cases identical" }
    return $bad
}
Write-Host '== golden comparison (linux-x64 in WSL)'
Build (Join-Path $PSScriptRoot 'golden_runner.tg') (Join-Path $work 'golden_runner_linux')
$tigr = Invoke-Wsl "$envi '$wroot/work/golden_runner_linux' '$cases'"
$tigrFork = Invoke-Wsl "$envi DMV_USE_FORK=1 '$wroot/work/golden_runner_linux' '$cases'"
# Go copies the working directory into $PWD for the child; Rust and Tigr do not (documented in the README).
$goOnly = @('cwd-relative-program')
$failed += Compare-Golden 'Tigr (posix_spawn) vs Rust std::process' $tigr (Join-Path $golden 'rust.txt') @()
$failed += Compare-Golden 'Tigr (fork path)  vs Rust std::process' $tigrFork (Join-Path $golden 'rust.txt') @()
$failed += Compare-Golden 'Tigr (posix_spawn) vs Go os/exec' $tigr (Join-Path $golden 'go.txt') $goOnly
$failed += Compare-Golden 'Tigr (fork path)  vs Go os/exec' $tigrFork (Join-Path $golden 'go.txt') $goOnly

# -- 3. look-up
Write-Host '== look-up against exec.LookPath'
Build (Join-Path $PSScriptRoot 'lookup_runner.tg') (Join-Path $work 'lookup_runner_linux')
if (-not (Test-Path (Join-Path $work 'golden_go_linux'))) {
    Push-Location (Join-Path $root 'tests\golden_go')
    $env:GOOS = 'linux'; $env:GOARCH = 'amd64'; $env:CGO_ENABLED = '0'
    & go build -o (Join-Path $work 'golden_go_linux') ./linux
    $env:GOOS = $null
    Pop-Location
}
$o = Invoke-Wsl "sh '$wroot/tests/linux/lookup_check.sh' '$wroot/work/golden_go_linux' '$wroot/work/lookup_runner_linux' /tmp/dmv-proc-lookup"
$o | ForEach-Object { Write-Host $_ }
if ($wslExit -ne 0) { Write-Host "look-up check exit status $wslExit"; $failed++ }

# -- 4. adapter
Write-Host '== adapter tests (linux-x64 in WSL)'
Build (Join-Path $PSScriptRoot 'test_adapter.tg') (Join-Path $work 'test_adapter_linux')
$o = Invoke-Wsl "cd '$wroot' && timeout 300 work/test_adapter_linux"
$o | ForEach-Object { Write-Host $_ }
if (($o -join "`n") -notmatch 'linux_adapter: passed=\d+ failed=0') { Write-Host 'adapter did not pass'; $failed++ }

if ($failed -ne 0) { Write-Host "RESULT: FAIL ($failed)"; exit 1 }
Write-Host 'RESULT: PASS'
