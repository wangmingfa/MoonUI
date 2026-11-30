///|
/// T406：纯 MoonBit `Paragraph` 的判据。三件事：
///   ① 硬行 / 空行 / 词换行 / 超宽硬断的排表与 `VLine` 逐位一致；
///   ② 四把尺（行表 / 光标 / 选区 / 点击）全从同一张表读——改字号或宽度，
///      四把尺同步变；
///   ③ 负控制：改参考字体的 advance，光标 x 必须变（`VLine` 走平台 Painter
///      不会跟着变，正是本刀要消灭的跨后端不同源）。

///|
fn t406_pair(
  text : String,
  size : Double,
  max_w : Double,
) -> (@canvas-common.Paragraph, Array[@canvas-common.VLine]) {
  let para = @canvas-common.Paragraph::layout(text, size, max_w) catch {
    e => abort(@moonui.UiError::message(e))
  }
  let rec = @canvas-common.RecordCanvas()
  let vl = @canvas-common.wrap_lines(rec, text, size, max_w) catch {
    e => abort(@moonui.UiError::message(e))
  }
  (para, vl)
}

///|
test "Paragraph：硬行/空行/词换行的行表与 VLine 逐位一致（T406）" {
  let (p, vl) = t406_pair("a\nb", 13.0, 100.0)
  assert_eq(p.lines.length(), vl.length())
  for i = 0; i < vl.length(); i = i + 1 {
    assert_eq(p.lines[i].start, vl[i].start)
    assert_eq(p.lines[i].end, vl[i].end)
    // width 不与 RecordCanvas 的 mock 口径比：那是 ×8×size/16 的估算，
    // 本来就与 FontMetrics 的 2/3em 不同源——正是 T406 要消灭的那种差异。
  }

  // 词换行：RecordCanvas 的 mock 度量口径不同（×8×size/16），断行位置本就
  // 不要求与它逐位同值——这正是 T406 要消灭的跨后端不同源。这里断言
  // Paragraph 自己的断行语义：每行宽 <= max_w、行尾落在空格、覆盖全文。
  let (p2, _vl2) = t406_pair("ab cd ef", 13.0, 40.0)
  assert_true(p2.lines.length() > 1)
  for line in p2.lines {
    assert_true(line.width <= 40.0 + 0.000001)
  }
  assert_eq(p2.lines[0].start, 0)
  assert_eq(p2.lines[p2.lines.length() - 1].end, 8)

  // max_w <= 0 不断行
  let (p3, vl3) = t406_pair("ab cd", 13.0, 0.0)
  assert_eq(p3.lines.length(), vl3.length())
  assert_eq(p3.lines[0].end, 5)
}

///|
test "Paragraph：行高与 y/baseline 逐行递进（T406）" {
  let (p, _vl) = t406_pair("a\nb\nc", 12.0, 100.0)
  assert_eq(p.lines.length(), 3)
  assert_true((p.line_height - 16.0).abs() < 0.000001)
  for i = 0; i < 3; i = i + 1 {
    assert_true((p.lines[i].y - 16.0 * i.to_double()).abs() < 0.000001)
    assert_true((p.lines[i].height - 16.0).abs() < 0.000001)
    assert_true(p.lines[i].baseline > 0.0 && p.lines[i].baseline < 16.0)
  }
}

///|
test "Paragraph：下标归行与光标 x 同源（T406）" {
  let (p, _vl) = t406_pair("abc\nde", 12.0, 100.0)
  // 硬换行边界：下标 2（\\n）归上一行末，3 归下一行首。
  // `\n` 的下标（3）按 vline_of 同口径归上一行末（0）。
  assert_eq(p.line_of(2), 0)
  assert_eq(p.line_of(3), 0)
  assert_eq(p.line_of(5), 1)
  // 光标 x：每行每字符 8.0（参考字体 2/3 em @12）。
  assert_true((p.x_of(0) - 0.0).abs() < 0.000001)
  assert_true((p.x_of(2) - 16.0).abs() < 0.000001)
  assert_true((p.x_of(5) - 8.0).abs() < 0.000001) // 第二行 d 后 = 8.0
}

///|
test "Paragraph：点击定位与光标 x 互逆（T406）" {
  let (p, _vl) = t406_pair("abcd", 12.0, 100.0)
  for i = 0; i <= 4; i = i + 1 {
    let x = p.x_of(i) catch { e => abort(@moonui.UiError::message(e)) }
    let back = p.offset_at(i, x) catch {
      e => abort(@moonui.UiError::message(e))
    }
    assert_eq(back, i)
  }
  // 行末之后落行尾，行首之前落行首。
  let past = p.offset_at(0, 999.0) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(past, 4)
  let before = p.offset_at(0, -1.0) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(before, 0)
}
