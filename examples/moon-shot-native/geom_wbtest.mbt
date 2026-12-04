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
test "moon-shot 几何：Rect::new 四个方向与双轴翻转都归一" {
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
test "moon-shot 几何：小矩形上四角仍然优先，边中点让位给角" {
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
test "moon-shot 几何：八个方位与内部/空白各归各位" {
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
test "moon-shot 几何：边的热区有界，不吞掉远方的点" {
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
test "moon-shot 几何：拖边只动那条边，拖角只动相邻两条" {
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
test "moon-shot 几何：拖过对边会翻转，但矩形始终归一" {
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
test "moon-shot 几何：平移保持尺寸" {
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
test "moon-shot 几何：推进视口保尺寸，超出视口才裁" {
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
test "moon-shot 几何：画手柄的点就是命中判定的点" {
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
/// 那条路一旦空转，整个全屏截图用法就没了。真机判据见 `MOON_SHOT_AUTOSAVE_MS`。
test "moon-shot 几何：Enter 没选区就存整屏" {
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
/// 什么时候保存该走"抓窗口自身内容"（`T438`）：自动命中 + 抓屏底图 + 零标注。
///
/// 咬的是三个条件里少写一个的版本：①没判 `auto` 会把**手拖的矩形**当成窗口
/// （那个矩形与任何窗口都不对应，抓出来是"光标所在的那只窗"，不是用户框的）；
/// ②没判 `from_capture` 会在换过底图的图上抓屏幕上的窗（抓的不是用户看到的那
/// 张图）；③没判标注数会把标注丢掉（标注坐标是屏幕逻辑坐标，套进窗口图要平移，
/// 这版没做）。三条都有真跑读数兜着：`MOON_SHOT_DEMO_HOVER` 命中窗口后
/// `saved(window)`；带 `MOON_SHOT_DEMO_ANNOT=1` 则退回 `saved(baked)`。
test "moon-shot 几何：抓窗口内容的三个前提缺一不可" {
  assert_true(use_window_capture(true, true, 0))
  assert_false(use_window_capture(false, true, 0))
  assert_false(use_window_capture(true, false, 0))
  assert_false(use_window_capture(true, true, 1))
}

///|
/// 换底图后的换算系数：`iw / 视口宽`，退化输入退回 1.0。
///
/// 咬的是"沿用抓屏 scale"那种写法：抓屏图与屏幕同尺寸，系数看着永远是屏幕
/// 倍率；一旦打开一张 1024 宽的图（视口 2560 逻辑宽），正确系数是 0.4，
/// 用屏幕倍率 2.0 会把选区算到 5 倍远的地方——真跑时落盘的是整屏而不是裁块。
/// 真机判据见 `MOON_SHOT_DEMO_OPEN` + `MOON_SHOT_AUTOSAVE_MS`（1024×516 的图
/// 摆 40% 选区，落盘 409×230，逐像素与源图对应块相同）。
test "moon-shot 几何：换底图后系数跟图走，不是屏幕倍率" {
  assert_true(near(fit_scale(1024, 2560.0), 0.4))
  assert_true(near(fit_scale(5120, 2560.0), 2.0))
  // 等比：竖向系数相同（Contain 不拉伸）
  assert_true(near(fit_scale(516, 1290.0), 0.4))
  // 退化输入不炸也不除零
  assert_true(near(fit_scale(0, 2560.0), 1.0))
  assert_true(near(fit_scale(1024, 0.0), 1.0))
}

///|
/// 放大镜落点：右下为常态，贴上/贴右要翻到左上，翻不过去就夹回视口。
/// 咬的是"只判断了一次越界"（右翻之后没再判下）与"翻到负坐标"（画到看不见
/// 的地方，用户以为取色坏了）。
test "moon-shot 几何：放大镜整块（含 HEX 条）贴着光标走，越界就翻边" {
  let box = 130.0
  let bar = 28.0
  let bh = box + bar
  // 常态：光标右下 pad = 20。
  let (x1, y1) = magnifier_rect_origin(400.0, 300.0, box, bh, 2560.0, 1400.0)
  assert_true(near(x1, 420.0))
  assert_true(near(y1, 320.0))
  // 贴右边：翻到光标左侧。
  let (x2, _) = magnifier_rect_origin(2500.0, 300.0, box, bh, 2560.0, 1400.0)
  assert_true(x2 + box <= 2560.0)
  assert_true(x2 < 2500.0)
  // 贴下沿：整块（方块 + 条）翻到光标上方并留在视口内——只按方块算的旧
  // 口径会让条伸出屏外，看不见色值。
  let (_, y3) = magnifier_rect_origin(400.0, 1330.0, box, bh, 2560.0, 1400.0)
  assert_true(y3 + bh <= 1400.0)
  assert_true(y3 < 1330.0)
  // 右下角同时越界：两轴都翻。
  let (x4, y4) = magnifier_rect_origin(2550.0, 1390.0, box, bh, 2560.0, 1400.0)
  assert_true(x4 + box <= 2560.0)
  assert_true(y4 + bh <= 1400.0)
  // 宽高不等也要各自罩住：条宽于方块时右沿按条宽夹。
  let (x5, _) = magnifier_rect_origin(
    2500.0,
    300.0,
    box + 60.0,
    bh,
    2560.0,
    1400.0,
  )
  assert_true(x5 + box + 60.0 <= 2560.0)
  // 视口比整块还小：夹回 (0, 0)，不能是负坐标。
  let (x6, y6) = magnifier_rect_origin(50.0, 40.0, box, bh, 100.0, 90.0)
  assert_true(near(x6, 0.0))
  assert_true(near(y6, 0.0))
}

///|
/// 取样包围盒：13×13 个格子中心落进图内才计入；全部越界返回零矩形。
test "moon-shot 几何：放大镜取样包围盒按格子中心算，越界点排除" {
  // 2x 缩放的屏幕中心：光标 (1280, 700)，格距 1 逻辑点 = 2 物理像素。
  // half = 6 → 格子中心在 -6..+6 逻辑点，物理像素 -12..+12（相对中心 2560）。
  let (x0, y0, w, h) = loupe_sample_box(1280.0, 700.0, 13, 2.0, 5120, 2880)
  assert_eq(x0, 2548)
  assert_eq(y0, 1388)
  // 13 格、格距 2 像素 → 包围盒正好 25 像素宽（两端各 12）。
  assert_eq(w, 25)
  assert_eq(h, 25)
  // 光标贴左上角：左/上越界的格子被排除，包围盒从 (0,0) 起，缩到 7×7。
  let (x1, y1, w1, h1) = loupe_sample_box(0.0, 0.0, 13, 1.0, 100, 100)
  assert_eq(x1, 0)
  assert_eq(y1, 0)
  assert_eq(w1, 7)
  assert_eq(h1, 7)
  // 光标整块在图外：一颗都不在 → 零矩形。
  let (_, _, w2, h2) = loupe_sample_box(-1000.0, -1000.0, 13, 1.0, 100, 100)
  assert_eq(w2, 0)
  assert_eq(h2, 0)
  // 1x 缩放、格距 1 像素：13 格 → 13 像素宽。
  let (_, _, w3, _) = loupe_sample_box(50.0, 50.0, 13, 1.0, 200, 200)
  assert_eq(w3, 13)
}

///|
/// 从读回块里取色：下标算对、越界 -1、透明 -1、不透明逐位精确。
test "moon-shot 几何：放大镜取色下标与越界/透明口径" {
  // 3×2 块，紧排 RGBA；左上 (10,20) 起。
  let b : Bytes = Bytes::from_array([
    0x11, 0x22, 0x33, 0xFF, // (10,20)
     0x44, 0x55, 0x66, 0xFF, // (11,20)
     0x00, 0x00, 0x00, 0x00, // (12,20) 透明
     0xAA, 0xBB, 0xCC, 0xFF, // (10,21)
     0x01, 0x02, 0x03, 0x80, // (11,21) 半透明
     0x00, 0x00, 0x00, 0xFF, // (12,21)
  ])
  // `Bytes` 元素是 `Byte`，`loupe_pick` 返回 `Int32`——两边都显式收口，
  // 免得判据本身被类型推断悄悄换掉口径。
  assert_eq(loupe_pick(b, 10, 20, 3, 10, 20), (0x112233 : Int32))
  assert_eq(loupe_pick(b, 10, 20, 3, 11, 20), (0x445566 : Int32))
  // 透明格 → -1（与旧的 `canvas_read_pixel` 同一条"没有颜色"的口径）
  assert_eq(loupe_pick(b, 10, 20, 3, 12, 20), (-1 : Int32))
  // 第二行下标不能串到第一行
  assert_eq(loupe_pick(b, 10, 20, 3, 10, 21), (0xAABBCC : Int32))
  // 半透明：非预乘，取原色
  assert_eq(loupe_pick(b, 10, 20, 3, 11, 21), (0x010203 : Int32))
  // 越界（块外 / 行末之外）→ -1
  assert_eq(loupe_pick(b, 10, 20, 3, 9, 20), (-1 : Int32))
  assert_eq(loupe_pick(b, 10, 20, 3, 13, 20), (-1 : Int32))
  assert_eq(loupe_pick(b, 10, 20, 3, 10, 19), (-1 : Int32))
  // 短字节（截断的最后一行）不能越界读
  let short : Bytes = Bytes::from_array([0x11, 0x22, 0x33, 0xFF])
  assert_eq(loupe_pick(short, 0, 0, 3, 1, 0), (-1 : Int32))
  assert_eq(loupe_pick(b"", 0, 0, 0, 0, 0), (-1 : Int32))
}

///|
/// 合成一条窗口记录的打包字节（与 adapter.h 的 `moonui_native_window_list`
/// 布局逐字节同形）：x/y/w/h/pid 小端 + title_len + title。
fn pack_window(
  buf : @buffer.Buffer,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  pid : Int32,
  title : String,
) -> Unit {
  buf.write_int_le(x)
  buf.write_int_le(y)
  buf.write_int_le(w)
  buf.write_int_le(h)
  buf.write_int_le(pid)
  let t = @utf8.encode(title)
  buf.write_int_le(t.length())
  buf.write_bytesview(t)
}

///|
/// 拼一份窗口列表字节包（`count` 头 + 若干条）。
fn pack_window_list(
  wins : Array[(Int32, Int32, Int32, Int32, Int32, String)],
) -> Bytes {
  let buf = @buffer.Buffer()
  buf.write_int_le(wins.length())
  for (x, y, w, h, pid, title) in wins {
    pack_window(buf, x, y, w, h, pid, title)
  }
  buf.to_bytes()
}

///|
/// `hit_window`：z 序最上层的包含矩形胜出——两条框中点落在两者交集里，必须
/// 取列表靠前的那个（打包已排好 z 序）。咬的是"从后往前扫"或"取最后一个"。
test "hit_window 取 z 序最上层" {
  let wins = @native-common.native_window_list_from_bytes(
    pack_window_list([
      (100, 100, 200, 200, 11, "top"),
      (0, 0, 800, 600, 22, "bottom"),
    ]),
  )
  assert_eq(wins.length(), 2)
  match @native-common.hit_window(wins, 150, 150) {
    Some(wi) => assert_eq(wi.title, "top")
    None => fail("应命中 top")
  }
}

///|
/// 压线算命中（与 `Rect::contains` 同口径）：点在左上角与右下角内侧一格都命中，
/// 右下角**外**一格不命中。负控制：把 `<=`/`<` 写错任一格就红。
test "hit_window 边界压线" {
  let wins = @native-common.native_window_list_from_bytes(
    pack_window_list([(10, 20, 100, 50, 1, "w")]),
  )
  assert_true(@native-common.hit_window(wins, 10, 20) is Some(_))
  assert_true(@native-common.hit_window(wins, 109, 69) is Some(_))
  assert_true(@native-common.hit_window(wins, 110, 69) is None)
  assert_true(@native-common.hit_window(wins, 109, 70) is None)
}

///|
/// 空列表不命中；零/负宽高的窗不命中（异常输入不能当成整块屏）。
test "hit_window 空列表与退化矩形" {
  let empty : Array[@native-common.WindowInfo] = []
  assert_true(@native-common.hit_window(empty, 0, 0) is None)
  let degenerate = @native-common.native_window_list_from_bytes(
    pack_window_list([(0, 0, 0, 0, 1, "z")]),
  )
  assert_true(@native-common.hit_window(degenerate, 0, 0) is None)
}

///|
/// 解析：字段逐条对、标题 UTF-8 正确往返、count 头与条数一致。咬的是
/// 小端读错位或 title_len 没跳过。
test "window_list 字节包解析" {
  let wins = @native-common.native_window_list_from_bytes(
    pack_window_list([(5, 6, 7, 8, 42, "你好"), (-3, -4, 10, 20, 0, "")]),
  )
  assert_eq(wins.length(), 2)
  let a = wins[0]
  assert_eq(a.x, 5)
  assert_eq(a.y, 6)
  assert_eq(a.w, 7)
  assert_eq(a.h, 8)
  assert_eq(a.pid, 42)
  assert_eq(a.title, "你好")
  let b = wins[1]
  assert_eq(b.x, -3)
  assert_eq(b.title, "")
}

///|
/// 截断的字节包当空返回，不半解（半解会把乱码矩形喂给选区）。
/// 负控制：去掉 `at + 20 > n_total` 那道越界检查，这条会读到缓冲区外而崩。
test "window_list 截断返回空" {
  let full = pack_window_list([(1, 2, 3, 4, 5, "abc")])
  // 砍掉最后 3 字节（标题不完整）
  let cut = Bytes::clamped_view(full, start=0, end=full.length() - 3)
  let wins = @native-common.native_window_list_from_bytes(cut.to_owned())
  assert_eq(wins.length(), 0)
}

///|
/// 拼一份显示器字节包（`T440`，布局与 adapter.h 的
/// `moonui_native_display_list` 逐字节同形）：count 头 + 若干条
/// x/y/w/h/scale_pm/is_main。
fn pack_display_list(
  mons : Array[(Int32, Int32, Int32, Int32, Int32, Int32)],
) -> Bytes {
  let buf = @buffer.Buffer()
  buf.write_int_le(mons.length())
  for (x, y, w, h, spm, main) in mons {
    buf.write_int_le(x)
    buf.write_int_le(y)
    buf.write_int_le(w)
    buf.write_int_le(h)
    buf.write_int_le(spm)
    buf.write_int_le(main)
  }
  buf.to_bytes()
}

///|
/// 解析：字段逐条对，负原点照实读回来（副屏在主屏左边时 x 为负）。
/// 咬的是 scale_pm / is_main 读错位。
test "display_list 字节包解析" {
  let mons = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (0, 0, 2560, 1440, 2000, 1),
      (2560, 0, 2560, 1440, 1000, 0),
    ]),
  )
  assert_eq(mons.length(), 2)
  assert_eq(mons[0].x, 0)
  assert_eq(mons[0].w, 2560)
  assert_eq(mons[0].scale_pm, 2000)
  assert_eq(mons[0].is_main, 1)
  assert_eq(mons[1].x, 2560)
  assert_eq(mons[1].scale_pm, 1000)
  assert_eq(mons[1].is_main, 0)
  // 负原点（副屏挂在左侧）：不能夹成 0。
  let left = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (0, 0, 1920, 1080, 1000, 1),
      (-1920, 0, 1920, 1080, 1000, 0),
    ]),
  )
  assert_eq(left[1].x, -1920)
}

///|
/// 截断当空返回，不半解（半解的显示器几何会把覆盖窗铺到错的位置）。
/// 负控制：去掉 `at + 24 > n_total` 那道越界检查，这条会读到缓冲区外。
test "display_list 截断返回空" {
  let full = pack_display_list([(0, 0, 100, 100, 1000, 1)])
  let cut = Bytes::clamped_view(full, start=0, end=full.length() - 1)
  let mons = @native-common.native_display_list_from_bytes(cut.to_owned())
  assert_eq(mons.length(), 0)
}

///|
/// 包围盒：跨屏铺满要用它，负原点必须算进左上边界。
/// 负控制：把 `min`/`max` 写反，断言当场红。
test "display_bounds 跨屏包围盒" {
  let mons = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (0, 0, 2560, 1440, 2000, 1),
      (2560, -200, 1920, 1080, 1000, 0),
    ]),
  )
  match @native-common.display_bounds(mons) {
    Some((x, y, w, h)) => {
      assert_eq(x, 0)
      assert_eq(y, -200)
      assert_eq(w, 4480)
      assert_eq(h, 1640)
    }
    None => fail("应算出包围盒")
  }
  let empty : Array[@native-common.DisplayInfo] = []
  assert_true(@native-common.display_bounds(empty) is None)
}

///|
/// `display_at`：压线算命中，空格隙（多屏包围盒里的缝）返回 None。
test "display_at 命中与空隙" {
  let mons = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (0, 0, 1920, 1080, 1000, 1),
      (1920, 200, 1280, 1024, 1000, 0),
    ]),
  )
  assert_true(@native-common.display_at(mons, 0, 0) is Some(_))
  assert_true(@native-common.display_at(mons, 1919, 1079) is Some(_))
  assert_true(@native-common.display_at(mons, 1920, 200) is Some(_))
  // 副屏上方的缝（y=100 在 x=2000 那块没有屏）。
  assert_true(@native-common.display_at(mons, 2000, 100) is None)
  assert_true(@native-common.display_at(mons, 3200, 200) is None)
}

///|
/// 缩放一致性：跨屏拼光栅的前提。混合 DPI（2000 + 1000）必须报 false——
/// 这条是"别假装能拼"的判据，不是锦上添花。
test "displays_uniform_scale 混合 DPI 报 false" {
  let mixed = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (0, 0, 2560, 1440, 2000, 1),
      (2560, 0, 2560, 1440, 1000, 0),
    ]),
  )
  assert_true(!@native-common.displays_uniform_scale(mixed))
  let same = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (0, 0, 1920, 1080, 1000, 1),
      (1920, 0, 1920, 1080, 1000, 0),
    ]),
  )
  assert_true(@native-common.displays_uniform_scale(same))
  let empty : Array[@native-common.DisplayInfo] = []
  assert_true(!@native-common.displays_uniform_scale(empty))
}

///|
/// `pick_display`（`T440`）：光标所在屏 > 主屏 > 第一块；空列表返回 None。
/// 负控制：把光标命中那段删掉，第二条会挑主屏（0），断言红。
test "pick_display 光标优先，其次主屏" {
  let mons = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (0, 0, 1920, 1080, 1000, 1),
      (1920, 0, 2560, 1440, 2000, 0),
    ]),
  )
  // 光标在副屏：挑第 1 块（不是主屏）。
  match pick_display(mons, Some((2500, 700))) {
    Some(i) => assert_eq(i, 1)
    None => fail("应挑到副屏")
  }
  // 光标在主屏。
  match pick_display(mons, Some((10, 10))) {
    Some(i) => assert_eq(i, 0)
    None => fail("应挑到主屏")
  }
  // 光标在屏外 / 读不到：退回主屏（is_main=1），不是"第一块"碰巧。
  match pick_display(mons, None) {
    Some(i) => assert_eq(i, 0)
    None => fail("应退回主屏")
  }
  // 主屏不在第 0 位时仍按 is_main 挑。
  let flipped = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (1920, 0, 2560, 1440, 2000, 0),
      (0, 0, 1920, 1080, 1000, 1),
    ]),
  )
  match pick_display(flipped, Some((5000, 5000))) {
    Some(i) => assert_eq(i, 1)
    None => fail("应挑到 is_main 那块")
  }
  let empty : Array[@native-common.DisplayInfo] = []
  assert_true(pick_display(empty, None) is None)
}

///|
/// `pick_display_inside`（切屏防抖）：接缝两侧各 `margin` 宽的死区返回 None，
/// 真正探进去才给下标；屏比两边留白还小时不加边。
test "pick_display_inside 接缝死区" {
  let mons = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (0, 0, 1920, 1080, 1000, 1),
      (1920, 0, 2560, 1440, 2000, 0),
    ]),
  )
  // 主屏深处、副屏深处：各给各的。
  match pick_display_inside(mons, (400, 400), 24) {
    Some(i) => assert_eq(i, 0)
    None => fail("主屏深处应命中 0")
  }
  match pick_display_inside(mons, (3000, 700), 24) {
    Some(i) => assert_eq(i, 1)
    None => fail("副屏深处应命中 1")
  }
  // 接缝两侧的死区（1920±24）都不给答案——保持当前屏。
  assert_true(pick_display_inside(mons, (1910, 400), 24) is None)
  assert_true(pick_display_inside(mons, (1930, 400), 24) is None)
  // 刚探进副屏 24 点就给。
  match pick_display_inside(mons, (1944, 400), 24) {
    Some(i) => assert_eq(i, 1)
    None => fail("探进副屏 24 点应命中 1")
  }
  // 比 2×margin 还小的屏不加边：50×50 的小屏中心仍然命中。
  let tiny = @native-common.native_display_list_from_bytes(
    pack_display_list([(0, 0, 50, 50, 1000, 1)]),
  )
  match pick_display_inside(tiny, (25, 25), 24) {
    Some(i) => assert_eq(i, 0)
    None => fail("小屏不该被留白吃光")
  }
}

///|
/// 显示器物理像素尺寸 = 逻辑点 × scale_pm/1000（四舍五入）。
test "display_px_wide/high 按 scale_pm 换算" {
  let mons = @native-common.native_display_list_from_bytes(
    pack_display_list([
      (0, 0, 2560, 1440, 2000, 1),
      (2560, 0, 1920, 1080, 1000, 0),
    ]),
  )
  assert_eq(display_px_wide(mons[0]), 5120)
  assert_eq(display_px_high(mons[0]), 2880)
  assert_eq(display_px_wide(mons[1]), 1920)
  assert_eq(display_px_high(mons[1]), 1080)
}

///|
/// `region_display_px`（`T440`）：×scale、负起点裁掉、贴边夹进屏、反向/出屏
/// 返回全零（= 没得抓，调用方据此别调抓屏）。
test "region_display_px 夹进屏、出屏返回零" {
  // 正常选区：逻辑 100,50 200×100 @2x。
  assert_eq(
    region_display_px(Rect::new(100.0, 50.0, 300.0, 150.0), 2.0, 2560, 1440),
    (200, 100, 400, 200),
  )
  // 负起点（拖出屏左上）：裁成从 0 开始，宽高同步缩（100×100 点 → 200×200 像素，
  // 左边削 20、上边削 40）。
  assert_eq(
    region_display_px(Rect::new(-10.0, -20.0, 90.0, 80.0), 2.0, 1000, 1000),
    (0, 0, 180, 160),
  )
  // 贴右边：宽夹到屏内。
  assert_eq(
    region_display_px(Rect::new(480.0, 10.0, 520.0, 60.0), 1.0, 500, 1000),
    (480, 10, 20, 50),
  )
  // 完全出屏 / 零尺寸 / 非法 scale：全零。
  assert_eq(
    region_display_px(Rect::new(600.0, 0.0, 700.0, 10.0), 1.0, 500, 1000),
    (0, 0, 0, 0),
  )
  assert_eq(
    region_display_px(Rect::new(10.0, 10.0, 10.0, 10.0), 1.0, 500, 1000),
    (0, 0, 0, 0),
  )
  assert_eq(
    region_display_px(Rect::new(10.0, 10.0, 50.0, 50.0), 0.0, 500, 500),
    (0, 0, 0, 0),
  )
}

///|
/// 提示浮层落点（用户报 `T469`：固定顶栏盖住系统菜单栏）。咬的是"放哪一档"
/// 的分支：外上 / 外下 / 选区内 / 底部锚点，以及水平与垂直的夹取。
test "hint_panel_layout: 选区上方够 → 放上方（外）" {
  // 上方余量 200-10-30 = 160 ≥ 8，直接放选区上面，水平锚点居中。
  assert_eq(
    hint_panel_layout(
      1000.0,
      800.0,
      Some(Rect::new(100.0, 200.0, 900.0, 600.0)),
      300.0,
      30.0,
    ),
    (350.0, 160.0),
  )
}

///|
test "hint_panel_layout: 上方不够 → 放下方（外）" {
  // 选区几乎贴顶（y0=20），上方余量 20-40 = -20 < 8；下方 600+10+30=640
  // ≤ 792，放选区下面。
  assert_eq(
    hint_panel_layout(
      1000.0,
      800.0,
      Some(Rect::new(100.0, 20.0, 900.0, 600.0)),
      300.0,
      30.0,
    ),
    (350.0, 610.0),
  )
}

///|
test "hint_panel_layout: 上下都不够 → 选区内侧贴工具条上方" {
  // 矮视口：选区 0..60，上方 -40 < 34，下方 70+30=100 > 28 → 内侧。
  // 可用带 lo=maxf(0+10,34)=34，hi=minf(60-40, 100-72-30=-2)=-2 < lo →
  // 兜底贴 lo=34，再被极矮视口的夹取压到 8。
  assert_eq(
    hint_panel_layout(
      1000.0,
      100.0,
      Some(Rect::new(0.0, 0.0, 1000.0, 60.0)),
      300.0,
      30.0,
    ),
    (350.0, 8.0),
  )
}

///|
test "hint_panel_layout: 全屏选区 → 面板在工具条上方，不碰菜单栏" {
  // 用户实测回归：全屏选区上下都放不下，内侧档贴下沿 = vh-72-30 = 1338，
  // 底部距工具条面板（1380）还有 42pt；顶部菜单栏带（34）不被侵占。
  assert_eq(
    hint_panel_layout(
      2560.0,
      1440.0,
      Some(Rect::new(0.0, 0.0, 2560.0, 1440.0)),
      1400.0,
      30.0,
    ),
    (580.0, 1338.0),
  )
}

///|
test "hint_panel_layout: 选区下方落点不得闯底部工具条带" {
  // 选区底边贴到屏底附近：下方候选 1370+10+30=1410 > 1440-72=1368 →
  // 不放下方，改内侧贴下沿 = minf(1370-40, 1368) = 1330（受选区内侧上限）。
  assert_eq(
    hint_panel_layout(
      2560.0,
      1440.0,
      Some(Rect::new(100.0, 30.0, 900.0, 1370.0)),
      300.0,
      30.0,
    ),
    (350.0, 1330.0),
  )
}

///|
test "hint_panel_layout: 没选区 → 底部工具条上方居中" {
  // 底部锚点：y = vh - ph - 72，水平屏幕居中。
  assert_eq(hint_panel_layout(1000.0, 800.0, None, 300.0, 30.0), (350.0, 698.0))
}

///|
test "hint_panel_layout: 水平与面板宽都夹进视口" {
  // 选区中心贴左边：居中会越界，夹到 margin=8；面板比视口宽时压到 vw-16。
  assert_eq(
    hint_panel_layout(
      1000.0,
      800.0,
      Some(Rect::new(0.0, 300.0, 100.0, 500.0)),
      300.0,
      30.0,
    ),
    (8.0, 260.0),
  )
  assert_eq(
    hint_panel_layout(
      1000.0,
      800.0,
      Some(Rect::new(100.0, 300.0, 900.0, 500.0)),
      2000.0,
      30.0,
    ),
    (8.0, 260.0),
  )
}

///|
/// 缓出曲线咬的是"线性插值"和"外插"。线性在 t=0.5 给 0.5，缓出必须更大
/// （起步快）；越界输入必须夹住——外插会让框选中途冲出视口，屏幕上表现为
/// "框飞出去又弹回来"。
test "moon-shot 几何：缓出曲线端点锚定、中点先快、越界夹住" {
  assert_true(near(ease_out_cubic(0.0), 0.0))
  assert_true(near(ease_out_cubic(1.0), 1.0))
  // 线性在这儿是 0.5；三次缓出 1-0.5³ = 0.875。
  assert_true(ease_out_cubic(0.5) > 0.5)
  assert_true(near(ease_out_cubic(0.5), 0.875))
  // 单调不减：任何一段都不许回头。
  assert_true(ease_out_cubic(0.25) < ease_out_cubic(0.5))
  assert_true(ease_out_cubic(0.5) < ease_out_cubic(0.75))
  // 越界夹到端点，不外插。
  assert_true(near(ease_out_cubic(-3.0), 0.0))
  assert_true(near(ease_out_cubic(4.0), 1.0))
}

///|
/// 矩形插值咬的是"逐边插"与"插中心"。两只窗一上一下时两种写法在 t=0.5
/// 恰好同值，所以这里用"一大一小、错开"的一对：逐边插的中间帧四条边各自
/// 在两者之间，中心也确实在两者中心之间——**但边不会越出两端**。真按
/// 中心+尺寸插，中间帧可能出现比两端都大的框（尺寸插值负向外插那种）。
test "moon-shot 几何：矩形插值端点精确、中间帧夹在两端之间" {
  let a = Rect::new(100.0, 100.0, 400.0, 300.0)
  let b = Rect::new(600.0, 500.0, 700.0, 560.0)
  let s = rect_lerp(a, b, 0.0)
  assert_true(near(s.x0, 100.0) && near(s.x1, 400.0))
  let e = rect_lerp(a, b, 1.0)
  assert_true(near(e.x0, 600.0) && near(e.x1, 700.0))
  let m = rect_lerp(a, b, 0.5)
  assert_true(near(m.x0, 350.0) && near(m.x1, 550.0))
  assert_true(near(m.y0, 300.0) && near(m.y1, 430.0))
  // 中间帧的每条边都在两端的对应边之间，不许越出去。
  assert_true(m.x0 >= a.x0 && m.x0 <= b.x0)
  assert_true(m.x1 >= a.x1 && m.x1 <= b.x1)
  assert_true(m.y0 >= a.y0 && m.y0 <= b.y0)
  assert_true(m.y1 >= a.y1 && m.y1 <= b.y1)
  // 归一性：插出来的仍然是 x0<=x1、y0<=y1。
  assert_true(m.x0 <= m.x1 && m.y0 <= m.y1)
  // 插值也要夹 t：外插同样会让框越界。
  let o = rect_lerp(a, b, 5.0)
  assert_true(near(o.x0, 600.0) && near(o.x1, 700.0))
}

///|
/// "同不同"的判据只能靠误差带：这一条咬两件事——同一只窗重算（误差远小于
/// 0.5pt）不许被当成换窗，换窗（哪怕只差几十个点）必须被认出。
test "moon-shot 几何：矩形近似相等只放行亚像素抖动" {
  let a = Rect::new(10.0, 20.0, 110.0, 220.0)
  let same = Rect::new(10.2, 19.8, 110.3, 220.1)
  assert_true(rects_close(a, same, 0.5))
  let nudged = Rect::new(12.0, 20.0, 110.0, 220.0)
  assert_true(!rects_close(a, nudged, 0.5))
  assert_true(rects_close(a, a, 0.0))
}

///|
/// 过渡本身：还没到时长时停在中间，走满后精确落在终点，且越界/坏时长都不
/// 会卡在中间不动。
test "moon-shot 几何：过渡按时间走到终点并精确落位" {
  let from = Rect::new(100.0, 100.0, 400.0, 300.0)
  let to = Rect::new(600.0, 500.0, 700.0, 560.0)
  let anim = { from, to, start_ms: 1000, dur_ms: 140, }
  // 起手在 from。
  let p0 = anim.at(1000)
  assert_true(rects_close(p0, from, 0.001))
  // 走到一半：既不在 from 也不在 to（缓出下已走 87.5%，所以离 to 更近）。
  let mid = anim.at(1070)
  assert_true(!rects_close(mid, from, 1.0))
  assert_true(!rects_close(mid, to, 1.0))
  // 走满：精确在 to，且报告 done。
  let end = anim.at(1140)
  assert_true(rects_close(end, to, 0.001))
  assert_true(anim.done(1140))
  assert_true(!anim.done(1100))
  // 时刻回绕（`Int32` 差值口径）：start 在回绕前，now 在回绕后，差值仍对。
  let wrap = { from, to, start_ms: 2147483600, dur_ms: 140, }
  assert_true(!wrap.done(2147483647))
  // 坏时长不许变成"永远不动"：`dur_ms = 0` 立刻算走完、落在 to。
  let instant = { from, to, start_ms: 0, dur_ms: 0, }
  assert_true(instant.done(0))
  assert_true(rects_close(instant.at(0), to, 0.001))
}

///|
/// 悬停粘住（`T474` / `T475`）：只在"光标没动 + 候选把当前框整个包住"这一种
/// 组合下保持，其余方向一律接受。
///
/// 两个方向都是真回归，各钉一条：
/// - 只判"光标在框内就不换"（`T474` 的第一版）：光标停在铺满屏的大窗上之后，
///   移进任何内层小窗都还在大框里，候选全被拒 → 自动框选彻底失效（用户
///   2026-12-03 报的"鼠标移到窗口上根本不框选"，见 `T475`）。
///   `into_small` 那条钉它。
/// - 只判"候选包住就拒"（`T475` 修第一版时踩到的第二个坑）：光标从子窗移到
///   大窗空白处时拒绝真正的大窗，框卡在已经离开的子窗上。`outward` 那条钉它。
///
/// 负控制：①`hover_stick` 恒 `Some(cand)` → `outer is None` 变红；
/// ②回到"光标在框内就 `None`" → `into_inner` / `into_small` 变红；
/// ③写成"候选包住就 `None`"（不看光标）→ `outward` 变红。
test "moon-shot 几何：悬停只挡外层窗抖动，其余方向照收" {
  let big = Rect::new(0.0, 0.0, 1000.0, 800.0)
  let small = Rect::new(400.0, 300.0, 600.0, 500.0)
  // 还没有框：无论候选是什么都接受（第一拍就要出框）。
  assert_true(
    hover_stick(None, small, 500.0, 400.0) is Some(r) &&
    rects_close(r, small, 0.0),
  )
  // 抖动的形状：光标停在小窗里，列表退回包住它的大窗 → 保持。
  let outer = hover_stick(Some(small), big, 500.0, 400.0)
  assert_true(outer is None)
  // 同一只窗重复命中（抖动也可能只差亚像素）→ 保持。
  let same = hover_stick(
    Some(small),
    Rect::new(400.3, 299.8, 600.2, 500.1),
    500.0,
    400.0,
  )
  assert_true(same is None)
  // 光标还在小窗里，列表给出另一只更小的内层窗 → 收（放大镜/嵌套窗常见）。
  let inner = Rect::new(450.0, 350.0, 550.0, 450.0)
  let into_inner = hover_stick(Some(small), inner, 500.0, 400.0)
  assert_true(into_inner is Some(r) && rects_close(r, inner, 0.0))
  // 反向回归：框贴在大窗上，列表给出内层小窗 → 必须收，否则自动框选失效。
  let into_small = hover_stick(Some(big), small, 500.0, 400.0)
  assert_true(into_small is Some(r) && rects_close(r, small, 0.0))
  // 反向回归：光标已移出子窗、落在大窗空白处，候选正是那只大窗 → 收，
  // 不能因为"大窗包住子窗"就粘在子窗上。
  let outward = hover_stick(Some(small), big, 100.0, 100.0)
  assert_true(outward is Some(r) && rects_close(r, big, 0.0))
  // 光标完全离开两只窗（候选是别处一块）→ 照收。
  let partial = Rect::new(900.0, 700.0, 1400.0, 1200.0)
  let across = hover_stick(Some(small), partial, 1300.0, 1100.0)
  assert_true(across is Some(r) && rects_close(r, partial, 0.0))
  // 容差口径：四条边都在 0.5pt 内仍算包住。
  assert_true(rect_encloses(big, Rect::new(-0.2, 0.2, 999.9, 800.4), 0.5))
  assert_true(!rect_encloses(big, Rect::new(-1.0, 0.0, 1000.0, 800.0), 0.5))
  assert_true(!rect_encloses(small, big, 0.5))
}

///|
/// 悬停未命中（`T474`）：光标还在框里时不许撤销，出框才撤。
///
/// 负控制：把 `hover_release` 恒返回 `true`，`keep == false` 那条立刻变红——
/// 那就是"某一拍列表为空，框闪一下没"的旧行为。
test "moon-shot 几何：悬停未命中时光标在框内不撤选区" {
  let box = Rect::new(100.0, 100.0, 300.0, 200.0)
  // 没有自动框：没有可撤的，直接放行。
  assert_true(hover_release(None, 150.0, 150.0))
  // 在框内：不撤。
  assert_true(!hover_release(Some(box), 150.0, 150.0))
  assert_true(!hover_release(Some(box), 100.0, 100.0))
  // 出框：撤。
  assert_true(hover_release(Some(box), 300.0, 150.0))
  assert_true(hover_release(Some(box), 50.0, 150.0))
}
