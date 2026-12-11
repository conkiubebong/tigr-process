# Builds and runs every test of tigr-process (Windows x64).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 [-Daomai <daomai.exe>] [-Rust] [-Go] [-Record]
#
#   1. snapshot parsers:   tests\process_probe.tg (tests\test_proc_stat.tg needs captures made on Linux, see README)
#   2. sans-IO core:       tests\test_command.tg (quoting, environment, look-up, output bound)
#   3. spawn adapter:      tests\test_spawn.tg (real child processes: the helper program)
#   3b. with -Linux (WSL): the core tests as a Linux build, then tests\linux\run_linux.ps1 (the Linux adapter,
#      which needs the module tigr-posix: -Posix <folder>)
#   4. golden comparison:  the same tests\cases.txt run by tigr-process, and by Go os/exec and Rust
#                          std::process (+ wait-timeout), outputs compared line by line. The recorded
#                          outputs are in tests\golden\; -Go / -Rust run the real Go / Rust drivers
#                          again and check they still produce the recorded files; -Record rewrites them.
# The parent environment of every run is fixed, so the outputs do not depend on the machine.
param(
    [string]$Daomai = 'e:\github\Tigr\work\release\v0.2.4\payload\daomai.exe',
    [switch]$Rust,
    [switch]$Go,
    [switch]$Linux,
    [string]$Posix = $(if ($env:TIGR_POSIX) { $env:TIGR_POSIX } else { 'E:\github\tigr-posix' }),
    [switch]$Record
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$work = Join-Path $root 'work'
$golden = Join-Path $PSScriptRoot 'golden'
$null = New-Item -ItemType Directory -Force $work, $golden
$failed = 0

function Build([string]$source, [string]$exe) {
    & $Daomai build $source --path $root -o $exe
    if ($LASTEXITCODE -ne 0) { throw "build of $source failed" }
}

function Run-Controlled([string]$exe, [string[]]$arguments, [int]$timeoutMs = 600000) {
    # Starts $exe with a fixed small environment and returns stdout lines.
    $psi = [System.Diagnostics.ProcessStartInfo]::new($exe)
    $psi.Arguments = (($arguments | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join ' ')
    $psi.UseShellExecute = $false
    if ($script:workDir) { $psi.WorkingDirectory = $script:workDir }
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables.Clear()
    $sys = $env:SystemRoot
    $psi.EnvironmentVariables['SystemRoot'] = $sys
    $psi.EnvironmentVariables['windir'] = $sys
    $psi.EnvironmentVariables['ComSpec'] = "$sys\System32\cmd.exe"
    $psi.EnvironmentVariables['PATH'] = "$sys\System32;$sys"
    $psi.EnvironmentVariables['PATHEXT'] = '.COM;.EXE;.BAT;.CMD'
    $psi.EnvironmentVariables['TEMP'] = $env:TEMP
    $psi.EnvironmentVariables['TMP'] = $env:TEMP
    $psi.EnvironmentVariables['DMV_PARENT'] = 'parent value'
    if ($script:extraEnv) { foreach ($k in $script:extraEnv.Keys) { $psi.EnvironmentVariables[$k] = $script:extraEnv[$k] } }
    $p = [System.Diagnostics.Process]::Start($psi)
    $so = $p.StandardOutput.ReadToEndAsync()
    $se = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) { $p.Kill(); throw "$exe timed out" }
    $out = $so.Result
    if ($p.ExitCode -ne 0) { Write-Host $se.Result; Write-Host "exit code $($p.ExitCode) from $exe"; $script:failed++ }
    return ($out -split "`r?`n" | Where-Object { $_ -ne '' })
}

# ---- 1. snapshot parsers (the module's original tests)
foreach ($t in 'process_probe') {
    Write-Host "== $t"
    Build (Join-Path $PSScriptRoot "$t.tg") (Join-Path $work "$t.exe")
    & (Join-Path $work "$t.exe")
    if ($LASTEXITCODE -ne 0) { throw "$t failed" }
}

# ---- 2 + 3. core and adapter tests
$helper = Join-Path $work 'helper.exe'
Build (Join-Path $PSScriptRoot 'helper.tg') $helper
Set-Content -Path (Join-Path $work 'args.cmd') -Value '@"%~dp0helper.exe" argv %*' -Encoding ASCII
$fixture = Join-Path $work 'fixture'
& (Join-Path $PSScriptRoot 'make_fixture.ps1') -Dir $fixture
$sysdir = "$env:SystemRoot\System32"
$fixturePath = "$fixture\bin1;$fixture\bin2;$sysdir;$env:SystemRoot"
if ($Go -and $Record) {
    Push-Location (Join-Path $PSScriptRoot 'golden_go')
    & go build -o (Join-Path $work 'golden_go.exe') .
    Pop-Location
    [IO.File]::WriteAllLines((Join-Path $golden 'vectors.txt'), (& (Join-Path $work 'golden_go.exe') vectors))
    $script:extraEnv = @{ PATH = $fixturePath }
    $script:workDir = $fixture
    [IO.File]::WriteAllLines((Join-Path $golden 'lookup.txt'), (Run-Controlled (Join-Path $work 'golden_go.exe') @('lookup', $fixture)))
    $script:workDir = $null
    $script:extraEnv = $null
}
$calls = @{
    test_command = @{ Args = @((Join-Path $golden 'vectors.txt')); Env = $null; Dir = $null }
    test_spawn = @{ Args = @($helper, $fixture, (Join-Path $golden 'lookup.txt')); Env = @{ PATH = $fixturePath }; Dir = $fixture }
}
foreach ($t in 'test_command', 'test_spawn') {
    Write-Host "== $t"
    Build (Join-Path $PSScriptRoot "$t.tg") (Join-Path $work "$t.exe")
    $script:extraEnv = $calls[$t].Env
    $script:workDir = $calls[$t].Dir
    $lines = Run-Controlled (Join-Path $work "$t.exe") $calls[$t].Args
    $lines | ForEach-Object { Write-Host $_ }
    $script:extraEnv = $null
    $script:workDir = $null
    if ($lines -notmatch ': passed=\d+ failed=0') { Write-Host "$t did not pass"; $failed++ }
}

# ---- 3a. the Unix half of the core (no system call: runs here too)
Write-Host '== test_unix_core'
Build (Join-Path $PSScriptRoot 'test_unix_core.tg') (Join-Path $work 'test_unix_core.exe')
$uc = & (Join-Path $work 'test_unix_core.exe')
$uc | ForEach-Object { Write-Host $_ }
if ($uc -notmatch ': passed=\d+ failed=0') { Write-Host 'test_unix_core did not pass'; $failed++ }

# ---- 3b. the same core tests on Linux (WSL), when available
if ($Linux) {
    Write-Host '== test_command on linux-x64 (WSL)'
    $lin = Join-Path $work 'test_command_linux'
    & $Daomai build (Join-Path $PSScriptRoot 'test_command.tg') --target linux-x64 --path $root -o $lin
    if ($LASTEXITCODE -ne 0) { throw 'linux build failed' }
    $wslRoot = '/mnt/' + $root.Substring(0, 1).ToLower() + ($root.Substring(2) -replace '\\', '/')
    $o = wsl -d Debian -- bash -c "cd '$wslRoot' && ./work/test_command_linux tests/golden/vectors.txt"
    $o | ForEach-Object { Write-Host $_ }
    if ($o -notmatch ': passed=\d+ failed=0') { Write-Host 'linux test_command did not pass'; $failed++ }
    # the Linux adapter: golden comparison with Go and Rust, look-up, process trees (needs tigr-posix: -Posix)
    Write-Host '== Linux adapter (tests\linux\run_linux.ps1)'
    & (Join-Path $PSScriptRoot 'linux\run_linux.ps1') -Daomai $Daomai -Posix $Posix
    if ($LASTEXITCODE -ne 0) { $failed++ }
}

# ---- 3c. Windows process listing
Write-Host '== test_win_list'
Build (Join-Path $PSScriptRoot 'test_win_list.tg') (Join-Path $work 'test_win_list.exe')
$wlLines = Run-Controlled (Join-Path $work 'test_win_list.exe') @()
$wlLines | ForEach-Object { Write-Host $_ }
if ($wlLines -notmatch ': passed=\d+ failed=0') { Write-Host 'test_win_list did not pass'; $failed++ }

# ---- 4. golden comparison
Write-Host '== golden comparison'
& (Join-Path $PSScriptRoot 'make_cases.ps1') | Out-Null
$cases = Join-Path $PSScriptRoot 'cases.txt'
$runner = Join-Path $work 'golden_runner.exe'
Build (Join-Path $PSScriptRoot 'golden_runner.tg') $runner

# Tigr, with and without the program-name line (Go does not quote the program name).
$tigr = Run-Controlled $runner @($helper, $cases)
$script:extraEnv = @{ DMV_NORAW = '1' }
$tigrNoRaw = Run-Controlled $runner @($helper, $cases)
$script:extraEnv = $null

if ($Rust) {
    $env:RUSTUP_HOME = 'e:\github\Tigr\work\rust\rustup'
    $env:CARGO_HOME = 'e:\github\Tigr\work\rust\cargo'
    $env:CARGO_TARGET_DIR = (Join-Path $work 'rust-target')
    $saved = $env:PATH
    $env:PATH = "E:\github\stream_version_2_AI\.toolchain\mingw\bin;e:\github\Tigr\work\rust\rustup\toolchains\stable-x86_64-pc-windows-gnu\bin;$saved"
    Push-Location (Join-Path $PSScriptRoot 'golden_rust')
    $ErrorActionPreference = 'Continue'
    & 'e:\github\Tigr\work\rust\cargo\bin\cargo.exe' build --release 2>&1 | Out-Host
    $ErrorActionPreference = 'Stop'
    Pop-Location
    $env:PATH = $saved
    $rustLines = Run-Controlled (Join-Path $env:CARGO_TARGET_DIR 'release\golden_rust.exe') @($helper, $cases)
    if ($Record) { [IO.File]::WriteAllLines((Join-Path $golden 'rust.txt'), $rustLines) }
}
if ($Go) {
    Push-Location (Join-Path $PSScriptRoot 'golden_go')
    & go build -o (Join-Path $work 'golden_go.exe') .
    Pop-Location
    if ($LASTEXITCODE -ne 0) { throw 'go build failed' }
    $script:extraEnv = @{ DMV_NORAW = '1' }
    $goLines = Run-Controlled (Join-Path $work 'golden_go.exe') @($helper, $cases)
    $script:extraEnv = $null
    if ($Record) { [IO.File]::WriteAllLines((Join-Path $golden 'go.txt'), $goLines) }
}

function Compare-Golden([string]$what, [string[]]$got, [string]$file, [string[]]$skipMarks) {
    $want = Get-Content $file -Encoding UTF8
    $gotMap = @{}; foreach ($l in $got) { $gotMap[($l -split ':')[0]] = $l }
    $bad = 0
    foreach ($w in $want) {
        $name = ($w -split ':')[0]
        if ($w -match ': SKIP$') { continue }
        if (-not $gotMap.ContainsKey($name)) { Write-Host "MISSING $what $name"; $bad++; continue }
        if ($gotMap[$name] -ne $w) { Write-Host "DIFF $what"; Write-Host "  tigr: $($gotMap[$name].Substring(0, [Math]::Min(300, $gotMap[$name].Length)))"; Write-Host "  want: $($w.Substring(0, [Math]::Min(300, $w.Length)))"; $bad++ }
    }
    $n = ($want | Where-Object { $_ -notmatch ': SKIP$' }).Count
    if ($bad -eq 0) { Write-Host "$what : $n cases identical" }
    return $bad
}
$failed += Compare-Golden 'Tigr vs Rust std::process' $tigr (Join-Path $golden 'rust.txt')
$failed += Compare-Golden 'Tigr vs Go os/exec' $tigrNoRaw (Join-Path $golden 'go.txt')
if ($Rust -and -not $Record) {
    if (Compare-Object $rustLines (Get-Content (Join-Path $golden 'rust.txt') -Encoding UTF8)) { Write-Host 'Rust driver output differs from recorded rust.txt'; $failed++ }
}
if ($Go -and -not $Record) {
    if (Compare-Object $goLines (Get-Content (Join-Path $golden 'go.txt') -Encoding UTF8)) { Write-Host 'Go driver output differs from recorded go.txt'; $failed++ }
}
if ($failed -ne 0) { Write-Host "RESULT: FAIL ($failed)"; exit 1 }
Write-Host 'RESULT: PASS'
