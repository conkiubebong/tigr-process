# Writes tests/linux/cases.txt: one line per case,  NAME PROGRAM [opts...] -- [ARGS as hex...]
# opts: env:set:NAME:hex  env:rm:NAME  env:clear  cwd:hex  stdin:hex  stdinrep:hex:count  timeout:ms
# The programs are system tools (sh, printenv, cat, ...) found by absolute path or by PATH=/usr/bin:/bin.
$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding $false
function Hex([string]$s) { if ($s -eq '') { return '~' }; ($utf8.GetBytes($s) | ForEach-Object { $_.ToString('x2') }) -join '' }
$lines = New-Object System.Collections.Generic.List[string]
function Case([string]$name, [string]$prog, [string[]]$opts, [string[]]$argv) {
    $o = ''; if ($opts.Count -gt 0) { $o = ' ' + ($opts -join ' ') }
    $a = ''; if ($argv.Count -gt 0) { $a = ' ' + (($argv | ForEach-Object { Hex $_ }) -join ' ') }
    $script:lines.Add("$name $prog$o --$a")
}
$sh = '/bin/sh'
$show = 'printf "[%s]\n" "$@"'
# arguments reach the program unchanged (no quoting layer on Unix, no shell)
$argsets = [ordered]@{
    'plain' = @('a', 'b', 'c'); 'empty' = @('', 'x', ''); 'space' = @('a b', ' lead', 'trail ', 'two  spaces');
    'tab' = @("a`tb"); 'quote' = @('a"b', '"', '""', "it's", "'"); 'backslash' = @('a\b', '\', '\\', 'a\"b');
    'glob' = @('*', '?', '[a]', '~', '$HOME', '`id`', '$(id)', 'a;b', 'a|b', 'a&b', 'a>b', '<', '#x', '!');
    'newline' = @("a`nb", "`n", "x`r`ny"); 'utf8' = @('h' + [char]0xe9 + 'llo w' + [char]0xf6 + 'rld', [string][char]0x4e2d + [char]0x6587, [char]::ConvertFromUtf32(0x1F600));
    'dash' = @('-n', '--', '-e', '-'); 'equals' = @('A=B', '=', '==x')
}
foreach ($k in $argsets.Keys) { Case "args-$k" $sh @() (@('-c', $show, 'sh') + $argsets[$k]) }
Case 'args-long' $sh @() @('-c', 'printf "%s" "$1" | wc -c', 'sh', ('a' * 100000))
Case 'args-many' $sh @() (@('-c', 'echo $#', 'sh') + (1..2000 | ForEach-Object { "arg$_" }))
Case 'argv0' $sh @() @('-c', 'echo "$0"', 'name-zero')
# exit codes
foreach ($c in 0, 1, 2, 3, 42, 100, 126, 127, 128, 200, 255) { Case "exit-$c" $sh @() @('-c', "exit $c") }
# output streams
Case 'out-err' $sh @() @('-c', 'echo to-out; echo to-err >&2')
Case 'out-binary' $sh @() @('-c', 'printf "\000\001\377abc\n"')
Case 'out-empty' $sh @() @('-c', ':')
Case 'out-nonl' $sh @() @('-c', 'printf abc')
Case 'out-big' $sh @() @('-c', 'yes abcdefg | head -c 900000')
Case 'err-big' $sh @() @('-c', 'yes abcdefg | head -c 700000 >&2')
Case 'out-err-big' $sh @() @('-c', 'yes out | head -c 300000; yes err | head -c 300000 >&2')
# standard input
Case 'stdin-none' '/bin/cat' @() @()
Case 'stdin-cat' '/bin/cat' @('stdin:' + (Hex "hello`nworld`n")) @()
Case 'stdin-wc' '/usr/bin/wc' @('stdin:' + (Hex 'x')) @('-c')
Case 'stdin-binary' '/bin/cat' @('stdin:00ff00fe0a') @()
Case 'stdin-large' '/bin/cat' @('stdinrep:' + (Hex ('0123456789abcdef' * 64)) + ':1024') @()
Case 'stdin-early-close' $sh @('stdinrep:' + (Hex ('0123456789abcdef' * 64)) + ':2048') @('-c', 'head -c 10; echo done')
Case 'stdin-ignored' $sh @('stdinrep:' + (Hex ('0123456789abcdef' * 64)) + ':512') @('-c', 'echo not-reading')
Case 'stdin-eof-empty' $sh @() @('-c', 'cat; echo "eof ok"')
# environment (absolute programs: lookup does not depend on the cleared PATH)
$pe = '/usr/bin/printenv'
Case 'env-inherit' $pe @() @('DMV_PARENT')
Case 'env-set' $pe @('env:set:DMV_A:' + (Hex 'value a')) @('DMV_A')
Case 'env-set-empty' $sh @('env:set:DMV_A:~') @('-c', 'printenv DMV_A; echo "rc=$?"')
Case 'env-override' $pe @('env:set:DMV_PARENT:' + (Hex 'changed')) @('DMV_PARENT')
Case 'env-remove' $sh @('env:rm:DMV_PARENT') @('-c', 'printenv DMV_PARENT; echo "rc=$?"')
Case 'env-remove-absent' $sh @('env:rm:DMV_NOT_THERE') @('-c', 'printenv DMV_PARENT; echo "rc=$?"')
Case 'env-clear' '/usr/bin/env' @('env:clear') @()
Case 'env-clear-set' '/usr/bin/env' @('env:clear', ('env:set:ONLY:' + (Hex 'one'))) @()
Case 'env-set-then-remove' $sh @(('env:set:DMV_A:' + (Hex '1')), 'env:rm:DMV_A') @('-c', 'printenv DMV_A; echo "rc=$?"')
Case 'env-remove-then-set' $sh @('env:rm:DMV_A', ('env:set:DMV_A:' + (Hex '2'))) @('-c', 'printenv DMV_A')
Case 'env-set-twice' $sh @(('env:set:DMV_A:' + (Hex 'first')), ('env:set:DMV_A:' + (Hex 'second'))) @('-c', 'printenv DMV_A')
Case 'env-clear-then-set' '/usr/bin/env' @(('env:set:DMV_A:' + (Hex 'x')), 'env:clear', ('env:set:DMV_B:' + (Hex 'y'))) @()
Case 'env-case-sensitive' $sh @('env:set:dmv_parent:' + (Hex 'lower')) @('-c', 'printenv DMV_PARENT; printenv dmv_parent')
Case 'env-utf8' $pe @('env:set:DMV_U:' + (Hex ('h' + [char]0xe9 + 'llo ' + [char]0x4e2d))) @('DMV_U')
Case 'env-equals-in-value' $pe @('env:set:DMV_E:' + (Hex 'a=b=c')) @('DMV_E')
Case 'env-newline-value' $pe @('env:set:DMV_N:' + (Hex "l1`nl2")) @('DMV_N')
Case 'env-path-changed' $sh @('env:set:PATH:' + (Hex '/usr/local/dmv')) @('-c', 'echo "$PATH"')
Case 'env-lookup-uses-child-path' 'printenv' @('env:set:PATH:' + (Hex '/usr/bin')) @('DMV_PARENT')
# working directory
Case 'cwd-tmp' '/bin/pwd' @('cwd:' + (Hex '/tmp')) @()
Case 'cwd-usr' '/bin/pwd' @('cwd:' + (Hex '/usr/lib')) @()
Case 'cwd-missing' '/bin/pwd' @('cwd:' + (Hex '/dmv/no/such/dir')) @()
Case 'cwd-is-file' '/bin/pwd' @('cwd:' + (Hex '/etc/hostname')) @()
Case 'cwd-relative-program' $sh @('cwd:' + (Hex '/bin')) @('-c', 'pwd')
# the program itself
Case 'prog-bare' 'sh' @() @('-c', 'echo bare-lookup')
Case 'prog-missing' 'dmv-no-such-program' @() @()
Case 'prog-missing-path' '/dmv/no/such/program' @() @()
Case 'prog-dir' '/tmp' @() @()
Case 'prog-not-executable' '/etc/hostname' @() @()
Case 'prog-slash-relative-missing' './dmv-no-such' @() @()
Case 'prog-empty-arg-list' '/bin/echo' @() @()
Case 'prog-true' '/bin/true' @() @()
Case 'prog-false' '/bin/false' @() @()
# death by signal, timeouts
Case 'sig-term' $sh @() @('-c', 'kill -TERM $$')
Case 'sig-kill' $sh @() @('-c', 'kill -KILL $$')
Case 'sig-segv' $sh @() @('-c', 'kill -SEGV $$')
Case 'sig-hup' $sh @() @('-c', 'kill -HUP $$')
Case 'sig-int' $sh @() @('-c', 'kill -INT $$')
Case 'sig-abrt' $sh @() @('-c', 'ulimit -c 0; kill -ABRT $$')
Case 'timeout-sleep' '/bin/sleep' @('timeout:300') @('10')
Case 'timeout-not-hit' '/bin/sleep' @('timeout:5000') @('0.05')
Case 'timeout-after-output' $sh @('timeout:400') @('-c', 'echo before; sleep 10')
Case 'timeout-zero-output' $sh @('timeout:300') @('-c', 'while :; do :; done')
Case 'timeout-grandchild-holds-pipe' $sh @('timeout:300') @('-c', 'sleep 2 & echo started; wait')
# the child sees a clean process: descriptors, signals
Case 'fds-clean' $sh @() @('-c', 'ls /proc/self/fd')
Case 'sigpipe-default' $sh @() @('-c', 'yes | head -c 1; echo " done"')
Case 'stdout-is-pipe' $sh @() @('-c', 'test -p /dev/stdout && echo pipe')
Case 'stdin-is-null' $sh @() @('-c', 'ls -l /proc/self/fd/0 | sed "s/.*-> //"')
Case 'sigmask-empty' $sh @() @('-c', 'grep -E "^(SigBlk|SigIgn)" /proc/self/status | tr -d "\t"')
Case 'umask-inherited' $sh @() @('-c', 'umask')
Case 'ppid-differs' $sh @() @('-c', 'test "$PPID" -gt 1 && echo has-parent')
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'cases.txt'), (($lines -join "`n") + "`n"), $utf8)
Write-Host "cases.txt: $($lines.Count) cases"
