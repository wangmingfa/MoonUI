///|
/// 主设置页（`T469`）判据：布局 / 命中 / 启动页判定。全是纯计算，不需要真窗。

///|
test "T491 main page: 8 行设置 + 开始截图按钮，行宽一致且同列" {
  let l = main_window_layout(700.0, 640.0)
  assert_eq(l.rows.length(), 8)
  let (x0, _, w0, h0) = l.rows[0]
  assert_eq(h0, 44.0)
  let mut i = 1
  while i < l.rows.length() {
    let (xi, yi, wi, hi) = l.rows[i]
    assert_eq(xi, x0)
    assert_eq(wi, w0)
    assert_eq(hi, h0)
    let (_, yp, _, _) = l.rows[i - 1]
    assert_eq(yi, yp + 44.0)
    i = i + 1
  }
  let (sx, sy, sw, _) = l.start
  assert_eq(sx, x0)
  assert_eq(sw, w0)
  // 按钮在最后一行之下，不重叠。
  let (_, ly, _, lh) = l.rows[7]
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
  // 第 5 行是录制格式（`T464`），命中也落在 Row(4)；第 6 行是全局截屏快捷键
  // （`T492`），落在 Row(5)。
  let (fx, fy, fw, fh) = l.rows[4]
  assert_eq(main_window_hit(700.0, 640.0, fx + fw / 2.0, fy + fh / 2.0), Row(4))
  let (hx, hy, hw, hh) = l.rows[5]
  assert_eq(main_window_hit(700.0, 640.0, hx + hw / 2.0, hy + hh / 2.0), Row(5))
  // 第 7 / 8 行是「截图包含鼠标」「录屏包含鼠标」（`T491`）。
  let (cx6, cy6, cw6, ch6) = l.rows[6]
  assert_eq(
    main_window_hit(700.0, 640.0, cx6 + cw6 / 2.0, cy6 + ch6 / 2.0),
    Row(6),
  )
  let (cx7, cy7, cw7, ch7) = l.rows[7]
  assert_eq(
    main_window_hit(700.0, 640.0, cx7 + cw7 / 2.0, cy7 + ch7 / 2.0),
    Row(7),
  )
  // 左右分段开关：左格 MP4、右格 GIF，命中直接给 Format。
  let (ax, ay, aw, ah) = l.formats[0]
  assert_eq(
    main_window_hit(700.0, 640.0, ax + aw / 2.0, ay + ah / 2.0),
    Format(0),
  )
  let (bx, by, bw, bh) = l.formats[1]
  assert_eq(
    main_window_hit(700.0, 640.0, bx + bw / 2.0, by + bh / 2.0),
    Format(1),
  )
}

///|
test "T469 main page: 窄窗仍完整排得下（卡宽有下限、行不越界）" {
  let l = main_window_layout(320.0, 480.0)
  let (x0, y0, w0, h0) = l.rows[0]
  assert_true(x0 >= 0.0)
  assert_true(x0 + w0 <= 320.0)
  assert_true(y0 >= 0.0)
  let (_, ly, _, lh) = l.rows[7]
  assert_true(ly + lh <= 480.0)
  assert_eq(h0, 44.0)
}

///|
test "T491 main page: 放不下时按 scroll_y 上移，滚动行程有上限" {
  // 556 的内容高，420 的窗：行程 136。
  assert_eq(main_window_max_scroll(420.0), 136.0)
  assert_eq(main_window_max_scroll(900.0), 0.0)
  let l0 = main_window_layout(700.0, 420.0)
  let l1 = main_window_layout(700.0, 420.0, scroll_y=100.0)
  let (_, y0, _, _) = l0.rows[0]
  let (_, y1, _, _) = l1.rows[0]
  assert_eq(y0, 96.0)
  assert_eq(y1, -4.0)
  // 超出上限的 scroll 被夹回 136：首行 96 - 136 = -40。
  let l2 = main_window_layout(700.0, 420.0, scroll_y=999.0)
  let (_, y2, _, _) = l2.rows[0]
  assert_eq(y2, -40.0)
  // 命中用同一套坐标：滚到 100 后，Row(7) 的中心仍能命中 Row(7)。
  let (rx, ry, rw, rh) = l1.rows[7]
  assert_eq(
    main_window_hit(700.0, 420.0, rx + rw / 2.0, ry + rh / 2.0, scroll_y=100.0),
    Row(7),
  )
  // 窗口放得下时忽略 scroll（从小拖大不留空白）。
  let l3 = main_window_layout(700.0, 900.0, scroll_y=100.0)
  let (_, y3, _, _) = l3.rows[0]
  assert_true(y3 > 96.0)
}

///|
test "T491 main page: 滚动条抓取区与拖动映射" {
  // 420 高的窗：右侧 16pt 是抓取区，靠左不吃。
  assert_true(main_scroll_hit(700.0, 420.0, 690.0, 200.0))
  assert_false(main_scroll_hit(700.0, 420.0, 670.0, 200.0))
  // 一屏放得下时整条右边缘不拦点击。
  assert_false(main_scroll_hit(700.0, 900.0, 690.0, 200.0))
  // 拖到轨道顶 = 0，拖到底 = 最大行程；两端都夹住。
  assert_eq(main_scroll_from_y(420.0, 0.0), 0.0)
  assert_eq(main_scroll_from_y(420.0, 12.0), 0.0)
  assert_eq(main_scroll_from_y(420.0, 420.0), 136.0)
  // 滑块画的位置与拖动读的是同一份几何：顶时贴着轨道顶，底时不出轨道。
  match main_scroll_thumb(700.0, 420.0, 0.0) {
    Some((x, y, w, h)) => {
      assert_eq(x, 690.0)
      assert_eq(y, 12.0)
      assert_eq(w, 4.0)
      assert_true(h >= 32.0)
    }
    None => fail("可滚时应当有滑块")
  }
  match main_scroll_thumb(700.0, 420.0, 136.0) {
    Some((_, y, _, h)) => assert_true(y + h <= 420.0 - 12.0 + 0.01)
    None => fail("可滚时应当有滑块")
  }
  match main_scroll_thumb(700.0, 900.0, 0.0) {
    None => ()
    Some(_) => fail("一屏放得下时不该有滑块")
  }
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
