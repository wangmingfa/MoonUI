#!/usr/bin/env bash
# 门禁跑分口径（T404）：把 OK / SKIP / FAIL 三态与通过数下限落成可执行账本。
#
# 被 scripts/test-local.sh source 后使用：
#   gate_score_init
#   gate_score_expect <列名> <通过数下限>   # 下限 0 = 允许 SKIP；>0 = 必需列
#   gate_run <列名> <命令...>
#   gate_score_finish                       # 缺列 / FAIL / 总通过数不足即 rc=1
#
# 三态判定：
#   OK   —— 命令 rc=0，且不是 SKIP / 空跑；通过数从输出里的 pass= / passed: / PASS 行读，
#           没有可解析计数时记 1（命令本身确实执行过）。
#   SKIP —— 输出点名了 `SKIP ≠ PASS` / `[x] SKIP：...` / `（跳过...）`；单独计数，
#           通过数记 0，绝不并进 OK/PASS。
#   FAIL —— 命令 rc≠0，或声称一组却 `pass=0 fail=0` / `passed: 0` / `Total tests: 0`，
#           或必需列被 SKIP 顶替，或实测通过数低于该列下限。
#
# gate_score_finish 还会核对期望列：某列调用点被整段短路/注释掉时没有记录，
# 直接 FAIL——这正是 T404 要的负控制（不能“少跑一列还全绿”）。

set -eu

gate_score_init() {
  GATE_SCORE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/moonui-gate-score.XXXXXX")"
  GATE_SCORE_TSV="$GATE_SCORE_DIR/result.tsv"
  GATE_SCORE_EXPECT="$GATE_SCORE_DIR/expect.tsv"
  : > "$GATE_SCORE_TSV"
  : > "$GATE_SCORE_EXPECT"
  GATE_MIN_PASS="${GATE_MIN_PASS:-12}"
  trap gate_score_cleanup EXIT
}

gate_score_cleanup() {
  if [ -n "${GATE_SCORE_DIR:-}" ] && [ -d "$GATE_SCORE_DIR" ]; then
    rm -rf -- "$GATE_SCORE_DIR"
  fi
}

gate_score_key() {
  printf '%s' "$1" | tr -cd 'A-Za-z0-9_.-'
}

gate_score_expect() {
  local key
  key=$(gate_score_key "$1")
  printf '%s\t%s\n' "$key" "$2" >> "$GATE_SCORE_EXPECT"
}

gate_score_min_for() {
  local key line
  key=$(gate_score_key "$1")
  line=$(grep -F "$key"$'\t' "$GATE_SCORE_EXPECT" 2>/dev/null | head -1 || true)
  if [ -z "$line" ]; then
    printf '1\n'
  else
    printf '%s\n' "${line#*$'\t'}"
  fi
}

gate_score_passes() {
  local out="$1"
  if grep -Eq 'passed: [0-9]+, failed: [0-9]+' "$out"; then
    grep -Eo 'passed: [0-9]+' "$out" | tail -1 | grep -Eo '[0-9]+'
  elif grep -Eq '\[[^]]+\] pass=[0-9]+ fail=[0-9]+' "$out"; then
    grep -Eo 'pass=[0-9]+ fail=' "$out" | tail -1 | grep -Eo '[0-9]+'
  elif grep -q '^PASS ' "$out"; then
    grep -c '^PASS ' "$out" || true
  else
    printf '1\n'
  fi
}

gate_score_skip_note() {
  local out="$1"
  grep -m1 -E '(\[[^]]+\] SKIP：|SKIP ≠ PASS|^（跳过)' "$out" 2>/dev/null | tr '\t' ' ' || true
}

gate_run() {
  local col="$1"
  shift
  local key out rc state passes min note
  key=$(gate_score_key "$col")
  out="$GATE_SCORE_DIR/$key.log"
  min=$(gate_score_min_for "$key")

  printf '=== [%s] %s ===\n' "$key" "$*"
  if "$@" > "$out" 2>&1; then
    rc=0
  else
    rc=$?
  fi
  cat "$out"

  state=OK
  passes=$(gate_score_passes "$out")
  note='-'
  if [ "$rc" -ne 0 ]; then
    state=FAIL
    passes=0
    note="rc=${rc}"
  elif grep -Eq '(pass=0 fail=0|passed: 0, failed: 0|Total tests: 0)' "$out"; then
    state=FAIL
    passes=0
    note='声称了一组判据却一条没跑'
  else
    note_skip=$(gate_score_skip_note "$out")
    if [ -n "$note_skip" ]; then
      state=SKIP
      passes=0
      note="$note_skip"
    fi
  fi

  if [ "$state" = OK ] && [ "$passes" -lt "$min" ]; then
    state=FAIL
    note="通过数 ${passes} < 该列下限 ${min}"
  fi
  if [ "$state" = SKIP ] && [ "$min" -gt 0 ]; then
    state=FAIL
    note="SKIP 不许顶替必需列（下限 ${min}）"
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$state" "$key" "$passes" "$min" "$note" >> "$GATE_SCORE_TSV"
  [ "$state" != FAIL ]
}

gate_score_finish() {
  local fail=0 ok=0 skip=0 total=0 missing=0
  local col min state passes note found

  echo '=== 门禁跑分（T404：OK / SKIP / FAIL + 通过数下限）==='
  while IFS=$'\t' read -r col min; do
    [ -n "$col" ] || continue
    found=0
    while IFS=$'\t' read -r state _key passes _min note; do
      if [ "$_key" = "$col" ]; then
        found=1
        case "$state" in
          OK) ok=$((ok + 1)); total=$((total + passes)) ;;
          SKIP) skip=$((skip + 1)) ;;
          FAIL) fail=$((fail + 1)) ;;
        esac
        printf '  %-28s %-5s pass=%-5s min=%-3s %s\n' "$col" "$state" "$passes" "$min" "$note"
        break
      fi
    done < "$GATE_SCORE_TSV"
    if [ "$found" -eq 0 ]; then
      printf '  %-28s %-5s %s\n' "$col" FAIL '期望列没有记录（调用点被短路/漏跑）'
      fail=$((fail + 1))
      missing=$((missing + 1))
    fi
  done < "$GATE_SCORE_EXPECT"

  echo "  合计：OK=${ok} SKIP=${skip} FAIL=${fail}（缺列=${missing}）PASS=${total}，总下限=${GATE_MIN_PASS}"
  if [ "$fail" -ne 0 ]; then
    echo '门禁跑分 FAIL：三态里有 FAIL 或期望列缺记录。'
    return 1
  fi
  if [ "$total" -lt "$GATE_MIN_PASS" ]; then
    echo "门禁跑分 FAIL：通过数 ${total} 低于下限 ${GATE_MIN_PASS}（SKIP 不计数）。"
    return 1
  fi
  echo '门禁跑分 OK：三态分清，通过数达下限。'
}
