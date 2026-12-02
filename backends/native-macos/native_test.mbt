///|
/// 原生 Cocoa 后端的真窗口验证（设计文档 §51 的 Backend #2，macOS 半，FP1）。
///
/// 被测的是"共享的 MoonBit 实现 + 直写 AppKit 的 C Adapter"这一对：
/// `@native-common.NativeBackend` 底下不经过任何中间 GUI 库，窗口、事件循环、回调全部
/// 直写 Cocoa（见 ../native-macos/adapter_native.m）。所以这里的每条断言都在问
/// "不经过中间 GUI 库也能开窗、跑循环、收事件"——这是 FP1 要证明的方向。
///
/// 这些测试会真的开窗口。带 App 的那条用 `for_testing` 的有限等待预算，
/// 链路断了就是测试失败，不会挂住 CI。

///|
/// 逻辑尺寸往返的容差：物理取整最多让一个方向差 1 像素；macOS 还要多一道"点"的
/// 取整，所以窗口级的量允许差到 1 逻辑像素。
fn close_to(a : Double, b : Double) -> Bool {
  let d = a - b
  d < 1.0 && d > -1.0
}

///|
/// 登记在册的后端：每条测试开头先清场（把上一条没收尾的后端 terminate 掉），
/// 再建一个新的。进程级单例（NSApplication）意味着同一时刻只能有一份活着的
/// 后端，所以这里按登记顺序遍历收尾。
let backends_in_play : Array[@native-common.NativeBackend] = []

///|
fn sweep_leaked_handles() -> Unit {
  for b in backends_in_play {
    b.terminate()
  }
  backends_in_play.clear()
}

///|
fn open_backend() -> @native-common.NativeBackend {
  sweep_leaked_handles()
  let b = @native-common.NativeBackend()
  backends_in_play.push(b)
  b
}

///|
fn open_backend_for_testing(
  wait_budget_ms : Int32,
) -> @native-common.NativeBackend {
  sweep_leaked_handles()
  let b = @native-common.NativeBackend::for_testing(wait_budget_ms)
  backends_in_play.push(b)
  b
}

///|
/// 不 `init()` 就动手，后端必须当场拒绝——这条钉的是 `check_initialized` 那道闸。
/// 末尾 init 一次、terminate 两次：确认这一对是幂等的（NSApplication 是进程级
/// 单例，MoonBit 侧的 terminate 走 `moonui_native_terminate` 的"没 inited 就直接返回"）。
test "原生后端：未初始化的真后端拒绝创建对象" {
  let b = open_backend()
  let msg = try {
    let _ = b.create_window(
      "MoonUI 原生 未初始化",
      @moonui.LogicalSize(100.0, 80.0),
    )
    None
  } catch {
    e => Some(@moonui.UiError::message(e))
  }
  assert_eq(msg, Some("UI 初始化失败：Backend 尚未初始化"))
  b.init()
  b.terminate()
  b.terminate()
}

///|
/// 窗口几何、缩放、屏幕信息。这条顺带钉住"macOS 的 dpi 就是倍数乘 96"：
/// adapter.h 说 C 侧只报 DPI 不做换算，而 Cocoa 只有倍数，所以 192 这种读数
/// 是本文件那次乘法的直接结果，Scale 拿到的还是同一个数。
test "原生后端：窗口尺寸、位置、缩放按物理像素往返" {
  let b = open_backend()
  b.init()
  let win = b.create_window(
    "MoonUI 原生 窗口几何",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let scale = b.window_scale(win)
  assert_true(scale.x >= 1.0 && scale.y >= 1.0)
  let size = b.window_size(win)
  assert_true(close_to(size.width, 300.0))
  assert_true(close_to(size.height, 200.0))
  b.set_window_size(win, @moonui.LogicalSize(420.0, 260.0))
  let grown = b.window_size(win)
  assert_true(close_to(grown.width, 420.0))
  assert_true(close_to(grown.height, 260.0))
  b.set_window_position(win, @moonui.LogicalPoint(40.0, 60.0))
  let origin = b.window_position(win)
  assert_true(close_to(origin.x, 40.0))
  assert_true(close_to(origin.y, 60.0))
  b.set_window_title(win, "MoonUI 原生 窗口几何 — 改名")
  b.set_window_resizable(win, false)
  b.hide_window(win)
  b.show_window(win)
  let screen = b.screen_size()
  assert_true(screen.width > 100.0 && screen.height > 100.0)
  b.destroy_window(win)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// 沉浸式标题栏（§12）：`set_titlebar_style(Immersive)` 之后，原生层真的变成
/// fullSizeContentView + 透明标题栏 + 隐藏标题文字（三条都置位 = 打包位 7），
/// 切回 `Standard` 又摘干净（回到 0）。
test "原生后端：沉浸式标题栏设了真的生效，切回标准又摘干净" {
  let b = open_backend()
  b.init()
  let win = b.create_window(
    "MoonUI 原生 沉浸式标题栏",
    @moonui.LogicalSize(300.0, 200.0),
  )
  assert_eq(@native-common.native_window_titlebar_style(win), 0)
  b.set_window_titlebar_style(win, Immersive)
  assert_eq(@native-common.native_window_titlebar_style(win), 7)
  b.set_window_titlebar_style(win, Standard)
  assert_eq(@native-common.native_window_titlebar_style(win), 0)
  b.destroy_window(win)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// 整窗拖动（`T207` 迷你条第①病）：拖动带**盖满整窗**时 mac 把
/// `movableByWindowBackground` 点上。迷你条的客户区只有前 28pt 在 AppKit 的
/// 标题栏带里，按钮行下面那段在带外，此前谁也不放行拖动。判据两位一起看：
/// bit0 = 开关（负控制：带不满窗时恒 0，主控/伴窗的拖动语义一字不动）；
/// bit1 = 背景 view 的 `mouseDownCanMoveWindow`（AppKit 放行拖动的另一半判据，
/// 纯背景 NSView 非 opaque 默认放行——NSButton 类交互控件自己回 NO）。
/// 先设带、后落尺寸的顺序（cm_adopt_window 的写法）也要对上账。
test "原生后端：拖动带盖满整窗 → 整窗按住背景可拖，不满窗不点（T207）" {
  let b = open_backend()
  b.init()
  let win = b.create_window(
    "MoonUI 原生 整窗拖动带",
    @moonui.LogicalSize(300.0, 48.0),
  )
  b.set_window_titlebar_style(win, Immersive)
  // 迷你条形状：整窗铺一块背景 Panel（真窗上就是根面板盖住一切）
  let panel = b.create_widget(@moonui.WidgetKind::Panel, "")
  b.attach_widget(win, panel)
  b.set_widget_bounds(
    panel,
    @moonui.LogicalRect(
      @moonui.LogicalPoint(0.0, 0.0),
      @moonui.LogicalSize(300.0, 48.0),
    ),
  )
  // 没设带：开关没点（AppKit 默认），但背景 view 本身放行拖动
  assert_eq(@native-common.native_window_movable_probe(win) & 1L, 0L)
  assert_true((@native-common.native_window_movable_probe(win) & 2L) != 0L)
  // 带盖满整窗：开关点上，两位齐
  b.set_window_drag_band(win, 48.0)
  assert_eq(@native-common.native_window_movable_probe(win), 3L)
  // 带缩回不满窗：负控制，开关摘下
  b.set_window_drag_band(win, 30.0)
  assert_eq(@native-common.native_window_movable_probe(win) & 1L, 0L)
  // 先设带、后落尺寸：带 30 对上客户区 30，账在 set_content_size 那头补
  b.set_window_size(win, @moonui.LogicalSize(300.0, 30.0))
  assert_eq(@native-common.native_window_movable_probe(win), 3L)
  b.destroy_window(win)
  b.destroy_widget(panel)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// 红绿灯位置（§12）：`set_traffic_light_position` 之后关闭按钮左上角真的落到
/// 指定的逻辑坐标（读回走的是同一套 pt/px 换算，断言按物理像素对表 scale）。
///
/// 两条额外回归一起钉在这里：
///   1. 切沉浸式（`styleMask` 变更）会让 AppKit 把三只按钮重排回默认位，原生层
///      必须把自定义落点重放一遍——不然调用方"先样式后摆位"的写法一改就散。
///   2. 改窗口尺寸走 `setFrame:display:`，同样会重排；落点得是持久的而不是
///      "设一次就丢"。
test "原生后端：红绿灯位置设了真的生效，且换沉浸式/改尺寸后仍在中线上" {
  let b = open_backend()
  b.init()
  let win = b.create_window(
    "MoonUI 原生 红绿灯位置",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let scale = b.window_scale(win)
  // 顶条 30pt 的中线：关闭按钮框 14×16，左上角落在 (30-16)/2 = 7 就是居中。
  b.set_window_traffic_light_position(win, @moonui.LogicalPoint(7.0, 7.0))
  let (px, py) = @native-common.native_window_traffic_light_position(win)
  assert_true(close_to(px.to_double(), 7.0 * scale.x))
  assert_true(close_to(py.to_double(), 7.0 * scale.y))
  // 沉浸式：换完 styleMask 位置要还在（AppKit 会重排）。
  b.set_window_titlebar_style(win, Immersive)
  let (_, py_im) = @native-common.native_window_traffic_light_position(win)
  assert_true(close_to(py_im.to_double(), 7.0 * scale.y))
  // 改尺寸：同上。
  b.set_window_size(win, @moonui.LogicalSize(360.0, 240.0))
  let (px2, py2) = @native-common.native_window_traffic_light_position(win)
  assert_true(close_to(px2.to_double(), 7.0 * scale.x))
  assert_true(close_to(py2.to_double(), 7.0 * scale.y))
  b.destroy_window(win)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// 最小尺寸（§12）：`set_window_min_size` 落成 AppKit 的 `contentMinSize`——
/// 这是**用户拖窗格**时的钳位（Core 的 clamped 只管程序化改尺寸），所以必须
/// 真到原生层，而不是只记在 Core 的字段里。读回走同一套 pt/px 换算对表 scale。
///
/// 读回对得上就说明这条真的进了 AppKit 的 `contentMinSize`（不是只记在 Core 的
/// 字段里——那样用户拖窗格时谁也拦不住）。`contentMinSize` 只挡**拖拽**，程序化
/// `setContentSize` 不挡（实测），所以这里不写"缩到下限以下会被顶回来"的断言。
test "原生后端：最小尺寸设了真的生效" {
  let b = open_backend()
  b.init()
  let win = b.create_window(
    "MoonUI 原生 最小尺寸",
    @moonui.LogicalSize(600.0, 400.0),
  )
  let scale = b.window_scale(win)
  b.set_window_min_size(win, Some(@moonui.LogicalSize(400.0, 300.0)))
  let (px, py) = @native-common.native_window_min_size(win)
  assert_true(close_to(px.to_double(), 400.0 * scale.x))
  assert_true(close_to(py.to_double(), 300.0 * scale.y))
  // 程序化缩到下限以下：contentMinSize 不拦这条（拦的是用户拖拽），Core 那侧
  // `Window::clamped` 负责把程序化改尺寸夹住。这里只钉"清掉限制回到 (0, 0)"。
  b.set_window_min_size(win, None)
  let (zx, zy) = @native-common.native_window_min_size(win)
  assert_eq(zx, 0)
  assert_eq(zy, 0)
  b.destroy_window(win)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// 实时重排开关（live redraw）：**缺席 = 开**（没登记过的窗口按开处理），
/// 关掉读得回。拖拽会话检测（`in_live_resize`）在常态下是 0——实时路只认
/// 用户拖窗格，程序化改尺寸不算（Core 的 `set_size` 自己当场重排）。
test "原生后端：实时重排开关默认开、关掉读得回，常态不在拖拽会话里" {
  let b = open_backend()
  b.init()
  let win = b.create_window(
    "MoonUI 原生 实时重排",
    @moonui.LogicalSize(300.0, 200.0),
  )
  assert_true(b.window_live_redraw(win))
  b.set_window_live_redraw(win, false)
  assert_false(b.window_live_redraw(win))
  b.set_window_live_redraw(win, true)
  assert_true(b.window_live_redraw(win))
  assert_false(@native-common.native_window_in_live_resize(win))
  b.destroy_window(win)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// poll_event 的两个终止条件：没有存活窗口时返回 None（循环结束），有窗口时
/// 阻塞到有事件或等待预算用完。这条用 `for_testing` 的有限预算，链路断了就是
/// 测试失败，不会挂住 CI。
test "原生后端：poll_event 的两个终止条件" {
  let b = open_backend_for_testing(3000)
  b.init()
  // 没有窗口：循环结束，返回 None
  assert_eq(b.poll_event(), None)
  let win = b.create_window(
    "MoonUI 原生 循环终止",
    @moonui.LogicalSize(200.0, 120.0),
  )
  // 有窗口：阻塞到有事件或预算用完。这里没有事件源，所以会空转到预算用完返回
  // None——但关键是它**没有**因为"没有窗口"而立刻返回，而是真的泵了循环。
  let _ = b.poll_event()
  b.destroy_window(win)
  assert_eq(b.poll_event(), None)
  b.terminate()
}

///|
/// 多窗口：建两只、各自独立、销毁一只不影响另一只。
test "原生后端：多窗口各自独立" {
  let b = open_backend()
  b.init()
  let one = b.create_window(
    "MoonUI 原生 多窗口之一",
    @moonui.LogicalSize(200.0, 120.0),
  )
  let two = b.create_window(
    "MoonUI 原生 多窗口之二",
    @moonui.LogicalSize(300.0, 180.0),
  )
  assert_true(b.window_size(one).width < b.window_size(two).width)
  b.destroy_window(one)
  // 销毁一只后另一只还在
  assert_true(close_to(b.window_size(two).width, 300.0))
  b.destroy_window(two)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// T271：`control_z_index` 的 ABI 是「0 = 最上层」，三份后端必须同口径。
///
/// mac 那股原先直接返回 `[sup subviews] indexOfObject:v`——而 AppKit 的
/// `subviews` 按添加顺序排、先加的画在**下面**，所以那个下标 0 是最下层，正好
/// 与 `adapter.h` 的约定相反。GTK 那股显式从子链表尾部数（注释里写着"从尾数、
/// 不从头数"）、Win32 那股数 `GW_HWNDPREV` 的步数，两边早就是对的；只有 mac
/// 反着，而且一直没有任何判据读它，于是从没露过面。
///
/// 这条同时补 `T269` 点出的缺口：mac 真窗闸此前只有 Mock 层比对句柄流水，
/// 没有一条真窗判据走过 `Widget::bring_to_front`。判据读的是 AppKit 那份子视图
/// 顺序（原生对象），不是框架自己记的账。
test "原生后端：z 序 0 = 最上层，raise 真把顺序换过来、没挂的读 -1（T271）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 层叠",
    @moonui.LogicalSize(240.0, 160.0),
  )
  let back = @moonui.Widget::panel(b, @moonui.Widget::label(b, "back"))
  let front = @moonui.Widget::panel(b, @moonui.Widget::label(b, "front"))
  // 从来没挂进任何父视图：层叠无从谈起
  let loose = @moonui.Widget::panel(b, @moonui.Widget::label(b, "loose"))
  win.set_content(@moonui.Widget::column(b, 0.0, [back, front]))
  let z = fn(w : @moonui.Widget[@native-common.NativeBackend]) -> Int32 {
    let h = match w.handle() {
      Some(x) => x
      None => abort("控件没有句柄")
    }
    @native-common.native_control_z_index(h) catch {
      _ => -9
    }
  }
  assert_eq(z(loose), -1)
  win.show()
  let _ = app.step()
  scaffold_drain(app)
  // Core 的层叠契约是"从顶层到底层"的顺序（`set_paint_order` 倒序逐个 raise，
  // 于是数组**第一个**是最顶层）。这与 `T265` 在真机上看到的现象一致：行按
  // 1..n 声明，第 1 行在最上面。front 声明在后 → 在下。
  assert_eq(z(back), 0)
  assert_eq(z(front), 1)
  // 提下面那颗：它浮到最上、上面那颗退一格
  front.bring_to_front()
  assert_eq(z(front), 0)
  assert_eq(z(back), 1)
  // 再提回来（防"只朝一个方向翻"的实现蒙混过关）
  back.bring_to_front()
  assert_eq(z(back), 0)
  assert_eq(z(front), 1)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `views.txt` 里按标题找那一行（`== 标题 （...`）。找不到给空串——判据自己会红。
fn t273_header_of(views : String, needle : String) -> String {
  for line in views.split("\n") {
    if line.has_prefix("== ") && line.contains(needle) {
      return line.to_owned()
    }
  }
  ""
}

///|
/// T273：离屏取证（`moonui_native_snapshot_all`）此前**一条判据都没有**——
/// `scripts/abi-symbols.sh` 只核对符号在不在，没有任何断言读过它写出来的东西。
/// 这正是 `T271` 露出真缺陷的形状：没有判据读的账，错了也照样全绿（mac 的 z 序
/// 读反了半年）。
///
/// 这条钉三件"账和事实对不上"的事：
/// 1. **返回张数 = 真写出的 PNG 张数**。文件名按窗口标题取（`/` 换成 `_`），
///    两只同名窗原本共用同一个 `.png`——后一只把前一只盖掉，`written` 却照样
///    +2，于是"3 张"对着 2 个文件；
/// 2. **标题里的 `/` 真的换成 `_`**：不换的话 `stringByAppendingPathComponent`
///    会把标题当子路径，写进不存在的目录直接失败（张数少一张还不说为什么）；
/// 3. **`views.txt` 里标出"这只窗没显示"**：取证时隐藏窗照拍（lunamusic 的
///    均衡器 / 迷你条 / 桌面歌词 / 播放详情默认都收着），但 PNG 是一张空白图，
///    光看它分不清"窗坏了"还是"本来就没显示"——本轮就差点把三张空白图当成
///    缺陷来修。
test "原生后端：离屏取证张数 = 真写出的 PNG 张数、同名窗不覆盖、视图树标出没显示的窗（T273）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  // 两只**同名**窗：文件名按标题取，同名的两只原本叠同一份 `.png`
  let a1 = app.create_window(
    "MoonUI 取证/甲",
    @moonui.LogicalSize(160.0, 90.0),
  )
  let a2 = app.create_window(
    "MoonUI 取证/甲",
    @moonui.LogicalSize(180.0, 90.0),
  )
  // 第三只**从没 show**：PNG 照拍（取证要用），视图树那头必须写明它没显示
  let quiet = app.create_window(
    "MoonUI 取证 丙",
    @moonui.LogicalSize(120.0, 60.0),
  )
  a1.set_content(@moonui.Widget::label(b, "第一只"))
  a2.set_content(@moonui.Widget::label(b, "第二只"))
  quiet.set_content(@moonui.Widget::label(b, "没显示"))
  a1.show()
  a2.show()
  let _ = app.step()
  scaffold_drain(app)
  // 目录名带毫秒：判据自产自销，不擦上一次的残留（也不猜别人的 /tmp）
  let dir = @moonui.Fs::temp_dir() +
    "moonui_t273_" +
    @native-common.native_time_ms().to_string()
  let n = @native-common.native_snapshot_all(dir)
  assert_true(n > 0)
  let files = @native-common.native_walk_dir(dir)
  let pngs : Array[String] = []
  for f in files {
    if f.has_suffix(".png") {
      pngs.push(f)
    }
  }
  // ① 账目字面相等：返回几张就必须真有几张文件
  assert_eq(n, pngs.length())
  // ② 两只同名窗各占一份文件，且 `/` 已经换成 `_`
  let same : Array[String] = []
  for f in pngs {
    if f.contains("取证_甲") {
      same.push(f)
    }
  }
  assert_eq(same.length(), 2)
  for f in same {
    assert_true(f.has_suffix(".png"))
  }
  // ③ 视图树标出显隐：show 过的写 YES、从没 show 的写 NO
  let views = @moonui.Fs::read_text(dir + "/views.txt") catch { _ => None }
  let tree = match views {
    Some(t) => t
    None => abort("views.txt 没写出来")
  }
  let shown_line = t273_header_of(tree, "取证/甲")
  assert_true(shown_line.contains("visible=YES"))
  let hidden_line = t273_header_of(tree, "取证 丙")
  assert_true(hidden_line.contains("visible=NO"))
  // 收尾：判据自产自销，别在 /tmp 里留档
  for f in files {
    let _ = @moonui.Fs::remove(f)
  }
  let _ = @moonui.Fs::remove(dir)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T410：离屏取证的 z 序。滚动文档是 layer-backed，整窗 `cacheDisplayInRect:`
/// 会把它画丢（`T228`），所以取证在整幅缓存**之后**按视图逐个补拍文档；补拍
/// 是 SourceOver，于是叠在滚动区上的兄弟（Toast / 浮层）会被文档吞掉，快照
/// 读出来的次序与真屏相反（`T410`）。修法是补拍完文档再把"位于某只滚动视图
/// 上方"的兄弟回画一遍（`moonui_native_composite_above_scrolls`）。
///
/// 判据读的是**快照 PNG 的像素**，不是视图树账：文档必须是 canvas-present 的
/// 自绘面（真应用那一路；drawRect 型 NSImageView 会被整窗缓存直接画出来，造
/// 不出 T228 的洞，判据就不可观测）。红文档铺满滚动视口，蓝浮层后挂为同父
/// 兄弟、压在文档左上。浮层中心必须是蓝（修法在），文档未被浮层盖住处必须
/// 是红（文档补拍这条老路仍通）。负控制删掉回画调用，浮层中心立刻变红。

///|
/// PNG IHDR 里的大端 32 位（宽在 16..19、高在 20..23）；取证 PNG 的物理尺寸
/// 随 backingScaleFactor 变，判据按它缩放采样点，不钉死 1x/2x。
fn png_be32(bs : Bytes, at : Int32) -> Int32 {
  (bs[at].to_int() << 24) |
  (bs[at + 1].to_int() << 16) |
  (bs[at + 2].to_int() << 8) |
  bs[at + 3].to_int()
}

///|
test "原生后端：离屏取证里浮层压在滚动文档之上，z 序不读反（T410）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 取证 T410",
    @moonui.LogicalSize(200.0, 200.0),
  )
  // 红文档：canvas-present 的自绘面（layer.contents）——整窗缓存会把它画丢，
  // 只有 composite_scrolls 的逐视图补拍能取回来。蓝浮层同走自绘，画在整窗
  // 缓存里，因此会被补拍的文档盖掉，正是 T410 的现场。
  let doc = @moonui.Widget::custom(b, @moonui.LogicalSize(200.0, 400.0), fn(
    dl,
    env,
  ) {
    dl.fill_rect(0.0, 0.0, env.width(), env.height(), rgb=0xFF0000)
  })
  let scroll = @moonui.Widget::scroll(b, @moonui.Axis::Vertical, doc)
  let toast = @moonui.Widget::custom(b, @moonui.LogicalSize(100.0, 80.0), fn(
    dl,
    env,
  ) {
    dl.fill_rect(0.0, 0.0, env.width(), env.height(), rgb=0x0000FF)
  })
  // Stack 子项共用原点，数组靠后的在视图树里也是后挂的那个（真屏在最上）。
  win.set_content(@moonui.Widget::stack(b, [scroll, toast]))
  win.show()
  let _ = app.step()

  let dir = @moonui.Fs::temp_dir() +
    "moonui_t410_" +
    @native-common.native_time_ms().to_string()
  let n = @native-common.native_snapshot_all(dir)
  assert_eq(n, 1)
  let files = @native-common.native_walk_dir(dir)
  let mut png_path = ""
  for f in files {
    if f.has_suffix(".png") {
      png_path = f
    }
  }
  assert_true(png_path != "")
  let png = match @moonui.Fs::read_bytes(png_path) {
    Some(bytes) => bytes
    None => abort("取证 PNG 读不回来")
  }
  let pw = png_be32(png, 16)
  let ph = png_be32(png, 20)
  assert_true(pw > 8 && ph > 8)
  // 借画布解 PNG（既有 ABI，不新增 C 口），再按 IHDR 尺寸 1:1 读像素。
  let c = @native-common.canvas_create()
  @native-common.canvas_begin_frame(c, pw, ph)
  @native-common.canvas_draw_image(c, png, 0, 0, pw, ph)
  @native-common.canvas_end_frame(c)
  fn sample(
    canvas : @native-common.Canvas,
    pw : Int32,
    ph : Int32,
    lx : Double,
    ly : Double,
    parts : Array[Int32],
  ) -> Unit raise @moonui.UiError {
    // `draw_image` 沿 CG 既有契约上下翻转 PNG（T190）：屏幕顶行 = PNG 末行。
    // 读回时把逻辑 y 从画布高里减掉，才落在快照 PNG 的同一行。
    let px = @native-common.canvas_read_pixel(
      canvas,
      (lx * pw.to_double() / 200.0).to_int(),
      ph - (ly * ph.to_double() / 200.0).to_int(),
    ).to_int()
    parts[0] = px / 0x10000
    parts[1] = px / 0x100 % 0x100
    parts[2] = px % 0x100
  }
  let blue : Array[Int32] = [0, 0, 0]
  sample(c, pw, ph, 50.0, 40.0, blue) // 浮层中心
  let red : Array[Int32] = [0, 0, 0]
  sample(c, pw, ph, 170.0, 40.0, red) // 只被文档铺到的地方
  @native-common.canvas_destroy(c)
  assert_true(blue[2] > 200 && blue[0] < 60)
  assert_true(red[0] > 200 && red[2] < 60)

  for f in files {
    let _ = @moonui.Fs::remove(f)
  }
  let _ = @moonui.Fs::remove(dir)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T258：滚动视口"内容装得下就不开滚动条"的原生闸。lunamusic 的侧边栏导航包在
/// 竖向 Scroll 里、几乎从不滚动，可旧实现无条件 `setHasVerticalScroller:YES`，
/// NSScrollView 仍会预留 ~15pt 轨道宽，挤占内容、留下一道"没滚动条却占了位置"
/// 的空白占位。修复（`moonui_native_scroll_set_content`）只在内容真的超出视口
/// （含 0.5pt 余量防抖动）时才开对应轴滚动条。
///
/// 判据钉纵轴两态：建一只滚动视口、先按视口尺寸落好（200×200 逻辑 pt），再喂
/// 内容尺寸——矮内容（100×100）装得下 → scroller 关（0）；高内容（100×500）超
/// 出 → scroller 开（1）。第二条同时证明 `set_content` 真的跑了、且"超出才开"
/// 这一半成立（否则这条红，暴露判据没接上链路）；第一条是修复本体——把"开"
/// 写死回总是开，矮内容这条就红（占位 bug 回来）。
test "原生后端：滚动视口内容装得下时关闭纵向滚动条（T258）" {
  let b = open_backend()
  b.init()
  let win = b.create_window(
    "MoonUI 原生 滚动条占位",
    @moonui.LogicalSize(200.0, 200.0),
  )
  let scroll = b.create_widget(@moonui.WidgetKind::Scroll, "")
  b.attach_widget(win, scroll)
  b.set_widget_bounds(
    scroll,
    @moonui.LogicalRect(
      @moonui.LogicalPoint(0.0, 0.0),
      @moonui.LogicalSize(200.0, 200.0),
    ),
  )
  b.show_window(win)
  // 矮内容（100×100 逻辑 pt）：视口 200 装得下 → scroller 关
  @native-common.native_scroll_set_content(
    scroll,
    @moonui.Axis::Vertical,
    @moonui.LogicalSize(100.0, 100.0),
  )
  assert_eq(@native-common.native_scroll_has_vertical_scroller(scroll), 0)
  // 高内容（100×500 逻辑 pt）：超出视口 → scroller 开（链路接通 + "超出才开"）
  @native-common.native_scroll_set_content(
    scroll,
    @moonui.Axis::Vertical,
    @moonui.LogicalSize(100.0, 500.0),
  )
  assert_eq(@native-common.native_scroll_has_vertical_scroller(scroll), 1)
  b.destroy_widget(scroll)
  b.destroy_window(win)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// 画册在原生后端上端到端（FP2 的判据）：把共享的 `Gallery` 建在
/// `@native-common.NativeBackend` 上，逐页 `select` 一遍——每一页的 `build_demo`
/// 都会真建一批原生控件（Label/Button/TextInput/Checkbox/Slider/Spinbox/Progress/
/// ComboBox/PasswordInput/MultilineEntry/Separator/RadioButtons/DatePicker 加八个
/// 组合组件），所以这条测的是"不经过中间库，画册要的那批控件在直写 AppKit 的
/// C 上都能建出来、摆进窗口、换页时整棵拆掉不泄漏"。
///
/// 顺带钉住左栏的形状：macOS 设置那种"一行一项"的扁平菜单——侧栏第 4 项
/// （children()[3]）是"布局基础"那组的 Column，它的 9 个子项全是 MenuRow（不再是
/// 两列按钮网格），选中态走 checked 通道（当前页那行 checked 为真）。
test "原生后端：画册逐页建控件，左栏是扁平菜单行，句柄不泄漏" {
  let b = open_backend()
  b.init()
  let app = @moonui.App(b)
  let g = @moonui.Gallery::demo(app)
  let n = @moonui.Gallery::section_names().length()
  assert_eq(n, 26)
  // 逐页切一遍：每页 build_demo 真建一批原生控件，set_content 把旧树整棵拆掉。
  for i = 0; i < n; i = i + 1 {
    g.select(i)
    assert_eq(g.current(), i)
    match g.window().content() {
      None => assert_true(false) // unreachable
      Some(root) => assert_true(root.leaf_count() > 0)
    }
  }
  // 循环走完停在第 25 页（Rate），先切回第 0 页（Label）再量左栏的选中态。
  g.select(0)
  // 左栏形状（T74 起左栏包进滚动）：Padding -> Row -> [侧栏 Scroll, 竖线,
  // 右栏]；Scroll 里是侧栏 Column，第 4 项是"布局基础"那组的扁平菜单列，
  // 9 个子项全是 MenuRow。
  let sidebar = match g.window().content() {
    None => abort("画册没有内容树")
    Some(root) => root.children()[0].children()[0].children()[0]
  }
  let group = sidebar.children()[3]
  assert_eq(group.children().length(), 9)
  for row in group.children() {
    assert_eq(row.kind(), MenuRow)
  }
  // 选中态走 checked 通道：当前页（第 0 页 = Label）那行 checked 为真，
  // 其余为假。
  assert_true(group.children()[0].checked())
  assert_false(group.children()[1].checked())
  // 换页后选中态跟着走：切到第 2 页（TextInput），第 0 行变假、第 2 行变真。
  g.select(2)
  let sidebar2 = match g.window().content() {
    None => abort("画册没有内容树")
    Some(root) => root.children()[0].children()[0].children()[0]
  }
  let group2 = sidebar2.children()[3]
  assert_false(group2.children()[0].checked())
  assert_true(group2.children()[2].checked())
  // 收尾：整棵内容树 + 窗口全拆，句柄表清零。
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// 测试探针：C 那一份 `moonui_native_app_icon_present`（0/1），见 adapter.h。
extern "c" fn c_app_icon_present() -> Int32 = "moonui_native_app_icon_present"

///|
/// 测试探针：C 那一份 `moonui_native_app_icon_content_permille`（内容占画布的
/// 千分比），见 adapter.h。
extern "c" fn c_app_icon_content_permille() -> Int32 = "moonui_native_app_icon_content_permille"

///|
/// §25 那棵菜单在真窗口测试里的夹具（和 Windows 半 native_test 的 menu_fixture
/// 同一棵树——这套夹具原是三份共用的，含 libui 那份（`T82` 删）：
/// 两边断言的是同一根 dump 文本，夹具也必须同一棵，否则"逐字符一致"就无从谈起）。
/// 注释里的数字是 `MenuBar()` 按整棵树深度优先重排出来的 id，也就是原生侧
/// 看到的那个数（NSMenuItem.tag）：
///   File：Quit(0, Meta+q)、Sidebar(1, 勾选框)、分隔线、Zoom{ Small(2, radio), Large(3, radio) }
///   Edit：Copy(4, Ctrl+c)、Sync(5, 勾选框且禁用)
fn menu_fixture() -> @moonui.MenuBar {
  let quit = @moonui.MenuItem("Quit")
  quit.set_shortcut(@moonui.Shortcut::meta("q"))
  let sidebar = @moonui.MenuItem::checkbox("Sidebar")
  let small = @moonui.MenuItem::radio("Small")
  let large = @moonui.MenuItem::radio("Large")
  let copy = @moonui.MenuItem("Copy")
  copy.set_shortcut(@moonui.Shortcut::ctrl("c"))
  let sync = @moonui.MenuItem::checkbox("Sync")
  sync.set_enabled(false)
  @moonui.MenuBar([
    @moonui.Menu("File", [
      Item(quit),
      Item(sidebar),
      Separator,
      Submenu("Zoom", [Item(small), Item(large)]),
    ]),
    @moonui.Menu("Edit", [Item(copy), Item(sync)]),
  ])
}

///|
/// 夹具那棵菜单装好之后，原生侧应该长成的样子（格式在 adapter.h）。整根文本和
/// Windows 半 native_test 的 `menu_dump_full` 逐字符相同（libui 那份的测试也曾
/// 断言这一根，`T82` 删）——不同后端建出的菜单是同一副面孔，这根文本就是那件事的钉子。
let menu_dump_full : String = "File{#0:n.e:Quit:Mq,#1:c-e:Sidebar:.,-,+Zoom{#2:r-e:Small:.,#3:r-e:Large:.}};Edit{#4:n.e:Copy:Cc,#5:c-d:Sync:.}"

///|
/// 快照里有没有某一项的完整记录。逐项盯时仍然写全
/// `#<id>:<role><check><enabled>:<label>:<sc>` 一整节，不是只查一个 `+`。
fn menu_dump_has(entry : String) -> Bool {
  @native-common.native_menu_dump().contains(entry)
}

///|
/// T76「装上去」这一半：Core 那棵树整棵打包给 C，C 建出真的 NSMenu 挂进
/// `[NSApp mainMenu]`，快照读回来的是**主菜单里的那几顶**，不是 adapter 自己记的
/// 名单。和 Windows 半 native_test 那条同名测试断言的是同一串文本（libui 那份同名
/// 测试亦然，`T82` 删）——布局（MoonBit 的序列化器对
/// adapter.h）、组合落到项上（`<sc>` 一栏读的是 NSMenuItem 自己的
/// keyEquivalent）、拆干净（换树整棵替换、空树就是拆、terminate 之后还是空）
/// 三件事一起钉住。
///
/// 原生后端多一条 libui 那份（`T82` 删）没有的前提：`moonui_native_init` 要先建一只空的主菜单
/// （本后端不经过中间库的 uiInit，没人替我们装），不然 `set_menu_bar` 只能报 -2。

///|
/// `T205`：应用名与应用菜单的位次。三件事一起钉：
/// ①默认两顶里**应用菜单钉在 index 0**、编辑挂末尾——AppKit 把主菜单第 0 项当
///   应用菜单、渲染名归系统接管（未打包的可执行渲染名退进程名）。原先 `T129`
///   把应用菜单挪到树末尾，应用自己的第一顶被顶到 index 0、渲染名被盖成
///   进程名（"播放"整顶消失），末尾那顶默认应用菜单成了重复项。
/// ②`set_app_name` 报的名字落到顶名上（init 后报 → 已装的默认菜单拆下重装）。
/// ③装了自定义菜单栏之后顺序仍是 应用 → 自定义 → 编辑，重复的应用顶不再出现。
///
/// 钉的是结构序与名字管线（`native_menu_tops_dump` 不过滤默认顶）+ **LaunchServices
/// 层的渲染名**（`native_ls_name_dump` 读回的就是 lsappinfo / 菜单栏渲染名用的那份
/// LS 记录）。渲染名归 LS 管是探针两版翻车后钉死的：item.title 只是进程内的字，
/// AX 读到的也是它；唯一在本机 build 上有效的改法是 Dart SDK 同款私有 API
/// （CheckIn(-2) + SetInformationItem(-2, _kLSDisplayNameKey)，session 传 0 全
/// -13054）。LS 记录在进程内可读回，判据不进屏幕截图。
test "原生后端：应用名与应用菜单的位次（T205）" {
  let b = open_backend()
  b.init()
  // init 装的默认两顶：应用菜单在 index 0（顶名此刻是进程名，不点名断言——
  // 测试二进制叫什么由 moon 决定）、编辑在末尾
  assert_true(@native-common.native_menu_tops_dump().contains(";编辑"))
  // 报名字：顶名换成应用名，LS 记录同步换（渲染名跟着走的那层）
  b.set_app_name("Luna Music")
  assert_eq(@native-common.native_menu_tops_dump(), "Luna Music;编辑")
  assert_eq(@native-common.native_ls_name_dump(), "Luna Music")
  // 自定义菜单栏装上：应用 → 自定义 → 编辑，没有第二个应用顶
  b.set_menu_bar(menu_fixture())
  assert_eq(
    @native-common.native_menu_tops_dump(),
    "Luna Music;File;Edit;编辑",
  )
  // 装完再改名同样生效（默认顶拆下重装、自定义不动；LS 记录也跟着换）
  b.set_app_name("Luna Music Pro")
  assert_eq(
    @native-common.native_menu_tops_dump(),
    "Luna Music Pro;File;Edit;编辑",
  )
  assert_eq(@native-common.native_ls_name_dump(), "Luna Music Pro")
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
  // terminate 收干净：默认顶摘掉、名字清掉——下一轮 init 回退进程名
  assert_eq(@native-common.native_menu_tops_dump(), "")
}

///|
/// `T466`：不上 Dock 的辅助应用形态。钉四件事：
/// ①（下一条测试钉）不表态时 init 起步 Regular（其他 20 个示例应用都靠这个
///   默认值要 Dock）；
/// ②（下一条测试钉）**init 之前**表态 `set_dock_visible(false)` 也能收（只
///   记账），init 一步就以 Accessory 起身（`T469` 补修⑧）。这是"启动即无
///   Dock"且不闪一下的唯一路径：先 Regular 再摘会让 Dock 亮一次图标再播
///   退场动画；
/// ③`set_dock_visible(false)` 真落到 `NSApplication` 上是 Accessory（不是只在
///   MoonBit 侧记账），已 init 后切换同样生效；
/// ④**辅助形态下窗口照样能成为 keyWindow、收键盘**——这是选 Accessory 而不是
///   Prohibited 的判据，也是截图覆盖窗能用的前提（Enter 保存 / Esc 退出全走
///   键盘）。真点一下可聚焦的自绘面，读 `isKeyWindow`，不靠截屏猜。
///
/// 收尾必须把形态改回 Regular：activation policy 是**进程级**的，漏改会把同
/// 进程后面每条真窗口测试一起拖成"没有 Dock 图标的辅助应用"。
test "原生后端：不上 Dock 的辅助形态下窗口仍能成为 key（T466）" {
  let b = open_backend_for_testing(200)
  b.init()
  // 这里只钉"辅助形态下窗**能**成 key"，形态怎么来的不重要，所以走 init 之后
  // 切 Accessory 这条既有路径；"init 前表态一步起身"由下一条纯状态测试钉。
  //
  // 注意：全量套跑时这条的 `is_key` 判据会偶发红（单跑恒绿）。已核实 **HEAD
  // 基线同样红**（2026-12-02，HEAD test + HEAD C、`moon clean` 后全量 105 用例
  // 104 过、唯此条 `is_key` 挂），与本次改动无关——前序真窗口测试把进程弄成
  // 非活跃后，合成点击不再让窗口成为 keyWindow。别把它当归因本改动的回归。
  assert_eq(@native-common.native_app_activation_policy(), 0)
  b.set_dock_visible(false)
  assert_eq(@native-common.native_app_activation_policy(), 1)
  let app = @moonui.App(b)
  let title = "MoonUI 原生 辅助形态 key"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 200.0))
  let face = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(120.0, 24.0),
    fn(_dl, _env) {  },
    focusable=true,
  )
  win.set_content(face)
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (tx, ty) = scaffold_center(face.frame(), dpi)
  assert_eq(@native-macos.focus_widget_in_window(title, tx, ty), 0)
  let _ = app.step()
  // 先读数、再复原、最后断言：断言失败会把测试打断，复原排在前头才保证
  // "形态是进程级"这条收尾永远跑到（见上面"收尾必须"那段）。
  let is_key = @native-common.native_window_is_key(win.handle())
  // 复原走 set_dock_visible(true)（Regular）之外再补一条 false→true 往返：
  // 同值去重（补修⑦）后 false→false 是空操作，这条往返同时钉住"真切换仍然
  // 生效、policy 逐次读回"。
  b.set_dock_visible(false)
  assert_eq(@native-common.native_app_activation_policy(), 1)
  b.set_dock_visible(true)
  assert_eq(@native-common.native_app_activation_policy(), 0)
  assert_eq(is_key, 1)
  win.close()
  let _ = app.step()
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T469` 补修⑧ 的第二半（纯状态账，不开窗）：init 的**默认**仍是 Regular
/// （其余 20 个示例应用都靠它要 Dock）；init 前送 false 能让下一轮 init 直接
/// 以 Accessory 起身；terminate 把意图复位——否则同进程下一位 init 会莫名
/// 其妙以辅助形态起身。
test "原生后端：Dock 意图默认 Regular，terminate 复位（T469 补修⑧）" {
  let b = open_backend_for_testing(200)
  b.init()
  assert_eq(@native-common.native_app_activation_policy(), 0)
  b.terminate()
  // init 前送 false → 下一轮 init 以 Accessory 起身。
  b.set_dock_visible(false)
  b.init()
  assert_eq(@native-common.native_app_activation_policy(), 1)
  b.terminate()
  // terminate 已把意图复位：这轮不表态，又回 Regular。
  b.init()
  assert_eq(@native-common.native_app_activation_policy(), 0)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
test "原生后端：菜单栏整棵装进原生主菜单，快照逐字符对得上" {
  let b = open_backend()
  b.init()
  b.set_menu_bar(menu_fixture())
  assert_eq(@native-common.native_menu_dump(), menu_dump_full)
  assert_eq(@native-common.native_live_handles(), 0)
  // 换一棵：旧的整棵摘掉，所以旧树里的 id 在原生侧不再有对应项
  b.set_menu_bar(
    @moonui.MenuBar([@moonui.Menu("Edit", [Item(@moonui.MenuItem("Copy"))])]),
  )
  assert_eq(@native-common.native_menu_dump(), "Edit{#0:n.e:Copy:.}")
  assert_eq(@native-common.native_menu_click_item(1), -1)
  // 空的一棵 = 拆掉
  b.set_menu_bar(@moonui.MenuBar([]))
  assert_eq(@native-common.native_menu_dump(), "")
  // 再装一次再收尾：terminate 里那次拆干净只有在这里才量得到。
  b.set_menu_bar(menu_fixture())
  assert_eq(@native-common.native_menu_dump(), menu_dump_full)
  b.terminate()
  assert_eq(@native-common.native_menu_dump(), "")
}

///|
/// T76「点下去」这一半：脚手架对真 NSMenuItem 走 `performActionForItemAtIndex:`
/// （不是把 MoonBit 的回调直接调一遍）→ 回调读的是 `item.tag` → 后端入队
/// `MenuSelect` → App 派发。勾选态是反方向：每次点击之后由 `App::click_menu_item`
/// 推给后端，快照里 `c-` 变 `c+` 看得见这次推送。
test "原生后端：真点击菜单项回流成 MenuSelect，勾选态推回原生菜单" {
  let b = open_backend_for_testing(200)
  let app = @moonui.App(b)
  b.init()
  app.set_menubar(menu_fixture())
  assert_eq(@native-common.native_menu_dump(), menu_dump_full)
  let seen : Array[@moonui.Event] = []
  let sidebar = @moonui.EventTarget::{ id: 1, generation: 0, }
  let _ = app.on_event(sidebar, fn(ev) { seen.push(ev) })
  assert_eq(@native-common.native_menu_click_item(1), 0)
  assert_true(app.step())
  assert_eq(seen, [@moonui.MenuSelect(sidebar)])
  assert_true(menu_dump_has("#1:c+e:Sidebar:."))
  // 再点一次：推的是改完之后的状态，不是"点一下就勾上"
  assert_eq(@native-common.native_menu_click_item(1), 0)
  assert_true(app.step())
  assert_true(menu_dump_has("#1:c-e:Sidebar:."))
  // Radio：点 Large，同组的 Small 一起被推（Core 算的互斥要看得见）
  assert_eq(@native-common.native_menu_click_item(3), 0)
  assert_true(app.step())
  assert_true(menu_dump_has("#3:r+e:Large:."))
  assert_true(menu_dump_has("#2:r-e:Small:."))
  assert_eq(@native-common.native_menu_click_item(2), 0)
  assert_true(app.step())
  assert_true(menu_dump_has("#2:r+e:Small:."))
  assert_true(menu_dump_has("#3:r-e:Large:."))
  // 禁用项：-2，且没有事件冒出来
  assert_eq(@native-common.native_menu_click_item(5), -2)
  assert_false(app.step())
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// 菜单失败的那几条形态：脚手架的 0 / -1 / -2，和 `set_menu_item_checked` 的报错
/// 文案（和 `MockBackend` 逐字相同，§33）。最后一条是"能改"而不是"改得对"：
/// 禁用项允许推勾选态（`#5:c-d` 变 `c+d`），夹具的 5 号因此做成"禁用 + 勾选框"。
test "原生后端：菜单的失败形态和 MockBackend 逐字相同" {
  let b = open_backend()
  b.init()
  b.set_menu_bar(menu_fixture())
  assert_eq(@native-common.native_menu_click_item(6), -1)
  assert_eq(@native-common.native_menu_click_item(99), -1)
  let msg = try {
    b.set_menu_item_checked(999, true)
    "没有报错"
  } catch {
    e => @moonui.UiError::message(e)
  }
  assert_eq(msg, "操作失败：菜单项 999 不在已安装的菜单栏里")
  b.set_menu_item_checked(5, true)
  assert_true(menu_dump_has("#5:c+d:Sync:."))
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// 真剪贴板往返（§23 / §48-19，T76）。**这条测试动的是用户机器上的真剪贴板**，
/// 复原只覆盖文本形态。三个断言各钉一件事：写空串再读 → `None`（不是
/// `Some("")`）；非空往返 → `Some(原文)`（文案带中文，UTF-8 那条路过一次）；
/// 覆盖一次 → 只剩最后一份。失败时复原跑不到、测试文案会留在剪贴板里，所以开头
/// 把"正是本条测试自己写过的那两句"当空的看，别把它当成用户的内容存回去。
test "原生后端读写系统剪贴板，测完把原内容放回去" {
  let b = open_backend()
  b.init()
  let saved = match b.clipboard_text() {
    Some(t) if t == "MoonUI 的一段文案" || t == "覆盖一次" => None
    s => s
  }
  b.set_clipboard_text("")
  assert_eq(b.clipboard_text(), None)
  b.set_clipboard_text("MoonUI 的一段文案")
  assert_eq(b.clipboard_text(), Some("MoonUI 的一段文案"))
  b.set_clipboard_text("覆盖一次")
  assert_eq(b.clipboard_text(), Some("覆盖一次"))
  assert_eq(@native-common.native_live_handles(), 0)
  // 复原用户原来的复制内容（只有文本形态放得回去）
  match saved {
    None => b.set_clipboard_text("")
    Some(s) => b.set_clipboard_text(s)
  }
  b.terminate()
}

///|
/// 消息框与确认框（§24，T76）。面板同步阻塞，测试先安排"用户怎么答"（300 毫秒后
/// 替按），再量那段阻塞真的发生过——空转的实现立刻返回，量不到这 300 毫秒。
/// 越界的 index 在"装"的那一步就报回来，不许留到运行时什么也按不下。
test "原生后端：消息框与确认框真弹原生面板，答案是按钮给的" {
  let b = open_backend()
  b.init()
  let t0 = @native-common.native_time_ms()
  assert_eq(@native-common.native_auto_dismiss_dialog(300, 0), 0)
  b.show_message("MoonUI 的消息框", "正文")
  let blocked = @native-common.native_time_ms() - t0
  assert_true(blocked >= 250)
  assert_eq(@native-common.native_auto_dismiss_dialog(300, 0), 0)
  assert_true(b.confirm("MoonUI 的确认框", "要继续吗？"))
  assert_eq(@native-common.native_auto_dismiss_dialog(300, 1), 0)
  assert_false(b.confirm("MoonUI 的确认框", "要继续吗？"))
  assert_eq(@native-common.native_auto_dismiss_dialog(10, 2), -1)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// 文件面板（§24，T76）的 macOS 版。macOS 15.6 上只安排得了"取消"这一种答案
/// （面板跑在系统 XPC 服务里，客户端的 [panel ok:] 是个桩，证据链在 TODO 的 T21
/// 行；libui 那份 adapter 的同名注释已随 `T82` 删），所以这条钉的是：三只面板都真弹了、真
/// 阻塞、取消是面板自己的答案（`None`）。替按接受当场报 -2；空 path 的 -1 校验
/// 排在它前面。
test "原生后端：文件 / 保存 / 文件夹面板真弹出来，答案是取消" {
  let b = open_backend()
  b.init()
  let t0 = @native-common.native_time_ms()
  assert_eq(@native-common.native_auto_answer_file_dialog(300, "", false), 0)
  assert_eq(b.open_file("MoonUI 的打开"), None)
  assert_true(@native-common.native_time_ms() - t0 >= 250)
  let t1 = @native-common.native_time_ms()
  assert_eq(@native-common.native_auto_answer_file_dialog(300, "", false), 0)
  assert_eq(b.save_file("MoonUI 的保存", "moonui-t76-save-probe.txt"), None)
  assert_true(@native-common.native_time_ms() - t1 >= 250)
  let t2 = @native-common.native_time_ms()
  assert_eq(@native-common.native_auto_answer_file_dialog(300, "", false), 0)
  assert_eq(b.select_folder("MoonUI 的文件夹"), None)
  assert_true(@native-common.native_time_ms() - t2 >= 250)
  assert_eq(
    @native-common.native_auto_answer_file_dialog(300, "/bin/ls", true),
    -2,
  )
  assert_eq(@native-common.native_auto_answer_file_dialog(300, "", true), -1)
  assert_eq(@native-common.native_live_handles(), 0)
  b.terminate()
}

///|
/// set_app_icon（§26，T76）：PNG 真喂给了 NSApp（探针读的是 C 侧装的记号），
/// 坏路径按 §33 报错，文案和 MockBackend 逐字相同（libui 那份也是这一句，`T82` 删）。终止之后再设：
/// 共享 backend.mbt 的 check_initialized 先拦，报"还没初始化"。
test "原生后端：set_app_icon 把 PNG 喂给 NSApp，坏路径按 §33 报错" {
  let b = open_backend()
  b.init()
  assert_eq(c_app_icon_present(), 0)
  b.set_app_icon("assets/logo/moonui")
  assert_eq(c_app_icon_present(), 1)
  let msg = try {
    b.set_app_icon("no/such/icon")
    "没有报错"
  } catch {
    @moonui.OperationFailed(m) => m
    _ => "别的错"
  }
  assert_eq(
    msg, "图标文件读不出来（路径不对或格式不受支持）：no/such/icon",
  )
  b.terminate()
  let after = try {
    b.set_app_icon("assets/logo/moonui")
    "没有报错"
  } catch {
    @moonui.InitializationFailed(m) => m
    _ => "别的错"
  }
  assert_eq(after, "Backend 尚未初始化")
}

///|
/// 应用图标留白（macOS 图标网格）：满幅 PNG 装进去之后，内容只能占画布
/// ≈805‰（Apple 的 824/1024），而不是 1000‰。
///
/// 这不是美术口味：Dock / Cmd-Tab 把图标当**整块画布**摆，四边贴满的图在
/// 一排图标里就是比邻居大一圈（examples 里 `luna.png` 的 alpha 包围盒
/// 正好是 (0,0,256,256)，满幅）。所以 `set_app_icon` 先量 alpha 包围盒、再按
/// 网格重排；这条测试把"留白真的生效"钉成可断言的事实，省得靠看截图猜。
test "原生后端：set_app_icon 按 macOS 图标网格补留白" {
  let b = open_backend()
  b.init()
  // 不做"初始值必须是 -1"的断言：这个探针是进程级全局量，同文件里前一条
  // set_app_icon 的测试已经装过图标，全量跑与单跑（-i）的起点不一样。
  // ① 满幅图（luna.png：内容贴满 256 画布）→ 补到 80.5%
  b.set_app_icon("assets/logo/luna")
  let full = c_app_icon_content_permille()
  assert_true(full >= 780 && full <= 830)
  // ② 已经有点留白的图（moonui.png：896/1024 = 87.5%，仍高于 86% 的放行线）
  //    也要归到同一条口径上——不能"有的补有的不补"
  b.set_app_icon("assets/logo/moonui")
  let padded = c_app_icon_content_permille()
  assert_true(padded >= 780 && padded <= 830)
  b.terminate()
}

///|
/// T89② 落点判据的真窗口半条：真窗 Resize 的动画走真钟（前台门同款两行
/// 接线——时刻从 native_time_ms 来；激活沿把 poll_event 的等待预算换成
/// 8ms 档），逐帧驱动是真时间自旋、天然计时易碎，所以这里**不做中间帧
/// 断言**——step 轮询到落点：每圈 step 后读 `widget_bounds`，直到与布局
/// 真相（`label.frame()`，变更点当场落的那份——"动画是糖，落点即真相"）
/// 逐位相等或超时。逐位相等有格点论证：布局逻辑值全部来自物理值的除法
/// （fittingSize、窗口内容尺寸都是物理/scale），乘回 scale 都是整数，Core
/// 推 bounds 的 round/ceil 逐位往返无损；异形分数缩放会把几何往返本身推
/// 离格点——那是几何账不是动画账，真撞上时红在末尾的 assert_eq、消息带
/// 当下值。真窗测试用真钟（300ms 动画档约束总时长），超时上限给足不赌下限。
/// 偏好开着（系统 reduced-motion，`T87`③ 退场闸门在真后端同样成立）动画
/// 当圈退场：轮询第一圈就收敛、帧钟从未激活——两种系统态都在判据内。
test "原生后端：真窗 Resize 的动画 step 轮询到落点，widget_bounds 逐位读回" {
  let b = open_backend_for_testing(300)
  b.init()
  let app = @moonui.App(b)
  // 真钟接线（前台门 @moonui_app 的同款两行，本包不 import 前台门）：
  // 时刻从平台的钟来；帧钟开关接等待预算——预算的语义（激活 8ms / 退场
  // 恢复）由切换沿本身断言，不读后端字段。
  app.set_anim_clock(@native-common.native_time_ms)
  let wake : Array[Bool] = []
  app.set_anim_wake(fn(active) {
    b.set_frame_budget(active)
    wake.push(active)
  })
  let win = app.create_window(
    "MoonUI 原生 动画落点",
    @moonui.LogicalSize(200.0, 100.0),
  )
  let label = @moonui.Widget::label(b, "Ab").animation(@moonui.EaseInOut)
  let sp = @moonui.Widget::label(b, "").with_expand(true)
  win.set_content(@moonui.Widget::row(b, 0.0, [sp, label]))
  let h = match label.handle() {
    Some(h) => h
    None => abort("label 没有句柄")
  }
  // 偏好快照：测试开跑时系统 reduced-motion 开着没有（两条系统态都进判据）
  let reduced = @moonui.Backend::get_prefers_reduced_motion(b)
  // 先 show 再触发：Resize 要对看得见的窗口才可靠（真窗尺寸变更 + 事件
  // 同款形状回流 Core——见下面触发段的注记）。
  win.show()
  // 初始收敛态（差分基线）：真窗 bounds 读回带窗口客户区原点平移（标题栏
  // 那格，NSView 翻转坐标里是负 y），Core 的 frame 不带——首跑红的正是这
  // 格结构偏移（size/x 逐位相等、动画落点本身收敛对了）。T89② 的"读回
  // 精确值"用差分口径兑现：前后两个收敛态的 delta 对 delta，结构偏移天
  // 然消掉。收敛判读 = 连续两次读回相等；假收敛（读档恰逢帧间）会被差
  // 分断言红出两侧 delta，不静默。
  let mut stable = false
  let mut before = @moonui.Backend::widget_bounds(b, h)
  // `T221`：本文件那五处等待预算统一改成**已耗时**口径（`now - t0 < 2000`），
  // 不再写 `deadline = native_time_ms() + 2000` 再比绝对值——`native_time_ms` 是
  // int64 开机毫秒截成 Int32（`backends/native-common/ffi.mbt`），开机满 2^31
  // 毫秒（≈24.85 天）那一圈读数本身变负，绝对 deadline 正好压在回绕点上时
  // `now < deadline` 恒假，等待窗口被读成 0，失败方向是**当场假红**（不是挂住）。
  // 差值口径跨回绕不受影响；阈值 2000 毫秒一个字没动。
  let settle_t0 = @native-common.native_time_ms()
  while !stable {
    let _ = app.step()
    let now = @moonui.Backend::widget_bounds(b, h)
    if now == before {
      stable = true
    } else {
      before = now
    }
    if @native-common.native_time_ms() - settle_t0 >= 2000 {
      break
    }
  }
  let bounds_before = before
  let frame_before = label.frame()
  // 触发变更走**纯平移档**（spacer 收缩→label 只挪 origin、尺寸不动），
  // 不走窗口档/width 档/文本档——三档都被真跑或探针咬过：窗口档 set_size
  // 回声抑制是设计（Core 学窗口尺寸只从 Resize 事件来、事件只能由真回调
  // 产生——几何全在原布局收敛、差分 0==0 平凡过）；width 档对 frame 零
  // 效果（定宽覆盖没进这条测量账，Mock 探针 fw 24 不动）；文本档 wake 真
  // 响但落点不一致——文本控件的 SIZE 归后端（§18 fittingSize），NSTextField
  // 自长往右、origin 纹丝不动，与 Core 说的"往左挪"打架（bounds origin
  // delta 0 对 frame origin delta -61）——文本度量归后端的控件上 Core 不
  // 全权拥有几何，动画判据的触发要挑 Core 全权拥有的那格：origin。
  let _ = sp.with_expand(false)
  // step 轮询到落点（T89② 形状）：先 step 后读，收敛判读连续两次相等。
  // 轮询绕开帧时序；退场帧推的是精确的 to（不做插值），落点即真相。
  // `T221`：等待预算改成已耗时口径（理由见本文件上面 settle_t0 那段注），阈值不动。
  let land_t0 = @native-common.native_time_ms()
  let mut landed = false
  let mut now = @moonui.Backend::widget_bounds(b, h)
  while !landed {
    let _ = app.step()
    let next = @moonui.Backend::widget_bounds(b, h)
    // 收敛判读：稳定两读 **且 wake 退休**（reduced 档当圈退场推精确 to、
    // wake 恒空，读数动一次即到；偏好关档要 [true,false] 两沿到齐）——
    // 只看"两读相等"会在起跑圈假收敛：T84 设计记 span 零推送 + 起跑圈
    // 零推送，头两步读数天然相等，轮询在动画推第一帧之前就宣布落点
    // （dump 诊断在案：ox1=4 bx1=179 wake=[true]——推还在飞，读已退出）。
    landed = next == now && (reduced || wake.length() >= 2)
    if next == now {
      // 读数相等但沿未到齐：继续 step 等（不更新基线）
    } else {
      now = next
    }
    if @native-common.native_time_ms() - land_t0 >= 2000 {
      break
    }
  }
  let bounds_after = now
  let frame_after = label.frame()
  // 差分断言：bounds 的落点 delta == Core frame 的落点 delta（逐位），
  // 结构偏移在两个收敛态里同格已消；超时也红在这里，失败消息带两侧 delta
  assert_eq(
    bounds_after.origin.x - bounds_before.origin.x,
    frame_after.origin.x - frame_before.origin.x,
  )
  assert_eq(
    bounds_after.origin.y - bounds_before.origin.y,
    frame_after.origin.y - frame_before.origin.y,
  )
  assert_eq(
    bounds_after.size.width - bounds_before.size.width,
    frame_after.size.width - frame_before.size.width,
  )
  assert_eq(
    bounds_after.size.height - bounds_before.size.height,
    frame_after.size.height - frame_before.size.height,
  )
  // 落点真的挪了（spacer 收缩，label 从右缘往左挪——origin 实移）：钉住
  // "轮询收敛在变更之后"，不是初始态碰巧相等
  assert_true(label.frame().origin.x < frame_before.origin.x)
  if reduced {
    // 帧钟从未激活：偏好开着动画当圈退场，预算一次都不换（零开销）
    assert_eq(wake, [])
  } else {
    // 等退场沿（真钟 300ms 档 + 余量）：若上面的轮询在退场推送之外提前收敛
    // （windowDidResize 冒第二条 Resize 把真相原样重推），退场沿随后仍会到。
    // 恰好 [true, false] 两条切换沿 = 预算换过一次、恢复过一次——退场后
    // 帧钟恢复零开销的断言就是它（预算值本身在 Mock 判据钉）。
    // `T221`：已耗时口径，见本文件上面 settle_t0 那段注。
    let wake_t0 = @native-common.native_time_ms()
    while wake.length() < 2 && @native-common.native_time_ms() - wake_t0 < 2000 {
      let _ = app.step()
    }
    assert_eq(wake, [true, false])
  }
  // 收尾：整棵内容树 + 窗口全拆，句柄表清零。
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// 画布（§52 第一期）：离屏位图帧的往返判据——画了什么，读回来就是什么。
/// 不开窗口（位图就是帧），进 macos 真跑批是因为 C 侧是 CoreGraphics。
test "画布：填充/描边/渐变/文本往返，read_pixel 逐位对得上" {
  let c = @native-common.canvas_create()
  @native-common.canvas_begin_frame(c, 100, 100)
  // 红色圆角矩形占住左上
  @native-common.canvas_fill_rect(c, 10, 10, 40, 40, radius=8.0, rgb=0xFF0000)
  // 中心点是纯红
  assert_eq(@native-common.canvas_read_pixel(c, 30, 30), 0xFF0000)
  // 圆角外角没画到（10,10 是圆角外）
  let corner = Some(@native-common.canvas_read_pixel(c, 11, 11)) catch {
    _ => None
  }
  assert_true(corner is None)
  // 白底上的蓝色描边（2px 线宽，中心点在内）
  @native-common.canvas_fill_rect(c, 50, 10, 40, 40, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_stroke_rect(
    c,
    52,
    12,
    36,
    36,
    radius=0.0,
    width=2.0,
    rgb=0x0000FF,
  )
  assert_eq(@native-common.canvas_read_pixel(c, 52, 30), 0x0000FF)
  // 垂直渐变：上端近红、下端近蓝（采样点离两端各 5px，避开插值端点）
  @native-common.canvas_fill_linear(c, 10, 50, 40, 40, [
    (0.0, 0xFF0000),
    (1.0, 0x0000FF),
  ])
  let top = @native-common.canvas_read_pixel(c, 20, 55)
  let bottom = @native-common.canvas_read_pixel(c, 20, 85)
  // 0xRRGGBB：上端红分量高、蓝分量低；下端反过来
  assert_true(top >> 16 > 0xC0 && (top & 0xFF) < 0x40)
  assert_true((bottom & 0xFF) > 0xC0 && bottom >> 16 < 0x40)
  // 文本：画得出来（覆盖处不再是空像素），度量随字号长高
  @native-common.canvas_draw_text(c, "云", 60, 50, 16.0, rgb=0x000000)
  // 字符区域里扫到任何一个非空像素就算画上了（该区在文本之前是空位）
  fn pixel_alive(c : @native-common.Canvas, x : Int32, y : Int32) -> Bool {
    try {
      let _ = @native-common.canvas_read_pixel(c, x, y)
      true
    } catch {
      _ => false
    }
  }
  let mut touched = false
  for y = 50; y < 70 && !touched; y = y + 1 {
    for x = 60; x < 90 && !touched; x = x + 1 {
      if pixel_alive(c, x, y) {
        touched = true
      }
    }
  }
  assert_true(touched)
  let (_, h14) = @native-common.canvas_measure_text("云", 14.0)
  let (_, h24) = @native-common.canvas_measure_text("云", 24.0)
  assert_true(h24 > h14)
  let (w_regular, _) = @native-common.canvas_measure_text("云音乐", 16.0)
  let (w_bold, _) = @native-common.canvas_measure_text(
    "云音乐",
    16.0,
    bold=true,
  )
  assert_true(w_bold >= w_regular)
  // 状态栈：save → 清屏色 → restore 后投影/clip 不残留（画一个带投影的块，
  // restore 前后各读一次，确认影只作用在区间内）
  @native-common.canvas_save(c)
  @native-common.canvas_shadow(c, 0, 0, blur=6.0, rgb=0x00FF00)
  @native-common.canvas_fill_rect(c, 10, 10, 10, 10, radius=0.0, rgb=0x000000)
  @native-common.canvas_restore(c)
  // restore 后再画纯红块：不带影（读邻近像素应仍是上一帧内容或空）
  @native-common.canvas_fill_rect(
    c,
    200 - 200 + 70,
    10,
    10,
    10,
    radius=0.0,
    rgb=0xFF0000,
  )
  assert_eq(@native-common.canvas_read_pixel(c, 70, 10), 0xFF0000)
  // 收尾幂等
  @native-common.canvas_end_frame(c)
  @native-common.canvas_destroy(c)
}

///|
/// `T473`：半透明直角填充的快路径与 CG 逐字节一致。
///
/// 快路径是 C 侧整数 source-over（CG 的 alpha 混合在 5K 屏上 15ms/帧，
/// 直接写缓冲 0.8ms）。两边各画同一串半透明叠层，再整张比字节——只比
/// 单个像素挡不住"多数像素对、边缘少一档"这种量化偏差。
///
/// 强制走 CG 的办法是**先 clip 一次**：clip 之后快路径关闭（它不做裁剪
/// 相交），clip 矩形取整个画布所以不影响结果。
test "画布：半透明填充快路径与 CG 逐字节一致（T473）" {
  let fast = @native-common.canvas_create()
  let slow = @native-common.canvas_create()
  @native-common.canvas_begin_frame(fast, 300, 200)
  @native-common.canvas_begin_frame(slow, 300, 200)
  @native-common.canvas_clip_rect(slow, 0, 0, 300, 200)
  // 叠加顺序刻意分成：实色打底、半透明盖实色、半透明盖半透明、
  // alpha=1（最薄的一层）、半透明直接落在**空白缓冲**上（截图页的
  // 暗化层就是这种——快路径在这里走 `dv == 0` 的短路），以及一个
  // 完全落在画布外的矩形。
  let layers : Array[(Int32, Int32, Int32, Int32, Int32, Int32)] = [
    (0, 0, 300, 110, 0xFF0000, 255),
    (10, 10, 120, 90, 0x0000FF, 128),
    (60, 50, 200, 50, 0x00FF00, 77),
    (0, 0, 300, 20, 0x123456, 200),
    (5, 5, 30, 30, 0xFFFFFF, 1),
    (40, 130, 120, 50, 0x0B0D12, 150),
    (40, 130, 60, 50, 0xE8B44C, 225),
    (290, 190, 40, 40, 0xABCDEF, 128),
    // `T473` 第二刀：同一批行上两段**互不相交**的半透明（截图页暗化层的
    // 左右两条竖带就是这个形状），以及随后一段跨过两者的填充。
    (0, 20, 100, 120, 0xFF8800, 150),
    (200, 20, 100, 120, 0x0088FF, 150),
    (50, 40, 200, 60, 0x0B0D12, 90),
  ]
  for layer in layers {
    let (x, y, w, h, rgb, alpha) = layer
    @native-common.canvas_fill_rect(fast, x, y, w, h, rgb~, alpha~)
    @native-common.canvas_fill_rect(slow, x, y, w, h, rgb~, alpha~)
  }
  let a = @native-common.canvas_read_region(fast, 0, 0, 300, 200, 1)
  let b = @native-common.canvas_read_region(slow, 0, 0, 300, 200, 1)
  assert_eq(a.length(), b.length())
  assert_true(a == b)
  @native-common.canvas_destroy(fast)
  @native-common.canvas_destroy(slow)
}

///|
/// `T473`：save 里设了投影/clip/平移之后快路径必须让开，restore 之后回来。
///
/// 判据取"带投影的那一笔与不带投影的快路径那一笔**不一样**"：如果快路径
/// 没让开，投影会被静默吞掉，两条像素值就会相同。
test "画布：投影/裁剪/平移期间快路径自动让开（T473）" {
  let c = @native-common.canvas_create()
  @native-common.canvas_begin_frame(c, 120, 120)
  // 先铺一层白底，投影才看得见
  @native-common.canvas_fill_rect(c, 0, 0, 120, 120, rgb=0xFFFFFF)
  // 快路径画的黑块：块外右侧应是白的（无影）
  @native-common.canvas_fill_rect(c, 10, 10, 20, 20, rgb=0x000000)
  // 黑块右边 5px 处（x=34）还是白
  assert_eq(@native-common.canvas_read_pixel(c, 34, 20), 0xFFFFFF)
  // save → 投影 → 黑块 → restore；同一位置的右侧必须不再纯白（影溢出来）
  @native-common.canvas_save(c)
  @native-common.canvas_shadow(c, 4, 4, blur=6.0, rgb=0x000000)
  @native-common.canvas_fill_rect(c, 60, 10, 20, 20, rgb=0x000000)
  @native-common.canvas_restore(c)
  assert_true(@native-common.canvas_read_pixel(c, 84, 20) != 0xFFFFFF)
  // restore 之后快路径回来：再画一块纯红，读回来必须是逐位精确的红
  @native-common.canvas_fill_rect(c, 10, 60, 20, 20, rgb=0xFF0000)
  assert_eq(@native-common.canvas_read_pixel(c, 20, 70), 0xFF0000)
  // 平移期间快路径让开：平移 (30,30) 后画的红块应落在 (40,60) 起
  @native-common.canvas_save(c)
  @native-common.canvas_translate(c, 30, 30)
  @native-common.canvas_fill_rect(c, 10, 30, 10, 10, rgb=0x00FF00)
  @native-common.canvas_restore(c)
  let shifted = @native-common.canvas_read_region(c, 40, 60, 10, 10, 1)
  let mut green = true
  let mut i = 0
  while i + 3 < shifted.length() {
    if shifted[i] != 0 || shifted[i + 1] != 0xFF || shifted[i + 2] != 0 {
      green = false
    }
    i = i + 4
  }
  assert_true(green)
  // 贴图之后快路径必须让开（`T473` 的回归点）：底图由 CG 画上之后，凡是被
  // 它覆盖的像素都不能再被快路径当成"空白"纯写。moon-shot 的聚光灯烧入就是
  // "先贴底图、再压四块半透明暗带"，漏关会让底图整段被擦成只剩下的暗带。
  //
  // 这里走真路径：导出一张 PNG 再 `draw_image_upright` 贴回来，与 moon-shot
  // 烧入完全同一条（`bake.mbt` 也是 `draw_image_upright` + 半透明暗带）。
  // 造一张真 PNG：0x102030 的 40×20 图（r=16，压暗 176/255 后约 5，
  // 正落在"大于 0、小于 0x10"这条区间里）。
  {
    let src = @native-common.canvas_create()
    @native-common.canvas_begin_frame(src, 40, 20)
    @native-common.canvas_fill_rect(src, 0, 0, 40, 20, rgb=0x102030)
    @native-common.canvas_end_frame(src)
    let png = @native-common.canvas_export_png(src, 0, 0, 40, 20)
    assert_true(png.length() > 0)
    let d = @native-common.canvas_create()
    @native-common.canvas_begin_frame(d, 40, 20)
    // 底图由 CG 贴上（这是 `draw_image_upright` 的真实路径，与烧入同一条）。
    @native-common.canvas_draw_image_upright(d, png, 0, 0, 40, 20)
    // 聚光灯暗带：alpha=176 的黑压上去，结果必须"变暗但不是纯黑"。
    // 漏掉 `cg_fast = 0` 时快路径把贴过的像素当空白纯写，读回就是纯黑。
    @native-common.canvas_fill_rect(d, 0, 10, 40, 10, rgb=0x000000, alpha=176)
    let dark = @native-common.canvas_read_pixel(d, 20, 15)
    assert_true(((dark >> 16) & 0xFF) > 0x00)
    assert_true(((dark >> 16) & 0xFF) < 0x10)
    @native-common.canvas_destroy(src)
    @native-common.canvas_destroy(d)
  }
  @native-common.canvas_destroy(c)
}

///|
/// 画布：坏参数走 §33 的拦截面（raise 不跨 C 帧）。
test "画布：坏参数 raise，不崩" {
  let c = @native-common.canvas_create()
  let raised = try {
    // 非正尺寸开帧
    @native-common.canvas_begin_frame(c, 0, 100)
    false
  } catch {
    _ => true
  }
  assert_true(raised)
  @native-common.canvas_begin_frame(c, 10, 10)
  let oob = try {
    let _ = @native-common.canvas_read_pixel(c, 99, 99)
    false
  } catch {
    _ => true
  }
  assert_true(oob)
  @native-common.canvas_destroy(c)
}

///|
/// 测试探针：画布上屏那两个入口要的裸窗口指针，直接开一只不经 HandleTable
/// 的窗口（c_app_icon_present 同款手法）。
#borrow(title)
extern "c" fn probe_window_new(
  title : Bytes,
  title_len : Int32,
  width : Int32,
  height : Int32,
) -> Int64 = "moonui_native_window_new"

///|
extern "c" fn probe_window_destroy(w : Int64) -> Unit = "moonui_native_window_destroy"

///|
/// 分期②上屏（§52.5）：attach 挂真窗口、present 把帧贴进 contentView 的
/// layer。断的是状态机（没挂不能贴、挂了能贴、贴是幂等的）——"屏幕上看得见
/// 红色"不进断言，那是 canvas-macos 后端真窗口批的账。
test "画布：attach/present 上屏状态机" {
  let c = @native-common.canvas_create()
  // 未挂窗：present 拒绝（raise，不崩）
  let naked = try {
    @native-common.canvas_present(c)
    false
  } catch {
    _ => true
  }
  assert_true(naked)
  let title = @utf8.encode("画布上屏探针")
  let win = probe_window_new(title, title.length(), 200, 120)
  assert_true(win != 0L)
  @native-common.canvas_attach_window(c, win)
  // 开帧画满幅底色，收帧上屏；present 幂等（贴两次不炸）
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x3355FF)
  assert_eq(@native-common.canvas_read_pixel(c, 100, 60), 0x3355FF)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  @native-common.canvas_present(c)
  // 换一帧重画再贴：begin_frame 自动作废上一帧（换新位图）
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x00AA55)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  @native-common.canvas_destroy(c)
  probe_window_destroy(win)
}

///|
/// 拖动期跟手（2026-10-19 延迟修复的真窗回归）：mac 拖标题栏时 `windowDidMove:`
/// 只在松手/停顿约半秒才补报，拖动中途 `NSWindow.frame` 还是旧值（CocoaDev/zenn
/// 记载，探针复核）——所以"拖动中途"用测试缝 `native_window_move_external` 模拟
/// （外部移窗、无通知），由拖动期轮询从 WindowServer 读到真实位置、经 live
/// 直达把吸附邻居当场带走。断言在**泵到一半**就该成立：跟手 = 不等拖动结束。
test "原生后端：外部移窗被拖动期轮询发现，吸附邻居当场跟上" {
  let b = open_backend_for_testing(100)
  b.init()
  let app = @moonui.App(b)
  let left = app.create_window("左", @moonui.LogicalSize(300.0, 200.0))
  let right = app.create_window("右", @moonui.LogicalSize(300.0, 200.0))
  left.set_position(@moonui.LogicalPoint(100.0, 100.0))
  right.set_position(@moonui.LogicalPoint(406.0, 100.0))
  left.show()
  right.show()
  // 用户把左窗拖到 (+40, +25) 的中途态：窗被外部挪走、AppKit 无通知。
  // 测试缝同 `native_window_set_position` 的契约收物理像素（adapter.h），先把
  // 逻辑目标按窗口 DPI 换算过去——scale≠1 时不换算会把 (140,125) 当物理像素
  // 搬，position() 读回的逻辑值只有它的一半，断言对不上。
  let scale = @moonui.Scale::of_dpi(
    @native-common.native_window_dpi(left.handle()).to_double(),
  )
  let target = scale.to_physical_point(@moonui.LogicalPoint(140.0, 125.0))
  @native-common.native_window_move_external(left.handle(), target.x, target.y)
  // 泵到邻居跟上为止（轮询定时器在 wait_messages 的 run loop 里转，60Hz）。
  // 程序化搬窗的抑制窗（150ms）也在泵的时长里自然过期，不会挡住这条。
  //
  // 按**墙钟**等到 2s，不数圈数（`T102` 第二十二刀）：原来的 `i < 30` 是拿
  // "空转轮数"当预算，可 `poll_event` 的等待预算只在队列里没活时才花——窗口
  // 焦点 / 重绘事件一密，30 圈可能只过了几毫秒，60Hz 的轮询一次都没转，红出来
  // 的却是"轮询没发现"（2026-10-21 全量门禁那三条突发红之一就是这条）。
  // `native_wait_messages(4)` 让每圈至少睡 4ms、同时替 run loop 里的定时器
  // 转圈：墙钟当判据，转圈当燃料。
  let pump_t0 = @native-common.native_time_ms()
  while @native-common.native_time_ms() - pump_t0 < 2000 {
    let _ = b.poll_event()
    if close_to(right.position().x, 446.0) &&
      close_to(right.position().y, 125.0) {
      break
    }
    let _ = @native-common.native_wait_messages(4)
  }
  assert_true(close_to(left.position().x, 140.0))
  assert_true(close_to(left.position().y, 125.0))
  assert_true(close_to(right.position().x, 446.0))
  assert_true(close_to(right.position().y, 125.0))
  b.terminate()
}

///|
/// 同拍跟手（方案 B 鼠标增量预测的真窗回归）：拖动期位置 = 锚点 + 鼠标位移，
/// 测试缝 `native_window_drag_step` 直接喂预测原点并**同步**走一拍轮询——
/// 发现→补报→吸附联动在缝返回前落定。断言在 `drag_step` **返回后立即**成立
/// （不泵 run loop）：邻居和被拖窗同一拍动，这是"视觉上零延迟"的机械保证。
test "原生后端：合成拖动一拍内邻居同拍跟上（鼠标增量预测）" {
  let b = open_backend_for_testing(100)
  b.init()
  let app = @moonui.App(b)
  let left = app.create_window("左", @moonui.LogicalSize(300.0, 200.0))
  let right = app.create_window("右", @moonui.LogicalSize(300.0, 200.0))
  left.set_position(@moonui.LogicalPoint(100.0, 100.0))
  right.set_position(@moonui.LogicalPoint(406.0, 100.0))
  left.show()
  right.show()
  // 缝的坐标契约与 set_position 相同（物理像素），按窗口 DPI 换算再喂。
  let scale = @moonui.Scale::of_dpi(
    @native-common.native_window_dpi(left.handle()).to_double(),
  )
  // 第一拍：左窗被"拖"到 (140, 125)，缝返回即断言（不泵 run loop）。
  let target = scale.to_physical_point(@moonui.LogicalPoint(140.0, 125.0))
  @native-common.native_window_drag_step(left.handle(), target.x, target.y)
  assert_true(close_to(left.position().x, 140.0))
  assert_true(close_to(left.position().y, 125.0))
  assert_true(close_to(right.position().x, 446.0))
  assert_true(close_to(right.position().y, 125.0))
  // 第二拍：继续拖到 (160, 140)，增量推算接着走，还是同一拍落定。
  let target2 = scale.to_physical_point(@moonui.LogicalPoint(160.0, 140.0))
  @native-common.native_window_drag_step(left.handle(), target2.x, target2.y)
  assert_true(close_to(left.position().x, 160.0))
  assert_true(close_to(left.position().y, 140.0))
  assert_true(close_to(right.position().x, 466.0))
  assert_true(close_to(right.position().y, 140.0))
  b.terminate()
}

///|
/// 程序化搬窗不回声成 Moved：`set_position` 登记目标位置并开抑制窗，盖过
/// WindowServer 那一拍提交延迟（探针：set 后立刻查服务器还是旧位置）。拖动期
/// 轮询因此不会把"自己搬的"当成"用户拖的"——否则联动会自拖自、邻居被搬两遍。
test "原生后端：程序化搬窗不回声成 Moved" {
  let b = open_backend_for_testing(100)
  b.init()
  let win = b.create_window("回声", @moonui.LogicalSize(200.0, 150.0))
  b.set_window_position(win, @moonui.LogicalPoint(120.0, 90.0))
  // 泵过抑制窗（150ms）与提交延迟：轮询整趟都该按兵不动
  let mut moved = 0
  let mut i = 0
  while i < 10 {
    match b.poll_event() {
      Some(@moonui.Moved(_, _)) => moved = moved + 1
      _ => ()
    }
    i = i + 1
  }
  assert_eq(moved, 0)
  let origin = b.window_position(win)
  assert_true(close_to(origin.x, 120.0))
  assert_true(close_to(origin.y, 90.0))
  b.terminate()
}

///|
/// T103 断言的公共换算：逻辑坐标 → MoonUI 物理像素（96 = 100%，窗口 DPI
/// 从 `native_window_dpi` 现读，不猜 retina/非 retina）。坐标口径是脚手架
/// 收的那套（客户区左上原点、y 向下）。
fn scaffold_px(v : Double, dpi : Int32) -> Int32 {
  (v * dpi.to_double() / 96.0 + 0.5).to_int()
}

///|
/// 帧中心的物理坐标（脚手架点的就是控件中心）。
fn scaffold_center(f : @moonui.LogicalRect, dpi : Int32) -> (Int32, Int32) {
  (
    scaffold_px(f.origin.x + f.size.width / 2.0, dpi),
    scaffold_px(f.origin.y + f.size.height / 2.0, dpi),
  )
}

///|
/// 投送坐标反算回逻辑点：脚手架只收物理像素整数（`scaffold_px` 带 +0.5
/// 四舍五入），dpi=96 的非 Retina 屏会把半像素吃掉。事件里的坐标是 C 侧按
/// 同一颗物理像素反算回来的，所以期望值必须从"实际投进去的那颗点"出发，
/// 不能直接用 frame 的逻辑中点——否则在 1x 屏上恒差 0.5。2026-11-12 的
/// CI（macos-26-arm64，1x）就是这样把 `T263` 判据咬红的：期望 31.5、实际 32。
fn scaffold_logical_center(
  f : @moonui.LogicalRect,
  dpi : Int32,
) -> @moonui.LogicalPoint {
  let (px, py) = scaffold_center(f, dpi)
  @moonui.LogicalPoint(
    px.to_double() * 96.0 / dpi.to_double(),
    py.to_double() * 96.0 / dpi.to_double(),
  )
}

///|
/// 键事件流水：只留 KeyDown/KeyUp，压成 "down:s" / "up:s" 形状——键路断言
/// 的通用读法（序、名、有无，修饰键另看 KeyPress 结构）。
fn scaffold_key_log(events : Array[@moonui.Event]) -> Array[String] {
  let out : Array[String] = []
  for ev in events {
    match ev {
      @moonui.KeyDown(_, kp) => out.push("down:\{kp.key}")
      @moonui.KeyUp(_, kp) => out.push("up:\{kp.key}")
      _ => ()
    }
  }
  out
}

///|
/// 真窗测试的**环境噪声过滤**：测试窗口是真窗口，桌面上的物理鼠标划过它
/// （或系统把光标搬过来）会往事件流里塞 `MouseMove`。断言"只收到这一条"
/// 的测试若不过滤，就会平白多出三五条 `MouseMove`——`T102` 的滚轮判据、
/// `T103` 的"没事件"判据都在这上面偶发红过（2026-11-03，日志里一次 7 条、
/// 坐标是光标在窗口里的位置，与测试自己投的坐标无关）。
///
/// 过滤掉的**只有** `MouseMove`：它不承载任何路由判据，而 `Click` /
/// `Scroll` / `Input` / `KeyDown` 这些真判据一条都不放行。
fn scaffold_drop_move(events : Array[@moonui.Event]) -> Array[@moonui.Event] {
  events.filter(fn(ev) {
    match ev {
      @moonui.MouseMove(_, _) => false
      _ => true
    }
  })
}

///|
/// 把积压的事件排空（一圈一条，最多 8 圈兜底）：焦点搬家的 Focus/Blur、
/// 激活带回的回流都排掉，后面的断言只量自己投进去的那几条。`T103` 真跑
/// 咬出——不排干净时 `App::step` 一圈一条的配额被旧事件吃掉，键事件留在
/// 队列里，断言看到的是空数组。
fn scaffold_drain(
  app : @moonui.App[@native-common.NativeBackend],
) -> Unit raise @moonui.UiError {
  let mut left = 8
  while left > 0 {
    if !app.step() {
      break
    }
    left = left - 1
  }
}

///|
/// T103① 坐标点击：造一对真 NSEvent，按钮 action 走原生路由回流成 Click。
/// 负控制：点窗口空白处报 -4（`adapter.h` 把空白处归「命中不是按钮」那一档），
/// 按钮的按下/抬起/双击/输入这些**真响应**一条都不多。真窗的环境噪声
/// （光标划过带来的 MouseMove、Core 从目标变化合成的 MouseEnter/MouseLeave、
/// 窗口激活的 Focus/Blur）不进账：2026-11-09 CI 上就因为 drain 里多出一条
/// 噪声事件，被旧的「其余一律记 other」记成多余响应，红成 85/86。
test "原生后端：坐标点击真落到按钮上，Click 回流（T103）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 脚手架点击",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let btn = @moonui.Widget::button(b, "点我")
  let clicks : Array[String] = []
  let _ = btn.on_any(fn(ev) {
    match ev {
      @moonui.Click(_, _) => clicks.push("Click")
      @moonui.KeyDown(_, kp) => clicks.push("down:\{kp.key}")
      // 只把"按钮真被点/真被改"这几条记进账并点名；其余一律当环境噪声。
      // 空白处点击若真把按钮的按下或抬起来，下面两条断言照样红，负控制没松。
      @moonui.MouseDown(_, _, _, _) => clicks.push("other:MouseDown")
      @moonui.MouseUp(_, _, _, _) => clicks.push("other:MouseUp")
      @moonui.DoubleClick(_) => clicks.push("other:DoubleClick")
      @moonui.Change(_) => clicks.push("other:Change")
      @moonui.Input(_, _) => clicks.push("other:Input")
      _ => ()
    }
  })
  win.set_content(@moonui.Widget::column(b, 12.0, [btn]))
  win.show()
  let _ = app.step()
  // show 后的第一圈会有一条初始 Focus 落进订阅（AppKit 给窗口摆初始
  // first responder），点之前的流水清掉——这条只量点击。
  clicks.clear()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (cx, cy) = scaffold_center(btn.frame(), dpi)
  assert_eq(
    @native-macos.click_button_in_window(
      "MoonUI 原生 脚手架点击", cx, cy,
    ),
    0,
  )
  assert_true(app.step())
  assert_eq(clicks, ["Click"])
  // 负控制：空白处 -4（adapter.h：命中不是按钮的含空白处），按钮一次都没多响。
  // 判据量的是按钮账本本身，不是 `step()` 的返回值——真窗口会因为光标划过冒
  // 一条 `MouseMove`，拿返回值当"没事件"的代理会偶发红（2026-11-03）。
  // 账本现在只收真响应（见上面 on_any），噪声不会再把它挤红。
  assert_eq(
    @native-macos.click_button_in_window(
      "MoonUI 原生 脚手架点击", 295, 195,
    ),
    -4,
  )
  scaffold_drain(app)
  assert_eq(clicks, ["Click"])
  // 收尾：整棵内容树 + 窗口全拆，句柄表清零（既有真窗批同一范式）。
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T128`：点击按钮把键盘焦点带过来。AppKit 对按钮这类 action 控件**点击时
/// 不改 firstResponder**，旧控件赖着焦点；切页签改成原地换值（不再整树重建）
/// 后这份"赖"成了可见缺陷——owner 报"切 tab 后焦点还在前一个 tab"。判据三层：
/// ①点第二颗后 Blur 落第一颗、Focus 落第二颗（焦点环跟着走）；②下一颗键
/// 归第二颗（键盘行为跟着焦点走）；③点击走**真事件对**（按钮自己的 tracking
/// 循环收抬起），不是 `performClick:`——那条路 AppKit 自己就会动 firstResponder，
/// 钉不住这条修复。
test "原生后端：点击按钮接管键盘焦点，键跟着焦点走（T128）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 脚手架焦点点击",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let btn1 = @moonui.Widget::button(b, "tab一")
  let btn2 = @moonui.Widget::button(b, "tab二")
  win.set_content(@moonui.Widget::column(b, 12.0, [btn1, btn2]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (x1, y1) = scaffold_center(btn1.frame(), dpi)
  let (x2, y2) = scaffold_center(btn2.frame(), dpi)
  let title = "MoonUI 原生 脚手架焦点点击"
  // 先把焦点摆到第一颗（同真人点过它一遍）：makeFirstResponder 落在它身上
  assert_eq(@native-macos.focus_widget_in_window(title, x1, y1), 0)
  // 焦点搬动自己回流的 Focus 排掉，这条只量"点击之后"的搬迁
  scaffold_drain(app)
  let seen : Array[@moonui.Event] = []
  let _ = app.on_event(btn1.target(), fn(ev) { seen.push(ev) })
  let _ = app.on_event(btn2.target(), fn(ev) { seen.push(ev) })
  // 点第二颗：走**真事件对**（`send_mouse_in_window`：按下连带一颗排进队列的
  // 抬起，按钮自己的 tracking 循环取到它），不是 `performClick:`——那条路
  // AppKit 自己就会动 firstResponder，钉不住"真人点击"这条；dispatch: 在这条
  // 路上先接管焦点、再 fire（`T128` 的修复本体）
  assert_eq(
    @native-macos.send_mouse_in_window(
      title,
      @native-macos.mouse_kind_button(0, 0),
      x2,
      y2,
      0,
      0,
    ),
    0,
  )
  scaffold_drain(app)
  let mut blurred1 = false
  let mut focused2 = false
  for ev in seen {
    match ev {
      @moonui.Blur(t) => if t == btn1.target() { blurred1 = true }
      @moonui.Focus(t) => if t == btn2.target() { focused2 = true }
      _ => ()
    }
  }
  assert_true(blurred1)
  assert_true(focused2)
  // ②键归第二颗：焦点真挪了才解释得通（firstResponder 反查那条真路）
  assert_eq(@native-macos.send_key_in_window(title, "s", 0, true), 0)
  scaffold_drain(app)
  let mut key_on_2 = false
  for ev in seen {
    match ev {
      @moonui.KeyDown(t, _) => if t == btn2.target() { key_on_2 = true }
      _ => ()
    }
  }
  assert_true(key_on_2)
  // 收尾：整棵内容树 + 窗口全拆，句柄表清零（既有真窗批同一范式）
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T103② 勾选：点击复选框中心，Core 读回跟着翻——状态不是 mock 出来的。
test "原生后端：坐标点击勾选框，checked 读回跟着翻（T103）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 脚手架勾选",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let cb = @moonui.Widget::checkbox(b, "记住我", false)
  win.set_content(@moonui.Widget::column(b, 12.0, [cb]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (cx, cy) = scaffold_center(cb.frame(), dpi)
  assert_false(cb.checked())
  assert_eq(
    @native-macos.click_button_in_window(
      "MoonUI 原生 脚手架勾选", cx, cy,
    ),
    0,
  )
  assert_true(app.step())
  assert_true(cb.checked())
  // 再点一下：翻回去——两次都是真点击，不是"点一下就勾上"
  assert_eq(
    @native-macos.click_button_in_window(
      "MoonUI 原生 脚手架勾选", cx, cy,
    ),
    0,
  )
  assert_true(app.step())
  assert_false(cb.checked())
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T103③ 打字：makeFirstResponder + 共享 field editor，文本系统真改内容
/// （controlTextDidChange: 路由回流成 Input），与真人打字同一条路。
test "原生后端：打字进输入框，文本读回与 Input 事件同账（T103）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 脚手架打字",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let input = @moonui.Widget::text_input(b, "预置")
  let btn = @moonui.Widget::button(b, "不是输入框")
  let texts : Array[String] = []
  let _ = input.on_any(fn(ev) {
    match ev {
      @moonui.Input(_, t) => texts.push(t)
      _ => ()
    }
  })
  // 两个控件一开始就同列：set_content 换树会把旧树整棵关闭（含 input），
  // 后挂回去报"已被其他容器持有"（真跑咬出）。
  win.set_content(@moonui.Widget::column(b, 12.0, [input, btn]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (cx, cy) = scaffold_center(input.frame(), dpi)
  assert_eq(
    @native-macos.type_text_in_window(
      "MoonUI 原生 脚手架打字", cx, cy, "世界",
    ),
    0,
  )
  assert_true(app.step())
  assert_eq(input.text(), "预置世界")
  assert_eq(texts, ["预置世界"])
  // 负控制：打字目标不是输入框时 -4，文案一字不动。判据直接量两本账（文本 +
  // Input 流水），不拿 `step()` 的返回值当"没事件"的代理——真窗口随时可能
  // 因为光标划过而冒一条 `MouseMove`，拿 `step()` 反而不稳（2026-11-03 实测）。
  let (bx, by) = scaffold_center(btn.frame(), dpi)
  assert_eq(
    @native-macos.type_text_in_window(
      "MoonUI 原生 脚手架打字", bx, by, "x",
    ),
    -4,
  )
  scaffold_drain(app)
  assert_eq(input.text(), "预置世界")
  assert_eq(texts, ["预置世界"])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T103④ 改焦点：回读判据 + send_key 的归属跟着焦点走——归属靠焦点而不是
/// 坐标（adapter.h 键盘段注），焦点在谁身上、键就报给谁。
test "原生后端：改焦点真落，send_key 归属跟随（T103）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 脚手架焦点",
    @moonui.LogicalSize(300.0, 220.0),
  )
  let first = @moonui.Widget::text_input(b, "")
  let second = @moonui.Widget::text_input(b, "")
  win.set_content(@moonui.Widget::column(b, 12.0, [first, second]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let title = "MoonUI 原生 脚手架焦点"
  let (sx, sy) = scaffold_center(second.frame(), dpi)
  assert_eq(@native-macos.focus_widget_in_window(title, sx, sy), 0)
  let seen : Array[@moonui.Event] = []
  let _ = app.on_event(second.target(), fn(ev) { seen.push(ev) })
  let _ = app.on_event(first.target(), fn(ev) { seen.push(ev) })
  // 焦点搬家的回流先排空，否则两条键事件被挤到 step 配额之后
  scaffold_drain(app)
  seen.clear()
  assert_eq(@native-macos.send_key_in_window(title, "s", 0, true), 0)
  assert_eq(@native-macos.send_key_in_window(title, "s", 0, false), 0)
  // step 一圈一条，但激活回流（Focus/Blur）会异步插进队列，固定走两圈会被
  // 它吃掉一圈、up 留在队列里（真跑咬出）——排空再断言。
  scaffold_drain(app)
  // down + up 都归第二个输入框（归属靠焦点）
  assert_eq(scaffold_key_log(seen), ["down:s", "up:s"])
  // 换焦点：同样的键现在归第一个
  let (fx, fy) = scaffold_center(first.frame(), dpi)
  assert_eq(@native-macos.focus_widget_in_window(title, fx, fy), 0)
  assert_eq(@native-macos.send_key_in_window(title, "s", 0, true), 0)
  assert_true(app.step())
  assert_eq(scaffold_key_log(seen), ["down:s", "up:s", "down:s"])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T103⑤ 键注入基础 + `T96③` 的 KeyUp 半颗：普通键 down/up 两条都到
/// （吞键登记只在被吞/被认领时挂上，普通键的抬起照报）；修饰键位经
/// NSEvent 旗标进 Core 的 KeyPress（ctrl+s 不被任何菜单认领，照报）。
test "原生后端：send_key 真跑 down/up 与修饰键位（T103）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 脚手架键",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let input = @moonui.Widget::text_input(b, "")
  let seen : Array[@moonui.Event] = []
  let _ = app.on_event(input.target(), fn(ev) { seen.push(ev) })
  win.set_content(@moonui.Widget::column(b, 12.0, [input]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (cx, cy) = scaffold_center(input.frame(), dpi)
  let title = "MoonUI 原生 脚手架键"
  assert_eq(@native-macos.focus_widget_in_window(title, cx, cy), 0)
  // 焦点回流先排空（step 一圈一条，见 scaffold_drain）
  scaffold_drain(app)
  seen.clear()
  assert_eq(@native-macos.send_key_in_window(title, "s", 0, true), 0)
  assert_eq(@native-macos.send_key_in_window(title, "s", 0, false), 0)
  // 一圈一条 + 激活回流会插队：排空再断言（见 scaffold_drain）
  scaffold_drain(app)
  assert_eq(scaffold_key_log(seen), ["down:s", "up:s"])
  // 修饰键位：ctrl+s（bit0）→ KeyPress.ctrl；菜单没装，无人认领照报
  assert_eq(@native-macos.send_key_in_window(title, "s", 1, true), 0)
  assert_true(app.step())
  let mut ctrl_seen = false
  for ev in seen {
    match ev {
      @moonui.KeyDown(_, kp) => if kp.key == "s" && kp.ctrl { ctrl_seen = true }
      _ => ()
    }
  }
  assert_true(ctrl_seen)
  // 符号键进词表（T368）：`=`/`-` 给字符本身，Shift 烘进字符（Shift+= 读 `+`）
  seen.clear()
  assert_eq(@native-macos.send_key_in_window(title, "=", 0, true), 0)
  assert_eq(@native-macos.send_key_in_window(title, "-", 0, true), 0)
  assert_eq(@native-macos.send_key_in_window(title, "+", 4, true), 0)
  assert_eq(@native-macos.send_key_in_window(title, "_", 4, true), 0)
  scaffold_drain(app)
  assert_eq(scaffold_key_log(seen), ["down:=", "down:-", "down:+", "down:_"])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T96①` 写回的 ⌘Q 判据 + `T96③` 的吞键半颗：主菜单认领的组合**只响一次
/// 且是 MenuSelect**——KeyDown 不产（监听把认领的组合放给 AppKit 菜单），
/// 配对的 KeyUp 也不漏（吞键登记到达即清）；抬起之后再发一颗无关的键，
/// 照报——吞键登记没有残留。
test "原生后端：⌘Q 被菜单认领只响一次且是 MenuSelect，KeyUp 不漏（T96①/③）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  app.set_menubar(menu_fixture())
  let win = app.create_window(
    "MoonUI 原生 脚手架认领",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let input = @moonui.Widget::text_input(b, "")
  let seen : Array[@moonui.Event] = []
  let quit = @moonui.EventTarget::{ id: 0, generation: 0, }
  let _ = app.on_event(quit, fn(ev) { seen.push(ev) })
  let _ = app.on_event(input.target(), fn(ev) { seen.push(ev) })
  win.set_content(@moonui.Widget::column(b, 12.0, [input]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (cx, cy) = scaffold_center(input.frame(), dpi)
  let title = "MoonUI 原生 脚手架认领"
  assert_eq(@native-macos.focus_widget_in_window(title, cx, cy), 0)
  let _ = app.step()
  // focus_in_window 的 makeFirstResponder 会回流一条 Focus（归输入框订阅），
  // 排掉再谈认领——这条只量 ⌘Q 的路由。
  seen.clear()
  // ⌘Q 按下：菜单认领 → 不产 KeyDown，MenuSelect 那条路走
  assert_eq(@native-macos.send_key_in_window(title, "q", 8, true), 0)
  assert_true(app.step())
  assert_eq(seen, [@moonui.MenuSelect(quit)])
  // `T96③`：认领的 KeyDown 登记了吞键，配对 KeyUp 到达即吞——没有半颗
  assert_eq(@native-macos.send_key_in_window(title, "q", 8, false), 0)
  scaffold_drain(app)
  assert_eq(seen, [@moonui.MenuSelect(quit)])
  // 登记已清：下一颗无关的键照报（吞键状态机不残留）
  assert_eq(@native-macos.send_key_in_window(title, "s", 0, true), 0)
  scaffold_drain(app)
  assert_eq(scaffold_key_log(seen), ["down:s"])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// Shift+Tab 的回退 + `T96③`：监听拦下、焦点按 Core 声明的链退一步、
/// 两条（down/up）都吞——链上没有键事件漏出去，焦点真挪了（下一颗键
/// 归退到的那个控件）。
test "原生后端：Shift+Tab 回退焦点且 down/up 都吞（T66/T96③）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 脚手架Tab",
    @moonui.LogicalSize(300.0, 220.0),
  )
  let first = @moonui.Widget::text_input(b, "")
  let second = @moonui.Widget::text_input(b, "")
  win.set_content(@moonui.Widget::column(b, 12.0, [first, second]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let title = "MoonUI 原生 脚手架Tab"
  let (sx, sy) = scaffold_center(second.frame(), dpi)
  assert_eq(@native-macos.focus_widget_in_window(title, sx, sy), 0)
  let seen : Array[@moonui.Event] = []
  let _ = app.on_event(second.target(), fn(ev) { seen.push(ev) })
  let _ = app.on_event(first.target(), fn(ev) { seen.push(ev) })
  // focus_widget_in_window 的 makeFirstResponder 回流 Focus（可能还带一条
  // Blur），排空再谈吞键——这条只量 Shift+Tab 的吞与退。
  scaffold_drain(app)
  seen.clear()
  // Shift+Tab（mods bit2）：拦下退一步，down 吞掉
  assert_eq(@native-macos.send_key_in_window(title, "Tab", 4, true), 0)
  // 配对的 KeyUp 同样吞（`T96③`）
  assert_eq(@native-macos.send_key_in_window(title, "Tab", 4, false), 0)
  // down/up 都被吞，流水干干净净（makeKeyWindow 可能带回 Focus，排空后按键
  // 事件流水判，不赌 step 返回值）
  scaffold_drain(app)
  assert_eq(scaffold_key_log(seen), [])
  // 焦点退到了第一个：下一颗键归它，键事件流水干干净净
  assert_eq(@native-macos.send_key_in_window(title, "s", 0, true), 0)
  scaffold_drain(app)
  assert_eq(scaffold_key_log(seen), ["down:s"])
  let mut on_first = false
  for ev in seen {
    match ev {
      @moonui.KeyDown(t, _) => if t == first.target() { on_first = true }
      _ => ()
    }
  }
  assert_true(on_first)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// 窗口态的轮询读回（`T91②`）：miniaturize/zoom 都是 AppKit 的动画，读回要
/// 泵到真钟上翻过去为止；超时返回 false，断言红在判据上而不是挂住整轮。
fn wait_window_state(
  b : @native-common.NativeBackend,
  app : @moonui.App[@native-common.NativeBackend],
  h : @moonui.NativeHandle,
  want_min : Bool,
  want_max : Bool,
) -> Bool raise @moonui.UiError {
  // `T221`：已耗时口径，理由见本文件 settle_t0 那段注（超时阈值 2000 不动）。
  let state_t0 = @native-common.native_time_ms()
  let mut ok = false
  while !ok {
    let s = @moonui.Backend::window_state(b, h)
    if s.minimized == want_min && s.maximized == want_max {
      ok = true
    } else if @native-common.native_time_ms() - state_t0 >= 2000 {
      break
    } else {
      let _ = app.step()
    }
  }
  ok
}

///|
/// `T91②` mac 半：miniaturize/zoom 真按与读回。两条 setter 是开关型动作
/// （`miniaturize:` / `zoom:`），判据钉三件事：按下之后原生态真的翻过去、
/// 再按回来又翻回来（含尺寸真的变/回来，不是只翻标志位）、重发同一条意图
/// 不抖（adapter.h 的"只在差异上动"）。
test "原生后端：miniaturize/zoom 真按与读回（T91②）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 窗口态",
    @moonui.LogicalSize(260.0, 180.0),
  )
  win.show()
  let _ = app.step()
  let h = win.handle()
  let s0 = @moonui.Backend::window_state(b, h)
  assert_false(s0.minimized)
  assert_false(s0.maximized)
  // 最小化：真 miniaturize:，读回 bit0
  @moonui.Backend::set_window_minimized(b, h, true)
  assert_true(wait_window_state(b, app, h, true, false))
  // 已最小化时重发同一条意图：AppKit 侧不抖，读回不变
  @moonui.Backend::set_window_minimized(b, h, true)
  let _ = app.step()
  assert_true(@moonui.Backend::window_state(b, h).minimized)
  // 恢复：真 deminiaturize:，bit0 落回
  @moonui.Backend::set_window_minimized(b, h, false)
  assert_true(wait_window_state(b, app, h, false, false))
  // 最大化：真 zoom:，bit1 亮起，而且窗口真的变大了（不是只翻标志位）
  let before = @moonui.Backend::window_size(b, h)
  @moonui.Backend::set_window_maximized(b, h, true)
  assert_true(wait_window_state(b, app, h, false, true))
  let zoomed = @moonui.Backend::window_size(b, h)
  assert_true(zoomed.width > before.width)
  // 已最大化时重发同一条：尺寸一动不动（"只在差异上动"）
  @moonui.Backend::set_window_maximized(b, h, true)
  let _ = app.step()
  assert_eq(@moonui.Backend::window_size(b, h).width, zoomed.width)
  // 取消最大化：再按一次 zoom:，尺寸落回原档
  @moonui.Backend::set_window_maximized(b, h, false)
  assert_true(wait_window_state(b, app, h, false, false))
  assert_true(close_to(@moonui.Backend::window_size(b, h).width, before.width))
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T91⑤` mac 半：NSImageView 真显真图。三层判据——装源之前探针说没有图；
/// 装上 1024×1024 的 PNG 之后探针读回的像素就是文件里那两格；`fittingSize`
/// （走 `widget_minimum_size`）与图像尺寸对账，坏路径按 §33 报错。
/// 探针读的是 `NSImageView.image` 的各 rep，不是本文件记的路径——装是装上了
/// 但没有解码成位图的那种假绿在这里红。
test "原生后端：NSImageView 真显真图，fittingSize 与布局对账（T91⑤）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 图像",
    @moonui.LogicalSize(320.0, 240.0),
  )
  let img = @moonui.Widget::image(b)
  win.set_content(@moonui.Widget::column(b, 0.0, [img]))
  win.show()
  let _ = app.step()
  let h = match img.handle() {
    Some(h) => h
    None => abort("image 没有句柄")
  }
  let (has0, _, _) = @native-common.native_image_probe(h)
  assert_false(has0)
  // 真装一张图：路径通道（解码归平台）
  img.set_image_path("assets/logo/moonui.png")
  let (has, px_w, px_h) = @native-common.native_image_probe(h)
  assert_true(has)
  assert_eq(px_w, 1024)
  assert_eq(px_h, 1024)
  // fittingSize 与布局对账：固有尺寸 = 图像的点尺寸（空 NSImageView 的
  // fittingSize 是 0，这一档同时证明图真进去了）
  let min = @moonui.Backend::widget_intrinsic_size(b, h)
  assert_true(close_to(min.width, 1024.0))
  assert_true(close_to(min.height, 1024.0))
  // 整源替换：换成另一张同样尺寸的图，探针照旧（替换而不是叠加）
  img.set_image_path("assets/logo/luna.png")
  let (has2, w2, h2) = @native-common.native_image_probe(h)
  assert_true(has2)
  assert_eq(w2, 1024)
  assert_eq(h2, 1024)
  // 坏路径：-1 那一档，文案与 MockBackend 同形（§33 调用方错）
  let msg = try {
    img.set_image_path("no/such/image.png")
    "没有报错"
  } catch {
    @moonui.OperationFailed(m) => m
    _ => "别的错"
  }
  assert_eq(
    msg, "图像读不出来（路径不对或格式不受支持）：no/such/image.png",
  )
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T91⑥` mac 半：托盘真图标真菜单 + 通知的如实缺席。探针读的是原生对象
/// 自己的状态（状态项在不在、按钮上有图没图、菜单挂没挂、挂了几项），不是
/// 本文件记得的名单——`statusItemWithLength:` 或 `setMenu:` 哪一步整段删掉
/// 都会红在这里。通知这一档在 `moon test` 的裸二进制里按设计是 -3（UN 那半
/// 只对打进 bundle 的应用有连接，adapter.h 的返回码表），不是没实现。
test "原生后端：托盘真图标真菜单，通知在无 bundle 的进程里如实缺席（T91⑥）" {
  let b = open_backend_for_testing(200)
  b.init()
  let (item0, icon0, menu0, count0) = @native-common.native_tray_probe()
  assert_false(item0)
  assert_false(icon0)
  assert_false(menu0)
  assert_eq(count0, 0)
  // 图标沿 app icon 的 stem 约定（C 侧补 .png），真装到状态条按钮上
  b.set_tray_icon("assets/logo/moonui")
  let (item1, icon1, menu1, count1) = @native-common.native_tray_probe()
  assert_true(item1)
  assert_true(icon1)
  assert_false(menu1)
  assert_eq(count1, 0)
  // 菜单：与菜单栏/上下文菜单同一份打包底座，挂在状态项上
  b.set_tray_menu(
    @moonui.Menu("MoonUI", [
      Item(@moonui.MenuItem("显示")),
      Separator,
      Item(@moonui.MenuItem("退出")),
    ]),
  )
  let (item2, icon2, menu2, count2) = @native-common.native_tray_probe()
  assert_true(item2)
  assert_true(icon2)
  assert_true(menu2)
  assert_eq(count2, 3)
  // 坏图标：-1 那一档
  let imsg = try {
    b.set_tray_icon("no/such/tray")
    "没有报错"
  } catch {
    @moonui.OperationFailed(m) => m
    _ => "别的错"
  }
  assert_eq(
    imsg, "托盘图标文件读不出来（路径不对或格式不受支持）：no/such/tray",
  )
  // 通知：裸测试进程没有 bundle，UN 那半按设计报 -3（不是崩溃、不是假成功）
  let nmsg = try {
    b.notify("MoonUI 测试", "通知在 CLI 里按设计缺席")
    "没有报错"
  } catch {
    @moonui.OperationFailed(m) => m
    _ => "别的错"
  }
  assert_eq(
    nmsg, "系统通知在这个进程形态下不可用（无 bundle）",
  )
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T91①` mac 半：右键真窗 + 上下文菜单真弹 + 弹窗嵌套循环重入 + 编辑中的
/// 输入框照弹。三段判据都是原生给的：
/// ①右键走一对真 NSEvent 经 `sendEvent:`，进程级监听把它翻成
///   `MouseDown(target, Right, point)`，target 与坐标都按真命中和真换算对账；
/// ②菜单真弹（`popUpMenuPositioningItem:` 的追踪循环）且选中项走 item 自己的
///   target/action 回流（替按在追踪循环里点第 2 项）；
/// ③重入：第 ① 份菜单的回调里再弹第 ② 份——两层追踪循环套着也能弹、也能选；
/// ④编辑中的输入框：field editor 拿着焦点时命中反查仍落回文本框，菜单照弹。
test "原生后端：右键真窗 + 上下文菜单真弹、嵌套重入、编辑中的输入框照弹（T91①）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 上下文菜单"
  let win = app.create_window(title, @moonui.LogicalSize(340.0, 240.0))
  let label = @moonui.Widget::label(b, "右键这里")
  let input = @moonui.Widget::text_input(b, "")
  win.set_content(@moonui.Widget::column(b, 8.0, [label, input]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  // ① 右键真窗：一对真 NSEvent 进 sendEvent:，监听同步跑
  let seen : Array[@moonui.Event] = []
  let _ = label.on_any(fn(ev) { seen.push(ev) })
  let (lx, ly) = scaffold_center(label.frame(), dpi)
  assert_eq(@native-macos.right_click_in_window(title, lx, ly), 0)
  scaffold_drain(app)
  let mut right_at : @moonui.LogicalPoint? = None
  for ev in seen {
    match ev {
      @moonui.MouseDown(t, @moonui.Right, p, _) =>
        if t == label.target() {
          right_at = Some(p)
        }
      _ => ()
    }
  }
  let center = label.frame()
  match right_at {
    Some(p) => {
      // 坐标是监听按原生 locationInWindow 换算回来的（客户区左上原点、逻辑像素）
      assert_true(close_to(p.x, center.origin.x + center.size.width / 2.0))
      assert_true(close_to(p.y, center.origin.y + center.size.height / 2.0))
    }
    None => abort("右键没有回流成 MouseDown(Right)")
  }
  // 负控制：点在客户区外报 -3，不派发
  assert_eq(@native-macos.right_click_in_window(title, -5, -5), -3)
  // ② 菜单真弹：替按在追踪循环里选第 2 项（index 1）
  let first = @moonui.MenuItem("一")
  let second = @moonui.MenuItem("二")
  let bar = @moonui.MenuBar([@moonui.Menu("Menu", [Item(first), Item(second)])])
  let clicked : Array[Int32] = []
  assert_eq(@native-macos.auto_pick_context_menu(50, 1), 0)
  @native-common.native_show_context_menu(bar, fn(id) { clicked.push(id) })
  assert_eq(clicked, [second.id])
  // ③ 重入：回调跑在外层菜单的追踪循环里，此时照样能回调后端（读窗口态）
  //    ——嵌套循环没有把 UI 线程锁死。另有一条本机事实记在这里：追踪期间再
  //    弹第二份菜单弹不起来（`popUpMenuPositioningItem:` 立即返回、不产回调），
  //    AppKit 一次只允许一份菜单在追踪。所以"嵌套重入"在这一层是"回调里能
  //    重入后端"，不是"叠两层菜单"；第一层收干净之后重新弹要正常。
  let inner_first = @moonui.MenuItem("内一")
  let inner_bar = @moonui.MenuBar([@moonui.Menu("Inner", [Item(inner_first)])])
  let log : Array[Int32] = []
  let reenter_ok : Array[Bool] = []
  let inner_seen : Array[Int32] = []
  assert_eq(@native-macos.auto_pick_context_menu(30, 0), 0)
  @native-common.native_show_context_menu(bar, fn(id) {
    log.push(id)
    let st = Some(@moonui.Backend::window_state(b, win.handle())) catch {
      _ => None
    }
    match st {
      Some(s) => reenter_ok.push(!s.minimized && !s.maximized)
      None => reenter_ok.push(false)
    }
    let _ = @native-macos.auto_pick_context_menu(30, 0)
    @native-common.native_show_context_menu(inner_bar, fn(inner_id) {
      inner_seen.push(inner_id)
    }) catch {
      _ => ()
    }
  })
  assert_eq(log, [first.id])
  assert_eq(reenter_ok, [true])
  assert_eq(inner_seen, [])
  // 追踪收干净之后重新弹要正常（没有残留的追踪状态）
  let again : Array[Int32] = []
  assert_eq(@native-macos.auto_pick_context_menu(30, 0), 0)
  @native-common.native_show_context_menu(inner_bar, fn(id) { again.push(id) })
  assert_eq(again, [inner_first.id])
  // ④ 编辑中的输入框：先让它进编辑态（field editor 拿焦点、真打一行字），
  //    命中反查要穿过 field editor 落回我们的文本框（和改焦点那条同一把尺），
  //    菜单照弹、回调照走。这里不投真右键：NSTextView 默认的 rightMouseDown:
  //    会先弹它自己的系统菜单（一层同步循环），自动化按不掉——那条边界记在
  //    adapter.h 与 TODO（`T91①` 尾）。
  let (ix, iy) = scaffold_center(input.frame(), dpi)
  assert_eq(@native-macos.focus_widget_in_window(title, ix, iy), 0)
  assert_eq(@native-macos.type_text_in_window(title, ix, iy, "编辑中"), 0)
  scaffold_drain(app)
  assert_eq(@native-macos.focus_widget_in_window(title, ix, iy), 0)
  let editing_clicked : Array[Int32] = []
  assert_eq(@native-macos.auto_pick_context_menu(50, 0), 0)
  @native-common.native_show_context_menu(bar, fn(id) {
    editing_clicked.push(id)
  })
  assert_eq(editing_clicked, [first.id])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T91③` mac 半：文件拖入的三件真事。
/// ①接受门与登记：窗口建出来时后端就惰性装上了监听（`drag_installed`），
///   contentView 也登记了 file URL 这一档拖入类型；替投在没监听时被拒、
///   装上后真接。
/// ②往返回路：替投用**真 NSPasteboard** 写 file URL，走 destination 自己那条
///   "读 pasteboard → UTF-8 → i32 打包"的路，后端再把它翻成 `FileDrop` 事件
///   推给 Core——路径原样两条回来（含中文与空格），target 是这只窗口。
/// ③field editor 边界：编辑中的文本框上方命中的是 NSTextView（它自己就是
///   destination，拖拽在这一层停住），非文本控件则递退到窗口那一层。
test "原生后端：文件拖入真收到、路径往返、field editor 边界（T91③）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 拖入"
  let win = app.create_window(title, @moonui.LogicalSize(340.0, 240.0))
  let label = @moonui.Widget::label(b, "拖到这里")
  let input = @moonui.Widget::text_input(b, "")
  win.set_content(@moonui.Widget::column(b, 8.0, [label, input]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  // ① 监听与类型登记：建窗口时就都做了（后端惰性装的第一条窗口）
  let (installed0, registered0, taken0) = @native-macos.file_drop_probe(title)
  assert_true(installed0)
  assert_true(registered0)
  assert_false(taken0)
  // 负控制：窗口不存在时替投报 -2，不产事件
  assert_eq(
    @native-macos.simulate_file_drop("MoonUI 原生 没有这只窗", [
      "/tmp/a.txt",
    ]),
    -2,
  )
  // ② 真投两条（含中文与空格）：真 pasteboard → 打包 → unpack → FileDrop 事件
  let events : Array[@moonui.Event] = []
  let _ = app.on_event(win.target(), fn(ev) { events.push(ev) })
  assert_eq(
    @native-macos.simulate_file_drop(title, [
      "/tmp/一.txt", "/tmp/二 空格.txt",
    ]),
    0,
  )
  scaffold_drain(app)
  let mut dropped : Array[String]? = None
  for ev in events {
    match ev {
      @moonui.FileDrop(t, paths) =>
        if t == win.target() {
          dropped = Some(paths)
        }
      _ => ()
    }
  }
  assert_eq(dropped, Some(["/tmp/一.txt", "/tmp/二 空格.txt"]))
  let (_, _, taken2) = @native-macos.file_drop_probe(title)
  assert_true(taken2)
  // ③ field editor 边界：编辑中的文本框上方由 NSTextView 自己接
  let (ix, iy) = scaffold_center(input.frame(), dpi)
  assert_eq(@native-macos.focus_widget_in_window(title, ix, iy), 0)
  assert_eq(@native-macos.type_text_in_window(title, ix, iy, "编辑中"), 0)
  scaffold_drain(app)
  assert_eq(@native-macos.drag_hit_probe(title, ix, iy), 1)
  let (lx, ly) = scaffold_center(label.frame(), dpi)
  assert_eq(@native-macos.drag_hit_probe(title, lx, ly), 0)
  // 负控制：窗口外报 -3
  assert_eq(@native-macos.drag_hit_probe(title, -5, -5), -3)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T90④` mac 半：输入法组合相位真跑——单行与多行两侧同一条链。
///
/// 判据全部落在"Core 收到什么"上，替投的是输入法真正调的那两条
/// NSTextInputClient 方法（`setMarkedText:` / `insertText:`），不是把回调再调一遍：
/// ①单行：组合串逐步变（ni → nihao），每步一条 compose（同串的两轮通知只发
///   一次，不回声）；上屏"你好"收 end，全文随既有 Input 通道回 Core；
/// ②多行（`T90④` 补的那一半）：同一套，kind 10 的 NSTextView 走
///   `moonui_native_ime_editor_of` 的另一支；
/// ③取消：组合中上屏空串 = 撤掉标记串，相位只收 end、文本不留痕；
/// ④替投真按命中走：label 上报 -4（不是文本控件），没有这只窗报 -2。
test "原生后端：单行与多行的输入法组合相位都真跑（T90④）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 组合"
  let win = app.create_window(title, @moonui.LogicalSize(360.0, 320.0))
  let label = @moonui.Widget::label(b, "不是文本控件")
  let input = @moonui.Widget::text_input(b, "")
  let ml = @moonui.Widget::multiline(b, "")
  let _ = ml.height(80.0)
  win.set_content(@moonui.Widget::column(b, 8.0, [label, input, ml]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (ix, iy) = scaffold_center(input.frame(), dpi)
  let (mx, my) = scaffold_center(ml.frame(), dpi)
  let (lx, ly) = scaffold_center(label.frame(), dpi)
  let seq : Array[String] = []
  let _ = input.on(
    fn(ev) {
      ev is @moonui.ImeStart(_) ||
      ev is @moonui.ImeCompose(_, _) ||
      ev is @moonui.ImeEnd(_)
    },
    fn(ev) {
      match ev {
        @moonui.ImeStart(_) => seq.push("start")
        @moonui.ImeCompose(_, s) => seq.push("compose:" + s)
        @moonui.ImeEnd(_) => seq.push("end")
        _ => ()
      }
    },
  )
  let ml_seq : Array[String] = []
  let _ = ml.on(
    fn(ev) {
      ev is @moonui.ImeStart(_) ||
      ev is @moonui.ImeCompose(_, _) ||
      ev is @moonui.ImeEnd(_)
    },
    fn(ev) {
      match ev {
        @moonui.ImeStart(_) => ml_seq.push("start")
        @moonui.ImeCompose(_, s) => ml_seq.push("compose:" + s)
        @moonui.ImeEnd(_) => ml_seq.push("end")
        _ => ()
      }
    },
  )
  // ④ 先打两条负控制：替投按坐标命中走，不是"不看坐标直接调"
  assert_eq(
    @native-macos.ime_compose_in_window(
      "MoonUI 原生 没有这只窗", ix, iy, "x",
    ),
    -2,
  )
  assert_eq(@native-macos.ime_compose_in_window(title, lx, ly, "x"), -4)
  assert_eq(seq, [])
  // ① 单行：两次组合（串加深）+ 上屏
  assert_eq(@native-macos.ime_compose_in_window(title, ix, iy, "ni"), 0)
  scaffold_drain(app)
  assert_eq(seq, ["start", "compose:ni"])
  assert_eq(@native-macos.ime_compose_in_window(title, ix, iy, "nihao"), 0)
  scaffold_drain(app)
  assert_eq(seq, ["start", "compose:ni", "compose:nihao"])
  assert_eq(@native-macos.ime_commit_in_window(title, ix, iy, "你好"), 0)
  scaffold_drain(app)
  assert_eq(seq, ["start", "compose:ni", "compose:nihao", "end"])
  // ② 多行：同一套（相位认的是多行的 NSTextView）
  assert_eq(@native-macos.ime_compose_in_window(title, mx, my, "zhong"), 0)
  scaffold_drain(app)
  assert_eq(ml_seq, ["start", "compose:zhong"])
  assert_eq(@native-macos.ime_commit_in_window(title, mx, my, "中"), 0)
  scaffold_drain(app)
  assert_eq(ml_seq, ["start", "compose:zhong", "end"])
  assert_eq(ml.text(), "中")
  // ③ 取消：组合中上屏空串 = 撤掉标记串，相位只收 end、文本不留痕
  assert_eq(@native-macos.ime_compose_in_window(title, mx, my, "quxiao"), 0)
  scaffold_drain(app)
  assert_eq(ml.text(), "中quxiao")
  assert_eq(@native-macos.ime_commit_in_window(title, mx, my, ""), 0)
  scaffold_drain(app)
  assert_eq(ml_seq, [
    "start", "compose:zhong", "end", "start", "compose:quxiao", "end",
  ])
  assert_eq(ml.text(), "中")
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T90⑤` mac 半：组合中程序化改文本不打断组合，上屏后文本照常回声到 Core。
///
/// `T90④` 把相位链修通之后，这条原本"真窗欠手工一次"的判据可以自动化：替投
/// 输入法真正调的那两条方法，中间插一次产品侧的 `Widget::set_text`。
/// ①组合中改文本：原生那侧直接 `setString:` 会把标记区间一起清掉（输入法脚下
///   的文本被整段换走），表现成 Core 收到一条 end、组合串凭空消失——现在先取
///   标记串、写正文、再原样标回去，相位一条都不多发，文本是新正文 + 组合串；
/// ②组合没断：紧接着再组合一次，相位只多一条"进行"，没有 start/end 插队；
/// ③上屏：收 end、全文随既有 `Input` 通道回 Core（回声），组合串不残留；
/// ④多行（kind 10）同一套，多测一次"组合中连着改两次文本"；
/// ⑤负控制：不在组合中改文本不发任何相位，文本就是赋进去的值。
test "原生后端：组合中 set_text 保留组合、上屏回声（T90⑤）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 组合改文本"
  let win = app.create_window(title, @moonui.LogicalSize(360.0, 320.0))
  let input = @moonui.Widget::text_input(b, "")
  let ml = @moonui.Widget::multiline(b, "")
  let _ = ml.height(80.0)
  win.set_content(@moonui.Widget::column(b, 8.0, [input, ml]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (ix, iy) = scaffold_center(input.frame(), dpi)
  let (mx, my) = scaffold_center(ml.frame(), dpi)
  let seq : Array[String] = []
  let inputs : Array[String] = []
  let _ = input.on(
    fn(ev) {
      ev is @moonui.ImeStart(_) ||
      ev is @moonui.ImeCompose(_, _) ||
      ev is @moonui.ImeEnd(_) ||
      ev is @moonui.Input(_, _)
    },
    fn(ev) {
      match ev {
        @moonui.ImeStart(_) => seq.push("start")
        @moonui.ImeCompose(_, s) => seq.push("compose:" + s)
        @moonui.ImeEnd(_) => seq.push("end")
        @moonui.Input(_, s) => inputs.push(s)
        _ => ()
      }
    },
  )
  let ml_seq : Array[String] = []
  let _ = ml.on(
    fn(ev) {
      ev is @moonui.ImeStart(_) ||
      ev is @moonui.ImeCompose(_, _) ||
      ev is @moonui.ImeEnd(_)
    },
    fn(ev) {
      match ev {
        @moonui.ImeStart(_) => ml_seq.push("start")
        @moonui.ImeCompose(_, s) => ml_seq.push("compose:" + s)
        @moonui.ImeEnd(_) => ml_seq.push("end")
        _ => ()
      }
    },
  )
  // ① 单行：组合中改文本，组合串留在文末，相位不许多出 end
  assert_eq(@native-macos.ime_compose_in_window(title, ix, iy, "ni"), 0)
  scaffold_drain(app)
  assert_eq(seq, ["start", "compose:ni"])
  input.set_text("abc")
  scaffold_drain(app)
  assert_eq(seq, ["start", "compose:ni"])
  assert_eq(input.text(), "abcni")
  // ② 组合没断：再组合一次只多一条"进行"
  assert_eq(@native-macos.ime_compose_in_window(title, ix, iy, "nihao"), 0)
  scaffold_drain(app)
  assert_eq(seq, ["start", "compose:ni", "compose:nihao"])
  // ③ 上屏：end + 文本回声（Input 事件带全文），组合串不残留
  assert_eq(@native-macos.ime_commit_in_window(title, ix, iy, "你好"), 0)
  scaffold_drain(app)
  assert_eq(seq, ["start", "compose:ni", "compose:nihao", "end"])
  assert_eq(input.text(), "你好")
  assert_eq(inputs[inputs.length() - 1], "你好")
  // ④ 多行：同一套，组合中连改两次文本
  assert_eq(@native-macos.ime_compose_in_window(title, mx, my, "zhong"), 0)
  scaffold_drain(app)
  assert_eq(ml_seq, ["start", "compose:zhong"])
  ml.set_text("xyz")
  scaffold_drain(app)
  assert_eq(ml_seq, ["start", "compose:zhong"])
  assert_eq(ml.text(), "xyzzhong")
  ml.set_text("xyz2")
  scaffold_drain(app)
  assert_eq(ml_seq, ["start", "compose:zhong"])
  assert_eq(ml.text(), "xyz2zhong")
  // 组合还在：再组合只多一条"进行"
  assert_eq(@native-macos.ime_compose_in_window(title, mx, my, "zhongyao"), 0)
  scaffold_drain(app)
  assert_eq(ml_seq, ["start", "compose:zhong", "compose:zhongyao"])
  assert_eq(@native-macos.ime_commit_in_window(title, mx, my, "中"), 0)
  scaffold_drain(app)
  assert_eq(ml_seq, ["start", "compose:zhong", "compose:zhongyao", "end"])
  assert_eq(ml.text(), "xyz2中")
  // ⑤ 负控制：不在组合中改文本，相位一条都不多发，文本就是赋的值
  let before = seq.length()
  ml.set_text("普通赋值")
  scaffold_drain(app)
  assert_eq(ml_seq.length(), 4)
  assert_eq(seq.length(), before)
  assert_eq(ml.text(), "普通赋值")
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T91⑥` 的"点一下"半：真弹窗（`performClick:` + 追踪循环）在并行测试里会挂死
/// （`T105` 查并行时实测，那半退回人手一次），这里固化为**选中派发**——
/// `performActionForItemAtIndex:` 走 item 自己的 target/action，与用户点中这一项
/// 同一条路，考察的仍是"点了之后 Core 收到什么"。
/// ①没装状态项时 -1；②选中普通项：菜单回调真跑，参数是被选中的那一项；
/// ③选中勾选项：Core 的菜单语义照走（checked 翻转），证明落的是 `bar.click` 那条；
/// ④越界 -2，且一条回调都不多。
test "原生后端：托盘菜单选中派发，回流走 Core 的菜单语义（T91⑥）" {
  let b = open_backend_for_testing(200)
  b.init()
  // ① 没有状态项：-1（不是崩溃、不是假成功）
  assert_eq(@native-macos.click_tray_item(0), -1)
  b.set_tray_icon("assets/logo/moonui")
  let hits : Array[String] = []
  let show_item = @moonui.MenuItem("显示")
  let _ = show_item.on(fn(_it) { hits.push("显示") })
  let pin_item = @moonui.MenuItem::checkbox("钉住")
  let _ = pin_item.on(fn(_it) { hits.push("钉住") })
  b.set_tray_menu(
    @moonui.Menu("MoonUI", [
      Item(show_item),
      Separator,
      Item(pin_item),
      Item(@moonui.MenuItem("退出")),
    ]),
  )
  // ② 选中第 0 项：派发当场到 item 的 target/action
  assert_eq(@native-macos.click_tray_item(0), 0)
  assert_eq(hits, ["显示"])
  // ③ 点勾选项（下标 2，1 是分隔符）：勾选态翻转，说明走的是 Core 的菜单语义
  assert_false(pin_item.is_checked())
  assert_eq(@native-macos.click_tray_item(2), 0)
  assert_eq(hits, ["显示", "钉住"])
  assert_true(pin_item.is_checked())
  // ④ 越界：-2，一条回调都不多
  assert_eq(@native-macos.click_tray_item(9), -2)
  assert_eq(hits, ["显示", "钉住"])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// 手势流水：只留 `Gesture` 的载荷，压成数组——手势路断言只量"哪一种手势、
/// 带什么量、什么相位"，target 另看（同一个数组里窗口与控件两条订阅混着收）。
fn scaffold_gesture_log(
  events : Array[@moonui.Event],
) -> Array[@moonui.Gesture] {
  let out : Array[@moonui.Gesture] = []
  for ev in events {
    match ev {
      @moonui.Gesture(_, g) => out.push(g)
      _ => ()
    }
  }
  out
}

///|
/// `T100` mac 半：触控板手势从原生侧真到达 Core。
/// ①捏合三步（began / changed / ended）：`Event::Gesture(target,
///   Gesture::Magnify(d, phase))`，`d` 是相对增量、**原样**到达（0.02 那一档
///   不许被归整成 0——C 侧是定点百万分之一，除回来还是同一个数）；
/// ②旋转：脚手架按 `NSEvent.rotation` 的单位收**角度**，C 里那个与产品路径
///   共用的 `moonui_native_rad_of_deg` 换成弧度后到达 Core——这条钉的是
///   "角度换弧度只做一次、方向不反"，把换算写反或写漏都红在这里；
/// ③双指滑动四向各一条，相位恒 changed、价量恒 0（离散事件没有中间态）；
/// ④归属：落在控件上报控件，落在窗口空白处报**窗口自己**（与滚轮同一条口径）；
/// ⑤负控制：点在客户区外 -3、窗口不存在 -2，一条事件都不多。
test "原生后端：触控板手势真到达 Core，三种手势各自的量与归属（T100）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 手势"
  let win = app.create_window(title, @moonui.LogicalSize(360.0, 260.0))
  let label = @moonui.Widget::label(b, "捏我")
  win.set_content(@moonui.Widget::column(b, 8.0, [label]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  // 两条订阅合成一个流水：控件那半验归属、窗口那半验空白处落到窗口自己。
  let events : Array[@moonui.Event] = []
  let _ = app.on_event(label.target(), fn(ev) { events.push(ev) })
  let _ = app.on_event(win.target(), fn(ev) { events.push(ev) })
  let (cx, cy) = scaffold_center(label.frame(), dpi)
  // ① 捏合三步：增量与相位都原样到达
  assert_eq(@native-macos.magnify_in_window(title, cx, cy, 0.02, 0), 0)
  assert_eq(@native-macos.magnify_in_window(title, cx, cy, 0.05, 1), 0)
  assert_eq(@native-macos.magnify_in_window(title, cx, cy, 0.0, 2), 0)
  scaffold_drain(app)
  assert_eq(scaffold_gesture_log(events), [
    @moonui.Gesture::Magnify(0.02, @moonui.GesturePhase::Began),
    @moonui.Gesture::Magnify(0.05, @moonui.GesturePhase::Changed),
    @moonui.Gesture::Magnify(0.0, @moonui.GesturePhase::Ended),
  ])
  // 归属：三条都落在 label 上（不是窗口），target 逐条对得上
  for ev in events {
    match ev {
      @moonui.Gesture(t, _) => assert_eq(t, label.target())
      _ => ()
    }
  }
  // ② 旋转：脚手架收的是角度（与 NSEvent.rotation 同一个单位），C 里那个与
  //    产品路径共用的换算把 90° 换成 1.570796 弧度、-45° 换成 -0.785398
  //    （逆时针为正，所以逆时针转回来是负号）
  events.clear()
  assert_eq(@native-macos.rotate_in_window(title, cx, cy, 90.0, 1), 0)
  assert_eq(@native-macos.rotate_in_window(title, cx, cy, -45.0, 1), 0)
  scaffold_drain(app)
  assert_eq(scaffold_gesture_log(events), [
    @moonui.Gesture::Rotate(1.570796, @moonui.GesturePhase::Changed),
    @moonui.Gesture::Rotate(-0.785398, @moonui.GesturePhase::Changed),
  ])
  // ③ 双指滑动四向：左 / 右 / 上 / 下各一条（编码 0/1/2/3）
  events.clear()
  assert_eq(@native-macos.swipe_in_window(title, cx, cy, 0), 0)
  assert_eq(@native-macos.swipe_in_window(title, cx, cy, 1), 0)
  assert_eq(@native-macos.swipe_in_window(title, cx, cy, 2), 0)
  assert_eq(@native-macos.swipe_in_window(title, cx, cy, 3), 0)
  scaffold_drain(app)
  assert_eq(scaffold_gesture_log(events), [
    @moonui.Gesture::Swipe(@moonui.SwipeDirection::Left),
    @moonui.Gesture::Swipe(@moonui.SwipeDirection::Right),
    @moonui.Gesture::Swipe(@moonui.SwipeDirection::Up),
    @moonui.Gesture::Swipe(@moonui.SwipeDirection::Down),
  ])
  // ④ 空白处：报窗口自己（自绘半按 ptr 反查窗口，报控件它会整条丢）
  events.clear()
  let empty_x = scaffold_px(180.0, dpi)
  let empty_y = scaffold_px(240.0, dpi)
  assert_eq(@native-macos.magnify_in_window(title, empty_x, empty_y, 0.1, 1), 0)
  scaffold_drain(app)
  let mut blank_target : @moonui.EventTarget? = None
  for ev in events {
    match ev {
      @moonui.Gesture(t, _) => blank_target = Some(t)
      _ => ()
    }
  }
  assert_eq(blank_target, Some(win.target()))
  // ⑤ 负控制：客户区外 -3、没这只窗 -2，一条事件都不多
  events.clear()
  assert_eq(@native-macos.magnify_in_window(title, -50, -50, 0.1, 1), -3)
  assert_eq(
    @native-macos.swipe_in_window("MoonUI 原生 没有这只窗", cx, cy, 0),
    -2,
  )
  scaffold_drain(app)
  assert_eq(scaffold_gesture_log(events), [])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T101：自定义绘制面（`WidgetKind::Custom`）在原生后端是"一只空 NSView +
/// 一层位图"。这条测的是那两层之间的账：布局把面摆到该在的地方、绘制清单重放
/// 之后位图真的贴在**这只 view 自己的** layer 上、坐标没有翻错、点击按
/// "按下并原地抬起"回流成 Click。
///
/// 为什么不用 `RecordCanvas` 断言清单：清单对不对是 Core 层的事（Core 侧已有
/// mock 判据），这里要证明的是"位图贴对了地方"——所以探针读的是图层里的成品
/// 像素，不是重放记录。诚实边界：这只证明 `layer.contents` 里有这些像素，
/// 不证明合成器把窗口扫到了屏上（真上屏归 §51 的 FP1 手测）。
test "原生后端：自定义绘制面真画进自己的图层，像素可寻址（T101）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 自定义绘制面"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 240.0))
  // 左上角那块的颜色由外部变量决定：改它再 repaint，就能验证"整份新清单"
  // 覆盖了旧帧（叠着画的话旧红不会消失）
  let mut accent = 0xFF0000
  let face = @moonui.Widget::custom(b, @moonui.LogicalSize(160.0, 80.0), fn(
    dl,
    env,
  ) {
    dl.fill_rect(0.0, 0.0, env.width(), env.height(), rgb=0x2B6CB0)
    dl.fill_rect(0.0, 0.0, 8.0, 8.0, rgb=accent)
    dl.fill_rect(0.0, env.height() - 8.0, 8.0, 8.0, rgb=0x00FF00)
  })
  let clicks : Array[String] = []
  let _ = face.on_any(fn(ev) {
    match ev {
      @moonui.Click(_, _) => clicks.push("Click")
      _ => ()
    }
  })
  win.set_content(@moonui.Widget::column(b, 12.0, [face]))
  win.show()
  let _ = app.step()
  clicks.clear()
  // ① 布局：列容器的唯一孩子摆在客户区左上，尺寸就是声明值
  assert_eq(
    face.frame(),
    @moonui.LogicalRect(
      @moonui.LogicalPoint(0.0, 0.0),
      @moonui.LogicalSize(160.0, 80.0),
    ),
  )
  let dpi = @native-common.native_window_dpi(win.handle())
  // 逻辑坐标 → 探针口径（客户区左上原点、物理像素）
  let at = fn(x : Double, y : Double) -> Int64 {
    @native-macos.custom_probe(title, scaffold_px(x, dpi), scaffold_px(y, dpi))
  }
  // ② 三个点：左上角那块、正中、左下角那块。后两个一起钉住 y 没翻错——
  //    只测一个点的话"上下镜像"这种错照样能过。
  // 先排空：自定义面的首帧是懒显示，单步 step 后 layer.contents 未必已落地，
  // 探针会读到"还没画绿"的半成品；排空若干圈让它真正 present 再读。
  scaffold_drain(app)
  // 等 scale 账平再读像素：位图的物理尺寸在 draw_custom 里按**当时的**窗口
  // scale 定死（`native_widget_size` × widget_dpi），探针却按**当下**的窗口
  // scale 反推像素坐标——窗口刚 show 完 `backingScaleFactor` 可能先回 1、
  // 落位后变 2（2026-11-05 真机抓到：探针 scale=1.0 对着 320×160 的 2x 位图，
  // 绿角 (4,76) 读成底色，红角因落在行 0-16 照样命中、极具迷惑性）。以呈现层
  // `contentsScale`（present 时刻写入的 scale ×1000）对齐窗口 dpi 为号接着排，
  // 200 圈上限，等不到就交给下面的断言去红。
  let mut waited = 0
  while waited < 200 &&
        @native-macos.custom_layer_probe(
          title,
          scaffold_px(4.0, dpi),
          scaffold_px(4.0, dpi),
        ) !=
        (dpi.to_double() / 96.0 * 1000.0).to_int64() {
    let _ = app.step()
    waited = waited + 1
  }
  assert_eq(at(4.0, 4.0), 0xFF0000FF)
  assert_eq(at(80.0, 40.0), 0x2B6CB0FF)
  assert_eq(at(4.0, 76.0), 0x00FF00FF)
  // T99 收口：呈现层 contentsScale 必须对齐窗口 backing scale，否则 HiDPI 下
  // GPU 合成发虚。dpi = scale×96，故期望 = round(dpi/96×1000) = scale×1000。
  // 在 Retina 上能抓住"漏设 contentsScale"的回归（默认 1 会让 2x 位图发虚）。
  assert_eq(
    @native-macos.custom_layer_probe(
      title,
      scaffold_px(4.0, dpi),
      scaffold_px(4.0, dpi),
    ),
    (dpi.to_double() / 96.0 * 1000.0).to_int64(),
  )
  // ③ repaint：同一张位图上重画整份清单，旧颜色不残留
  accent = 0xFF00FF
  face.repaint()
  assert_eq(at(4.0, 4.0), 0xFF00FFFF)
  assert_eq(at(80.0, 40.0), 0x2B6CB0FF)
  // ④ 点击：面自己的 mouseDown:/mouseUp: 真跑，按下并原地抬起算一次 Click
  let (cx, cy) = scaffold_center(face.frame(), dpi)
  assert_eq(@native-macos.click_custom_in_window(title, cx, cy), 0)
  scaffold_drain(app)
  assert_eq(clicks, ["Click"])
  // ⑤ 负控制：面之外的空白处不是自定义面（-2），点同一处 -4，都不多出声
  assert_eq(at(300.0, 200.0), -2)
  assert_eq(
    @native-macos.click_custom_in_window(
      title,
      scaffold_px(300.0, dpi),
      scaffold_px(200.0, dpi),
    ),
    -4,
  )
  scaffold_drain(app)
  assert_eq(clicks, ["Click"])
  // ⑥ 负控制：没有这只窗时探针 -1、点击 -2
  assert_eq(
    @native-macos.custom_probe("MoonUI 原生 没有这只窗", 4, 4),
    -1,
  )
  assert_eq(
    @native-macos.click_custom_in_window(
      "MoonUI 原生 没有这只窗", cx, cy,
    ),
    -2,
  )
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T256：面板（`WidgetKind::Panel`）的单击在原生侧也要回流成 Click——列表行
/// 把 `on_click` 挂在这层像素面上，而它既借不到 target/action、也不是自绘面，
/// `T222` 真机验收里"点行不勾选"就是这条缝。三条判据：
/// ① 点行带空白（面板自己）算一次 Click；
/// ② 点面板里的文字（Label，原生是 NSTextField）同样算一次——`hitTest:` 把
///    非编辑型文本框的命中改判给面板，这是"点字 = 点行"的落地端；
/// ③ 面板之外的空白仍是 -4，不多出声。
test "原生后端：面板单击回流成 Click（T256）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 面板点击"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 240.0))
  let label = @moonui.Widget::label(b, "行文字")
  let panel = @moonui.Widget::panel(b, @moonui.Widget::row(b, 4.0, [label]))
  let clicks : Array[String] = []
  let _ = panel.on_any(fn(ev) {
    match ev {
      @moonui.Click(_, _) => clicks.push("Click")
      _ => ()
    }
  })
  win.set_content(
    @moonui.Widget::column(b, 0.0, [
      @moonui.Widget::sized(b, Some(200.0), Some(24.0), panel),
    ]),
  )
  win.show()
  let _ = app.step()
  scaffold_drain(app)
  clicks.clear()
  let dpi = @native-common.native_window_dpi(win.handle())
  // ① 行带空白：面板右端，避开文字
  assert_eq(
    @native-macos.click_custom_in_window(
      title,
      scaffold_px(180.0, dpi),
      scaffold_px(18.0, dpi),
    ),
    0,
  )
  scaffold_drain(app)
  assert_eq(clicks, ["Click"])
  // ② 文字上：Label 贴着行带左上，落点落在它的矩形里
  assert_eq(
    @native-macos.click_custom_in_window(
      title,
      scaffold_px(6.0, dpi),
      scaffold_px(6.0, dpi),
    ),
    0,
  )
  scaffold_drain(app)
  assert_eq(clicks, ["Click", "Click"])
  // ③ 负控制：面板之外的空白
  assert_eq(
    @native-macos.click_custom_in_window(
      title,
      scaffold_px(300.0, dpi),
      scaffold_px(200.0, dpi),
    ),
    -4,
  )
  scaffold_drain(app)
  assert_eq(clicks, ["Click", "Click"])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T93①：布局描边覆盖层在真窗上真的叠在内容之上。Core 侧的判据（`inspector.mbt`）
/// 只证明树形与清单对，这条补的是"那只 Custom 面真挂在窗口最上层、位图里的
/// 透明底与洋红描边真可按像素寻址"——探针读 `layer.contents` 的成品像素。
///
/// 三格：空白处是**透明**（0）而不是"不是自绘面"（-2），说明覆盖层铺满了窗口；
/// 叶子左边缘中点是洋红系（抗锯齿可能半透明，所以按通道断言 R=B>0、G=0）；
/// 关掉后同一点回 -2，说明覆盖层那只 view 真被摘掉、用户树原样留下。
///
/// 诚实边界：与 T101 同款——证明图层里有这些像素，不证明合成器扫到了屏上
/// （真上屏要人看一眼，归 §51 手测）。
test "原生后端：布局描边覆盖层叠在内容之上且可按像素寻址（T93①）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 布局描边"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 240.0))
  let label = @moonui.Widget::label(b, "hi")
  win.set_content(@moonui.Widget::column(b, 0.0, [label]))
  // 先装内容再开覆盖层：走运行期包裹那条路，而不是 set_content 时顺手包
  win.set_layout_overlay(true)
  win.show()
  let _ = app.step()
  scaffold_drain(app)
  let dpi = @native-common.native_window_dpi(win.handle())
  let at = fn(x : Double, y : Double) -> Int64 {
    @native-macos.custom_probe(title, scaffold_px(x, dpi), scaffold_px(y, dpi))
  }
  // ① 空白处：覆盖层铺满窗口，透明底读成 0（不是"这里没有自绘面"的 -2）
  assert_eq(at(200.0, 200.0), 0L)
  // ② 叶子左边缘中点：洋红描边。边缘按整点坐标落笔、可能被裁掉一半，抗锯齿
  //    也会掺透明，所以按通道认色（预乘后 R=B>0、G=0、A>0），不钉整值
  let f = label.frame()
  let px = at(f.origin.x, f.origin.y + f.size.height / 2.0)
  let r = (px >> 24) & 0xFFL
  let g = (px >> 16) & 0xFFL
  let blue = (px >> 8) & 0xFFL
  let alpha = px & 0xFFL
  assert_true(r > 0L && g == 0L && blue > 0L && alpha > 0L)
  // ③ 负控制：关掉覆盖层——同一点回到 -2（覆盖层的 view 真摘掉了），用户树还在
  win.set_layout_overlay(false)
  scaffold_drain(app)
  assert_eq(at(200.0, 200.0), -2L)
  assert_true(win.dump_layout().contains("Label"))
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T102 第十一刀：自绘面的键盘焦点 opt-in。第十刀的方向键导航在 Core 里已通，
/// 但真窗上 `KeyDown` 的归属由 firstResponder 决定——`T101` 的自绘面此前恒
/// `acceptsFirstResponder = NO`，点它、按方向键派给的是窗口，导航一格都走不动。
///
/// 这条钉三件事：没声明的面**拿不到**键盘（显示后在焦点链里被它自己拒掉，
/// 键没人接，脚手架 -3）；点它也不抢（`mouseDown:` 只在声明过时才
/// `makeFirstResponder:`）；声明过的那块点一下就拿到焦点，真 NSEvent 于是派给
/// 它；同窗里点没声明的邻居**不从**键盘面手里抢走焦点（"别把每块只画东西的面
/// 塞进焦点体系"正是默认关的理由）。
///
/// 为什么"显示后键没人接"也得钉：初始响应者是焦点链首，而链是
/// `collect_native` 的全量叶子；一块拒收焦点的面落在链首时，得由 AppKit 沿环
/// 找到第一个肯接受的面——窗口甲只有这么一块，所以整个窗口没有落脚点。
///
/// 诚实边界：这里投的是真 NSEvent 经 `sendEvent:`，走的仍是进程级监听 +
/// firstResponder 反查那条真路；没钉的是"用户手指按 Tab 时 AppKit 的键视图环
/// 顺序"（那要人看一眼，归 §51 手测）。
test "原生后端：自绘面焦点 opt-in 后真收键盘，默认面不抢焦点（T102）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 自绘面焦点"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 240.0))
  let plain_log : Array[String] = []
  let keys_log : Array[String] = []
  let plain = @moonui.Widget::custom(b, @moonui.LogicalSize(160.0, 80.0), fn(
    _dl,
    _env,
  ) {

  })
  let _ = plain.on_any(fn(ev) {
    match ev {
      @moonui.KeyDown(_, kp) => plain_log.push(kp.key)
      _ => ()
    }
  })
  win.set_content(@moonui.Widget::column(b, 12.0, [plain]))
  win.show()
  let _ = app.step()
  scaffold_drain(app)
  let dpi = @native-common.native_window_dpi(win.handle())
  let (px, py) = scaffold_center(plain.frame(), dpi)
  // ① 显示后没人接键：链首这块面自己拒掉焦点，AppKit 沿环也找不到下一个
  assert_eq(@native-macos.send_key_in_window(title, "Right", 0, true), -3)
  // ② 点它也不抢：mouseDown 只在声明过时才落焦点
  assert_eq(@native-macos.click_custom_in_window(title, px, py), 0)
  scaffold_drain(app)
  assert_eq(@native-macos.send_key_in_window(title, "Right", 0, true), -3)
  assert_eq(plain_log, [])
  // ③ 换成一块声明过要键盘的面（换树发生在窗口已是 key 之后）
  let keys = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(160.0, 80.0),
    fn(_dl, _env) {  },
    focusable=true,
  )
  let _ = keys.on_any(fn(ev) {
    match ev {
      @moonui.KeyDown(_, kp) => keys_log.push(kp.key)
      _ => ()
    }
  })
  win.set_content(@moonui.Widget::column(b, 12.0, [keys]))
  let _ = app.step()
  scaffold_drain(app)
  let (kx, ky) = scaffold_center(keys.frame(), dpi)
  // ④ 换树本身不挪焦点（初始响应者只在窗口成为 key 那一刻生效）
  assert_eq(@native-macos.send_key_in_window(title, "Home", 0, true), -3)
  // ⑤ 点它 → 拿到焦点 → 真 NSEvent 派给它
  assert_eq(@native-macos.click_custom_in_window(title, kx, ky), 0)
  scaffold_drain(app)
  assert_eq(@native-macos.send_key_in_window(title, "Right", 0, true), 0)
  assert_eq(@native-macos.send_key_in_window(title, "Right", 0, false), 0)
  scaffold_drain(app)
  assert_eq(keys_log, ["Right"])
  // ⑥ 回读焦点确实落在它身上（不是"派给了窗口"的假绿）
  assert_eq(@native-macos.focus_widget_in_window(title, kx, ky), 0)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T108：鼠标动作通用投送的 mac 半。这条 ABI（`send_mouse_in_window`）此前全仓
/// 只有 Windows 一份定义，mac 侧**滚轮 / 拖动 / 双击 / 中键**四类一个自动化
/// 入口都没有——真窗 41 条里的鼠标只有三条专用口子（点按钮 / 右键 / 点自定义
/// 面）。这条钉的是"投出去的事件真被进程级监听看见"：坐标命中、kind/button
/// 编码、滚轮增量换算全由原生给，不是把回调调一遍。
///
/// 滚轮那一支的判据形状是**往返自逆**：请求给的是"Core 该看到的逻辑像素"，
/// C 按自然滚动旗标翻一次送成原生事件，监听读回时再翻一次——旗标读反、多除
/// 一次 Scale、符号丢在某一支，都红在这里（钉不住的是"真手指往下推到底是
/// 不是正"，那一半要人在 examples 里看一眼）。
///
/// 诚实边界：kind 0/1/3（按下/抬起/双击）在原生后端上没有 Core 侧翻译（闭包
/// 注释记案：左键的既有消费者是控件回调发的 Click），所以那几支这里只钉"投
/// 得出去、不多出事件、按钮的 Click 照旧回流"，不假装它们进了事件队列。
test "原生后端：滚轮/拖动/双击/中键真投到鼠标监听，增量往返自逆（T108）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 鼠标投送"
  let win = app.create_window(title, @moonui.LogicalSize(400.0, 300.0))
  let btn = @moonui.Widget::button(b, "投我")
  let label = @moonui.Widget::label(b, "一块文字")
  win.set_content(@moonui.Widget::column(b, 8.0, [btn, label]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  // 三个 target 合成一条流水：滚轮报窗口自己（mac 的滚轮是整窗手势），其余
  // 报命中的控件。
  let events : Array[@moonui.Event] = []
  let _ = app.on_event(win.target(), fn(ev) { events.push(ev) })
  let _ = app.on_event(btn.target(), fn(ev) { events.push(ev) })
  let _ = app.on_event(label.target(), fn(ev) { events.push(ev) })
  let (bx, by) = scaffold_center(btn.frame(), dpi)
  let (lx, ly) = scaffold_center(label.frame(), dpi)
  let kb = @native-macos.mouse_kind_button
  // ① 滚轮：40 进 40 出，target 是窗口自己（mac 侧滚轮恒报窗口）
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(4, 0), lx, ly, 0, 40),
    0,
  )
  scaffold_drain(app)
  assert_eq(scaffold_drop_move(events), [
    @moonui.Scroll(win.target(), @moonui.LogicalPoint(0.0, 40.0)),
  ])
  // ② 横向滚轮 + 反向：dx 走另一条轴，负数原样回来
  events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(4, 0), lx, ly, -12, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(scaffold_drop_move(events), [
    @moonui.Scroll(win.target(), @moonui.LogicalPoint(-12.0, 0.0)),
  ])
  // ③ 拖动（kind 2 按住左键）：命中 label，坐标按逻辑像素回来（不是物理）
  events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(2, 0), lx, ly, 0, 0),
    0,
  )
  scaffold_drain(app)
  let f = label.frame()
  let want = @moonui.LogicalPoint(
    f.origin.x + f.size.width / 2.0,
    f.origin.y + f.size.height / 2.0,
  )
  // 这条原来锁整条序列（`[MouseEnter, MouseMove]`）。真光标划过控件时会往
  // 同一条流水里补 `MouseMove`，而它若在更早某段就已经进过控件，本段的
  // `MouseEnter` 反而不会再有——两头都不稳（2026-11-03 实测）。改成数三件
  // 与判据真正相关的事：这次拖动的那条**落在帧中心**（逻辑像素，不是物理）、
  // 只落一次、进控件的通知至多一次且只可能落在 label 上。
  let mut enters = 0
  let mut stray_enter = false
  let mut at_center = 0
  for ev in events {
    match ev {
      @moonui.MouseEnter(t) =>
        if t == label.target() {
          enters = enters + 1
        } else {
          stray_enter = true
        }
      @moonui.MouseMove(t, p) =>
        if t == label.target() && p.x == want.x && p.y == want.y {
          at_center = at_center + 1
        }
      _ => ()
    }
  }
  assert_eq(at_center, 1)
  assert_true(enters <= 1)
  assert_false(stray_enter)
  // ④ 中键按下：投得出去，但原生后端没有中键消费者——一条事件都不多
  events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(0, 2), lx, ly, 0, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(scaffold_drop_move(events), [])
  // ⑤ 双击按钮：NSButton 的 action 在按下那颗上，第二次照样触发；`T141` 起
  //    监听那条 kind 3 也翻成 `DoubleClick` 了（此前在这一档无人认领），于是
  //    这一发的流水是两条 Click + 一条 DoubleClick。两者的先后由"控件自己的
  //    tracking 循环从队列取抬起"与"监听当场同步报"的相对时机决定，不是稳定
  //    值——按条数断言，不锁顺序。
  events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(3, 0), bx, by, 0, 0),
    0,
  )
  scaffold_drain(app)
  let mut clicks = 0
  let mut doubles = 0
  for ev in events {
    match ev {
      @moonui.Click(t, _) => if t == btn.target() { clicks = clicks + 1 }
      @moonui.DoubleClick(t) => if t == btn.target() { doubles = doubles + 1 }
      _ => ()
    }
  }
  assert_eq(clicks, 2)
  assert_eq(doubles, 1)
  // ⑥ 负控制：越界编码 -5（kind 7 越界、button 5 越界、滚轮两轴
  //    同时非零），客户区外 -3，窗口空白处 -4，没有这只窗 -2，一条事件都不多
  //    （探针原用 kind 5；`T209` 起 mac 半脚手架把 kind 5 收作三连击扩展，
  //    挪到 kind 6；`T212` 起 kind 6 又收作四连击扩展，再挪到 kind 7——
  //    kind 5/6 只认左键的闸归各自那条）
  events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(7, 0), lx, ly, 0, 0),
    -5,
  )
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(0, 5), lx, ly, 0, 0),
    -5,
  )
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(4, 0), lx, ly, 1, 1),
    -5,
  )
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(0, 0), -50, -50, 0, 0),
    -3,
  )
  assert_eq(
    @native-macos.send_mouse_in_window(
      title,
      kb(0, 0),
      scaffold_px(380.0, dpi),
      scaffold_px(290.0, dpi),
      0,
      0,
    ),
    -4,
  )
  assert_eq(
    @native-macos.send_mouse_in_window(
      "MoonUI 原生 没有这只窗",
      kb(4, 0),
      lx,
      ly,
      0,
      40,
    ),
    -2,
  )
  scaffold_drain(app)
  assert_eq(scaffold_drop_move(events), [])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T102` 第十二刀：滚轮改判给**自绘面**，原生控件的滚轮仍归窗口。
///
/// 为什么要有这一刀：mac 半的鼠标监听对滚轮**恒报窗口自己**（2026-10-18 的
/// 决定，理由是滚轮是整窗手势、而 `NSScrollView` 自己把滚动吃掉了）。那条
/// 对原生控件成立，对自绘面不成立——自绘面就是一块裸 `NSView`，没有原生滚动
/// 容器，除了这条事件通道没有别的路能收到滚轮，于是"滚轮滚表"在真窗上永远
/// 不动（`T102` 第八刀记的缺口）。改判不能改 `mouse_target`：自绘后端要靠窗口
/// 指针认窗，报控件会让它整条丢。所以 C 侧另记一本 `mouse_owner`，MoonBit 只在
/// 它**是自绘面**时才改判。
///
/// 判据钉三件事，且都是真事件：①滚轮落在自绘面上 → 那条面收到 `Scroll`，窗口
/// **一条都没有**（改判是"换收件人"，不是"多派一份"）；②同一个窗口里滚过
/// 按钮 → 仍归窗口（原生控件的既有行为一个字节没变，"滚轮调音量"那类整窗手势
/// 依赖它）；③横向滚在自绘面上同样改判、增量原样透传（改判看的是位置，不是轴）。
///
/// 诚实边界：投送侧要求真命中控件（空白返回 -4），所以"滚轮落在窗口空白处仍
/// 归窗口"这一半只能由既有判据（`T108` 第一条）间接守着，这里不重复。
test "原生后端：滚轮改判给自绘面，原生控件仍归窗口（T102）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 滚轮改判"
  let win = app.create_window(title, @moonui.LogicalSize(360.0, 260.0))
  let face = @moonui.Widget::custom(b, @moonui.LogicalSize(200.0, 100.0), fn(
    _dl,
    _env,
  ) {

  })
  let btn = @moonui.Widget::button(b, "按钮")
  win.set_content(@moonui.Widget::column(b, 8.0, [face, btn]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let events : Array[@moonui.Event] = []
  let _ = app.on_event(win.target(), fn(ev) { events.push(ev) })
  let _ = app.on_event(face.target(), fn(ev) { events.push(ev) })
  let _ = app.on_event(btn.target(), fn(ev) { events.push(ev) })
  let (fx, fy) = scaffold_center(face.frame(), dpi)
  let (bx, by) = scaffold_center(btn.frame(), dpi)
  let kb = @native-macos.mouse_kind_button
  // ① 滚在自绘面上：面收到，窗口没有
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(4, 0), fx, fy, 0, 64),
    0,
  )
  scaffold_drain(app)
  assert_eq(scaffold_drop_move(events), [
    @moonui.Scroll(face.target(), @moonui.LogicalPoint(0.0, 64.0)),
  ])
  // ② 负控制：滚在按钮上仍归窗口（改判只对自绘面开）
  events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(4, 0), bx, by, 0, 24),
    0,
  )
  scaffold_drain(app)
  assert_eq(scaffold_drop_move(events), [
    @moonui.Scroll(win.target(), @moonui.LogicalPoint(0.0, 24.0)),
  ])
  // ③ 回自绘面：横向也一样改判，量原样
  events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(4, 0), fx, fy, -16, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(scaffold_drop_move(events), [
    @moonui.Scroll(face.target(), @moonui.LogicalPoint(-16.0, 0.0)),
  ])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T110`：自定义绘制面能收到**带坐标**的左键 `MouseDown` / `MouseUp`。
///
/// 这条是 `T102` 第五刀记下的那个卡点的解法：第五刀说"表头点击归应用层"，
/// 理由是 `Click(EventTarget, MouseButton)` **不带坐标**，而自绘面此前只经
/// `mouseUp:` 回流一条 `Click`——控件拿不到"点在哪"，"点表头排序"这类接线
/// 做不了。这一刀之后自绘面能收到带坐标的 `MouseDown`。
///
/// 判据钉四件事：
/// ①**坐标是逻辑像素、且落在点上**（窗口/父局部口径，与 `MouseMove` 同源）；
/// ②按下的 `MouseDown` 与抬起的 `MouseUp` 都到；
/// ③**原生控件不受影响**——点按钮仍然只有 `Click`、没有 `MouseDown`
///    （这半条是"只对自绘面翻译"的证据：漏了这条，后端补左键翻译就会悄悄
///    改变所有原生控件的既有行为，长按识别账也会跟着动）；
/// ④自绘面原有的 `Click` 照旧回流（补 `MouseDown` 不是把 `Click` 顶掉）。
///
/// 投送走 `send_mouse_in_window`（`[NSApp sendEvent:]`）——进程级监听挂在
/// NSApp 的派发路径上，绕开它一条都收不到。
test "原生后端：自绘面与原生控件都收到带坐标的左键（T110 / T263）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 自绘面左键"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 240.0))
  let face = @moonui.Widget::custom(b, @moonui.LogicalSize(160.0, 80.0), fn(
    dl,
    env,
  ) {
    dl.fill_rect(0.0, 0.0, env.width(), env.height(), rgb=0x2B6CB0)
  })
  let btn = @moonui.Widget::button(b, "原生钮")
  win.set_content(@moonui.Widget::column(b, 12.0, [face, btn]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  // 两个 target 各收一条流水：自绘面与原生按钮
  let face_events : Array[@moonui.Event] = []
  let _ = app.on_event(face.target(), fn(ev) { face_events.push(ev) })
  let btn_events : Array[@moonui.Event] = []
  let _ = app.on_event(btn.target(), fn(ev) { btn_events.push(ev) })
  let kb = @native-macos.mouse_kind_button
  // ① 点自绘面中心：按下 → MouseDown（带坐标）、抬起 → MouseUp，
  //    面自己的 Click 照旧回流
  let (fx, fy) = scaffold_center(face.frame(), dpi)
  // **先点一次做激活**：测试进程不是前台应用时，AppKit 把左键**首击**当
  // "激活点击"消费掉——那一击走完监听（MouseDown/MouseUp 照旧到）却不进
  // view 的 `mouseUp:`，所以没有 Click（`T101` 记过这个坑，本机实测：
  // 第一击只有 Down+Up，第二击才有 Click）。所以这里先点一次把窗口激活，
  // 断言放在第二击上。
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(0, 0), fx, fy, 0, 0),
    0,
  )
  scaffold_drain(app)
  face_events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(0, 0), fx, fy, 0, 0),
    0,
  )
  scaffold_drain(app)
  let expect = scaffold_logical_center(face.frame(), dpi)
  assert_eq(face_events, [
    @moonui.MouseDown(face.target(), @moonui.Left, expect, @moonui.Mods::none()),
    @moonui.MouseUp(face.target(), @moonui.Left, expect, @moonui.Mods::none()),
    @moonui.Click(face.target(), @moonui.Left),
  ])
  // ② 原生按钮同样收到左键 MouseDown / MouseUp（`T263` 改了语义）。
  //
  //    这一格原来是负控制（"只有 Click、没有 Down/Up"），钉的是"只对自绘面
  //    翻译"。`T263` 把原生控件的左键按下/抬起也接上了——两条硬理由：拖放
  //    会话只能从 `MouseDown` 发起（`App::begin_drag` 用 `in_flight` 锚窗口），
  //    修饰键也只有 `MouseDown` 带得出来（`Click` 不带）。不翻译就等于
  //    "原生控件永远开不了拖拽、⌘/⇧ 选择永远不生效"，而这两件事在无头测试里
  //    都是绿的——`T176` 的队列拖拽三轮真机验收没查出原因，正是栽在这里。
  //
  //    首击仍可能被 AppKit 的激活点击吞掉（那一击不产生 Click），所以先点一
  //    次把激活做完，断言放在后面——不然这条会时红时绿。
  btn_events.clear()
  let (bx, by) = scaffold_center(btn.frame(), dpi)
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(0, 0), bx, by, 0, 0),
    0,
  )
  scaffold_drain(app)
  btn_events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(0, 0), bx, by, 0, 0),
    0,
  )
  scaffold_drain(app)
  let bexpect = scaffold_logical_center(btn.frame(), dpi)
  // 抬起那一颗是**平台可选项**，不是恒定事实：本机（较旧 macOS）上
  // `NSButton` 的 `mouseDown:` 会开 tracking 循环，把配套抬起从队列里取走
  // 消化，进程级监听看不到 MouseUp；CI 的 `macos-26-arm64` 上 AppKit 把抬起
  // 也派进了监听（2026-11-12 实测：同一条判据期望 2 条、实收 3 条）。
  // 两者都是真事件，都不影响 `T263` 要钉的 MouseDown（拖放会话与修饰键的
  // 唯一载体）。所以判据不写死"恰好两条"：先把抬起摘出来逐颗核归属与坐标，
  // 再把剩下的序列逐项对读。摘掉的不是放行脏事件——多一条 MouseDown、
  // 坐标错、归属错、抬起本身带错坐标，照样红并打印 diff。
  let btn_ups = btn_events.filter(fn(ev) {
    match ev {
      @moonui.MouseUp(_, _, _, _) => true
      _ => false
    }
  })
  for ev in btn_ups {
    assert_eq(
      ev,
      @moonui.MouseUp(btn.target(), @moonui.Left, bexpect, @moonui.Mods::none()),
    )
  }
  assert_eq(
    btn_events.filter(fn(ev) {
      match ev {
        @moonui.MouseUp(_, _, _, _) => false
        _ => true
      }
    }),
    [
      @moonui.MouseDown(
        btn.target(),
        @moonui.Left,
        bexpect,
        @moonui.Mods::none(),
      ),
      @moonui.Click(btn.target(), @moonui.Left),
    ],
  )
  // ③ 负控制：自绘面之外的空白处报窗口自己，自绘面收不到任何东西
  face_events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(
      title,
      kb(0, 0),
      scaffold_px(300.0, dpi),
      scaffold_px(200.0, dpi),
      0,
      0,
    ),
    -4,
  )
  scaffold_drain(app)
  assert_eq(face_events, [])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T102` 第十三刀：自绘面的**指针捕获**——按住之后拖出面外，`MouseMove` /
/// `MouseUp` 仍投给那块面。
///
/// 为什么要有这一刀：`T101` 的自绘面是一条裸 `NSView`，事件归属靠进程级
/// 监听里的 `hitTest` 反查。左键按下并**拖出控件**之后，指针底下换成了空白
/// 或别的控件，`hitTest` 报的就不再是那块面——`DataGrid` 的拖拽重排（第九刀）
/// 因此停在最后一帧：既收不到后续 `MouseMove`，也收不到 `MouseUp`，重排永远
/// 提交不了。捕获就是"按下那一刻把收件人钉住，直到抬起"。
///
/// 判据钉三件事，全是真事件（`send_mouse_in_window` 经 `[NSApp sendEvent:]`，
/// 走的是监听那条真路）：①按住面拖到邻居按钮上，`MouseMove` 仍到面、坐标是
/// 按钮中心（窗口局部口径）；②在按钮上抬起，`MouseUp` 到面，按钮一条都没有
/// （捕获是"换收件人"，不是"多派一份"）；③**抬起后捕获已放开**——再拖到
/// 按钮上就归按钮、面一条都没有（捕获泄漏的话这里会双向红）。
///
/// 诚实边界：合成事件只有"按下/拖拽/抬起"三颗，钉不住"真手指拖出窗口之后
/// AppKit 还把拖拽事件送进监听"这一半（那要人拖一次，归 §51 手测）。
test "原生后端：按住自绘面拖出面外，移动与抬起仍归它（T102）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 指针捕获"
  let win = app.create_window(title, @moonui.LogicalSize(360.0, 260.0))
  let face = @moonui.Widget::custom(b, @moonui.LogicalSize(200.0, 100.0), fn(
    dl,
    env,
  ) {
    dl.fill_rect(0.0, 0.0, env.width(), env.height(), rgb=0x2B6CB0)
  })
  let btn = @moonui.Widget::button(b, "邻居")
  win.set_content(@moonui.Widget::column(b, 8.0, [face, btn]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  // 两条流水都只留移动与左键抬起：悬停通道补的 Enter/Leave 不参与这条判据。
  let face_events : Array[@moonui.Event] = []
  let _ = app.on_event(face.target(), fn(ev) {
    match ev {
      @moonui.MouseMove(_, _) | @moonui.MouseUp(_, @moonui.Left, _, _) =>
        face_events.push(ev)
      _ => ()
    }
  })
  let btn_events : Array[@moonui.Event] = []
  let _ = app.on_event(btn.target(), fn(ev) {
    match ev {
      @moonui.MouseMove(_, _) | @moonui.MouseUp(_, @moonui.Left, _, _) =>
        btn_events.push(ev)
      _ => ()
    }
  })
  let kb = @native-macos.mouse_kind_button
  let (fx, fy) = scaffold_center(face.frame(), dpi)
  let (bx, by) = scaffold_center(btn.frame(), dpi)
  let bf = btn.frame()
  let over_btn = @moonui.LogicalPoint(
    bf.origin.x + bf.size.width / 2.0,
    bf.origin.y + bf.size.height / 2.0,
  )
  // ① 先把悬停预热到面上（第一次进控件会补一条 MouseEnter），再清账
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(2, 0), fx, fy, 0, 0),
    0,
  )
  scaffold_drain(app)
  face_events.clear()
  btn_events.clear()
  // ② 按下 → 立刻拖到邻居 → 立刻在邻居上抬起。三颗之间**不排空**：脚手架
  //    投按下那一颗时会把配套的抬起排进 NSApp 队列（喂会自跑控件的 tracking
  //    循环），排空就等于替用户松了手，捕获会被提前放掉——真手指按住时不是
  //    这个形状。
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(0, 0), fx, fy, 0, 0),
    0,
  )
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(2, 0), bx, by, 0, 0),
    0,
  )
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(1, 0), bx, by, 0, 0),
    0,
  )
  scaffold_drain(app)
  // ③ 拖到邻居上的移动与抬起都归面，坐标是按钮中心（窗口局部，不是按下点）。
  //
  //    只钉**前两颗**：它们由我们给的合成坐标决定。末尾还有一颗脚手架配套的
  //    抬起（排进队列那一颗），它在出队时会被 AppKit 按**真实光标位置**重算
  //    坐标（实测：同一份代码两次跑给出不同的落点），钉它的坐标只会换来一条
  //    看鼠标放哪儿的假红——它不是这块面的契约，是脚手架的动作。
  assert_true(face_events.length() >= 2)
  assert_eq(face_events[0], @moonui.MouseMove(face.target(), over_btn))
  assert_eq(
    face_events[1],
    @moonui.MouseUp(face.target(), @moonui.Left, over_btn, @moonui.Mods::none()),
  )
  // ④ 同一件事的另一半：**我们这两颗没有漏给按钮**。按"落在按钮中心的事件"
  //    数，而不是数按钮的全部事件——理由同上，那颗配套抬起可能正好落在
  //    按钮上（那与捕获无关）。
  let mut at_btn = 0
  for ev in btn_events {
    match ev {
      @moonui.MouseMove(_, p) => if p == over_btn { at_btn = at_btn + 1 }
      @moonui.MouseUp(_, @moonui.Left, p, _) =>
        if p == over_btn {
          at_btn = at_btn + 1
        }
      _ => ()
    }
  }
  assert_eq(at_btn, 0)
  // ⑤ 负控制：抬起后捕获已放开，再拖到按钮上就归按钮，面一条都没有。
  //    队列在上一段已排空，这里全是同步派发，流水可以整份钉死。
  face_events.clear()
  btn_events.clear()
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(2, 0), bx, by, 0, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(face_events, [])
  assert_eq(btn_events, [@moonui.MouseMove(btn.target(), over_btn)])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T109` 弧命令的像素判据：角度方向是这道题唯一能错的地方，而错法在清单
/// 对账里看不出来（命令参数一模一样），只有像素能说话。ABI 的口径是
/// "0° = 三点钟、顺时针为正"（与 y 向下的屏幕坐标一致），所以 -90° 是十二点。
///
/// 这条钉四件事：①从十二点顺时针扫到三点，那半圈上三点红像素到位；
/// ②反方向那半圈一个像素都没有（扫错方向、或负扫角被补成 2π 时这里会亮）；
/// ③圆心空着——描边不是填充；④负扫角（逆时针）真的往回扫，没有被补成一
/// 大圈；外加 0° 扫角是正常状态（进度 0%），什么都不画也不报错。
///
/// 两条 C 侧负控制实测过：点公式的 `sin` 符号取反 → 只有本条红；负扫角取
/// 绝对值 → 只有本条红（见 TODO `T109` 第一刀的记述）。
test "画布：圆弧从十二点顺时针扫到三点，反方向不画（T109）" {
  let c = @native-common.canvas_create()
  @native-common.canvas_begin_frame(c, 100, 100)
  fn pixel(c : @native-common.Canvas, x : Int32, y : Int32) -> Int32? {
    Some(@native-common.canvas_read_pixel(c, x, y)) catch {
      _ => None
    }
  }
  // 圆心 (50, 50)、r = 30、线宽 6：从 -90°（十二点）顺时针扫到 0°（三点）
  @native-common.canvas_stroke_arc(
    c,
    50,
    50,
    30,
    start_deg=-90.0,
    sweep_deg=90.0,
    width=6.0,
    rgb=0xFF0000,
  )
  // 取点要避开两端：方头端点正好切在过圆心的那条切线上（十二点切在 x=50、
  // 三点切在 y=50），压在边界上的那个像素是半覆盖的，读出来是"半个字"，
  // 判据会脆。所以十二点取 (52,20)、三点取 (80,47)——都在弧的带宽里，
  // 45° 处 (71,29) 取中段。
  assert_eq(pixel(c, 52, 20), Some(0xFF0000))
  assert_eq(pixel(c, 80, 47), Some(0xFF0000))
  assert_eq(pixel(c, 71, 29), Some(0xFF0000))
  // 反方向那半圈一个像素都没有——扫错方向、或者负扫角被补成 2π 时这里会亮
  assert_eq(pixel(c, 50, 80), None)
  assert_eq(pixel(c, 20, 50), None)
  // 圆心空着：描边不是填充
  assert_eq(pixel(c, 50, 50), None)
  // 负扫角 = 逆时针：从三点（0°）往回扫到十二点，画在半径 40 那一圈（蓝）
  @native-common.canvas_stroke_arc(
    c,
    50,
    50,
    40,
    start_deg=0.0,
    sweep_deg=-90.0,
    width=6.0,
    rgb=0x0000FF,
  )
  // 45° 处 (78, 22) 在蓝弧上；六点 (50, 90) 不在——负扫角若被 CG 直接收下，
  // 它会补成"剩下的 270°"（3 → 6 → 9 → 12 点），六点就会亮
  assert_eq(pixel(c, 78, 22), Some(0x0000FF))
  assert_eq(pixel(c, 50, 90), None)
  // 0° 扫角（进度 0%）是正常状态：什么都不画，也不报错
  @native-common.canvas_stroke_arc(
    c,
    50,
    50,
    40,
    start_deg=0.0,
    sweep_deg=0.0,
    width=6.0,
    rgb=0x00FF00,
  )
  assert_eq(pixel(c, 90, 50), None)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_destroy(c)
}

///|
/// `T109` 第二刀的像素判据：闭合多边形填充。
///
/// 清单对账看不出**y 方向**与**填充区域**——顶点参数一样，画出来的东西可能
/// 整个上下颠倒。只有像素能说话。这条钉四件事：
///
/// ①三角形 (20,20)-(80,20)-(50,60) 填的是**上半个**画面：里面 (50,30) 是
///   红，底下 (50,80) 什么都没有——顶点 y 若被翻一次，这两处正好对调；
/// ②多边形**闭合**：只给三点，第四点不用重复给，底边照样连上（(50,50) 那
///   一行在三角形内）；
/// ③顶点不足三个 = 画不出面积 → 报错（不是静默画个怪东西）。
test "画布：多边形填在上半区，闭合，顶点不足报错（T109）" {
  let c = @native-common.canvas_create()
  @native-common.canvas_begin_frame(c, 100, 100)
  fn pixel(c : @native-common.Canvas, x : Int32, y : Int32) -> Int32? {
    Some(@native-common.canvas_read_pixel(c, x, y)) catch {
      _ => None
    }
  }
  // 顶点不足三个：画不出面积，报错（不是静默画个怪东西）
  let mut raised = false
  @native-common.canvas_fill_polygon(c, [(10, 10), (20, 20)], rgb=0xFF0000) catch {
    _ => raised = true
  }
  assert_true(raised)
  // 一个朝下的三角形，占上半区
  @native-common.canvas_fill_polygon(
    c,
    [(20, 20), (80, 20), (50, 60)],
    rgb=0xFF0000,
  )
  // 三角形内部
  assert_eq(pixel(c, 50, 30), Some(0xFF0000))
  assert_eq(pixel(c, 50, 50), Some(0xFF0000))
  // 三角形下方什么都没有——y 没被翻
  assert_eq(pixel(c, 50, 80), None)
  assert_eq(pixel(c, 50, 10), None)
  // 三角形左右两侧也没有
  assert_eq(pixel(c, 10, 30), None)
  assert_eq(pixel(c, 90, 30), None)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_destroy(c)
}

///|
/// `T109` 第二刀：轮廓**不必重复首点**——最后一点自动连回第一点。
///
/// 为什么要单独钉：调用方有两种写法（重复首点 / 不重复），如果实现只认其中
/// 一种，另一种就会画出一条"少一条边"的怪形状。两种写法画出来必须**完全
/// 一样**——这才是"首尾相连"这条约定的可验形式。
///
/// 注意：**填充**路径在 CG 里天生是闭合的（`FillPath` 会自动闭合成路径），
/// 所以"闭合"这件事在填充上验不出来；能验的是"调用方给哪种写法都一样"。
test "画布：多边形轮廓不必重复首点，两种写法画出来一样（T109）" {
  let c = @native-common.canvas_create()
  @native-common.canvas_begin_frame(c, 100, 100)
  fn pixel(c : @native-common.Canvas, x : Int32, y : Int32) -> Int32? {
    Some(@native-common.canvas_read_pixel(c, x, y)) catch {
      _ => None
    }
  }
  // 不重复首点：三点
  @native-common.canvas_fill_polygon(
    c,
    [(20, 20), (80, 20), (50, 60)],
    rgb=0xFF0000,
  )
  let a1 = pixel(c, 50, 50)
  let a2 = pixel(c, 50, 30)
  let a3 = pixel(c, 50, 80)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_destroy(c)
  // 重复首点：四点（第一点再来一次）
  let c2 = @native-common.canvas_create()
  @native-common.canvas_begin_frame(c2, 100, 100)
  @native-common.canvas_fill_polygon(
    c2,
    [(20, 20), (80, 20), (50, 60), (20, 20)],
    rgb=0xFF0000,
  )
  let b1 = pixel(c2, 50, 50)
  let b2 = pixel(c2, 50, 30)
  let b3 = pixel(c2, 50, 80)
  @native-common.canvas_end_frame(c2)
  @native-common.canvas_destroy(c2)
  // 三处取样点全都一样
  assert_eq(a1, b1)
  assert_eq(a2, b2)
  assert_eq(a3, b3)
  // 而且填的确实是那块地方（不是两块都不填）
  assert_eq(a1, Some(0xFF0000))
  assert_eq(a3, None)
}

///|
/// `T109` 第二刀的 alpha 判据：半透明的多边形压在实色上，读回来是混合色。
///
/// 为什么要单独一条：`alpha` 若在 C 侧被忽略（填成不透明），画面看着"更浓"
/// 而不是"更淡"——这种错在清单对账里完全看不出来（alpha 只是参数）。
/// 读像素时半透明按 a 归一展开（见 moonui_canvas_read_pixel 段注），所以
/// 蓝半透明压在红实色上，读到的是偏紫的中间色。
test "画布：多边形的 alpha 生效，半透明压在实色上是混合色（T109）" {
  let c = @native-common.canvas_create()
  @native-common.canvas_begin_frame(c, 100, 100)
  fn pixel(c : @native-common.Canvas, x : Int32, y : Int32) -> Int32? {
    Some(@native-common.canvas_read_pixel(c, x, y)) catch {
      _ => None
    }
  }
  // 先铺一层纯红
  @native-common.canvas_fill_rect(c, 0, 0, 100, 100, rgb=0xFF0000)
  assert_eq(pixel(c, 50, 50), Some(0xFF0000))
  // 再压一层半透明蓝（alpha=128，约一半）
  @native-common.canvas_fill_polygon(
    c,
    [(10, 10), (90, 10), (50, 90)],
    rgb=0x0000FF,
    alpha=128,
  )
  let mixed = match pixel(c, 50, 30) {
    Some(v) => v
    None => abort("压上去的半透明层读不到像素")
  }
  // 混合色既不是纯红（蓝没生效）也不是纯蓝（alpha 没生效）
  assert_true(mixed != 0xFF0000)
  assert_true(mixed != 0x0000FF)
  // 蓝分量确实进去了：混合色里蓝 > 0（纯红是 0x00 蓝分量）
  assert_true((mixed & 0xFF) > 0)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_destroy(c)
}

///|
/// `T154`：**播着东西的时候**按 ⌘Q 也得退出来。
///
/// 这是 owner 2026-10-29 报的那条的判据：播着音乐按 ⌘Q 卡死不退；先暂停再马上
/// 按，卡一会儿又能退。两个缺口叠在一起：
///
/// ①`App::drive` 以前只认 Core 自己那只 `quit_requested`，而默认菜单的 ⌘Q 走的
///   是 `moonui_native_quit()`——只立 C 侧那面旗，Core 那条账一个字都不动。
/// ②`pump` 以前只在"队列里还有消息"时才去看那面旗，而 `main_step` 的返回又是
///   **进门那一刻**判定的。退出请求在 `sendEvent:` 里立起来时这一圈已经进过
///   门了，下一圈若没有原生消息`main_step` 一次都不会再被调用——旗立起来了却
///   没人再读，产品默认的 `-1` 预算下就是永久睡下去。
///
/// 判据的形状要贴住病根：**无任何输入**地跑一个 500ms 自续心跳（就是 lunamusic
/// 那拍），中途按 ⌘Q，然后断言后端把退出请求报上来了。定时账全程非空 =
/// `step` 每圈都报"有进展"，所以"没活干了"那条旁路在这里永远走不到。
///
/// 分工写清楚：**这条钉的是②**（那面旗在没人叫醒循环的时候也能被读到），
/// 手工逐圈驱动、判据自带墙钟上限，坏了就红而不是挂死。`drive` 那条条件
/// （①）由 `packages/moonui/app.mbt` 的无头判据钉——那里 mock 的
/// `quit_pending` 可控，负控制红得干净。两条合起来才是完整的 "⌘Q 能退"。
///
/// 负控制（2026-10-29 实测）：把 `poll_event` 与 `pump` 圈首那两处
/// `native_quit_requested()` 探针删掉，后端永远不报退出，撞到下面 8 秒上限，
/// 红在 `assert_true(@moonui.Backend::quit_pending(b))`。
test "原生后端：播着定时心跳时 ⌘Q 仍然退得出来（T154）" {
  // 预算给 5000ms 而不是常见的 200ms：`test_budget_ms` 参与取最小，它若比心跳的
  // 500ms 还小，循环本来就会每 200ms 自己醒一次——那正好抹掉②那个缺口（"没人
  // 再去读旗"只在**不该醒的时候**才致命）。这里要的是"除了定时账和 ⌘Q，没人
  // 叫醒循环"，所以让它大于心跳，等同于产品默认的"睡到下一个事件"。
  let b = open_backend_for_testing(5000)
  b.init()
  let app = @moonui.App(b)
  app.set_anim_clock(@native-common.native_time_ms)
  let win = app.create_window(
    "MoonUI 原生 心跳退出",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let input = @moonui.Widget::text_input(b, "")
  win.set_content(@moonui.Widget::column(b, 12.0, [input]))
  win.show()
  let _ = app.step()
  // 焦点落进输入框（`send_key_in_window` 的 -3 纪律）：⌘Q 的认领要走
  // AppKit 的 keyEquivalent，那要求 key window 上有个我们的 firstResponder。
  let dpi = @native-common.native_window_dpi(win.handle())
  let (cx, cy) = scaffold_center(input.frame(), dpi)
  assert_eq(
    @native-macos.focus_widget_in_window("MoonUI 原生 心跳退出", cx, cy),
    0,
  )
  scaffold_drain(app)
  // 500ms 自续心跳：与 lunamusic 的 `HEARTBEAT_MS` 同一拍，一直续到循环退出。
  let ticks = [0]
  let arm : (() -> Unit raise @moonui.UiError)? = {
    let mut f : (() -> Unit raise @moonui.UiError)? = None
    f = Some(fn() {
      ticks[0] = ticks[0] + 1
      // 第 2 拍（约 1 秒后）按下 ⌘Q：这时心跳链已经转过一圈，定时账非空。
      // 只发按键**不跑 step**——退不掉那半截在这里就是这个形状。
      if ticks[0] == 2 {
        let rc = @native-macos.send_key_in_window(
          "MoonUI 原生 心跳退出", "q", 8, true,
        )
        if rc != 0 {
          abort(
            "⌘Q 没投出去：send_key_in_window 报 \{rc}（-3 = 焦点不在我们的控件上）",
          )
        }
      }
      let _ = app.post_after(500, f.unwrap())
    })
    f
  }
  let _ = app.post_after(500, arm.unwrap())
  // 手摇 `drive`（不直接调 `run()`：那条没有可设的墙钟，判据坏了会挂住整轮）。
  // 循环条件与 `App::drive` 同形——**两个账**都要看，只认 Core 那条就退不出来。
  let t0 = @native-common.native_time_ms()
  while !@moonui.Backend::quit_pending(b) &&
        @native-common.native_time_ms() - t0 < 8000 {
    let _ = app.step()
  }
  let elapsed = @native-common.native_time_ms() - t0
  // 核心断言：后端真的报上来了。没报就是 owner 报的那个"卡死"。
  assert_true(@moonui.Backend::quit_pending(b))
  // 而且是在**心跳还活着的时候**报上来的——`timed` 非空说明不是靠"没活干了"
  // 那条旁路蒙对；这条同时挡住"心跳根本没跑起来"这种假绿。
  assert_true(ticks[0] >= 2)
  // 退出要快：@500ms 一拍、第 2 拍按的键，8 秒上限只用于防止判据挂死。
  assert_true(elapsed < 8000)
  b.destroy_window(win.handle())
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T129`：默认菜单——应用一行不装菜单栏，⌘Q 就能退出。认领走 AppKit 的
/// keyEquivalent（monitor 只判认领不产 KeyDown），quitClicked: 直呼
/// `moonui_native_quit` 置位 loop_ended，下一圈 main_step 返回 0。
test "原生后端：默认菜单的 ⌘Q 结束循环（T129）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 默认退出",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let input = @moonui.Widget::text_input(b, "")
  win.set_content(@moonui.Widget::column(b, 12.0, [input]))
  win.show()
  let _ = app.step()
  // 键盘归属靠焦点：先把焦点落进输入框（send_key 的 -3 纪律，同 T96 那条）
  let dpi = @native-common.native_window_dpi(win.handle())
  let (cx, cy) = scaffold_center(input.frame(), dpi)
  assert_eq(
    @native-macos.focus_widget_in_window("MoonUI 原生 默认退出", cx, cy),
    0,
  )
  scaffold_drain(app)
  // ⌘Q（mods 8 = cmd）：默认「应用」菜单认领并退出
  assert_eq(
    @native-macos.send_key_in_window("MoonUI 原生 默认退出", "q", 8, true),
    0,
  )
  let _ = app.step()
  // 循环已标成跑完：main_step 从此返回假
  assert_false(@native-common.native_main_step(false))
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T129`：默认「编辑」菜单的标准动作真生效——⌘A 全选、⌘C 复制、⌘V 粘贴
/// 全走系统 responder 链（field editor 实现 copy:/paste:/selectAll:），
/// 两个输入框之间搬一段文字，Core 一个回调都不用接。
///
/// T244（2026-11-10）：旧判据只钉「粘贴后两端相等」，而 ⌘V 读的是**系统
/// 剪贴板**——剪贴板里恰好是 "预置文字!" 时，⌘A/⌘C 全线失效也照样绿。
/// 现在开头把剪贴板写成与期望值不同的哨兵、结尾恢复用户的原内容，
/// 并在 ⌘C 之后独立读一次剪贴板，把「复制真的执行了」变成单独一格：
/// 哨兵是本测试自己写的常量，copied 变成期望值只可能是 ⌘C 写的。
/// 后台跑门禁时 AppKit 不处理菜单 keyEquivalent，脚手架
/// （adapter_native.m 的 send_key_in_window）改为直派同一个
/// sendAction:to:from:，所以这两格在有无前台时都恒可观测、都无条件断言；
/// 不再按环境分岔，也不再依赖 send_key 的返回码。
test "原生后端：默认编辑菜单的 ⌘A/⌘C/⌘V 跨输入框生效（T129）" {
  let b = open_backend_for_testing(200)
  b.init()
  // ① 哨兵：与期望值不同，外部剪贴板再也喂不进这条判据。
  let saved = b.clipboard_text()
  let sentinel = "MOONUI-T244-SENTINEL（不是预置文字）"
  let expected = "预置文字!"
  b.set_clipboard_text(sentinel)
  assert_eq(b.clipboard_text(), Some(sentinel))
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 默认编辑",
    @moonui.LogicalSize(300.0, 200.0),
  )
  let src = @moonui.Widget::text_input(b, "预置文字")
  let dst = @moonui.Widget::text_input(b, "")
  win.set_content(@moonui.Widget::column(b, 12.0, [src, dst]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let title = "MoonUI 原生 默认编辑"
  let (sx, sy) = scaffold_center(src.frame(), dpi)
  let (dx, dy) = scaffold_center(dst.frame(), dpi)
  // 先把焦点摆到源框（打字那条路自己会 makeFirstResponder）
  assert_eq(@native-macos.type_text_in_window(title, sx, sy, "!"), 0)
  let _ = app.step()
  assert_eq(src.text(), expected)
  // ⌘A 全选 + ⌘C 复制（默认「编辑」菜单，responder 链）
  assert_eq(@native-macos.send_key_in_window(title, "a", 8, true), 0)
  let _ = app.step()
  assert_eq(@native-macos.send_key_in_window(title, "c", 8, true), 0)
  let _ = app.step()
  // ② 独立一格：⌘C 之后剪贴板必须真被改写成源框的文字。
  let copied = b.clipboard_text()
  // 焦点挪到目标框，⌘V 粘贴
  assert_eq(@native-macos.focus_widget_in_window(title, dx, dy), 0)
  scaffold_drain(app)
  assert_eq(@native-macos.send_key_in_window(title, "v", 8, true), 0)
  let _ = app.step()
  let pasted = dst.text()
  // ③ 两格都无条件：哨兵 != 期望值，copied 变成期望值只可能是 ⌘C 写的；
  // 粘贴读的又正是这块被改写的剪贴板。摘掉脚手架的直派、或把哨兵换成
  // 期望值，这里都会点名红（T244 的语义负控制）。
  assert_eq(copied, Some(expected))
  assert_eq(pasted, expected)
  // 复原用户原来的复制内容（只有文本形态放得回去；断言失败时跑不到这里，
  // 与 T76 那条剪贴板测试同一形状）。
  match saved {
    None => b.set_clipboard_text("")
    Some(s) => b.set_clipboard_text(s)
  }
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T130`：装过图标的按钮，之后每次样式下发与换文字都必须保持"只画图"。
/// AppKit 在 setAttributedTitle:/setTitle: 里会把 imagePosition 从
/// NSImageOnly 悄悄重置回 NSImageOverlaps——lunamusic 走带四钮按
/// 皮肤→set_icon→（换播放态）set_text+set_icon 的顺序走完，emoji 又浮回
/// SF Symbol 上面、两套字形错位叠画（owner 截图报"前景色和背景色的位置
/// 没有契合"）。判据走 icon_pose_probe 读回真 AppKit 的字段：姿态钉在 1、
/// 图还在、图标前景跟着皮肤文字色（contentTintColor 非空）。（像素判据 mac
/// 没有确定入口——layer 底色由 AppKit 自己画，adapter.h 这条记过同一笔账。）
test "原生后端：装图后样式与换文字都不把标题叠回图标上（T130）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 图标姿态"
  let win = app.create_window(title, @moonui.LogicalSize(300.0, 200.0))
  let btn = @moonui.Widget::button(b, "▶")
  // 皮肤三件套与 lunamusic 走带钮同形：平面底 + 亮字 + 字号（样式下发走
  // attributed title 那条——正是把 imagePosition 重置掉的入口）
  let _ = btn.set_style(
    Some(
      @moonui.style(
        background=Some(@moonui.Color::rgb(0x4C, 0x86, 0xB8)),
        foreground=Some(@moonui.Color::rgb(0xF2, 0xF8, 0xFF)),
        font_size=Some(14.0),
        radius=Some(2.0),
      ),
    ),
  )
  win.set_content(@moonui.Widget::column(b, 12.0, [btn]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (cx, cy) = scaffold_center(btn.frame(), dpi)
  // 装图：姿态 NSImageOnly，图标前景取此刻 title 的亮字色
  let _ = btn.set_icon("play.fill")
  let _ = app.step()
  let (pos0, has_img0, tinted0, st0) = @native-macos.icon_pose_probe(
    title, cx, cy,
  )
  assert_eq(st0, 0)
  assert_eq(pos0, 1) // NSImageOnly
  assert_true(has_img0)
  assert_true(tinted0)
  // refresh_bar 的换播放态序列：set_text + set_icon 成对，再走一圈重排
  // （样式在 relayout 里重新下发——修复前正是这一步把姿态打回 6）
  let _ = btn.set_text("⏸")
  let _ = btn.set_icon("pause.fill")
  let _ = app.step()
  let (pos1, has_img1, tinted1, st1) = @native-macos.icon_pose_probe(
    title, cx, cy,
  )
  assert_eq(st1, 0)
  assert_eq(pos1, 1)
  assert_true(has_img1)
  assert_true(tinted1)
  // 纯样式下发（没动文字）也必须守住：模拟主题刷新一轮
  let _ = btn.set_style(
    Some(
      @moonui.style(
        background=Some(@moonui.Color::rgb(0x2B, 0x59, 0x85)),
        foreground=Some(@moonui.Color::rgb(0xF2, 0xF8, 0xFF)),
        font_size=Some(14.0),
        radius=Some(2.0),
      ),
    ),
  )
  let _ = app.step()
  let (pos2, _, _, st2) = @native-macos.icon_pose_probe(title, cx, cy)
  assert_eq(st2, 0)
  assert_eq(pos2, 1)
  // 负控制：没装图的按钮命中探针报"装了图=false"，姿态不参与
  let plain = @moonui.Widget::button(b, "纯文字")
  win.set_content(@moonui.Widget::column(b, 12.0, [plain]))
  let _ = app.step()
  let (px, py) = scaffold_center(plain.frame(), dpi)
  let (_, has_img_p, tinted_p, st_p) = @native-macos.icon_pose_probe(
    title, px, py,
  )
  assert_eq(st_p, 0)
  assert_false(has_img_p)
  assert_false(tinted_p)
  // 空标题的纯图标钮（lunamusic 模式钮那形）：attributedTitle 长度 0，
  // 取前景色不能越界——真窗上这里曾直接 NSRangeException 崩掉进程
  let only_icon = @moonui.Widget::button(b, "")
  let _ = only_icon.set_style(
    Some(
      @moonui.style(
        background=Some(@moonui.Color::rgb(0x4C, 0x86, 0xB8)),
        foreground=Some(@moonui.Color::rgb(0xF2, 0xF8, 0xFF)),
        font_size=Some(9.0),
      ),
    ),
  )
  win.set_content(
    @moonui.Widget::column(b, 12.0, [
      @moonui.Widget::sized(b, Some(24.0), Some(14.0), only_icon),
    ]),
  )
  let _ = app.step()
  let _ = only_icon.set_icon("repeat")
  let _ = app.step()
  let (ox, oy) = scaffold_center(only_icon.frame(), dpi)
  let (pos3, has_img3, _, st3) = @native-macos.icon_pose_probe(title, ox, oy)
  assert_eq(st3, 0)
  assert_eq(pos3, 1)
  assert_true(has_img3)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T141`：双击 / 右键订阅挂在**祖先容器**上时必须收得到。
///
/// owner 报"在播放列表双击和右键都没有反应"。两处缺口都在共享原生路径上，
/// 与平台无关：
/// ① `DoubleClick` 在原生后端**没有任何事件源**——C 侧照 adapter.h 的词表
///    报 kind 3（mac 的第二次按下 `clickCount>=2`），原生后端的监听闭包只译
///    右键按下与自绘面的左键 0/1，kind 3 落空（当时只有自绘后端
///    `canvas-macos` 译了它）。
/// ② 即使译出来，`set_context_menu` / `on_double_click` 走的是**直派**口：
///    原生命中反查报的是最里面那只有原生视图的控件（列表行命中的是标题
///    Label），挂在外面那圈 Row/Panel 上的订阅永远收不到。
///
/// 判据就是这两条的现实形态：面板（祖先）挂双击与右键菜单，点在它里面的
/// Label 上，两样都要真触发。负控制是"点面板外的空白"——一条都不许多。
test "原生后端：祖先容器上的双击与右键菜单，点在子控件上也真触发（T141）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 双击右键祖先"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 220.0))
  let label = @moonui.Widget::label(b, "行标题")
  // 面板是祖先、label 是子：命中反查报的是 label（原生视图），面板没有原生
  // 对象可命中——这正是 lunamusic 列表行的形状（Row/Panel 包一排 Label）。
  let row = @moonui.Widget::panel(b, label)
  win.set_content(
    @moonui.Widget::column(b, 10.0, [
      @moonui.Widget::sized(b, None, Some(24.0), row),
      @moonui.Widget::spacer(b).with_expand(true),
    ]),
  )
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let doubles : Array[String] = []
  let _ = row.with_on_double_click(fn() { doubles.push("dbl") })
  let play = @moonui.MenuItem("播放")
  let _ = play.on(fn(_) { doubles.push("menu") })
  let _ = row.set_context_menu(@moonui.Menu("行", [Item(play)]))
  let (lx, ly) = scaffold_center(label.frame(), dpi)
  // ① 双击：一对真事件（第二次按下带 clickCount 2）经监听回流成 DoubleClick，
  //    再沿冒泡走到面板上。参数是打包值 kind*8+button（adapter.h 的鼠标编码），
  //    双击左键 = 3*8+0。
  let kb = @native-macos.mouse_kind_button
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(0, 0), lx, ly, 0, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(3, 0), lx, ly, 0, 0),
    0,
  )
  scaffold_drain(app)
  assert_true(doubles.contains("dbl"))
  // ② 右键：同样落在 label 上，菜单沿冒泡在面板上弹出来（替按选第 0 项）
  doubles.clear()
  assert_eq(@native-macos.auto_pick_context_menu(50, 0), 0)
  assert_eq(@native-macos.right_click_in_window(title, lx, ly), 0)
  scaffold_drain(app)
  assert_eq(doubles, ["menu"])
  // ③ 负控制：点在面板外的空白处（面板下方那块 spacer），两样都不触发。
  //    空白处投送侧直接回 -4（adapter.h：投送侧比监听侧严一格，命中不是我们
  //    的控件就不投），所以这里连事件都进不了队列。
  doubles.clear()
  let (wx, wy) = (lx, ly + 160)
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(3, 0), wx, wy, 0, 0),
    -4,
  )
  scaffold_drain(app)
  assert_eq(doubles, [])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T209`：**三连击只产一条 `DoubleClick`，第三击回到普通按下**。
///
/// owner 报"双击切迷你偶发闪一下仍留主控"，`[mini]` 日志抓到同一次手势里
/// 顶条双击闭包连触发两回（两次 toggle 间隔 <100ms，排除两次手势）。成因在
/// mac 监听那一半：`clickCount >= 2` 把三连击的第三击（cc=3）也报成 kind 3，
/// 于是"双击 + 多 bounce 的一击"就是切进去再切出来。`T212` 起口径钉死在
/// `clickCount == 2`（mac 的词表：双击就是第二击，NSButton doubleAction 同款），
/// 同一序列的第三击顺着 kind 0 走（原生后端对非自绘面的 kind 0 不翻译，落到
/// Core 就没有事件）；偶数击的 `% 2 == 0` 中转站也被它替掉——四连击的第四击
/// （cc=4）在偶数击下又是一条双击，见 `T212` 那条。
///
/// 脚手架 kind 5 = 三连击（mac 半测试专用扩展，Windows 仍 -5）：cc=1/2/3
/// 三对按下/抬起，第一对同步投、后两对排队。负控制两条：①编码闸还在
/// （kind 5 带非左键 -5）；②三连击之后再来一发普通双击照样一条——脚手架的
/// clickCount 是每发自带的，不串味。
test "原生后端：三连击只产一条 DoubleClick，第三击回到普通按下（T209）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 三连击"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 220.0))
  let label = @moonui.Widget::label(b, "行标题")
  let row = @moonui.Widget::panel(b, label)
  win.set_content(
    @moonui.Widget::column(b, 10.0, [
      @moonui.Widget::sized(b, None, Some(24.0), row),
      @moonui.Widget::spacer(b).with_expand(true),
    ]),
  )
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let doubles : Array[String] = []
  let _ = row.with_on_double_click(fn() { doubles.push("dbl") })
  let (lx, ly) = scaffold_center(label.frame(), dpi)
  let kb = @native-macos.mouse_kind_button
  // 负控制①：kind 5 只认左键，编码闸没有为它敞开。
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(5, 1), lx, ly, 0, 0),
    -5,
  )
  // 三连击：修复前 cc=2、cc=3 两颗按下各报一条 kind 3，这里红出两条 dbl。
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(5, 0), lx, ly, 0, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(doubles, ["dbl"])
  // 负控制②：紧接着的普通双击照样一条，脚手架的 clickCount 不串味。
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(3, 0), lx, ly, 0, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(doubles, ["dbl", "dbl"])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T212`：**四连击只产一条 `DoubleClick`，且激活重放整对吞掉**。
///
/// owner 报"首次打开应用之后，双击主窗口闪一下不进迷你，后续反复双击都正常"。
/// 本机真窗复现（2026-11-05）：app 未激活时第一发双击的**第一击承担激活**，
/// macOS 把整对点击原样重放一遍——监听收到四颗 down (1,2)+(1,2)，时间戳逐位
/// 相同；偶数击规则下 cc=2、cc=2 各一条 kind 3，toggle 进+出=闪一下。第二发
/// 双击起 app 已激活、只来两颗，所以"后续都正常"。修法两层：
/// ①监听按 (timestamp, windowNumber) 与上一颗已投递的 down 对账，相同即整颗
/// 吞掉（重放的时间戳与原事件相同，真人两次按下必不相同）——脚手架同一手势
/// 里各颗 down 的时间戳因此逐颗错开 10ms，不然合成流自己撞挡；
/// ②偶数击改 `clickCount == 2`，四连击不再产第二条 DoubleClick。
///
/// 这条钉第②层的负控制：kind 6 = 四连击（cc=1/2/3/4 四对），修复前
/// cc=2、cc=4 各报一条 kind 3（红出两条 dbl），现在一条。第①层的重放挡
/// 没有脚手架入口（合成流造不出"与上一颗同刻的 down"），由真窗 A/B 记账：
/// 同一台机器修复前四颗 down/两条 toggle、修复后两颗/一条。
test "原生后端：四连击只产一条 DoubleClick（T212）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 四连击"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 220.0))
  let label = @moonui.Widget::label(b, "行标题")
  let row = @moonui.Widget::panel(b, label)
  win.set_content(
    @moonui.Widget::column(b, 10.0, [
      @moonui.Widget::sized(b, None, Some(24.0), row),
      @moonui.Widget::spacer(b).with_expand(true),
    ]),
  )
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let doubles : Array[String] = []
  let _ = row.with_on_double_click(fn() { doubles.push("dbl") })
  let (lx, ly) = scaffold_center(label.frame(), dpi)
  let kb = @native-macos.mouse_kind_button
  // 负控制：kind 6 只认左键，编码闸没有为它敞开；越界探针从 kind 6 的
  // 下一格（kind 7）拿 -5。
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(6, 1), lx, ly, 0, 0),
    -5,
  )
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(7, 0), lx, ly, 0, 0),
    -5,
  )
  // 四连击：偶数击规则下 cc=2、cc=4 两颗各报一条 kind 3，红出两条 dbl。
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(6, 0), lx, ly, 0, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(doubles, ["dbl"])
  // 紧接着的普通双击照样一条，脚手架的 clickCount 不串味。
  assert_eq(
    @native-macos.send_mouse_in_window(title, kb(3, 0), lx, ly, 0, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(doubles, ["dbl", "dbl"])
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T210`：**`show()` 的 mac 语义是 `makeKeyAndOrderFront`——后 show 的窗抢 key**。
/// owner 报"双击迷你条回主控后焦点不在主控"，机制正是它：`toggle_mini` 的还原
/// 次序是主控先 show、伴窗（歌词秀/播放列表/均衡器/桌面歌词）随后一只一只
/// show，每只都把 key 从主控手里拿走——主控在屏幕最前、键盘事件却落在伴窗上。
/// 判据两层：①换 key 的基本账（迷你藏、主控 show，key 回主控——hide→show 这
/// 半没有问题）；②机制本身（主控是 key 时再 show 一只伴窗，key 当场被拿走），
/// 第二条就是 app 侧修法"主控最后 show"的依据。
test "原生后端：show 抢 key——后 show 的窗持有焦点（T210）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let a = app.create_window("MoonUI 主控", @moonui.LogicalSize(200.0, 120.0))
  let c = app.create_window("MoonUI 伴窗", @moonui.LogicalSize(200.0, 120.0))
  let m = app.create_window("MoonUI 迷你", @moonui.LogicalSize(200.0, 120.0))
  // 每只窗垫一只 label：开场的激活点击要有处可落（app 未激活时
  // makeKeyAndOrderFront 只 orderFront 不落 key，与真用户的差别就在
  // "用户先点了一下"——这里用脚手架补上同一拍）。
  let la = @moonui.Widget::label(b, "A")
  a.set_content(@moonui.Widget::sized(b, None, Some(24.0), la))
  let lc = @moonui.Widget::label(b, "C")
  c.set_content(@moonui.Widget::sized(b, None, Some(24.0), lc))
  a.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(a.handle())
  let (ax, ay) = scaffold_center(la.frame(), dpi)
  let kb = @native-macos.mouse_kind_button
  // 激活点击：真用户双击迷你条之前 app 一定是活的，这里补同一前提。
  assert_eq(
    @native-macos.send_mouse_in_window("MoonUI 主控", kb(0, 0), ax, ay, 0, 0),
    0,
  )
  scaffold_drain(app)
  assert_eq(@native-common.native_window_is_key(a.handle()), 1)
  m.show()
  let _ = app.step()
  assert_eq(@native-common.native_window_is_key(m.handle()), 1)
  assert_eq(@native-common.native_window_is_key(a.handle()), 0)
  // toggle 回主控的形状：迷你藏、主控 show——key 回主控，这半是好的。
  m.hide()
  a.show()
  let _ = app.step()
  assert_eq(@native-common.native_window_is_key(a.handle()), 1)
  // 机制：此刻再 show 一只伴窗，key 当场被它拿走、主控失焦。
  c.show()
  let _ = app.step()
  assert_eq(@native-common.native_window_is_key(c.handle()), 1)
  assert_eq(@native-common.native_window_is_key(a.handle()), 0)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
test "原生后端：目录行走回报绝对路径（T142）" {
  // adapter.h 的行走段契约是"len 字节 UTF-8 **绝对路径**"。此前 mac 半把
  // `readdir` 的 `d_name` 直接上报，扫描入库的 path 于是成了 `夜曲.mp3` 这种
  // 裸名——装歌按相对路径找，相对的是进程当前目录，永远找不到，`start_at`
  // 逐首重试全败后 `stop_all`，列表双击看着就是"没反应"。
  //
  // 用系统目录当探针：/usr 在 mac 上恒存在且有子项，不依赖测试自建临时档。
  let kids = @native-common.native_walk_dir("/usr")
  assert_true(kids.length() > 0)
  for k in kids {
    assert_true(k.has_prefix("/usr/"))
  }
  // 打不开的目录仍然回空（不是回裸名，也不是闪退）
  assert_eq(@native-common.native_walk_dir("/no/such/dir/t142"), [])
}

///|
/// `T150` 的真窗判据：拖动时自绘圆点必须一直压在指针底下。
///
/// 报障原话是"拖动的距离越远，拖拽点就会离鼠标位置越远"。根因是两把尺不同：
/// 自绘圆点按 `W * t` 摆，而 `NSSlider` 的跟踪循环按拇指的**左缘**走
/// `t * (W - knobThickness)`。两把尺只在 0 / 中点 / 1 重合，W=368 时中段差
/// 11.55pt——离中心越远差得越多，正是"越拖越远"。
///
/// 判据以**指针**为基准（不是真拇指框：那只是跟踪循环的输出，拿它比等于让
/// 画法自己给自己判分）。探针真走一遍 `NSSliderCell` 的跟踪循环，把指针放到
/// 目标千分位，再问我们那颗点画在哪儿。两端放宽到拇指半宽（走到头后圆心被
/// 自己挡住，指针还能继续往外走，那不是漂）。
///
/// 实测：旧画法最大 11.55pt，新画法 1.94pt（剩下的那点是 AppKit 把拇指原点
/// 按半点点跳的量化）。阈值 5pt 把两者分得干干净净。
test "原生后端：拖动时圆点跟着指针走，两端之外不漂（T150）" {
  let b = open_backend_for_testing(100)
  b.init()
  let win = b.create_window(
    "MoonUI 圆点跟手",
    @moonui.LogicalSize(420.0, 120.0),
  )
  let slider = b.create_ranged_widget(@moonui.Slider, 0, 1000)
  b.attach_widget(win, slider)
  // 与 Luna 的进度条同宽（368 逻辑点）：那条的差在旧画法下最大。
  b.set_widget_bounds(
    slider,
    @moonui.LogicalRect(
      @moonui.LogicalPoint(20.0, 30.0),
      @moonui.LogicalSize(368.0, 22.0),
    ),
  )
  b.show_window(win)
  // 逐千分位扫一遍：每一格都要求圆心压在指针底下（单位是百分之一逻辑点，
  // 所以 500 = 5pt）。
  for pm = 0; pm <= 1000; pm = pm + 25 {
    let err = @native-common.native_slider_knob_probe(slider, pm)
    assert_true(err <= 500 && err >= -500)
  }
  // 负控制的形状：中点那格两把尺本来就重合，单独钉一次"这格确实严丝合缝"，
  // 免得整条判据被一个恒真的读数蒙过去。
  let mid = @native-common.native_slider_knob_probe(slider, 500)
  assert_true(mid <= 50 && mid >= -50)
  b.destroy_window(win)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T157` 的真窗判据：在轨道上**点一下**，圆点必须当场落在点击处。
///
/// owner 报的是"点一下进度条，它只走一部分；鼠标再移动一段，才走到实际点击
/// 的位置"。根因不在我们那条跟踪循环里，而在**画**：AppKit 处理"点轨道"的
/// 语义是"值立刻跳到点击处、拇指用约 270ms 的动画滑过去"，`knobRectFlipped:`
/// 在这整段里返回的是**动画途中**那个框。我们只在 action 那一帧画一次、之后
/// 没有任何人再标脏（`sliderMoved:` 里那一发 `displayIfNeeded` 只画这一帧），
/// 于是圆点钉在动画的中途——正好是"只走了一部分"。鼠标一动又是一颗 action，
/// 那一帧框已落定，于是"恢复正常"。
///
/// 判据以**点击处**为基准（不是真拇指框：那正是被动画带着走的量）。起点先摆
/// 到 22.6% 并等动画落定，再在 68% 处按下——按下之后立刻取值，不给动画收尾的
/// 机会；推进 runloop 之后再问，缺陷就自己藏起来了。
///
/// 负控制实跑过（2026-10-29）：把 `moonui_native_slider_knob_cx` 里那条 1pt
/// 一致性判据删成无条件 `*out = NSMidX(kr)`，本格当场红，读数 `-160.74`——
/// 与修前手工测量的一字不差。**跑之前必须先 `moon clean`**：moon 不把平台 C
/// 当测试目标的输入，`.m` 改了不会重链测试二进制，不 clean 就会跑上一版 C 并
/// 报假绿（同日 A/B 实证：同一处改坏，不 clean 绿、clean 红。详见 AGENTS.md
/// 的 Tooling 一节）。
///
/// 修前实测：226→680 差 **-160.74pt**，0→900 差 -319.20pt，900→100 差
/// +284.70pt。修后三格都是 0.00pt。阈值 5pt 把两者分得干干净净。
test "原生后端：点轨道时圆点当场落在点击处，不等拇指动画（T157）" {
  let b = open_backend_for_testing(100)
  b.init()
  let win = b.create_window(
    "MoonUI 点轨道落点",
    @moonui.LogicalSize(420.0, 120.0),
  )
  let slider = b.create_ranged_widget(@moonui.Slider, 0, 1000)
  b.attach_widget(win, slider)
  // 与 Luna 的进度条同宽（368 逻辑点）：那条的偏差异在旧画法下最大。
  b.set_widget_bounds(
    slider,
    @moonui.LogicalRect(
      @moonui.LogicalPoint(20.0, 30.0),
      @moonui.LogicalSize(368.0, 22.0),
    ),
  )
  b.show_window(win)
  // 四档，含"往前跳一大段""往回跳""小幅跳"三种形状（单位都是千分位）。
  let jumps : Array[(Int32, Int32)] = [
    (226, 680),
    (0, 900),
    (900, 100),
    (500, 620),
  ]
  for pair in jumps {
    let (from_pm, to_pm) = pair
    let err = @native-common.native_slider_click_probe(slider, from_pm, to_pm)
    assert_true(err <= 500 && err >= -500)
  }
  // 负控制的形状：跳得越远，旧画法错得越多。单独钉一次大跳确实严丝合缝，
  // 免得整条判据被一串恒真的小幅读数蒙过去。
  let big = @native-common.native_slider_click_probe(slider, 0, 900)
  assert_true(big <= 50 && big >= -50)
  // 稳态不受影响：那条跟踪判据（`T150`）在同一个滑块上仍要全绿——修法只在
  // "框与按值算的位置对不上"时才接管，静置时读到的一直是框。
  for pm = 0; pm <= 1000; pm = pm + 50 {
    let err = @native-common.native_slider_knob_probe(slider, pm)
    assert_true(err <= 500 && err >= -500)
  }
  b.destroy_window(win)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T151` 的真窗判据：拖动中改文案，**原生帧**必须当场跟上，不许等 `App::step`。
///
/// owner 报的现场：音量先拖到 0%、松手，再往回拖，百分比就只剩数字、`%` 没了。
/// 归因不是"容器太窄"（设计给的 30 一直装得下最宽的 `100%`），是**帧落后于
/// 文案**：滑块的 `Change` 走实时直达（`T149`），handler 里 `set_text` 只标脏；
/// 重排却在 `App::step` 的 `flush_layout`，而整段拖动跑在 `NSSlider` 自己的模态
/// 跟踪循环里，`step` 一圈都转不动。拖到 0% 时文案变短、松手后 step 才把帧缩到
/// 短文案的宽；再往回拖文案变长，帧仍是那个窄的，尾巴被裁。
///
/// 修法是 `App()` 装的 `live_dispatch` 处理器里 `dispatch` 之后补
/// `flush_layout()`。这条判据就贴在"补没补"上：
/// ①真实点击滑块轨道（`send_mouse_in_window`，AppKit 的值立刻跳到点击处、action
///   在这次 `sendEvent` 里发出——跟踪循环正是 `step` 转不动的那段）；
/// ②点击之后**一次 `app.step()` 都不调**，直接读原生帧；
/// ③原生帧宽必须已经是新文案的固有宽（`Backend::widget_intrinsic_size`），且比
///   点击前的窄帧（`0%`）宽。
///
/// 修前红在 ③：`label.text()` 已经是 `98%`，原生帧还停在 `0%` 那一档的宽度上，
/// `close_to(after, intrinsic)` 与 `after > before` 同时不成立。负控制不需要另加
/// 一条，这两个断言本身就是两面——文案变了而帧没变，必红其一。
test "原生后端：拖动中改文案，原生帧当场跟上（T151）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 拖动改文案"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 120.0))
  let slider = @moonui.Widget::slider(b, 0, 1000)
  // 与 Luna 的读数列同一个形状：文案是滑块的函数，短文案（`0%`）与长文案
  // （三位数 + `%`）固有宽不同——帧跟不上就以"裁掉尾巴"的形式露出来。
  let label = @moonui.Widget::label(b, "0%")
  let _ = slider.with_on_change(fn() raise @moonui.UiError {
    let v = slider.value()
    label.set_text(((v * 100 + 500) / 1000).to_string() + "%")
  })
  win.set_content(@moonui.Widget::row(b, 8.0, [slider, label]))
  win.show()
  let _ = app.step()
  let lh = match label.handle() {
    Some(h) => h
    None => abort("label 没有句柄")
  }
  let before = @moonui.Backend::widget_bounds(b, lh)
  let intr0 = @moonui.Backend::widget_intrinsic_size(b, lh)
  assert_eq(label.text(), "0%")
  assert_eq(slider.value(), 0)
  assert_true(close_to(before.size.width, intr0.width))
  // ①真实点击轨道右侧（约 98%）。按下那一颗与配套的抬起都在这一次调用里，
  // AppKit 的跟踪循环把它们取完——这段 `step` 一圈都转不动。
  let dpi = @native-common.native_window_dpi(win.handle())
  let f = slider.frame()
  let x = scaffold_px(f.origin.x + f.size.width * 0.98, dpi)
  let y = scaffold_px(f.origin.y + f.size.height / 2.0, dpi)
  assert_eq(
    @native-macos.send_mouse_in_window(
      title,
      @native-macos.mouse_kind_button(0, 0),
      x,
      y,
      0,
      0,
    ),
    0,
  )
  // ②这之后一次 `app.step()` 都不调。值变了、handler 真跑了，才算真的经过了
  // 那条实时通道——句柄没接上时这里先红，不会让下面的帧断言空转。
  let v = slider.value()
  assert_true(v > 500)
  assert_eq(label.text(), ((v * 100 + 500) / 1000).to_string() + "%")
  // ③原生帧必须当场长到新文案的固有宽。
  let after = @moonui.Backend::widget_bounds(b, lh)
  let intr1 = @moonui.Backend::widget_intrinsic_size(b, lh)
  assert_true(after.size.width > before.size.width + 0.5)
  assert_true(close_to(after.size.width, intr1.width))
  b.destroy_window(win.handle())
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T152`：定时投递在**产品默认预算**（`-1`，一觉睡到下一个原生事件）下
/// 也能按自己的节奏醒来。
///
/// 这条是真窗判据里唯一一条"不碰鼠标、不碰键盘、没有任何输入"的——正是
/// owner 报的那个场景：播着音乐，窗口内容好几秒才刷新一次，有时十几秒。
/// 病根是心跳靠 `post_task` 自续，而"下一圈"在真后端上等于"下一个原生
/// 事件"：没人动就没圈子，任务全饿着。`post_after` 把到期时刻折成
/// `poll_event` 的等待上限，循环于是按定时账自己醒。
///
/// 判据分两半，缺一不可：
/// ①**真的醒过来了**——五拍 100ms 的链在无输入下跑完，且总耗时落在
///   [400, 3000]ms（下界挡住"没等就返回"的忙转，上界挡住"根本没醒"）；
/// ②**每一觉都是睡过去的，不是空转**——圈数不得多于 12。睡够五觉只要
///   ~6 圈；`poll_event` 若退回 8ms 切片空转，同样的 400ms 要跑 50 圈。
/// 负控制：把 `post_after` 换回 `post_task`（旧心跳的写法），第一圈就睡满
/// 下面这个 `for_testing` 预算，`ticks` 一条都不会有——判据红在条数上，
/// 不会静默通过，也不会把整轮挂死。
test "原生后端：无任何输入时定时投递按自己的节奏醒来（T152）" {
  // 预算用 10s 而不是产品默认的 -1：判据要能**红**，不能挂住整轮。10s 对
  // 100ms 的定时章等同于"睡到下一个事件"，两头都留了极大的余量。
  let b = open_backend_for_testing(10000)
  b.init()
  let app = @moonui.App(b)
  app.set_anim_clock(@native-common.native_time_ms)
  let win = app.create_window(
    "MoonUI 定时投递",
    @moonui.LogicalSize(200.0, 100.0),
  )
  win.set_content(@moonui.Widget::label(b, "tick"))
  win.show()
  let ticks : Array[Int32] = []
  let mut done = false
  let t0 = @native-common.native_time_ms()
  let tick : (() -> Unit raise @moonui.UiError)? = {
    let mut arm : (() -> Unit raise @moonui.UiError)? = None
    arm = Some(fn() {
      ticks.push(@native-common.native_time_ms() - t0)
      if ticks.length() < 5 {
        let _ = app.post_after(100, arm.unwrap())
      } else {
        done = true
        app.quit()
      }
    })
    arm
  }
  let _ = app.post_after(100, tick.unwrap())
  // 圈数与墙钟双截止：3000ms 是"根本没醒"的兜底（别把测试挂住）。
  //
  // 每一圈最多消费一条事件（`scaffold_drain` 那条注释量的同一件事），所以
  // 桌面上的物理光标划过窗口时，那一圈会立刻返回而**不算忙转**。这类噪声
  // 事件逐条记账，判据按"底圈数 + 噪声数"算——2026-11-03 就是拿硬上限 12
  // 判红过一次（日志里光标在窗口内划了一串 `MouseMove`）。
  let noise : Array[@moonui.Event] = []
  let _ = app.on_event(win.target(), fn(ev) { noise.push(ev) })
  let mut steps = 0
  while !done && @native-common.native_time_ms() - t0 < 3000 {
    let _ = app.step()
    steps = steps + 1
  }
  let total = @native-common.native_time_ms() - t0
  assert_eq(ticks.length(), 5)
  // ①真的醒过来了，且不是空转：五拍 100ms 最早也要 400ms
  assert_true(total >= 400)
  assert_true(total <= 3000)
  // ②每一觉都是睡过去的，不是空转。这一条不能写成"单圈最短耗时 ≥ 半拍"：
  // 真窗口随时可能自己冒事件（首次绘制、焦点、光标），那一圈本来就该立刻
  // 返回，拿最短值当判据会把"正常的一个事件"误判成忙转。真正的区别是**圈
  // 数**：睡够五觉只需要 ~6 圈，忙转（8ms 切片）同样 400ms 里要跑 50 圈。
  // 12 圈的底数 + 噪声条数，掉到切片档（50 圈、噪声个位数）照样红。
  assert_true(steps <= 12 + noise.length())
  b.destroy_window(win.handle())
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
test "渲染后端：P0 解析与默认（T99-B 缝）" {
  // 解析：metal / cg / coregraphics / 未知 / auto（整型码：Auto=0/CG=1/Metal=2）
  assert_eq(@native-macos.render_backend_parse("metal"), 2)
  assert_eq(@native-macos.render_backend_parse("cg"), 1)
  assert_eq(@native-macos.render_backend_parse("coregraphics"), 1)
  assert_eq(@native-macos.render_backend_parse("garbage"), 0)
  assert_eq(@native-macos.render_backend_parse("auto"), 0)
  // 默认（无 env）解析为 CoreGraphics（§52 严格路径，P0 全 CG）
  assert_eq(@native-macos.render_backend_resolve(), 1)
}

// T190 P1：Metal 光栅器验证用的像素容差辅助（CG 严格路径仍用 assert_eq 逐位，
// 这条只给 Metal 的逐像素漂移留 ±tol/255 的余量，符合"CG 严格 + Metal 容差冒烟"的
// CI 策略）。canvas_read_pixel 返回 Int（24 位 RGB），-1 表示读不到。

///|
fn metal_pixel_diff(a : Int32, b : Int32) -> Int32 {
  let d = a - b
  if d < 0 {
    -d
  } else {
    d
  }
}

///|
/// 逐通道比色（容差 ±tol/255）。像素按 0xRRGGBB 打包（R 高字节、B 低字节，
/// 与 C 侧 read_pixel 一致）；用整除/取模取通道，避开已弃用的按位运算符。
fn metal_assert_pixels_close(
  actual : Int32,
  expected : Int32,
  tol : Int32,
) -> Unit raise {
  assert_true(actual != -1)
  assert_true(
    metal_pixel_diff(actual / 65536 % 256, expected / 65536 % 256) <= tol,
  )
  assert_true(metal_pixel_diff(actual / 256 % 256, expected / 256 % 256) <= tol)
  assert_true(metal_pixel_diff(actual % 256, expected % 256) <= tol)
}

///|
/// T190 收口（2026-11-08）：五条 Metal 容差冒烟在无 GPU 的 headless runner 上
/// 是**有意跳过**的，但原来的 `if !metal_available() { return }` 是静默的——
/// `Total tests: 86, passed: 86` 看不出这五条到底跑没跑，「判据不可观测」
/// 正是本仓反复吃过亏的那类问题。这里把跳过写成一行标记：日志里数得出
/// 本轮有几条 Metal 判据没跑，又不改变「无 GPU 不红」这条既定设计。
/// 有 GPU 时零输出，判据照旧真跑；别把标记当成失败，也别把它删回去。
fn metal_smoke_skip(name : String) -> Bool {
  if @native-macos.metal_available() {
    false
  } else {
    println("T190 Metal 容差冒烟跳过（无 GPU）：\{name}")
    true
  }
}

///|
/// T190 P1：Metal 光栅器真画实心矩形 + clip + 帧间保留（容差冒烟）。
/// 无 GPU 的 headless 环境（moonui_metal_available()==false）直接跳过，不红。
/// 关键：Metal 的 read_pixel 在 present 之后才有数据（c->data 由 GPU 回读填充），
/// 故所有读像素都在 present 之后。
test "渲染后端：Metal 光栅器真画实心矩形与 clip（T190 P1 容差冒烟）" {
  if metal_smoke_skip("P1") {
    return
  }
  let c = @native-common.canvas_create_with_backend(2) // Metal=2
  let title = @utf8.encode("Metal 渲染探针")
  let win = probe_window_new(title, title.length(), 200, 120)
  assert_true(win != 0L)
  @native-common.canvas_attach_window(c, win)
  // ① 开帧画满幅红底，present 后读——不透明实心，容许驱动 1~2/255 漂移
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0xFF0000)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 100, 60),
    0xFF0000,
    2,
  )
  // ② 换一帧：左上角画绿块，其余保持红底——验证 load 保留上一帧 + fill 累积
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 40, 40, radius=0.0, rgb=0x00FF00)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 20, 20),
    0x00FF00,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 150, 90),
    0xFF0000,
    2,
  )
  // ③ clip 验证：clip 一个区域再画蓝，区域外不应变蓝（区域外仍是上一帧的红底）
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_clip_rect(c, 0, 0, 40, 40)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x0000FF)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 20, 20),
    0x0000FF,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 150, 90),
    0xFF0000,
    2,
  )
  @native-common.canvas_destroy(c)
  probe_window_destroy(win)
}

///|
/// T396：运行时切换渲染后端（CG→Metal→CG 往返）。先按 CoreGraphics 建画布
/// 画红底，`canvas_set_backend` 翻到 Metal 画绿块（同尺寸复用位图，验 data 交接
/// 与 GPU 光栅），再翻回 CG 画蓝块（验 Metal 资源释放、CG 重建不炸）。每段
/// present 后读像素，与 T190 同一条容差口径；无 GPU 照样跳过（不红）。
test "渲染后端：运行时 set_backend 往返切换（T396）" {
  if metal_smoke_skip("T396") {
    return
  }
  let c = @native-common.canvas_create_with_backend(1) // CoreGraphics=1，确定性起点
  let title = @utf8.encode("Metal 切换探针")
  let win = probe_window_new(title, title.length(), 200, 120)
  assert_true(win != 0L)
  @native-common.canvas_attach_window(c, win)
  // ① 默认（CG）：红底
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0xFF0000)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 100, 60),
    0xFF0000,
    2,
  )
  // ② 切到 Metal：绿块（同尺寸复用位图——验证切换后光栅器真换了）
  @native-common.canvas_set_backend(c, @native-common.RenderBackend::Metal)
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x00FF00)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 100, 60),
    0x00FF00,
    2,
  )
  // ③ 切回 CG：蓝块（Metal 资源已释放、CG 重建不炸）
  @native-common.canvas_set_backend(
    c,
    @native-common.RenderBackend::CoreGraphics,
  )
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x0000FF)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 100, 60),
    0x0000FF,
    2,
  )
  @native-common.canvas_destroy(c)
  probe_window_destroy(win)
}

///|
/// T190 P2：Metal 光栅器补齐的几何命令（圆角矩形 / line / stroke_arc /
/// fill_polygon / translate + save·restore）。与 P1 同一条容差冒烟策略。
/// 每段都先铺满黑底再画目标：Metal 走"帧间 load 保留"，不清底的话上一段的
/// 像素会被当成本段的期望值读错。
test "渲染后端：Metal 光栅器补齐几何命令（T190 P2 容差冒烟）" {
  if metal_smoke_skip("P2") {
    return
  }
  let c = @native-common.canvas_create_with_backend(2) // Metal=2
  let title = @utf8.encode("Metal 几何探针")
  let win = probe_window_new(title, title.length(), 200, 120)
  assert_true(win != 0L)
  @native-common.canvas_attach_window(c, win)

  // ① 圆角矩形：中心与上边直线段是面色，左上角被切掉（落到黑底）。
  //    radius=10 逻辑像素 → 圆角圆心 (30,30)、半径 10；(21,21) 到圆心 12.7 > 10。
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x000000)
  @native-common.canvas_fill_rect(c, 20, 20, 60, 40, radius=10.0, rgb=0xFF0000)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 50, 40),
    0xFF0000,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 50, 21),
    0xFF0000,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 21, 21),
    0x000000,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 79, 59),
    0x000000,
    2,
  )

  // ② 水平线：宽 4 → y ∈ [98,102]；中线是绿的，上方 10px 处仍是黑底。
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x000000)
  @native-common.canvas_line(c, 10, 100, 190, 100, width=4.0, rgb=0x00FF00)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 100, 100),
    0x00FF00,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 100, 90),
    0x000000,
    2,
  )

  // ③ 斜线：45° 那条，验证带宽是沿法线展开的（正上方不是线，正对角线上才是）。
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x000000)
  @native-common.canvas_line(c, 20, 20, 60, 60, width=4.0, rgb=0x0000FF)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 40, 40),
    0x0000FF,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 60, 20),
    0x000000,
    2,
  )

  // ④ 弧：圆心 (150,60)、r=30、0°→90°（三点钟顺时针到六点钟）。两端与中段
  //    在弧上，圆心与 315° 那一侧（没有画到的象限）是黑的。
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x000000)
  @native-common.canvas_stroke_arc(
    c,
    150,
    60,
    30,
    start_deg=0.0,
    sweep_deg=90.0,
    width=6.0,
    rgb=0x0000FF,
  )
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 180, 60),
    0x0000FF,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 171, 81),
    0x0000FF,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 150, 90),
    0x0000FF,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 150, 60),
    0x000000,
    2,
  )

  // ⑤ 凹多边形（C 形，凹口朝右）：缺口里那个点必须是黑的——三角扇从 (10,10)
  //    出发会把 (50,40) 填进去（那个点在扇形的第四个三角形里），只有耳切
  //    才留得住缺口。L 形/五边形那类对 p0 是星形的画不出区别，别拿它们验。
  let notch : Array[(Int32, Int32)] = [
    (10, 10),
    (70, 10),
    (70, 30),
    (30, 30),
    (30, 50),
    (70, 50),
    (70, 70),
    (10, 70),
  ]
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x000000)
  @native-common.canvas_fill_polygon(c, notch, rgb=0xFF0000)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 20, 20),
    0xFF0000,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 50, 20),
    0xFF0000,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 20, 40),
    0xFF0000,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 50, 60),
    0xFF0000,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 50, 40),
    0x000000,
    2,
  )

  // ⑥ translate 与 save/restore：平移累积进 CTM，restore 之后回到 save 那一刻
  //    的偏移（外层那 50,20 仍在，因为 save 发生在它之后）。这里**两条绘制路径
  //    各画一笔**——矩形走 P1 的 TriangleStrip，线走 P2 的三角化，它们的顶点
  //    各自要加一次 CTM，少加一条这条判据就抓不住（负控制实测过）。
  @native-common.canvas_begin_frame(c, 200, 120)
  @native-common.canvas_fill_rect(c, 0, 0, 200, 120, radius=0.0, rgb=0x000000)
  @native-common.canvas_translate(c, 50, 20)
  @native-common.canvas_fill_rect(c, 0, 10, 20, 20, radius=0.0, rgb=0xFF0000)
  @native-common.canvas_line(c, 0, 0, 20, 0, width=4.0, rgb=0x00FFFF)
  @native-common.canvas_save(c)
  @native-common.canvas_translate(c, 0, 40)
  @native-common.canvas_line(c, 0, 0, 20, 0, width=4.0, rgb=0x00FF00)
  @native-common.canvas_restore(c)
  @native-common.canvas_line(c, 0, 0, 20, 0, width=4.0, rgb=0xFF00FF)
  @native-common.canvas_end_frame(c)
  @native-common.canvas_present(c)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 10, 10),
    0x000000,
    2,
  )
  // restore 之后画的品红线回到 (50,20)-(70,20)，把先画的青线盖掉
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 60, 20),
    0xFF00FF,
    2,
  )
  // 红块在 (50,30)-(70,50)：strip 路径的 CTM
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 60, 30),
    0xFF0000,
    2,
  )
  // save 里那笔 translate 生效过一次：绿线在 (50,60)-(70,60)，三角化路径的 CTM
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(c, 60, 60),
    0x00FF00,
    2,
  )
  @native-common.canvas_destroy(c)
  probe_window_destroy(win)
}

///|
/// 扫画布上的"墨迹"（非白像素）包围盒与数量，供 P3 的 CG↔Metal 结构对账。
fn metal_text_ink(
  c : @native-common.Canvas,
  w : Int32,
  h : Int32,
) -> (Int32, Int32, Int32, Int32, Int32) raise @moonui.UiError {
  let mut minx = w
  let mut miny = h
  let mut maxx = -1
  let mut maxy = -1
  let mut count = 0
  for y in 0..<h {
    for x in 0..<w {
      let px = @native-common.canvas_read_pixel(c, x, y)
      if px >= 0 && px != 0xFFFFFF {
        count += 1
        if x < minx {
          minx = x
        }
        if x > maxx {
          maxx = x
        }
        if y < miny {
          miny = y
        }
        if y > maxy {
          maxy = y
        }
      }
    }
  }
  (minx, miny, maxx, maxy, count)
}

///|
/// T190 P3：Metal 字形图集画字。结构对账（对 CG 参照）：同一段文字同字号同位置
/// 画两遍，①墨迹包围盒逐边 ±4px；②包围盒竖向四等分**逐带墨迹量**在同一档
/// （±50% + 绝对余量 30px）。②是第一轮负控制喂出来的判据洞补丁：UV v 翻转
/// （字形上下颠倒）只镜像字形**内部**的墨迹分布，包围盒几乎不动（g 的下延钩
/// 翻上去之后与碗占的高度差不多），bbox 分不出正倒——分带量才分得出来。
/// 无 GPU 跳过。
test "渲染后端：Metal 字形图集画字与 CG 结构等价（T190 P3 容差冒烟）" {
  if metal_smoke_skip("P3") {
    return
  }
  let title = @utf8.encode("Metal 文字探针")
  let win = probe_window_new(title, title.length(), 220, 140)
  assert_true(win != 0L)
  let cg = @native-common.canvas_create_with_backend(1) // CoreGraphics=1
  let mt = @native-common.canvas_create_with_backend(2) // Metal=2
  @native-common.canvas_attach_window(mt, win)
  // CG 路径的 c->data 在 end_frame 就落好（CPU 光栅），不需要 present；
  // Metal 必须先 present 回读到 c->data 才有像素（P1 那条已知）。
  @native-common.canvas_begin_frame(cg, 220, 140)
  @native-common.canvas_fill_rect(cg, 0, 0, 220, 140, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_draw_text(cg, "p", 20, 10, 60.0, rgb=0x000000)
  @native-common.canvas_end_frame(cg)
  @native-common.canvas_begin_frame(mt, 220, 140)
  @native-common.canvas_fill_rect(mt, 0, 0, 220, 140, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_draw_text(mt, "p", 20, 10, 60.0, rgb=0x000000)
  @native-common.canvas_end_frame(mt)
  @native-common.canvas_present(mt)
  let (cx0, cy0, cx1, cy1, ccount) = metal_text_ink(cg, 220, 140)
  let (mx0, my0, mx1, my1, mcount) = metal_text_ink(mt, 220, 140)
  // 墨迹真的画出来了（两条路都得有字）
  assert_true(ccount > 30)
  assert_true(mcount > 30)
  // 包围盒逐边 ±4px：位置、大小、上下延全部对得上
  let tol = 4
  assert_true((cx0 - mx0).abs() <= tol) // 左
  assert_true((cy0 - my0).abs() <= tol) // 顶（上延）
  assert_true((cx1 - mx1).abs() <= tol) // 右（advance 总宽）
  assert_true((cy1 - my1).abs() <= tol) // 底（g/j 的下延）
  // 墨迹量同一数量级（AA 风格差异许一半到两倍）
  assert_true(mcount * 2 >= ccount && ccount * 2 >= mcount)
  // 像素级窗口匹配：把两帧抓进数组，对 CG 的每个墨迹像素，看 Metal 在
  // ±2px 窗内是否也有墨迹，匹配率 ≥ 3/4。这是第四轮负控制喂出来的判据
  // 形态：粗带与行剖面都分不出"字形上下颠倒"——镜像在各字自身 bbox 里
  // 质量守恒（g 的下延钩翻到碗顶的位置，行墨迹量几乎一样，实测翻转后
  // 带量只差 2px、最优平移残差 75 vs 正常 65 还更小），只有"每个墨迹
  // 点在不在它该在的位置"才分得开。
  let ux0 = if cx0 < mx0 { cx0 } else { mx0 }
  let uy0 = if cy0 < my0 { cy0 } else { my0 }
  let ux1 = if cx1 > mx1 { cx1 } else { mx1 }
  let uy1 = if cy1 > my1 { cy1 } else { my1 }
  let cimg : Array[Bool] = []
  let mimg : Array[Bool] = []
  for y in uy0..<=uy1 {
    for x in ux0..<=ux1 {
      let cp = @native-common.canvas_read_pixel(cg, x, y)
      cimg.push(cp >= 0 && cp != 0xFFFFFF)
      let mp = @native-common.canvas_read_pixel(mt, x, y)
      mimg.push(mp >= 0 && mp != 0xFFFFFF)
    }
  }
  let bw = ux1 - ux0 + 1
  let bh = uy1 - uy0 + 1
  let mut matched = 0
  for y in 0..<bh {
    for x in 0..<bw {
      if cimg[y * bw + x] {
        let mut found = false
        let mut dy = -2
        while dy <= 2 && !found {
          let mut dx = -2
          while dx <= 2 && !found {
            let yy = y + dy
            let xx = x + dx
            if yy >= 0 && yy < bh && xx >= 0 && xx < bw && mimg[yy * bw + xx] {
              found = true
            }
            dx += 1
          }
          dy += 1
        }
        if found {
          matched += 1
        }
      }
    }
  }
  // 对照组：把 CG 的图上下翻转再匹配一遍。Metal 若上下颠倒，与翻转 CG 的
  // 匹配率会反超与正立 CG 的匹配率（判据符号反转必红）。
  let cimg_flip : Array[Bool] = []
  for y in 0..<bh {
    for x in 0..<bw {
      cimg_flip.push(cimg[(bh - 1 - y) * bw + x])
    }
  }
  let mut matched_flip = 0
  for y in 0..<bh {
    for x in 0..<bw {
      if cimg_flip[y * bw + x] {
        let mut found = false
        let mut dy = -2
        while dy <= 2 && !found {
          let mut dx = -2
          while dx <= 2 && !found {
            let yy = y + dy
            let xx = x + dx
            if yy >= 0 && yy < bh && xx >= 0 && xx < bw && mimg[yy * bw + xx] {
              found = true
            }
            dx += 1
          }
          dy += 1
        }
        if found {
          matched_flip += 1
        }
      }
    }
  }
  // 正立匹配必须显著高于翻转匹配（margin = 总墨迹的 1/12；实测正常
  // 419 vs 370 = +49，翻转实现会变成 -49，符号反转必红）。
  assert_true(matched - matched_flip >= ccount / 12)
  // 文本区外的角仍是白底（没有把整个 quad 当矩形画）
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(mt, 5, 5),
    0xFFFFFF,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(mt, 210, 130),
    0xFFFFFF,
    2,
  )
  // 再画一帧（命中图集缓存的路径）：换个位置再画一次，同样有墨迹——
  // 图集查得回来，不是只有首帧能画
  @native-common.canvas_begin_frame(mt, 220, 140)
  @native-common.canvas_fill_rect(mt, 0, 0, 220, 140, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_draw_text(mt, "gjk", 60, 30, 24.0, rgb=0x0000FF)
  @native-common.canvas_end_frame(mt)
  @native-common.canvas_present(mt)
  let (_, _, _, _, recount) = metal_text_ink(mt, 220, 140)
  assert_true(recount > 30)
  @native-common.canvas_destroy(cg)
  @native-common.canvas_destroy(mt)
  probe_window_destroy(win)
}

///|
/// 横向平均取色（吸收 CG 渐变的抖动噪声）：CG 的 CGGradient 画 8 位目标时
/// **带抖动**——单像素可偏十几/255（实测 y=70 的 B 通道单点 101，同行均值
/// 仍在 ~131），均值才是真值；Metal 无抖动、逐像素精确。返回 (r, g, b)
/// 三个 0..255 的横向均值。
fn metal_avg_rgb(
  c : @native-common.Canvas,
  x0 : Int32,
  x1 : Int32,
  y : Int32,
) -> (Int32, Int32, Int32) raise {
  let mut r = 0
  let mut g = 0
  let mut b = 0
  for x in x0..<=x1 {
    let p = @native-common.canvas_read_pixel(c, x, y)
    assert_true(p >= 0)
    r += p / 65536 % 256
    g += p / 256 % 256
    b += p % 256
  }
  let n = x1 - x0 + 1
  (r / n, g / n, b / n)
}

///|
/// 均值逐通道对账（容差 ±tol/255）。
fn metal_assert_avg_close(
  actual : (Int32, Int32, Int32),
  expected : Int32,
  tol : Int32,
) -> Unit raise {
  let (r, g, b) = actual
  assert_true(metal_pixel_diff(r, expected / 65536 % 256) <= tol)
  assert_true(metal_pixel_diff(g, expected / 256 % 256) <= tol)
  assert_true(metal_pixel_diff(b, expected % 256) <= tol)
}

///|
/// T190 P4：Metal 线性渐变（stops 拆条带 + 逐顶点颜色）。对 CG 参照比横向
/// 均值，且双方都对**解析值**比——期望值按**像素中心**的渐变轴位置分段
/// 线性插值算（Metal 逐像素精确到这个值；CG 均值吸收抖动后同归此值）。
/// **四分之一处（黄）是判据的牙口**：若实现只拿顶点色把两端（红→蓝）一路
/// 插到底，四分之一处会是紫色；正确的分段插值是红绿各半的黄。另有两段
/// pad 判据（stops 不盖满 0..1 时轴外用端点色——CG 的 draw 选项 0 语义）
/// 与一段 translate 判据。无 GPU 跳过。
test "渲染后端：Metal 线性渐变与 CG 同色（T190 P4 容差冒烟）" {
  if metal_smoke_skip("P4") {
    return
  }
  let title = @utf8.encode("Metal 渐变探针")
  let win = probe_window_new(title, title.length(), 150, 130)
  assert_true(win != 0L)
  let cg = @native-common.canvas_create_with_backend(1) // CoreGraphics=1
  let mt = @native-common.canvas_create_with_backend(2) // Metal=2
  @native-common.canvas_attach_window(mt, win)
  // ① 三 stop 全程渐变：矩形 (10,10,100,80)，红→绿→蓝。均值采样 x ∈
  //    [15,105]（避开左右边缘），期望值按像素中心算：
  //    y=10 → (252,3,0)；y=30 → 黄 (124,131,0)；y=50 → (0,252,3)；
  //    y=70 → 青 (0,124,131)；y=89 → (0,3,252)。
  @native-common.canvas_begin_frame(cg, 150, 130)
  @native-common.canvas_fill_rect(cg, 0, 0, 150, 130, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_fill_linear(cg, 10, 10, 100, 80, [
    (0.0, 0xFF0000),
    (0.5, 0x00FF00),
    (1.0, 0x0000FF),
  ])
  @native-common.canvas_end_frame(cg)
  @native-common.canvas_begin_frame(mt, 150, 130)
  @native-common.canvas_fill_rect(mt, 0, 0, 150, 130, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_fill_linear(mt, 10, 10, 100, 80, [
    (0.0, 0xFF0000),
    (0.5, 0x00FF00),
    (1.0, 0x0000FF),
  ])
  @native-common.canvas_end_frame(mt)
  @native-common.canvas_present(mt)
  let samples : Array[(Int32, Int32)] = [
    (10, 0xFC0300),
    (30, 0x7C8300),
    (50, 0x00FC03),
    (70, 0x007C83),
    (89, 0x0003FC),
  ]
  for s in samples {
    let (sy, want) = s
    metal_assert_avg_close(metal_avg_rgb(mt, 15, 105, sy), want, 3)
    metal_assert_avg_close(metal_avg_rgb(cg, 15, 105, sy), want, 3)
  }
  // 轴外与矩形外：白底没有被渐变盖出去（纯色无抖动，单点即可）
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(mt, 60, 5),
    0xFFFFFF,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(mt, 60, 100),
    0xFFFFFF,
    2,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(mt, 130, 50),
    0xFFFFFF,
    2,
  )
  // ② pad 判据：stops 只盖 0.2..0.8，轴外 pad 端点色（红 / 蓝）。
  //    矩形 (10,10,60,100)，均值 x ∈ [15,65]：
  //    y=15 → pad 红；y=30 → 红；y=60 → 红蓝各半紫 (125,0,130)；
  //    y=90 → 蓝；y=105 → pad 蓝。
  @native-common.canvas_begin_frame(cg, 150, 130)
  @native-common.canvas_fill_rect(cg, 0, 0, 150, 130, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_fill_linear(cg, 10, 10, 60, 100, [
    (0.2, 0xFF0000),
    (0.8, 0x0000FF),
  ])
  @native-common.canvas_end_frame(cg)
  @native-common.canvas_begin_frame(mt, 150, 130)
  @native-common.canvas_fill_rect(mt, 0, 0, 150, 130, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_fill_linear(mt, 10, 10, 60, 100, [
    (0.2, 0xFF0000),
    (0.8, 0x0000FF),
  ])
  @native-common.canvas_end_frame(mt)
  @native-common.canvas_present(mt)
  let pad_samples : Array[(Int32, Int32)] = [
    (15, 0xFF0000),
    (30, 0xFD0002),
    (60, 0x7D0082),
    (90, 0x0000FF),
    (105, 0x0000FF),
  ]
  for s in pad_samples {
    let (sy, want) = s
    metal_assert_avg_close(metal_avg_rgb(mt, 15, 65, sy), want, 3)
    metal_assert_avg_close(metal_avg_rgb(cg, 15, 65, sy), want, 3)
  }
  // ③ translate：CG 的渐变跟着 CTM 走，Metal 的条带顶点也要加偏移——
  //    translate(20,10) 后在 (0,0,40,40) 画红→蓝，色带应出现在 (20..60, 10..50)，
  //    原位的 (5,5) 仍是黑底（Metal 无抖动，单点即可）。
  @native-common.canvas_begin_frame(mt, 150, 130)
  @native-common.canvas_fill_rect(mt, 0, 0, 150, 130, radius=0.0, rgb=0x000000)
  @native-common.canvas_translate(mt, 20, 10)
  @native-common.canvas_fill_linear(mt, 0, 0, 40, 40, [
    (0.0, 0xFF0000),
    (1.0, 0x0000FF),
  ])
  @native-common.canvas_end_frame(mt)
  @native-common.canvas_present(mt)
  // (40,20) → 轴位 0.2625 → (188,0,67)；(40,45) → 0.8875 → (29,0,226)
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(mt, 40, 20),
    0xBC0043,
    3,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(mt, 40, 45),
    0x1D00E2,
    3,
  )
  metal_assert_pixels_close(
    @native-common.canvas_read_pixel(mt, 5, 5),
    0x000000,
    2,
  )
  @native-common.canvas_destroy(cg)
  @native-common.canvas_destroy(mt)
  probe_window_destroy(win)
}

///|
/// T190 P4 尾巴：Metal 贴图（解码 → 预乘 RGBA 纹理 → quad 贴出）。对 CG
/// 参照逐像素比：①2×2 四色 PNG（红/绿/蓝/白四象限）1:1 贴——**四象限各有
/// 各色是判据的牙口**：u 或 v 方向翻转会左右/上下互换，红绿蓝白逐点全红；
/// 1:1 整数对齐时线性采样恰好落在 texel 中心，逐位精确。②1×1 红 PNG 放大
/// 4×4——均匀纹理双线性插值仍是纯红，盖住"缩放"这条路。无 GPU 跳过。
///
/// **朝向契约（实测钉出来的，与直觉相反）**：`draw_image` 的纵向朝向沿 CG
/// 既有行为——NSImage drawInRect 在 flipped 的 NSGraphicsContext 里画，PNG
/// 行序在屏幕上**上下颠倒、左右不变**（屏幕顶行 = PNG 末行；实测 CG 在
/// (10,10) 读到的是蓝 = PNG 的左下格）。Metal 对齐 CG 即契约；把两端一起改
/// 成"PNG 正立"是 CG 产品行为变更，不属于 T190（Metal 等价迁移）的范围。
test "渲染后端：Metal 贴图与 CG 同像素（T190 P4 尾巴容差冒烟）" {
  if metal_smoke_skip("P4 尾巴") {
    return
  }
  // 有效的 2x2 四色 PNG（红 TL / 绿 TR / 蓝 BL / 白 BR，75 字节，zlib 标准件）
  let quad_vals : Array[Int32] = [
    137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 2, 0,
    0, 0, 2, 8, 2, 0, 0, 0, 253, 212, 154, 115, 0, 0, 0, 18, 73, 68, 65, 84, 120,
    156, 99, 248, 207, 192, 192, 0, 194, 12, 255, 129, 0, 0, 31, 238, 5, 251, 11,
    217, 104, 139, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
  ]
  let quad_png : Bytes = Bytes::makei(quad_vals.length(), fn(i) {
    quad_vals[i].to_byte()
  })
  // 有效的 1x1 红 PNG（70 字节，与 canvas-macos 的贴图探针同一份标准件）
  let red_vals : Array[Int32] = [
    137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0,
    0, 0, 1, 8, 2, 0, 0, 0, 144, 119, 83, 222, 0, 0, 0, 13, 73, 68, 65, 84, 120,
    156, 99, 248, 207, 192, 240, 31, 0, 5, 0, 1, 255, 137, 153, 61, 29, 0, 0, 0,
    0, 73, 69, 78, 68, 174, 66, 96, 130,
  ]
  let red_png : Bytes = Bytes::makei(red_vals.length(), fn(i) {
    red_vals[i].to_byte()
  })
  let title = @utf8.encode("Metal 贴图探针")
  let win = probe_window_new(title, title.length(), 80, 60)
  assert_true(win != 0L)
  let cg = @native-common.canvas_create_with_backend(1) // CoreGraphics=1
  let mt = @native-common.canvas_create_with_backend(2) // Metal=2
  @native-common.canvas_attach_window(mt, win)
  // CG 与 Metal 各画一遍：2×2 四色 1:1 贴在 (10,10)，1×1 红放大 4×4 在 (30,10)
  @native-common.canvas_begin_frame(cg, 80, 60)
  @native-common.canvas_fill_rect(cg, 0, 0, 80, 60, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_draw_image(cg, quad_png, 10, 10, 2, 2)
  @native-common.canvas_draw_image(cg, red_png, 30, 10, 4, 4)
  @native-common.canvas_end_frame(cg)
  @native-common.canvas_begin_frame(mt, 80, 60)
  @native-common.canvas_fill_rect(mt, 0, 0, 80, 60, radius=0.0, rgb=0xFFFFFF)
  @native-common.canvas_draw_image(mt, quad_png, 10, 10, 2, 2)
  @native-common.canvas_draw_image(mt, red_png, 30, 10, 4, 4)
  @native-common.canvas_end_frame(mt)
  @native-common.canvas_present(mt)
  // 四象限逐点（1:1 整数对齐 = 线性采样落在 texel 中心 = 逐位精确）。
  // 期望值按上面钉死的朝向契约：屏幕顶行 = PNG 末行（蓝/白），次行 = 红/绿。
  assert_eq(@native-common.canvas_read_pixel(cg, 10, 10), 0x0000FF)
  assert_eq(@native-common.canvas_read_pixel(cg, 11, 10), 0xFFFFFF)
  assert_eq(@native-common.canvas_read_pixel(cg, 10, 11), 0xFF0000)
  assert_eq(@native-common.canvas_read_pixel(cg, 11, 11), 0x00FF00)
  assert_eq(@native-common.canvas_read_pixel(mt, 10, 10), 0x0000FF)
  assert_eq(@native-common.canvas_read_pixel(mt, 11, 10), 0xFFFFFF)
  assert_eq(@native-common.canvas_read_pixel(mt, 10, 11), 0xFF0000)
  assert_eq(@native-common.canvas_read_pixel(mt, 11, 11), 0x00FF00)
  assert_eq(@native-common.canvas_read_pixel(mt, 31, 11), 0xFF0000)
  assert_eq(@native-common.canvas_read_pixel(mt, 33, 13), 0xFF0000)
  assert_eq(@native-common.canvas_read_pixel(cg, 31, 11), 0xFF0000)
  assert_eq(@native-common.canvas_read_pixel(mt, 5, 5), 0xFFFFFF)
  assert_eq(@native-common.canvas_read_pixel(mt, 60, 50), 0xFFFFFF)
  @native-common.canvas_destroy(cg)
  @native-common.canvas_destroy(mt)
  probe_window_destroy(win)
}

// ---- T190 P0.5：用户侧渲染后端偏好的读写判据 ----

///|
/// 黑盒测试自带一份 NUL 结尾的 C 字符串（包内私有的 `pref_bytes` 不可见）。
fn pref_bytes(text : String) -> Bytes {
  @utf8.encode(text).add(Bytes::make(1, 0))
}

///|
#borrow(path, name)
extern "c" fn c_render_backend_write_pref_at(
  path : Bytes,
  name : Bytes,
) -> Int32 = "moonui_render_backend_write_pref_at"

///|
#borrow(path)
extern "c" fn c_render_backend_resolve_at(path : Bytes) -> Int32 = "moonui_render_backend_resolve_at"

///|
#borrow(path)
extern "c" fn c_render_backend_pref_code_at(path : Bytes) -> Int32 = "moonui_render_backend_pref_code_at"

///|
#borrow(path)
extern "c" fn c_remove_pref_file(path : Bytes) -> Int32 = "remove"

///|
test "渲染后端偏好：写文件、解析原始码、无文件缺席（T190 P0.5）" {
  let path = "/tmp/moonui_render_pref_native_test.txt"
  let p = pref_bytes(path)
  let _ = c_remove_pref_file(p)
  // 无文件：原始码缺席（-1）——第一次启动/没设过偏好的形状（§33 的 Option 缺席）
  assert_eq(c_render_backend_pref_code_at(p), -1)
  // 写 metal → 读回原始码 2：判据直接看见「写进去的串被读成了什么」，
  // 不套 env 优先、不套无 GPU 回退（那是 resolve 的事，下面另有一条断言）
  assert_eq(c_render_backend_write_pref_at(p, pref_bytes("metal")), 0)
  assert_eq(c_render_backend_pref_code_at(p), 2)
  // 写 cg → 1；写未知串 → Auto(0)（parse 的既有口径）
  assert_eq(c_render_backend_write_pref_at(p, pref_bytes("cg")), 0)
  assert_eq(c_render_backend_pref_code_at(p), 1)
  assert_eq(c_render_backend_write_pref_at(p, pref_bytes("nonsense")), 0)
  assert_eq(c_render_backend_pref_code_at(p), 0)
  // 偏好叠加进 resolve：metal → 有 GPU 得 2、无 GPU 回退 1
  // （前提：`MOONUI_RENDER_BACKEND` 未设——设了它 env 优先，这是既定语义）
  assert_eq(c_render_backend_write_pref_at(p, pref_bytes("metal")), 0)
  let r = c_render_backend_resolve_at(p)
  if @native-macos.metal_available() {
    assert_eq(r, 2)
  } else {
    assert_eq(r, 1)
  }
  // 自产自销：跑完清掉，不给 /tmp 留跨跑残留
  let _ = c_remove_pref_file(p)
  assert_eq(c_render_backend_pref_code_at(p), -1)
}

///|
/// 判据：播放速率的 ABI 设 / 读 / 夹（`T171`）。
///
/// **不装歌也能验**：`moonui_native_audio_set_rate` 在音频图还没建时把值记下来
/// （建图时套用，`moonui_ae_ensure`），所以这条不需要音频文件、也不需要音频
/// 设备——CI 上没有声卡也跑得过。
///
/// 它要钉的是"**夹法在 C 侧也是同一套**"：无头那条走 mock，而 mock 的夹法是
/// 照着 C 抄的，抄错了两边一起错、判据全绿。这一条拿真 C 核一次 250/4000 两个
/// 边界，以及 `0 = 只读不改`（不是"设成 0"——设成 0 会把声音停掉）。
test "原生后端：播放速率设/读/夹（T171）" {
  // 原速起步（进程级静态量，先归位，别吃上一条测试的残留）
  assert_eq(@native-common.native_audio_set_rate(1000), 1000)
  assert_eq(@native-common.native_audio_rate(), 1000)
  // 设一档读得回来
  assert_eq(@native-common.native_audio_set_rate(1250), 1250)
  assert_eq(@native-common.native_audio_rate(), 1250)
  // 夹：太慢抬到 250、太快压到 4000（产品边界，不是技术上限）
  assert_eq(@native-common.native_audio_set_rate(100), 250)
  assert_eq(@native-common.native_audio_set_rate(9000), 4000)
  // 0 = 只读不改：返回当前值，且**不改**（写成"设成 0"会静音）
  assert_eq(@native-common.native_audio_set_rate(0), 4000)
  assert_eq(@native-common.native_audio_rate(), 4000)
  // 还原：静态量跨测试存在，别给同批后面那些留个 4 倍速
  assert_eq(@native-common.native_audio_set_rate(1000), 1000)
  assert_eq(@native-common.native_audio_rate(), 1000)
}

///|
/// 判据：输出设备的枚举与越界护栏（`T169`）。
///
/// 真 C 核两件事：①真机枚举得出的设备表与 current **自洽**——current 指在
/// 表内、名字非空（CI 无声卡的环境枚举不出，那一格必须落在"空表 + current
/// -1"上，与 Windows 空桩同一口径，不许第三种结果）；②越界下标**在 C 半就
/// 被拦下**（返回 1），不透传给 AudioUnit。真切换那条路径（换设备、位置续
/// 接）留给真跑冒烟——判据环境缺第二台输出设备，切换断言没法两头都验。
test "原生后端：输出设备枚举与越界护栏（T169）" {
  let outs = @native-common.native_audio_output_list()
  let n = outs.devices.length()
  if n == 0 {
    // 枚举不出（无声卡环境）：与 Windows 空桩同一格
    assert_eq(outs.current, -1)
  } else {
    assert_true(outs.current >= 0)
    assert_true(outs.current < n)
    for name in outs.devices {
      assert_true(name.length() > 0)
    }
  }
  // 越界护栏：负下标与 ==count 都吃 1，不碰 AudioUnit
  assert_eq(@native-common.native_audio_output_set(-1), 1)
  assert_eq(@native-common.native_audio_output_set(n), 1)
}

///|
/// `T102` 第二十三刀：鼠标事件的修饰键，C → Core 全链路。合成右键按覆盖值
/// 造 `modifierFlags`（与真事件同一条构造路），进程级监听从**事件自己身上**
/// 读（`moonui_native_mods_of_flags`），MoonBit 半解成 `Mods`——三段分别钉
/// shift / meta / 无修饰，四格各归各位、不串格。
test "原生后端：鼠标事件携带修饰键（T102 第二十三刀）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 鼠标修饰键"
  let win = app.create_window(title, @moonui.LogicalSize(240.0, 160.0))
  let label = @moonui.Widget::label(b, "点这里")
  win.set_content(@moonui.Widget::column(b, 8.0, [label]))
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (lx, ly) = scaffold_center(label.frame(), dpi)
  let seen : Array[@moonui.Event] = []
  let _ = label.on_any(fn(ev) { seen.push(ev) })
  // 右键按下（kind 0 button 1）是判定表里唯一恒翻译的按下支，用它带修饰键
  fn right_click_with(mods : Int32) -> @moonui.Mods raise {
    seen.clear()
    @native-macos.synth_mouse_mods(mods)
    assert_eq(
      @native-macos.send_mouse_in_window(
        title,
        @native-macos.mouse_kind_button(0, 1),
        lx,
        ly,
        0,
        0,
      ),
      0,
    )
    scaffold_drain(app)
    @native-macos.synth_mouse_mods(-1)
    let mut got : @moonui.Mods? = None
    for ev in seen {
      match ev {
        @moonui.MouseDown(t, @moonui.Right, _, m) =>
          if t == label.target() {
            got = Some(m)
          }
        _ => ()
      }
    }
    match got {
      Some(m) => m
      None => abort("带修饰键的右键没有回流成 MouseDown(Right)")
    }
  }
  // Shift：只有 shift 亮
  let m1 = right_click_with(4)
  assert_true(m1.shift)
  assert_false(m1.ctrl || m1.alt || m1.meta)
  // ⌘（meta）：只有 meta 亮
  let m2 = right_click_with(8)
  assert_true(m2.meta)
  assert_false(m2.ctrl || m2.alt || m2.shift)
  // 无修饰：四格全灭
  let m3 = right_click_with(0)
  assert_false(m3.ctrl || m3.alt || m3.shift || m3.meta)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
test "原生后端：WebView 装本地 HTML，导航 Started/Done 配对回流（T102 第二十五刀）" {
  // 本地 HTML 不出进程，Started → Done 的配对在墙钟内必然到账；Failed 那
  // 格依赖"真加载失败"，退回人手（adapter.h WebView 段的自动化边界）。
  let b = open_backend_for_testing(10000)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 WebView",
    @moonui.LogicalSize(320.0, 200.0),
  )
  let wv = @moonui.Widget::webview(b, @moonui.LogicalSize(300.0, 180.0))
  win.set_content(wv)
  win.show()
  let _ = app.step()
  let navs : Array[@moonui.Event] = []
  let _ = wv.on_any(fn(ev) {
    match ev {
      @moonui.Navigate(_, _, _) => navs.push(ev)
      _ => ()
    }
  })
  wv.load_html("<html><body><h1>MoonUI</h1></body></html>")
  // 轮询等配对：目标必须是 wv 自己（target 反查对上号），Started 与 Done 各
  // 至少一条才算齐；20s 是"根本没回调"的兜底（别把测试挂住）。
  let t0 = @native-common.native_time_ms()
  let mut paired = false
  let failed : Array[String] = []
  while !paired && @native-common.native_time_ms() - t0 < 20000 {
    let mut started = false
    let mut done = false
    for ev in navs {
      match ev {
        @moonui.Navigate(t, ph, detail) =>
          if t == wv.target() {
            match ph {
              @moonui.NavPhase::Started => started = true
              @moonui.NavPhase::Done => done = true
              @moonui.NavPhase::Failed => failed.push(detail)
            }
          }
        _ => ()
      }
    }
    paired = started && done
    if !paired {
      let _ = app.step()
    }
  }
  if !paired {
    let parts : Array[String] = []
    for ev in navs {
      match ev {
        @moonui.Navigate(t, ph, d) => {
          let phs = match ph {
            @moonui.NavPhase::Started => "S"
            @moonui.NavPhase::Done => "D"
            @moonui.NavPhase::Failed => "F"
          }
          let hit = if t == wv.target() { "1" } else { "0" }
          parts.push("ph=" + phs + " hit=" + hit + " detail=" + d)
        }
        _ => parts.push("other")
      }
    }
    abort(
      "webview no pair, navs=" +
      navs.length().to_string() +
      " " +
      parts.join("; "),
    )
  }
  assert_true(paired)
  // 本地 HTML 不该失败：Failed 到账就是平台桥的账错了
  assert_eq(failed.length(), 0)
  b.destroy_window(win.handle())
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// T166 的探针打包解包（布局同 adapter.h 音频段：三段 i32 长度 + UTF-8、
/// i64 duration_ms、i32 cover 长度 + 内容，小端）。测试只需要读回判据，
/// 不需要 examples/lunamusic/probe.mbt 那套兜底语义。
fn t166_i32(b : Bytes, at : Int32) -> Int32 {
  b.get(at).unwrap().to_int() |
  (b.get(at + 1).unwrap().to_int() << 8) |
  (b.get(at + 2).unwrap().to_int() << 16) |
  (b.get(at + 3).unwrap().to_int() << 24)
}

///|
fn t166_i64(b : Bytes, at : Int32) -> Int64 {
  let mut v : Int64 = 0L
  for i = 0; i < 8; i = i + 1 {
    v = v | (b.get(at + i).unwrap().to_int().to_int64() << (8 * i))
  }
  v
}

///|
fn t166_str(b : Bytes, at : Int32, len : Int32) -> String {
  @utf8.decode(
    b.get_view(start=at, end=at + len).unwrap().to_owned().exact_view(),
  ) catch {
    _ => ""
  }
}

///|
/// Ogg Vorbis 探针（`T166`）：夹具 0.5s 440Hz 正弦（生成命令见
/// fixtures/README.md），标签由 ffmpeg -metadata 写入。判据：三段标签
/// 逐字读回（Vorbis comment 是 UTF-8，中文标签一并钉住）、时长 ≈500ms、
/// 本格式没有封面（cover 长度 0）。负控制：不存在的文件回 None（空包），
/// 不是闪退也不是假数据。
test "原生后端：ogg 探针读出标签与时长（T166）" {
  let packed = @native-common.native_audio_probe(
    "backends/native-macos/fixtures/t166_sine.ogg",
  )
  let p = match packed {
    Some(p) => p
    None =>
      abort(
        "ogg 探针返回空包：stb_vorbis 那条路没读出任何东西",
      )
  }
  let tlen = t166_i32(p, 0)
  let title = t166_str(p, 4, tlen)
  let alen = t166_i32(p, 4 + tlen)
  let artist = t166_str(p, 8 + tlen, alen)
  let album_at = 8 + tlen + alen
  let ablen = t166_i32(p, album_at)
  let album = t166_str(p, album_at + 4, ablen)
  let dur = t166_i64(p, album_at + 4 + ablen)
  let clen = t166_i32(p, album_at + 12 + ablen)
  assert_eq(title, "T166 试音 440Hz")
  assert_eq(artist, "MoonUI")
  assert_eq(album, "Fixtures")
  assert_true(dur > 300L && dur < 800L)
  assert_eq(clen, 0)
  assert_eq(
    @native-common.native_audio_probe(
      "backends/native-macos/fixtures/no_such_t166.ogg",
    ),
    None,
  )
}

///|
/// RIFF INFO 编码纠正（`T218`）：RIFF 没有编码声明，AVFoundation 按 cp1252
/// 解，UTF-8 中文标题进来是 `ä¸­æ–‡…` 宽字符 mojibake——旧实现第一道判据
/// 「有宽字符就是真 Unicode」直接放行。三个夹具各守一条路：UTF-8 中文换轨
/// 正确、同文件 ASCII 歌手原样；GBK 老字节（恰好也是合法 UTF-8 的那串）
/// 认 GB18030；真 Latin-1 `Café` 两种解码都出不来、原样不动。
test "原生后端：探针 RIFF INFO 标签编码纠正（T218）" {
  fn probe_title_artist(path : String) -> (String, String) {
    let packed = @native-common.native_audio_probe(path)
    let p = match packed {
      Some(p) => p
      None => abort("T218 探针返回空包：\{path}")
    }
    let tlen = t166_i32(p, 0)
    let title = t166_str(p, 4, tlen)
    let alen = t166_i32(p, 4 + tlen)
    let artist = t166_str(p, 8 + tlen, alen)
    (title, artist)
  }

  let (t, a) = probe_title_artist(
    "backends/native-macos/fixtures/t218_utf8.wav",
  )
  assert_eq(t, "T218 中文标题")
  assert_eq(a, "MoonUI")
  assert_eq(
    probe_title_artist("backends/native-macos/fixtures/t218_gbk.wav").0,
    "周杰伦",
  )
  assert_eq(
    probe_title_artist("backends/native-macos/fixtures/t218_latin1.wav").0,
    "Café",
  )
}

///|
/// Ogg Vorbis 播放一条龙（`T166`）：load（stb_vorbis 整文件 PCM）→ 停着 seek
/// 到尾前 100ms（scheduleBuffer 的切片偏移账）→ play → 位置推进 → 自然播完
/// 回调到齐。全部走真 AVAudioEngine 渲染，墙钟兜底防挂。
test "原生后端：ogg 装载、seek、播放推进、播完回调（T166）" {
  let b = open_backend_for_testing(50)
  b.init()
  // 必须有一只活窗口：poll_event 在 live_windows 为空时不进泵、不跑 runloop，
  // 播完回调的主队列 block 就永远没人排水（T166 实测教训）。
  let _ = b.create_window(
    "MoonUI 原生 T166 ogg",
    @moonui.LogicalSize(120.0, 80.0),
  )
  let app = @moonui.App(b)
  // 进程级播放器单例：先清场，别吃前面测试残留的装载态
  let _ = @native-common.native_audio_stop()
  assert_eq(
    @native-common.native_audio_load(
      "backends/native-macos/fixtures/t166_sine.ogg",
    ),
    0,
  )
  let dur = @native-common.native_audio_duration_ms()
  assert_true(dur > 300L && dur < 800L)
  assert_eq(@native-common.native_audio_position_ms(), 0L)
  // 停着 seek：位置账要挪到位但不发声（C-08 行为表：seek 不改播放状态）
  assert_eq(@native-common.native_audio_seek_ms(dur - 100L), 0)
  assert_eq(@native-common.native_audio_position_ms(), dur - 100L)
  let finished : Array[Bool] = []
  let _ = @native-common.native_audio_on_finished(
    Some(fn() { finished.push(true) }),
  )
  assert_eq(@native-common.native_audio_play(), 0)
  assert_true(@native-common.native_audio_is_playing())
  // 播完回调投回主队列，靠 app.step 的运行循环排水；墙钟 3s 兜底
  let t0 = @native-common.native_time_ms()
  let mut pos_max : Int64 = 0L
  while finished.length() == 0 && @native-common.native_time_ms() - t0 < 3000 {
    let _ = app.step()
    let pos = @native-common.native_audio_position_ms()
    if pos > pos_max {
      pos_max = pos
    }
  }
  // 位置真的从 dur-100 起往前推（不是 seek 完原地踏步也没播）
  assert_true(pos_max > dur - 100L)
  assert_eq(finished.length(), 1)
  assert_true(@native-common.native_audio_is_playing() == false)
  // 清场：撤回调、卸载，别把尾巴留给后面的测试
  assert_eq(@native-common.native_audio_on_finished(None), 0)
  assert_eq(@native-common.native_audio_stop(), 0)
  b.terminate()
}

///|
/// T166 的负控制：①不存在的文件（ogg 与非 ogg 扩展名都试）仍 -2，不崩、
/// 不静默成功；②AVAudioFile 原生路径（wav）在 ogg 分支合入后行为不变——
/// 装载、时长、播放推进照旧。wav 夹具 0.5s 8kHz 单声道（生成命令见
/// fixtures/README.md）。
test "原生后端：负控制不存在的文件仍 -2，wav 原生路径行为不变（T166）" {
  assert_eq(
    @native-common.native_audio_load(
      "backends/native-macos/fixtures/no_such_t166.ogg",
    ),
    -2,
  )
  assert_eq(
    @native-common.native_audio_load(
      "backends/native-macos/fixtures/no_such_t166.wav",
    ),
    -2,
  )
  assert_eq(
    @native-common.native_audio_load(
      "backends/native-macos/fixtures/t166_sine.wav",
    ),
    0,
  )
  let dur = @native-common.native_audio_duration_ms()
  assert_true(dur > 300L && dur < 800L)
  assert_eq(@native-common.native_audio_play(), 0)
  assert_true(@native-common.native_audio_is_playing())
  // 播放是真渲染实时钟，忙等位置转正（120ms 墙钟兜底）
  let t0 = @native-common.native_time_ms()
  while @native-common.native_audio_position_ms() <= 0L &&
        @native-common.native_time_ms() - t0 < 120 {
    ()
  }
  assert_true(@native-common.native_audio_position_ms() > 0L)
  assert_eq(@native-common.native_audio_stop(), 0)
  assert_true(@native-common.native_audio_is_playing() == false)
}

///|
/// 判据：**mac 的"文件读不出"永远不会被读成"这侧没接音频"**（`T38` 错误码
/// 那一半的平台侧取证）。
///
/// 壳里 `audio_load_error`（examples/lunamusic-shell/shell.mbt）把 ABI 的 -3
/// 映射成 `AudioError::Unsupported`、其余非零维持 `LoadFailed`。码表本身在
/// `shell_wbtest.mbt` 里逐档钉，这里钉的是**本平台真发出来的那个码**——按
/// `T18` 的口径，分叉落在 C 与各自平台的测试里，MoonBit 共享层读不出来。
///
/// 实测出处：不存在的路径先经 `AVAudioFile initForReading` 失败，退到
/// `moonui_ae_load_ogg` → `moonui_ae_decode_ogg`（backends/native-macos/
/// adapter_native.m 的 `moonui_ae_decode_ogg`，`stb_vorbis_open_filename`
/// 打不开时 `return -2`）——所以 .ogg 与非 .ogg 扩展名都落在 **-2**。
///
/// 顺带把 mac 这侧的 -3 现状钉在这里：`moonui_native_audio_load` 里那两处 -3
/// 排在 `moonui_ae_ensure()` 失败之后，而 ensure 今天两条 return 都是 0
/// （建图本身不报失败，adapter_native.m 的 `moonui_ae_ensure`）——**mac 实际
/// 发不出 -3**，Unsupported 这一档今天在 mac 上是走不到的。哪天 ensure 真的
/// 开始返错，这条判据要连壳的映射一起复核。真码按平台各钉各的（`T18` 口径）。
test "原生后端：不存在的文件返回 -2 而非 -3，平台没接与文件坏了分开（T38）" {
  let rc_ogg = @native-common.native_audio_load(
    "backends/native-macos/fixtures/no_such_t38.ogg",
  )
  let rc_wav = @native-common.native_audio_load(
    "backends/native-macos/fixtures/no_such_t38.wav",
  )
  // 判据本体：mac 的文件问题不许带 -3，否则会被壳说成"本平台还没接音频"
  assert_true(rc_ogg != -3)
  assert_true(rc_wav != -3)
  // 写死实测值（出处见上面注释），红了说明 C 侧的码变了，得连壳的映射一起复核
  assert_eq(rc_ogg, -2)
  assert_eq(rc_wav, -2)
}

///|
/// 媒体键 / 全局热键 / now-playing（`T181`）：真窗判据拿不到真耳机/真键盘
/// （合成 CGEvent 流对 MPRemoteCommandCenter 与 Carbon 热键都是旁路，T208/
/// T213 同类欠账），照 movable_probe 套路走探针 ABI——直接调已装的回调、
/// 合成 Carbon 事件灌注册号。三段判据：
/// ①没装回调探针 -1、装上后 0 且码经主队列投回；
/// ②热键**注册号 → 命令码**映射表（0→0 Space、1→2 ←、2→1 →）一对一；
/// ③now_playing_set 收包不炸（真推给 MPNowPlayingInfoCenter，控制中心
/// 那头留给真跑）。
test "原生后端：媒体键/热键探针 ABI、注册号映射表、now-playing（T181）" {
  let b = open_backend_for_testing(50)
  b.init()
  // 必须有一只活窗口：探针回调投主队列，poll_event 不进泵就没人排水（T166 教训）
  let _ = b.create_window(
    "MoonUI 原生 T181 媒体键",
    @moonui.LogicalSize(120.0, 80.0),
  )
  let app = @moonui.App(b)
  // ① 负控：没装回调，两枚探针都 -1
  assert_eq(@native-common.native_media_probe(0), -1)
  assert_eq(@native-common.native_hotkey_probe(0), -1)
  // 装回调（C 半 incref），探针 0 = 收下
  let media_codes : Array[Int32] = []
  let hotkey_codes : Array[Int32] = []
  assert_eq(
    @native-common.native_media_keys_set(fn(code) { media_codes.push(code) }),
    0,
  )
  assert_eq(
    @native-common.native_hotkeys_set(fn(code) { hotkey_codes.push(code) }),
    0,
  )
  assert_eq(@native-common.native_media_probe(1), 0)
  assert_eq(@native-common.native_hotkey_probe(2), 0)
  // ② 注册号映射表：0→0、1→2、2→1（表在 handler 里，合成 Carbon 事件灌进去）
  assert_eq(@native-common.native_hotkey_probe_id(0), 0)
  assert_eq(@native-common.native_hotkey_probe_id(1), 0)
  assert_eq(@native-common.native_hotkey_probe_id(2), 0)
  // ③ now-playing 真推一次（真字典给 MPNowPlayingInfoCenter）
  assert_eq(
    @native-common.native_now_playing_set(
      "晴天", "周杰伦", 12000L, 269000L, true,
    ),
    0,
  )
  // 回调全投主队列，app.step 的运行循环排水；墙钟 3s 兜底
  let t0 = @native-common.native_time_ms()
  while (media_codes.length() < 1 || hotkey_codes.length() < 3) &&
        @native-common.native_time_ms() - t0 < 3000 {
    let _ = app.step()
  }
  // ① 媒体键探针：灌什么码回什么码
  assert_eq(media_codes, [1])
  // ② 注册号 → 命令码：probe(2) 直灌 + probe_id 三枚合成事件，四条流水
  assert_eq(hotkey_codes, [2, 0, 2, 1])
  b.terminate()
}

///|
/// 无缝播放真窗一条龙（`T168`）：load A（44.1k 立体声 wav）→ play → 预排 B
/// （真 AVAudioPlayerNode 两条段链在同一节点上，衔接点用 sampleTime 定死）
/// → A 自然到 EOS 时 handoff 回调到主队列——播着不变、不发"播完"、时长账
/// 换到 B → B 播到自己的 EOS 才发"播完"。负控三刀：没播就 prime -1、
/// 路径装不上 -2、格式不匹配（8k 单声道 vs 44.1k 立体声）-3。位置/时长账
/// 是无头验不到的那一半，全走真 AVAudioEngine 渲染，墙钟兜底防挂。
test "原生后端：预排无缝链——handoff 不停摆、账换到下一段（T168）" {
  let b = open_backend_for_testing(50)
  b.init()
  // 必须有一只活窗口：主队列 block 靠 poll_event 泵 runloop 排水（T166 教训）
  let _ = b.create_window(
    "MoonUI 原生 T168 无缝",
    @moonui.LogicalSize(120.0, 80.0),
  )
  let app = @moonui.App(b)
  let _ = @native-common.native_audio_stop()
  assert_eq(
    @native-common.native_audio_load(
      "backends/native-macos/fixtures/t168_a.wav",
    ),
    0,
  )
  let dur_a = @native-common.native_audio_duration_ms()
  assert_true(dur_a > 300L && dur_a < 800L)
  // 负控：没在播不许 prime
  assert_eq(
    @native-common.native_audio_prime(
      "backends/native-macos/fixtures/t168_b.wav",
    ),
    -1,
  )
  let primed : Array[Bool] = []
  let finished : Array[Bool] = []
  let _ = @native-common.native_audio_on_primed(
    Some(fn() { primed.push(true) }),
  )
  let _ = @native-common.native_audio_on_finished(
    Some(fn() { finished.push(true) }),
  )
  assert_eq(@native-common.native_audio_play(), 0)
  assert_true(@native-common.native_audio_is_playing())
  // 负控：路径装不上 -2；格式不匹配 -3（t166_sine.wav 是 8k 单声道）
  assert_eq(
    @native-common.native_audio_prime(
      "backends/native-macos/fixtures/no_such_t168.wav",
    ),
    -2,
  )
  assert_eq(
    @native-common.native_audio_prime(
      "backends/native-macos/fixtures/t166_sine.wav",
    ),
    -3,
  )
  // 正路：预排 B（与 A 同格式，格式门放行）
  assert_eq(
    @native-common.native_audio_prime(
      "backends/native-macos/fixtures/t168_b.wav",
    ),
    0,
  )
  // A 到 EOS（~0.5s）：handoff 回调投主队列，app.step 排水；墙钟 3s 兜底
  let t0 = @native-common.native_time_ms()
  while primed.length() == 0 && @native-common.native_time_ms() - t0 < 3000 {
    let _ = app.step()
  }
  assert_eq(primed.length(), 1)
  // handoff 吃掉了 EOS：不发"播完"、播着不变、时长账换到 B（1.0s 夹具；
  // A 只有 0.5s——时长换没换，这条一眼分得出）
  assert_eq(finished.length(), 0)
  assert_true(@native-common.native_audio_is_playing())
  let dur_b = @native-common.native_audio_duration_ms()
  assert_true(dur_b >= 900L && dur_b < 1200L)
  // handoff 后位置在 B 里往前走
  let pos1 = @native-common.native_audio_position_ms()
  let t1 = @native-common.native_time_ms()
  while @native-common.native_time_ms() - t1 < 300 {
    let _ = app.step()
  }
  let pos2 = @native-common.native_audio_position_ms()
  assert_true(pos2 > pos1)
  // B 播完自己的 EOS：无预排 → 老路，"播完"这时才来
  let t2 = @native-common.native_time_ms()
  while finished.length() == 0 && @native-common.native_time_ms() - t2 < 4000 {
    let _ = app.step()
  }
  assert_eq(finished.length(), 1)
  assert_true(@native-common.native_audio_is_playing() == false)
  // 清场：撤回调、停，别把尾巴留给后面的测试
  assert_eq(@native-common.native_audio_on_primed(None), 0)
  assert_eq(@native-common.native_audio_on_finished(None), 0)
  assert_eq(@native-common.native_audio_stop(), 0)
  b.terminate()
}

///|
/// BS.1770 响度计 + 归一化增益真窗一条龙（`T170`）。响度走真解码：后台
/// 串行队列解 wav → K 加权双滤波 → 400ms 块方能量双门控 → integrated
/// LUFS，结果投主队列。判据：两曲不同响度（ffmpeg ebur128 定基准
/// t168_a=-21.8 / t170_quiet=-36.3 LUFS），测值落 ±1 LU；测不出/文件缺失
/// 回 0 哨兵；没挂回调不开工 -1。增益 ABI：写读回 + ±12dB 夹。
test "原生后端：BS.1770 响度计与归一化增益（T170）" {
  let b = open_backend_for_testing(50)
  b.init()
  let _ = b.create_window(
    "MoonUI 原生 T170 响度",
    @moonui.LogicalSize(120.0, 80.0),
  )
  let app = @moonui.App(b)
  // 负控：没挂回调不开工（-1）
  assert_eq(@native-common.native_audio_on_loudness(None), 0)
  assert_eq(
    @native-common.native_audio_loudness_start(
      "backends/native-macos/fixtures/t168_a.wav",
    ),
    -1,
  )
  // 挂回调开测：t168_a.wav（ffmpeg ebur128 基准 -21.8 LUFS）
  let results : Array[Int32] = []
  assert_eq(
    @native-common.native_audio_on_loudness(Some(fn(v) { results.push(v) })),
    0,
  )
  assert_eq(
    @native-common.native_audio_loudness_start(
      "backends/native-macos/fixtures/t168_a.wav",
    ),
    0,
  )
  let t0 = @native-common.native_time_ms()
  while results.length() < 1 && @native-common.native_time_ms() - t0 < 5000 {
    let _ = app.step()
  }
  assert_eq(results.length(), 1)
  assert_true(results[0] >= -22800) // -21.8 LUFS ± 1 LU
  assert_true(results[0] <= -20800)
  // 第二曲：t170_quiet.wav（-15dB 压过的 880Hz，基准 -36.3 LUFS）
  assert_eq(
    @native-common.native_audio_loudness_start(
      "backends/native-macos/fixtures/t170_quiet.wav",
    ),
    0,
  )
  let t1 = @native-common.native_time_ms()
  while results.length() < 2 && @native-common.native_time_ms() - t1 < 5000 {
    let _ = app.step()
  }
  assert_eq(results.length(), 2)
  assert_true(results[1] >= -37300) // -36.3 LUFS ± 1 LU
  assert_true(results[1] <= -35300)
  assert_true(results[1] < results[0] - 10000) // 两曲拉开 14 LU 量级
  // 文件缺失：后台开不出来 → 0 哨兵（"测不出"），不挂死
  assert_eq(
    @native-common.native_audio_loudness_start(
      "backends/native-macos/fixtures/no_such_t170.wav",
    ),
    0,
  )
  let t2 = @native-common.native_time_ms()
  while results.length() < 3 && @native-common.native_time_ms() - t2 < 5000 {
    let _ = app.step()
  }
  assert_eq(results.length(), 3)
  assert_eq(results[2], 0)
  // 增益 ABI：写读回、夹 ±12000；0 = 直通
  assert_eq(@native-common.native_audio_set_track_gain(20000), 0)
  assert_eq(@native-common.native_audio_track_gain(), 12000)
  assert_eq(@native-common.native_audio_set_track_gain(-99999), 0)
  assert_eq(@native-common.native_audio_track_gain(), -12000)
  assert_eq(@native-common.native_audio_set_track_gain(2000), 0)
  assert_eq(@native-common.native_audio_track_gain(), 2000)
  assert_eq(@native-common.native_audio_set_track_gain(0), 0)
  assert_eq(@native-common.native_audio_track_gain(), 0)
  // 清场：撤回调，别把尾巴留给后面的测试
  assert_eq(@native-common.native_audio_on_loudness(None), 0)
  b.terminate()
}

///|
/// 内嵌歌词探针（`T180`）：mp3 走 ID3（ffmpeg 不写真 USLT 帧，写的是 TXXX
/// 描述 "USLT"，AVFoundation 挂在 extraAttributes["info"]）、m4a 走 iTunes
/// ©lyr——都是 keyspace 专属键（AVMetadataCommonKeyLyrics 在 SDK 里不存在）。
/// 夹具由 ffmpeg `-metadata lyrics=` 写入（命令见 fixtures/README.md）。判据：
/// 歌词段非空且逐字读回中文（过了 `fix_tag_encoding` 无 mojibake）、时长照常、
/// 两个容器各验一路。
test "原生后端：探针读出内嵌歌词，mp3/m4a 各一路（T180）" {
  fn probe_lyrics(path : String) -> String raise {
    let packed = @native-common.native_audio_probe(path)
    let p = match packed {
      Some(p) => p
      None => abort("T180 探针返回空包：\{path}")
    }
    let tlen = t166_i32(p, 0)
    let alen = t166_i32(p, 4 + tlen)
    let ablen = t166_i32(p, 8 + tlen + alen)
    let at = 12 + tlen + alen + ablen
    let dur = t166_i64(p, at)
    let clen = t166_i32(p, at + 8)
    let lylen = t166_i32(p, at + 12 + clen)
    assert_true(dur > 300L && dur < 800L)
    assert_true(lylen > 0)
    t166_str(p, at + 16 + clen, lylen)
  }

  assert_eq(
    probe_lyrics("backends/native-macos/fixtures/t180_lyrics.mp3"),
    "[00:00.00]手牵手一步两步三步四步望着天",
  )
  assert_eq(
    probe_lyrics("backends/native-macos/fixtures/t180_lyrics.m4a"),
    "[00:00.00]看星星一颗两颗三颗四颗连成线",
  )
}

///|
/// T287：`reactive` 换子树 / keyed `For` 增删行之后，新叶子的原生 view 真的
/// 补挂进窗口。`set_content` 的挂接遍历只覆盖"装树那一刻已在"的叶子；不补挂
/// 时 Core 的树是对的、屏幕上没有（§53.10-⑪ 的缺口）。
///
/// 判据只用真后端的两把尺子：`native_control_z_index`（-1 = 没挂进任何父视图，
/// 0 = 挂在窗口内容区最上层）与 `native_live_handles`（换子树/删行的回收账）。
test "原生后端：reactive/For 的新叶子真的上屏（T287）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 响应式补挂",
    @moonui.LogicalSize(320.0, 240.0),
  )
  let count : @moonui.Signal[Int32] = @moonui.Signal(0)
  let label = @moonui.Widget::reactive(b, fn() raise @moonui.UiError {
    @moonui.Widget::label(b, "n=" + count.get().to_string())
  })
  let items : @moonui.Signal[Array[Int32]] = @moonui.Signal([1, 2])
  let list = @moonui.Widget::for_list(
    b,
    items,
    fn(k) { k },
    fn(k) raise @moonui.UiError {
      @moonui.Widget::checkbox(b, k.to_string(), false)
    },
    6.0,
  )
  win.set_content(@moonui.Widget::column(b, 8.0, [label, list]))
  win.show()
  let _ = app.step()
  scaffold_drain(app)
  let z = fn(w : @moonui.Widget[@native-common.NativeBackend]) -> Int32 {
    match w.handle() {
      Some(h) => @native-common.native_control_z_index(h) catch { _ => -9 }
      None => -9
    }
  }
  let live0 = @native-common.native_live_handles()
  // 初挂：reactive 的 label 与 For 的两行都在窗口里
  assert_true(z(label.children()[0]) >= 0)
  assert_true(z(list.children()[0]) >= 0)
  assert_true(z(list.children()[1]) >= 0)
  // reactive 换子树：新 label 上屏（旧叶子随销毁摘掉，句柄表不涨）
  count.set(1)
  let _ = app.step()
  scaffold_drain(app)
  assert_true(z(label.children()[0]) >= 0)
  assert_eq(@native-common.native_live_handles(), live0)
  // For 加一行：新 checkbox 真的挂进窗口，不是只在 Core 的 children 里
  items.set([1, 2, 3])
  let _ = app.step()
  scaffold_drain(app)
  assert_eq(list.children().length(), 3)
  assert_true(z(list.children()[2]) >= 0)
  assert_eq(@native-common.native_live_handles(), live0 + 1)
  // For 删一行：句柄回收、剩下两行仍在窗口里
  items.set([1, 3])
  let _ = app.step()
  scaffold_drain(app)
  assert_eq(list.children().length(), 2)
  assert_true(z(list.children()[0]) >= 0)
  assert_true(z(list.children()[1]) >= 0)
  assert_eq(@native-common.native_live_handles(), live0)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// 测试探针：C 那一份 `moonui_native_icon_resolve`（1 解析得到 / 0 缺席 /
/// -1 参数错），见 adapter.h。
#borrow(name)
extern "c" fn c_icon_resolve(name : Bytes, name_len : Int32) -> Int32 = "moonui_native_icon_resolve"

///|
fn icon_resolve(name : String) -> Int32 {
  let n = @utf8.encode(name)
  c_icon_resolve(n, n.length())
}

///|
/// 图标解析（`T339`）：SF Symbols 真名解析得到、编造名缺席、参数错 -1。
/// 纯名字查询、与控件无关，不必开窗。负控制：把 C 侧改成恒返 0 → 真名
/// 那条红。
test "原生后端：SF Symbols 名解析，编造名缺席（T339）" {
  assert_eq(icon_resolve("play.fill"), 1)
  assert_eq(icon_resolve("moonui-no-such-symbol-xyz"), 0)
  assert_eq(icon_resolve(""), -1)
}

///|
/// `T354` 判据缝：C 侧自建 HUD、自移主窗、自收摊，判据只读读数（与 Windows
/// 半 `T349` 探针同形）。
#borrow(title)
extern "c" fn c_hud_probe_setup(
  title : Bytes,
  title_len : Int32,
  attached : Int32,
) -> Int32 = "moonui_native_hud_probe_setup"

///|
extern "c" fn c_hud_probe_owned() -> Int32 = "moonui_native_hud_probe_owned"

///|
extern "c" fn c_hud_probe_topmost() -> Int32 = "moonui_native_hud_probe_topmost"

///|
extern "c" fn c_hud_probe_gap(which : Int32) -> Int32 = "moonui_native_hud_probe_gap"

///|
extern "c" fn c_hud_probe_nudge(dx : Int32, dy : Int32) -> Int32 = "moonui_native_hud_probe_nudge"

///|
extern "c" fn c_hud_probe_rect(which : Int32) -> Int32 = "moonui_native_hud_probe_rect"

///|
extern "c" fn c_hud_probe_visible() -> Int32 = "moonui_native_hud_probe_visible"

///|
extern "c" fn c_hud_probe_minimize(mini : Int32) -> Int32 = "moonui_native_hud_probe_minimize"

///|
extern "c" fn c_hud_probe_cover(on : Int32) -> Int32 = "moonui_native_hud_probe_cover"

///|
extern "c" fn c_hud_probe_teardown(undo_dx : Int32, undo_dy : Int32) -> Unit = "moonui_native_hud_probe_teardown"

///|
/// HUD 两档的真窗验收（`T354` / `T343` mac 半）：应用内档挂成 owner 的
/// childWindow、层级留在普通窗、右上角锚点几何对得上、owner 移动时自己跟上；
/// 全局档反过来——没有 owner、浮在普通层级之上。
/// 负控制：把 `hud_create_attached` 还原成 `return 0` → setup 返 -3，第一条就红。
test "原生后端：HUD 应用内档归属/跟随/最小化/被普通窗盖住（T354）" {
  let b = open_backend_for_testing(100)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window("HUD 宿主", @moonui.LogicalSize(420.0, 300.0))
  win.show()
  let t = @utf8.encode("HUD 宿主")
  // 应用内档：右上角 + (-12, 12)，卡片 210x116。
  assert_eq(c_hud_probe_setup(t, t.length(), 1), 0)
  assert_eq(c_hud_probe_owned(), 0)
  assert_eq(c_hud_probe_topmost(), 0)
  let gx = c_hud_probe_gap(0)
  let gy = c_hud_probe_gap(1)
  assert_true(gx >= -1 && gx <= 1)
  assert_true(gy >= -1 && gy <= 1)
  let left0 = c_hud_probe_rect(0)
  let top0 = c_hud_probe_rect(1)
  assert_eq(c_hud_probe_nudge(37, 23), 0)
  let dx = c_hud_probe_rect(0) - left0
  let dy = c_hud_probe_rect(1) - top0
  assert_true(dx >= 36 && dx <= 38)
  assert_true(dy >= 22 && dy <= 24)
  // 系统语义一：主窗最小化 → childWindow 一起收起；恢复 → 一起回来且锚点不变。
  assert_eq(c_hud_probe_visible(), 1)
  let min_vis = c_hud_probe_minimize(1)
  let restore_vis = c_hud_probe_minimize(0)
  assert_eq(min_vis, 0)
  assert_eq(restore_vis, 1)
  let rgx = c_hud_probe_gap(0)
  let rgy = c_hud_probe_gap(1)
  assert_true(rgx >= -1 && rgx <= 1)
  assert_true(rgy >= -1 && rgy <= 1)
  // 系统语义二：普通层级的兄弟窗能压住它（等价于被别的应用普通窗盖住）；
  // 浮动层级的全局档才不会被压住。收遮挡窗后再读一次可见性。
  let covered = c_hud_probe_cover(1)
  let uncovered = c_hud_probe_cover(0)
  assert_eq(covered, 1)
  assert_eq(uncovered, 0)
  assert_eq(c_hud_probe_visible(), 1)
  c_hud_probe_teardown(37, 23)
  // 全局档：没有 parent、浮在普通层级之上。
  assert_eq(c_hud_probe_setup(t, t.length(), 0), 0)
  assert_eq(c_hud_probe_owned(), 1)
  assert_eq(c_hud_probe_topmost(), 1)
  assert_eq(c_hud_probe_gap(0), -999)
  // 反证：全局档是浮动层级，同一只普通遮挡窗压不住它——探针必须读 0，
  // 否则上面“应用内档被盖住”的 1 就没有区分力。
  let gcovered = c_hud_probe_cover(1)
  let guncovered = c_hud_probe_cover(0)
  assert_eq(gcovered, 0)
  assert_eq(guncovered, 0)
  c_hud_probe_teardown(0, 0)
  assert_eq(c_hud_probe_owned(), -1)
  b.terminate()
}

///|
/// 原生后端：编辑框框内配色真的随样式通道落到 AppKit，换色/撤销逐点对账
/// （`T366` mac 半）。单行与多行各测一遍；撤销后必须退回系统动态色，不能
/// 还留着下发色。负控制：非编辑框命中返回 2，窗口不存在返回 1。
test "原生后端：编辑框框内配色随样式下发，换色/撤销逐点对账（T366）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 编辑框配色"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 220.0))
  let input = @moonui.Widget::text_input(b, "hello")
  input.set_placeholder("请输入邮箱") catch {
    _ => ()
  }
  let ml = @moonui.Widget::multiline(b, "multiline")
  let _ = ml.height(80.0)
  win.set_content(@moonui.Widget::column(b, 8.0, [input, ml]))
  let dark_bg = @moonui.Color::rgb(0x12, 0x34, 0x56)
  let dark_fg = @moonui.Color::rgb(0xAB, 0xCD, 0xEF)
  let _ = input.set_style(
    Some(@moonui.style(background=Some(dark_bg), foreground=Some(dark_fg))),
  )
  let _ = ml.set_style(
    Some(@moonui.style(background=Some(dark_bg), foreground=Some(dark_fg))),
  )
  win.show()
  let _ = app.step()
  let dpi = @native-common.native_window_dpi(win.handle())
  let (ix, iy) = scaffold_center(input.frame(), dpi)
  let (mx, my) = scaffold_center(ml.frame(), dpi)
  // ① 下发色落到框内。
  let (ibg, ifg, ist) = @native-macos.text_style_probe(title, ix, iy)
  assert_eq(ist, 0)
  assert_eq(ibg, 0x123456)
  assert_eq(ifg, 0xABCDEF)
  let (mbg, mfg, mst) = @native-macos.text_style_probe(title, mx, my)
  assert_eq(mst, 0)
  assert_eq(mbg, 0x123456)
  assert_eq(mfg, 0xABCDEF)
  // ② 换色：同一只框再下发，读回必须跟着换。
  let light_bg = @moonui.Color::rgb(0xFF, 0xF8, 0xE1)
  let light_fg = @moonui.Color::rgb(0x21, 0x1A, 0x0F)
  let _ = input.set_style(
    Some(@moonui.style(background=Some(light_bg), foreground=Some(light_fg))),
  )
  let _ = app.step()
  let (ibg2, ifg2, ist2) = @native-macos.text_style_probe(title, ix, iy)
  assert_eq(ist2, 0)
  assert_eq(ibg2, 0xFFF8E1)
  assert_eq(ifg2, 0x211A0F)
  // ③ 撤销：折回继承，退回系统动态色，不能还是下发色。
  let _ = input.set_style(Some(@moonui.style()))
  let _ = ml.set_style(Some(@moonui.style()))
  let _ = app.step()
  let (ibg3, ifg3, _) = @native-macos.text_style_probe(title, ix, iy)
  assert_true(ibg3 != 0x123456 && ifg3 != 0xABCDEF)
  let (mbg3, mfg3, _) = @native-macos.text_style_probe(title, mx, my)
  assert_true(mbg3 != 0x123456 && mfg3 != 0xABCDEF)
  // 负控制：非编辑框 / 不存在的窗口。
  let btn = @moonui.Widget::button(b, "按钮")
  win.set_content(btn)
  let _ = app.step()
  let (bx, by) = scaffold_center(btn.frame(), dpi)
  let (_, _, bst) = @native-macos.text_style_probe(title, bx, by)
  assert_eq(bst, 2)
  assert_eq(@native-macos.text_style_probe("没有这只窗口", 4, 4).2, 1)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T359` 判据缝：C 侧自建 owner + 浮层、读回可观测状态、自收摊。判据只读读数，
/// 不靠 Core 那份账自证。
extern "c" fn c_popup_probe_setup(w : Int32, h : Int32) -> Int32 = "moonui_native_popup_probe_setup"

///|
extern "c" fn c_popup_probe_owned() -> Int32 = "moonui_native_popup_probe_owned"

///|
extern "c" fn c_popup_probe_borderless() -> Int32 = "moonui_native_popup_probe_borderless"

///|
extern "c" fn c_popup_probe_normal_level() -> Int32 = "moonui_native_popup_probe_normal_level"

///|
extern "c" fn c_popup_probe_bad_owner() -> Int32 = "moonui_native_popup_probe_bad_owner"

///|
extern "c" fn c_popup_probe_teardown() -> Unit = "moonui_native_popup_probe_teardown"

///|
/// 浮层 C ABI 的真窗验收（`T359` mac 半）：浮层是 owner 的 childWindow、无边框、
/// 普通层级（不浮到别的应用上）；失效 owner 被拒。负载是可挂 Widget 树的普通窗，
/// 不是 HUD 那种画布——这里只验窗口这层的归属/外观/校验，内容树由 Core 判据验。
/// 负控制：把 `popup_window_new` 还原成 `return 0` → setup 返 -3，第一条就红。
test "原生后端：浮层窗 owned 归属/无边框/普通层级/失效 owner（T359）" {
  assert_eq(c_popup_probe_setup(180, 120), 0)
  // owned：childWindow 关系成立（在 owner 之上 / 最小化一起隐藏由系统担保）。
  assert_eq(c_popup_probe_owned(), 1)
  // 无边框：styleMask 里没有标题栏那四位。
  assert_eq(c_popup_probe_borderless(), 1)
  // 普通层级：不浮到别的应用上（应用内档，与 HUD attached 同口径）。
  assert_eq(c_popup_probe_normal_level(), 1)
  c_popup_probe_teardown()
  assert_eq(c_popup_probe_owned(), -1)
  // 反证：不在活窗表里的野 owner 必须被拒（返回 1 表示"正确返回 0"）。
  assert_eq(c_popup_probe_bad_owner(), 1)
}

///|
/// 焦点写口（`T359` ①）的 mac 真窗验收。浮层是 owned **非激活**的无边框窗：
/// 不把原生焦点搬过去，"浮层拿到键盘"就只在 Core 的账上成立。这条从公开路径
/// （`App::focus_popup`）一路走到 AppKit，钉四件：
///   ① 写口让浮层成为 **keyWindow**——无边框窗默认 `canBecomeKeyWindow` 回 NO，
///      不做这一步焦点换了也收不到键（进程级键盘监听按 `[NSApp keyWindow]` 的
///      firstResponder 认归属）；
///   ② 读口（`native_focused_control`，另一条独立 ABI）回读到的是**那一块面**：
///      换一块面指针就变、换回来还是同一个值（"落在我们的控件上"而不是"落在
///      窗口自己身上"的假绿）；
///   ③ 不可聚焦的面被原生拒（`focus_widget` 回 false），焦点原地不动；
///   ④ 把浮层里的控件配到 owner 窗上 → `InvalidHandle`（句柄配错不许静默）。
///
/// 负控制：①把 `canBecomeKeyWindow` 的 `accepts_key` 分支摘掉 → ① 红（无边框窗
/// `isKeyWindow` 恒 0）；②把写口里那句 `acceptsFirstResponder` 闸摘掉 → ③ 红
/// （不可聚焦的自绘面照样被塞进焦点体系）；两条都实测变红后再恢复。
test "原生后端：焦点写口把键盘交给浮层里的控件（T359①）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let title = "MoonUI 原生 浮层焦点写口"
  let win = app.create_window(title, @moonui.LogicalSize(320.0, 200.0))
  let trig = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(120.0, 24.0),
    fn(_dl, _env) {  },
    focusable=true,
  )
  win.set_content(trig)
  win.show()
  let _ = app.step()
  // 真人点一下触发器的等价物：那条脚手架自己激活应用 + makeKeyAndOrderFront
  // + makeFirstResponder。**前提写在这里而不是借前几条测试的功劳**——进程没被
  // 激活时 `isKeyWindow` 恒 0，判据就会随测试顺序漂（T354 那次踩过）。
  let dpi = @native-common.native_window_dpi(win.handle())
  let (tx, ty) = scaffold_center(trig.frame(), dpi)
  assert_eq(@native-macos.focus_widget_in_window(title, tx, ty), 0)
  let _ = app.step()
  assert_eq(@native-common.native_window_is_key(win.handle()), 1)
  // 宿主焦点账与原生对齐（原生已经是他，写口这条路不该再动任何东西）。
  app.set_focus(Some(trig.target()))
  let popup = app.open_popup(win, @moonui.LogicalSize(180.0, 120.0))
  let plain = @moonui.Widget::custom(b, @moonui.LogicalSize(120.0, 24.0), fn(
    _dl,
    _env,
  ) {

  })
  let face = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(120.0, 24.0),
    fn(_dl, _env) {  },
    focusable=true,
  )
  let face2 = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(120.0, 24.0),
    fn(_dl, _env) {  },
    focusable=true,
  )
  let popup_win = popup.window()
  popup_win.set_content(@moonui.Widget::column(b, 4.0, [plain, face, face2]))
  popup_win.show()
  let _ = app.step()
  let pw = popup_win.handle()
  // 焦点交给浮层内容树里第一只可聚焦的（plain 不可聚焦，被跳过）
  assert_true(app.focus_popup(popup))
  assert_eq(app.focused_target(), Some(face.target()))
  // ① 浮层成了 keyWindow：这就是"键盘真归浮层"的那一半。
  assert_eq(@native-common.native_window_is_key(pw), 1)
  // ② 回读是那块面本身，不是窗口自己。
  let ptr_face = @native-common.native_focused_control(pw)
  assert_true(ptr_face != 0L)
  // 换一块面：指针跟着换（同一窗口里两块面各是各的）
  app.set_focus(Some(face2.target()))
  let ptr_face2 = @native-common.native_focused_control(pw)
  assert_true(ptr_face2 != 0L)
  assert_true(ptr_face2 != ptr_face)
  // 换回来还是原来那个值——反查稳定，不是每次读出个新东西
  app.set_focus(Some(face.target()))
  assert_eq(@native-common.native_focused_control(pw), ptr_face)
  // ③ 不可聚焦的面：原生拒（acceptsFirstResponder 回 NO），读口原地不动
  app.set_focus(Some(plain.target()))
  assert_eq(app.focused_target(), Some(plain.target()))
  assert_eq(@native-common.native_focused_control(pw), ptr_face)
  // ④ 配错窗口：浮层里的控件挂到 owner 窗上问 → 句柄配对不合法，raise
  let raised = try {
    let _ = @moonui.Backend::focus_widget(
      b,
      win.handle(),
      face.handle().unwrap(),
    )
    false
  } catch {
    _ => true
  }
  assert_true(raised)
  // 关浮层 → 焦点归还触发器，宿主重新成为 key（真机上"下拉关掉，键回到输入框"）
  app.close_popup(popup)
  let _ = app.step()
  assert_eq(@native-common.native_window_is_key(win.handle()), 1)
  assert_eq(app.focused_target(), Some(trig.target()))
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// 浮层的锚点摆位（`T359` ②，mac 半边）：`anchor_below` 把浮层摆到触发器
/// 下沿之后，NSWindow 的原点就是"宿主原点 + 触发器相对位置 + 触发器高"——
/// 这条在真机上验的是**摆位真的落到原生窗口上**（`set_position` 的 mac 实现
/// 是 `setFrameOrigin:`，与 GTK 那边"读了也白读"正相反）。
///
/// 之后模拟"WindowServer 把宿主挪走、AppKit 没通知"的中间态，浮层必须跟到新
/// 原点。**如实记一条可观测性边界**：mac 上浮层是 owner 的 childWindow，AppKit
/// 自己就会把它带走，所以这一档即使摘掉 `popups_follow` 也照样绿——"跟随"的
/// 负控制在 Core 的 mock 判据里（`owner 改尺寸 / 换屏改 DPI 时浮层重摆一次`），
/// 那条能看见钩子在不在。
test "原生后端：浮层锚在触发器下沿，宿主挪走后跟过去（T359②）" {
  let b = open_backend_for_testing(220)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 原生 浮层锚点",
    @moonui.LogicalSize(320.0, 200.0),
  )
  win.set_position(@moonui.LogicalPoint(120.0, 160.0))
  let trig = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(120.0, 24.0),
    fn(_dl, _env) {  },
    focusable=true,
  )
  win.set_content(trig)
  win.show()
  let _ = app.step()
  let popup = app.open_popup(win, @moonui.LogicalSize(180.0, 90.0))
  let list = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(180.0, 90.0),
    fn(_dl, _env) {  },
    focusable=false,
  )
  popup.window().set_content(list)
  popup.anchor_below(trig)
  popup.window().show()
  let _ = app.step()
  let tf = trig.frame()
  let o = win.position()
  let want = @moonui.LogicalPoint(
    o.x + tf.origin.x,
    o.y + tf.origin.y + tf.size.height,
  )
  let got = popup.window().position()
  assert_eq(got, want)
  // 宿主被挪走（模拟外部改动）：浮层跟到"新宿主原点 + 同一份锚点偏移"。
  @native-common.native_window_move_external(win.handle(), 300, 220)
  let _ = app.step()
  let o2 = win.position()
  let want2 = @moonui.LogicalPoint(
    o2.x + tf.origin.x,
    o2.y + tf.origin.y + tf.size.height,
  )
  assert_eq(popup.window().position(), want2)
  app.close_popup(popup)
  let _ = app.step()
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
}

///|
/// `T425`：抓屏 ABI（`moonui_native_screen_capture`）的像素判据。
///
/// 为什么这条非得到真桌面不可：这条 ABI 的产品用途是截屏，它拿的是 WindowServer
/// 合成后的画面；`snapshot_all` 那条走 `cacheDisplayInRect:`、读的是本进程视图自绘，
/// 两条完全不是一路（前者要屏幕录制授权、后者不要）。用后者去验前者，验的是空气。
///
/// 形状：摆一只纯品红的窗上屏 → 抓**整屏** → 解 PNG 扫一遍找品红 → 量它的外接框
/// → 再按框的边界抓一条窄带。不按"窗口逻辑坐标 × scale + 菜单栏偏移"去算采样点，
/// 是因为那要跨逻辑原点、visibleFrame 偏移、backingScale 三层换算，算错就把判据
/// 变成对换算的考试；扫全图只问一句真话——刚摆上屏的东西，抓下来了没有、有多大。
///
/// 三段判据，各自有独立的负控制实测（都是改**语义**，不是改符号）：
/// ① 图的物理尺寸 = 请求的物理像素，且 IHDR 头是 PNG；
/// ② 品红外接框 ≈ 480×360 像素（窗内容 240×180 逻辑点 @2x）。**这条抓的是本轮
///    实测过的那个 bug**：`sourceRect` 按点、`width/height` 按像素，而
///    `SCDisplay.width` 在 macOS 15 返回点宽把 scale 骗成 1.0——表现就是"图尺寸
///    照样对、内容压进左上 1/4"。负控制把 scale 退回错误算法后，框当场掉到
///    192×160（实测），这条红。
/// ③ 跨左边界抓的 64×16 窄带里必须两种颜色都在。钉的是"子区域抓取与整屏抓取用
///    同一套坐标"：负控制只把 `sourceRect` 的原点除以 scale 去掉（整屏 x=0 不受
///    影响，② 照样绿），窄带里品红就变 0 格（实测），这条红。
///
/// 授权：没有屏幕录制授权时 ABI 返回空 bytes（诚实的失败）。这里打印 `SKIP` 后
/// 收尾——CI 的 mac runner 上没有这个授权，硬断言会让门禁常年红；本机有授权时这条
/// 是真跑的。所以**负控制不能走"改成 return 空 bytes"**：那只会变成 SKIP。
///
/// 为什么所有断言都在 `b.terminate()` **之后**：为了不被别人挡住，这扇窗得置到屏保级
/// （`window_set_level(win, 2)`），它留在屏上会盖住同进程后面那些真窗口测试的输入区
/// ——本轮实测：`T129` 的 ⌘A/⌘C/⌘V、`T102` 的键盘收键、`T354` 的 HUD 层级全被带红
/// 过。所以抓完就收窗收应用，判据只对着**已经抓下来的 bytes** 说话，失败了也不留活窗。
test "原生后端：抓屏 ABI 抓到刚上屏的窗，内容不缩水（T425）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 抓屏 T425",
    @moonui.LogicalSize(240.0, 180.0),
  )
  // 摆在主屏可见区左上 200px 处：远离 Dock / 菜单栏，也不至于被挤出屏外。
  win.set_position(@moonui.LogicalPoint(200.0, 200.0))
  let face = @moonui.Widget::custom(b, @moonui.LogicalSize(240.0, 180.0), fn(
    dl,
    env,
  ) {
    dl.fill_rect(0.0, 0.0, env.width(), env.height(), rgb=0xFF00FF)
  })
  win.set_content(face)
  win.show()
  // 置到屏保级：判据读的是**合成后的整屏**，窗被别人盖住就只剩一条缝——本轮实测过
  // 同一份代码在 IDE 在前时量出来的品红框是 32×352（一条竖缝），而整屏抓取本身是
  // 对的。不是抓屏坏了，是判据没把"看得见"先安排上。
  @native-common.native_window_set_level(win.handle(), 2)
  let _ = app.step()
  // 等 WindowServer 把这一帧真正合成上去：抓屏抓的是它那份，不是我们的视图树。
  let settle = @native-common.native_time_ms()
  while @native-common.native_time_ms() - settle < 600 {
    let _ = @native-common.native_wait_messages(10)
  }
  let (pw, ph) = @native-common.native_screen_work_area()
  let png = @native-common.native_screen_capture(0, 0, pw, ph)
  let has_png = png.length() > 0
  let mut iw = 0
  let mut ih = 0
  let mut sig_ok = false
  let mut box_w = -1
  let mut box_h = -1
  let mut edge_hit = -1
  let mut edge_miss = -1
  if has_png {
    // `png_be32` 与 `T410` 用同一个大端读口（IHDR 宽在 16..19、高在 20..23）。
    sig_ok = png[0].to_int() == 0x89 && png[1].to_int() == 0x50
    iw = png_be32(png, 16)
    ih = png_be32(png, 20)
    // 借画布解 PNG（既有 ABI，不新增 C 口），隔 32 像素扫品红。
    let c = @native-common.canvas_create()
    @native-common.canvas_begin_frame(c, iw, ih)
    @native-common.canvas_draw_image(c, png, 0, 0, iw, ih)
    @native-common.canvas_end_frame(c)
    let mut minx = iw
    let mut maxx = -1
    let mut miny = ih
    let mut maxy = -1
    let mut y = 0
    while y < ih {
      let mut x = 0
      while x < iw {
        // 读像素越界/全透明会 raise：整屏快照不该有透明像素，真碰上就当"不是品红"。
        let px = @native-common.canvas_read_pixel(c, x, y) catch { _ => -1 }
        let r = px / 0x10000
        let g = px / 0x100 % 0x100
        let bl = px % 0x100
        if r > 200 && g < 60 && bl > 200 {
          if x < minx {
            minx = x
          }
          if x > maxx {
            maxx = x
          }
          if y < miny {
            miny = y
          }
          if y > maxy {
            maxy = y
          }
        }
        x = x + 32
      }
      y = y + 32
    }
    // ⚠️ 框是**画布**坐标，而 `canvas_draw_image` 沿 CG 既有契约把 PNG 上下翻转
    // （`T190` / `T410`）：画布 y = 图高 − PNG 行。PNG 行就是屏幕行，所以框顶在
    // 屏上是 `ih − maxy`；忘了这一步会抓到屏幕下方对称的位置（本轮实测）。
    // 带从 `minx − 32` 起、宽 64：`minx` 是**步长网格**上第一个命中的列，真边界
    // 落在它左边 32 像素以内（实测晚一格），所以边界必然在这条带里，不必知道它的
    // 精确位置。带内采样取同一个 y，翻转与否都不影响那一行。
    if maxx >= 0 && maxy >= 0 {
      box_w = maxx - minx
      box_h = maxy - miny
      let band = @native-common.native_screen_capture(
        minx - 32,
        ih - maxy + 40,
        64,
        16,
      )
      if band.length() > 0 {
        let c2 = @native-common.canvas_create()
        @native-common.canvas_begin_frame(c2, 64, 16)
        @native-common.canvas_draw_image(c2, band, 0, 0, 64, 16)
        @native-common.canvas_end_frame(c2)
        let mut hit = 0
        let mut miss = 0
        let mut bx = 0
        while bx < 64 {
          let px = @native-common.canvas_read_pixel(c2, bx, 8) catch { _ => -1 }
          let r = px / 0x10000
          let g = px / 0x100 % 0x100
          let bl = px % 0x100
          if r > 200 && g < 60 && bl > 200 {
            hit = hit + 1
          } else {
            miss = miss + 1
          }
          bx = bx + 2
        }
        edge_hit = hit
        edge_miss = miss
        @native-common.canvas_destroy(c2)
      }
    }
    @native-common.canvas_destroy(c)
  }
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
  if has_png == false {
    println(
      "SKIP T425：抓屏返回空 bytes（本机没有屏幕录制授权，判据无从观测）",
    )
  } else {
    println(
      "T425 IHDR \{iw}×\{ih}（请求 \{pw}×\{ph}）品红框 \{box_w}×\{box_h}（期望约 480×360，步长 32 容差 ±64）边界带 品红 \{edge_hit} / 非品红 \{edge_miss}",
    )
    assert_true(sig_ok)
    assert_eq(iw, pw)
    assert_eq(ih, ph)
    // ① 找不到品红就是红：整屏图里没有我们刚摆上屏的东西。
    assert_true(box_w >= 416 && box_w <= 544)
    assert_true(box_h >= 296 && box_h <= 424)
    // ② 窄带里两种颜色都得在：缺哪一边都说明边界不在这条带的中间。
    assert_true(edge_hit > 0)
    assert_true(edge_miss > 0)
  }
}

///|
/// `T435`：窗口无边框（`moonui_native_window_set_frameless`）的真窗判据。
///
/// 为什么非得到真窗不可：这条 ABI 的产品价值是"整块屏都归窗口"——菜单栏与
/// Dock 也盖得住。而**夹紧是 AppKit 干的**（带标题栏的窗，`setContentSize`
/// 会把整屏请求压回可见区），MoonBit 侧 Core 的 clamp 一位都不差，纯计算判据
/// 永远绿。所以这里直接对着 ABI 说三句话：
///
/// ① 有边框时整屏请求**真的被夹**：宽给到、高给不到（本机 2880 只给 1327，
///    再减标题栏只剩 1299）。这一段同时是 ② ③ 的负控制——谁把
///    `set_frameless` 改回空操作，② ③ 立刻红，而 ① 照旧绿，说明红的是"档
///    没生效"、不是环境变了。
/// ② 无边框之后同一个请求原样落地：内容尺寸 == 整屏、位置 == (0, 0)（全局
///    刻度、主屏物理顶边为原点；`T440` 起 `set_position` 与 `display_list`
///    同一套）。两条合起来就是"窗口真正覆盖了整块屏"的几何证明。
/// ③ 读回四位 == 15：无标题栏 / 无阴影 / 客户区铺满整窗 / 能成为 keyWindow。
///    最后那位钉的是"无边框窗默认接不住键盘"那个坑——不补这一位，Enter 保存、
///    Esc 退出、文字工具的输入法会全哑，而且判据以外的路径全看不出来。
///
/// 与 `T425` 同一条纪律：断言都在 `b.terminate()` **之后**才做。这扇窗是普通
/// 层级、又会被调到整屏大，留在屏上会挡住后面那些真窗测试的输入区。
test "原生后端：无边框窗能铺满整屏（T435）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 无边框 T435",
    @moonui.LogicalSize(240.0, 180.0),
  )
  win.show()
  let _ = app.step()
  let h = win.handle()
  let (sw, sh) = @native-common.native_screen_bounds()
  let (_, oy) = @native-common.native_screen_work_area_origin()
  // ① 有边框：同样的整屏请求，系统夹回可见区。坐标是**全局刻度**（`T440` 起
  //    `set_position` / `window_position` 与 `display_list` 同一套：主屏物理
  //    顶边为原点、y 向下），整屏就是 `(0, 0)`。
  @native-common.native_window_set_content_size(h, sw, sh)
  @native-common.native_window_set_position(h, 0, 0)
  let (cw0, ch0) = @native-common.native_window_content_size(h)
  let bits0 = @native-common.native_window_frameless(h)
  // ② 开无边框后，同一个请求原样落。
  @native-common.native_window_set_frameless(h, true)
  @native-common.native_window_set_content_size(h, sw, sh)
  @native-common.native_window_set_position(h, 0, 0)
  let (cw1, ch1) = @native-common.native_window_content_size(h)
  let (px1, py1) = @native-common.native_window_position(h)
  let bits1 = @native-common.native_window_frameless(h)
  // ④ 同一条"整屏摆位"再走一遍 **Core**：负坐标必须原样落。这一段盯的是
  //    `T435` 的真根因——`Scale::to_physical_point` 是命中判定的口径，把负数
  //    夹成 0；`NativeBackend::set_window_position` 以前用它，于是负坐标静默
  //    变 0。全局刻度里主屏整屏是 `(0, 0)` 不再带负数，改用 x 作等价负控制：
  //    副屏挂在主屏左侧时 x 为负，AppKit 对没有屏覆盖的 x 也不裁剪（实测
  //    -30pt 原样落），走的是同一条 `round().to_int()` 换算。
  let scale = @native-common.native_window_dpi(h).to_double() / 96.0
  win.set_position(@moonui.LogicalPoint(-30.0, 0.0))
  let (cx_core, _) = @native-common.native_window_position(h)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
  println(
    "T435 有边框 内容 \{cw0}×\{ch0} bits=\{bits0} / 无边框 内容 \{cw1}×\{ch1} 位 (\{px1},\{py1}) bits=\{bits1} / Core 摆位 x=\{cx_core}（整屏 \{sw}×\{sh}，工作区顶边 off_y=\{oy}）",
  )
  // ① 有边框这张确实被夹：宽给到、高给不到。读回 8 = 只有"能成为 keyWindow"
  //    那一位（有标题栏 / 有阴影 / 客户区没有铺满）——顺带证明 getter 不是写死的 15。
  assert_eq(cw0, sw)
  assert_true(ch0 < sh)
  assert_eq(bits0, 8)
  // ② 无边框之后原样落：这正是"盖住菜单栏与 Dock"的几何。
  assert_eq(cw1, sw)
  assert_eq(ch1, sh)
  assert_eq(px1, 0)
  assert_eq(py1, 0)
  // ③ 四位齐全。
  assert_eq(bits1, 15)
  // ④ Core 那条换算没有把负坐标夹成 0（x / y 共用同一行换算）。
  assert_eq(cx_core, (-30.0 * scale).round().to_int())
}

///|
/// `T437`：覆盖窗的"用户拖不动档"（`moonui_native_window_set_movable`）。
///
/// 背景：本机 `defaults read -g NSWindowShouldDragOnGesture` = 1——隐藏开关
/// "⌃⌘+窗口任意处拖动 = 抓起整窗"，它抓得住没有标题栏的无边框覆盖窗；再叠上
/// macOS 15+ 的平铺手势（拖到边缘/菜单栏改窗口大小），用户实测把满屏覆盖窗
/// 从左上角往中心一拖就拖小了。修法是 AppKit 的官方契约：`isMovable = NO`
/// 时"其相对屏幕位置会始终保留"，且**程序化 set_position 不受影响**。
///
/// 判据三段：①默认读回 1（证明 getter 不是写死的 0）；②上档后读回 0、恢复后
/// 回 1；③**上档期间程序化摆位照常落地**——不可拖不能把 `set_position` 也拦了，
/// 那会把覆盖窗钉死在原地（它启动时要摆 (0, -off_y)）。
///
/// 证据边界：合成事件进不了 WindowServer（探针实测），"⌃⌘ 拖动真的拖不动"
/// 这一段只能人验；这里钉的是档位状态与程序化路径不被误伤。
test "原生后端：覆盖窗不可拖动档（T437）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 不可拖动 T437",
    @moonui.LogicalSize(240.0, 180.0),
  )
  win.show()
  let _ = app.step()
  let h = win.handle()
  let m0 = @native-common.native_window_movable(h)
  @native-common.native_window_set_movable(h, false)
  let m1 = @native-common.native_window_movable(h)
  @native-common.native_window_set_position(h, 0, 100)
  let (px, py) = @native-common.native_window_position(h)
  @native-common.native_window_set_movable(h, true)
  let m2 = @native-common.native_window_movable(h)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
  println(
    "T437 movable 默认=\{m0} 上档=\{m1} 程序化摆位=(\{px},\{py}) 恢复=\{m2}",
  )
  assert_eq(m0, 1)
  assert_eq(m1, 0)
  assert_eq(px, 0)
  assert_eq(py, 100)
  assert_eq(m2, 1)
}

///|
/// `T437`（续）：无边框档的**用户缩放否决**。根因（真机调用栈实锤）：抓屏走
/// ScreenCaptureKit→ReplayKit，`-[RPScreenRecorder
/// setWindowRotationLocked:]_block_invoke` 会从 dispatch 队列对 keyWindow 调
/// `setStyleMask |= Resizable`——"无边框 + Resizable"并存的边缘缩放热区就活了
/// （用户从屏幕左上角一拖，满屏覆盖窗就缩走、右下角锚定）。两层收口：
/// setStyleMask 覆盖在档上剥位（谁塞的都剥）+ `windowShouldResize` 在档上否决
/// （剥位挡不住的发起方走这扇门）。判据走 `should_resize` 缝——AppKit 用户
/// live resize 与它同一条委托路径，程序化 setContentSize/setFrame 不经。
/// ①普通有边框窗放行 1（证明缝不是写死的 0）；②无边框档下模拟 ReplayKit
/// 塞位（`set_resizable(true)` 走同一条覆盖）后仍否决 0、且 frameless 四位
/// 还是 15（剥口没让位面脏掉）；③退出档恢复后放行 1——否决随档走，不能把
/// 普通窗的用户缩放也拦了。
test "原生后端：无边框档否决用户缩放（T437 续）" {
  let b = open_backend_for_testing(200)
  b.init()
  let app = @moonui.App(b)
  let win = app.create_window(
    "MoonUI 无边框缩放否决 T437",
    @moonui.LogicalSize(240.0, 180.0),
  )
  win.show()
  let _ = app.step()
  let h = win.handle()
  let s0 = @native-common.native_window_should_resize(h, 100, 80)
  @native-common.native_window_set_frameless(h, true)
  let f0 = @native-common.native_window_frameless(h)
  // 模拟 ReplayKit：事后把 Resizable 塞回无边框窗（同一入口同一覆盖）
  @native-common.native_window_set_resizable(h, true)
  let s1 = @native-common.native_window_should_resize(h, 100, 80)
  let f1 = @native-common.native_window_frameless(h)
  @native-common.native_window_set_frameless(h, false)
  @native-common.native_window_set_resizable(h, true)
  let s2 = @native-common.native_window_should_resize(h, 100, 80)
  b.terminate()
  assert_eq(@native-common.native_live_handles(), 0)
  assert_eq(s0, 1)
  assert_eq(f0, 15)
  assert_eq(s1, 0)
  assert_eq(f1, 15)
  assert_eq(s2, 1)
}
