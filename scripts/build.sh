#!/usr/bin/env bash
#
# Сборка ядра Xiaomi Mi 10 Pro (cmi) с интегрированным KernelSU-Next.
# Скрипт рассчитан на Linux (GitHub Actions, ubuntu-22.04).
#
# Все параметры задаются переменными окружения, см. README.md.
#
set -euo pipefail

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# ---------------------------------------------------------------------------
# Логирование
# ---------------------------------------------------------------------------
# Весь вывод дублируется в файл: он уходит артефактом, а хвост печатается
# аннотацией GitHub, чтобы причину падения было видно без скачивания лога.
LOG_FILE="${LOG_FILE:-$PROJECT_DIR/work/build.log}"
mkdir -p "$(dirname "$LOG_FILE")"
: > "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

on_error() {
  local code=$?
  trap - ERR
  sleep 2
  printf '\n\033[1;31mСБОРКА УПАЛА (код %s)\033[0m\n' "$code"
  printf '\n--- последние 40 строк лога ---\n'
  tail -n 40 "$LOG_FILE" || true
  local msg
  msg="$(tail -n 200 "$LOG_FILE" | sed -e 's/%/%25/g' -e 's/\r//g' | tr '\n' '\001')"
  msg="${msg//$'\001'/%0A}"
  printf '::error title=Build failed (exit %s)::%s\n' "$code" "$msg"
  exit "$code"
}
trap on_error ERR

# ---------------------------------------------------------------------------
# Параметры (можно переопределить через env / inputs workflow)
# ---------------------------------------------------------------------------
KERNEL_REPO="${KERNEL_REPO:-EmanuelCN/kernel_xiaomi_sm8250}"
KERNEL_BRANCH="${KERNEL_BRANCH:-miui}"
KERNEL_REF="${KERNEL_REF:-}"                 # опционально: коммит/тег
DEFCONFIG="${DEFCONFIG:-vendor/cmi_defconfig}"
CONFIG_FRAGMENTS="${CONFIG_FRAGMENTS:-}"     # опционально: фрагменты через пробел
KSU_REPO="${KSU_REPO:-KernelSU-Next/KernelSU-Next}"
KSU_TAG="${KSU_TAG:-v3.4.0-legacy}"          # для 4.19 нужен тег *-legacy
HOOK_MODE="${HOOK_MODE:-syscall_table}"      # syscall_table | kprobes | manual
IMAGE_NAME="${IMAGE_NAME:-auto}"             # auto | Image-dtb | Image.gz-dtb | Image.gz | Image
DEVICE="${DEVICE:-cmi}"
KERNEL_NAME="${KERNEL_NAME:-n0kernel}"
WORK_DIR="${WORK_DIR:-$PROJECT_DIR/work}"
JOBS="${JOBS:-$(nproc)}"

KERNEL_SRC="$WORK_DIR/kernel"
OUT="$WORK_DIR/out"
DIST="$WORK_DIR/dist"

log "Kernel : $KERNEL_REPO @ $KERNEL_BRANCH ${KERNEL_REF:+(ref: $KERNEL_REF)}"
log "Config : $DEFCONFIG ${CONFIG_FRAGMENTS:+(+ $CONFIG_FRAGMENTS)}"
log "KSU    : $KSU_REPO @ $KSU_TAG (hook: $HOOK_MODE)"
log "Device : $DEVICE, jobs: $JOBS"

# ---------------------------------------------------------------------------
# Чистое рабочее пространство
# ---------------------------------------------------------------------------
rm -rf "$KERNEL_SRC" "$OUT"
mkdir -p "$WORK_DIR" "$DIST"

# ---------------------------------------------------------------------------
# 1. Исходники ядра
# ---------------------------------------------------------------------------
log "Клонирую ядро"
git clone --depth=1 --single-branch --branch "$KERNEL_BRANCH" \
  "https://github.com/$KERNEL_REPO.git" "$KERNEL_SRC"

if [ -n "$KERNEL_REF" ]; then
  log "Переключаюсь на $KERNEL_REF"
  git -C "$KERNEL_SRC" fetch --depth=1 origin "$KERNEL_REF"
  git -C "$KERNEL_SRC" checkout --detach FETCH_HEAD
fi

# ---------------------------------------------------------------------------
# 2. Интеграция KernelSU-Next
# ---------------------------------------------------------------------------
log "Убираю старую интеграцию KernelSU (если есть)"
sed -i '/kernelsu/d' "$KERNEL_SRC/drivers/Makefile"
sed -i '/drivers\/kernelsu\/Kconfig/d' "$KERNEL_SRC/drivers/Kconfig"
rm -rf "$KERNEL_SRC/KernelSU" "$KERNEL_SRC/KernelSU-Next"
rm -f  "$KERNEL_SRC/drivers/kernelsu"

log "Клонирую KernelSU-Next ($KSU_TAG)"
git clone --branch "$KSU_TAG" "https://github.com/$KSU_REPO.git" \
  "$KERNEL_SRC/KernelSU-Next"
# Нужна история коммитов: из неё Kbuild считает версию KSU.
git -C "$KERNEL_SRC/KernelSU-Next" fetch --unshallow 2>/dev/null || true

log "Подключаю драйвер к дереву ядра"
ln -sfn ../KernelSU-Next/kernel "$KERNEL_SRC/drivers/kernelsu"
printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$KERNEL_SRC/drivers/Makefile"
printf '\nsource "drivers/kernelsu/Kconfig"\n' >> "$KERNEL_SRC/drivers/Kconfig"

# ---------------------------------------------------------------------------
# 3. Инструменты сборки
# ---------------------------------------------------------------------------
log "Готовлю clang/LLVM"
TOOLCHAIN_BIN="$WORK_DIR/toolchain/bin"
mkdir -p "$TOOLCHAIN_BIN"

for tool in clang clang++ ld.lld llvm-ar llvm-nm llvm-objcopy llvm-objdump llvm-strip llvm-readelf; do
  src=""
  for cand in "$tool-14" "$tool-15" "$tool"; do
    if command -v "$cand" >/dev/null 2>&1; then
      src="$(command -v "$cand")"
      break
    fi
  done
  if [ -n "$src" ]; then
    ln -sf "$src" "$TOOLCHAIN_BIN/$tool"
  fi
done
export PATH="$TOOLCHAIN_BIN:$PATH"

for tool in clang ld.lld llvm-ar llvm-nm llvm-objcopy llvm-objdump llvm-strip; do
  command -v "$tool" >/dev/null 2>&1 || die "Не найден $tool (установи clang-14/lld-14/llvm-14)"
done
clang --version | head -n1

MAKE_ARGS=(
  O="$OUT"
  ARCH=arm64
  CC=clang
  LD=ld.lld
  AR=llvm-ar
  NM=llvm-nm
  OBJCOPY=llvm-objcopy
  OBJDUMP=llvm-objdump
  STRIP=llvm-strip
  HOSTCC=gcc
  HOSTCXX=g++
  CLANG_TRIPLE=aarch64-linux-gnu-
  CROSS_COMPILE=aarch64-linux-gnu-
  CROSS_COMPILE_ARM32=arm-linux-gnueabi-
)

# ---------------------------------------------------------------------------
# 4. Конфигурация
# ---------------------------------------------------------------------------
log "Применяю $DEFCONFIG"
make "${MAKE_ARGS[@]}" "$DEFCONFIG"

if [ -n "$CONFIG_FRAGMENTS" ]; then
  log "Мержу фрагменты: $CONFIG_FRAGMENTS"
  frags=()
  for f in $CONFIG_FRAGMENTS; do
    frags+=("$KERNEL_SRC/arch/arm64/configs/$f")
  done
  ( cd "$KERNEL_SRC" && scripts/kconfig/merge_config.sh -O "$OUT" -m "$OUT/.config" "${frags[@]}" )
fi

log "Включаю KernelSU-Next (hook: $HOOK_MODE)"
cfg() { "$KERNEL_SRC/scripts/config" --file "$OUT/.config" "$@"; }

cfg -e KSU -e KALLSYMS_ALL -d KSU_DEBUG
case "$HOOK_MODE" in
  syscall_table)
    cfg -e KSU_SYSCALL_TABLE_HOOK -d KSU_KPROBES_HOOK -d KSU_MANUAL_HOOK
    ;;
  kprobes)
    cfg -e KSU_KPROBES_HOOK -d KSU_SYSCALL_TABLE_HOOK -d KSU_MANUAL_HOOK
    cfg -e KPROBES -e KRETPROBES -e HAVE_SYSCALL_TRACEPOINTS
    ;;
  manual)
    cfg -e KSU_MANUAL_HOOK -d KSU_KPROBES_HOOK -d KSU_SYSCALL_TABLE_HOOK
    ;;
  *)
    die "Неизвестный HOOK_MODE=$HOOK_MODE (ожидается syscall_table|kprobes|manual)"
    ;;
esac

make "${MAKE_ARGS[@]}" olddefconfig

# ---------------------------------------------------------------------------
# 5. Проверка, что конфиг реально применился
# ---------------------------------------------------------------------------
grep -q '^CONFIG_KSU=y' "$OUT/.config" \
  || die "CONFIG_KSU не включился — Kconfig KernelSU не подключён?"
grep -q '^CONFIG_KALLSYMS_ALL=y' "$OUT/.config" \
  || die "CONFIG_KALLSYMS_ALL не включился"

case "$HOOK_MODE" in
  syscall_table)
    grep -q '^CONFIG_KSU_SYSCALL_TABLE_HOOK=y' "$OUT/.config" \
      || die "CONFIG_KSU_SYSCALL_TABLE_HOOK не включился"
    grep -q '^# CONFIG_KSU_MANUAL_HOOK is not set' "$OUT/.config" \
      || die "CONFIG_KSU_MANUAL_HOOK всё ещё включён (нужны ручные хуки)"
    ;;
  kprobes)
    grep -q '^CONFIG_KSU_KPROBES_HOOK=y' "$OUT/.config" \
      || die "CONFIG_KSU_KPROBES_HOOK не включился"
    ;;
esac

# ---------------------------------------------------------------------------
# 6. Цель сборки
# ---------------------------------------------------------------------------
if [ "$IMAGE_NAME" = "auto" ]; then
  if grep -q '^CONFIG_BUILD_ARM64_APPENDED_DTB_IMAGE=y' "$OUT/.config"; then
    if grep -q '^CONFIG_BUILD_ARM64_KERNEL_COMPRESSION_GZIP=y' "$OUT/.config"; then
      IMAGE_NAME="Image.gz-dtb"
    else
      IMAGE_NAME="Image-dtb"
    fi
  else
    if grep -q '^CONFIG_BUILD_ARM64_KERNEL_COMPRESSION_GZIP=y' "$OUT/.config"; then
      IMAGE_NAME="Image.gz"
    else
      IMAGE_NAME="Image"
    fi
  fi
fi
log "Цель сборки: $IMAGE_NAME"

# ---------------------------------------------------------------------------
# 7. Сборка
# ---------------------------------------------------------------------------
log "Собираю dtbs"
make "${MAKE_ARGS[@]}" -j"$JOBS" dtbs

log "Собираю $IMAGE_NAME"
# KSU-Next добавляет часть бэкпортов в fs/ через $(shell sed) в своём Kbuild.
# При -j эти правки иногда применяются уже после компиляции fs/namespace.c,
# поэтому при падении линковки повторяем сборку — второй проход идемпотентен.
if ! make "${MAKE_ARGS[@]}" -j"$JOBS" "$IMAGE_NAME"; then
  warn "Первая сборка упала. Повторяю (KSU-бэкпорты уже применены к дереву)."
  make "${MAKE_ARGS[@]}" -j"$JOBS" "$IMAGE_NAME"
fi

IMAGE_PATH="$KERNEL_SRC/arch/arm64/boot/$IMAGE_NAME"
[ -f "$IMAGE_PATH" ] || die "Не найден $IMAGE_PATH"
ls -lh "$IMAGE_PATH"

# ---------------------------------------------------------------------------
# 8. Упаковка AnyKernel3
# ---------------------------------------------------------------------------
log "Собираю AnyKernel3 zip"
AK3="$WORK_DIR/AnyKernel3"
rm -rf "$AK3"
git clone --depth=1 https://github.com/osm0sis/AnyKernel3.git "$AK3"
rm -rf "$AK3/.git" "$AK3/.github"

cp "$IMAGE_PATH" "$AK3/$IMAGE_NAME"
sed -e "s|@DEVICE@|$DEVICE|g" \
    -e "s|@KERNEL_NAME@|$KERNEL_NAME|g" \
    "$PROJECT_DIR/anykernel/anykernel.sh" > "$AK3/anykernel.sh"

STAMP="$(date -u +%Y%m%d-%H%M)"
ZIP_NAME="${KERNEL_NAME}-${DEVICE}-KSU-Next-${STAMP}.zip"
( cd "$AK3" && zip -r9 "$DIST/$ZIP_NAME" . -x '*.git*' >/dev/null )

cp "$IMAGE_PATH" "$DIST/"

log "Готово:"
ls -lh "$DIST"
