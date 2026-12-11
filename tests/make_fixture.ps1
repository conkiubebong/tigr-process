# Creates the file tree of the program look-up test in <Dir>.
#   cwdtool.exe  both.com  both.exe  samedir.exe
#   bin1\  tool1.exe tool2.cmd noext dup.exe UPPER.EXE weird.bat.exe tool1.com  (and a folder named sub)
#   bin2\  dup.exe tool3.bat  (and a folder named dir.exe)
param([Parameter(Mandatory)][string]$Dir)
$ErrorActionPreference = 'Stop'
if (Test-Path $Dir) { Remove-Item -Recurse -Force $Dir }
$null = New-Item -ItemType Directory -Force "$Dir\bin1\sub", "$Dir\bin2\dir.exe"
foreach ($f in 'cwdtool.exe', 'both.com', 'both.exe', 'samedir.exe', 'bin1\tool1.exe', 'bin1\tool2.cmd', 'bin1\noext', 'bin1\dup.exe', 'bin1\UPPER.EXE', 'bin1\weird.bat.exe', 'bin1\tool1.com', 'bin2\dup.exe', 'bin2\tool3.bat') {
    Set-Content -Path (Join-Path $Dir $f) -Value 'x' -Encoding ASCII
}
