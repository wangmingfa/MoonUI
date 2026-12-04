///|
/// `pin_edit.mbt` 的判据（`T462`）。与 `pin_wbtest.mbt` 同一套写法：每条都能被
/// 一次语义改动打红，注释写"咬的是什么"。`pin_near` 复用同包里的那一个。

///|
/// 工具栏：布局与命中同源、23 格两行、首格是「移动」、末格是「关闭」。
///
/// 咬的是"画一份坐标、判另一份坐标"——这类界面最经典的错位来源：画在第 3 格、
/// 点在第 2 格，用户只会觉得"点不准"。也咬动作顺序：工具段必须完整来自
/// `tool_all()`，少一个工具就会把它后面的动作整体前移一格。
test "moon-shot 贴图编辑：工具栏布局与命中同源" {
  let vw = 512.0
  let cells = pin_bar_layout(vw, PIN_BAR_H)
  let slots = pin_bar_slots()
  assert_eq(cells.length(), 25)
  assert_eq(slots.length(), 25)
  assert_eq(slots[0], PinAction::UseTool(Tool::Select))
  assert_eq(slots[24], PinAction::Close)
  assert_eq(slots[20], PinAction::Split)
  assert_eq(slots[21], PinAction::Merge)
  // 两行：第 0 格与第 13 格（下一行第一个）同列。
  assert_true(pin_near(cells[0].0, cells[13].0))
  assert_true(cells[13].1 > cells[0].1)
  // 按钮不能压到状态行：最后一行底边 <= bar_h - PIN_STATUS_H。
  let (_, ly, _, lh) = cells[cells.length() - 1]
  assert_true(ly + lh <= PIN_BAR_H - PIN_STATUS_H + 0.001)
  // 每格中心都能命中自己。
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    assert_eq(
      pin_bar_hit(vw, PIN_BAR_H, cx + cw / 2.0, cy + ch / 2.0),
      Some(slots[i]),
    )
    i = i + 1
  }
  // 工具栏外不命中。
  assert_eq(pin_bar_hit(vw, PIN_BAR_H, 2.0, 2.0), None)
}

///|
/// 视图 ↔ 图像坐标：初始开窗 `k = 1`、放大后 `k > 1`、往返回到原点、越界夹紧。
///
/// 咬的是"逻辑坐标直接当视图坐标"：滚轮放大之后落笔会整体偏左上，越大偏得
/// 越多——只有真机缩放一次才看得出来。
test "moon-shot 贴图编辑：视图与图像坐标互逆" {
  // 1024×516 @2x 的图按逻辑尺寸开窗：k = 1。
  let (ox, oy, k) = pin_fit(1024, 516, 2.0, 512.0, 258.0)
  assert_true(pin_near(k, 1.0))
  assert_true(pin_near(ox, 0.0) && pin_near(oy, 0.0))
  let (ix, iy) = (128.0, 64.0)
  let (bx, by) = pin_view_to_image(
    1024,
    516,
    2.0,
    512.0,
    258.0,
    ix * k + ox,
    iy * k + oy,
  )
  assert_true(pin_near(bx, ix) && pin_near(by, iy))
  // 放大一倍：k = 2，同样的落笔位置要换算回来还是同一点。
  let (ox2, oy2, k2) = pin_fit(1024, 516, 2.0, 1024.0, 516.0)
  assert_true(pin_near(k2, 2.0))
  let (bx2, by2) = pin_view_to_image(
    1024,
    516,
    2.0,
    1024.0,
    516.0,
    ix * k2 + ox2,
    iy * k2 + oy2,
  )
  assert_true(pin_near(bx2, ix) && pin_near(by2, iy))
  // 视口外的点夹进图像范围（逻辑尺寸 512×258）。
  let (cx, cy) = pin_view_to_image(1024, 516, 2.0, 512.0, 258.0, -50.0, 9999.0)
  assert_true(cx >= 0.0 && cy <= 258.0)
}

///|
/// 标注变换：坐标 / 采样点 / `width` 一起缩放偏移，类型与文字原样保留。
///
/// 咬的是"只缩放包围盒、忘了采样点"：箭头会变成从左上角发出（方向丢了），
/// 画笔会缩在原点附近。
test "moon-shot 贴图编辑：标注按视图缩放不丢方向" {
  let a = Annot::shape(Tool::Arrow, 10.0, 20.0, 30.0, 40.0, 0xFF0000, 3.0)
  let va = pin_view_annot(a, 2.0, 5.0, 7.0)
  assert_eq(va.kind, Tool::Arrow)
  assert_true(pin_near(va.x0, 25.0) && pin_near(va.y0, 47.0))
  assert_true(pin_near(va.x1, 65.0) && pin_near(va.y1, 87.0))
  assert_true(pin_near(va.width, 6.0))
  let (p0x, p0y) = va.pts[0]
  let (p1x, p1y) = va.pts[1]
  assert_true(pin_near(p0x, 25.0) && pin_near(p0y, 47.0))
  assert_true(pin_near(p1x, 65.0) && pin_near(p1y, 87.0))
  // 文字正文与字号（字号存在 `width`）一起缩放。
  let t = Annot::text("hi", 1.0, 2.0, 18.0, 0xFFFFFF)
  let vt = pin_view_annot(t, 3.0, 0.0, 0.0)
  assert_true(vt.text == "hi")
  assert_true(pin_near(vt.width, 54.0))
}

///|
/// 马赛克块：物理像素 → 视图点。`s = 视图点 / 物理像素`。
test "moon-shot 贴图编辑：马赛克块落位" {
  assert_true(pin_near(pin_phys_to_view(20.0, 0.5, 10.0), 20.0))
  assert_true(pin_near(pin_phys_to_view(0.0, 2.0, 5.0), 5.0))
}

///|
/// 样式口径与主窗口同一份：马赛克/聚光灯恒黑、马赛克块边长 12、文字取字号档、
/// 下标越界夹紧。
///
/// 咬的是"贴图窗另写一份样式表"：两个窗口对同一个工具给不同的粗细/颜色，
/// 用户会以为贴图窗"画错了"。
test "moon-shot 贴图编辑：样式口径与主窗口一致" {
  assert_eq(style_color_at(Tool::Mosaic, 3), 0)
  assert_eq(style_color_at(Tool::MosaicBrush, 0), 0)
  assert_eq(style_color_at(Tool::Spotlight, 2), 0)
  assert_eq(style_color_at(Tool::Rect, 0), style_colors()[0])
  assert_true(pin_near(style_width_at(Tool::Mosaic, 3, 1), 12.0))
  assert_true(pin_near(style_width_at(Tool::MosaicBrush, 3, 1), 14.0))
  assert_true(pin_near(style_width_at(Tool::Text, 0, 2), text_fonts()[2]))
  assert_true(
    pin_near(
      style_width_at(Tool::Rect, 99, 0),
      style_widths()[style_widths().length() - 1],
    ),
  )
  assert_true(pin_near(style_font_at(-1), text_fonts()[0]))
  assert_true(
    pin_near(style_font_at(99), text_fonts()[text_fonts().length() - 1]),
  )
}

///|
/// 窄窗：格宽收到下限 12pt（单字标签档），按钮仍不压状态行。
test "moon-shot 贴图编辑：窄窗工具栏收到单字档" {
  let cells = pin_bar_layout(200.0, PIN_BAR_H)
  assert_eq(cells.length(), 25)
  let (_, _, cw, _) = cells[0]
  assert_true(cw >= 12.0 - 0.001)
  assert_true(cw < 22.0)
  let (_, ly, _, lh) = cells[cells.length() - 1]
  assert_true(ly + lh <= PIN_BAR_H - PIN_STATUS_H + 0.001)
}

///|
/// 已有标注的命中与选框：从后往前（后画的在上面）、文字按估算宽度判、
/// 选框与命中用同一份宽度。
///
/// 咬的是"文字标注的包围盒宽为 0"：只按 `Annot` 的包围盒判，用户点在自己
/// 写的字上根本选不中。
test "moon-shot 贴图编辑：已有标注可点选，文字按估算宽度" {
  let items : Array[Annot] = []
  items.push(Annot::shape(Tool::Rect, 10.0, 10.0, 50.0, 50.0, 0xFF0000, 3.0))
  items.push(Annot::text("你好", 100.0, 10.0, 18.0, 0xFFFFFF))
  assert_eq(pin_annot_at(items, 20.0, 20.0, 7.0), Some(0))
  // 文字估算宽 2×18×0.95≈34，x=120 仍在字上。
  assert_eq(pin_annot_at(items, 120.0, 20.0, 7.0), Some(1))
  assert_eq(pin_annot_at(items, 60.0, 200.0, 7.0), None)
  // 后加的盖在上面：同一点命中最新的那条。
  items.push(Annot::shape(Tool::Ellipse, 10.0, 10.0, 50.0, 50.0, 0, 3.0))
  assert_eq(pin_annot_at(items, 20.0, 20.0, 7.0), Some(2))
  // 选框：文字用估算宽度，矩形按包围盒缩放加内边距。
  let (_, _, bw, bh) = pin_view_box(items[1], 1.0, 0.0, 0.0)
  assert_true(bw > 30.0 && bh > 10.0)
  let (rx, _, rw, _) = pin_view_box(items[0], 2.0, 10.0, 20.0)
  assert_true(rx < 30.0)
  assert_true(rw >= 80.0)
}

///|
/// 多行文字（`T463`）：估算宽度取最长一行、选框高度按行数累加。
test "moon-shot 贴图编辑：多行文字的宽度取最长行" {
  let a = Annot::text("a\nabcd", 100.0, 10.0, 18.0, 0)
  assert_true(pin_near(pin_text_width(a), 4.0 * 18.0 * 0.55))
  let (_, _, _, bh) = pin_view_box(a, 1.0, 0.0, 0.0)
  assert_true(bh > 2.0 * 18.0 * 1.35)
}

///|
/// 档位轮换：到末尾回 0、负数归 0、空表归 0。
test "moon-shot 贴图编辑：档位轮换" {
  assert_eq(pin_cycle_next(0, 4), 1)
  assert_eq(pin_cycle_next(2, 4), 3)
  assert_eq(pin_cycle_next(3, 4), 0)
  assert_eq(pin_cycle_next(-5, 4), 0)
  assert_eq(pin_cycle_next(2, 0), 0)
}
