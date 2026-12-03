/// 基线 JPEG 编码器（`T464` MP4 录屏用）：紧打包 RGBA → JPEG 码流。
///
/// 为什么自己写：框架的像素出口只有 `canvas_read_region`（RGBA），没有 JPEG
/// ABI；mooncakes 上也没有现成的 JPEG 编码包。基线 JPEG（DCT + 量化 +
/// 标准 Huffman 表）是纯 MoonBit 能稳稳扛起来的量级，与 `gif.mbt` 的 LZW、
/// `apng.mbt` 的 CRC 同一条"编码器自己写、真解码器取证"的路。
///
/// 口径：**4:4:4**（不做色度下采样，截图文字边缘保得住）、固定质量
/// `JPEG_QUALITY`、标准 Annex K 表。容器封装在 `mp4.mbt`——MP4 里挂
/// `jpeg`（Motion JPEG）样本项，H.264 编码器超出纯 MoonBit 范围（与
/// WebP/VP8 同一条边界），真机取证走 ffprobe。

///|
/// 固定编码质量（1..100，JPEG 惯例口径）。
pub const JPEG_QUALITY : Int32 = 75

///|
/// 8×8 zigzag 扫描序：k → 自然行主序里的下标。
fn jpeg_zigzag() -> Array[Int32] {
  [
    0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48,
    41, 34, 27, 20, 13, 6, 7, 14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22,
    15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55,
    62, 63,
  ]
}

///|
/// 标准 Annex K 量化表（自然行主序）。`luma` = 亮度表，否则色度表。
fn jpeg_qtable_std(luma : Bool) -> Array[Int32] {
  if luma {
    [
      16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16,
      24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62, 18, 22, 37, 56, 68, 109,
      103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101,
      72, 92, 95, 98, 112, 100, 103, 99,
    ]
  } else {
    [
      17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, 24, 26, 56,
      99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
      99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
      99, 99, 99, 99, 99, 99, 99,
    ]
  }
}

///|
/// 按质量缩放量化表（JPEG 惯例公式，逐项夹进 1..255）。
fn jpeg_qtable(quality : Int32, luma : Bool) -> Array[Int32] {
  let q = if quality < 1 { 1 } else if quality > 100 { 100 } else { quality }
  let scale = if q < 50 { 5000 / q } else { 200 - 2 * q }
  let base = jpeg_qtable_std(luma)
  let out : Array[Int32] = []
  let mut i = 0
  while i < 64 {
    let v = (base[i] * scale + 50) / 100
    out.push(if v < 1 { 1 } else if v > 255 { 255 } else { v })
    i = i + 1
  }
  out
}

///|
/// 8×8 DCT 余弦预表（`u*8+x`，模块加载时算一次）。原实现每个块重算 64 次
/// `@math.cos` 并分配 8 行数组——全屏一帧几十万块时这是主要开销之一。
let jpeg_cos_tab : Array[Double] = jpeg_make_cos_tab()

///|
fn jpeg_make_cos_tab() -> Array[Double] {
  let t : Array[Double] = []
  let mut u = 0
  while u < 8 {
    let mut x = 0
    while x < 8 {
      let angle = (2.0 * x.to_double() + 1.0) * u.to_double() * @math.PI / 16.0
      t.push(@math.cos(angle))
      x = x + 1
    }
    u = u + 1
  }
  t
}

///|
fn jpeg_cu(v : Int32) -> Double {
  if v == 0 {
    0.7071067811865475
  } else {
    1.0
  }
}

///|
/// 8×8 前向 DCT（可分离两趟：行一遍、列一遍），输入 64 个电平已减 128 的
/// 系数，输出 64 个 Double（自然序）到调用方给的缓冲。编码整帧时每块新建
/// 两个 64 元素数组会被 GC 拖垮，热路径一律复用缓冲。
fn jpeg_fdct_into(
  f : Array[Double],
  tmp : Array[Double],
  out : Array[Double],
) -> Unit {
  // 行变换：tmp[y*8+u]。
  let mut y = 0
  let mut u = 0
  while y < 8 {
    u = 0
    while u < 8 {
      let mut s = 0.0
      let mut x = 0
      while x < 8 {
        s = s + f[y * 8 + x] * jpeg_cos_tab[u * 8 + x]
        x = x + 1
      }
      tmp[y * 8 + u] = 0.5 * jpeg_cu(u) * s
      u = u + 1
    }
    y = y + 1
  }
  // 列变换：out[v*8+u]。
  u = 0
  while u < 8 {
    let mut v = 0
    while v < 8 {
      let mut s = 0.0
      let mut yy = 0
      while yy < 8 {
        s = s + tmp[yy * 8 + u] * jpeg_cos_tab[v * 8 + yy]
        yy = yy + 1
      }
      out[v * 8 + u] = 0.5 * jpeg_cu(v) * s
      v = v + 1
    }
    u = u + 1
  }
}

///|
/// 一张标准 Huffman 表（Annex K）：`bits[16]` + 值表。编码端用规范化码字
/// （同长度从 0 起按序自增、长度进位左移）。
struct JpegHuff {
  bits : Array[Int32]
  vals : Array[Int32]
}

///|
let jpeg_huff_dc_luma : JpegHuff = JpegHuff::{
  bits: [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0],
  vals: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
}

///|
let jpeg_huff_dc_chroma : JpegHuff = JpegHuff::{
  bits: [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0],
  vals: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
}

///|
let jpeg_huff_ac_luma : JpegHuff = JpegHuff::{
  bits: [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7D],
  vals: [
    0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13,
    0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xA1, 0x08, 0x23, 0x42,
    0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0, 0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0A,
    0x16, 0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x34, 0x35,
    0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4A,
    0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67,
    0x68, 0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x83, 0x84,
    0x85, 0x86, 0x87, 0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98,
    0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3,
    0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5, 0xC6, 0xC7,
    0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, 0xE1,
    0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF1, 0xF2, 0xF3, 0xF4,
    0xF5, 0xF6, 0xF7, 0xF8, 0xF9, 0xFA,
  ],
}

///|
let jpeg_huff_ac_chroma : JpegHuff = JpegHuff::{
  bits: [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77],
  vals: [
    0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51,
    0x07, 0x61, 0x71, 0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xA1, 0xB1,
    0xC1, 0x09, 0x23, 0x33, 0x52, 0xF0, 0x15, 0x62, 0x72, 0xD1, 0x0A, 0x16, 0x24,
    0x34, 0xE1, 0x25, 0xF1, 0x17, 0x18, 0x19, 0x1A, 0x26, 0x27, 0x28, 0x29, 0x2A,
    0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49,
    0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63, 0x64, 0x65, 0x66,
    0x67, 0x68, 0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x82,
    0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96,
    0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7, 0xA8, 0xA9, 0xAA,
    0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5,
    0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9,
    0xDA, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF2, 0xF3, 0xF4,
    0xF5, 0xF6, 0xF7, 0xF8, 0xF9, 0xFA,
  ],
}

///|
/// 位写入器：MSB 先出，0xFF 后垫 0x00（JPEG 字节填充纪律）。
struct JpegBits {
  mut acc : Int32
  mut used : Int32
  out : Array[Byte]
}

///|
/// 每发射一个字节后把 acc 掩到只剩 `used` 个有效低位——acc 是 Int32 累加器，
/// 已发射的旧字节若不清掉，后续移位会把它们重新带回输出（真机录屏整条
/// 码流 "huffman table decode error" 的根源，2026-12-03）。
fn JpegBits::emit_byte(self : JpegBits) -> Unit {
  let b = (self.acc >> (self.used - 8)) & 0xFF
  self.out.push(b.to_byte())
  if b == 0xFF {
    self.out.push(0)
  }
  self.used = self.used - 8
  self.acc = self.acc & ((1 << self.used) - 1)
}

///|
fn JpegBits::put(self : JpegBits, code : Int32, len : Int32) -> Unit {
  self.acc = (self.acc << len) | (code & ((1 << len) - 1))
  self.used = self.used + len
  while self.used >= 8 {
    self.emit_byte()
  }
}

///|
fn JpegBits::flush(self : JpegBits) -> Unit {
  if self.used > 0 {
    let pad = 8 - self.used
    self.acc = (self.acc << pad) | ((1 << pad) - 1)
    self.used = self.used + pad
    // 衲齐后按字节出（不会再碰 8 的倍数，直接复用 put 的循环）。
    while self.used >= 8 {
      self.emit_byte()
    }
  }
}

///|
/// 大端 16 位入段。
fn jpeg_u16(out : Array[Byte], v : Int32) -> Unit {
  out.push(((v >> 8) & 0xFF).to_byte())
  out.push((v & 0xFF).to_byte())
}

///|
/// 一个段的完整封装：0xFF + 标记 + 长度 + 载荷（长度含自身两字节）。
fn jpeg_segment(
  out : Array[Byte],
  marker : Int32,
  payload : Array[Byte],
) -> Unit {
  out.push(0xFF)
  out.push(marker.to_byte())
  jpeg_u16(out, payload.length() + 2)
  for b in payload {
    out.push(b)
  }
}

///|
/// 幅值类别：0 → 0；非零 → 二进制位数。DC 差值与 AC 的 size 字段同一口径。
fn jpeg_cat(v : Int32) -> Int32 {
  let mut a = if v < 0 { -v } else { v }
  let mut n = 0
  while a > 0 {
    a = a >> 1
    n = n + 1
  }
  n
}

///|
/// 规范化码表：从 bits 表推出 `(code,len)` 数组（下标对齐 vals）。
fn jpeg_codes(h : JpegHuff) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let mut code = 0
  let mut len = 1
  while len <= 16 {
    let n = h.bits[len - 1]
    let mut i = 0
    while i < n {
      out.push((code, len))
      code = code + 1
      i = i + 1
    }
    code = code << 1
    len = len + 1
  }
  out
}

///|
/// 量化表 → 倒数表。量化从"每个系数一次除法"改成"乘倒数"，全屏一帧省下
/// 上千万次除法（IEEE Double 除法比乘法贵一个量级）。
fn jpeg_qrecip(q : Array[Int32]) -> Array[Double] {
  let out : Array[Double] = []
  let mut i = 0
  while i < 64 {
    out.push(1.0 / q[i].to_double())
    i = i + 1
  }
  out
}

///|
/// AC 符号（0x00..0xFF）→ 码字的 256 项直查表。原实现每个非零系数都要
/// 线性扫 `vals`（最多 162 项）找符号，整帧是平方级开销——这是编码慢的
/// 头号原因，换 O(1) 直查。
fn jpeg_ac_lut(
  h : JpegHuff,
  codes : Array[(Int32, Int32)],
) -> Array[(Int32, Int32)] {
  let lut : Array[(Int32, Int32)] = Array::make(256, (0, 0))
  let mut k = 0
  while k < h.vals.length() && k < codes.length() {
    let sym = h.vals[k].to_int()
    if sym >= 0 && sym < 256 {
      lut[sym] = codes[k]
    }
    k = k + 1
  }
  lut
}

///|
/// 编码一个 8×8 块（自然序系数已量化、zigzag 后），`pred0` 进 DC 预测。
/// `qinv` 是量化倒数表，`ac_lut` 是 AC 符号直查表，`zz` 是复用的 zigzag
/// 缓冲——三者都由编码器按帧预建/复用，块内不再分配。
fn jpeg_block(
  bits : JpegBits,
  qinv : Array[Double],
  zig : Array[Int32],
  dc_codes : Array[(Int32, Int32)],
  ac_lut : Array[(Int32, Int32)],
  coeffs : Array[Double],
  zz : Array[Int32],
  pred0 : Int32,
) -> Int32 {
  let mut pred = pred0
  // 量化 + zigzag：四舍五入（负数按 ±0.5 对称取整，直接 to_int 是向零截断，
  // 高频系数会系统性偏向 0）。
  let mut i = 0
  while i < 64 {
    let at = zig[i]
    let v = coeffs[at] * qinv[at]
    let r = if v >= 0.0 { v + 0.5 } else { v - 0.5 }
    zz[i] = r.to_int()
    i = i + 1
  }
  // DC：差值 → 类别 + 补位。
  let diff = zz[0] - pred
  pred = zz[0]
  let nbits = jpeg_cat(diff)
  let (dc_code, dc_len) = dc_codes[nbits]
  bits.put(dc_code, dc_len)
  if nbits > 0 {
    let v = if diff < 0 { diff + (1 << nbits) - 1 } else { diff }
    bits.put(v, nbits)
  }
  // AC：游程 + EOB + ZRL，码字全部走 `ac_lut` 直查（0xF0 / 0x00 是符号值）。
  let mut run = 0
  i = 1
  while i < 64 {
    let v = zz[i]
    if v == 0 {
      run = run + 1
      i = i + 1
    } else {
      while run >= 16 {
        let (zc, zl) = ac_lut[0xF0]
        bits.put(zc, zl)
        run = run - 16
      }
      let nb = jpeg_cat(v)
      let (c, l) = ac_lut[(run << 4) | nb]
      bits.put(c, l)
      let vbits = if v < 0 { v + (1 << nb) - 1 } else { v }
      bits.put(vbits, nb)
      run = 0
      i = i + 1
    }
  }
  if run > 0 {
    let (ec, el) = ac_lut[0x00]
    bits.put(ec, el)
  }
  pred
}

///|
/// 紧打包 RGBA → 基线 JPEG（4:4:4）。坏输入（空包 / 尺寸不符）返回空包。
pub fn jpeg_encode_rgba(w : Int32, h : Int32, rgba : Bytes) -> Bytes {
  if w <= 0 || h <= 0 || rgba.length() < w * h * 4 {
    return b""
  }
  let qy = jpeg_qtable(JPEG_QUALITY, true)
  let qc = jpeg_qtable(JPEG_QUALITY, false)
  let zig = jpeg_zigzag()
  let out : Array[Byte] = []
  // SOI
  out.push(0xFF)
  out.push(0xD8)
  // APP0 JFIF
  let app0 : Array[Byte] = [
    0x4A, 0x46, 0x49, 0x46, 0x00, 1, 1, 0, 0, 1, 0, 1, 0, 0,
  ]
  jpeg_segment(out, 0xE0, app0)
  // DQT ×2（表按 zigzag 序写入）。
  let qy_bytes : Array[Byte] = []
  let qc_bytes : Array[Byte] = []
  let mut i = 0
  while i < 64 {
    qy_bytes.push(qy[zig[i]].to_byte())
    qc_bytes.push(qc[zig[i]].to_byte())
    i = i + 1
  }
  let dqt_y : Array[Byte] = [0]
  for b in qy_bytes {
    dqt_y.push(b)
  }
  jpeg_segment(out, 0xDB, dqt_y)
  let dqt_c : Array[Byte] = [1]
  for b in qc_bytes {
    dqt_c.push(b)
  }
  jpeg_segment(out, 0xDB, dqt_c)
  // SOF0：3 分量，各 0x11（4:4:4）。
  let sof : Array[Byte] = [
    8,
    (h >> 8).to_byte(),
    (h & 0xFF).to_byte(),
    (w >> 8).to_byte(),
    (w & 0xFF).to_byte(),
    3,
    1,
    0x11,
    0,
    2,
    0x11,
    1,
    3,
    0x11,
    1,
  ]
  jpeg_segment(out, 0xC0, sof)
  // DHT ×4：DC/AC × 亮度/色度。
  let dht = fn(id : Int32, tbl : JpegHuff) -> Unit {
    let p : Array[Byte] = [(id + 0).to_byte()]
    for b in tbl.bits {
      p.push(b.to_byte())
    }
    for v in tbl.vals {
      p.push(v.to_byte())
    }
    jpeg_segment(out, 0xC4, p)
  }
  dht(0x00, jpeg_huff_dc_luma)
  dht(0x10, jpeg_huff_ac_luma)
  dht(0x01, jpeg_huff_dc_chroma)
  dht(0x11, jpeg_huff_ac_chroma)
  // SOS：分量 1..3 → DC/AC 表 0/0、1/1，末字节光谱顺序。
  jpeg_segment(out, 0xDA, [3, 1, 0x00, 2, 0x11, 3, 0x11, 0, 63, 0])
  // 熵编码：逐 8×8 块，Y/Cb/Cr 三分量各自 DC 预测。码字直查表、量化倒数、
  // DCT 中间缓冲与 zigzag 缓冲全部按帧预建一次，块内零分配。
  let bits = JpegBits::{ acc: 0, used: 0, out, }
  let dc_l = jpeg_codes(jpeg_huff_dc_luma)
  let dc_c = jpeg_codes(jpeg_huff_dc_chroma)
  let ac_l = jpeg_ac_lut(jpeg_huff_ac_luma, jpeg_codes(jpeg_huff_ac_luma))
  let ac_c = jpeg_ac_lut(jpeg_huff_ac_chroma, jpeg_codes(jpeg_huff_ac_chroma))
  let qiy = jpeg_qrecip(qy)
  let qic = jpeg_qrecip(qc)
  let blk_y : Array[Double] = Array::make(64, 0.0)
  let blk_cb : Array[Double] = Array::make(64, 0.0)
  let blk_cr : Array[Double] = Array::make(64, 0.0)
  let tmp : Array[Double] = Array::make(64, 0.0)
  let dct : Array[Double] = Array::make(64, 0.0)
  let zz : Array[Int32] = Array::make(64, 0)
  let mut pred_y = 0
  let mut pred_cb = 0
  let mut pred_cr = 0
  let mut by = 0
  while by < h {
    let mut bx = 0
    while bx < w {
      // 一个块的像素：RGB → Y/Cb/Cr（电平已减 128）。贴边块用最后一格补齐。
      let mut vy = 0
      while vy < 8 {
        let mut vx = 0
        while vx < 8 {
          let sx = if bx + vx < w { bx + vx } else { w - 1 }
          let sy = if by + vy < h { by + vy } else { h - 1 }
          let o = (sy * w + sx) * 4
          let r = rgba[o].to_int()
          let g = rgba[o + 1].to_int()
          let bch = rgba[o + 2].to_int()
          // 定点 16 位整数（libjpeg 同系数）：原实现逐像素三次浮点转码，
          // 全屏一帧 800 多万像素时是除 DCT 外的主要开销。
          blk_y[vy * 8 + vx] = ((19595 * r + 38470 * g + 7471 * bch + 32768) >>
            16).to_double() -
            128.0
          blk_cb[vy * 8 + vx] = ((-11059 * r - 21709 * g + 32768 * bch + 32768) >>
          16).to_double()
          blk_cr[vy * 8 + vx] = ((32768 * r - 27439 * g - 5329 * bch + 32768) >>
          16).to_double()
          vx = vx + 1
        }
        vy = vy + 1
      }
      jpeg_fdct_into(blk_y, tmp, dct)
      pred_y = jpeg_block(bits, qiy, zig, dc_l, ac_l, dct, zz, pred_y)
      jpeg_fdct_into(blk_cb, tmp, dct)
      pred_cb = jpeg_block(bits, qic, zig, dc_c, ac_c, dct, zz, pred_cb)
      jpeg_fdct_into(blk_cr, tmp, dct)
      pred_cr = jpeg_block(bits, qic, zig, dc_c, ac_c, dct, zz, pred_cr)
      bx = bx + 8
    }
    // 每块 8 像素：行步进是 +8——写成 +1 会多出 8 倍的块，解码器在真实
    // 1024 个 MCU 之后失步（ffmpeg "huffman table decode error"）。
    by = by + 8
  }
  bits.flush()
  // EOI
  out.push(0xFF)
  out.push(0xD9)
  Bytes::from_array(out)
}
