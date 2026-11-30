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
///
/// 顺序就是工具条上的顺序：判定"点哪格是哪个工具"（`toolbar_hit`）、画
/// （`draw_toolbar`）与格数（`toolbar_layout`）都从 `tool_all()` 取，别再各写
/// 一份数组——三处各写一份是这类界面最经典的错位来源（加一个工具就漏一处）。
#derive(Debug, Eq)
pub enum Tool {
  Select
  Rect
  Ellipse
  Arrow
  Line
  Pen
  Highlighter
  Mosaic
  Number
  Text
}

///|
/// 工具条顺序（唯一来源）。`T433` 加马赛克与序号时就是靠这条把三处数组收成
/// 一处：以前 `toolbar_hit` 与 `draw_toolbar` 各有一份 7 元素数组、`layout`
/// 里还硬编码着 `n = 7`，加工具必然漏改一处。
pub fn tool_all() -> Array[Tool] {
  [
    Tool::Select,
    Tool::Rect,
    Tool::Ellipse,
    Tool::Arrow,
    Tool::Line,
    Tool::Pen,
    Tool::Highlighter,
    Tool::Mosaic,
    Tool::Number,
    Tool::Text,
  ]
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
    Tool::Mosaic => "马赛克"
    Tool::Number => "序号"
    Tool::Text => "文字"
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
    Tool::Mosaic => "m"
    Tool::Number => "n"
    // `t` 没被任何工具占用（`s` 是"选择"的直觉键但 `v` 已经是它了，别抢）。
    Tool::Text => "t"
  }
}

///|
/// 按键 → 工具。不认识就返回 `None`（调用方保持当前工具不变）。
///
/// 大小写都收：mac 上按住某键不放时后端给的是小写，但 Shift+字母给大写，
/// 两个都认省得用户以为快捷键坏了。
pub fn tool_by_key(k : String) -> Tool? {
  for t in tool_all() {
    let key = t.hotkey()
    if k == key || k == key.to_upper() {
      return Some(t)
    }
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
///   是全部采样点；
/// - `width` 是"工具自己的粗细"：线宽（逻辑点）/ 高亮带高 / 马赛克块边长 /
///   序号圆半径。四种含义共用一个字段是因为它们都只有"一个连续参数"，分成
///   四个字段会让每条标注带着三个空字段；
/// - `label` 只有序号用（0 = 没有编号）：编号在**盖下去那一刻**定死，不按
///   "第几条"现算——现算的话撤销中间一条会让后面的全部重编号，而截图上的
///   序号是要跟正文对得上的（用户说的是"第 3 点"）；
/// - `text` 只有文字标注用（空串 = 没有正文）：正文存在标注上，跟 `label` 同
///   一条理由（存的是"当时写下的那句话"，不是指向某个文本框的引用）。
pub struct Annot {
  kind : Tool
  rgb : Int32
  width : Double
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
  pts : Array[(Double, Double)]
  label : Int32
  text : String
}

///|
/// 两点式标注（矩形 / 椭圆 / 箭头 / 直线 / 马赛克）。四个坐标自动归一，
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
    label: 0,
    text: "",
  }
}

///|
/// 序号（实心圆 + 居中数字）：圆心 + 编号 + 半径。不是拖出来的，是点出来的，
/// 所以没有"两点"这回事——`x0,y0` 就是圆心，包围盒取"圆的外接正方形"，
/// 这样"空标注"判定（`is_meaningful`）与撤销时的判断都能走同一条路。
pub fn Annot::badge(n : Int32, cx : Double, cy : Double, rgb : Int32) -> Annot {
  let r = badge_radius(n)
  Annot::{
    kind: Tool::Number,
    rgb,
    width: r,
    x0: cx - r,
    y0: cy - r,
    x1: cx + r,
    y1: cy + r,
    pts: [(cx, cy)],
    label: n,
    text: "",
  }
}

///|
/// 序号圆里数字的字号（逻辑点）。与 `badge_radius` 配套：12pt 半径塞 15pt
/// 的字，两位数（13.5 半径）也还留得下一点余量。
pub const BADGE_FONT : Double = 15.0

///|
/// 序号圆的半径：一位数 12pt、两位数 13.5、三位及以上 15。数字越多圆越大，
/// 不然"12"会顶满圆、看着像画歪了。（半径也存进 `width`，绘制只读那里。）
pub fn badge_radius(n : Int32) -> Double {
  if n >= 100 {
    15.0
  } else if n >= 10 {
    13.5
  } else {
    12.0
  }
}

///|
/// 文字标注的字号（逻辑点）。18pt 是"贴在截图上当批注"的一档：12pt 在
/// Retina 整屏图上小到要凑近看，24pt 又会盖住它想说明的那块内容。
pub const TEXT_FONT : Double = 18.0

///|
/// 行高倍数。只用来估包围盒的高度（真正的排版在后端，逐行位置不归这里管）：
/// 1.35 是这几套系统字体（PingFang / 微软雅黑 / Cantarell）常见的行高比。
pub const TEXT_LINE : Double = 1.35

///|
/// 文字标注：落点 + 正文。文本从落点往右排，`y` 是**首行顶边**（与
/// `DrawList::text` / `canvas_draw_text` 同口径，不是基线）。
///
/// 宽度要量字体才知道，这里留 0——绘制、烧入、命中都不读它；高度按行高估
/// 一个，让包围盒不是零面积（将来按包围盒裁剪/缩放时，文字不该被当成空）。
/// 正文为空时 `is_meaningful` 为假，落不下去（空标注撤销要按两次）。
pub fn Annot::text(
  s : String,
  x : Double,
  y : Double,
  size : Double,
  rgb : Int32,
) -> Annot {
  Annot::{
    kind: Tool::Text,
    rgb,
    width: size,
    x0: x,
    y0: y,
    x1: x,
    y1: y + size * TEXT_LINE,
    pts: [(x, y)],
    label: 0,
    text: s,
  }
}

///|
/// 文字编辑会话（`T434`）：一个落点、一段正文、一个插入点。
///
/// 为什么单独一只结构体而不是直接塞进 `Shot`：正文编辑有三种来源（mac 的
/// 输入法代理、裸键回落、将来的 Windows/Linux 代理），它们的差别只在
/// "谁在改 text"，改完之后要落章的那段逻辑是同一段——把状态收在一处，
/// 三种来源各自只负责 `mirror` 或 `insert`/`backspace`。
pub struct TextEdit {
  /// 落点（逻辑坐标，左上角、首行顶边）。
  x : Double
  y : Double
  /// 当前正文。代理接管时它是"已定稿 + 组合串"的整段镜像（`NSTextView` 的
  /// `string` 本来就含标记区，别自己拼）。
  mut text : String
  /// 组合串（没在组合 = 空串）。绘制时给这一段加下划线，长度从 `caret`
  /// 往回数 `marked.length()` 个下标。
  mut marked : String
  /// 插入点（UTF-16 下标，与 MoonBit String、`canvas_ime_caret` 同口径）。
  mut caret : Int32
  /// 代理是否接管。`false` = 裸键回落（代理过不来：Windows 的桩、Linux 的
  /// 真输入法未接、或窗口抢焦点失败）——这时字符由 `insert` 自己吃 `KeyDown`。
  proxy : Bool
}

///|
pub fn TextEdit::new(x : Double, y : Double, proxy : Bool) -> TextEdit {
  TextEdit::{ x, y, text: "", marked: "", caret: 0, proxy, }
}

///|
/// 插入点之前的那一段（画光标要量它的宽度）。下标先夹到合法区间：代理给的
/// `caret` 是 UTF-16 下标，理论上恒在范围内，但组合串刚上屏那一圈可能比
/// 本地镜像长一位（上一轮的 `text`），不夹会 panic。
pub fn TextEdit::prefix(self : TextEdit) -> String {
  let n = self.text.length()
  let c = if self.caret < 0 {
    0
  } else if self.caret > n {
    n
  } else {
    self.caret
  }
  self.text[0:c].to_owned()
}

///|
/// 插入点之后的那一段（在中间插入字符时用）。
pub fn TextEdit::suffix(self : TextEdit) -> String {
  let n = self.text.length()
  let c = if self.caret < 0 {
    0
  } else if self.caret > n {
    n
  } else {
    self.caret
  }
  self.text[c:n].to_owned()
}

///|
/// 在插入点插入一段（裸键回落路径）。`caret` 跟着后移同样的长度。
pub fn TextEdit::insert(self : TextEdit, s : String) -> Unit {
  if s.length() == 0 {
    return
  }
  let n = self.text.length()
  let c = if self.caret < 0 {
    0
  } else if self.caret > n {
    n
  } else {
    self.caret
  }
  self.text = self.prefix() + s + self.suffix()
  self.caret = c + s.length()
}

///|
/// 退格：删插入点**之前**一个 UTF-16 单位。
///
/// 只删一个 code unit 而不是一个字形簇：这条路径只在裸键回落时走（ASCII
/// 输入），代理接管时的退格由 `NSTextView` 自己处理，轮不到这里。
pub fn TextEdit::backspace(self : TextEdit) -> Unit {
  let n = self.text.length()
  let c = if self.caret < 0 {
    0
  } else if self.caret > n {
    n
  } else {
    self.caret
  }
  if c == 0 {
    return
  }
  self.text = self.text[0:c - 1].to_owned() + self.text[c:n].to_owned()
  self.caret = c - 1
}

///|
/// 整段覆盖（代理镜像路径）：正文、组合串、插入点一起换。
///
/// 三样一起给而不是分三次 set：它们来自同一圈读回，分三次会让中间那一帧
/// 出现"新正文 + 旧插入点"的组合，光标当场跳一下。
pub fn TextEdit::mirror(
  self : TextEdit,
  text : String,
  marked : String,
  caret : Int32,
) -> Bool {
  if self.text == text && self.marked == marked && self.caret == caret {
    return false
  }
  self.text = text
  self.marked = marked
  self.caret = caret
  true
}

///|
/// 落章：正文非空才给一条标注，空串给 `None`（调用方据此说"空文字没落下"，
/// 而不是塞一条看不见的标注进历史）。
pub fn TextEdit::to_annot(self : TextEdit, rgb : Int32) -> Annot? {
  if self.text.length() == 0 {
    None
  } else {
    Some(Annot::text(self.text, self.x, self.y, TEXT_FONT, rgb))
  }
}

///|
/// 裸键回落：把一个键名翻译成可插入的字符。`None` = 这个键不产生字符
/// （功能键、方向键、组合键）。
///
/// 判断只看"键名长度为 1"：后端对不可打印键给的是 `"Enter"` / `"Tab"` /
/// `"Left"` / `"F1"` 这类多字符名，长度恰好为 1 的基本都是可打印字符。这条
/// 简化是有意的——它只服务"没有输入法代理"的兜底，真要完整覆盖得等三端
/// 代理都接上，那时候这条路径就不走了。
pub fn key_char(k : String) -> String? {
  if k == " " || k == "Space" {
    return Some(" ")
  }
  if k.length() == 1 {
    Some(k)
  } else {
    None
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
    return Annot::{
      kind,
      rgb,
      width,
      x0: 0.0,
      y0: 0.0,
      x1: 0.0,
      y1: 0.0,
      pts,
      label: 0,
      text: "",
    }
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
    label: 0,
    text: "",
  }
}

///|
/// 这条标注值不值得留下（点一下没拖动、画笔只有一个采样点）。
///
/// 留着会变成"看不见的标注"：撤销时要按两次才退掉一个，用户会以为撤销坏了。
/// 阈值取 3 逻辑点——比一次点击的抖动大，比有意画的最短一笔小。
///
/// 序号是**点出来**的，一次点击就是完整的一条（没有"拖太短"这回事），所以
/// 无条件为真；马赛克与矩形同一条尺寸门槛（小于 3pt 的马赛克看不见任何块）。
pub fn Annot::is_meaningful(self : Annot) -> Bool {
  match self.kind {
    Tool::Pen | Tool::Highlighter => self.pts.length() >= 2
    Tool::Number => true
    // 文字看**有没有正文**，跟拖动距离无关：空串落下去是一条看不见的标注
    // （撤销要按两次），有字的哪怕只一个字也是完整一条（用户敲下回车就是它）。
    Tool::Text => self.text.length() > 0
    Tool::Rect | Tool::Ellipse | Tool::Arrow | Tool::Line | Tool::Mosaic =>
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
/// 实心圆的多边形顶点表（序号用）。`fill_polygon` 直接吃。
///
/// 与 `ellipse_ring` 的区别：这里只要一圈、没有内圈，所以 `i < segments`
/// （不取等号）——取了等号会多一个与首点重合的零长度边，填充没影响，但判据
/// 里点数就对不上了。
pub fn circle_points(
  cx : Double,
  cy : Double,
  r : Double,
  segments : Int32,
) -> Array[(Double, Double)] {
  let out : Array[(Double, Double)] = []
  if r <= 0.0 || segments < 3 {
    return out
  }
  let two_pi = 6.283185307179586
  let mut i = 0
  while i < segments {
    let a = two_pi * i.to_double() / segments.to_double()
    out.push((cx + r * @math.cos(a), cy + r * @math.sin(a)))
    i = i + 1
  }
  out
}

///|
/// 马赛克一帧最多画多少块。
///
/// 每块是一次 `fill_rect`：全屏（5120×2880 物理）按 12pt 块切就是 4 万多块，
/// 预览每帧发 4 万多条绘制命令、烧入也要逐条走一遍，卡得没法用。4096 这一档
/// 在 4K 上块边长会自适应到约 96 物理像素（大块粗马赛克），观感仍然正确，
/// 只是"块更粗"——马赛克本来就没有唯一正确的块大小。
pub const MAX_MOSAIC_CELLS : Int32 = 4096

///|
/// 块网格的行列数（`w×h` 的物理区域按 `block` 边长切，向上取整）。
///
/// `block <= 0` 或尺寸非正返回 0：调用方据此判断"这块没有可画的"。
/// 用 `(w + block - 1) / block` 而不是 `w / block`：向上取整才能保证最后
/// 那一列/行（不满一个块）也在网格里，`floor` 会把它整条丢掉——现象是马赛克
/// 右边缘/下边缘留一条没处理的"亮边"。
pub fn mosaic_cell_count(w : Int32, h : Int32, block : Int32) -> Int32 {
  if w <= 0 || h <= 0 || block <= 0 {
    return 0
  }
  (w + block - 1) / block * ((h + block - 1) / block)
}

///|
/// 实际使用的块边长（物理像素）：从 `block` 开始**倍增**，直到格数不超过
/// `max_cells`。
///
/// 为什么用倍增而不是"开方求最小可行块"：倍增只会让块变得更粗（观感线性），
/// 而开方出来的块长会让同一张图在不同选区宽度下块大小乱跳；且倍增不会死循环
/// （`b` 严格递增、格数单调不增，最多 log2 次）。
pub fn mosaic_block_px(
  w : Int32,
  h : Int32,
  block : Int32,
  max_cells : Int32,
) -> Int32 {
  let mut b = if block < 1 { 1 } else { block }
  if w <= 0 || h <= 0 || max_cells < 1 {
    return b
  }
  while mosaic_cell_count(w, h, b) > max_cells {
    b = b * 2
  }
  b
}

///|
/// 块网格的矩形表（物理像素，`(x, y, w, h)`）：按 `block` 切，**右/下边缘的
/// 块按剩余像素截断**（不越出请求矩形）。
///
/// 截断这件事必须做：`read_region` 会把越界部分与位图求交，但块矩形越出去
/// 会让"块的实心色块"盖住区域外的像素——预览上是选区边上多出一条彩色带，
/// 烧入后就是真把它画进了输出图。
pub fn mosaic_cells(
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  block : Int32,
) -> Array[(Int32, Int32, Int32, Int32)] {
  let out : Array[(Int32, Int32, Int32, Int32)] = []
  if w <= 0 || h <= 0 || block <= 0 {
    return out
  }
  let mut cy = 0
  while cy * block < h {
    let ry = y + cy * block
    let rh = minf((h - cy * block).to_double(), block.to_double()).to_int()
    let mut cx = 0
    while cx * block < w {
      let rx = x + cx * block
      let rw = minf((w - cx * block).to_double(), block.to_double()).to_int()
      out.push((rx, ry, rw, rh))
      cx = cx + 1
    }
    cy = cy + 1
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
/// 下一个序号：**已有编号的最大值 + 1**，不是"条数 + 1"。
///
/// 两个理由：①非序号标注（矩形、画笔……）也占条数，按条数算会莫名跳号——
/// 画了三个框之后，第一个序号变成 4；②撤销掉末尾那个序号再盖一个，按条数
/// 算会得到一个与"还没撤掉时那个号"相同的数字，写在正文里会指错东西。
///
/// 已盖下去的编号**不重排**（`label` 存在标注上）：截图上的序号是给人对着
/// 正文看的，撤销中间一条就让后面全变号，比跳号糟得多。
pub fn History::next_number(self : History) -> Int32 {
  let mut n = 0
  for a in self.done {
    if a.kind == Tool::Number && a.label > n {
      n = a.label
    }
  }
  n + 1
}

///|
/// 工具条的布局：底部居中一排格子，每格一个工具。返回 `[x, y, w, h]`。
///
/// 单独抽出来是为了让"点哪个格子切哪个工具"能下判据——这类界面代码最典型
/// 的 bug 是画的地方与判的地方各算一遍坐标，加了 padding 就错位一格。
///
/// 格宽**自适应**（`T433` 起 9 个工具）：默认 62pt，视口窄时按可用宽度均分
/// 到 30pt 为止。写死 62 的话 9 格要 622pt，1280 宽以下是够的，但用户把小窗
/// 拖窄（或副屏是 1024）时工具条会左右溢出到屏幕外——右边的"序号"直接点不到。
pub fn toolbar_layout(
  vw : Double,
  vh : Double,
) -> Array[(Double, Double, Double, Double)] {
  let n = tool_all().length()
  let ch = 34.0
  let gap = 6.0
  let pad = 8.0
  let avail = vw - 2.0 * pad - (n - 1).to_double() * gap
  let cw = clampf(avail / n.to_double(), 30.0, 62.0)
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
  let tools = tool_all()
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
