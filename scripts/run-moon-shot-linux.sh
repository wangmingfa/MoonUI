#!/usr/bin/env bash
# MoonUI · Linux · 带 host app id 启动 moon-shot native
#
# 为什么需要这个脚本：KDE 的 xdg-desktop-portal 1.22 从 systemd app scope +
# 对应 .desktop 推导 host app id。终端直跑没有 app id，GlobalShortcuts 的
# CreateSession 会回 NotAllowed "An app id is required"，moon-shot 的全局热键
# 只能拿到 -3（这是 portal 的宿主身份规则，不是解析/绑定 bug）。
#
# 本脚本临时装一个 moonshot.desktop，并用
#   systemd-run --user --scope --unit=app-moonshot-<rand>
# 把进程放进 app scope，让 portal 能识别；退出时删掉临时 .desktop
#（已有同名文件会备份后还原）。
#
# 用法：
#   scripts/run-moon-shot-linux.sh              # exe 不存在时自动 moon build
#   scripts/run-moon-shot-linux.sh --build      # 强制先构建
#   scripts/run-moon-shot-linux.sh --dry-run    # 只打印启动命令并清理临时文件
#   MOON_SHOT_HOTKEY_PROBE=1 scripts/run-moon-shot-linux.sh   # 透传取证开关
#
# 首次启动 portal 会弹全局快捷键授权框；同意后按设置里的键才会触发。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$script_dir/.." && pwd)"
exe="$root/_build/native/debug/build/examples/moon-shot-native/moon-shot-native.exe"
desktop_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
desktop_file="$desktop_dir/moonshot.desktop"
backup_dir=""
backup_file=""
unit="app-moonshot-$RANDOM"

usage() {
  cat <<'EOF'
用法: scripts/run-moon-shot-linux.sh [--build] [--dry-run]

  --build   先跑 moon build examples/moon-shot-native
  --dry-run 只打印启动命令并清理临时 .desktop，不真启动
  -h/--help 显示本帮助

说明: KDE 的 GlobalShortcuts portal 要求 host app id。本脚本临时装
moonshot.desktop 并用 systemd app scope 启动，让 portal 能识别；退出时
清理临时文件。首次使用会弹授权对话框。
EOF
}

build=0
dry_run=0
for arg in "$@"; do
  case "$arg" in
    --build)
      build=1
      ;;
    --dry-run)
      dry_run=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "未知参数: $arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if ! command -v systemd-run >/dev/null 2>&1; then
  echo "需要 systemd-run（systemd 用户会话）；当前环境没有。" >&2
  exit 1
fi

if [[ "$build" == 1 || ! -x "$exe" ]]; then
  if ! command -v moon >/dev/null 2>&1; then
    echo "需要 moon（MoonBit 构建器）来构建；当前 PATH 里没有。" >&2
    exit 1
  fi
  (cd "$root" && moon build examples/moon-shot-native)
fi
if [[ ! -x "$exe" ]]; then
  echo "找不到可执行文件: $exe" >&2
  exit 1
fi

mkdir -p "$desktop_dir"
backup_dir="$(mktemp -d "${TMPDIR:-/tmp}/moon-shot-launch.XXXXXX")"
if [[ -f "$desktop_file" ]]; then
  backup_file="$backup_dir/moonshot.desktop"
  cp -p "$desktop_file" "$backup_file"
fi

cleanup() {
  if [[ -n "$backup_file" && -f "$backup_file" ]]; then
    mv -f "$backup_file" "$desktop_file"
  else
    rm -f "$desktop_file"
  fi
  if [[ -n "$backup_dir" ]]; then
    rm -rf "$backup_dir"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cat > "$desktop_file" <<EOF
[Desktop Entry]
Type=Application
Name=Moon Shot
Comment=Temporary app identity for xdg-desktop-portal GlobalShortcuts
Exec="$exe"
StartupWMClass=moonshot
NoDisplay=true
EOF

env_args=()
for var in WAYLAND_DISPLAY DISPLAY DBUS_SESSION_BUS_ADDRESS XDG_RUNTIME_DIR \
           XDG_CURRENT_DESKTOP XDG_SESSION_TYPE GDK_BACKEND \
           XDG_DATA_HOME XDG_DATA_DIRS MOON_SHOT_HOTKEY_PROBE; do
  if [[ -n "${!var:-}" ]]; then
    env_args+=(--setenv="$var=${!var}")
  fi
done

echo "[moon-shot] app id=moonshot scope=$unit"
echo "[moon-shot] portal 首次会弹全局快捷键授权框；同意后按设置里的键才触发。"
if [[ "$dry_run" == 1 ]]; then
  printf '[moon-shot] dry-run: systemd-run --user --scope --unit=%s' "$unit"
  printf ' %q' "${env_args[@]}"
  printf ' -- sh -c %q sh %q %q\n' 'cd "$1" && exec "$2"' "$root" "$exe"
  exit 0
fi
systemd-run --user --scope --unit="$unit" --quiet "${env_args[@]}" -- \
  sh -c 'cd "$1" && exec "$2"' sh "$root" "$exe"
