# D12: .sens -> .exe -> запуск на Windows -> stdout проти <випадок>-expected.sens фікстур.
# Запуск з кореня: scripts\test-win-d12.ps1 -Fpc C:\fpcupdeluxe\fpc\bin\x86_64-win64\fpc.exe
param([string]$Fpc = 'fpc')
$ErrorActionPreference = 'Continue'
$r = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $r
$W = Join-Path ([IO.Path]::GetTempPath()) ("wsm-d12-" + [guid]::NewGuid().ToString('N'))
$B = "$W\b"; $U = "$W\u"; New-Item -ItemType Directory $B, $U | Out-Null
function Build($src, $name) {
  & $Fpc -B -Mobjfpc "-Fu$r\src" "-FU$U" "-FE$B" "-o$name" "$r\$src" *> "$W\$name.log"
  if (Test-Path "$B\$name") { Rename-Item "$B\$name" "$name.exe" -ErrorAction SilentlyContinue }
  if (-not (Test-Path "$B\$name.exe")) { Get-Content "$W\$name.log" | Select-Object -Last 8; throw "збірка $name не вдалась" }
}
Build 'src\senself2pe.lpr' 'senself2pe'
# операція, генератор фікстур, компілятор
$ops = @(@('додати','add','sensd12elf'),@('частка','quot-fixtures','sensd12quot-elf'),@('нсд','nsd-fixtures','sensd12nsdelf'),
  @('більше','bilsh','sensd12bilsh-elf'),@('менше','menshe-fixtures','sensd12mensheelf'),@('найменше','min-fixtures','sensd12naimensheelf'),
  @('найбільше','max-fixtures','sensd12naibilsheelf'),@('змінити-знак','neg','sensd12negelf'),@('нуль','zero','sensd12zeroelf'),
  @('модуль','abs','sensd12moduleelf'))
$total = 0; $good = 0; $per = @()
foreach ($o in $ops) {
  Build "scripts\test-elfd12$($o[1]).pas" "gen"; Build "src\$($o[2]).lpr" $o[2]
  $cd = "$W\c-$($o[0])"; New-Item -ItemType Directory $cd | Out-Null; & "$B\gen.exe" $cd *> $null; Remove-Item "$B\gen.exe"
  $n = 0
  foreach ($e in (Get-ChildItem "$cd\*expected.sens")) {
    $id = $e.Name -replace '[-.]expected\.sens$', ''
    $l = if (Test-Path "$cd\$id-l.sens") { "$cd\$id-l.sens" } elseif (Test-Path "$cd\$id-in.sens") { "$cd\$id-in.sens" } else { "$cd\$id.sens" }
    $rt = "$cd\$id-r.sens"; if (-not (Test-Path $l)) { continue }
    $total++; $n++; $exe = "$W\$($o[0])-$id.exe"
    if (Test-Path $rt) { & "$PSScriptRoot\sens2exe.ps1" -Bin $B -Op $o[0] -Right $rt $l $exe *> $null }
    else { & "$PSScriptRoot\sens2exe.ps1" -Bin $B -Op $o[0] $l $exe *> $null }
    if (-not (Test-Path $exe)) { Write-Host "ПОМИЛКА $($o[0])/${id}: не зібралось"; continue }
    $out = "$exe.out"
    $p = Start-Process -FilePath $exe -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError "$out.err"; $null = $p.Handle
    if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; Write-Host "ПОМИЛКА $($o[0])/${id}: зависло"; continue }
    $p.WaitForExit()
    $x = [IO.File]::ReadAllBytes($e.FullName); $a = [IO.File]::ReadAllBytes($out)
    if ($p.ExitCode -eq 0 -and $x.Length -eq $a.Length -and -not (Compare-Object $x $a)) { $good++ }
    else { Write-Host "ПОМИЛКА $($o[0])/${id}: код=$($p.ExitCode) очікув=$($x.Length) отримано=$($a.Length)" }
  }
  $per += "$($o[0])=$n"
}
Remove-Item -Recurse -Force $W
if ($total -eq 0 -or $good -ne $total) { throw "WIN-D12-ПОМИЛКА: $good з $total ($($per -join ' '))" }
"WIN-D12-OK exe=$good з $total ($($per -join ' '))"
