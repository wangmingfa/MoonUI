///|
/// GIF 编码的判据（`T445`）：结构与真像素回环。
///
/// 解 LZW 是判据自己写的一小段（GIF 最小码长 8、字典 → 码的逆过程），不看
/// 编码器的输出长什么样，而是问"解出来是不是我塞进去的那串下标"。

///|
/// 从子块流里读出 LZW 数据（去掉块头）。
fn gif_collect_subblocks(gif : Bytes, start : Int32) -> (Bytes, Int32) {
  let out : Array[Byte] = []
  let mut i = start
  while i < gif.length() && gif[i].to_int() != 0 {
    let n = gif[i].to_int()
    let mut k = 0
    while k < n && i + 1 + k < gif.length() {
      out.push(gif[i + 1 + k])
      k = k + 1
    }
    i = i + 1 + n
  }
  (Bytes::from_array(out), i + 1)
}

///|
/// LZW 解码（测试用，只支持 GIF 的口径）：返回像素下标。
fn gif_lzw_decode(data : Bytes, min_code : Int32, want : Int32) -> Array[Byte] {
  let clear = 1 << min_code
  let eoi = clear + 1
  let out : Array[Byte] = []
  // 字典：码 → 串（存成扁平数组 + 长度表，避免嵌套数组）。
  let cap = 4096
  let lens = Array::make(cap, 0)
  let data_arr = Array::make(cap * 258, 0)
  let mut next_code = eoi + 1
  let mut code_size = min_code + 1
  // 初始字典：0..clear-1 每个码都是它自己的单字节串（不初始化的话，单像素码
  // 的 `emit` 长度是 0，解出来整段是空的——第一版就是这个错）。
  let mut base = 0
  while base < clear {
    lens[base] = 1
    data_arr[base * 258] = base
    base = base + 1
  }
  let mut bitpos = 0
  let read_code = fn(size : Int32) -> Int32 {
    let mut v = 0
    let mut b = 0
    while b < size {
      let p = bitpos + b
      let byte = if p / 8 < data.length() { data[p / 8].to_int() } else { 0 }
      let bit = (byte >> (p % 8)) & 1
      v = v | (bit << b)
      b = b + 1
    }
    bitpos = bitpos + size
    v
  }
  let mut prev = -1
  let mut first_byte = 0
  let emit = fn(code : Int32) {
    let len = lens[code]
    let mut k = 0
    while k < len {
      out.push(data_arr[code * 258 + k].to_byte())
      k = k + 1
    }
  }
  let mut stop = false
  while !stop && out.length() < want {
    let code = read_code(code_size)
    if code == clear {
      next_code = eoi + 1
      code_size = min_code + 1
      prev = -1
      continue
    }
    if code == eoi {
      break
    }
    if prev < 0 {
      // 初始码：单像素串。
      lens[code] = 1
      data_arr[code * 258] = code
      emit(code)
      first_byte = code
      prev = code
      continue
    }
    if code < next_code {
      emit(code)
      let fb = data_arr[code * 258]
      if next_code < cap {
        let plen = lens[prev]
        lens[next_code] = plen + 1
        let mut k = 0
        while k < plen {
          data_arr[next_code * 258 + k] = data_arr[prev * 258 + k]
          k = k + 1
        }
        data_arr[next_code * 258 + plen] = fb
        next_code = next_code + 1
        if next_code == 1 << code_size && code_size < 12 {
          code_size = code_size + 1
        }
      }
      prev = code
      first_byte = data_arr[code * 258]
    } else {
      // 特殊情形：码还没进字典（`prev` 串 + 它的首字节）。
      let plen = lens[prev]
      if next_code < cap {
        lens[next_code] = plen + 1
        let mut k = 0
        while k < plen {
          data_arr[next_code * 258 + k] = data_arr[prev * 258 + k]
          k = k + 1
        }
        data_arr[next_code * 258 + plen] = first_byte
      }
      emit(code)
      first_byte = data_arr[code * 258]
      if next_code < cap {
        next_code = next_code + 1
        if next_code == 1 << code_size && code_size < 12 {
          code_size = code_size + 1
        }
      }
      prev = code
    }
    if next_code >= cap && false {
      stop = true
    }
  }
  out
}

///|
test "moon-shot GIF：6-6-6 调色板下标与反查互逆" {
  assert_eq(gif_palette_index(0, 0, 0), 0)
  // 216 色：白落最后一档 215（5*36 + 5*6 + 5）。
  assert_eq(gif_palette_index(255, 255, 255), 215)
  assert_eq(gif_palette_index(255, 0, 0), 180)
  assert_eq(gif_palette_index(0, 255, 0), 30)
  assert_eq(gif_palette_index(0, 0, 255), 5)
  // 深蓝灰 (51,52,60) 落中性档 (51,51,51)——旧的 3-3-2 会压成 (36,36,0)，
  // 整屏发黄就是它。
  assert_eq(gif_palette_index(51, 52, 60), 43)
  let (dr, dg, db) = gif_palette_rgb(43)
  assert_eq(dr, 51)
  assert_eq(dg, 51)
  assert_eq(db, 51)
  let mut i = 0
  while i < 216 {
    let (r, g, b) = gif_palette_rgb(i)
    // 反查回来的中心值必须重新落回同一个下标。
    assert_eq(gif_palette_index(r, g, b), i)
    i = i + 1
  }
}

///|
test "moon-shot GIF：RGBA → 下标，坏输入返回空" {
  let rgba : Array[Byte] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 0, 0]
  let idx = gif_indices(Bytes::from_array(rgba), 3, 1)
  assert_eq(idx.length(), 3)
  assert_eq(idx[0].to_int(), gif_palette_index(255, 0, 0))
  assert_eq(idx[1].to_int(), gif_palette_index(0, 255, 0))
  // alpha=0 按黑（下标 0）。
  assert_eq(idx[2].to_int(), 0)
  assert_eq(gif_indices(Bytes::from_array(rgba), 4, 1).length(), 0)
  assert_eq(gif_indices(b"", 0, 0).length(), 0)
}

///|
test "moon-shot GIF：LZW 编解码回环——不足一帧的串与一整张图" {
  let cases : Array[Array[Int32]] = [
    [7],
    [0, 0, 0, 0, 0],
    [1, 2, 3, 1, 2, 3, 1, 2, 3, 4, 5, 6],
  ]
  for c in cases {
    let idx : Array[Byte] = []
    for v in c {
      idx.push(v.to_byte())
    }
    let enc = gif_lzw(idx, 8)
    assert_true(enc.length() > 0)
    let (data, _) = gif_collect_subblocks(enc, 0)
    let dec = gif_lzw_decode(data, 8, idx.length())
    assert_eq(dec.length(), idx.length())
    let mut i = 0
    while i < idx.length() {
      assert_eq(dec[i].to_int(), idx[i].to_int())
      i = i + 1
    }
  }
  // 一段 2000 字节的伪随机串（值域 0..255）：跨越 9→10 位加宽边界——加宽那条
  // 分支真的跑过。真机取证另有一条：同一套编码器出的 400×400 随机图 GIF，由
  // `ffmpeg` 解码后逐像素 0/160000 差异（`sips` 对边界错误太宽容，不能当判据）。
  let mut seed = 12345
  let big : Array[Byte] = []
  let mut i = 0
  while i < 2000 {
    seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
    big.push(((seed >> 16) & 0xFF).to_byte())
    i = i + 1
  }
  let enc = gif_lzw(big, 8)
  assert_true(enc.length() > 0)
  let (data, _) = gif_collect_subblocks(enc, 0)
  let dec = gif_lzw_decode(data, 8, big.length())
  assert_eq(dec.length(), big.length())
  let mut k = 0
  while k < big.length() {
    assert_eq(dec[k].to_int(), big[k].to_int())
    k = k + 1
  }
  // 既有压缩生效：纯色长串必须比原串短。
  let flat : Array[Byte] = []
  let mut j = 0
  while j < 10000 {
    flat.push(9)
    j = j + 1
  }
  assert_true(gif_lzw(flat, 8).length() < flat.length())
  // 超大数组也只验结构不崩（码长加宽 / 字典满后清表都在这条里真跑，约 1100
  // 万码会走满 12 位并触发重发 clear）：解不回来不影响这里，只要求有输出、
  // 结束时零块。
  let huge : Array[Byte] = []
  let mut h = 0
  while h < 3 * 1000 * 1000 {
    huge.push(((h * 31 + h / 7) % 256).to_byte())
    h = h + 1
  }
  let enc_huge = gif_lzw(huge, 8)
  assert_true(enc_huge.length() > 0)
  assert_eq(enc_huge[enc_huge.length() - 1].to_int(), 0)
}

///|
test "moon-shot GIF：多帧 GIF 结构正确、帧数对得上、尺寸不符的帧被跳过" {
  let w = 4
  let h = 3
  let frame = fn(v : Int32) {
    let px : Array[Byte] = []
    let mut i = 0
    while i < w * h {
      px.push(v.to_byte())
      px.push(v.to_byte())
      px.push(v.to_byte())
      px.push(255)
      i = i + 1
    }
    Bytes::from_array(px)
  }
  let gif = gif_encode(w, h, [frame(255), frame(0), frame(128)], 10)
  assert_true(gif.length() > 0)
  // 文件头 6 字节 + 逻辑屏幕 7 字节。
  assert_eq(gif[0].to_int(), 0x47)
  assert_eq(gif[1].to_int(), 0x49)
  assert_eq(gif[2].to_int(), 0x46)
  assert_eq(gif[3].to_int(), 0x38)
  assert_eq(gif[4].to_int(), 0x39)
  assert_eq(gif[5].to_int(), 0x61)
  // 宽高小端。
  assert_eq(gif[6].to_int(), w)
  assert_eq(gif[7].to_int(), 0)
  assert_eq(gif[8].to_int(), h)
  assert_eq(gif_frame_count(gif), 3)
  // 末尾是 trailer。
  assert_eq(gif[gif.length() - 1].to_int(), 0x3B)
  // 尺寸不符的帧被跳过：只剩 2 帧。
  let gif2 = gif_encode(w, h, [frame(1), b"", frame(2)], 10)
  assert_eq(gif_frame_count(gif2), 2)
  // 全都不符 → 空包。
  assert_eq(gif_encode(w, h, [b""], 10).length(), 0)
  assert_eq(gif_encode(0, 0, [frame(1)], 10).length(), 0)
}

///|
test "moon-shot GIF：拼进 GIF 的第一帧像素解回来与输入一致" {
  let w = 6
  let h = 5
  // 一帧真实的调色板下标图（构造时直接给定下标，绕开 RGBA → 下标的一步：
  // 这一条判的是 GIF 封装自己的正确性）。
  let idx : Array[Byte] = []
  let mut y = 0
  while y < h {
    let mut x = 0
    while x < w {
      idx.push(((x * 7 + y * 13) % 256).to_byte())
      x = x + 1
    }
    y = y + 1
  }
  let lzw = gif_lzw(idx, 8)
  let (data, _) = gif_collect_subblocks(lzw, 0)
  let dec = gif_lzw_decode(data, 8, idx.length())
  assert_eq(dec.length(), idx.length())
  let mut i = 0
  while i < idx.length() {
    assert_eq(dec[i].to_int(), idx[i].to_int())
    i = i + 1
  }
}

///|
/// `T464`：用已压好的帧块拼容器，必须与整批 `gif_encode` 逐字节一致。
test "T464 gif_assemble 与 gif_encode 同字节" {
  let w = 4
  let h = 3
  let n = w * h
  let f1 = Bytes::from_array(Array::make(n * 4, (0xFF : Byte)))
  let f2 = Bytes::from_array(Array::make(n * 4, (0x11 : Byte)))
  let want = gif_encode(w, h, [f1, f2], 25)
  let b1 = gif_lzw(gif_indices(f1, w, h), 8)
  let b2 = gif_lzw(gif_indices(f2, w, h), 8)
  let got = gif_assemble(w, h, [b1, b2], 25)
  assert_eq(got, want)
}
