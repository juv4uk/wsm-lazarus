# Умова: два вкладені D5-піддерева порівнюються (тотожне / менше / більше) або обираються гілкою
# вибору; .sens -> .exe -> запуск на Windows -> байти stdout == NN-expected.sens.
# Запуск з кореня: scripts\test-win-cond.ps1 -Fpc C:\fpcupdeluxe\fpc\bin\x86_64-win64\fpc.exe
param([string]$Fpc = 'fpc')
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding
$r = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $r
$W = Join-Path ([IO.Path]::GetTempPath()) ("wsm-cond-" + [guid]::NewGuid().ToString('N'))
$B = "$W\b"; $U = "$W\u"; New-Item -ItemType Directory $B, $U | Out-Null
function Build($src, $name) {
  & $Fpc -B -Mobjfpc "-Fu$r\src" "-FU$U" "-FE$B" "-o$name" "$r\$src" *> "$W\$name.log"
  if (Test-Path "$B\$name") { Rename-Item "$B\$name" "$name.exe" -ErrorAction SilentlyContinue }
  if (-not (Test-Path "$B\$name.exe")) { Get-Content "$W\$name.log" | Select-Object -Last 8; throw "збірка $name не вдалась" }
}
Build 'src\senself2pe.lpr' 'e2p'; Build 'src\senschyslo.lpr' 'chyslo'
# назва, генератор, компілятор, режим
$ops = @(@('тотожне','twobrancheq','senstwobrancheqelf','--скомпілювати-дві-гілки-тотожне'),
  @('менше','twobranchless','senstwobranchlesself','--скомпілювати-дві-гілки-менше'),
  @('більше','twobranchgreater','senstwobranchgreaterelf','--скомпілювати-дві-гілки'),
  @('вибір','twoarithchoice','senstwoarithchoiceelf','--скомпілювати-вибір-двох-арифметичних-гілок'))
$total = 0; $good = 0; $per = @()
foreach ($o in $ops) {
  Build "scripts\test-ir$($o[1]).pas" 'gen'; Build "src\$($o[2]).lpr" $o[2]
  $cd = "$W\c-$($o[1])"; New-Item -ItemType Directory $cd | Out-Null; $rows = & "$B\gen.exe" $cd 2>$null; Remove-Item "$B\gen.exe"
  $n = 0
  foreach ($line in $rows) {
    $id = ($line -split "`t")[0]; $prog = "$cd\$id-program.sens"; if (-not (Test-Path $prog)) { continue }
    $total++; $n++; $elf = "$W\$($o[1])-$id.elf"; $exe = "$W\$($o[1])-$id.exe"
    & "$B\$($o[2]).exe" $o[3] $prog $elf *> $null
    if (-not (Test-Path $elf)) { Write-Host "ПОМИЛКА $($o[0])/${id}: не скомпільовано"; continue }
    & "$B\e2p.exe" $elf $exe *> $null
    if (-not (Test-Path $exe)) { Write-Host "ПОМИЛКА $($o[0])/${id}: не конвертовано"; continue }
    $out = "$exe.out"; $p = Start-Process $exe -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError "$out.err"; $null = $p.Handle
    if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; Write-Host "ПОМИЛКА $($o[0])/${id}: зависло"; continue }
    $p.WaitForExit(); $e = [IO.File]::ReadAllBytes("$cd\$id-expected.sens"); $a = [IO.File]::ReadAllBytes($out)
    if ($p.ExitCode -eq 0 -and $e.Length -eq $a.Length -and -not (Compare-Object $e $a)) { $good++ }
    else { Write-Host "ПОМИЛКА $($o[0])/${id}: код=$($p.ExitCode) очікув=$($e.Length) отримано=$($a.Length)" }
  }
  $per += "$($o[0])=$n"
}
Remove-Item -Recurse -Force $W
if ($total -eq 0 -or $good -ne $total) { throw "WIN-COND-ПОМИЛКА: $good з $total ($($per -join ' '))" }
"WIN-COND-OK exe=$good з $total ($($per -join ' '))"
