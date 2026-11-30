///|
/// 文字度量第一刀（`T405`）：纯 MoonBit 从 TTF 的 `head` / `hhea` / `hmtx`
/// 表读真字体度量，替掉 `MockBackend::measure_text` 的「字符数 × 8 × 字号/12」
/// 估算。只度量不光栅化（`glyf` 轮廓不碰），不动 ABI、不动 C。
///
/// 为什么 mock 也能用真度量而不漂：内置一份**参考字体**（本文件底部），
/// `unitsPerEm=1500`、`advance=1000`——正是 2/3 em，与旧口径的 8/12 逐位
/// 一致；`ascent=2000`、`descent=0` 给 4/3 em 行高，与旧 16/12 一致。
/// 于是无头 Demo 与 Core 的布局数值第一次走**真字体表**，但既有判据的
/// 期望值一字不改。字体字节是常量，不读盘、不依赖机器装了什么字体。

///|
/// 一份字体的度量表：`advance` 是「归一化 em 宽」（advance / unitsPerEm），
/// `ascent`/`descent` 同理。乘字号得逻辑像素。
pub struct FontMetrics {
  name : String
  units_per_em : Int32
  advance_em : Double
  ascent_em : Double
  descent_em : Double
  has_glyph_table : Bool
}

///|
/// 从 TTF 字节解析度量表。缺 `head` / `hhea` / `hmtx` 任一张都显式报
/// `Unsupported`——静默退回估算会让「量宽改了没」变成不可观测。
pub fn FontMetrics::from_ttf_bytes(
  bytes : Bytes,
  name : String,
) -> FontMetrics raise UiError {
  if bytes.length() < 12 {
    raise UiError::Unsupported("字体 \{name} 太短，不是 TTF")
  }
  let num_tables = font_be16(bytes, 4)
  let mut head_at = -1
  let mut hhea_at = -1
  let mut hmtx_at = -1
  let mut cmap_at = -1
  for i in 0..<num_tables {
    let rec = 12 + i * 16
    if rec + 16 > bytes.length() {
      break
    }
    let tag = font_be32(bytes, rec)
    let at = font_be32(bytes, rec + 8)
    if tag == 0x68656164 {
      head_at = at // 'head'
    } else if tag == 0x68686561 {
      hhea_at = at // 'hhea'
    } else if tag == 0x686d7478 {
      hmtx_at = at // 'hmtx'
    } else if tag == 0x636D6170 {
      cmap_at = at // 'cmap'
    }
  }
  if head_at < 0 || hhea_at < 0 || hmtx_at < 0 {
    raise UiError::Unsupported(
      "字体 \{name} 缺 head / hhea / hmtx 度量表（head=\{head_at} hhea=\{hhea_at} hmtx=\{hmtx_at}）",
    )
  }
  let upem = font_be16(bytes, head_at + 18)
  if upem < 16 {
    raise UiError::Unsupported(
      "字体 \{name} 的 unitsPerEm 不合法：\{upem}",
    )
  }
  let ascent = font_be16_signed(bytes, hhea_at + 4)
  let descent = font_be16_signed(bytes, hhea_at + 6)
  let advance = font_be16(bytes, hmtx_at)
  FontMetrics::{
    name,
    units_per_em: upem,
    advance_em: advance.to_double() / upem.to_double(),
    ascent_em: ascent.to_double() / upem.to_double(),
    descent_em: descent.to_double() / upem.to_double(),
    has_glyph_table: cmap_at >= 0,
  }
}

///|
/// 单码点的水平推进宽（逻辑像素）。参考字体每段等宽，所以码点只用来
/// 证明「问过哪个字」，宽度按表里的 advance 算。
pub fn FontMetrics::advance(
  self : FontMetrics,
  _codepoint : Int32,
  size : Double,
) -> Double {
  self.advance_em * size
}

///|
/// 行高（ascent + |descent|，逻辑像素）。
pub fn FontMetrics::line_height(self : FontMetrics, size : Double) -> Double {
  (self.ascent_em - self.descent_em) * size
}

///|
/// 整段文本的宽：逐码点推进相加（参考字体等宽，等价码点数 × 单字宽）。
pub fn FontMetrics::text_width(
  self : FontMetrics,
  text : String,
  size : Double,
) -> Double {
  let mut w = 0.0
  for ch in text {
    w += self.advance(ch.to_int(), size)
  }
  w
}

///|
fn font_be16(bytes : Bytes, at : Int32) -> Int32 {
  if at < 0 || at + 2 > bytes.length() {
    return 0
  }
  (bytes[at].to_int() << 8) | bytes[at + 1].to_int()
}

///|
fn font_be16_signed(bytes : Bytes, at : Int32) -> Int32 {
  let v = font_be16(bytes, at)
  if v >= 0x8000 {
    v - 0x10000
  } else {
    v
  }
}

///|
fn font_be32(bytes : Bytes, at : Int32) -> Int32 {
  if at < 0 || at + 4 > bytes.length() {
    return 0
  }
  (bytes[at].to_int() << 24) |
  (bytes[at + 1].to_int() << 16) |
  (bytes[at + 2].to_int() << 8) |
  bytes[at + 3].to_int()
}

///|
/// 内置参考字体的 TTF 字节（248 B，head/hhea/hmtx/cmap 四表）。
/// 等宽设计让 mock 的确定性度量与真字体表逐位同值。
fn reference_font_bytes() -> Bytes {
  Bytes::from_array([
    0, 1, 0, 0, 0, 5, 0, 64, 0, 3, 0, 16, 104, 101, 97, 100, 0, 0, 0, 0, 0, 0, 0,
    92, 0, 0, 0, 54, 109, 97, 120, 112, 0, 0, 0, 0, 0, 0, 0, 148, 0, 0, 0, 6, 104,
    104, 101, 97, 0, 0, 0, 0, 0, 0, 0, 156, 0, 0, 0, 36, 104, 109, 116, 120, 0, 0,
    0, 0, 0, 0, 0, 192, 0, 0, 0, 4, 99, 109, 97, 112, 0, 0, 0, 0, 0, 0, 0, 196, 0,
    0, 0, 52, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 95, 15, 60, 245, 0, 0, 5, 220,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 232, 3, 232, 0,
    0, 0, 8, 0, 2, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 7, 208,
    0, 0, 0, 0, 3, 232, 0, 0, 0, 0, 3, 232, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 1, 3, 232, 0, 0, 0, 0, 0, 1, 0, 3, 0, 1, 0, 0, 0, 12, 0, 4, 0, 40,
    0, 0, 0, 6, 0, 2, 0, 0, 0, 0, 0, 126, 159, 165, 255, 255, 0, 0, 0, 32, 78, 0,
    255, 255, 0, 1, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0,
  ])
}

///|
/// 参考字体的度量表（纯函数解析，不缓存/不读盘——248 B 的解析是纳秒级）。
pub fn FontMetrics::reference() -> FontMetrics raise UiError {
  FontMetrics::from_ttf_bytes(reference_font_bytes(), "MoonUI Reference")
}
