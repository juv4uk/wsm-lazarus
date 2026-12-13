# Примітиви SENS (атом, рівність, умова, вибір): .sens -> .exe -> запуск на Windows ->
# stdout порівнюється з .expected.out фікстури (еталон цього репозиторію).
# Запуск з кореня: scripts\test-win-primitives.ps1 -Fpc C:\fpcupdeluxe\fpc\bin\x86_64-win64\fpc.exe
param([string]$Fpc = 'fpc')
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding  # кирилиця в stdout без кракозябрів
$r = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $r
$W = Join-Path ([IO.Path]::GetTempPath()) ("wsm-prim-" + [guid]::NewGuid().ToString('N'))
$B = "$W\b"; $U = "$W\u"; New-Item -ItemType Directory $B, $U | Out-Null
function Build($src, $name) {
  & $Fpc -B -Mobjfpc "-Fu$r\src" "-FU$U" "-FE$B" "-o$name" "$r\$src" *> "$W\$name.log"
  if (Test-Path "$B\$name") { Rename-Item "$B\$name" "$name.exe" -ErrorAction SilentlyContinue }
  if (-not (Test-Path "$B\$name.exe")) { Get-Content "$W\$name.log" | Select-Object -Last 8; throw "збірка $name не вдалась" }
}
foreach ($c in 'sensatomelf','senseqelf','senscondelf','sensvybirelf','sensd3kompiliator','senself2pe') { Build "src\$c.lpr" $c }
foreach ($g in 'elfatom','elfeq','elfcond','elfselector') { Build "scripts\test-$g.pas" "gen-$g"; & "$B\gen-$g.exe" *> $null }
$good = 0; $total = 0; $per = @{}
foreach ($d in 'elfatom','elfeq','elfcond','elfselector') {
  foreach ($s in (Get-ChildItem "$r\build\m0.2\$d\*.sens")) {
    $golden = $s.FullName -replace '\.sens$', '.expected.out'
    if (-not (Test-Path $golden)) { continue }
    $total++; $exe = "$W\$d-$total.exe"
    & "$PSScriptRoot\sens2exe.ps1" -Bin $B $s.FullName $exe *> $null
    if (-not (Test-Path $exe)) { Write-Host "ПОМИЛКА ${d}/$($s.Name): не зібралось"; continue }
    $out = "$W\$d-$total.out"
    $p = Start-Process -FilePath $exe -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError "$out.err"; $null = $p.Handle
    if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; Write-Host "ПОМИЛКА ${d}/$($s.Name): зависло"; continue }
    $p.WaitForExit()
    $e = [IO.File]::ReadAllBytes($golden); $a = [IO.File]::ReadAllBytes($out)
    if ($p.ExitCode -eq 0 -and $e.Length -eq $a.Length -and -not (Compare-Object $e $a)) { $good++; $per[$d] = 1 + [int]$per[$d] }
    else { Write-Host "ПОМИЛКА ${d}/$($s.Name): код=$($p.ExitCode) очікув=$($e.Length) отримано=$($a.Length)" }
  }
}
Remove-Item -Recurse -Force $W
$sum = ($per.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '
if ($total -eq 0 -or $good -ne $total) { throw "WIN-PRIMITIVES-ПОМИЛКА: $good з $total ($sum)" }
"WIN-PRIMITIVES-OK exe=$good з $total ($sum)"
