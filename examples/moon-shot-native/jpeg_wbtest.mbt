/// JPEG 编码器的判据：结构（标记段齐全、尺寸正确）+ 纯计算（FDCT 常数块的
/// 解析真值、幅值类别、规范化码字）。真解码器取证（djpeg / ffmpeg 解出与
/// 源像素比对）走 `mp4_wbtest` 同一条真机链，见 `TODO.md` T464 条目。

///|
test "moon-shot JPEG：FDCT 常数块 → 只剩 DC，F00 = 8c" {
  let f : Array[Double] = Array::make(64, 0.0)
  let mut i = 0
  while i < 64 {
    f[i] = 12.0
    i = i + 1
  }
  let out = jpeg_fdct(f)
  // 电平已减 128 的常数块：F(0,0) = 8c，全部 AC = 0（浮点容差）。
  assert_true((out[0] - 96.0).abs() < 0.001)
  i = 1
  while i < 64 {
    assert_true(out[i].abs() < 0.001)
    i = i + 1
  }
}

///|
test "moon-shot JPEG：幅值类别与规范化码字" {
  assert_eq(jpeg_cat(0), 0)
  assert_eq(jpeg_cat(1), 1)
  assert_eq(jpeg_cat(-1), 1)
  assert_eq(jpeg_cat(255), 8)
  assert_eq(jpeg_cat(-128), 8)
  // 规范化码字：同长度内连续自增，换长左移一位。DC 亮度表 bits=[0,1,5,…]：
  // 长度 1 没有码，长度 2 从 0 起只有 1 个（标准表里 0 → "00"）。
  let codes = jpeg_codes(jpeg_huff_dc_luma)
  assert_eq(codes[0], (0, 2))
  assert_eq(codes[1], (2, 3))
  assert_eq(codes[2], (3, 3))
}

///|
test "moon-shot JPEG：编码结构——SOI/EOI、SOF0 尺寸、四张 DHT" {
  let bff : Byte = 0xFF
  let bd8 : Byte = 0xD8
  let bd9 : Byte = 0xD9
  // 8×8 纯灰图：最小可编码尺寸。
  let rgba : Array[Byte] = []
  let mut i = 0
  let b200 : Byte = 200
  while i < 8 * 8 * 4 {
    rgba.push(b200)
    i = i + 1
  }
  let jpg = jpeg_encode_rgba(8, 8, Bytes::from_array(rgba))
  // SOI 开头、EOI 结尾。
  assert_eq(jpg[0], bff)
  assert_eq(jpg[1], bd8)
  assert_eq(jpg[jpg.length() - 2], bff)
  assert_eq(jpg[jpg.length() - 1], bd9)
  // 扫标记段：数 DHT（4 张）并从 SOF0 里读回尺寸。
  let mut dht_n = 0
  let mut sof_w = 0
  let mut sof_h = 0
  let mut p = 2
  while p + 1 < jpg.length() - 2 {
    assert_eq(jpg[p], bff)
    let marker = jpg[p + 1].to_int()
    if marker == 0xD8 || marker == 0xD9 {
      break
    }
    let seg_len = jpg[p + 2].to_int() * 256 + jpg[p + 3].to_int()
    if marker == 0xC0 {
      sof_h = jpg[p + 5].to_int() * 256 + jpg[p + 6].to_int()
      sof_w = jpg[p + 7].to_int() * 256 + jpg[p + 8].to_int()
    }
    if marker == 0xC4 {
      dht_n = dht_n + 1
    }
    // 熵编码段（SOS 之后）没有段长结构，走到 SOS 就停。
    if marker == 0xDA {
      break
    }
    p = p + 2 + seg_len
  }
  assert_eq(dht_n, 4)
  assert_eq(sof_w, 8)
  assert_eq(sof_h, 8)
}

///|
test "moon-shot JPEG：坏输入返回空包" {
  assert_true(jpeg_encode_rgba(8, 8, b"").length() == 0)
  let short : Array[Byte] = []
  let mut i = 0
  while i < 8 * 8 * 4 - 1 {
    short.push(0)
    i = i + 1
  }
  assert_true(jpeg_encode_rgba(8, 8, Bytes::from_array(short)).length() == 0)
  assert_true(jpeg_encode_rgba(0, 8, b"").length() == 0)
}
