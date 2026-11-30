///|
/// 标注层：工具枚举、标注模型、几何（箭头/椭圆环/荧光笔带）、撤销重做。
///
/// 与 `geom.mbt` 同一条分工：这里的全是纯计算，`main.mbt` 只负责事件与把
/// 结果画出来。分成两个文件是因为几何关注"选区怎么变形"，这里关注"画上去
/// 的东西长什么样"——判据也分开，`geom_wbtest.mbt` / `annot_wbtest.mbt`。
///
/// 坐标口径与 `geom.mbt` 一致：**逻辑坐标**，物理像素换算在保存那一步做。
/// 标注目前只活在覆盖窗上（保存仍是干净原图），烧进 PNG 需要"画布像素回读
/// + 编码"这条 ABI，见 `TODO.md` 阶段 2 最后两条。

///|
/// 工具条上的工具。`Select` 是默认态（拖框选 / 调手柄 / 平移）。
#derive(Debug, Eq)
pub enum Tool {
  Select
  Rect
  Ellipse
  Arrow
  Line
  Pen
  Highlighter
}

///|
/// 工具的中文短名（工具条上画的那个字）。
pub fn Tool::label(self : Tool) -> String {
  match self {
    Tool::Select => "选择"
    Tool::Rect => "矩形"
    Tool::Ellipse => "椭圆"
    Tool::Arrow => "箭头"
    Tool::Line => "直线"
    Tool::Pen => "画笔"
    Tool::Highlighter => "高亮"
  }
}

///|
/// 键盘切换键（单字母，与上游 snow-shot 的肌肉记忆对齐不了就取最直观的）。
pub fn Tool::hotkey(self : Tool) -> String {
  match self {
    Tool::Select => "v"
    Tool::Rect => "r"
    Tool::Ellipse => "e"
    Tool::Arrow => "a"
    Tool::Line => "l"
    Tool::Pen => "p"
    Tool::Highlighter => "h"
  }
}

///|
/// 按键 → 工具。不认识就返回 `None`（调用方保持当前工具不变）。
///
/// 大小写都收：mac 上按住某键不放时后端给的是小写，但 Shift+字母给大写，
/// 两个都认省得用户以为快捷键坏了。
pub fn tool_by_key(k : String) -> Tool? {
  let keys : Array[(String, Tool)] = [
    ("v", Tool::Select),
    ("r", Tool::Rect),
    ("e", Tool::Ellipse),
    ("a", Tool::Arrow),
    ("l", Tool::Line),
    ("p", Tool::Pen),
    ("h", Tool::Highlighter),
  ]
  let mut i = 0
  while i < keys.length() {
    let (key, t) = keys[i]
    if k == key || k == key.to_upper() {
      return Some(t)
    }
    i = i + 1
  }
  None
}

///|
/// 是不是"画东西"的工具（`Select` 以外都算）。
pub fn Tool::is_annot(self : Tool) -> Bool {
  self != Tool::Select
}

///|
/// 一条标注。
///
/// 两种形状共用一只结构体，因为画的时候要按 `kind` 分派、存的时候要按顺序
/// 重放，分成两个类型反而要在历史里装两种东西。约定：
/// - `x0,y0,x1,y1` 恒是**归一后的包围盒**（判断空、画矩形/椭圆都用它）；
/// - `pts` 存**原始顺序**的点：矩形/椭圆只有两个（用不到，但留着一致），
///   箭头/直线是"从哪拖到哪"（归一化会丢掉方向，箭头就指反了），画笔/高亮
///   是全部采样点。
pub struct Annot {
  kind : Tool
  rgb : Int32
  width : Double
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
  pts : Array[(Double, Double)]
}

///|
/// 两点式标注（矩形 / 椭圆 / 箭头 / 直线）。四个坐标自动归一，
/// 用户从哪个方向拖都一样。
pub fn Annot::shape(
  kind : Tool,
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  rgb : Int32,
  width : Double,
) -> Annot {
  Annot::{
    kind,
    rgb,
    width,
    x0: minf(ax, bx),
    y0: minf(ay, by),
    x1: maxf(ax, bx),
    y1: maxf(ay, by),
    pts: [(ax, ay), (bx, by)],
  }
}

///|
/// 折线式标注（画笔 / 高亮）。首末点另存一份，算包围盒/判空不用每次扫数组。
pub fn Annot::stroke(
  kind : Tool,
  pts : Array[(Double, Double)],
  rgb : Int32,
  width : Double,
) -> Annot {
  if pts.length() == 0 {
    return Annot::{ kind, rgb, width, x0: 0.0, y0: 0.0, x1: 0.0, y1: 0.0, pts, }
  }
  let (fx, fy) = pts[0]
  let (lx, ly) = pts[pts.length() - 1]
  Annot::{
    kind,
    rgb,
    width,
    x0: minf(fx, lx),
    y0: minf(fy, ly),
    x1: maxf(fx, lx),
    y1: maxf(fy, ly),
    pts,
  }
}

///|
/// 这条标注值不值得留下（点一下没拖动、画笔只有一个采样点）。
///
/// 留着会变成"看不见的标注"：撤销时要按两次才退掉一个，用户会以为撤销坏了。
/// 阈值取 3 逻辑点——比一次点击的抖动大，比有意画的最短一笔小。
pub fn Annot::is_meaningful(self : Annot) -> Bool {
  match self.kind {
    Tool::Pen | Tool::Highlighter => self.pts.length() >= 2
    Tool::Rect | Tool::Ellipse | Tool::Arrow | Tool::Line =>
      self.x1 - self.x0 >= 3.0 || self.y1 - self.y0 >= 3.0
    Tool::Select => false
  }
}

///|
/// 去重：丢掉与**上一个保留点**距离小于 `min_d` 的采样点。
///
/// 为什么必须去：鼠标停下时后端仍会持续报同一个坐标，`MouseMove` 里逐点
/// push 会攒出一串零长度线段；而线段法向量要做除以长度的归一化，长度 0
/// 直接得到 NaN，整条带子静默画不出来（且判据里看不出异常，只是"什么都没
/// 画"）。
pub fn dedupe(
  pts : Array[(Double, Double)],
  min_d : Double,
) -> Array[(Double, Double)] {
  let out : Array[(Double, Double)] = []
  let mut i = 0
  while i < pts.length() {
    let (x, y) = pts[i]
    if out.length() == 0 {
      out.push((x, y))
    } else {
      let (px, py) = out[out.length() - 1]
      let dx = x - px
      let dy = y - py
      if (dx * dx + dy * dy).sqrt() >= min_d {
        out.push((x, y))
      }
    }
    i = i + 1
  }
  out
}

///|
/// 箭头尖：返回 `[tip, barb_left, barb_right]` 三个点（`fill_polygon` 直接吃）。
///
/// 尺寸约束两条：
/// - 头长跟线宽走（`width × 4`），夹在 8..24 之间：太小的头在大图上看不见，
///   太大的头在短线上会把线整个吃掉；
/// - 头长不超过线段的一半——否则短箭头会变成一个三角形，方向都看不出来。
///
/// 退化（长度 < 0.5）返回空数组：此时方向没有意义，硬算会得到 NaN 并把
/// 整个 `fill_polygon` 画成一团。
pub fn arrow_head(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  width : Double,
) -> Array[(Double, Double)] {
  let dx = bx - ax
  let dy = by - ay
  let len = (dx * dx + dy * dy).sqrt()
  if len < 0.5 {
    return []
  }
  let ux = dx / len
  let uy = dy / len
  let head = clampf(width * 4.0, 8.0, minf(24.0, len * 0.5))
  // 倒刺张角 26°：约 tan(26°) = 0.488，取 0.45 让箭头看起来比"正三角"瘦一点，
  // 与上游 snow-shot 的观感接近。
  let wing = head * 0.45
  let base_x = bx - ux * head
  let base_y = by - uy * head
  // 法向 = 方向左转 90°。
  let nx = -uy
  let ny = ux
  [
    (bx, by),
    (base_x + nx * wing, base_y + ny * wing),
    (base_x - nx * wing, base_y - ny * wing),
  ]
}

///|
/// 椭圆环：返回一条**闭合多边形**的顶点表（外圈正向 N 点 + 内圈反向 N 点）。
///
/// 为什么不用 `stroke_arc`：那条命令只画圆（圆心 + 半径），画椭圆得靠缩放，
/// 而画布/`DrawList` 都没有缩放变换。用"外圈 + 内圈"拼一条环形多边形交给
/// `fill_polygon`，一条命令、无接缝、线宽精确——比 72 条 `Line` 拼椭圆干净
/// 得多（拼出来的接缝在加粗后会露出来）。
///
/// 退化（任一边 < 1）返回空：零面积画不出环。
pub fn ellipse_ring(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
  thickness : Double,
  segments : Int32,
) -> Array[(Double, Double)] {
  let w = x1 - x0
  let h = y1 - y0
  if w < 1.0 || h < 1.0 || segments < 4 {
    return []
  }
  let cx = (x0 + x1) / 2.0
  let cy = (y0 + y1) / 2.0
  let rx = w / 2.0
  let ry = h / 2.0
  let t = clampf(thickness, 0.5, minf(rx, ry) - 0.5)
  let ix = maxf(0.1, rx - t)
  let iy = maxf(0.1, ry - t)
  let out : Array[(Double, Double)] = []
  let two_pi = 6.283185307179586
  // 外圈**取到 segments 这个下标为止**（`0..=segments`，末点与首点重合）。
  //
  // 为什么非得多这两个点：环是一刀剪开后摊平的带子，外圈只画到
  // `(segments-1)/segments` 圈的话，剪口处（3 点钟方向）会留下一块约
  // `360°/segments` 的**缺口**——本轮真跑截图里就是一道竖着的断口（一眼
  // 看着像"椭圆没画完"）。末点回到角度 0，剪口两边重合，环就闭死了；
  // 代价只是两个重合点（填充时是零长度边，无影响）。
  let mut i = 0
  while i <= segments {
    let a = two_pi * i.to_double() / segments.to_double()
    out.push((cx + rx * @math.cos(a), cy + ry * @math.sin(a)))
    i = i + 1
  }
  let mut j = segments
  while j >= 0 {
    let a = two_pi * j.to_double() / segments.to_double()
    out.push((cx + ix * @math.cos(a), cy + iy * @math.sin(a)))
    j = j - 1
  }
  out
}

///|
/// 折线加粗成一条**闭合带子**的顶点表（荧光笔用）。
///
/// 为什么荧光笔非得这么画：`DrawList::line` 没有 alpha，半透明只能走
/// `fill_polygon`；而"每段一个四边形"会在每个拐点叠一层，半透明叠两次就
/// 变成深色的关节，看着像画坏了。整条带子做成一个多边形、一次填充，透明度
/// 就只作用一次。
///
/// 拐点用**斜接**（miter）：顶点法向取相邻两段法向的平均，偏移量按
/// `1/cos(半角)` 放大，夹在 `2 × half` 之内——不夹的话近 180° 折返会甩出一根
/// 长刺（数学上趋于无穷）。
///
/// 采样点少于 2 个返回空：一个点画不出带子（该走圆头，属于另开一条）。
pub fn ribbon(
  pts : Array[(Double, Double)],
  half : Double,
) -> Array[(Double, Double)] {
  if pts.length() < 2 || half <= 0.0 {
    return []
  }
  let n = pts.length()
  // 每段的单位法向（左转 90°）。
  let nx : Array[Double] = []
  let ny : Array[Double] = []
  let mut i = 0
  while i < n - 1 {
    let (x0, y0) = pts[i]
    let (x1, y1) = pts[i + 1]
    let dx = x1 - x0
    let dy = y1 - y0
    let len = (dx * dx + dy * dy).sqrt()
    if len <= 1.0e-9 {
      // 零长度段：法向无法定义。给一个默认值而不是跳过——跳过会让法向
      // 数组与点数组错位，后面按下标取就全串了。
      nx.push(0.0)
      ny.push(-1.0)
    } else {
      nx.push(-dy / len)
      ny.push(dx / len)
    }
    i = i + 1
  }
  let left : Array[(Double, Double)] = []
  let right : Array[(Double, Double)] = []
  let mut k = 0
  while k < n {
    let mut mx = 0.0
    let mut my = 0.0
    if k == 0 {
      mx = nx[0]
      my = ny[0]
    } else if k == n - 1 {
      mx = nx[n - 2]
      my = ny[n - 2]
    } else {
      mx = nx[k - 1] + nx[k]
      my = ny[k - 1] + ny[k]
    }
    let ml = (mx * mx + my * my).sqrt()
    let endpoint = k == 0 || k == n - 1
    if ml <= 1.0e-6 {
      // 正好折返（两段法向抵消）：退回前一段法向，别在这里除零。
      mx = nx[if k == 0 { 0 } else { k - 1 }]
      my = ny[if k == 0 { 0 } else { k - 1 }]
    } else {
      mx = mx / ml
      my = my / ml
    }
    // 斜接放大只对**拐点**成立：两条法向之和的长度是 `2cos(半角)`，所以
    // `half / (ml/2)` 就是斜接长度。端点只有一条法向（`ml == 1`），套同一个
    // 公式会凭空放大两倍——本轮判据第一次就是被这条打红的（端点偏移成了
    // 18 而不是 9）。端点直接给 `half`。
    let off = if endpoint {
      half
    } else {
      // 夹在 0.25 以上 = 放大不超过 4 倍（折角小于约 29°）；不夹的话近 180°
      // 折返会甩出一根长刺（数学上趋于无穷）。
      let cos_half = maxf(0.25, minf(1.0, ml / 2.0))
      half / cos_half
    }
    let (px, py) = pts[k]
    left.push((px + mx * off, py + my * off))
    right.push((px - mx * off, py - my * off))
    k = k + 1
  }
  // 外圈正向 + 内圈反向，拼成一条闭合环。
  let out : Array[(Double, Double)] = []
  let mut a = 0
  while a < left.length() {
    out.push(left[a])
    a = a + 1
  }
  let mut b = right.length() - 1
  while b >= 0 {
    out.push(right[b])
    b = b - 1
  }
  out
}

///|
/// 撤销 / 重做。两条栈：`done` 是画上去的，`undone` 是被撤销下来待重做的。
///
/// 一个容易写错的语义：**撤销之后再画新东西，`undone` 必须清空**。不清的话
/// 重做会把一条"画在另一条线之后"的旧标注接回来，先后顺序就乱了（也是所有
/// 编辑器都这么做的原因——分支历史得靠别的机制，不该藏在重做栈里）。
pub struct History {
  done : Array[Annot]
  mut undone : Array[Annot]
}

///|
pub fn History::new() -> History {
  History::{ done: [], undone: [], }
}

///|
pub fn History::push(self : History, a : Annot) -> Unit {
  self.done.push(a)
  if self.undone.length() > 0 {
    self.undone = []
  }
}

///|
/// 撤销一条；没得撤返回 `false`（调用方据此决定要不要提示"没有可撤销的"，
/// 而不是盲目 `repaint` 一次让用户以为生效了）。
pub fn History::undo(self : History) -> Bool {
  if self.done.length() == 0 {
    return false
  }
  match self.done.pop() {
    Some(a) => {
      self.undone.push(a)
      true
    }
    None => false
  }
}

///|
pub fn History::redo(self : History) -> Bool {
  if self.undone.length() == 0 {
    return false
  }
  match self.undone.pop() {
    Some(a) => {
      self.done.push(a)
      true
    }
    None => false
  }
}

///|
pub fn History::can_undo(self : History) -> Bool {
  self.done.length() > 0
}

///|
pub fn History::can_redo(self : History) -> Bool {
  self.undone.length() > 0
}

///|
pub fn History::count(self : History) -> Int32 {
  self.done.length()
}

///|
/// 已提交的标注（按画上去的顺序）。返回内部数组本身而不是拷贝：每帧重绘
/// 都要遍历一遍，全屏重绘 60fps 下拷贝是白花钱；调用方只读不改。
pub fn History::items(self : History) -> Array[Annot] {
  self.done
}

///|
/// 工具条的布局：底部居中一排格子，每格一个工具。返回 `[x, y, w, h]`。
///
/// 单独抽出来是为了让"点哪个格子切哪个工具"能下判据——这类界面代码最典型
/// 的 bug 是画的地方与判的地方各算一遍坐标，加了 padding 就错位一格。
pub fn toolbar_layout(
  vw : Double,
  vh : Double,
) -> Array[(Double, Double, Double, Double)] {
  let n = 7
  let cw = 62.0
  let ch = 34.0
  let gap = 6.0
  let pad = 8.0
  let total = n.to_double() * cw + (n - 1).to_double() * gap + 2.0 * pad
  let x0 = (vw - total) / 2.0
  let y0 = vh - ch - pad - 10.0
  let out : Array[(Double, Double, Double, Double)] = []
  let mut i = 0
  while i < n {
    out.push((x0 + pad + i.to_double() * (cw + gap), y0, cw, ch))
    i = i + 1
  }
  out
}

///|
/// 命中工具条的哪一格。`None` = 点在工具条外（调用方按正常画布逻辑处理）。
pub fn toolbar_hit(vw : Double, vh : Double, x : Double, y : Double) -> Tool? {
  let cells = toolbar_layout(vw, vh)
  let tools : Array[Tool] = [
    Tool::Select,
    Tool::Rect,
    Tool::Ellipse,
    Tool::Arrow,
    Tool::Line,
    Tool::Pen,
    Tool::Highlighter,
  ]
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if x >= cx && x < cx + cw && y >= cy && y < cy + ch {
      return Some(tools[i])
    }
    i = i + 1
  }
  None
}
