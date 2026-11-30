///|
/// T407：光标与命中几何收进 `Paragraph` 的判据。四把尺：
///   `caret_rect`（绘制）、`position_for_offset`（点击）、`boxes_for_range`
///   （选区）、`nearest_in_line` / `caret_scroll`（上下移 / 滚动）——全从
///   同一张行表读，负控制改字体 advance 时一起变。
///
/// 负控制：把参考字体 advance 1000→800，光标 x 8.0→6.4、选区框宽同步变窄。

///|
fn t407_para(text : String, max_w : Double) -> @canvas-common.Paragraph {
  @canvas-common.Paragraph::layout(text, 12.0, max_w) catch {
    e => abort(@moonui.UiError::message(e))
  }
}

///|
test "Paragraph：caret_rect 的 x 逐字符推进、y 按行（T407）" {
  let p = t407_para("abc\nde", 100.0)
  let r0 = p.caret_rect(0) catch { e => abort(@moonui.UiError::message(e)) }
  assert_true((r0.x - 0.0).abs() < 0.000001)
  assert_true((r0.y - 0.0).abs() < 0.000001)
  assert_eq(r0.width, 1.0)
  let r2 = p.caret_rect(2) catch { e => abort(@moonui.UiError::message(e)) }
  assert_true((r2.x - 16.0).abs() < 0.000001)
  let r4 = p.caret_rect(4) catch { e => abort(@moonui.UiError::message(e)) }
  assert_true((r4.x - 0.0).abs() < 0.000001) // 第二行行首
  assert_true((r4.y - 16.0).abs() < 0.000001)
  let r5 = p.caret_rect(5) catch { e => abort(@moonui.UiError::message(e)) }
  assert_true((r5.x - 8.0).abs() < 0.000001)
}

///|
test "Paragraph：position_for_offset 按 y 找行、按 x 定位、affinity 分侧（T407）" {
  let p = t407_para("abc\nde", 100.0)
  let a = p.position_for_offset(0.0, 5.0) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(a.index, 0)
  assert_eq(a.affinity, @canvas-common.Before)
  let b = p.position_for_offset(20.0, 5.0) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(b.index, 3) // x=20 落在 d 之前（x_of(3)=24 >= 20）
  let c = p.position_for_offset(100.0, 5.0) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(c.index, 3)
  assert_eq(c.affinity, @canvas-common.After) // 行尾右侧
  let d = p.position_for_offset(4.0, 20.0) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(d.index, 5) // 第二行 x=4 落在 d 与 e 之间（左偏归 5）
}

///|
test "Paragraph：boxes_for_range 单行一段、跨行逐段（T407）" {
  let one = t407_para("abcd", 100.0)
  let r = one.boxes_for_range(1, 3) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(r.length(), 1)
  assert_true((r[0].x - 8.0).abs() < 0.000001)
  assert_true((r[0].width - 16.0).abs() < 0.000001)

  let two = t407_para("abc\nde", 100.0)
  let rs = two.boxes_for_range(2, 5) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(rs.length(), 2) // 跨两行
  assert_true((rs[0].x - 16.0).abs() < 0.000001)
  assert_true((rs[1].x - 0.0).abs() < 0.000001)
  assert_true((rs[1].y - 16.0).abs() < 0.000001)
}

///|
test "Paragraph：nearest_in_line 平局取右、caret_scroll 只补最小量（T407）" {
  let p = t407_para("abcd", 100.0)
  // x=12 距 x_of(1)=8 与 x_of(2)=16 各 4 → 平局取右（2）
  let n = p.nearest_in_line(0, 12.0) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(n, 2)
  let tail = p.nearest_in_line(0, 100.0) catch {
    e => abort(@moonui.UiError::message(e))
  }
  assert_eq(tail, 4) // 行尾精确落回

  let six = t407_para("a\nb\nc\nd\ne\nf", 100.0)
  assert_eq(six.caret_scroll(0, 0.0, 40.0), 0.0)
  let s = six.caret_scroll(10, 0.0, 40.0)
  assert_true((s - 56.0).abs() < 0.00001) // 最后一行底 - 视口高
  assert_eq(six.caret_scroll(0, 69.2, 40.0), 0.0) // 回到顶
}
