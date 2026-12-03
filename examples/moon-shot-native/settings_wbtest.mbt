///|
/// 设置模块（`T442`）判据：解析 / 序列化 / 布局 / 轮换。
///
/// 这几条都是纯计算，不需要真窗，所以按普通 `moon test` 跑（与 `geom_wbtest`
/// 同一批）。真机上"点了写盘"由 `MOON_SHOT_DEMO_SETTINGS_CLICK` 取证。

///|
test "T442 settings: 空文本 = 默认值" {
  let s = Settings::parse("", Settings::default())
  assert_eq(s.save_dir, "")
  assert_eq(s.color, 0)
  assert_eq(s.width, 1)
  assert_true(s.theme is Dark)
}

///|
test "T442 settings: 逐行 key=value 全读到" {
  let s = Settings::parse(
    "# 注释\nsave_dir=/tmp/shots\ncolor=4\nwidth=2\ntheme=light\n",
    Settings::default(),
  )
  assert_eq(s.save_dir, "/tmp/shots")
  assert_eq(s.color, 4)
  assert_eq(s.width, 2)
  assert_true(s.theme is Light)
}

///|
test "T442 settings: 坏值 / 未知键 / 无等号行不影响其它项" {
  let s = Settings::parse(
    "color=abc\nwidth=\nfoo=bar\n这行没有等号\ntheme=light\n",
    Settings::default(),
  )
  // 解析失败保留默认；未知键与无等号行整条忽略。
  assert_eq(s.color, 0)
  assert_eq(s.width, 1)
  assert_true(s.theme is Light)
}

///|
test "T442 settings: 值里允许再有等号（路径/URL）" {
  let s = Settings::parse("save_dir=/tmp/a=b/c\n", Settings::default())
  assert_eq(s.save_dir, "/tmp/a=b/c")
}

///|
test "T442 settings: 序列化再解析往返" {
  let a = Settings::{
    save_dir: "/tmp/x",
    color: 3,
    width: 2,
    theme: Light,
    rec_format: "mp4",
  }
  let b = Settings::parse(a.to_text(), Settings::default())
  assert_eq(b.save_dir, "/tmp/x")
  assert_eq(b.color, 3)
  assert_eq(b.width, 2)
  assert_true(b.theme is Light)
}

///|
test "T442 settings: 布局 5 行、行宽一致、居中" {
  let cells = settings_layout(1000.0, 800.0)
  assert_eq(cells.length(), 5)
  let (x0, _, w0, _) = cells[0]
  let mut i = 1
  while i < cells.length() {
    let (xi, yi, wi, hi) = cells[i]
    assert_eq(wi, w0)
    assert_eq(hi, 44.0)
    assert_eq(xi, x0)
    // 行距 44，紧挨着排。
    let (_, yp, _, _) = cells[i - 1]
    assert_eq(yi, yp + 44.0)
    i = i + 1
  }
  // 卡在水平方向居中：左右留白相等。
  let left = x0
  let right = 1000.0 - (x0 + w0)
  assert_eq(left, right)
}

///|
test "T442 settings: 命中行；面板外为 None" {
  let cells = settings_layout(1000.0, 800.0)
  let (cx, cy, cw, ch) = cells[2]
  let mid_x = cx + cw / 2.0
  let mid_y = cy + ch / 2.0
  assert_eq(settings_hit(1000.0, 800.0, mid_x, mid_y), Some(2))
  assert_eq(settings_hit(1000.0, 800.0, 4.0, 4.0), None)
}

///|
test "T442 settings: 轮换取模/翻主题/目录行不轮换" {
  let base = Settings::{
    save_dir: "",
    color: 2,
    width: 1,
    theme: Dark,
    rec_format: "mp4",
  }
  // 颜色 8 档：2 → 3。fmt 随行携带的是轮换后的新值（mp4 → gif）。
  match settings_cycle(base, 1, 8, 4) {
    Some((c, w, t, fmt)) => {
      assert_eq(c, 3)
      assert_eq(w, 1)
      assert_true(t is Dark)
      assert_eq(fmt, "gif")
    }
    None => fail("行 1 应当可轮换")
  }
  // 末档回绕到 0。
  match settings_cycle(base, 1, 3, 4) {
    Some((c, _, _, _)) => assert_eq(c, 0)
    None => fail("行 1 应当可轮换")
  }
  // 线宽 4 档：1 → 2。
  match settings_cycle(base, 2, 8, 4) {
    Some((_, w, _, _)) => assert_eq(w, 2)
    None => fail("行 2 应当可轮换")
  }
  // 主题翻转。
  match settings_cycle(base, 3, 8, 4) {
    Some((_, _, t, _)) => assert_true(t is Light)
    None => fail("行 3 应当可轮换")
  }
  // 录制格式：mp4 → gif。
  match settings_cycle(base, 4, 8, 4) {
    Some((_, _, _, fmt)) => assert_eq(fmt, "gif")
    None => fail("行 4 应当可轮换")
  }
  // 目录行不轮换。
  assert_eq(settings_cycle(base, 0, 8, 4), None)
  assert_eq(settings_cycle(base, 9, 8, 4), None)
}

///|
test "T442 settings: 越界下标不越界（n 为 0 时按 1 兜底）" {
  let base = Settings::default()
  match settings_cycle(base, 1, 0, 0) {
    Some((c, w, _, _)) => {
      // n=0 时取模按 1 兜底：`(0+1) % 1 == 0`；线宽这一行不动。
      assert_eq(c, 0)
      assert_eq(w, 1)
    }
    None => fail("n=0 也应当返回 0 而不是除零/负数")
  }
}
