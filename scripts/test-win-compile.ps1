# Windows: справжня компіляція D3 -> ELF64 (крос-артефакт Linux x86-64).
# Збирає компілятор і генератори фікстур, компілює всі D3 програми,
# перевіряє ELF-заголовок кожного. Запуск з кореня: scripts\test-win-compile.ps1
param([string]$Fpc = 'fpc')
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding  # кирилиця в stdout без кракозябрів
$r = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $r
$W = Join-Path ([IO.Path]::GetTempPath()) ("wsm-wc-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory "$W\u","$W\b","$W\eq","$W\nested","$W\cond" | Out-Null
foreach ($p in @(@('src\sensd3kompiliator.lpr','k'),@('scripts\test-ircallwriter.pas','t2'),
                 @('scripts\test-irnestedeqcall.pas','t3'),@('scripts\test-ircondcall.pas','t4'))) {
  & $Fpc -B -Mobjfpc "-Fu$r\src" "-FU$W\u" "-FE$W\b" "-o$($p[1]).exe" "$r\$($p[0])" *> "$W\build-$($p[1]).log"
  if (-not (Test-Path "$W\b\$($p[1]).exe") -and -not (Test-Path "$W\b\$($p[1])")) { Get-Content "$W\build-$($p[1]).log" | Select-Object -Last 10; throw "збірка $($p[1]) не вдалась" }
}
if (-not (Test-Path "$W\b\k.exe")) { Copy-Item "$W\b\k" "$W\b\k.exe" }
if (-not (Test-Path "$W\b\t2.exe")) { foreach($t in 't2','t3','t4'){ Copy-Item "$W\b\$t" "$W\b\$t.exe" } }
& "$W\b\t2.exe" "$W\eq" *> $null; & "$W\b\t3.exe" "$W\nested" *> $null; & "$W\b\t4.exe" "$W\cond" *> $null
$n = 0; $ok = 0
foreach ($dir in 'eq','nested','cond') {
  foreach ($s in (Get-ChildItem "$W\$dir\*.sens" | Where-Object { $_.Name -notlike '*expected*' })) {
    $n++; $o = "$W\o$n.elf"
    & "$W\b\k.exe" --породити $s.FullName $o *> $null
    if (Test-Path $o) { $b = [IO.File]::ReadAllBytes($o)
      if ($b.Length -gt 64 -and $b[0] -eq 0x7f -and $b[1] -eq 0x45 -and $b[2] -eq 0x4c -and $b[3] -eq 0x46 -and $b[4] -eq 2) { $ok++ } }
  }
}
Remove-Item -Recurse -Force $W
if ($n -lt 41 -or $ok -ne $n) { throw "WIN-COMPILE-ПОМИЛКА: $ok з $n" }
"WIN-COMPILE-OK elf64=$ok з $n"
