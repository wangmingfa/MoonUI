#!/usr/bin/env bash
# T404 判据：`gate-score.sh` 的三态分账、缺列 FAIL、空跑 FAIL。
# 每格都在独立账本里跑，互不污染；作为 test-local.sh 的一列被调用。

set -eu

source scripts/gate-score.sh

reset_score() {
  gate_score_cleanup 2>/dev/null || true
  gate_score_init
  GATE_MIN_PASS=1
}

# ① 正控制：OK 与 SKIP 分开计数，SKIP 不并进 PASS。
reset_score
gate_score_expect ok_col 1
gate_score_expect skip_col 0
gate_run ok_col bash -c 'echo PASS fake' >/dev/null
gate_run skip_col bash -c 'echo "[fake] SKIP：模拟缺工具"; echo "[fake] SKIP ≠ PASS：这次没跑"' >/dev/null
if ! gate_score_finish >/dev/null; then
  echo 'gate-score-test FAIL：正控制没把 OK/SKIP 分开' >&2
  exit 1
fi
echo 'PASS gate-score-test：OK/SKIP 分账'

# ② 负控制：期望列的调用点没留下记录（被短路/漏跑）必须 FAIL。
reset_score
gate_score_expect ok_col 1
gate_score_expect missing_col 1
gate_run ok_col bash -c 'echo PASS fake' >/dev/null
if gate_score_finish >/dev/null; then
  echo 'gate-score-test FAIL：缺列被读成绿' >&2
  exit 1
fi
echo 'PASS gate-score-test：缺列 FAIL'

# ③ 负控制：声称一组却一条没跑（pass=0 fail=0）必须 FAIL。
reset_score
gate_score_expect zero_col 1
gate_run zero_col bash -c 'echo "[fake] pass=0 fail=0"' >/dev/null || true
if gate_score_finish >/dev/null; then
  echo 'gate-score-test FAIL：空跑一组被读成绿' >&2
  exit 1
fi
echo 'PASS gate-score-test：空跑 FAIL'
