#!/usr/bin/env bash
# G8.5: Project Map, інспектор, оглядач проєкцій і D3 використовують спільні LCL-форми.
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
grep -Fq "sens_binary_inspector.pas" ide/sens_ide_map.lpk
grep -Fq "sens_projection_explorer.pas" ide/sens_ide_map.lpk
grep -Fq 'FWindow.OnOpenProjections:=@OpenProjectionsFromMap;' ide/sens_ide_register.pas
grep -Fq 'FWindow.OnOpenInspector:=@OpenInspectorFromMap;' ide/sens_ide_register.pas
grep -Fq 'FInspectorButton.OnClick:=@InspectorClick;' ide/sens_ide_window.pas
grep -Fq 'FProjectionsButton.OnClick:=@ProjectionsClick;' ide/sens_ide_window.pas
grep -Fq 'FWindow.OnOpenProjections:=@OpenProjectionsFromMap;' ide/sens_ide_register.pas
grep -Fq 'FInspectorWindow.SetAuthorityRoot(PinnedRoot)' ide/sens_ide_register.pas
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
test -f ide/lib/x86_64-linux/sens_binary_inspector.ppu || {
  echo "SENS-IDE-БЛОКЕР: Lazarus package не зібрав спільний binary inspector" >&2;
  find ide/lib -maxdepth 4 -type f -print >&2 || true;
  exit 1;
}
test -f ide/lib/x86_64-linux/sens_projection_explorer.ppu || {
  echo "SENS-IDE-БЛОКЕР: Lazarus package не зібрав спільний оглядач проєкцій" >&2;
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
# Project Map має відкривати той самий D3-сеанс через IDE bridge.
grep -Fq 'FWindow.OnOpenSession:=@OpenSessionFromMap;' ide/sens_ide_register.pas
# Project Map відкриває наявний компілятор у тому самому IDE-процесі.
grep -Fq 'FWindow.OnOpenCompiler:=@OpenCompilerFromMap;' ide/sens_ide_register.pas
grep -Fq 'FSessionButton.OnClick:=@SessionClick;' ide/sens_ide_window.pas
timeout 600s bash scripts/test-sens-ide-map.sh \
  >build/ide-d3/project-map.log 2>&1 || {
    tail -n 120 build/ide-d3/project-map.log >&2; exit 1;
  }
grep -Fq 'SENS-IDE-ГАРАЗД' build/ide-d3/project-map.log
# Програма та її UI — один LCL-процес: IDE не запускає окремий CLI.
for source in ide/sens_ide_register.pas gui/sens_d3_session_window.pas gui/sens_binary_inspector.pas gui/sens_projection_explorer.pas; do
  if grep -Eq '(^|[^[:alnum:]_])(TProcess|ExecuteProcess|RunCommand|CreateProcess|fpSystem|fpExec)([^[:alnum:]_]|$)' "$source"; then
    echo "SENS-IDE-D3-БЛОКЕР: UI не повинен запускати дочірній процес: $source" >&2
    exit 1
  fi
done
grep -Fq 'TSensD3SessionWindow = class(TForm)' gui/sens_d3_session_window.pas
grep -Fq 'FSession: TNativeSession;' gui/sens_d3_session_window.pas
grep -Fq 'FPhysicalExecutor: TBinaryExecutor;' gui/sens_d3_session_window.pas
grep -Fq 'FSession := TNativeSession.Create(NewNativeD3Executor(Root));' gui/sens_d3_session_window.pas
grep -Fq 'FSessionWindow.ConnectPinned(RawByteString(PinnedRoot))' ide/sens_ide_register.pas
grep -Fq 'property PinnedRoot: String read FPinnedRoot;' gui/sens_d3_session_window.pas
grep -Fq 'DirectoryExists(FPinnedRoot)' gui/sens_d3_session_window.pas
grep -Fq 'CompareStr(FSessionWindow.PinnedRoot,PinnedRoot)<>0' ide/sens_ide_register.pas
grep -Fq 'FCompiler.SetRepositoryRoot(FWindow.RepositoryRoot)' ide/sens_ide_register.pas
grep -Fq 'LoadPinnedDomains(FAuthorityRoot, Tables)' gui/sens_binary_inspector.pas
grep -Fq 'LoadPinnedProjections(FAuthorityRoot, ProjectionCatalog)' gui/sens_binary_inspector.pas
echo 'SENS-IDE-ГАРАЗД IDEIntf=так Project-Map=так фізичний-інспектор=так оглядач-проєкцій=так D3=обмежений GTK2/Xvfb=так повний-REPL=ні Core4=ні'
