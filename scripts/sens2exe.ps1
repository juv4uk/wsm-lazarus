# SENS-примітив -> нативний Windows .exe. Пробує компілятори примітивів по черзі
# (атом, рівність, умова, вибір, D3-програма); перший, що прийняв вхід, дає ELF64,
# який senself2pe переносить у PE64. Використання:
#   sens2exe.ps1 -Bin КАТАЛОГ_З_КОМПІЛЯТОРАМИ вхід.sens вихід.exe
# Операція D12 (-Op): додати частка нсд більше менше найменше найбільше (з -Right правий.sens)
# та змінити-знак нуль модуль (один вхід):
#   sens2exe.ps1 -Bin КАТАЛОГ -Op додати -Right r.sens l.sens вихід.exe
param([Parameter(Mandatory)][string]$Bin,[Parameter(Mandatory,Position=0)][string]$In,[Parameter(Mandatory,Position=1)][string]$Out,[string]$Op,[string]$Right)
$ErrorActionPreference = 'Continue'
if (Test-Path $Out) { Write-Error "вихід уже існує: $Out"; exit 3 }
$tmp = "$Out.tmp.elf"; if (Test-Path $tmp) { Write-Error "тимчасовий файл існує: $tmp"; exit 3 }
if ($In -like '*.lisp') {
  $sens = "$Out.tmp.sens"; if (Test-Path $sens) { Write-Error "тимчасовий файл існує: $sens"; exit 3 }
  $root = (Resolve-Path "$PSScriptRoot\..").Path
  Push-Location $root
  & (Join-Path $Bin 'sensukrvyraz.exe') --пакувати-вираз-D5 (Resolve-Path $In).Path $sens *> $null; $rc1 = $LASTEXITCODE
  if ($rc1 -eq 0) { & (Join-Path $Bin 'sensarithderevoelf.exe') --змішане-дерево-D5 $sens $tmp *> $null; $rc1 = $LASTEXITCODE }
  Pop-Location
  if (Test-Path $sens) { Remove-Item $sens }
  if ($rc1 -ne 0 -or -not (Test-Path $tmp)) { if (Test-Path $tmp) { Remove-Item $tmp }; Write-Error "вираз не скомпільовано: $In"; exit 1 }
  & (Join-Path $Bin 'senself2pe.exe') $tmp $Out *> $null; $rc = $LASTEXITCODE; Remove-Item $tmp
  if ($rc -ne 0) { Write-Error 'senself2pe відмовив'; exit 2 }
  "SENS2EXE-OK вираз=$In вихід=$Out"; exit 0
}
$tries = @(@('sensatomelf','--породити'),@('senseqelf','--породити-переміщуваний'),@('senscondelf','--породити'),
           @('sensvybirelf','--породити'),@('sensd3kompiliator','--породити'))
$d12 = @{ 'додати'=@('sensd12elf',2); 'частка'=@('sensd12quot-elf',2); 'нсд'=@('sensd12nsdelf',2);
  'більше'=@('sensd12bilsh-elf',2); 'менше'=@('sensd12mensheelf',2); 'найменше'=@('sensd12naimensheelf',2);
  'найбільше'=@('sensd12naibilsheelf',2); 'змінити-знак'=@('sensd12negelf',1); 'нуль'=@('sensd12zeroelf',1);
  'модуль'=@('sensd12moduleelf',1) }
$used = $null
if ($Op) {
  if (-not $d12.ContainsKey($Op)) { Write-Error "невідома операція D12: $Op"; exit 4 }
  $c = $d12[$Op]; $exe = Join-Path $Bin "$($c[0]).exe"
  $args2 = @("--$Op-D12", $In); if ($c[1] -eq 2) { $args2 += $Right }; $args2 += $tmp
  & $exe @args2 *> $null
  if ($LASTEXITCODE -eq 0 -and (Test-Path $tmp)) { $used = $c[0] } elseif (Test-Path $tmp) { Remove-Item $tmp }
  $tries = @()
}
foreach ($t in $tries) {
  $exe = Join-Path $Bin "$($t[0]).exe"; if (-not (Test-Path $exe)) { continue }
  & $exe $t[1] $In $tmp *> $null
  if ($LASTEXITCODE -eq 0 -and (Test-Path $tmp)) { $used = $t[0]; break }
  if (Test-Path $tmp) { Remove-Item $tmp }
}
if (-not $used) { Write-Error "жоден компілятор примітивів не прийняв $In"; exit 1 }
& (Join-Path $Bin 'senself2pe.exe') $tmp $Out *> $null; $rc = $LASTEXITCODE
Remove-Item $tmp
if ($rc -ne 0) { Write-Error "senself2pe відмовив"; exit 2 }
"SENS2EXE-OK компілятор=$used вихід=$Out"
