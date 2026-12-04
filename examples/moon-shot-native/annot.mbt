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
  /// 画笔式马赛克（`T458`）：拿笔在敏感内容上涂，只盖笔画扫过的格。
  MosaicBrush
  Number
  Text
  Spotlight
  Measure
  Bracket
  Angle
  SpeechBubble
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
    Tool::MosaicBrush,
    Tool::Number,
    Tool::Text,
    Tool::Spotlight,
    Tool::Measure,
    Tool::Bracket,
    Tool::Angle,
    Tool::SpeechBubble,
  ]
}

///|
/// 当前画笔样式（`T427` 样式面板，2026-11-30）：颜色 + 线宽，作用于**接下来**
/// 画的标注；已经落下的标注改不了（要改就撤销重画——这类工具里"改历史"会
/// 让烧入与预览两套渲染不一致）。选中 `Select` 时面板隐藏、`Mosaic`/`Number`
/// 只认色不认线宽（块边长 / 圆半径由工具自己定）。
///
/// 底色列表是上游 snow-shot 的常用色（红/橙/黄/绿/蓝/紫/黑/白），**不带 alpha**：
/// 高亮的半透明是工具语义（88/255），不是用户调出来的。
pub fn style_colors() -> Array[Int32] {
  [
    0xFF3B30, 0xFF9500, 0xFFE14D, 0x34C759, 0x4C9AFF, 0x8E7CF0, 0x1B1B1F, 0xFFFFFF,
  ]
}

///|
/// 线宽档位（逻辑点）。上游是 1–10 连续，这里取四档就够：截图标注的粗细
/// 差别一眼就分得出来，连续滑块在这个尺寸下更多是噪声。马赛克 / 序号 / 文字
/// 三个工具**不读**这个值（见 `styled_width`）：马赛克拿 `12` 当块边长、序号
/// 拿 `12` 当圆半径、文字走 `text_fonts()` 的字号档。
pub fn style_widths() -> Array[Double] {
  [2.0, 3.0, 5.0, 8.0]
}

///|
/// 文字字号档位（逻辑点，`T459`）。上游的文字工具带排版设置（字号等），这里
/// 先补字号这一档：四档跨度足够大，截图批注从"小字补充"到"大字标题"都覆盖。
///
/// 为什么单独一张表而不是复用 `style_widths()`：线宽的 2/3/5/8 作为字号全
/// 小到不可读，而字号档一旦被当成线宽显示，面板上的"杠"会粗得离谱。样式面板
/// 在 `Tool::Text` 下把下排改画字号档（见 `draw_style_panel`），所以两张表
/// 的长度也不必一致。
pub fn text_fonts() -> Array[Double] {
  [14.0, 18.0, 24.0, 32.0]
}

///|
/// 默认字号在 `text_fonts()` 里的下标（18pt，与 `TEXT_FONT` 同值）。新建会话
/// 与样式面板的高亮都从这一档起——18pt 是"贴在截图上当批注"的常用档。
pub fn text_font_default() -> Int32 {
  1
}

///|
/// 按下标取落笔颜色（`T462` 把 `styled_color` 的取值拆到这里）。
///
/// 贴图窗（`PinSession`）与主窗口各存一份"当前色下标"，但"哪些工具不吃选中
/// 色"这条语义必须只有一份——马赛克吃底图像素、聚光灯压黑，染色没有意义。
/// 两个窗口各写一遍的话，迟早一个窗口能染马赛克、另一个不能。
pub fn style_color_at(t : Tool, idx : Int32) -> Int32 {
  if t == Tool::Mosaic || t == Tool::MosaicBrush || t == Tool::Spotlight {
    return 0x000000
  }
  let n = style_colors().length()
  style_colors()[clamp_i32(idx, 0, n - 1)]
}

///|
/// 按下标取字号（逻辑点）：`text_fonts()` 的四档，越界夹紧。
pub fn style_font_at(idx : Int32) -> Double {
  let n = text_fonts().length()
  text_fonts()[clamp_i32(idx, 0, n - 1)]
}

///|
/// 按下标取实际线宽（`T462` 拆自 `styled_width`）。
///
/// 三个"宽度另有含义"的工具不读线宽档：马赛克拿 12 当块边长、涂抹拿 14 当
/// 笔刷半径、序号拿 12 当圆半径、文字读字号档。主窗口与贴图窗共用这一份。
pub fn style_width_at(t : Tool, w_idx : Int32, f_idx : Int32) -> Double {
  match t {
    Tool::Mosaic => 12.0
    Tool::MosaicBrush => 14.0
    Tool::Number => 12.0
    Tool::Highlighter => 16.0
    Tool::Text => style_font_at(f_idx)
    Tool::Spotlight => 0.0
    _ => {
      let n = style_widths().length()
      style_widths()[clamp_i32(w_idx, 0, n - 1)]
    }
  }
}

///|
/// 样式面板的格子布局：两行（上色下宽），每格 30×26，返回 `[x,y,w,h]`。
///
/// 与工具条同一条纪律：画与判各写一份坐标是这类界面最经典的错位来源，所以
/// `style_layout` 同时供绘制与命中；返回长度固定 `colors.length() + widths.length()`。
/// 位置：工具条正上方，水平居中偏右——不挡住选区里的大片内容（用户多在左边
/// 画，面板靠右少碍事；这是保守选择，后期可拖）。
pub fn style_layout(
  vw : Double,
  vh : Double,
  text_row~ : Bool = false,
) -> Array[(Double, Double, Double, Double)] {
  let cell = 30.0
  let gap = 6.0
  let n = style_colors().length()
  // 下排格子数取"线宽"与"字号"两张表里长的那个：文字工具下同一排画的是字号档
  // （`T459`），格位与命中必须始终同源，否则两套坐标一错位点上去就选错档。
  let w = style_widths().length()
  let f = text_fonts().length()
  let m = if w > f { w } else { f }
  let cols = if n > m { n } else { m }
  let total = cols.to_double() * cell + (cols - 1).to_double() * gap
  let x0 = vw - total - 20.0
  // 文字工具多一排对齐/字重（`T463`）：整块面板往上让一行，不压住工具条。
  let y0 = vh - 34.0 - 10.0 - 26.0 - 40.0 - (if text_row { 32.0 } else { 0.0 })
  if x0 < 8.0 {
    return []
  }
  let out : Array[(Double, Double, Double, Double)] = []
  let mut i = 0
  while i < n {
    out.push((x0 + i.to_double() * (cell + gap), y0, cell, 26.0))
    i = i + 1
  }
  let mut k = 0
  while k < m {
    out.push((x0 + k.to_double() * (cell + gap), y0 + 32.0, cell, 26.0))
    k = k + 1
  }
  if text_row {
    let mut j = 0
    // 第三排：左/中/右 + B（加粗）+ I（斜体），共 5 格（`T463`）。
    while j < 5 {
      out.push((x0 + j.to_double() * (cell + gap), y0 + 64.0, cell, 26.0))
      j = j + 1
    }
  }
  out
}

///|
/// 命中样式面板：返回 `Some((kind, index))`——`kind` 0=颜色、1=下排档位（线宽，
/// 文字工具下是字号，`T459`）、2=文字排版的第三排（0/1/2 左中右、3 加粗、
/// 4 斜体，`T463`）；`None` = 点在面板外。`Select` 工具下面板不显示，调用方也不该调用
/// （这里不重复判断，免得两处判断不一致）。
pub fn style_hit(
  vw : Double,
  vh : Double,
  x : Double,
  y : Double,
  text_row~ : Bool = false,
) -> (Int32, Int32)? {
  let cells = style_layout(vw, vh, text_row~)
  let n = style_colors().length()
  let m = if style_widths().length() > text_fonts().length() {
    style_widths().length()
  } else {
    text_fonts().length()
  }
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if x >= cx && x < cx + cw && y >= cy && y < cy + ch {
      if i < n {
        return Some((0, i))
      } else if i < n + m {
        return Some((1, i - n))
      }
      return Some((2, i - n - m))
    }
    i = i + 1
  }
  None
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
    Tool::MosaicBrush => "涂抹"
    Tool::Number => "序号"
    Tool::Text => "文字"
    Tool::Spotlight => "聚光"
    Tool::Measure => "测距"
    Tool::Bracket => "括号"
    Tool::Angle => "角度"
    Tool::SpeechBubble => "气泡"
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
    // 涂抹取 `k`（笔刷的"刷"不是空耳，`m` 已归矩形马赛克，`b` 归括号）。
    Tool::MosaicBrush => "k"
    Tool::Number => "n"
    // `t` 没被任何工具占用（`s` 是"选择"的直觉键但 `v` 已经是它了，别抢）。
    Tool::Text => "t"
    Tool::Spotlight => "s"
    // `d` = distance，测距的直觉键（`s` 已归聚光灯）。
    Tool::Measure => "d"
    // `b` = bracket。
    Tool::Bracket => "b"
    // `g` = angle（`a` 已归箭头）。
    Tool::Angle => "g"
    // `w` = 气泡（bubble 的 b 已归括号）。上游用 speechBubble 的 s，但 `s`
    // 早在聚光灯上；`w` 是"说话"的空耳，也不与任何工具冲突。
    Tool::SpeechBubble => "w"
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
  /// 文字对齐（`T463`）：0 左 / 1 中 / 2 右。非文字工具不读。
  align : Int32
  /// 文字加粗（`T463`）。非文字工具不读。
  bold : Bool
  /// 文字斜体（`T463`）。非文字工具不读。
  italic : Bool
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
    align: 0,
    bold: false,
    italic: false,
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
    align: 0,
    bold: false,
    italic: false,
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
/// 测距读数的字号（逻辑点）。比正文小一档：读数是**辅助信息**，不该抢走
/// 那条线本身的注意力；14pt 在截图里仍然清晰可读。
pub const MEASURE_FONT : Double = 14.0

///|
/// 行高倍数。只用来估包围盒的高度（真正的排版在后端，逐行位置不归这里管）：
/// 1.35 是这几套系统字体（PingFang / 微软雅黑 / Cantarell）常见的行高比。
pub const TEXT_LINE : Double = 1.35

///|
/// 单个字符的宽度估算（没有字体度量时用）：CJK / 全角按一个字号宽，ASCII
/// 按 0.55 个字号。只服务命中框与包围盒——绘制仍然走后端实测宽度。
pub fn text_char_w(cp : Int32, size : Double) -> Double {
  if cp >= 0x2E80 {
    size
  } else {
    size * 0.55
  }
}

///|
/// 单行文字的估算宽度（`T463`）：逐字符累加 `text_char_w`。比按字数乘一个
/// 固定系数准一档——中英混排时不会把 "OK" 算成两个汉字的宽。
pub fn text_est_width(s : String, size : Double) -> Double {
  let mut w = 0.0
  for c in s {
    w = w + text_char_w(c.to_int(), size)
  }
  w
}

///|
/// 正文折行（`T463`）：先按 `\n` 硬切，再对每一行按 `measure` 的实测宽度
/// 贪心软折。`max_w <= 0` 表示不软折（只认显式换行）。
///
/// 折行与绘制共用这一份：编辑框的光标、画布的逐行绘制、烧入的逐行绘制都调
/// 它，才不会出现"预览两行、落盘一行"。
pub fn text_lines(
  s : String,
  max_w : Double,
  size : Double,
  bold : Bool,
  measure : (String, Double, Bool) -> (Double, Double),
) -> Array[String] {
  let out : Array[String] = []
  for raw in s.split("\n") {
    let line = raw.to_owned()
    if max_w <= 0.0 {
      out.push(line)
      continue
    }
    let mut cur = ""
    for c in line {
      let next = cur + c.to_string()
      let (w, _) = measure(next, size, bold)
      if w > max_w && cur.length() > 0 {
        out.push(cur)
        cur = c.to_string()
      } else {
        cur = next
      }
    }
    out.push(cur)
  }
  if out.length() == 0 {
    out.push("")
  }
  out
}

///|
/// 行内对齐偏移（`T463`）：块宽取最长一行，左对齐 0、居中差一半、右对齐
/// 差整段。单行文字块宽 = 行宽，三种对齐看起来一样——对齐只对多行有意义。
pub fn text_align_offset(
  line_w : Double,
  block_w : Double,
  align : Int32,
) -> Double {
  if align == 1 {
    (block_w - line_w) / 2.0
  } else if align == 2 {
    block_w - line_w
  } else {
    0.0
  }
}

///|
/// 文字标注：落点 + 正文。文本从落点往右排，`y` 是**首行顶边**（与
/// `DrawList::text` / `canvas_draw_text` 同口径，不是基线）。
///
/// 宽度与行数按**估算**填进包围盒（`T463`）：真实的字体度量要在绘制回调里
/// 才有，而包围盒要供命中/选择在回调外使用。估算偏大一点没关系——宁可框大
/// 一点，也别让用户点不到自己写的字；绘制仍按实测宽度折行。
/// 正文为空时 `is_meaningful` 为假，落不下去（空标注撤销要按两次）。
pub fn Annot::text(
  s : String,
  x : Double,
  y : Double,
  size : Double,
  rgb : Int32,
  align~ : Int32 = 0,
  bold~ : Bool = false,
  italic~ : Bool = false,
) -> Annot {
  let mut w = 0.0
  let mut n = 0
  for raw in s.split("\n") {
    w = maxf(w, text_est_width(raw.to_owned(), size))
    n = n + 1
  }
  Annot::{
    kind: Tool::Text,
    rgb,
    width: size,
    x0: x,
    y0: y,
    x1: x + w,
    y1: y + maxi(1, n).to_double() * size * TEXT_LINE,
    pts: [(x, y)],
    label: 0,
    text: s,
    align,
    bold,
    italic,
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
  /// 字号（逻辑点，`T459`）：落章时写进 `Annot.width`，绘制与代理框都读它。
  /// 会话开始那一刻定死——编辑中再改字号会让已打的那截和后面的字两个大小。
  size : Double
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
  /// 对齐与字重（`T463`）：编辑态就按落章后的样子显示，确认时不跳变。
  align : Int32
  bold : Bool
  /// 斜体（`T463`）：同上，编辑态所见即落章所得。
  italic : Bool
}

///|
pub fn TextEdit::new(
  x : Double,
  y : Double,
  proxy : Bool,
  size : Double,
  align~ : Int32 = 0,
  bold~ : Bool = false,
  italic~ : Bool = false,
) -> TextEdit {
  TextEdit::{
    x,
    y,
    size,
    text: "",
    marked: "",
    caret: 0,
    proxy,
    align,
    bold,
    italic,
  }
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
    Some(
      Annot::text(
        self.text,
        self.x,
        self.y,
        self.size,
        rgb,
        align=self.align,
        bold=self.bold,
        italic=self.italic,
      ),
    )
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
      align: 0,
      bold: false,
      italic: false,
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
    align: 0,
    bold: false,
    italic: false,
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
    Tool::Pen | Tool::Highlighter | Tool::MosaicBrush => self.pts.length() >= 2
    Tool::Number => true
    // 文字看**有没有正文**，跟拖动距离无关：空串落下去是一条看不见的标注
    // （撤销要按两次），有字的哪怕只一个字也是完整一条（用户敲下回车就是它）。
    Tool::Text => self.text.length() > 0
    Tool::Rect | Tool::Ellipse | Tool::Arrow | Tool::Line | Tool::Mosaic =>
      self.x1 - self.x0 >= 3.0 || self.y1 - self.y0 >= 3.0
    // 聚光灯要看**洞**有多大：小于 3pt 的洞等于整屏压暗，用户看不到自己想
    // 突出的东西，落下去只剩下"屏幕怎么黑了"。
    Tool::Spotlight => self.x1 - self.x0 >= 3.0 && self.y1 - self.y0 >= 3.0
    // 测距是"量两个点之间有多远"：只看斜边长度，不看包围盒——一条 45° 的
    // 短距离线包围盒可能很大，而一条水平的 3pt 线包围盒只有 3×0。阈值取
    // 3pt，与其它工具同一条"点一下不算"的纪律。
    Tool::Measure => measure_length(self.x0, self.y0, self.x1, self.y1) >= 3.0
    // 括号沿**长边**铺开：长边 <3pt 时整条括号只有几个点叠在一起，看不见。
    Tool::Bracket => self.x1 - self.x0 >= 3.0 || self.y1 - self.y0 >= 3.0
    // 角度与测距同理：看射线长度，不看包围盒。
    Tool::Angle => measure_length(self.x0, self.y0, self.x1, self.y1) >= 3.0
    // 气泡（`T451`）：框要有面积，且要有正文——空气泡画出来是个白框，
    // 用户会以为点错了。两条同时成立才算一条。
    Tool::SpeechBubble =>
      (self.x1 - self.x0 >= 8.0 && self.y1 - self.y0 >= 8.0) &&
      self.text.length() > 0
    Tool::Select => false
  }
}

///|
/// 测距工具（`T448`）的两点距离（逻辑点）。包围盒的对角线长度恰好等于端点
/// 距离（归一化只翻转方向、不改长度），所以空标注判定可以直接吃包围盒，不必
/// 去取 `pts`。
pub fn measure_length(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
) -> Double {
  let dx = x1 - x0
  let dy = y1 - y0
  (dx * dx + dy * dy).sqrt()
}

///|
/// 测距读数（`T448`）：把逻辑点距离格式化成"123 px"。
///
/// 为什么用 px 而不是 mm/inch：截图工具量的是**像素**（用户要对比的是图里两
/// 个东西差多少格），物理单位需要 DPI 与缩放，而截图上没有可靠的 DPI 来源。
/// 取整到 0.1：整数在 2x 屏上看起来太粗，两位小数又是在暗示精度。
///
/// 这个函数是纯的，判据直接调它——格式化不该依赖字体或画布。
pub fn measure_label(len : Double) -> String {
  let v = if len < 0.0 { 0.0 } else { len }
  // 保留一位小数：先放大 10 倍取整，再拆整数/小数两段拼。
  let scaled = (v * 10.0 + 0.5).to_int()
  let whole = scaled / 10
  let frac = scaled % 10
  "\{whole}.\{frac} px"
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
/// 画笔式马赛克（`T458`）：一条笔画覆盖到的块网格。
///
/// 与 `mosaic_cells`（整块矩形）不同，这里只取**笔画扫过的那些格**——上游的
/// `brushFilter` 就是"拿着笔在敏感信息上涂一道"。包的实现是：对每个采样点按
/// `radius` 为半径铺一个方块，方块再按 `block` 对齐到全局网格；同一格只收一次
/// （用 `(gx, gy)` 的线性下标去重，别拿浮点坐标当键）。
///
/// 全局网格从 **0** 起对齐而不是从包围盒起对齐：同一笔在预览与烧入里可能各自
/// 裁剪，若按各自包围盒对齐，块边界会错开半格——涂过的地方看着有一条没盖住的
/// 缝。坐标是物理像素。
pub fn mosaic_brush_cells(
  pts : Array[(Double, Double)],
  radius : Double,
  block : Int32,
  iw : Int32,
  ih : Int32,
) -> Array[(Int32, Int32, Int32, Int32)] {
  let out : Array[(Int32, Int32, Int32, Int32)] = []
  if pts.length() == 0 || block <= 0 || iw <= 0 || ih <= 0 {
    return out
  }
  let r = if radius < 1.0 { 1.0 } else { radius }
  let cols = (iw + block - 1) / block
  let rows = (ih + block - 1) / block
  // 用一张按格下标开的布尔表去重并**按行序输出**：输出顺序即重放顺序，
  // 两条渲染链消费的是同一份数组，不需要再排序。
  let hit : Array[Bool] = []
  let mut i = 0
  while i < cols * rows {
    hit.push(false)
    i = i + 1
  }
  let b = block.to_double()
  for p in pts {
    let (px, py) = p
    let gx0 = maxi(0, ((px - r) / b).to_int())
    let gx1 = minf((cols - 1).to_double(), ((px + r) / b).to_int().to_double()).to_int()
    let gy0 = maxi(0, ((py - r) / b).to_int())
    let gy1 = minf((rows - 1).to_double(), ((py + r) / b).to_int().to_double()).to_int()
    let mut gy = gy0
    while gy <= gy1 {
      let mut gx = gx0
      while gx <= gx1 {
        hit[gy * cols + gx] = true
        gx = gx + 1
      }
      gy = gy + 1
    }
  }
  let mut gy = 0
  while gy < rows {
    let mut gx = 0
    while gx < cols {
      if hit[gy * cols + gx] {
        let rx = gx * block
        let ry = gy * block
        let rw = minf((iw - rx).to_double(), b).to_int()
        let rh = minf((ih - ry).to_double(), b).to_int()
        if rw > 0 && rh > 0 {
          out.push((rx, ry, rw, rh))
        }
      }
      gx = gx + 1
    }
    gy = gy + 1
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
/// 删掉第 `idx` 条（`T452` 选中模型）。返回被删掉的那条，越界返回 `None`。
///
/// 为什么按**下标**而不是按对象身份：`Annot` 是值类型，两条一模一样的标注
/// 在值上不可区分；下标是调用方（命中测试）当场算出来的，天然唯一。删掉之后
/// 调用方必须把选中下标夹回合法区间——这里是"删了第 3 条，选中停在原地"
/// 语义，而不是"选到下一条"。
pub fn History::remove_at(self : History, idx : Int32) -> Annot? {
  if idx < 0 || idx >= self.done.length() {
    return None
  }
  let a = self.done[idx]
  let _ = self.done.remove(idx)
  if self.undone.length() > 0 {
    self.undone = []
  }
  Some(a)
}

///|
/// 原地替换第 `idx` 条（拖动 / 微调）。越界返回 `false`。
///
/// 不碰 `undone`：这是"改一条已存在的标注"，不是"画了一条新的"，把重做栈
/// 清掉会让用户丢掉自己刚撤销的那几步。代价是撤销**不会**把这次移动退回去
/// ——这条边界在 `TODO.md` 的 `T452` 里写明了。
pub fn History::replace_at(self : History, idx : Int32, a : Annot) -> Bool {
  if idx < 0 || idx >= self.done.length() {
    return false
  }
  self.done[idx] = a
  true
}

///|
/// 层级（`T453`）：把第 `idx` 条往上挪一层（压住它上面那一条）。返回它的
/// 新下标；已在最顶 / 越界返回 `None`。
///
/// 上下层就是数组顺序：`done` 末尾是最后画的，也就是最上面那层。绘制、命中
/// 测试（从后往前找）都按这个序走，所以"挪层级"只改数组，不改任何几何。
///
/// 不动 `undone`：与 `replace_at` 同一口径——这是编辑既有对象，不是新画一笔。
pub fn History::raise_at(self : History, idx : Int32) -> Int32? {
  let n = self.done.length()
  if idx < 0 || idx >= n - 1 {
    return None
  }
  let a = self.done[idx]
  let b = self.done[idx + 1]
  self.done[idx] = b
  self.done[idx + 1] = a
  Some(idx + 1)
}

///|
/// 降一层（`T453`）：与 `raise_at` 对称，已在最底 / 越界返回 `None`。
pub fn History::lower_at(self : History, idx : Int32) -> Int32? {
  if idx <= 0 || idx >= self.done.length() {
    return None
  }
  let a = self.done[idx]
  let b = self.done[idx - 1]
  self.done[idx] = b
  self.done[idx - 1] = a
  Some(idx - 1)
}

///|
/// 置顶（`T453`）：挪到数组末尾。返回新下标，已在末尾 / 越界返回 `None`。
pub fn History::raise_to_front(self : History, idx : Int32) -> Int32? {
  let n = self.done.length()
  if idx < 0 || idx >= n - 1 {
    return None
  }
  let a = self.done[idx]
  let _ = self.done.remove(idx)
  self.done.push(a)
  Some(n - 1)
}

///|
/// 置底（`T453`）：挪到数组开头。返回新下标（恒为 0），已在开头 / 越界返回
/// `None`。
pub fn History::send_to_back(self : History, idx : Int32) -> Int32? {
  if idx <= 0 || idx >= self.done.length() {
    return None
  }
  let a = self.done[idx]
  let _ = self.done.remove(idx)
  self.done.insert(0, a)
  Some(0)
}

///|
/// 命中测试（`T452`）：点 `(x, y)` 是否落在一条标注上，`tol` 是容差（逻辑点）。
///
/// 分两档：**线状**标注（直线 / 箭头 / 画笔 / 高亮 / 测距 / 角度 / 括号）按
/// 点到折线的距离判，因为它们的包围盒可能很大而实际笔画只占一小条——只判
/// 包围盒会让"点空白处也选中了整条斜线"；**面状**标注（矩形 / 椭圆 / 马赛克
/// / 聚光 / 气泡 / 文字 / 序号）按包围盒加容差判。
///
/// 这是从**上往下**找第一个命中的：调用方应当从 `items().length()-1` 倒着遍历，
/// 后画的压住先画的，点到的就该是看得见的那条。
pub fn Annot::hit_test(
  self : Annot,
  x : Double,
  y : Double,
  tol : Double,
) -> Bool {
  if x < self.x0 - tol ||
    x > self.x1 + tol ||
    y < self.y0 - tol ||
    y > self.y1 + tol {
    return false
  }
  match self.kind {
    Tool::Line | Tool::Arrow | Tool::Measure | Tool::Angle =>
      if self.pts.length() >= 2 {
        let (ax, ay) = self.pts[0]
        let (bx, by) = self.pts[1]
        point_seg_dist(x, y, ax, ay, bx, by) <= tol + self.width / 2.0
      } else {
        true
      }
    Tool::Pen | Tool::Highlighter | Tool::MosaicBrush =>
      // 折线逐段判；点数 < 2 时退回包围盒（单点本来就没有线段）。
      if self.pts.length() < 2 {
        true
      } else {
        let big = if self.width > 6.0 { self.width / 2.0 } else { 6.0 }
        let mut hit = false
        let mut i = 0
        while i + 1 < self.pts.length() {
          let (ax, ay) = self.pts[i]
          let (bx, by) = self.pts[i + 1]
          if point_seg_dist(x, y, ax, ay, bx, by) <= tol + big {
            hit = true
            break
          }
          i = i + 1
        }
        hit
      }
    Tool::Bracket => {
      // 括号是折线，但用户点它时想的是"这段内容旁边那个记号"，容差给足。
      let pts = bracket_points(self, bracket_depth(self.width))
      if pts.length() < 2 {
        true
      } else {
        let mut hit = false
        let mut i = 0
        while i + 1 < pts.length() {
          if point_seg_dist(
              x,
              y,
              pts[i].0,
              pts[i].1,
              pts[i + 1].0,
              pts[i + 1].1,
            ) <=
            tol + self.width / 2.0 {
            hit = true
            break
          }
          i = i + 1
        }
        hit
      }
    }
    _ => true
  }
}

///|
/// 点到线段的最短距离（`Annot::hit_test` 用）。零长线段退化成点到点。
pub fn point_seg_dist(
  px : Double,
  py : Double,
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
) -> Double {
  let dx = bx - ax
  let dy = by - ay
  let l2 = dx * dx + dy * dy
  if l2 < 0.000001 {
    return measure_length(px, py, ax, ay)
  }
  let t = clamp_d(((px - ax) * dx + (py - ay) * dy) / l2, 0.0, 1.0)
  measure_length(px, py, ax + t * dx, ay + t * dy)
}

///|
/// 在选中下标集合里找某个下标的位置。多选（`T453`）里"这条在不在选中里"
/// 是最常用的一步，单拎出来是为了能用判据钉住。
pub fn index_of_i32(xs : Array[Int32], v : Int32) -> Int32? {
  for i in 0..<xs.length() {
    if xs[i] == v {
      return Some(i)
    }
  }
  None
}

///|
/// 对齐（`T453`）：多选语义的最小切片——把 `items` 里**所有**标注按同一条
/// 轴对齐到它们的公共包围盒边/中线。返回挪动后的新数组（不改入参）。
///
/// 为什么按"公共包围盒"而不是"第一个选中项"：截图上的标注没有真正的选择框
/// 锚点，用户心里的"对齐"是"这几个东西左边缘齐平"，公共包围盒（整体外接框）
/// 是唯一不需要额外状态的定义。
///
/// `axis`：0 = 左齐、1 = 水平居中、2 = 右齐、3 = 上齐、4 = 垂直居中、
/// 5 = 下齐（与 `PARITY.md` 的 align×6 同序）。
pub fn align_annots(items : Array[Annot], axis : Int32) -> Array[Annot] {
  let out : Array[Annot] = []
  if items.length() < 2 || axis < 0 || axis > 5 {
    for a in items {
      out.push(a)
    }
    return out
  }
  let mut x0 = items[0].x0
  let mut y0 = items[0].y0
  let mut x1 = items[0].x1
  let mut y1 = items[0].y1
  for a in items {
    if a.x0 < x0 {
      x0 = a.x0
    }
    if a.y0 < y0 {
      y0 = a.y0
    }
    if a.x1 > x1 {
      x1 = a.x1
    }
    if a.y1 > y1 {
      y1 = a.y1
    }
  }
  for a in items {
    let (dx, dy) = if axis == 0 {
      (x0 - a.x0, 0.0)
    } else if axis == 1 {
      ((x0 + x1) / 2.0 - (a.x0 + a.x1) / 2.0, 0.0)
    } else if axis == 2 {
      (x1 - a.x1, 0.0)
    } else if axis == 3 {
      (0.0, y0 - a.y0)
    } else if axis == 4 {
      (0.0, (y0 + y1) / 2.0 - (a.y0 + a.y1) / 2.0)
    } else {
      (0.0, y1 - a.y1)
    }
    out.push(a.translated(dx, dy))
  }
  out
}

///|
/// 分布（`T454`）：把中间那些标注的间距（以各自的中心点计）摊匀，两端的
/// 保持不动——这与设计工具的"水平/垂直等距分布"是同一条定义。
///
/// 为什么按**中心**而不是按边距：截图上的标注大小不一，按间隙匀分会让大块
/// 挤掉小块的位置；按中心等距是"视觉重心均匀"，也是用户看到的效果。
///
/// `axis`：0 = 水平（按 x 中心）、1 = 垂直（按 y 中心）。少于三条时原样返回
/// ——两条之间没有"中间项"可摊。
pub fn distribute_annots(items : Array[Annot], axis : Int32) -> Array[Annot] {
  let out : Array[Annot] = []
  let n = items.length()
  if n < 3 || axis < 0 || axis > 1 {
    for a in items {
      out.push(a)
    }
    return out
  }
  // 按中心排序，但要把结果写回**原下标**——调用方按 `sel` 的下标对位替换。
  let order : Array[Int32] = []
  for i in 0..<n {
    order.push(i)
  }
  let center = fn(a : Annot) -> Double {
    if axis == 0 {
      (a.x0 + a.x1) / 2.0
    } else {
      (a.y0 + a.y1) / 2.0
    }
  }
  // 冒泡排序：n 是选中的标注条数，量级是"个位数到十几个"，不值得引入比较器。
  for i in 0..<n {
    for j in 0..<(n - 1 - i) {
      if center(items[order[j]]) > center(items[order[j + 1]]) {
        let t = order[j]
        order[j] = order[j + 1]
        order[j + 1] = t
      }
    }
  }
  // 两端的中心固定，中间的按等差落点。
  let first = center(items[order[0]])
  let last = center(items[order[n - 1]])
  let step = (last - first) / (n - 1).to_double()
  for i in 0..<n {
    out.push(items[i])
  }
  for k in 0..<n {
    let src = order[k]
    let target = first + step * k.to_double()
    let d = target - center(items[src])
    let (dx, dy) = if axis == 0 { (d, 0.0) } else { (0.0, d) }
    out[src] = items[src].translated(dx, dy)
  }
  out
}

///|
/// 整体平移（拖动 / 方向键微调）。所有坐标一起挪：包围盒、原始点序、以及
/// 序号/气泡这类把参数存在别处的标注（它们没有额外坐标）。
pub fn Annot::translated(self : Annot, dx : Double, dy : Double) -> Annot {
  let pts : Array[(Double, Double)] = []
  for p in self.pts {
    pts.push((p.0 + dx, p.1 + dy))
  }
  Annot::{
    ..self,
    x0: self.x0 + dx,
    y0: self.y0 + dy,
    x1: self.x1 + dx,
    y1: self.y1 + dy,
    pts,
  }
}

///|
/// 框选式多选（`T455`）：返回**包围盒完全落在框内**的标注下标，按历史顺序
/// 从下往上升序。
///
/// 判据用"整条都在框里"而不是"与框相交"：
/// - 相交式在拖出一个小框时会把半个屏幕的线都选上，用户预期是"圈住的那些"；
/// - 面状标注（矩形/马赛克/聚光/气泡/文字/序号）本来就有明确的包围盒，
///   完全包含是唯一没有歧义的读法。
///
/// 线状标注（画笔/高亮/直线）的包围盒可能远大于笔画本身，但框选是用户
/// **主动画一个框**的动作，此时按包围盒判与 `Annot::hit_test` 的"点选判距离"
/// 不冲突：点选要精确，框选要区域。空框（宽或高 ≤ 0）返回空数组——拖一下
/// 没动不该选中一片。
pub fn annots_in_rect(items : Array[Annot], box : Rect) -> Array[Int32] {
  let out : Array[Int32] = []
  if box.width() <= 0.0 || box.height() <= 0.0 {
    return out
  }
  for i in 0..<items.length() {
    let a = items[i]
    if a.x0 >= box.x0 && a.x1 <= box.x1 && a.y0 >= box.y0 && a.y1 <= box.y1 {
      out.push(i)
    }
  }
  out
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
/// 序号清零重排（`T456`）：按**历史顺序**（从下往上画，也就是用户看到的
/// 叠放次序）把序号重新编成 1,2,3…，其余标注不动。返回重排后的序号条数。
///
/// 与 `next_number` 的"不重排"是两条**互斥**口径，用户得自己选：
/// - 默认**不重排**——撤销中间一条就让后面全改号，截图上的"第 3 点"会指错；
/// - 但删掉序号后又补盖，会留下 1,2,4 这样的空洞；等用户主动清零时，说明
///   他认了"重新标号"这件事，此时重排正是他要的。
///
/// 三个细节：①圆心不动（`pts` 与包围盒中心保持原样），只换编号与半径——
/// 一位数 12pt / 两位数 13.5 / 三位 15（`badge_radius`），换了号不换半径会
/// 出现"11"顶满圆或"2"缩在小子弹壳里；②只碰 `done`，`undone` 里的标注本来就是
/// 撤掉不显示的，改它会让一次重做冒出一个突兀的号；③不返回新数组下标——
/// 标注自身不动位置，只是内容变了，选中集合不受影响。
pub fn History::renumber_from_zero(self : History) -> Int32 {
  let mut n = 0
  for i in 0..<self.done.length() {
    let a = self.done[i]
    if a.kind == Tool::Number {
      n = n + 1
      let r = badge_radius(n)
      let cx = (a.x0 + a.x1) / 2.0
      let cy = (a.y0 + a.y1) / 2.0
      let pts : Array[(Double, Double)] = [(cx, cy)]
      self.done[i] = Annot::{
        kind: a.kind,
        rgb: a.rgb,
        width: r,
        x0: cx - r,
        y0: cy - r,
        x1: cx + r,
        y1: cy + r,
        pts,
        label: n,
        text: a.text,
        align: a.align,
        bold: a.bold,
        italic: a.italic,
      }
    }
  }
  n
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

///|
/// 聚光灯（`T447`）：把选区**以外**的整块区域压暗，只留选区里的内容明亮。
///
/// 为什么不画一条"半透明大矩形再挖洞"：`fill_polygon` 没有带洞多边形，画布也
/// 没有混合模式。等价做法是把"外框减洞"拆成上下左右四块矩形——洞的边界与
/// 选区严格对齐，四块之间不重叠也不留缝（`spotlight_bands` 的判据就钉这条）。
///
/// `bounds` 是允许压暗的范围（通常就是整张图），`a` 的包围盒是洞。洞超出
/// `bounds` 的部分不会产生零宽/负宽块（判据里有这一档）。
pub fn spotlight_bands(
  a : Annot,
  bx0 : Double,
  by0 : Double,
  bx1 : Double,
  by1 : Double,
) -> Array[(Double, Double, Double, Double)] {
  let out : Array[(Double, Double, Double, Double)] = []
  let hx0 = maxf(a.x0, bx0)
  let hy0 = maxf(a.y0, by0)
  let hx1 = minf(a.x1, bx1)
  let hy1 = minf(a.y1, by1)
  // 洞把整块都占满了：没有可压暗的地方。
  if hx1 <= hx0 || hy1 <= hy0 {
    return out
  }
  // 上 / 下两块横跨全宽，左 / 右两块只填中间高度——顺序无所谓，判据按这
  // 四个位置断言，改顺序就要改判据，所以顺序在这里写死。
  if hy0 > by0 {
    out.push((bx0, by0, bx1 - bx0, hy0 - by0))
  }
  if by1 > hy1 {
    out.push((bx0, hy1, bx1 - bx0, by1 - hy1))
  }
  if hx0 > bx0 {
    out.push((bx0, hy0, hx0 - bx0, hy1 - hy0))
  }
  if bx1 > hx1 {
    out.push((hx1, hy0, bx1 - hx1, hy1 - hy0))
  }
  out
}

///|
/// 聚光灯的压暗浓度（0..255，越高压得越暗）。上游默认档在"仍然看得见周围"与
/// "重点足够突出"之间；176（约 69%）是这几张真截图上试出来的——再高就像黑屏。
pub fn spotlight_alpha() -> Int32 {
  176
}

///|
/// 测距的两个端点短横（`T448`）：垂直于测量线的 6pt 小刻度，画在两端。
///
/// 只画直线不画刻度的话，用户分不清"这条线是标注还是量尺"；上游的 distance
/// 工具也是两端带刻度。退化长度（0）返回空——法向量要做除法，除 0 得到 NaN。
pub fn measure_ticks(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
) -> Array[((Double, Double), (Double, Double))] {
  let dx = x1 - x0
  let dy = y1 - y0
  let len = (dx * dx + dy * dy).sqrt()
  if len < 0.001 {
    return []
  }
  // 单位法向量 × 半刻度长 6pt。
  let nx = -dy / len * 6.0
  let ny = dx / len * 6.0
  [
    ((x0 - nx, y0 - ny), (x0 + nx, y0 + ny)),
    ((x1 - nx, y1 - ny), (x1 + nx, y1 + ny)),
  ]
}

///|
/// 测距读数的落点（`T448`）：线段中点，沿法向偏移 -14pt（往上/往左一侧）。
///
/// 返回到文本**左上角**而不是中心：`DrawList::text` 与 `canvas_draw_text` 都
/// 吃左上角，两边各减一半宽度的话，预览与烧入会因字体度量不同而错位。
/// 调用方拿到落点后再按自己的度量把宽度减掉一半做水平居中。
pub fn measure_label_anchor(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
) -> (Double, Double) {
  let x0 = ax
  let y0 = ay
  let x1 = bx
  let y1 = by
  let dx = x1 - x0
  let dy = y1 - y0
  let len = (dx * dx + dy * dy).sqrt()
  let mx = (x0 + x1) / 2.0
  let my = (y0 + y1) / 2.0
  if len < 0.001 {
    return (mx, my - 14.0)
  }
  // 法向朝上（y 负方向）的那一侧；dy 为 0 时法向就是 (0,-1)。
  let nx = -dy / len
  let ny = dx / len
  let sign = if ny <= 0.0 { 1.0 } else { -1.0 }
  (mx + nx * 14.0 * sign, my + ny * 14.0 * sign - 8.0)
}

///|
/// 括号工具（`T449`）的折线：一个花括号，沿包围盒的**长边**铺开。
///
/// 方向：包围盒高 >= 宽时在左边画竖括号（开口朝右，扣住内容），否则在上边画
/// 横括号（开口朝下）。`depth` 是括号向外伸出的深度（逻辑点）。
///
/// 形状用 `sin` 采样两条对称弧拼成：上/左半从一端走到中点尖，下/右半镜像。
/// 每半 12 段——再多点只是更光滑，12 段在 2x 屏上看不出折角。退化（任一边为 0）
/// 返回空：画出来只会是一堆叠在同一点上的线段。
pub fn bracket_points(a : Annot, depth : Double) -> Array[(Double, Double)] {
  let w = a.x1 - a.x0
  let h = a.y1 - a.y0
  if w <= 0.0 && h <= 0.0 {
    return []
  }
  let out : Array[(Double, Double)] = []
  let steps = 12
  if h >= w {
    // 竖括号：贴在左边界外，从 (x0,y0) 到 (x0,y1)，中点在 x0-depth。
    let mut i = 0
    while i <= steps {
      let t = i.to_double() / steps.to_double()
      let x = a.x0 - depth * @math.sin(t * 1.5707963)
      let y = a.y0 + h / 2.0 * t
      out.push((x, y))
      i = i + 1
    }
    let mut k = 1
    while k <= steps {
      let t = k.to_double() / steps.to_double()
      let x = a.x0 - depth * @math.cos(t * 1.5707963)
      let y = a.y0 + h / 2.0 + h / 2.0 * t
      out.push((x, y))
      k = k + 1
    }
  } else {
    // 横括号：贴在顶边界上方，从 (x0,y0) 到 (x1,y0)，中点在 y0-depth。
    let mut i = 0
    while i <= steps {
      let t = i.to_double() / steps.to_double()
      let y = a.y0 - depth * @math.sin(t * 1.5707963)
      let x = a.x0 + w / 2.0 * t
      out.push((x, y))
      i = i + 1
    }
    let mut k = 1
    while k <= steps {
      let t = k.to_double() / steps.to_double()
      let y = a.y0 - depth * @math.cos(t * 1.5707963)
      let x = a.x0 + w / 2.0 + w / 2.0 * t
      out.push((x, y))
      k = k + 1
    }
  }
  out
}

///|
/// 括号的伸出深度：线宽的两倍，夹在 6..24pt——太浅看不出是括号，太深会盖住
/// 旁边的正文。
pub fn bracket_depth(width : Double) -> Double {
  let d = width * 2.0
  if d < 6.0 {
    6.0
  } else if d > 24.0 {
    24.0
  } else {
    d
  }
}

///|
/// 角度工具的读数（`T450`）：拖拽射线与**水平参考射线**之间的夹角（度）。
///
/// 为什么参考射线取水平：当前标注模型是"一次拖拽 = 一条标注"，没有第三点
/// 可放；上游 `angleTool` 是三点两射线的量角器，这里退一步用"相对水平"的
/// 倾角——它仍是用户最常问的那个问题（"这条线歪了几度"），而且判据能把它
/// 钉死。三点式的欠账写在 TODO 条目里。
///
/// 返回值 0..180：`atan2` 给出 -180..180，取绝对值再处理反向（朝左的射线
/// 与水平参考的夹角应当是钝角，不是负数）。
pub fn angle_deg(ax : Double, ay : Double, bx : Double, by : Double) -> Double {
  let dx = bx - ax
  let dy = by - ay
  let deg = @math.atan2(dy, dx) * (180.0 / 3.141592653589793)
  if deg < 0.0 {
    -deg
  } else {
    deg
  }
}

///|
/// 角度读数格式化：一位小数 + 度数符号（`"42.3°"`）。与 `measure_label`
/// 同一套"放大 10 倍取整再拼"的做法，避免 `to_string` 在 Double 上给出
/// `42.333333` 这种读不了的尾巴。
pub fn angle_label(deg : Double) -> String {
  let v = if deg < 0.0 { 0.0 } else if deg > 180.0 { 180.0 } else { deg }
  let scaled = (v * 10.0 + 0.5).to_int()
  "\{scaled / 10}.\{scaled % 10}°"
}

///|
/// 角度提要画的三个图元：参考射线终点、圆弧采样点、读数落点。
///
/// - 参考射线沿 +x 方向，长度 = 拖拽射线长度（两条一样长才看得出"夹角"）；
/// - 圆弧半径取 `min(28, 0.35 × 长度)`——太大会盖住顶点附近的内容，太小
///   弧线会和两条射线糊成一团；从角 0 采样到 θ，每 2° 一段；
/// - 读数落在弧的**角平分线**方向上、半径再往外 14pt，返回到文本左上角
///   （与 `measure_label_anchor` 同一口径，调用方按自己的度量减一半宽度）。
pub fn angle_geometry(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
) -> ((Double, Double), Array[(Double, Double)], (Double, Double)) {
  let dx = bx - ax
  let dy = by - ay
  let len = (dx * dx + dy * dy).sqrt()
  let deg = angle_deg(ax, ay, bx, by)
  let ref_end = (ax + len, ay)
  let arc : Array[(Double, Double)] = []
  if len >= 0.001 {
    let r = if len * 0.35 < 28.0 { len * 0.35 } else { 28.0 }
    let steps = maxi(2, (deg / 2.0).to_int())
    let mut i = 0
    while i <= steps {
      let t = deg * (i.to_double() / steps.to_double())
      let rad = t * (3.141592653589793 / 180.0)
      arc.push((ax + r * @math.cos(rad), ay + r * @math.sin(rad)))
      i = i + 1
    }
    // 读数：角平分线方向。
    let half = deg / 2.0 * (3.141592653589793 / 180.0)
    let rr = r + 16.0
    (ref_end, arc, (ax + rr * @math.cos(half), ay + rr * @math.sin(half)))
  } else {
    (ref_end, arc, (ax + 16.0, ay - 8.0))
  }
}

///|
/// 语音气泡（`T451`）：云朵状外框 + 左下小尾巴，正文放在框内。
///
/// 为什么不做"圆角矩形 + 三角尾巴"：上游 `speechBubble` 是漫画式云朵，用户
/// 一眼能认出"这是说的话"；圆角矩形与批注框混淆，还会被当成"另一个矩形工具"。
///
/// 形状用**一串等半径小圆沿轮廓采样**拼出来，而不是在圆角矩形上盖三角形：
/// 画布只有多边形填充，没有布尔运算，云朵轮廓必须自己算成一条闭合折线。
/// 参数只有一个 `bump`（每个鼓包的半径）：太小看不出云朵、太大会糊成正圆。
pub const BUBBLE_BUMP : Double = 11.0

///|
/// 气泡的鼓包半径：随框子尺寸走一点点，但夹在 7..16pt——小于 7 像锯齿，
/// 大于 16 在单行迷你气泡上糊成一团。
pub fn bubble_bump(w : Double, h : Double) -> Double {
  let m = if w < h { w } else { h }
  let r = m * 0.16
  if r < 7.0 {
    7.0
  } else if r > 16.0 {
    16.0
  } else {
    r
  }
}

///|
/// 云朵轮廓（闭合折线）。`a` 的包围盒就是气泡框；尾巴挂在左下角，长 `h*0.22`
/// 夹 10..26pt，宽度 `h*0.18` 夹 8..20pt。
///
/// 采样：沿每条边按 `2r` 的节距布圆心，每个圆心画半圈凸弧（`steps`=8 段），
/// 相邻半圆在切点相接，于是外轮廓是一串连着的鼓包。四角用 3/4 圈，保证拐角
/// 也是圆的而不是尖的。**尾巴插在左下的两个鼓包之间**：从轮廓上取两点的
/// 外法向把尖角撑出去，再原路接回，闭合折线不交叉。
///
/// 退化：宽或高 < 2r 时返回空——半圆圆心会重叠成一坨，画出来是个圆饼。
pub fn bubble_outline(a : Annot) -> Array[(Double, Double)] {
  let w = a.x1 - a.x0
  let h = a.y1 - a.y0
  let r = bubble_bump(w, h)
  if w < 2.0 * r || h < 2.0 * r {
    return []
  }
  let steps = 8
  let x0 = a.x0
  let y0 = a.y0
  let x1 = a.x1
  let y1 = a.y1
  let out : Array[(Double, Double)] = []
  // 四条边：从 (cx,cy) 沿外法向画半圈。角度口径与屏幕一致：0=+x，y 向下。
  // 上边：圆心 y=y0，从 π 扫到 0（顺时针经过顶点）。
  let mut cx = x0 + r
  while cx <= x1 - r + 0.0001 {
    let mut i = 0
    while i <= steps {
      let t = 3.141592653589793 * i.to_double() / steps.to_double()
      out.push((cx + r * @math.cos(t), y0 - r * @math.sin(t)))
      i = i + 1
    }
    cx = cx + 2.0 * r
  }
  // 右边：圆心 x=x1，从 -π/2 扫到 π/2。
  let mut cy = y0 + r
  while cy <= y1 - r + 0.0001 {
    let mut i = 0
    while i <= steps {
      let t = -3.141592653589793 / 2.0 +
        3.141592653589793 * i.to_double() / steps.to_double()
      out.push((x1 + r * @math.cos(t), cy + r * @math.sin(t)))
      i = i + 1
    }
    cy = cy + 2.0 * r
  }
  // 下边：圆心 y=y1，从 0 扫到 -π（即经 3π/2 方向），逆序以保持顺时针。
  let mut cx2 = x1 - r
  while cx2 >= x0 + r - 0.0001 {
    let mut i = 0
    while i <= steps {
      let t = -3.141592653589793 * i.to_double() / steps.to_double()
      out.push((cx2 + r * @math.cos(t), y1 - r * @math.sin(t)))
      i = i + 1
    }
    cx2 = cx2 - 2.0 * r
  }
  // 左边：圆心 x=x0，从 π/2 扫到 3π/2。
  let mut cy2 = y1 - r
  while cy2 >= y0 + r - 0.0001 {
    let mut i = 0
    while i <= steps {
      let t = 3.141592653589793 / 2.0 +
        3.141592653589793 * i.to_double() / steps.to_double()
      out.push((x0 + r * @math.cos(t), cy2 + r * @math.sin(t)))
      i = i + 1
    }
    cy2 = cy2 - 2.0 * r
  }
  out
}

///|
/// 尾巴三角：尖角朝左下，底边贴着气泡框下沿。
///
/// 三点：左下角附近的两个基点 + 一个往外伸的尖点。`bubble_outline` 已经画了
/// 一圈鼓包，尾巴直接叠上去（不挖口子）——两者都是同色填充，重叠处看不出来，
/// 而这比"在轮廓上打洞"少一处会算错的接缝。
pub fn bubble_tail(a : Annot) -> Array[(Double, Double)] {
  let h = a.y1 - a.y0
  let tw = clamp_d(h * 0.18, 8.0, 20.0)
  let th = clamp_d(h * 0.22, 10.0, 26.0)
  let bx = a.x0 + tw * 0.9
  [
    (bx - tw / 2.0, a.y1 - h * 0.06),
    (bx + tw / 2.0, a.y1 - h * 0.06),
    (bx - tw * 0.35, a.y1 + th),
  ]
}

///|
/// 小数夹取（`annot.mbt` 里自带一份，不去依赖 `main.mbt` 的 `clampf`：纯几何
/// 函数要能在判据里单独调，不该拖一个界面文件的私有助手）。
pub fn clamp_d(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
/// 气泡正文的落点（左上角）：框内留 `pad`，垂直居中按行高估。
/// 正文是单行（当前文字标注没有换行排版），高度按 `TEXT_LINE` 估。
pub fn bubble_text_anchor(a : Annot, size : Double) -> (Double, Double) {
  let pad = clamp_d(size * 0.55, 6.0, 14.0)
  let line = size * TEXT_LINE
  let h = a.y1 - a.y0
  let ty = if h > line + 2.0 * pad {
    a.y0 + (h - line) / 2.0
  } else {
    a.y0 + pad
  }
  (a.x0 + pad, ty)
}
