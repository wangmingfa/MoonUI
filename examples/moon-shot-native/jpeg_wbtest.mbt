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
  let tmp : Array[Double] = Array::make(64, 0.0)
  let out : Array[Double] = Array::make(64, 0.0)
  jpeg_fdct_into(f, tmp, out)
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
test "moon-shot JPEG：四张 Huffman 表 bits 求和 = vals 长度" {
  // 真机录屏整帧 "huffman table decode error" 的根源之一：色度 AC 表抄漏了
  // 0x73 / 0x82 两个符号（vals 160 项 vs bits 求和 162），DHT 段自述 162
  // 个符号却只带 160 字节，解码器建表即越界。这里对四张表统一守长度一致。
  for
    h in [
      jpeg_huff_dc_luma, jpeg_huff_dc_chroma, jpeg_huff_ac_luma, jpeg_huff_ac_chroma,
    ] {
    let mut sum = 0
    for b in h.bits {
      sum = sum + b
    }
    assert_eq(sum, h.vals.length())
  }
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

///|
test "moon-shot JPEG：ZRL/EOB 按符号值查表 + 长零游程回归" {
  // 标准码字真值（Annex K）：EOB 亮度 = "1010"、ZRL 亮度 = "11111111001"。
  // 修复前 ZRL 被当 vals 下标用（ac_codes[0xF0]，表长 162 → 越界 panic），
  // EOB 取到的是 vals[0]（符号 0x01）的码字——静默写坏码流。
  let lut = jpeg_ac_lut(jpeg_huff_ac_luma, jpeg_codes(jpeg_huff_ac_luma))
  assert_eq(lut[0x00], (0b1010, 4))
  assert_eq(lut[0xF0], (0b11111111001, 11))
  // 色度表 EOB 首码 "00"。
  let lutc = jpeg_ac_lut(jpeg_huff_ac_chroma, jpeg_codes(jpeg_huff_ac_chroma))
  assert_eq(lutc[0x00], (0, 2))
  // 长零游程回归：系数除 zigzag 末位外全零 → 62 连零（3 次 ZRL）+ 尾系数
  //（符号 0xE4）。修复前在第一个 ZRL 处越界 panic。
  let bits = JpegBits::{ acc: 0, used: 0, out: [], }
  let coeffs : Array[Double] = Array::make(64, 0.0)
  coeffs[63] = 500.0
  let zz : Array[Int32] = Array::make(64, 0)
  let pred = jpeg_block(
    bits,
    jpeg_qrecip(jpeg_qtable(75, true)),
    jpeg_zigzag(),
    jpeg_codes(jpeg_huff_dc_luma),
    jpeg_ac_lut(jpeg_huff_ac_luma, jpeg_codes(jpeg_huff_ac_luma)),
    coeffs,
    zz,
    0,
  )
  assert_eq(pred, 0)
  assert_true(bits.out.length() > 0)
}

///|
test "moon-shot JPEG：AC 符号直查表覆盖标准表全部符号" {
  // 编码热路径用 256 项直查表替代逐符号线性扫描。逐项核对"表里有码"的
  // 符号确实映射到非零长度码（表建漏会让该符号写成 0 位 → 解码器失步）。
  for h in [jpeg_huff_ac_luma, jpeg_huff_ac_chroma] {
    let lut = jpeg_ac_lut(h, jpeg_codes(h))
    let mut k = 0
    while k < h.vals.length() {
      let (_, len) = lut[h.vals[k].to_int()]
      assert_true(len > 0)
      k = k + 1
    }
  }
}

///|
test "moon-shot JPEG：位流跨 put 的字节序、0xFF 填充与 flush 衲位" {
  let ba3 : Byte = 0xA3
  let bff : Byte = 0xFF
  let bbf : Byte = 0xBF
  let bits = JpegBits::{ acc: 0, used: 0, out: [], }
  bits.put(0b1010, 4)
  bits.put(0b0011, 4)
  // 两个 4 位码拼一字节：10100011 = 0xA3。
  assert_eq(bits.out.length(), 1)
  assert_eq(bits.out[0], ba3)
  // 跨 put 的半字节拼接 + 0xFF 后垫 0x00。
  bits.put(0xFF, 8)
  assert_eq(bits.out.length(), 3)
  assert_eq(bits.out[1], bff)
  let b00 : Byte = 0
  assert_eq(bits.out[2], b00)
  // 残余 3 位经 flush 衲位（低位垫 1）：101 + 11111 = 10111111 = 0xBF。
  bits.put(0b101, 3)
  bits.flush()
  assert_eq(bits.out.length(), 4)
  assert_eq(bits.out[3], bbf)
}
