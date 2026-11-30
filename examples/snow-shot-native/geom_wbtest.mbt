///|
/// `geom.mbt` 的判据。全是纯计算，不需要窗口、不需要屏幕录制授权，在
/// `moon test` 的 core 口径里就能跑。
///
/// 这一组判据针对的是"算错了照样能编译、跑起来只是手感不对"的那类 bug：
/// 拖动时矩形悄悄变尺寸、拖边变成搬整块、贴边平移把选区压扁。**每条都写成
/// 能被一次语义改动打红**（见各条注释里"咬的是什么"）。

///|
fn near(a : Double, b : Double) -> Bool {
  let d = a - b
  if d < 0.0 {
    -d <= 0.001
  } else {
    d <= 0.001
  }
}

///|
/// 命中结果是不是指定的那个手柄。`Hit` 不 derive `Eq`（`Body`/`Miss` 没有
/// payload，比 `Handle` 更值得单独断言），这里按语义拆开写。
fn hit_is(h : Hit, want : Handle) -> Bool {
  match h {
    Hit::Edge(got) => got == want
    _ => false
  }
}

///|
fn hit_is_body(h : Hit) -> Bool {
  match h {
    Hit::Body => true
    _ => false
  }
}

///|
fn hit_is_miss(h : Hit) -> Bool {
  match h {
    Hit::Miss => true
    _ => false
  }
}

///|
/// 一次四向拖拽都该归一成同一个矩形：起点在哪一侧都不影响结果。
/// 咬的是"只做了 min/max 一半"这类错（例如 `x` 归一了、`y` 忘了）。
test "snow-shot 几何：Rect::new 四个方向与双轴翻转都归一" {
  let base = Rect::new(100.0, 50.0, 300.0, 200.0)
  for
    r in [
      Rect::new(100.0, 50.0, 300.0, 200.0),
      Rect::new(300.0, 50.0, 100.0, 200.0),
      Rect::new(100.0, 200.0, 300.0, 50.0),
      Rect::new(300.0, 200.0, 100.0, 50.0),
    ] {
    assert_true(near(r.x0, base.x0))
    assert_true(near(r.y0, base.y0))
    assert_true(near(r.x1, base.x1))
    assert_true(near(r.y1, base.y1))
    assert_true(near(r.width(), 200.0))
    assert_true(near(r.height(), 150.0))
  }
}

///|
/// 角的优先级：20×20 的小矩形上四条边的热区会把整块盖满，若先判边，四角
/// 永远选不中、也永远平移不了。咬的是 `hit` 里"角 → 边"的次序被换掉。
test "snow-shot 几何：小矩形上四角仍然优先，边中点让位给角" {
  let r = Rect::new(100.0, 100.0, 120.0, 120.0)
  let tol = 7.0
  assert_true(hit_is(r.hit(100.0, 100.0, tol), Handle::NW))
  assert_true(hit_is(r.hit(120.0, 100.0, tol), Handle::NE))
  assert_true(hit_is(r.hit(120.0, 120.0, tol), Handle::SE))
  assert_true(hit_is(r.hit(100.0, 120.0, tol), Handle::SW))
  // 14×14 时边中点 (7,0) 距 NW 角的切比雪夫距离正好 7 = tol，被角吃掉——
  // 这是**预期取舍**（拖到角调整的是两条边，结果只会更大不会更小），不是 bug。
  // 判据只要求"整个矩形里没有点落空"，别让这一格变成 `Miss`。
  let tiny = Rect::new(100.0, 100.0, 114.0, 114.0)
  let mut y = 100.0
  while y <= 114.0 {
    let mut x = 100.0
    while x <= 114.0 {
      assert_true(!hit_is_miss(tiny.hit(x, y, tol)))
      x = x + 2.0
    }
    y = y + 2.0
  }
}

///|
/// 中等矩形上八个方位的分工：角归角、边归边、内部归 `Body`、外面归 `Miss`。
/// 咬的是"边热区按整个矩形算"（那样内部也会被判成边，永远平移不了）与
/// "`contains` 用了开区间"（内部边缘的点落空）。
test "snow-shot 几何：八个方位与内部/空白各归各位" {
  let r = Rect::new(100.0, 100.0, 400.0, 300.0)
  let tol = 7.0
  assert_true(hit_is(r.hit(100.0, 100.0, tol), Handle::NW))
  assert_true(hit_is(r.hit(250.0, 100.0, tol), Handle::N))
  assert_true(hit_is(r.hit(400.0, 100.0, tol), Handle::NE))
  assert_true(hit_is(r.hit(400.0, 200.0, tol), Handle::E))
  assert_true(hit_is(r.hit(400.0, 300.0, tol), Handle::SE))
  assert_true(hit_is(r.hit(250.0, 300.0, tol), Handle::S))
  assert_true(hit_is(r.hit(100.0, 300.0, tol), Handle::SW))
  assert_true(hit_is(r.hit(100.0, 200.0, tol), Handle::W))
  // 内部：离四条边都超过 tol 的地方必须是 Body。
  assert_true(hit_is_body(r.hit(250.0, 200.0, tol)))
  assert_true(hit_is_body(r.hit(110.0, 110.0, tol)))
  // 外面：超过 tol 就是空白。
  assert_true(hit_is_miss(r.hit(88.0, 200.0, tol)))
  assert_true(hit_is_miss(r.hit(250.0, 84.0, tol)))
  assert_true(hit_is_miss(r.hit(412.0, 200.0, tol)))
}

///|
/// 热区是有界的：贴着边 `tol` 以内算这条边，`tol + 1` 之外不算。
/// 咬的是"热区写成 >= 0 之类的恒真条件"——那种错会让整屏都变成调整区。
test "snow-shot 几何：边的热区有界，不吞掉远方的点" {
  let r = Rect::new(100.0, 100.0, 400.0, 300.0)
  let tol = 7.0
  assert_true(hit_is(r.hit(250.0, 107.0, tol), Handle::N))
  assert_true(hit_is(r.hit(250.0, 94.0, tol), Handle::N))
  // 108 距顶边 8 > 7：落到 Body，不该还是 N。
  assert_true(hit_is_body(r.hit(250.0, 108.0, tol)))
  // 92 距顶边 8 > 7：落到 Miss。
  assert_true(hit_is_miss(r.hit(250.0, 92.0, tol)))
}

///|
/// 调整只动被拖的那条边。咬的是"resize 里拿错了锚点"——例如拖 N 却把
/// `y1` 也改了（矩形被搬走一半），这类错在真机上表现为"拖顶边想变高，
/// 结果底边跟着跑"，很难靠眼睛定位到行。
test "snow-shot 几何：拖边只动那条边，拖角只动相邻两条" {
  let r = Rect::new(100.0, 100.0, 400.0, 300.0)
  let n = r.resize(Handle::N, 250.0, 60.0)
  assert_true(near(n.x0, 100.0))
  assert_true(near(n.x1, 400.0))
  assert_true(near(n.y0, 60.0))
  assert_true(near(n.y1, 300.0))
  let e = r.resize(Handle::E, 500.0, 200.0)
  assert_true(near(e.x0, 100.0))
  assert_true(near(e.y0, 100.0))
  assert_true(near(e.x1, 500.0))
  assert_true(near(e.y1, 300.0))
  let nw = r.resize(Handle::NW, 80.0, 70.0)
  assert_true(near(nw.x0, 80.0))
  assert_true(near(nw.y0, 70.0))
  assert_true(near(nw.x1, 400.0))
  assert_true(near(nw.y1, 300.0))
  let se = r.resize(Handle::SE, 380.0, 280.0)
  assert_true(near(se.x0, 100.0))
  assert_true(near(se.y0, 100.0))
  assert_true(near(se.x1, 380.0))
  assert_true(near(se.y1, 280.0))
}

///|
/// 拖过头要能翻过来，而且要仍然归一。咬的是"resize 里不做归一、直接拼
/// 字段"——那样拖 NW 越过右下角会得到 `x0 > x1`，`width()` 变负，绘制与
/// 保存的尺寸全乱（保存时会 `clampf(rw, 1.0, ...)`，于是存出一张 1px 图）。
test "snow-shot 几何：拖过对边会翻转，但矩形始终归一" {
  let r = Rect::new(100.0, 100.0, 200.0, 200.0)
  let flipped = r.resize(Handle::NW, 260.0, 280.0)
  assert_true(flipped.x0 < flipped.x1)
  assert_true(flipped.y0 < flipped.y1)
  assert_true(near(flipped.x0, 200.0))
  assert_true(near(flipped.x1, 260.0))
  assert_true(near(flipped.y0, 200.0))
  assert_true(near(flipped.y1, 280.0))
  assert_true(flipped.width() > 0.0 && flipped.height() > 0.0)
}

///|
/// 平移：尺寸一位不差，只挪位置。咬的是"平移里顺手做了 clamp 尺寸"或
/// "把 dx/dy 当成新原点"。
test "snow-shot 几何：平移保持尺寸" {
  let r = Rect::new(100.0, 100.0, 400.0, 300.0)
  let m = r.translated(40.0, -25.0)
  assert_true(near(m.x0, 140.0))
  assert_true(near(m.y0, 75.0))
  assert_true(near(m.width(), r.width()))
  assert_true(near(m.height(), r.height()))
}

///|
/// 推进视口的三种情形：右侧超界贴右（尺寸不变）、左侧超界贴左（尺寸不变）、
/// 本身比视口大则裁到视口。咬的是"逐坐标 clamp"那种写法——它会把贴到边上的
/// 矩形压扁（`x0` 与 `x1` 各自被夹，宽度就少了），真机上的表现是"拖到屏幕
/// 边上，选区突然变窄"。
test "snow-shot 几何：推进视口保尺寸，超出视口才裁" {
  let vw = 1000.0
  let vh = 800.0
  let r = Rect::new(900.0, 700.0, 1100.0, 900.0)
  let c = r.clamp_inside(vw, vh)
  assert_true(near(c.width(), r.width()))
  assert_true(near(c.height(), r.height()))
  assert_true(near(c.x1, 1000.0))
  assert_true(near(c.y1, 800.0))
  assert_true(near(c.x0, 800.0))
  assert_true(near(c.y0, 600.0))
  let left = Rect::new(-50.0, -20.0, 150.0, 130.0)
  let cl = left.clamp_inside(vw, vh)
  assert_true(near(cl.x0, 0.0))
  assert_true(near(cl.y0, 0.0))
  assert_true(near(cl.width(), left.width()))
  assert_true(near(cl.height(), left.height()))
  let huge = Rect::new(-100.0, -100.0, vw + 100.0, vh + 100.0)
  let ch = huge.clamp_inside(vw, vh)
  assert_true(near(ch.x0, 0.0))
  assert_true(near(ch.y0, 0.0))
  assert_true(near(ch.x1, vw))
  assert_true(near(ch.y1, vh))
}

///|
/// 闭环：`Painter` 画手柄用的点，与 `hit` 判命中的点必须是同一处。
///
/// 这条是本组里最值得留着的一条——画与判各写一套坐标是最典型的分叉：
/// 手柄画在角上、热区算在别处，用起来就是"明明点在手柄上却没反应"。判据
/// 不从绘制代码里取坐标（那样等于自己验自己），而是拿 `handle_point` 的
/// 输出重新喂回 `hit`：**同一个函数既供绘制又供命中**，闭环才算成立。
test "snow-shot 几何：画手柄的点就是命中判定的点" {
  let r = Rect::new(120.0, 90.0, 520.0, 390.0)
  let tol = 7.0
  let hs = all_handles()
  assert_eq(hs.length(), 8)
  let mut i = 0
  while i < hs.length() {
    let h = hs[i]
    let (px, py) = r.handle_point(h)
    assert_true(hit_is(r.hit(px, py, tol), h))
    i = i + 1
  }
}

///|
/// `Enter` 的保存目标：没选区 = 整屏，有选区 = 选区本身。
///
/// 咬的是"没选区时直接 return / 什么都不存"那种写法——它在代码里看着合理
/// （没选东西凭什么存），但用户最常见的动作恰恰是"打开、Enter、发图"，
/// 那条路一旦空转，整个全屏截图用法就没了。真机判据见 `SNOW_SHOT_AUTOSAVE_MS`。
test "snow-shot 几何：Enter 没选区就存整屏" {
  let region = Rect::new(100.0, 50.0, 500.0, 350.0)
  let with_region = save_target(true, region, 2560.0, 1400.0)
  assert_true(near(with_region.x0, 100.0))
  assert_true(near(with_region.y0, 50.0))
  assert_true(near(with_region.width(), 400.0))
  assert_true(near(with_region.height(), 300.0))
  let whole = save_target(false, region, 2560.0, 1400.0)
  assert_true(near(whole.x0, 0.0))
  assert_true(near(whole.y0, 0.0))
  assert_true(near(whole.x1, 2560.0))
  assert_true(near(whole.y1, 1400.0))
}

///|
/// 放大镜落点：右下为常态，贴上/贴右要翻到左上，翻不过去就夹回视口。
/// 咬的是"只判断了一次越界"（右翻之后没再判下）与"翻到负坐标"（画到看不见
/// 的地方，用户以为取色坏了）。
test "snow-shot 几何：放大镜方块贴着光标走，越界就翻边" {
  let box = 130.0
  let (x1, y1) = magnifier_origin(400.0, 300.0, box, 2560.0, 1400.0)
  assert_true(near(x1, 420.0))
  assert_true(near(y1, 320.0))
  // 贴右边：翻到光标左侧。
  let (x2, _) = magnifier_origin(2500.0, 300.0, box, 2560.0, 1400.0)
  assert_true(x2 + box <= 2560.0)
  assert_true(x2 < 2500.0)
  // 贴下边：翻到光标上方。
  let (_, y3) = magnifier_origin(400.0, 1350.0, box, 2560.0, 1400.0)
  assert_true(y3 + box <= 1400.0)
  assert_true(y3 < 1350.0)
  // 右下角同时越界：两轴都翻。
  let (x4, y4) = magnifier_origin(2550.0, 1390.0, box, 2560.0, 1400.0)
  assert_true(x4 + box <= 2560.0)
  assert_true(y4 + box <= 1400.0)
  // 视口比方块还小：夹回 (0, 0)，不能是负坐标。
  let (x5, y5) = magnifier_origin(50.0, 40.0, box, 100.0, 90.0)
  assert_true(near(x5, 0.0))
  assert_true(near(y5, 0.0))
}

///|
/// 画布行号是"上下翻转"的：PNG 第 0 行在画布最后一行。
/// 咬的是漏翻或多翻一次——两种都会让取色读到屏幕上对称的位置，肉眼很难发现
/// （尤其取的是纯色背景时，"看起来也对"）。
test "snow-shot 几何：PNG 行与画布行互为翻转" {
  let h = 2654
  assert_eq(canvas_row_for_png(0, h), h - 1)
  assert_eq(canvas_row_for_png(h - 1, h), 0)
  assert_eq(canvas_row_for_png(1234, h), h - 1 - 1234)
  // 翻两次回到原点。
  assert_eq(canvas_row_for_png(canvas_row_for_png(777, h), h), 777)
}
