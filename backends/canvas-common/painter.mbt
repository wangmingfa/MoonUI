///|
/// 画布门面（§52.2）：绘制配方的唯一入口形状。真实现（canvas-macos 后端）
/// 把 `moonui_canvas_*` ABI 适配进来（含 Scale 的逻辑→物理换算，§30）；
/// 测试用 `RecordCanvas` 录调用序列逐条比（§52.4 的录制式判据）。

///|
/// 坐标一律逻辑像素；颜色 0xRRGGBB（与皮肤通道同一口径），alpha 0..255
/// 走独立参数（T98② 毛玻璃起；255=不透明，与旧口径逐位一致）。
pub(open) trait Painter {
  /// 圆角矩形填充。radius=0 是直角；alpha 0..255（255 不透明）。
  fn fill_rect(
    self : Self,
    x : Double,
    y : Double,
    w : Double,
    h : Double,
    radius : Double,
    rgb : Int32,
    alpha : Int32,
  ) -> Unit raise @moonui.UiError
  /// 区域模糊（T98② 毛玻璃的"毛"）：对 (x,y,w,h) 那块已画内容做原地高斯
  /// 近似模糊。radius 是逻辑像素；0 是恒等。毛玻璃配方先调它再叠半透底。
  fn blur_region(
    self : Self,
    x : Double,
    y : Double,
    w : Double,
    h : Double,
    radius : Double,
  ) -> Unit raise @moonui.UiError
  /// 圆角矩形描边。width 是描边宽。
  fn stroke_rect(
    self : Self,
    x : Double,
    y : Double,
    w : Double,
    h : Double,
    radius : Double,
    width : Double,
    rgb : Int32,
  ) -> Unit raise @moonui.UiError
  /// 垂直线性渐变（上→下）。stops 是 (0..1 位置, 0xRRGGBB)。
  fn fill_linear(
    self : Self,
    x : Double,
    y : Double,
    w : Double,
    h : Double,
    stops : Array[(Double, Int32)],
  ) -> Unit raise @moonui.UiError
  /// 投影状态：设了之后填充带影，直到 restore 或 blur=0 清零。
  fn shadow(self : Self, dx : Double, dy : Double, blur : Double, rgb : Int32) -> Unit raise @moonui.UiError
  fn line(
    self : Self,
    x0 : Double,
    y0 : Double,
    x1 : Double,
    y1 : Double,
    width : Double,
    rgb : Int32,
  ) -> Unit raise @moonui.UiError
  /// 圆弧描边（`T109`）。角度单位是度，0° = 三点钟、顺时针为正；端点方头
  /// （想圆头就自己补两个圆，别把"端点形状"这种策略埋进原语里）。
  fn stroke_arc(
    self : Self,
    cx : Double,
    cy : Double,
    r : Double,
    start_deg : Double,
    sweep_deg : Double,
    width : Double,
    rgb : Int32,
  ) -> Unit raise @moonui.UiError
  /// 闭合多边形填充（`T109`）。顶点表是首尾相连的轮廓——最后一点自动连回
  /// 第一点。少于 3 点画不出面积，那种调用什么都不画。
  fn fill_polygon(
    self : Self,
    points : Array[(Double, Double)],
    rgb : Int32,
    alpha : Int32,
  ) -> Unit raise @moonui.UiError
  /// 文本绘制（y 是顶边）。度量走 Painter::measure_text——同一个实现
  /// 必须保证"量出来的就是画出来的"（adapter.h 画布段的契约）。
  fn text(
    self : Self,
    text : String,
    x : Double,
    y : Double,
    size : Double,
    bold : Bool,
    rgb : Int32,
  ) -> Unit raise @moonui.UiError
  /// 带透明度的文本（`T480`/`T481`/`T484`）：与 `text` 同参，多一个 alpha
  /// （0..255）、family（字体档位）、font_name（任意已装字族，空串 = 用档位）。
  /// alpha=255、family=0、font_name="" 的实现必须与 `text` 逐像素一致；后端
  /// 不认就按最接近的默认画（半透明/换字是排版选项，不该让一条文本整段消失）。
  fn text_alpha(
    self : Self,
    text : String,
    x : Double,
    y : Double,
    size : Double,
    bold : Bool,
    rgb : Int32,
    alpha : Int32,
    family : Int32,
    font_name : String,
  ) -> Unit raise @moonui.UiError
  /// 斜体文本（`T463`）：与 `text` 同参，只是字形倾斜。后端不认就按 `text`
  /// 画（默认回退）——斜体是排版选项，不该让一条文本整段消失。
  fn text_italic(
    self : Self,
    text : String,
    x : Double,
    y : Double,
    size : Double,
    bold : Bool,
    rgb : Int32,
  ) -> Unit raise @moonui.UiError
  /// 等宽数字文本绘制（`T419`）：与 `text` 同参同行为，只是文本带 tabular-nums
  /// 字距特性（数字同宽，网页 `.tabular-nums`）。后端不认这条的按 `text` 画
  /// （默认回退）。
  fn text_tabular(
    self : Self,
    text : String,
    x : Double,
    y : Double,
    size : Double,
    bold : Bool,
    rgb : Int32,
  ) -> Unit raise @moonui.UiError
  /// 带字距的文本绘制（`T415`）：`kern` 是每字的水平推进补偿（CSS px，负值收紧）。
  /// 与 `text` 同参，多一个 `kern`；kern=0 的实现必须与 `text` 逐像素一致。
  fn text_kern(
    self : Self,
    text : String,
    x : Double,
    y : Double,
    size : Double,
    bold : Bool,
    rgb : Int32,
    kern : Double,
  ) -> Unit raise @moonui.UiError
  /// 多 run 连续排字（`T416`）：整行一段、run 间自然推进、行内 CJK 顿号全宽。
  /// `runs` 每项 (文本, rgb, 粗体, kern)；x/y 是整行顶边。
  fn text_runs(
    self : Self,
    runs : Array[(String, Int32, Bool, Double)],
    x : Double,
    y : Double,
    size : Double,
  ) -> Unit raise @moonui.UiError
  /// 文本度量（宽, 高），与本实现的字体/字号对应。
  fn measure_text(self : Self, text : String, size : Double, bold : Bool) -> (
    Double,
    Double,
  ) raise @moonui.UiError
  /// 等宽数字文本度量（`T419`）：与 `measure_text` 同参同行为，只是文本带
  /// tabular-nums（数字同宽）。后端不认这条的按 `measure_text`（默认回退）。
  fn measure_text_tabular(
    self : Self,
    text : String,
    size : Double,
    bold : Bool,
  ) -> (Double, Double) raise @moonui.UiError
  /// 位图贴图（bytes 是平台认得的图像编码，解码归实现）。缩放到给定矩形。
  fn draw_image(
    self : Self,
    bytes : Bytes,
    x : Double,
    y : Double,
    w : Double,
    h : Double,
  ) -> Unit raise @moonui.UiError
  /// 状态栈：配方的 hover/press 差异靠它包住，出界自动还原。
  fn save(self : Self) -> Unit raise @moonui.UiError
  fn restore(self : Self) -> Unit raise @moonui.UiError
  /// 裁剪区：之后的绘制只落在 (x,y,w,h) 内（与 save/restore 配对，restore
  /// 还原裁剪）。滚动视口裁剪用它把文档区子树锁回最近 Scroll 的视口里
  /// （T98②）——滚出视口的行不画。
  fn clip_rect(self : Self, x : Double, y : Double, w : Double, h : Double) -> Unit raise @moonui.UiError
  /// 平移坐标系（与 save/restore 配对，restore 还原）。`T101` 用它把一份
  /// **控件局部**的自定义绘制清单搬到窗口绝对坐标上——清单里没有绝对坐标的
  /// 概念，重放方负责给一个原点。
  fn translate(self : Self, dx : Double, dy : Double) -> Unit raise @moonui.UiError
  /// 旋转坐标系（`T478`）：绕当前原点顺时针转 `degrees`，受 save/restore 管。
  fn rotate(self : Self, degrees : Double) -> Unit raise @moonui.UiError
}

///|
/// 录制式画布：把每次调用记成一行（"fill_rect 10 10 40 40 r8 0xFF0000"），
/// 测试拿整张序列表逐条比。逻辑像素原样记录——换算是真实现的事，录制器
/// 对坐标不做任何加工，断言的就是配方说了什么。
pub(all) struct RecordCanvas {
  mut log : Array[String]
  /// 度量的假账：RecordCanvas 没有字体，按"每字符 8×字号/16"给确定性
  /// 尺寸（与 mock 的启发式同一条思路，§18），够配方断言用。
  mut measure_calls : Int32
}

///|
pub fn RecordCanvas::RecordCanvas() -> RecordCanvas {
  { log: [], measure_calls: 0, }
}

///|
/// 取整条录制序列（测试断言口）。
pub fn RecordCanvas::lines(self : RecordCanvas) -> Array[String] {
  self.log
}

///|
fn fmt(v : Double) -> String {
  // 去掉整数的 ".0"，让断言行干净
  if v == v.floor() && v < 1000000000000000.0 {
    v.to_int().to_string()
  } else {
    // 配方里有 (h-th)/2 这类除不尽的账，抹掉浮点尾噪再记
    let r = (v * 1000.0).to_int().to_double() / 1000.0
    r.to_string()
  }
}

///|
fn hex(rgb : Int32) -> String {
  fn two(v : Int32) -> String {
    let hexs = "0123456789abcdef"
    let v = v & 0xFF
    "\{hexs[v / 16].to_char().unwrap()}\{hexs[v % 16].to_char().unwrap()}"
  }
  two(rgb >> 16) + two(rgb >> 8) + two(rgb)
}

///|
pub impl Painter for RecordCanvas with fn fill_rect(
  self,
  x,
  y,
  w,
  h,
  radius,
  rgb,
  alpha,
) -> Unit raise @moonui.UiError {
  // alpha=255（不透明）不记，保持旧断言行干净；半透才带 a 后缀
  let a = if alpha == 255 { "" } else { " a\{alpha}" }
  self.log.push(
    "fill_rect \{fmt(x)} \{fmt(y)} \{fmt(w)} \{fmt(h)} r\{fmt(radius)} #\{hex(rgb)}\{a}",
  )
}

///|
pub impl Painter for RecordCanvas with fn blur_region(self, x, y, w, h, radius) -> Unit raise @moonui.UiError {
  self.log.push(
    "blur_region \{fmt(x)} \{fmt(y)} \{fmt(w)} \{fmt(h)} r\{fmt(radius)}",
  )
}

///|
pub impl Painter for RecordCanvas with fn stroke_rect(
  self,
  x,
  y,
  w,
  h,
  radius,
  width,
  rgb,
) -> Unit raise @moonui.UiError {
  let line = "stroke_rect \{fmt(x)} \{fmt(y)} \{fmt(w)} \{fmt(h)} r\{fmt(radius)} w\{fmt(width)} #\{hex(rgb)}"
  self.log.push(line)
}

///|
pub impl Painter for RecordCanvas with fn fill_linear(self, x, y, w, h, stops) -> Unit raise @moonui.UiError {
  let mut parts = ""
  for i, s in stops {
    let sep = if i == 0 { "" } else { "," }
    parts = "\{parts}\{sep}\{fmt(s.0)}:#\{hex(s.1)}"
  }
  self.log.push(
    "fill_linear \{fmt(x)} \{fmt(y)} \{fmt(w)} \{fmt(h)} [\{parts}]",
  )
}

///|
pub impl Painter for RecordCanvas with fn shadow(self, dx, dy, blur, rgb) -> Unit raise @moonui.UiError {
  self.log.push("shadow \{fmt(dx)} \{fmt(dy)} b\{fmt(blur)} #\{hex(rgb)}")
}

///|
pub impl Painter for RecordCanvas with fn line(self, x0, y0, x1, y1, width, rgb) -> Unit raise @moonui.UiError {
  let line = "line \{fmt(x0)} \{fmt(y0)} \{fmt(x1)} \{fmt(y1)} w\{fmt(width)} #\{hex(rgb)}"
  self.log.push(line)
}

///|
pub impl Painter for RecordCanvas with fn stroke_arc(
  self,
  cx,
  cy,
  r,
  start_deg,
  sweep_deg,
  width,
  rgb,
) -> Unit raise @moonui.UiError {
  let line = "stroke_arc \{fmt(cx)} \{fmt(cy)} r\{fmt(r)} a\{fmt(start_deg)} s\{fmt(sweep_deg)} w\{fmt(width)} #\{hex(rgb)}"
  self.log.push(line)
}

///|
pub impl Painter for RecordCanvas with fn fill_polygon(self, points, rgb, alpha) -> Unit raise @moonui.UiError {
  let mut parts = ""
  for i, p in points {
    let sep = if i == 0 { "" } else { "," }
    parts = "\{parts}\{sep}\{fmt(p.0)},\{fmt(p.1)}"
  }
  self.log.push("fill_polygon [\{parts}] #\{hex(rgb)} a\{alpha}")
}

///|
pub impl Painter for RecordCanvas with fn text(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
) -> Unit raise @moonui.UiError {
  let weight = if bold { "bold" } else { "regular" }
  let line = "text \"\{text}\" \{fmt(x)} \{fmt(y)} s\{fmt(size)} \{weight} #\{hex(rgb)}"
  self.log.push(line)
}

///|
pub impl Painter for RecordCanvas with fn text_alpha(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
  alpha,
  family,
  font_name,
) -> Unit raise @moonui.UiError {
  let weight = if bold { "bold" } else { "regular" }
  let line = "text_alpha \"\{text}\" \{fmt(x)} \{fmt(y)} s\{fmt(size)} \{weight} #\{hex(rgb)} a\{alpha} f\{family} n\"\{font_name}\""
  self.log.push(line)
}

///|
pub impl Painter for RecordCanvas with fn text_italic(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
) -> Unit raise @moonui.UiError {
  let weight = if bold { "bold" } else { "regular" }
  let line = "text_italic \"\{text}\" \{fmt(x)} \{fmt(y)} s\{fmt(size)} \{weight} #\{hex(rgb)}"
  self.log.push(line)
}

///|
pub impl Painter for RecordCanvas with fn text_tabular(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
) -> Unit raise @moonui.UiError {
  let weight = if bold { "bold" } else { "regular" }
  let line = "text_tabular \"\{text}\" \{fmt(x)} \{fmt(y)} s\{fmt(size)} \{weight} #\{hex(rgb)}"
  self.log.push(line)
}

///|
pub impl Painter for RecordCanvas with fn text_kern(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
  kern,
) -> Unit raise @moonui.UiError {
  let weight = if bold { "bold" } else { "regular" }
  let line = "text_kern \"\{text}\" \{fmt(x)} \{fmt(y)} s\{fmt(size)} \{weight} #\{hex(rgb)} k\{fmt(kern)}"
  self.log.push(line)
}

///|
pub impl Painter for RecordCanvas with fn text_runs(self, runs, x, y, size) -> Unit raise @moonui.UiError {
  let parts = Array::make(0, "")
  for i, r in runs {
    let sep = if i == 0 { "" } else { " | " }
    let weight = if r.2 { "bold" } else { "regular" }
    parts.push("\{sep}\"\{r.0}\" \{weight} #\{hex(r.1)} k\{fmt(r.3)}")
  }
  self.log.push("text_runs \{fmt(x)} \{fmt(y)} s\{fmt(size)} \{parts.join("")}")
}

///|
pub impl Painter for RecordCanvas with fn measure_text(self, text, size, bold) -> (
  Double,
  Double,
) raise @moonui.UiError {
  self.measure_calls = self.measure_calls + 1
  // 确定性假账：每字符 8 逻辑像素宽（与 mock 的启发式同一根尺），高 = 字号×1.4
  let w = text.length().to_double() * 8.0 * (if bold { 1.25 } else { 1.0 })
  (w, size * 1.4)
}

///|
pub impl Painter for RecordCanvas with fn measure_text_tabular(
  self,
  text,
  size,
  bold,
) -> (Double, Double) raise @moonui.UiError {
  Painter::measure_text(self, text, size, bold)
}

///|
pub impl Painter for RecordCanvas with fn draw_image(self, bytes, x, y, w, h) -> Unit raise @moonui.UiError {
  self.log.push(
    "draw_image \{bytes.length()}B \{fmt(x)} \{fmt(y)} \{fmt(w)} \{fmt(h)}",
  )
}

///|
pub impl Painter for RecordCanvas with fn save(self : RecordCanvas) -> Unit raise @moonui.UiError {
  self.log.push("save")
}

///|
pub impl Painter for RecordCanvas with fn restore(self : RecordCanvas) -> Unit raise @moonui.UiError {
  self.log.push("restore")
}

///|
pub impl Painter for RecordCanvas with fn clip_rect(self, x, y, w, h) -> Unit raise @moonui.UiError {
  self.log.push("clip_rect \{fmt(x)} \{fmt(y)} \{fmt(w)} \{fmt(h)}")
}

///|
pub impl Painter for RecordCanvas with fn translate(self, dx, dy) -> Unit raise @moonui.UiError {
  self.log.push("translate \{fmt(dx)} \{fmt(dy)}")
}

///|
pub impl Painter for RecordCanvas with fn rotate(self, degrees) -> Unit raise @moonui.UiError {
  self.log.push("rotate \{fmt(degrees)}")
}

///|
/// 显式把 Painter 方法挂成 RecordCanvas 的普通方法（新语法要求，避免隐式提升的弃用告警）。
pub extend RecordCanvas with Painter::{
  fill_rect,
  blur_region,
  stroke_rect,
  fill_linear,
  shadow,
  line,
  stroke_arc,
  fill_polygon,
  text,
  measure_text,
  draw_image,
  save,
  restore,
  clip_rect,
  translate,
  rotate,
}

///|
/// 把一份绘制清单重放到任意画笔上（`T101`）：命令与 `Painter` 的方法一一
/// 对应，这里只是逐条展开——语义全在画笔实现里，重放层不做任何解释。
///
/// 两个后端共用这一份：自绘后端把它重放进窗口画布（画在控件的 bounds 上），
/// 原生后端把它重放进自定义绘制面那块位图。所以**加一条 `DrawCmd` 就必须在
/// 这里补一条臂**，否则那条命令会在两条后端上同时静默消失。
pub fn[P : Painter] replay(
  p : P,
  dl : @moonui.DrawList,
) -> Unit raise @moonui.UiError {
  for cmd in dl.commands() {
    match cmd {
      @moonui.FillRect(x, y, w, h, radius, rgb, alpha) =>
        p.fill_rect(x, y, w, h, radius, rgb, alpha)
      @moonui.StrokeRect(x, y, w, h, radius, width, rgb) =>
        p.stroke_rect(x, y, w, h, radius, width, rgb)
      @moonui.FillLinear(x, y, w, h, stops) => p.fill_linear(x, y, w, h, stops)
      @moonui.Shadow(dx, dy, blur, rgb) => p.shadow(dx, dy, blur, rgb)
      @moonui.Line(x0, y0, x1, y1, width, rgb) =>
        p.line(x0, y0, x1, y1, width, rgb)
      @moonui.StrokeArc(cx, cy, r, start_deg, sweep_deg, width, rgb) =>
        p.stroke_arc(cx, cy, r, start_deg, sweep_deg, width, rgb)
      @moonui.FillPolygon(points, rgb, alpha) =>
        p.fill_polygon(points, rgb, alpha)
      @moonui.BlurRegion(x, y, w, h, radius) =>
        p.blur_region(x, y, w, h, radius)
      @moonui.Text(text, x, y, size, bold, rgb) =>
        p.text(text, x, y, size, bold, rgb)
      @moonui.TextAlpha(text, x, y, size, bold, rgb, alpha, family, font_name) =>
        p.text_alpha(text, x, y, size, bold, rgb, alpha, family, font_name)
      @moonui.TextItalic(text, x, y, size, bold, rgb) =>
        p.text_italic(text, x, y, size, bold, rgb)
      @moonui.TextTabular(text, x, y, size, bold, rgb) =>
        p.text_tabular(text, x, y, size, bold, rgb)
      @moonui.TextKern(text, x, y, size, bold, rgb, kern) =>
        p.text_kern(text, x, y, size, bold, rgb, kern)
      @moonui.TextRuns(runs, x, y, size) => p.text_runs(runs, x, y, size)
      @moonui.Image(bytes, x, y, w, h) => p.draw_image(bytes, x, y, w, h)
      @moonui.Save => p.save()
      @moonui.Restore => p.restore()
      @moonui.ClipRect(x, y, w, h) => p.clip_rect(x, y, w, h)
      @moonui.Translate(dx, dy) => p.translate(dx, dy)
      @moonui.Rotate(deg) => p.rotate(deg)
    }
  }
}

///|
/// 逻辑像素 → 物理像素的取整（§30）。`CanvasPainter`（native-common）的 15 个
/// Painter impl 全走这里。算式本身是纯的，抽到本包才能在 wasm 门里断言：
/// native-common 整包 `[native]` 门控、226 个 extern 在 wasm 上没有宿主，
/// 那边加不了测试文件（见 backends/native-common/moon.pkg 的段注）。
///
/// 口径与搬来之前**逐字一致**：`(v * scale + 0.5).floor()`，即 round-half-up
/// 向 +∞ 取整。因此 .5 处正负数**有意不对称**：`3.5 → 4`、`-3.5 → -3`、
/// `-0.5 → 0`。原 `native-common` 注释写的「负坐标 -3.5 → -4」描述的是
/// `floor(-3.5)` 本身，不是这个表达式的结果——冲突的只是那句注释，不是行为。
/// `T232`（2026-11-08）已裁决：**保留既有取整口径**，不改行为也不改判据
/// 期望值；§30 只规定 Logical/Physical，没有规定取整方向，改成对称取整
/// 没有设计依据。口径写进 README「工程约定」，A/B 实测与不可观测边界记在
/// TODO.md `T232` 落地注。
pub fn px_of(scale : Double, v : Double) -> Int32 {
  (v * scale + 0.5).floor().to_int()
}
