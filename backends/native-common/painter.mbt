///|
/// Painter 的真实现（§52.5 分期②）：把 canvas-common 绘制配方的逻辑像素账
/// 翻译成 moonui_canvas_* 的物理像素 ABI（adapter.h 画布段）。
///
/// 为什么住在 native-common 而不是 canvas-macos（`T101` 2026-10-20 搬家）：
/// 它包的是 `moonui_canvas_*` 那批 FFI，而**那批声明本来就住在这个包**
/// （canvas.mbt）。自定义绘制面（`WidgetKind::Custom`）在原生后端上也是
/// "把清单画进一张画布"，用的是同一个实现——留在 canvas-macos 的话，原生
/// 后端要用它就得反向 import 自绘后端（依赖倒置），或者复制一份换算账
/// （两处换算 = 两处 HiDPI bug）。搬到这里之后两个后端共用一份。
///
/// 换算的口径（§30）：
///   - 坐标/宽高：逻辑 × scale，四舍五入到物理整数；
///   - radius/blur/描边宽/字号：同为逻辑量，乘同一份 scale；
///   - 度量是双向的：draw 拿物理字号去画，measure 量回来再除回逻辑——
///     "量出来的就是画出来的"在换算层保持成立（配方只见逻辑账）。
///
/// scale 取窗口的 Scale（x=y，位图是物理像素方形栅格）；位图上下文在
/// C 侧开帧时已经把 y 翻成 UI 惯用的左上原点，这里不用再操心。

///|
/// 一支"画到画布上"的画笔：画布句柄 + 逻辑→物理的比例。两个后端共用
/// ——自绘后端画窗口帧，原生后端画自定义绘制面那块位图。
pub struct CanvasPainter {
  canvas : Canvas
  scale : Double
}

///|
pub fn CanvasPainter::CanvasPainter(
  canvas : Canvas,
  scale : Double,
) -> CanvasPainter {
  { canvas, scale, }
}

///|
/// 逻辑值 × scale → 物理整数：算式是 `(v * scale + 0.5).floor()`，即
/// round-half-up（向 +∞）取整。`.5` 处正负数**有意不对称**：`3.5 → 4`、
/// `-3.5 → -3`、`-0.5 → 0`——`T232`（2026-11-08）裁决保留这个既有约定，
/// 不改行为；§30 只规定 Logical/Physical，没有规定取整方向。别把这里的
/// 「四舍五入」读成 round-half-away-from-zero。
/// 算式本身住在 `@canvas-common.px_of`（纯函数、可进 wasm 门）：本包整包
/// `[native]` 门控，226 个 extern 在 wasm 上没有宿主，那边加不了测试文件，
/// 判据只能放在 canvas-common。`T229` 搬迁时行为逐字不变。
fn CanvasPainter::px(self : CanvasPainter, v : Double) -> Int32 {
  @canvas-common.px_of(self.scale, v)
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn fill_rect(
  self,
  x,
  y,
  w,
  h,
  radius,
  rgb,
  alpha,
) -> Unit raise @moonui.UiError {
  canvas_fill_rect(
    self.canvas,
    self.px(x),
    self.px(y),
    self.px(w),
    self.px(h),
    radius=radius * self.scale,
    rgb~,
    alpha~,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn blur_region(
  self,
  x,
  y,
  w,
  h,
  radius,
) -> Unit raise @moonui.UiError {
  canvas_blur_region(
    self.canvas,
    self.px(x),
    self.px(y),
    self.px(w),
    self.px(h),
    radius=radius * self.scale,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn stroke_rect(
  self,
  x,
  y,
  w,
  h,
  radius,
  width,
  rgb,
) -> Unit raise @moonui.UiError {
  canvas_stroke_rect(
    self.canvas,
    self.px(x),
    self.px(y),
    self.px(w),
    self.px(h),
    radius=radius * self.scale,
    width=width * self.scale,
    rgb~,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn fill_linear(
  self,
  x,
  y,
  w,
  h,
  stops,
) -> Unit raise @moonui.UiError {
  // stops 的位置是 0..1 的比例，不随 scale 换算（它量的是矩形自身的宽高）
  canvas_fill_linear(
    self.canvas,
    self.px(x),
    self.px(y),
    self.px(w),
    self.px(h),
    stops,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn shadow(
  self,
  dx,
  dy,
  blur,
  rgb,
) -> Unit raise @moonui.UiError {
  canvas_shadow(
    self.canvas,
    self.px(dx),
    self.px(dy),
    blur=blur * self.scale,
    rgb~,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn line(
  self,
  x0,
  y0,
  x1,
  y1,
  width,
  rgb,
) -> Unit raise @moonui.UiError {
  canvas_line(
    self.canvas,
    self.px(x0),
    self.px(y0),
    self.px(x1),
    self.px(y1),
    width=width * self.scale,
    rgb~,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn stroke_arc(
  self,
  cx,
  cy,
  r,
  start_deg,
  sweep_deg,
  width,
  rgb,
) -> Unit raise @moonui.UiError {
  // 角度不随 scale 变（度就是度），圆心/半径/线宽跟着 scale 走物理像素
  canvas_stroke_arc(
    self.canvas,
    self.px(cx),
    self.px(cy),
    self.px(r),
    start_deg~,
    sweep_deg~,
    width=width * self.scale,
    rgb~,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn fill_polygon(
  self,
  points,
  rgb,
  alpha,
) -> Unit raise @moonui.UiError {
  // 顶点是坐标，跟着 scale 走物理像素（与 line / fill_rect 同一条）
  let phys : Array[(Int32, Int32)] = []
  for p in points {
    phys.push((self.px(p.0), self.px(p.1)))
  }
  canvas_fill_polygon(self.canvas, phys, rgb~, alpha~)
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn text(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
) -> Unit raise @moonui.UiError {
  canvas_draw_text(
    self.canvas,
    text,
    self.px(x),
    self.px(y),
    size * self.scale,
    bold~,
    rgb~,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn text_alpha(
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
  canvas_draw_text_alpha(
    self.canvas,
    text,
    self.px(x),
    self.px(y),
    size * self.scale,
    bold~,
    rgb~,
    alpha~,
    family~,
    font_name~,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn text_italic(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
) -> Unit raise @moonui.UiError {
  canvas_draw_text(
    self.canvas,
    text,
    self.px(x),
    self.px(y),
    size * self.scale,
    bold~,
    italic=true,
    rgb~,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn text_tabular(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
) -> Unit raise @moonui.UiError {
  // 等宽数字（`T419`）：按 @canvas-common.tabular_runs 分段逐段画——数字段的
  // 推进按 "0" 的宽拉齐，非数字段照自己的自然宽。段内仍是一整段交给平台排，
  // 不把中文与拉丁的字距拆到平台之外（规则见 tabular.mbt 的段注）。
  let phys = size * self.scale
  let (zero_w, _) = canvas_measure_text("0", phys, bold~)
  let mut cx = x
  for run in @canvas-common.tabular_runs(text) {
    let seg = run.0
    canvas_draw_text(
      self.canvas,
      seg,
      self.px(cx),
      self.px(y),
      phys,
      bold~,
      rgb~,
    )
    let (seg_w, _) = canvas_measure_text(seg, phys, bold~)
    // 推进是物理量，除回逻辑再继续累
    cx = cx +
      @canvas-common.tabular_run_advance(run, zero_w, seg_w) / self.scale
  }
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn text_kern(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
  kern,
) -> Unit raise @moonui.UiError {
  canvas_draw_text_kern(
    self.canvas,
    text,
    self.px(x),
    self.px(y),
    size * self.scale,
    kern * self.scale,
    bold~,
    rgb~,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn text_runs(
  self,
  runs,
  x,
  y,
  size,
) -> Unit raise @moonui.UiError {
  // kern 与 `text_kern` 同口径：CSS px → 物理 px（乘 scale）再进 ABI。
  let scaled = runs.map(fn(r) { (r.0, r.1, r.2, r.3 * self.scale) })
  canvas_draw_text_runs(
    self.canvas,
    scaled,
    self.px(x),
    self.px(y),
    size * self.scale,
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn measure_text(
  self,
  text,
  size,
  bold,
) -> (Double, Double) raise @moonui.UiError {
  let (w, h) = canvas_measure_text(text, size * self.scale, bold~)
  // 物理量除回逻辑，配方的账本仍是逻辑像素
  (w / self.scale, h / self.scale)
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn measure_text_tabular(
  self,
  text,
  size,
  bold,
) -> (Double, Double) raise @moonui.UiError {
  let (w, h) = canvas_measure_text_tabular(text, size * self.scale, bold~)
  (w / self.scale, h / self.scale)
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn save(
  self : CanvasPainter,
) -> Unit raise @moonui.UiError {
  canvas_save(self.canvas)
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn restore(
  self : CanvasPainter,
) -> Unit raise @moonui.UiError {
  canvas_restore(self.canvas)
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn clip_rect(
  self,
  x,
  y,
  w,
  h,
) -> Unit raise @moonui.UiError {
  canvas_clip_rect(self.canvas, self.px(x), self.px(y), self.px(w), self.px(h))
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn draw_image(
  self,
  bytes,
  x,
  y,
  w,
  h,
) -> Unit raise @moonui.UiError {
  canvas_draw_image(
    self.canvas,
    bytes,
    self.px(x),
    self.px(y),
    self.px(w),
    self.px(h),
  )
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn translate(
  self,
  dx,
  dy,
) -> Unit raise @moonui.UiError {
  canvas_translate(self.canvas, self.px(dx), self.px(dy))
}

///|
pub impl @canvas-common.Painter for CanvasPainter with fn rotate(self, degrees) -> Unit raise @moonui.UiError {
  canvas_rotate(self.canvas, degrees)
}

///|
/// 显式把 Painter 方法挂成 CanvasPainter 的普通方法（新语法要求，避免
/// 隐式提升的弃用告警）。
pub extend CanvasPainter with @canvas-common.Painter::{
  fill_rect,
  blur_region,
  stroke_rect,
  fill_linear,
  shadow,
  line,
  stroke_arc,
  fill_polygon,
  text,
  text_alpha,
  measure_text,
  draw_image,
  save,
  restore,
  clip_rect,
  translate,
  rotate,
}
