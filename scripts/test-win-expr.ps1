# Довільні вкладені D5-вирази (додати/відняти/помножити, до 31 вузла): .sens -> .exe -> запуск на Windows.
# Перевіряємо два шари: байти stdout == <мітка>.expected.sens, і десяткове значення (senschyslo --в-укр D12)
# лише показуємо (друга колонка cases.tsv — число вузлів, не результат). Показуємо вираз людською проєкцією (<мітка>.oracle.lisp) і результат.
# Запуск з кореня: scripts\test-win-expr.ps1 -Fpc C:\fpcupdeluxe\fpc\bin\x86_64-win64\fpc.exe [-Show 6]
param([string]$Fpc = 'fpc', [int]$Show = 0)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding
$r = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $r
$W = Join-Path ([IO.Path]::GetTempPath()) ("wsm-expr-" + [guid]::NewGuid().ToString('N'))
$B = "$W\b"; $U = "$W\u"; New-Item -ItemType Directory $B, $U | Out-Null
function Build($src, $name) {
  & $Fpc -B -Mobjfpc "-Fu$r\src" "-FU$U" "-FE$B" "-o$name" "$r\$src" *> "$W\$name.log"
  if (Test-Path "$B\$name") { Rename-Item "$B\$name" "$name.exe" -ErrorAction SilentlyContinue }
  if (-not (Test-Path "$B\$name.exe")) { Get-Content "$W\$name.log" | Select-Object -Last 8; throw "збірка $name не вдалась" }
}
Build 'scripts\test-irarithderevo.pas' 'gen'; Build 'src\sensarithderevoelf.lpr' 'kd'; Build 'src\senschyslo.lpr' 'chyslo'; Build 'src\senself2pe.lpr' 'e2p'
$C = "$W\c"; New-Item -ItemType Directory $C | Out-Null; & "$B\gen.exe" $C *> $null
$total = 0; $good = 0; $shown = 0
foreach ($line in Get-Content "$C\cases.tsv" -Encoding UTF8) {
  $label, $value = $line -split "`t"; $total++
  $elf = "$W\$label.elf"; $exe = "$W\$label.exe"
  & "$B\kd.exe" --змішане-дерево-D5 "$C\$label.sens" $elf *> $null
  if (-not (Test-Path $elf)) { Write-Host "ПОМИЛКА ${label}: не скомпільовано"; continue }
  & "$B\e2p.exe" $elf $exe *> $null
  if (-not (Test-Path $exe)) { Write-Host "ПОМИЛКА ${label}: не конвертовано"; continue }
  $o = "$W\$label.out"; $p = Start-Process $exe -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError "$o.err"; $null = $p.Handle
  if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; Write-Host "ПОМИЛКА ${label}: зависло"; continue }
  $p.WaitForExit(); $e = [IO.File]::ReadAllBytes("$C\$label.expected.sens"); $a = [IO.File]::ReadAllBytes($o)
  Copy-Item $o "$o.sens"; $dec = (& "$B\chyslo.exe" --в-укр D12 "$o.sens" 2>$null | Out-String).Trim()
  if ($p.ExitCode -eq 0 -and $a.Length -eq 3 -and -not (Compare-Object $e $a)) {
    $good++
    if ($shown -lt $Show) { $shown++; "  $((Get-Content "$C\$label.oracle.lisp" -Raw -Encoding UTF8).Trim())  =>  $dec" }
  } else { Write-Host "ПОМИЛКА ${label}: код=$($p.ExitCode) байт=$($a.Length) десятк='$dec'" }
}
Remove-Item -Recurse -Force $W
if ($total -eq 0 -or $good -ne $total) { throw "WIN-EXPR-ПОМИЛКА: $good з $total" }
"WIN-EXPR-OK exe=$good з $total (вкладені D5-вирази)"
