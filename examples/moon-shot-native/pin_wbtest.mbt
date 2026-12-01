///|
/// `pin.mbt` 的判据。与 `geom_wbtest.mbt` 同一套写法：每条都能被一次语义
/// 改动打红，注释里写"咬的是什么"。

///|
fn pin_near(a : Double, b : Double) -> Bool {
  let d = a - b
  if d < 0.0 {
    -d <= 0.001
  } else {
    d <= 0.001
  }
}

///|
/// 初始尺寸按屏幕倍率换算，图小就原样、图大就等比缩到放得下。
///
/// 咬的是"拿物理像素当逻辑点"（2x 屏上大一倍）与"只缩不保比例"两种写法。
test "moon-shot 贴图：初始尺寸按倍率换算，超界等比缩" {
  let (w, h) = pin_size(1024, 516, 2.0, 1280.0, 800.0)
  assert_true(pin_near(w, 512.0))
  assert_true(pin_near(h, 258.0))
  // 超过可见区：等比缩，比例不变。
  let (bw, bh) = pin_size(5120, 2880, 2.0, 1280.0, 800.0)
  assert_true(bw <= 1280.0 + 0.001)
  assert_true(bh <= 800.0 + 0.001)
  assert_true(pin_near(bw / bh, 5120.0 / 2880.0))
  // 退化输入不炸、不开 0 尺寸窗。
  let (dw, dh) = pin_size(0, 0, 2.0, 1280.0, 800.0)
  assert_true(dw >= 1.0 && dh >= 1.0)
}

///|
/// 落点优先贴回原选区；整屏贴图不硬挪到 (24, 24)。
test "moon-shot 贴图：贴回原选区，整屏就落原点" {
  let (x1, y1) = pin_place(300.0, 200.0, 400.0, 300.0, 2560.0, 1400.0)
  assert_true(pin_near(x1, 300.0))
  assert_true(pin_near(y1, 200.0))
  // 小图落左上角：挪 24pt 出来，不然贴着屏幕边看不出边界。
  let (x2, y2) = pin_place(0.0, 0.0, 400.0, 300.0, 2560.0, 1400.0)
  assert_true(pin_near(x2, 24.0))
  assert_true(pin_near(y2, 24.0))
  // 整屏图：留在原点。
  let (x3, y3) = pin_place(0.0, 0.0, 2560.0, 1400.0, 2560.0, 1400.0)
  assert_true(pin_near(x3, 0.0))
  assert_true(pin_near(y3, 0.0))
  // 超界贴右下。
  let (x4, y4) = pin_place(2500.0, 1350.0, 400.0, 300.0, 2560.0, 1400.0)
  assert_true(pin_near(x4, 2160.0))
  assert_true(pin_near(y4, 1100.0))
}

///|
/// 缩放保比例、两轴都夹、有下限。
///
/// 咬的是"只夹宽"（竖图会被撑出屏幕）与"下限写 0"（能缩成一个点、拖不回来）。
test "moon-shot 贴图：缩放保比例、两轴夹紧、有下限" {
  let (w1, h1) = pin_zoom(400.0, 300.0, 2.0, 2560.0, 1400.0)
  assert_true(pin_near(w1, 800.0))
  assert_true(pin_near(h1, 600.0))
  let (w2, h2) = pin_zoom(400.0, 300.0, 0.5, 2560.0, 1400.0)
  assert_true(pin_near(w2, 200.0))
  assert_true(pin_near(h2, 150.0))
  assert_true(pin_near(w2 / h2, 400.0 / 300.0))
  // 竖图放大到超界：高先夹，宽跟着回来，比例仍在。
  let (w3, h3) = pin_zoom(300.0, 1200.0, 4.0, 2560.0, 1400.0)
  assert_true(h3 <= 1400.0 + 0.001)
  assert_true(w3 <= 2560.0 + 0.001)
  assert_true(pin_near(w3 / h3, 300.0 / 1200.0))
  // 缩到极小的下限。
  let (w4, h4) = pin_zoom(400.0, 300.0, 0.01, 2560.0, 1400.0)
  assert_true(w4 >= 32.0 - 0.001)
  assert_true(h4 > 0.0)
  // 退化输入原样返回。
  let (w5, h5) = pin_zoom(0.0, 0.0, 2.0, 2560.0, 1400.0)
  assert_true(pin_near(w5, 0.0) && pin_near(h5, 0.0))
}

///|
/// `Contain` 落点：正常情形铺满，比例不精确时居中留边。
test "moon-shot 贴图：Contain 居中不拉扁" {
  let (x1, y1, w1, h1) = fit_rect(1024, 516, 512.0, 258.0)
  assert_true(pin_near(x1, 0.0) && pin_near(y1, 0.0))
  assert_true(pin_near(w1, 512.0) && pin_near(h1, 258.0))
  // 视口比例不同：左右留边、图本身比例不变。
  let (x2, y2, w2, h2) = fit_rect(1000, 500, 800.0, 800.0)
  assert_true(pin_near(w2 / h2, 2.0))
  assert_true(h2 <= 800.0 + 0.001)
  assert_true(x2 >= 0.0 && y2 >= 0.0)
  // 退化输入退回整块视口。
  let (_, _, w3, h3) = fit_rect(0, 0, 300.0, 200.0)
  assert_true(pin_near(w3, 300.0) && pin_near(h3, 200.0))
}

///|
/// 覆盖层**不画图**：贴图的位图必须交给原生 `Image` 控件。
///
/// 咬的是第一版真跑的那张上下颠倒的贴图：`DrawList::image` 在 mac 上是 y 反
/// 的（`T410` 契约），拿它铺贴图窗就会把截图倒过来。这条把"图从哪条路画"
/// 钉成判据——只要有人把 `dl.image(...)` 加回覆盖层，这里当场红。
test "moon-shot 贴图：覆盖层只画边框与提示，不画位图" {
  // 度量按"每字 8×字号/16"给个确定性账（与 `RecordCanvas` 的启发式同一思路），
  // 这里只关心"画不画位图"与命令条数。
  let measure = fn(
    text : String,
    size : Double,
    _bold : Bool,
  ) -> (Double, Double) {
    (text.length().to_double() * size / 2.0, size)
  }
  let env = @moonui.PaintEnv::{
    size: @moonui.LogicalSize(640.0, 400.0),
    measure,
    measure_tabular: measure,
  }
  let dl = @moonui.DrawList::DrawList()
  paint_pin(dl, env)
  let mut images = 0
  for cmd in dl.commands() {
    if cmd is @moonui.Image(_, _, _, _, _) {
      images = images + 1
    }
  }
  assert_eq(images, 0)
  assert_true(dl.len() > 0)
  // 小窗不画提示条：只有边框一条。
  let small = @moonui.DrawList::DrawList()
  paint_pin(small, @moonui.PaintEnv::{
    size: @moonui.LogicalSize(120.0, 80.0),
    measure,
    measure_tabular: measure,
  })
  assert_eq(small.len(), 1)
}

///|
/// 多张贴图的级联：第 n 张在前一张的落点上错 24n，超界夹回。
///
/// 咬的是"原样重叠"（连按 P 看不出钉了几张）与"错开幅度按张数累加到出屏"。
test "moon-shot 贴图：级联错开，超界夹回" {
  let (x0, y0) = pin_cascade(100.0, 80.0, 400.0, 300.0, 0, 2560.0, 1400.0)
  assert_true(pin_near(x0, 100.0) && pin_near(y0, 80.0))
  let (x1, y1) = pin_cascade(100.0, 80.0, 400.0, 300.0, 1, 2560.0, 1400.0)
  assert_true(pin_near(x1, 124.0) && pin_near(y1, 104.0))
  let (x2, y2) = pin_cascade(100.0, 80.0, 400.0, 300.0, 2, 2560.0, 1400.0)
  assert_true(pin_near(x2, 148.0) && pin_near(y2, 128.0))
  // 靠右下角：夹回可见区，不出屏。
  let (x9, y9) = pin_cascade(2400.0, 1200.0, 400.0, 300.0, 3, 2560.0, 1400.0)
  assert_true(x9 <= 2560.0 - 400.0 + 0.001)
  assert_true(y9 <= 1400.0 - 300.0 + 0.001)
  // 窗比屏还大：夹到 0，不是负坐标。
  let (xb, yb) = pin_cascade(10.0, 10.0, 3000.0, 2000.0, 1, 2560.0, 1400.0)
  assert_true(pin_near(xb, 0.0) && pin_near(yb, 0.0))
}

///|
/// 贴图窗管理页（`T461`）：行格与命中同源、关闭列只在行右端 40pt、
/// 超过 8 张只列前 8 张（布局长度不会再涨）。
///
/// 咬的是「命中坐标与绘制坐标各写一份」——那是这类列表最经典的错位来源：
/// 画在第 3 行、点在第 2 行，用户只会觉得"点不准"。
test "moon-shot 贴图：管理页行格与命中同源，关闭列在右端" {
  let vw = 1280.0
  let vh = 800.0
  let cells = pinmgr_layout(vw, vh, 3)
  assert_eq(cells.length(), 3)
  // 行高 40、行间不重叠
  let (_, y0, _, h0) = cells[0]
  assert_true(pin_near(h0, 40.0))
  assert_true(pin_near(cells[1].1 - y0, 40.0))
  // 每行中心按下都能命中自己
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    assert_eq(pinmgr_hit(vw, vh, 3, cx + cw / 2.0, cy + ch / 2.0), Some(i))
    i = i + 1
  }
  // 行外不命中
  assert_eq(pinmgr_hit(vw, vh, 3, 4.0, 4.0), None)
  // 关闭列：行右端 40pt 内是关闭，行内偏左不是
  let (cx1, _, cw1, _) = cells[0]
  assert_true(pinmgr_is_close(vw, vh, 3, 0, cx1 + cw1 - 5.0))
  assert_true(!pinmgr_is_close(vw, vh, 3, 0, cx1 + 20.0))
  // 越界下标不判成关闭（否则会关错张）
  assert_true(!pinmgr_is_close(vw, vh, 3, 9, cx1 + cw1 - 5.0))
  // 最多列 8 行：20 张与 8 张的布局长度一样
  assert_eq(pinmgr_layout(vw, vh, 20).length(), 8)
  // 行文案带序号、尺寸与落点
  let label = pinmgr_row_text(2, 480.0, 270.0, 120.0, 80.0)
  assert_true(label.contains("#3"))
  assert_true(label.contains("480×270"))
  assert_true(label.contains("(120, 80)"))
}
