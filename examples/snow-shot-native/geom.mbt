///|
/// 选区几何：全部是纯计算，`main.mbt` 只负责把事件喂进来。
///
/// 单独成文件的原因：八向调整与平移的坑全是"算错了照样能编译"的那类边界条件
/// ——小矩形上四角热区互相覆盖、拖过头要把矩形翻过来、平移贴边要保尺寸——
/// 这些得能脱离事件循环单独下判据，见 `geom_wbtest.mbt`。
///
/// 只认逻辑坐标（与事件里的 `LogicalPoint` 同一套）：物理像素换算是 `main.mbt`
/// 保存那一步的事，别在这里掺进来，否则判据就得带 DPI。

///|
fn absf(v : Double) -> Double {
  if v < 0.0 {
    -v
  } else {
    v
  }
}

///|
/// 八个调整方位。
#derive(Eq)
pub enum Handle {
  NW
  N
  NE
  E
  SE
  S
  SW
  W
}

///|
/// 命中结果：`Miss` 在矩形外的空白处（开始新拖），`Body` 在内部（平移），
/// `Edge(h)` 贴着某条边或某个角（按 `h` 调整）。
pub enum Hit {
  Miss
  Body
  Edge(Handle)
}

///|
/// 归一矩形：`x0 <= x1`、`y0 <= y1` 恒成立。
///
/// 不变式只在 `Rect::new` 这一处建立，其余函数都直接依赖它——所以**不要**
/// 绕过 `Rect::new` 拼字面量去改坐标，除非像 `clamp_inside` 那样已经自己
/// 保证顺序。
pub struct Rect {
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
}

///|
/// 由两个对角点建归一矩形。起点在终点右下方时自动翻转——拖拽过程里用户
/// 往哪个方向拖都合法，不需要调用方各写一遍 min/max。
pub fn Rect::new(ax : Double, ay : Double, bx : Double, by : Double) -> Rect {
  Rect::{
    x0: minf(ax, bx),
    y0: minf(ay, by),
    x1: maxf(ax, bx),
    y1: maxf(ay, by),
  }
}

///|
pub fn Rect::width(self : Rect) -> Double {
  self.x1 - self.x0
}

///|
pub fn Rect::height(self : Rect) -> Double {
  self.y1 - self.y0
}

///|
/// 半开半闭的口径（左边/上边算在内）。判据里别拿"刚好落在右边上"当内部：
/// 右边同时是调整热区，语义上属于边。
pub fn Rect::contains(self : Rect, x : Double, y : Double) -> Bool {
  x >= self.x0 && x < self.x1 && y >= self.y0 && y < self.y1
}

///|
/// 八个手柄的中心点（画方块用，次序与 `Handle::all` 一致）。
pub fn Rect::handle_point(self : Rect, h : Handle) -> (Double, Double) {
  let cx = (self.x0 + self.x1) / 2.0
  let cy = (self.y0 + self.y1) / 2.0
  match h {
    Handle::NW => (self.x0, self.y0)
    Handle::N => (cx, self.y0)
    Handle::NE => (self.x1, self.y0)
    Handle::E => (self.x1, cy)
    Handle::SE => (self.x1, self.y1)
    Handle::S => (cx, self.y1)
    Handle::SW => (self.x0, self.y1)
    Handle::W => (self.x0, cy)
  }
}

///|
/// 全部八个方位，画手柄与判据都按这个次序，省得两处各写一遍再对不齐。
pub fn all_handles() -> Array[Handle] {
  [
    Handle::NW,
    Handle::N,
    Handle::NE,
    Handle::E,
    Handle::SE,
    Handle::S,
    Handle::SW,
    Handle::W,
  ]
}

///|
/// 命中判定：角 → 边 → 内部 → 空白，**按这个次序**。
///
/// 为什么角必须先判：20×20 的小矩形上，`tol = 7` 的四条边热区会把整个矩形
/// 盖满，先判边的话每次都想调整边、永远选不中角，也永远平移不了——小选区
/// 恰恰是截图里最常见的那种（截一行字、一个按钮）。
///
/// 角用**切比雪夫**距离（两轴各自比 `tol`），热区是方块，贴手；边只比单轴
/// 距离，另一轴要落在 `[x0-tol, x1+tol]` 之内（两端各让 `tol` 出去一点，
/// 免得角与边之间留一条谁都点不中的缝）。
pub fn Rect::hit(self : Rect, x : Double, y : Double, tol : Double) -> Hit {
  let corners : Array[(Double, Double, Handle)] = [
    (self.x0, self.y0, Handle::NW),
    (self.x1, self.y0, Handle::NE),
    (self.x1, self.y1, Handle::SE),
    (self.x0, self.y1, Handle::SW),
  ]
  let mut best : Handle? = None
  let mut best_d = tol + 1.0
  let mut i = 0
  while i < corners.length() {
    let (cx, cy, h) = corners[i]
    let d = maxf(absf(x - cx), absf(y - cy))
    if d <= tol && d < best_d {
      best_d = d
      best = Some(h)
    }
    i = i + 1
  }
  match best {
    Some(h) => return Hit::Edge(h)
    None => ()
  }
  let in_x = x >= self.x0 - tol && x <= self.x1 + tol
  let in_y = y >= self.y0 - tol && y <= self.y1 + tol
  if in_x && absf(y - self.y0) <= tol {
    return Hit::Edge(Handle::N)
  }
  if in_x && absf(y - self.y1) <= tol {
    return Hit::Edge(Handle::S)
  }
  if in_y && absf(x - self.x0) <= tol {
    return Hit::Edge(Handle::W)
  }
  if in_y && absf(x - self.x1) <= tol {
    return Hit::Edge(Handle::E)
  }
  if self.contains(x, y) {
    return Hit::Body
  }
  Hit::Miss
}

///|
/// 把 `h` 对应的那条边/角移到 `(x, y)`，其余边不动。
///
/// 不做夹取：拖过头时结果会翻转（拖 NW 越过 SE，矩形从左下到右上重新归一），
/// 这是想要的行为——夹取会让"拖过头再拖回来"粘在零宽上，手感是坏的。视口
/// 边界由调用方在喂进来之前 clamp 坐标。
pub fn Rect::resize(self : Rect, h : Handle, x : Double, y : Double) -> Rect {
  match h {
    Handle::NW => Rect::new(x, y, self.x1, self.y1)
    Handle::N => Rect::new(self.x0, y, self.x1, self.y1)
    Handle::NE => Rect::new(self.x0, y, x, self.y1)
    Handle::E => Rect::new(self.x0, self.y0, x, self.y1)
    Handle::SE => Rect::new(self.x0, self.y0, x, y)
    Handle::S => Rect::new(self.x0, self.y0, self.x1, y)
    Handle::SW => Rect::new(x, self.y0, self.x1, y)
    Handle::W => Rect::new(x, self.y0, self.x1, self.y1)
  }
}

///|
/// 平移一整块（尺寸不变）。
pub fn Rect::translated(self : Rect, dx : Double, dy : Double) -> Rect {
  Rect::new(self.x0 + dx, self.y0 + dy, self.x1 + dx, self.y1 + dy)
}

///|
/// 放大镜方块的落点：默认在光标右下 `pad` 处，要出界就翻到左上。
///
/// 翻过去仍然出界（光标贴角、或视口比"方块 + 两边留白"还小）时夹回视口内——
/// 宁可盖住光标，也不要画到屏幕外看不见。
pub fn magnifier_origin(
  cx : Double,
  cy : Double,
  box : Double,
  w : Double,
  h : Double,
) -> (Double, Double) {
  let pad = 20.0
  let mut x = cx + pad
  let mut y = cy + pad
  if x + box > w {
    x = cx - pad - box
  }
  if y + box > h {
    y = cy - pad - box
  }
  (clampf(x, 0.0, maxf(0.0, w - box)), clampf(y, 0.0, maxf(0.0, h - box)))
}

///|
/// 屏幕行号（PNG 行，y 向下）→ 画布行号。
///
/// `canvas_draw_image` 在 mac 上按 CG 既有契约把图上下翻转（`T410` / `T129` /
/// `T190` 三条判据都按它写），所以"解出来的画布"里同一像素的行号是倒的。取色
/// 时少翻这一步，读到的就是屏幕上对称位置的像素——本轮踩过一次"取到的颜色
/// 明明不是光标下的"。
pub fn canvas_row_for_png(png_row : Int32, img_h : Int32) -> Int32 {
  img_h - 1 - png_row
}

///|
/// `Enter` 该存哪一块：**没选区就等于存整屏**。
///
/// 这个决策单独成一个函数是为了能下判据——它藏在保存链路里时，只能靠人
/// 按 Enter 才观察得到，而"没选区"这条分支恰恰是最常用的那条（全屏截图）。
/// 上游 snow-shot 也是这个口径。
pub fn save_target(
  has_region : Bool,
  rect : Rect,
  w : Double,
  h : Double,
) -> Rect {
  if has_region {
    rect
  } else {
    Rect::new(0.0, 0.0, w, h)
  }
}

///|
/// 把矩形推进视口：尺寸不变，超出的那一侧贴边。尺寸本身比视口大时先裁到
/// 视口（否则"保尺寸"会让它永远有一半在屏外，松手后保存的图和看到的不一致）。
pub fn Rect::clamp_inside(self : Rect, w : Double, h : Double) -> Rect {
  let rw = minf(self.width(), w)
  let rh = minf(self.height(), h)
  let x0 = clampf(self.x0, 0.0, maxf(0.0, w - rw))
  let y0 = clampf(self.y0, 0.0, maxf(0.0, h - rh))
  Rect::{ x0, y0, x1: x0 + rw, y1: y0 + rh, }
}
