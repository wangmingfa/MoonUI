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
/// 文字会话：插入 / 退格都在**插入点**处做，不是总在末尾。
///
/// 咬的是"实现成 `text + s`"这种写法——末尾追加在光标移到中间之后就错了，
/// 而错了没有任何报错，只是字插到了句子最后。
test "moon-shot 标注：文字会话按插入点插入与退格" {
  let e = TextEdit::new(10.0, 20.0, false)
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
  let e = TextEdit::new(0.0, 0.0, true)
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
  let e = TextEdit::new(5.0, 6.0, true)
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
