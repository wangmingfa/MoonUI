///|
/// 水印（`T478`）：平铺的旋转文字，画在底图之上、标注之下，烧入时与预览
/// 同一份布局。
///
/// 为什么先补"旋转"这条原语：`DrawCmd` / `Painter` / 画布 ABI 原先只有
/// save/restore/translate，没有 rotate，水印只能画成正的。这一期三端都补了
/// `rotate`（顺时针为正、绕当前原点），水印才成立。
///
/// 透明度走文字命令的 alpha（`T480`）：默认 96/255，压得住又不遮正文；
/// 更低的档位给"只想留个记号"的场合。

///|
/// 水印参数。`enabled` 与空正文都不画；颜色/透明度/角度/字号/间距是离散档位，
/// 面板里逐档轮换（截图工具的水印不需要连续滑块）。
pub(all) struct Watermark {
  mut enabled : Bool
  mut text : String
  /// 颜色：`wm_colors()` 的下标（0 = 默认浅灰）。
  mut color : Int32
  /// 透明度 0..255（255 = 不透明）。
  mut alpha : Int32
  /// 字体档位（`T481`）：0 默认 / 1 无衬线 / 2 衬线 / 3 等宽。
  mut font : Int32
  /// 任意已装字族名（`T484`）；空串 = 用上面的档位。
  mut font_name : String
  /// 角度（度，顺时针为正）。
  mut angle : Int32
  /// 字号（逻辑点）。
  mut size : Int32
  /// 平铺间距（逻辑点）。
  mut gap : Int32
}

///|
pub fn Watermark::default() -> Watermark {
  Watermark::{
    enabled: false,
    text: "moon-shot",
    color: 0,
    alpha: 96,
    font: 0,
    font_name: "",
    angle: 30,
    size: 24,
    gap: 200,
  }
}

///|
/// 水印是否真的会画出来：开关打开且正文非空。预览与保存都用这一条判，
/// 免得"预览看得到、保存没烧进去"。
pub fn wm_active(wm : Watermark) -> Bool {
  wm.enabled && wm.text.length() > 0
}

///|
/// 水印色板（`T479`）：第一档是默认浅蓝灰——深色与浅色截图上都还能看见，
/// 又不至于压过正文；其余六档直接借标注色板的可见色，最后一档黑色给亮底图。
pub fn wm_colors() -> Array[Int32] {
  [
    0x9AA6B2, 0xFFFFFF, 0x1B1B1F, 0xFF3B30, 0xFF9500, 0xFFE14D, 0x34C759, 0x4C9AFF,
    0x8E7CF0,
  ]
}

///|
/// 色板每档的名字（面板行尾回显；顺序与 `wm_colors` 一一对应）。
pub fn wm_color_names() -> Array[String] {
  ["浅灰", "白", "黑", "红", "橙", "黄", "绿", "蓝", "紫"]
}

///|
/// 取水印当前颜色。下标越界（手改设置文件）时落回默认浅灰，不 panic。
pub fn wm_color(wm : Watermark) -> Int32 {
  let colors = wm_colors()
  let i = if wm.color < 0 || wm.color >= colors.length() { 0 } else { wm.color }
  colors[i]
}

///|
/// 色板下标轮换：越界先落回 0，再走到下一档。
pub fn wm_next_index(cur : Int32, n : Int32) -> Int32 {
  if n <= 0 {
    cur
  } else {
    let i = if cur < 0 || cur >= n { 0 } else { cur }
    (i + 1) % n
  }
}

///|
/// 角度档位（度，顺时针为正；`T483` 从 4 档扩到 8 档，含负角让文字向上斜）。
/// 默认 30°，覆盖水平、轻微斜、45° 对角、竖直与向上斜。
pub fn wm_angles() -> Array[Int32] {
  [-45, -30, 0, 15, 30, 45, 60, 90]
}

///|
/// 字号档位（逻辑点）。
pub fn wm_sizes() -> Array[Int32] {
  [18, 24, 32, 48]
}

///|
/// 平铺间距档位（逻辑点，`T482`）：100 / 140 / 200 / 280 / 360 / 480。
/// 从"密到能当底纹"到"疏到只留几个记号"，默认 200。
pub fn wm_gaps() -> Array[Int32] {
  [100, 140, 200, 280, 360, 480]
}

///|
/// 透明度档位（0..255）：25% / 38% / 50% / 63% / 78% / 100%，默认 96（38%）。
pub fn wm_alphas() -> Array[Int32] {
  [64, 96, 128, 160, 200, 255]
}

///|
/// 字体档位（`T481`）：4 档，后端映射到本机可用的族，取不到回默认。
pub fn wm_fonts() -> Array[Int32] {
  [0, 1, 2, 3]
}

///|
/// 字体档位名字（面板行尾回显；顺序与 `wm_fonts` 一一对应）。
pub fn wm_font_names() -> Array[String] {
  ["默认", "无衬线", "衬线", "等宽"]
}

///|
/// alpha → 面板显示的百分比（四舍五入到整数）。
pub fn wm_alpha_percent(alpha : Int32) -> Int32 {
  let a = if alpha < 0 { 0 } else if alpha > 255 { 255 } else { alpha }
  (a * 100 + 127) / 255
}

///|
/// 在档位表里找 `cur` 的下一档（找不到就用第一档，保证点一下一定有变化）。
pub fn wm_next(cur : Int32, table : Array[Int32]) -> Int32 {
  let mut i = 0
  while i < table.length() {
    if table[i] == cur {
      return table[(i + 1) % table.length()]
    }
    i = i + 1
  }
  if table.length() > 0 {
    table[0]
  } else {
    cur
  }
}

///|
/// 平铺中心点（逻辑坐标，原点在输出图左上角）。相邻行错开半格，避免竖直
/// 叠成一条线；四边各多铺一格，旋转后的字角也不会露空。
pub fn watermark_centers(
  w : Double,
  h : Double,
  gap : Int32,
) -> Array[(Double, Double)] {
  let step = if gap < 40 { 40.0 } else { gap.to_double() }
  let out : Array[(Double, Double)] = []
  let mut row = -1
  let mut y = -step
  while y <= h + step {
    let stagger = if row % 2 == 0 { 0.0 } else { step / 2.0 }
    let mut x = -step + stagger
    while x <= w + step {
      out.push((x, y))
      x = x + step
    }
    y = y + step
    row = row + 1
  }
  out
}

///|
/// 水印页布局：一张居中的卡，8 行 × 36pt（0 开关 / 1 颜色 / 2 透明度 /
/// 3 角度 / 4 字号 / 5 字体 / 6 间距 / 7 文字）。与其它面板同一条纪律：
/// 画与判共用这一份坐标。
pub fn watermark_layout(
  vw : Double,
  vh : Double,
) -> Array[(Double, Double, Double, Double)] {
  let card_w = clampf(vw - 80.0, 320.0, 460.0)
  let row_h = 36.0
  let rows = 8
  let card_h = row_h * rows.to_double() + 16.0
  let x0 = (vw - card_w) / 2.0
  let y0 = (vh - card_h) / 2.0
  let out : Array[(Double, Double, Double, Double)] = []
  let mut i = 0
  while i < rows {
    out.push((x0 + 8.0, y0 + 8.0 + i.to_double() * row_h, card_w - 16.0, row_h))
    i = i + 1
  }
  out
}

///|
/// 命中水印页哪一行；`None` = 页外（调用方据此关页）。
pub fn watermark_hit(
  vw : Double,
  vh : Double,
  x : Double,
  y : Double,
) -> Int32? {
  let cells = watermark_layout(vw, vh)
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if x >= cx && x < cx + cw && y >= cy && y < cy + ch {
      return Some(i)
    }
    i = i + 1
  }
  None
}
