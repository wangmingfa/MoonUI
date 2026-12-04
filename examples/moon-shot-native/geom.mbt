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
/// 缓出曲线（`T472` 选区过渡）：`t ∈ [0, 1]` 映射到 `[0, 1]`，起步快、收尾慢。
///
/// 为什么不用线性：框选框从一只窗跳到另一只窗，线性插值看起来像"匀速滑过去"，
/// 而缓出更像"啪地跳过去、最后一下吸住"，与系统窗口动画一个手感。三次方
/// 够用——更高阶收尾太拖，140ms 的短动画里看不出差别。
///
/// 越界输入夹到边界，不返回外插值（外插会让框选中途冲出视口）。
pub fn ease_out_cubic(t : Double) -> Double {
  let c = clampf(t, 0.0, 1.0)
  let u = 1.0 - c
  1.0 - u * u * u
}

///|
/// 矩形插值（`T472`）：`t = 0` 给 `a`，`t = 1` 给 `b`。
///
/// 逐边而不是"插中心 + 插尺寸"：后者的中间帧会先平移再缩放，框会飘到两只窗
/// 之间的空地上；逐边是四条边各自收拢，看起来就是"框住的范围在换"。
pub fn rect_lerp(a : Rect, b : Rect, t : Double) -> Rect {
  let c = clampf(t, 0.0, 1.0)
  Rect::{
    x0: a.x0 + (b.x0 - a.x0) * c,
    y0: a.y0 + (b.y0 - a.y0) * c,
    x1: a.x1 + (b.x1 - a.x1) * c,
    y1: a.y1 + (b.y1 - a.y1) * c,
  }
}

///|
/// 一次选区过渡（`T472`）：从 `from` 走 `dur_ms` 到 `to`。
///
/// 时刻用 `native_time_ms` 那套截断成 `Int32` 的毫秒（`T221` 的差值口径）：
/// 只做减法、不比大小，回绕也成立。
pub struct RectAnim {
  from : Rect
  to : Rect
  start_ms : Int32
  dur_ms : Int32
}

///|
/// 过渡已走的比例，`[0, 1]`。`dur_ms <= 0` 视为瞬间完成——不能让一次写坏的
/// 时长变成除零。
pub fn RectAnim::progress(self : RectAnim, now_ms : Int32) -> Double {
  if self.dur_ms <= 0 {
    return 1.0
  }
  (now_ms - self.start_ms).to_double() / self.dur_ms.to_double()
}

///|
/// 这一拍该画在哪：还没走完就按缓出插值，走完就精确落在 `to`。
///
/// 起点与终点完全相同（原地不动）时也走这条，结果就是 `to` 本身——调用方
/// 不必先判"要不要动"。
pub fn RectAnim::at(self : RectAnim, now_ms : Int32) -> Rect {
  let t = ease_out_cubic(self.progress(now_ms))
  rect_lerp(self.from, self.to, t)
}

///|
/// 走完了没有。调用方据此把 `anim` 置空、停掉那一条重绘链。
pub fn RectAnim::done(self : RectAnim, now_ms : Int32) -> Bool {
  self.progress(now_ms) >= 1.0
}

///|
/// 两个矩形是不是"看不出区别"（四条边都在 `eps` 之内）。
///
/// 悬停每 60ms 命中一次同一个窗口：每次重新起一段过渡会有两个坏处——过渡
/// 永远走不完（每 60ms 被重置），而且这 140ms 里白排一整条重绘链。判据放宽
/// 到 0.5pt：同一只窗的物理像素换算与 `clamp_inside` 都是确定性的，抖动不会
/// 超过它；换窗一定远超它。
pub fn rects_close(a : Rect, b : Rect, eps : Double) -> Bool {
  absf(a.x0 - b.x0) <= eps &&
  absf(a.y0 - b.y0) <= eps &&
  absf(a.x1 - b.x1) <= eps &&
  absf(a.y1 - b.y1) <= eps
}

///|
/// 悬停命中要**换不换窗**（`T474`；判据 `T475` 收紧过一次）——便签给"粘住"
/// 这一条。
///
/// 背景：自动框选（`T436`/`T471`）每 60ms 用光标在 z 序列表里取第一个包含点
/// 的窗，列表每 250ms 重枚举一次。光标停在一只压在大窗中间的子窗上时（典型：
/// 自己的主设置窗压在终端窗里），重枚举的 z 序抖动会把"第一个包含点"结果换成
/// 背后的大窗——录屏 12~15s 那段框每 0.3~0.5s（正是重枚举节奏）翻一次、每次
/// 重启 100ms 过渡，肉眼就是疯狂闪。
///
/// 所以判据是"不许**在光标没动的前提下**退回包住当前框的外层窗"——两个条件
/// 缺一不可：
/// - 只判"光标在框里就不换"（第一版），光标停在铺满屏的大窗上之后，移进任何
///   内层小窗都还在大框里，候选全被拒，自动框选彻底失效（用户 2026-12-03 报的
///   "鼠标移到窗口上根本不框选"）；
/// - 只判"候选包住就拒"，光标从子窗移到大窗的空白处时会拒绝真正的大窗，框卡
///   在已经离开的子窗上；光标明明已经出框，就不该粘。
///
/// 抖动只发生在"光标没动"的时候，所以这个组合正好只挡抖动：光标还在框内、
/// 列表又给出把框整个包住的外层窗 → 保持；其余一律接受。
///
/// `held` 是上一个自动框（`None` = 还没有）；返回该显示哪个框，`None` =
/// 保持不动（本拍不动作）。
pub fn hover_stick(held : Rect?, cand : Rect, x : Double, y : Double) -> Rect? {
  match held {
    None => Some(cand)
    Some(h) =>
      if h.contains(x, y) && rect_encloses(cand, h, 0.5) {
        None
      } else {
        Some(cand)
      }
  }
}

///|
/// `outer` 是不是把 `inner` 整个包住（四条边都在 `eps` 容差内，允许相等）。
///
/// 与 `rects_close` 同一档容差：同一只窗两次换算的抖动远小于 0.5pt，真正的
/// 外层窗一定远远超出。相等也算包住——同一只窗重复命中没有换的必要。
pub fn rect_encloses(outer : Rect, inner : Rect, eps : Double) -> Bool {
  outer.x0 <= inner.x0 + eps &&
  outer.y0 <= inner.y0 + eps &&
  outer.x1 >= inner.x1 - eps &&
  outer.y1 >= inner.y1 - eps
}

///|
/// 悬停未命中（`T474`）：光标仍在前一个自动框里时**不要**撤销选区。
///
/// 与 `hover_stick` 同一条理由（重枚举抖动会让某一拍找不到窗）：光标明明还
/// 在框里，框却"消失再出现"，看起来同样是闪。返回 `true` = 应该撤掉。
pub fn hover_release(held : Rect?, x : Double, y : Double) -> Bool {
  match held {
    None => true
    Some(h) => !h.contains(x, y)
  }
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
/// 放大镜方块（宽 `bw`、高 `bh`）的落点：默认在光标右下 `pad` 处，要出界就
/// 翻到左上。
///
/// 翻过去仍然出界（光标贴角、或视口比"方块 + 两边留白"还小）时夹回视口内——
/// 宁可盖住光标，也不要画到屏幕外看不见。
///
/// 宽高分开（`T467`）：放大镜现在是一只独立的**小块自绘面**，宽是 HEX 条量出来
/// 的、高是 13 格方块 + 条，两者不等；只按一个边长算会让贴下沿时条伸到屏外
/// （看不见色值，取色功能等于没了）。
pub fn magnifier_rect_origin(
  cx : Double,
  cy : Double,
  bw : Double,
  bh : Double,
  vw : Double,
  vh : Double,
) -> (Double, Double) {
  let pad = 20.0
  let mut x = cx + pad
  let mut y = cy + pad
  if x + bw > vw {
    x = cx - pad - bw
  }
  if y + bh > vh {
    y = cy - pad - bh
  }
  (clampf(x, 0.0, maxf(0.0, vw - bw)), clampf(y, 0.0, maxf(0.0, vh - bh)))
}

///|
/// 放大镜取样矩形的**纯几何**部分：13×13 个格子的中心逻辑坐标 → 底图像素，
/// 再给出这几颗像素的包围盒。
///
/// 为什么值得单独算：`draw_loupe` 原来每格调一次 `canvas_read_pixel`（169 次
/// 跨语言调用/帧），现在改成一次 `canvas_read_region` 取包围盒。取整必须与
/// 旧路径**逐位相同**（`(v * scale).to_int()` 截断），否则放大镜里的格子会
/// 整体偏半格——而这种差分只能靠人眼比对。包围盒外的点（越界）在返回的
/// `(w, h)` 里被"排除"，由调用方按 `-1` 处理。
///
/// 返回 `(x0, y0, w, h)`：包围盒（物理像素、每个坐标都已夹进图内）。
/// `w == 0 || h == 0` 表示一颗都不落在图内，调用方整块走占位色。
pub fn loupe_sample_box(
  cx : Double,
  cy : Double,
  n : Int32,
  scale : Double,
  img_w : Int32,
  img_h : Int32,
) -> (Int32, Int32, Int32, Int32) {
  let half = n / 2
  // 不用 `Int32::max_value()` 当哨兵（MoonBit 的整数没有这个方法），改用
  // "第一次命中"直接建立 `x0/y0`——语义更直白，也省掉一次哨兵比较。
  let mut x0 = 0
  let mut y0 = 0
  let mut x1 = 0
  let mut y1 = 0
  let mut seen = false
  let mut j = 0
  while j < n {
    let mut i = 0
    while i < n {
      let px = ((cx + (i - half).to_double()) * scale).to_int()
      let py = ((cy + (j - half).to_double()) * scale).to_int()
      if px >= 0 && py >= 0 && px < img_w && py < img_h {
        if seen {
          if px < x0 {
            x0 = px
          }
          if py < y0 {
            y0 = py
          }
          if px > x1 {
            x1 = px
          }
          if py > y1 {
            y1 = py
          }
        } else {
          x0 = px
          y0 = py
          x1 = px
          y1 = py
          seen = true
        }
      }
      i = i + 1
    }
    j = j + 1
  }
  if !seen {
    return (0, 0, 0, 0)
  }
  (x0, y0, x1 - x0 + 1, y1 - y0 + 1)
}

///|
/// 从一次 `read_region`（block=1，紧排 RGBA）里取第 `(px, py)` 个物理像素的
/// `0xRRGGBB`；越界或透明（a=0）返回 -1（与 `canvas_read_pixel` 同一条
/// "没有颜色"的口径）。
///
/// `x0/y0` 是读回块左上角、`cw` 是它的宽。单独成函数是为了判据能钉"下标算对
/// 了没有"——错一格在小图上看着像噪声，在大图上就是整块串行。
pub fn loupe_pick(
  bytes : Bytes,
  x0 : Int32,
  y0 : Int32,
  cw : Int32,
  px : Int32,
  py : Int32,
) -> Int32 {
  let lx = px - x0
  let ly = py - y0
  if lx < 0 || ly < 0 || lx >= cw {
    return -1
  }
  let at = (ly * cw + lx) * 4
  if at + 3 >= bytes.length() {
    return -1
  }
  let a = bytes[at + 3].to_int()
  if a == 0 {
    return -1
  }
  // 与 `read_region` 的输出同一口径：内部已按 a 归一（非预乘），a 只当
  // "有没有颜色"的判据；不透明像素逐位精确。
  (bytes[at].to_int() << 16) |
  (bytes[at + 1].to_int() << 8) |
  bytes[at + 2].to_int()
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
/// 保存时该不该先试"抓窗口自身内容"（`T438`）。
///
/// 三个条件缺一不可：①选区是**悬停命中窗口**来的（手拖的矩形没有对应窗口）；
/// ②底图还是**抓屏**来的（换过底图的图没有"屏幕上的那只窗"）；③**没有标注**
/// （标注落在屏幕逻辑坐标上，套进窗口图要先做一次平移，这一版不做，宁可退回
/// 屏幕口径也不许把标注画错位）。抽成纯函数是为了能在 `moon test` 里钉住——
/// 藏在 `save_now` 里时只能靠真跑才观察得到。
pub fn use_window_capture(
  auto : Bool,
  from_capture : Bool,
  annot_count : Int32,
) -> Bool {
  auto && from_capture && annot_count == 0
}

///|
/// 换底图之后「逻辑点 → 图像素」的换算系数（`T432` 阶段 3）。
///
/// Image 控件按 `Contain` 等比铺满视口，所以横向系数就是 `iw / 视口宽`；
/// 竖向由等比保证相同。**不能沿用抓屏那个 `scale`**：抓屏图与屏幕同尺寸，
/// 而打开的图可能只有 1024 宽，沿用屏幕倍率去量会让取色/标注/烧入整块偏出。
/// 退化输入返回 1.0（宁可不动，也不要除以 0）。
pub fn fit_scale(iw : Int32, view_w : Double) -> Double {
  if iw <= 0 || view_w <= 0.0 {
    return 1.0
  }
  iw.to_double() / view_w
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

///|
/// 选"这次截哪块屏"（`T440`）：光标所在屏 > 硬件主屏 > 列表第一块。
///
/// 为什么不是"把所有屏拼成一张"：几块屏缩放不同时（Retina 2x + 1x）不存在
/// 一个统一的物理像素坐标系（见 `moonui_native_display_list` 段注），一块
/// 窗口也只能有一个 backing scale。先做"单屏覆盖"这一档，光标在哪块屏就截
/// 哪块——这是坐标系下唯一能保证逐像素正确的口径。
///
/// 返回下标而不是 `DisplayInfo`：调用方还要拿它去 `screen_capture_display`。
/// 空列表返回 `None`（调用方退回旧的"主屏 + screen_capture"路径，Linux
/// Wayland 缺席时就是这条）。
pub fn pick_display(
  displays : Array[@native-common.DisplayInfo],
  cursor : (Int32, Int32)?,
) -> Int32? {
  if displays.length() == 0 {
    return None
  }
  match cursor {
    Some((cx, cy)) => {
      let mut i = 0
      while i < displays.length() {
        let d = displays[i]
        if d.w > 0 &&
          d.h > 0 &&
          cx >= d.x &&
          cx < d.x + d.w &&
          cy >= d.y &&
          cy < d.y + d.h {
          return Some(i)
        }
        i = i + 1
      }
    }
    None => ()
  }
  let mut i = 0
  while i < displays.length() {
    if displays[i].is_main == 1 {
      return Some(i)
    }
    i = i + 1
  }
  Some(0)
}

///|
/// 光标落在哪块屏的**收缩矩形**里（`T440` 补：切屏防抖）。
///
/// 与 `pick_display` 同一套逻辑点、半开区间，只是每块屏的四边各让 `margin`：
/// 屏幕接缝两侧各有一条 `margin` 宽的死区，光标在死区里返回 `None`（调用方
/// 保持当前屏），必须真正探进另一块屏 `margin` 才算切过去。
///
/// 为什么不用"停留 N 毫秒"：停留是**固定**延迟（每次跨屏都白等），而按光标
/// 深度判只需要多挪 `margin` 点——正常跨屏几乎无感，接缝上的一像素抖动却
/// 正好被挡掉。屏比 `2 × margin` 还小时不加边（否则整块屏都是死区）。
pub fn pick_display_inside(
  displays : Array[@native-common.DisplayInfo],
  cursor : (Int32, Int32),
  margin : Int32,
) -> Int32? {
  let (cx, cy) = cursor
  let mut i = 0
  while i < displays.length() {
    let d = displays[i]
    if d.w > 0 && d.h > 0 {
      let m = if d.w > margin * 2 && d.h > margin * 2 { margin } else { 0 }
      if cx >= d.x + m &&
        cx < d.x + d.w - m &&
        cy >= d.y + m &&
        cy < d.y + d.h - m {
        return Some(i)
      }
    }
    i = i + 1
  }
  None
}

///|
/// 显示器宽（物理像素）= 逻辑点 × scale_pm / 1000。四舍五入，避免 1.25x 这类
/// 非整数倍缩放截断少一格。
pub fn display_px_wide(d : @native-common.DisplayInfo) -> Int32 {
  (d.w.to_double() * d.scale_pm.to_double() / 1000.0 + 0.5).to_int()
}

///|
/// 同上，高。
pub fn display_px_high(d : @native-common.DisplayInfo) -> Int32 {
  (d.h.to_double() * d.scale_pm.to_double() / 1000.0 + 0.5).to_int()
}

///|
/// 选区（逻辑坐标）→ 所选屏的**物理像素**串，给 `native_screen_capture_display`
/// 用（`T440`）。四件事：×scale、夹进屏内、至少 1×1、返回 `(0,0,0,0)` 表示
/// 这块没得抓（贴边/反向）。与 `region_px`（相对图的坐标）同一条夹取纪律，
/// 只是这里的边界是屏而不是图。
pub fn region_display_px(
  rect : Rect,
  scale : Double,
  pw : Int32,
  ph : Int32,
) -> (Int32, Int32, Int32, Int32) {
  if pw <= 0 || ph <= 0 || scale <= 0.0 {
    return (0, 0, 0, 0)
  }
  let mut x = (rect.x0 * scale).round().to_int()
  let mut y = (rect.y0 * scale).round().to_int()
  let mut w = (rect.width() * scale).round().to_int()
  let mut h = (rect.height() * scale).round().to_int()
  if x < 0 {
    w = w + x
    x = 0
  }
  if y < 0 {
    h = h + y
    y = 0
  }
  if x >= pw || y >= ph {
    return (0, 0, 0, 0)
  }
  if x + w > pw {
    w = pw - x
  }
  if y + h > ph {
    h = ph - y
  }
  if w < 1 || h < 1 {
    return (0, 0, 0, 0)
  }
  (x, y, w, h)
}

///|
/// 提示浮层的落点（用户报 `T469`：固定顶栏把系统菜单栏盖住了）。规则按用户
/// 口径：有选区时优先放选区**外**——上方放得下放上方，不够放下方；外面两侧
/// 都放不下才放选区**内**。没选区时锚在底部工具条上方居中。
///
/// 两条硬保留带（用户实测"截取全屏时面板和工具条重叠"咬出来的）：
/// - 顶部 `top_reserve`：覆盖窗盖得住菜单栏，浮层不许再压上去（全屏选区的
///   "内侧顶边"就是菜单栏）；
/// - 底部 `bottom_reserve`：工具条钉在底部（cells y0 = vh-52，含面板 padding），
///   "选区下方"与"内侧"都不许闯进这条带。
///
/// 内侧档在可用带里**贴下沿**（工具条上方）——全屏选区的内侧唯一避不开系统
/// UI 的落点就是它。水平一律锚点居中、垂直夹进视口。返回面板左上角。
/// 纯几何，判据在 `geom_wbtest.mbt`。
pub fn hint_panel_layout(
  vw : Double,
  vh : Double,
  sel : Rect?,
  pw : Double,
  ph : Double,
) -> (Double, Double) {
  let gap = 10.0
  let margin = 8.0
  let top_reserve = 34.0
  let bottom_reserve = 72.0
  let pw = clampf(pw, 0.0, maxf(0.0, vw - 2.0 * margin))
  let ph = clampf(ph, 0.0, maxf(0.0, vh - 2.0 * margin))
  let y_bottom_most = maxf(margin, vh - bottom_reserve - ph)
  let (cx, y_init) = match sel {
    Some(r) => ((r.x0 + r.x1) / 2.0, r.y0 - gap - ph)
    None => (vw / 2.0, vh - ph - bottom_reserve)
  }
  let mut y = y_init
  if y < top_reserve {
    // 上方不够：先试下方（不许闯底部工具条带）；再不行才进选区内侧。
    match sel {
      Some(r) => {
        let below = r.y1 + gap
        if below + ph <= vh - bottom_reserve {
          y = below
        } else {
          // 内侧：可用带 = 选区内夹掉两条保留带；贴下沿放。
          let lo = maxf(r.y0 + gap, top_reserve)
          let hi = minf(r.y1 - ph - gap, y_bottom_most)
          y = if hi >= lo { hi } else { lo }
        }
      }
      None => ()
    }
  }
  // 无选区的底部锚点只在极矮视口下越界；内侧档已经自觉避开两条保留带，
  // 这里的夹取只兜底。
  y = clampf(y, margin, y_bottom_most)
  let x = clampf(cx - pw / 2.0, margin, maxf(margin, vw - margin - pw))
  (x, y)
}
