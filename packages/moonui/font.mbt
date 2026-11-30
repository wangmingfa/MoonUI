///|
/// 字形回退（`T408`）：把「这个字符画不出来」从**跑一遍渲染才发现**变成
/// **排版期就能报**。`T325` 的图标残缺就是 `⟳`(U+27F3) 在 Microsoft YaHei UI
/// 里没有字形（`GetGlyphIndicesW` 回 65535）、GDI 字体链接也找不到带它的字，
/// 当时把一族字符全真渲染出来逐个看是不是豆腐块才改掉。今天没有任何排版期
/// 通道能提前说这句话。
///
/// 这一刀**只问「有没有字形」**，不量宽、不光栅化（那是 `T405`~`T407`）。
/// 纯 MoonBit 读 TTF 的 `cmap` 表（format 4，BMP），零 C / 零 FFI，进 wasm 门；
/// 平台字体不在本层——调用方把字体字节喂进来，回退链由调用方按平台证据组装。
/// 不借 tycho 的 `gsub`/`gpos`/`renderer`（MoonUI 的 CJK + Latin 用不上那些）。

///|
/// TTF 里一个大端 16 位数。越界一律读 0——解析期由 `from_ttf_bytes` 校验长度，
/// 查询期不 raise（查一个坏字节不该把排版打断，只会得到「没字形」）。
fn be16(bytes : Bytes, at : Int32) -> Int32 {
  if at < 0 || at + 2 > bytes.length() {
    return 0
  }
  (bytes[at].to_int() << 8) | bytes[at + 1].to_int()
}

///|
fn be32(bytes : Bytes, at : Int32) -> Int32 {
  if at < 0 || at + 4 > bytes.length() {
    return 0
  }
  (bytes[at].to_int() << 24) |
  (bytes[at + 1].to_int() << 16) |
  (bytes[at + 2].to_int() << 8) |
  bytes[at + 3].to_int()
}

///|
/// cmap format 4 的一段。段内码点按 `delta` 线性移位到 glyph id；
/// `range_offset != 0` 的段走 `glyphIdArray`，起点在解析时算好（字节绝对下标）。
struct CmapSegment {
  start : Int32
  end : Int32
  delta : Int32
  range_offset : Int32
  glyph_array_at : Int32
}

///|
/// 一份字体的**字形覆盖表**（不是字体对象：不持平台句柄、不量宽）。
pub struct FontFace {
  name : String
  segments : Array[CmapSegment]
  bytes : Bytes
}

///|
/// 从 TTF 字节解析 `cmap` 的 format 4 子表。`name` 只用于报错时点名是哪一族
/// 字体，不参与解析。没有 cmap / 没有 format 4 / 表长不够都显式报 `Unsupported`
/// ——**不能静默当成「所有字都有」**，那等于让豆腐块继续溜到画布上。
pub fn FontFace::from_ttf_bytes(
  bytes : Bytes,
  name : String,
) -> FontFace raise UiError {
  if bytes.length() < 12 {
    raise UiError::Unsupported("字体 \{name} 太短，不是 TTF")
  }
  let num_tables = be16(bytes, 4)
  let mut cmap_at = -1
  let mut cmap_len = 0
  for i in 0..<num_tables {
    let rec = 12 + i * 16
    if rec + 16 > bytes.length() {
      break
    }
    // 'cmap' 四个字节 ASCII：0x63 0x6D 0x61 0x70。
    if be32(bytes, rec) == 0x636D6170 {
      cmap_at = be32(bytes, rec + 8)
      cmap_len = be32(bytes, rec + 12)
      break
    }
  }
  if cmap_at < 0 || cmap_at + 4 > bytes.length() || cmap_len < 4 {
    raise UiError::Unsupported("字体 \{name} 没有 cmap 表")
  }
  let num_sub = be16(bytes, cmap_at + 2)
  let mut sub_at = -1
  for i in 0..<num_sub {
    let rec = cmap_at + 4 + i * 8
    if rec + 8 > cmap_at + cmap_len {
      break
    }
    // 优先 Windows Unicode BMP（platform 3 / encoding 1）；也认 Unicode
    // platform 0 的同一子表。format 12（非 BMP 星芒）不在本刀范围。
    let platform = be16(bytes, rec)
    let encoding = be16(bytes, rec + 2)
    let at = cmap_at + be32(bytes, rec + 4)
    if (platform == 3 && encoding == 1) || (platform == 0 && encoding == 3) {
      if be16(bytes, at) == 4 {
        sub_at = at
        break
      }
    }
  }
  if sub_at < 0 {
    raise UiError::Unsupported("字体 \{name} 没有 cmap format 4 子表")
  }
  let seg_count_x2 = be16(bytes, sub_at + 6)
  if seg_count_x2 == 0 || seg_count_x2 % 2 != 0 {
    raise UiError::Unsupported("字体 \{name} 的 cmap 段数不合法")
  }
  let seg_count = seg_count_x2 / 2
  let end_base = sub_at + 14
  let start_base = end_base + seg_count * 2 + 2
  let delta_base = start_base + seg_count * 2
  let range_base = delta_base + seg_count * 2
  if range_base + seg_count * 2 > bytes.length() {
    raise UiError::Unsupported("字体 \{name} 的 cmap 段被截断")
  }
  let segments : Array[CmapSegment] = []
  for i in 0..<seg_count {
    segments.push(CmapSegment::{
      start: be16(bytes, start_base + i * 2),
      end: be16(bytes, end_base + i * 2),
      delta: be16(bytes, delta_base + i * 2),
      range_offset: be16(bytes, range_base + i * 2),
      glyph_array_at: range_base + i * 2 + be16(bytes, range_base + i * 2),
    })
  }
  FontFace::{ name, segments, bytes, }
}

///|
/// 这个码点在这份字体里画得出来吗？glyph id 0 是 `.notdef`——TTF 约定「没有
/// 这个字形」，所以 0 就是没有，不是「画了第 0 个字形」。
pub fn FontFace::has_glyph(self : FontFace, codepoint : Int32) -> Bool {
  for seg in self.segments {
    if codepoint > seg.end {
      continue
    }
    if codepoint < seg.start {
      return false
    }
    let gid = if seg.range_offset == 0 {
      (codepoint + seg.delta) & 0xFFFF
    } else {
      let at = seg.glyph_array_at + (codepoint - seg.start) * 2
      let raw = be16(self.bytes, at)
      if raw == 0 {
        0
      } else {
        (raw + seg.delta) & 0xFFFF
      }
    }
    return gid != 0
  }
  false
}

///|
/// 回退链：先问主字体，没有再按声明序问下去。顺序即优先级。
pub struct FontFallbackChain {
  faces : Array[FontFace]
}

///|
pub fn FontFallbackChain::new(
  primary : FontFace,
  fallbacks : Array[FontFace],
) -> FontFallbackChain {
  let faces : Array[FontFace] = [primary]
  for f in fallbacks {
    faces.push(f)
  }
  FontFallbackChain::{ faces, }
}

///|
/// 第一个画得出这个码点的字体；全都没有返回 `None`。
pub fn FontFallbackChain::face_for(
  self : FontFallbackChain,
  cp : Int32,
) -> FontFace? {
  for f in self.faces {
    if f.has_glyph(cp) {
      return Some(f)
    }
  }
  None
}

///|
/// 排版期入口：逐码点问回退链，任何一个码点耗尽全部字体就报 `Unsupported`，
/// 错误里**同时点名码点与上下文**——只说「缺字」不说哪个字，等于没报。
/// 返回的数组按码点给出落在哪一族上，供后续 `Paragraph` 记 glyph run。
pub fn FontFallbackChain::check_text(
  self : FontFallbackChain,
  text : String,
  context : String,
) -> Array[FontFace] raise UiError {
  let out : Array[FontFace] = []
  for ch in text {
    let cp = ch.to_int()
    match self.face_for(cp) {
      Some(f) => out.push(f)
      None =>
        raise UiError::Unsupported(
          "字符 U+\{cp_hex(cp)}（\{context}）在所有字体里都没有字形",
        )
    }
  }
  out
}

///|
/// 码点 → 大写十六进制（`Char::from_int` 拼出来，core 没有 Int 的 to_hex）。
fn cp_hex(cp : Int32) -> String {
  let mut out = ""
  let mut v = cp
  if v == 0 {
    return "0"
  }
  while v > 0 {
    let d = v % 16
    let ch = if d < 10 {
      (48 + d).unsafe_to_char()
    } else {
      (55 + d).unsafe_to_char()
    }
    out = ch.to_string() + out
    v = v / 16
  }
  out
}
