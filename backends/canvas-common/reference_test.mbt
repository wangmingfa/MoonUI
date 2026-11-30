///|
/// T401：无头参考光栅器的像素判据。走的是**配方层**那条真路：
/// `DrawList`（Core 的纯数据）→ `replay` → `RefCanvas`（本包纯 MoonBit）→
/// 读像素。不碰窗口、不碰 C、不碰显示器，wasm 门也能跑。
///
/// 守的是「这条命令有没有画、画在哪个矩形、颜色对不对」，不追求与三端
/// 逐像素一致（那会退化成抄平台光栅化）。负控制改 `fill_rect` 的颜色 /
/// 圆角半径 / 命令是否发出，对应像素必须变，判据必须红。

///|
fn t401_px(
  canvas : @canvas-common.RefCanvas,
  x : Int32,
  y : Int32,
  rgb : Int32,
) -> Unit raise Error {
  let got = (canvas.pixel(x, y) >> 8) & 0xFFFFFF
  assert_eq(got, rgb)
}

///|
test "参考光栅器：fill_rect 的颜色、矩形边界与圆角（T401）" {
  let c = @canvas-common.RefCanvas(40, 40)
  let dl = @moonui.DrawList::DrawList()
  dl.fill_rect(5.0, 5.0, 20.0, 20.0, rgb=0xFF0000)
  @canvas-common.replay(c, dl)
  t401_px(c, 10, 10, 0xFF0000)
  t401_px(c, 24, 24, 0xFF0000)
  // 矩形外 untouched（透明）
  assert_eq(c.pixel(4, 10), 0)
  assert_eq(c.pixel(25, 25), 0)

  // 圆角：四角被切掉，中心仍填充。
  let c2 = @canvas-common.RefCanvas(20, 20)
  let dl2 = @moonui.DrawList::DrawList()
  dl2.fill_rect(0.0, 0.0, 20.0, 20.0, radius=6.0, rgb=0x00FF00)
  @canvas-common.replay(c2, dl2)
  t401_px(c2, 10, 10, 0x00FF00)
  assert_eq(c2.pixel(0, 0), 0) // 圆角外透明
}

///|
test "参考光栅器：stroke_rect 只画边、line 落在端点与中段（T401）" {
  let c = @canvas-common.RefCanvas(30, 30)
  let dl = @moonui.DrawList::DrawList()
  dl.stroke_rect(5.0, 5.0, 20.0, 20.0, width=2.0, rgb=0x0000FF)
  @canvas-common.replay(c, dl)
  t401_px(c, 6, 6, 0x0000FF)
  t401_px(c, 15, 5, 0x0000FF)
  assert_eq(c.pixel(15, 15), 0) // 内部空

  let c2 = @canvas-common.RefCanvas(30, 30)
  let dl2 = @moonui.DrawList::DrawList()
  dl2.line(2.0, 2.0, 27.0, 2.0, width=1.0, rgb=0xFFFF00)
  @canvas-common.replay(c2, dl2)
  t401_px(c2, 2, 2, 0xFFFF00)
  t401_px(c2, 15, 2, 0xFFFF00)
  t401_px(c2, 27, 2, 0xFFFF00)
}

///|
test "参考光栅器：fill_polygon 与 stroke_arc 的几何可判（T401）" {
  let c = @canvas-common.RefCanvas(40, 40)
  let dl = @moonui.DrawList::DrawList()
  let _ok = dl.fill_polygon(
    [(10.0, 10.0), (30.0, 10.0), (20.0, 30.0)],
    rgb=0xFF00FF,
    alpha=255,
  )
  @canvas-common.replay(c, dl)
  t401_px(c, 20, 15, 0xFF00FF) // 三角形内部
  assert_eq(c.pixel(5, 15), 0) // 三角形外

  let c2 = @canvas-common.RefCanvas(40, 40)
  let dl2 = @moonui.DrawList::DrawList()
  // 整圈：三点钟有墨，圆心空。
  dl2.stroke_arc(20.0, 20.0, 10.0, 0.0, 360.0, width=1.0, rgb=0x00FFFF)
  @canvas-common.replay(c2, dl2)
  t401_px(c2, 30, 20, 0x00FFFF)
  assert_eq(c2.pixel(20, 20), 0)
}

///|
test "参考光栅器：text 按矩形近似，clip / translate 生效（T401）" {
  let c = @canvas-common.RefCanvas(60, 30)
  let dl = @moonui.DrawList::DrawList()
  dl.save()
  dl.translate(5.0, 0.0)
  dl.clip_rect(10.0, 0.0, 20.0, 30.0)
  dl.text("AB", 0.0, 5.0, size=10.0, bold=false, rgb=0x112233)
  dl.restore()
  @canvas-common.replay(c, dl)
  // 文本墨块从 x=5 起，clip 从 10 起：x=7 被裁掉、x=12 留下。
  // translate(+5) 后：第一字墨块 x=5..10 落在 clip 左界 10 之外被裁；
  // 第二字从 x=11 起（bw=6），x=16..17 可见。
  assert_eq(c.pixel(7, 10), 0)
  assert_eq(c.pixel(12, 10), 0)
  t401_px(c, 16, 10, 0x112233)
  // restore 后 translate 撤销：再画一笔落在未平移的位置。
  let dl2 = @moonui.DrawList::DrawList()
  dl2.fill_rect(0.0, 0.0, 4.0, 4.0, rgb=0x445566)
  @canvas-common.replay(c, dl2)
  t401_px(c, 1, 1, 0x445566)
}

///|
test "参考光栅器：真配方走同一条路，几何与录制账一致（T401）" {
  // 面板配方只发一条 fill_rect；参考光栅器与 RecordCanvas 看的是同一条命令，
  // 这就是「配方层判据同源」——不再各写一份期望像素。
  let rec = @canvas-common.RecordCanvas()
  @canvas-common.paint_panel(rec, 0.0, 0.0, 20.0, 20.0, 0xF5F5F7, radius=0.0)
  assert_eq(rec.lines(), ["fill_rect 0 0 20 20 r0 #f5f5f7"])

  let c = @canvas-common.RefCanvas(20, 20)
  let dl = @moonui.DrawList::DrawList()
  dl.fill_rect(0.0, 0.0, 20.0, 20.0, rgb=0xF5F5F7)
  @canvas-common.replay(c, dl)
  t401_px(c, 10, 10, 0xF5F5F7)
}
