///|
test "T484 font_picker: 页数向上取整，空列表也有一页" {
  assert_eq(font_page_count(0), 1)
  assert_eq(font_page_count(1), 1)
  assert_eq(font_page_count(8), 1)
  assert_eq(font_page_count(9), 2)
  assert_eq(font_page_count(16), 2)
  assert_eq(font_page_count(17), 3)
}

///|
test "T484 font_picker: 当前页切片，末页可以不满，页码越界收口" {
  let fonts : Array[String] = []
  let mut i = 0
  while i < 10 {
    fonts.push("F\{i}")
    i = i + 1
  }
  let first = font_page_rows(fonts, 0)
  assert_eq(first.length(), 8)
  assert_eq(first[0], "F0")
  assert_eq(first[7], "F7")
  let last = font_page_rows(fonts, 1)
  assert_eq(last.length(), 2)
  assert_eq(last[0], "F8")
  assert_eq(last[1], "F9")
  // 越界：负数收到第一页，过大收到最后一页。
  assert_eq(font_page_rows(fonts, -3)[0], "F0")
  assert_eq(font_page_rows(fonts, 99)[0], "F8")
  // 空列表：一页、没有行。
  let empty : Array[String] = []
  assert_eq(font_page_rows(empty, 0).length(), 0)
}

///|
test "T484 font_picker: 布局居中、4 预设 + 8 字族 + 页脚" {
  let lay = font_picker_layout(1000.0, 800.0)
  assert_eq(lay.presets.length(), 4)
  assert_eq(lay.families.length(), 8)
  let (cx, cy, cw, ch) = lay.card
  // 水平、垂直都居中。
  assert_eq(cx, 1000.0 - (cx + cw))
  assert_eq(cy, 800.0 - (cy + ch))
  // 预设 4 行等宽等高、逐行下移；字族在预设之后。
  let (px, py, _, ph) = lay.presets[0]
  assert_eq(ph, 28.0)
  let (px1, py1, _, _) = lay.presets[1]
  assert_eq(px1, px)
  assert_eq(py1, py + 28.0)
  let (fx, fy, _, fh) = lay.families[0]
  assert_eq(fx, px)
  assert_eq(fh, 26.0)
  assert_true(fy > py1)
  // 字族逐行下移；翻页按钮在最后一行之下，左右分居。
  let (_, fy1, _, _) = lay.families[1]
  assert_eq(fy1, fy + 26.0)
  let (_, py0, _, _) = lay.prev
  let (nx0, _, nw0, _) = lay.next
  assert_true(py0 > fy1)
  assert_eq(nx0, fx + (cw - 36.0) - nw0)
}

///|
fn fp_center(rect : (Double, Double, Double, Double)) -> (Double, Double) {
  let (x, y, w, h) = rect
  (x + w / 2.0, y + h / 2.0)
}

///|
test "T484 font_picker: 命中预设 / 可见字族 / 翻页 / 面板外" {
  let lay = font_picker_layout(1000.0, 800.0)
  // 预设。
  let mut i = 0
  while i < lay.presets.length() {
    let (x, y) = fp_center(lay.presets[i])
    assert_eq(font_picker_hit(lay, x, y, 8), Preset((i : Int32)))
    i = i + 1
  }
  // 字族只认可见行：第 0 行可见 → Family(0)；visible_rows=0 时同点落 None。
  let (fx, fy) = fp_center(lay.families[0])
  assert_eq(font_picker_hit(lay, fx, fy, 8), Family(0))
  assert_eq(font_picker_hit(lay, fx, fy, 0), None)
  // 末行可见但实际只有 2 个（visible_rows=2）：第 2 行之后不判。
  let (gx, gy) = fp_center(lay.families[2])
  assert_eq(font_picker_hit(lay, gx, gy, 2), None)
  // 翻页按钮。
  let (px, py) = fp_center(lay.prev)
  assert_eq(font_picker_hit(lay, px, py, 8), Prev)
  let (nx, ny) = fp_center(lay.next)
  assert_eq(font_picker_hit(lay, nx, ny, 8), Next)
  // 面板外。
  assert_eq(font_picker_hit(lay, 2.0, 2.0, 8), None)
}
