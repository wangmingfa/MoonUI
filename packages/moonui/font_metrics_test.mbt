///|
/// T405：文字度量第一刀的判据。两件事：
///   ① `FontMetrics` 真从 TTF 的 head/hhea/hmtx 读 advance/行高，不是估算；
///   ② `MockBackend::measure_text` 走这张表，数值与旧口径逐位一致（既有
///      536 项 Core/Widgets 判据是回归网）。
///
/// 负控制：改内置字体的 `hmtx` advance（1000→800），单字宽必须从 8.0 变
/// 6.4；或改 `head` 的 unitsPerEm，判据必须红。改的是语义不是符号。

///|
test "文字度量：内置字体从 TTF 表读出 advance/行高（T405）" {
  let font = @moonui.FontMetrics::reference() catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(font.name, "MoonUI Reference")
  assert_eq(font.units_per_em, 1500)
  // 1000/1500 = 2/3 em：12px 字号下一个字 8.0 宽。
  assert_true((font.advance(0x41, 12.0) - 8.0).abs() < 0.000001)
  assert_true((font.advance(0x4E2D, 12.0) - 8.0).abs() < 0.000001) // CJK 也覆盖
  // 2000/1500 = 4/3 em：12px 字号行高 16.0。
  assert_true((font.line_height(12.0) - 16.0).abs() < 0.000001)
  assert_true((font.text_width("Size me", 12.0) - 56.0).abs() < 0.000001)
}

///|
test "文字度量：MockBackend 的 measure_text 走真字体表（T405）" {
  let b = @moonui.MockBackend()
  let (w, h) = @moonui.Backend::measure_text(b, "Size me", 12.0, false) catch {
    e => abort(@moonui.UiError::message(e))
  }
  // 与旧口径逐位一致：7 字 × 8.0 = 56.0，行高 16.0。
  assert_eq(w, 56.0)
  assert_eq(h, 16.0)
  let (wb, hb) = @moonui.Backend::measure_text(b, "ab", 12.0, true) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(wb, 20.0) // 2 × 8.0 × 1.25
  assert_eq(hb, 16.0)
}

///|
test "文字度量：坏字体显式报错，不静默退回估算（T405）" {
  let msg : String? = try {
    let _ = @moonui.FontMetrics::from_ttf_bytes(
      Bytes::from_array([0, 1, 0]),
      "坏档",
    )
    None
  } catch {
    e => Some(@moonui.UiError::message(e))
  }
  let m = match msg {
    Some(m) => m
    None => abort("坏字体必须报错")
  }
  assert_true(m.contains("太短"))
}
