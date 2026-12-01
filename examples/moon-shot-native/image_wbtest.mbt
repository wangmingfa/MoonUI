///|
/// 图片分割 / 拼合的判据（`T446`）：分段算术 + 真图回环。
///
/// 回环是这一组的核心断言：一张图切成 n 段再拼回去，必须与源图逐像素相同。
/// "切了几段"或"图不是空的"都不足以证明分段没丢行。

///|
test "moon-shot 图片：分段高度表——整除、余数从前往后、零高段被丢" {
  // 整除。
  let a = split_bands(100, 4)
  assert_eq(a.length(), 4)
  let mut i = 0
  while i < 4 {
    assert_eq(a[i].0, (i * 25 : Int32))
    assert_eq(a[i].1, 25)
    i = i + 1
  }
  // 不整除：100 分 3 段 → 34 / 33 / 33，前 rem 段各多一行，总和不丢。
  let b = split_bands(100, 3)
  assert_eq(b.length(), 3)
  assert_eq(b[0].1, 34)
  assert_eq(b[1].1, 33)
  assert_eq(b[2].1, 33)
  assert_eq(b[0].0, 0)
  assert_eq(b[1].0, 34)
  assert_eq(b[2].0, 67)
  // 段数比高度还多：多出来的零高段被丢掉，剩下的覆盖整张图。
  let c = split_bands(3, 5)
  assert_eq(c.length(), 3)
  let mut k = 0
  while k < c.length() {
    assert_eq(c[k].1, 1)
    k = k + 1
  }
  // 坏参数。
  assert_eq(split_bands(0, 3).length(), 0)
  assert_eq(split_bands(10, 0).length(), 0)
}

///|
test "moon-shot 图片：切 n 段再拼回去，与源图逐像素相同" {
  // 用二维非周期色阶（与滚动拼接判据同一个理由：一维线性色阶会在周期处
  // 与自身对齐，看不出"某段贴错了位置"）。
  let w = 12
  let h = 60
  let rows : Array[Array[Int32]] = []
  let mut y = 0
  while y < h {
    let mut x = 0
    let row : Array[Int32] = []
    while x < w {
      let v = (y + 1) * (x + 7) * 37 % 251
      row.push((v << 16) | (v << 8) | v)
      x = x + 1
    }
    rows.push(row)
    y = y + 1
  }
  let src = png_rows(rows)
  // 7 段（60 不能整除，走余数分支）。
  let parts = split_png(src, 7)
  assert_eq(parts.length(), 7)
  assert_eq(png_h(parts[0]), 9)
  assert_eq(png_h(parts[6]), 8)
  let back = join_pngs(parts)
  assert_eq(png_w(back), w)
  assert_eq(png_h(back), h)
  let diff = png_diff(back, src, 3)
  assert_eq(diff.mismatched, 0)
  assert_eq(diff.compared, w * h)
}

///|
test "moon-shot 图片：坏输入返回空包，不产出半套图" {
  assert_eq(split_bands(10, 0).length(), 0)
  assert_eq(split_png(b"", 3).length(), 0)
  assert_eq(split_png(b"not a png", 3).length(), 0)
  assert_eq(split_png(b"", 0).length(), 0)
  let empty : Array[Bytes] = []
  assert_eq(join_pngs(empty).length(), 0)
  assert_eq(join_pngs([b""]).length(), 0)
  // 有坏帧就整体拒绝：不拼出缺一段的图。
  let rows : Array[Array[Int32]] = []
  let mut y = 0
  while y < 6 {
    let row : Array[Int32] = []
    let mut x = 0
    while x < 6 {
      let v = (y + 1) * (x + 3) * 17 % 251
      row.push((v << 16) | (v << 8) | v)
      x = x + 1
    }
    rows.push(row)
    y = y + 1
  }
  let ok = png_rows(rows)
  assert_eq(join_pngs([ok, b"", ok]).length(), 0)
}

///|
test "moon-shot 图片：切 1 段是恒等（不改变像素），切 0 段是空" {
  let rows : Array[Array[Int32]] = []
  let mut y = 0
  while y < 8 {
    let row : Array[Int32] = []
    let mut x = 0
    while x < 8 {
      let v = (y + 2) * (x + 5) * 29 % 251
      row.push((v << 16) | (v << 8) | v)
      x = x + 1
    }
    rows.push(row)
    y = y + 1
  }
  let src = png_rows(rows)
  let one = split_png(src, 1)
  assert_eq(one.length(), 1)
  let diff = png_diff(one[0], src, 3)
  assert_eq(diff.mismatched, 0)
  assert_eq(diff.compared, 64)
  assert_eq(split_png(src, 0).length(), 0)
}

///|
/// 分割/拼合会话（`T460`）：段数夹取 2..9、面板格子与命中闭环、两行文字。
///
/// 咬的是"段数不夹"：用户连点九次 + 到 10，`split_bands` 会切出矮到不足一行
/// 的段（甚至零高段被丢弃，段数与面板显示对不上）；夹取必须发生在写进会话
/// 那一刻，而不是切分时才发现。
test "分割面板：段数夹在 2..9、格子能命中、提示分两行" {
  let s = SplitSession::new()
  assert_eq(s.n, 3)
  assert_true(!s.open)
  assert_eq(s.parts.length(), 0)
  assert_eq(split_clamp_n(0), 2)
  assert_eq(split_clamp_n(1), 2)
  assert_eq(split_clamp_n(3), 3)
  assert_eq(split_clamp_n(9), 9)
  assert_eq(split_clamp_n(10), 9)
  let cells = split_layout(800.0, 600.0)
  assert_eq(cells.length(), 2)
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    assert_eq(split_hit(800.0, 600.0, cx + cw / 2.0, cy + ch / 2.0), Some(i))
    i = i + 1
  }
  assert_true(split_hit(800.0, 600.0, 0.0, 0.0) is None)
  // 两行不叠在一起。
  let (_, y0, _, h0) = cells[0]
  let (_, y1, _, _) = cells[1]
  assert_true(y1 >= y0 + h0)
  // 有拼合队列时提示里带片数，没有时带 Enter 提示。
  let t0 = split_row_text(3, 0)
  assert_true(t0.find("3") is Some(_))
  assert_true(t0.find("Enter") is Some(_))
  let t1 = split_row_text(4, 5)
  assert_true(t1.find("5") is Some(_))
  assert_true(t1.find("拼合") is Some(_))
}
