#!/usr/bin/env bash
# Встановлення pinned Free Pascal trunk (3.3.1) — один раз на ніч, а не на кожен workflow.
#
# Версія й коміт беруться ЛИШЕ з refs/fpc-toolchain.properties. Скрипт не
# вибирає «найновіший trunk» сам: рухомий HEAD зробив би CI невідтворюваним.
#
#   * теплий кеш  — розпаковує готовий образ ($CACHE_DIR/fpc-trunk.tar) у /
#                   і нічого не збирає;
#   * холодний кеш — ставить бутстрап fp-compiler через apt, збирає pinned
#                   коміт trunk (`make all` + `make install` у staging), знімає
#                   образ для наступних прогонів і ставить його.
#
# Ключ кешу в workflow: fpc-trunk-${{ runner.os }}-24.04-${{ hashFiles('refs/fpc-toolchain.properties') }}
# Тому будь-яка зміна файлу pin автоматично дає новий кеш.
#
# Скрипт НІКОЛИ не послаблює перевірку: якщо після встановлення `fpc -iV`
# не починається з FPC_VERSION або коміт образу не збігається з pin —
# він падає з ненульовим кодом. Мовчазного відкату до apt fp-compiler 3.2.2
# немає: бутстрап-компілятор не повинен стати «справжнім» FPC без помітки.
#
# Кожен прогін пише у $GITHUB_STEP_SUMMARY рядок FPC-INSTALL: cache|build.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
PROPS="${FPC_TOOLCHAIN_PROPS:-$ROOT/refs/fpc-toolchain.properties}"

fail() { echo "FPC-INSTALL-FAIL: $*" >&2; exit 1; }
say() { echo "$*"; }
summary() {
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    echo "$*" >> "$GITHUB_STEP_SUMMARY"
  fi
}
prop() { sed -nE "s/^$1=(.*)\$/\1/p" "$PROPS" | head -n1 | tr -d '\r'; }

[ -f "$PROPS" ] || fail "немає файлу pin: $PROPS"
FPC_VERSION=$(prop FPC_VERSION)
SOURCE_REPO=$(prop FPC_SOURCE_REPO)
SOURCE_COMMIT=$(prop FPC_SOURCE_COMMIT)
BOOTSTRAP_VERSION=$(prop FPC_BOOTSTRAP_VERSION)
PREFIX=$(prop FPC_INSTALL_PREFIX)
CACHE_REVISION=$(prop FPC_CACHE_REVISION)

[[ "$FPC_VERSION" =~ ^3\.3\.[0-9]+$ ]] || fail "FPC_VERSION має бути trunk 3.3.x, а не '${FPC_VERSION}'"
[[ "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail "FPC_SOURCE_COMMIT має бути повним SHA-1 (40 hex)"
[ -n "$SOURCE_REPO" ] && [ -n "$PREFIX" ] && [ -n "$BOOTSTRAP_VERSION" ] || fail "неповний файл pin"

CACHE_DIR="${FPC_CACHE_DIR:-$HOME/.cache/fpc-root}"
TAR="$CACHE_DIR/fpc-trunk.tar"
MARKER="$CACHE_DIR/.ready"
STAMP_NAME="share/wsm-fpc-source-commit"          # відносно $PREFIX
IMAGE_ID="${SOURCE_COMMIT}-r${CACHE_REVISION:-1}"  # що саме лежить в образі

# Комп'ютерний образ валідний лише для того самого коміту та ревізії кешу.
fpc_ok() {
  command -v fpc >/dev/null 2>&1 || return 1
  fpc -iV 2>/dev/null | grep -q "^${FPC_VERSION}" || return 1
  [ -f "$PREFIX/$STAMP_NAME" ] || return 1
  [ "$(cat "$PREFIX/$STAMP_NAME")" = "$IMAGE_ID" ]
}

restore_from_cache() {
  # Явний return: інакше статус функції визначав би ldconfig.
  sudo tar -C / -xpf "$TAR" || return 1
  sudo ldconfig 2>/dev/null || true
  hash -r
  return 0
}

install_build_deps() {
  sudo apt-get update
  sudo apt-get install -y --no-install-recommends \
    fp-compiler binutils make git ca-certificates gcc libc6-dev
  local have
  have=$(ppcx64 -iV 2>/dev/null || true)
  case "$have" in
    "$BOOTSTRAP_VERSION"*) ;;
    *) fail "бутстрап ppcx64='${have:-<немає>}', очікувався ${BOOTSTRAP_VERSION}" ;;
  esac
}

fetch_source() {
  local dir="$1"
  rm -rf "$dir"; mkdir -p "$dir"
  git -C "$dir" init -q
  git -C "$dir" remote add origin "$SOURCE_REPO"
  # Точний коміт, без історії. timeout — бо це мережева команда.
  timeout 600 git -C "$dir" fetch -q --depth 1 origin "$SOURCE_COMMIT" \
    || fail "не вдалось отримати коміт ${SOURCE_COMMIT} з ${SOURCE_REPO}"
  git -C "$dir" checkout -q FETCH_HEAD
  [ "$(git -C "$dir" rev-parse HEAD)" = "$SOURCE_COMMIT" ] \
    || fail "отриманий коміт не збігається з pin"
}

# Дефект порядку в pinned trunk: SysFlushStdIO скидає stdout/stderr ДО FinalizeUnits,
# а heaptrc друкує звіт саме у фіналізації. Коли stderr перенаправлено у файл
# (`2>файл`, як у наших гейтах `0 unfreed memory blocks`), звіт лишається в
# буфері й губиться (у pipe/термінал друкується). Мінімальна правка: скинути
# вихід heaptrc одразу після звіту. Інших змін у джерелі немає.
patch_heaptrc_flush() {
  local f="$1/rtl/inc/heaptrc.pp"
  [ -f "$f" ] || fail "немає $f"
  [ "$(grep -c '^  ht\.CloseOutfp;' "$f")" = "1" ] || fail "heaptrc.pp: очікувався рівно один ht.CloseOutfp на початку рядка"
  sed -i 's|^  ht\.CloseOutfp;|  if TextRec(ht.outfp^).Mode = fmOutput then Flush(ht.outfp^);\n  ht.CloseOutfp;|' "$f"
  grep -q 'Flush(ht.outfp^)' "$f" || fail "патч heaptrc не застосовано"
}

build_to_stage() {
  local work stage
  work=$(mktemp -d); stage="$work/stage"
  fetch_source "$work/src"
  patch_heaptrc_flush "$work/src"
  say "FPC-BUILD: bootstrap=$(ppcx64 -iV) → trunk ${SOURCE_COMMIT:0:10}"
  # Послідовне збирання (parallel make у FPC нестабільний для compiler cycle); лише native.
  make -C "$work/src" all PP=ppcx64 \
    || fail "make all не вдався"
  make -C "$work/src" install PP=ppcx64 INSTALL_PREFIX="$stage$PREFIX" \
    || fail "make install не вдався"
  # ppcx64 trunk і драйвер fpc мають лежати у staging за тими самими шляхами,
  # що й після розпакування у /.
  local ver_dir="$stage$PREFIX/lib/fpc/$FPC_VERSION"
  [ -x "$ver_dir/ppcx64" ] || fail "staging без ppcx64 у $ver_dir"
  ln -sf "$PREFIX/lib/fpc/$FPC_VERSION/ppcx64" "$stage$PREFIX/bin/ppcx64"
  mkdir -p "$stage/etc" "$stage$PREFIX/share"
  "$stage$PREFIX/bin/fpcmkcfg" -d "basepath=$PREFIX/lib/fpc/\$fpcversion" \
    -o "$stage/etc/fpc.cfg" || fail "fpcmkcfg не вдався"
  printf '%s\n' "$IMAGE_ID" > "$stage$PREFIX/$STAMP_NAME"
  STAGE_DIR="$stage"
}

snapshot_stage() {
  mkdir -p "$CACHE_DIR"
  rm -f "$TAR" "$MARKER"
  # Борrowed: $STAGE_DIR. owned: TAR та MARKER.
  # 1. Чому tar знімається зі staging, а не з /usr/local?
  # 2. Чому marker пишеться лише після успішного tar?
  # 3. Хто видаляє частковий архів після помилки?
  if ! tar -C "$STAGE_DIR" -cpf "$TAR" .; then
    rm -f "$TAR" "$MARKER"
    return 1
  fi
  date -u +%Y-%m-%dT%H:%M:%SZ > "$MARKER"
}

# G6.231 — шим бібліотек лінкування FPC (libc.so/libdl.so).
# НЕФАТАЛЬНО ЗА ЗАДУМОМ: збій шиму — привід для попередження, а не для падіння.
ensure_fpc_libs() {
  local helper="$SCRIPT_DIR/lib-fpc-libs.sh"
  if [ ! -f "$helper" ]; then
    say "FPC-LIBS-WARN: хелпер відсутній path=$helper (нефатально)"
    return 0
  fi
  if bash "$helper"; then
    summary "- FPC-LIBS: шим бібліотек лінкування застосовано"
  else
    say "FPC-LIBS-WARN: шим не застосовано — лінкування може впасти на -lc/-ldl (нефатально)"
    summary "- FPC-LIBS-WARN: шим не застосовано (нефатально)"
  fi
  return 0
}

report() {
  fpc -iV
  fpc -iW 2>/dev/null || true
  echo "source-commit=$(cat "$PREFIX/$STAMP_NAME")"
}

# Перевірка PATH: /usr/local/bin має бути перед /usr/bin (там лежить apt-бутстрап).
case ":$PATH:" in
  *":$PREFIX/bin:"*) ;;
  *) export PATH="$PREFIX/bin:$PATH"
     [ -n "${GITHUB_PATH:-}" ] && echo "$PREFIX/bin" >> "$GITHUB_PATH" ;;
esac
[ -n "${GITHUB_PATH:-}" ] && echo "$PREFIX/bin" >> "$GITHUB_PATH" || true

if [ -f "$TAR" ] && [ -f "$MARKER" ]; then
  if restore_from_cache && fpc_ok; then
    say "FPC-INSTALL: cache (збирання не потрібне) trunk ${FPC_VERSION} ${SOURCE_COMMIT:0:10}"
    summary "- FPC-INSTALL: cache — trunk ${FPC_VERSION} ${SOURCE_COMMIT:0:10}"
    report
    ensure_fpc_libs || true
    exit 0
  fi
  say "FPC-INSTALL: cache пошкоджений або з іншого коміту — збираю заново"
  rm -f "$TAR" "$MARKER"
fi

say "FPC-INSTALL: build (холодний кеш — одне збирання на весь нічний пакет)"
install_build_deps
build_to_stage
if snapshot_stage; then
  say "FPC-INSTALL: образ знято у $TAR"
else
  say "FPC-INSTALL-WARN: образ зняти не вдалось — наступний прогін збиратиме знову"
fi
sudo tar -C "$STAGE_DIR" -cpf - . | sudo tar -C / -xpf -
sudo ldconfig 2>/dev/null || true
hash -r
fpc_ok || fail "після встановлення fpc -iV не ${FPC_VERSION} або коміт не ${SOURCE_COMMIT}"
summary "- FPC-INSTALL: build — trunk ${FPC_VERSION} ${SOURCE_COMMIT:0:10}, холодний кеш"
report
ensure_fpc_libs || true
