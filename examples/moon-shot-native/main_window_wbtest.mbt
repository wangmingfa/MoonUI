///|
/// 主设置页（`T469`）判据：布局 / 命中 / 启动页判定。全是纯计算，不需要真窗。

///|
test "T469 main page: 4 行设置 + 开始截图按钮，行宽一致且同列" {
  let l = main_window_layout(700.0, 640.0)
  assert_eq(l.rows.length(), 4)
  let (x0, _, w0, h0) = l.rows[0]
  assert_eq(h0, 46.0)
  let mut i = 1
  while i < l.rows.length() {
    let (xi, yi, wi, hi) = l.rows[i]
    assert_eq(xi, x0)
    assert_eq(wi, w0)
    assert_eq(hi, h0)
    let (_, yp, _, _) = l.rows[i - 1]
    assert_eq(yi, yp + 46.0)
    i = i + 1
  }
  let (sx, sy, sw, _) = l.start
  assert_eq(sx, x0)
  assert_eq(sw, w0)
  // 按钮在最后一行之下，不重叠。
  let (_, ly, _, lh) = l.rows[3]
  assert_true(sy >= ly + lh)
}

///|
test "T469 main page: 命中行 / 开始截图 / 空白" {
  let l = main_window_layout(700.0, 640.0)
  let (rx, ry, rw, rh) = l.rows[2]
  assert_eq(main_window_hit(700.0, 640.0, rx + rw / 2.0, ry + rh / 2.0), Row(2))
  let (sx, sy, sw, sh) = l.start
  assert_eq(
    main_window_hit(700.0, 640.0, sx + sw / 2.0, sy + sh / 2.0),
    StartShot,
  )
  assert_eq(main_window_hit(700.0, 640.0, 2.0, 2.0), Miss)
}

///|
test "T469 main page: 窄窗仍完整排得下（卡宽有下限、行不越界）" {
  let l = main_window_layout(320.0, 480.0)
  let (x0, y0, w0, h0) = l.rows[0]
  assert_true(x0 >= 0.0)
  assert_true(x0 + w0 <= 320.0)
  assert_true(y0 >= 0.0)
  let (_, ly, _, lh) = l.rows[3]
  assert_true(ly + lh <= 480.0)
  assert_eq(h0, 46.0)
}

///|
test "T469 main page: 启动页判定（默认主页面，探针直接进截图页，显式覆盖）" {
  assert_true(start_mode(false, None) is MainPage)
  assert_true(start_mode(true, None) is ShotPage)
  assert_true(start_mode(false, Some("capture")) is ShotPage)
  assert_true(start_mode(true, Some("main")) is MainPage)
  // 认不出的值按"没写"处理。
  assert_true(start_mode(false, Some("nonsense")) is MainPage)
  assert_true(start_mode(true, Some("nonsense")) is ShotPage)
}
