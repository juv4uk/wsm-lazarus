# ELF від cml (чужий компілятор) -> PE64 (senself2pe --будь-який) -> запуск на Windows.
# Очікування: код виходу = значення, stdout = 8 байтів (значення<<3)|3 little-endian.
param([string]$Fpc = 'fpc')
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding
$r = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $r
$W = Join-Path ([IO.Path]::GetTempPath()) ("wsm-cml-" + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory "$W\u" | Out-Null
& $Fpc -B -Mobjfpc "-Fu$r\src" "-FU$W\u" "-FE$W" -osenself2pe "$r\src\senself2pe.lpr" *> "$W\b.log"
if (Test-Path "$W\senself2pe") { Rename-Item "$W\senself2pe" 'senself2pe.exe' }
if (-not (Test-Path "$W\senself2pe.exe")) { Get-Content "$W\b.log" | Select-Object -Last 8; throw 'збірка senself2pe не вдалась' }
$total = 0; $good = 0
foreach ($line in Get-Content "$r\tests\cml-elf\expected.tsv") {
  $n, $v = $line -split "`t"; $v = [int64]$v; $total++
  $exe = "$W\$n.exe"; & "$W\senself2pe.exe" --будь-який "$r\tests\cml-elf\$n.elf" $exe *> $null
  if (-not (Test-Path $exe)) { Write-Host "ПОМИЛКА ${n}: не конвертовано"; continue }
  $o = "$W\$n.out"; $p = Start-Process $exe -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError "$o.err"; $null = $p.Handle
  if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; Write-Host "ПОМИЛКА ${n}: зависло"; continue }
  $p.WaitForExit(); $b = [IO.File]::ReadAllBytes($o)
  if ($b.Length -eq 8 -and [BitConverter]::ToInt64($b, 0) -eq (($v -shl 3) -bor 3) -and [int]$p.ExitCode -eq [int]$v) { $good++ }
  else { Write-Host "ПОМИЛКА ${n}: код=$($p.ExitCode) stdout=$($b.Length)Б" }
}
Remove-Item -Recurse -Force $W
if ($good -ne $total -or $total -eq 0) { throw "WIN-CML-ПОМИЛКА: $good з $total" }
"WIN-CML-OK exe=$good з $total"
