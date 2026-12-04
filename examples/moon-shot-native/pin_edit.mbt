///|
/// 贴图编辑（`T462`）：把主窗口的标注能力搬到贴图窗上。
///
/// 分工与 `pin.mbt` 一致：这里放"会话状态 + 纯计算 + 绘制"，窗口事件与
/// 窗口动作（保存 / 复制 / 关闭）留在 `main.mbt`。坐标口径与主窗口一样是
/// **图像逻辑坐标**（`iw / scale`），烧入时再乘回 `scale`。

///|
/// 贴图窗底部工具栏的高度（逻辑点）：两行 30pt 的格子 + 间距 + 底部状态行。
pub const PIN_BAR_H : Double = 94.0

///|
/// 工具栏底部状态行占的高度（逻辑点）。剩下的 `PIN_BAR_H - PIN_STATUS_H`
/// 给按钮——布局与状态行共用这一个分界，别在绘制里另写一个数。
pub const PIN_STATUS_H : Double = 22.0

///|
/// 工具栏每行的格数。16 个工具 + 9 个动作 = 25 格，13 列排两行（13 + 12）。
pub const PIN_BAR_COLS : Int32 = 13

///|
/// 工具栏上的一格动作。工具格与动作格共用一套布局与命中，避免"画的地方
/// 与判的地方各算一遍"——那是这类界面最经典的错位来源。
#derive(Debug, Eq)
pub enum PinAction {
  UseTool(Tool)
  Undo
  Redo
  CycleColor
  CycleWidth
  Split
  Merge
  Copy
  Save
  Close
}

///|
/// 贴图窗的拖动状态。
///
/// `Moving` 记的是**按下那一刻**的全局光标物理坐标与窗口物理原点：移动中
/// 每帧按"当前全局光标 − 按下光标"算位移。不能用窗口内坐标——窗跟着光标
/// 走，窗口内坐标几乎不变，看起来就是"拖一下就停"。
/// `Drawing` 的两点是图像逻辑坐标；`MovingAnnots` 记的是按下的落点，用来算
/// 已选中标注的位移。
pub enum PinDrag {
  Idle
  Moving(Int32, Int32, Int32, Int32)
  Drawing(Double, Double)
  MovingAnnots(Double, Double)
}

///|
/// 一张贴图的编辑会话。窗口句柄与两个自绘面都留在这里：绘制回调按句柄
/// 找回会话，重画只重画自己那一块。
pub struct PinSession {
  win : @moonui.Window[@native-common.NativeBackend]
  /// 图像区自绘面（标注画在它上面，键盘/输入法也挂在它所在窗口）。
  canvas : @moonui.Widget[@native-common.NativeBackend]
  /// 底部工具栏自绘面。
  bar : @moonui.Widget[@native-common.NativeBackend]
  /// 窗口逻辑尺寸（含工具栏）。管理页显示的就是它。
  mut pw : Double
  mut ph : Double
  /// 这张贴图的 PNG（已含主窗口的标注）。
  png : Bytes
  /// 解码后的画布：只给马赛克取块色用。解不出来时马赛克不画。
  img : @native-common.Canvas?
  iw : Int32
  ih : Int32
  scale : Double
  mut tool : Tool
  /// 这张贴图创建时的快捷键表（`T465`）：改键后新建的贴图用新表，已开的
  /// 保持创建时那份（换表要重画/重绑，不为了改一颗键去翻所有贴图窗）。
  keymap : KeyMap
  mut color : Int32
  mut width : Int32
  mut font : Int32
  hist : History
  mut pending : Annot?
  mut pen_pts : Array[(Double, Double)]
  /// 等正文的气泡框（与主窗口同一条：空正文丢掉框）。
  mut bubble : Annot?
  mut edit : TextEdit?
  mut drag : PinDrag
  mut status : String
  /// 选中的标注下标（升序）。点选只选一条；删除/移动都按这张表来。
  mut sel : Array[Int32]
  /// 拖动开始那一刻的选中标注快照。每帧都拿它 + 总位移重算，避免逐帧累加
  /// 产生漂移（与主窗口 `sel_bases` 同一条理由）。
  mut sel_bases : Array[Annot]
  /// 切分段数（`+`/`-` 调整，切分动作按它切）。
  mut parts : Int32
  /// 「关」按过一次、等第二次确认。有标注时才启用，任何别的操作都会解除。
  mut close_armed : Bool
}

///|
/// 工具栏的动作顺序（唯一来源）：16 个工具 + 9 个动作。
pub fn pin_bar_slots() -> Array[PinAction] {
  let out : Array[PinAction] = []
  for t in tool_all() {
    out.push(PinAction::UseTool(t))
  }
  out.push(PinAction::Undo)
  out.push(PinAction::Redo)
  out.push(PinAction::CycleColor)
  out.push(PinAction::CycleWidth)
  out.push(PinAction::Split)
  out.push(PinAction::Merge)
  out.push(PinAction::Copy)
  out.push(PinAction::Save)
  out.push(PinAction::Close)
  out
}

///|
/// 工具栏布局：13 列排两行，按钮区在状态行之上的高度里居中；格宽随窗口
/// 自适应（窄窗最小 12pt，绘制时改单字标签）。返回每格 `[x,y,w,h]`。
pub fn pin_bar_layout(
  vw : Double,
  bar_h : Double,
) -> Array[(Double, Double, Double, Double)] {
  let slots = pin_bar_slots()
  let n = slots.length()
  let cols = PIN_BAR_COLS
  let rows = (n + cols - 1) / cols
  let pad = 6.0
  let gap = 4.0
  let ch = 30.0
  let avail = vw - 2.0 * pad - (cols - 1).to_double() * gap
  let cw = clampf(avail / cols.to_double(), 12.0, 34.0)
  let total_w = cols.to_double() * cw + (cols - 1).to_double() * gap + 2.0 * pad
  let x0 = (vw - total_w) / 2.0
  let total_h = rows.to_double() * ch + (rows - 1).to_double() * gap
  let area_h = maxf(bar_h - PIN_STATUS_H, total_h)
  let y0 = maxf(pad, (area_h - total_h) / 2.0)
  let out : Array[(Double, Double, Double, Double)] = []
  let mut i = 0
  while i < n {
    let r = i / cols
    let c = i % cols
    out.push(
      (x0 + c.to_double() * (cw + gap), y0 + r.to_double() * (ch + gap), cw, ch),
    )
    i = i + 1
  }
  out
}

///|
/// 命中工具栏的哪一格。`None` = 点在工具栏外。
pub fn pin_bar_hit(
  vw : Double,
  bar_h : Double,
  x : Double,
  y : Double,
) -> PinAction? {
  let cells = pin_bar_layout(vw, bar_h)
  let slots = pin_bar_slots()
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if x >= cx && x < cx + cw && y >= cy && y < cy + ch {
      return Some(slots[i])
    }
    i = i + 1
  }
  None
}

///|
/// 轮换下一档（颜色 / 线宽 / 字号共用）：到末尾回到 0，负下标归 0。
pub fn pin_cycle_next(i : Int32, n : Int32) -> Int32 {
  if n <= 0 {
    0
  } else if i < 0 {
    0
  } else if i >= n - 1 {
    0
  } else {
    i + 1
  }
}

///|
/// 视图落点与缩放：返回 `(ox, oy, k)`。`k` = 视图里的一个图像逻辑点占几个
/// 视图点（初始开窗是 1，滚轮放大后 > 1）。图铺得比视口小/大时由
/// `fit_rect` 居中。
pub fn pin_fit(
  iw : Int32,
  ih : Int32,
  scale : Double,
  vw : Double,
  vh : Double,
) -> (Double, Double, Double) {
  let (ox, oy, dw, _dh) = fit_rect(iw, ih, vw, vh)
  let mut k = 1.0
  if iw > 0 && scale > 0.0 {
    k = dw * scale / iw.to_double()
  }
  (ox, oy, k)
}

///|
/// 视图坐标 → 图像逻辑坐标，并夹进图像范围。与 `pin_fit` 互逆。
pub fn pin_view_to_image(
  iw : Int32,
  ih : Int32,
  scale : Double,
  vw : Double,
  vh : Double,
  vx : Double,
  vy : Double,
) -> (Double, Double) {
  let (ox, oy, k) = pin_fit(iw, ih, scale, vw, vh)
  if k <= 0.0 || scale <= 0.0 {
    return (0.0, 0.0)
  }
  let lw = iw.to_double() / scale
  let lh = ih.to_double() / scale
  (clampf((vx - ox) / k, 0.0, lw), clampf((vy - oy) / k, 0.0, lh))
}

///|
/// 图像逻辑坐标的标注 → 视图坐标的标注：坐标、采样点与 `width` 一起乘 `k`
/// 加偏移。字号 / 常量字号由 `draw_annot` 的 `view_k` 负责，这里不重复乘。
pub fn pin_view_annot(a : Annot, k : Double, ox : Double, oy : Double) -> Annot {
  let pts : Array[(Double, Double)] = []
  for p in a.pts {
    pts.push((p.0 * k + ox, p.1 * k + oy))
  }
  Annot::{
    ..a,
    width: a.width * k,
    x0: a.x0 * k + ox,
    y0: a.y0 * k + oy,
    x1: a.x1 * k + ox,
    y1: a.y1 * k + oy,
    pts,
  }
}

///|
/// 物理像素 → 视图点（马赛克块落位）。`s` 是"视图点 / 物理像素"。
pub fn pin_phys_to_view(v : Double, s : Double, o : Double) -> Double {
  o + v * s
}

///|
/// 文字标注的估算宽度：纯计算里没有字体度量，按 `0.95 × 字号 × 字数` 估。
/// 命中与选框都用它；宁可略微多算一点，也别让用户点不到自己写的字。
pub fn pin_text_width(a : Annot) -> Double {
  // 多行（`T463`）：取最长的一行；`\n` 不占宽度。
  let mut w = 0.0
  for raw in a.text.split("\n") {
    w = maxf(w, text_est_width(raw.to_owned(), a.width))
  }
  w
}

///|
/// 命中一条已有标注（从后往前，后画的在上面）。文字按估算宽度判，其余走
/// `Annot::hit_test` 的精确距离/包围盒判据。
pub fn pin_annot_at(
  items : Array[Annot],
  x : Double,
  y : Double,
  tol : Double,
) -> Int32? {
  let mut i = items.length() - 1
  while i >= 0 {
    let a = items[i]
    let hit = if a.kind == Tool::Text {
      x >= a.x0 - tol &&
      x <= a.x0 + pin_text_width(a) + tol &&
      y >= a.y0 - tol &&
      y <= a.y1 + tol
    } else {
      a.hit_test(x, y, tol)
    }
    if hit {
      return Some(i)
    }
    i = i - 1
  }
  None
}

///|
/// 选中框（视图坐标）：包围盒 + 3pt 内边距。文字用估算宽度，其余用标注
/// 自己的包围盒——画与判（`pin_annot_at`）用同一份宽度来源。
pub fn pin_view_box(
  a : Annot,
  k : Double,
  ox : Double,
  oy : Double,
) -> (Double, Double, Double, Double) {
  let w = if a.kind == Tool::Text { pin_text_width(a) } else { a.x1 - a.x0 }
  (
    a.x0 * k + ox - 3.0,
    a.y0 * k + oy - 3.0,
    maxf(2.0, w * k) + 6.0,
    maxf(2.0, (a.y1 - a.y0) * k) + 6.0,
  )
}

///|
/// 画一张贴图的图像区：边框/提示（复用 `paint_pin`）→ 标注 → 预览 → 文字。
fn paint_pin_annot(
  dl : @moonui.DrawList,
  measure : (String, Double, Bool) -> (Double, Double),
  a : Annot,
  s : PinSession,
  k : Double,
  ox : Double,
  oy : Double,
  vw : Double,
  vh : Double,
) -> Unit {
  match a.kind {
    // 马赛克要读底图取块色，且 `draw_annot` 那支假设"视图坐标 == 逻辑坐标"，
    // 缩放后必须在这里按物理像素单独映射。其余工具直接走视图化的副本。
    Tool::Mosaic => paint_pin_mosaic(dl, a, s, k, ox, oy)
    Tool::MosaicBrush => paint_pin_mosaic_brush(dl, a, s, k, ox, oy)
    _ => {
      let va = pin_view_annot(a, k, ox, oy)
      draw_annot(dl, measure, va, None, vw.to_int(), vh.to_int(), 1.0, view_k=k)
    }
  }
}

///|
/// 矩形马赛克：与主窗口同一份 `mosaic_blocks`，只把块从物理像素映射到视图。
fn paint_pin_mosaic(
  dl : @moonui.DrawList,
  a : Annot,
  s : PinSession,
  k : Double,
  ox : Double,
  oy : Double,
) -> Unit {
  match s.img {
    Some(src) => {
      let px0 = (a.x0 * s.scale).to_int()
      let py0 = (a.y0 * s.scale).to_int()
      let pw = maxi(1, ((a.x1 - a.x0) * s.scale).to_int())
      let ph = maxi(1, ((a.y1 - a.y0) * s.scale).to_int())
      let blocks = mosaic_blocks(
        src,
        s.iw,
        s.ih,
        px0,
        py0,
        pw,
        ph,
        a.width,
        s.scale,
      )
      let vk = if s.scale > 0.0 { k / s.scale } else { 1.0 }
      for b in blocks {
        let (bx, by, bw, bh, rgb) = b
        dl.fill_rect(
          pin_phys_to_view(bx.to_double(), vk, ox),
          pin_phys_to_view(by.to_double(), vk, oy),
          bw.to_double() * vk + 0.5,
          bh.to_double() * vk + 0.5,
          rgb~,
        )
      }
    }
    None => ()
  }
}

///|
/// 涂抹马赛克：笔画覆盖的格与主窗口同一份 `mosaic_brush_cells`。
fn paint_pin_mosaic_brush(
  dl : @moonui.DrawList,
  a : Annot,
  s : PinSession,
  k : Double,
  ox : Double,
  oy : Double,
) -> Unit {
  match s.img {
    Some(src) => {
      let cells = mosaic_brush_cells(
        map_points_frac(a.pts, 0.0, 0.0, s.scale),
        a.width * s.scale,
        mosaic_block_px(s.iw, s.ih, (12.0 * s.scale).to_int(), MAX_MOSAIC_CELLS),
        s.iw,
        s.ih,
      )
      let vk = if s.scale > 0.0 { k / s.scale } else { 1.0 }
      for c in cells {
        let (bx, by, bw, bh) = c
        let rgb = mosaic_cell_rgb(src, bx, by, bw, bh)
        dl.fill_rect(
          pin_phys_to_view(bx.to_double(), vk, ox),
          pin_phys_to_view(by.to_double(), vk, oy),
          bw.to_double() * vk + 0.5,
          bh.to_double() * vk + 0.5,
          rgb~,
        )
      }
    }
    None => ()
  }
}

///|
/// 贴图图像区的绘制回调。
pub fn paint_pin_edit(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  s : PinSession,
) -> Unit {
  paint_pin(dl, env)
  let vw = env.size.width
  let vh = env.size.height
  let (ox, oy, k) = pin_fit(s.iw, s.ih, s.scale, vw, vh)
  let measure = fn(t : String, sz : Double, b : Bool) {
    env.measure_text(t, sz, b)
  }
  let items = s.hist.items()
  for a in items {
    paint_pin_annot(dl, measure, a, s, k, ox, oy, vw, vh)
  }
  match s.pending {
    Some(a) => paint_pin_annot(dl, measure, a, s, k, ox, oy, vw, vh)
    None => ()
  }
  // 选中框画在标注之上、文字编辑之下：编辑中的落点不该被框盖住。
  for si in s.sel {
    if si >= 0 && si < items.length() {
      let (bx, by, bw, bh) = pin_view_box(items[si], k, ox, oy)
      dl.stroke_rect(bx, by, bw, bh, width=1.5, rgb=0x4C9AFF)
    }
  }
  match s.edit {
    Some(e) =>
      draw_text_edit(
        dl,
        env,
        pin_view_edit(e, k, ox, oy),
        maxf(8.0, (s.iw.to_double() - e.x) * k - 8.0),
      )
    None => ()
  }
}

///|
/// 编辑中的文字 → 视图坐标的副本（`draw_text_edit` 只认它拿到的坐标）。
fn pin_view_edit(
  e : TextEdit,
  k : Double,
  ox : Double,
  oy : Double,
) -> TextEdit {
  TextEdit::{
    x: e.x * k + ox,
    y: e.y * k + oy,
    size: e.size * k,
    text: e.text,
    marked: e.marked,
    caret: e.caret,
    proxy: e.proxy,
    align: e.align,
    bold: e.bold,
    italic: e.italic,
  }
}

///|
/// 工具栏上的文案。
fn pin_action_label(a : PinAction) -> String {
  match a {
    PinAction::UseTool(t) =>
      if t == Tool::Select {
        "移动"
      } else {
        t.label()
      }
    PinAction::Undo => "撤销"
    PinAction::Redo => "重做"
    PinAction::CycleColor => "颜色"
    PinAction::CycleWidth => "粗细"
    PinAction::Split => "切分"
    PinAction::Merge => "拼合"
    PinAction::Copy => "复制"
    PinAction::Save => "保存"
    PinAction::Close => "关闭"
  }
}

///|
/// 窄窗（格宽 < 22pt）用的单字标签：两字在 12–20pt 的格子里会挤成一团，
/// 单字配 8pt 字号还能认。
fn pin_action_short(a : PinAction) -> String {
  match a {
    PinAction::UseTool(t) =>
      match t {
        Tool::Select => "移"
        Tool::Rect => "矩"
        Tool::Ellipse => "椭"
        Tool::Arrow => "箭"
        Tool::Line => "线"
        Tool::Pen => "笔"
        Tool::Highlighter => "亮"
        Tool::Mosaic => "马"
        Tool::MosaicBrush => "涂"
        Tool::Number => "号"
        Tool::Text => "字"
        Tool::Spotlight => "光"
        Tool::Measure => "距"
        Tool::Bracket => "括"
        Tool::Angle => "角"
        Tool::SpeechBubble => "泡"
      }
    PinAction::Undo => "撤"
    PinAction::Redo => "重"
    PinAction::CycleColor => "色"
    PinAction::CycleWidth => "粗"
    PinAction::Split => "切"
    PinAction::Merge => "拼"
    PinAction::Copy => "复"
    PinAction::Save => "存"
    PinAction::Close => "关"
  }
}

///|
/// 贴图底部工具栏的绘制回调。当前工具高亮；撤销/重做不可用时压暗；
/// 颜色格带一个当前色小圆点、粗细格带一条当前粗细的横线。
pub fn paint_pin_bar(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  s : PinSession,
  theme : Theme,
) -> Unit {
  let vw = env.size.width
  let vh = env.size.height
  let ui = chrome(theme)
  dl.fill_rect(0.0, 0.0, vw, vh, rgb=ui.panel_bg, alpha=240)
  dl.fill_rect(0.0, 0.0, vw, 1.0, rgb=0x3A4A63)
  let cells = pin_bar_layout(vw, vh)
  let slots = pin_bar_slots()
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    let act = slots[i]
    let active = match act {
      PinAction::UseTool(t) => s.tool == t
      _ => false
    }
    if active {
      dl.fill_rect(cx, cy, cw, ch, radius=7.0, rgb=ui.accent)
    }
    let enabled = match act {
      PinAction::Undo => s.hist.can_undo()
      PinAction::Redo => s.hist.can_redo()
      _ => true
    }
    if !enabled {
      dl.fill_rect(cx, cy, cw, ch, radius=7.0, rgb=0x0B0D12, alpha=90)
    }
    let narrow = cw < 22.0
    let label = if narrow {
      pin_action_short(act)
    } else {
      pin_action_label(act)
    }
    let fs = if narrow { 8.0 } else if cw < 30.0 { 8.5 } else { 10.0 }
    let (tw, th) = env.measure_text(label, fs, true)
    let color = if active {
      0xFFFFFF
    } else if !enabled {
      0x5A6473
    } else {
      ui.dim_text
    }
    dl.text(
      label,
      cx + (cw - tw) / 2.0,
      cy + (ch - th) / 2.0,
      size=fs,
      bold=true,
      rgb=color,
    )
    // 颜色格：右上角一个当前色小点；粗细格：底部一条当前粗细的横线。
    // 窄格的文字已经占满，小点只在放得下时才画。
    match act {
      PinAction::CycleColor =>
        if cw >= 26.0 {
          dl.fill_rect(
            cx + cw - 9.0,
            cy + 3.0,
            6.0,
            6.0,
            radius=2.0,
            rgb=style_color_at(s.tool, s.color),
          )
        }
      PinAction::CycleWidth => {
        let w = style_width_at(s.tool, s.width, s.font)
        dl.fill_rect(
          cx + 4.0,
          cy + ch - 7.0,
          maxf(1.0, cw - 8.0),
          clampf(w, 1.0, 4.0),
          rgb=ui.dim_text,
        )
      }
      _ => ()
    }
    i = i + 1
  }
  // 底部状态行：关闭确认 > 选中提示 > 动作反馈 > 默认提示。
  let hint = if s.close_armed {
    s.status
  } else if s.sel.length() > 0 {
    "已选 \{s.sel.length()} 条 · Delete 删除 · 方向键微调 · Esc 取消选择"
  } else if s.status == "" {
    "点工具开始标注 · 「移动」在空白处拖窗 · ⌘Z 撤销"
  } else {
    s.status
  }
  let (sw, sh) = env.measure_text(hint, 10.0, false)
  let _ = sw
  dl.text(
    hint,
    8.0,
    vh - sh - 4.0,
    size=10.0,
    rgb=if s.sel.length() > 0 { 0xB8C4D6 } else { ui.dim_text },
  )
}

///|
/// 开始一段文字编辑（贴图窗坐标系：图像逻辑坐标）。输入法代理挂在贴图窗上，
/// 代理框按物理像素摆（乘 `scale`）。
pub fn pin_text_start(s : PinSession, x : Double, y : Double) -> Unit {
  let size = style_font_at(s.font)
  let font_px = maxi(8, (size * s.scale + 0.5).to_int())
  let line_px = maxi(8, (size * TEXT_LINE * s.scale + 0.5).to_int())
  let rc = @native-common.window_ime_begin(
    s.win.handle(),
    (x * s.scale).to_int(),
    (y * s.scale).to_int(),
    font_px,
    line_px,
    font_px,
  )
  let proxy = rc == 0
  if proxy {
    @native-common.window_ime_set_state(s.win.handle(), "", 0)
  }
  s.edit = Some(TextEdit::new(x, y, proxy, size))
  s.status = if proxy {
    "输入文字…"
  } else {
    "输入文字（无输入法：仅 ASCII）"
  }
  s.canvas.repaint() catch {
    _ => ()
  }
}

///|
/// 收尾文字：先把代理的最后一段镜像过来（泵是 33ms 一拍，Enter 前那颗键可能
/// 还没到），再落章。气泡提交正文，普通文字走 `to_annot`。
pub fn pin_text_commit(s : PinSession) -> Unit {
  match s.edit {
    None => ()
    Some(e) => {
      if e.proxy {
        let _ = e.mirror(
          @native-common.window_ime_text(s.win.handle()),
          @native-common.window_ime_marked(s.win.handle()),
          @native-common.window_ime_caret(s.win.handle()),
        )
        @native-common.window_ime_end(s.win.handle())
      }
      match s.bubble {
        Some(b) => {
          s.bubble = None
          if e.text.length() > 0 {
            s.hist.push(Annot::{ ..b, text: e.text, })
            s.status = "已加气泡（\{e.text.length()} 字）"
          } else {
            s.status = "空气泡，没落下"
          }
        }
        None =>
          match e.to_annot(style_color_at(Tool::Text, s.color)) {
            Some(a) => {
              s.hist.push(a)
              s.status = "已加文字（\{a.text.length()} 字）"
            }
            None => s.status = "空文字，没落下"
          }
      }
      s.edit = None
      s.canvas.repaint() catch {
        _ => ()
      }
    }
  }
}

///|
/// 取消文字（Esc）：代理 resign，连悬着的气泡框一起丢掉。
pub fn pin_text_cancel(s : PinSession) -> Unit {
  match s.edit {
    None => ()
    Some(e) => {
      if e.proxy {
        @native-common.window_ime_end(s.win.handle())
      }
      s.edit = None
      s.bubble = None
      s.status = "已取消这段文字"
      s.canvas.repaint() catch {
        _ => ()
      }
    }
  }
}
