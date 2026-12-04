///|
/// 本机已装字族名（`T484`）：一次枚举、按行拆分。空数组 = 本平台缺席或
/// 枚举失败，调用方仍可退回 4 档预设。
extern "c" fn c_font_families() -> Bytes = "moonui_native_font_families"

///|
/// 枚举本机已装字族（UTF-8，`\n` 分隔）。顺序由平台枚举决定，不排序——
/// 面板只负责分页展示，选中的名字按原样回传后端。
pub fn font_families() -> Array[String] {
  let text = @utf8.decode_lossy(c_font_families())
  let out : Array[String] = []
  for name in text.split("\n") {
    if name.length() > 0 {
      out.push(name.to_owned())
    }
  }
  out
}
