# Потокові D12/D5/D6: ELF із stdin -> .exe -> запуск на Windows зі СПРАВЖНІМ stdin (pipe).
# Позитивні кадри (є *expected.sens): stdout збігається, код 0. Решта кадрів — негативні:
# код 2, порожній stdout, у stderr є «ВІДМОВА». Додатково: кадр, що надходить частинами
# (2 байти, пауза, решта), і перевірка читання з файлу-перенаправлення.
# Запуск з кореня: scripts\test-win-d12-stream.ps1 -Fpc C:\fpcupdeluxe\fpc\bin\x86_64-win64\fpc.exe
param([string]$Fpc = 'fpc')
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding
$r = (Resolve-Path "$PSScriptRoot\..").Path; Set-Location $r
$W = Join-Path ([IO.Path]::GetTempPath()) ("wsm-st-" + [guid]::NewGuid().ToString('N'))
$B = "$W\b"; $U = "$W\u"; New-Item -ItemType Directory $B, $U | Out-Null
function Build($src, $name) {
  & $Fpc -B -Mobjfpc "-Fu$r\src" "-FU$U" "-FE$B" "-o$name" "$r\$src" *> "$W\$name.log"
  if (Test-Path "$B\$name") { Rename-Item "$B\$name" "$name.exe" -ErrorAction SilentlyContinue }
  if (-not (Test-Path "$B\$name.exe")) { Get-Content "$W\$name.log" | Select-Object -Last 8; throw "збірка $name не вдалась" }
}
# Запуск з pipe-stdin: частини пишуться з паузою; повертає stdout, код, stderr.
function RunPipe($exe, [byte[][]]$chunks, [int]$pauseMs) {
  $psi = [Diagnostics.ProcessStartInfo]::new($exe)
  $psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  # .NET Framework дописує UTF-8 BOM до stdin дочірнього процесу; однобайтове кодування його не має.
  $oldIn = [Console]::InputEncoding; [Console]::InputEncoding = [Text.Encoding]::GetEncoding(1252)
  try { $p = [Diagnostics.Process]::Start($psi) } finally { [Console]::InputEncoding = $oldIn }
  $so = [IO.MemoryStream]::new(); $se = [IO.MemoryStream]::new()
  $t1 = $p.StandardOutput.BaseStream.CopyToAsync($so); $t2 = $p.StandardError.BaseStream.CopyToAsync($se)
  $in = $p.StandardInput.BaseStream
  try {
    $first = $true
    foreach ($c in $chunks) { if (-not $first -and $pauseMs) { Start-Sleep -Milliseconds $pauseMs }; $first = $false
      if ($c.Length) { $in.Write($c, 0, $c.Length); $in.Flush() } }
  } catch {}
  try { $in.Close() } catch {}
  if (-not $p.WaitForExit(10000)) { try { $p.Kill() } catch {}; return @{ Code = -999; Out = [byte[]]@(); Err = '' } }
  $p.WaitForExit(); [void]$t1.Wait(2000); [void]$t2.Wait(2000)
  @{ Code = $p.ExitCode; Out = $so.ToArray(); Err = [Text.Encoding]::UTF8.GetString($se.ToArray()) }
}
Build 'src\senself2pe.lpr' 'senself2pe'
# назва, генератор, компілятор, режим, якір (пусто = немає)
$ops = @(
  @('D12-додати','potik','sensd12potikelf','--зібрати-D12-потік',''),
  @('D12-нсд','nsdpotik','sensd12nsdpotikelf','--зібрати-D12-нсд-потік',''),
  @('D6-остача','restpotik','sensd12restpotikelf','--зібрати-D6-остача-потік','irwiderest:04.sens'),
  @('D5-множення','mulpotik','sensd12mulpotikelf','--зібрати-D5-множення-потік','03.sens'),
  @('D5-віднімання','subpotik','sensd12subpotikelf','--зібрати-D5-віднімання-потік','03.sens'),
  @('D5-частка','quotpotik','sensd12quotpotikelf','--зібрати-D5-частку-потік','anchor.sens'))
$total = 0; $good = 0; $per = @()
foreach ($o in $ops) {
  Build "scripts\test-elfd12$($o[1]).pas" 'gen'; Build "src\$($o[2]).lpr" $o[2]
  $cd = "$W\c-$($o[1])"; New-Item -ItemType Directory $cd | Out-Null; & "$B\gen.exe" $cd *> $null; Remove-Item "$B\gen.exe"
  $elf = "$W\$($o[1]).elf"; $exe = "$W\$($o[1]).exe"
  $anchor = $o[4]
  if ($anchor -match '^(.+):(.+)$') {
    # якір цього режиму народжує окремий генератор (scripts\test-<ім'я>.pas)
    Build "scripts\test-$($Matches[1]).pas" 'agen'; $ad = "$W\anchor-$($o[1])"; New-Item -ItemType Directory $ad | Out-Null
    & "$B\agen.exe" $ad *> $null; Remove-Item "$B\agen.exe"; $anchor = "..\anchor-$($o[1])\$($Matches[2])"
  }
  if ($anchor) { & "$B\$($o[2]).exe" $o[3] "$cd\$anchor" $elf *> $null } else { & "$B\$($o[2]).exe" $o[3] $elf *> $null }
  if (-not (Test-Path $elf)) { Write-Host "ПОМИЛКА $($o[0]): ELF не зібрано"; continue }
  & "$B\senself2pe.exe" $elf $exe *> $null
  if (-not (Test-Path $exe)) { Write-Host "ПОМИЛКА $($o[0]): PE не зібрано"; continue }
  $pos = 0; $neg = 0; $frag = 0
  foreach ($fr in (Get-ChildItem "$cd\*.frame")) {
    $id = $fr.BaseName; $total++
    $exp = @("$cd\$id-expected.sens", "$cd\$id.expected.sens") | Where-Object { Test-Path $_ } | Select-Object -First 1
    $bytes = [IO.File]::ReadAllBytes($fr.FullName)
    $res = RunPipe $exe @(,$bytes) 0
    if ($exp) {
      $x = [IO.File]::ReadAllBytes($exp)
      if ($res.Code -eq 0 -and $x.Length -eq $res.Out.Length -and -not (Compare-Object $x $res.Out)) { $good++; $pos++ }
      else { Write-Host "ПОМИЛКА $($o[0])/${id}: код=$($res.Code) очікув=$($x.Length) отримано=$($res.Out.Length)" ; continue }
      # той самий кадр частинами: 2 байти, пауза, решта
      if ($bytes.Length -gt 2 -and $frag -lt 2 -and $o[1] -notin @("nsdpotik","restpotik")) { # ці дві ELF читають кадр одним read (Linux-тести дроблення не заявляють)
        $total++
        $parts = @(, [byte[]]($bytes[0..1]); [byte[]]($bytes[2..($bytes.Length - 1)]))
        $r2 = RunPipe $exe $parts 80
        if ($r2.Code -eq 0 -and $x.Length -eq $r2.Out.Length -and -not (Compare-Object $x $r2.Out)) { $good++; $frag++ }
        else { Write-Host "ПОМИЛКА $($o[0])/${id} (частинами): код=$($r2.Code)" }
      }
    } else {
      if ($res.Code -eq 2 -and $res.Out.Length -eq 0 -and $res.Err -match 'ВІДМОВА|ВІДМОВ') { $good++; $neg++ }
      else { Write-Host "ПОМИЛКА $($o[0])/${id} (негатив): код=$($res.Code) stdout=$($res.Out.Length) stderr=$($res.Err.Trim())" }
    }
  }
  $per += "$($o[0]): +$pos -$neg частинами=$frag"
}
# Перенаправлення з файлу (інший шлях успадкування stdin)
$one = Get-ChildItem "$W\c-potik\*.frame" | Select-Object -First 1
$total++; $outf = "$W\file.out"
$p = Start-Process -FilePath "$W\potik.exe" -NoNewWindow -PassThru -RedirectStandardInput $one.FullName -RedirectStandardOutput $outf -RedirectStandardError "$outf.err"; $null = $p.Handle
if ($p.WaitForExit(8000)) {
  $p.WaitForExit(); $x = [IO.File]::ReadAllBytes("$W\c-potik\$($one.BaseName)-expected.sens"); $a = [IO.File]::ReadAllBytes($outf)
  if ($p.ExitCode -eq 0 -and -not (Compare-Object $x $a)) { $good++; $per += 'stdin-з-файлу: ok' } else { Write-Host "ПОМИЛКА файл-stdin: код=$($p.ExitCode)" }
} else { try { $p.Kill() } catch {}; Write-Host 'ПОМИЛКА файл-stdin: зависло' }
Remove-Item -Recurse -Force $W
if ($total -eq 0 -or $good -ne $total) { throw "WIN-D12-STREAM-ПОМИЛКА: $good з $total" }
"WIN-D12-STREAM-OK прогонів=$good з $total"; $per
