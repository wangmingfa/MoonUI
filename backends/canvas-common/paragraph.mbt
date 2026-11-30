///|
/// 纯 MoonBit 的 `Paragraph`（`T406`）：一份行表供四种几何同源——绘制、
/// 光标、选区、点击定位。`T389` 的 `VLine` 已经让这四件事在同一张表上，
/// 但它量字走泛型 `Painter`：mock 用字符数估算、真窗用平台画布，于是「同源」
/// 只在每个后端内部成立，跨后端不同源。这里把量字换成 `FontMetrics`
/// （`T405` 的纯 MoonBit TTF 度量），同一串 + 同一字号 + 同一宽度在三端
/// 逐位一致——无头也能断言换行表。
///
/// 与 `lines.mbt` 的 `VLine` 并存：`VLine` 是既有消费者的兼容面（widgets、
/// canvas-shared 都用它），本文件是**新**的纯度量行表，判据证明两者在参考
/// 字体下逐位同值。等消费者逐个迁过来再删 `VLine`。

///|
/// 一条排版行：`start/end` 是整串里的字符下标 `[start, end)`，`width` 是
/// 实测宽；`y`/`height`/`baseline` 给绘制与光标用（都是逻辑像素，行顶相对
/// 段落顶）。
pub(all) struct LineMetrics {
  start : Int32
  end : Int32
  width : Double
  y : Double
  height : Double
  baseline : Double
}

///|
/// 一段排好的文本。行表 + 字号 + 行高，四种几何全从它读。
pub(all) struct Paragraph {
  text : String
  size : Double
  max_width : Double
  lines : Array[LineMetrics]
  line_height : Double
}

///|
/// 排版：先按 `\n` 断硬行，再在 `max_width` 内按词换行；单词比框宽就按字符
/// 硬断。`max_width <= 0` = 不断行。量字走 `FontMetrics`（纯 MoonBit）。
pub fn Paragraph::layout(
  text : String,
  size : Double,
  max_width : Double,
) -> Paragraph raise @moonui.UiError {
  let font = @moonui.FontMetrics::reference()
  let lh = font.line_height(size)
  let out : Array[LineMetrics] = []
  let mut base = 0
  for hv in text.split("\n").to_array() {
    let hard : String = hv.to_owned()
    let len = hard.length()
    if len == 0 {
      out.push(
        LineMetrics::new(
          base,
          base,
          0.0,
          out.length().to_double() * lh,
          lh,
          lh * 0.8,
        ),
      )
    } else {
      let mut cur = 0
      while cur < len {
        let b = pbreak(font, hard, cur, len, size, max_width)
        let seg = hard[cur:b].to_owned()
        let w = if seg == "" { 0.0 } else { font.text_width(seg, size) }
        out.push(
          LineMetrics::new(
            base + cur,
            base + b,
            w,
            out.length().to_double() * lh,
            lh,
            lh * 0.8,
          ),
        )
        cur = b
      }
    }
    base = base + len + 1
  }
  Paragraph::{ text, size, max_width, lines: out, line_height: lh, }
}

///|
fn LineMetrics::new(
  start : Int32,
  end : Int32,
  width : Double,
  y : Double,
  height : Double,
  baseline : Double,
) -> LineMetrics {
  { start, end, width, y, height, baseline, }
}

///|
/// 找最远可断位置（与 `lines.mbt::break_at` 同一口径，量字换成 FontMetrics）。
fn pbreak(
  font : @moonui.FontMetrics,
  hard : String,
  cur : Int32,
  len : Int32,
  size : Double,
  max_w : Double,
) -> Int32 {
  if max_w <= 0.0 {
    return len
  }
  if font.text_width(hard[cur:len].to_owned(), size) <= max_w {
    return len
  }
  for k = len; k > cur + 1; k = k - 1 {
    match hard.get_char(k - 1) {
      Some(c) =>
        if c == ' ' || c == '\t' {
          if font.text_width(hard[cur:k].to_owned(), size) <= max_w {
            return k
          }
        }
      None => ()
    }
  }
  for k = len; k > cur; k = k - 1 {
    if font.text_width(hard[cur:k].to_owned(), size) <= max_w {
      return k
    }
  }
  cur + 1
}

///|
/// 下标落在哪条行：最后一条 `start <= idx <= end` 的行（断行边界归下一行首，
/// 与 `vline_of` 同口径）。
pub fn Paragraph::line_of(self : Paragraph, idx : Int32) -> Int32 {
  let mut last = -1
  for i = 0; i < self.lines.length(); i = i + 1 {
    if idx >= self.lines[i].start && idx <= self.lines[i].end {
      last = i
    }
  }
  if last < 0 {
    if self.lines.length() == 0 {
      0
    } else {
      self.lines.length() - 1
    }
  } else {
    last
  }
}

///|
/// 下标在行内的 x 偏移（行首 = 0）。逐字符累加 advance——与绘制路径同源。
pub fn Paragraph::x_of(
  self : Paragraph,
  idx : Int32,
) -> Double raise @moonui.UiError {
  let font = @moonui.FontMetrics::reference()
  let i = self.line_of(idx)
  if i < 0 || i >= self.lines.length() {
    return 0.0
  }
  let line = self.lines[i]
  let at = idx.clamp(min=line.start, max=line.end)
  let mut x = 0.0
  for k = line.start; k < at; k = k + 1 {
    match self.text.get_char(k) {
      Some(c) => x += font.advance(c.to_int(), self.size)
      None => ()
    }
  }
  x
}

///|
/// 行内 x → 下标：第一个前缀宽 `>= rel` 的字符（点击用左偏），全窄于
/// `rel` 落行尾。
pub fn Paragraph::offset_at(
  self : Paragraph,
  idx : Int32,
  rel : Double,
) -> Int32 raise @moonui.UiError {
  let i = self.line_of(idx)
  if i < 0 || i >= self.lines.length() {
    return 0
  }
  let line = self.lines[i]
  if rel <= 0.0 {
    return line.start
  }
  for k = line.start + 1; k <= line.end; k = k + 1 {
    if self.x_of(k) - self.x_of(line.start) >= rel {
      return k
    }
  }
  line.end
}

///|
/// 光标位置：下标 + affinity（同一 x 落在行首/行尾**同一点**时区分左右侧）。
/// `before` = 字符左侧（行首一侧），`after` = 字符右侧（行尾一侧）。
pub(all) struct CaretPosition {
  index : Int32
  affinity : Affinity
}

///|
#derive(Debug, Eq)
pub(all) enum Affinity {
  Before
  After
}

///|
/// 一个矩形（逻辑像素，段落局部坐标）。
pub(all) struct ParaRect {
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// 光标的矩形：`x_of(idx)` 给行内偏移，行表给 y/height；宽 1 逻辑像素。
/// 绘制 / 命中 / 滚动都从这里读，不再各写一份几何。
pub fn Paragraph::caret_rect(
  self : Paragraph,
  idx : Int32,
) -> ParaRect raise @moonui.UiError {
  let i = self.line_of(idx)
  if i < 0 || i >= self.lines.length() {
    return ParaRect::{ x: 0.0, y: 0.0, width: 1.0, height: self.line_height, }
  }
  let line = self.lines[i]
  ParaRect::{ x: self.x_of(idx), y: line.y, width: 1.0, height: line.height, }
}

///|
/// (x, y) → 光标位置：先按 y 找行（落在行间取上一行），再按行内 x 定位。
/// `x < 0` 落行首，`x > 行宽` 落行尾且 affinity=After；恰好在字符边界时
/// affinity=Before（与 `offset_at` 的左偏口径一致）。
pub fn Paragraph::position_for_offset(
  self : Paragraph,
  x : Double,
  y : Double,
) -> CaretPosition raise @moonui.UiError {
  if self.lines.length() == 0 {
    return CaretPosition::{ index: 0, affinity: Before, }
  }
  // 行按 y 递进：找最后一条 y <= 给定 y 的行；y 在首行之上取首行。
  let mut li = 0
  for i = 0; i < self.lines.length(); i = i + 1 {
    if self.lines[i].y <= y {
      li = i
    }
  }
  let line = self.lines[li]
  if x <= 0.0 {
    return CaretPosition::{ index: line.start, affinity: Before, }
  }
  if x >= line.width {
    return CaretPosition::{ index: line.end, affinity: After, }
  }
  let idx = self.offset_at(line.start, x)
  CaretPosition::{ index: idx, affinity: Before, }
}

///|
/// 选区框：跨行时每行一段（行首到行尾），单行时一段。与绘制选区、命中
/// 拖选共用同一张表——`T393`/`T394`/`T395` 那批 IME 选区判据不再手工对齐。
pub fn Paragraph::boxes_for_range(
  self : Paragraph,
  start : Int32,
  end : Int32,
) -> Array[ParaRect] raise @moonui.UiError {
  let out : Array[ParaRect] = []
  if end <= start || self.lines.length() == 0 {
    return out
  }
  let lo = start.clamp(min=0, max=self.text.length())
  let hi = end.clamp(min=0, max=self.text.length())
  for line in self.lines {
    let a = lo.clamp(min=line.start, max=line.end)
    let b = hi.clamp(min=line.start, max=line.end)
    if b > a {
      out.push(ParaRect::{
        x: self.x_of(a) - self.x_of(line.start),
        y: line.y,
        width: self.x_of(b) - self.x_of(a),
        height: line.height,
      })
    }
  }
  out
}

///|
/// 行内 x → 最近下标（`T389` 上下移用）：`|x_of(i) − rel|` 最小的 i，平局取
/// **右**那个。与 `offset_at`（点击用左偏）不同——同一列换行时上下移落最近列。
pub fn Paragraph::nearest_in_line(
  self : Paragraph,
  idx : Int32,
  rel : Double,
) -> Int32 raise @moonui.UiError {
  let i = self.line_of(idx)
  if i < 0 || i >= self.lines.length() {
    return 0
  }
  let line = self.lines[i]
  let mut best = line.start
  let mut best_d = rel.abs()
  for k = line.start + 1; k <= line.end; k = k + 1 {
    let d = (self.x_of(k) - rel).abs()
    if d <= best_d {
      best_d = d
      best = k
    }
  }
  best
}

///|
/// 光标所在行滚进视口（`T389` 口径）：只补看得见的最小量，不反弹、不居中。
pub fn Paragraph::caret_scroll(
  self : Paragraph,
  idx : Int32,
  cur : Double,
  view_h : Double,
) -> Double {
  let n = self.lines.length()
  if n == 0 || self.line_height <= 0.0 {
    return 0.0
  }
  let total = self.line_height * n.to_double()
  let maxs = if total - view_h > 0.0 { total - view_h } else { 0.0 }
  let i = self.line_of(idx)
  let top = self.line_height * i.to_double()
  let bot = top + self.line_height
  let mut s = cur.clamp(min=0.0, max=maxs)
  if top < s {
    s = top
  }
  if bot > s + view_h {
    s = bot - view_h
  }
  s.clamp(min=0.0, max=maxs)
}
