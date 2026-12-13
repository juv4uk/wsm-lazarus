# Збирає всі переносимі програми src/*.lpr на Windows (FPC 3.3.1, fpcupdeluxe).
# Linux-only програми (fork/exec, libc mkdtemp/renameat2, Free Vision TTY, ptrace)
# явно перелічені й пропускаються з поміткою — це не мовна семантика.
# Використання: pwsh scripts\build-win.ps1 [-Fpc C:\fpcupdeluxe\fpc\bin\x86_64-win64\fpc.exe]
param(
  [string]$Fpc = 'C:\fpcupdeluxe\fpc\bin\x86_64-win64\fpc.exe',
  [string[]]$FpcArgs = @(),
  [string]$Out = "$PSScriptRoot\..\build\win"
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding  # кирилиця в stdout без кракозябрів
$root = (Resolve-Path "$PSScriptRoot\..").Path
$LinuxOnly = @(
  'senswideatompaketelf',  # libc mkdtemp/renameat2
  'senselfvykon',          # запуск ELF: fork/exec
  'senswidefrontelf',      # fork/exec/pipe
  'senswidepotikelf'       # fork/exec/pipe
  # (немає: sensrepltui тепер переносимий)
)
$ver = (& $Fpc -iV).Trim()
if (-not $ver.StartsWith('3.3')) { throw "Потрібен FPC trunk 3.3.x, знайдено $ver" }
$u = Join-Path $Out 'units'; $b = Join-Path $Out 'bin'
New-Item -ItemType Directory -Force $u, $b | Out-Null
$ok = 0; $skip = 0; $fail = @()
foreach ($p in Get-ChildItem "$root\src" -Filter *.lpr | Sort-Object Name) {
  $n = $p.BaseName
  if ($LinuxOnly -contains $n) { $skip++; continue }
  $log = & $Fpc @FpcArgs -Mobjfpc -Sh- "-Fu$root\src" "-FU$u" "-FE$b" $p.FullName 2>&1 | Out-String
  if ($LASTEXITCODE -eq 0) { $ok++ }
  else {
    $err = ($log -split "`n" | Where-Object { $_ -match '\b(Error|Fatal):' } | Select-Object -First 1).Trim()
    $fail += "$n : $err"
  }
}
"FPC $ver  ok=$ok  linux-only-skipped=$skip  failed=$($fail.Count)"
$fail | ForEach-Object { "  FAIL $_" }
if ($fail.Count -gt 0) { exit 1 }
