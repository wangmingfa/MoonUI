///|
/// 贴图置顶（`T439`）：纯计算部分。窗口那半在 `main.mbt`。
///
/// 与 `geom.mbt` 分开是因为这一组判据的理由不同：几何那组咬"拖拽手感"，这组
/// 咬"贴图窗摆在哪、多大、缩一步之后还是不是等比"——全是"算错了照样能编译、
/// 跑起来只是贴图位置不对"的那类，得能脱离窗口单独下判据。

///|
/// 贴图窗的初始逻辑尺寸：图像素按屏幕倍率换成逻辑点（与 `Image` 控件的
/// `Contain` 同一口径），超出可见区就等比缩到放得下。
///
/// 咬的是"直接用物理像素当逻辑尺寸"那种写法：2x 屏上一张 1024×516 的图会开成
/// 1024×516 逻辑点 = 2048×1032 物理像素，贴图比原图大一倍，放大镜取色与
/// 后续再裁都会量错。退化输入退回整块可见区（宁可开一张满屏的，也不要 0 尺寸
/// 的窗——0 尺寸在多数平台开不出可拖动的窗）。
pub fn pin_size(
  iw : Int32,
  ih : Int32,
  scale : Double,
  max_w : Double,
  max_h : Double,
) -> (Double, Double) {
  if iw <= 0 || ih <= 0 || scale <= 0.0 || max_w <= 0.0 || max_h <= 0.0 {
    return (maxf(max_w, 1.0), maxf(max_h, 1.0))
  }
  let nw = iw.to_double() / scale
  let nh = ih.to_double() / scale
  if nw <= max_w && nh <= max_h {
    return (nw, nh)
  }
  let k = minf(max_w / nw, max_h / nh)
  (maxf(nw * k, 1.0), maxf(nh * k, 1.0))
}

///|
/// 贴图窗的落点：贴回原选区的位置（用户刚看过那里），推进屏幕可见区。
///
/// 整屏贴图会盖满整个屏幕、连自己都看不见——那种情形退回原点，不硬挪到
/// (pad, pad)：挪过去也只是把同样的满屏窗往右下错 24pt，反而露出左上一条
/// 桌面，看起来像没贴正。`pad` 只在"挪了仍然放得下"时才用（小图贴左上角）。
pub fn pin_place(
  rx : Double,
  ry : Double,
  pin_w : Double,
  pin_h : Double,
  screen_w : Double,
  screen_h : Double,
) -> (Double, Double) {
  let pad = 24.0
  let x = clampf(rx, 0.0, maxf(0.0, screen_w - pin_w))
  let y = clampf(ry, 0.0, maxf(0.0, screen_h - pin_h))
  if x == 0.0 && y == 0.0 && pin_w < screen_w - pad && pin_h < screen_h - pad {
    return (pad, pad)
  }
  (x, y)
}

///|
/// 缩放一步：按 `factor` 乘当前逻辑尺寸，等比夹进可见区。
///
/// 咬的是"只夹宽不夹高"与"不保比例"两种写法：前者在竖图上会把贴图撑出屏幕，
/// 后者把截图拉扁。下限 32 逻辑点——再小就没法拖、也没法看，缩放应该停在
/// "还能用"的地方，而不是允许缩成一个点。
pub fn pin_zoom(
  w : Double,
  h : Double,
  factor : Double,
  max_w : Double,
  max_h : Double,
) -> (Double, Double) {
  if w <= 0.0 || h <= 0.0 || factor <= 0.0 {
    return (w, h)
  }
  let floor = 32.0
  let mut nw = clampf(w * factor, floor, maxf(floor, max_w))
  let mut nh = nw * h / w
  if nh > max_h {
    nh = maxf(floor, max_h)
    nw = maxf(floor, nh * w / h)
  }
  (nw, nh)
}

///|
/// 第 `n` 张贴图的落点：在前一张的位置上按 24pt 级联，整块仍在屏幕内。
///
/// 为什么不原样重叠：两张一模一样的图叠在同一个位置，用户看不出"钉上了第二
/// 张"，只会以为 P 键没反应；级联一眼就能数出钉了几张。级联到右下角放不下
/// 时夹回，允许重叠——那时候张数已经多到用户该自己挪了。
pub fn pin_cascade(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  n : Int32,
  screen_w : Double,
  screen_h : Double,
) -> (Double, Double) {
  let step = 24.0 * n.to_double()
  (
    clampf(x + step, 0.0, maxf(0.0, screen_w - w)),
    clampf(y + step, 0.0, maxf(0.0, screen_h - h)),
  )
}

///|
/// 贴图窗的**覆盖层**：1px 亮边 + 右下角小字提示。
///
/// 图本身不在这里画——`DrawList::image` 在 mac 上是 y 反的（`T410` 契约，
/// 与 `paint` 里铺底图同一条道理），第一版真跑就得到一张上下颠倒的贴图。
/// 图交给下层的原生 `Widget::image`（`Contain`），方向与解码归平台。
///
/// 提示只在窗够大时画：小贴图（一两百像素）上写字会盖住图本身，那时候
/// 用户也不需要提示——能看见它就已经知道是自己钉的。
pub fn paint_pin(dl : @moonui.DrawList, env : @moonui.PaintEnv) -> Unit {
  let vw = env.size.width
  let vh = env.size.height
  dl.stroke_rect(0.0, 0.0, vw, vh, width=1.0, rgb=0x3A4A63)
  if vw >= 260.0 && vh >= 120.0 {
    let hint = "拖动移动 · 滚轮缩放 · Esc / 双击关闭"
    let (tw, th) = env.measure_text(hint, 11.0, false)
    let bx = vw - tw - 14.0
    let by = vh - th - 8.0
    dl.fill_rect(
      bx - 6.0,
      by - 4.0,
      tw + 12.0,
      th + 8.0,
      radius=5.0,
      rgb=0x11161F,
      alpha=200,
    )
    dl.text(hint, bx, by, size=11.0, rgb=0xB8C4D6)
  }
}

///|
/// `Contain` 的落点：等比铺进视口、居中，其余留空。
///
/// 贴图窗的尺寸本来就是按图的比例开的，所以正常情形下这里算出来就是
/// `(0, 0, 视口宽, 视口高)`；留着是为了"缩放到上限被夹住、比例不再精确"
/// 与"平台给的客户区与实际请求差一两个像素"这两种情形仍然画正，不把图拉扁。
pub fn fit_rect(
  iw : Int32,
  ih : Int32,
  vw : Double,
  vh : Double,
) -> (Double, Double, Double, Double) {
  if iw <= 0 || ih <= 0 || vw <= 0.0 || vh <= 0.0 {
    return (0.0, 0.0, vw, vh)
  }
  let s = minf(vw / iw.to_double(), vh / ih.to_double())
  let w = iw.to_double() * s
  let h = ih.to_double() * s
  ((vw - w) / 2.0, (vh - h) / 2.0, w, h)
}

///|
/// 贴图窗管理页（`T461`）：一张列表，每行一张贴图（序号 + 尺寸 + 落点），
/// 点一行把它**提到最前**，`x` 列关掉它。
///
/// 上游把这叫「贴图窗管理页」：钉多了之后几张图互相压着，只能靠 Esc/双击
/// 一张张盲关。这里把「有几张、各在哪、点名关哪张」做成可见的列表。
///
/// 与设置/历史/分割面板同一条纪律：**布局只有一份**，绘制与命中都用它，
/// 别再各写一份坐标。
pub const PIN_ROWS_VISIBLE : Int32 = 8

///|
/// 管理页的行格：[x, y, w, h]，最多 `PIN_ROWS_VISIBLE` 行；`n == 0` 返回空
/// （空列表由绘制方单独画一张"没有贴图"的卡片，与历史面板同口径）。
pub fn pinmgr_layout(
  vw : Double,
  vh : Double,
  n : Int32,
) -> Array[(Double, Double, Double, Double)] {
  let rows = if n < PIN_ROWS_VISIBLE { n } else { PIN_ROWS_VISIBLE }
  let out : Array[(Double, Double, Double, Double)] = []
  if rows <= 0 {
    return out
  }
  let card_w = clampf(vw - 80.0, 380.0, 620.0)
  let row_h = 40.0
  let card_h = row_h * rows.to_double() + 16.0
  let x0 = (vw - card_w) / 2.0
  let y0 = (vh - card_h) / 2.0
  let mut i : Int32 = 0
  while i < rows {
    out.push((x0 + 8.0, y0 + 8.0 + i.to_double() * row_h, card_w - 16.0, row_h))
    i = i + 1
  }
  out
}

///|
/// 命中：点在哪一行。`-1` = 没命中任何行（点面板外由调用方关面板）。
///
/// 右侧 40pt 是关闭列：返回 `Some(i)` 表示"要关第 i 张"，左侧返回
/// `Some(i)` 表示"提到最前"。这里不区分左右，动作由调用方按 x 与行右边界
/// 的差判——保持一个命中函数、一条坐标来源。
pub fn pinmgr_hit(
  vw : Double,
  vh : Double,
  n : Int32,
  x : Double,
  y : Double,
) -> Int32? {
  let cells = pinmgr_layout(vw, vh, n)
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if x >= cx && x < cx + cw && y >= cy && y < cy + ch {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// 这一击是不是落在该行的「关闭」列（行右端 40pt）。画与判都从这一条取，
/// 免得"看到的 ×"与"点得到的 ×"错开。
pub fn pinmgr_is_close(
  vw : Double,
  vh : Double,
  n : Int32,
  i : Int32,
  x : Double,
) -> Bool {
  let cells = pinmgr_layout(vw, vh, n)
  if i < 0 || i >= cells.length() {
    return false
  }
  let (cx, _, cw, _) = cells[i]
  x >= cx + cw - 40.0
}

///|
/// 行文案：「#3 · 480×270 · @ (120, 80)」——序号、逻辑尺寸、落点。
/// 上游的管理页也列尺寸与位置：钉多了之后用户是靠这两样认出"哪张是哪张"。
pub fn pinmgr_row_text(
  i : Int32,
  w : Double,
  h : Double,
  x : Double,
  y : Double,
) -> String {
  "#\{(i + 1)} · \{w.to_int()}×\{h.to_int()} · @ (\{x.to_int()}, \{y.to_int()})"
}
