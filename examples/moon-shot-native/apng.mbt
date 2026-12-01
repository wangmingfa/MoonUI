///|
/// 动态 PNG（APNG）导出（`T445`）：把一串**已经是 PNG** 的帧装进一个动画文件。
///
/// 为什么是"装"而不是"编码"：每一帧的像素压缩已经由 `canvas_export_png`
/// （或抓屏 ABI）做好了——APNG 与 PNG 的差别只在分块结构，不在压缩格式。
/// 帧 0 的 IDAT 原样留着，后续帧的 IDAT 数据搬进 `fdAT` 并加序号，再补
/// `acTL` / `fcTL` 两个控制块即可。零新 ABI，也不重复实现 zlib。
///
/// 前提（不满足就返回空包，交给调用方回落 GIF）：所有帧的 IHDR 内容必须完全
/// 一致（尺寸、位深、颜色类型、压缩/过滤/隔行方式），且不是调色板图（类型 3
/// 需要 `PLTE`，而本实现不搬运辅助块）。

///|
/// 大端写 32 位。
fn apng_push_u32(out : Array[Byte], v : Int64) -> Unit {
  out.push(((v >> 24) & 0xFF).to_byte())
  out.push(((v >> 16) & 0xFF).to_byte())
  out.push(((v >> 8) & 0xFF).to_byte())
  out.push((v & 0xFF).to_byte())
}

///|
fn apng_push_u16(out : Array[Byte], v : Int32) -> Unit {
  out.push(((v >> 8) & 0xFF).to_byte())
  out.push((v & 0xFF).to_byte())
}

///|
/// 大端读 32 位。用 `Int64` 算：MoonBit 的 `Int` 是 32 位有符号，长度/CRC
/// 这类字段第 32 位可能是 1，`Int` 里直接左移会溢出成负数。
fn apng_be32(b : Bytes, off : Int32) -> Int64 {
  (b[off].to_int64() << 24) |
  (b[off + 1].to_int64() << 16) |
  (b[off + 2].to_int64() << 8) |
  b[off + 3].to_int64()
}

///|
/// CRC-32（IEEE 802.3，PNG 分块用）。查表法 256 项，表每次现算——它只有
/// 256 次循环，比在文件里维护一张常量表更容易核对。
///
/// 全程 `Int64`：`Int` 是 32 位有符号，`crc >> 8` 会做算术右移、把符号位
/// 一路铺满，算出来的 CRC 与外部真值对不上（第一版就是这样，`sips` 直接
/// 说文件无效）。返回值是低 32 位无符号值。
fn apng_crc32(data : Bytes) -> Int64 {
  let table : Array[Int64] = Array::make(256, 0)
  let mut n = 0
  while n < 256 {
    let mut c = n.to_int64()
    let mut k = 0
    while k < 8 {
      c = if (c & 1) != 0 { 0xEDB88320 ^ (c >> 1) } else { c >> 1 }
      k = k + 1
    }
    table[n] = c & 0xFFFFFFFF
    n = n + 1
  }
  let mut crc : Int64 = 0xFFFFFFFF
  let mut i = 0
  while i < data.length() {
    crc = table[((crc ^ data[i].to_int64()) & 0xFF).to_int()] ^ (crc >> 8)
    i = i + 1
  }
  (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF
}

///|
/// 一个完整分块：长度 + 类型 + 数据 + CRC。
fn apng_chunk(out : Array[Byte], typ : Bytes, data : Bytes) -> Unit {
  apng_push_u32(out, data.length().to_int64())
  let crc_src : Array[Byte] = []
  for i = 0; i < typ.length(); i = i + 1 {
    out.push(typ[i])
    crc_src.push(typ[i])
  }
  for i = 0; i < data.length(); i = i + 1 {
    out.push(data[i])
    crc_src.push(data[i])
  }
  apng_push_u32(out, apng_crc32(Bytes::from_array(crc_src)))
}

///|
/// 从 PNG 里把 IHDR 内容与所有 IDAT 数据取出来。返回 `(ihdr, idat)`；
/// 不是 PNG / 没有 IDAT 返回 `None`。
fn apng_split_png(png : Bytes) -> (Bytes, Bytes)? {
  if png.length() < 8 {
    return None
  }
  let sig : Array[Byte] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  let mut i = 0
  while i < 8 {
    if png[i].to_int() != sig[i].to_int() {
      return None
    }
    i = i + 1
  }
  let ihdr_len : Int32 = 13
  let mut ihdr : Bytes = b""
  let idat : Array[Byte] = []
  let mut off = 8
  while off + 8 <= png.length() {
    let len = apng_be32(png, off)
    if len < 0 || len > (png.length() - off - 12).to_int64() {
      return None
    }
    // 只认 IHDR 与 IDAT；其它块（含 PLTE / tRNS / 元数据）一律跳过——
    // 本实现的前提是 RGBA / 灰度这类自带颜色信息的图（见文件头注）。
    let t0 = png[off + 4].to_int()
    let t1 = png[off + 5].to_int()
    let t2 = png[off + 6].to_int()
    let t3 = png[off + 7].to_int()
    if t0 == 0x49 && t1 == 0x48 && t2 == 0x44 && t3 == 0x52 {
      if len != ihdr_len.to_int64() {
        return None
      }
      let d : Array[Byte] = []
      let mut k = 0
      while k < len.to_int() {
        d.push(png[off + 8 + k])
        k = k + 1
      }
      ihdr = Bytes::from_array(d)
    } else if t0 == 0x49 && t1 == 0x44 && t2 == 0x41 && t3 == 0x54 {
      let mut k = 0
      while k < len.to_int() {
        idat.push(png[off + 8 + k])
        k = k + 1
      }
    }
    off = off + 12 + len.to_int()
  }
  if ihdr.length() != ihdr_len || idat.length() == 0 {
    return None
  }
  Some((ihdr, Bytes::from_array(idat)))
}

///|
/// Adler-32（zlib 尾部校验）。
fn apng_adler32(data : Bytes) -> Int32 {
  let mut a = 1
  let mut b = 0
  let mut i = 0
  while i < data.length() {
    a = (a + data[i].to_int()) % 65521
    b = (b + a) % 65521
    i = i + 1
  }
  (b << 16) | a
}

///|
/// 紧打包 RGBA（`canvas_read_region` 的口径）→ 一张 PNG。**不压缩**：zlib 里
/// 只写 stored 块（每块 ≤65535 字节）。用途是把"手上只有像素"的帧也接进
/// APNG/GIF 那条链——真抓屏的帧本来就是 PNG，不需要走这里。
///
/// 代价要说清楚：不压缩，文件就是 `w*h*4` 字节量级。够拿来做演示与判据，
/// 不适合当长期存档格式；要压就得实现 deflate，是另一件事。
pub fn apng_rgba_png(w : Int32, h : Int32, rgba : Bytes) -> Bytes {
  if w <= 0 || h <= 0 || rgba.length() < w * h * 4 {
    return b""
  }
  // 原始扫描线：每行前面补一个 filter 字节 0。
  let raw : Array[Byte] = []
  let mut y = 0
  while y < h {
    raw.push(0)
    let mut i = 0
    while i < w * 4 {
      raw.push(rgba[y * w * 4 + i])
      i = i + 1
    }
    y = y + 1
  }
  let rawb = Bytes::from_array(raw)
  // zlib：0x78 0x01（deflate、无字典）+ stored 块 + Adler-32。
  let z : Array[Byte] = [0x78, 0x01]
  let total = rawb.length()
  let mut off = 0
  while off < total {
    let n = if total - off > 65535 { 65535 } else { total - off }
    let last = off + n >= total
    z.push(if last { 0x01 } else { 0x00 })
    z.push((n & 0xFF).to_byte())
    z.push(((n >> 8) & 0xFF).to_byte())
    let inv = n ^ 0xFFFF
    z.push((inv & 0xFF).to_byte())
    z.push(((inv >> 8) & 0xFF).to_byte())
    let mut k = 0
    while k < n {
      z.push(rawb[off + k])
      k = k + 1
    }
    off = off + n
  }
  apng_push_u32(z, apng_adler32(rawb).to_int64())
  let ihdr : Array[Byte] = []
  apng_push_u32(ihdr, w.to_int64())
  apng_push_u32(ihdr, h.to_int64())
  // 位深 8、颜色类型 6（RGBA）、压缩 0、过滤 0、隔行 0。
  ihdr.push(0x08)
  ihdr.push(0x06)
  ihdr.push(0x00)
  ihdr.push(0x00)
  ihdr.push(0x00)
  let out : Array[Byte] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  apng_chunk(out, b"IHDR", Bytes::from_array(ihdr))
  apng_chunk(out, b"IDAT", Bytes::from_array(z))
  apng_chunk(out, b"IEND", b"")
  Bytes::from_array(out)
}

///|
/// 多帧 APNG。`pngs` 里每帧必须尺寸与格式一致（见文件头注）；`delay_cs` 是
/// 百分之一秒（与 GIF 同口径，10 = 100ms）。**不 raise**：输入不合格返回空包。
///
/// 帧处置一律 `dispose = none`、混合一律 `blend = source`：每帧都是整幅画面，
/// 不做增量合成——增量能省体积，但要求帧间裁剪与遮罩都对，截图场景不值这个
/// 复杂度。
pub fn apng_encode(pngs : Array[Bytes], delay_cs : Int32) -> Bytes {
  if pngs.length() == 0 {
    return b""
  }
  let parts : Array[(Bytes, Bytes)] = []
  for p in pngs {
    match apng_split_png(p) {
      Some(part) => parts.push(part)
      None => return b""
    }
  }
  let (ihdr, idat0) = parts[0]
  // 调色板图（颜色类型 3）需要搬运 PLTE / tRNS，本实现不做——直接拒绝。
  if ihdr[9].to_int() == 3 {
    return b""
  }
  let mut f = 1
  while f < parts.length() {
    let (h, _) = parts[f]
    let mut k = 0
    while k < 13 {
      if h[k].to_int() != ihdr[k].to_int() {
        return b""
      }
      k = k + 1
    }
    f = f + 1
  }
  let delay = if delay_cs < 1 { 1 } else { delay_cs }
  // 延时写成分子/分母：百分之一秒 → num = delay_cs, den = 100。
  let delay_num = delay
  let delay_den = 100
  let out : Array[Byte] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  apng_chunk(out, b"IHDR", ihdr)
  // acTL：帧数 + 播放次数（0 = 无限）。
  let actl : Array[Byte] = []
  apng_push_u32(actl, parts.length().to_int64())
  apng_push_u32(actl, 0)
  apng_chunk(out, b"acTL", Bytes::from_array(actl))
  let mut seq = 0
  let fcTL = fn(seq : Int32) -> Bytes {
    let b : Array[Byte] = []
    apng_push_u32(b, seq.to_int64())
    // width / height 直接取 IHDR 里的前 8 字节（大端 32+32）。
    let mut k = 0
    while k < 8 {
      b.push(ihdr[k])
      k = k + 1
    }
    // x_offset / y_offset = 0, 0
    apng_push_u32(b, 0)
    apng_push_u32(b, 0)
    // delay_num / delay_den（各 u16）
    apng_push_u16(b, delay_num)
    apng_push_u16(b, delay_den)
    // dispose_op = 0（none）、blend_op = 0（source）
    b.push(0x00)
    b.push(0x00)
    Bytes::from_array(b)
  }
  apng_chunk(out, b"fcTL", fcTL(seq))
  seq = seq + 1
  apng_chunk(out, b"IDAT", idat0)
  let mut f = 1
  while f < parts.length() {
    let (_, idat) = parts[f]
    apng_chunk(out, b"fcTL", fcTL(seq))
    seq = seq + 1
    let fdat : Array[Byte] = []
    apng_push_u32(fdat, seq.to_int64())
    seq = seq + 1
    let mut k = 0
    while k < idat.length() {
      fdat.push(idat[k])
      k = k + 1
    }
    apng_chunk(out, b"fdAT", Bytes::from_array(fdat))
    f = f + 1
  }
  apng_chunk(out, b"IEND", b"")
  Bytes::from_array(out)
}

///|
/// APNG 的帧数（读 `acTL` 的第 4..7 字节）；不是 APNG 返回 0。
///
/// 与 `gif_frame_count` 同一个用途：判据与取证读"编出来几帧"，不需要解像素。
pub fn apng_frame_count(apng : Bytes) -> Int32 {
  if apng.length() < 20 {
    return 0
  }
  let mut off = 8
  while off + 8 <= apng.length() {
    let len = apng_be32(apng, off)
    if len < 0 || len > (apng.length() - off - 12).to_int64() {
      return 0
    }
    if len == 8 &&
      apng[off + 4].to_int() == 0x61 &&
      apng[off + 5].to_int() == 0x63 &&
      apng[off + 6].to_int() == 0x54 &&
      apng[off + 7].to_int() == 0x4C {
      return apng_be32(apng, off + 8).to_int()
    }
    off = off + 12 + len.to_int()
  }
  0
}
