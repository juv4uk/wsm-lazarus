#!/usr/bin/env bash
# G8.4: IDE-команда використовує ту саму перевірену D3 LCL-форму.
set -Eeuo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
for tool in fpc lazbuild xvfb-run timeout grep; do
  command -v "$tool" >/dev/null || {
    echo "SENS-IDE-D3-БЛОКЕР: немає $tool" >&2; exit 127;
  }
done
./scripts/check-pin.sh
test -s ide/sens_ide_register.pas
grep -Fq "SENS: обмежений сеанс D3" ide/sens_ide_register.pas
grep -Fq "sens_d3_session_window.pas" ide/sens_ide_map.lpk
grep -Fq "FSessionWindow.ConnectPinned" ide/sens_ide_register.pas
mkdir -p build/ide-d3
timeout 300s lazbuild --ws=gtk2 -B ide/sens_ide_map.lpk \
  >build/ide-d3/package.log 2>&1 || {
    tail -n 100 build/ide-d3/package.log >&2; exit 1;
  }
test -f ide/lib/x86_64-linux/sens_d3_session_window.ppu || {
  echo "SENS-IDE-D3-БЛОКЕР: Lazarus package не зібрав спільну форму" >&2;
  find ide/lib -maxdepth 4 -type f -print >&2 || true;
  exit 1;
}
timeout 600s bash scripts/test-lcl-seans-d3.sh \
  >build/ide-d3/session-ui.log 2>&1 || {
    tail -n 120 build/ide-d3/session-ui.log >&2; exit 1;
  }
grep -Fq 'ЛКЛ-СЕАНС-Д3-ГАРАЗД Lazarus=GTK2' build/ide-d3/session-ui.log
grep -Fq 'ФІЗИЧНИЙ-SENS-LCL-ГАРАЗД' build/ide-d3/session-ui.log
grep -Fq 'ЛКЛ-ЕКСПОРТ-Д3-ГАРАЗД' build/ide-d3/session-ui.log
echo 'SENS-IDE-D3-ГАРАЗД IDEIntf=так спільна-LCL-форма=так GTK2/Xvfb=так; повний-REPL=ні Core4=ні'
