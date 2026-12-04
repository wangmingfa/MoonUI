///|
/// 录屏 / GIF 导出（`T445`）：连续抓屏的帧 → 纯 MoonBit 编码成多帧 GIF89a。
///
/// 分工同滚动长截图（`scroll.mbt`）：
/// - **本文件做到的**：拿一串紧打包 RGBA 帧（`canvas_read_region` 的口径），
///   编码成可在浏览器 / 看图软件里播放的 GIF。零新 ABI。
/// - **本文件做不到的**：没有"帧从哪来"这半边——帧由调用方按节拍抓
///   （`native_screen_capture*`，现成的），本文件只负责编码。
///
/// 调色板用固定的 6-6-6（Web Safe，216 色）：截图里大面积是文字与界面底色，
/// 固定调色板吞吐高、无依赖；3-3-2 蓝只有 4 档会把深蓝灰压成橄榄色（真机
/// 录屏实测整屏偏黄），所以改用 6-6-6。换成中位切分 / 八叉树量化是"更好看"
/// 的下一步，不是"能不能出 GIF"的那一步。
///
/// LZW 用 GIF 规范的最小码长 8：字典按 `前缀 * 256 + 字符` 存一个 1M 项的 Int
/// 表，每项带"代际"号，清表只换代际、不做 1M 次清零——一张 5120×2880 的帧有
/// 1470 万像素，逐像素清表会把这张表变成性能灾难。

///|
/// 6×6×6（Web Safe，216 色）调色板下标：每通道 6 档、按最近档取整。
///
/// 为什么不是 3-3-2（8×8×4）：蓝只有 4 档时，深蓝灰（51,52,60）会被压成
/// (36,36,0)——终端底色、深色主题的界面整体变橄榄/发黄，真机录屏一眼就能
/// 看出来。6-6-6 的蓝有 6 档，同一像素落回 (51,51,51)，色阶误差也从最大 64
/// 降到 25.5。216 色装得进 256 项调色板，多出来的 40 项填黑不用。
pub fn gif_palette_index(r : Int32, g : Int32, b : Int32) -> Int32 {
  gif_level(r) * 36 + gif_level(g) * 6 + gif_level(b)
}

///|
/// 一个通道 0..255 → 6 档里的最近档（0..5）。
fn gif_level(v : Int32) -> Int32 {
  let c = clamp_i32(v, 0, 255)
  (c * 5 + 127) / 255
}

///|
/// 调色板反查：下标 → RGB（与 `gif_palette_index` 严格互逆的"中心值"：
/// 第 k 档 = k × 51）。
pub fn gif_palette_rgb(i : Int32) -> (Int32, Int32, Int32) {
  // 216..255 这 40 项不会被任何像素用到（下标只到 215），填黑。
  let idx = if i < 0 || i >= 216 { 0 } else { i }
  let r = idx / 36
  let g = idx / 6 % 6
  let b = idx % 6
  (r * 51, g * 51, b * 51)
}

///|
/// 全局调色板 768 字节（256 项 × RGB）。
fn gif_palette_table() -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i < 256 {
    let (r, g, b) = gif_palette_rgb(i)
    out.push(r.to_byte())
    out.push(g.to_byte())
    out.push(b.to_byte())
    i = i + 1
  }
  Bytes::from_array(out)
}

///|
/// 一张 PNG → 紧打包 RGBA（`canvas_read_region` 的口径），失败返回空包。
///
/// 与 `scroll.mbt` 的 `sig_of_png` 是同一条解码链，差别只在"读整块像素"而不是
/// "取 32 列签名"。GIF 编码要真像素，签名不够用。
pub fn gif_frame_rgba(png : Bytes) -> Bytes {
  let w = png_w(png)
  let h = png_h(png)
  if w <= 0 || h <= 0 {
    return b""
  }
  let c = @native-common.canvas_create() catch { _ => return b"" }
  @native-common.canvas_begin_frame(c, w, h) catch {
    _ => {
      @native-common.canvas_destroy(c) catch {
        _ => ()
      }
      return b""
    }
  }
  let mut drawn = true
  @native-common.canvas_draw_image_upright(c, png, 0, 0, w, h) catch {
    _ => drawn = false
  }
  @native-common.canvas_end_frame(c) catch {
    _ => ()
  }
  let rgba = if drawn {
    @native-common.canvas_read_region(c, 0, 0, w, h, 1)
  } else {
    b""
  }
  @native-common.canvas_destroy(c) catch {
    _ => ()
  }
  rgba
}

///|
/// 紧打包 RGBA → 调色板下标。尺寸不符返回空数组（调用方据此判"这帧不能用"）。
pub fn gif_indices(rgba : Bytes, w : Int32, h : Int32) -> Array[Byte] {
  if w <= 0 || h <= 0 || rgba.length() < w * h * 4 {
    return []
  }
  let out : Array[Byte] = []
  let mut i = 0
  let n = w * h
  while i < n {
    let o = i * 4
    // 透明像素按黑（下标 0）记：GIF 这一版不做逐像素透明，alpha 只在
    // GCE 里声明"不用透明色"，画面里本来也不会出现透明洞（帧来自抓屏）。
    let idx = if rgba[o + 3].to_int() == 0 {
      0
    } else {
      gif_palette_index(
        rgba[o].to_int(),
        rgba[o + 1].to_int(),
        rgba[o + 2].to_int(),
      )
    }
    out.push(idx.to_byte())
    i = i + 1
  }
  out
}

///|
/// LZW 编码（GIF 口径）：`min_code` 通常是 8，清表码 = `1 << min_code`，
/// 结束码 = 清表码 + 1，字典从 `清表码 + 2` 起长。
///
/// 输出是**已经切好子块**的字节流（每块 ≤255，块头写长度），调用方直接拼进
/// Image Descriptor 之后即可；不 raise，坏的输入（空数组 / 码长越界）也安全
/// 返回。
pub fn gif_lzw(indices : Array[Byte], min_code : Int32) -> Bytes {
  if indices.length() == 0 || min_code < 2 || min_code > 8 {
    return b""
  }
  let clear = 1 << min_code
  let eoi = clear + 1
  // 字典：`prefix * 256 + 字符` → 码。`gen` 存在高 16 位，清表只换代际。
  let dict = Array::make(4096 * 256, 0)
  let mut gen = 1
  let mut next_code = clear + 2
  let mut code_size = min_code + 1
  // 位打包：LSB 先入，攒满 8 位落一个字节。
  let out : Array[Byte] = []
  let block : Array[Byte] = []
  let bit_buf = Ref(0)
  let bit_cnt = Ref(0)
  let push_code = fn(code : Int32) {
    bit_buf.val = bit_buf.val | (code << bit_cnt.val)
    bit_cnt.val = bit_cnt.val + code_size
    while bit_cnt.val >= 8 {
      block.push((bit_buf.val & 0xFF).to_byte())
      bit_buf.val = bit_buf.val >> 8
      bit_cnt.val = bit_cnt.val - 8
      if block.length() == 255 {
        out.push(255)
        for b in block {
          out.push(b)
        }
        block.clear()
      }
    }
  }
  push_code(clear)
  let mut cur = indices[0].to_int()
  let mut i = 1
  while i < indices.length() {
    let k = indices[i].to_int()
    let key = cur * 256 + k
    // 字典项只在 `dict[key] >> 16 == gen` 时有效。
    if dict[key] >> 16 == gen {
      cur = dict[key] & 0xFFFF
      i = i + 1
      continue
    }
    push_code(cur)
    if next_code < 4096 {
      dict[key] = (gen << 16) | next_code
      next_code = next_code + 1
      // 加宽边界：字典满到 `2^码长` 之后**再多给一格**才加宽。
      //
      // 这里差一拍是 GIF LZW 最经典的坑，真测过：写成 `next_code == 1<<code_size`
      // 时，40 万像素的图 `sips` 还能解（它对尾段宽容），`ffmpeg` 直接报
      // `LZW decode failed`；`next_code == (1<<code_size) + 1` 时两套解码器都
      // 逐像素对上（400×400 随机图 0/160000 差异）。解码器每读一个码建一个
      // 字典项，它的表比编码器"晚一格"才到 2^码长，所以编码端要多走一格。
      if next_code == (1 << code_size) + 1 && code_size < 12 {
        code_size = code_size + 1
      }
    } else {
      push_code(clear)
      gen = gen + 1
      next_code = clear + 2
      code_size = min_code + 1
    }
    cur = k
    i = i + 1
  }
  push_code(cur)
  push_code(eoi)
  // 收尾：把不足 8 位的余量落成最后一个字节，再写最后一个子块。
  if bit_cnt.val > 0 {
    block.push((bit_buf.val & 0xFF).to_byte())
  }
  if block.length() > 0 {
    out.push(block.length().to_byte())
    for b in block {
      out.push(b)
    }
  }
  out.push(0)
  Bytes::from_array(out)
}

///|
/// 一段多媒体子块流（`gif_lzw` 的输出）拼到这里。
fn gif_push_bytes(out : Array[Byte], src : Bytes) -> Unit {
  let mut i = 0
  while i < src.length() {
    out.push(src[i])
    i = i + 1
  }
}

///|
/// 小端 16 位。
fn gif_push_u16(out : Array[Byte], v : Int32) -> Unit {
  out.push((v & 0xFF).to_byte())
  out.push(((v >> 8) & 0xFF).to_byte())
}

///|
/// 多帧 GIF89a。`frames` 每帧是 `w*h*4` 的紧打包 RGBA（`canvas_read_region`
/// 的同一口径）；`delay_cs` 是每帧停留的百分之一秒（GIF 只认这个单位，
/// 10 = 100ms）。帧尺寸与 `w`×`h` 不符的整体跳过。
///
/// **不 raise**：没有可用帧时返回空 `Bytes`（与 `stitch_png` 同口径）。
pub fn gif_encode(
  w : Int32,
  h : Int32,
  frames : Array[Bytes],
  delay_cs : Int32,
) -> Bytes {
  if w <= 0 || h <= 0 || frames.length() == 0 {
    return b""
  }
  let blocks : Array[Bytes] = []
  for f in frames {
    let idx = gif_indices(f, w, h)
    if idx.length() == w * h {
      blocks.push(gif_lzw(idx, 8))
    }
  }
  if blocks.length() == 0 {
    return b""
  }
  gif_assemble(w, h, blocks, delay_cs)
}

///|
/// 用**已经压好的每帧 LZW 块**拼一张 GIF（`T464` 录制中增量编码）。
///
/// 每帧的块互相独立、全局调色板固定，所以可以在录制过程中一帧一帧压好，
/// 停止时只剩拼容器这一步（毫秒级）。`blocks` 的顺序就是帧顺序。
pub fn gif_assemble(
  w : Int32,
  h : Int32,
  blocks : Array[Bytes],
  delay_cs : Int32,
) -> Bytes {
  if w <= 0 || h <= 0 || blocks.length() == 0 {
    return b""
  }
  let out : Array[Byte] = []
  // 文件头 + 逻辑屏幕描述符（全局调色板 256 项，色深 8 位）。
  for b in b"GIF89a" {
    out.push(b)
  }
  gif_push_u16(out, w)
  gif_push_u16(out, h)
  out.push(0xF7)
  out.push(0x00)
  out.push(0x00)
  gif_push_bytes(out, gif_palette_table())
  // NETSCAPE2.0 循环扩展：无限循环（截图转 GIF 的默认语义）。
  out.push(0x21)
  out.push(0xFF)
  out.push(0x0B)
  for b in b"NETSCAPE2.0" {
    out.push(b)
  }
  out.push(0x03)
  out.push(0x01)
  gif_push_u16(out, 0)
  out.push(0x00)
  // 每帧：图形控制扩展（延时）+ 图像描述符 + LZW 数据。
  let delay = if delay_cs < 1 { 1 } else { delay_cs }
  for block in blocks {
    out.push(0x21)
    out.push(0xF9)
    out.push(0x04)
    // packed=0：不透明、不做处置；延时两位小端；透明色下标 0（未启用）。
    out.push(0x00)
    gif_push_u16(out, delay)
    out.push(0x00)
    out.push(0x00)
    out.push(0x2C)
    gif_push_u16(out, 0)
    gif_push_u16(out, 0)
    gif_push_u16(out, w)
    gif_push_u16(out, h)
    // packed=0：没有局部调色板、不隔行。
    out.push(0x00)
    out.push(0x08)
    gif_push_bytes(out, block)
  }
  out.push(0x3B)
  Bytes::from_array(out)
}

///|
/// GIF 里图像描述符的个数（`0x2C` 后紧跟 9 字节的那些）。测试与取证读口用：
/// 判"编出来几帧"不需要解 LZW。
///
/// 口径：只数**图像描述符**，不数图形控制扩展（`0x21 0xF9`）。字节流里
/// `0x2C` 也可能出现在 LZW 数据块内，所以扫描时按块结构走，不裸找字节。
pub fn gif_frame_count(gif : Bytes) -> Int32 {
  let n = gif.length()
  if n < 13 {
    return 0
  }
  let mut i = 13
  // 全局调色板（packed 的第 7 位 + 低 3 位的表大小）先跳过。
  if (gif[10].to_int() & 0x80) != 0 {
    let sz = 3 * (1 << ((gif[10].to_int() & 0x07) + 1))
    i = i + sz
  }
  let count = Ref(0)
  while i < n {
    match gif[i].to_int() {
      0x3B => break
      0x21 => {
        // 扩展：标签 1 字节 + 子块序列。
        i = i + 2
        while i < n && gif[i].to_int() != 0 {
          i = i + 1 + gif[i].to_int()
        }
        i = i + 1
      }
      0x2C => {
        count.val = count.val + 1
        // 图像描述符 9 字节；有局部调色板的话再跳过。
        let packed = gif[i + 9].to_int()
        i = i + 10
        if (packed & 0x80) != 0 {
          i = i + 3 * (1 << ((packed & 0x07) + 1))
        }
        // LZW 最小码长 + 子块序列。
        i = i + 1
        while i < n && gif[i].to_int() != 0 {
          i = i + 1 + gif[i].to_int()
        }
        i = i + 1
      }
      _ => break
    }
  }
  count.val
}
