# Windows: запускає кожен .exe корпусу й порівнює stdout та код виходу з еталоном,
# знятим на Linux (NNNN.out / NNNN.rc). Використання: verify-pe-corpus.ps1 КАТАЛОГ_exe
param([Parameter(Mandatory)][string]$Dir)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding  # кирилиця в stdout без кракозябрів
$Dir = (Resolve-Path $Dir).Path
$nul = Join-Path $Dir 'empty.stdin'; [IO.File]::WriteAllBytes($nul, [byte[]]@())
$total = 0; $good = 0; $bad = @()
foreach ($exe in (Get-ChildItem $Dir -Filter '*.exe' | Sort-Object Name)) {
  $id = $exe.BaseName; $golden = Join-Path $Dir "$id.out"; $rcf = Join-Path $Dir "$id.rc"
  if (-not (Test-Path $golden) -or -not (Test-Path $rcf)) { continue }
  $total++
  $out = Join-Path $Dir "$id.win.out"
  $p = Start-Process -FilePath $exe.FullName -NoNewWindow -PassThru -RedirectStandardInput $nul `
        -RedirectStandardOutput $out -RedirectStandardError "$out.err"
  $null = $p.Handle
  if (-not $p.WaitForExit(10000)) { try { $p.Kill() } catch {}; $bad += "$id зависло"; continue }
  $p.WaitForExit()
  $e = [IO.File]::ReadAllBytes($golden); $a = [IO.File]::ReadAllBytes($out)
  $want = [int](Get-Content $rcf -Raw).Trim()
  if ($p.ExitCode -eq $want -and $e.Length -eq $a.Length -and -not (Compare-Object $e $a)) { $good++ }
  else { $bad += "$id код=$($p.ExitCode) очікув=$want байт=$($a.Length) очікув=$($e.Length)" }
}
"WIN-PE-CORPUS exe=$total збіглося=$good"
$bad | Select-Object -First 40
if ($total -eq 0 -or $good -ne $total) { exit 1 }
