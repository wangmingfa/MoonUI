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
/// 同上但保留 Double：画笔式马赛克（`T458`）按"物理像素浮点"判格，提前取整
/// 会让笔刷边缘的格归属在预览与烧入之间抖一格。
pub fn map_points_frac(
  pts : Array[(Double, Double)],
  ox : Double,
  oy : Double,
  scale : Double,
) -> Array[(Double, Double)] {
  let out : Array[(Double, Double)] = []
  for p in pts {
    let (x, y) = p
    out.push(((x - ox) * scale, (y - oy) * scale))
  }
  out
}

///|
/// 一块区域按块平均后的块表：`(x, y, w, h, rgb)`，坐标与 `src` 的画布坐标系
/// 一致（物理像素）。
///
/// `T433` 马赛克的**唯一一份算法**：预览（`DrawList`，逻辑单位）与烧入
/// （`Canvas`，物理单位）都调它，只是拿到块表之后各自换单位去画。两份各算一遍
/// 的话，预览看着对、存下来块错位这种事迟早发生（而且很难在截图上看出来）。
///
/// 裁剪做在这里而不是交给 `read_region`：那条按交集返回，交集一缩，输出的
/// 每行像素数就跟着变，而块表是按**请求**矩形算的——下标的行列会整体错开。
/// 与其让调用方去凑，不如在这里先把矩形夹进 `[0,iw) × [0,ih)`。
pub fn mosaic_blocks(
  src : @native-common.Canvas,
  iw : Int32,
  ih : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  block_logical : Double,
  scale : Double,
) -> Array[(Int32, Int32, Int32, Int32, Int32)] {
  let out : Array[(Int32, Int32, Int32, Int32, Int32)] = []
  if iw <= 0 || ih <= 0 {
    return out
  }
  let mut x0 = x
  let mut y0 = y
  if x0 < 0 {
    x0 = 0
  }
  if y0 < 0 {
    y0 = 0
  }
  let mut x1 = x + w
  let mut y1 = y + h
  if x1 > iw {
    x1 = iw
  }
  if y1 > ih {
    y1 = ih
  }
  if x1 <= x0 || y1 <= y0 {
    return out
  }
  let cw = x1 - x0
  let ch = y1 - y0
  let want = maxi(1, (block_logical * scale).to_int())
  let block = mosaic_block_px(cw, ch, want, MAX_MOSAIC_CELLS)
  let cells = mosaic_cells(x0, y0, cw, ch, block)
  let bytes = @native-common.canvas_read_region(src, x0, y0, cw, ch, block)
  // 块表与返回像素必须一一对应（都是 `ceil(cw/block) × ceil(ch/block)`）；
  // 对不上说明 read_region 拿不到那块（没开帧 / 平台缺席），整段不画。
  if bytes.length() != cells.length() * 4 {
    return out
  }
  let mut i = 0
  while i < cells.length() {
    let (rx, ry, rw, rh) = cells[i]
    let at = i * 4
    let rgb = (bytes[at].to_int() << 16) |
      (bytes[at + 1].to_int() << 8) |
      bytes[at + 2].to_int()
    out.push((rx, ry, rw, rh, rgb))
    i = i + 1
  }
  out
}

///|
/// 单个格子的平均色（`T458` 画笔式马赛克用）：把 `canvas_read_region` 的
/// block 设成格子本身的长边，返回就只有 1 个 RGBA。取不到（没开帧 / 平台
/// 缺席）时给 0，调用方照样铺——黑块比"漏出原图"安全（那是要遮的内容）。
pub fn mosaic_cell_rgb(
  src : @native-common.Canvas,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Int32 {
  if w <= 0 || h <= 0 {
    return 0
  }
  let block = if w > h { w } else { h }
  let bytes = @native-common.canvas_read_region(src, x, y, w, h, block)
  if bytes.length() < 4 {
    return 0
  }
  (bytes[0].to_int() << 16) | (bytes[1].to_int() << 8) | bytes[2].to_int()
}

///|
/// 这批标注里有没有马赛克（决定要不要多备一块"只有底图"的画布）。
pub fn has_mosaic(annots : Array[Annot]) -> Bool {
  for a in annots {
    if a.kind == Tool::Mosaic || a.kind == Tool::MosaicBrush {
      return true
    }
  }
  false
}

///|
/// 把一条标注画到画布上。与 `main.mbt` 的 `draw_annot` 是**同一套配方**，只是
/// 目标从 `DrawList`（逻辑像素）换成 `Canvas`（物理像素）：
/// - 矩形 `stroke_rect`；椭圆 `fill_polygon` 吃环形；箭头 = 线 + 三角；
/// - 画笔逐段线；高亮一整条带子 `alpha=88`；
/// - 马赛克按块平均色铺 `fill_rect`（块色取自 `src`：一块只有底图的画布，
///   不然会把已经烧上去的标注也平均进去）；
/// - 序号实心圆 + 居中数字。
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
  src : @native-common.Canvas?,
  sw : Int32,
  sh : Int32,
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
    Tool::Mosaic =>
      match src {
        Some(s) => {
          let (mx0, my0) = map_xy(a.x0, a.y0, ox, oy, scale)
          let (mx1, my1) = map_xy(a.x1, a.y1, ox, oy, scale)
          let blocks = mosaic_blocks(
            s,
            sw,
            sh,
            mx0,
            my0,
            maxi(1, mx1 - mx0),
            maxi(1, my1 - my0),
            a.width,
            scale,
          )
          for b in blocks {
            let (bx, by, bw, bh, rgb) = b
            @native-common.canvas_fill_rect(c, bx, by, bw, bh, rgb~)
          }
        }
        None => ()
      }
    Tool::MosaicBrush =>
      match src {
        Some(s) =>
          for
            b in mosaic_brush_cells(
              map_points_frac(a.pts, ox, oy, scale),
              a.width * scale,
              mosaic_block_px(sw, sh, (12.0 * scale).to_int(), MAX_MOSAIC_CELLS),
              sw,
              sh,
            ) {
            let (bx, by, bw, bh) = b
            let rgb = mosaic_cell_rgb(s, bx, by, bw, bh)
            @native-common.canvas_fill_rect(c, bx, by, bw, bh, rgb~)
          }
        None => ()
      }
    Tool::Number =>
      if a.pts.length() >= 1 {
        let (cx, cy) = a.pts[0]
        @native-common.canvas_fill_polygon(
          c,
          map_points(circle_points(cx, cy, a.width, 36), ox, oy, scale),
          rgb=a.rgb,
        )
        let label = a.label.to_string()
        let size = BADGE_FONT * scale
        let (tw, th) = @native-common.canvas_measure_text(
          label,
          size,
          bold=true,
        ) catch {
          _ => (0.0, 0.0)
        }
        let (tx, ty) = map_xy(cx, cy, ox, oy, scale)
        @native-common.canvas_draw_text(
          c,
          label,
          tx - (tw / 2.0).to_int(),
          ty - (th / 2.0).to_int() + 1,
          size,
          bold=true,
          rgb=0xFFFFFF,
        )
      }
    // 文字：字号也要乘 scale（`width` 存的是逻辑字号），落点直接换物理像素。
    // `y` 是首行顶边（`canvas_draw_text` 用 `UsesLineFragmentOrigin`，与
    // `DrawList::text` 同口径），所以不做基线校正——多做一次校正，预览与
    // 落盘就差半个字高，而这种差分只能靠人眼看出来。
    Tool::Text =>
      if a.text.length() > 0 {
        let (tx, ty) = map_xy(a.x0, a.y0, ox, oy, scale)
        let size = a.width * scale
        // 与预览同一条折行规则（`T463`）：显式 `\n` + 超出图右缘的软折行。
        // 度量也用后端的实测宽度，保证"预览几行、落盘就几行"。
        let measure = fn(t : String, sz : Double, b : Bool) {
          @native-common.canvas_measure_text(t, sz, bold=b) catch {
            _ => (0.0, 0.0)
          }
        }
        let max_w = sw.to_double() - tx.to_double() - 8.0 * scale
        let lh = a.width * TEXT_LINE * scale
        let lines = text_lines(a.text, max_w, size, a.bold, measure)
        // 对齐（`T463`）：与预览同一份块宽/偏移，落盘不会左右错位。
        let ws : Array[Double] = []
        let mut block_w = 0.0
        for line in lines {
          let (w, _) = measure(line, size, a.bold)
          ws.push(w)
          block_w = maxf(block_w, w)
        }
        let mut li = 0
        let mut ly = ty
        for line in lines {
          if line.length() > 0 {
            @native-common.canvas_draw_text(
              c,
              line,
              tx + text_align_offset(ws[li], block_w, a.align).to_int(),
              ly,
              size,
              bold=a.bold,
              italic=a.italic,
              rgb=a.rgb,
            )
          }
          ly = ly + lh.to_int()
          li = li + 1
        }
      }
    // 角度（`T450`）：与预览同一份几何（`angle_geometry`），只换单位。
    Tool::Angle =>
      if a.pts.length() >= 2 {
        let (ax, ay) = a.pts[0]
        let (bx, by) = a.pts[1]
        let (ref_end, arc, anchor) = angle_geometry(ax, ay, bx, by)
        let (px0, py0) = map_xy(ax, ay, ox, oy, scale)
        let (px1, py1) = map_xy(bx, by, ox, oy, scale)
        @native-common.canvas_line(c, px0, py0, px1, py1, width~, rgb=a.rgb)
        let (rx, ry) = map_xy(ref_end.0, ref_end.1, ox, oy, scale)
        @native-common.canvas_line(c, px0, py0, rx, ry, width~, rgb=a.rgb)
        let mut i = 0
        while i + 1 < arc.length() {
          let (x0, y0) = arc[i]
          let (x1, y1) = arc[i + 1]
          let (qx0, qy0) = map_xy(x0, y0, ox, oy, scale)
          let (qx1, qy1) = map_xy(x1, y1, ox, oy, scale)
          @native-common.canvas_line(c, qx0, qy0, qx1, qy1, width~, rgb=a.rgb)
          i = i + 1
        }
        let label = angle_label(angle_deg(ax, ay, bx, by))
        let size = MEASURE_FONT * scale
        let (tw, _) = @native-common.canvas_measure_text(label, size, bold=true) catch {
          _ => (0.0, 0.0)
        }
        let (lx, ly) = map_xy(anchor.0, anchor.1, ox, oy, scale)
        @native-common.canvas_draw_text(
          c,
          label,
          lx - (tw / 2.0).to_int(),
          ly,
          size,
          bold=true,
          rgb=a.rgb,
        )
      }
    // 气泡（`T451`）：云朵轮廓 + 尾巴 + 框内正文，与 `draw_annot` 同一份几何。
    Tool::SpeechBubble => {
      let outline = bubble_outline(a)
      if outline.length() >= 3 {
        @native-common.canvas_fill_polygon(
          c,
          map_points(outline, ox, oy, scale),
          rgb=0xFFFFFF,
        )
        @native-common.canvas_fill_polygon(
          c,
          map_points(bubble_tail(a), ox, oy, scale),
          rgb=0xFFFFFF,
        )
        let mut i = 0
        let n = outline.length()
        while i < n {
          let (x0, y0) = outline[i]
          let (x1, y1) = outline[(i + 1) % n]
          let (px0, py0) = map_xy(x0, y0, ox, oy, scale)
          let (px1, py1) = map_xy(x1, y1, ox, oy, scale)
          @native-common.canvas_line(
            c,
            px0,
            py0,
            px1,
            py1,
            width=1.5 * scale,
            rgb=a.rgb,
          )
          i = i + 1
        }
      }
      if a.text.length() > 0 {
        let (tx, ty) = bubble_text_anchor(a, TEXT_FONT)
        let (px, py) = map_xy(tx, ty, ox, oy, scale)
        @native-common.canvas_draw_text(
          c,
          a.text,
          px,
          py,
          TEXT_FONT * scale,
          rgb=0x1B2431,
        )
      }
    }
    // 括号（`T449`）：与预览同一份折线（`bracket_points`），只换单位。
    Tool::Bracket => {
      let pts = bracket_points(a, bracket_depth(a.width))
      let mut i = 0
      while i + 1 < pts.length() {
        let (x0, y0) = pts[i]
        let (x1, y1) = pts[i + 1]
        let (px0, py0) = map_xy(x0, y0, ox, oy, scale)
        let (px1, py1) = map_xy(x1, y1, ox, oy, scale)
        @native-common.canvas_line(c, px0, py0, px1, py1, width~, rgb=a.rgb)
        i = i + 1
      }
    }
    // 测距（`T448`）：直线 + 两端刻度 + 中点读数。与 `draw_annot` 同一份几何
    // （`measure_ticks` / `measure_label_anchor`），只是坐标换物理像素。
    Tool::Measure =>
      if a.pts.length() >= 2 {
        let (ax, ay) = a.pts[0]
        let (bx, by) = a.pts[1]
        let (px0, py0) = map_xy(ax, ay, ox, oy, scale)
        let (px1, py1) = map_xy(bx, by, ox, oy, scale)
        @native-common.canvas_line(c, px0, py0, px1, py1, width~, rgb=a.rgb)
        for t in measure_ticks(ax, ay, bx, by) {
          let (p, q) = t
          let (tx0, ty0) = map_xy(p.0, p.1, ox, oy, scale)
          let (tx1, ty1) = map_xy(q.0, q.1, ox, oy, scale)
          @native-common.canvas_line(c, tx0, ty0, tx1, ty1, width~, rgb=a.rgb)
        }
        let label = measure_label(measure_length(ax, ay, bx, by))
        let size = MEASURE_FONT * scale
        let (tw, _) = @native-common.canvas_measure_text(label, size, bold=true) catch {
          _ => (0.0, 0.0)
        }
        let (lx, ly) = measure_label_anchor(ax, ay, bx, by)
        let (px, py) = map_xy(lx, ly, ox, oy, scale)
        @native-common.canvas_draw_text(
          c,
          label,
          px - (tw / 2.0).to_int(),
          py,
          size,
          bold=true,
          rgb=a.rgb,
        )
      }
    // 聚光灯（`T447`）：洞外四块压暗。洞的坐标是逻辑点，先乘 scale 换成物理
    // 像素；外框就是整张输出画布。四舍五入而不是截断，与 `map_points` 同口径
    // ——截断会让洞的右边/下边各少一格，压暗块与亮洞之间出现 1px 的暗线。
    Tool::Spotlight => {
      let bx1 = (sw : Int32).to_double()
      let by1 = (sh : Int32).to_double()
      let hole = Annot::{
        ..a,
        x0: (a.x0 - ox) * scale,
        y0: (a.y0 - oy) * scale,
        x1: (a.x1 - ox) * scale,
        y1: (a.y1 - oy) * scale,
      }
      for b in spotlight_bands(hole, 0.0, 0.0, bx1, by1) {
        let (x, y, w, h) = b
        let px = (x + 0.5).to_int()
        let py = (y + 0.5).to_int()
        let pw = maxi(1, (x + w + 0.5).to_int() - px)
        let ph = maxi(1, (y + h + 0.5).to_int() - py)
        @native-common.canvas_fill_rect(
          c,
          px,
          py,
          pw,
          ph,
          rgb=0x000000,
          alpha=spotlight_alpha(),
        )
      }
    }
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
/// 水印烧入（`T478`）：与预览同一份 `watermark_centers`，坐标是**输出画布**
/// 逻辑原点，字号/间距按 `scale` 换成物理像素。旋转走画布 `canvas_rotate`
/// （save/translate/rotate/draw/restore），三端同一套语义。
fn draw_watermark_baked(
  c : @native-common.Canvas,
  wm : Watermark,
  region : Rect,
  scale : Double,
) -> Unit raise @moonui.UiError {
  let px_size = wm.size.to_double() * scale
  let (tw, th) = @native-common.canvas_measure_text(wm.text, px_size)
  for (cx, cy) in watermark_centers(region.width(), region.height(), wm.gap) {
    @native-common.canvas_save(c)
    @native-common.canvas_translate(
      c,
      (cx * scale).to_int(),
      (cy * scale).to_int(),
    )
    @native-common.canvas_rotate(c, wm.angle.to_double())
    @native-common.canvas_draw_text_alpha(
      c,
      wm.text,
      -(tw / 2.0).to_int(),
      -(th / 2.0).to_int(),
      px_size,
      rgb=wm_color(wm),
      alpha=wm.alpha,
      family=wm.font,
      font_name=wm.font_name,
    )
    @native-common.canvas_restore(c)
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
  src : @native-common.Canvas?,
  watermark : Watermark?,
) -> Bytes raise @moonui.UiError {
  @native-common.canvas_begin_frame(c, w, h)
  // 底图：整张图正立贴在画布上、左上角偏移 (-x,-y)，越界的部分由画布自己
  // 裁掉——这样就不需要"先裁再贴"两步，也就少一处能算错的地方。
  @native-common.canvas_draw_image_upright(c, png, -x, -y, iw, ih)
  // 水印（`T478`）：底图之上、标注之下。这一段必须与水印烧入路径共用
  // `watermark_centers` 与同一套旋转——预览与保存才不会是两张图。
  match watermark {
    Some(wm) =>
      if wm.enabled && wm.text.length() > 0 {
        draw_watermark_baked(c, wm, region, scale)
      }
    None => ()
  }
  let mut i = 0
  while i < annots.length() {
    draw_baked(c, annots[i], region.x0, region.y0, scale, src, w, h)
    i = i + 1
  }
  @native-common.canvas_end_frame(c)
  @native-common.canvas_export_png(c, 0, 0, w, h)
}

///|
/// 备一块"只有底图"的画布（马赛克取块色用）。
///
/// 为什么不能直接从烧入那块画布读：它上面已经叠了先画的标注，块平均会把
/// 那些标注也平均进去——马赛克应该吃掉底下的东西，而不是吃自己。代价是
/// 多解一次图、多一次 `begin_frame`/`end_frame`，只在有马赛克时发生。
fn make_mosaic_src(
  png : Bytes,
  iw : Int32,
  ih : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> @native-common.Canvas? {
  let s = @native-common.canvas_create() catch { _ => return None }
  let ok = draw_src_frame(s, png, iw, ih, x, y, w, h) catch { _ => false }
  if ok {
    Some(s)
  } else {
    @native-common.canvas_destroy(s) catch {
      _ => ()
    }
    None
  }
}

///|
fn draw_src_frame(
  s : @native-common.Canvas,
  png : Bytes,
  iw : Int32,
  ih : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Bool raise @moonui.UiError {
  @native-common.canvas_begin_frame(s, w, h)
  @native-common.canvas_draw_image_upright(s, png, -x, -y, iw, ih)
  @native-common.canvas_end_frame(s)
  true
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
  watermark~ : Watermark? = None,
) -> Bytes {
  if png.length() < 24 {
    return b""
  }
  let (x, y, w, h) = region_px(region, scale, iw, ih)
  if w <= 0 || h <= 0 {
    return b""
  }
  let c = @native-common.canvas_create() catch { _ => return b"" }
  let src = if has_mosaic(annots) {
    make_mosaic_src(png, iw, ih, x, y, w, h)
  } else {
    None
  }
  let out = bake_into(
    c, png, iw, ih, x, y, w, h, region, scale, annots, src, watermark,
  ) catch {
    _ => b""
  }
  @native-common.canvas_destroy(c) catch {
    _ => ()
  }
  match src {
    Some(s) => @native-common.canvas_destroy(s) catch { _ => () }
    None => ()
  }
  out
}
