///|
/// 烧入（`T430`）的判据。**像素级、真画布**：不建窗、不抓屏、不要授权，
/// 但真的走 `moonui_canvas_*` 那段 C（example 的测试包把 adapter 链进来，
/// 所以三端 CI 各自跑的是自己那份实现）。
///
/// 真值从哪来：本文件自己写一张**无压缩的 PNG**（stored deflate，不依赖任何
/// 编码器），每一行是什么颜色作者说了算。用它当"截图"，就能把方向、裁剪、
/// 行序这些最容易被两端互相抵消掩盖的东西钉死——用我们自己的编码器造真值
/// 的话，"编码倒一次 + 解码倒一次"会互相抵消，测试照样绿而真实截图是倒的。
///
/// 证不了的：真屏上的抓图（要屏幕录制授权，见 TODO 的取证口径）、文字/序号
/// 工具（还没做）。

///|
/// PNG 每块尾部的 CRC32（多项式 0xEDB88320，逐位算，省一张表）。
fn png_crc32(data : Bytes) -> UInt32 {
  let mut c = 0xFFFFFFFFU
  let mut i = 0
  while i < data.length() {
    c = c ^ data[i].to_uint()
    let mut k = 0
    while k < 8 {
      c = if (c & 1U) == 1U { (c >> 1) ^ 0xEDB88320U } else { c >> 1 }
      k = k + 1
    }
    i = i + 1
  }
  c ^ 0xFFFFFFFFU
}

///|
/// zlib 尾部的 adler32（PNG 的 IDAT 是 zlib 流，不是裸 deflate）。
fn png_adler32(data : Bytes) -> UInt32 {
  let mut a = 1U
  let mut b = 0U
  let mut i = 0
  while i < data.length() {
    a = (a + data[i].to_uint()) % 65521U
    b = (b + a) % 65521U
    i = i + 1
  }
  (b << 16) | a
}

///|
fn png_push_u32(out : Array[Byte], v : Int64) -> Unit {
  out.push(((v >> 24) & 0xFF).to_byte())
  out.push(((v >> 16) & 0xFF).to_byte())
  out.push(((v >> 8) & 0xFF).to_byte())
  out.push((v & 0xFF).to_byte())
}

///|
/// 一个 PNG 块：长度 + 类型 + 内容 + CRC（CRC 覆盖类型与内容，不含长度）。
fn png_chunk(out : Array[Byte], tag : Bytes, body : Bytes) -> Unit {
  png_push_u32(out, body.length().to_int64())
  // CRC 覆盖"类型 + 内容"（不含长度），所以先拼一段再算。
  let crc_src : Array[Byte] = []
  let mut i = 0
  while i < tag.length() {
    out.push(tag[i])
    crc_src.push(tag[i])
    i = i + 1
  }
  let mut j = 0
  while j < body.length() {
    out.push(body[j])
    crc_src.push(body[j])
    j = j + 1
  }
  png_push_u32(out, png_crc32(Bytes::from_array(crc_src)).to_int64())
}

///|
/// 造一张 8 位 RGBA 的 PNG：`rows` 每行给出该行像素的 `0xRRGGBB`（alpha 全 255）。
///
/// 压缩走 deflate 的 stored 块（BTYPE=00）：只搬字节、不建霍夫曼表，所以这段
/// 代码短到能一眼看完，也没有"压缩器版本不同"这种变量。
fn png_rows(rows : Array[Array[Int32]]) -> Bytes {
  let h = rows.length()
  let w = if h == 0 { 0 } else { rows[0].length() }
  // 原始扫描线：每行一个 filter 字节（0 = None）+ RGBA。
  let raw : Array[Byte] = []
  let mut y = 0
  while y < h {
    raw.push(0)
    let mut x = 0
    while x < w {
      let c = rows[y][x]
      raw.push(((c >> 16) & 0xFF).to_byte())
      raw.push(((c >> 8) & 0xFF).to_byte())
      raw.push((c & 0xFF).to_byte())
      raw.push(0xFF)
      x = x + 1
    }
    y = y + 1
  }
  let rawb = Bytes::from_array(raw)
  // zlib：2 字节头 + 若干 stored 块 + adler32。
  let z : Array[Byte] = [0x78, 0x01]
  let mut off = 0
  if rawb.length() == 0 {
    z.push(0x01)
    z.push(0x00)
    z.push(0x00)
    z.push(0xFF)
    z.push(0xFF)
  }
  while off < rawb.length() {
    let n = min_int(65535, rawb.length() - off)
    let last = off + n >= rawb.length()
    z.push(if last { 0x01 } else { 0x00 })
    z.push((n & 0xFF).to_byte())
    // NLEN 是 LEN 的按位取反；MoonBit 没有 `~` 前缀运算符，用 16 位掩码减。
    z.push(((n >> 8) & 0xFF).to_byte())
    z.push(((0xFFFF - n) & 0xFF).to_byte())
    z.push((((0xFFFF - n) >> 8) & 0xFF).to_byte())
    let mut k = 0
    while k < n {
      z.push(rawb[off + k])
      k = k + 1
    }
    off = off + n
  }
  png_push_u32(z, png_adler32(rawb).to_int64())
  let zb = Bytes::from_array(z)
  let out : Array[Byte] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  let ihdr : Array[Byte] = []
  png_push_u32(ihdr, w.to_int64())
  png_push_u32(ihdr, h.to_int64())
  // 位深 8 / 颜色类型 6（RGBA）/ 压缩 0 / 过滤 0 / 隔行 0
  ihdr.push(8)
  ihdr.push(6)
  ihdr.push(0)
  ihdr.push(0)
  ihdr.push(0)
  png_chunk(out, b"IHDR", Bytes::from_array(ihdr))
  png_chunk(out, b"IDAT", zb)
  png_chunk(out, b"IEND", Bytes::from_array([]))
  Bytes::from_array(out)
}

///|
fn min_int(a : Int32, b : Int32) -> Int32 {
  if a < b {
    a
  } else {
    b
  }
}

///|
/// 把一个 PNG 正立解进一张画布（与 `main.mbt` 的 `decode_png` 同一条路）。
fn decode_into(
  png : Bytes,
  w : Int32,
  h : Int32,
) -> @native-common.Canvas raise @moonui.UiError {
  let c = @native-common.canvas_create()
  @native-common.canvas_begin_frame(c, w, h)
  @native-common.canvas_draw_image_upright(c, png, 0, 0, w, h)
  @native-common.canvas_end_frame(c)
  c
}

///|
fn px(
  c : @native-common.Canvas,
  x : Int32,
  y : Int32,
) -> Int32 raise @moonui.UiError {
  @native-common.canvas_read_pixel(c, x, y)
}

///|
fn px_near(got : Int32, want : Int32, tol : Int32) -> Bool {
  let dr = ((got >> 16) & 0xFF) - ((want >> 16) & 0xFF)
  let dg = ((got >> 8) & 0xFF) - ((want >> 8) & 0xFF)
  let db = (got & 0xFF) - (want & 0xFF)
  dr <= tol && dr >= -tol && dg <= tol && dg >= -tol && db <= tol && db >= -tol
}

///|
/// 一张 40×20 的"假截图"：上半 `0x102030`、下半 `0x405060`。上下两半颜色
/// 不同是刻意的——所有跟 y 有关的错（贴反、裁偏、行序倒）都会让上下半互换，
/// 一眼就能读出来；全同色的图会把这些错全吃掉。
fn fake_shot() -> Bytes {
  let rows : Array[Array[Int32]] = []
  let mut y = 0
  while y < 20 {
    let c = if y < 10 { 0x102030 } else { 0x405060 }
    rows.push(Array::make(40, c))
    y = y + 1
  }
  png_rows(rows)
}

///|
test "moon-shot 烧入：选区换算成物理像素并夹进图内" {
  // 整图：逻辑 20×10 @2x。
  let (x, y, w, h) = region_px(Rect::new(0.0, 0.0, 20.0, 10.0), 2.0, 40, 20)
  assert_eq((x, y, w, h), (0, 0, 40, 20))
  // 局部：逻辑 (5,2)-(15,7) → 物理 (10,4) 起、20×10。
  let (x2, y2, w2, h2) = region_px(Rect::new(5.0, 2.0, 15.0, 7.0), 2.0, 40, 20)
  assert_eq((x2, y2, w2, h2), (10, 4, 20, 10))
  // 贴右下边：多出来的一格被裁掉，不能开一张越界的帧。
  let (x3, y3, w3, h3) = region_px(
    Rect::new(18.0, 9.0, 30.0, 30.0),
    2.0,
    40,
    20,
  )
  assert_eq((x3, y3, w3, h3), (36, 18, 4, 2))
  // 负数原点夹回 0；尺寸不变（夹的是原点，不是把矩形压扁）。
  let (x4, _, w4, _) = region_px(Rect::new(-3.0, 0.0, 5.0, 5.0), 2.0, 40, 20)
  assert_eq(x4, 0)
  assert_eq(w4, 16)
  // 图尺寸本身就是 0：如实说"没得存"，别造 0 宽高的帧。
  assert_eq(region_px(Rect::new(0.0, 0.0, 10.0, 10.0), 2.0, 0, 0), (0, 0, 0, 0))
}

///|
test "moon-shot 烧入：逻辑点表按选区原点换算成物理点" {
  let pts : Array[(Double, Double)] = [(10.0, 20.0), (30.0, 40.0)]
  let got = map_points(pts, 5.0, 10.0, 2.0)
  assert_eq(got[0], (10, 20))
  assert_eq(got[1], (50, 60))
  // 取整用四舍五入：0.5 个像素不能再被系统性截掉（细线错一格看得出来）。
  let half : Array[(Double, Double)] = [(5.25, 2.25)]
  let h2 = map_points(half, 0.0, 0.0, 2.0)
  assert_eq(h2[0], (11, 5))
}

///|
test "moon-shot 烧入：正立贴图让图顶行落在画布第 0 行" {
  // 2×2 真值图：左上红、右上绿、左下蓝、右下白。
  let png = png_rows([[0xFF0000, 0x00FF00], [0x0000FF, 0xFFFFFF]])
  let c = decode_into(png, 2, 2)
  assert_true(px_near(px(c, 0, 0), 0xFF0000, 2))
  assert_true(px_near(px(c, 1, 0), 0x00FF00, 2))
  assert_true(px_near(px(c, 0, 1), 0x0000FF, 2))
  assert_true(px_near(px(c, 1, 1), 0xFFFFFF, 2))
  @native-common.canvas_destroy(c)
}

///|
test "moon-shot 烧入：按选区裁出来，上半下半不串行" {
  let shot = fake_shot()
  // 整图（逻辑 20×10 @2x）→ 40×20，上半深、下半浅。
  let all = bake_png(shot, 40, 20, Rect::new(0.0, 0.0, 20.0, 10.0), 2.0, [])
  assert_true(all.length() > 0)
  let c = decode_into(all, 40, 20)
  assert_true(px_near(px(c, 20, 0), 0x102030, 2))
  assert_true(px_near(px(c, 20, 19), 0x405060, 2))
  @native-common.canvas_destroy(c)
  // 裁下半：逻辑 (0,5)-(20,10) → 物理 y=10 起、40×10。第 0 行该是**浅**色
  // （源图第 10 行），裁偏一行就会读到深色——这条专门咬裁切原点的 y。
  let bottom = bake_png(shot, 40, 20, Rect::new(0.0, 5.0, 20.0, 10.0), 2.0, [])
  assert_true(bottom.length() > 0)
  let c2 = decode_into(bottom, 40, 10)
  assert_true(px_near(px(c2, 20, 0), 0x405060, 2))
  assert_true(px_near(px(c2, 20, 9), 0x405060, 2))
  @native-common.canvas_destroy(c2)
  // 只取右下 4×2 物理像素：内容仍然对得上（偏移与尺寸同时被咬）。
  let corner = bake_png(shot, 40, 20, Rect::new(18.0, 9.0, 20.0, 10.0), 2.0, [])
  assert_true(corner.length() > 0)
  let c3 = decode_into(corner, 4, 2)
  assert_true(px_near(px(c3, 0, 0), 0x405060, 2))
  @native-common.canvas_destroy(c3)
}

///|
test "moon-shot 烧入：导出的子矩形按左上原点量" {
  // 应用里导出永远整幅（0,0,w,h），但 ABI 带 x/y——"y 从哪头量"必须钉住：
  // 按左下量的话下半会被读成上半，而整幅导出恰恰看不出这个错。
  let shot = fake_shot()
  let c = decode_into(shot, 40, 20)
  let lower = @native-common.canvas_export_png(c, 0, 10, 40, 10)
  assert_true(lower.length() > 0)
  let d = decode_into(lower, 40, 10)
  assert_true(px_near(px(d, 20, 0), 0x405060, 2))
  assert_true(px_near(px(d, 20, 9), 0x405060, 2))
  @native-common.canvas_destroy(d)
  let upper = @native-common.canvas_export_png(c, 0, 0, 40, 10)
  assert_true(upper.length() > 0)
  let u = decode_into(upper, 40, 10)
  assert_true(px_near(px(u, 20, 0), 0x102030, 2))
  assert_true(px_near(px(u, 20, 9), 0x102030, 2))
  @native-common.canvas_destroy(u)
  @native-common.canvas_destroy(c)
}

///|
test "moon-shot 烧入：矩形标注烧在正确位置上（选区不在原点）" {
  let shot = fake_shot()
  // 选区故意偏到右边：逻辑 (10,0)-(20,10) → 物理 x=20 起、20×20。
  // 偏移量非零是刻意的——选区恰好从 (0,0) 开始时，"标注坐标 - 选区原点"
  // 写成"标注坐标 - 0"照样绿，负控制①（把 ox/oy 互换）就是这么漏过去的。
  let region = Rect::new(10.0, 0.0, 20.0, 10.0)
  // 逻辑 (12,2)-(18,8) → 相对选区 (2,2)-(6,6) 逻辑 → 物理 (4,4)-(16,16)，
  // 线宽 2pt→4px。
  let a = Annot::shape(Tool::Rect, 12.0, 2.0, 18.0, 8.0, 0xFF3B30, 2.0)
  let out = bake_png(shot, 40, 20, region, 2.0, [a])
  assert_true(out.length() > 0)
  let c = decode_into(out, 20, 20)
  // 左边那条竖线（x≈4）在 y=10 处必须是标注红。
  assert_true(px_near(px(c, 4, 10), 0xFF3B30, 8))
  // 上边那条横线（y≈4）在 x=10 处也是红。
  assert_true(px_near(px(c, 10, 4), 0xFF3B30, 8))
  // 框里、框外都没被动过。框跨了假截图的两半（源图 0~9 行深、10~19 行浅），
  // 所以框内上下两处要分别核。
  assert_true(px_near(px(c, 10, 8), 0x102030, 2))
  assert_true(px_near(px(c, 10, 12), 0x405060, 2))
  assert_true(px_near(px(c, 1, 1), 0x102030, 2))
  assert_true(px_near(px(c, 18, 18), 0x405060, 2))
  @native-common.canvas_destroy(c)
}

///|
test "moon-shot 烧入：六种工具在画布上都真的画出了东西" {
  let shot = fake_shot()
  let region = Rect::new(0.0, 0.0, 20.0, 10.0)
  let pen : Array[(Double, Double)] = [
    (5.0, 5.0),
    (8.0, 6.0),
    (12.0, 4.0),
    (15.0, 7.0),
  ]
  let cases : Array[Annot] = [
    Annot::shape(Tool::Rect, 5.0, 2.0, 15.0, 8.0, 0xFF3B30, 2.0),
    Annot::shape(Tool::Ellipse, 5.0, 2.0, 15.0, 8.0, 0xFF3B30, 2.0),
    Annot::shape(Tool::Arrow, 5.0, 8.0, 15.0, 2.0, 0xFF3B30, 2.0),
    Annot::shape(Tool::Line, 5.0, 2.0, 15.0, 8.0, 0xFF3B30, 2.0),
    Annot::stroke(Tool::Pen, pen, 0xFF3B30, 2.0),
    Annot::stroke(Tool::Highlighter, [(5.0, 7.0), (15.0, 7.0)], 0xFFE14D, 6.0),
  ]
  let base = decode_into(bake_png(shot, 40, 20, region, 2.0, []), 40, 20)
  let mut i = 0
  while i < cases.length() {
    let out = bake_png(shot, 40, 20, region, 2.0, [cases[i]])
    assert_true(out.length() > 0)
    let c = decode_into(out, 40, 20)
    // 逐格比对"有标注"与"没标注"两张图：一条都没变化的工具等于没画上去
    // （典型成因是换算符号写反，图形整块落在画布外被裁掉）。
    let mut changed = 0
    let mut y = 0
    while y < 20 {
      let mut x = 0
      while x < 40 {
        if px(c, x, y) != px(base, x, y) {
          changed = changed + 1
        }
        x = x + 2
      }
      y = y + 2
    }
    assert_true(changed >= 5)
    @native-common.canvas_destroy(c)
    i = i + 1
  }
  @native-common.canvas_destroy(base)
}

///|
test "moon-shot 烧入：高亮是半透明的（叠在背景上不是纯色）" {
  let shot = fake_shot()
  let hl = Annot::stroke(
    Tool::Highlighter,
    [(2.0, 1.0), (18.0, 1.0)],
    0xFFE14D,
    4.0,
  )
  let out = bake_png(shot, 40, 20, Rect::new(0.0, 0.0, 20.0, 10.0), 2.0, [hl])
  let c = decode_into(out, 40, 20)
  // 带子中心（y≈2 物理）应是"黄 + 深背景"的混合：R 明显高于底色 0x10，
  // 但到不了纯黄的 0xFF。画成不透明的话这里会直接是 0xFFE14D。
  let p = px(c, 20, 2)
  let r = (p >> 16) & 0xFF
  assert_true(r > 0x40)
  assert_true(r < 0xE0)
  // 带子外（y=8）没被染。
  assert_true(px_near(px(c, 20, 8), 0x102030, 2))
  @native-common.canvas_destroy(c)
}

///|
/// 聚光灯烧入（`T447`）：洞外压暗、洞里原样、洞边界不偏。
///
/// 选区 (0,0)-(20,10) 逻辑、scale=2 → 输出 40×20 物理。洞放逻辑 (5,2)-(15,8)
/// → 物理 (10,4)-(30,16)。三个判据：
/// ①洞外一点（如物理 (2,2)）必须是背景被压暗（变暗但不是纯黑——压暗层是
///   半透明的，全黑说明画成了不透明矩形，整屏黑）；
/// ②洞内一点的半分区（物理 (20,12)，源图下半 0x405060）必须**完全没变**；
/// ③洞的左右边界各查一格：x=9（洞里）不变、x=10（洞起点）变暗，差一格就能
///   咬出取整偏半格。
test "moon-shot 烧入：聚光灯只压暗洞外，洞内与边界都不偏" {
  let shot = fake_shot()
  let a = Annot::shape(Tool::Spotlight, 5.0, 2.0, 15.0, 8.0, 0x000000, 0.0)
  let out = bake_png(shot, 40, 20, Rect::new(0.0, 0.0, 20.0, 10.0), 2.0, [a])
  assert_true(out.length() > 0)
  let c = decode_into(out, 40, 20)
  // 洞外：左上角区域被压暗，但仍是"深背景 + 黑"，不是纯黑（0x102030 → 大约
  // 1/4 亮度）。
  let dark = px(c, 2, 2)
  assert_true(((dark >> 16) & 0xFF) < 0x10)
  assert_true(((dark >> 16) & 0xFF) > 0x00)
  // 洞内上下两半都不许变（洞的物理 y 范围是 4..16，所以取 8 与 12）。
  assert_true(px_near(px(c, 20, 8), 0x102030, 2))
  assert_true(px_near(px(c, 20, 12), 0x405060, 2))
  // 边界：洞从物理 x=10 起，所以 x=9 是压暗块的最后一列，x=10 是洞的第一列。
  // 差一格就能咬出取整方向写反。
  assert_true(px_near(px(c, 10, 8), 0x102030, 2))
  let edge = px(c, 9, 8)
  assert_true(((edge >> 16) & 0xFF) < 0x10)
  @native-common.canvas_destroy(c)
}

///|
/// 测距烧入（`T448`）：主线与两端刻度都落在该在的物理像素上。
///
/// 选区 (0,0)-(20,10)、scale=2 → 输出 40×20 物理。测距从逻辑 (5,5) 到 (15,5)
/// → 物理 y=10 的一条水平线，x 从 10 到 30；两端刻度是竖直的，跨度 12pt→24px
/// （y 从 -2 到 22，被画布裁掉一部分，所以只验线中心附近）。
test "moon-shot 烧入：测距主线与刻度落在正确物理像素上" {
  let shot = fake_shot()
  let a = Annot::shape(Tool::Measure, 5.0, 5.0, 15.0, 5.0, 0x32ADE6, 2.0)
  let out = bake_png(shot, 40, 20, Rect::new(0.0, 0.0, 20.0, 10.0), 2.0, [a])
  assert_true(out.length() > 0)
  let c = decode_into(out, 40, 20)
  // 主线：物理 (20,10) 附近应是青色（容差放宽到 24：2x 下的抗锯齿）。
  assert_true(px_near(px(c, 20, 10), 0x32ADE6, 24))
  // 起点刻度：物理 x=10 处、y 偏离主线 4 像素的位置也是青色。
  assert_true(px_near(px(c, 10, 6), 0x32ADE6, 40))
  // 线外（y=2）没被染。
  assert_true(px_near(px(c, 20, 2), 0x102030, 2))
  @native-common.canvas_destroy(c)
}

///|
/// 角度烧入（`T450`）：两条射线 + 圆弧 + 读数都落进物理像素。
///
/// 选区 (0,0)-(20,10)、scale=2 → 输出 40×20。顶点逻辑 (5,5) → 物理 (10,10)，
/// 拖到逻辑 (15,10) 是 26.57°，参考射线水平向右 11.18pt → 物理 x 到 ~32。
/// 验证点：顶点正右方（弧/参考射线经过处）有紫像素、顶点正上方（θ 之外）
/// 保持原色、拖拽射线中点附近也有紫像素。读数文本不做像素断言（字形随字体
/// 变），它的存在由 `annot_wbtest` 的命令计数保证。
test "moon-shot 烧入：角度射线与圆弧落在物理像素上" {
  let shot = fake_shot()
  let a = Annot::shape(Tool::Angle, 5.0, 5.0, 15.0, 10.0, 0x8E7CF0, 2.0)
  let out = bake_png(shot, 40, 20, Rect::new(0.0, 0.0, 20.0, 10.0), 2.0, [a])
  assert_true(out.length() > 0)
  let c = decode_into(out, 40, 20)
  // 参考射线：顶点右方约 6 逻辑 pt → 物理 (22,10) 附近是紫色。
  assert_true(px_near(px(c, 22, 10), 0x8E7CF0, 40))
  // 拖拽射线中点：逻辑 (10,7.5) → 物理 (20,15) 附近是紫色。
  assert_true(px_near(px(c, 20, 15), 0x8E7CF0, 40))
  // 圆弧扫过 0..26.57°，取 13° 方向、半径 r=min(28,0.35*len)。len≈11.18，
  // 所以 r≈3.91 逻辑 pt → 物理约 7.8：物理 (10+7.8cos13°, 10-7.8sin13°)
  // ≈ (17.6, 8.2)，落在弧上。
  assert_true(px_near(px(c, 18, 8), 0x8E7CF0, 60))
  // 顶点正上方（角度之外，弧半径外）没被染。
  assert_true(px_near(px(c, 10, 2), 0x102030, 2))
  @native-common.canvas_destroy(c)
}

///|
/// 气泡烧入（`T451`）：白底云朵真的盖住了底图、描边与正文都在。
///
/// 选区 (0,0)-(40,20)、scale=1 → 1:1。气泡框逻辑 (3,2)-(37,18)，底图是
/// `fake_shot` 的 0x102030 深色。验证：框中心发白、框外仍是深色（云朵
/// 没有溢出去）。框的宽高都得 ≥ 2×鼓包半径（7），否则 `bubble_outline`
/// 明确返回空——那也一并在这里当负控制。
test "moon-shot 烧入：气泡白底盖住底图且不溢出" {
  let shot = fake_shot()
  let a = Annot::{
    ..Annot::shape(Tool::SpeechBubble, 3.0, 2.0, 37.0, 18.0, 0x2F3A4A, 2.0),
    text: "hi",
  }
  let out = bake_png(shot, 40, 20, Rect::new(0.0, 0.0, 40.0, 20.0), 1.0, [a])
  assert_true(out.length() > 0)
  let c = decode_into(out, 40, 20)
  // 框中心（正文锚点偏左，右侧同高是空的）是大面积白。
  assert_true(px_near(px(c, 32, 13), 0xFFFFFF, 20))
  // 框外（左上角）还是底图深色。
  assert_true(px_near(px(c, 1, 1), 0x102030, 2))
  @native-common.canvas_destroy(c)
}

///|
/// 一张 40×20 的**竖条纹**"假截图"：每 10 物理像素黑/白交替。
///
/// 专为马赛克挑的真值：块边长取 20 物理像素时，每个块正好横跨一黑一白两条，
/// 块平均 = 0x7F7F7F。若实现是"取块中心那个像素"（而不是块平均），结果会是
/// 纯黑或纯白——两者差 127，一眼就能断言出来，不用凑容差。
fn striped_shot() -> Bytes {
  let rows : Array[Array[Int32]] = []
  let mut y = 0
  while y < 20 {
    let row : Array[Int32] = []
    let mut x = 0
    while x < 40 {
      row.push(if x / 10 % 2 == 0 { 0x000000 } else { 0xFFFFFF })
      x = x + 1
    }
    rows.push(row)
    y = y + 1
  }
  png_rows(rows)
}

///|
/// 马赛克烧入：块色是**块内平均**，不是采样中心、也不是原样透出。
///
/// 咬三件事：①`read_region` 的 block 参数没传下去（块色就成了单像素色）；
/// ②块矩形错了半格（平均被一条纯色偏掉）；③马赛克整段没画（输出等于原图，
/// 黑白条纹还在）。真值用竖条纹造，是因为它让"平均"与"采样"差出 127 个
/// 灰阶，而不是差几个单位要靠容差兜。
test "moon-shot 烧入：马赛克按块平均而不是采样" {
  let shot = striped_shot()
  let region = Rect::new(0.0, 0.0, 20.0, 10.0)
  let mos = Annot::shape(Tool::Mosaic, 0.0, 0.0, 20.0, 10.0, 0, 10.0)
  let out = bake_png(shot, 40, 20, region, 2.0, [mos])
  assert_true(out.length() > 0)
  let c = decode_into(out, 40, 20)
  // 每块（20×20 物理）都该是 0x7F7F7F：整幅图都被马赛克盖住了。
  let mut y = 0
  while y < 20 {
    let mut x = 0
    while x < 40 {
      let p = px(c, x, y)
      assert_true(px_near(p, 0x7F7F7F, 2))
      x = x + 5
    }
    y = y + 5
  }
  @native-common.canvas_destroy(c)
}

///|
/// 马赛克只盖自己那块矩形：矩形外必须一个像素都不动。
///
/// 咬的是"块矩形越界"：块边长不整除时，最后一块很容易按 `block` 满格画出去，
/// 盖到相邻区域上——预览上是选区外多一条彩带，烧入后就是真的画进了输出图。
test "moon-shot 烧入：马赛克不越出标注矩形" {
  let shot = stripe_free_shot()
  let region = Rect::new(0.0, 0.0, 20.0, 10.0)
  // 只盖左半边（物理 0..20），块边长 12 物理（=6 逻辑）：右边那半块必须截断。
  let mos = Annot::shape(Tool::Mosaic, 0.0, 0.0, 10.0, 10.0, 0, 6.0)
  let out = bake_png(shot, 40, 20, region, 2.0, [mos])
  let c = decode_into(out, 40, 20)
  // 右半边（物理 x >= 20）保持原色 0x405060。
  let mut x = 22
  while x < 40 {
    assert_true(px_near(px(c, x, 10), 0x405060, 2))
    x = x + 2
  }
  @native-common.canvas_destroy(c)
}

///|
/// 画笔式马赛克烧入（`T458`）：只盖笔画扫过的格，格色仍是块内平均。
///
/// 同一张竖条纹底图：笔画只走左边一小段（物理 x 4..16、半径 4），网格块 24
/// 物理 → 只有第 0 列那块（x 0..23）被盖，右半边必须一个像素都不动。块内
/// 14 列黑 + 10 列白 → 期望 0x6A6A6A：写成"取中心像素"会得到纯黑，整段没画
/// 会留下条纹，三种结果两两差得开。
test "moon-shot 烧入：画笔式马赛克只盖笔画扫过的格" {
  let shot = striped_shot()
  let region = Rect::new(0.0, 0.0, 20.0, 10.0)
  // 逻辑 (2,5)-(8,5)，宽度 2 → 物理半径 4；块边长 24 物理（=12 逻辑 ×2）。
  let a = Annot::stroke(
    Tool::MosaicBrush,
    [(2.0, 5.0), (8.0, 5.0)],
    0x000000,
    2.0,
  )
  let out = bake_png(shot, 40, 20, region, 2.0, [a])
  assert_true(out.length() > 0)
  let c = decode_into(out, 40, 20)
  assert_true(px_near(px(c, 10, 10), 0x6A6A6A, 3))
  // 右半边没被碰：x=26 仍是黑条、x=30 仍是白条。
  assert_true(px_near(px(c, 26, 10), 0x000000, 2))
  assert_true(px_near(px(c, 30, 10), 0xFFFFFF, 2))
  @native-common.canvas_destroy(c)
}

///|
/// 单色假截图（马赛克"越界"用例用）：整幅 0x405060。
///
/// 单色是为了让"没被马赛克碰过"这件事可断言——被块平均盖过的地方是同一个
/// 颜色，只能靠**边界位置**判断有没有越界，所以这里要的是背景色稳定。
fn stripe_free_shot() -> Bytes {
  let rows : Array[Array[Int32]] = []
  let mut y = 0
  while y < 20 {
    rows.push(Array::make(40, 0x405060))
    y = y + 1
  }
  png_rows(rows)
}

///|
/// 序号烧入：圆心周围是圆的颜色，圆外不动。
///
/// 数字用系统字体（三端各有各的字），所以断言不碰字形：只在**远离字形**的
/// 半径上取样（0.65r 处，字宽的一半到不了那里），以及圆外取样。
test "moon-shot 烧入：序号画出实心圆且不越界" {
  let shot = stripe_free_shot()
  let region = Rect::new(0.0, 0.0, 20.0, 10.0)
  // 圆心逻辑 (10,5) → 物理 (20,10)，半径 12 逻辑 = 24 物理，比选区还大，
  // 所以先换成 r=4 逻辑（8 物理）的圆，保证整个圆在画布里。
  // 直接用结构体字面量而不是 `Annot::badge`：那里半径按位数定（12pt），
  // 比这块 20×10 的选区还大，整个圆会被画布裁掉。
  let small = Annot::{
    kind: Tool::Number,
    rgb: 0xFF3B30,
    width: 4.0,
    x0: 6.0,
    y0: 1.0,
    x1: 14.0,
    y1: 9.0,
    pts: [(10.0, 5.0)],
    label: 1,
    text: "",
    align: 0,
    bold: false,
    italic: false,
  }
  let out = bake_png(shot, 40, 20, region, 2.0, [small])
  assert_true(out.length() > 0)
  let c = decode_into(out, 40, 20)
  // 圆心左侧 0.65r（物理 20-5=15, y=10）在圆内、在字形外。
  assert_true(px_near(px(c, 15, 10), 0xFF3B30, 6))
  // 圆外（物理 (2,2)）仍是背景色。
  assert_true(px_near(px(c, 2, 2), 0x405060, 2))
  @native-common.canvas_destroy(c)
}

///|
/// 文字烧入：墨落在**落点右下方**，不是基线上。
///
/// 咬的是 `canvas_draw_text` 的 y 语义搞反：它用
/// `NSStringDrawingUsesLineFragmentOrigin`，y 是首行**顶边**。若当成基线传，
/// 整块字会跑到落点上方（在这个用例里直接被画布裁掉），框内只剩几个像素甚至
/// 一个都没有——而在预览里完全看不出来（`DrawList::text` 的 y 一直是顶边）。
///
/// 断言只数"非背景像素"，不咬字形：三端字体不同，字形长什么样不归这里管。
test "moon-shot 烧入：文字画在落点右下而不是基线上" {
  let shot = stripe_free_shot()
  let region = Rect::new(0.0, 0.0, 20.0, 10.0)
  // 落点 (2,1) 逻辑 → 物理 (4,2)；字号 8 逻辑 → 16 物理。
  let a = Annot::text("H", 2.0, 1.0, 8.0, 0xFFFFFF)
  let out = bake_png(shot, 40, 20, region, 2.0, [a])
  assert_true(out.length() > 0)
  let c = decode_into(out, 40, 20)
  let mut ink = 0
  let mut y = 2
  while y < 18 {
    let mut x = 4
    while x < 22 {
      if !px_near(px(c, x, y), 0x405060, 6) {
        ink = ink + 1
      }
      x = x + 1
    }
    y = y + 1
  }
  // 16px 的 "H" 至少几十个像素有墨；按基线传会掉到个位数（或 0）。
  assert_true(ink > 20)
  @native-common.canvas_destroy(c)
}
