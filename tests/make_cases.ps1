# Writes tests/cases.txt, the shared case list of the golden tests.
#
# One case per line:  <name> <mode> <options...> -- <hex argument>...
#   mode      the helper's mode word (tests/helper.tg)
#   options   env:set:NAME:HEXVALUE  env:rm:NAME  env:clear  cwd:HEXDIR
#             stdin:HEXDATA  timeout:MS
#   arguments are UTF-8 bytes in hex; "~" is the empty argument
# The Tigr runner, the Go driver and the Rust driver read this same file, so
# the three start exactly the same commands.
param([string]$Out = (Join-Path $PSScriptRoot 'cases.txt'))
$ErrorActionPreference = 'Stop'

function Hex([string]$s) {
    if ($s -eq '') { return '~' }
    $b = [Text.Encoding]::UTF8.GetBytes($s)
    return (($b | ForEach-Object { '{0:x2}' -f $_ }) -join '')
}
$lines = New-Object System.Collections.Generic.List[string]
function Case([string]$name, [string]$mode, [string[]]$opts, [string[]]$args2) {
    $o = ''
    if ($opts) { $o = ($opts -join ' ') + ' ' }
    $a = ''
    if ($args2) { $a = ' ' + (($args2 | ForEach-Object { Hex $_ }) -join ' ') }
    $lines.Add("$name $mode $o--$a")
}

# --- argument quoting
$bs = '\'
Case 'args-plain' 'argv' @() @('a', 'b', 'c')
Case 'args-empty' 'argv' @() @('', 'x', '')
Case 'args-space' 'argv' @() @('a b', 'c  d', ' lead', 'trail ')
Case 'args-tab' 'argv' @() @("a`tb", "`t")
Case 'args-quote' 'argv' @() @('a"b', '"', '""', '"a"', 'a"')
Case 'args-backslash' 'argv' @() @("a${bs}b", $bs, "$bs$bs", "a$bs", "a b$bs", "a b$bs$bs", "x$bs`"y", "x$bs$bs`"y", "a b$bs`"c d", "$bs$bs$bs`"")
Case 'args-unc' 'argv' @() @("$bs${bs}server${bs}share", "C:${bs}Program Files${bs}x y${bs}", "C:${bs}dir${bs}")
Case 'args-unicode' 'argv' @() @("h$([char]0xe9)llo", "$([char]0x4e2d)$([char]0x6587)", "$([char]::ConvertFromUtf32(0x1F600)) emoji", "$([char]0xe9) $([char]0xe9)")
Case 'args-shell' 'argv' @() @('%PATH%', 'a&b', 'a|b', '^x', '<>', '(x)', '!x!', '%%', 'a;b', "it's", '$x', '`x')
Case 'args-glob' 'argv' @() @('*.txt', '?', '[a]', '/c', '/d:x', '--flag=x y', 'a=b')
Case 'args-spaces-only' 'argv' @() @(' ', '  ', "`t ")
Case 'args-newline' 'argv' @() @("a`nb", "a`r`nb", "x`r")
Case 'args-long' 'argv' @() @(('x' * 5000), ('y z' * 400), ($bs * 3000))
$many = 1..60 | ForEach-Object { "arg$_" }
Case 'args-many' 'argv' @() $many
Case 'args-none' 'argv' @() @()
# the same with every argument forced into quotes is a Rust-only option; see test_spawn.tg

# --- batch files (cmd.exe; Rust's quoting. Go does not quote for cmd: skipped there)
$q = '"'
Case 'bat-plain' 'BATCH' @() @('a', 'b')
Case 'bat-space' 'BATCH' @() @('a b', 'c  d')
Case 'bat-empty' 'BATCH' @() @('', 'x')
Case 'bat-amp' 'BATCH' @() @('a&b', 'a|b', '<x>', '(y)')
Case 'bat-percent' 'BATCH' @() @('%PATH%', '%%', 'a%b')
Case 'bat-quote' 'BATCH' @() @("a${q}b", $q, "say ${q}hi${q} now")
Case 'bat-caret' 'BATCH' @() @('^x', 'a^^b', '!x!')
Case 'bat-backslash' 'BATCH' @() @('a\', 'a b\', "x\${q}y")
Case 'bat-newline' 'BATCH' @() @("a`nb")
Case 'bat-injection' 'BATCH' @() @("$q & echo pwned & $q", "x$q&calc")

# --- environment
Case 'env-inherit' 'env' @() @('DMV_PARENT', 'DMV_A', 'Path')
Case 'env-set' 'env' @("env:set:DMV_A:$(Hex 'va lue')") @('DMV_A', 'DMV_PARENT')
Case 'env-set-unicode' 'env' @("env:set:DMV_U:$(Hex ("h$([char]0xe9)llo $([char]0x4e2d)"))") @('DMV_U')
Case 'env-set-empty' 'env' @('env:set:DMV_E:~') @('DMV_E')
Case 'env-replace-case' 'env' @("env:set:dmv_parent:$(Hex 'lower')") @('DMV_PARENT')
Case 'env-remove' 'env' @('env:rm:DMV_PARENT') @('DMV_PARENT', 'DMV_A')
Case 'env-later-wins' 'env' @("env:set:DMV_A:$(Hex 'one')", "env:set:DMV_A:$(Hex 'two')", 'env:rm:DMV_B', "env:set:DMV_B:$(Hex 'bee')") @('DMV_A', 'DMV_B')
Case 'env-order' 'envdump' @("env:set:ZZZ_LAST:$(Hex '1')", "env:set:aaa_first:$(Hex '2')", "env:set:Mmm_Mid:$(Hex '3')") @()
Case 'env-clear' 'env' @('env:clear', "env:set:ONLY:$(Hex 'x')") @('ONLY', 'DMV_PARENT')

# --- directory
Case 'cwd-system' 'cwd' @("cwd:$(Hex 'C:\Windows')") @()
Case 'cwd-space' 'cwd' @("cwd:$(Hex 'C:\Program Files')") @()

# --- standard input
Case 'stdin-none' 'stdin' @() @()
Case 'stdin-text' 'stdin' @("stdin:$(Hex 'hello world')") @()
$bin = (0..255 | ForEach-Object { '{0:x2}' -f $_ }) -join ''
Case 'stdin-binary' 'stdin' @("stdin:$bin") @()
$big = ('ab' * 100000)
Case 'stdin-large' 'stdin' @("stdin:$(( [Text.Encoding]::ASCII.GetBytes($big) | ForEach-Object { '{0:x2}' -f $_ }) -join '')") @()

# --- output and exit codes
Case 'out-small' 'out' @() @('5')
Case 'out-medium' 'out' @() @('70000')
Case 'out-big' 'out' @() @('600000')
Case 'err-small' 'err' @() @('5')
Case 'err-medium' 'err' @() @('70000')
Case 'mixed' 'mixed' @() @()
foreach ($c in 0, 1, 7, 255, 259, 1000) { Case "exit-$c" 'exit' @() @("$c") }
Case 'sleep-short' 'sleep' @('timeout:5000') @('50')
Case 'sleep-timeout' 'sleep' @('timeout:300') @('5000')

# --- start errors (only "could not start" is compared, the texts differ)
Case 'no-such-program' 'NOPROGRAM' @() @()
Case 'no-such-dir' 'cwd' @("cwd:$(Hex 'C:\dmv-no-such-directory')") @()

[IO.File]::WriteAllLines($Out, $lines)
Write-Host "wrote $($lines.Count) cases to $Out"
