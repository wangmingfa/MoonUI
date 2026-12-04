/// 字体选择页（`T484`）：4 个预设 + 已装字族分页列表。与其它面板同一条纪律：
/// 画与判共用这份坐标。字族一页 8 行，翻页按钮常驻（没有上一页/下一页时置灰，
/// 但坐标不变，命中照判——点灰按钮是空操作，不会误选字）。

///|
/// 每页字族行数。
let font_rows_per_page : Int32 = 8

///|
/// 一页能放几个字族。
pub fn font_page_count(total : Int32) -> Int32 {
  if total <= 0 {
    1
  } else {
    (total + font_rows_per_page - 1) / font_rows_per_page
  }
}

///|
/// 当前页的字族（最多 8 个；末页可以不满）。`page` 越界先收进合法范围。
pub fn font_page_rows(fonts : Array[String], page : Int32) -> Array[String] {
  let pages = font_page_count(fonts.length())
  let p = if page < 0 { 0 } else if page >= pages { pages - 1 } else { page }
  let out : Array[String] = []
  let mut i = 0
  while i < font_rows_per_page {
    let idx = p * font_rows_per_page + i
    if idx < fonts.length() {
      out.push(fonts[idx])
    } else {
      break
    }
    i = i + 1
  }
  out
}

///|
/// 字体页的坐标（绝对 pt）。
pub(all) struct FontPickerLayout {
  card : (Double, Double, Double, Double)
  /// 4 个预设：默认 / 无衬线 / 衬线 / 等宽。
  presets : Array[(Double, Double, Double, Double)]
  /// 8 个字族行（末页不满时多出的格子照算坐标，命中侧会因空行忽略）。
  families : Array[(Double, Double, Double, Double)]
  prev : (Double, Double, Double, Double)
  next : (Double, Double, Double, Double)
}

///|
/// 字体页坐标：标题 34 / 「预设」20 / 4×28 / 「已装字体」20 / 8×26 / 页脚 34。
pub fn font_picker_layout(vw : Double, vh : Double) -> FontPickerLayout {
  let card_w = clampf(vw - 80.0, 360.0, 560.0)
  let card_h = 34.0 + 20.0 + 4.0 * 28.0 + 20.0 + 8.0 * 26.0 + 34.0
  let card_x = (vw - card_w) / 2.0
  let card_y = (vh - card_h) / 2.0
  let inner_x = card_x + 18.0
  let inner_w = card_w - 36.0
  let presets : Array[(Double, Double, Double, Double)] = []
  let families : Array[(Double, Double, Double, Double)] = []
  let mut y = card_y + 34.0 + 20.0
  let mut i = 0
  while i < 4 {
    presets.push((inner_x, y, inner_w, 28.0))
    y = y + 28.0
    i = i + 1
  }
  y = y + 20.0
  i = 0
  while i < font_rows_per_page {
    families.push((inner_x, y, inner_w, 26.0))
    y = y + 26.0
    i = i + 1
  }
  let footer_y = y + 6.0
  let btn_w = 84.0
  let prev = (inner_x, footer_y, btn_w, 26.0)
  let next = (inner_x + inner_w - btn_w, footer_y, btn_w, 26.0)
  FontPickerLayout::{
    card: (card_x, card_y, card_w, card_h),
    presets,
    families,
    prev,
    next,
  }
}

///|
/// 字体页命中：点面板外先于一切；预设 → 字族行（按可见行数截断）→ 翻页。
#derive(Debug, Eq)
pub(all) enum FontHit {
  None
  Preset(Int32)
  Family(Int32)
  Prev
  Next
}

///|
fn hit_rect(
  rect : (Double, Double, Double, Double),
  x : Double,
  y : Double,
) -> Bool {
  let (rx, ry, rw, rh) = rect
  x >= rx && x <= rx + rw && y >= ry && y <= ry + rh
}

///|
pub fn font_picker_hit(
  lay : FontPickerLayout,
  x : Double,
  y : Double,
  visible_rows : Int32,
) -> FontHit {
  let mut i = 0
  while i < lay.presets.length() {
    if hit_rect(lay.presets[i], x, y) {
      return Preset((i : Int32))
    }
    i = i + 1
  }
  i = 0
  while i < lay.families.length() && i < visible_rows {
    if hit_rect(lay.families[i], x, y) {
      return Family((i : Int32))
    }
    i = i + 1
  }
  if hit_rect(lay.prev, x, y) {
    return Prev
  }
  if hit_rect(lay.next, x, y) {
    return Next
  }
  None
}
