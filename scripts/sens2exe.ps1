# SENS-примітив -> нативний Windows .exe. Пробує компілятори примітивів по черзі
# (атом, рівність, умова, вибір, D3-програма); перший, що прийняв вхід, дає ELF64,
# який senself2pe переносить у PE64. Використання:
#   sens2exe.ps1 -Bin КАТАЛОГ_З_КОМПІЛЯТОРАМИ вхід.sens вихід.exe
param([Parameter(Mandatory)][string]$Bin,[Parameter(Mandatory,Position=0)][string]$In,[Parameter(Mandatory,Position=1)][string]$Out)
$ErrorActionPreference = 'Continue'
if (Test-Path $Out) { Write-Error "вихід уже існує: $Out"; exit 3 }
$tmp = "$Out.tmp.elf"; if (Test-Path $tmp) { Write-Error "тимчасовий файл існує: $tmp"; exit 3 }
$tries = @(@('sensatomelf','--породити'),@('senseqelf','--породити-переміщуваний'),@('senscondelf','--породити'),
           @('sensvybirelf','--породити'),@('sensd3kompiliator','--породити'))
$used = $null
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
