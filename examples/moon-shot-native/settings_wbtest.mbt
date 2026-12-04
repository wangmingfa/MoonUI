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
    shot_cursor: true,
    rec_cursor: false,
    hotkey: "cmd+shift+4",
    keys: [],
    wm: Watermark::default(),
  }
  let b = Settings::parse(a.to_text(), Settings::default())
  assert_eq(b.save_dir, "/tmp/x")
  assert_eq(b.color, 3)
  assert_eq(b.width, 2)
  assert_true(b.theme is Light)
  // 截图 / 录屏是否带鼠标（`T491`）跟着往返；默认截图不带、录屏带。
  assert_true(b.shot_cursor)
  assert_false(b.rec_cursor)
  assert_false(Settings::default().shot_cursor)
  assert_true(Settings::default().rec_cursor)
  // 全局截屏热键（`T492`）跟着往返；默认是空（不注册）。
  assert_eq(b.hotkey, "cmd+shift+4")
  assert_eq(Settings::default().hotkey, "")
}

///|
test "T442 settings: 布局 7 行、行宽一致、居中" {
  let cells = settings_layout(1000.0, 800.0)
  assert_eq(cells.length(), 7)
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
    shot_cursor: false,
    rec_cursor: true,
    hotkey: "",
    keys: [],
    wm: Watermark::default(),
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
  // 快捷键行（`T465`）与水印行（`T478`）都是入口，不在轮换里。
  assert_eq(settings_cycle(base, 5, 8, 4), None)
  assert_eq(settings_cycle(base, 6, 8, 4), None)
  assert_eq(settings_cycle(base, 9, 8, 4), None)
}

///|
test "T465 settings: key.* 覆盖项解析与写回" {
  let s = Settings::parse(
    "color=1\nkey.rect=q\nkey.undo=cmd+u\nkey.bogus=x\n",
    Settings::default(),
  )
  assert_eq(s.keys.length(), 3)
  assert_eq(s.keys[0], ("rect", "q"))
  assert_eq(s.keys[1], ("undo", "cmd+u"))
  let text = s.to_text()
  assert_eq(
    text, "# moon-shot 设置（T442）：逐行 key=value\nsave_dir=\ncolor=1\nwidth=1\ntheme=dark\nrec_format=mp4\nshot_cursor=off\nrec_cursor=on\nhotkey=\nwatermark=off\nwatermark_text=moon-shot\nwatermark_color=0\nwatermark_alpha=96\nwatermark_font=0\nwatermark_font_name=\nwatermark_angle=30\nwatermark_size=24\nwatermark_gap=200\nkey.rect=q\nkey.undo=cmd+u\nkey.bogus=x\n",
  )
  // 往返：覆盖项原样回来。
  let b = Settings::parse(text, Settings::default())
  assert_eq(b.keys.length(), 3)
  assert_eq(b.keys[0], ("rect", "q"))
  // 空设置不写 key 行。
  assert_eq(
    Settings::default().to_text(),
    "# moon-shot 设置（T442）：逐行 key=value\nsave_dir=\ncolor=0\nwidth=1\ntheme=dark\nrec_format=mp4\nshot_cursor=off\nrec_cursor=on\nhotkey=\nwatermark=off\nwatermark_text=moon-shot\nwatermark_color=0\nwatermark_alpha=96\nwatermark_font=0\nwatermark_font_name=\nwatermark_angle=30\nwatermark_size=24\nwatermark_gap=200\n",
  )
}

///|
test "T478 settings: 水印字段解析与写回" {
  let s = Settings::parse(
    "watermark=on\nwatermark_text=internal\nwatermark_color=4\nwatermark_alpha=160\nwatermark_font=2\nwatermark_font_name=Inter\nwatermark_angle=45\nwatermark_size=32\nwatermark_gap=280\n",
    Settings::default(),
  )
  assert_true(s.wm.enabled)
  assert_eq(s.wm.text, "internal")
  assert_eq(s.wm.color, 4)
  assert_eq(s.wm.alpha, 160)
  assert_eq(s.wm.font, 2)
  assert_eq(s.wm.font_name, "Inter")
  assert_eq(s.wm.angle, 45)
  assert_eq(s.wm.size, 32)
  assert_eq(s.wm.gap, 280)
  // 写回再读：八个字段（颜色 `T479` / 透明度 `T480` / 字体 `T481`）都回来了。
  let b = Settings::parse(s.to_text(), Settings::default())
  assert_true(b.wm.enabled)
  assert_eq(b.wm.text, "internal")
  assert_eq(b.wm.color, 4)
  assert_eq(b.wm.alpha, 160)
  assert_eq(b.wm.font, 2)
  assert_eq(b.wm.font_name, "Inter")
  assert_eq(b.wm.angle, 45)
  assert_eq(b.wm.size, 32)
  assert_eq(b.wm.gap, 280)
  // 开关认 1/true，也认 0/false 关。
  assert_false(Settings::parse("watermark=0\n", Settings::default()).wm.enabled)
  assert_false(
    Settings::parse("watermark=false\n", Settings::default()).wm.enabled,
  )
  assert_true(
    Settings::parse("watermark=true\n", Settings::default()).wm.enabled,
  )
  assert_true(Settings::parse("watermark=1\n", Settings::default()).wm.enabled)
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
