# Windows: ELF64 -> нативний PE64 (.exe) і РЕАЛЬНИЙ запуск. Порівнюємо stdout з
# очікуваним еталоном фікстур: D3 (41 програма), D12 віднімання (6), D12 множення (4).
# Запуск з кореня: scripts\test-win-pe.ps1 -Fpc C:\fpcupdeluxe\fpc\bin\x86_64-win64\fpc.exe
param([string]$Fpc = 'fpc')
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding  # кирилиця в stdout без кракозябрів
$r = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $r
$W = Join-Path ([IO.Path]::GetTempPath()) ("wsm-pe-" + [guid]::NewGuid().ToString('N'))
$B = "$W\b"; $U = "$W\u"; New-Item -ItemType Directory $B, $U | Out-Null
function Build($src, $name) {
  & $Fpc -B -Mobjfpc "-Fu$r\src" "-FU$U" "-FE$B" "-o$name" "$r\$src" *> "$W\$name.log"
  if (Test-Path "$B\$name") { Rename-Item "$B\$name" "$name.exe" -ErrorAction SilentlyContinue }
  if (-not (Test-Path "$B\$name.exe")) { Get-Content "$W\$name.log" | Select-Object -Last 8; throw "збірка $name не вдалась" }
}
Build 'src\senself2pe.lpr' 'e2p'; Build 'src\sensd3kompiliator.lpr' 'k3'
Build 'src\sensd12sub-elf.lpr' 'ksub'; Build 'src\sensd12mul-elf.lpr' 'kmul'
Build 'scripts\test-ircallwriter.pas' 'g2'; Build 'scripts\test-irnestedeqcall.pas' 'g3'; Build 'scripts\test-ircondcall.pas' 'g4'
Build 'scripts\test-elfd12sub.pas' 'gsub'; Build 'scripts\test-elfd12mul-fixtures.pas' 'gmul'
$script:total = 0; $script:good = 0
function RunPe($elf, $expected, $tag) {
  $script:total++; $exe = "$elf.exe"
  & "$B\e2p.exe" $elf $exe *> $null
  if (-not (Test-Path $exe)) { Write-Host "ПОМИЛКА ${tag}: немає PE"; return }
  $out = "$elf.out"
  $p = Start-Process -FilePath $exe -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError "$out.err"; $null = $p.Handle
  if (-not $p.WaitForExit(8000)) { $p.Kill(); Write-Host "ПОМИЛКА ${tag}: зависло"; return }
  $p.WaitForExit()
  $e = [IO.File]::ReadAllBytes($expected); $a = [IO.File]::ReadAllBytes($out)
  if ($p.ExitCode -eq 0 -and $e.Length -eq $a.Length -and -not (Compare-Object $e $a)) { $script:good++ }
  else { Write-Host "ПОМИЛКА ${tag}: код=$($p.ExitCode) очікув=$($e.Length) отримано=$($a.Length)" }
}
# D3
foreach ($d in 'eq','nested','cond') { New-Item -ItemType Directory "$W\$d" | Out-Null }
& "$B\g2.exe" "$W\eq" *> $null; & "$B\g3.exe" "$W\nested" *> $null; & "$B\g4.exe" "$W\cond" *> $null
$i = 0
foreach ($d in 'eq','nested','cond') {
  foreach ($s in (Get-ChildItem "$W\$d\*.sens" | Where-Object { $_.Name -notlike '*expected*' })) {
    $i++; $elf = "$W\d3-$i.elf"; & "$B\k3.exe" --породити $s.FullName $elf *> $null
    if (Test-Path $elf) { RunPe $elf ($s.FullName -replace '\.sens$', '.expected.sens') "D3 $($s.Name)" } else { $script:total++; Write-Host "ПОМИЛКА D3 $($s.Name): немає ELF" }
  }
}
# D12 sub/mul
foreach ($job in @(@('sub','gsub','ksub','--віднімати-D12'), @('mul','gmul','kmul','--помножити-D12'))) {
  $cd = "$W\cases-$($job[0])"; New-Item -ItemType Directory $cd | Out-Null
  $rows = & "$B\$($job[1]).exe" $cd 2>$null
  foreach ($line in $rows) {
    $cols = $line -split "`t"; if ($cols.Count -lt 3) { continue }
    $label = $cols[0]; $a = "$cd\$label-a.sens"; if (-not (Test-Path $a)) { continue }
    $elf = "$W\$($job[0])-$label.elf"
    & "$B\$($job[2]).exe" $job[3] $a "$cd\$label-b.sens" $elf *> $null
    if (Test-Path $elf) { RunPe $elf "$cd\$label-expected.sens" "$($job[0]) $label" } else { $script:total++; Write-Host "ПОМИЛКА $($job[0]) ${label}: немає ELF" }
  }
}
Remove-Item -Recurse -Force $W
if ($script:total -lt 51 -or $script:good -ne $script:total) { throw "WIN-PE-ПОМИЛКА: $($script:good) з $($script:total)" }
"WIN-PE-OK exe=$($script:good) з $($script:total) (D3 41, D12-sub 6, D12-mul 4)"
