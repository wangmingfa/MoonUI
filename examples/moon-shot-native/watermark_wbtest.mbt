///|
test "T478 watermark: 默认关、浅灰、档位有默认值" {
  let wm = Watermark::default()
  assert_false(wm.enabled)
  assert_false(wm_active(wm))
  assert_eq(wm.text, "moon-shot")
  assert_eq(wm.color, 0)
  assert_eq(wm.alpha, 96)
  assert_eq(wm.font, 0)
  assert_eq(wm.font_name, "")
  assert_eq(wm.angle, 30)
  assert_eq(wm.size, 24)
  assert_eq(wm.gap, 200)
  assert_eq(wm_color(wm), 0x9AA6B2)
  // 空正文即使开着也不画。
  wm.enabled = true
  wm.text = ""
  assert_false(wm_active(wm))
}

///|
test "T481 watermark: 字体 4 档、名字一一对应、下标轮换" {
  let fonts = wm_fonts()
  let names = wm_font_names()
  assert_eq(fonts.length(), 4)
  assert_eq(names.length(), fonts.length())
  // 档位值就是后端 family（0..3），名字索引一一对应。
  let mut i = 0
  while i < fonts.length() {
    assert_eq(fonts[i], i)
    i = i + 1
  }
  // 面板用下标轮换：0 → 1 → … → 3 → 0；越界先落回 0。
  assert_eq(wm_next_index(0, fonts.length()), 1)
  assert_eq(wm_next_index(3, fonts.length()), 0)
  assert_eq(wm_next_index(9, fonts.length()), 1)
}

///|
test "T480 watermark: 透明度档位、百分比与轮换" {
  let alphas = wm_alphas()
  assert_eq(alphas.length(), 6)
  assert_eq(alphas[0], 64)
  assert_eq(alphas[5], 255)
  // 默认 96 在表里，点一下到 128。
  assert_eq(wm_next(96, alphas), 128)
  assert_eq(wm_next(255, alphas), 64)
  // 百分比四舍五入：64→25、96→38、128→50、255→100；越界收口。
  assert_eq(wm_alpha_percent(64), 25)
  assert_eq(wm_alpha_percent(96), 38)
  assert_eq(wm_alpha_percent(128), 50)
  assert_eq(wm_alpha_percent(255), 100)
  assert_eq(wm_alpha_percent(-1), 0)
  assert_eq(wm_alpha_percent(999), 100)
}

///|
test "T479 watermark: 色板与名字一一对应，下标轮换/越界兜底" {
  let colors = wm_colors()
  let names = wm_color_names()
  assert_eq(colors.length(), 9)
  assert_eq(names.length(), colors.length())
  assert_eq(colors[0], 0x9AA6B2)
  // 轮换：0 → 1 → … → 8 → 0。
  assert_eq(wm_next_index(0, colors.length()), 1)
  assert_eq(wm_next_index(7, colors.length()), 8)
  assert_eq(wm_next_index(8, colors.length()), 0)
  // 越界（手改设置文件）先落回 0 再走下一档。
  assert_eq(wm_next_index(-1, colors.length()), 1)
  assert_eq(wm_next_index(99, colors.length()), 1)
  assert_eq(wm_next_index(0, 0), 0)
  // 取色：越界落回默认浅灰。
  let wm = Watermark::default()
  wm.color = 3
  assert_eq(wm_color(wm), colors[3])
  wm.color = -1
  assert_eq(wm_color(wm), 0x9AA6B2)
  wm.color = 99
  assert_eq(wm_color(wm), 0x9AA6B2)
}

///|
test "T478 watermark: 档位轮换与回绕；未知值落到第一档" {
  // 角度 8 档（`T483`）：-45/-30/0/15/30/45/60/90。
  assert_eq(wm_angles().length(), 8)
  assert_eq(wm_angles()[0], -45)
  assert_eq(wm_angles()[7], 90)
  assert_eq(wm_next(0, wm_angles()), 15)
  assert_eq(wm_next(60, wm_angles()), 90)
  assert_eq(wm_next(90, wm_angles()), -45)
  assert_eq(wm_next(18, wm_sizes()), 24)
  assert_eq(wm_next(48, wm_sizes()), 18)
  // 间距 6 档（`T482`）：100/140/200/280/360/480，280 的下一档是 360。
  assert_eq(wm_gaps().length(), 6)
  assert_eq(wm_gaps()[0], 100)
  assert_eq(wm_gaps()[5], 480)
  assert_eq(wm_next(280, wm_gaps()), 360)
  assert_eq(wm_next(480, wm_gaps()), 100)
  // 不在表里的值：下一次点到第一档（一定有变化）。
  assert_eq(wm_next(77, wm_angles()), -45)
  assert_eq(wm_next(1, ([] : Array[Int32])), 1)
}

///|
test "T478 watermark: 平铺覆盖四角、奇数行错开半格" {
  let pts = watermark_centers(400.0, 300.0, 100)
  assert_true(pts.length() > 0)
  // 四边各多铺一格：中心点必须越过 [-gap, w+gap] × [-gap, h+gap]。
  let mut minx = 1.0e9
  let mut maxx = -1.0e9
  let mut miny = 1.0e9
  let mut maxy = -1.0e9
  for (x, y) in pts {
    if x < minx {
      minx = x
    }
    if x > maxx {
      maxx = x
    }
    if y < miny {
      miny = y
    }
    if y > maxy {
      maxy = y
    }
  }
  assert_true(minx <= 0.0)
  assert_true(maxx >= 400.0)
  assert_true(miny <= 0.0)
  assert_true(maxy >= 300.0)
  // 第一行（y = -100）是奇数行，错开半格，起始 x 是 -50；第二行（y = 0）
  // 落在偶数列上，起始 x 是 -100。
  assert_eq(pts[0], (-50.0, -100.0))
  let mut row_start : (Double, Double)? = None
  for (x, y) in pts {
    if y == 0.0 {
      row_start = Some((x, y))
      break
    }
  }
  match row_start {
    Some((x, _)) => assert_eq(x, -100.0)
    None => fail("应当有 y=0 这一行")
  }
}

///|
test "T478 watermark: 间距有下限（40），不会铺出无限点" {
  let pts = watermark_centers(200.0, 200.0, 1)
  // step 兜到 40：偶行 x 是 -40…240 共 8 个，奇行错开 20 后是 -20…220 共 7 个；
  // y 从 -40 到 240 共 8 行（4 偶 + 4 奇），合计 4×8 + 4×7 = 60。
  assert_eq(pts.length(), 60)
}

///|
test "T481 watermark: 面板 8 行、行距 36、命中与页外" {
  let cells = watermark_layout(1000.0, 800.0)
  assert_eq(cells.length(), 8)
  let (x0, y0, w0, h0) = cells[0]
  assert_eq(h0, 36.0)
  let mut i = 1
  while i < cells.length() {
    let (xi, yi, wi, hi) = cells[i]
    assert_eq(xi, x0)
    assert_eq(wi, w0)
    assert_eq(hi, h0)
    let (_, yp, _, _) = cells[i - 1]
    assert_eq(yi, yp + 36.0)
    i = i + 1
  }
  // 卡水平居中。
  assert_eq(x0, 1000.0 - (x0 + w0))
  // 命中每一行中点；页外 None。
  let mut j = 0
  while j < cells.length() {
    let (cx, cy, cw, ch) = cells[j]
    assert_eq(
      watermark_hit(1000.0, 800.0, cx + cw / 2.0, cy + ch / 2.0),
      Some(j),
    )
    j = j + 1
  }
  assert_eq(watermark_hit(1000.0, 800.0, 2.0, 2.0), None)
  let _ = y0
}

///|
test "T478 watermark: 窗口再小也有可点的卡（最小 320 宽）" {
  let cells = watermark_layout(360.0, 300.0)
  assert_eq(cells.length(), 8)
  let (_, _, w0, _) = cells[0]
  assert_eq(w0, 320.0 - 16.0)
}
