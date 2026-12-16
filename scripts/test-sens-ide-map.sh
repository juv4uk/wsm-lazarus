#!/usr/bin/env bash
# G8 / #712: реальний design-time IDEIntf пакет + те саме LCL вікно.
set -Eeuo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
for tool in lazbuild fpc xvfb-run timeout grep mktemp; do
  command -v "$tool" >/dev/null || {
    echo "SENS-IDE-БЛОКЕР: бракує $tool" >&2; exit 127;
  }
done
./scripts/check-pin.sh
TMP=$(mktemp -d)
trap 'rc=$?; if (( rc != 0 )); then echo "SENS-IDE-ЗБІЙ: rc=$rc" >&2; for x in "$TMP"/*.log; do if [[ -f "$x" ]]; then tail -n 60 "$x" >&2; fi; done; fi; rm -rf "$TMP"' EXIT
mkdir -p build/ide-map/bin build/ide-map/units "$TMP/fake/gui"
printf '# Штучний корінь (тільки для негативного тесту)\n' >"$TMP/fake/AGENTS.md"
printf 'невірний LPI\n' >"$TMP/fake/gui/sens-inspector.lpi"

mkdir -p build/ide-map/bin build/ide-map/units
timeout 300s fpc -B -Mobjfpc -Fu"$ROOT/src" \
  -FU"$ROOT/build/ide-map/units" -FE"$ROOT/build/ide-map/bin" \
  -osenst5m "$ROOT/src/senst5m.lpr" >"$TMP/t5m-build.log" 2>&1 || {
    tail -n 80 "$TMP/t5m-build.log" >&2; exit 1;
  }
printf '10 111 00 1 000 01\n' >"$TMP/inspector.words"
"$ROOT/build/ide-map/bin/senst5m" --pack-words "$TMP/inspector.words" \
  >"$TMP/inspector.sens"
test -s "$TMP/inspector.sens"
timeout 300s lazbuild --ws=gtk2 -B ide/sens_ide_map.lpk   >"$TMP/package.log" 2>&1 || { cat "$TMP/package.log" >&2; exit 1; }
grep -Eiq 'compiled|success|Зібран|0 errors|0 error' "$TMP/package.log" || {
  cat "$TMP/package.log" >&2; exit 1;
}
timeout 300s lazbuild --ws=gtk2 -B scripts/test-sens-ide-map.lpi   >"$TMP/testbuild.log" 2>&1 || { cat "$TMP/testbuild.log" >&2; exit 1; }
test -x build/ide-map/bin/test-sens-ide-map
SENS_REPO_ROOT="$ROOT" timeout 90s xvfb-run -a   build/ide-map/bin/test-sens-ide-map "$ROOT" "$TMP/absent" "$TMP/inspector.sens"   >"$TMP/ui.log" 2>"$TMP/ui.err"
grep -Fq 'SENS-LAZARUS-IDE-МАПА-ГАРАЗД:' "$TMP/ui.log"
grep -Fq 'сеанс-D3-клік=1' "$TMP/ui.log"
grep -Fq 'компілятор-клік=1' "$TMP/ui.log"
grep -Fq 'інспектор-клік=1' "$TMP/ui.log"
grep -Fq 'проєкції-клік=1 D1-D10=10' "$TMP/ui.log"
grep -Fq 'pin-відмова=очищено' "$TMP/ui.log"
grep -Fq 'pin-відновлення=так' "$TMP/ui.log"
grep -Fq 'FInspectorWindow.SetAuthorityRoot(PinnedRoot)' ide/sens_ide_register.pas
grep -Fq 'function TInspectorForm.LoadFile' gui/sens_binary_inspector.pas
grep -Fq 'FAuthorityRoot:=IncludeTrailingPathDelimiter(ExpandFileName(' gui/sens_binary_inspector.pas
grep -Fq 'sens_binary_inspector.pas' ide/sens_ide_map.lpk
grep -Fq 'sens_projection_explorer.pas' ide/sens_ide_map.lpk
grep -Fq 'FWindow.OnOpenCompiler:=@OpenCompilerFromMap;' ide/sens_ide_register.pas
grep -Fq 'FWindow.OnOpenProjections:=@OpenProjectionsFromMap;' ide/sens_ide_register.pas
grep -Fq 'FCompiler.SetRepositoryRoot(FWindow.RepositoryRoot)' ide/sens_ide_register.pas
grep -Fq 'if FWindow<>nil then Root:=FWindow.RepositoryRoot;' ide/sens_ide_register.pas
grep -Fq 'property RepositoryRoot:String read FRoot;' ide/sens_ide_window.pas
grep -Fq 'FCompilerButton.OnClick:=@CompilerClick;' ide/sens_ide_window.pas
grep -Fq "FSessionButton.Name:='SENSOpenD3Session';" ide/sens_ide_window.pas
grep -Fq "FCompilerButton.Name:='SENSOpenCompiler';" ide/sens_ide_window.pas
grep -Fq "FInspectorButton.Name:='SENSOpenBinaryInspector';" ide/sens_ide_window.pas
grep -Fq 'TButtonClickAccess(InspectorButton).TriggerClick;' scripts/test-sens-ide-map.lpr
grep -Fq 'TButtonClickAccess(ProjectionsButton).TriggerClick;' scripts/test-sens-ide-map.lpr
grep -Fq 'TButtonClickAccess(SessionButton).TriggerClick;' scripts/test-sens-ide-map.lpr
grep -Fq 'TButtonClickAccess(CompilerButton).TriggerClick;' scripts/test-sens-ide-map.lpr
if grep -Fq 'unfreed memory blocks' "$TMP/ui.err"; then
  grep -Fq '0 unfreed memory blocks' "$TMP/ui.err"
fi
echo "SENS-IDE-ГАРАЗД: lazbuild=IDEIntf+LCL GTK2/Xvfb=так без=семантичного-дублювання; IDE-встановлення=не-перевірено"
