///|
/// 等宽数字排布（`T419`，网页 `font-variant-numeric: tabular-nums`）的账。
///
/// 为什么这段账在 MoonBit 算、不靠平台的字体特性：平台的"等宽数字"开关对
/// 本机装的 Inter 是**空操作**。2026-11-28 用独立探针实测过 AppKit 的
/// `NSFontFeatureSettingsAttribute`（`NSFontFeatureTypeIdentifierKey` =
/// `kNumberSpacingType`(6)、`NSFontFeatureSelectorIdentifierKey` =
/// `kMonospacedNumbersSelector`(0)，两者都设上了）——"11" 的宽度仍是
/// 10.168457，一字不变；换 CoreText 的 `kCTFontTraitMonoSpace` 也不产生
/// 可用的数字变体。而 Inter 自带的 `.numr` 变体反而更**窄**（"1" 0.2632em，
/// 比比例的 0.4067em 还小），根本不是 tabular 数字。所以 tabular 只能按账画。
///
/// 账本身的规则很单纯，也正是 CSS 的语义：
///   - 数字串的推进 = 数字个数 × "0" 的宽（所有数字同宽，取 "0" 为准）；
///   - 非数字串（中文、标点、拉丁字母）照自己的自然宽度走，不拆开——
///     否则会把中文与拉丁字之间的排版交还给平台之外，得不偿失。
/// 字形轮廓一律不变，只改推进：这就是 tabular 数字与比例数字的唯一差别。

///|
/// ASCII 十进制数字（`'0'..='9'`）。只有它们参与等宽——CSS 的
/// `tabular-nums` 也只对 0-9 生效，全宽/半角数字都另说。
fn is_ascii_digit(c : Char) -> Bool {
  let i = c.to_int()
  i >= 48 && i <= 57
}

///|
/// 按"每个数字单独成段 / 非数字串整段"把一段文字切开，返回
/// (段文字, 这段是不是数字)。
///
/// 为什么数字必须**逐字**成段：把 "11" 当成一段交给平台，平台会用字体的
/// **比例**推进排它（Inter 的 "1" 0.4067em），整段的推进是账本上
/// 2×"0" 宽、段内却是 2×0.4067em——段内与段间两套推进，字形就散在原地不动。
/// 逐字成段后每个数字各自落到 "0" 宽的笔位上，段内段间同一套账。
///
/// 非数字仍然连成整段交给平台（"月26日" 里的 "月" 与 "日" 各自成段，因为中间
/// 隔着数字；若相邻的中文连排则整串成一段）：CJK 与拉丁的字距是平台算的，
/// 拆到平台之外得不偿失。
/// 一段 "11月26日" 因此切成 6 段："1"、"1"、"月"、"2"、"6"、"日"。
pub fn tabular_runs(text : String) -> Array[(String, Bool)] {
  let out = Array::make(0, ("", false))
  let mut seg = ""
  let mut digit = false
  for c in text.to_array() {
    let s = c.to_string()
    let is_d = is_ascii_digit(c)
    if seg != "" && digit != is_d {
      out.push((seg, digit))
      seg = s
    } else if seg == "" {
      seg = s
    } else if is_d {
      // 数字段里再切一刀：段内不留两个数字
      out.push((seg, true))
      seg = s
    } else {
      seg = seg + s
    }
    digit = is_d
  }
  if seg != "" {
    out.push((seg, digit))
  }
  out
}

///|
/// 这一段在等宽数字排布下占多少宽：数字段一律按 "0" 的宽，非数字段用
/// 调用方量出来的自然宽 `seg_w`（与 `zero_w` 同一单位）。
///
/// 这一条规则只写在这里，绘制与度量都来调——两边各写一份就是两处
/// 换算，迟早对不上。
pub fn tabular_run_advance(
  run : (String, Bool),
  zero_w : Double,
  seg_w : Double,
) -> Double {
  if run.1 {
    zero_w
  } else {
    seg_w
  }
}
