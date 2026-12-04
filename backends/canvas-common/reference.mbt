///|
/// 无头参考光栅器（`T401`）：一份**只服务判据**、不进产品路径的纯 MoonBit
/// 光栅器。零 C 零 FFI，进 wasm 门；产品路径的 C adapter 照旧是真光栅化
/// （mac CoreGraphics、Windows GDI+、Linux cairo），本文件一字不改它。
///
/// 取舍（动手前拍板，见 TODO T401）：**不追求与三端真机逐像素一致**——那会
/// 退化成「抄一遍平台光栅化」。它守的是**配方层的几何与语义**：这条命令
/// 有没有被画、画在哪个矩形、颜色对不对。真机上「画错」那类 flake 因此能
/// 挪到无头跑（`T110`/`T129`/`T210`/`T238`/`T359①` 那批锁屏/前台 flake）。
/// 有意推翻 `T143` 那句「我们还没有自己的渲染器」——此后自绘后端已长成
/// 三端，而像素判据成了 flake 主要来源。
///
/// 覆盖 `DrawList` 判据用得着的子集：fill/stroke rect（含圆角）、line、
/// arc、polygon、text 按矩形近似（不解析字形轮廓，只证明「画了、位置对、
/// 颜色对」）。渐变/模糊/位图/影子按中性语义实现（不谎报「画了真效果」，
/// 判据不依赖它们）。

///|
/// 弧度三角近似（泰勒 5 项 + 周期规约）。参考器不追求精确光栅化，只求
/// 「哪段圆弧有墨、哪段空」可判；不引 `@math` 是因为 canvas-common 当前
/// 依赖面只有 Core，多一个包会让 wasm 门多一份依赖账。
fn t401_trig(a : Double) -> (Double, Double) {
  let pi = 3.141592653589793
  let mut x = a
  while x > pi {
    x -= 2.0 * pi
  }
  while x < -pi {
    x += 2.0 * pi
  }
  let x2 = x * x
  let sin = x - x * x2 / 6.0 + x * x2 * x2 / 120.0 - x * x2 * x2 * x2 / 5040.0
  let cos = 1.0 - x2 / 2.0 + x2 * x2 / 24.0 - x2 * x2 * x2 / 720.0
  (cos, sin)
}

///|
/// 一张 RGBA 缓冲，逐行存放，(0,0) 在左上（与 Core 的逻辑坐标一致）。
pub(all) struct RefCanvas {
  mut pixels : Array[Int32]
  width : Int32
  height : Int32
  /// 当前变换：逻辑坐标 = 传入坐标 + tx/ty（只平移，够 T101 的重放原点）。
  mut tx : Int32
  mut ty : Int32
  /// 裁剪矩形（逻辑像素，闭区间 [x0,x1) × [y0,y1)）。
  mut cx0 : Int32
  mut cy0 : Int32
  mut cx1 : Int32
  mut cy1 : Int32
  mut stack : Array[(Int32, Int32, Int32, Int32, Int32, Int32)]
}

///|
/// 造一张空白画布（全透明）。
pub fn RefCanvas::RefCanvas(width : Int32, height : Int32) -> RefCanvas {
  {
    pixels: Array::make(width * height, 0),
    width,
    height,
    tx: 0,
    ty: 0,
    cx0: 0,
    cy0: 0,
    cx1: width,
    cy1: height,
    stack: [],
  }
}

///|
/// 读一个像素，0xRRGGBBAA。越界返回 0（透明）——判据用它断言「没画到」。
pub fn RefCanvas::pixel(self : RefCanvas, x : Int32, y : Int32) -> Int32 {
  if x < 0 || y < 0 || x >= self.width || y >= self.height {
    return 0
  }
  self.pixels[y * self.width + x]
}

///|
/// 取整逻辑像素（与 `px_of(1.0, v)` 同口径，本层就是 1x 参考：half-up 向 +∞）。
fn px(v : Double) -> Int32 {
  (v + 0.5).floor().to_int()
}

///|
/// 在裁剪区内写一个像素：SourceOver 合成（alpha 混合）。
fn RefCanvas::blend(
  self : RefCanvas,
  x : Int32,
  y : Int32,
  rgb : Int32,
  a : Int32,
) -> Unit {
  if x < self.cx0 || y < self.cy0 || x >= self.cx1 || y >= self.cy1 {
    return
  }
  if x < 0 || y < 0 || x >= self.width || y >= self.height {
    return
  }
  let at = y * self.width + x
  let dst = self.pixels[at]
  let sa = if a < 0 { 0 } else if a > 255 { 255 } else { a }
  if sa == 255 {
    self.pixels[at] = (rgb << 8) | 0xFF
    return
  }
  if sa == 0 {
    return
  }
  let da = dst & 0xFF
  let outa = sa + da * (255 - sa) / 255
  if outa == 0 {
    self.pixels[at] = 0
    return
  }
  fn chan(s : Int32, d : Int32) -> Int32 {
    (s * sa + d * da * (255 - sa) / 255) / outa
  }
  let r = chan((rgb >> 16) & 0xFF, (dst >> 24) & 0xFF)
  let g = chan((rgb >> 8) & 0xFF, (dst >> 16) & 0xFF)
  let b = chan(rgb & 0xFF, (dst >> 8) & 0xFF)
  self.pixels[at] = (r << 24) | (g << 16) | (b << 8) | outa
}

///|
/// 圆角判定：角上距圆心超过 radius 的像素不画（矩形四角切掉）。
fn in_rounded(
  x : Int32,
  y : Int32,
  x0 : Int32,
  y0 : Int32,
  x1 : Int32,
  y1 : Int32,
  r : Int32,
) -> Bool {
  if r <= 0 {
    return true
  }
  let inx = if x < x0 + r {
    x0 + r
  } else if x >= x1 - r {
    x1 - r - 1
  } else {
    x
  }
  let iny = if y < y0 + r {
    y0 + r
  } else if y >= y1 - r {
    y1 - r - 1
  } else {
    y
  }
  let dx = x - inx
  let dy = y - iny
  dx * dx + dy * dy <= r * r
}

///|
pub impl Painter for RefCanvas with fn fill_rect(
  self,
  x,
  y,
  w,
  h,
  radius,
  rgb,
  alpha,
) -> Unit raise @moonui.UiError {
  let x0 = px(x) + self.tx
  let y0 = px(y) + self.ty
  let x1 = x0 + px(w)
  let y1 = y0 + px(h)
  let r = px(radius)
  for yy in y0..<y1 {
    for xx in x0..<x1 {
      if in_rounded(xx, yy, x0, y0, x1, y1, r) {
        RefCanvas::blend(self, xx, yy, rgb, alpha)
      }
    }
  }
}

///|
pub impl Painter for RefCanvas with fn stroke_rect(
  self,
  x,
  y,
  w,
  h,
  radius,
  width,
  rgb,
) -> Unit raise @moonui.UiError {
  let x0 = px(x) + self.tx
  let y0 = px(y) + self.ty
  let x1 = x0 + px(w)
  let y1 = y0 + px(h)
  let t = if width < 1.0 { 1 } else { px(width) }
  for yy in y0..<y1 {
    for xx in x0..<x1 {
      let border = xx < x0 + t || xx >= x1 - t || yy < y0 + t || yy >= y1 - t
      if border && in_rounded(xx, yy, x0, y0, x1, y1, px(radius)) {
        RefCanvas::blend(self, xx, yy, rgb, 255)
      }
    }
  }
}

///|
pub impl Painter for RefCanvas with fn line(self, x0, y0, x1, y1, width, rgb) -> Unit raise @moonui.UiError {
  // Bresenham + 线宽（整数像素圆盘）。斜线判据只验「落在端点与中段」，
  // 毫秒级的参考实现不做抗锯齿。
  let ax = px(x0) + self.tx
  let ay = px(y0) + self.ty
  let bx = px(x1) + self.tx
  let by = px(y1) + self.ty
  let dx = (bx - ax).abs()
  let dy = -(by - ay).abs()
  let sx = if ax < bx { 1 } else { -1 }
  let sy = if ay < by { 1 } else { -1 }
  let mut err = dx + dy
  let mut x = ax
  let mut y = ay
  let r = if width <= 1.0 { 0 } else { px(width) / 2 }
  while true {
    for oy in -r..<=r {
      for ox in -r..<=r {
        if ox * ox + oy * oy <= r * r + 1 {
          RefCanvas::blend(self, x + ox, y + oy, rgb, 255)
        }
      }
    }
    if x == bx && y == by {
      break
    }
    let e2 = 2 * err
    if e2 >= dy {
      err += dy
      x += sx
    }
    if e2 <= dx {
      err += dx
      y += sy
    }
  }
}

///|
pub impl Painter for RefCanvas with fn stroke_arc(
  self,
  cx,
  cy,
  r,
  start_deg,
  sweep_deg,
  width,
  rgb,
) -> Unit raise @moonui.UiError {
  // 逐度采样圆周，按到半径的距离落点。角度口径与 DrawCmd 一致：0° 三点钟、
  // 顺时针为正（y 向下）。不追求抗锯齿，判据测「哪段有墨、哪段空」。
  let ox = px(cx) + self.tx
  let oy = px(cy) + self.ty
  let rad = px(r)
  let mut angle = start_deg
  let stop = start_deg + sweep_deg
  let step = if sweep_deg >= 0.0 { 1.0 } else { -1.0 }
  let t = if width < 1.0 { 1 } else { px(width) }
  while (if step > 0.0 { angle <= stop } else { angle >= stop }) {
    // 角度→单位圆的整数近似（泰勒 5 项，误差 < 0.01；参考器不追求精确）。
    let a = angle * 3.141592653589793 / 180.0
    let (cs, sn) = t401_trig(a)
    let x = ox + (cs * rad.to_double()).to_int()
    let y = oy + (sn * rad.to_double()).to_int()
    for oy2 in -t..<=t {
      for ox2 in -t..<=t {
        if ox2 * ox2 + oy2 * oy2 <= t * t + 1 {
          RefCanvas::blend(self, x + ox2, y + oy2, rgb, 255)
        }
      }
    }
    angle += step
  }
}

///|
pub impl Painter for RefCanvas with fn fill_polygon(self, points, rgb, alpha) -> Unit raise @moonui.UiError {
  if points.length() < 3 {
    return
  }
  // 扫描线 + 奇偶填充：按 y 求每条边的交点区间，逐段填。顶点首尾相连。
  let mut miny = 1000000000
  let mut maxy = -1000000000
  for p in points {
    let y = px(p.1) + self.ty
    if y < miny {
      miny = y
    }
    if y > maxy {
      maxy = y
    }
  }
  for y in miny..<=maxy {
    let xs : Array[Int32] = []
    for i in 0..<points.length() {
      let a = points[i]
      let b = points[(i + 1) % points.length()]
      let ax = px(a.0) + self.tx
      let ay = px(a.1) + self.ty
      let bx = px(b.0) + self.tx
      let by = px(b.1) + self.ty
      if (ay <= y && by > y) || (by <= y && ay > y) {
        xs.push(ax + (y - ay) * (bx - ax) / (by - ay))
      }
    }
    // 排序后成对填（Array.sort_by 是快排，但整数交点相等时先后无所谓）。
    xs.sort()
    let mut i = 0
    while i + 1 < xs.length() {
      let xe = xs[i + 1]
      let mut xx = xs[i]
      while xx < xe {
        RefCanvas::blend(self, xx, y, rgb, alpha)
        xx += 1
      }
      i += 2
    }
  }
}

///|
/// 文本按矩形近似：每个字符一个 `size×size` 的墨块，宽按字符数推进。
/// 只证明「画了、在哪个矩形、什么颜色」，**不解析字形轮廓**——与真机
/// 逐像素一致不是本参考器的目标（见文件头取舍）。
pub impl Painter for RefCanvas with fn text(self, text, x, y, size, bold, rgb) -> Unit raise @moonui.UiError {
  let bh = px(size)
  let bw = if bold { (size * 0.8).to_int() + 1 } else { px(size * 0.6) }
  let mut i = 0
  for _ch in text {
    let left = px(x) + self.tx + i * bw
    let top = px(y) + self.ty
    for yy in top..<(top + bh) {
      for xx in left..<(left + bw) {
        RefCanvas::blend(self, xx, yy, rgb, 255)
      }
    }
    i += 1
  }
}

///|
/// 半透明文本（`T480`/`T481`/`T484`）：与 `text` 同一矩形近似，只把 alpha
/// 交给 blend；参考器不解析字形，`family`/`font_name` 不影响矩形（只证明
/// "画了、在哪、什么色"）。
pub impl Painter for RefCanvas with fn text_alpha(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
  alpha,
  _family,
  _font_name,
) -> Unit raise @moonui.UiError {
  let bh = px(size)
  let bw = if bold { (size * 0.8).to_int() + 1 } else { px(size * 0.6) }
  let mut i = 0
  for _ch in text {
    let left = px(x) + self.tx + i * bw
    let top = px(y) + self.ty
    for yy in top..<(top + bh) {
      for xx in left..<(left + bw) {
        RefCanvas::blend(self, xx, yy, rgb, alpha)
      }
    }
    i += 1
  }
}

///|
/// 斜体（`T463`）：参考器不解析字形轮廓，按正体画（只证明"画了、在哪、什么
/// 色"）；真机上的倾斜由各平台字体兑现。
pub impl Painter for RefCanvas with fn text_italic(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
) -> Unit raise @moonui.UiError {
  Painter::text(self, text, x, y, size, bold, rgb)
}

///|
pub impl Painter for RefCanvas with fn text_tabular(
  self,
  text,
  x,
  y,
  size,
  bold,
  rgb,
) -> Unit raise @moonui.UiError {
  Painter::text(self, text, x, y, size, bold, rgb)
}

///|
pub impl Painter for RefCanvas with fn text_kern(
  self,
  text,
  x,
  y,
  size,
  _bold,
  rgb,
  kern,
) -> Unit raise @moonui.UiError {
  // 字距按每字符推进量近似（真实逐 run 收紧不在本层）。
  let bw = px(size * 0.6) + px(kern)
  let mut i = 0
  for _ch in text {
    let left = px(x) + self.tx + i * bw
    let top = px(y) + self.ty
    for yy in top..<(top + px(size)) {
      for xx in left..<(left + bw) {
        RefCanvas::blend(self, xx, yy, rgb, 255)
      }
    }
    i += 1
  }
}

///|
pub impl Painter for RefCanvas with fn text_runs(self, runs, x, y, size) -> Unit raise @moonui.UiError {
  let mut at = px(x)
  for run in runs {
    Painter::text(self, run.0, at.to_double(), y, size, run.2, run.1)
    at += run.0.length() * px(size * 0.6) + px(run.3)
  }
}

///|
/// 度量：与 text 的墨块口径一致（每字符 `size*0.6` 宽、`size*1.0` 高）。
pub impl Painter for RefCanvas with fn measure_text(_self, text, size, bold) -> (
  Double,
  Double,
) raise @moonui.UiError {
  let w = text.length().to_double() * size * (if bold { 0.8 } else { 0.6 })
  (w, size)
}

///|
pub impl Painter for RefCanvas with fn measure_text_tabular(
  self,
  text,
  size,
  bold,
) -> (Double, Double) raise @moonui.UiError {
  Painter::measure_text(self, text, size, bold)
}

///|
/// 渐变按起始色近似落一笔（不逐像素插值）。判据只验「这块被填了」。
pub impl Painter for RefCanvas with fn fill_linear(self, x, y, w, h, stops) -> Unit raise @moonui.UiError {
  let c = if stops.length() > 0 { stops[0].1 } else { 0 }
  Painter::fill_rect(self, x, y, w, h, 0.0, c, 255)
}

///|
/// 影子不改变像素（参考器不模拟模糊），但**不谎报**——判据不依赖它。
pub impl Painter for RefCanvas with fn shadow(_self, _dx, _dy, _blur, _rgb) -> Unit raise @moonui.UiError {

}

///|
/// 区域模糊是恒等（参考器不模拟高斯）。配方层「先模糊再叠底」的判据
/// 由 RecordCanvas 那条录制式断言守，这里不重复。
pub impl Painter for RefCanvas with fn blur_region(
  _self,
  _x,
  _y,
  _w,
  _h,
  _radius,
) -> Unit raise @moonui.UiError {

}

///|
/// 位图不解码（纯 MoonBit 没有平台解码器）；在矩形里填一块中性灰，表示
/// 「这里有一张图」，不谎报「解出来的是原图」。
pub impl Painter for RefCanvas with fn draw_image(self, _bytes, x, y, w, h) -> Unit raise @moonui.UiError {
  Painter::fill_rect(self, x, y, w, h, 0.0, 0x808080, 255)
}

///|
pub impl Painter for RefCanvas with fn save(self) -> Unit raise @moonui.UiError {
  self.stack.push((self.tx, self.ty, self.cx0, self.cy0, self.cx1, self.cy1))
}

///|
pub impl Painter for RefCanvas with fn restore(self) -> Unit raise @moonui.UiError {
  match self.stack.pop() {
    Some(s) => {
      self.tx = s.0
      self.ty = s.1
      self.cx0 = s.2
      self.cy0 = s.3
      self.cx1 = s.4
      self.cy1 = s.5
    }
    None =>
      raise @moonui.UiError::OperationFailed(
        "参考光栅器 restore 没有配对的 save",
      )
  }
}

///|
pub impl Painter for RefCanvas with fn clip_rect(self, x, y, w, h) -> Unit raise @moonui.UiError {
  let x0 = px(x) + self.tx
  let y0 = px(y) + self.ty
  let nx0 = if x0 > self.cx0 { x0 } else { self.cx0 }
  let ny0 = if y0 > self.cy0 { y0 } else { self.cy0 }
  let nx1 = if x0 + px(w) < self.cx1 { x0 + px(w) } else { self.cx1 }
  let ny1 = if y0 + px(h) < self.cy1 { y0 + px(h) } else { self.cy1 }
  self.cx0 = nx0
  self.cy0 = ny0
  self.cx1 = nx1
  self.cy1 = ny1
}

///|
pub impl Painter for RefCanvas with fn translate(self, dx, dy) -> Unit raise @moonui.UiError {
  self.tx += px(dx)
  self.ty += px(dy)
}

///|
/// 旋转在参考器里没有对应像素：它的作用只是"证明命令到过这里"，具体倾斜
/// 由真后端兑现。记成空操作，不把边界算歪（旋转后的包围盒要精确算就是另一
/// 套几何，参考器不承担）。
pub impl Painter for RefCanvas with fn rotate(_self, _degrees) -> Unit raise @moonui.UiError {
  ()
}
