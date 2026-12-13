# Текст -> .exe: людський український вираз `.lisp` -> sens2exe -> запуск на Windows.
# 1) усі 32 фікстурні вирази (*.oracle.lisp): stdout == <мітка>.expected.sens;
# 2) вирази, написані вручну, з відомою відповіддю (результат декодується senschyslo).
# Запуск з кореня: scripts\test-win-lisp.ps1 -Fpc C:\fpcupdeluxe\fpc\bin\x86_64-win64\fpc.exe
param([string]$Fpc = 'fpc')
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding
$r = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $r
$W = Join-Path ([IO.Path]::GetTempPath()) ("wsm-lisp-" + [guid]::NewGuid().ToString('N'))
$B = "$W\b"; $U = "$W\u"; New-Item -ItemType Directory $B, $U | Out-Null
function Build($src, $name) {
  & $Fpc -B -Mobjfpc "-Fu$r\src" "-FU$U" "-FE$B" "-o$name" "$r\$src" *> "$W\$name.log"
  if (Test-Path "$B\$name") { Rename-Item "$B\$name" "$name.exe" -ErrorAction SilentlyContinue }
  if (-not (Test-Path "$B\$name.exe")) { Get-Content "$W\$name.log" | Select-Object -Last 8; throw "збірка $name не вдалась" }
}
Build 'scripts\test-irarithderevo.pas' 'gen'; Build 'src\sensukrvyraz.lpr' 'sensukrvyraz'
Build 'src\sensarithderevoelf.lpr' 'sensarithderevoelf'; Build 'src\senself2pe.lpr' 'senself2pe'; Build 'src\senschyslo.lpr' 'chyslo'
$C = "$W\c"; New-Item -ItemType Directory $C | Out-Null; & "$B\gen.exe" $C *> $null
function RunExe($exe, $tag) {
  $o = "$exe.out"; $p = Start-Process $exe -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError "$o.err"; $null = $p.Handle
  if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; Write-Host "ПОМИЛКА ${tag}: зависло"; return $null }
  $p.WaitForExit(); if ($p.ExitCode -ne 0) { Write-Host "ПОМИЛКА ${tag}: код=$($p.ExitCode)"; return $null }
  [IO.File]::ReadAllBytes($o)
}
$total = 0; $good = 0
foreach ($l in (Get-ChildItem "$C\*.oracle.lisp")) {
  $id = $l.Name -replace '\.oracle\.lisp$', ''; $total++; $exe = "$W\f-$id.exe"
  & "$r\scripts\sens2exe.ps1" -Bin $B $l.FullName $exe *> $null
  if (-not (Test-Path $exe)) { Write-Host "ПОМИЛКА ${id}: не скомпільовано з тексту"; continue }
  $a = RunExe $exe $id; if ($null -eq $a) { continue }
  $e = [IO.File]::ReadAllBytes("$C\$id.expected.sens")
  if ($e.Length -eq $a.Length -and -not (Compare-Object $e $a)) { $good++ } else { Write-Host "ПОМИЛКА ${id}: вивід не збігся" }
}
# вирази вручну: текст, очікуване десяткове значення (рахується незалежно, тут)
$hand = @(@('(додати 2 3)', 5), @('(відняти 10 25)', -15), @('(додати (відняти 4 7) 7)', 4),
  @('(відняти (додати 100 200) (додати -50 25))', 325), @('(додати (додати (додати 1 2) (додати 3 4)) (відняти 0 5))', 5),
  @('(відняти -2048 -2047)', -1))
$k = 0; $shown = @()
foreach ($h in $hand) {
  $k++; $total++; $lisp = "$W\h$k.lisp"; [IO.File]::WriteAllText($lisp, $h[0], [Text.UTF8Encoding]::new($false)); $exe = "$W\h$k.exe"
  & "$r\scripts\sens2exe.ps1" -Bin $B $lisp $exe *> $null
  if (-not (Test-Path $exe)) { Write-Host "ПОМИЛКА вручну $($h[0]): не скомпільовано"; continue }
  $a = RunExe $exe $h[0]; if ($null -eq $a) { continue }
  Copy-Item "$exe.out" "$exe.out.sens"; $dec = (& "$B\chyslo.exe" --в-укр D12 "$exe.out.sens" 2>$null | Out-String).Trim()
  if ($a.Length -eq 3 -and $dec -eq [string]$h[1]) { $good++; $shown += "  $($h[0])  =>  $dec" } else { Write-Host "ПОМИЛКА вручну $($h[0]): отримано '$dec' очікувалось $($h[1])" }
}
Remove-Item -Recurse -Force $W
$shown
if ($good -ne $total -or $total -eq 0) { throw "WIN-LISP-ПОМИЛКА: $good з $total" }
"WIN-LISP-OK exe=$good з $total (текст .lisp -> .exe: 32 фікстурні + 6 вручну)"
