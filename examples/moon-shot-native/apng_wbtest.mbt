///|
/// APNG 封装的判据（`T445`）：结构 + 帧数 + 坏输入。
///
/// 与 GIF 的判据同一个思路——不问"编出来的字节长什么样"，而是问三件事：
/// 每个分块的 CRC 对不对得上、`acTL` 报的帧数是不是我塞进去的帧数、
/// 帧数与格式不一致时是不是干净地返回空包。真解码取证另有一条：
/// `ffprobe` 认得出帧数与尺寸、`ffmpeg` 能逐帧解（见 `TODO.md` 的 `T445` 条目）。

///|
/// 按分块结构走一遍，核对每个分块的 CRC 并把类型收集出来。
/// 返回类型名列表；遇到结构破损返回空数组。
fn apng_chunk_types(apng : Bytes) -> Array[String] {
  let out : Array[String] = []
  if apng.length() < 8 {
    return out
  }
  let mut off = 8
  while off + 12 <= apng.length() {
    let len = apng_be32(apng, off).to_int()
    if len < 0 || off + 12 + len > apng.length() {
      return []
    }
    let typ : Array[Byte] = [
      apng[off + 4],
      apng[off + 5],
      apng[off + 6],
      apng[off + 7],
    ]
    // CRC 覆盖类型 + 数据。
    let crc_src : Array[Byte] = []
    let mut k = 0
    while k < 4 {
      crc_src.push(typ[k])
      k = k + 1
    }
    let mut d = 0
    while d < len {
      crc_src.push(apng[off + 8 + d])
      d = d + 1
    }
    let want = apng_crc32(Bytes::from_array(crc_src)).to_int()
    let got = apng_be32(apng, off + 8 + len).to_int()
    if want != got {
      return []
    }
    let name = if typ[0].to_int() == 0x49 && typ[1].to_int() == 0x48 {
      "IHDR"
    } else if typ[0].to_int() == 0x61 && typ[1].to_int() == 0x63 {
      "acTL"
    } else if typ[0].to_int() == 0x66 && typ[3].to_int() == 0x4C {
      "fcTL"
    } else if typ[0].to_int() == 0x66 && typ[1].to_int() == 0x64 {
      "fdAT"
    } else if typ[0].to_int() == 0x49 && typ[1].to_int() == 0x44 {
      "IDAT"
    } else if typ[0].to_int() == 0x49 && typ[1].to_int() == 0x45 {
      "IEND"
    } else {
      "?other"
    }
    out.push(name)
    off = off + 12 + len
  }
  out
}

///|
/// 用 `png_rows` 造一张纯色帧（`png_rows` 在 `bake_wbtest.mbt` 里，产出
/// 带 alpha 的 RGBA PNG——正好是 `apng_split_png` 接受的那类）。
fn apng_test_frame(color : Int32) -> Bytes {
  let rows : Array[Array[Int32]] = []
  let mut y = 0
  while y < 4 {
    let mut x = 0
    let row : Array[Int32] = []
    while x < 5 {
      row.push(color)
      x = x + 1
    }
    rows.push(row)
    y = y + 1
  }
  png_rows(rows)
}

///|
test "moon-shot APNG：CRC 与外部真值一致（PNG 的 IEND 是 0xAE426082）" {
  // 这条是**独立真值**：任何自比对（编码器算 CRC、测试也用同一个函数核对）
  // 都发现不了"少了末位取反"——第一版就是这样，sips 直接说文件无效。
  assert_eq(apng_crc32(b"IEND").to_int(), 0xAE426082)
  assert_eq(apng_crc32(b"IDAT").to_int(), 0x35AF061E)
}

///|
test "moon-shot APNG：三帧封装结构、CRC、帧数、序号都对" {
  let f0 = apng_test_frame(0x102030)
  let f1 = apng_test_frame(0x405060)
  let f2 = apng_test_frame(0x708090)
  let apng = apng_encode([f0, f1, f2], 10)
  assert_true(apng.length() > 0)
  // 文件签名。
  assert_eq(apng[0].to_int(), 0x89)
  assert_eq(apng[1].to_int(), 0x50)
  assert_eq(apng[2].to_int(), 0x4E)
  assert_eq(apng[3].to_int(), 0x47)
  assert_eq(apng_frame_count(apng), 3)
  // 块序列：IHDR, acTL, fcTL, IDAT, (fcTL, fdAT)×2, IEND。
  let types = apng_chunk_types(apng)
  // 任何一个 CRC 不符都会让 `apng_chunk_types` 返回空数组。
  assert_eq(types.length(), 9)
  assert_eq(types[0], "IHDR")
  assert_eq(types[1], "acTL")
  assert_eq(types[2], "fcTL")
  assert_eq(types[3], "IDAT")
  assert_eq(types[4], "fcTL")
  assert_eq(types[5], "fdAT")
  assert_eq(types[6], "fcTL")
  assert_eq(types[7], "fdAT")
  assert_eq(types[8], "IEND")
  // 序号：fcTL(0) 在 IDAT 前，fcTL(1)+fdAT(2) 是第二帧，fcTL(3)+fdAT(4) 是第三帧。
  // 走到第 4 个块（fcTL 的第一个）时读它数据区的头 4 字节。
  let mut off = 8
  let seqs : Array[Int32] = []
  while off + 12 <= apng.length() {
    let len = apng_be32(apng, off).to_int()
    let t0 = apng[off + 4].to_int()
    let t1 = apng[off + 5].to_int()
    let t2 = apng[off + 6].to_int()
    // fcTL 与 fdAT 的第一个 u32 都是序号。
    // fcTL = "fcTL"（尾字节 0x4C），fdAT = "fdAT"（第三字节 0x41）。
    let is_fctl = t0 == 0x66 && t1 == 0x63 && t2 == 0x54
    let is_fdat = t0 == 0x66 && t1 == 0x64 && apng[off + 6].to_int() == 0x41
    if is_fctl || is_fdat {
      seqs.push(apng_be32(apng, off + 8).to_int())
    }
    off = off + 12 + len
  }
  assert_eq(seqs.length(), 5)
  let mut i = 0
  while i < seqs.length() {
    assert_eq(seqs[i], i)
    i = i + 1
  }
}

///|
test "moon-shot APNG：单帧也合法（acTL 说 1 帧、没有 fdAT）" {
  let apng = apng_encode([apng_test_frame(0x223344)], 10)
  assert_true(apng.length() > 0)
  assert_eq(apng_frame_count(apng), 1)
  let types = apng_chunk_types(apng)
  assert_eq(types.length(), 5)
  assert_eq(types[0], "IHDR")
  assert_eq(types[1], "acTL")
  assert_eq(types[2], "fcTL")
  assert_eq(types[3], "IDAT")
  assert_eq(types[4], "IEND")
}

///|
test "moon-shot APNG：坏输入与不一致帧返回空包，不炸" {
  let good = apng_test_frame(0x111111)
  assert_eq(apng_encode([], 10).length(), 0)
  assert_eq(apng_encode([b""], 10).length(), 0)
  assert_eq(apng_encode([b"not a png"], 10).length(), 0)
  // 尺寸不同的帧：拒绝，不拼出半张错的动画。
  let big : Array[Array[Int32]] = []
  let mut y = 0
  while y < 8 {
    let row : Array[Int32] = []
    let mut x = 0
    while x < 5 {
      row.push(0x999999)
      x = x + 1
    }
    big.push(row)
    y = y + 1
  }
  assert_eq(apng_encode([good, png_rows(big)], 10).length(), 0)
  // 不是 APNG 的字节流：帧数读成 0。
  assert_eq(apng_frame_count(b""), 0)
  assert_eq(apng_frame_count(good), 0)
  // 截断的 APNG：帧数读不出来，但也不能崩。
  let apng = apng_encode([good, good], 10)
  // 截掉得早连 acTL 都没读到 → 0；`acTL` 在文件前部，截一半仍读得到帧数，
  // 所以这里只验"太短"这一档。
  assert_eq(apng_frame_count(apng[:8].to_owned()), 0)
  assert_eq(apng_frame_count(apng[:19].to_owned()), 0)
}

///|
test "moon-shot APNG：裸 RGBA 封成 PNG（stored deflate），解回来逐像素对得上" {
  // 5×3 的图，颜色由坐标唯一决定（避免大片同色让"贴错位置"也看不出来）。
  let w = 5
  let h = 3
  let rgba : Array[Byte] = []
  let mut y = 0
  while y < h {
    let mut x = 0
    while x < w {
      rgba.push((x * 40 + 5).to_byte())
      rgba.push((y * 60 + 7).to_byte())
      // alpha 必须 255：`canvas_read_region` 把"整块 alpha 全 0"当失败。
      rgba.push(((x + y) * 20).to_byte())
      rgba.push(255)
      x = x + 1
    }
    y = y + 1
  }
  let png = apng_rgba_png(w, h, Bytes::from_array(rgba))
  assert_true(png.length() > 0)
  assert_eq(png_w(png), w)
  assert_eq(png_h(png), h)
  let c = decode_into(png, w, h)
  let mut k = 0
  while k < w * h {
    let expect : Int32 = (rgba[k * 4].to_int() << 16) |
      (rgba[k * 4 + 1].to_int() << 8) |
      rgba[k * 4 + 2].to_int()
    assert_true(px_near(px(c, k % w, k / w), expect, 1))
    k = k + 1
  }
  @native-common.canvas_destroy(c)
  // 坏输入。
  assert_eq(apng_rgba_png(0, 0, b"").length(), 0)
  assert_eq(apng_rgba_png(2, 2, b"1234").length(), 0)
}
