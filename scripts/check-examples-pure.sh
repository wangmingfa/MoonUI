#!/usr/bin/env bash
# examples 纯净门（`T403`）：`examples/` 与 `packages/widgets/` 只许用公开 API——
# 只准是 MoonBit 源码（`*.mbt`）与数据/文档，不准夹带 C/ObjC 源文件（*.c / *.m），
# 也不准在 moon.pkg 里声明 `native-stub`。
#
# 为什么需要这一道：README 第一句就把 `examples/` 定位成入口驱动——公开 API
# 不足时补 API，而不是绕过。今天这条成立（实测 examples/ 下没有任何 .c/.m，
# moon.pkg 里也没有 native-stub），但**没有任何门禁保证**，于是谁都能为了赶进度
# 往例子里塞一个 stub.c 而不被任何 CI 拦住。两道既有判据都不覆盖：
# `scripts/detlint.sh` 的 core-platform-leak 只扫 Core，`packages/widgets` 的
# import 门只查依赖方向。这一条守的是 **Backend 永远不能反向决定 MoonUI 的 API**。
#
# 为什么只扫 moon.pkg 的 `native-stub` 而不是全仓库文本：`examples/README.md`
# 与 `examples/lunamusic/DESIGN.md` 里就有这个词的**文字**讨论（解释本仓不用它），
# 全文 grep 会把这两处判成违规。声明只可能长在 moon.pkg 的键里，钉准那一处。
#
# 三平台同值，只读文本不编译：接在 test-local.sh 的 detlint 旁、CI 的 core job
# 的 Ratchet lints 后。
#
# 负控制：往任一 examples/*/moon.pkg 加一行 `"native-stub": [ "stub.c" ],`
# 或 drop 一个 examples/**/*.c，本脚本必须点名该文件并红。

set -eu

cd "$(dirname "$0")/.."

found=0

# `.c` / `.m` 按后缀找，含隐藏目录（find 本身就递归），只例出真实文件。
for d in examples packages/widgets; do
  while IFS= read -r f; do
    echo "✗ ${f}：examples / widgets 里不准出现 C / ObjC 源文件（T403）"
    found=1
  done < <(find "$d" -type f \( -name '*.c' -o -name '*.m' \) -print 2>/dev/null)
done

# `native-stub` 声明只认 moon.pkg 里的键：`"native-stub":`。允许前后有空白、
# 允许不加引号的 JSON5 写法，但必须是键的位置（`^[[:space:]]*"?native-stub"?[[:space:]]*:`）。
for d in examples packages/widgets; do
  while IFS= read -r pkg; do
    if grep -qE '^[[:space:]]*"?native-stub"?[[:space:]]*:' "$pkg"; then
      echo "✗ ${pkg}：moon.pkg 里出现 native-stub 声明（T403）"
      found=1
    fi
  done < <(find "$d" -type f -name 'moon.pkg' -print 2>/dev/null)
done

if [ "$found" -ne 0 ]; then
  echo "examples 纯净门失败：上面这些文件破坏了「只作入口驱动 / 只用公开 API」的定位。"
  exit 1
fi

echo "examples 纯净门通过（examples/ 与 packages/widgets/ 零 .c/.m、零 native-stub 声明）。"
