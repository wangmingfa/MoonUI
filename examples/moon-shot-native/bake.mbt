///|
/// 标注烧入：把 `History` 里的标注重放到"启动时那张截图"的画布上，按选区裁出来，
/// 再编码成 PNG（`T430`）。
///
/// 为什么不是"藏窗后重抓屏幕"：那条路落盘的是**干净原图**（标注画在覆盖窗上，
/// 不在屏幕像素里），而且依赖"窗口真的撤下去了"这件事——锁屏、别的全屏应用、
/// 慢合成器都能让它抓错。烧入这条路只碰启动时那一张图 + 我们自己的几何，
/// 用户看到什么就存下什么，也不受系统状态影响。
///
/// 方向约定（三端统一，判据钉着）：`canvas_draw_image_upright` 让画布第 r 行 =
/// 图第 r 行；`canvas_export_png` 让 PNG 第 r 行 = 画布第 r 行。所以从"图"到
/// "输出 PNG"整条链路上没有任何一次翻转，标注的 y 就是屏幕 y。
///
/// 门禁：`moon test --target native examples/moon-shot-native`（像素级，
/// 用自造的 PNG 当真值——不依赖抓屏授权）。

///|
/// 选区 → 画布物理像素矩形 `(x, y, w, h)`，并夹进图的范围内。
///
/// 三件事都要做：逻辑 → 物理（×scale）、夹进图内（贴边选区可能多出一格）、
/// 至少 1×1（0 宽高开不了帧）。返回 `(0,0,0,0)` 表示"这块没得存"（图尺寸
/// 本身就是 0），调用方据此回落到旧路径。
pub fn region_px(
  rect : Rect,
  scale : Double,
  iw : Int32,
  ih : Int32,
) -> (Int32, Int32, Int32, Int32) {
  if iw <= 0 || ih <= 0 {
    return (0, 0, 0, 0)
  }
  let mut x = (rect.x0 * scale).to_int()
  let mut y = (rect.y0 * scale).to_int()
  if x < 0 {
    x = 0
  }
  if y < 0 {
    y = 0
  }
  if x > iw {
    x = iw
  }
  if y > ih {
    y = ih
  }
  let mut w = (rect.width() * scale).to_int()
  let mut h = (rect.height() * scale).to_int()
  if w < 1 {
    w = 1
  }
  if h < 1 {
    h = 1
  }
  if x + w > iw {
    w = iw - x
  }
  if y + h > ih {
    h = ih - y
  }
  if w < 1 || h < 1 {
    return (0, 0, 0, 0)
  }
  (x, y, w, h)
}

///|
/// 逻辑点表 → 画布物理点表（相对选区左上角 `(ox, oy)`）。
///
/// 取整用"四舍五入"而不是截断：截断会让所有坐标系统性偏左上半个像素，
/// 细线（3pt→6px）在放大 2 倍之后能看出整条线错一格。
pub fn map_points(
  pts : Array[(Double, Double)],
  ox : Double,
  oy : Double,
  scale : Double,
) -> Array[(Int32, Int32)] {
  pts.map(fn(p) {
    let (x, y) = p
    (((x - ox) * scale + 0.5).to_int(), ((y - oy) * scale + 0.5).to_int())
  })
}

///|
/// 一个逻辑坐标 → 画布物理坐标（与 `map_points` 同一套取整）。
fn map_xy(
  x : Double,
  y : Double,
  ox : Double,
  oy : Double,
  scale : Double,
) -> (Int32, Int32) {
  (((x - ox) * scale + 0.5).to_int(), ((y - oy) * scale + 0.5).to_int())
}

///|
/// 把一条标注画到画布上。与 `main.mbt` 的 `draw_annot` 是**同一套配方**，只是
/// 目标从 `DrawList`（逻辑像素）换成 `Canvas`（物理像素）：
/// - 矩形 `stroke_rect`；椭圆 `fill_polygon` 吃环形；箭头 = 线 + 三角；
/// - 画笔逐段线；高亮一整条带子 `alpha=88`。
///
/// 两份配方必须同步改：判据（`bake_wbtest.mbt` 的端到端那条）只咬"画到了
/// 该在的位置、颜色对"，形状对不对还得靠人看。真分叉了就照这里的注释回去
/// 对一遍 `draw_annot`。
fn draw_baked(
  c : @native-common.Canvas,
  a : Annot,
  ox : Double,
  oy : Double,
  scale : Double,
) -> Unit raise @moonui.UiError {
  let width = a.width * scale
  match a.kind {
    Tool::Rect => {
      let (x0, y0) = map_xy(a.x0, a.y0, ox, oy, scale)
      let (x1, y1) = map_xy(a.x1, a.y1, ox, oy, scale)
      @native-common.canvas_stroke_rect(
        c,
        x0,
        y0,
        maxi(1, x1 - x0),
        maxi(1, y1 - y0),
        width~,
        rgb=a.rgb,
      )
    }
    Tool::Ellipse =>
      @native-common.canvas_fill_polygon(
        c,
        map_points(
          ellipse_ring(a.x0, a.y0, a.x1, a.y1, a.width, 72),
          ox,
          oy,
          scale,
        ),
        rgb=a.rgb,
      )
    Tool::Arrow =>
      if a.pts.length() >= 2 {
        let (ax, ay) = a.pts[0]
        let (bx, by) = a.pts[1]
        let (cx0, cy0) = map_xy(ax, ay, ox, oy, scale)
        let (cx1, cy1) = map_xy(bx, by, ox, oy, scale)
        @native-common.canvas_line(c, cx0, cy0, cx1, cy1, width~, rgb=a.rgb)
        @native-common.canvas_fill_polygon(
          c,
          map_points(arrow_head(ax, ay, bx, by, a.width), ox, oy, scale),
          rgb=a.rgb,
        )
      }
    Tool::Line =>
      if a.pts.length() >= 2 {
        let (ax, ay) = a.pts[0]
        let (bx, by) = a.pts[1]
        let (cx0, cy0) = map_xy(ax, ay, ox, oy, scale)
        let (cx1, cy1) = map_xy(bx, by, ox, oy, scale)
        @native-common.canvas_line(c, cx0, cy0, cx1, cy1, width~, rgb=a.rgb)
      }
    Tool::Pen => {
      let mut i = 0
      while i + 1 < a.pts.length() {
        let (ax, ay) = a.pts[i]
        let (bx, by) = a.pts[i + 1]
        let (cx0, cy0) = map_xy(ax, ay, ox, oy, scale)
        let (cx1, cy1) = map_xy(bx, by, ox, oy, scale)
        @native-common.canvas_line(c, cx0, cy0, cx1, cy1, width~, rgb=a.rgb)
        i = i + 1
      }
    }
    Tool::Highlighter =>
      @native-common.canvas_fill_polygon(
        c,
        map_points(ribbon(a.pts, a.width / 2.0), ox, oy, scale),
        rgb=a.rgb,
        alpha=88,
      )
    Tool::Select => ()
  }
}

///|
fn maxi(a : Int32, b : Int32) -> Int32 {
  if a > b {
    a
  } else {
    b
  }
}

///|
/// 真正干活的那一半（会 raise；`bake_png` 负责兜住并销毁画布）。
fn bake_into(
  c : @native-common.Canvas,
  png : Bytes,
  iw : Int32,
  ih : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  region : Rect,
  scale : Double,
  annots : Array[Annot],
) -> Bytes raise @moonui.UiError {
  @native-common.canvas_begin_frame(c, w, h)
  // 底图：整张图正立贴在画布上、左上角偏移 (-x,-y)，越界的部分由画布自己
  // 裁掉——这样就不需要"先裁再贴"两步，也就少一处能算错的地方。
  @native-common.canvas_draw_image_upright(c, png, -x, -y, iw, ih)
  let mut i = 0
  while i < annots.length() {
    draw_baked(c, annots[i], region.x0, region.y0, scale)
    i = i + 1
  }
  @native-common.canvas_end_frame(c)
  @native-common.canvas_export_png(c, 0, 0, w, h)
}

///|
/// 标注烧入 → PNG 字节。**不 raise**：拿不到就返回空 `Bytes`，由调用方回落到
/// 旧路径（藏窗重抓）并如实写明"标注没进去"。
///
/// `png` 是启动时抓的整屏图，`iw` / `ih` 是它自己的像素尺寸（不是窗口的逻辑
/// 尺寸）；`region` 是逻辑坐标下的保存区域（没选区时 = 整屏，见 `save_target`）。
pub fn bake_png(
  png : Bytes,
  iw : Int32,
  ih : Int32,
  region : Rect,
  scale : Double,
  annots : Array[Annot],
) -> Bytes {
  if png.length() < 24 {
    return b""
  }
  let (x, y, w, h) = region_px(region, scale, iw, ih)
  if w <= 0 || h <= 0 {
    return b""
  }
  let c = @native-common.canvas_create() catch { _ => return b"" }
  let out = bake_into(c, png, iw, ih, x, y, w, h, region, scale, annots) catch {
    _ => b""
  }
  @native-common.canvas_destroy(c) catch {
    _ => ()
  }
  out
}
