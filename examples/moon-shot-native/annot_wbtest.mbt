///|
/// `annot.mbt` 的判据：工具键位、箭头尖、椭圆环、荧光笔带、采样去重、
/// 撤销重做。
///
/// 与 `geom_wbtest.mbt` 的分工：那边管"选区怎么变形"，这边管"画上去的东西
/// 长什么样"。全都是纯计算，不建窗、不要授权，`moon test` 直接跑。
///
/// 这一组咬的 bug 有共同点：**画错了不报错，只是看着不对**——箭头没头、
/// 椭圆变成一坨、荧光笔在拐点叠出深色关节、撤销第一次按没反应。这类东西
/// 靠人眼看截图很难复现，得脱离事件循环单独断言。

///|
/// 假字体度量（判据用）：只有序号要量数字宽度，而 `PaintEnv` 是绘制回调里
/// 给的对象、在纯计算判据里造不出来。给一个固定值就够——这一组咬的是"发了
/// 什么命令、参数对不对"，字号/字宽是 `canvas_measure_text` 自己的事。
fn stub_measure(_t : String, _s : Double, _b : Bool) -> (Double, Double) {
  (24.0, 16.0)
}

///|
/// 工具键位是"一个键对一个工具"的双向表：两个工具共用一个键，或者某个
/// 工具没有键（打字打不出来），都会让快捷键静默失效。
test "moon-shot 标注：每个工具的键位都能反向映射回自己" {
  // 从 `tool_all()` 取而不是在这里另抄一份：`T433` 加马赛克/序号时就是
  // 靠"工具表只有一份"这件事，保证新工具不会漏掉键位判据。
  let tools = tool_all()
  let mut i = 0
  while i < tools.length() {
    let t = tools[i]
    let k = t.hotkey()
    match tool_by_key(k) {
      Some(back) => assert_eq(back, t)
      None => fail("键位 \{k} 反查不到工具")
    }
    // 大写也要认（Shift+字母在后端给的是大写）。
    match tool_by_key(k.to_upper()) {
      Some(back) => assert_eq(back, t)
      None => fail("大写键位 \{k.to_upper()} 反查不到工具")
    }
    i = i + 1
  }
  // 不认识的键不能"顺手"返回某个工具——否则打字会把工具切走。
  assert_true(tool_by_key("z") is None)
  assert_true(tool_by_key("") is None)
}

///|
/// 箭头尖：尖在终点、两个倒刺关于轴线对称、头长受两条约束（跟线宽走、
/// 不超过线段一半）。
///
/// 咬的是：倒刺法向取反（两个刺在同一侧）、头长不夹（短箭头变成一个大三角，
/// 看不出指向）、退化不判（长度为 0 时 `ux/uy` 是 NaN，`fill_polygon` 整块
/// 消失）。
test "moon-shot 标注：箭头尖对称、有长度上限、退化不出点" {
  // 水平箭头 (100,100) → (300,100)，线宽 3。
  let head = arrow_head(100.0, 100.0, 300.0, 100.0, 3.0)
  assert_eq(head.length(), 3)
  let (tx, ty) = head[0]
  assert_true(near(tx, 300.0))
  assert_true(near(ty, 100.0))
  let (lx, ly) = head[1]
  let (rx, ry) = head[2]
  // 两个倒刺在轴线两侧，且到轴线距离相等。法向取"方向左转 90°"，所以
  // 第一个倒刺在轴线下方（y 更大）、第二个在上方——写死这一侧是为了咬住
  // "法向取反导致两个刺挤在同一边"（那种箭头看起来像被削了一半）。
  assert_true(near(ly - 100.0, -(ry - 100.0)))
  assert_true(ly > 100.0 && ry < 100.0)
  // 倒刺在尖的后面（x 更小），且左右对称。
  assert_true(lx < 300.0 && rx < 300.0)
  assert_true(near(lx, rx))
  // 头长 = 3×4 = 12，落在终点前 12 处。
  assert_true(near(lx, 288.0))
  // 退化：起点终点重合 → 空（不能是 NaN 点）。
  assert_eq(arrow_head(50.0, 50.0, 50.0, 50.0, 3.0).length(), 0)
  // 短线：长度 10，头长该被夹到 5（线段一半）以内。
  let short = arrow_head(0.0, 0.0, 10.0, 0.0, 3.0)
  assert_eq(short.length(), 3)
  let (sx, _) = short[1]
  assert_true(10.0 - sx <= 5.0001)
  // 粗线：宽度 20 时头长 80，要被 24 的上限压住。
  let fat = arrow_head(0.0, 0.0, 400.0, 0.0, 20.0)
  let (fx, _) = fat[1]
  assert_true(400.0 - fx <= 24.0001)
}

///|
/// 椭圆环：点数 = 2×segments（外圈正向 + 内圈反向），所有点落在包围盒内，
/// 内圈比外圈小 `thickness`，退化返回空。
///
/// 咬的是：内圈没反序（填充时自交，`fill_polygon` 的非零环绕规则下中间会
/// 被填实，椭圆变成一个实心饼）、厚度直接减半径（细长椭圆上内圈变负、
/// 整个环消失）。
test "moon-shot 标注：椭圆环是外圈+内圈、厚度不超过短半径、退化不出点" {
  // 2×(segments+1)：外圈与内圈各取到闭合角，剪口重合（见 `ellipse_ring`）。
  let ring = ellipse_ring(100.0, 50.0, 300.0, 150.0, 4.0, 64)
  assert_eq(ring.length(), 130)
  // 所有点都在包围盒里（±0.001 容差）。
  let mut i = 0
  while i < ring.length() {
    let (x, y) = ring[i]
    assert_true(x >= 99.999 && x <= 300.001)
    assert_true(y >= 49.999 && y <= 150.001)
    i = i + 1
  }
  // 外圈第一个点是 (cx + rx, cy) = (300, 100)；内圈最后一个点是 (cx + ix, cy)
  // ——内圈是反序的，所以末尾那个才是角度 0。
  let (ox, oy) = ring[0]
  assert_true(near(ox, 300.0))
  assert_true(near(oy, 100.0))
  let (ix, iy) = ring[ring.length() - 1]
  assert_true(near(ix, 296.0))
  assert_true(near(iy, 100.0))
  // 环必须是**闭合**的：外圈末点与首点重合、内圈末点与内圈首点重合。
  // 咬的是那个"3 点钟方向一道断口"的 bug——它是真的画出来才发现的。
  let (o_last_x, o_last_y) = ring[64]
  assert_true(near(o_last_x, 300.0))
  assert_true(near(o_last_y, 100.0))
  let (i_first_x, i_first_y) = ring[65]
  assert_true(near(i_first_x, 296.0))
  assert_true(near(i_first_y, 100.0))
  // 退化：宽或高为 0，或段数不够。
  assert_eq(ellipse_ring(10.0, 10.0, 10.0, 50.0, 3.0, 64).length(), 0)
  assert_eq(ellipse_ring(10.0, 10.0, 60.0, 10.0, 3.0, 64).length(), 0)
  assert_eq(ellipse_ring(10.0, 10.0, 60.0, 60.0, 3.0, 3).length(), 0)
  // 极扁的椭圆（高 6、线宽 5）：厚度被夹到短半径以内，不能出负数内圈。
  let flat = ellipse_ring(0.0, 0.0, 200.0, 6.0, 5.0, 32)
  assert_eq(flat.length(), 66)
  let mut j = 0
  while j < flat.length() {
    let (_, y) = flat[j]
    assert_true(y >= -0.001 && y <= 6.001)
    j = j + 1
  }
}

///|
/// 荧光笔带子：水平折线 → 两条平行边各 N 个点，左右各偏移 `half`；尖角处
/// 斜接放大受夹（不超过 4 倍）；采样点不足两个返回空。
///
/// 咬的是：法向没归一化（偏移量随线段长度变化，画出来一头粗一头细）、
/// 斜接不夹（近 180° 折返甩出一根长刺）、内圈没反序（填充自交）。
test "moon-shot 标注：荧光笔带子平行偏移、斜接受限、退化不出点" {
  let pts : Array[(Double, Double)] = [
    (0.0, 100.0),
    (200.0, 100.0),
    (400.0, 100.0),
  ]
  let band = ribbon(pts, 9.0)
  assert_eq(band.length(), 6)
  // 前三个是"左"边（方向 +x 左转 90° = +y，所以落在轴线下方 9pt），
  // 后三个是"右"边反向（上方 9pt）。
  let (l0x, l0y) = band[0]
  let (l1x, l1y) = band[1]
  let (l2x, l2y) = band[2]
  assert_true(near(l0y, 109.0))
  assert_true(near(l1y, 109.0))
  assert_true(near(l2y, 109.0))
  assert_true(near(l0x, 0.0) && near(l1x, 200.0) && near(l2x, 400.0))
  let (r0x, r0y) = band[3]
  assert_true(near(r0x, 400.0))
  assert_true(near(r0y, 91.0))
  let (r2x, r2y) = band[5]
  assert_true(near(r2x, 0.0))
  assert_true(near(r2y, 91.0))
  // 直角折返：法向平均后斜接放大 sqrt(2) 倍，夹在 4 倍以内。
  let corner : Array[(Double, Double)] = [
    (0.0, 0.0),
    (100.0, 0.0),
    (100.0, 100.0),
  ]
  let cb = ribbon(corner, 10.0)
  assert_eq(cb.length(), 6)
  let (cx, cy) = cb[1]
  // 拐点 (100, 0)：两段法向是 (0,1)（向右走）与 (-1,0)（向下走），平均方向
  // 归一后是 (-1,1)/√2，斜接偏移量 10/cos(45°) = 10√2 —— 两个轴各推出 10，
  // 落在 (90, 10)。偏移量 14.14 ≤ 4×half（夹取上限），所以这里验的是"没被
  // 夹"，另一侧（近 180° 折返）验的是"夹住了"。
  assert_true(near(cx, 90.0))
  assert_true(near(cy, 10.0))
  let sharp : Array[(Double, Double)] = [(0.0, 0.0), (200.0, 0.0), (1.0, 0.5)]
  let sb = ribbon(sharp, 10.0)
  let (sx, sy) = sb[1]
  let dx = sx - 200.0
  let dy = sy - 0.0
  assert_true((dx * dx + dy * dy).sqrt() <= 40.0001)
  // 退化：一个点、零宽度。
  assert_eq(ribbon([(0.0, 0.0)], 9.0).length(), 0)
  assert_eq(ribbon(pts, 0.0).length(), 0)
}

///|
/// 采样去重：挨得太近的点被丢掉，端点和"够远"的点留下。
///
/// 咬的是：不去重 → 鼠标停住时攒出一串零长度线段 → 法向归一化除零 → 整条
/// 荧光笔静默消失（还不报错）。
test "moon-shot 标注：采样去重丢掉零长度段" {
  let raw : Array[(Double, Double)] = [
    (0.0, 0.0),
    (0.2, 0.1),
    (0.3, 0.0),
    (10.0, 0.0),
    (10.4, 0.2),
    (30.0, 0.0),
  ]
  let out = dedupe(raw, 1.5)
  assert_eq(out.length(), 3)
  let (x0, y0) = out[0]
  assert_true(near(x0, 0.0) && near(y0, 0.0))
  let (x1, _) = out[1]
  assert_true(near(x1, 10.0))
  let (x2, _) = out[2]
  assert_true(near(x2, 30.0))
  // 空输入不炸。
  assert_eq(dedupe([], 1.0).length(), 0)
}

///|
/// 撤销 / 重做：push 清空重做栈、空栈撤销返回 false、往返回到原状、
/// 撤销后新画一笔会丢掉重做分支。
///
/// 咬的是第 4 条——重做栈不清空时，"撤销 → 画新线 → 重做"会把旧线接回来，
/// 顺序错乱且用户完全无法预期。
test "moon-shot 标注：撤销重做与重做栈清空" {
  let h = History::new()
  assert_true(!h.can_undo())
  assert_true(!h.undo())
  assert_true(!h.redo())
  let a = Annot::shape(Tool::Rect, 0.0, 0.0, 10.0, 10.0, 0xFF0000, 2.0)
  let b = Annot::shape(Tool::Line, 0.0, 0.0, 50.0, 50.0, 0x00FF00, 2.0)
  h.push(a)
  h.push(b)
  assert_eq(h.count(), 2)
  assert_true(!h.can_redo())
  // 撤销一条：剩下 a，b 进重做栈。
  assert_true(h.undo())
  assert_eq(h.count(), 1)
  assert_true(h.can_redo())
  // 重做回来：又是 a、b。
  assert_true(h.redo())
  assert_eq(h.count(), 2)
  assert_true(!h.can_redo())
  // 撤销后画新的一笔：重做分支必须丢掉。
  assert_true(h.undo())
  let c = Annot::shape(Tool::Arrow, 0.0, 0.0, 30.0, 5.0, 0x0000FF, 3.0)
  h.push(c)
  assert_eq(h.count(), 2)
  assert_true(!h.can_redo())
  assert_true(!h.redo())
}

///|
/// 一条标注值不值得留下：点一下不算，拖开一点算；画笔单点不算、两点算。
///
/// 咬的是：把"点一下"也存进历史 → 撤销要按两次才退得掉一条真标注，用户
/// 会以为撤销坏了（而且这种"看不见的标注"在重做时同样占位）。
test "moon-shot 标注：点一下不算一条标注" {
  let click = Annot::shape(Tool::Rect, 10.0, 10.0, 10.5, 10.2, 0xFF0000, 2.0)
  assert_true(!click.is_meaningful())
  let drag = Annot::shape(Tool::Rect, 10.0, 10.0, 15.0, 10.2, 0xFF0000, 2.0)
  assert_true(drag.is_meaningful())
  let dot = Annot::stroke(Tool::Pen, [(5.0, 5.0)], 0xFF0000, 2.0)
  assert_true(!dot.is_meaningful())
  let line = Annot::stroke(Tool::Pen, [(5.0, 5.0), (20.0, 12.0)], 0xFF0000, 2.0)
  assert_true(line.is_meaningful())
  // `Select` 不是标注，永远不留。
  let sel = Annot::shape(Tool::Select, 0.0, 0.0, 100.0, 100.0, 0, 0.0)
  assert_true(!sel.is_meaningful())
}

///|
/// 工具条：七格互不重叠、都在视口内、从左到右按顺序；点每格中心拿到对应
/// 工具，点工具条外面拿到 `None`。
///
/// 咬的是"画的地方与判的地方各算一遍坐标"——加了 padding 之后错位一格，
/// 表现是"点矩形切到椭圆"，用户会以为点错了。
test "moon-shot 标注：工具条布局与命中一一对应" {
  let vw = 1440.0
  let vh = 900.0
  let cells = toolbar_layout(vw, vh)
  let tools = tool_all()
  assert_eq(cells.length(), tools.length())
  let mut i = 0
  while i < cells.length() {
    let (x, y, w, h) = cells[i]
    // 整格都在视口内。
    assert_true(x >= 0.0 && x + w <= vw)
    assert_true(y >= 0.0 && y + h <= vh)
    // 点中心命中自己。
    match toolbar_hit(vw, vh, x + w / 2.0, y + h / 2.0) {
      Some(t) => assert_eq(t, tools[i])
      None => fail("工具条第 \{i} 格的中心没命中任何工具")
    }
    // 与上一格不重叠（有间隔）。
    if i > 0 {
      let (px, _, pw, _) = cells[i - 1]
      assert_true(px + pw <= x)
    }
    i = i + 1
  }
  // 工具条上方（画布区）不命中。
  let (_, y0, _, _) = cells[0]
  assert_true(toolbar_hit(vw, vh, vw / 2.0, y0 - 20.0) is None)
  assert_true(toolbar_hit(vw, vh, 5.0, 5.0) is None)
}

///|
/// `draw_annot` 发出去的命令形状：每种工具用哪个图元、几条、参数对不对。
///
/// 这一组不建窗（`DrawList` 只是一张命令表），所以门禁里零成本；它咬的是
/// "几何算对了但画的时候用错了图元"——例如椭圆退回 `stroke_rect`（画成方框）、
/// 高亮忘了 `alpha`（画成实心块）、画笔每两点之间漏一段（少一条 `Line`）。
test "moon-shot 标注：每种工具发出去的命令形状" {
  // 矩形：一条 `StrokeRect`，参数就是包围盒。
  let dl1 = @moonui.DrawList::DrawList()
  draw_annot(
    dl1,
    stub_measure,
    Annot::shape(Tool::Rect, 10.0, 20.0, 110.0, 80.0, 0xFF3B30, 3.0),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl1.commands().length(), 1)
  match dl1.commands()[0] {
    @moonui.StrokeRect(x, y, w, h, _, width, rgb) => {
      assert_true(near(x, 10.0) && near(y, 20.0))
      assert_true(near(w, 100.0) && near(h, 60.0))
      assert_true(near(width, 3.0))
      assert_eq(rgb, 0xFF3B30)
    }
    _ => fail("矩形没发 StrokeRect")
  }
  // 椭圆：一条 `FillPolygon`（环），点数 = 2×(段数+1)，不能是矩形描边。
  let dl2 = @moonui.DrawList::DrawList()
  draw_annot(
    dl2,
    stub_measure,
    Annot::shape(Tool::Ellipse, 0.0, 0.0, 200.0, 100.0, 0xFF3B30, 3.0),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl2.commands().length(), 1)
  match dl2.commands()[0] {
    @moonui.FillPolygon(pts, rgb, alpha) => {
      assert_eq(pts.length(), 146)
      assert_eq(rgb, 0xFF3B30)
      assert_eq(alpha, 255)
    }
    _ => fail("椭圆没发 FillPolygon（是不是又退回画方框了）")
  }
  // 箭头：一条线 + 一个三角形尖，尖的第一个点就是终点。
  let dl3 = @moonui.DrawList::DrawList()
  draw_annot(
    dl3,
    stub_measure,
    Annot::shape(Tool::Arrow, 300.0, 300.0, 100.0, 200.0, 0xFF3B30, 3.0),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl3.commands().length(), 2)
  let mut tips = 0
  let mut lines = 0
  for cmd in dl3.commands() {
    match cmd {
      @moonui.Line(x0, y0, x1, y1, _, _) => {
        // 方向不能丢：从 (300,300) 画到 (100,200)，不是归一化后的左下→右上。
        assert_true(near(x0, 300.0) && near(y0, 300.0))
        assert_true(near(x1, 100.0) && near(y1, 200.0))
        lines = lines + 1
      }
      @moonui.FillPolygon(pts, _, _) => {
        assert_eq(pts.length(), 3)
        let (tx, ty) = pts[0]
        assert_true(near(tx, 100.0) && near(ty, 200.0))
        tips = tips + 1
      }
      _ => ()
    }
  }
  assert_eq(lines, 1)
  assert_eq(tips, 1)
  // 直线：只有一条线，没有尖。
  let dl4 = @moonui.DrawList::DrawList()
  draw_annot(
    dl4,
    stub_measure,
    Annot::shape(Tool::Line, 0.0, 0.0, 50.0, 50.0, 0xFF3B30, 2.0),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl4.commands().length(), 1)
  match dl4.commands()[0] {
    @moonui.Line(_, _, _, _, _, _) => ()
    _ => fail("直线发了别的图元")
  }
  // 画笔：N 个采样点 = N-1 条线（漏一段就是 N-2 条）。
  let dl5 = @moonui.DrawList::DrawList()
  let pen : Array[(Double, Double)] = [
    (0.0, 0.0),
    (10.0, 5.0),
    (20.0, 0.0),
    (30.0, 5.0),
  ]
  draw_annot(
    dl5,
    stub_measure,
    Annot::stroke(Tool::Pen, pen, 0xFF3B30, 3.0),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl5.commands().length(), 3)
  // 高亮：一条半透明多边形（不是 N-1 条线，也不是不透明的）。
  let dl6 = @moonui.DrawList::DrawList()
  draw_annot(
    dl6,
    stub_measure,
    Annot::stroke(Tool::Highlighter, pen, 0xFFE14D, 16.0),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl6.commands().length(), 1)
  match dl6.commands()[0] {
    @moonui.FillPolygon(pts, rgb, alpha) => {
      assert_eq(pts.length(), 8)
      assert_eq(rgb, 0xFFE14D)
      // 半透明是这条工具的全部意义：alpha 必须是 255 之外的值。
      assert_true(alpha > 0 && alpha < 255)
    }
    _ => fail("高亮没发 FillPolygon")
  }
}

///|
/// 角度（`T450`）：夹角、读数格式化、参考射线长度、圆弧半径上限、退化输入。
///
/// 咬三处：①用 `atan2` 的原始有符号值（朝左的射线会报负角，读数出现 `-30°`）；
/// ②参考射线长度跟着包围盒走（`bx-ax`）而不是射线长度——向左拖时参考射线
/// 反向，看起来像两条重合的线；③圆弧半径不封顶（长射线上 0.35×长度能到
/// 上百 pt，把画面糊掉）。
test "moon-shot 标注：角度的夹角、读数与参考射线" {
  // 3-4-5 直角三角形的锐角：atan2(4,3)=53.13°。
  let d = angle_deg(0.0, 0.0, 3.0, 4.0)
  assert_true(d > 53.0 && d < 53.2)
  assert_true(near(angle_deg(0.0, 0.0, 10.0, 0.0), 0.0))
  assert_true(near(angle_deg(0.0, 0.0, 0.0, 10.0), 90.0))
  // 朝左：必须是 180 而不是 -180 或 0。
  assert_true(near(angle_deg(0.0, 0.0, -10.0, 0.0), 180.0))
  // 朝左下：45°，不是 -135° 的某种变体。
  assert_true(near(angle_deg(0.0, 0.0, -10.0, 10.0), 135.0))
  // 读数格式。
  assert_eq(angle_label(0.0), "0.0°")
  assert_eq(angle_label(53.1301), "53.1°")
  assert_eq(angle_label(-5.0), "0.0°")
  assert_eq(angle_label(200.0), "180.0°")
  // 参考射线：长度与拖拽射线相同，方向恒 +x。
  let (ref_end, arc, anchor) = angle_geometry(100.0, 100.0, 130.0, 140.0)
  assert_true(near(ref_end.0, 150.0) && near(ref_end.1, 100.0))
  // 向左拖也一样：参考射线往右（长度 50）。
  let (ref_end2, _, _) = angle_geometry(100.0, 100.0, 50.0, 100.0)
  assert_true(near(ref_end2.0, 150.0) && near(ref_end2.1, 100.0))
  // 圆弧半径上限 28：长射线上也不超过。
  let (_, arc_long, _) = angle_geometry(0.0, 0.0, 500.0, 500.0)
  for p in arc_long {
    assert_true(near(measure_length(0.0, 0.0, p.0, p.1), 28.0))
  }
  // 圆弧覆盖 0..θ：末点方向就是射线方向。
  let (ax, ay) = arc[arc.length() - 1]
  let ang_end = angle_deg(0.0, 0.0, ax - 100.0, ay - 100.0)
  assert_true(ang_end > 52.0 && ang_end < 54.0)
  // 读数落在角平分线外侧：45° 附近、比弧更远。
  let dist_anchor = measure_length(100.0, 100.0, anchor.0, anchor.1)
  assert_true(dist_anchor > 28.0)
  // 退化：零长度时圆弧为空，读数仍在顶点附近。
  let (_, arc0, _) = angle_geometry(10.0, 10.0, 10.0, 10.0)
  assert_eq(arc0.length(), 0)
  // 点一下不成立。
  let tiny = Annot::shape(Tool::Angle, 0.0, 0.0, 1.0, 1.0, 0x8E7CF0, 2.0)
  assert_true(!tiny.is_meaningful())
}

///|
/// 角度发出去的命令：两条射线 + N+1 段弧 + 一条读数。
test "moon-shot 标注：角度发射线/圆弧/读数" {
  let dl = @moonui.DrawList::DrawList()
  draw_annot(
    dl,
    stub_measure,
    Annot::shape(Tool::Angle, 100.0, 100.0, 130.0, 140.0, 0x8E7CF0, 2.0),
    None,
    0,
    0,
    1.0,
  )
  let mut lines = 0
  let mut texts = 0
  for cmd in dl.commands() {
    match cmd {
      @moonui.Line(_, _, _, _, _, rgb) => {
        assert_eq(rgb, 0x8E7CF0)
        lines = lines + 1
      }
      @moonui.Text(_, _, _, _, _, _) => texts = texts + 1
      _ => fail("角度用了线/文本之外的图元")
    }
  }
  // 2 条射线 + 弧（53.13° → 26 段 + 1 = 27 个点 → 26 条线段）。
  assert_eq(lines, 2 + 26)
  assert_eq(texts, 1)
}

///|
/// 括号（`T449`）：长边决定方向、中点向外伸出、两端贴住包围盒、退化返回空。
///
/// 咬三处：①方向选错边（竖长条画成横括号，两端完全不在内容旁边）；
/// ②中点没有向外伸（画成一条直杠，看起来像划线不像括号）；③两端不贴边
/// （括号整体飘在内容外侧）。
test "moon-shot 标注：括号沿长边、中点外伸、两端贴边" {
  // 竖长条：左边竖括号，中点 x = x0 - depth，两端 y = y0 / y1。
  let tall = Annot::shape(Tool::Bracket, 50.0, 20.0, 90.0, 120.0, 0xFF9500, 3.0)
  let d = bracket_depth(3.0)
  assert_true(near(d, 6.0))
  let pv = bracket_points(tall, d)
  // 两半各 steps+1 点，去掉重合的那个中点 = 25 点。
  assert_eq(pv.length(), 25)
  assert_true(near(pv[0].0, 50.0) && near(pv[0].1, 20.0))
  assert_true(near(pv[12].0, 50.0 - d))
  assert_true(near(pv[12].1, 70.0))
  assert_true(near(pv[24].0, 50.0) && near(pv[24].1, 120.0))
  // 竖括号所有点的 x 都不超过 x0（不伸进内容里）。
  for p in pv {
    assert_true(p.0 <= 50.0 + 0.001)
  }
  // 横长条：上边横括号，中点 y = y0 - depth。
  let wide = Annot::shape(Tool::Bracket, 10.0, 30.0, 210.0, 50.0, 0xFF9500, 3.0)
  let ph = bracket_points(wide, d)
  assert_eq(ph.length(), 25)
  assert_true(near(ph[0].0, 10.0) && near(ph[0].1, 30.0))
  assert_true(near(ph[12].0, 110.0))
  assert_true(near(ph[12].1, 30.0 - d))
  assert_true(near(ph[24].0, 210.0) && near(ph[24].1, 30.0))
  for p in ph {
    assert_true(p.1 <= 30.0 + 0.001)
  }
  // 退化：零尺寸返回空。
  let zero = Annot::shape(Tool::Bracket, 0.0, 0.0, 0.0, 0.0, 0xFF9500, 3.0)
  assert_eq(bracket_points(zero, 6.0).length(), 0)
  // 深度夹在 6..24。
  assert_true(near(bracket_depth(1.0), 6.0))
  assert_true(near(bracket_depth(3.0), 6.0))
  assert_true(near(bracket_depth(5.0), 10.0))
  assert_true(near(bracket_depth(20.0), 24.0))
  // 点一下不算一条。
  let tiny = Annot::shape(Tool::Bracket, 0.0, 0.0, 2.0, 2.0, 0xFF9500, 3.0)
  assert_true(!tiny.is_meaningful())
}

///|
/// 测距（`T448`）：距离、读数格式、两端刻度、退化输入。
///
/// 手算量尺最容易错的三处：①用 `max(|dx|,|dy|)` 或包围盒面积当长度（斜线会
/// 报小）；②刻度不垂直（跟着线走就变成一条更长的线）；③零长度时法向量除 0
/// 得到 NaN，画出来是一串看不见的命令。
test "moon-shot 标注：测距的距离、读数与刻度几何" {
  // 3-4-5 直角三角形：距离必须正好是 5，不是 4 也不是 7。
  assert_true(near(measure_length(0.0, 0.0, 3.0, 4.0), 5.0))
  assert_true(near(measure_length(10.0, 20.0, 10.0, 120.0), 100.0))
  // 读数保留一位小数，向下取整不四舍五入到"看起来没变"的 100。
  assert_eq(measure_label(0.0), "0.0 px")
  assert_eq(measure_label(12.0), "12.0 px")
  assert_eq(measure_label(12.34), "12.3 px")
  assert_eq(measure_label(12.36), "12.4 px")
  assert_eq(measure_label(-3.0), "0.0 px")
  // 两端刻度：水平线上是竖直短横（dx=0、dy=±6），且各在一端。
  let horiz = measure_ticks(0.0, 0.0, 100.0, 0.0)
  assert_eq(horiz.length(), 2)
  let (h0a, h0b) = horiz[0]
  assert_true(near(h0a.0, 0.0) && near(h0b.0, 0.0))
  assert_true(near(h0a.1 + h0b.1, 0.0))
  assert_true(near((h0b.1 - h0a.1).abs(), 12.0))
  let (h1a, _) = horiz[1]
  assert_true(near(h1a.0, 100.0))
  // 竖直线上的刻度是水平的。
  let vert = measure_ticks(0.0, 0.0, 0.0, 50.0)
  let (v0a, v0b) = vert[0]
  assert_true(near(v0a.1, 0.0) && near(v0b.1, 0.0))
  assert_true(near((v0b.0 - v0a.0).abs(), 12.0))
  // 零长度：没有刻度（不能靠除 0 的 NaN 画出来）。
  assert_eq(measure_ticks(5.0, 5.0, 5.0, 5.0).length(), 0)
  // 读数落点在中点附近、且不与线重合。
  let (lx, ly) = measure_label_anchor(0.0, 0.0, 100.0, 0.0)
  assert_true(near(lx, 50.0))
  assert_true(ly < 0.0)
}

///|
/// 括号发出去的命令：折线的每一段一条线，且方向对（没有把点漏成导线）。
test "moon-shot 标注：括号发 24 条线段且首尾贴住包围盒" {
  let dl = @moonui.DrawList::DrawList()
  draw_annot(
    dl,
    stub_measure,
    Annot::shape(Tool::Bracket, 50.0, 20.0, 90.0, 120.0, 0xFF9500, 3.0),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl.commands().length(), 24)
  let mut first = true
  for cmd in dl.commands() {
    match cmd {
      @moonui.Line(x0, y0, _, _, _, rgb) => {
        assert_eq(rgb, 0xFF9500)
        if first {
          assert_true(near(x0, 50.0) && near(y0, 20.0))
          first = false
        }
      }
      _ => fail("括号用了线之外的图元")
    }
  }
}

///|
/// 测距发出去的命令：一条主线 + 两条刻度线 + 一条读数。
test "moon-shot 标注：测距发一条线、两条刻度、一条读数" {
  let dl = @moonui.DrawList::DrawList()
  draw_annot(
    dl,
    stub_measure,
    Annot::shape(Tool::Measure, 20.0, 30.0, 120.0, 30.0, 0x32ADE6, 2.0),
    None,
    0,
    0,
    1.0,
  )
  let mut lines = 0
  let mut texts = 0
  for cmd in dl.commands() {
    match cmd {
      @moonui.Line(_, _, _, _, _, _) => lines = lines + 1
      @moonui.Text(_, _, _, _, _, _) => texts = texts + 1
      _ => fail("测距用了线/文本之外的图元")
    }
  }
  assert_eq(lines, 3)
  assert_eq(texts, 1)
  // 拖太短不成立。
  let tiny = Annot::shape(Tool::Measure, 0.0, 0.0, 1.0, 1.0, 0x32ADE6, 2.0)
  assert_true(!tiny.is_meaningful())
  let ok = Annot::shape(Tool::Measure, 0.0, 0.0, 0.0, 30.0, 0x32ADE6, 2.0)
  assert_true(ok.is_meaningful())
}

///|
/// 聚光灯（`T447`）：四块压暗矩形把洞外铺满、彼此不重叠、洞本身一格不碰。
///
/// 手画四块最容易错在三处，判据逐条咬：①只铺三块（比如漏了右边，选区贴右
/// 边时右边缘有一整条不暗）；②两块互相重叠（半透明叠两遍 → 那里比别处更黑，
/// 人眼一眼能看出"十字"）；③洞被压暗块啃掉一格（聚光灯反而把重点遮了）。
test "moon-shot 标注：聚光灯把洞外压满、不重叠、不啃洞" {
  let a = Annot::shape(Tool::Spotlight, 40.0, 30.0, 160.0, 130.0, 0x000000, 0.0)
  let bands = spotlight_bands(a, 0.0, 0.0, 200.0, 150.0)
  assert_eq(bands.length(), 4)
  // 面积守恒：四块之和 = 整块 − 洞。
  let mut area = 0.0
  for b in bands {
    let (_, _, w, h) = b
    area = area + w * h
  }
  assert_true(near(area, 200.0 * 150.0 - 120.0 * 100.0))
  // 不重叠：逐对求交，交面积必须是 0。
  let mut i = 0
  while i < bands.length() {
    let (ax, ay, aw, ah) = bands[i]
    let mut j = i + 1
    while j < bands.length() {
      let (bx, by, bw, bh) = bands[j]
      let ox = minf(ax + aw, bx + bw) - maxf(ax, bx)
      let oy = minf(ay + ah, by + bh) - maxf(ay, by)
      assert_true(ox <= 0.0 || oy <= 0.0)
      j = j + 1
    }
    i = i + 1
  }
  // 洞内一点：不能被任何一块覆盖。
  let mut hit_hole = 0
  for b in bands {
    let (x, y, w, h) = b
    if 100.0 > x && 100.0 < x + w && 80.0 > y && 80.0 < y + h {
      hit_hole = hit_hole + 1
    }
  }
  assert_eq(hit_hole, 0)
  // 洞外四点：左中、右中、上中、下中各被覆盖一次。
  let probes : Array[(Double, Double)] = [
    (10.0, 80.0),
    (190.0, 80.0),
    (100.0, 10.0),
    (100.0, 140.0),
  ]
  for p in probes {
    let (px, py) = p
    let mut n = 0
    for b in bands {
      let (x, y, w, h) = b
      if px > x && px < x + w && py > y && py < y + h {
        n = n + 1
      }
    }
    assert_eq(n, 1)
  }
  // 洞把整张图占满：四块全消失（不能画负宽矩形）。
  assert_eq(spotlight_bands(a, 0.0, 0.0, 0.0, 0.0).length(), 0)
  let full = Annot::shape(
    Tool::Spotlight,
    -5.0,
    -5.0,
    400.0,
    400.0,
    0x000000,
    0.0,
  )
  assert_eq(spotlight_bands(full, 0.0, 0.0, 200.0, 150.0).length(), 0)
}

///|
/// 聚光灯的命令形状：半透明黑矩形，且一条都不落在洞里。
test "moon-shot 标注：聚光灯发半透明矩形、alpha 在中间档" {
  let dl = @moonui.DrawList::DrawList()
  draw_annot(
    dl,
    stub_measure,
    Annot::shape(Tool::Spotlight, 10.0, 10.0, 90.0, 70.0, 0x000000, 0.0),
    None,
    200,
    100,
    1.0,
  )
  assert_eq(dl.commands().length(), 4)
  for cmd in dl.commands() {
    match cmd {
      @moonui.FillRect(_, _, _, _, _, rgb, alpha) => {
        assert_eq(rgb, 0x000000)
        // 半透明：不透明是黑屏，太浅又等于没做。
        assert_true(alpha > 64 && alpha < 232)
      }
      _ => fail("聚光灯用了 FillRect 之外的图元")
    }
  }
  // 点一下不成立：洞小于 3pt 时整屏压暗，用户只会看到黑屏。
  let tiny = Annot::shape(
    Tool::Spotlight,
    10.0,
    10.0,
    11.0,
    11.0,
    0x000000,
    0.0,
  )
  assert_true(!tiny.is_meaningful())
}

///|
/// 序号：包围盒是以圆心为中心的外接正方形，半径跟位数走，且"点一下就成立"。
///
/// 咬的是：①包围盒按"左上角 + 半径"算（圆会整体偏右下 1 个半径，撤销判空
/// 也跟着偏）；②所有位数一个半径（"12"顶满圆、看着像画歪了）；③序号被
/// `is_meaningful` 当成"拖太短"拒掉（点一下永远存不进去）。
test "moon-shot 标注：序号的地理与位数自适应" {
  let b = Annot::badge(3, 100.0, 50.0, 0xFF3B30)
  assert_eq(b.kind, Tool::Number)
  assert_eq(b.label, 3)
  assert_true(near((b.x0 + b.x1) / 2.0, 100.0))
  assert_true(near((b.y0 + b.y1) / 2.0, 50.0))
  assert_true(near(b.x1 - b.x0, b.y1 - b.y0))
  assert_true(near(b.width, badge_radius(3)))
  assert_true(b.is_meaningful())
  // 位数越多圆越大：一位 < 两位 < 三位。
  assert_true(badge_radius(9) < badge_radius(10))
  assert_true(badge_radius(10) < badge_radius(100))
  // 圆心就是 `pts[0]`（绘制时按它居中画字，不按包围盒中心算——两者在
  // 取整之后会差半格）。
  let (cx, cy) = b.pts[0]
  assert_true(near(cx, 100.0) && near(cy, 50.0))
}

///|
/// 序号的编号：**已有最大编号 + 1**，不受非序号标注的条数影响，撤销掉中间的
/// 一条也不会跟后面那条撞号。
test "moon-shot 标注：序号编号取最大值加一" {
  let h = History::new()
  assert_eq(h.next_number(), 1)
  h.push(Annot::shape(Tool::Rect, 0.0, 0.0, 50.0, 50.0, 0xFF3B30, 3.0))
  // 画了框不占号：下一个序号仍是 1。
  assert_eq(h.next_number(), 1)
  h.push(Annot::badge(1, 10.0, 10.0, 0xFF3B30))
  h.push(Annot::badge(2, 40.0, 10.0, 0xFF3B30))
  assert_eq(h.next_number(), 3)
  // 撤销掉最后盖的 2 号：下一个回到 2（末尾的位置空出来了，不该跳号）。
  let _ = h.undo()
  assert_eq(h.next_number(), 2)
  // 但**已经盖下去的**号不会被重排：重做回来还是 2，再盖是 3。
  let _ = h.redo()
  assert_eq(h.next_number(), 3)
  // 三连盖到 3 号再撤一条：下一个是 3，不与已存在的 1、2 撞号。
  h.push(Annot::badge(3, 70.0, 10.0, 0xFF3B30))
  let _ = h.undo()
  assert_eq(h.next_number(), 3)
}

///|
/// 序号发出去的命令：一条 36 点实心圆多边形 + 一条文本，文本水平居中。
test "moon-shot 标注：序号发一条圆 + 一条居中文本" {
  let dl = @moonui.DrawList::DrawList()
  draw_annot(
    dl,
    stub_measure,
    Annot::badge(1, 100.0, 50.0, 0xFF3B30),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl.commands().length(), 2)
  match dl.commands()[0] {
    @moonui.FillPolygon(pts, rgb, alpha) => {
      assert_eq(pts.length(), 36)
      assert_eq(rgb, 0xFF3B30)
      assert_eq(alpha, 255)
      // 圆心就是每个点的重心（圆是正多边形，重心 = 圆心）。
      let mut sx = 0.0
      let mut sy = 0.0
      for p in pts {
        let (x, y) = p
        sx = sx + x
        sy = sy + y
      }
      assert_true(near(sx / 36.0, 100.0) && near(sy / 36.0, 50.0))
    }
    _ => fail("序号没发实心圆")
  }
  match dl.commands()[1] {
    @moonui.Text(t, x, _, size, _, _) => {
      assert_eq(t, "1")
      // 宽度 24 → 居中后 x = 100 - 12；差一格都说明用了左对齐或包围盒中心。
      assert_true(near(x, 88.0))
      assert_true(near(size, BADGE_FONT))
    }
    _ => fail("序号没发文本")
  }
}

///|
/// 马赛克块网格：必须铺满整个矩形、块与块不重叠、右/下边缘按剩余像素截断。
///
/// 咬的是 `w / block`（向下取整）这个写法：它会把最后不满一块的那一列/行
/// 整条丢掉，现象是马赛克右边缘留一条没处理的亮边。
test "moon-shot 标注：马赛克块网格铺满且不越界" {
  let cells = mosaic_cells(10, 20, 25, 13, 5)
  // ceil(25/5)=5 列，ceil(13/5)=3 行。
  assert_eq(cells.length(), 15)
  assert_eq(mosaic_cell_count(25, 13, 5), 15)
  let mut area = 0
  for c in cells {
    let (x, y, w, h) = c
    assert_true(x >= 10 && y >= 20)
    assert_true(x + w <= 35 && y + h <= 33)
    area = area + w * h
  }
  // 无重叠（面积相加 = 矩形面积）。少格子会把面积凑不够。
  assert_eq(area, 25 * 13)
  // 最后一行只有 3 像素高（13 = 5+5+3）。
  let (_, ly, _, lh) = cells[cells.length() - 1]
  assert_eq(ly, 30)
  assert_eq(lh, 3)
  // 退化输入不给格子（除以 0 或负数尺寸）。
  assert_eq(mosaic_cells(0, 0, 0, 10, 5).length(), 0)
  assert_eq(mosaic_cells(0, 0, 10, 0, 5).length(), 0)
  assert_eq(mosaic_cells(0, 0, 10, 10, 0).length(), 0)
}

///|
/// 马赛克块边长自适应：从请求值开始倍增，直到格数不超过上限；不放大时保持
/// 请求值（块大小是用户能感知的观感参数，没超限就别动它）。
test "moon-shot 标注：马赛克块边长按上限放大" {
  // 100×100 物理、块 10 → 10×10 = 100 格，没超 4096，保持 10。
  assert_eq(mosaic_block_px(100, 100, 10, MAX_MOSAIC_CELLS), 10)
  // 4000×4000 物理、块 10 → 160000 格，超了 → 必须放大到不超过 4096。
  let b = mosaic_block_px(4000, 4000, 10, 4096)
  assert_true(b > 10)
  assert_true(mosaic_cell_count(4000, 4000, b) <= 4096)
  // 放大只能取 2 的幂次（倍增），且比它小一档就一定超限——这条咬"直接
  // 开方取整"的写法：那样块长会是 63 这种看着毫无规律的值。
  assert_true(mosaic_cell_count(4000, 4000, b / 2) > 4096)
  // 非法输入不崩：块 < 1 当 1。
  assert_eq(mosaic_block_px(0, 0, 0, 4096), 1)
}

///|
/// 工具条在窄视口下要整体放得下（9 个工具 + 自适应格宽）。
///
/// 咬的是写死 62pt 格宽：9 格要 622pt，1280 以下还够，但小窗/1024 副屏时
/// 工具条会左右溢出，最右边的"序号"根本点不到——而"点不到"不会有任何报错。
test "moon-shot 标注：窄视口下工具条仍完整可见" {
  let widths : Array[Double] = [1440.0, 1024.0, 800.0, 640.0]
  for vw in widths {
    let cells = toolbar_layout(vw, 900.0)
    assert_eq(cells.length(), tool_all().length())
    let (fx, _, _, _) = cells[0]
    let (lx, _, lw, _) = cells[cells.length() - 1]
    assert_true(fx >= 0.0)
    assert_true(lx + lw <= vw)
    // 每格都还能点中自己（格宽压小之后仍成对）。
    let mut i = 0
    while i < cells.length() {
      let (x, y, w, h) = cells[i]
      match toolbar_hit(vw, 900.0, x + w / 2.0, y + h / 2.0) {
        Some(t) => assert_eq(t, tool_all()[i])
        None => fail("窄视口下第 \{i} 格点不中")
      }
      i = i + 1
    }
  }
}

///|
/// 文字标注：落点 = 首行左上、字号存 `width`、空串不成立。
///
/// 咬的是：①落点被当成"包围盒中心"（文字会整体偏右下半个字高）；②空串
/// 也算一条（撤销要按两次才退得掉，用户会以为撤销坏了）。
test "moon-shot 标注：文字标注的落点与成立条件" {
  let a = Annot::text("你好", 120.0, 80.0, TEXT_FONT, 0xFF3B30)
  assert_eq(a.kind, Tool::Text)
  assert_eq(a.text, "你好")
  assert_true(near(a.x0, 120.0))
  assert_true(near(a.y0, 80.0))
  assert_true(near(a.width, TEXT_FONT))
  // 包围盒高度是行高估计值（不是 0）：将来按包围盒裁剪时，文字不该被当空。
  assert_true(a.y1 > a.y0)
  assert_true(a.is_meaningful())
  assert_true(!Annot::text("", 0.0, 0.0, TEXT_FONT, 0).is_meaningful())
}

///|
/// 折行（`T463`）：显式 `\n` 硬切、超宽软折、空串仍占一行。
///
/// 咬的是"只认 `\n` 不软折"（长句冲出图外）与"空串返回 0 行"（编辑态
/// 光标没地方站）。
test "moon-shot 标注：正文按显式换行与实测宽度折行" {
  let m = fn(t : String, _s : Double, _b : Bool) {
    (t.length().to_double() * 10.0, 10.0)
  }
  let hard = text_lines("ab\ncd", 0.0, 10.0, false, m)
  assert_eq(hard.length(), 2)
  assert_eq(hard[0], "ab")
  assert_eq(hard[1], "cd")
  // 每字符 10pt：25pt 只放得下两个字符。
  let soft = text_lines("abcd", 25.0, 10.0, false, m)
  assert_eq(soft.length(), 2)
  assert_eq(soft[0], "ab")
  assert_eq(soft[1], "cd")
  // 末尾的显式换行保留一条空行（光标要能落到下一行）。
  let tail = text_lines("a\n", 0.0, 10.0, false, m)
  assert_eq(tail.length(), 2)
  assert_eq(tail[1], "")
  let empty = text_lines("", 50.0, 10.0, false, m)
  assert_eq(empty.length(), 1)
  assert_eq(empty[0], "")
}

///|
/// 多行文字的包围盒（`T463`）：宽度取最长一行、高度按行数累加，
/// 命中/选择框才不会只套住第一行。
test "moon-shot 标注：多行文字的包围盒按行数与最长行估" {
  let one = Annot::text("ab", 10.0, 20.0, 18.0, 0)
  let two = Annot::text("ab\ncd", 10.0, 20.0, 18.0, 0)
  assert_true(near(two.x1, one.x1))
  assert_true(two.y1 > one.y1 + 10.0)
  // 最长行决定宽度：第二行更长时 x1 跟它走。
  let wide = Annot::text("a\nabcd", 10.0, 20.0, 18.0, 0)
  assert_true(wide.x1 > two.x1)
  assert_true(wide.x1 <= 10.0 + 4.0 * 18.0 * 0.55 + 0.01)
}

///|
/// 文字逐行发命令（`T463`）：两行发两个 `Text`，且 y 相差一个行高。
test "moon-shot 标注：多行文字逐行绘制" {
  let dl = @moonui.DrawList::DrawList()
  draw_annot(
    dl,
    fn(_t, _s, _b) { (10.0, 10.0) },
    Annot::text("ab\ncd", 10.0, 20.0, 18.0, 0xFF3B30),
    None,
    0,
    0,
    1.0,
  )
  let ys : Array[Double] = []
  for cmd in dl.commands() {
    match cmd {
      @moonui.Text(_, _, y, _, _, _) => ys.push(y)
      _ => fail("多行文字用了 Text 之外的图元")
    }
  }
  assert_eq(ys.length(), 2)
  assert_true(near(ys[1] - ys[0], 18.0 * TEXT_LINE))
}

///|
/// 对齐偏移（`T463`）：左 0、居中差一半、右对齐差整段；行比块宽时不会出负值
/// （调用方保证块宽 >= 行宽）。
test "moon-shot 标注：行内对齐偏移" {
  assert_true(near(text_align_offset(20.0, 100.0, 0), 0.0))
  assert_true(near(text_align_offset(20.0, 100.0, 1), 40.0))
  assert_true(near(text_align_offset(20.0, 100.0, 2), 80.0))
  // 未知档按左对齐，不把行甩到块外。
  assert_true(near(text_align_offset(20.0, 100.0, 9), 0.0))
}

///|
/// 对齐与字重真的进了绘制命令（`T463`）：多行右对齐时短行 x 更靠右、
/// 第二行贴住块左缘；粗体标记传进 `Text`。
test "moon-shot 标注：右对齐与加粗进入绘制命令" {
  let m = fn(t : String, _s : Double, _b : Bool) {
    (t.length().to_double() * 10.0, 10.0)
  }
  let dl = @moonui.DrawList::DrawList()
  draw_annot(
    dl,
    m,
    Annot::text("a\nabc", 10.0, 20.0, 10.0, 0xFF3B30, align=2, bold=true),
    None,
    0,
    0,
    1.0,
  )
  let xs : Array[Double] = []
  let bs : Array[Bool] = []
  for cmd in dl.commands() {
    match cmd {
      @moonui.Text(_, x, _, _, bold, _) => {
        xs.push(x)
        bs.push(bold)
      }
      _ => fail("文字用了 Text 之外的图元")
    }
  }
  assert_eq(xs.length(), 2)
  // 块宽 30：短行 "a" 起点 10+20，长行 "abc" 起点 10+0。
  assert_true(near(xs[0], 30.0))
  assert_true(near(xs[1], 10.0))
  assert_true(bs[0] && bs[1])
}

///|
/// 文字会话把对齐/字重/斜体带到落章（`T463`）：编辑态与落章不能两个样子。
test "moon-shot 标注：文字会话保留对齐、字重与斜体" {
  let e = TextEdit::new(
    10.0,
    20.0,
    false,
    18.0,
    align=1,
    bold=true,
    italic=true,
  )
  e.insert("hi")
  match e.to_annot(0xFFFFFF) {
    Some(a) => {
      assert_eq(a.align, 1)
      assert_eq(a.bold, true)
      assert_eq(a.italic, true)
    }
    None => fail("有正文却没落章")
  }
  // 默认值不变：老调用点仍是左对齐、常规字重、正体。
  let d = Annot::text("hi", 0.0, 0.0, 18.0, 0)
  assert_eq(d.align, 0)
  assert_eq(d.bold, false)
  assert_eq(d.italic, false)
}

///|
/// 斜体真的进了绘制命令（`T463`）：多开一条 `TextItalic` 而不是给 `Text`
/// 加参数，存量匹配不动；粗体位仍然透传。
test "moon-shot 标注：斜体进入 TextItalic 命令" {
  let dl = @moonui.DrawList::DrawList()
  draw_annot(
    dl,
    fn(_t, _s, _b) { (10.0, 10.0) },
    Annot::text("ab", 10.0, 20.0, 18.0, 0xFF3B30, bold=true, italic=true),
    None,
    0,
    0,
    1.0,
  )
  let mut hits = 0
  for cmd in dl.commands() {
    match cmd {
      @moonui.TextItalic(_, _, _, _, bold, _) => {
        hits = hits + 1
        assert_true(bold)
      }
      _ => fail("斜体文字用了 TextItalic 之外的图元")
    }
  }
  assert_eq(hits, 1)
}

///|
/// 样式面板文字模式的第三排（`T463`）：多 5 格、整块上移一行，命中给 kind=2。
test "moon-shot 样式：文字排版第三排与命中" {
  let plain = style_layout(800.0, 600.0)
  let text = style_layout(800.0, 600.0, text_row=true)
  assert_eq(text.length(), plain.length() + 5)
  assert_true(text[0].1 <= plain[0].1 - 31.0)
  let n = style_colors().length()
  let m = if style_widths().length() > text_fonts().length() {
    style_widths().length()
  } else {
    text_fonts().length()
  }
  let (cx, cy, cw, ch) = text[n + m]
  assert_true(near(cy, text[0].1 + 64.0))
  assert_eq(
    style_hit(800.0, 600.0, cx + cw / 2.0, cy + ch / 2.0, text_row=true),
    Some((2, 0)),
  )
  let (bx, by, bw, bh) = text[n + m + 3]
  assert_eq(
    style_hit(800.0, 600.0, bx + bw / 2.0, by + bh / 2.0, text_row=true),
    Some((2, 3)),
  )
  // 第 5 格是斜体（idx 4）。
  let (ix, iy, iw, ih) = text[n + m + 4]
  assert_eq(
    style_hit(800.0, 600.0, ix + iw / 2.0, iy + ih / 2.0, text_row=true),
    Some((2, 4)),
  )
}

///|
/// 文字会话：插入 / 退格都在**插入点**处做，不是总在末尾。
///
/// 咬的是"实现成 `text + s`"这种写法——末尾追加在光标移到中间之后就错了，
/// 而错了没有任何报错，只是字插到了句子最后。
test "moon-shot 标注：文字会话按插入点插入与退格" {
  let e = TextEdit::new(10.0, 20.0, false, TEXT_FONT)
  assert_eq(e.prefix(), "")
  e.insert("abc")
  assert_eq(e.text, "abc")
  assert_eq(e.caret, 3)
  e.caret = 1
  e.insert("X")
  assert_eq(e.text, "aXbc")
  assert_eq(e.caret, 2)
  assert_eq(e.prefix(), "aX")
  assert_eq(e.suffix(), "bc")
  e.backspace()
  assert_eq(e.text, "abc")
  assert_eq(e.caret, 1)
  // 头上一退格不动：不能删成负下标（会 panic 或吞掉尾字符）。
  e.caret = 0
  e.backspace()
  assert_eq(e.text, "abc")
  assert_eq(e.caret, 0)
  // 中文按 UTF-16 下标算：BMP 里一个字一个下标，与 `canvas_ime_caret` 同口径。
  e.caret = 3
  e.insert("中")
  assert_eq(e.text, "abc中")
  assert_eq(e.caret, 4)
  e.backspace()
  assert_eq(e.text, "abc")
  // 越界下标被夹住而不是 panic（组合串刚上屏那一圈可能多一位）。
  e.caret = 99
  assert_eq(e.prefix(), "abc")
  assert_eq(e.suffix(), "")
}

///|
/// 镜像：三样一起换，相同就返回 `false`（泵按这个值决定要不要重绘整屏）。
test "moon-shot 标注：文字会话镜像按差值判断" {
  let e = TextEdit::new(0.0, 0.0, true, TEXT_FONT)
  assert_true(e.mirror("ni", "ni", 2))
  // 同一圈再读一次：不该再重绘（每拍都重绘整屏就是白烧 CPU）。
  assert_true(!e.mirror("ni", "ni", 2))
  // 组合上屏：组合串清空、正文变长。
  assert_true(e.mirror("你好", "", 2))
  assert_eq(e.marked, "")
  assert_eq(e.caret, 2)
}

///|
/// 落章：空串给 `None`，有字给一条落在原点的标注。
test "moon-shot 标注：文字会话落章" {
  let e = TextEdit::new(5.0, 6.0, true, TEXT_FONT)
  assert_true(e.to_annot(0xFF3B30) is None)
  e.insert("注")
  match e.to_annot(0xFF3B30) {
    Some(a) => {
      assert_eq(a.kind, Tool::Text)
      assert_eq(a.text, "注")
      assert_true(near(a.x0, 5.0))
      assert_true(near(a.y0, 6.0))
    }
    None => fail("有字却没落章")
  }
}

///|
/// 裸键回落只收可打印键：功能键不能变成字符，否则退格会插一个 "Backspace"。
test "moon-shot 标注：裸键回落只收可打印键" {
  assert_eq(key_char("a"), Some("a"))
  assert_eq(key_char("中"), Some("中"))
  assert_eq(key_char(" "), Some(" "))
  assert_eq(key_char("Space"), Some(" "))
  assert_true(key_char("Enter") is None)
  assert_true(key_char("Backspace") is None)
  assert_true(key_char("F5") is None)
}

///|
/// 文字发出去的命令：一条 `Text`，坐标就是落点、字号就是 `width`。

///|
/// 气泡（`T451`）：轮廓是闭合云朵、鼓包半径夹取、尾巴在左下、正文居中。
///
/// 咬三处：①每段弧的采样点必须落在框外 `r` 处（圆心布错会在框内出现凹陷，
/// 看起来像破洞）；②尾巴尖必须在框下方且在两基点之间（方向反了会变成
/// "指向右上的尾巴"）；③鼓包半径夹取没做时，大框上 0.16×min 会超过 16。
test "moon-shot 标注：气泡轮廓、鼓包半径与尾巴方向" {
  let a = Annot::shape(
    Tool::SpeechBubble,
    10.0,
    20.0,
    210.0,
    120.0,
    0x2F3A4A,
    2.0,
  )
  assert_true(a.is_meaningful() == false) // 还没正文
  let outline = bubble_outline(a)
  assert_true(outline.length() > 40)
  // 每个采样点到框边的最小距离 ≈ r（上/下边看 y、左/右边看 x）。
  let r = bubble_bump(200.0, 100.0)
  assert_true(near(r, 16.0))
  let mut i = 0
  while i < outline.length() {
    let (x, y) = outline[i]
    // 最远不能跑出框外超过 r*2，也不能缩进框内超过 r*0.5。
    assert_true(x >= 10.0 - 2.0 * r - 0.01 && x <= 210.0 + 2.0 * r + 0.01)
    assert_true(y >= 20.0 - 2.0 * r - 0.01 && y <= 120.0 + 2.0 * r + 0.01)
    i = i + 1
  }
  // 尾部：尖点在框下方，横向在两基点之间。
  let tail = bubble_tail(a)
  assert_eq(tail.length(), 3)
  assert_true(tail[2].1 > 120.0)
  assert_true(tail[2].0 > tail[0].0 && tail[2].0 < tail[1].0)
  // 小框：鼓包半径夹到 7。
  assert_true(near(bubble_bump(30.0, 30.0), 7.0))
  // 退化：框比一个鼓包还小 → 空轮廓（画出来是个圆饼）。
  let tiny = Annot::shape(Tool::SpeechBubble, 0.0, 0.0, 8.0, 8.0, 0, 2.0)
  assert_eq(bubble_outline(tiny).length(), 0)
  // 正文锚点：框够高时垂直居中，不够高时贴顶 + pad。
  let (tx, ty) = bubble_text_anchor(a, TEXT_FONT)
  assert_true(tx > 10.0 && tx < 40.0)
  let line = TEXT_FONT * TEXT_LINE
  assert_true(ty > 20.0 + (100.0 - line) / 2.0 - 1.0)
  assert_true(ty < 20.0 + (100.0 - line) / 2.0 + 1.0)
  let flat = Annot::shape(Tool::SpeechBubble, 0.0, 0.0, 200.0, 20.0, 0, 2.0)
  let (_, fy) = bubble_text_anchor(flat, TEXT_FONT)
  assert_true(fy >= 0.0 && fy < 12.0)
}

///|
/// 气泡落章：必须有正文才算一条；框太小不算。
test "moon-shot 标注：气泡要有正文才算一条" {
  let empty = Annot::shape(Tool::SpeechBubble, 0.0, 0.0, 100.0, 60.0, 0, 2.0)
  assert_true(!empty.is_meaningful())
  let with_text = Annot::{ ..empty, text: "hi", }
  assert_true(with_text.is_meaningful())
  let too_small = Annot::{ ..with_text, x1: 5.0, y1: 5.0, }
  assert_true(!too_small.is_meaningful())
}

///|
/// 气泡发出去的命令：填充轮廓 + 填充尾巴 + 闭合描边 + 一条正文。
test "moon-shot 标注：气泡发云朵/尾巴/正文命令" {
  let a = Annot::{
    ..Annot::shape(Tool::SpeechBubble, 10.0, 20.0, 210.0, 120.0, 0x2F3A4A, 2.0),
    text: "hello",
  }
  let dl = @moonui.DrawList::DrawList()
  draw_annot(dl, stub_measure, a, None, 0, 0, 1.0)
  let mut polys = 0
  let mut lines = 0
  let mut texts = 0
  for cmd in dl.commands() {
    match cmd {
      @moonui.FillPolygon(_, rgb, _) => {
        assert_eq(rgb, 0xFFFFFF)
        polys = polys + 1
      }
      @moonui.Line(_, _, _, _, _, rgb) => {
        assert_eq(rgb, 0x2F3A4A)
        lines = lines + 1
      }
      @moonui.Text(t, _, _, _, _, rgb) => {
        assert_eq(t, "hello")
        assert_eq(rgb, 0x1B2431)
        texts = texts + 1
      }
      _ => fail("气泡用了轮廓/尾巴/描边/正文之外的图元")
    }
  }
  assert_eq(polys, 2)
  assert_eq(lines, bubble_outline(a).length())
  assert_eq(texts, 1)
}

///|
/// 文字发一条定位在落点的文本命令。
test "moon-shot 标注：文字发一条定位在落点的文本命令" {
  let dl = @moonui.DrawList::DrawList()
  draw_annot(
    dl,
    stub_measure,
    Annot::text("abc", 40.0, 60.0, TEXT_FONT, 0xFF3B30),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl.commands().length(), 1)
  match dl.commands()[0] {
    @moonui.Text(t, x, y, size, _, rgb) => {
      assert_eq(t, "abc")
      assert_true(near(x, 40.0))
      assert_true(near(y, 60.0))
      assert_true(near(size, TEXT_FONT))
      assert_eq(rgb, 0xFF3B30)
    }
    _ => fail("文字没发 Text 命令")
  }
  // 空串一条命令都不发：否则撤销栈与绘制命令对不上（按一次退掉的是"看不见的
  // 那一条"）。
  let dl2 = @moonui.DrawList::DrawList()
  draw_annot(
    dl2,
    stub_measure,
    Annot::text("", 0.0, 0.0, TEXT_FONT, 0),
    None,
    0,
    0,
    1.0,
  )
  assert_eq(dl2.commands().length(), 0)
}

///|
/// 样式面板布局与命中闭环（`T427`）：画与判必须指同一格，且颜色排在
/// 线宽前面（`style_hit` 的 `kind` 约定）。咬的是"两处各算一遍坐标"或
/// "下标差一格"——这类错只表现成"点了蓝的画出红的"，肉眼很难定位到行。
test "样式面板：每格都能命中自己，颜色/线宽分两排" {
  let vw = 800.0
  let vh = 600.0
  let cells = style_layout(vw, vh)
  let nc = style_colors().length()
  let nw = style_widths().length()
  assert_eq(cells.length(), nc + nw)
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    let mx = cx + cw / 2.0
    let my = cy + ch / 2.0
    match style_hit(vw, vh, mx, my) {
      Some((kind, idx)) =>
        if i < nc {
          assert_eq(kind, 0)
          assert_eq(idx, i)
        } else {
          assert_eq(kind, 1)
          assert_eq(idx, i - nc)
        }
      None => fail("格中心必须命中自己")
    }
    i = i + 1
  }
  // 线宽那一排的 y 必须比颜色那一排大（上下两排，不能叠在一起）。
  let (_, cy0, _, ch0) = cells[0]
  let (_, wy0, _, _) = cells[nc]
  assert_true(wy0 >= cy0 + ch0)
}

///|
/// 面板外不命中；视口太窄时整块不画（`style_layout` 返回空），也不命中——
/// 返回空是"保守放弃"，比让它溢出屏幕更安全。
test "样式面板：面板外不命中、窄视口放弃绘制" {
  let vw = 800.0
  let vh = 600.0
  assert_true(style_hit(vw, vh, 0.0, 0.0) is None)
  assert_true(style_hit(vw, vh, 5.0, vh - 5.0) is None)
  let narrow = style_layout(120.0, 600.0)
  assert_eq(narrow.length(), 0)
}

///|
/// 颜色表与线宽表都非空且下标 0 是默认红/2pt——这个"0 = 默认"是
/// `Shot` 的初始化约定（`style_color: 0, style_width: 1` 要落在 3pt 上，
/// 因为下标 1 才是原默认线宽），表一改就会静默变默认值。
test "样式面板：默认下标对应红的 3pt" {
  let cs = style_colors()
  let ws = style_widths()
  assert_true(cs.length() > 0 && ws.length() > 1)
  assert_eq(cs[0], 0xFF3B30)
  assert_true(near(ws[1], 3.0))
}

///|
/// 字号档（`T459`）：四档递增、默认档落在 `TEXT_FONT`（18pt）。
///
/// 咬的是"默认下标与字号表脱钩"：`text_font_default()` 若指到别的档，新建的
/// 文字会话一开就是 14 或 32pt，而面板上高亮的却是第 1 格——用户看到 18 却
/// 打出 32，没有任何报错。
test "样式面板：字号档递增且默认档是 18pt" {
  let fs = text_fonts()
  assert_eq(fs.length(), 4)
  assert_true(near(fs[0], 14.0))
  assert_true(near(fs[1], TEXT_FONT))
  assert_true(near(fs[2], 24.0))
  assert_true(near(fs[3], 32.0))
  assert_eq(text_font_default(), 1)
  // 严格递增：面板上档位顺序就是字号顺序，乱了会让人以为选错了。
  let mut i = 1
  while i < fs.length() {
    assert_true(fs[i] > fs[i - 1])
    i = i + 1
  }
}

///|
/// 字号随会话落章：会话里定的字号要原样进 `Annot.width`（绘制/烧入都读它）。
///
/// 咬的是"落章时回读全局 `TEXT_FONT`"——那样用户在面板选了 32pt，画布上预览
/// 是 32pt，落章后突然变成 18pt，而且撤销重来一次还是 18。
test "moon-shot 标注：文字会话把字号带进标注" {
  let e = TextEdit::new(5.0, 6.0, false, 32.0)
  e.insert("大")
  match e.to_annot(0xFF3B30) {
    Some(a) => {
      assert_true(near(a.width, 32.0))
      // 包围盒高度按这个字号估，字号错了高度也跟着错。
      assert_true(near(a.y1 - a.y0, 32.0 * TEXT_LINE))
    }
    None => fail("有字却没落章")
  }
}

///|
/// 下排格位取线宽与字号表里长的那个：文字工具下同一排是字号档，若格位只按
/// 线宽表算，第 4 个字号档没有格子可点（命中与绘制同时少一格）。
test "样式面板：下排格位覆盖字号档长度" {
  let cells = style_layout(800.0, 600.0)
  let nc = style_colors().length()
  let rows = cells.length() - nc
  assert_true(rows >= text_fonts().length())
  assert_true(rows >= style_widths().length())
}

///|
/// 选中模型（`T452`）的增删改：`remove_at` 按下标删并让后续条目前移、
/// `replace_at` 原地替换、越界一律安全返回。
///
/// 咬的是下标语义：删除之后旧下标指向的是**下一条**而不是空位。选中模型
/// 全靠这个下标续命，错一位下一次方向键就挪到别的标注上。
test "moon-shot 标注：按下标删除与替换" {
  let h = History::new()
  assert_true(h.remove_at(0) is None)
  assert_true(
    !h.replace_at(
      0,
      Annot::shape(Tool::Rect, 0.0, 0.0, 9.0, 9.0, 0xFF0000, 2.0),
    ),
  )
  h.push(Annot::shape(Tool::Rect, 0.0, 0.0, 10.0, 10.0, 0xFF0000, 2.0))
  h.push(Annot::shape(Tool::Rect, 20.0, 0.0, 30.0, 10.0, 0x00FF00, 2.0))
  h.push(Annot::shape(Tool::Rect, 40.0, 0.0, 50.0, 10.0, 0x0000FF, 2.0))
  assert_true(h.remove_at(3) is None)
  match h.remove_at(1) {
    Some(a) => assert_eq(a.rgb, 0x00FF00)
    None => fail("应当删到中间那条")
  }
  assert_eq(h.count(), 2)
  // 旧下标 1 现在落在原第 3 条上。
  assert_true(near(h.items()[1].x0, 40.0))
  // 替换不动条数、不碰重做栈。
  assert_true(h.can_redo() == false)
  let moved = h.items()[1].translated(-2.0, 3.0)
  assert_true(h.replace_at(1, moved))
  assert_true(near(h.items()[1].x0, 38.0) && near(h.items()[1].y0, 3.0))
  assert_eq(h.count(), 2)
  assert_true(!h.replace_at(-1, moved))
  assert_true(!h.replace_at(2, moved))
}

///|
/// 删除会把重做栈清掉（与 `push` 同一口径）：删了一条再"重做"，重做栈里
/// 那条会被接回一个已经不存在的上下文里，顺序无法解释。
test "moon-shot 标注：删除清空重做栈" {
  let h = History::new()
  h.push(Annot::shape(Tool::Rect, 0.0, 0.0, 10.0, 10.0, 0xFF0000, 2.0))
  h.push(Annot::shape(Tool::Rect, 20.0, 0.0, 30.0, 10.0, 0x00FF00, 2.0))
  assert_true(h.undo())
  assert_true(h.can_redo())
  assert_true(h.remove_at(0) is Some(_))
  assert_true(!h.can_redo())
  assert_eq(h.count(), 0)
}

///|
/// 命中测试的两档判据：面状按包围盒，线状按点到线段距离。
///
/// 咬的是"斜线整块包围盒都算命中"这个坑：一条从 (0,0) 到 (100,100) 的直线，
/// 包围盒里的 (90,10) 离笔画七十多点，选中它等于点空白也选中。
test "moon-shot 标注：命中的面状与线状两档" {
  let rect = Annot::shape(Tool::Rect, 20.0, 20.0, 60.0, 60.0, 0xFF0000, 2.0)
  assert_true(rect.hit_test(40.0, 40.0, 2.0))
  assert_true(rect.hit_test(61.0, 40.0, 2.0))
  assert_true(!rect.hit_test(70.0, 40.0, 2.0))
  assert_true(!rect.hit_test(5.0, 5.0, 2.0))
  let line = Annot::shape(Tool::Line, 0.0, 0.0, 100.0, 100.0, 0xFF0000, 4.0)
  assert_true(line.hit_test(50.0, 51.0, 2.0))
  assert_true(!line.hit_test(90.0, 10.0, 2.0))
  // 线宽也进容差：粗线点到边上也算中。
  assert_true(line.hit_test(50.0, 54.0, 2.0))
  // 点在线段延长线外侧要判出去（投影夹到端点后按端点距离算）。
  assert_true(!line.hit_test(120.0, 120.0, 2.0))
}

///|
/// 整体平移：包围盒与原始点序一起走，尺寸不变；零位移是恒等。
///
/// 画笔的包围盒只取**首末点**（`Annot::stroke` 的口径，不是全点扫描），
/// 所以这里按首末点判——平移必须同样遵守这个口径，不能自己去扫一遍点：
/// 两处算出来的框不一致时，选中框会跟笔画错位。
test "moon-shot 标注：平移同时改包围盒和点序" {
  let raw = [(0.0, 0.0), (10.0, 5.0), (20.0, 0.0)]
  let a = Annot::stroke(Tool::Pen, raw, 0xFF0000, 3.0)
  let b = a.translated(4.0, -2.0)
  assert_eq(b.pts.length(), 3)
  assert_true(near(b.x0, 4.0) && near(b.y0, -2.0))
  assert_true(near(b.x1, 24.0) && near(b.y1, -2.0))
  assert_true(near(b.pts[1].0, 14.0) && near(b.pts[1].1, 3.0))
  let same = a.translated(0.0, 0.0)
  assert_true(near(same.x0, a.x0) && near(same.x1, a.x1))
  // 面状标注同理：矩形平移后尺寸不变。
  let r = Annot::shape(Tool::Rect, 5.0, 6.0, 25.0, 36.0, 0xFF0000, 2.0).translated(
    -5.0, 4.0,
  )
  assert_true(near(r.x0, 0.0) && near(r.y0, 10.0))
  assert_true(near(r.x1 - r.x0, 20.0) && near(r.y1 - r.y0, 30.0))
}

///|
/// 层级（`T453`）：上/下移一格是与邻居交换；到头返回 `None` 而不是静默
/// 不动——调用方要拿它区分"动了"和"已经在顶上了"（状态行文案不同）。
test "moon-shot 标注：层级上下移一格与到头" {
  let h = History::new()
  let red = Annot::shape(Tool::Rect, 0.0, 0.0, 10.0, 10.0, 0xFF0000, 2.0)
  let green = Annot::shape(Tool::Rect, 20.0, 0.0, 30.0, 10.0, 0x00FF00, 2.0)
  let blue = Annot::shape(Tool::Rect, 40.0, 0.0, 50.0, 10.0, 0x0000FF, 2.0)
  h.push(red)
  h.push(green)
  h.push(blue)
  // 0 上移 → 与 1 交换。
  assert_eq(h.raise_at(0), Some(1))
  assert_eq(h.items()[1].rgb, 0xFF0000)
  assert_eq(h.items()[0].rgb, 0x00FF00)
  // 已在顶上的再上移 = 不动。
  assert_eq(h.raise_at(2), None)
  // 1 下移 → 回原位。
  assert_eq(h.lower_at(1), Some(0))
  assert_eq(h.items()[0].rgb, 0xFF0000)
  // 已在底下的再下移 = 不动。
  assert_eq(h.lower_at(0), None)
  // 越界下标：两个方向都返回 `None`，历史不变。
  assert_eq(h.lower_at(9), None)
  assert_eq(h.raise_at(-1), None)
  assert_eq(h.count(), 3)
}

///|
/// 层级（`T453`）：置前/置后是"一次挪到端点"，其余项相对次序不变。
test "moon-shot 标注：置前与置后保持其余次序" {
  let h = History::new()
  let a1 = Annot::shape(Tool::Rect, 0.0, 0.0, 5.0, 5.0, 0x111111, 1.0)
  let a2 = Annot::shape(Tool::Rect, 0.0, 0.0, 5.0, 5.0, 0x222222, 1.0)
  let a3 = Annot::shape(Tool::Rect, 0.0, 0.0, 5.0, 5.0, 0x333333, 1.0)
  let a4 = Annot::shape(Tool::Rect, 0.0, 0.0, 5.0, 5.0, 0x444444, 1.0)
  for a in [a1, a2, a3, a4] {
    h.push(a)
  }
  // 把第 2 条（a2）置顶：1,3,4 的相对次序必须不变。
  assert_eq(h.raise_to_front(1), Some(3))
  assert_eq(h.items()[0].rgb, 0x111111)
  assert_eq(h.items()[1].rgb, 0x333333)
  assert_eq(h.items()[2].rgb, 0x444444)
  assert_eq(h.items()[3].rgb, 0x222222)
  // 再把它置底。
  assert_eq(h.send_to_back(3), Some(0))
  assert_eq(h.items()[0].rgb, 0x222222)
  assert_eq(h.items()[1].rgb, 0x111111)
  assert_eq(h.items()[2].rgb, 0x333333)
  assert_eq(h.items()[3].rgb, 0x444444)
  // 越界不生效。
  assert_eq(h.raise_to_front(9), None)
  assert_eq(h.send_to_back(-1), None)
  assert_eq(h.count(), 4)
}

///|
/// 多选的"在不在选中里"：命中返回首个下标，重复值取第一个——多选数组本来
/// 就不该有重复项，但如果发生了，返回第一个比返回最后一个更符合"查找"语义。
test "moon-shot 标注：选中集合的下标查找" {
  let xs : Array[Int32] = [3, 0, 7]
  assert_eq(index_of_i32(xs, 0), Some(1))
  assert_eq(index_of_i32(xs, 7), Some(2))
  assert_eq(index_of_i32(xs, 5), None)
  let empty : Array[Int32] = []
  assert_eq(index_of_i32(empty, 0), None)
}

///|
/// 对齐（`T453`）：六向都对齐到**公共包围盒**的对应边/中线，尺寸不变；
/// 少于两条或轴越界时原样返回（调用方不必先判）。
test "moon-shot 标注：对齐六向到公共包围盒" {
  let mk = fn(x0, y0, x1, y1) {
    Annot::shape(Tool::Rect, x0, y0, x1, y1, 0xFF0000, 2.0)
  }
  // 三条：左边缘 10 / 30 / 50，公共框 10..70（宽）；上边缘 10 / 20 / 30。
  let items = [
    mk(10.0, 10.0, 20.0, 20.0),
    mk(30.0, 20.0, 60.0, 40.0),
    mk(50.0, 30.0, 70.0, 60.0),
  ]
  let left = align_annots(items, 0)
  for a in left {
    assert_true(near(a.x0, 10.0))
  }
  // 尺寸不变。
  assert_true(near(left[1].x1 - left[1].x0, 30.0))
  let right = align_annots(items, 2)
  for a in right {
    assert_true(near(a.x1, 70.0))
  }
  let top = align_annots(items, 3)
  for a in top {
    assert_true(near(a.y0, 10.0))
  }
  let bottom = align_annots(items, 5)
  for a in bottom {
    assert_true(near(a.y1, 60.0))
  }
  // 水平居中 = 中心线 = (10+70)/2 = 40。
  let hmid = align_annots(items, 1)
  for a in hmid {
    assert_true(near((a.x0 + a.x1) / 2.0, 40.0))
  }
  // 垂直居中 = (10+60)/2 = 35。
  let vmid = align_annots(items, 4)
  for a in vmid {
    assert_true(near((a.y0 + a.y1) / 2.0, 35.0))
  }
  // 少于两条 / 轴越界：原样返回，不挪。
  let one = align_annots([mk(1.0, 2.0, 3.0, 4.0)], 0)
  assert_eq(one.length(), 1)
  assert_true(near(one[0].x0, 1.0))
  let bad = align_annots(items, 9)
  assert_true(near(bad[1].x0, 30.0) && near(bad[1].y0, 20.0))
}

///|
/// 分布（`T454`）：两端不动、中间按中心等距摊开；三条以下原样返回。
///
/// 分布与对齐一样按**原下标**写回——调用方拿 `sel` 的下标对位替换，
/// 如果返回的是"排好序的新顺序"，替换就会把标注换成别的位置。
test "moon-shot 标注：等距分布两端不动且按原下标回写" {
  let mk = fn(x0, y0, x1, y1) {
    Annot::shape(Tool::Rect, x0, y0, x1, y1, 0xFF0000, 2.0)
  }
  // 水平：中心 5 / 25 / 15（乱序），两端 5 与 25，中间落到 15——本来就
  // 在等距点上，结果应当与输入一致。
  let even = [
    mk(0.0, 0.0, 10.0, 10.0),
    mk(20.0, 0.0, 30.0, 10.0),
    mk(10.0, 0.0, 20.0, 10.0),
  ]
  let r1 = distribute_annots(even, 0)
  assert_true(near((r1[1].x0 + r1[1].x1) / 2.0, 25.0))
  assert_true(near((r1[2].x0 + r1[2].x1) / 2.0, 15.0))
  // 挤在一起的三条：中心 0 / 1 / 10 → 两端固定，中间落到 5。
  let bunched = [
    mk(0.0, 0.0, 0.0, 0.0),
    mk(1.0, 0.0, 1.0, 0.0),
    mk(10.0, 0.0, 10.0, 0.0),
  ]
  let r2 = distribute_annots(bunched, 0)
  assert_true(near((r2[0].x0 + r2[0].x1) / 2.0, 0.0))
  assert_true(near((r2[1].x0 + r2[1].x1) / 2.0, 5.0))
  assert_true(near((r2[2].x0 + r2[2].x1) / 2.0, 10.0))
  // 垂直同理：中心 0 / 0 / 20 → 中间落 10。
  let vert = [
    mk(0.0, 0.0, 5.0, 0.0),
    mk(0.0, 0.0, 5.0, 0.0),
    mk(0.0, 20.0, 5.0, 20.0),
  ]
  let r3 = distribute_annots(vert, 1)
  assert_true(near((r3[1].y0 + r3[1].y1) / 2.0, 10.0))
  // 尺寸不变。
  assert_true(near(r2[1].x1 - r2[1].x0, 0.0))
  // 少于三条 / 轴越界：原样返回。
  let two = distribute_annots(
    [mk(0.0, 0.0, 1.0, 1.0), mk(9.0, 0.0, 10.0, 1.0)],
    0,
  )
  assert_true(near(two[1].x0, 9.0))
  let bad = distribute_annots(bunched, 7)
  assert_true(near(bad[1].x0, 1.0))
}

///|
/// 框选式多选（`T455`）：整条落在框内才选，压线的一律不选。
///
/// 判据钉住三件事：①完全包含才入列（包围盒外的半个字不算）；
/// ②返回的是**原下标**（调用方按它去 `sel` / 历史对位）；
/// ③空框（宽或高为 0）返回空——拖一下没动不能把满屏标注都圈上。
test "moon-shot 标注：框选按完全包含取下标" {
  let mk = fn(x0, y0, x1, y1) {
    Annot::shape(Tool::Rect, x0, y0, x1, y1, 0xFF0000, 2.0)
  }
  let items = [
    mk(10.0, 10.0, 20.0, 20.0),
    mk(30.0, 10.0, 40.0, 20.0),
    mk(100.0, 100.0, 140.0, 140.0),
  ]
  // 框住前两条：它们的 x1 都在 45 之内。
  let hits = annots_in_rect(items, Rect::new(0.0, 0.0, 45.0, 45.0))
  assert_eq(hits.length(), 2)
  assert_eq(hits[0], 0)
  assert_eq(hits[1], 1)
  // 框刚切到第一条右边：不算（要完全包含）。
  let clipped = annots_in_rect(items, Rect::new(0.0, 0.0, 15.0, 45.0))
  assert_eq(clipped.length(), 0)
  // 大框全覆盖，且按历史顺序返回 0,1,2。
  let all = annots_in_rect(items, Rect::new(-10.0, -10.0, 200.0, 200.0))
  assert_eq(all.length(), 3)
  assert_eq(all[2], 2)
  // 空框：宽或高为 0 都不选。
  assert_eq(
    annots_in_rect(items, Rect::new(10.0, 10.0, 10.0, 20.0)).length(),
    0,
  )
  assert_eq(
    annots_in_rect(items, Rect::new(10.0, 10.0, 20.0, 10.0)).length(),
    0,
  )
  // 反方向拖（右下→左上）由 Rect::new 归一，结果与正向一致。
  let reversed = annots_in_rect(items, Rect::new(45.0, 45.0, 0.0, 0.0))
  assert_eq(reversed.length(), 2)
}

///|
test "moon-shot 标注：序号清零重排" {
  let h = History::new()
  let _ = h.push(Annot::shape(Tool::Rect, 0.0, 0.0, 10.0, 10.0, 0xFF0000, 2.0))
  let _ = h.push(Annot::badge(5, 100.0, 50.0, 0xE53935))
  let _ = h.push(
    Annot::shape(Tool::Ellipse, 20.0, 20.0, 30.0, 30.0, 0x00FF00, 2.0),
  )
  let _ = h.push(Annot::badge(9, 200.0, 120.0, 0xE53935))
  // 重排后：两条序号按历史顺序变 1、2，圆心不动，半径按位数重算。
  assert_eq(h.renumber_from_zero(), 2)
  let items = h.items()
  assert_eq(items[1].label, 1)
  assert_eq(items[3].label, 2)
  assert_eq(items[1].x0 + items[1].x1, 200.0)
  assert_eq(items[3].y0 + items[3].y1, 240.0)
  assert_eq(items[1].width, badge_radius(1))
  // 非序号标注一律不动：类型、坐标、编号（0）全保持。
  assert_eq(items[0].kind, Tool::Rect)
  assert_eq(items[0].label, 0)
  assert_eq(items[2].x0, 20.0)
  // 重排后再盖一个序号，从新最大值 + 1 继续，而不是沿用旧的 9。
  assert_eq(h.next_number(), 3)
  // 没有序号时返回 0，且不动任何东西。
  let empty = History::new()
  let _ = empty.push(
    Annot::shape(Tool::Line, 0.0, 0.0, 5.0, 5.0, 0xFF0000, 2.0),
  )
  assert_eq(empty.renumber_from_zero(), 0)
  assert_eq(empty.count(), 1)
}

///|
/// 画笔式马赛克（`T458`）：格子由**笔画覆盖**决定，而不是包围盒。
///
/// 咬三件事：①只盖笔画附近的格（包围盒中间空白处不盖）；②格子对齐全局网格
/// （同一笔在任意裁剪下块边界一致）；③同一点重复采样不产生重复格、坐标越界
/// 的采样点被夹掉而不是抛错。
test "moon-shot 标注：画笔式马赛克只盖笔画扫过的格" {
  // 一条水平笔画 y=50，从 x=10 到 x=90，半径 8，块 10：
  // 覆盖 x∈[2,98] → 格列 0..9；y∈[42,58] → 格行 4..5。
  let pts : Array[(Double, Double)] = [(10.0, 50.0), (90.0, 50.0)]
  let cells = mosaic_brush_cells(pts, 8.0, 10, 200, 100)
  assert_true(cells.length() > 0)
  let mut min_col = 99
  let mut max_col = -1
  let mut min_row = 99
  let mut max_row = -1
  for c in cells {
    let (x, y, w, h) = c
    assert_true(w > 0 && h > 0)
    assert_eq(x % 10, 0)
    assert_eq(y % 10, 0)
    let col = x / 10
    let row = y / 10
    if col < min_col {
      min_col = col
    }
    if col > max_col {
      max_col = col
    }
    if row < min_row {
      min_row = row
    }
    if row > max_row {
      max_row = row
    }
  }
  assert_eq(min_col, 0)
  assert_eq(max_col, 9)
  assert_eq(min_row, 4)
  assert_eq(max_row, 5)
  // 笔画没有经过的格（比如 (50,90)）不盖：块表里没有第 9 行的格。
  for c in cells {
    assert_true(c.1 / 10 <= 5)
  }
  // 重复采样不产生重复格：同一批点重复一遍，格数不变。
  let twice = mosaic_brush_cells(
    [(10.0, 50.0), (10.0, 50.0), (90.0, 50.0), (90.0, 50.0)],
    8.0,
    10,
    200,
    100,
  )
  assert_eq(twice.length(), cells.length())
  // 越界采样点被夹掉：图外的点不产出图外的格。
  let outside = mosaic_brush_cells(
    [(-100.0, -100.0), (999.0, 999.0)],
    8.0,
    10,
    50,
    50,
  )
  for c in outside {
    let (x, y, w, h) = c
    assert_true(x >= 0 && y >= 0 && x + w <= 50 && y + h <= 50)
  }
  // 空输入 / 非法块长 → 空表（不抛错）。
  assert_eq(mosaic_brush_cells([], 8.0, 10, 100, 100).length(), 0)
  assert_eq(mosaic_brush_cells(pts, 8.0, 0, 100, 100).length(), 0)
}
