///|
/// T408：字形回退的判据。全部走公共 API（`@moonui.FontFace` / `FontFallbackChain`），
/// 字体字节是**测试夹具**——两份最小 TTF，只含必要的 `cmap` format 4 子表：
///   - `main`：A..Z → glyph 1..26，▶(U+25B6) → glyph 27；**没有 ⟳(U+27F3)**
///   - `fallback`：只有 ⟳(U+27F3) → glyph 5
///
/// 负控制：把 `fallback` 的 glyph id 改成 0（`.notdef`），`check_text("A⟳")` 必须
/// 从绿变红、错误点名 U+27F3；另一种负控制是回退链只留主字体。两种都改语义，
/// 不是改符号。

///|
/// 把 raise 收成语明（§33 既有测试形状，与 api_test.mbt 的 error_of 同形）。
fn t408_error_of(body : () -> Unit raise @moonui.UiError) -> String? {
  let out : String? = try {
    body()
    None
  } catch {
    e => Some(@moonui.UiError::message(e))
  }
  out
}

///|
fn t408_main_ttf() -> Bytes {
  Bytes::from_array([
    0, 1, 0, 0, 0, 1, 0, 16, 0, 0, 0, 0, 99, 109, 97, 112, 0, 0, 0, 0, 0, 0, 0, 28,
    0, 0, 0, 52, 0, 0, 0, 1, 0, 3, 0, 1, 0, 0, 0, 12, 0, 4, 0, 40, 0, 0, 0, 6, 0,
    2, 0, 0, 0, 0, 0, 90, 37, 182, 255, 255, 0, 0, 0, 65, 37, 182, 255, 255, 255,
    192, 218, 101, 0, 1, 0, 0, 0, 0, 0, 0,
  ])
}

///|
fn t408_fallback_ttf() -> Bytes {
  Bytes::from_array([
    0, 1, 0, 0, 0, 1, 0, 16, 0, 0, 0, 0, 99, 109, 97, 112, 0, 0, 0, 0, 0, 0, 0, 28,
    0, 0, 0, 44, 0, 0, 0, 1, 0, 3, 0, 1, 0, 0, 0, 12, 0, 4, 0, 32, 0, 0, 0, 4, 0,
    2, 0, 0, 0, 0, 39, 243, 255, 255, 0, 0, 39, 243, 255, 255, 216, 18, 0, 1, 0,
    0, 0, 0,
  ])
}

///|
/// 把 raise 收成 Option（构造夹具用；abort 与返回同型）。
fn t408_face(bytes : Bytes, name : String) -> @moonui.FontFace {
  @moonui.FontFace::from_ttf_bytes(bytes, name) catch {
    e => abort(@moonui.UiError::message(e))
  }
}

///|
fn t408_pair() -> (
  @moonui.FontFallbackChain,
  @moonui.FontFace,
  @moonui.FontFace,
) {
  let main = t408_face(t408_main_ttf(), "Main")
  let fb = t408_face(t408_fallback_ttf(), "Fallback")
  (@moonui.FontFallbackChain::new(main, [fb]), main, fb)
}

///|
test "字形回退：has_glyph 认 cmap 段内字形，段外与 .notdef 都没有（T408）" {
  let (_chain, main, fb) = t408_pair()
  // 段内线性映射：A(0x41)→glyph 1，Z(0x5A)→glyph 26。
  assert_true(main.has_glyph(0x41))
  assert_true(main.has_glyph(0x5A))
  assert_true(main.has_glyph(0x25B6))
  // 段外（cmap 里根本没有这段）、以及回退字体自己的段外。
  assert_false(main.has_glyph(0x27F3))
  assert_false(main.has_glyph(0x61)) // 小写 a 不在这份夹具里
  assert_false(fb.has_glyph(0x41))
  assert_true(fb.has_glyph(0x27F3))
}

///|
test "字形回退：face_for 按声明序落到第一族能画的字体（T408）" {
  let (chain, main, fb) = t408_pair()
  match chain.face_for(0x41) {
    Some(f) => assert_eq(f.name, main.name)
    None => abort("A 明明在主字体里")
  }
  match chain.face_for(0x27F3) {
    Some(f) => assert_eq(f.name, fb.name)
    None => abort("⟳ 应该在回退字体里")
  }
  assert_true(chain.face_for(0x1F600) is None) // emoji 两族都没有
}

///|
test "字形回退：排版期逐码点报缺字，点名码点与上下文（T408）" {
  let (chain, _main, _fb) = t408_pair()
  let runs = chain.check_text("A⟳", "测试文案") catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(runs.length(), 2)
  assert_eq(runs[0].name, "Main")
  assert_eq(runs[1].name, "Fallback")

  // 一个码点都没有 → 报错，且消息里同时有 U+27F3 与上下文。
  // 回退链耗尽：只给主字体（没有 ⟳），排版期必须报错。
  let main_only = @moonui.FontFallbackChain::new(_main, [])
  let msg = t408_error_of(() => {
    let _ = main_only.check_text("⟳", "重扫按钮")
  })
  assert_true(msg is Some(_))
  let m = match msg {
    Some(m) => m
    None => abort("缺字必须报错")
  }
  assert_true(m.contains("27F3"))
  assert_true(m.contains("重扫按钮"))
}

///|
test "字形回退：坏 TTF 显式报错，不静默当成全都有（T408）" {
  let too_short = t408_error_of(() => {
    let _ = @moonui.FontFace::from_ttf_bytes(
      Bytes::from_array([0, 1, 0]),
      "坏档",
    )
  })
  assert_true(too_short is Some(_))
  let short_msg = match too_short {
    Some(m) => m
    None => abort("太短的字体必须报错")
  }
  assert_true(short_msg.contains("太短"))

  // 一份合法的 TTF 头但表目录里没有 cmap。
  let no_cmap = Bytes::from_array([
    0, 1, 0, 0, 0, 1, 0, 16, 0, 0, 0, 0, 104, 101, 97, 100, 0, 0, 0, 0, 0, 0, 0,
    28, 0, 0, 0, 4, 0, 0, 0, 0,
  ])
  let no_cmap_msg = t408_error_of(() => {
    let _ = @moonui.FontFace::from_ttf_bytes(no_cmap, "无 cmap")
  })
  assert_true(no_cmap_msg is Some(_))
  let m2 = match no_cmap_msg {
    Some(m) => m
    None => abort("没有 cmap 的字体必须报错")
  }
  assert_true(m2.contains("没有 cmap"))
}
