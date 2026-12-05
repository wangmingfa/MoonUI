///|
/// `moon-shot-native`：三端截图工具（区域选择 / 八向调整 / 保存 PNG）。
///
/// 分工：抓屏与窗口层级是框架 ABI（`backends/native-common`），本 example
/// 保持纯 MoonBit——`examples/` 纯净门禁止 `.c` / `.m` 与 `native-stub`。
///
/// 交互：启动即抓一张全屏快照铺在覆盖窗上；拖拽框选，松手后可拖八个手柄
/// 调整、拖选区内部平移；`Enter` 保存（**没选区时存整屏**），`Esc` 退出。
/// 保存时先把覆盖窗藏起来、等一拍让 compositor 撤掉，再按选区物理像素重抓
/// 一次——这样落盘的是干净的原图，不会截到自己的暗化层与边框。
///
/// 几何全在 `geom.mbt`（纯计算、带判据）；本文件只管事件与绘制。

///|
/// 拖拽的五种状态。payload 都是"按下那一刻的快照"，移动时按它重算——
/// 不累计增量（累计式在 clamp 边界上会漂移：贴边拖一下就再也回不来）。
enum Drag {
  Idle
  /// 框选中：起点（逻辑坐标）。
  Drawing(Double, Double)
  /// 平移中：按下点与矩形左上角的偏移 + 按下时的尺寸。
  Moving(Double, Double, Double, Double)
  /// 调整中：拖的是哪个手柄 + 按下时的矩形。
  Adjusting(Handle, Rect)
  /// 画标注中：起点（逻辑坐标）。与 `Drawing` 分开是因为松手后做的事完全
  /// 不同——框选要落选区，画标注要进历史。
  Annotating(Double, Double)
  /// 拖一条已选中的标注（`T452`）：下标 + 按下点相对标注左上角的偏移。
  /// 松手时按这个偏移整体平移，而不是每帧重算——每帧重算会累积浮点误差，
  /// Retina 上会看到标注一点点漂。
  MoveSel(Int32, Double, Double)
  /// 框选式多选（`T455`）：从起点拖一个矩形圈标注。与 `Drawing` 分开是
  /// 因为松手后做的事不同——框选不落选区，只把圈住的标注并进 `sel`。
  /// 是否把框并进已有选中（Shift）在按下时定死，存进第一项，避免中途
  /// 松开修饰键改变语义。
  Marquee(Double, Double, Bool)
}

///|
struct Shot {
  /// 当前页（`T469`）：`MainPage` = 主设置页（普通窗、Dock 图标在），
  /// `ShotPage` = 整屏截图覆盖页。两页同一个窗口，只换形态与绘制。
  mut mode : UiMode
  mut rect : Rect
  /// 选区过渡（`T472`）：悬停自动框选换到另一只窗时，从旧框滑到新框。
  /// `None` = 没有在过渡。`rect` 始终是**终点**——命中判定、保存、标注坐标
  /// 都按它算，过渡只影响绘制，所以过渡途中按下鼠标不会框住一个幻影位置。
  mut anim : RectAnim?
  mut drag : Drag
  mut has_region : Bool
  mut saved : Bool
  /// 当前工具（`Select` = 框选/调整，其余 = 画标注）。
  mut tool : Tool
  /// 已提交的标注 + 撤销/重做栈。
  mut hist : History
  /// 正在画的那一条（松手才进历史）；`None` = 没在画。
  mut pending : Annot?
  /// 画笔/高亮的采样点。与 `pending` 分开存是因为每来一个鼠标点都要往里
  /// push，而 `Annot` 是不可变的（每次都要重建）。
  mut pen_pts : Array[(Double, Double)]
  /// 光标位置（逻辑坐标）；`None` = 光标不在窗内，不画放大镜。
  mut cursor : (Double, Double)?
  /// 启动时抓到的整屏 PNG 解出来的画布（取色用）；解码失败时为 `None`。
  /// 可换：`T432` 起「对已有图再裁」会整份换掉底图（见 `load_image`）。
  mut img : @native-common.Canvas?
  /// 画布尺寸（PNG 的物理像素宽高）。
  mut iw : Int32
  mut ih : Int32
  /// 逻辑坐标 → 底图像素的换算（`T432` 裁剪）：抓屏那条恒等于屏幕 scale；
  /// 换底图之后按"图铺满视口"重算（见 `load_image`），因为 Image 控件显示的
  /// 永远是等比铺满视口的那张，取色/烧入必须与它同一口径，否则取色偏出画面。
  mut scale : Double
  /// 窗口盖住的那块屏幕的 PNG（显示 / 放大镜取色用，与内容坐标 1:1）。
  /// `T435` 起窗口是无边框整屏窗，所以它就是整屏那张。
  mut image : Bytes
  /// 整屏 PNG（`T432`）：没选框时原样落盘，这样菜单栏与 Dock 也在文件里。
  /// `T435` 之后与 `image` 是同一批像素，留这个字段当"落盘走整屏"的读数。
  mut full : Bytes
  /// 底图是不是**抓屏**来的（`T432` 裁剪）：换过底图之后 `false`。回落那条
  /// "藏窗重抓屏幕"只对抓屏来的底图有意义；对一张打开的图重抓屏幕等于保存
  /// 桌面，必须挡掉并如实报失败。
  mut from_capture : Bool
  /// 内容坐标 → 屏幕坐标的偏移（物理像素）。`T435` 起窗口铺满整块屏，内容
  /// 原点就是屏幕原点，恒 `(0, 0)`；字段留着是因为换算点不止一处（取色、
  /// 回落重抓），删掉反而要满文件改常量。
  off_x : Int32
  off_y : Int32
  /// 这一次落盘是不是**烧入**路径（`T430`）：状态栏与底栏文案要据它说话，
  /// 不能再像以前那样一律写"标注未烧入"。
  mut baked : Bool
  /// 正在编辑的文字（`T434`）：一个落点 + 一段正文 + 插入点。`None` = 没在
  /// 编辑。代理接管时正文以原生隐形 `NSTextView` 为准，每帧镜像到这里。
  mut edit : TextEdit?
  /// 正在等文字的气泡框（`T451`）：拖出框之后先不落章，等用户把话打完再
  /// 连同正文一起进历史。`None` = 没有悬着的气泡。空正文按"空气泡"丢掉。
  mut bubble : Annot?
  /// 选中的标注下标（`T452` 单选 → `T453` 多选）：只在选择工具下有意义，
  /// 空 = 没选中。按"最近点中的排最后"存放，最后一个就是**主选中项**
  /// （状态行、层级这类只认一条的操作都作用在它上面）。
  /// 任何会改历史条数的操作都要把它清空或整体重映射——否则下一次操作会
  /// 指到别的标注上。
  mut sel : Array[Int32]
  /// 拖动开始时**每条**选中标注的快照（`T453`），下标与 `sel` 一一对应。
  /// 位移始终按"快照 + 当前指针"算，不按当前值累加，避免每帧读回刚写进去
  /// 的值把浮点误差滚大。
  mut sel_bases : Array[Annot]
  /// 框选式多选（`T455`）拖动中的框（逻辑坐标）；`Idle` 之外的拖拽状态里
  /// 只有 `Drag::Marquee` 会用它。零尺寸 = 没在框选。
  mut sel_preview : Rect
  mut status : String
  /// 自动框选（`T436`）：当前选区是不是"悬停自动命中窗口"来的（而不是用户
  /// 手拖的）。用户一旦按下鼠标就清掉，之后悬停不再抢——只在没有手势时生效。
  mut auto : Bool
  /// 悬停节流的时间戳（`native_time_ms`），约 30ms 一次重查命中。
  mut hover_ms : Int32
  /// 可见窗口缓存（`T436`/`T471`）：命中查表用。进截图层时重查一次，悬停期间
  /// 按较慢的节流（`winref_ms`）再刷——用户可能在截图时开合别的窗口。列表用
  /// `native_window_list_excluding_window(win_shot)` 取，所以主设置窗与贴图窗
  /// 都在里面（它们跟别人的窗一样能框），只有整屏覆盖窗被排除。
  /// 空 = 本平台缺席（Wayland）或没有可见窗，悬停保持手动框选。
  mut windows : Array[@native-common.WindowInfo]
  /// 窗口列表上次重查的时刻（`native_time_ms`）。与 30ms 的指针命中节流分开：
  /// 枚举是系统调用 + 一次打包，没必要跟着指针跑。
  mut winref_ms : Int32
  /// 样式面板当前选中的颜色 / 线宽下标（`T427`）：只影响**接下来**画的标注。
  mut style_color : Int32
  mut style_width : Int32
  /// 文字字号档下标（`T459`）：文字工具下下排格子选的是它，不是线宽。与
  /// `style_width` 分开存——切到文字再切回去，线宽档不该被字号覆盖。
  mut style_font : Int32
  /// 文字对齐（`T463`）：0 左 / 1 中 / 2 右，只影响**接下来**落下的文字。
  mut style_align : Int32
  /// 文字加粗（`T463`）：同上，只影响接下来落下的文字。
  mut style_bold : Bool
  /// 文字斜体（`T463`）：同上。
  mut style_italic : Bool
  /// 设置面板（`T442`）是否打开。打开时盖住画布与工具条，点面板外关闭。
  mut settings_open : Bool
  /// 当前主题（只影响界面色，`chrome(theme)`）。
  mut theme : Theme
  /// 截图历史（`T457`）：最近保存的条目（最新的在最前），读盘一次、保存时追加。
  /// 面板（`H`）列出来、点一条就按 `load_image` 换回那张图继续编辑。
  mut recent : Array[RecentEntry]
  /// 历史面板是否打开。与设置面板一样是模态：点面板外关闭。
  mut recent_open : Bool
  /// 图片分割/拼合面板（`T460`）：⌘S 开关，段数在面板里调，Enter 落盘。
  /// 与其它面板一样是模态。字段可变性在 `SplitSession` 里面，这层不必 `mut`。
  split : SplitSession
  /// 贴图窗管理页（`T461`）是否打开。⌘P 开关，与其它面板同级模态。
  mut pinmgr_open : Bool
  /// 贴图窗的只读镜像（`T461`）：`paint` 是顶层函数，拿不到 `main` 里的
  /// 窗口数组；管理页要画"每张图的尺寸与落点"，所以在这里留一份每张的
  /// `(w, h, x, y)`（逻辑点）。窗口句柄不进 `Shot`——动作（提到最前 / 关掉）
  /// 都在 `main` 里按同一顺序的下标去做。
  mut pin_rows : Array[(Double, Double, Double, Double)]
  /// 应用内录屏会话（`T464`）：`None` = 没在录。起停用 ⌘R / Ctrl+R（裸 `r`
  /// 是矩形工具，与 `Tool::hotkey` 冲突，走修饰键与 ⌘S/⌘P 同族）。帧攒在
  /// 会话里，停止时按当前选区裁剪编码——字段可变性在 `RecSession` 里面。
  mut rec : RecSession?
  /// 录屏输出格式的镜像（`T464`）：settings.rec_format 的画布侧只读副本，
  /// 面板行尾回显与停止时编码都看它。来源与 `theme`/`style_*` 同一模式。
  mut rec_format : String
  /// 全局截屏热键（`T486`）的画布侧镜像：`cmd+shift+4` 这类 chord，空 = 没设。
  /// 主页设置第 6 行回显、启动时按它注册。
  mut hotkey : String
  /// 正在录全局热键（`T486`）：主设置页第 6 行点下去之后为真，下一次 KeyDown
  /// 归它（Esc 取消、Delete 清除、其余组合装上）。窗口不在前台也收不到键，
  /// 这是页内交互，不是全局监听。
  mut hk_typing : Bool
  /// 快捷键表（`T465`）：默认表 + 设置文件覆盖，启动时建一次，改键就地换新表。
  /// 主截图页与新建贴图窗都从这里查键，不再各自写死。
  mut keymap : KeyMap
  /// 快捷键页是否打开（从设置面板第 6 行进）。与其它面板同级模态。
  mut keys_open : Bool
  /// 正在等新键的动作；`None` = 没在捕获。捕获时整段按键归它。
  mut key_capture : KeyAction?
  /// 快捷键页的提示（冲突 / 保留键 / 已改绑），画在页脚。
  mut key_msg : String
  /// 水印参数（`T478`）：settings.wm 的画布侧镜像，面板改它、预览与烧入都读它。
  wm : Watermark
  /// 水印页是否打开（从设置面板第 7 行进）。与其它面板同级模态。
  mut wm_open : Bool
  /// 水印文字输入中（ASCII）：面板里点"文字"行进入，Enter/Esc 结束。
  mut wm_typing : Bool
  /// 字体选择页是否打开（`T484`，从水印页"字体"行进）。
  mut fonts_open : Bool
  /// 字体选择页的页码（0 起）。
  mut font_page : Int32
  /// 启动时枚举一次本机已装字族；空 = 本平台没给/枚举失败，仍可用预设。
  font_list : Array[String]
}

///|
/// PNG IHDR 里的大端 32 位。只用于读宽高，不做校验——宽高在 16..23 字节，
/// 高位不会是 1，所以有符号 Int 也够用。
fn be32(b : Bytes, at : Int32) -> Int32 {
  (b[at].to_int() << 24) |
  (b[at + 1].to_int() << 16) |
  (b[at + 2].to_int() << 8) |
  b[at + 3].to_int()
}

///|
/// 开头 8 字节是不是 PNG 签名（`89 50 4E 47 0D 0A 1A 0A`）。
///
/// 换底图只认 PNG：宽高按 IHDR 固定偏移读（`be32` 16/20），喂一个别的格式
/// 会读出天文数字当尺寸（实测 24 字节文本文件读到 `774778414×774778414`），
/// 后面"解码失败 → 烧入失败 → 回落"只好兜底。签名在门口挡掉最省事。真跑
/// 判据：`MOON_SHOT_DEMO_OPEN=<非 PNG 文件>` 应打印拒绝并且**不换**底图。
fn is_png(b : Bytes) -> Bool {
  b.length() >= 24 &&
  b[0] == 0x89 &&
  b[1] == 0x50 &&
  b[2] == 0x4E &&
  b[3] == 0x47 &&
  b[4] == 0x0D &&
  b[5] == 0x0A &&
  b[6] == 0x1A &&
  b[7] == 0x0A
}

///|
/// 把抓到的 PNG 解进一张画布，供逐像素取样。
///
/// 走的是既有 canvas ABI（不新增 C 口）；解码失败（空 bytes / 尺寸不合法）
/// 返回 `None`，放大镜自动不画——取色是附加能力，不该拖垮截图本身。
fn decode_png(png : Bytes) -> @native-common.Canvas? {
  if png.length() < 24 {
    return None
  }
  let w = be32(png, 16)
  let h = be32(png, 20)
  if w <= 0 || h <= 0 {
    return None
  }
  let c = @native-common.canvas_create() catch { _ => return None }
  @native-common.canvas_begin_frame(c, w, h) catch {
    _ => return None
  }
  @native-common.canvas_draw_image_upright(c, png, 0, 0, w, h) catch {
    _ => return None
  }
  @native-common.canvas_end_frame(c) catch {
    _ => return None
  }
  Some(c)
}

///|
/// 取逻辑坐标处那一个像素的颜色（`0xRRGGBB`，失败 -1）。
///
/// 只需要一步换算：逻辑 → 物理（乘 scale）。**不再翻行**——画布是用
/// `draw_image_upright` 解的（`T430`），画布第 y 行就是图第 y 行。老那条
/// `draw_image` 的方向是平台相关的（mac 上下颠倒、Windows/Linux 正立），
/// 按它写会让"取色"在三端里有两端读到镜像位置的像素。
fn sample_color(
  img : @native-common.Canvas,
  iw : Int32,
  ih : Int32,
  lx : Double,
  ly : Double,
  scale : Double,
) -> Int32 {
  let px = (lx * scale).to_int()
  let py = (ly * scale).to_int()
  if px < 0 || py < 0 || px >= iw || py >= ih {
    return -1
  }
  @native-common.canvas_read_pixel(img, px, py) catch {
    _ => -1
  }
}

///|
/// 解析 `x,y`（演示开关用）。解析不出来就当没设，不报错——取证开关不该
/// 让正常启动失败。
fn parse_point(v : String) -> (Double, Double)? {
  let parts = v.split(",").collect()
  if parts.length() != 2 {
    return None
  }
  let x = (@string.from_str(parts[0][:]) : Double) catch { _ => return None }
  let y = (@string.from_str(parts[1][:]) : Double) catch { _ => return None }
  Some((x, y))
}

///|
fn color_hex(px : Int32) -> String {
  @moonui.Color::rgb((px >> 16) & 255, (px >> 8) & 255, px & 255).to_hex()
}

///|
/// 放大镜的常量口径：13 格、每格 10pt，方块 130；HEX 条 6 间距 + 22 面板。
///
/// 抽成常量而不是在画与摆两处各写一份：`loupe_bolt` 要用它算这块自绘面的
/// 声明尺寸，`draw_loupe` 要用它画格子，两处对不齐就是"面板裁掉一半"。
fn loupe_cell() -> Double {
  10.0
}

///|
fn loupe_n() -> Int32 {
  13
}

///|
fn loupe_box() -> Double {
  loupe_n().to_double() * loupe_cell()
}

///|
fn loupe_bar_h() -> Double {
  6.0 + 22.0
}

///|
/// 放大镜：光标周围 13×13 逻辑点、每点 10pt 的方块，中心格红框标出，下方
/// 跟一行 HEX。
///
/// 画在**自己的小面**里（`T467` ③）：`(0, 0)` 就是这块面的左上角，落点由
/// `loupe_bolt` 用 `set_display_offset` 摆。这样鼠标每移一步只重画 130×158
/// 这一小块，不再牵动整张全屏面（底图暗化 + 全部标注）。
///
/// 每帧只做**一次** `canvas_read_region` 取回 13×13 个取样点的包围盒——原来是
/// 逐格 `canvas_read_pixel`，169 次跨语言调用（`T467` ②）。像素来自启动时
/// 那张图，不需要重抓屏幕，所以"取色"是零副作用的。
fn draw_loupe(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
  img : @native-common.Canvas,
  cx : Double,
  cy : Double,
) -> Unit {
  let n = loupe_n()
  let half = n / 2
  let cell = loupe_cell()
  let box = loupe_box()
  let (x0, y0, rw, rh) = loupe_sample_box(cx, cy, n, st.scale, st.iw, st.ih)
  // 取整口径与旧的 `sample_color` 逐位相同（`(v * scale).to_int()` 截断），
  // 否则放大镜里的格子会整体偏半格——这种差分只能靠人眼比对。
  let bytes = if rw > 0 && rh > 0 {
    @native-common.canvas_read_region(img, x0, y0, rw, rh, 1)
  } else {
    b""
  }
  let mut j = 0
  while j < n {
    let mut i = 0
    while i < n {
      let px = ((cx + (i - half).to_double()) * st.scale).to_int()
      let py = ((cy + (j - half).to_double()) * st.scale).to_int()
      let c = loupe_pick(bytes, x0, y0, rw, px, py)
      // 取样失败画成底色而不是跳过：跳一格会留下洞，看起来像绘制 bug。
      let rgb = if c < 0 { 0x203040 } else { c }
      dl.fill_rect(i.to_double() * cell, j.to_double() * cell, cell, cell, rgb~)
      i = i + 1
    }
    j = j + 1
  }
  dl.stroke_rect(0.0, 0.0, box, box, width=1.5, rgb=0x4C9AFF)
  dl.stroke_rect(
    half.to_double() * cell,
    half.to_double() * cell,
    cell,
    cell,
    width=1.5,
    rgb=0xFF3B30,
  )
  // 中心点就是 `i == j == half` 那一格，直接从同一块读回里取，不再单独读一次。
  let center = loupe_pick(
    bytes,
    x0,
    y0,
    rw,
    (cx * st.scale).to_int(),
    (cy * st.scale).to_int(),
  )
  let hex = if center < 0 { "#??????" } else { color_hex(center) }
  let label = "\{hex}    C 复制"
  let (tw, _) = env.measure_text(label, 12.0, true)
  dl.fill_rect(
    0.0,
    box + 6.0,
    maxf(tw + 14.0, box),
    22.0,
    radius=4.0,
    rgb=0x1B2431,
    alpha=235,
  )
  dl.text(label, 7.0, box + 10.0, size=12.0, bold=true, rgb=0xE8F0FC)
}

///|
/// 放大镜小面的**尺寸**：宽随 HEX 文案，高 = 方块 + 条。`loupe_bolt` 用它
/// 定 `set_custom_size`，`draw_loupe` 画的矩形不得超过它（否则被面板裁掉）。
fn loupe_face_size(
  st : Shot,
  measure : (String, Double, Bool) -> (Double, Double),
) -> @moonui.LogicalSize {
  // 文案宽度按图里的真实色值量，量与画用同一份 metrics（`env.measure_text`）。
  let sample = if st.iw > 0 && st.ih > 0 {
    "#FFFFFF    C 复制"
  } else {
    "#??????    C 复制"
  }
  let (tw, _) = measure(sample, 12.0, true)
  @moonui.LogicalSize(maxf(tw + 14.0, loupe_box()), loupe_box() + loupe_bar_h())
}

///|
fn minf(a : Double, b : Double) -> Double {
  if a < b {
    a
  } else {
    b
  }
}

///|
fn maxf(a : Double, b : Double) -> Double {
  if a > b {
    a
  } else {
    b
  }
}

///|
fn clampf(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
/// 找点 `(x, y)` 压住的那条标注（`T452`）：**从后往前**遍历，后画的在上面，
/// 点到的就该是看得见的那条。`tol` 由调用方给（画布上取 7pt，与手柄同档）。
fn annot_at(st : Shot, x : Double, y : Double, tol : Double) -> Int32? {
  let items = st.hist.items()
  let mut i = items.length() - 1
  while i >= 0 {
    if items[i].hit_test(x, y, tol) {
      return Some(i)
    }
    i = i - 1
  }
  None
}

///|
fn dragging(d : Drag) -> Bool {
  match d {
    Drag::Idle => false
    _ => true
  }
}

///|
fn is_corner(h : Handle) -> Bool {
  match h {
    Handle::NW | Handle::NE | Handle::SE | Handle::SW => true
    _ => false
  }
}

///|
/// 标注颜色。高亮固定琥珀色（半透明叠在深色/浅色背景上都还看得见），其余
/// 用红色——截图标注的第一诉求是"一眼看到重点"。马赛克不用颜色（它填的是
/// 底图自己的块平均色），这里给 0 只是占位。
fn annot_color(t : Tool) -> Int32 {
  match t {
    Tool::Highlighter => 0xFFE14D
    Tool::Mosaic => 0x000000
    Tool::MosaicBrush => 0x000000
    // 聚光灯压暗色恒黑，不跟样式面板走（见 `styled_color`）。
    Tool::Spotlight => 0x000000
    // 括号默认琥珀：它常被用来"批注一整段文字"，红/青会与正文撞色。
    Tool::Bracket => 0xFF9500
    // 角度用紫色：与测距（青）/括号（琥珀）区分，三者常同时出现。
    Tool::Angle => 0x8E7CF0
    // 气泡（`T451`）：框是白底，配色只用在描边上——深灰在深浅底图上都能看清。
    Tool::SpeechBubble => 0x2F3A4A
    // 测距默认青色：红/黄在深浅背景上都容易和底图混，青色（0x32ADE6）在
    // 两种底上都有对比度，也是各类量尺工具的惯用色。
    Tool::Measure => 0x32ADE6
    _ => 0xFF3B30
  }
}

///|
/// 实际落笔颜色（`T427`）：样式面板选中的颜色优先；两个例外保持工具语义——
/// 马赛克恒黑（它要吃掉底下像素，染色没有意义）、高亮色同样走选中值（黄底
/// 半透明仍然好看，选中别的色就按选中色画）。
fn styled_color(st : Shot, t : Tool) -> Int32 {
  style_color_at(t, st.style_color)
}

///|
/// 文字工具当前选中的字号（`T459`）：`style_font` 夹进合法区间后查 `text_fonts()`。
fn styled_font(st : Shot) -> Double {
  style_font_at(st.style_font)
}

///|
/// 文字对齐（`T463`）：越界夹回 0..2，绘制与落章共用。
fn styled_align(st : Shot) -> Int32 {
  clamp_i32(st.style_align, 0, 2)
}

///|
/// 文字字重（`T463`）。
fn styled_bold(st : Shot) -> Bool {
  st.style_bold
}

///|
/// 文字斜体（`T463`）。
fn styled_italic(st : Shot) -> Bool {
  st.style_italic
}

///|
/// 实际线宽（`T427`）：样式面板选中的档位优先，但三个"宽度另有含义"的工具
/// 不读它——马赛克拿它当块边长（12 是块大小，不是线粗）、序号是圆半径、
/// 文字是字号。让用户用"线宽"去调字号听起来对，实则一拖就把字号拖成 2pt。
fn styled_width(st : Shot, t : Tool) -> Double {
  style_width_at(t, st.style_width, st.style_font)
}

///|
/// 画一条标注。八种工具各自的图元：
/// - 矩形 `stroke_rect`；
/// - 椭圆 `fill_polygon` 吃"外圈 + 内圈"的环形（一条命令、无接缝）；
/// - 箭头 = 线 + 一个三角形尖；
/// - 直线 `line`；
/// - 画笔逐段 `line`（不透明，重叠看不出来）；
/// - 高亮一整条带子 `fill_polygon` + `alpha`（半透明，必须一次填充，否则
///   拐点叠两层会变深）；
/// - 马赛克读底图块平均色铺实心块（`mosaic_blocks` 与烧入共用同一份算法，
///   这里只是把物理坐标换回逻辑坐标）；
/// - 序号实心圆 + 居中数字。
///
/// `img` 是启动时那张图的画布（马赛克取块色要用），`iw/ih` 是它的像素尺寸。
/// 马赛克**必须**从这里取色而不是从窗口的 `DrawList::blur_region`：后者只能
/// 模糊同一张清单里已画的内容，而桌面底图在**下层原生 Image 控件**里。
///
/// `measure` 单独传而不是整个 `PaintEnv`：只有序号需要量数字宽度，而判据里
/// 没有 `PaintEnv`（它是绘制回调给的对象，造不出来），传一个纯函数就能用
/// 假实现下判据——"命令形状对不对"这件事不该依赖真实字体度量。
fn draw_annot(
  dl : @moonui.DrawList,
  measure : (String, Double, Bool) -> (Double, Double),
  a : Annot,
  img : @native-common.Canvas?,
  iw : Int32,
  ih : Int32,
  scale : Double,
  view_k~ : Double = 1.0,
) -> Unit {
  match a.kind {
    Tool::Rect =>
      dl.stroke_rect(
        a.x0,
        a.y0,
        a.x1 - a.x0,
        a.y1 - a.y0,
        width=a.width,
        rgb=a.rgb,
      )
    Tool::Ellipse => {
      let ring = ellipse_ring(a.x0, a.y0, a.x1, a.y1, a.width, 72)
      dl.fill_polygon(ring, rgb=a.rgb)
    }
    Tool::Arrow =>
      if a.pts.length() >= 2 {
        let (ax, ay) = a.pts[0]
        let (bx, by) = a.pts[1]
        dl.line(ax, ay, bx, by, width=a.width, rgb=a.rgb)
        let head = arrow_head(ax, ay, bx, by, a.width)
        dl.fill_polygon(head, rgb=a.rgb)
      }
    Tool::Line =>
      if a.pts.length() >= 2 {
        let (ax, ay) = a.pts[0]
        let (bx, by) = a.pts[1]
        dl.line(ax, ay, bx, by, width=a.width, rgb=a.rgb)
      }
    Tool::Pen => {
      let mut i = 0
      while i + 1 < a.pts.length() {
        let (x0, y0) = a.pts[i]
        let (x1, y1) = a.pts[i + 1]
        dl.line(x0, y0, x1, y1, width=a.width, rgb=a.rgb)
        i = i + 1
      }
    }
    Tool::Highlighter => {
      let band = ribbon(a.pts, a.width / 2.0)
      dl.fill_polygon(band, rgb=a.rgb, alpha=88)
    }
    Tool::Mosaic =>
      match img {
        Some(src) => {
          let px0 = (a.x0 * scale).to_int()
          let py0 = (a.y0 * scale).to_int()
          let pw = maxi(1, ((a.x1 - a.x0) * scale).to_int())
          let ph = maxi(1, ((a.y1 - a.y0) * scale).to_int())
          let blocks = mosaic_blocks(
            src,
            iw,
            ih,
            px0,
            py0,
            pw,
            ph,
            a.width,
            scale,
          )
          for b in blocks {
            let (bx, by, bw, bh, color) = b
            dl.fill_rect(
              bx.to_double() / scale,
              by.to_double() / scale,
              bw.to_double() / scale + 0.5,
              bh.to_double() / scale + 0.5,
              rgb=color,
            )
          }
        }
        None => ()
      }
    Tool::MosaicBrush =>
      match img {
        Some(src) =>
          // 画笔式马赛克（`T458`）：与矩形马赛克同一块算法，只是格子由**笔画
          // 覆盖**决定。块色取自底图画布，一个格一条 `fill_rect`。
          for
            b in mosaic_brush_cells(
              map_points_frac(a.pts, 0.0, 0.0, scale),
              a.width * scale,
              mosaic_block_px(iw, ih, (12.0 * scale).to_int(), MAX_MOSAIC_CELLS),
              iw,
              ih,
            ) {
            let (bx, by, bw, bh) = b
            let rgb = mosaic_cell_rgb(src, bx, by, bw, bh)
            dl.fill_rect(
              bx.to_double() / scale,
              by.to_double() / scale,
              bw.to_double() / scale + 0.5,
              bh.to_double() / scale + 0.5,
              rgb~,
            )
          }
        None => ()
      }
    Tool::Number =>
      if a.pts.length() >= 1 {
        let (cx, cy) = a.pts[0]
        dl.fill_polygon(circle_points(cx, cy, a.width, 36), rgb=a.rgb)
        let label = a.label.to_string()
        let (tw, th) = measure(label, BADGE_FONT * view_k, true)
        dl.text(
          label,
          cx - tw / 2.0,
          cy - th / 2.0 + 1.0,
          size=BADGE_FONT * view_k,
          bold=true,
          rgb=0xFFFFFF,
        )
      }
    // 文字：落点是首行顶边，字号存在 `width` 里（与序号复用同一个"连续参数"）。
    // 换行（`T463`）：显式 `\n` + 超出图右缘的软折行，逐行按行高下移。
    Tool::Text =>
      if a.text.length() > 0 {
        let max_w = if iw > 0 { iw.to_double() - a.x0 - 8.0 } else { 0.0 }
        let lh = a.width * TEXT_LINE
        let lines = text_lines(a.text, max_w, a.width, a.bold, measure)
        // 对齐（`T463`）：块宽取最长一行，每行在块内左/中/右靠。
        let ws : Array[Double] = []
        let mut block_w = 0.0
        for line in lines {
          let (w, _) = measure(line, a.width, a.bold)
          ws.push(w)
          block_w = maxf(block_w, w)
        }
        let mut li = 0
        let mut ly = a.y0
        for line in lines {
          if line.length() > 0 {
            dl.text(
              line,
              a.x0 + text_align_offset(ws[li], block_w, a.align),
              ly,
              size=a.width,
              bold=a.bold,
              italic=a.italic,
              rgb=a.rgb,
            )
          }
          ly = ly + lh
          li = li + 1
        }
      }
    // 角度（`T450`）：拖拽射线 + 水平参考射线 + 圆弧 + 角平分线读数。
    Tool::Angle =>
      if a.pts.length() >= 2 {
        let (ax, ay) = a.pts[0]
        let (bx, by) = a.pts[1]
        let (ref_end, arc, anchor) = angle_geometry(ax, ay, bx, by)
        dl.line(ax, ay, bx, by, width=a.width, rgb=a.rgb)
        dl.line(ax, ay, ref_end.0, ref_end.1, width=a.width, rgb=a.rgb)
        let mut i = 0
        while i + 1 < arc.length() {
          let (x0, y0) = arc[i]
          let (x1, y1) = arc[i + 1]
          dl.line(x0, y0, x1, y1, width=a.width, rgb=a.rgb)
          i = i + 1
        }
        let label = angle_label(angle_deg(ax, ay, bx, by))
        let (tw, _) = measure(label, MEASURE_FONT * view_k, true)
        dl.text(
          label,
          anchor.0 - tw / 2.0,
          anchor.1,
          size=MEASURE_FONT * view_k,
          bold=true,
          rgb=a.rgb,
        )
      }
    // 气泡（`T451`）：云朵轮廓 + 左下尾巴 + 框内正文。
    Tool::SpeechBubble => {
      let outline = bubble_outline(a)
      if outline.length() >= 3 {
        dl.fill_polygon(outline, rgb=0xFFFFFF)
        dl.fill_polygon(bubble_tail(a), rgb=0xFFFFFF)
        // 描边按轮廓走一圈：填充本身的边缘在多边形分离的角上会有锯齿，
        // 一条同色描边把鼓包的切线缝盖住（与上游云朵"带边"的观感一致）。
        let mut i = 0
        while i < outline.length() {
          let (x0, y0) = outline[i]
          let (x1, y1) = outline[(i + 1) % outline.length()]
          dl.line(x0, y0, x1, y1, width=1.5, rgb=a.rgb)
          i = i + 1
        }
      }
      if a.text.length() > 0 {
        let (tx, ty) = bubble_text_anchor(a, TEXT_FONT * view_k)
        dl.text(a.text, tx, ty, size=TEXT_FONT * view_k, rgb=0x1B2431)
      }
    }
    // 括号（`T449`）：长边一侧的花括号折线。
    Tool::Bracket => {
      let pts = bracket_points(a, bracket_depth(a.width))
      if pts.length() >= 2 {
        let mut i = 0
        while i + 1 < pts.length() {
          let (x0, y0) = pts[i]
          let (x1, y1) = pts[i + 1]
          dl.line(x0, y0, x1, y1, width=a.width, rgb=a.rgb)
          i = i + 1
        }
      }
    }
    // 测距（`T448`）：一条直线 + 两端刻度 + 中点读数。方向取 `pts`（原始
    // 拖拽序）而不是归一包围盒——归一之后"从哪拖到哪"就没了，刻度会画在
    // 包围盒角上而不是线端。
    Tool::Measure =>
      if a.pts.length() >= 2 {
        let (ax, ay) = a.pts[0]
        let (bx, by) = a.pts[1]
        dl.line(ax, ay, bx, by, width=a.width, rgb=a.rgb)
        for t in measure_ticks(ax, ay, bx, by) {
          let (p, q) = t
          dl.line(p.0, p.1, q.0, q.1, width=a.width, rgb=a.rgb)
        }
        let label = measure_label(measure_length(ax, ay, bx, by))
        let (tw, _) = measure(label, MEASURE_FONT * view_k, true)
        let (lx, ly) = measure_label_anchor(ax, ay, bx, by)
        dl.text(
          label,
          lx - tw / 2.0,
          ly,
          size=MEASURE_FONT * view_k,
          bold=true,
          rgb=a.rgb,
        )
      }
    // 聚光灯（`T447`）：选区外压暗。范围按整帧算（物理 → 逻辑），这样洞外的
    // 四块一定铺满整张图，不会有"窗口边缘一圈没压暗"的缝。
    Tool::Spotlight => {
      let bw = iw.to_double() / scale
      let bh = ih.to_double() / scale
      for b in spotlight_bands(a, 0.0, 0.0, bw, bh) {
        let (x, y, w, h) = b
        dl.fill_rect(x, y, w, h, rgb=0x000000, alpha=spotlight_alpha())
      }
    }
    Tool::Select => ()
  }
}

///|
fn clamp_i32(v : Int32, lo : Int32, hi : Int32) -> Int32 {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
/// 正在编辑的那段文字（`T434`）：落点框 + 正文 + 组合串下划线 + 光标。
///
/// 三样都画在 `DrawList` 上而不是交给原生代理：代理是 `alpha=0`、字色与插入
/// 点色都设成透明的（它只负责"接住输入法"，不负责显示），所以"用户看到自己
/// 在打什么"这件事只能由自绘面做。
///
/// 进度条式的细节：组合串加下划线、光标画成 1.5pt 竖条。少了下划线，中文
/// 输入时用户分不清"拼音还在组合"还是"已经上屏了"——这两种状态下退格的
/// 行为不一样。
fn draw_text_edit(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  e : TextEdit,
  max_w : Double,
) -> Unit {
  let size = e.size
  let color = annot_color(Tool::Text)
  let measure = fn(t : String, sz : Double, b : Bool) {
    env.measure_text(t, sz, b)
  }
  let lh = size * TEXT_LINE
  let lines = text_lines(e.text, max_w, size, e.bold, measure)
  // 光标所在行（把插入点之前的那段再折一次，取最后一行）。
  let n = e.text.length()
  let c = clamp_i32(e.caret, 0, n)
  let pre = e.text[0:c].to_owned()
  let plines = text_lines(pre, max_w, size, e.bold, measure)
  let caret_li = plines.length() - 1
  let (caret_lw, _) = measure(plines[caret_li], size, e.bold)
  // 落点框：编辑态必须有视觉反馈，否则用户不知道自己在打字还是在改快捷键。
  // 宽度取"所有行 + 光标行"里最宽的一条，折行后框不会只包住第一行。
  let ws : Array[Double] = []
  let mut block_w = 48.0
  for line in lines {
    let (w, _) = measure(line, size, e.bold)
    ws.push(w)
    block_w = maxf(block_w, w)
  }
  block_w = maxf(block_w, caret_lw)
  let box_w = block_w + 12.0
  let box_h = lines.length().to_double() * lh + 6.0
  dl.fill_rect(
    e.x - 6.0,
    e.y - 4.0,
    box_w,
    box_h,
    radius=3.0,
    rgb=0x0B0D12,
    alpha=90,
  )
  dl.stroke_rect(
    e.x - 6.0,
    e.y - 4.0,
    box_w,
    box_h,
    radius=3.0,
    width=1.0,
    rgb=0x4C9AFF,
  )
  let mut li = 0
  let mut ly = e.y
  for line in lines {
    if line.length() > 0 {
      dl.text(
        line,
        e.x + text_align_offset(ws[li], block_w, e.align),
        ly,
        size~,
        bold=e.bold,
        italic=e.italic,
        rgb=color,
      )
    }
    ly = ly + lh
    li = li + 1
  }
  // 光标所在行在整块里的左偏移（对齐后光标跟着行一起移动）。
  let caret_off = if caret_li < ws.length() {
    text_align_offset(ws[caret_li], block_w, e.align)
  } else {
    0.0
  }
  // 组合串下划线：代理的 `string` 是"已定稿 + 组合串"，组合串紧贴插入点左边，
  // 所以从 `caret` 往回数 `marked` 的长度，而不用另存一个组合区起点——那会多
  // 一份要与代理对齐的账。折行后只画光标所在那一行上的部分。
  if e.marked.length() > 0 {
    let m = e.marked.length()
    let s0 = if c - m < 0 { 0 } else { c - m }
    let s0lines = text_lines(
      e.text[0:s0].to_owned(),
      max_w,
      size,
      e.bold,
      measure,
    )
    let s0_li = s0lines.length() - 1
    let (s0_lw, _) = measure(s0lines[s0_li], size, e.bold)
    let same_line = s0_li == caret_li
    let ux = if same_line { e.x + caret_off + s0_lw } else { e.x + caret_off }
    let uw = if same_line { caret_lw - s0_lw } else { caret_lw }
    dl.fill_rect(
      ux,
      e.y + caret_li.to_double() * lh + size * 1.06,
      maxf(1.0, uw),
      1.5,
      rgb=color,
    )
  }
  // 光标：插入点前那一段的宽度。常亮不闪——闪要另起一条节拍，而这个工具的
  // 编辑会话通常只有几秒，闪不闪不影响"看到插入点在哪"。
  dl.fill_rect(
    e.x + caret_off + caret_lw,
    e.y + caret_li.to_double() * lh + 1.0,
    1.5,
    lh - 2.0,
    rgb=color,
  )
}

///|
/// 工具条：底部居中一排格子，当前工具高亮。
///
/// 位置来自 `toolbar_layout`（与 `toolbar_hit` 同一份算法，判据保证两边
/// 一致），这里只负责画。
fn draw_toolbar(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
) -> Unit {
  let vw = env.size.width
  let vh = env.size.height
  let cells = toolbar_layout(vw, vh)
  let tools = tool_all()
  let ui = chrome(st.theme)
  let (fx, fy, _, fh) = cells[0]
  let (lx, _, lw, _) = cells[cells.length() - 1]
  dl.fill_rect(
    fx - 8.0,
    fy - 8.0,
    lx + lw - fx + 16.0,
    fh + 16.0,
    radius=12.0,
    rgb=ui.panel_bg,
    alpha=225,
  )
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    let t = tools[i]
    let active = t == st.tool
    if active {
      dl.fill_rect(cx, cy, cw, ch, radius=8.0, rgb=ui.accent)
    }
    let label = t.label()
    // 窄视口（格宽被压到 50pt 以下）时字号退到 10pt：三字的"马赛克"在 62pt
    // 格子里放 12pt 正好，压到 30pt 格宽就会左右各溢出一点、压到邻格上。
    let fs = if cw < 50.0 { 10.0 } else { 12.0 }
    let (tw, th) = env.measure_text(label, fs, true)
    dl.text(
      label,
      cx + (cw - tw) / 2.0,
      cy + (ch - th) / 2.0 + 1.0,
      size=fs,
      bold=true,
      rgb=if active { 0xFFFFFF } else { ui.dim_text },
    )
    i = i + 1
  }
  // 样式面板（`T427`）：只在"要画东西"的工具下显示——选中 `Select` 时面板
  // 没有可作用的下一步动作，摆在那里只会让用户以为它能改已有标注。
  if st.tool.is_annot() {
    draw_style_panel(dl, env, st, vw, vh)
  }
}

///|
/// 样式面板（`T427`）：上排颜色、下排线宽，当前项描边高亮。
///
/// 马赛克 / 序号 / 文字三个工具宽度另有含义（`styled_width`），下排线宽对它们
/// 无效，所以那三个工具仍画出线宽排但置灰——比"隐藏一条"更不容易让用户以为
/// 面板高度在抖。保守取舍：先置灰，等有更贴切的参数（字号）再改。
fn draw_style_panel(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
  vw : Double,
  vh : Double,
) -> Unit {
  // 文字工具多一排「左/中/右/加粗」（`T463`）。
  let text_row = st.tool == Tool::Text
  let cells = style_layout(vw, vh, text_row~)
  if cells.length() == 0 {
    return
  }
  let n = style_colors().length()
  let m = if style_widths().length() > text_fonts().length() {
    style_widths().length()
  } else {
    text_fonts().length()
  }
  let ui = chrome(st.theme)
  // 底板
  let (fx, fy, _, _) = cells[0]
  let (lx, _, lw, lh) = cells[cells.length() - 1]
  dl.fill_rect(
    fx - 8.0,
    fy - 8.0,
    lx + lw - fx + 16.0,
    lh + 16.0 + (if text_row { 64.0 } else { 32.0 }),
    radius=10.0,
    rgb=ui.panel_bg,
    alpha=225,
  )
  // 下排活不活：马赛克 / 序号 / 聚光灯 / 高亮的下排没有意义，置灰；线条工具
  // 选线宽、文字工具选字号（`T459`），都算活。
  let width_live = !(st.tool == Tool::Mosaic ||
    st.tool == Tool::Number ||
    st.tool == Tool::Spotlight ||
    st.tool == Tool::Highlighter)
  // 下排画的是线宽还是字号档：只有文字工具走字号。
  let font_row = st.tool == Tool::Text
  let tier = if font_row { text_fonts() } else { style_widths() }
  let tier_sel = if font_row {
    clamp_i32(st.style_font, 0, tier.length() - 1)
  } else {
    clamp_i32(st.style_width, 0, tier.length() - 1)
  }
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if i < n {
      // 颜色格：底色方块 + 白色小边；选中项加 2pt 亮边和一圈外描边。
      let rgb = style_colors()[i]
      dl.fill_rect(cx + 2.0, cy + 2.0, cw - 4.0, ch - 4.0, radius=4.0, rgb~)
      if i == st.style_color {
        dl.stroke_rect(cx, cy, cw, ch, radius=5.0, width=2.0, rgb=0xFFFFFF)
      } else {
        dl.stroke_rect(
          cx + 2.0,
          cy + 2.0,
          cw - 4.0,
          ch - 4.0,
          radius=4.0,
          width=1.0,
          rgb=0x2A3341,
        )
      }
    } else if i < n + m {
      // 下排格：线条工具画线宽的横杠（粗就是线宽本身，8pt 撑满 26 高的一格
      // 会粗到盖住格子，所以压到 12pt 以内）；文字工具画字号档的"大 A"，
      // 字号越大字越大——同一排同一个含义位，用户不用切换认知（`T459`）。
      let k = i - n
      let wd = if k < tier.length() { tier[k] } else { 2.0 }
      let bar = minf(wd, 12.0)
      let (tw, th) = env.measure_text("A", 11.0, true)
      let _ = (tw, th)
      dl.fill_rect(
        cx + 2.0,
        cy + 2.0,
        cw - 4.0,
        ch - 4.0,
        radius=4.0,
        rgb=ui.panel_row,
      )
      let color = if width_live { ui.bar_text } else { 0x59626F }
      if font_row {
        // 字号档：用 "A" 的高度示意档位。按比例缩（0.62）而不是截断到同一个
        // 上限——24 与 32 若都被夹成 16px，两格看起来一模一样，用户不知道
        // 自己点的是哪一档。
        let shown = minf(wd * 0.62, 19.0)
        let (tw2, th2) = env.measure_text("A", shown, true)
        dl.text(
          "A",
          cx + (cw - tw2) / 2.0,
          cy + (ch - th2) / 2.0,
          size=shown,
          rgb=color,
        )
      } else {
        dl.fill_rect(
          cx + (cw - bar) / 2.0,
          cy + ch / 2.0 - bar / 2.0,
          bar,
          bar,
          radius=minf(2.0, bar / 2.0),
          rgb=color,
        )
      }
      if k == tier_sel && width_live {
        dl.stroke_rect(cx, cy, cw, ch, radius=5.0, width=2.0, rgb=0xFFFFFF)
      } else {
        dl.stroke_rect(
          cx + 2.0,
          cy + 2.0,
          cw - 4.0,
          ch - 4.0,
          radius=4.0,
          width=1.0,
          rgb=0x2A3341,
        )
      }
    } else {
      // 第三排（`T463`）：左/中/右对齐 + 加粗 + 斜体。选中项白框，与上面两排
      // 同一条"边框表示当前值"的读法。
      let j = i - n - m
      let on = if j < 3 {
        styled_align(st) == j
      } else if j == 3 {
        styled_bold(st)
      } else {
        styled_italic(st)
      }
      dl.fill_rect(
        cx + 2.0,
        cy + 2.0,
        cw - 4.0,
        ch - 4.0,
        radius=4.0,
        rgb=ui.panel_row,
      )
      let label = if j == 0 {
        "左"
      } else if j == 1 {
        "中"
      } else if j == 2 {
        "右"
      } else if j == 3 {
        "B"
      } else {
        "I"
      }
      let (tw, th) = env.measure_text(label, 12.0, true)
      dl.text(
        label,
        cx + (cw - tw) / 2.0,
        cy + (ch - th) / 2.0,
        size=12.0,
        bold=true,
        // "I" 自己就用斜体画：这一格是斜体开关，字形要能自证。
        italic=j == 4,
        rgb=if on { 0xFFFFFF } else { ui.bar_text },
      )
      if on {
        dl.stroke_rect(cx, cy, cw, ch, radius=5.0, width=2.0, rgb=0xFFFFFF)
      } else {
        dl.stroke_rect(
          cx + 2.0,
          cy + 2.0,
          cw - 4.0,
          ch - 4.0,
          radius=4.0,
          width=1.0,
          rgb=0x2A3341,
        )
      }
    }
    i = i + 1
  }
}

///|
/// 抓屏失败时的整屏说明（`T431`）。
///
/// 加它的原因很具体：底图控件拿不到 bytes 时，界面照常画暗化层 + 顶部提示条，
/// 于是看起来就是"一大片灰、没人告诉我为什么"——用户报过一次。原因其实只有
/// 两类（没有屏幕录制授权 / 区域无效），但线索只藏在右上角 12pt 的状态字里。
/// 这张卡把原因与动作搬到屏幕正中。
///
/// 不画选区/手柄/工具条：没有底图时那些控件能点、能拖，却没有可操作的对象，
/// 比不显示更误导。
fn draw_capture_error(dl : @moonui.DrawList, env : @moonui.PaintEnv) -> Unit {
  let w = env.size.width
  let h = env.size.height
  let lines : Array[String] = [
    "macOS 截屏需要「屏幕录制」授权，而授权记在启动它的那个 App 上。",
    "从终端跑就勾上那个终端（Terminal / iTerm），从别的 App 跑就勾那个 App。",
    "系统设置 → 隐私与安全性 → 屏幕录制 → 勾上 → 完全退出该 App 再重开。",
    "不重开不生效：授权结论在进程启动那一刻就缓存了。",
  ]
  let title = "抓屏失败：没有拿到屏幕画面"
  let foot = "按 Esc 回主页面；授权并重开后再跑一次。"
  let note = "若确认已授权，则是区域无效（多显示器 / 负坐标），同样拿不到图。"
  let (tw, _) = env.measure_text(title, 18.0, true)
  let mut inner = 0.0
  let mut i = 0
  while i < lines.length() {
    let (lw, _) = env.measure_text(lines[i], 13.0, false)
    if lw > inner {
      inner = lw
    }
    i = i + 1
  }
  let (nw, _) = env.measure_text(note, 11.5, false)
  if nw > inner {
    inner = nw
  }
  let text_w = if tw > inner { tw } else { inner }
  let pw = clampf(text_w + 64.0, 380.0, maxf(380.0, w - 64.0))
  let ph = 240.0
  let px = (w - pw) / 2.0
  let py = (h - ph) / 2.0
  // 底色：先铺一整块深色（盖掉窗口默认灰——那正是用户看到"整片灰"的来源），
  // 再把顶部提示条压上去。别留半透明：这里底下没有底图可透。
  dl.fill_rect(0.0, 0.0, w, h, rgb=0x14181F, alpha=255)
  dl.fill_rect(0.0, 0.0, w, 40.0, rgb=0x11161F, alpha=255)
  dl.text(
    "Moon Shot · MoonUI    抓屏失败（原因见画面中间）    Esc 回主页面",
    16.0,
    12.0,
    size=13.0,
    bold=true,
    rgb=0xE8F0FC,
  )
  dl.fill_rect(px, py, pw, ph, radius=12.0, rgb=0x1B2029, alpha=252)
  dl.stroke_rect(px, py, pw, ph, radius=12.0, width=1.5, rgb=0xE8B44C)
  dl.fill_rect(px + 20.0, py + 22.0, 3.0, ph - 44.0, radius=1.5, rgb=0xE8B44C)
  dl.text(title, px + 34.0, py + 22.0, size=18.0, bold=true, rgb=0xF2C879)
  dl.line(
    px + 34.0,
    py + 56.0,
    px + pw - 24.0,
    py + 56.0,
    width=1.0,
    rgb=0x2A3341,
  )
  let mut y = py + 70.0
  let mut k = 0
  while k < lines.length() {
    dl.text(lines[k], px + 34.0, y, size=13.0, rgb=0xD7DEE9)
    y = y + 24.0
    k = k + 1
  }
  y = y + 6.0
  dl.text(foot, px + 34.0, y, size=13.0, bold=true, rgb=0x9FE6B8)
  dl.text(note, px + 34.0, py + ph - 26.0, size=11.5, rgb=0x8FA0B6)
}

///|
fn paint(dl : @moonui.DrawList, env : @moonui.PaintEnv, st : Shot) -> Unit {
  let w = env.size.width
  let h = env.size.height
  // 截图覆盖窗只画截图页（`T470`）：主设置页由 `win_main` 自己的 `main_face`
  // 画，这只窗在截图层出现，不需要按页分叉。
  // 没有底图（抓屏失败）：只画说明卡。别继续画暗化层/选区/工具条——那些控件
  // 看着能点、其实底下什么也没有，用户只会看到"一片灰"（`T431`）。
  if st.image.length() == 0 {
    draw_capture_error(dl, env)
    return
  }
  // 底图由下层原生 Image 控件铺（方向交给平台，不用 `DrawList::image`——
  // 那条在 mac 上按 T410 契约是 y 反的，拿来铺正立桌面会倒置）。
  // 画哪个矩形（`T472`）：有过渡时按当前时刻插值，没有就是 `st.rect` 本身。
  // 只在绘制这一处换手——`st.rect` 仍是终点，命中/保存/标注全按终点算，所以
  // 过渡途中下手拖动时，用户拖到的正是最终那个框，不会框住半路上的幻影。
  //
  // 时刻在这里现取而不是缓存：`paint` 的每次调用都对应一张真正的帧，缓存的
  // 时刻会让"重画但没人推进时间"的那一帧停在原地。
  let anim = st.anim
  let shown = match anim {
    Some(a) => a.at(@native-common.native_time_ms())
    None => st.rect
  }
  let x0 = shown.x0
  let y0 = shown.y0
  let rw = shown.width()
  let rh = shown.height()
  if st.has_region || dragging(st.drag) {
    // 选区外压暗；选区保持透明，让下层 Image 原亮度透出来。
    let dim = 0x0B0D12
    dl.fill_rect(0.0, 0.0, w, y0, rgb=dim, alpha=150)
    dl.fill_rect(0.0, y0 + rh, w, maxf(0.0, h - y0 - rh), rgb=dim, alpha=150)
    dl.fill_rect(0.0, y0, x0, rh, rgb=dim, alpha=150)
    dl.fill_rect(x0 + rw, y0, maxf(0.0, w - x0 - rw), rh, rgb=dim, alpha=150)
    dl.stroke_rect(x0, y0, rw, rh, width=1.5, rgb=0x4C9AFF)
    let label = "\{rw.to_int()} × \{rh.to_int()}"
    let (tw, _) = env.measure_text(label, 12.0, true)
    let bx = x0 + 8.0
    let by = if y0 > 28.0 { y0 - 26.0 } else { y0 + 8.0 }
    dl.fill_rect(bx, by, tw + 14.0, 22.0, radius=5.0, rgb=0x1B2431, alpha=225)
    dl.text(label, bx + 7.0, by + 4.0, size=12.0, bold=true, rgb=0xE8F0FC)
    // 八个手柄：4 角 + 4 边中点。小选区（任一边 < 24pt）只画 4 角——边长
    // 撑不下三个手柄时会叠成一坨，看起来像坏了；四角在 `hit` 里本来就优先，
    // 少画几个不影响能拖到的那几个。
    if st.has_region {
      let compact = rw < 24.0 || rh < 24.0
      let handles = all_handles()
      let s = 7.0
      let mut i = 0
      while i < handles.length() {
        let hd = handles[i]
        if compact == false || is_corner(hd) {
          let (hx, hy) = shown.handle_point(hd)
          dl.fill_rect(
            hx - s / 2.0,
            hy - s / 2.0,
            s,
            s,
            radius=1.0,
            rgb=0xFFFFFF,
          )
          dl.stroke_rect(
            hx - s / 2.0,
            hy - s / 2.0,
            s,
            s,
            width=1.0,
            rgb=0x4C9AFF,
          )
        }
        i = i + 1
      }
    }
  } else {
    dl.fill_rect(0.0, 0.0, w, h, rgb=0x0B0D12, alpha=110)
  }
  // 标注层：画在暗化层与手柄**之上**——否则画在选区里的东西会被暗化层压暗，
  // 看不见（暗化是 alpha 150 的黑，盖过去颜色就浊了）。
  let mut i = 0
  let items = st.hist.items()
  let measure = fn(t : String, s : Double, b : Bool) {
    env.measure_text(t, s, b)
  }
  // 水印（`T478`）：底图之上、标注之下；有选区时裁进选区（保存也只含选区），
  // 没选区就铺整屏。平铺中心与烧入共用 `watermark_centers`。
  if wm_active(st.wm) {
    let (ax, ay, aw, ah) = if st.has_region {
      (st.rect.x0, st.rect.y0, st.rect.width(), st.rect.height())
    } else {
      (0.0, 0.0, w, h)
    }
    let (tw, th) = env.measure_text(st.wm.text, st.wm.size.to_double(), false)
    dl.save()
    if st.has_region {
      dl.clip_rect(ax, ay, aw, ah)
    }
    for (cx, cy) in watermark_centers(aw, ah, st.wm.gap) {
      dl.save()
      dl.translate(ax + cx, ay + cy)
      dl.rotate(st.wm.angle.to_double())
      dl.text_alpha(
        st.wm.text,
        -tw / 2.0,
        -th / 2.0,
        size=st.wm.size.to_double(),
        rgb=wm_color(st.wm),
        alpha=st.wm.alpha,
        family=st.wm.font,
        font_name=st.wm.font_name,
      )
      dl.restore()
    }
    dl.restore()
  }
  while i < items.length() {
    draw_annot(dl, measure, items[i], st.img, st.iw, st.ih, st.scale)
    i = i + 1
  }
  match st.pending {
    Some(a) => draw_annot(dl, measure, a, st.img, st.iw, st.ih, st.scale)
    None => ()
  }
  // 选中框（`T452`）：画在标注之上、编辑层之下。虚线感靠外描边 + 四角小块，
  // 不用虚线样式——`DrawList` 没有 dash 参数，硬加一条虚线通道只为这点装饰
  // 不划算。颜色用选区同款蓝，让"选中"和"选区"在视觉上是一套。
  // 多选（`T453`）：每条都描一圈；主选中项（最后一条）四角带小块，其余
  // 只有框——一眼能看出"这批里哪一条是被状态行/层级操作认领的"。
  // 框选预览框（`T455`）：拖动中画一条半透填充 + 细边，松手前就能看到会
  // 圈住哪些位置。判的是框本身而不是 `drag`：演示取证时没有真拖拽，靠的
  // 就是"摆一个 `sel_preview`"，两条路画同一份几何。
  if st.sel_preview.width() > 0.0 && st.sel_preview.height() > 0.0 {
    dl.fill_rect(
      st.sel_preview.x0,
      st.sel_preview.y0,
      st.sel_preview.width(),
      st.sel_preview.height(),
      rgb=0x4C9AFF,
      alpha=36,
    )
    dl.stroke_rect(
      st.sel_preview.x0,
      st.sel_preview.y0,
      st.sel_preview.width(),
      st.sel_preview.height(),
      width=1.0,
      rgb=0x4C9AFF,
    )
  }
  let last_sel = st.sel.length() - 1
  for si in 0..<st.sel.length() {
    let idx = st.sel[si]
    if idx >= 0 && idx < items.length() {
      let a = items[idx]
      let pad = 3.0
      let (sx, sy) = (a.x0 - pad, a.y0 - pad)
      let (sw, sh) = (a.x1 - a.x0 + pad * 2.0, a.y1 - a.y0 + pad * 2.0)
      dl.stroke_rect(sx, sy, sw, sh, width=1.0, rgb=0x4C9AFF)
      if si == last_sel {
        let c = 4.0
        let corners = [
          (sx, sy),
          (sx + sw, sy),
          (sx, sy + sh),
          (sx + sw, sy + sh),
        ]
        for (cx, cy) in corners {
          dl.fill_rect(cx - c / 2.0, cy - c / 2.0, c, c, rgb=0x4C9AFF)
        }
      }
    }
  }
  // 等文字的气泡框（`T451`）：先画空框当"落点提示"，正文由编辑层盖上去。
  match st.bubble {
    Some(a) => draw_annot(dl, measure, a, st.img, st.iw, st.ih, st.scale)
    None => ()
  }
  // 编辑中的文字（`T434`）：画在标注层之上、放大镜之下——它是最新的一层，
  // 但放大镜是"取色用的浮窗"，压住它更好（用户取色时要看清色值）。
  match st.edit {
    Some(e) =>
      draw_text_edit(dl, env, e, maxf(8.0, st.iw.to_double() - e.x - 8.0))
    None => ()
  }
  // 放大镜不在这里画（`T467` ③）：它是根之上的那只小自绘面（`loupe`），
  // 鼠标每移一步只重画那一小块，不再牵动这张全屏面。
  // 提示浮层（用户报 `T469`）：固定顶栏把系统菜单栏整个盖住，改成跟着选区
  // 走的悬浮面板——选区上方放得下放上方，不够放下方，外面两侧都放不下才贴
  // 选区内侧；没选区时锚在底部工具条上方。落点是纯函数 `hint_panel_layout`
  // （geom.mbt，判据在 geom_wbtest.mbt），这里只量字画框。
  let ui = chrome(st.theme)
  let hint = if st.edit is Some(_) {
    // 编辑态的提示要写"输入法可用"：用户按了 T 点了画布却没反应时，第一反应
    // 就是"是不是不准打字"，这条文案是唯一的自解释。
    "Moon Shot · MoonUI    文字：直接打字（支持输入法·中文可组合）    Enter 确认    Esc 取消    点别处也确认"
  } else if st.tool == Tool::Text {
    "Moon Shot · MoonUI    文字：在选区内点击落点，然后打字    V/Esc 回到选择"
  } else if st.tool == Tool::Number {
    "Moon Shot · MoonUI    序号：在选区内点击盖号，连点连号    ⌘Z 撤销    V/Esc 回到选择"
  } else if st.tool.is_annot() {
    "Moon Shot · MoonUI    \{st.tool.label()}：在选区内拖拽绘制    ⌘Z 撤销    V/Esc 回到选择"
  } else if st.has_region {
    "Moon Shot · MoonUI    拖角/边调整 · 拖内部平移    R/E/A/L/P/H/M/K/N/T/S/D/B/G/W 画标注    ⌘Z 撤销    Enter 保存    , 设置"
  } else {
    "Moon Shot · MoonUI    拖拽框选    Enter 保存整屏（或双击选整屏）    Esc 回主页面"
  }
  let (hint_tw, hint_th) = env.measure_text(hint, 13.0, true)
  let (status_tw, status_th) = env.measure_text(st.status, 12.0, false)
  let has_status = st.status.length() > 0
  let pad_x = 12.0
  let panel_h = 30.0
  let panel_w = if has_status {
    hint_tw + 24.0 + status_tw + 2.0 * pad_x
  } else {
    hint_tw + 2.0 * pad_x
  }
  // 提示面板跟着**画出来的**框走：跟着终点走会让面板在过渡期间先跳过去，
  // 看起来像两段动画不同步。
  let sel = if st.has_region { Some(shown) } else { None }
  let (px, py) = hint_panel_layout(w, h, sel, panel_w, panel_h)
  dl.fill_rect(px, py, panel_w, panel_h, radius=10.0, rgb=ui.bar_bg, alpha=235)
  dl.text(
    hint,
    px + pad_x,
    py + (panel_h - hint_th) / 2.0 + 1.0,
    size=13.0,
    bold=true,
    rgb=ui.bar_text,
  )
  if has_status {
    dl.text(
      st.status,
      px + panel_w - pad_x - status_tw,
      py + (panel_h - status_th) / 2.0 + 1.0,
      size=12.0,
      rgb=ui.ok_text,
    )
  }
  if st.saved {
    dl.fill_rect(0.0, h - 44.0, w, 44.0, rgb=ui.saved_bg, alpha=240)
    // 说清楚这次落盘的是哪一张：烧入成功 = 标注在图里；回落 = 只有原图。
    // 以前一律写"标注未烧入"，烧入落地之后那句话就成了谎报。
    let done = if st.baked && st.hist.count() > 0 {
      "已保存（含 \{st.hist.count()} 条标注），窗口即将关闭"
    } else if st.baked {
      "已保存，窗口即将关闭"
    } else if st.hist.count() > 0 {
      "已保存（原图：烧入失败，标注没进去），窗口即将关闭"
    } else {
      "已保存，窗口即将关闭"
    }
    dl.text(done, 16.0, h - 30.0, size=13.0, bold=true, rgb=ui.ok_text)
  }
  // 工具条最后画：它要压住标注与放大镜（点工具条时不该被自己的画挡住）。
  // 保存提示条那 44pt 与工具条重叠时把工具条让开，避免两个面板叠在一起。
  if !st.saved {
    draw_toolbar(dl, env, st)
  }
  // 设置面板（`T442`）最后画：它是模态的，压住工具条。
  if st.settings_open {
    draw_settings_panel(dl, env, st)
  }
  // 快捷键页（`T465`）：从设置面板第 6 行进，与设置面板互斥但同级模态。
  if st.keys_open {
    draw_keymap_panel(dl, env, st)
  }
  // 水印页（`T478`）：从设置面板第 7 行进，同级模态。
  if st.wm_open {
    draw_watermark_panel(dl, env, st)
  }
  // 字体选择页（`T484`）：从水印页"字体"行进，压在最上面。
  if st.fonts_open {
    draw_font_panel(dl, env, st)
  }
  // 历史面板（`T457`）：与设置面板同一层，两者不会同时开（键位各自切换时
  // 先关对方）。
  if st.recent_open {
    draw_recent_panel(dl, env, st)
  }
  // 分割/拼合面板（`T460`）：同一层模态。
  if st.split.open {
    draw_split_panel(dl, env, st)
  }
  // 贴图窗管理页（`T461`）：同一层模态。
  if st.pinmgr_open {
    draw_pinmgr_panel(dl, env, st)
  }
}

///|
/// 分割/拼合面板（`T460`）：两行——段数（可点）与操作提示。
///
/// 为什么做成面板而不是对话框：这一版没有通用对话框控件，面板与设置/历史同
/// 一条"模态卡 + 点行"的路，键盘也能全走完（`+`/`-` 调段数、Enter 落盘、
/// Esc 关）。
fn draw_split_panel(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
) -> Unit {
  let w = env.size.width
  let h = env.size.height
  let ui = chrome(st.theme)
  let cells = split_layout(w, h)
  if cells.length() == 0 {
    return
  }
  dl.fill_rect(0.0, 0.0, w, h, rgb=0x000000, alpha=120)
  let (fx, fy, _, _) = cells[0]
  let (_, ly, lw, lh) = cells[cells.length() - 1]
  dl.fill_rect(
    fx - 8.0,
    fy - 8.0,
    lw + 16.0,
    ly + lh - fy + 16.0,
    radius=12.0,
    rgb=ui.panel_bg,
    alpha=248,
  )
  dl.stroke_rect(
    fx - 8.0,
    fy - 8.0,
    lw + 16.0,
    ly + lh - fy + 16.0,
    radius=12.0,
    width=1.0,
    rgb=ui.accent,
  )
  dl.text(
    "图片分割 / 拼合（Esc 关闭）",
    fx,
    fy - 30.0,
    size=13.0,
    bold=true,
    rgb=ui.bar_text,
  )
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if i > 0 {
      dl.fill_rect(cx, cy - 1.0, cw, 1.0, rgb=ui.panel_row)
    }
    let label = if i == 0 {
      split_row_text(st.split.n, st.split.parts.length())
    } else {
      "Enter 切分并落盘（保存目录）· + / - 调整段数"
    }
    dl.text(
      label,
      cx + 10.0,
      cy + ch / 2.0 - 8.0,
      size=12.0,
      rgb=if i == 0 { ui.bar_text } else { ui.dim_text },
    )
    i = i + 1
  }
}

///|
/// 贴图窗管理页（`T461`）：与设置/历史/分割同一层模态。列出每张贴图的
/// 尺寸与落点，点一行提到最前、点右侧 × 关掉、Esc 关页。
///
/// 上游的「贴图窗管理页」管的是贴图窗的可见形态；这里没有缩略图（贴图窗
/// 在别的窗口里，`DrawList` 拿不到它们的内容），所以用"序号 + 尺寸 + 落点"
/// 这三个用户认得出图的属性代替。
fn draw_pinmgr_panel(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
) -> Unit {
  let w = env.size.width
  let h = env.size.height
  let ui = chrome(st.theme)
  let n = st.pin_rows.length()
  dl.fill_rect(0.0, 0.0, w, h, rgb=0x000000, alpha=120)
  if n == 0 {
    let cw = clampf(w - 80.0, 380.0, 620.0)
    let cx = (w - cw) / 2.0
    let cy = h / 2.0 - 40.0
    dl.fill_rect(cx, cy, cw, 80.0, radius=12.0, rgb=ui.panel_bg, alpha=248)
    dl.stroke_rect(cx, cy, cw, 80.0, radius=12.0, width=1.0, rgb=ui.accent)
    dl.text(
      "还没有贴图（P 钉一张）",
      cx + 18.0,
      cy + 28.0,
      size=13.0,
      rgb=ui.bar_text,
    )
    dl.text(
      "Esc / ⌘P 关闭",
      cx + 18.0,
      cy + 50.0,
      size=12.0,
      rgb=ui.dim_text,
    )
    return
  }
  let cells = pinmgr_layout(w, h, n)
  let (fx, fy, _, _) = cells[0]
  let (_, ly, lw, lh) = cells[cells.length() - 1]
  dl.fill_rect(
    fx - 8.0,
    fy - 8.0,
    lw + 16.0,
    ly + lh - fy + 16.0,
    radius=12.0,
    rgb=ui.panel_bg,
    alpha=248,
  )
  dl.stroke_rect(
    fx - 8.0,
    fy - 8.0,
    lw + 16.0,
    ly + lh - fy + 16.0,
    radius=12.0,
    width=1.0,
    rgb=ui.accent,
  )
  dl.text(
    "贴图窗管理 · 点一行提到最前 · 点 × 关闭（Esc / ⌘P 关闭）",
    fx,
    fy - 30.0,
    size=13.0,
    bold=true,
    rgb=ui.bar_text,
  )
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if i > 0 {
      dl.fill_rect(cx, cy - 1.0, cw, 1.0, rgb=ui.panel_row)
    }
    let (pw, ph, px, py) = st.pin_rows[i]
    dl.text(
      pinmgr_row_text(i, pw, ph, px, py),
      cx + 10.0,
      cy + ch / 2.0 - 8.0,
      size=12.0,
      rgb=ui.bar_text,
    )
    dl.text(
      "×",
      cx + cw - 26.0,
      cy + ch / 2.0 - 9.0,
      size=14.0,
      bold=true,
      rgb=ui.dim_text,
    )
    i = i + 1
  }
  if n > cells.length() {
    dl.text(
      "还有 \{n - cells.length()} 张未列出（先关掉几张贴图）",
      fx,
      ly + lh + 12.0,
      size=11.0,
      rgb=ui.dim_text,
    )
  }
}

///|
/// 水印页（`T478`~`T481`）：开关 / 颜色 / 透明度 / 角度 / 字号 / 字体 /
/// 间距 / 文字。文字行点击进入键盘输入（ASCII），Enter 或 Esc 结束；其余行
/// 点一下换下一档。
fn draw_watermark_panel(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
) -> Unit {
  let w = env.size.width
  let h = env.size.height
  let ui = chrome(st.theme)
  let cells = watermark_layout(w, h)
  if cells.length() == 0 {
    return
  }
  dl.fill_rect(0.0, 0.0, w, h, rgb=0x000000, alpha=130)
  let mut minx = w
  let mut miny = h
  let mut maxx = 0.0
  let mut maxy = 0.0
  for (cx, cy, cw, ch) in cells {
    if cx < minx {
      minx = cx
    }
    if cy < miny {
      miny = cy
    }
    if cx + cw > maxx {
      maxx = cx + cw
    }
    if cy + ch > maxy {
      maxy = cy + ch
    }
  }
  dl.fill_rect(
    minx - 10.0,
    miny - 10.0,
    maxx - minx + 20.0,
    maxy - miny + 20.0,
    radius=12.0,
    rgb=ui.panel_bg,
    alpha=250,
  )
  dl.stroke_rect(
    minx - 10.0,
    miny - 10.0,
    maxx - minx + 20.0,
    maxy - miny + 20.0,
    radius=12.0,
    width=1.0,
    rgb=ui.accent,
  )
  dl.text(
    "水印 · 点一行调整（Esc / 点面板外关闭）",
    minx,
    miny - 30.0,
    size=13.0,
    bold=true,
    rgb=ui.bar_text,
  )
  let labels : Array[String] = [
    "开关", "颜色", "透明度", "角度", "字号", "字体", "间距", "文字",
  ]
  let color_idx = if st.wm.color < 0 || st.wm.color >= wm_colors().length() {
    0
  } else {
    st.wm.color
  }
  let font_idx = if st.wm.font < 0 || st.wm.font >= wm_font_names().length() {
    0
  } else {
    st.wm.font
  }
  let values : Array[String] = [
    if st.wm.enabled {
      "开"
    } else {
      "关"
    },
    wm_color_names()[color_idx],
    "\{wm_alpha_percent(st.wm.alpha)}%",
    "\{st.wm.angle}°",
    "\{st.wm.size} pt",
    if st.wm.font_name.length() > 0 {
      // 任意已装字族（`T484`）：太长时只显示尾部（与上面的 ASCII 输入同一口径）。
      let n = st.wm.font_name
      if n.length() > 16 {
        "…" + n[n.length() - 16:].to_owned()
      } else {
        n
      }
    } else {
      wm_font_names()[font_idx]
    },
    "\{st.wm.gap} pt",
    if st.wm_typing {
      // ASCII 输入：末尾画一条竖线当光标。文字过长时只显示尾部（输入时
      // 看的是刚敲的那几个字）。
      let t = st.wm.text
      let tail = if t.length() > 18 {
        "…" + t[t.length() - 18:].to_owned()
      } else {
        t
      }
      tail + "▌"
    } else if st.wm.text.length() == 0 {
      "（空）"
    } else {
      st.wm.text
    },
  ]
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if i == 7 && st.wm_typing {
      dl.fill_rect(cx, cy, cw, ch, radius=5.0, rgb=ui.accent, alpha=60)
    }
    dl.text(
      labels[i],
      cx + 8.0,
      cy + ch / 2.0 - 7.0,
      size=12.0,
      rgb=ui.bar_text,
    )
    let shown = values[i]
    let (tw, _) = env.measure_text(shown, 12.0, true)
    // 颜色行：名字左边留出一枚 12×12 色块的位置，色块自己画（与名字一起
    // 回显，只看名字不够直观）。
    let swatch = i == 1
    let right = if swatch { cx + cw - 8.0 - 20.0 } else { cx + cw - 8.0 }
    dl.text(
      shown,
      right - tw,
      cy + ch / 2.0 - 7.0,
      size=12.0,
      bold=true,
      rgb=if i == 0 && st.wm.enabled { ui.ok_text } else { ui.dim_text },
    )
    if swatch {
      dl.fill_rect(
        cx + cw - 20.0,
        cy + ch / 2.0 - 6.0,
        12.0,
        12.0,
        radius=3.0,
        rgb=wm_color(st.wm),
      )
      dl.stroke_rect(
        cx + cw - 20.0,
        cy + ch / 2.0 - 6.0,
        12.0,
        12.0,
        radius=3.0,
        width=1.0,
        rgb=ui.dim_text,
      )
    }
    i = i + 1
  }
  let hint = if st.wm_typing {
    "输入水印文字（ASCII）· Enter 完成 · Esc 结束"
  } else {
    "水印画在底图之上、标注之下；预览与保存同一份平铺"
  }
  dl.text(hint, minx, maxy + 22.0, size=11.0, rgb=ui.dim_text)
}

///|
/// 字体选择页（`T484`）：上排 4 个预设，下面一页 8 个已装字族，页脚翻页。
/// 选中项打勾；点预设清空自定义名，点字族写入任意已装族名。
fn draw_font_panel(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
) -> Unit {
  let w = env.size.width
  let h = env.size.height
  let ui = chrome(st.theme)
  let lay = font_picker_layout(w, h)
  let (cx, cy, cw, ch) = lay.card
  let (_, fy0, _, _) = lay.families[0]
  let rows = font_page_rows(st.font_list, st.font_page)
  let pages = font_page_count(st.font_list.length())
  let page = if st.font_page < 0 {
    0
  } else if st.font_page >= pages {
    pages - 1
  } else {
    st.font_page
  }
  dl.fill_rect(0.0, 0.0, w, h, rgb=0x000000, alpha=130)
  dl.fill_rect(cx, cy, cw, ch, radius=12.0, rgb=ui.panel_bg, alpha=250)
  dl.stroke_rect(cx, cy, cw, ch, radius=12.0, width=1.0, rgb=ui.accent)
  dl.text(
    "字体 · 选一个已装字族（Esc / 点面板外关闭）",
    cx + 18.0,
    cy + 12.0,
    size=13.0,
    bold=true,
    rgb=ui.bar_text,
  )
  // 4 个预设：当前没用自定义名时高亮。
  let mut i = 0
  while i < lay.presets.length() {
    let (rx, ry, rw, rh) = lay.presets[i]
    let picked = st.wm.font_name.length() == 0 && st.wm.font == i
    if picked {
      dl.fill_rect(rx, ry, rw, rh, radius=5.0, rgb=ui.accent, alpha=60)
    }
    dl.text(
      wm_font_names()[i],
      rx + 8.0,
      ry + rh / 2.0 - 7.0,
      size=12.0,
      bold=picked,
      rgb=if picked { ui.ok_text } else { ui.bar_text },
    )
    i = i + 1
  }
  dl.text("已装字体", cx + 18.0, fy0 - 19.0, size=11.0, rgb=ui.dim_text)
  // 字族行可能超出卡片：裁一条带，长名字在卡边被切掉而不是压出面板。
  let rows_top = fy0 - 2.0
  let rows_h = 8.0 * 26.0 + 4.0
  dl.save()
  dl.clip_rect(cx + 1.0, rows_top, cw - 2.0, rows_h)
  if rows.length() == 0 {
    dl.text(
      "（未枚举到字体，仍可用上面的预设）",
      cx + 26.0,
      fy0 + 8.0,
      size=12.0,
      rgb=ui.dim_text,
    )
  } else {
    i = 0
    while i < rows.length() {
      let (rx, ry, rw, rh) = lay.families[i]
      let picked = st.wm.font_name == rows[i]
      if picked {
        dl.fill_rect(rx, ry, rw, rh, radius=5.0, rgb=ui.accent, alpha=60)
      }
      dl.text(
        rows[i],
        rx + 8.0,
        ry + rh / 2.0 - 7.0,
        size=12.0,
        bold=picked,
        rgb=if picked { ui.ok_text } else { ui.bar_text },
      )
      i = i + 1
    }
  }
  dl.restore()
  // 页脚：翻页按钮 + 页码。
  let (px, py, pw, ph) = lay.prev
  let (nx, ny, nw, nh) = lay.next
  let can_prev = page > 0
  let can_next = page + 1 < pages
  dl.fill_rect(
    px,
    py,
    pw,
    ph,
    radius=5.0,
    rgb=ui.accent,
    alpha=if can_prev { 60 } else { 20 },
  )
  dl.text(
    "‹ 上一页",
    px + 10.0,
    py + ph / 2.0 - 6.0,
    size=11.0,
    rgb=if can_prev { ui.bar_text } else { ui.dim_text },
  )
  dl.fill_rect(
    nx,
    ny,
    nw,
    nh,
    radius=5.0,
    rgb=ui.accent,
    alpha=if can_next { 60 } else { 20 },
  )
  dl.text(
    "下一页 ›",
    nx + 10.0,
    ny + nh / 2.0 - 6.0,
    size=11.0,
    rgb=if can_next { ui.bar_text } else { ui.dim_text },
  )
  let label = "第 \{page + 1} / \{pages} 页"
  let (tw, _) = env.measure_text(label, 11.0, false)
  dl.text(
    label,
    cx + cw / 2.0 - tw / 2.0,
    py + ph / 2.0 - 6.0,
    size=11.0,
    rgb=ui.dim_text,
  )
}

///|
/// 历史面板（`T457`）：最近保存的图，一格一条，点一条就把它换回底图继续
/// 编辑（走 `load_image`，与 `⌘O` 同一条路）。空历史时画一句提示而不是空卡。
fn draw_recent_panel(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
) -> Unit {
  let w = env.size.width
  let h = env.size.height
  let ui = chrome(st.theme)
  dl.fill_rect(0.0, 0.0, w, h, rgb=0x000000, alpha=120)
  let n = st.recent.length()
  if n == 0 {
    let cw = clampf(w - 80.0, 380.0, 620.0)
    let cx = (w - cw) / 2.0
    let cy = h / 2.0 - 40.0
    dl.fill_rect(cx, cy, cw, 80.0, radius=12.0, rgb=ui.panel_bg, alpha=248)
    dl.stroke_rect(cx, cy, cw, 80.0, radius=12.0, width=1.0, rgb=ui.accent)
    dl.text(
      "还没有截图历史（保存一张之后就有了）",
      cx + 18.0,
      cy + 30.0,
      size=13.0,
      rgb=ui.bar_text,
    )
    dl.text("Esc / I 关闭", cx + 18.0, cy + 52.0, size=12.0, rgb=ui.dim_text)
    return
  }
  let cells = recent_layout(w, h, n)
  let (fx, fy, _, _) = cells[0]
  let (lx, ly, lw, lh) = cells[cells.length() - 1]
  dl.fill_rect(
    fx - 8.0,
    fy - 8.0,
    lw + 16.0,
    ly + lh - fy + 16.0,
    radius=12.0,
    rgb=ui.panel_bg,
    alpha=248,
  )
  let _ = lx
  dl.stroke_rect(
    fx - 8.0,
    fy - 8.0,
    lw + 16.0,
    ly + lh - fy + 16.0,
    radius=12.0,
    width=1.0,
    rgb=ui.accent,
  )
  dl.text(
    "截图历史 · 点一条换回底图继续编辑（Esc / I 关闭）",
    fx,
    fy - 30.0,
    size=13.0,
    bold=true,
    rgb=ui.bar_text,
  )
  let max_chars = ((lw - 20.0) / 7.0).to_int()
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if i > 0 {
      dl.fill_rect(cx, cy - 1.0, cw, 1.0, rgb=ui.panel_row)
    }
    dl.text(
      recent_row_label(i, st.recent[i], max_chars),
      cx + 10.0,
      cy + ch / 2.0 - 8.0,
      size=12.0,
      rgb=ui.bar_text,
    )
    i = i + 1
  }
  if n > RECENT_ROWS_VISIBLE {
    dl.text(
      "共 \{n} 条（只显示最近 \{RECENT_ROWS_VISIBLE} 条）",
      fx,
      ly + lh + 12.0,
      size=12.0,
      rgb=ui.dim_text,
    )
  }
}

///|
/// 设置面板（`T442`）：4 行，点一行切换（目录那一行只回显）。面板打开时
/// 整屏压一层 scrim、点面板外关闭——关闭逻辑在鼠标处理里（`settings_hit`
/// 返回 `None` 即关），画这一半只管样子。
fn draw_settings_panel(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
) -> Unit {
  let w = env.size.width
  let h = env.size.height
  let ui = chrome(st.theme)
  let cells = settings_layout(w, h)
  if cells.length() == 0 {
    return
  }
  dl.fill_rect(0.0, 0.0, w, h, rgb=0x000000, alpha=120)
  let (fx, fy, _, _) = cells[0]
  let (lx, ly, lw, lh) = cells[cells.length() - 1]
  dl.fill_rect(
    fx - 8.0,
    fy - 8.0,
    lw + 16.0,
    ly + lh - fy + 16.0,
    radius=12.0,
    rgb=ui.panel_bg,
    alpha=248,
  )
  let _ = lx
  dl.stroke_rect(
    fx - 8.0,
    fy - 8.0,
    lw + 16.0,
    ly + lh - fy + 16.0,
    radius=12.0,
    width=1.0,
    rgb=ui.accent,
  )
  dl.text(
    "设置 · 点一行切换（Esc / 点面板外关闭）",
    fx,
    fy - 30.0,
    size=13.0,
    bold=true,
    rgb=ui.bar_text,
  )
  let labels : Array[String] = [
    "保存目录", "默认颜色", "默认线宽", "主题", "录制格式", "快捷键",
    "水印",
  ]
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if i > 0 {
      dl.fill_rect(cx, cy - 1.0, cw, 1.0, rgb=ui.panel_row)
    }
    dl.text(
      labels[i],
      cx + 10.0,
      cy + ch / 2.0 - 8.0,
      size=13.0,
      rgb=ui.bar_text,
    )
    if i == 0 {
      // 目录只回显：三端目录框各是一条 ABI（见 `save_dir` 段注），改法写在行尾。
      let dir = save_dir()
      let (tw, _) = env.measure_text(dir, 11.0, false)
      let maxw = cw - 110.0
      let shown = if tw > maxw && dir.length() > 3 {
        "…" + dir[dir.length() - 3:].to_owned()
      } else {
        dir
      }
      dl.text(
        shown,
        cx + cw - 10.0 - minf(tw, maxw),
        cy + ch / 2.0 - 7.0,
        size=11.0,
        rgb=ui.dim_text,
      )
    } else if i == 1 {
      let rgb = style_colors()[clamp_i32(
          st.style_color,
          0,
          style_colors().length() - 1,
        )]
      dl.fill_rect(
        cx + cw - 34.0,
        cy + ch / 2.0 - 9.0,
        24.0,
        18.0,
        radius=4.0,
        rgb~,
      )
    } else if i == 2 {
      let wd = style_widths()[clamp_i32(
          st.style_width,
          0,
          style_widths().length() - 1,
        )]
      let bar = minf(wd, 12.0)
      dl.fill_rect(
        cx + cw - 34.0,
        cy + ch / 2.0 - bar / 2.0,
        24.0,
        bar,
        radius=minf(2.0, bar / 2.0),
        rgb=ui.bar_text,
      )
    } else if i == 3 {
      let name = st.theme.name()
      let (tw, _) = env.measure_text(name, 12.0, true)
      dl.text(
        name,
        cx + cw - 10.0 - tw,
        cy + ch / 2.0 - 8.0,
        size=12.0,
        bold=true,
        rgb=ui.dim_text,
      )
    } else if i == 4 {
      // 录制格式（`T464`）：行尾回显当前值，点击在 mp4 / gif 间轮换。
      let shown = if st.rec_format == "gif" { "GIF" } else { "MP4" }
      let (tw, _) = env.measure_text(shown, 12.0, true)
      dl.text(
        shown,
        cx + cw - 10.0 - tw,
        cy + ch / 2.0 - 8.0,
        size=12.0,
        bold=true,
        rgb=ui.dim_text,
      )
    } else if i == 5 {
      // 快捷键（`T465`）：这一行是入口，行尾写已改了几项，点进去逐条改。
      let n = st.keymap.overrides().length()
      let shown = if n == 0 {
        "默认键位 ›"
      } else {
        "已改 \{n} 项 ›"
      }
      let (tw, _) = env.measure_text(shown, 12.0, true)
      dl.text(
        shown,
        cx + cw - 10.0 - tw,
        cy + ch / 2.0 - 8.0,
        size=12.0,
        bold=true,
        rgb=ui.dim_text,
      )
    } else {
      // 水印（`T478`）：入口行，行尾只写开关与角度，细节点进去调。
      let shown = if !st.wm.enabled {
        "关 ›"
      } else {
        "\{st.wm.angle}° ›"
      }
      let (tw, _) = env.measure_text(shown, 12.0, true)
      dl.text(
        shown,
        cx + cw - 10.0 - tw,
        cy + ch / 2.0 - 8.0,
        size=12.0,
        bold=true,
        rgb=if st.wm.enabled { ui.ok_text } else { ui.dim_text },
      )
    }
    i = i + 1
  }
}

///|
/// 快捷键页（`T465`）：左列 16 个工具、右列 14 个命令，点一行进入捕获，
/// 再按一颗键就改绑；捕获中整段按键归这里（见 `KeyDown` 最前面）。
///
/// 画与判同源：格位来自 `keymap_layout`，`keymap_hit` 用同一份坐标。
fn draw_keymap_panel(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
) -> Unit {
  let w = env.size.width
  let h = env.size.height
  let ui = chrome(st.theme)
  let cells = keymap_layout(w, h)
  if cells.length() == 0 {
    return
  }
  dl.fill_rect(0.0, 0.0, w, h, rgb=0x000000, alpha=130)
  let mut minx = w
  let mut miny = h
  let mut maxx = 0.0
  let mut maxy = 0.0
  for (cx, cy, cw, ch, _) in cells {
    if cx < minx {
      minx = cx
    }
    if cy < miny {
      miny = cy
    }
    if cx + cw > maxx {
      maxx = cx + cw
    }
    if cy + ch > maxy {
      maxy = cy + ch
    }
  }
  dl.fill_rect(
    minx - 10.0,
    miny - 10.0,
    maxx - minx + 20.0,
    maxy - miny + 20.0,
    radius=12.0,
    rgb=ui.panel_bg,
    alpha=250,
  )
  dl.stroke_rect(
    minx - 10.0,
    miny - 10.0,
    maxx - minx + 20.0,
    maxy - miny + 20.0,
    radius=12.0,
    width=1.0,
    rgb=ui.accent,
  )
  dl.text(
    "快捷键 · 点一行后按新键（Esc 取消 / 关闭）",
    minx,
    miny - 32.0,
    size=13.0,
    bold=true,
    rgb=ui.bar_text,
  )
  for (cx, cy, cw, ch, a) in cells {
    let armed = match st.key_capture {
      Some(x) => x == a
      None => false
    }
    if armed {
      dl.fill_rect(cx, cy, cw, ch, radius=5.0, rgb=ui.accent, alpha=70)
    }
    dl.text(
      a.label(),
      cx + 8.0,
      cy + ch / 2.0 - 7.0,
      size=12.0,
      rgb=ui.bar_text,
    )
    let shown = if armed {
      "按新键…"
    } else {
      chords_text(st.keymap.chords_of(a))
    }
    let (tw, _) = env.measure_text(shown, 11.0, true)
    dl.text(
      shown,
      cx + cw - 8.0 - tw,
      cy + ch / 2.0 - 7.0,
      size=11.0,
      bold=true,
      rgb=if armed { ui.ok_text } else { ui.dim_text },
    )
  }
  let hint = if st.key_msg.length() > 0 {
    st.key_msg
  } else {
    "改键立即写盘；与已有键冲突会拒绝并提示"
  }
  dl.text(hint, minx, maxy + 22.0, size=11.0, rgb=ui.dim_text)
}

///|
fn home_dir() -> String {
  match @env.get_env_var("HOME") {
    Some(h) => h
    None =>
      match @env.get_env_var("USERPROFILE") {
        Some(h) => h
        None => ""
      }
  }
}

///|
/// 设置文件落点（`T442`）：`MOON_SHOT_SETTINGS` 优先，否则 `~/.moon-shot.conf`。
/// 家目录一级文件——框架只有读写没有建目录，`~/Library/Application Support`
/// 那条要先 `mkdir`（另一条 ABI），写进去只会失败（见 `settings.mbt` 段注）。
fn settings_path() -> String {
  match @env.get_env_var("MOON_SHOT_SETTINGS") {
    Some(p) => if p.length() > 0 { p } else { settings_file_default() }
    None => settings_file_default()
  }
}

///|
fn settings_file_default() -> String {
  let home = home_dir()
  if home.length() == 0 {
    return @moonui.Fs::temp_dir() + "moon-shot.conf"
  }
  home + path_sep() + ".moon-shot.conf"
}

///|
/// 截图历史索引落点（`T457`）：`MOON_SHOT_RECENT` 优先，否则 `~/.moon-shot-recent`。
/// 与设置文件同一处（家目录一级）——框架只有读写没有建目录。
fn recent_path() -> String {
  match @env.get_env_var("MOON_SHOT_RECENT") {
    Some(p) => if p.length() > 0 { p } else { recent_file_default() }
    None => recent_file_default()
  }
}

///|
fn recent_file_default() -> String {
  let home = home_dir()
  if home.length() == 0 {
    return @moonui.Fs::temp_dir() + "moon-shot-recent"
  }
  home + path_sep() + ".moon-shot-recent"
}

///|
/// 读历史（读不到就空列表，不 raise）。
fn load_recent() -> Array[RecentEntry] {
  let text = @moonui.Fs::read_text(recent_path()) catch { _ => None }
  match text {
    Some(t) => recent_parse(t)
    None => []
  }
}

///|
/// 读 + 解析设置文件；读不到 / 解析失败都落默认值（不 raise，见 `settings.mbt`）。
fn load_settings() -> Settings {
  let base = Settings::default()
  let text = @moonui.Fs::read_text(settings_path()) catch { _ => None }
  match text {
    Some(text) => Settings::parse(text, base)
    None => base
  }
}

///|
/// 把设置整份写回（原子替换）。失败只打印——设置存不下不该让工具起不来。
fn persist_settings(s : Settings) -> Unit {
  @moonui.Fs::write_text_atomic(settings_path(), s.to_text()) catch {
    _ => println("SETTINGS 写盘失败：\{settings_path()}")
  }
}

///|
/// 本轮保存目录（`T432`）：`MOON_SHOT_SAVE_DIR` 优先，再设置面板里的
/// `save_dir`，否则 `~/Desktop`。环境变量排最前是因为判据/CI 靠它把落盘
/// 钉进临时目录，设置文件排在它后面才不会被一次真跑永久改掉。
///
/// 用环境变量 / 设置文件而不是弹出目录选择框：原生目录框在三端各是一条不同的
/// ABI（mac `NSOpenPanel` / Win `IFileDialog` / GTK `GtkFileChooser`），而这份
/// example 的纯 MoonBit 约束不让它引 C。后期有目录框 ABI 再换。
fn save_dir() -> String {
  match @env.get_env_var("MOON_SHOT_SAVE_DIR") {
    Some(d) => if d.length() > 0 { d } else { configured_save_dir() }
    None => configured_save_dir()
  }
}

///|
fn configured_save_dir() -> String {
  let d = load_settings().save_dir
  if d.length() > 0 {
    d
  } else {
    default_save_dir()
  }
}

///|
/// XDG 桌面目录（Linux）：读 `~/.config/user-dirs.dirs` 里的
/// `XDG_DESKTOP_DIR`，按 `$HOME` 展开成绝对路径。Fedora 中文环境桌面是
/// `~/桌面`，写死 `~/Desktop` 会让保存静默失败（目录不存在）。读不到 /
/// 解析不出返回 None，调用方退回 `~/Desktop`。
fn xdg_desktop_dir(home : String) -> String? {
  if @env.get_env_var("USERPROFILE") is Some(_) &&
    @env.get_env_var("HOME") is None {
    return None // Windows：无 XDG 这套，保持 ~/Desktop
  }
  let text = @moonui.Fs::read_text(home + "/.config/user-dirs.dirs") catch {
    _ => None
  }
  let text = match text {
    Some(t) => t
    None => return None
  }
  for raw in text.split("\n") {
    let line = raw.trim().to_owned()
    if line.has_prefix("#") || !line.contains("XDG_DESKTOP_DIR") {
      continue
    }
    // 值形如 "…/桌面"（带引号）或 $HOME/桌面；取 = 后那一段。
    let parts = line.split("=").collect()
    if parts.length() < 2 {
      continue
    }
    let v = parts[parts.length() - 1].trim().to_owned()
    let v = if v.has_prefix("\"") || v.has_prefix("'") {
      v[1:].to_owned()
    } else {
      v
    }
    let v = if v.has_suffix("\"") || v.has_suffix("'") {
      v[:v.length() - 1].to_owned()
    } else {
      v
    }
    if v.length() == 0 {
      continue
    }
    let expanded = if v.has_prefix("$HOME/") {
      // "$HOME/" 是 6 个字符，[6:] 已把斜杠切掉，要自己补回分隔符。
      home + path_sep() + v[6:].to_owned()
    } else if v == "$HOME" {
      home
    } else if v.has_prefix("/") {
      v
    } else {
      ""
    }
    if expanded.length() > 0 {
      return Some(expanded)
    }
  }
  None
}

///|
fn default_save_dir() -> String {
  let home = home_dir()
  if home.length() == 0 {
    return @moonui.Fs::temp_dir()
  }
  let sep = path_sep()
  match xdg_desktop_dir(home) {
    Some(d) => d
    None => home + sep + "Desktop"
  }
}

///|
/// 目录分隔符：`USERPROFILE` 有而 `HOME` 无 = Windows。
fn path_sep() -> String {
  if @env.get_env_var("USERPROFILE") is Some(_) &&
    @env.get_env_var("HOME") is None {
    "\\"
  } else {
    "/"
  }
}

///|
/// 落盘路径：保存目录 + `MoonShot_<本地时间>.png`（`T432`）。
///
/// 以前是固定名 `moonui-shot.png`，第二次保存就静默覆盖第一张——截图工具里
/// 最烦人的一种"数据丢失"。时间戳取自**本地时区**（`native_local_datetime`），
/// 不用 epoch 自己拼（那是 UTC，东八区差 8 小时）。取不到本地时间时退回
/// epoch 秒，仍然唯一、只是不好读——同秒连拍会撞名，可接受（保存后 900ms 退出）。
fn shot_path() -> String {
  let stamp = match @native-common.native_local_datetime() {
    Some(t) => t
    None => "epoch-\{@native-common.native_time_ms() / 1000}"
  }
  let dir = save_dir()
  let sep = path_sep()
  let tail = if dir.has_suffix(sep) ||
    dir.has_suffix("/") ||
    dir.has_suffix("\\") {
    ""
  } else {
    sep
  }
  dir + tail + "MoonShot_" + stamp + ".png"
}

///|
/// 录屏 GIF 的落盘路径（`T464`）：与 `shot_path` 同一目录与时间戳口径，
/// 文件名用 `MoonShot_rec_` 前缀区分，后缀跟格式走（`.mp4` / `.gif`）。
fn rec_path(ext : String) -> String {
  let stamp = match @native-common.native_local_datetime() {
    Some(t) => t
    None => "epoch-\{@native-common.native_time_ms() / 1000}"
  }
  let dir = save_dir()
  let sep = path_sep()
  let tail = if dir.has_suffix(sep) ||
    dir.has_suffix("/") ||
    dir.has_suffix("\\") {
    ""
  } else {
    sep
  }
  dir + tail + "MoonShot_rec_" + stamp + "." + ext
}

///|
/// 取证用合成图（`T464`）：上 1/3 渐变、中 1/3 竖条纹、下 1/3 伪噪声，分别
/// 覆盖 EOB 满打满算、高频 AC、随机游程。`phase` 给整图叠一档亮度差，多帧
/// 取样（MP4 探针）用。
fn jpeg_probe_rgba(w : Int32, h : Int32, phase : Int32) -> Array[Byte] {
  let rgba : Array[Byte] = []
  let mut py = 0
  while py < h {
    let mut px = 0
    while px < w {
      let v0 = if py < h / 3 {
        (px + py) % 256
      } else if py < 2 * h / 3 {
        if px / 2 % 2 == 0 {
          30
        } else {
          220
        }
      } else {
        (px * 7 + py * 13 + px * py % 31) % 256
      }
      let mut v = v0 + phase
      if v < 0 {
        v = 0
      }
      if v > 255 {
        v = 255
      }
      rgba.push(v.to_byte())
      rgba.push((v / 2).to_byte())
      rgba.push((255 - v).to_byte())
      rgba.push(255)
      px = px + 1
    }
    py = py + 1
  }
  rgba
}

///|
/// 录制浮条（`T464`）：深色小条，红点 + 「录制中 m:ss」+ 右侧红色「停止」。
///
/// 整条都是停止热区（点击由窗那侧接）：首击先激活本进程，第二击才落到控件，
/// 这是 mac 后台窗的常规行为；托盘「停止录制」是不需要激活的那条路。
fn paint_rec_hud(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
  round : Bool,
) -> Unit {
  let w = env.size.width
  let h = env.size.height
  // 圆角只在窗口底真透明时才画（`round`）：不透明的窗上画圆角，四角露的是
  // 窗口自己的浅色底，看着像"白直角上叠了个黑圆角"。Windows 没有透明档，
  // 那边就整块方角铺满。
  if round {
    dl.fill_rect(0.0, 0.0, w, h, radius=10.0, rgb=0x11161F, alpha=255)
  } else {
    dl.fill_rect(0.0, 0.0, w, h, rgb=0x11161F, alpha=255)
  }
  dl.fill_rect(11.0, h / 2.0 - 4.0, 8.0, 8.0, radius=4.0, rgb=0xE5484D)
  let label = match st.rec {
    Some(s) => rec_label(@native-common.native_time_ms() - s.start_ms)
    None => "0:00"
  }
  dl.text(
    "录制中 " + label,
    25.0,
    h / 2.0 - 7.0,
    size=12.0,
    bold=true,
    rgb=0xE8F0FC,
  )
  let (bx, by, bw, bh) = rec_hud_stop()
  dl.fill_rect(bx, by, bw, bh, radius=7.0, rgb=0xE5484D)
  let (tw, th) = env.measure_text("停止", 11.0, true)
  dl.text(
    "停止",
    bx + (bw - tw) / 2.0,
    by + (bh - th) / 2.0,
    size=11.0,
    bold=true,
    rgb=0xFFFFFF,
  )
}

///|
fn main raise {
  // 进程形态（`T469`，2026-12-04 用户改口径）：主设置页要亮 Dock 图标，
  // **只有**关掉主窗口收进托盘时才摘；托盘「设置」叫回主窗口时再补上。
  // 启动用默认 `dock_visible=true`，不再在 init 前声明 Accessory——那条
  // "先亮再摘"的退场闪烁只针对常驻 Accessory 的形态，这里不适用。
  let app = @moonui-app.new_app()
  // 应用图标（`T469` 收尾）：`assets/logo/moonshot`（自绘，见
  // `assets/logo/moonshot_draw.js`）。Dock / 任务栏与托盘用**同一枚**主图：
  // `set_app_icon` 在 mac 上会按苹果图标网格给满幅图补留白，同一份 PNG 在
  // Dock 与状态条上都按各自尺寸缩放，不存在"两份长得不一样"的问题。
  // 读取失败不该让应用起不来（图标只是装饰），因此 `catch` 只记读数。
  app.set_name("Moon Shot") catch {
    _ => ()
  }
  app.set_icon("assets/logo/moonshot") catch {
    _ => println("ICON app 装不上（assets/logo/moonshot.png 读不到）")
  }
  let b = app.backend()
  // 取证开关：`MOON_SHOT_DEMO_WINDOWS=1` 只打印一次可见窗口列表就退出，**不开窗**。
  // 用来在真机上挑一个能命中窗口的悬停点（`MOON_SHOT_DEMO_HOVER=x,y` 的 x,y 要
  // 落在某条记录里），也顺手给人看一眼枚举结果对不对。
  if @env.get_env_var("MOON_SHOT_DEMO_WINDOWS") is Some(_) {
    let wins = @native-common.native_window_list()
    println("WINDOWS \{wins.length()} 个")
    for wi in wins {
      println(
        "  pid=\{wi.pid} rect=\{wi.x},\{wi.y} \{wi.w}x\{wi.h} title=\{wi.title}",
      )
    }
    // 顺手抓头部那只窗的内容（`T438` 的可脚本化读数）：窗口截图这条链在锁屏 /
    // 没屏幕录制授权时也应当能出图（`desktopIndependentWindow` 不吃遮挡、也不
    // 依赖可交互桌面），这里给一条不用开窗就能跑的判据。
    if wins.length() > 0 {
      let wi = wins[0]
      let cx = wi.x + wi.w / 2
      let cy = wi.y + wi.h / 2
      let png = @native-common.native_window_capture_at(cx, cy)
      let dims = if png.length() >= 24 {
        "\{be32(png, 16)}x\{be32(png, 20)}"
      } else {
        "-"
      }
      println(
        "WINDOW_CAPTURE at=\{cx},\{cy} bytes=\{png.length()} png=\{dims}（0 = 没命中 / 平台缺席）",
      )
      match @env.get_env_var("MOON_SHOT_WINCAP_OUT") {
        Some(path) =>
          if png.length() > 0 {
            @moonui.Fs::write_bytes_atomic(path, png) catch {
              _ => println("WINDOW_CAPTURE 写盘失败：\{path}")
            }
            println("WINDOW_CAPTURE 落盘：\{path}")
          }
        None => ()
      }
    }
    return
  }
  // 整块屏（含菜单栏与 Dock / 任务栏），不是工作区（`T432`）：抓屏要连它们
  // 一起抓。用 `screen_work_area` 会两边各裁一条，存出来的图缺菜单栏和 Dock
  // ——用户人工体验时报的就是这个。
  //
  // 多显示器（`T440`）：光标在哪块屏就盖哪块。**不拼跨屏大图**——几块屏缩放
  // 不同时（Retina 2x + 1x）"全局物理像素"这个坐标系不存在（见 `T440` 段注：
  // 副屏像素区间会和主屏重叠），一块窗口也只能有一个 backing scale。单屏覆盖
  // 是坐标口径下唯一能逐像素正确的选择；枚举缺席（Linux Wayland）时退回原
  // "主屏 + screen_capture"路径。
  let displays = @native-common.native_display_list()
  let cursor_global = @native-common.native_mouse_global()
  // 取证 / 显式选屏：`MOON_SHOT_DISPLAY=<下标>` 直接指定覆盖哪块屏（下标按
  // `MOON_SHOT_DISPLAY_LIST` 打印的顺序）。给"第二块屏这条路"一条可复现的
  // 真机入口——正常启动的光标在谁那儿就截谁，没法用脚本摆到副屏上去。
  let picked = match @env.get_env_var("MOON_SHOT_DISPLAY") {
    Some(v) => {
      let idx = (@string.from_str(v[:]) : Int32) catch { _ => -1 }
      if idx >= 0 && idx < displays.length() {
        Some(idx)
      } else {
        println(
          "MOON_SHOT_DISPLAY=\{v} 越界（共 \{displays.length()} 块），按光标选",
        )
        pick_display(displays, cursor_global)
      }
    }
    None => pick_display(displays, cursor_global)
  }
  // 覆盖窗是**无边框**的（`T435`），整块屏都是它的：窗口与底图都按整屏走，
  // 内容坐标 == 屏幕坐标（`off` 恒 0）。这条是 `T432` 那半边账的收尾——带
  // 标题栏的窗会被 AppKit 夹进可见区：本机请求整屏高 2880 只给到 2654，客户区
  // 更只剩 2598（还要减标题栏），菜单栏与 Dock 那两条永远盖不住。
  //
  // 摆位按**显示器全局逻辑坐标**（主屏物理顶边为原点、y 向下）：所选屏的
  // `(d.x, d.y)` 就是它自己的左上角，铺到该点即整屏覆盖；`set_position` /
  // `window_position` 在 `T440` 已统一成这套刻度（`moonui_native_apply_origin`
  // 用主屏 frame 顶边换算），与 `display_list` 同源。
  let (off_x, off_y) = @native-common.native_screen_work_area_origin()
  let dpi = @native-common.native_system_dpi().to_double()
  // 窗口列表的缩放口径（`T492`）：`native_window_list` 报的是物理像素，打包
  // 用的是**主屏的分数缩放**（Linux KWin 侧 1.25）。`native_system_dpi` 在
  // Wayland 分数缩放下走整数 API（1.25 取整成 2），拿它当 `sys_scale` 会让
  // `relocate_window_list` 把每个候选窗按 1.25/2 缩成 62.5%，命中测试也只在
  // 窗口左上 62.5% 生效。这里优先取 `display_list` 里主屏的 `scale_pm`
  // （与窗口列表打包、抓屏同一口径），枚举缺席时才退回 DPI。
  let mut main_scale = 0.0
  for d in displays {
    if d.is_main != 0 && d.scale_pm > 0 {
      main_scale = d.scale_pm.to_double() / 1000.0
    }
  }
  if main_scale <= 0.0 && displays.length() > 0 && displays[0].scale_pm > 0 {
    main_scale = displays[0].scale_pm.to_double() / 1000.0
  }
  let sys_scale = if main_scale > 0.0 {
    main_scale
  } else if dpi < 96.0 {
    1.0
  } else {
    dpi / 96.0
  }
  let mut scale = sys_scale
  let mut pw = 0
  let mut ph = 0
  let mut disp_x = -off_x.to_double() / sys_scale
  let mut disp_y = -off_y.to_double() / sys_scale
  let mut display_index = -1
  match picked {
    Some(i) => {
      let d = displays[i]
      // scale_pm 异常（0/负）时不拿它做除数：退回系统 DPI，抓屏尺寸也按它算。
      scale = if d.scale_pm > 0 {
        d.scale_pm.to_double() / 1000.0
      } else {
        sys_scale
      }
      pw = display_px_wide(d)
      ph = display_px_high(d)
      disp_x = d.x.to_double()
      disp_y = d.y.to_double()
      display_index = i
    }
    None => {
      let (sw, sh) = @native-common.native_screen_bounds()
      pw = sw
      ph = sh
    }
  }
  let mut pw = maxi(1, pw)
  let mut ph = maxi(1, ph)
  // 可换：跟随光标切屏（`T440` 补）会把整块覆盖窗迁到另一块屏，逻辑尺寸
  // 与物理尺寸一起换（见后面的 `switch_display_to`）。
  let mut lw = pw.to_double() / scale
  let mut lh = ph.to_double() / scale
  // 一张图两个身份：显示底图与"没选框时原样落盘"的整屏图现在是同一块像素
  // （窗口盖住的就是整屏）。`png_full` 留名是给落盘那条分支一个明确的读数。
  let mut png = if display_index >= 0 {
    @native-common.native_screen_capture_display(display_index, 0, 0, pw, ph)
  } else {
    @native-common.native_screen_capture(0, 0, pw, ph)
  }
  let mut png_full = png
  // 取证开关：`MOON_SHOT_DISPLAY_LIST=1` 打印显示器枚举结果与选中的屏再退出，
  // 不开窗。给"枚举 + 选屏"这条新链留一条可脚本化的真机读数。
  if @env.get_env_var("MOON_SHOT_DISPLAY_LIST") is Some(_) {
    println("DISPLAYS \{displays.length()} 块：")
    for d in displays {
      println(
        "  rect=\{d.x},\{d.y} \{d.w}x\{d.h} 点 scale=\{d.scale_pm}px1000 main=\{d.is_main}",
      )
    }
    match cursor_global {
      Some((cx, cy)) => println("CURSOR global=(\{cx},\{cy})")
      None => println("CURSOR global=unknown（本平台读不到）")
    }
    match picked {
      Some(i) =>
        println("PICKED index=\{i} capture=\{pw}x\{ph}px scale=\{scale}")
      None => println("PICKED none（退回归主屏路径）")
    }
    return
  }
  // 取证开关（`T499`）：`MOON_SHOT_DEMO_SCALED=<png 路径>` 走一次录屏用的
  // `display_scaled` 抓屏（半尺寸、`which=0`），落盘再退出。KWin 上这条链走
  // CaptureScreen + 本地裁剪，不用开窗 / 进录屏就能核对尺寸与内容。
  if @env.get_env_var("MOON_SHOT_DEMO_SCALED") is Some(path) {
    let sw = if pw > 1 { pw / 2 } else { pw }
    let sh = if ph > 1 { ph / 2 } else { ph }
    let idx = if display_index >= 0 { display_index } else { 0 }
    let png2 = @native-common.native_screen_capture_display_scaled(
      idx,
      0,
      0,
      pw,
      ph,
      sw,
      sh,
      exclude=None,
    )
    println("SCALED bytes=\{png2.length()} out=\{sw}x\{sh}")
    if png2.length() > 0 {
      @moonui.Fs::write_bytes_atomic(path, png2) catch {
        _ => println("SCALED 写盘失败：\{path}")
      }
      println("SCALED 落盘：\{path}")
    }
    return
  }
  // 取证开关：`MOON_SHOT_FORCE_NO_CAPTURE=1` 把抓到的图丢掉，走"没有底图"那条
  // 分支。本机有屏幕录制授权，真跑不出失败态；不做成可复现的，改完这段提示就
  // 只能靠别人在别的机器上截一张图来验。
  if @env.get_env_var("MOON_SHOT_FORCE_NO_CAPTURE") is Some(_) {
    png = b""
    png_full = b""
  }
  // 取证开关：`MOON_SHOT_DEMO_BG=<png 路径>` 拿磁盘上一张 PNG 当底图，不抓屏。
  // 锁屏 / 没授权时抓不到屏，但"悬停预填选区、暗化、手柄"这段绘制照样要核对；
  // 给一张现成的图就能在离屏快照里看到覆盖层落在图上的位置，也能配合
  // `MOON_SHOT_AUTOSAVE_MS` 验"按命中矩形烧入落盘"的整条链路。
  match @env.get_env_var("MOON_SHOT_DEMO_BG") {
    Some(path) =>
      match @moonui.Fs::read_bytes(path) {
        Some(b) =>
          if b.length() > 0 {
            png = b
            png_full = b
          }
        None => println("DEMO_BG 读不到：\{path}")
      }
    None => ()
  }
  // 全屏快照缓存（`T440` 补 ③，对齐 Snow Shot）：进截图层 / 热键重抓时把
  // **所有**屏幕各抓一帧存这里，之后跨屏只是换缓存里的图 + 挪窗，不再为每次
  // 跨屏付一次同步抓屏（实测 200–400ms）。下标与 `displays` 一致；空 = 这块
  // 屏没抓到，切过去时退回按需抓（与之前行为一致）。
  let caps : Array[Bytes] = Array::make(displays.length(), b"")
  if display_index >= 0 && png.length() > 0 {
    caps[display_index] = png
  }
  // 取证开关（`T444`）：`MOON_SHOT_DEMO_SCROLL=<帧数>` 把这张底图切成互相
  // 重叠的切片，再当"滚动抓到的连续帧"喂给拼接链，打印落点/总高/像素差，
  // 不开窗。值通常是 4；`MOON_SHOT_SCROLL_OUT=<png>` 把拼出来的长图落盘。
  //
  // 为什么切自己而不是等外部喂帧：本机没有"驱动别的应用滚动"的 ABI（见
  // `scroll.mbt` 文件头注）。切片来源是真抓屏图，验的是同一套签名/匹配/贴图
  // 代码在真像素上的正确性——只有"帧从滚动中来"这一半不在这条判据里。
  match @env.get_env_var("MOON_SHOT_DEMO_SCROLL") {
    Some(v) => {
      let n = ((@string.from_str(v[:]) : Int32) catch { _ => 4 }).to_int()
      if png.length() < 24 {
        println("SCROLL 没底图，跳过（读屏授权 / 锁屏）")
      } else {
        let (plan, out, diff) = scroll_selftest(png, n, scroll_cols())
        let mut offs = ""
        for o in plan.offsets {
          if offs.length() > 0 {
            offs = offs + ","
          }
          offs = offs + o.to_string()
        }
        println(
          "SCROLL frames=\{plan.offsets.length()} offsets=[\{offs}] total_h=\{plan.total_h} matched=\{plan.matched} appended=\{plan.appended} dups=\{plan.dups} truncated=\{plan.truncated} out=\{png_w(out)}x\{png_h(out)} diff=\{diff.mismatched}/\{diff.compared}",
        )
        match @env.get_env_var("MOON_SHOT_SCROLL_OUT") {
          Some(path) =>
            if out.length() > 0 {
              @moonui.Fs::write_bytes_atomic(path, out) catch {
                _ => println("SCROLL 写盘失败：\{path}")
              }
              println("SCROLL 落盘：\{path}")
            }
          None => ()
        }
      }
      return
    }
    None => ()
  }
  // 取证开关（`T464`）：`MOON_SHOT_JPEG_OUT=<path>` 把一张合成 RGBA 编成
  // JPEG 落盘（不开窗）。内容故意三段：均匀块（EOB 满打满算）、竖条纹
  // （高频 AC）、伪噪声（随机游程）——ffmpeg 解码取证走这份文件。
  match @env.get_env_var("MOON_SHOT_JPEG_OUT") {
    Some(path) => {
      let w = 256
      let h = 256
      let rgba = jpeg_probe_rgba(w, h, 0)
      let jpg = jpeg_encode_rgba(w, h, Bytes::from_array(rgba))
      if jpg.length() > 0 {
        @moonui.Fs::write_bytes_atomic(path, jpg) catch {
          _ => println("JPEG 写盘失败：\{path}")
        }
        println(
          "JPEG frames=1 size=\{w}x\{h} bytes=\{jpg.length()} path=\{path}",
        )
      } else {
        println("JPEG 编码失败")
      }
    }
    None => ()
  }
  // 取证开关（`T464`）：`MOON_SHOT_MP4_OUT=<path>` 把 8 帧合成图编码成 MP4
  // （MJPEG）落盘，不开窗。外部取证：ffmpeg 全帧解码零错误 + AVFoundation
  // （访达缩略图 / 空格预览同一套）能出图——后者是容器字段的严格性判官。
  match @env.get_env_var("MOON_SHOT_MP4_OUT") {
    Some(path) => {
      let w = 256
      let h = 256
      let frames : Array[Bytes] = []
      let mut f = 0
      while f < 8 {
        let rgba = jpeg_probe_rgba(w, h, f * 6)
        frames.push(jpeg_encode_rgba(w, h, Bytes::from_array(rgba)))
        f = f + 1
      }
      let mp4 = mp4_encode_mjpeg(w, h, frames, Array::make(8, 250))
      if mp4.length() > 0 {
        @moonui.Fs::write_bytes_atomic(path, mp4) catch {
          _ => println("MP4 写盘失败：\{path}")
        }
        println(
          "MP4 frames=\{frames.length()} size=\{w}x\{h} bytes=\{mp4.length()} path=\{path}",
        )
      } else {
        println("MP4 编码失败")
      }
    }
    None => ()
  }
  // 取证开关（`T464` H.264）：`MOON_SHOT_MP4_H264_OUT=<path>` 用 VideoToolbox
  // 编 32 帧 256×256 再装成 `avc1` 轨落盘，不开窗。macOS 之外只打印"没有"。
  // 外部取证：ffmpeg 全帧解码零错误 + AVFoundation / qlmanage 能出图。
  match @env.get_env_var("MOON_SHOT_MP4_H264_OUT") {
    Some(path) => {
      let w = 256
      let h = 256
      let sess = @native-common.native_vt_create(w, h, 30, 1200000)
      if sess != 0 {
        let samples : Array[Bytes] = []
        let keys : Array[Bool] = []
        let t0 = @native-common.native_time_ms()
        let mut f = 0
        while f < 32 {
          let rgba = jpeg_probe_rgba(w, h, f * 3)
          let pkt = @native-common.native_vt_encode(
            sess,
            Bytes::from_array(rgba),
            f * 33,
          )
          if pkt.length() > 0 {
            samples.push(pkt)
            keys.push(@native-common.native_vt_last_key(sess) != 0)
          }
          f = f + 1
        }
        let enc_ms = @native-common.native_time_ms() - t0
        let avcc = @native-common.native_vt_avcc(sess)
        @native-common.native_vt_destroy(sess)
        let n = samples.length()
        let mp4 = mp4_encode_h264(w, h, samples, Array::make(n, 33), avcc, keys)
        if mp4.length() > 0 {
          @moonui.Fs::write_bytes_atomic(path, mp4) catch {
            _ => println("MP4(H264) 写盘失败：\{path}")
          }
          println(
            "MP4(H264) frames=\{n} size=\{w}x\{h} bytes=\{mp4.length()} avcc=\{avcc.length()} enc_ms=\{enc_ms} path=\{path}",
          )
        } else {
          println("MP4(H264) 编码失败")
        }
      } else {
        println("MP4(H264) 平台没有 VideoToolbox 编码器")
      }
    }
    None => ()
  }
  // 取证开关（`T445`）：`MOON_SHOT_GIF_OUT=<path>` 把这 1..N 帧（同一张底图
  // 按不同亮度做 8 级渐变，模拟"画面在动"）编码成 GIF 落盘，不开窗。
  // `MOON_SHOT_GIF_FRAMES` 帧数（默认 6）、`MOON_SHOT_GIF_DELAY` 每帧百分之一秒
  // （默认 10）。
  //
  // 为什么帧是合成而不是真录屏：帧捕获那半边是现成的 `native_screen_capture*`，
  // 缺的只有"按节拍连续抓 + 编码"——本开关验编码；真录屏需要新 ABI 起停与帧
  // 节拍回调，单列欠账（见 TODO 的「录屏帧捕获」）。
  match @env.get_env_var("MOON_SHOT_GIF_OUT") {
    Some(path) => {
      if png.length() < 24 {
        println("GIF 没底图，跳过（读屏授权 / 锁屏）")
      } else {
        let n = match @env.get_env_var("MOON_SHOT_GIF_FRAMES") {
          Some(v) =>
            ((@string.from_str(v[:]) : Int32) catch { _ => 6 }).to_int()
          None => 6
        }
        let delay = match @env.get_env_var("MOON_SHOT_GIF_DELAY") {
          Some(v) =>
            ((@string.from_str(v[:]) : Int32) catch { _ => 10 }).to_int()
          None => 10
        }
        let w = png_w(png)
        let h = png_h(png)
        let base = gif_frame_rgba(png)
        let frames : Array[Bytes] = []
        if base.length() == w.to_int() * h.to_int() * 4 {
          let mut f = 0
          while f < n {
            // 每帧整体加减一档亮度（-24..+24），肉眼可见且不改变结构。
            let shift = (f - n / 2) * 8
            let px : Array[Byte] = []
            let mut i = 0
            let total = w.to_int() * h.to_int()
            while i < total {
              let o = i * 4
              let mut k = 0
              while k < 3 {
                let mut v = base[o + k].to_int() + shift
                if v < 0 {
                  v = 0
                }
                if v > 255 {
                  v = 255
                }
                px.push(v.to_byte())
                k = k + 1
              }
              px.push(base[o + 3])
              i = i + 1
            }
            frames.push(Bytes::from_array(px))
            f = f + 1
          }
        }
        let gif = if frames.length() > 0 {
          gif_encode(w.to_int(), h.to_int(), frames, delay)
        } else {
          b""
        }
        println(
          "GIF frames=\{gif_frame_count(gif)} want=\{frames.length()} size=\{w}x\{h} bytes=\{gif.length()} delay=\{delay}cs",
        )
        if gif.length() > 0 {
          @moonui.Fs::write_bytes_atomic(path, gif) catch {
            _ => println("GIF 写盘失败：\{path}")
          }
          println("GIF 落盘：\{path}")
          // 同一条链的下一步：同一批帧再封一份 APNG（`T445`）。GIF 是 3-3-2
          // 调色板（有损），APNG 直接把每帧的原 PNG 装进去（无损）——两个文件
          // 放一起，肉眼就能看出量化损失在哪。
          let pngs : Array[Bytes] = []
          for fr in frames {
            let one = apng_rgba_png(w.to_int(), h.to_int(), fr)
            if one.length() == 0 {
              break
            }
            pngs.push(one)
          }
          let apng = apng_encode(pngs, 0)
          if apng.length() > 0 {
            let ap_name = "\{path}.png"
            @moonui.Fs::write_bytes_atomic(ap_name, apng) catch {
              _ => println("APNG 写盘失败：\{ap_name}")
            }
            println(
              "APNG frames=\{apng_frame_count(apng)} want=\{pngs.length()} size=\{w}x\{h} bytes=\{apng.length()}",
            )
            println("APNG 落盘：\{ap_name}")
          } else {
            println("APNG 跳过（canvas 导 PNG 失败或帧不合格）")
          }
        }
      }
      return
    }
    None => ()
  }
  // 图片分割 / 拼合（`T446`）：`MOON_SHOT_SPLIT_OUT=<目录前缀>` 把这张图按
  // `MOON_SHOT_SPLIT_N`（默认 3）段切开落盘，再原样拼回去写成 `<前缀>-join.png`
  // 并打印回环差——一条命令同时验"切得对"和"拼得回"。
  let split_out = @env.get_env_var("MOON_SHOT_SPLIT_OUT")
  if png.length() >= 24 {
    match split_out {
      Some(prefix) => {
        let n = match @env.get_env_var("MOON_SHOT_SPLIT_N") {
          Some(v) =>
            ((@string.from_str(v[:]) : Int32) catch { _ => 3 }).to_int()
          None => 3
        }
        let parts = split_png(png, n)
        let mut heights = ""
        for p in parts {
          heights = heights + "\{png_h(p)},"
        }
        let back = if parts.length() > 0 { join_pngs(parts) } else { b"" }
        let diff = if back.length() > 0 {
          png_diff(back, png, 3)
        } else {
          PngDiff::{ mismatched: -1, compared: 0, }
        }
        println(
          "SPLIT parts=\{parts.length()} want=\{n} heights=[\{heights}] src=\{png_w(png)}x\{png_h(png)} joined=\{png_w(back)}x\{png_h(back)} diff=\{diff.mismatched}/\{diff.compared}",
        )
        let mut i = 0
        while i < parts.length() {
          let path = "\{prefix}-\{i + 1}.png"
          @moonui.Fs::write_bytes_atomic(path, parts[i]) catch {
            _ => println("SPLIT 写盘失败：\{path}")
          }
          println("SPLIT 落盘：\{path}")
          i = i + 1
        }
        if back.length() > 0 {
          let path = "\{prefix}-join.png"
          @moonui.Fs::write_bytes_atomic(path, back) catch {
            _ => println("SPLIT 合并落盘失败：\{path}")
          }
          println("SPLIT 合并落盘：\{path}")
        }
        return
      }
      None => ()
    }
  }
  if png.length() == 0 {
    // 终端里也说一句：窗口那一大片灰对不上号时，先看这里。
    println(
      "抓屏失败（授权 / 区域无效）。macOS 的屏幕录制授权记在「启动它的那个 App」上：从终端跑就勾终端，改完要完全退出该 App 再重开。",
    )
  }
  // 演示 / 取证：`MOON_SHOT_DEMO_CURSOR=x,y` 把光标位置钉住，方便截图看
  // 放大镜与取色读数（本机注入不了鼠标事件）。
  let demo_cursor = match @env.get_env_var("MOON_SHOT_DEMO_CURSOR") {
    Some(v) => parse_point(v)
    None => None
  }
  // 设置（`T442`）：启动读一次，颜色/线宽/主题/保存目录全部从这里来。退出时
  // 不再回写——面板里每改一项当场写一次（见 `persist_settings`），这样设置
  // 一致地"改了就算数"，也不会把启动后没动过的默认值覆盖用户手改的文件。
  let settings = load_settings()
  // 抓屏是否带鼠标指针（`T491`）：启动先按"截图口径"设一次，截屏 / 保存前的
  // 抓屏都吃这一档；起录时再按"录屏口径"切，停录切回来。
  let _ = @native-common.native_screen_capture_cursor(settings.shot_cursor)
  // 启动页（`T469`）：取证/脚本链默认进截图层（那些无人值守的探针不用先点
  // 一下「开始截图」），正常启动进主设置页。`MOON_SHOT_START` 显式覆盖。
  let probe = @env.get_env_var("MOON_SHOT_AUTOSAVE_MS") is Some(_) ||
    @env.get_env_var("MOON_SHOT_SMOKE_MS") is Some(_) ||
    @env.get_env_var("MOON_SHOT_SNAP_DIR") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_PIN") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_PINMGR") is Some(_) ||
    @env.get_env_var("MOON_SHOT_HOTKEY_PROBE") is Some(_) ||
    @env.get_env_var("MOON_SHOT_TRAY_CLICK") is Some(_) ||
    @env.get_env_var("MOON_SHOT_RECORD_OUT") is Some(_) ||
    @env.get_env_var("MOON_SHOT_JPEG_OUT") is Some(_) ||
    @env.get_env_var("MOON_SHOT_MP4_OUT") is Some(_) ||
    @env.get_env_var("MOON_SHOT_MP4_H264_OUT") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_OPEN") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_REGION") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_CURSOR") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_BG") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_TOOL") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_TEXT") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_SPLIT") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_SETTINGS") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_SETTINGS_CLICK") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_RECENT_CLICK") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_COPY_COLOR") is Some(_) ||
    @env.get_env_var("MOON_SHOT_TRAY_SAVE_MS") is Some(_) ||
    @env.get_env_var("MOON_SHOT_FORCE_NO_CAPTURE") is Some(_)
  let mode0 = start_mode(probe, @env.get_env_var("MOON_SHOT_START"))
  // 快捷键（`T465`）：默认表 + 设置文件覆盖。`MOON_SHOT_DEMO_KEYMAP` 是给
  // 本机注入不了按键时的验收入口：格式 `动作=chord;动作=chord`，启动打印
  // 解析条数、被忽略条数与冲突（真按仍要辅助功能授权）。
  let (keymap_cfg, key_ignored) = KeyMap::default().apply_overrides(
    settings.keys,
  )
  let mut keymap0 = keymap_cfg
  match @env.get_env_var("MOON_SHOT_DEMO_KEYMAP") {
    Some(v) => {
      let ov : Array[(String, String)] = []
      for part in v.split(";") {
        let line = part.trim().to_owned()
        if line.length() > 0 {
          let eq = line.split("=").collect()
          if eq.length() >= 2 {
            let id = eq[0].trim().to_owned()
            let mut val = eq[1].trim().to_owned()
            let mut vi = 2
            while vi < eq.length() {
              val = val + "=" + eq[vi].trim().to_owned()
              vi = vi + 1
            }
            ov.push((id, val))
          }
        }
      }
      let (km2, key_ignored2) = keymap0.apply_overrides(ov)
      keymap0 = km2
      let cs = keymap0.conflicts()
      let mut ctext = ""
      for (c, names) in cs {
        if ctext.length() > 0 {
          ctext = ctext + ","
        }
        ctext = ctext + c + ":" + names
      }
      println(
        "KEYMAP actions=\{all_actions().length()} overrides=\{ov.length()} ignored=\{key_ignored + key_ignored2} conflicts=[\{ctext}]",
      )
    }
    None => ()
  }
  let shot = Shot::{
    mode: mode0,
    rect: Rect::new(0.0, 0.0, 0.0, 0.0),
    anim: None,
    // 初始为空：这时两只窗还没建，枚举出来的列表进图层时立刻会被重查覆盖
    // （见 `refresh_windows`）。取证开关 `MOON_SHOT_DEMO_HOVER` 需要启动即有的
    // 列表，它在建窗之后自己查一次。
    windows: [],
    style_color: clamp_i32(settings.color, 0, style_colors().length() - 1),
    style_width: clamp_i32(settings.width, 0, style_widths().length() - 1),
    style_font: text_font_default(),
    style_align: 0,
    style_bold: false,
    style_italic: false,
    settings_open: false,
    theme: settings.theme,
    recent: load_recent(),
    recent_open: false,
    split: SplitSession::new(),
    drag: Drag::Idle,
    has_region: false,
    saved: false,
    tool: Tool::Select,
    hist: History::new(),
    pending: None,
    pen_pts: [],
    cursor: demo_cursor,
    img: decode_png(png),
    iw: if png.length() >= 24 {
      be32(png, 16)
    } else {
      0
    },
    ih: if png.length() >= 24 {
      be32(png, 20)
    } else {
      0
    },
    scale,
    image: png,
    full: png_full,
    from_capture: true,
    off_x: 0,
    off_y: 0,
    baked: false,
    edit: None,
    bubble: None,
    sel: [],
    sel_bases: [],
    sel_preview: Rect::new(0.0, 0.0, 0.0, 0.0),
    auto: false,
    hover_ms: 0,
    winref_ms: 0,
    status: if png.length() == 0 {
      "抓屏失败：检查屏幕录制授权"
    } else {
      ""
    },
    pinmgr_open: false,
    pin_rows: [],
    rec: None,
    rec_format: settings.rec_format,
    hotkey: settings.hotkey,
    hk_typing: false,
    keymap: keymap0,
    keys_open: false,
    key_capture: None,
    key_msg: "",
    wm: settings.wm,
    wm_open: false,
    wm_typing: false,
    fonts_open: false,
    font_page: 0,
    font_list: @native-common.font_families(),
  }
  // 底图：原生 Image 控件（平台解码/方向，Retina 由控件自己处理）。
  let bg = @moonui.Widget::image(b)
  if png.length() > 0 {
    bg.set_image_bytes(png) catch {
      _ => ()
    }
  }
  bg.set_expand(true) catch {
    _ => ()
  }
  let face = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(lw, lh),
    fn(dl, env) { paint(dl, env, shot) },
    focusable=true,
  )
  face.set_expand(true) catch {
    _ => ()
  }
  // 放大镜小面（`T467` ③）：画在根面之上、**鼠标穿透**——只看不抓，指针
  // 事件仍归根面（框选/平移/悬停一行不用改）。鼠标每移一步只重画这一小块，
  // 不再整屏重画；跟随延迟主要就出在"每移一步重画整张全屏面"上。
  //
  // 初始尺寸按当前底图量一次；`loupe_bolt` 每次摆位时按同一把尺重设，
  // 所以后换底图（`load_image`）不会让条宽停在旧图的色值上。
  let loupe = @moonui.Widget::custom(
    b,
    loupe_face_size(shot, fn(t, s, bold) {
      @moonui.Backend::measure_text(b, t, s, bold) catch {
        _ => (0.0, 0.0)
      }
    }),
    fn(dl, env) {
      match (shot.img, shot.cursor) {
        (Some(img), Some((cx, cy))) => draw_loupe(dl, env, shot, img, cx, cy)
        _ => ()
      }
    },
    focusable=false,
  )
  loupe.set_mouse_transparent(true) catch {
    _ => ()
  }
  loupe.set_visible(false) catch {
    _ => ()
  }
  // 「对已有图再裁」（`T432` 阶段 3）：把一份 PNG 整份换成底图。
  //
  // 为什么不做"在已烧好的图上再裁一刀"的独立模式：底图在绘制、取色、烧入三条
  // 路上是同一个 `Shot` 字段，换掉 `image` / `img` 这几项之后，往下走的选区、
  // 手柄、标注、导出**一行都不用变**——"再裁一次"就是再走一次正常的出图，
  // 不存在第二套像素账。尺寸（`iw/ih`）也跟着换：绘制与取色都以它为口径。
  let load_image = fn(bytes : Bytes) -> Unit raise @moonui.UiError {
    let w = if bytes.length() >= 24 { be32(bytes, 16) } else { 0 }
    let h = if bytes.length() >= 24 { be32(bytes, 20) } else { 0 }
    shot.image = bytes
    shot.full = bytes
    shot.from_capture = false
    shot.img = decode_png(bytes)
    shot.iw = w
    shot.ih = h
    // 换算口径必须跟着图走：Image 控件按 `Contain`（mac 默认档）等比铺满
    // 视口，所以"逻辑点 → 图像素"是 `iw/lw`（竖向同理，两者相等才不乱）。
    // 沿用抓屏那个 `scale` 会让取色/烧入按屏幕倍率去量一张 1024 宽的图，
    // 读出来的位置整块偏出画面（第一次真跑就是这样：落盘 2048×1152）。
    if w > 0 && h > 0 {
      shot.scale = fit_scale(w, lw)
    }
    shot.has_region = false
    shot.auto = false
    shot.anim = None
    // 没有 `History::clear`，也不新加一个只给这里用的方法：撤销栈与这里
    // 无关，空历史就是"还没画"。把 `undone` 清掉，`done` 本身是空数组即可。
    shot.hist = History::new()
    shot.pending = None
    shot.pen_pts = []
    shot.edit = None
    bg.set_image_bytes(bytes) catch {
      _ => ()
    }
    face.repaint()
  }
  // 无人值守换底图：`MOON_SHOT_DEMO_OPEN=<png 路径>` 启动就按 `⌘O` 那条路换
  // 底图（走同一个 `load_image`，不绕过面板逻辑之外另写一份），并打印尺寸。
  // 取不了面板（无人值守）时这条就是「对已有图再裁」的可复现入口。
  match @env.get_env_var("MOON_SHOT_DEMO_OPEN") {
    Some(path) =>
      match @moonui.Fs::read_bytes(path) {
        Some(bytes) =>
          if is_png(bytes) {
            load_image(bytes)
            shot.status = "已换底图：\{path}"
            println(
              "loaded(png) \{bytes.length()}B \{shot.iw}x\{shot.ih} -> \{path}",
            )
          } else {
            println("DEMO_OPEN 不是 PNG（只认 PNG 底图）：\{path}")
          }
        None => println("DEMO_OPEN 读不到：\{path}")
      }
    None => ()
  }
  // Dock 形态（`T469` 补修⑨）：不再由 init 前定死。主设置窗可见 → 图标在；
  // 关窗收托盘 → 摘（见下面 `Close` 订阅）；托盘「设置」/截图页返回 → 补回
  // （见 `exit_capture`）。
  // 两窗（`T470`）：主设置窗 + 截图覆盖窗，跟 Snow Shot 同形。之前是"一个窗
  // 两页"（`T469`），切页把同一只窗改成整屏——于是截图时主界面必然消失，用户
  // 也没法把它拍进去（Snow Shot 的快捷键截图能拍到主界面）。
  //
  // 分工：`win_main` 是普通窗（标题栏 / 可拖 / 可缩放），常驻；`win_shot` 是
  // 无边框整屏覆盖窗，只在截图层出现。抓屏只排除覆盖窗（`T470` 新 ABI），
  // 主设置窗与贴图窗都留在画面里。
  let main_w = clampf(lw - 200.0, 360.0, 460.0)
  let main_h = clampf(lh - 200.0, 420.0, 560.0)
  let win_main = app.create_window(
    "Moon Shot",
    @moonui.LogicalSize(main_w, main_h),
  )
  win_main.set_title("Moon Shot")
  win_main.center() catch {
    _ => ()
  }
  // 覆盖窗：**先**换无边框，再摆尺寸与位置——换风格之前，任何"整屏"请求都会
  // 被 AppKit 压回工作区（见上面那段注）。无边框窗默认接不住键盘，mac 侧
  // `set_frameless` 顺带放开 `canBecomeKeyWindow`（Enter 保存 / Esc 退出 /
  // 文字工具的输入法都靠它）。
  //
  // 用户拖不动档（`T437`）：系统手势（15+ 平铺 / ⌃⌘ 随处拖）抓得住满屏无边框
  // 窗，实测能把覆盖窗整只拖走拖小。isMovable=NO 时程序化 set_position 不受影响。
  let win_shot = app.create_window(
    "Moon Shot Capture",
    @moonui.LogicalSize(lw, lh),
  )
  win_shot.set_title("Moon Shot Capture")
  @native-common.native_window_set_frameless(win_shot.handle(), true) catch {
    _ => ()
  }
  @native-common.native_window_set_movable(win_shot.handle(), false) catch {
    _ => ()
  }
  win_shot.set_size(@moonui.LogicalSize(lw, lh))
  // 整屏覆盖：`(disp_x, disp_y)` 就是所选屏在**全局刻度**（主屏物理顶边为
  // 原点、y 向下，`display_list` 同一套）里的左上角——`set_position` /
  // `window_position` 在 `T440` 已统一成这套量尺（`apply_origin` 用主屏 frame
  // 顶边换算），铺到该点就是整屏。旧口径的 `-off_y`（从可见区上边量）在这套
  // 空间里等于把窗口顶出屏幕，AppKit 会夹回顶边、读回 0。
  //
  // 枚举缺席（Linux Wayland）时走老路径：`off_x/off_y` 是主屏工作区相对主屏
  // 左上角的偏移（菜单栏 + 左侧 Dock），取负即工作区左上角在全局里的位置。
  let cover_x = if display_index >= 0 {
    disp_x
  } else {
    -off_x.to_double() / sys_scale
  }
  let cover_y = if display_index >= 0 {
    disp_y
  } else {
    -off_y.to_double() / sys_scale
  }
  win_shot.set_position(@moonui.LogicalPoint(cover_x, cover_y))
  // 屏保级：压住主设置窗与普通窗口
  // （Linux Wayland 缺席，compositor 决定层级）。
  @native-common.native_window_set_level(win_shot.handle(), 2) catch {
    _ => ()
  }
  // Linux Wayland（平台号 0 = Unknown）：摆位归 compositor，普通窗（哪怕无边
  // 框）会被 KWin 摆进工作区、压不到顶栏——覆盖窗整体被顶栏挤下来一截，抓出的
  // 图里桌面顶栏和真顶栏叠成"双顶栏"。fullscreen surface 是协议下唯一能盖住
  // 整块输出（含 panel）的口子；尺寸本来就 == 整屏，语义不变。mac（1）/ Win（2）
  // 的摆位契约不变，不动。
  if @native-common.native_host_platform() == 0 {
    @native-common.native_window_set_fullscreen(win_shot.handle(), true) catch {
      _ => ()
    }
  }
  let root = @moonui.Widget::stack(b, [bg, face, loupe])
  root.set_expand(true) catch {
    _ => ()
  }
  win_shot.set_content(root)
  // 其余屏幕的压暗遮罩（`T440` 补 ④）：「开始截图」时应该一眼看到**所有**
  // 屏幕都进了截图态，而不是只有光标那块变暗。做法是一屏一只无边框透明窗，
  // 整块铺 `0x0B0D12 alpha=110`（与截图页"还没框选"时的整屏压暗同一档），
  // 层级 1（浮动）压在覆盖窗（层级 2）**下面**——切屏时不用挪/显隐遮罩，
  // 覆盖窗落到哪块，哪块的遮罩就被不透明的底图盖住。只在截图层显示；录制
  // 时藏起来（否则录进去的画面是暗的）；`snapshot_all` 抓屏前也会先藏、
  // 抓完再亮，免得把自家遮罩拍进缓存图。透明窗建不出来的平台（部分
  // Windows / Linux）退化成之前的行为：不铺遮罩。层级 1 还有个副作用是
  // `native_window_list_excluding_window` 只收 layer 0 的窗，遮罩不会被
  // 悬停框选当成"光标下的窗口"。
  let masks : Array[@moonui.Window[@native-common.NativeBackend]?] = Array::make(
    displays.length(),
    None,
  )
  let mut masks_on = false
  // 只 mac 铺：Windows / Linux 的窗口枚举没有"按层级过滤"这一档，铺满整屏的
  // 遮罩窗会被悬停框选当成"光标下的窗口"；那两端保持之前的行为（只有覆盖窗）。
  if @native-common.native_host_platform() == 1 {
    let mut i = 0
    while i < displays.length() {
      let d = displays[i]
      let mw = maxf(1.0, d.w.to_double())
      let mh = maxf(1.0, d.h.to_double())
      let w = app.create_window("Moon Shot Mask", @moonui.LogicalSize(mw, mh))
      let transparent = @native-common.native_window_set_transparent(
        w.handle(),
        true,
      ) catch {
        _ => false
      }
      if transparent {
        @native-common.native_window_set_frameless(w.handle(), true) catch {
          _ => ()
        }
        @native-common.native_window_set_movable(w.handle(), false) catch {
          _ => ()
        }
        @native-common.native_window_set_level(w.handle(), 1) catch {
          _ => ()
        }
        w.set_drag_band(0.0) catch {
          _ => ()
        }
        w.set_size(@moonui.LogicalSize(mw, mh))
        w.set_position(@moonui.LogicalPoint(d.x.to_double(), d.y.to_double()))
        let mask_face = @moonui.Widget::custom(b, @moonui.LogicalSize(mw, mh), fn(
          dl,
          env,
        ) {
          dl.fill_rect(
            0.0,
            0.0,
            env.size.width,
            env.size.height,
            rgb=0x0B0D12,
            alpha=110,
          )
        })
        mask_face.set_expand(true) catch {
          _ => ()
        }
        let mask_root = @moonui.Widget::stack(b, [mask_face])
        mask_root.set_expand(true) catch {
          _ => ()
        }
        w.set_content(mask_root)
        w.hide()
        masks[i] = Some(w)
      }
      i = i + 1
    }
  }
  // 遮罩整组显隐。`show()` 走的是 `makeKeyAndOrderFront`，会把遮罩变成 key；
  // 所以亮完必须再 `win_shot.show()` 把键盘焦点还给覆盖窗（Enter / Esc /
  // 文字工具的输入法都靠它）。
  let set_masks = fn(on : Bool) -> Unit raise @moonui.UiError {
    let changed = masks_on != on
    masks_on = on
    if changed {
      println("MASKS on=\{on} n=\{masks.length()}")
    }
    let mut i = 0
    while i < masks.length() {
      match masks[i] {
        Some(w) => if on { w.show() } else { w.hide() }
        None => ()
      }
      i = i + 1
    }
    if on {
      win_shot.show()
    }
  }
  // 录制浮条（`T464`）：一只独立的小无边框置顶窗，只在录制中显示。录制时
  // 覆盖窗是藏着的（见 `rec_start`），用户对"还在录吗"的唯一可视回答就是它。
  // 落点贴着选区外侧（`rec_hud_pos`），锁定选区录制时天然落在帧外；mac 抓屏
  // 另外把它列进排除集，双保险。整条点击即停止。
  let (hud_w, hud_h) = rec_hud_size()
  let win_hud = app.create_window(
    "Moon Shot 录制",
    @moonui.LogicalSize(hud_w, hud_h),
  )
  @native-common.native_window_set_frameless(win_hud.handle(), true) catch {
    _ => ()
  }
  win_hud.set_size(@moonui.LogicalSize(hud_w, hud_h))
  @native-common.native_window_set_level(win_hud.handle(), 2) catch {
    _ => ()
  }
  // 整窗拖动会和"点一下停止"抢鼠标——浮条不需要拖动。
  win_hud.set_drag_band(0.0) catch {
    _ => ()
  }
  // 透明底（`T464`）：圆角外的四角要透出桌面，否则会露出一块窗口底色（"白
  // 直角上叠黑圆角"）。Windows 缺席（GDI 无 per-pixel alpha），那边按方角画。
  let hud_round = @native-common.native_window_set_transparent(
    win_hud.handle(),
    true,
  ) catch {
    _ => false
  }
  let hud_face = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(hud_w, hud_h),
    fn(dl, env) { paint_rec_hud(dl, env, shot, hud_round) },
    focusable=true,
  )
  hud_face.set_expand(true) catch {
    _ => ()
  }
  let hud_root = @moonui.Widget::stack(b, [hud_face])
  hud_root.set_expand(true) catch {
    _ => ()
  }
  win_hud.set_content(hud_root)
  win_hud.hide()
  // 主设置页的滚动位置（`T491`）：窗口矮到放不下整页时，滚轮按这个偏移上移
  // 内容。画与命中都读它，两边永远同一份坐标。`main_scroll_drag` 是"正拖着
  // 滚动条"的会话标记（按下右键条置位、松手清掉）。
  let mut main_scroll = 0.0
  let mut main_scroll_drag = false
  // 主设置窗的独立自绘面：只画设置页、只吃设置页的点击。与截图面分开之后，
  // 两个窗口各自的事件互不串门——设置页的点击不会再漏进框选逻辑，截图页也
  // 不需要在每条手势前面先判"我现在是不是主页面"。
  let main_face = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(main_w, main_h),
    fn(dl, env) {
      draw_main_window(
        dl,
        env,
        shot.theme,
        save_dir(),
        shot.style_color,
        shot.style_width,
        shot.rec_format,
        // 捕获态显示提示语（不把「未设置」挤掉），否则回显当前 chord。
        if shot.hk_typing {
          "按下组合键…"
        } else if shot.hotkey.length() == 0 {
          "未设置"
        } else {
          chord_text(shot.hotkey)
        },
        settings.shot_cursor,
        settings.rec_cursor,
        main_scroll,
        shot.status,
      )
    },
    focusable=true,
  )
  main_face.set_expand(true) catch {
    _ => ()
  }
  let main_root = @moonui.Widget::stack(b, [main_face])
  main_root.set_expand(true) catch {
    _ => ()
  }
  win_main.set_content(main_root)
  // 可见窗口重查（`T471`）：进截图层时算一次，悬停期间按 `winref_ms` 慢节流
  // 再算。**排除集只有覆盖窗**——主设置窗与贴图窗都是用户桌面上正常的一只窗，
  // 悬停移上去就该框它（`native_window_list_excluding_window`）。
  //
  // 为什么必须现在查、而不是启动查一次：`shot.windows` 之外，窗口的矩形在
  // 拖窗/换 Space 之后都会变，而这里用的是屏幕绝对坐标——枚举一次就固定下来
  // 会让框选落在旧位置上。
  let refresh_windows = fn() -> Unit raise @moonui.UiError {
    shot.windows = @native-common.relocate_window_list(
      @native-common.native_window_list_excluding_window(win_shot.handle()),
      disp_x,
      disp_y,
      sys_scale,
      scale,
    )
    shot.winref_ms = @native-common.native_time_ms()
  }
  // 把**所有**屏幕各抓一帧进 `caps`，返回当前屏那一帧（`T440` 补 ③，对齐
  // Snow Shot「开始截图即全屏快照」）。当前屏的覆盖窗要排除（mac 独有口子；
  // Win / Linux 的调用方已经把窗藏了），其余屏上没有覆盖窗，用不排除那条。
  // `display_index < 0`（枚举缺席）退回原来的整屏抓。
  let snapshot_all = fn() -> Bytes raise @moonui.UiError {
    // 抓屏前先把自家遮罩藏起来（否则遮罩会被拍进缓存图，切过去就是"暗上
    // 加暗"）；抓完按原状恢复。刚进截图层时遮罩还没亮（`masks_on=false`），
    // 这里就是空操作。
    let masks_were_on = masks_on
    if masks_were_on {
      set_masks(false)
    }
    if display_index < 0 {
      if masks_were_on {
        set_masks(true)
      }
      return @native-common.native_screen_capture(0, 0, pw, ph)
    }
    let exclude_active = @native-common.native_host_platform() == 1
    let mut active : Bytes = b""
    let mut i = 0
    while i < displays.length() {
      let d = displays[i]
      let i_pw = maxi(1, display_px_wide(d))
      let i_ph = maxi(1, display_px_high(d))
      let b = if i == display_index && exclude_active {
        @native-common.native_screen_capture_display_excluding_window(
          i,
          0,
          0,
          i_pw,
          i_ph,
          win_shot.handle(),
        ) catch {
          _ => b""
        }
      } else {
        @native-common.native_screen_capture_display(i, 0, 0, i_pw, i_ph)
      }
      caps[i] = b
      if i == display_index {
        active = b
      }
      i = i + 1
    }
    if masks_were_on {
      set_masks(true)
    }
    println(
      "SNAPSHOT_ALL n=\{displays.length()} active=\{display_index} bytes=\{active.length()}",
    )
    active
  }
  // 放大镜摆位（`T467` ③）：把"光标处的放大镜该在哪、多大、露不露"算成一次
  // 三件事——尺寸（`set_custom_size`，HEX 文案宽度决定）、落点
  // （`set_display_offset`，越界翻边与夹取都在这）、可见性（拖拽中/没光标时
  // 藏起来，正忙着框选时盖住光标反而碍事）。
  //
  // **不**跟着每次 `face.repaint()` 走——主题、工具、状态文案那些改动与光标
  // 无关，放大镜内容来自启动那张图，没必要重画。
  //
  // 每次鼠标事件收尾都调一次（拖拽起止也在里面：`shot.drag` 变了它自己藏，
  // 回 `Drag::Idle` 它自己露），所以事件处理里不必逐条插"显隐切换"。已经在
  // 藏的状态下不再下发 `set_visible(false)`——后端每次 set 都要走一趟原生
  // 调用，藏着的那些帧白付这份钱。
  let mut loupe_shown = false
  let loupe_bolt = fn() -> Unit raise @moonui.UiError {
    // 主设置页（`T469`）不画放大镜：它只用截图页的整屏量尺与底图，主页面
    // 上鼠标划过设置卡片时弹出来既没有取样对象也挡视线。
    // 录制中（`T464`）也不画：放大镜跟着光标走，录进帧里就是一块乱入的
    // 取样面板（mac 排除自窗、帧里没有；Windows / Linux 会真拍到）。
    let show = shot.mode is ShotPage &&
      !dragging(shot.drag) &&
      shot.cursor is Some(_) &&
      shot.img is Some(_) &&
      shot.rec is None
    if !show {
      if loupe_shown {
        loupe_shown = false
        loupe.set_visible(false)
      }
      return
    }
    let size = loupe_face_size(shot, fn(t, s, bold) {
      @moonui.Backend::measure_text(b, t, s, bold) catch {
        _ => (0.0, 0.0)
      }
    })
    loupe.set_custom_size(size) catch {
      _ => ()
    }
    match shot.cursor {
      Some((cx, cy)) => {
        let (ox, oy) = magnifier_rect_origin(
          cx,
          cy,
          size.width,
          size.height,
          lw,
          lh,
        )
        loupe.set_display_offset(ox, oy)
      }
      None => ()
    }
    if !loupe_shown {
      loupe_shown = true
      loupe.set_visible(true)
    }
    loupe.repaint()
  }
  // 关闭钮 = 收进托盘（`T469`）：`CloseAction::Hide` 让关闭只 `hide()`，内容
  // 树与句柄都留着，托盘「设置」能原样叫回来。关窗同时摘掉 Dock 图标
  // （补修⑨：主窗口在才亮，收进托盘就不亮）；回来时由 `exit_capture` 补上。
  win_main.set_close_action(@moonui.CloseAction::Hide)
  let _ = app.on(win_main.target(), fn(ev) { ev is @moonui.Close(_) }, fn(_) {
    app.set_dock_visible(false) catch {
      _ => ()
    }
    println("MAIN_HIDDEN dock=hidden")
  })
  let ticker = @moonui.Ticker()
  // 选区过渡的独立节拍（`T472`）：`post_animation` 在同一只 ticker 上只认
  // 一条链，跟自动保存/贴图那些共用会把它们挤掉。100ms / 15ms 一拍 ≈ 7 帧，
  // 缓出下前几帧就走掉大半，看起来是一次"跳过去"而不是匀速滑行。
  let anim_ticker = @moonui.Ticker()
  let anim_dur_ms = 100
  // 起一段过渡：`from` 取"此刻画在屏幕上的那个框"，而不是 `shot.rect`——
  // 上一段过渡还没走完就换窗时，从幻影位置接着走不会倒回旧窗。
  let start_rect_anim = fn(to : Rect) -> Unit {
    let now = @native-common.native_time_ms()
    let from = match shot.anim {
      Some(a) => if a.done(now) { shot.rect } else { a.at(now) }
      None => shot.rect
    }
    shot.anim = Some({ from, to, start_ms: now, dur_ms: anim_dur_ms, })
    let _ = app.post_animation(anim_ticker, 15, fn(
      _f,
    ) -> Bool raise @moonui.UiError {
      let t = @native-common.native_time_ms()
      match shot.anim {
        Some(a) =>
          if a.done(t) {
            // 收尾精确落位：插值的最后一步浮点可能差一丁点，直接赋终点。
            shot.rect = a.to
            shot.anim = None
            face.repaint()
            false
          } else {
            face.repaint()
            true
          }
        None => false
      }
    })
  }
  // 演示 / 取证开关：设 `MOON_SHOT_DEMO_REGION=1` 时启动就摆一个居中选区，
  // 不用人手拖也能看到暗化层、八个手柄与尺寸角标（真跑截图取证用；正常启动
  // 不设这个变量，行为不受影响）。
  if @env.get_env_var("MOON_SHOT_DEMO_REGION") is Some(_) {
    let rw = lw * 0.4
    let rh = lh * 0.4
    shot.rect = Rect::new(
      (lw - rw) / 2.0,
      (lh - rh) / 2.0,
      (lw + rw) / 2.0,
      (lh + rh) / 2.0,
    )
    shot.has_region = true
    shot.status = "演示选区（拖角/边调整，拖内部移动）"
  }
  // 演示 / 取证开关：设 `MOON_SHOT_DEMO_HOVER=x,y`（逻辑坐标）时把命中点钉在
  // 那里，模拟"用户把鼠标悬停在某窗口上"，验自动框选（`T436`）。本机注入不了
  // 真鼠标，这条把"悬停 → 命中 → 预填选区"整段走一遍。
  match @env.get_env_var("MOON_SHOT_DEMO_HOVER") {
    Some(v) =>
      match parse_point(v) {
        Some((hx, hy)) => {
          let dpx = (hx * scale).to_int()
          let dpy = (hy * scale).to_int()
          // 启动时 `shot.windows` 是空的（两只窗还没建），这条探针要验"命中
          // 自己的主设置窗"就必须自己先查一次——正常路径由 `enter_capture`
          // 查。
          refresh_windows() catch {
            _ => ()
          }
          match @native-common.hit_window(shot.windows, dpx, dpy) {
            Some(wi) => {
              shot.rect = Rect::new(
                wi.x.to_double() / scale,
                wi.y.to_double() / scale,
                (wi.x + wi.w).to_double() / scale,
                (wi.y + wi.h).to_double() / scale,
              ).clamp_inside(lw, lh)
              shot.has_region = true
              shot.auto = true
              shot.cursor = Some((hx, hy))
              shot.status = "悬停命中：\{wi.title}（\{wi.w}×\{wi.h} 物理像素）"
              println(
                "HOVER hit pid=\{wi.pid} rect=\{wi.x},\{wi.y} \{wi.w}x\{wi.h} title=\{wi.title}",
              )
            }
            None => {
              shot.status = "悬停未命中任何窗口（\{shot.windows.length()} 个可见窗）"
              println("HOVER miss windows=\{shot.windows.length()}")
            }
          }
        }
        None => ()
      }
    None => ()
  }
  // 演示 / 取证开关：设 `MOON_SHOT_DEMO_ANNOT=1` 时往选区里塞六条标注
  // （每种工具各一条）。本机注入不了鼠标（没有辅助功能授权），"点工具条 →
  // 拖一笔"这条链路没法用模拟输入验；把成品直接摆上去，至少能截图核对外观。
  // **它验不了交互**——按下/拖动/松手的分支只由判据与手验覆盖。
  if @env.get_env_var("MOON_SHOT_DEMO_ANNOT") is Some(_) && shot.has_region {
    let rx = shot.rect.x0
    let ry = shot.rect.y0
    let rw = shot.rect.width()
    let rh = shot.rect.height()
    // 聚光灯（`T447`）摆在**第一位**：它压暗的是底图，后面画的标注应当压在
    // 亮洞/暗场上可见——真实使用里聚光灯也通常是"先圈重点再补细节"。
    shot.hist.push(
      Annot::shape(
        Tool::Spotlight,
        rx + rw * 0.20,
        ry + rh * 0.06,
        rx + rw * 0.78,
        ry + rh * 0.50,
        0x000000,
        0.0,
      ),
    )
    shot.hist.push(
      Annot::shape(
        Tool::Rect,
        rx + rw * 0.06,
        ry + rh * 0.12,
        rx + rw * 0.34,
        ry + rh * 0.40,
        0xFF3B30,
        3.0,
      ),
    )
    shot.hist.push(
      Annot::shape(
        Tool::Ellipse,
        rx + rw * 0.40,
        ry + rh * 0.12,
        rx + rw * 0.66,
        ry + rh * 0.40,
        0xFF3B30,
        3.0,
      ),
    )
    shot.hist.push(
      Annot::shape(
        Tool::Arrow,
        rx + rw * 0.10,
        ry + rh * 0.78,
        rx + rw * 0.46,
        ry + rh * 0.56,
        0xFF3B30,
        3.0,
      ),
    )
    shot.hist.push(
      Annot::shape(
        Tool::Line,
        rx + rw * 0.54,
        ry + rh * 0.56,
        rx + rw * 0.90,
        ry + rh * 0.78,
        0xFF3B30,
        3.0,
      ),
    )
    let pen : Array[(Double, Double)] = []
    let mut i = 0
    while i <= 40 {
      let t = i.to_double() / 40.0
      pen.push(
        (
          rx + rw * (0.10 + t * 0.30),
          ry + rh * (0.50 - 0.06 * @math.sin(t * 6.28)),
        ),
      )
      i = i + 1
    }
    shot.hist.push(Annot::stroke(Tool::Pen, dedupe(pen, 1.0), 0xFF3B30, 3.0))
    let hl : Array[(Double, Double)] = []
    let mut j = 0
    while j <= 8 {
      hl.push(
        (
          rx + rw * (0.58 + j.to_double() * 0.04),
          ry + rh * (0.62 + j.to_double() * 0.005),
        ),
      )
      j = j + 1
    }
    shot.hist.push(Annot::stroke(Tool::Highlighter, hl, 0xFFE14D, 16.0))
    // 马赛克与序号（`T433`）：前者验"块平均真的落到了底图像素上"，后者验
    // "圆 + 居中数字"。马赛克摆在选区内一块有内容的区域上（右上角的桌面
    // 背景 / 窗口边缘），看上去应该是"一块一块的粗像素"而不是灰块。
    // 马赛克**必须压在"有内容"的地方**：压在纯色桌面背景上，块平均的结果
    // 与背景一模一样，截图里根本看不出来（第一次取证就是这样，以为没画上）。
    // 这里压在左侧面板的表格文字上，块状像素化一眼可见。
    shot.hist.push(
      Annot::shape(
        Tool::Mosaic,
        rx + rw * 0.07,
        ry + rh * 0.60,
        rx + rw * 0.30,
        ry + rh * 0.70,
        0x000000,
        12.0,
      ),
    )
    // 画笔式马赛克（`T458`）：在下面那条"涂抹"笔画上盖一行格。
    let smear : Array[(Double, Double)] = []
    let mut si = 0
    while si <= 16 {
      smear.push(
        (rx + rw * (0.10 + si.to_double() / 16.0 * 0.42), ry + rh * 0.955),
      )
      si = si + 1
    }
    shot.hist.push(
      Annot::stroke(Tool::MosaicBrush, dedupe(smear, 2.0), 0x000000, 10.0),
    )
    shot.hist.push(Annot::badge(1, rx + rw * 0.06, ry + rh * 0.52, 0xFF3B30))
    shot.hist.push(Annot::badge(2, rx + rw * 0.72, ry + rh * 0.86, 0xFF3B30))
    // 测距（`T448`）：沿选区下半部分量一条水平距离，读数落在中点上侧。
    shot.hist.push(
      Annot::shape(
        Tool::Measure,
        rx + rw * 0.12,
        ry + rh * 0.90,
        rx + rw * 0.86,
        ry + rh * 0.90,
        0x32ADE6,
        2.0,
      ),
    )
    // 括号（`T449`）：扣住左侧那句/那块内容。
    shot.hist.push(
      Annot::shape(
        Tool::Bracket,
        rx + rw * 0.04,
        ry + rh * 0.55,
        rx + rw * 0.30,
        ry + rh * 0.72,
        0xFF9500,
        3.0,
      ),
    )
    // 角度（`T450`）：选框右下的两条射线夹一个 ~40° 角。
    shot.hist.push(
      Annot::shape(
        Tool::Angle,
        rx + rw * 0.74,
        ry + rh * 0.62,
        rx + rw * 0.92,
        ry + rh * 0.78,
        0x8E7CF0,
        2.0,
      ),
    )
    // 气泡（`T451`）：右上角一句"看这里"，云朵框 + 左下尾巴。
    shot.hist.push(Annot::{
      ..Annot::shape(
        Tool::SpeechBubble,
        rx + rw * 0.66,
        ry + rh * 0.04,
        rx + rw * 0.94,
        ry + rh * 0.16,
        0x2F3A4A,
        2.0,
      ),
      text: "看这里",
    })
    shot.status = "演示标注：15 条（聚光 + 测距 + 括号 + 角度 + 气泡 + 矩形/椭圆/箭头/直线/画笔/高亮/马赛克/涂抹/序号×2）"
  }
  // 取证开关（`T456`）：先伪造"删过序号留下的空洞"（把两条序号改成 7 和 9），
  // 再按取值决定是否清零重排：`0` = 只留空洞，`1` = 空洞 + 重排。两档各出一
  // 张快照，逐像素差应只落在两个序号圆内——这就是"重排真的改了号"的读数。
  match @env.get_env_var("MOON_SHOT_DEMO_RENUMBER") {
    Some(v) => {
      let items = shot.hist.items()
      let fake : Array[Int32] = [7, 9]
      let mut k = 0
      for i in 0..<items.length() {
        let a = items[i]
        if a.kind == Tool::Number {
          let cx = (a.x0 + a.x1) / 2.0
          let cy = (a.y0 + a.y1) / 2.0
          if k < fake.length() {
            let _ = shot.hist.replace_at(
              i,
              Annot::badge(fake[k], cx, cy, a.rgb),
            )
          }
          k = k + 1
        }
      }
      if v == "1" {
        let n = shot.hist.renumber_from_zero()
        shot.status = "序号重排（演示）：\{n} 个，编号 1..\{n}"
      } else {
        shot.status = "序号空洞（演示）：7 / 9"
      }
    }
    None => ()
  }
  // 取证开关：`MOON_SHOT_DEMO_RECENT=<n>` 把历史面板摆出来（`T457`）。历史是
  // 一份索引文件，本机注入不了点击；直接把 n 条假记录塞进内存态，至少能截图
  // 核对面板布局、行标签与模态遮罩。落盘那一半由 `recent_*` 判据与真跑
  // `RECENT add ...` 读数覆盖。
  match @env.get_env_var("MOON_SHOT_DEMO_RECENT") {
    Some(v) => {
      let n = (@string.from_str(v.trim()[:]) : Int32).to_int() catch { _ => 3 }
      let cnt = if n < 1 { 1 } else { n }
      let fake : Array[RecentEntry] = []
      let mut i : Int32 = 0
      while i < cnt {
        let hh = 20 + i
        fake.push(RecentEntry::{
          stamp: "2026-12-01_10-\{hh}-00",
          w: 2560,
          h: 1440,
          path: "/tmp/ms-demo/MoonShot_2026-12-01_10-\{hh}-00.png",
        })
        i = i + 1
      }
      shot.recent = fake
      shot.recent_open = true
      shot.status = "历史（演示）：\{cnt} 条"
    }
    None => ()
  }
  // 取证开关：`MOON_SHOT_DEMO_SELECT=<下标>` 启动就选中第 N 条标注（`T452`）。
  // 本机注入不了鼠标点击，"点中一条 → 看到选中框"这条链路没法用模拟输入验；
  // 把选中态直接摆上去，至少能截图核对选中框的位置与颜色。
  // **它验不了命中测试**——那部分由 `hit_test` 的判据覆盖。
  match @env.get_env_var("MOON_SHOT_DEMO_SELECT") {
    Some(v) => {
      // 多选（`T453`）：逗号分隔，如 `0,2` 选第 1 与第 3 条。
      let picked : Array[Int32] = []
      for part in v.split(",") {
        let s = part.trim()
        if s.length() > 0 {
          let n = (@string.from_str(s[:]) : Int32).to_int() catch { _ => -1 }
          if n >= 0 && n < shot.hist.count() {
            picked.push(n)
          } else {
            shot.status = "演示选中越界：\{s}（共 \{shot.hist.count()} 条）"
          }
        }
      }
      if picked.length() > 0 {
        shot.sel = picked
        shot.status = "已选 \{picked.length()} 条（演示）"
      }
    }
    None => ()
  }
  // 取证开关（`T455`）：`MOON_SHOT_DEMO_MARQUEE=x0,y0,x1,y1` 启动就摆一个
  // 框选预览框，并把 `annots_in_rect` 圈到的标注塞进选中。本机注入不了
  // 鼠标，"空白处拖一个框 → 圈住几条"这条链路没法用模拟输入验；把落点直接
  // 摆上去，至少能截图核对预览框与选中集合的**同一份**几何。
  match @env.get_env_var("MOON_SHOT_DEMO_MARQUEE") {
    Some(v) => {
      let nums : Array[Double] = []
      for part in v.split(",") {
        let s = part.trim()
        if s.length() > 0 {
          let d = (@string.from_str(s[:]) : Double) catch { _ => -1.0e9 }
          if d > -1.0e9 {
            nums.push(d)
          }
        }
      }
      if nums.length() == 4 {
        let box = Rect::new(nums[0], nums[1], nums[2], nums[3])
        let hits = annots_in_rect(shot.hist.items(), box)
        shot.sel = hits
        shot.sel_preview = box
        shot.status = "框选（演示）：圈住 \{hits.length()} 条"
      } else {
        shot.status = "演示框选参数坏：要四个数（x0,y0,x1,y1）"
      }
    }
    None => ()
  }
  // 取证开关：`MOON_SHOT_DEMO_TOOL=<键>` 启动就把工具切成该键对应的那个
  // （`r`/`e`/`a`/`l`/`p`/`h`/`m`/`k`/`n`/`t`）。样式面板（`T427`）只在标注工具下
  // 画，而本机注入不了点击，不切工具的快照里看不到面板。
  match @env.get_env_var("MOON_SHOT_DEMO_TOOL") {
    Some(k) =>
      match tool_by_key(k) {
        Some(t) =>
          if t != Tool::Select {
            shot.tool = t
            shot.status = "工具：\{t.label()}（演示）"
          }
        None => ()
      }
    None => ()
  }
  // 取证开关（`T459`）：`MOON_SHOT_DEMO_FONT=<0..3>` 启动就选中字号档，
  // 配合 `MOON_SHOT_DEMO_TOOL=t` 的快照能看到下排字号档的高亮与字级差。
  match @env.get_env_var("MOON_SHOT_DEMO_FONT") {
    Some(k) => {
      let n = (@string.from_str(k[:]) : Int32) catch { _ => -1 }
      if n >= 0 && n < text_fonts().length() {
        shot.style_font = n
        shot.status = "字号：\{styled_font(shot).to_int()}pt（演示）"
      }
    }
    None => ()
  }
  // 取证开关（`T442`）：`MOON_SHOT_DEMO_SETTINGS=1` 启动就开设置面板（本机
  // 注入不了 `,` 键，离屏快照要靠这条拍到它）。`MOON_SHOT_DEMO_SETTINGS_CLICK=
  // <行号>` 再走一次**面板那一行**的点击逻辑（与鼠标处理同一段代码路径之外
  // 的纯函数 `settings_cycle` + `persist_settings`），用于验"点了就写盘"。
  if @env.get_env_var("MOON_SHOT_DEMO_SETTINGS") is Some(_) {
    shot.settings_open = true
    shot.status = "设置（演示）"
  }
  // 取证开关（`T461`）：`MOON_SHOT_DEMO_PINMGR=1` 启动就开贴图窗管理页
  // （本机注入不了 ⌘P）。贴图本身由 `MOON_SHOT_DEMO_PIN` 那条链创建。
  if @env.get_env_var("MOON_SHOT_DEMO_PINMGR") is Some(_) {
    shot.pinmgr_open = true
    shot.status = "贴图管理（演示）"
  }
  // 取证开关（`T460`）：`MOON_SHOT_DEMO_SPLIT=<段数>` 启动就打开分割面板并
  // 定段数（本机注入不了 ⌘S）。
  match @env.get_env_var("MOON_SHOT_DEMO_SPLIT") {
    Some(v) => {
      let n = (@string.from_str(v[:]) : Int32) catch { _ => 3 }
      shot.split.open = true
      shot.split.n = split_clamp_n(n)
      shot.status = split_row_text(shot.split.n, 0)
    }
    None => ()
  }
  match @env.get_env_var("MOON_SHOT_DEMO_SETTINGS_CLICK") {
    Some(v) => {
      let row = (@string.from_str(v[:]) : Int32) catch { _ => -1 }
      match
        settings_cycle(
          settings,
          row,
          style_colors().length(),
          style_widths().length(),
        ) {
        Some((c, wd, th, fmt)) => {
          settings.color = c
          settings.width = wd
          settings.theme = th
          settings.rec_format = fmt
          shot.style_color = c
          shot.style_width = wd
          shot.theme = th
          shot.rec_format = fmt
          persist_settings(settings)
          println(
            "SETTINGS row=\{row} color=\{c} width=\{wd} theme=\{th.name()} rec=\{fmt} -> \{settings_path()}",
          )
        }
        None =>
          println(
            "SETTINGS row=\{row} 不是可轮换的行（0 = 保存目录）",
          )
      }
    }
    None => ()
  }
  // 取证开关：`MOON_SHOT_DEMO_RECENT_CLICK=<行号>` 走一遍**历史面板那一行**的
  // 点击逻辑（与鼠标处理同一条路：`recent_hit` 判中 → 读盘 → `load_image`），
  // 用于验"点了就换底图"。只走 `load_image` 与 `recent_hit`，不再造一套假数据。
  match @env.get_env_var("MOON_SHOT_DEMO_RECENT_CLICK") {
    Some(v) => {
      let idx = (@string.from_str(v.trim()[:]) : Int32).to_int() catch {
        _ => -1
      }
      match recent_hit(lw, lh, shot.recent.length(), lw / 2.0, lh / 2.0) {
        Some(_) if idx >= 0 && idx < shot.recent.length() => {
          let path = shot.recent[idx].path
          let bytes_opt = @moonui.Fs::read_bytes(path) catch { _ => None }
          match bytes_opt {
            Some(bytes) =>
              if png_w(bytes) > 0 && png_h(bytes) > 0 {
                load_image(bytes)
                shot.recent_open = false
                println("RECENT_CLICK row=\{idx} -> \{path}")
              } else {
                println("RECENT_CLICK row=\{idx} 不是 PNG：\{path}")
              }
            None => println("RECENT_CLICK row=\{idx} 读不到：\{path}")
          }
        }
        _ => println("RECENT_CLICK row=\{idx} 越界或面板未开")
      }
    }
    None => ()
  }
  // 取证开关：`MOON_SHOT_NO_BAKE=1` 强制走"藏窗重抓"那条老路。留着是为了
  // A/B 对照——两条路落盘的是两张不同的图（一张含标注、一张只有原图），
  // 肉眼一看就知道这次跑的是哪条，也方便证明"回落分支真的会执行"。
  let no_bake = match @env.get_env_var("MOON_SHOT_NO_BAKE") {
    Some(_) => true
    None => false
  }
  // 托盘常驻（`T443` → `T469`）：主窗口关掉之后托盘是**唯一**入口，所以托盘
  // 一律装（脚本链除外）。**脚本链不算常驻**——自动保存、快照、冒烟、贴图、
  // 热键探针、托盘点击探针这些开关一旦设了，跑完必须退出，否则 `moon run`
  // 永远不返回（`tray_resident` 的判据钉着这条分界）。
  //
  // `MOON_SHOT_TRAY` 只剩取证读数用（托盘行里那个 `resident=`），不再决定
  // 装不装。
  let tray_opt = @env.get_env_var("MOON_SHOT_TRAY")
  let tray_save_ms = match @env.get_env_var("MOON_SHOT_TRAY_SAVE_MS") {
    Some(v) => (@string.from_str(v[:]) : Int32) catch { _ => 0 }
    None => 0
  }
  let scripted = @env.get_env_var("MOON_SHOT_AUTOSAVE_MS") is Some(_) ||
    @env.get_env_var("MOON_SHOT_SMOKE_MS") is Some(_) ||
    @env.get_env_var("MOON_SHOT_SNAP_DIR") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_PIN") is Some(_) ||
    @env.get_env_var("MOON_SHOT_DEMO_PINMGR") is Some(_) ||
    @env.get_env_var("MOON_SHOT_HOTKEY_PROBE") is Some(_) ||
    @env.get_env_var("MOON_SHOT_TRAY_CLICK") is Some(_)
  let resident = tray_resident(scripted)
  // 切页闭包先占位（`T470`）：保存收尾要撤覆盖窗回主页面，而真正的
  // `exit_capture` 依赖建好窗之后才有的东西（`win_shot` / `main_face`），定义
  // 只能靠后。占位在所有调用点（事件 / 动画回调）真正跑到之前就会被赋值。
  let mut leave_capture_slot : () -> Unit raise @moonui.UiError = fn() { () }
  // 录屏收尾槽（`T464`）：`exit_capture` 定义在 `rec_stop` 之前，与
  // `leave_capture_slot` 同一招——先占位，`rec_stop` 定义完再指过去。
  let mut rec_stop_slot : () -> Unit raise @moonui.UiError = fn() { () }
  // 托盘菜单重建槽（`T464`）：录制中第一项要换成「停止录制」——覆盖窗在录制
  // 时是藏着的，托盘是用户点得到的唯一入口。托盘本体在文件末尾才装，这里先
  // 占位，与上面两招同一条纪律。
  let mut tray_refresh_slot : () -> Unit = fn() { () }
  // 全局截屏热键的装/换/撤（`T486`）：`native_hotkey_bind` 那段要等窗口、
  // 回调、`rec_stop_slot`/`enter_capture` 都在手边才能写，主页的按键捕获却
  // 先接上了；先占位（-4 = 本平台缺席；Linux 已由 `T495` 接 portal），装好
  // 之后指过去。返回码见 adapter.h。
  let mut hotkey_apply : (String) -> Int32 = fn(_c) { -4 }
  // 最近一次左键按下的位置（`T488`）：框架的 `DoubleClick` 事件只带"哪个
  // 目标"、不带坐标，而双击的第二击不再产 `MouseDown`（mac 见 `clickCount==2`
  // 那段）——所以要靠第一击记下的落点判断"双击是不是落在选区内部"。
  let mut down_pos : (Double, Double) = (0.0, 0.0)
  // 保存收尾：烧入与回落两条路共用这一段。
  //
  // 常驻（`T469` 起是默认态）：存完不退出，也不藏窗——回到**主设置页**，
  // 用户看到的是"这次存完了，设置还在眼前"。真退出只有托盘「退出」。
  // 画布不销毁：它还要给下一次框选/标注当底图。
  //
  // 脚本链（`scripted`）：保持老行为，900ms 收尾退出——CI 的 `moon run` 必须
  // 返回。
  let finish = fn() -> Unit raise @moonui.UiError {
    shot.saved = false
    if resident {
      leave_capture_slot()
      println("RESIDENT back-to-main annots=\{shot.hist.count()}")
      return
    }
    // 脚本链保持原页（通常就是截图层），900ms 后退出。
    match shot.mode {
      ShotPage => win_shot.show()
      MainPage => win_main.show()
    }
    loupe_bolt() catch {
      _ => ()
    }
    face.repaint()
    let _ = app.post_animation(ticker, 900, fn(_f) {
      match shot.img {
        Some(c) => @native-common.canvas_destroy(c) catch { _ => () }
        None => ()
      }
      app.quit()
      false
    })
  }
  // 截图历史（`T457`）：一张图真正落盘成功后记一条。放在闭包里而不是顶层
  // 函数，是因为它要改 `shot.recent`（本函数的局部态）。
  let record_recent = fn(path : String, png : Bytes) -> Unit {
    let stamp = match @native-common.native_local_datetime() {
      Some(t) => t
      None => "epoch-\{@native-common.native_time_ms() / 1000}"
    }
    let e = RecentEntry::{ stamp, w: png_w(png), h: png_h(png), path, }
    let next = recent_add(shot.recent, e, RECENT_CAP)
    shot.recent = next
    @moonui.Fs::write_text_atomic(recent_path(), recent_to_text(next)) catch {
      _ => println("RECENT 写盘失败：\{recent_path()}")
    }
    println("RECENT add n=\{next.length()} \{path}")
  }
  // 分割/拼合落盘（`T460`）：源图与保存同一条口径（有选区就烧入，没有就整屏
  // 那张），切完落成 `<保存目录>/MoonShot_<时间>_split-<i>.png`；切出的片段
  // 同时拼回一张 `_join.png` 记进历史——切一次就顺带验了回环，用户也拿到拼好
  // 的那张。
  let split_commit = fn() -> Unit raise @moonui.UiError {
    let target = save_target(shot.has_region, shot.rect, lw, lh)
    let src = if shot.has_region || wm_active(shot.wm) {
      bake_png(
        shot.image,
        shot.iw,
        shot.ih,
        target,
        shot.scale,
        shot.hist.items(),
        watermark=Some(shot.wm),
      )
    } else {
      shot.full
    }
    if src.length() == 0 {
      shot.status = "没有可切的图"
      println(
        "SPLIT_NO_SRC region=\{shot.has_region} img=\{shot.iw}x\{shot.ih} full=\{shot.full.length()} rect=\{shot.rect.x0},\{shot.rect.y0},\{shot.rect.x1},\{shot.rect.y1} scale=\{shot.scale}",
      )
      face.repaint()
      return
    }
    let n = split_clamp_n(shot.split.n)
    let parts = split_png(src, n)
    if parts.length() == 0 {
      shot.status = "切分失败（图太小或不是 PNG）"
      face.repaint()
      return
    }
    let base = shot_path()
    let stem = if base.has_suffix(".png") {
      base[:base.length() - 4].to_owned()
    } else {
      base
    }
    let mut written = 0
    let mut i = 0
    while i < parts.length() {
      let path = stem + "_split-" + (i + 1).to_string() + ".png"
      let mut fail = false
      @moonui.Fs::write_bytes_atomic(path, parts[i]) catch {
        _ => fail = true
      }
      if !fail {
        written = written + 1
      }
      i = i + 1
    }
    let joined = join_pngs(parts)
    if joined.length() > 0 {
      let jpath = stem + "_join.png"
      let mut jfail = false
      @moonui.Fs::write_bytes_atomic(jpath, joined) catch {
        _ => jfail = true
      }
      if !jfail {
        record_recent(jpath, joined)
        println("SPLIT join \{parts.length()} 片 -> \{jpath}")
      }
    }
    shot.split.parts = parts
    shot.status = "已切 \{written}/\{parts.length()} 段：\{stem}_split-*.png"
    shot.saved = false
    println(
      "SPLIT n=\{n} parts=\{parts.length()} src=\{png_w(src)}x\{png_h(src)}",
    )
    face.repaint()
  }
  // 取证开关（`T460`）：`MOON_SHOT_DEMO_SPLIT_COMMIT=1` 起手就走一次落盘，
  // 与面板里按 Enter 是同一个函数（本机注入不了回车）。
  if @env.get_env_var("MOON_SHOT_DEMO_SPLIT_COMMIT") is Some(_) {
    split_commit()
  }
  let save_now = fn() raise @moonui.UiError {
    // 没选区就等于"存整屏"：决策在 `save_target`（纯函数，带判据），这里
    // 只拿结果。上游 snow-shot 也是这个口径（Enter 一步到位）。
    let target = save_target(shot.has_region, shot.rect, lw, lh)
    let path = shot_path()
    // ⓪ 窗口截图（`T438`）：选区是"悬停命中窗口"来的、且还没画标注时，直接抓
    // **那只窗自己的内容**（`native_window_capture_at`，mac/Windows 不吃遮挡），
    // 而不是从整屏快照里裁——后者会把压在窗口上的别的东西一起裁进来。
    //
    // 有标注时仍走烧入那条：标注落在屏幕逻辑坐标上，要套到这张窗口图得先做一次
    // 平移（窗口原点与屏幕原点不是一个），这一版不做，如实退到屏幕口径。平台
    // 缺席（Wayland）也返回空包，同样退回下面 ①。
    if use_window_capture(shot.auto, shot.from_capture, shot.hist.count()) {
      let cx = ((shot.rect.x0 + shot.rect.width() / 2.0) * scale).to_int()
      let cy = ((shot.rect.y0 + shot.rect.height() / 2.0) * scale).to_int()
      let wpng = @native-common.native_window_capture_at(cx, cy)
      println(
        "window_capture at=\{cx},\{cy} bytes=\{wpng.length()}（0 = 没命中 / 平台缺席）",
      )
      if wpng.length() > 0 {
        let mut wfail = false
        @moonui.Fs::write_bytes_atomic(path, wpng) catch {
          _ => wfail = true
        }
        if wfail {
          shot.status = "保存失败（路径不可写）"
        } else {
          shot.status = "已保存（窗口内容）：\{path}"
          shot.saved = true
          record_recent(path, wpng)
          println("saved(window) \{wpng.length()}B -> \{path}")
        }
        finish()
        return
      }
    }
    // ① 烧入（首选）：在启动那张画布上重放标注、按选区导出。不需要藏窗、
    // 不需要重抓屏幕，所以锁屏 / 别人抢焦点 / 慢合成器都不影响结果，而且
    // 落盘的就是用户看到的那张。
    //
    // **没选区时直接写整屏那张**（`T432`）：窗口只盖得住可见区（mac 的菜单栏
    // 那一条上不去），用窗口那张图存"整屏"会永远少一条菜单栏。整屏图本来就
    // 是现成的 PNG，原样落盘——不重编码，也不会有"烧入"这一步（没选区时
    // 也没标注可烧）。
    let baked = if no_bake {
      b""
    } else if shot.has_region || wm_active(shot.wm) {
      bake_png(
        shot.image,
        shot.iw,
        shot.ih,
        target,
        shot.scale,
        shot.hist.items(),
        watermark=Some(shot.wm),
      )
    } else {
      shot.full
    }
    if baked.length() > 0 {
      // 写盘成败单独记：别拿 `shot.status` 兼作错误通道——它进这个函数时
      // 可能已经有内容（演示开关、取色提示都会写它），`status.length() == 0`
      // 就会被误判成"写失败了"，于是既不设 `saved` 也不打印。
      let mut write_failed = false
      @moonui.Fs::write_bytes_atomic(path, baked) catch {
        _ => write_failed = true
      }
      if write_failed {
        shot.status = "保存失败（路径不可写）"
      } else {
        shot.status = if shot.hist.count() > 0 {
          "已保存（含 \{shot.hist.count()} 条标注）：\{path}"
        } else {
          "已保存：\{path}"
        }
        shot.baked = true
        shot.saved = true
        record_recent(path, baked)
        // 读数是取证的一半：`baked` = 带标注烧入 / `fullscreen` = 整屏原样写。
        let how = if shot.has_region { "baked" } else { "fullscreen" }
        println(
          "saved(\{how}) \{baked.length()}B annots=\{shot.hist.count()} -> \{path}",
        )
      }
      finish()
      return
    }
    // ② 回落：藏窗重抓（老路径）。只有"画布解不出 / 导出失败"才会走到这里，
    // 而这条路上的**标注不在图里**——状态栏必须如实写，不许当成保存成功。
    //
    // 换过底图（`T432` 裁剪）之后这条**不能走**：重抓屏幕拿到的是桌面，不是
    // 用户打开的那张图。走到这里就是真的保存失败，如实报。
    if !shot.from_capture {
      shot.status = "保存失败（这张图没有可重抓的屏幕内容）"
      // 读数：状态栏只有人看得见，无人值守跑要靠这行证明"拒绝回落"真的发生了。
      println("save_failed(no_recapture) annots=\{shot.hist.count()}")
      finish()
      return
    }
    let (cx0, cy0, cw, chh) = region_display_px(target, scale, pw, ph)
    // 与 `recapture()` 同一条纪律（`T469` 补修⑤）：mac 的按显示器抓屏会排除
    // 本进程自己的窗，所以 mac 上不藏窗——藏掉 Accessory 应用的最后一只窗会
    // 让进程失活、macOS 切回上一个活跃应用所在的 Space，抓屏抓到别的虚拟桌面。
    // Windows/Linux 的抓屏没有"排除自窗"这一档，仍按老路藏窗再抓。
    let capture_excludes_own = @native-common.native_host_platform() == 1 &&
      display_index >= 0
    // 保存前重抓也是"截图"（`T491`）：按截图口径设，别把录屏的档带过来。
    let _ = @native-common.native_screen_capture_cursor(settings.shot_cursor)
    // 回落重抓也不该把自家遮罩拍进去（mac 只排除覆盖窗）；保存收尾要么回主页、
    // 要么退出，都不需要把遮罩再亮回来。
    set_masks(false)
    if !capture_excludes_own {
      win_shot.hide()
    }
    let wait_start = @native-common.native_time_ms()
    let _ = app.post_animation(ticker, 60, fn(
      _first,
    ) -> Bool raise @moonui.UiError {
      if !capture_excludes_own {
        if @native-common.native_time_ms() - wait_start < 180 {
          return true
        }
      }
      // `region_display_px` 已经把选区换成所选屏的物理像素（`T440`）。多屏
      // 覆盖下**不能**再加 `off_x/off_y`：那是"窗口相对主屏"的偏移，对副屏
      // 是错的（会把整块区域平移出屏）。单屏时窗口铺满整屏、off 恒 0。
      let (px, py, pwd, phd) = (cx0, cy0, cw, chh)
      let out = if display_index >= 0 {
        if capture_excludes_own {
          @native-common.native_screen_capture_display_excluding_window(
            display_index,
            px,
            py,
            pwd,
            phd,
            win_shot.handle(),
          ) catch {
            _ => b""
          }
        } else {
          @native-common.native_screen_capture_display(
            display_index, px, py, pwd, phd,
          )
        }
      } else {
        @native-common.native_screen_capture(px, py, pwd, phd)
      }
      if out.length() == 0 {
        shot.status = "抓屏失败（授权 / 区域无效；烧入也没成）"
      } else {
        let mut write_failed = false
        @moonui.Fs::write_bytes_atomic(path, out) catch {
          _ => write_failed = true
        }
        if write_failed {
          shot.status = "保存失败（路径不可写）"
        } else {
          shot.status = if shot.hist.count() > 0 {
            "已保存（原图：烧入失败，标注没进去）：\{path}"
          } else {
            "已保存：\{path}"
          }
          shot.saved = true
          record_recent(path, out)
          println(
            "saved(raw) \{pwd}×\{phd} annots=\{shot.hist.count()} -> \{path}",
          )
        }
      }
      finish()
      false
    })
  }
  // 出图：把"当前这张图"按选区 + 标注烧好，交给调用方（保存 / 复制共用）。
  //
  // 与 `save_now` 里那段同源，抽出来是为了让"复制到剪贴板"和"存盘"走**同一份**
  // 像素：两条路各烧一遍的话，迟早一条带标注一条不带，而用户只有在粘贴之后才
  // 发现。空 bytes = 这次出不了图（没底图 / 解码失败），调用方自己决定报什么。
  let bake_target = fn() -> Bytes {
    if shot.image.length() == 0 {
      return b""
    }
    let target = save_target(shot.has_region, shot.rect, lw, lh)
    if no_bake {
      return b""
    } else if shot.has_region || wm_active(shot.wm) {
      bake_png(
        shot.image,
        shot.iw,
        shot.ih,
        target,
        shot.scale,
        shot.hist.items(),
        watermark=Some(shot.wm),
      )
    } else {
      shot.full
    }
  }
  // 复制图片（`T432`）：Shift+Enter。选 Enter 系是因为上游 snow-shot 的"复制"
  // 也在 Enter 这条手上，而**裸 Enter 保持存盘**——存盘是这里的默认动作，
  // 复制是第二个动作，不能反过来把默认改了。
  //
  // 与取色的 `C` 不冲突：`C` 复制的是一个 `#RRGGBB` 文本，这里复制的是整张图。
  let copy_now = fn() -> Unit raise @moonui.UiError {
    let png = bake_target()
    if png.length() == 0 {
      shot.status = "复制失败（没有可复制的图）"
      face.repaint()
      return
    }
    let mut failed = false
    @native-common.native_clipboard_set_png(png) catch {
      _ => failed = true
    }
    if failed {
      shot.status = "复制失败（剪贴板写不进去）"
    } else {
      shot.status = "已复制图片（\{shot.hist.count()} 条标注）：\{png.length()}B"
      // 读数是取证的一半：与存盘那行一样打一行，谁来复跑都能对上"复制的是哪张"。
      println(
        "copied(png) \{png.length()}B annots=\{shot.hist.count()} region=\{shot.has_region}",
      )
    }
    face.repaint()
  }
  // 取色复制（`C`）：值来自启动时那张图（同 `draw_loupe` 的取样），所以复制的
  // 就是放大镜中心格显示的那个颜色，不会因为多抓一次屏而漂。
  //
  // 抽成函数是为了让真机读数可脚本化：`MOON_SHOT_DEMO_COPY_COLOR=x,y` 启动就
  // 按这颗点取色复制一次（`T432` 之前这条分支注入不了按键，一直是空账）。
  let copy_color_now = fn() -> Unit {
    match shot.cursor {
      Some((cx, cy)) =>
        match shot.img {
          Some(img) => {
            let c = sample_color(img, shot.iw, shot.ih, cx, cy, shot.scale)
            if c >= 0 {
              let hex = color_hex(c)
              let mut failed = false
              app.set_clipboard_text(hex) catch {
                _ => {
                  failed = true
                  shot.status = "剪贴板写入失败"
                }
              }
              if !failed {
                shot.status = "已复制 \{hex}"
                println("copied(color) \{hex} at \{cx},\{cy}")
              }
            }
          }
          None => ()
        }
      None => ()
    }
  }
  // ---- 贴图置顶（`T439`）----
  //
  // 一只贴图 = 一只**独立无边框置顶窗**（`app.create_window` 登记进 `App.windows`，
  // 所以事件路由/重绘/焦点全走既有路径），内容是一块自绘面，只把定死的 PNG
  // 按 Contain 画出来。层级用 `window_set_level(1)`（浮动档：压住普通窗、不压
  // 菜单栏与屏保——贴图是"参考图"，不该盖住系统面板）。
  //
  // 拖动靠 AppKit 的 `movableByWindowBackground`：把拖动带设成整窗高之后，
  // `syncMovableByBackground` 会点开那个开关，按住窗内任意处即可拖（见
  // adapter_native.m 段注）。这条**只解决 mac**：Windows 的拖动带只在沉浸式
  // 档被认成 `HTCAPTION`，而贴图窗是无边框 `WS_POPUP`——那是如实边界（见
  // TODO 里判据下沉那一格）；GTK 的 `set_window_drag_band` 至今是空桩。
  //
  // 缩放走 `pin_zoom` 的程序化改尺寸：`T437` 之后无边框档的窗口拒绝用户拖边
  // 缩放（程序化 `setContentSize` 不受影响），而且 `NSWindowStyleMaskResizable`
  // 被剥掉了，热区本来也不会出现。滚轮按"往下一格"的 120 逻辑像素档位换，
  // 一倍向上、一格向下——滚轮细增量（触控板）按符号取，不按幅度取，否则一次
  // 轻扫会连缩好几级。
  // 贴图账：按序号存会话（窗口 + 图像 + 标注 + 工具状态），顺序即级联次序。
  // `Array::remove` 就地摘，ID 与窗口句柄一一对应。
  let pins : Array[PinSession] = []
  // 贴图窗标题序号（`T497`）：Linux 的 KWin 控制脚本按「pid + 标题」定位窗口，
  // 同标题的多张贴图窗会撞车。序号只增不减，保证同一进程内标题唯一；关掉前面
  // 的贴图也不会让后来者复用旧标题。
  let mut pin_seq = 0
  // 贴图窗的独立节拍（与主 ticker 分开：`post_animation` 在同一只 ticker 上
  // 只认一条链，共用会把自动保存那条挤掉）。
  let pin_ticker = @moonui.Ticker()

  let pin_count = fn() -> Int32 { pins.length() }
  // 按窗口句柄找会话：绘制回调只拿得到句柄，而数组下标会被"关掉前面一张"
  // 整体前移，不能拿创建时的下标当身份。
  let pin_index = fn(h : @moonui.NativeHandle) -> Int32? {
    let mut i = 0
    while i < pins.length() {
      if pins[i].win.handle() == h {
        return Some(i)
      }
      i = i + 1
    }
    None
  }
  // 管理页的只读镜像（`T461`）：每张的 (w, h, x, y)。位置与尺寸都在真窗口
  // 上读，不另记一份账——贴图窗会被拖动/滚轮缩放，独立账本很快就与窗口对不上。
  let sync_pin_rows = fn() -> Unit {
    let rows : Array[(Double, Double, Double, Double)] = []
    for p in pins {
      let (px, py) = @native-common.native_window_position(p.win.handle()) catch {
        _ => (0, 0)
      }
      rows.push((p.pw, p.ph, px.to_double(), py.to_double()))
    }
    shot.pin_rows = rows
  }
  let forget_pin = fn(
    w : @moonui.Window[@native-common.NativeBackend],
  ) -> Unit {
    let mut i = 0
    while i < pins.length() {
      if pins[i].win.handle() == w.handle() {
        // 马赛克取色用的画布随窗一起销毁（`pin_bake` 自己建自己销毁，这里
        // 只收 `create_pin` 解出来的那张）。
        match pins[i].img {
          Some(c) => @native-common.canvas_destroy(c) catch { _ => () }
          None => ()
        }
        let _ = pins.remove(i)
        break
      }
      i = i + 1
    }
    sync_pin_rows()
  }
  let note_pin_size = fn(
    w : @moonui.Window[@native-common.NativeBackend],
    nw : Double,
    nh : Double,
  ) -> Unit {
    match pin_index(w.handle()) {
      Some(i) => {
        pins[i].pw = nw
        pins[i].ph = nh
      }
      None => ()
    }
    sync_pin_rows()
  }
  // 贴图出图：与主窗口存盘/复制同一条口径（烧入标注）。贴图窗没有选区，
  // 选区就是整张图（逻辑尺寸 = 像素 / scale）。
  let pin_bake = fn(s : PinSession) -> Bytes {
    if s.png.length() < 24 || s.iw <= 0 || s.ih <= 0 || s.scale <= 0.0 {
      return b""
    }
    bake_png(
      s.png,
      s.iw,
      s.ih,
      Rect::new(
        0.0,
        0.0,
        s.iw.to_double() / s.scale,
        s.ih.to_double() / s.scale,
      ),
      s.scale,
      s.hist.items(),
    )
  }
  let pin_copy = fn(s : PinSession) -> Unit raise @moonui.UiError {
    let png = pin_bake(s)
    if png.length() == 0 {
      s.status = "复制失败（烧入没成）"
      shot.status = "贴图复制失败"
      return
    }
    let mut failed = false
    @native-common.native_clipboard_set_png(png) catch {
      _ => failed = true
    }
    s.status = if failed {
      "复制失败（剪贴板写不进去）"
    } else {
      "已复制图片（\{s.hist.count()} 条标注）"
    }
    shot.status = s.status
    if !failed {
      println("pin copied(png) \{png.length()}B annots=\{s.hist.count()}")
    }
    face.repaint()
  }
  let pin_save = fn(s : PinSession) -> Unit raise @moonui.UiError {
    let png = pin_bake(s)
    if png.length() == 0 {
      s.status = "保存失败（烧入没成）"
      shot.status = "贴图保存失败"
      return
    }
    let path = shot_path()
    let mut failed = false
    @moonui.Fs::write_bytes_atomic(path, png) catch {
      _ => failed = true
    }
    if failed {
      s.status = "保存失败（路径不可写）"
      shot.status = s.status
    } else {
      record_recent(path, png)
      s.status = "已保存：\{path}"
      shot.status = "贴图已保存：\{path}"
      println("pin saved \{png.length()}B annots=\{s.hist.count()} -> \{path}")
    }
    face.repaint()
  }
  let pin_close = fn(s : PinSession) -> Unit raise @moonui.UiError {
    forget_pin(s.win)
    s.win.close()
    shot.status = "已关闭贴图（剩 \{pin_count()} 张）"
    face.repaint()
  }
  // 建一张贴图窗。`bytes` 是已经烧好的 PNG（与存盘/复制同一条 `bake_target`
  // 口径，标注一起带过去）；`(px, py)` 是屏幕逻辑坐标。
  // 自引用槽：贴图切分/拼合会由工具栏动作再开出新的贴图窗，而 `create_pin`
  // 在定义里就要能用自己（MoonBit 的 `let` 闭包不是递归的），先放一个空槽，
  // 定义完再填回去。
  let create_box : Array[
    (Bytes, Double, Double, Double, Double) -> Unit raise @moonui.UiError,
  ] = []
  let create_pin = fn(
    bytes : Bytes,
    px : Double,
    py : Double,
    pw : Double,
    ph : Double,
  ) -> Unit raise @moonui.UiError {
    pin_seq = pin_seq + 1
    let pin = app.create_window(
      "Moon Shot 贴图 #\{pin_seq}",
      @moonui.LogicalSize(pw, ph),
    )
    // 无边框 + 无阴影（`T435` 的窗口形态）：贴图窗只要内容本身。
    @native-common.native_window_set_frameless(pin.handle(), true) catch {
      _ => ()
    }
    pin.set_size(@moonui.LogicalSize(pw, ph))
    pin.set_position(@moonui.LogicalPoint(px, py))
    @native-common.native_window_set_level(pin.handle(), 1) catch {
      _ => ()
    }
    // 拖动带 = 0（`T462`）：整窗背景拖动会和"画一笔"抢鼠标。移动改由
    // 「移动」工具 + 全局光标差值搬窗，三端同一份逻辑。
    pin.set_drag_band(0.0) catch {
      _ => ()
    }
    let image_h = maxf(ph - PIN_BAR_H, 1.0)
    let iw = if bytes.length() >= 24 { be32(bytes, 16) } else { 0 }
    let ih = if bytes.length() >= 24 { be32(bytes, 20) } else { 0 }
    // 图走原生 Image 控件（方向/解码归平台）；标注自绘面压在上面。
    let image_widget = @moonui.Widget::image(b)
    image_widget.set_image_bytes(bytes) catch {
      _ => ()
    }
    image_widget.set_fit(@moonui.Fit::Contain) catch {
      _ => ()
    }
    image_widget.set_expand(true) catch {
      _ => ()
    }
    let canvas = @moonui.Widget::custom(
      b,
      @moonui.LogicalSize(pw, image_h),
      fn(dl, env) {
        match pin_index(pin.handle()) {
          Some(i) => paint_pin_edit(dl, env, pins[i])
          None => ()
        }
      },
      focusable=true,
    )
    canvas.set_expand(true) catch {
      _ => ()
    }
    let stack = @moonui.Widget::stack(b, [image_widget, canvas])
    stack.set_expand(true) catch {
      _ => ()
    }
    let bar = @moonui.Widget::custom(b, @moonui.LogicalSize(pw, PIN_BAR_H), fn(
      dl,
      env,
    ) {
      match pin_index(pin.handle()) {
        Some(i) => paint_pin_bar(dl, env, pins[i], shot.theme)
        None => ()
      }
    })
    let content = @moonui.Widget::column(b, 0.0, [stack, bar])
    content.set_expand(true) catch {
      _ => ()
    }
    pin.set_content(content)
    // 先落会话：绘制回调与事件处理都靠句柄找回它。
    pins.push(PinSession::{
      win: pin,
      canvas,
      bar,
      pw,
      ph,
      png: bytes,
      img: decode_png(bytes),
      iw,
      ih,
      scale,
      tool: Tool::Select,
      keymap: shot.keymap,
      color: shot.style_color,
      width: shot.style_width,
      font: shot.style_font,
      hist: History::new(),
      pending: None,
      pen_pts: [],
      bubble: None,
      edit: None,
      drag: PinDrag::Idle,
      status: "",
      sel: [],
      sel_bases: [],
      parts: 2,
      close_armed: false,
    })
    sync_pin_rows()
    // 工具栏动作：工具/样式只动会话；保存、复制、关闭走与主窗口同一条出图
    // 与窗口动作。
    let do_action = fn(
      i : Int32,
      act : PinAction,
    ) -> Unit raise @moonui.UiError {
      let s = pins[i]
      // 有标注时「关」要按两次：第一次只提示，防手滑把画好的标注一起丢掉。
      if act is PinAction::Close && s.hist.count() > 0 && !s.close_armed {
        s.close_armed = true
        s.status = "再点一次「关」确认关闭（\{s.hist.count()} 条标注）"
        s.bar.repaint() catch {
          _ => ()
        }
        return
      }
      s.close_armed = false
      match act {
        PinAction::Close => {
          pin_close(s)
          return
        }
        _ => ()
      }
      match act {
        PinAction::UseTool(t) => {
          s.tool = t
          s.pending = None
          s.drag = PinDrag::Idle
          s.sel = []
          s.sel_bases = []
          s.status = "工具：\{t.label()}"
        }
        PinAction::Undo => {
          s.sel = []
          s.sel_bases = []
          s.status = if s.hist.undo() {
            "撤销（剩 \{s.hist.count()} 条）"
          } else {
            "没有可撤销的"
          }
        }
        PinAction::Redo => {
          s.sel = []
          s.sel_bases = []
          s.status = if s.hist.redo() {
            "重做（当前 \{s.hist.count()} 条）"
          } else {
            "没有可重做的"
          }
        }
        PinAction::CycleColor => {
          let n = style_colors().length()
          s.color = pin_cycle_next(s.color, n)
          s.status = "颜色 \{s.color + 1}/\{n}"
        }
        PinAction::CycleWidth =>
          if s.tool == Tool::Text {
            let n = text_fonts().length()
            s.font = pin_cycle_next(s.font, n)
            s.status = "字号 \{style_font_at(s.font).to_int()}pt"
          } else {
            let n = style_widths().length()
            s.width = pin_cycle_next(s.width, n)
            s.status = "线宽 \{style_width_at(s.tool, s.width, s.font).to_int()}pt"
          }
        PinAction::Split => {
          // 先烧入标注再切：切出来的每段都带着当下看到的标注。
          let png = pin_bake(s)
          let parts = if png.length() > 0 {
            split_png(png, s.parts)
          } else {
            []
          }
          if parts.length() < 2 {
            s.status = "切分失败（图太小或烧入没成）"
            s.canvas.repaint() catch {
              _ => ()
            }
            s.bar.repaint() catch {
              _ => ()
            }
          } else {
            let (px, py) = @native-common.native_window_position(pin.handle()) catch {
              _ => (0, 0)
            }
            let lx = px.to_double() / scale
            let ly = py.to_double() / scale
            let old = s.win
            let mut k = 0
            for one in parts {
              let (bw, bh_img) = pin_size(
                png_w(one),
                png_h(one),
                scale,
                lw,
                maxf(lh - PIN_BAR_H, 96.0),
              )
              let (bx, by) = pin_cascade(
                lx,
                ly,
                bw,
                bh_img + PIN_BAR_H,
                k + 1,
                lw,
                lh,
              )
              create_box[0](one, bx, by, bw, bh_img + PIN_BAR_H)
              k = k + 1
            }
            shot.status = "已把贴图切成 \{parts.length()} 段"
            face.repaint() catch {
              _ => ()
            }
            forget_pin(old)
            old.close()
            return
          }
        }
        PinAction::Merge =>
          if pins.length() < 2 {
            s.status = "至少两张贴图才能拼合"
            s.bar.repaint() catch {
              _ => ()
            }
          } else {
            let pngs : Array[Bytes] = []
            let wins : Array[@moonui.Window[@native-common.NativeBackend]] = []
            let mut lx = 0.0
            let mut ly = 0.0
            let mut first = true
            for p in pins {
              pngs.push(pin_bake(p))
              wins.push(p.win)
              if first {
                let (px, py) = @native-common.native_window_position(
                  p.win.handle(),
                ) catch {
                  _ => (0, 0)
                }
                lx = px.to_double() / scale
                ly = py.to_double() / scale
                first = false
              }
            }
            let merged = join_pngs(pngs)
            if merged.length() == 0 {
              s.status = "拼合失败（图拼不起来）"
              s.bar.repaint() catch {
                _ => ()
              }
            } else {
              let (bw, bh_img) = pin_size(
                png_w(merged),
                png_h(merged),
                scale,
                lw,
                maxf(lh - PIN_BAR_H, 96.0),
              )
              create_box[0](merged, lx, ly, bw, bh_img + PIN_BAR_H)
              for w in wins {
                forget_pin(w)
                w.close()
              }
              shot.status = "已把 \{wins.length()} 张贴图拼成一张"
              face.repaint() catch {
                _ => ()
              }
              return
            }
          }
        PinAction::Copy => pin_copy(s)
        PinAction::Save => pin_save(s)
        PinAction::Close => ()
      }
      s.canvas.repaint() catch {
        _ => ()
      }
      s.bar.repaint() catch {
        _ => ()
      }
    }
    // 一个处理器挂在三个 target 上（图像面 / 工具栏 / 窗口）：一个事件只有
    // 一个 target，谁收到谁处理，不会重复落笔。工具栏的坐标在窗口底部，先
    // 换算成窗口坐标再统一分流。
    let pin_ev = fn(ev : @moonui.Event) -> Unit raise @moonui.UiError {
      match pin_index(pin.handle()) {
        None => ()
        Some(i) => {
          let s = pins[i]
          let target = @moonui.Event::target(ev)
          let in_bar = target == s.bar.target()
          let sz = pin.size() catch { _ => @moonui.LogicalSize(s.pw, s.ph) }
          let win_w = sz.width
          let img_h = maxf(sz.height - PIN_BAR_H, 1.0)
          match ev {
            @moonui.MouseDown(_, @moonui.Left, p, _mods) => {
              // 点哪都先给正在编辑的文字收尾（与主窗口同一条）。
              pin_text_commit(s)
              let (wx, wy) = if in_bar {
                (p.x, p.y + img_h)
              } else {
                (p.x, p.y)
              }
              if wy >= img_h {
                match pin_bar_hit(win_w, PIN_BAR_H, wx, wy - img_h) {
                  Some(act) => do_action(i, act)
                  None => ()
                }
              } else {
                // 画布上一动就解除「关」的待确认，避免隔了很久误触就关掉。
                s.close_armed = false
                let (ix, iy) = pin_view_to_image(
                  s.iw,
                  s.ih,
                  s.scale,
                  win_w,
                  img_h,
                  wx,
                  wy,
                )
                match s.tool {
                  Tool::Select => {
                    // 点中已有标注 → 选中/拖动；点空白 → 仍是搬窗。
                    let (_, _, k) = pin_fit(s.iw, s.ih, s.scale, win_w, img_h)
                    let tol = 7.0 / maxf(k, 0.001)
                    match pin_annot_at(s.hist.items(), ix, iy, tol) {
                      Some(j) => {
                        // 每次按下都刷新基准：上一次拖完的位置才是这一次的
                        // 起点，否则再拖会跳回第一次按下时的位置。
                        s.sel = [j]
                        s.sel_bases = [s.hist.items()[j]]
                        s.drag = PinDrag::MovingAnnots(ix, iy)
                        s.status = "已选中 1 条 · 拖动移动 · Delete 删除"
                        s.canvas.repaint() catch {
                          _ => ()
                        }
                        s.bar.repaint() catch {
                          _ => ()
                        }
                      }
                      None => {
                        if s.sel.length() > 0 {
                          s.sel = []
                          s.sel_bases = []
                          s.canvas.repaint() catch {
                            _ => ()
                          }
                          s.bar.repaint() catch {
                            _ => ()
                          }
                        }
                        // 平台能接管交互式拖动（Linux 的合成器 move）就交给它；
                        // mac / Windows 返 false，继续走全局光标差值搬窗。
                        if !(@native-common.native_window_begin_move(
                            pin.handle(),
                          ) catch {
                            _ => false
                          }) {
                          match @native-common.native_mouse_global() {
                            Some((gx, gy)) => {
                              let (w0x, w0y) = @native-common.native_window_position(
                                pin.handle(),
                              ) catch {
                                _ => (0, 0)
                              }
                              s.drag = PinDrag::Moving(gx, gy, w0x, w0y)
                            }
                            None => ()
                          }
                        }
                      }
                    }
                  }
                  Tool::Text => pin_text_start(s, ix, iy)
                  Tool::Number => {
                    let n = s.hist.next_number()
                    s.hist.push(
                      Annot::badge(n, ix, iy, style_color_at(s.tool, s.color)),
                    )
                    s.status = "已加序号 \{n}"
                    s.canvas.repaint() catch {
                      _ => ()
                    }
                  }
                  _ => {
                    let color = style_color_at(s.tool, s.color)
                    let width = style_width_at(s.tool, s.width, s.font)
                    s.drag = PinDrag::Drawing(ix, iy)
                    s.pen_pts = [(ix, iy)]
                    s.pending = Some(
                      Annot::shape(s.tool, ix, iy, ix, iy, color, width),
                    )
                    s.canvas.repaint() catch {
                      _ => ()
                    }
                  }
                }
              }
            }
            @moonui.MouseMove(_, p) => {
              let (wx, wy) = if in_bar {
                (p.x, p.y + img_h)
              } else {
                (p.x, p.y)
              }
              match s.drag {
                PinDrag::Moving(gx, gy, w0x, w0y) =>
                  match @native-common.native_mouse_global() {
                    Some((nx, ny)) => {
                      // 光标是全局**逻辑**点，窗口原点是**物理**像素：
                      // 2x 屏上不乘 scale 会只走一半。
                      let dx = ((nx - gx).to_double() * scale).to_int()
                      let dy = ((ny - gy).to_double() * scale).to_int()
                      @native-common.native_window_set_position(
                        pin.handle(),
                        w0x + dx,
                        w0y + dy,
                      ) catch {
                        _ => ()
                      }
                    }
                    None => ()
                  }
                PinDrag::MovingAnnots(x0, y0) => {
                  let (ix, iy) = pin_view_to_image(
                    s.iw,
                    s.ih,
                    s.scale,
                    win_w,
                    img_h,
                    wx,
                    wy,
                  )
                  let dx = ix - x0
                  let dy = iy - y0
                  if s.sel.length() == s.sel_bases.length() {
                    let mut si = 0
                    while si < s.sel.length() {
                      let idx = s.sel[si]
                      if idx >= 0 && idx < s.hist.count() {
                        let _ = s.hist.replace_at(
                          idx,
                          s.sel_bases[si].translated(dx, dy),
                        )
                      }
                      si = si + 1
                    }
                  }
                  s.canvas.repaint() catch {
                    _ => ()
                  }
                }
                PinDrag::Drawing(x0, y0) => {
                  let (ix, iy) = pin_view_to_image(
                    s.iw,
                    s.ih,
                    s.scale,
                    win_w,
                    img_h,
                    wx,
                    wy,
                  )
                  if s.tool == Tool::Pen ||
                    s.tool == Tool::Highlighter ||
                    s.tool == Tool::MosaicBrush {
                    if s.pen_pts.length() > 0 {
                      let (lx, ly) = s.pen_pts[s.pen_pts.length() - 1]
                      let dx = ix - lx
                      let dy = iy - ly
                      if (dx * dx + dy * dy).sqrt() >= 1.5 {
                        s.pen_pts.push((ix, iy))
                      }
                    }
                    s.pending = Some(
                      Annot::stroke(
                        s.tool,
                        s.pen_pts,
                        style_color_at(s.tool, s.color),
                        style_width_at(s.tool, s.width, s.font),
                      ),
                    )
                  } else {
                    s.pending = Some(
                      Annot::shape(
                        s.tool,
                        x0,
                        y0,
                        ix,
                        iy,
                        style_color_at(s.tool, s.color),
                        style_width_at(s.tool, s.width, s.font),
                      ),
                    )
                  }
                  s.canvas.repaint() catch {
                    _ => ()
                  }
                }
                PinDrag::Idle => ()
              }
            }
            @moonui.MouseUp(_, @moonui.Left, p, _) => {
              let (wx, wy) = if in_bar {
                (p.x, p.y + img_h)
              } else {
                (p.x, p.y)
              }
              match s.drag {
                PinDrag::Drawing(x0, y0) => {
                  let (ix, iy) = pin_view_to_image(
                    s.iw,
                    s.ih,
                    s.scale,
                    win_w,
                    img_h,
                    wx,
                    wy,
                  )
                  let a = if s.tool == Tool::Pen ||
                    s.tool == Tool::Highlighter ||
                    s.tool == Tool::MosaicBrush {
                    Annot::stroke(
                      s.tool,
                      dedupe(s.pen_pts, 1.5),
                      style_color_at(s.tool, s.color),
                      style_width_at(s.tool, s.width, s.font),
                    )
                  } else {
                    Annot::shape(
                      s.tool,
                      x0,
                      y0,
                      ix,
                      iy,
                      style_color_at(s.tool, s.color),
                      style_width_at(s.tool, s.width, s.font),
                    )
                  }
                  if s.tool == Tool::SpeechBubble {
                    if a.x1 - a.x0 >= 8.0 && a.y1 - a.y0 >= 8.0 {
                      s.bubble = Some(a)
                      let (tx, ty) = bubble_text_anchor(a, TEXT_FONT)
                      pin_text_start(s, tx, ty)
                      s.status = "输入气泡正文…"
                    } else {
                      s.status = "气泡太小，重新拖一次"
                    }
                  } else if a.is_meaningful() {
                    s.hist.push(a)
                    s.status = "已加 \{s.tool.label()}"
                  } else {
                    s.status = "太短，没记入"
                  }
                  s.pending = None
                  s.pen_pts = []
                  s.drag = PinDrag::Idle
                  s.canvas.repaint() catch {
                    _ => ()
                  }
                  s.bar.repaint() catch {
                    _ => ()
                  }
                }
                PinDrag::Moving(_, _, _, _) => {
                  s.drag = PinDrag::Idle
                  s.canvas.repaint() catch {
                    _ => ()
                  }
                }
                PinDrag::MovingAnnots(_, _) => {
                  s.drag = PinDrag::Idle
                  s.status = "已移动 \{s.sel.length()} 条标注"
                  s.canvas.repaint() catch {
                    _ => ()
                  }
                  s.bar.repaint() catch {
                    _ => ()
                  }
                }
                PinDrag::Idle => ()
              }
            }
            // 双击关窗只认图像区的空白处：工具栏、画着图、有选中时都不关。
            @moonui.DoubleClick(_) =>
              if !in_bar && s.tool == Tool::Select && s.sel.length() == 0 {
                pin_close(s)
              }
            @moonui.Scroll(_, d) =>
              if d.y != 0.0 {
                let factor = if d.y > 0.0 { 1.1 } else { 1.0 / 1.1 }
                let cur = pin.size() catch {
                  _ => @moonui.LogicalSize(s.pw, s.ph)
                }
                let cur_img_h = maxf(cur.height - PIN_BAR_H, 1.0)
                let (nw, nh) = pin_zoom(
                  cur.width,
                  cur_img_h,
                  factor,
                  lw,
                  maxf(lh - PIN_BAR_H, 96.0),
                )
                pin.set_size(@moonui.LogicalSize(nw, nh + PIN_BAR_H)) catch {
                  _ => ()
                }
                note_pin_size(pin, nw, nh + PIN_BAR_H)
                s.canvas.set_custom_size(@moonui.LogicalSize(nw, nh)) catch {
                  _ => ()
                }
                s.bar.set_custom_size(@moonui.LogicalSize(nw, PIN_BAR_H)) catch {
                  _ => ()
                }
                s.status = "贴图缩放：\{nw.to_int()}×\{nh.to_int()}"
                s.canvas.repaint() catch {
                  _ => ()
                }
                s.bar.repaint() catch {
                  _ => ()
                }
              }
            @moonui.KeyDown(_, kp) => {
              s.close_armed = false
              let k = kp.key
              let mod = kp.meta || kp.ctrl
              if s.edit is Some(e) {
                if k == "Escape" {
                  pin_text_cancel(s)
                } else if (k == "Enter" || k == "Return") && !kp.shift {
                  pin_text_commit(s)
                } else if (k == "Enter" || k == "Return") && kp.shift {
                  // Shift+Enter 换行（`T463`）：气泡框仍是单行，不接换行。
                  if s.bubble is None {
                    e.insert("\n")
                    if e.proxy {
                      @native-common.window_ime_set_state(
                        s.win.handle(),
                        e.text,
                        e.caret,
                      )
                    }
                    s.canvas.repaint() catch {
                      _ => ()
                    }
                  }
                } else if !e.proxy {
                  if k == "Backspace" || k == "Delete" {
                    e.backspace()
                    s.canvas.repaint() catch {
                      _ => ()
                    }
                  } else {
                    match key_char(k) {
                      Some(c) => {
                        e.insert(c)
                        s.canvas.repaint() catch {
                          _ => ()
                        }
                      }
                      None => ()
                    }
                  }
                }
              } else if s.sel.length() > 0 &&
                (k == "Delete" || k == "Backspace") {
                let n = s.sel.length()
                let mut si = n - 1
                while si >= 0 {
                  let idx = s.sel[si]
                  if idx >= 0 && idx < s.hist.count() {
                    let _ = s.hist.remove_at(idx)
                  }
                  si = si - 1
                }
                s.sel = []
                s.sel_bases = []
                s.status = "已删除 \{n} 条标注"
                s.canvas.repaint() catch {
                  _ => ()
                }
                s.bar.repaint() catch {
                  _ => ()
                }
              } else if s.sel.length() > 0 &&
                (k == "Left" || k == "Right" || k == "Up" || k == "Down") {
                let step = if kp.shift { 10.0 } else { 1.0 }
                let (dx, dy) = if k == "Left" {
                  (-step, 0.0)
                } else if k == "Right" {
                  (step, 0.0)
                } else if k == "Up" {
                  (0.0, -step)
                } else {
                  (0.0, step)
                }
                let items = s.hist.items()
                let mut si = 0
                while si < s.sel.length() {
                  let idx = s.sel[si]
                  if idx >= 0 && idx < items.length() {
                    let _ = s.hist.replace_at(
                      idx,
                      items[idx].translated(dx, dy),
                    )
                  }
                  si = si + 1
                }
                s.status = "微调 \{s.sel.length()} 条（\{step.to_int()}pt）"
                s.canvas.repaint() catch {
                  _ => ()
                }
                s.bar.repaint() catch {
                  _ => ()
                }
              } else if k == "+" || k == "=" {
                s.parts = split_clamp_n(s.parts + 1)
                s.status = "切分 \{s.parts} 段（点「切分」执行）"
                s.bar.repaint() catch {
                  _ => ()
                }
              } else if k == "-" || k == "_" {
                s.parts = split_clamp_n(s.parts - 1)
                s.status = "切分 \{s.parts} 段（点「切分」执行）"
                s.bar.repaint() catch {
                  _ => ()
                }
              } else if k == "Escape" {
                if s.sel.length() > 0 {
                  s.sel = []
                  s.sel_bases = []
                  s.status = "已取消选择"
                  s.canvas.repaint() catch {
                    _ => ()
                  }
                  s.bar.repaint() catch {
                    _ => ()
                  }
                } else {
                  pin_close(s)
                }
              } else if mod && (k == "z" || k == "Z") {
                let ok = if kp.shift { s.hist.redo() } else { s.hist.undo() }
                s.sel = []
                s.sel_bases = []
                s.status = if ok {
                  "当前 \{s.hist.count()} 条标注"
                } else if kp.shift {
                  "没有可重做的"
                } else {
                  "没有可撤销的"
                }
                s.canvas.repaint() catch {
                  _ => ()
                }
                s.bar.repaint() catch {
                  _ => ()
                }
              } else if mod && (k == "y" || k == "Y") {
                let ok = s.hist.redo()
                s.sel = []
                s.sel_bases = []
                s.status = if ok {
                  "当前 \{s.hist.count()} 条标注"
                } else {
                  "没有可重做的"
                }
                s.canvas.repaint() catch {
                  _ => ()
                }
                s.bar.repaint() catch {
                  _ => ()
                }
              } else if mod && (k == "s" || k == "S") {
                pin_save(s)
              } else if mod && (k == "c" || k == "C") {
                pin_copy(s)
              } else {
                match s.keymap.resolve(k, false, kp.shift) {
                  Some(act) =>
                    match act.tool() {
                      Some(t) => {
                        s.tool = t
                        s.pending = None
                        s.drag = PinDrag::Idle
                        s.sel = []
                        s.sel_bases = []
                        s.status = "工具：\{t.label()}"
                        s.canvas.repaint() catch {
                          _ => ()
                        }
                        s.bar.repaint() catch {
                          _ => ()
                        }
                      }
                      None => ()
                    }
                  None => ()
                }
              }
            }
            _ => ()
          }
        }
      }
    }
    let _ = canvas.on_any(pin_ev)
    let _ = bar.on_any(pin_ev)
    let _ = app.on_event(pin.target(), pin_ev)
    pin.show()
    // 图上屏可能要异步解码（与底图控件同一条），补一拍重绘，免得第一帧是空底。
    let t = @moonui.Ticker()
    let start = @native-common.native_time_ms()
    let _ = app.post_animation(t, 60, fn(_f) -> Bool {
      if @native-common.native_time_ms() - start < 150 {
        return true
      }
      canvas.repaint() catch {
        _ => ()
      }
      false
    })
  }
  create_box.push(create_pin)
  // `P`：把"当前这张图"钉成贴图。走 `bake_target`（与存盘/复制同一条口径），
  // 贴回选区位置；连按几张按 24pt 级联，不原样叠在一起。
  let pin_now = fn() raise @moonui.UiError {
    if shot.image.length() == 0 {
      shot.status = "贴图失败（没有可贴的图）"
      face.repaint()
      return
    }
    let png = bake_target()
    if png.length() == 0 {
      shot.status = "贴图失败（烧入没成）"
      face.repaint()
      return
    }
    let iw = if png.length() >= 24 { be32(png, 16) } else { 0 }
    let ih = if png.length() >= 24 { be32(png, 20) } else { 0 }
    // 图像区先按可见区减去工具栏来算；窗口高 = 图像高 + 工具栏。
    let (bw, image_h) = pin_size(iw, ih, scale, lw, maxf(lh - PIN_BAR_H, 96.0))
    let bh = image_h + PIN_BAR_H
    // 贴回选区左上角（用户刚看过那里）；没选区就落原点附近。
    let (rx, ry) = if shot.has_region {
      (shot.rect.x0, shot.rect.y0)
    } else {
      (0.0, 0.0)
    }
    let (bx, by) = pin_place(rx, ry, bw, bh, lw, lh)
    let n = pin_count()
    let (px, py) = if n == 0 {
      (bx, by)
    } else {
      pin_cascade(bx, by, bw, bh, n, lw, lh)
    }
    create_pin(png, px, py, bw, bh)
    shot.status = "已贴图 #\{(n + 1)}：\{bw.to_int()}×\{image_h.to_int()} @ \{px.to_int()},\{py.to_int()}"
    // 读数：贴图这条链在无人值守跑里唯一可核对的就是这几样。
    println(
      "pinned #\{(n + 1)} \{bw.to_int()}x\{image_h.to_int()} at=\{px.to_int()},\{py.to_int()} bytes=\{png.length()} pins=\{pin_count()}",
    )
    face.repaint()
  }
  // ---- 文字编辑会话（`T434`）----
  //
  // 架构决策：**不覆盖原生 `TextInput`，也不自己实现 IME**，直接用框架已有的
  // 「画布输入法代理」（`T375` 的 `canvas_ime_*`）。AppKit 与 GTK 已经把组合、
  // 候选窗定位、字符插入做完了，代理是它的薄壳；自己写 `NSTextInputClient`
  // 等于三端各写一遍，覆盖一只原生 `TextInput` 则会引入第二份文本账（控件一份、
  // 烧入再读一份）与看不见的系统边框。
  //
  // 降级：代理建不出来（Windows 的中性桩 / 抢焦点失败）时退回裸键编辑，只吃
  // 长度 1 的键名（ASCII），状态栏如实写"无输入法"。
  let text_commit = fn() -> Unit raise @moonui.UiError {
    match shot.edit {
      None => ()
      Some(e) => {
        if e.proxy {
          // 收尾前再读一次代理：泵是 33ms 一拍，Enter 之前那颗键可能还在代理
          // 里没被镜像过来。不补这一下，最后一个字会丢——而这种丢字只有用户
          // 自己会发现。
          let _ = e.mirror(
            @native-common.window_ime_text(win_shot.handle()),
            @native-common.window_ime_marked(win_shot.handle()),
            @native-common.window_ime_caret(win_shot.handle()),
          )
          @native-common.window_ime_end(win_shot.handle())
        }
        match shot.bubble {
          Some(b) => {
            // 气泡（`T451`）：正文写进框里。空正文 = 空气泡，连同框一起丢掉
            // （落一块白框比"没落下"更让人困惑）。
            shot.bubble = None
            if e.text.length() > 0 {
              shot.hist.push(Annot::{ ..b, text: e.text, })
              shot.status = "已加气泡（\{e.text.length()} 字）"
            } else {
              shot.status = "空气泡，没落下"
            }
          }
          None =>
            match e.to_annot(styled_color(shot, Tool::Text)) {
              Some(a) => {
                shot.hist.push(a)
                shot.status = "已加文字（\{a.text.length()} 字）"
              }
              None => shot.status = "空文字，没落下"
            }
        }
        shot.edit = None
        shot.saved = false
        face.repaint()
      }
    }
  }
  let text_cancel = fn() -> Unit raise @moonui.UiError {
    match shot.edit {
      None => ()
      Some(e) => {
        if e.proxy {
          @native-common.window_ime_end(win_shot.handle())
        }
        shot.edit = None
        // 取消文字也一并丢掉悬着的气泡框（`T451`）：留下一个没有正文的白框
        // 是最糟的中间态——既不是用户要的，也不在历史里，撤销还撤不掉。
        shot.bubble = None
        shot.status = "已取消这段文字"
        face.repaint()
      }
    }
  }
  let text_start = fn(x : Double, y : Double) -> Unit raise @moonui.UiError {
    // 输入法代理挂在**覆盖窗**上（`T470`）：文字工具只存在于截图页，那只窗
    // 才是键盘焦点所在。进程只有一个 IME 槽，焦点切到主设置窗时槽就跟着走。
    let handle = win_shot.handle()
    // 字号在会话开始那一刻定死（`T459`）：编辑中再改会让已打的那截与后面的
    // 字两个大小。代理框是**客户区物理像素、左上原点**（与 `canvas_*` 同尺），
    // 逻辑坐标必须乘 scale；宽度只决定候选窗水平位置，给一个字宽就够。
    let size = styled_font(shot)
    let font_px = maxi(8, (size * scale + 0.5).to_int())
    let line_px = maxi(8, (size * TEXT_LINE * scale + 0.5).to_int())
    let rc = @native-common.window_ime_begin(
      handle,
      (x * scale).to_int(),
      (y * scale).to_int(),
      font_px,
      line_px,
      font_px,
    )
    // 0 = 代理接管；-3 = 这台机器没有代理（Windows 的中性桩）；-1/-4 = 窗口
    // 无效 / 抢焦点失败。后三种都退回裸键编辑——能打 ASCII 也比"点了没反应"好。
    let proxy = rc == 0
    if proxy {
      // 代理每窗一只、`end` 只 resign **不清文本**（见 adapter.h 段注）：不主动
      // 清空的话，新会话一开就会读到上一段文字。
      @native-common.window_ime_set_state(handle, "", 0)
    }
    shot.edit = Some(
      TextEdit::new(
        x,
        y,
        proxy,
        size,
        align=styled_align(shot),
        bold=styled_bold(shot),
        italic=styled_italic(shot),
      ),
    )
    shot.status = if proxy {
      "输入文字…"
    } else {
      "输入文字（无输入法：仅 ASCII）"
    }
    face.repaint()
  }
  // ---- 切页（`T469`）----
  //
  // 两页共用一只窗、一棵内容树、一份 `face`。切页只改窗口形态再重画，内容树
  // 不销毁。`bg`（底图 Image 控件）只在截图页露面——主设置页底下是 `face`
  // 自己铺的实色背景，底图盖上去会露出整屏截图。
  //
  // 形态账（每一条都有它对应的一页）：
  //   frameless   截图页开（整屏覆盖）/ 主页面关（要标题栏，关闭钮就是"收进
  //               托盘"的手势）
  //   movable     截图页关（`T437` 系统手势能把覆盖窗拖走）/ 主页面开
  //   level       截图页 2（screenSaver 级）/ 主页面 0（normal）
  //   size/pos    截图页整屏 / 主页面 440×520 居中
  //   dock        `T466`/`T469` Dock 图标：截图页摘、主页面挂
  //   bg visible  截图页显示 / 主页面隐藏
  //
  // 两个闭包必须定义在 `face.on_any` 之前：主页面点「开始截图」/右键回主页
  // 都要切页；托盘「截取」与全局热键都走 `recapture()`，它内部也要
  // `loupe_bolt`（已在上文）。
  let recapture_ticker = @moonui.Ticker()
  let mut recapturing = false
  // mac 上按显示器抓屏只排除**覆盖窗**（`T470` 新 ABI）：主设置窗与贴图窗
  // 都是"用户桌面的一部分"，Snow Shot 的快捷键截图同样拍得到自己的主界面。
  // 不藏窗还有一条老理由（`T469` 补修⑤）：藏掉 Accessory 应用的最后一只窗会
  // 让进程失活、macOS 切回别的 Space，抓屏就抓到别的虚拟桌面。Windows/Linux
  // 的抓屏没有排除档，仍按老路藏覆盖窗再抓。
  let capture_excludes_own = @native-common.native_host_platform() == 1 &&
    display_index >= 0
  let recapture = fn() -> Unit raise @moonui.UiError {
    if recapturing {
      return
    }
    recapturing = true
    // 截图口径（`T491`）：重抓是给截图层换底图，按「截图包含鼠标」设。
    let _ = @native-common.native_screen_capture_cursor(settings.shot_cursor)
    shot.status = "重抓中…"
    face.repaint()
    if !capture_excludes_own {
      win_shot.hide()
    }
    let start = @native-common.native_time_ms()
    let _ = app.post_animation(recapture_ticker, 60, fn(
      _f,
    ) -> Bool raise @moonui.UiError {
      if !capture_excludes_own {
        if @native-common.native_time_ms() - start < 180 {
          return true
        }
      }
      // 一次把**所有**屏幕快照下来（`T440` 补 ③）：之后跨屏只换 `caps` 里的
      // 图，不再为每次跨屏付一次同步抓屏。
      let bytes = snapshot_all()
      if !capture_excludes_own {
        win_shot.show()
      }
      recapturing = false
      if bytes.length() == 0 {
        shot.status = "重抓失败（授权 / 区域无效；仍是旧图）"
      } else {
        shot.image = bytes
        shot.full = bytes
        shot.from_capture = true
        shot.img = decode_png(bytes)
        // 底图 Image 控件也得跟着换（`T470`）。之前只换 `shot.img`，控件还停在
        // 启动那张——画布上看到的与新抓的差一屏。
        bg.set_image_bytes(bytes) catch {
          _ => ()
        }
        shot.iw = if bytes.length() >= 24 { be32(bytes, 16) } else { 0 }
        shot.ih = if bytes.length() >= 24 { be32(bytes, 20) } else { 0 }
        shot.status = "热键重抓：\{shot.iw}×\{shot.ih}（\{bytes.length()}B）"
        println(
          "HOTKEY_RECAPTURE bytes=\{bytes.length()} img=\{shot.iw}x\{shot.ih} disp=\{display_index}",
        )
      }
      // 底图换了：放大镜的取样源与条宽都跟着换，重摆一次再整面重画。
      loupe_bolt() catch {
        _ => ()
      }
      face.repaint()
      // 抓完才亮覆盖窗（`T470`）：先把当前桌面抓成底图，再把整屏无边框窗压
      // 上去。反过来的话，覆盖窗显示的那一帧里主设置窗已经在自己底图里了，
      // 但顺序无关紧要——排除集合里只有覆盖窗本身。
      if shot.mode is ShotPage {
        // 遮罩先亮、覆盖窗后亮：`show()` 会抢 key，覆盖窗最后亮就把键盘焦点
        // 收回来（`set_masks` 内部已经按这个顺序做过一次）。
        set_masks(true)
      }
      false
    })
  }
  // 进截图层（`T470`）：切模式、重抓一帧、亮覆盖窗。主设置窗**不藏**——它就
  // 是用户要拍进来的那只窗。
  let enter_capture = fn() -> Unit raise @moonui.UiError {
    if shot.mode is ShotPage {
      return
    }
    shot.mode = ShotPage
    shot.status = ""
    // 每次进截图层都从**干净会话**开始：上一次画到一半按 Esc 退出（或保存后
    // 回主页再进）时，历史里的箭头/矩形还挂在 `shot.hist` 上，重进就会被
    // 重新画出来——用户看到的是"上次的涂鸦又冒出来了"。底图另由 `recapture`
    // 重抓；这里清的是会话状态（历史 / 正在画的 / 选中集 / 文字编辑 / 手势 /
    // 选区 / 面板）。工具与样式是用户偏好，保留。
    shot.hist = History::new()
    shot.pending = None
    shot.pen_pts = []
    shot.sel = []
    shot.sel_bases = []
    shot.sel_preview = Rect::new(0.0, 0.0, 0.0, 0.0)
    shot.bubble = None
    shot.edit = None
    shot.drag = Drag::Idle
    shot.tool = Tool::Select
    shot.has_region = false
    shot.auto = false
    shot.anim = None
    shot.saved = false
    shot.baked = false
    shot.settings_open = false
    shot.recent_open = false
    shot.pinmgr_open = false
    shot.split.open = false
    shot.wm_typing = false
    // 窗口列表在建窗之后才存在，进图层时重查一次（`T471`）。
    refresh_windows()
    println("MODE capture")
    recapture()
  }
  // 回主设置页（`T470`）：撤覆盖窗、亮主窗。保存收尾、Esc、右键、托盘「设置」
  // 都走这条。
  let exit_capture = fn() -> Unit raise @moonui.UiError {
    // 录制中离开截图层：先按当下选区收尾保存，不把会话悬空带走。
    rec_stop_slot()
    shot.mode = MainPage
    shot.status = ""
    win_shot.hide()
    set_masks(false)
    win_main.show()
    // 回到主设置页就把 Dock 图标补回来（补修⑨：主窗口在 ↔ 图标在）。
    app.set_dock_visible(true) catch {
      _ => ()
    }
    main_face.repaint()
    println("MODE main")
  }
  // 实现就位：保存收尾（`finish`，定义在形态量之前）走占位槽。其余调用点
  // 直接调上面的 `exit_capture`。
  leave_capture_slot = exit_capture
  // 应用内录屏（`T464`）：⌘R 起录。**录制中整屏覆盖窗是藏起来的**——那一窗
  // 盖的是启动快照 + 选区边框的静态画面，留着它用户看不见也点不到真实桌面
  // （实测被当成"录屏时画面不动"）。藏起来之后录的是真桌面，三端都干净
  // （不再依赖 `capture_excludes_own` 那条 mac 独有的窗口排除）；停止入口是
  // 托盘第一项「停止录制」（菜单随录制状态重建）与全局热键，都是盖窗之外
  // 的通道。节拍用**另一只** Ticker：`post_animation` 在同一只 ticker 上只认
  // 一条链。一条链两段——录制中抓帧；停止后每拍解码 + 裁剪**一帧**再报进度。
  // 编码放节拍链而不是按键回调里：全屏一帧 8M 像素，十几帧挤在一次回调里，
  // 主线程一卡就是好几秒（真机上按停止会看到鼠标转圈）。
  let rec_ticker = @moonui.Ticker()
  // 编码态：`rec_enc` = 停下来的会话（帧还挂在上面，从尾部弹）；其余是
  // rec_stop 定下的裁剪参数与攒好的 RGBA 帧。`None` = 没有编码在跑。
  let mut rec_enc : RecSession? = None
  let enc_rgba : Array[Bytes] = []
  // GIF 录制中已压好的每帧 LZW 块（`T464`）：非空时停止只拼容器。
  let enc_blocks : Array[Bytes] = []
  let mut enc_w = 0
  let mut enc_h = 0
  let mut enc_x = 0
  let mut enc_y = 0
  let mut enc_cw = 0
  let mut enc_ch = 0
  let mut enc_delay = 1
  // 录屏降采样倍数：Retina 整屏（宽 ≥1920 物理像素）按逻辑分辨率落盘，
  // 体积约 1/4、编码快约 4 倍；小区块保持原分辨率。
  let mut enc_ds = 1
  // 帧去重（`T464`）：与上一拍逐字节相同的画面并进上一帧时长，不重复编码。
  // 屏幕录制里静态画面很常见（实测一段 11 帧的录屏只有 4 帧不同），
  // 这一步同时省体积和编码时间。
  let mut enc_last : Bytes = b""
  // 上一张**已收下**的帧 PNG（`T464`）：与 `enc_last` 同一含义，但比的是压缩
  // 字节而不是解出来的 RGBA。静态桌面上相邻两帧的 PNG 常常逐字节相同，先比
  // 它就能跳过整帧解码——13 秒录屏 45 帧里常态只有几帧真有变化。
  let mut enc_last_png : Bytes = b""
  let enc_durs : Array[Int32] = []
  // H.264 同步帧标记（与 `enc_rgba` 一一对应，只给 `mp4_encode_h264` 用）。
  let enc_keys : Array[Bool] = []
  // H.264 编码会话（macOS VideoToolbox）。0 = 本段不走 H.264：GIF、非 mac，
  // 或建会话失败（落回 MJPEG）。
  let mut enc_vt : Int64 = 0
  // 落盘视频尺寸。H.264 的色度块要求偶数，走那条时会向下取偶；MJPEG 保持
  // 原尺寸（与旧行为一致）。
  let mut enc_ow = 0
  let mut enc_oh = 0
  // 下一个样本的时间戳（毫秒）。被去重 / 丢帧并进上一帧的拍也推进它，
  // 保证 H.264 的 PTS 与 stts 的时长同一条时间线。
  let mut enc_pts = 0
  let mut enc_done = 0
  // 编码进度的重绘节流：一次整面重绘是全屏量级（~40ms），进度条每 ~150ms
  // 刷一次就够，把时间留给解码。
  let mut enc_paint_ms = 0
  let _ = app.post_animation(rec_ticker, 50, fn(
    _f,
  ) -> Bool raise @moonui.UiError {
    // 第一段：录制中，按节拍抓整屏帧。
    match shot.rec {
      Some(s) => {
        let now = @native-common.native_time_ms()
        if now - s.last_ms >= s.interval {
          s.last_ms = now
          let bytes = if display_index >= 0 {
            // 录制中覆盖窗藏着；要排除的是浮条——它就在选区外侧，正常情况下
            // 也落在帧外，这里再兜一层（mac 的抓屏支持窗口排除）。
            let exclude = if capture_excludes_own {
              Some(win_hud.handle())
            } else {
              None
            }
            match s.cap {
              // 起录时锁定的选区：每帧只抓这一块（帧即最终画面）。
              Some(cap) =>
                @native-common.native_screen_capture_display_scaled(
                  display_index,
                  cap.x,
                  cap.y,
                  cap.w,
                  cap.h,
                  cap.out_w,
                  cap.out_h,
                  exclude~,
                )
              None => {
                // Retina 按逻辑分辨率抓（`T464`）：PNG 只有整尺寸的 1/4，
                // 之后解码与编码一起降；平台缺席时回落整尺寸并把 ds 改回 1。
                let scaled = if s.ds > 1 {
                  @native-common.native_screen_capture_display_scaled(
                    display_index,
                    0,
                    0,
                    pw,
                    ph,
                    (pw + s.ds - 1) / s.ds,
                    (ph + s.ds - 1) / s.ds,
                    exclude~,
                  )
                } else {
                  b""
                }
                if scaled.length() > 0 {
                  scaled
                } else {
                  if s.ds > 1 {
                    s.ds = 1
                  }
                  if capture_excludes_own {
                    @native-common.native_screen_capture_display_excluding_window(
                      display_index,
                      0,
                      0,
                      pw,
                      ph,
                      win_shot.handle(),
                    ) catch {
                      _ => b""
                    }
                  } else {
                    @native-common.native_screen_capture_display(
                      display_index, 0, 0, pw, ph,
                    )
                  }
                }
              }
            }
          } else {
            @native-common.native_screen_capture(0, 0, pw, ph)
          }
          if bytes.length() > 0 {
            s.frames.push(bytes)
            // GIF 增量编码（`T464`）：锁定选区时帧就是输出，直接压成 LZW
            // 块；停止时只剩拼容器。压不出来就置错，停止回落整批编码。
            if s.pre_on {
              let fw = png_w(bytes)
              let fh = png_h(bytes)
              let fast = @native-common.native_png_rgba_crop(
                bytes, 0, 0, fw, fh,
              )
              let rgba = if fast.length() == fw * fh * 4 {
                fast
              } else {
                gif_frame_rgba(bytes)
              }
              if rgba.length() == fw * fh * 4 {
                let idx = gif_indices(rgba, fw, fh)
                if idx.length() == fw * fh {
                  s.pre_blocks.push(gif_lzw(idx, 8))
                } else {
                  s.pre_err = true
                }
              } else {
                s.pre_err = true
              }
            }
          }
          let lock = match s.cap {
            Some(_) => "，选区已锁定"
            None => ""
          }
          shot.status = "录制中 \{rec_label(now - s.start_ms)}（托盘「停止录制」\{lock}）"
          // 覆盖窗录制时是藏着的（`rec_start`）：不重绘整屏，只刷浮条上的计时。
          hud_face.repaint()
        }
        return true
      }
      None => ()
    }
    // 第二段：停止后的编码。一拍里按 ~20ms 预算尽量多推几帧（单帧本来就
    // 慢时仍是一拍一帧），状态栏的进度照常画；`rec_enc` 置 None 才落封装
    // 那一步。
    match rec_enc {
      Some(s) => {
        // 一拍内按 ~45ms 预算尽量多推进几帧（节拍本身 50ms）：单帧 25ms 时
        // 一拍两帧，总时长接近「帧数 × 单帧耗时」，而不是「帧数 × 50ms」；
        // 单帧本来就慢时仍是一拍一帧，界面照常刷新。
        let t0 = @native-common.native_time_ms()
        while s.frames.length() > 0 && @native-common.native_time_ms() - t0 < 45 {
          let f = s.frames[s.frames.length() - 1]
          let _ = s.frames.pop()
          // 整帧 PNG 与上一张逐字节相同 → 画面必然相同：连解码都不用，直接
          // 把这一拍并进上一帧的时长（GIF 每帧都要，不走这条）。
          if shot.rec_format != "gif" &&
            enc_last_png.length() == f.length() &&
            rgba_equal(f, enc_last_png) {
            let last = enc_durs.length() - 1
            if last >= 0 {
              enc_durs[last] = enc_durs[last] + enc_delay * 10
            }
            enc_pts = enc_pts + enc_delay * 10
            enc_done = enc_done + 1
            continue
          }
          // 解码时就按 1/enc_ds 原生缩放、按输出坐标裁：Retina 整屏省掉
          // 全尺寸 RGBA 回读与纯 MoonBit 降采样；ds=1 时走原样裁剪。
          let decoded = if enc_ds > 1 {
            let scaled = frame_rgba_scaled(
              f, enc_ds, enc_x, enc_y, enc_ow, enc_oh,
            )
            if scaled.length() == enc_ow * enc_oh * 4 {
              scaled
            } else {
              // 原生重采样失败（平台缺席/解码异常）时退回整帧路径：解码 →
              // 裁剪 → 纯 MoonBit 降采样，保证任何后端都能出片。
              let r = gif_frame_rgba(f)
              if r.length() == enc_w * enc_h * 4 {
                let c0 = crop_rgba(
                  r, enc_w, enc_h, enc_x, enc_y, enc_cw, enc_ch,
                )
                downscale_rgba2x(c0, enc_cw, enc_ch)
              } else {
                b""
              }
            }
          } else {
            // ds=1：优先平台直解（mac ImageIO 一次解码直接写进返回缓冲），
            // 其它平台给空包；都失败再回落画布路径。
            let fast = @native-common.native_png_rgba_crop(
              f, enc_x, enc_y, enc_ow, enc_oh,
            )
            if fast.length() == enc_ow * enc_oh * 4 {
              fast
            } else {
              let scaled = frame_rgba_scaled(f, 1, enc_x, enc_y, enc_ow, enc_oh)
              if scaled.length() == enc_ow * enc_oh * 4 {
                scaled
              } else {
                let r = gif_frame_rgba(f)
                if r.length() == enc_w * enc_h * 4 {
                  crop_rgba(r, enc_w, enc_h, enc_x, enc_y, enc_cw, enc_ch)
                } else {
                  b""
                }
              }
            }
          }
          // 缩放后的自然尺寸；H.264 要求偶数，可能还要再裁掉一列/行。
          let ow0 = (enc_cw + enc_ds - 1) / enc_ds
          let oh0 = (enc_ch + enc_ds - 1) / enc_ds
          let c = if decoded.length() == enc_ow * enc_oh * 4 {
            decoded
          } else if decoded.length() == ow0 * oh0 * 4 &&
            (ow0 != enc_ow || oh0 != enc_oh) {
            crop_rgba(decoded, ow0, oh0, 0, 0, enc_ow, enc_oh)
          } else {
            b""
          }
          if c.length() == enc_ow * enc_oh * 4 {
            enc_done = enc_done + 1
            // 收下这一帧后，后续"与它逐字节相同"的 PNG 就能走上面的快路径。
            // 去重并进上一帧时也记它：上一帧与它像素等价，记谁都不影响后续比较。
            enc_last_png = f
            if shot.rec_format == "gif" {
              enc_rgba.push(c)
            } else {
              let same = enc_done > 1 && rgba_equal(c, enc_last)
              if same {
                // 与上一拍完全相同：延长上一帧时长即可，不重复编码。
                let last = enc_durs.length() - 1
                if last >= 0 {
                  enc_durs[last] = enc_durs[last] + enc_delay * 10
                }
                enc_pts = enc_pts + enc_delay * 10
              } else {
                // MP4：macOS 走 VideoToolbox H.264，其余落回 MJPEG。解码时
                // 已按输出尺寸缩好（`enc_ds`），这里不再二次降采样。
                if enc_vt != 0 {
                  let packet = @native-common.native_vt_encode(
                    enc_vt, c, enc_pts,
                  )
                  if packet.length() > 0 {
                    enc_rgba.push(packet)
                    enc_keys.push(
                      @native-common.native_vt_last_key(enc_vt) != 0,
                    )
                  }
                  // 无论这一拍有没有样本都记一拍时长：Windows 的 MFT 会攒帧，
                  // 迟到的样本在末尾 flush 里补；真丢帧由末尾对齐并进上一帧。
                  enc_durs.push(enc_delay * 10)
                  enc_last = c
                } else {
                  let payload = jpeg_encode_rgba(enc_ow, enc_oh, c)
                  if payload.length() > 0 {
                    enc_rgba.push(payload)
                    enc_durs.push(enc_delay * 10)
                    enc_last = c
                  }
                }
                enc_pts = enc_pts + enc_delay * 10
              }
            }
          }
        }
        if s.frames.length() > 0 {
          // 编码期间一次整面重绘是全屏量级（~40ms）：进度条不必每帧刷，
          // 每 ~150ms 刷一次，把时间留给解码。
          let now2 = @native-common.native_time_ms()
          if now2 - enc_paint_ms >= 150 {
            enc_paint_ms = now2
            shot.status = "编码中 \{enc_done}/\{s.frames.length() + enc_done} 帧…"
            face.repaint()
          }
          return true
        }
        rec_enc = None
        // GIF：LZW 编一整个动画；MP4：H.264 走 `avc1` 轨，否则 MJPEG。
        let encoded = if shot.rec_format == "gif" {
          if enc_blocks.length() > 0 {
            // 录制中已经逐帧压好（锁定选区）：只剩拼容器。
            gif_assemble(enc_ow, enc_oh, enc_blocks, enc_delay)
          } else if enc_rgba.length() > 0 {
            gif_encode(enc_ow, enc_oh, enc_rgba, enc_delay)
          } else {
            b""
          }
        } else if enc_vt != 0 {
          // 排空编码器攒着的帧（Windows MFT），再把时长对齐到实际样本数：
          // 真丢帧时多出来的时长并进最后一帧，播放总时长不丢。
          while true {
            let late = @native-common.native_vt_flush(enc_vt)
            if late.length() == 0 {
              break
            }
            enc_rgba.push(late)
            enc_keys.push(@native-common.native_vt_last_key(enc_vt) != 0)
          }
          let nsamples = enc_rgba.length()
          if enc_durs.length() > nsamples {
            if nsamples > 0 {
              let mut tail = 0
              while enc_durs.length() > nsamples {
                match enc_durs.pop() {
                  Some(d) => tail = tail + d
                  None => ()
                }
              }
              let last = enc_durs.length() - 1
              enc_durs[last] = enc_durs[last] + tail
            } else {
              enc_durs.clear()
            }
          } else {
            while enc_durs.length() < nsamples {
              enc_durs.push(enc_delay * 10)
            }
          }
          mp4_encode_h264(
            enc_ow,
            enc_oh,
            enc_rgba,
            enc_durs,
            @native-common.native_vt_avcc(enc_vt),
            enc_keys,
          )
        } else {
          mp4_encode_mjpeg(enc_ow, enc_oh, enc_rgba, enc_durs)
        }
        if enc_vt != 0 {
          @native-common.native_vt_destroy(enc_vt)
          enc_vt = 0
        }
        let ext = if shot.rec_format == "gif" { "gif" } else { "mp4" }
        let out_w = enc_ow
        let out_h = enc_oh
        if encoded.length() > 0 {
          let path = rec_path(ext)
          @moonui.Fs::write_bytes_atomic(path, encoded) catch {
            _ => println("REC 写盘失败：\{path}")
          }
          shot.status = "录制已保存：\{enc_rgba.length()} 帧 \{out_w}×\{out_h} → \{path}"
          println(
            "REC saved fmt=\{ext} frames=\{enc_rgba.length()} size=\{out_w}×\{out_h} path=\{path}",
          )
        } else {
          shot.status = "录制失败：没有可编码的帧"
        }
        face.repaint()
        true
      }
      None => true
    }
  })
  let rec_start = fn() -> Unit raise @moonui.UiError {
    match shot.rec {
      Some(_) => ()
      None => {
        let now = @native-common.native_time_ms()
        let s = RecSession::new(now)
        // Retina 起录按逻辑分辨率抓帧（`T464` 录屏提速）；非 Retina / 缩放
        // 抓屏缺席时保持 1:1。
        s.ds = if shot.scale >= 1.9 { 2 } else { 1 }
        // 锁定选区（`T464`）：起录那一刻的选区就是最终取景，只抓这一块。
        // 帧因此直接是输出尺寸，停止后不用再裁；没有选区仍抓整屏。
        if display_index >= 0 && shot.has_region {
          let dw = png_w(shot.full).to_int()
          let dh = png_h(shot.full).to_int()
          let sc = shot.scale
          let rw = shot.rect.x1 - shot.rect.x0
          let rh = shot.rect.y1 - shot.rect.y0
          let mut sx = (shot.rect.x0 * sc).to_int()
          let mut sy = (shot.rect.y0 * sc).to_int()
          let mut sw = (rw * sc).to_int()
          let mut sh = (rh * sc).to_int()
          if sx < 0 {
            sw = sw + sx
            sx = 0
          }
          if sy < 0 {
            sh = sh + sy
            sy = 0
          }
          if sx + sw > dw {
            sw = dw - sx
          }
          if sy + sh > dh {
            sh = dh - sy
          }
          let ow = (sw.to_double() / sc + 0.5).to_int()
          let oh = (sh.to_double() / sc + 0.5).to_int()
          if sw >= 2 && sh >= 2 && ow >= 2 && oh >= 2 {
            s.cap = Some(RecCapture::{
              x: sx,
              y: sy,
              w: sw,
              h: sh,
              out_w: ow,
              out_h: oh,
            })
          }
        }
        // GIF 且锁定选区：录制中逐帧压好（`T464`），停止只拼容器。
        if shot.rec_format == "gif" {
          match s.cap {
            Some(_) => s.pre_on = true
            None => ()
          }
        }
        shot.rec = Some(s)
        // 录屏口径（`T491`）：起录时按「录屏包含鼠标」设，之后拍到的帧都带着。
        let _ = @native-common.native_screen_capture_cursor(settings.rec_cursor)
        // 录制中把整屏覆盖窗藏起来：那一窗盖的是启动快照 + 选区边框的静态
        // 画面，留着它就看不见也点不到真实桌面（用户看到的"屏幕"是一张
        // 不动的图）。藏起来之后录的是真桌面，鼠标也能正常操作；停止入口
        // 换成托盘「停止录制」与全局热键。
        win_shot.hide()
        // 遮罩也一起藏：录的是真桌面，留在别的屏上会被录进画面（变暗），
        // 留在本屏则会把整段录制压暗。
        set_masks(false)
        // 浮条贴选区外侧摆（`rec_hud_pos`）：锁定选区时它就在帧外，不会被
        // 录进去；三端都没有"排除自家窗口"的地方（只有 mac 有），靠贴外侧
        // 让录制画面保持干净。
        let (hx, hy) = rec_hud_pos(
          if shot.has_region {
            Some(shot.rect)
          } else {
            None
          },
          lw,
          lh,
        )
        win_hud.set_position(@moonui.LogicalPoint(disp_x + hx, disp_y + hy))
        win_hud.show()
        // 把键盘焦点放到浮条上：覆盖窗藏着，⌘R / Esc 这条"起录后反悔"的
        // 快捷键只有浮条窗是 key 时才收得到（切到别的应用后收不到，走托盘）。
        app.set_focus(Some(hud_face.target())) catch {
          _ => ()
        }
        hud_face.repaint()
        tray_refresh_slot()
        shot.status = "录制中（托盘「停止录制」或点浮条停止）"
        println("REC start interval=\{REC_INTERVAL_MS}ms overlay=hidden")
        // 起录立刻收放大镜（显隐条件里已有录制闸门，这里不等下一拍）。
        loupe_bolt()
        face.repaint()
      }
    }
  }
  let rec_stop = fn() -> Unit raise @moonui.UiError {
    let s = match shot.rec {
      Some(s) => s
      None => return
    }
    shot.rec = None
    // 停录切回截图口径（`T491`）：否则下一次截屏会沿用录屏那一档。
    let _ = @native-common.native_screen_capture_cursor(settings.shot_cursor)
    // 浮条收起、覆盖窗叫回来：编码进度、成片状态都在截图层上给用户看；
    // 托盘菜单也换回「截取」。遮罩跟着回来（`set_masks` 收尾会把覆盖窗
    // 重新设为 key）。
    win_hud.hide()
    set_masks(true)
    tray_refresh_slot()
    if s.frames.length() == 0 {
      shot.status = "录制结束：一帧也没抓到（授权？）"
      face.repaint()
      return
    }
    // 停止时才知道裁哪块：有选区按选区（物理像素，夹进帧内），没有就整屏。
    // 这里只定参数，解码 / 裁剪 / 编码都在 rec_ticker 里一帧一帧走。
    let w0 = png_w(s.frames[0]).to_int()
    let h0 = png_h(s.frames[0]).to_int()
    // 锁定选区抓的帧已经是最终画面（`T464`）；否则按 `scale / ds` 把逻辑
    // 选区换算成帧内像素。
    let framed = match s.cap {
      Some(_) => true
      None => false
    }
    let frame_scale = if framed { 1.0 } else { shot.scale / s.ds.to_double() }
    let mut cx = 0
    let mut cy = 0
    let mut cw = w0
    let mut ch = h0
    if !framed && shot.has_region {
      let (rx, ry, rw, rh) = region_px(shot.rect, frame_scale, w0, h0)
      if rw > 0 && rh > 0 {
        cx = rx
        cy = ry
        cw = rw
        ch = rh
      }
    }
    enc_w = w0
    enc_h = h0
    enc_x = cx
    enc_y = cy
    enc_cw = cw
    enc_ch = ch
    enc_delay = if s.interval / 10 < 1 { 1 } else { s.interval / 10 }
    enc_ds = if framed {
      1
    } else if frame_scale >= 1.5 && cw >= 1920 {
      2
    } else {
      1
    }
    // 落盘尺寸：降采样后的宽高。H.264 要求偶数，先按偶数试建会话——建成功
    // 就用偶数尺寸；建不出来（非 mac / 系统拒绝）保持原尺寸走 MJPEG。
    let ow0 = (cw + enc_ds - 1) / enc_ds
    let oh0 = (ch + enc_ds - 1) / enc_ds
    enc_ow = ow0
    enc_oh = oh0
    if enc_vt != 0 {
      @native-common.native_vt_destroy(enc_vt)
      enc_vt = 0
    }
    if shot.rec_format == "mp4" &&
      @native-common.native_host_platform() == 1 &&
      ow0 >= 16 &&
      oh0 >= 16 {
      let ow = ow0 - ow0 % 2
      let oh = oh0 - oh0 % 2
      let fps = if enc_delay > 0 { 100 / enc_delay } else { 30 }
      let mut bitrate = ow * oh * 5 / 4
      if bitrate < 800000 {
        bitrate = 800000
      }
      let sess = @native-common.native_vt_create(ow, oh, fps, bitrate)
      if sess != 0 {
        enc_vt = sess
        enc_ow = ow
        enc_oh = oh
        println("REC h264=\{ow}×\{oh} fps=\{fps} bitrate=\{bitrate}")
      }
    }
    enc_rgba.clear()
    enc_blocks.clear()
    enc_durs.clear()
    enc_keys.clear()
    enc_last = b""
    enc_last_png = b""
    enc_pts = 0
    enc_done = 0
    enc_paint_ms = 0
    // 录制中已逐帧压好的 GIF：跳过停止后的解码循环，直接拼容器。
    if s.pre_on &&
      !s.pre_err &&
      s.pre_blocks.length() == s.frames.length() &&
      shot.rec_format == "gif" {
      enc_blocks.clear()
      for b in s.pre_blocks {
        enc_blocks.push(b)
      }
      s.frames.clear()
    }
    // 帧按时序 push、编码从尾部 pop；先翻成时间正序，否则成片倒放（去重
    // 也会把时长并到时间上更晚的那一帧）。
    rev_frames(s.frames)
    rec_enc = Some(s)
    shot.status = "编码中 0/\{s.frames.length()} 帧…"
    face.repaint()
  }
  rec_stop_slot = rec_stop
  // 浮条整条点击即停止（`T464`）：放在 `rec_stop` 定义之后接，避免先把
  // 未赋值的收尾槽抓进来。**浮条窗是 key 时 ⌘R / Ctrl+R / Esc 也收**——
  // 起录那一刻浮条刚上屏正是 key 状态，所以"起录后立刻反悔"这条最常用的
  // 路照旧可用；切到别的应用之后本进程收不到键，走托盘「停止录制」或点浮条。
  let _ = hud_face.on_any(fn(ev) -> Unit raise @moonui.UiError {
    match ev {
      @moonui.MouseDown(_, @moonui.Left, _, _) => rec_stop_slot()
      @moonui.KeyDown(_, kp) =>
        if kp.key == "Escape" || (kp.key == "r" && (kp.meta || kp.ctrl)) {
          rec_stop_slot()
        }
      _ => ()
    }
  })
  // 主设置窗的点击（`T470`）：点行轮换设置、点「开始截图」进截图层、其余不吃。
  // 这一页没有任何画布手势，所以它的事件处理与截图面完全分开——两个窗各吃
  // 各的点击。
  let _ = main_face.on_any(fn(ev) -> Unit raise @moonui.UiError {
    match ev {
      @moonui.MouseDown(_, @moonui.Left, p, _mods) => {
        // 捕获热键时点一下别处 = 放弃这次捕获（不然整页会一直等键）。
        if shot.hk_typing {
          shot.hk_typing = false
          shot.status = ""
        }
        let vp = win_main.size() catch {
          _ => @moonui.LogicalSize(main_w, main_h)
        }
        // 压在滚动条上（`T491`）：进拖动会话，滑块中心跟到按下点；这一下不再
        // 交给行命中。拖动中的移动由下面的 MouseMove 接。
        if main_scroll_hit(vp.width, vp.height, p.x, p.y) {
          main_scroll_drag = true
          main_scroll = main_scroll_from_y(vp.height, p.y)
        } else {
          match
            main_window_hit(vp.width, vp.height, p.x, p.y, scroll_y=main_scroll) {
            Row(row) =>
              if row == 5 {
                // 全局截屏快捷键（`T486`）：进捕获态，下一颗键归它。
                shot.hk_typing = true
                shot.status = "按下全局截屏快捷键（Esc 取消，Delete 清除）"
              } else if row == 6 || row == 7 {
                // 截图 / 录屏是否带鼠标指针（`T491`）：点一下翻转并立刻下发——
                // 截图那条下一次抓屏就生效，录屏那条起录时才读。
                if row == 6 {
                  settings.shot_cursor = !settings.shot_cursor
                  shot.status = if settings.shot_cursor {
                    "截图将包含鼠标"
                  } else {
                    "截图不含鼠标"
                  }
                } else {
                  settings.rec_cursor = !settings.rec_cursor
                  shot.status = if settings.rec_cursor {
                    "录屏将包含鼠标"
                  } else {
                    "录屏不含鼠标"
                  }
                }
                // 录制中不动全局档：那一档正被录屏帧使用，改了会让同一段视频
                // 前后半段的指针忽有忽无；新值下次抓屏 / 起录再生效。
                if shot.rec is None {
                  let _ = @native-common.native_screen_capture_cursor(
                    settings.shot_cursor,
                  )
                }
                persist_settings(settings)
              } else {
                match
                  settings_cycle(
                    settings,
                    row,
                    style_colors().length(),
                    style_widths().length(),
                  ) {
                  Some((c, wd, th, fmt)) => {
                    settings.color = c
                    settings.width = wd
                    settings.theme = th
                    settings.rec_format = fmt
                    shot.style_color = c
                    shot.style_width = wd
                    shot.theme = th
                    shot.rec_format = fmt
                    persist_settings(settings)
                    shot.status = "已保存：\{settings_path()}"
                  }
                  None =>
                    // 保存目录行：纯回显，末行脚注说了改法（环境变量 / 设置文件）。
                    // 这里不弹目录框——三端各一条 ABI，留作后续。
                    shot.status = "保存目录改法：\{settings_path()} 的 save_dir"
                }
              }
            Format(i) => {
              let fmt = if i == 0 { "mp4" } else { "gif" }
              settings.rec_format = fmt
              shot.rec_format = fmt
              persist_settings(settings)
              shot.status = "录制格式：\{if i == 0 { "MP4" } else { "GIF" }}"
            }
            StartShot => enter_capture()
            Miss => ()
          }
        }
        main_face.repaint()
      }
      // 拖滚动条（`T491`）：按下时已经进了会话，这里只把滑块中心跟到指针。
      @moonui.MouseMove(_, p) =>
        if main_scroll_drag {
          let vp = win_main.size() catch {
            _ => @moonui.LogicalSize(main_w, main_h)
          }
          main_scroll = main_scroll_from_y(vp.height, p.y)
          main_face.repaint()
        }
      @moonui.MouseUp(_, _, _, _) => main_scroll_drag = false
      // 滚轮（`T491`）：落在自绘面身上（`T143`：命中的自绘面优先于窗口），
      // `d.y` 为正是"向上滚、内容下移"，`main_scroll`（滚过多少）要减去它。
      @moonui.Scroll(_, d) => {
        let vp = win_main.size() catch {
          _ => @moonui.LogicalSize(main_w, main_h)
        }
        let max_scroll = main_window_max_scroll(vp.height)
        main_scroll = clampf(main_scroll - d.y, 0.0, max_scroll)
        main_face.repaint()
      }
      // 主设置页上 Enter 开始截图；Esc 什么都不做——**不退出**。这一页上
      // "退一层"最直觉的落点就是关窗/收进托盘，而真退出只留给托盘「退出」。
      //
      // 捕获全局热键时（`T486`）整段按键归它：Esc 取消、Delete/Backspace
      // 清除、其余组合装上（要至少一个 ⌘/⌃/⌥）。
      @moonui.KeyDown(_, kp) =>
        if shot.hk_typing {
          match normalize_key(kp.key) {
            Some(k) =>
              if k == "escape" {
                shot.hk_typing = false
                shot.status = "已取消"
              } else if k == "delete" || k == "backspace" {
                let _ = hotkey_apply("")
                shot.hotkey = ""
                settings.hotkey = ""
                persist_settings(settings)
                shot.hk_typing = false
                shot.status = "全局截屏快捷键已清除"
              } else {
                match
                  global_chord_of(kp.key, kp.meta, kp.ctrl, kp.alt, kp.shift) {
                  Some(c) =>
                    match hotkey_apply(c) {
                      0 => {
                        shot.hotkey = c
                        settings.hotkey = c
                        persist_settings(settings)
                        shot.hk_typing = false
                        shot.status = "全局截屏快捷键：\{chord_text(c)}"
                      }
                      -4 => {
                        shot.hk_typing = false
                        shot.status = "本平台暂不支持全局热键"
                      }
                      -3 => {
                        // 旧的那枚在装新键之前就被撤了：装不上就把上一次的
                        // 键位装回来，别让"换键失败"顺手丢掉原来能用的热键。
                        // Linux 的 -3 是 portal/会话不可用；"组合被占"由系统
                        // 授权对话框异步裁决，同步这里拿不到，文案两者都覆盖。
                        let _ = hotkey_apply(settings.hotkey)
                        shot.status = "这个组合不可用（可能被占用或系统不允许），换一个（Esc 取消）"
                      }
                      -1 => {
                        let _ = hotkey_apply(settings.hotkey)
                        shot.status = "这个键装不上，换一个（Esc 取消）"
                      }
                      rc =>
                        shot.status = "注册失败（rc=\{rc}），Esc 取消"
                    }
                  None =>
                    shot.status = "需要至少一个 ⌘/⌃/⌥ 修饰键（Esc 取消）"
                }
              }
            None => ()
          }
          main_face.repaint()
        } else if kp.key == "Enter" || kp.key == "Return" {
          enter_capture()
        }
      _ => ()
    }
  })
  let _ = face.on_any(fn(ev) -> Unit raise @moonui.UiError {
    match ev {
      @moonui.MouseDown(_, @moonui.Left, p, mods) => {
        // 点任何地方都先给正在编辑的文字收尾：点空白 = 确认、点工具条 = 确认
        // 之后切工具。不先收尾的话那段字会跟着会话一起消失（用户已经看见它了）。
        text_commit()
        down_pos = (p.x, p.y)
        // 贴图窗管理页（`T461`）：与设置/历史/分割同级模态。点右侧 × 关掉
        // 那张贴图，点其它部位把它提到最前（重设位置 + 置顶层级），点面板外关页。
        if shot.pinmgr_open {
          let n = pins.length()
          match pinmgr_hit(lw, lh, n, p.x, p.y) {
            Some(i) =>
              if i >= 0 && i < n {
                let pwin = pins[i].win
                if pinmgr_is_close(lw, lh, n, i, p.x) {
                  forget_pin(pwin)
                  pwin.close()
                  shot.status = "贴图 #\{(i + 1)} 已关闭，剩 \{pins.length()} 张"
                } else {
                  // "提到最前"：置顶层级已经在 `create_pin` 里给过（1 级），
                  // 再 show 一次把它拿到同层最前，并把位置回读进镜像。
                  pwin.show()
                  @native-common.native_window_set_level(pwin.handle(), 1) catch {
                    _ => ()
                  }
                  sync_pin_rows()
                  shot.status = "贴图 #\{(i + 1)} 已提到最前"
                }
              }
            None => {
              shot.pinmgr_open = false
              shot.status = ""
            }
          }
          face.repaint()
          return
        }
        // 设置面板（`T442`）：模态。点行 → 轮换该项并当场写盘；点面板外 →
        // 关闭并吃掉这次点击（否则关面板这一下会在背后起一个框选）。
        if shot.split.open {
          // 分割/拼合面板（`T460`）：与设置/历史同级模态。点第一行调段数，
          // 点面板外关闭；Enter 落盘（键处理里）。
          match split_hit(lw, lh, p.x, p.y) {
            Some(0) => {
              shot.split.n = if shot.split.n >= 9 {
                2
              } else {
                shot.split.n + 1
              }
              shot.status = split_row_text(
                shot.split.n,
                shot.split.parts.length(),
              )
            }
            Some(_) => ()
            None => shot.split.open = false
          }
          shot.saved = false
          face.repaint()
          return
        }
        if shot.recent_open {
          // 历史面板（`T457`）：与设置面板同级模态。点一条 → 把那张图换回底图
          // 继续编辑；点面板外 → 关闭并吃掉这次点击。
          let n = shot.recent.length()
          match recent_hit(lw, lh, n, p.x, p.y) {
            Some(idx) => {
              let path = shot.recent[idx].path
              let bytes_opt = @moonui.Fs::read_bytes(path) catch { _ => None }
              match bytes_opt {
                Some(bytes) =>
                  if png_w(bytes) > 0 && png_h(bytes) > 0 {
                    load_image(bytes)
                    shot.recent_open = false
                    shot.status = "已换回底图：\{path}"
                  } else {
                    shot.status = "历史里的文件不是 PNG：\{path}"
                  }
                None => shot.status = "读不到：\{path}"
              }
            }
            None => shot.recent_open = false
          }
          shot.saved = false
          face.repaint()
          return
        }
        // 快捷键页（`T465`）：与设置面板同级模态。点一行进入捕获（新键由
        // `KeyDown` 收），点页外关闭并清掉捕获。
        if shot.keys_open {
          match keymap_hit(lw, lh, p.x, p.y) {
            Some(a) => {
              shot.key_capture = Some(a)
              shot.key_msg = "按下新的快捷键：\{a.label()}（Esc 取消）"
            }
            None => {
              shot.keys_open = false
              shot.key_capture = None
              shot.key_msg = ""
              shot.status = ""
            }
          }
          shot.saved = false
          face.repaint()
          return
        }
        // 字体选择页（`T484`）：压在其它面板之上，点页外回水印页。
        if shot.fonts_open {
          let lay = font_picker_layout(lw, lh)
          let rows = font_page_rows(shot.font_list, shot.font_page)
          match font_picker_hit(lay, p.x, p.y, rows.length()) {
            Preset(i) => {
              shot.wm.font = i
              shot.wm.font_name = ""
              shot.fonts_open = false
              shot.status = "水印字体：\{wm_font_names()[i]}"
              settings.wm = shot.wm
              persist_settings(settings)
            }
            Family(i) => {
              let idx = shot.font_page * 8 + i
              if idx >= 0 && idx < shot.font_list.length() {
                shot.wm.font_name = shot.font_list[idx]
                shot.fonts_open = false
                shot.status = "水印字体：\{shot.wm.font_name}"
                settings.wm = shot.wm
                persist_settings(settings)
              }
            }
            Prev =>
              if shot.font_page > 0 {
                shot.font_page = shot.font_page - 1
                shot.status = ""
              }
            Next =>
              if shot.font_page + 1 < font_page_count(shot.font_list.length()) {
                shot.font_page = shot.font_page + 1
                shot.status = ""
              }
            None => {
              shot.fonts_open = false
              shot.status = "水印：点一行调整（Esc 关闭）"
            }
          }
          shot.saved = false
          face.repaint()
          return
        }
        // 水印页（`T478`）：同级模态。点行调档/进输入，点页外关闭。
        if shot.wm_open {
          match watermark_hit(lw, lh, p.x, p.y) {
            Some(row) => {
              if row == 0 {
                shot.wm.enabled = !shot.wm.enabled
                shot.status = if shot.wm.enabled {
                  "水印：开"
                } else {
                  "水印：关"
                }
              } else if row == 1 {
                shot.wm.color = wm_next_index(
                  shot.wm.color,
                  wm_colors().length(),
                )
                shot.status = "水印颜色：\{wm_color_names()[shot.wm.color]}"
              } else if row == 2 {
                shot.wm.alpha = wm_next(shot.wm.alpha, wm_alphas())
                shot.status = "水印透明度：\{wm_alpha_percent(shot.wm.alpha)}%"
              } else if row == 3 {
                shot.wm.angle = wm_next(shot.wm.angle, wm_angles())
                shot.status = "水印角度：\{shot.wm.angle}°"
              } else if row == 4 {
                shot.wm.size = wm_next(shot.wm.size, wm_sizes())
                shot.status = "水印字号：\{shot.wm.size} pt"
              } else if row == 5 {
                // 第 6 行是字体入口（`T484`）：开字体选择页；预设与已装字族都在里面。
                shot.fonts_open = true
                shot.font_page = 0
                shot.status = "字体：点一个预设或已装字族（Esc 关闭）"
              } else if row == 6 {
                shot.wm.gap = wm_next(shot.wm.gap, wm_gaps())
                shot.status = "水印间距：\{shot.wm.gap} pt"
              } else {
                shot.wm_typing = true
                shot.status = "输入水印文字（ASCII）· Enter 完成 · Esc 结束"
              }
              if row != 7 {
                shot.wm_typing = false
              }
              settings.wm = shot.wm
              persist_settings(settings)
            }
            None => {
              shot.wm_open = false
              shot.wm_typing = false
              shot.status = ""
            }
          }
          shot.saved = false
          face.repaint()
          return
        }
        if shot.settings_open {
          match settings_hit(lw, lh, p.x, p.y) {
            Some(row) =>
              if row == 5 {
                // 第 6 行是快捷键入口（`T465`）：关设置、开键位页。
                shot.settings_open = false
                shot.keys_open = true
                shot.key_capture = None
                shot.key_msg = ""
                shot.status = "快捷键：点一行改键（Esc 关闭）"
              } else if row == 6 {
                // 第 7 行是水印入口（`T478`）：关设置、开水印页。
                shot.settings_open = false
                shot.wm_open = true
                shot.wm_typing = false
                shot.status = "水印：点一行调整（Esc 关闭）"
              } else {
                match
                  settings_cycle(
                    settings,
                    row,
                    style_colors().length(),
                    style_widths().length(),
                  ) {
                  Some((c, wd, th, fmt)) => {
                    settings.color = c
                    settings.width = wd
                    settings.theme = th
                    settings.rec_format = fmt
                    shot.style_color = c
                    shot.style_width = wd
                    shot.theme = th
                    shot.rec_format = fmt
                    persist_settings(settings)
                    shot.status = "设置已保存：\{settings_path()}"
                  }
                  None =>
                    shot.status = "保存目录靠环境变量 / 设置文件改：\{settings_path()}"
                }
              }
            None => shot.settings_open = false
          }
          shot.saved = false
          face.repaint()
          return
        }
        // 样式面板（`T427`）比工具条更靠上、且只在标注工具下显示：先判它，
        // 命中就改样式并直接返回，不落进画布逻辑（否则点面板会在背后起一个
        // 框选/落一个序号）。
        if shot.tool.is_annot() {
          match style_hit(lw, lh, p.x, p.y, text_row=shot.tool == Tool::Text) {
            Some((kind, idx)) => {
              if kind == 0 {
                shot.style_color = idx
                shot.status = "颜色已选（下一笔生效）"
              } else if kind == 2 {
                // 文字排版第三排（`T463`）：0/1/2 左中右，3 加粗，4 斜体。
                if idx == 3 {
                  shot.style_bold = !shot.style_bold
                  shot.status = if shot.style_bold {
                    "文字加粗（下一段生效）"
                  } else {
                    "文字常规字重（下一段生效）"
                  }
                } else if idx == 4 {
                  shot.style_italic = !shot.style_italic
                  shot.status = if shot.style_italic {
                    "文字斜体（下一段生效）"
                  } else {
                    "文字正体（下一段生效）"
                  }
                } else {
                  shot.style_align = clamp_i32(idx, 0, 2)
                  let name = if shot.style_align == 1 {
                    "居中"
                  } else if shot.style_align == 2 {
                    "右对齐"
                  } else {
                    "左对齐"
                  }
                  shot.status = "文字对齐：" +
                    name +
                    "（下一段生效）"
                }
              } else if shot.tool == Tool::Text {
                // 文字工具下下排是字号档（`T459`）。
                shot.style_font = clamp_i32(idx, 0, text_fonts().length() - 1)
                shot.status = "字号已选：\{styled_font(shot).to_int()}pt（下一段生效）"
              } else {
                shot.style_width = idx
                shot.status = "线宽已选（下一笔生效）"
              }
              shot.saved = false
              face.repaint()
              return
            }
            None => ()
          }
        }
        // 工具条优先：命中就切工具，不落进画布逻辑（否则点工具条会顺便
        // 把选区清掉、开始一个新框选，看起来像"点一下就丢选区"）。
        match toolbar_hit(lw, lh, p.x, p.y) {
          Some(t) => {
            shot.tool = t
            shot.drag = Drag::Idle
            shot.pending = None
            shot.status = "工具：\{t.label()}（\{t.hotkey().to_upper()}）"
            shot.saved = false
            face.repaint()
          }
          None =>
            if shot.tool.is_annot() {
              // 没有选区就不给画：标注画在暗化层上会被压暗，而且保存的是原图，
              // 用户会以为画上了却没存进去。提示比默默吃掉点击好。
              if !shot.has_region {
                shot.status = "先框选区域再标注"
              } else if shot.tool == Tool::Text {
                // 文字是"点一下落点"：不用拖（与序号同形）。落点夹进窗口，
                // 否则代理框会被摆到内容区外，候选窗跑到屏幕边上。
                text_start(clampf(p.x, 0.0, lw), clampf(p.y, 0.0, lh))
              } else if shot.tool == Tool::Number {
                // 序号是"点一下盖一个"，不用拖：按下就落章。编号当场定死
                // （撤销中间一条不会让后面重编号），落完工具不切回选择——
                // 连续盖第 1、2、3 个是常见动作。
                let px = clampf(p.x, 0.0, lw)
                let py = clampf(p.y, 0.0, lh)
                let n = shot.hist.next_number()
                shot.hist.push(
                  Annot::badge(n, px, py, styled_color(shot, shot.tool)),
                )
                shot.status = "已加序号 \{n}（继续点可加下一个）"
              } else {
                let px = clampf(p.x, 0.0, lw)
                let py = clampf(p.y, 0.0, lh)
                shot.drag = Drag::Annotating(px, py)
                shot.pen_pts = [(px, py)]
                shot.pending = Some(
                  Annot::shape(
                    shot.tool,
                    px,
                    py,
                    px,
                    py,
                    styled_color(shot, shot.tool),
                    styled_width(shot, shot.tool),
                  ),
                )
                shot.status = ""
              }
              shot.saved = false
              face.repaint()
            } else {
              // 命中热区 7pt：手柄方块 7pt 宽 + 手抖余量。放大到 10 会让 20×20
              // 的小选区整块变成热区，永远判不到 Body（也就永远平移不了）。
              // 用户一旦按下鼠标，自动框选（`T436`）就交还给用户：命中手柄/
              // 内部照常调整，没命中就开始手拖——`auto` 清掉后悬停不再覆盖。
              // 过渡也当场停（`T472`）：`rect` 是终点，用户拖的是终点形状，
              // 再让绘制继续插值就成了"拖一个、看另一个"。
              shot.auto = false
              shot.anim = None
              let tol = 7.0
              let mut started = false
              // 选中模型（`T452`）：先让选区手柄/内部吃掉点击——选区是外壳，
              // 用户拖着边框时不会想顺带选中里面某条线；手柄都没中才去看
              // 标注，再没中就取消选中并开始一次新框选。
              if shot.has_region {
                match shot.rect.hit(p.x, p.y, tol) {
                  Hit::Body => {
                    shot.drag = Drag::Moving(
                      p.x - shot.rect.x0,
                      p.y - shot.rect.y0,
                      shot.rect.width(),
                      shot.rect.height(),
                    )
                    started = true
                  }
                  Hit::Edge(hd) => {
                    shot.drag = Drag::Adjusting(hd, shot.rect)
                    started = true
                  }
                  Hit::Miss => ()
                }
              }
              if !started {
                match annot_at(shot, p.x, p.y, tol) {
                  Some(idx) => {
                    // 多选（`T453`）：Shift/⌘/Ctrl 点击 = 加选/减选。
                    // 没按修饰键 = 单选（点到已选中的那条则保留整批，但它
                    // 升为**主选中项**——用户按着一组里的一条拖，是想整组走）。
                    let additive = mods.shift || mods.meta || mods.ctrl
                    if additive {
                      match index_of_i32(shot.sel, idx) {
                        Some(at) => {
                          let _ = shot.sel.remove(at)
                          if shot.sel.length() == 0 {
                            shot.status = "已取消选中"
                          } else {
                            shot.status = "已选 \{shot.sel.length()} 条"
                          }
                        }
                        None => {
                          shot.sel.push(idx)
                          shot.status = "已选 \{shot.sel.length()} 条"
                        }
                      }
                    } else {
                      match index_of_i32(shot.sel, idx) {
                        Some(at) => {
                          // 已经在组里：提到末尾当主选中项。
                          let _ = shot.sel.remove(at)
                          shot.sel.push(idx)
                        }
                        None => shot.sel = [idx]
                      }
                      shot.status = "已选 \{shot.sel.length()} 条（拖动移动 / 方向键微调 / Delete 删除）"
                    }
                    if shot.sel.length() > 0 {
                      // 只要还有选中项就允许拖动，快照按**当前**选中项抓——
                      // 加/减选之后再拖，拖的是加完/减完的那一批。
                      let bases : Array[Annot] = []
                      for si in shot.sel {
                        match shot.hist.items().get(si) {
                          Some(x) => bases.push(x)
                          None => ()
                        }
                      }
                      shot.sel_bases = bases
                      // 增量的起点是**指针按下点**，不是某条标注的左上角：
                      // 整组拖动时每条都加同一个增量，锚到某一条上会把它
                      // 当成"组原点"，一按就跳。
                      shot.drag = Drag::MoveSel(idx, p.x, p.y)
                    }
                    started = true
                  }
                  None =>
                    // 点空白处=取消选中。不清的话，用户改完一条去框选，
                    // 方向键还会把那条第"看不见选中"的标注挪走。
                    shot.sel = []
                }
              }
              if !started {
                // 框选式多选（`T455`）：已经有选区和标注时，在空白处拖是
                // "圈标注"，不是"重画选区"——此时重画选区会连带丢选区上的
                // 标注（它们按选区坐标画的，换个选区就全在框外），代价太大。
                // 还没有选区（或一条标注都没有）时保持老语义：拖出新选区。
                // Shift 按下表示并进已有选中，不按则替换。
                if shot.has_region && shot.hist.count() > 0 {
                  shot.drag = Drag::Marquee(p.x, p.y, mods.shift)
                  shot.sel_preview = Rect::new(p.x, p.y, p.x, p.y)
                  shot.status = if mods.shift {
                    "框选：圈住的加进选中（松开完成）"
                  } else {
                    "框选：圈住的选中（松开完成）"
                  }
                } else {
                  shot.drag = Drag::Drawing(p.x, p.y)
                  shot.rect = Rect::new(p.x, p.y, p.x, p.y)
                  shot.has_region = false
                  shot.status = ""
                }
              }
              shot.saved = false
              face.repaint()
            }
        }
      }
      @moonui.MouseMove(_, p) =>
        match shot.drag {
          Drag::Drawing(x0, y0) => {
            shot.rect = Rect::new(
              x0,
              y0,
              clampf(p.x, 0.0, lw),
              clampf(p.y, 0.0, lh),
            )
            face.repaint()
          }
          Drag::Moving(dx, dy, w, h) => {
            // 平移保尺寸，整块推进视口（`clamp_inside` 而不是逐坐标夹取：
            // 后者会把矩形压在边上压扁）。
            shot.rect = Rect::new(
              p.x - dx,
              p.y - dy,
              p.x - dx + w,
              p.y - dy + h,
            ).clamp_inside(lw, lh)
            face.repaint()
          }
          Drag::Adjusting(hd, start) => {
            let px = clampf(p.x, 0.0, lw)
            let py = clampf(p.y, 0.0, lh)
            shot.rect = start.resize(hd, px, py)
            face.repaint()
          }
          Drag::Marquee(x0, y0, _) => {
            // 框选拖动（`T455`）：只更新预览框，选中集合在松手时一次算完——
            // 每帧改 `sel` 会让整组拖动快照（`sel_bases`）反复失效。
            shot.sel_preview = Rect::new(
              x0,
              y0,
              clampf(p.x, 0.0, lw),
              clampf(p.y, 0.0, lh),
            )
            face.repaint()
          }
          Drag::MoveSel(_, x0, y0) =>
            // 整组拖动（`T453`）：位移只算一次（当前指针 − **按下时的指针**），
            // 再把这同一个增量施加到每条选中项上。每条各自换算会毁掉组内
            // 相对位置；按当前值累加则会滚浮点误差。
            if shot.sel_bases.length() == shot.sel.length() {
              let px = clampf(p.x, 0.0, lw)
              let py = clampf(p.y, 0.0, lh)
              let dx = px - x0
              let dy = py - y0
              for si in 0..<shot.sel.length() {
                let _ = shot.hist.replace_at(
                  shot.sel[si],
                  shot.sel_bases[si].translated(dx, dy),
                )
              }
              face.repaint()
            }
          Drag::Annotating(x0, y0) => {
            let px = clampf(p.x, 0.0, lw)
            let py = clampf(p.y, 0.0, lh)
            if shot.tool == Tool::Pen ||
              shot.tool == Tool::Highlighter ||
              shot.tool == Tool::MosaicBrush {
              // 采样去重放在这里（而不是只在提交时做）是为了让预览也不出现
              // 零长度线段——鼠标停住时后端仍持续报同一个坐标。
              let (lx, ly) = shot.pen_pts[shot.pen_pts.length() - 1]
              let dx = px - lx
              let dy = py - ly
              if (dx * dx + dy * dy).sqrt() >= 1.5 {
                shot.pen_pts.push((px, py))
              }
              shot.pending = Some(
                Annot::stroke(
                  shot.tool,
                  shot.pen_pts,
                  styled_color(shot, shot.tool),
                  styled_width(shot, shot.tool),
                ),
              )
            } else {
              // 两点式：起点来自按下时那一刻（`x0,y0`），不累计增量。
              shot.pending = Some(
                Annot::shape(
                  shot.tool,
                  x0,
                  y0,
                  px,
                  py,
                  styled_color(shot, shot.tool),
                  styled_width(shot, shot.tool),
                ),
              )
            }
            face.repaint()
          }
          Drag::Idle => {
            shot.cursor = Some((p.x, p.y))
            // 自动框选（`T436`）：没有用户手势时，按鼠标位置命中外部窗口，
            // 把选区预填成那个窗口（物理像素 → 逻辑坐标，除 scale）。只在
            // "当前没有选区"或"选区本身就是自动来的"时覆盖——用户手拖的选区
            // 不能被悬停抢走。节流约 30ms：命中只是一次数组扫描（窗口列表
            // 另有 250ms 的慢节流重查），跟着指针走 33fps 才不显得拖。
            // 录制中（`T464`）整段让路：停止时按 `shot.rect` 裁剪，悬停跟着
            // 鼠标换框会让"录的就是开始时框住的那块"落空，命中与撤框都停。
            let now = @native-common.native_time_ms()
            let want_hit = now - shot.hover_ms >= 30 &&
              shot.tool == Tool::Select &&
              (!shot.has_region || shot.auto) &&
              shot.rec is None
            if want_hit {
              shot.hover_ms = now
              // 列表慢节流重查（`T471`）：用户可能在截图时开合/挪动别的窗口，
              // 或者把主设置窗拖到别处。250ms 足够跟上，又不至于每 30ms 枚举一次。
              if now - shot.winref_ms >= 250 {
                refresh_windows() catch {
                  _ => ()
                }
              }
              let hpx = (p.x * shot.scale).to_int()
              let hpy = (p.y * shot.scale).to_int()
              // 过渡进行中时 `shot.rect` 还是旧框（done 才落位），拿它比会
              // 把"已经动画到新窗"误判成换窗、每 30ms 重启一次过渡。`T474`
              // 顺手把口径统一成"当前去向"：有过渡看终点，没有看 `rect`。
              let cur = match shot.anim {
                Some(a) => a.to
                None => shot.rect
              }
              let held = if shot.has_region && shot.auto {
                Some(cur)
              } else {
                None
              }
              match @native-common.hit_window(shot.windows, hpx, hpy) {
                Some(wi) => {
                  let cand = Rect::new(
                    wi.x.to_double() / shot.scale,
                    wi.y.to_double() / shot.scale,
                    (wi.x + wi.w).to_double() / shot.scale,
                    (wi.y + wi.h).to_double() / shot.scale,
                  ).clamp_inside(lw, lh)
                  // 粘住（`T474`，判据在 `T475` 收紧）：只挡"光标没动、列表
                  // 却退回外层大窗"的抖动。光标在框内但不换更小的窗会锁死
                  // 自动框选（`T474` 第一版就是这么坏的）；光标已出框却按
                  // 包住关系拒绝会卡在旧窗上——两个方向都要放行。判据与这两
                  // 条的来历见 `hover_stick` 的段注。
                  match hover_stick(held, cand, p.x, p.y) {
                    Some(next) => {
                      // 换窗才起过渡（`T472`）：同一只窗每 30ms 重命中一次，
                      // 重新起过渡会让它永远走不完；`rects_close` 放行亚像素
                      // 抖动。从"没有选区"到"有选区"直接就位，不从屏幕左上
                      // 角飞来。
                      if !shot.has_region {
                        shot.rect = next
                      } else if !rects_close(cur, next, 0.5) {
                        start_rect_anim(next)
                      }
                      shot.has_region = true
                      shot.auto = true
                      // 状态栏跟着**接受了的**候选走：贴着旧框时不能把它改成
                      // 背后那只窗的名字，那会让"框住的是设置窗、文案说终端"
                      // 自相矛盾。
                      shot.status = "窗口：\{wi.title}（Enter 保存 / 拖动手柄微调）"
                      face.repaint()
                    }
                    None => ()
                  }
                }
                None =>
                  if shot.auto &&
                    // 未命中但光标还在框里 = 这一拍枚举掉了这只窗，不是用户
                    // 移开（`T474`）。不撤，等下一拍重查回来。
                    hover_release(Some(cur), p.x, p.y) {
                    // 光标移到没有窗口的地方：撤掉自动选区，回到"等待框选"。
                    // 过渡一并作废（`T472`）：留着它，画面会继续画一个已经
                    // 不存在的框。
                    shot.has_region = false
                    shot.auto = false
                    shot.anim = None
                    shot.status = ""
                    face.repaint()
                  }
              }
            }
            // 放大镜跟手只重画它那一小块（`T467` ③）；根面只在上面那条
            // 自动框选真的改了选区时才重画——每移一步就整屏重画的代价正是
            // 跟随延迟的来源。
            loupe_bolt()
          }
        }
      @moonui.MouseLeave(_) => {
        shot.cursor = None
        loupe_bolt()
      }
      @moonui.MouseUp(_, @moonui.Left, p, _) =>
        match shot.drag {
          Drag::Drawing(x0, y0) => {
            // 用起点重建而不是往 `Handle::SE` 上塞当前点：从右下往左上拖时
            // 归一后的 `x1` 才是起点，按 SE 改会把矩形压成零宽。
            shot.rect = Rect::new(
              x0,
              y0,
              clampf(p.x, 0.0, lw),
              clampf(p.y, 0.0, lh),
            )
            shot.drag = Drag::Idle
            let w = shot.rect.width()
            let h = shot.rect.height()
            if w >= 4.0 && h >= 4.0 {
              shot.has_region = true
              let pwd = (w * scale).to_int()
              let phd = (h * scale).to_int()
              shot.status = "选区 \{pwd} × \{phd}（物理像素）"
            } else {
              shot.has_region = false
              shot.status = "选区太小，重新拖一次"
            }
            face.repaint()
          }
          Drag::Adjusting(_, start) => {
            // 拖到几乎零尺寸就退回松手前的形状：留一个 0×0 的"选区"既没法
            // 保存也没法再拖动，等于把选区弄丢了。
            if shot.rect.width() < 4.0 || shot.rect.height() < 4.0 {
              shot.rect = start
              shot.status = "太小，已退回原选区"
            }
            shot.drag = Drag::Idle
            face.repaint()
          }
          Drag::Moving(_, _, _, _) => {
            shot.drag = Drag::Idle
            face.repaint()
          }
          Drag::Marquee(_, _, additive) => {
            // 框选松手（`T455`）：圈住的并进/替换选中集合。空框（拖一下没
            // 动）按"点空白"处理——清掉选中，与点空白同一语义。
            let hits = annots_in_rect(shot.hist.items(), shot.sel_preview)
            let next : Array[Int32] = if additive {
              let acc : Array[Int32] = []
              for i in shot.sel {
                acc.push(i)
              }
              for i in hits {
                if index_of_i32(acc, i) is None {
                  acc.push(i)
                }
              }
              acc
            } else {
              hits
            }
            shot.sel = next
            shot.sel_bases = []
            shot.sel_preview = Rect::new(0.0, 0.0, 0.0, 0.0)
            shot.status = if next.length() == 0 {
              "框选没圈到标注"
            } else {
              "已选 \{next.length()} 条（拖动移动 / 方向键微调 / Delete 删除）"
            }
            shot.drag = Drag::Idle
            face.repaint()
          }
          Drag::MoveSel(idx, _, _) => {
            // 位移在移动过程中已经写进历史了，松手只收尾。点一下不拖（原地
            // 松手）也算"选中"——状态行在按下时已经写好，这里不再覆盖。
            let _ = idx
            shot.drag = Drag::Idle
            shot.sel_bases = []
            face.repaint()
          }
          Drag::Annotating(x0, y0) => {
            let px = clampf(p.x, 0.0, lw)
            let py = clampf(p.y, 0.0, lh)
            let a = if shot.tool == Tool::Pen ||
              shot.tool == Tool::Highlighter ||
              shot.tool == Tool::MosaicBrush {
              // 提交时再 `dedupe` 一次并**拷成新数组**：`pending` 里存的是
              // `shot.pen_pts` 本身，直接把同一个数组交给历史，下一笔 push
              // 进去会把已提交的标注也改长。
              Annot::stroke(
                shot.tool,
                dedupe(shot.pen_pts, 1.5),
                styled_color(shot, shot.tool),
                styled_width(shot, shot.tool),
              )
            } else {
              Annot::shape(
                shot.tool,
                x0,
                y0,
                px,
                py,
                styled_color(shot, shot.tool),
                styled_width(shot, shot.tool),
              )
            }
            if shot.tool == Tool::SpeechBubble {
              // 气泡（`T451`）：框先悬着等正文。这里不落章——落一条空气泡就是
              // 一块白框，用户会以为工具坏了。正文由 `text_commit` 补上再进历史。
              if a.x1 - a.x0 >= 8.0 && a.y1 - a.y0 >= 8.0 {
                shot.bubble = Some(a)
                let (tx, ty) = bubble_text_anchor(a, TEXT_FONT)
                text_start(tx, ty)
                shot.status = "输入气泡正文…"
              } else {
                shot.status = "气泡太小，重新拖一次"
              }
            } else if a.is_meaningful() {
              shot.hist.push(a)
              shot.status = "已加 \{shot.tool.label()}（撤销 ⌘Z / Ctrl+Z）"
            } else {
              shot.status = "太短，没记入"
            }
            shot.pending = None
            shot.pen_pts = []
            shot.drag = Drag::Idle
            face.repaint()
          }
          Drag::Idle => ()
        }
      @moonui.DoubleClick(_) =>
        // 双击选区内部（`T488`）：复制当前选区（含标注，走 `copy_now` 同一条
        // 烧入路径）到剪贴板，然后回主设置页——与保存同一条"做完就回"的收尾，
        // 状态行留在主页上告诉用户复制了什么。
        //
        // `DoubleClick` 只带"哪个目标"（本页只有一个自绘面），不带坐标；
        // 双击的第二击也不产 `MouseDown`（mac 那边 `clickCount == 2` 走的就是
        // 这一条），所以用第一击记下的 `down_pos` 判"是不是落在选区内部"。
        // 其余位置保持原来的"双击选整屏"。
        if shot.has_region &&
          shot.rect.hit(down_pos.0, down_pos.1, 0.0) is Hit::Body {
          copy_now()
          let msg = shot.status
          exit_capture()
          shot.status = msg
          main_face.repaint()
        } else {
          shot.rect = Rect::new(0.0, 0.0, lw, lh)
          shot.drag = Drag::Idle
          shot.has_region = true
          shot.status = "已选整屏"
          face.repaint()
        }
      @moonui.KeyDown(_, kp) => {
        let k = kp.key
        // ⌘ / Ctrl 都认：mac 用 ⌘Z，Windows/Linux 用 Ctrl+Z；截图上没人愿意
        // 为这个记两套。
        let mod = kp.meta || kp.ctrl
        // 快捷键页（`T465`）：整段按键归它。捕获中把这颗键改绑到目标动作，
        // 冲突/保留键只提示不改；没在捕获时只有 Esc 能关页。
        if shot.keys_open {
          match shot.key_capture {
            Some(act) =>
              if k == "Escape" {
                shot.key_capture = None
                shot.key_msg = "已取消改键"
              } else {
                match chord_of(k, mod, kp.shift) {
                  Some(chord) => {
                    let others : Array[String] = []
                    for a in shot.keymap.actions_at(chord) {
                      if a != act {
                        others.push(a.label())
                      }
                    }
                    if others.length() > 0 {
                      let mut names = ""
                      for nm in others {
                        if names.length() > 0 {
                          names = names + "/"
                        }
                        names = names + nm
                      }
                      shot.key_msg = "冲突：\{chord_text(chord)} 已绑定 \{names}，未改"
                    } else {
                      shot.keymap = shot.keymap.rebind(act, chord)
                      // 只写与默认表的差异：默认键位以后调整不会被老存档钉死。
                      settings.keys = shot.keymap.overrides()
                      persist_settings(settings)
                      shot.key_capture = None
                      shot.key_msg = "已改：\{act.label()} = \{chord_text(chord)}"
                    }
                  }
                  None =>
                    shot.key_msg = "这颗键不能改绑（Esc/Tab/Delete/方向键等）"
                }
              }
            None =>
              if k == "Escape" {
                shot.keys_open = false
                shot.key_msg = ""
                shot.status = ""
              }
          }
          face.repaint()
          return
        }
        // 字体选择页（`T484`）：Esc 回水印页，其余键不穿透。
        if shot.fonts_open {
          if k == "Escape" {
            shot.fonts_open = false
            shot.status = "水印：点一行调整（Esc 关闭）"
          }
          face.repaint()
          return
        }
        // 水印文字输入（`T478`）：ASCII 单字符进正文，Backspace 删一个，
        // Enter/Esc 结束并写盘。中文需要 IME，不在这一期（见 TODO 边界）。
        if shot.wm_typing {
          if k == "Escape" || k == "Enter" || k == "Return" {
            shot.wm_typing = false
            settings.wm = shot.wm
            persist_settings(settings)
            shot.status = "水印：\{shot.wm.text}"
          } else if k == "Backspace" || k == "Delete" {
            let t = shot.wm.text
            if t.length() > 0 {
              shot.wm.text = t[:t.length() - 1].to_owned()
            }
          } else if !mod && k.length() == 1 {
            shot.wm.text = shot.wm.text + k
          }
          face.repaint()
          return
        }
        if shot.wm_open {
          if k == "Escape" {
            shot.wm_open = false
            shot.wm_typing = false
            shot.status = ""
          }
          face.repaint()
          return
        }
        // 分割/拼合面板（`T460`）开着时整段键位归它：`+`/`-` 调段数、
        // Enter 落盘、Esc 关。不能落进下面的工具键——面板是模态的。
        if shot.split.open {
          if k == "Escape" {
            shot.split.open = false
            shot.status = ""
          } else if k == "+" || k == "=" || k == "plus" {
            shot.split.n = split_clamp_n(shot.split.n + 1)
            shot.status = split_row_text(
              shot.split.n,
              shot.split.parts.length(),
            )
          } else if k == "-" || k == "_" || k == "minus" {
            shot.split.n = split_clamp_n(shot.split.n - 1)
            shot.status = split_row_text(
              shot.split.n,
              shot.split.parts.length(),
            )
          } else if k == "Enter" || k == "Return" {
            split_commit()
          }
          face.repaint()
          return
        }
        // 编辑态优先：整段键位都归这段文字。代理接管时字符由 AppKit 送进代理
        // （我们只是镜像），这里只收尾（Enter 确认 / Esc 取消）；裸键回落时
        // 才自己插字符。**不能让下面的工具快捷键生效**——打字打到 "t" 就把
        // 工具切成文字工具、打到 "r" 就变矩形，是最典型的"输入框抢了快捷键"。
        if shot.edit is Some(e) {
          if k == "Escape" {
            text_cancel()
          } else if (k == "Enter" || k == "Return") && !kp.shift {
            text_commit()
          } else if (k == "Enter" || k == "Return") && kp.shift {
            // Shift+Enter 换行（`T463`）：气泡框仍是单行，不接换行。
            if shot.bubble is None {
              e.insert("\n")
              if e.proxy {
                @native-common.window_ime_set_state(
                  win_shot.handle(),
                  e.text,
                  e.caret,
                )
              }
              face.repaint()
            }
          } else if !e.proxy {
            if k == "Backspace" || k == "Delete" {
              e.backspace()
              face.repaint()
            } else {
              match key_char(k) {
                Some(c) => {
                  e.insert(c)
                  face.repaint()
                }
                None => ()
              }
            }
          }
        } else if (k == "Delete" || k == "Backspace") && shot.sel.length() > 0 {
          // 删除选中（`T452` 单条 → `T453` 整批）。不连带撤销栈——用户选的
          // 是"这些不要了"，不是"撤一步"。
          //
          // 从**大到小**删：先删小下标会把它后面所有下标整体前移，接着按旧
          // 下标删就会误删别的一条。
          let idxs : Array[Int32] = []
          for i in shot.sel {
            idxs.push(i)
          }
          idxs.sort()
          for i in 0..<idxs.length() {
            let j = idxs.length() - 1 - i
            let _ = shot.hist.remove_at(idxs[j])
          }
          shot.sel = []
          shot.sel_bases = []
          shot.status = "已删除，剩 \{shot.hist.count()} 条标注"
          face.repaint()
        } else if (k == "Left" || k == "Right" || k == "Up" || k == "Down") &&
          shot.sel.length() > 0 {
          // 方向键微调（`T452` 单条 → `T453` 整批）：1 逻辑点，Shift 加速到 10。
          // 按整点挪而不是亚像素——Retina 上 0.5 点的累计漂移会让描边糊掉。
          // 注意这里的 Shift 是"加速"不是"加选"，加选只在鼠标上。
          let step = if kp.shift { 10.0 } else { 1.0 }
          let (dx, dy) = if k == "Left" {
            (-step, 0.0)
          } else if k == "Right" {
            (step, 0.0)
          } else if k == "Up" {
            (0.0, -step)
          } else {
            (0.0, step)
          }
          for idx in shot.sel {
            match shot.hist.items().get(idx) {
              Some(a) => {
                let _ = shot.hist.replace_at(idx, a.translated(dx, dy))
              }
              None => ()
            }
          }
          shot.status = "已移动 \{shot.sel.length()} 条（\{dx.to_int()}, \{dy.to_int()}）"
          face.repaint()
        } else if shot.keymap.resolve(k, mod, kp.shift) is Some(act) {
          // 快捷键（`T465`）：工具与命令都从一张表查。默认值与旧行为逐条对齐；
          // 唯一的有意改动是 `Pin` 移到 Shift+P，把被贴图抢走的画笔裸 `p`
          // 还回来。设置面板开着时只放行"设置"本身——模态面板背后换工具、
          // 复制色值都看不见发生了什么。
          if !shot.settings_open || act == KeyAction::Settings {
            match act.tool() {
              Some(t) => {
                shot.tool = t
                shot.pending = None
                shot.drag = Drag::Idle
                shot.status = "工具：\{t.label()}（\{chords_text(shot.keymap.chords_of(act))}）"
              }
              None =>
                match act {
                  KeyAction::Save =>
                    // 没有底图时无可存之物：`bake_png` 只会返回空，回落那条又
                    // 藏窗重抓（拿不到就再失败一次），白闪一下窗口。
                    if shot.image.length() > 0 {
                      save_now() catch {
                        _ => shot.status = "保存失败"
                      }
                    }
                  KeyAction::CopyImage =>
                    copy_now() catch {
                      _ => shot.status = "复制失败"
                    }
                  KeyAction::Undo => {
                    let ok = shot.hist.undo()
                    // 撤销/重做会改条数与下标（`T452`）：选中必须放开，否则
                    // 下次方向键会挪到另一条标注上。
                    shot.sel = []
                    shot.sel_bases = []
                    shot.status = if ok {
                      "当前 \{shot.hist.count()} 条标注"
                    } else {
                      "没有可撤销的"
                    }
                  }
                  KeyAction::Redo => {
                    let ok = shot.hist.redo()
                    shot.sel = []
                    shot.sel_bases = []
                    shot.status = if ok {
                      "当前 \{shot.hist.count()} 条标注"
                    } else {
                      "没有可重做的"
                    }
                  }
                  KeyAction::CopyColor => copy_color_now()
                  KeyAction::Pin =>
                    pin_now() catch {
                      _ => shot.status = "贴图失败"
                    }
                  KeyAction::History => {
                    // 截图历史（`T457`）：面板是模态的，开它时先把设置关掉。
                    shot.recent_open = !shot.recent_open
                    if shot.recent_open {
                      shot.recent = load_recent()
                      shot.status = "历史：点一条换回底图继续编辑（Esc / I 关闭）"
                    } else {
                      shot.status = ""
                    }
                  }
                  KeyAction::Settings => {
                    shot.recent_open = false
                    shot.settings_open = !shot.settings_open
                    shot.status = if shot.settings_open {
                      "设置：点一行切换，Esc / 点面板外关闭"
                    } else {
                      ""
                    }
                  }
                  KeyAction::Split => {
                    shot.split.open = !shot.split.open
                    shot.recent_open = false
                    shot.settings_open = false
                    shot.status = if shot.split.open {
                      split_row_text(shot.split.n, shot.split.parts.length())
                    } else {
                      ""
                    }
                  }
                  KeyAction::PinManager => {
                    shot.pinmgr_open = !shot.pinmgr_open
                    if shot.pinmgr_open {
                      shot.settings_open = false
                      shot.recent_open = false
                      shot.split.open = false
                      sync_pin_rows()
                      shot.status = "贴图管理：\{pins.length()} 张（点一行提到最前 · × 关闭）"
                    } else {
                      shot.status = ""
                    }
                  }
                  KeyAction::Record =>
                    if shot.rec is Some(_) {
                      rec_stop()
                    } else {
                      rec_start()
                    }
                  KeyAction::Open => {
                    // 打开一张图片当底图（`T432` 阶段 3）：换底图之后整条链
                    // ——选区、手柄、标注、烧入、导出、复制——都按当前底图走。
                    let picked = app.open_file("打开要裁剪的图片") catch {
                      _ => None
                    }
                    match picked {
                      Some(path) =>
                        match @moonui.Fs::read_bytes(path) {
                          Some(bytes) =>
                            if is_png(bytes) {
                              load_image(bytes)
                              shot.status = "已换底图：\{path}"
                              println(
                                "loaded(png) \{bytes.length()}B \{shot.iw}x\{shot.ih} -> \{path}",
                              )
                            } else {
                              shot.status = "这个文件不是 PNG（只支持 PNG 底图）"
                            }
                          None => shot.status = "读不到：\{path}"
                        }
                      None => ()
                    }
                  }
                  KeyAction::Renumber => {
                    // 序号清零重排（`T456`）：只动序号、不碰其他标注；一条都
                    // 没有时如实说"没有序号"，不静默成功。
                    let n = shot.hist.renumber_from_zero()
                    if n == 0 {
                      shot.status = "没有序号可重排"
                    } else {
                      shot.status = "序号已从 1 重排（共 \{n} 个）"
                    }
                  }
                  KeyAction::ExitTool =>
                    if shot.tool.is_annot() {
                      shot.tool = Tool::Select
                      shot.status = "回到选择工具"
                    }
                  _ => ()
                }
            }
            face.repaint()
          }
        } else if (k == "PageUp" || k == "PageDown") &&
          shot.sel.length() > 0 &&
          !mod {
          // 层级（`T453`）：PageUp/PageDown 是各设计工具"置前/置后"的惯用键，
          // 且不占任何工具快捷键；Shift 时是一次到头（置前/置后）。
          // 只作用在**主选中项**（最后一条）——多选下"把这几条一起置前"要
          // 保持组内相对次序，是另一件事，这里先不猜。
          let idx = shot.sel[shot.sel.length() - 1]
          let n = shot.hist.count()
          let moved : Int32? = if kp.shift {
            if k == "PageUp" {
              shot.hist.raise_to_front(idx)
            } else {
              shot.hist.send_to_back(idx)
            }
          } else if k == "PageUp" {
            shot.hist.raise_at(idx)
          } else {
            shot.hist.lower_at(idx)
          }
          match moved {
            Some(ni) => {
              // 下标交换了：组里指向"那条"的项也要跟着改，否则下一次操作
              // 会作用到被换过来的邻居上。
              for i in 0..<shot.sel.length() {
                if shot.sel[i] == idx {
                  shot.sel[i] = ni
                }
              }
              shot.status = "层级：第 \{ni + 1} / \{n} 层"
            }
            None =>
              shot.status = if k == "PageUp" {
                "已在最上层"
              } else {
                "已在最下层"
              }
          }
          face.repaint()
        } else if (
            k == "LeftBracket" ||
            k == "RightBracket" ||
            k == "[" ||
            k == "]" ||
            k == "{" ||
            k == "}"
          ) &&
          shot.sel.length() > 1 {
          // 对齐（`T453`）：`[` 左齐、`]` 右齐；Shift 时 `{`/`}` 是上齐/下齐。
          // 六向单键不够分，取"左右一对 + 上下由 Shift 同位"，是各家画图
          // 工具的常见折中。居中与分布不占键位，见 `PARITY.md` 的说明。
          // 两种键名都收：mac 上报的是打得出来的字符（Shift 时就是 `{`），
          // 有的后端报物理键名，不能只认一种。
          let axis = if k == "{" {
            3
          } else if k == "}" {
            5
          } else if k == "[" || k == "LeftBracket" {
            if kp.shift {
              3
            } else {
              0
            }
          } else if kp.shift {
            5
          } else {
            2
          }
          let picked : Array[Annot] = []
          for i in shot.sel {
            match shot.hist.items().get(i) {
              Some(a) => picked.push(a)
              None => ()
            }
          }
          let aligned = align_annots(picked, axis)
          for i in 0..<shot.sel.length() {
            if i < aligned.length() {
              let _ = shot.hist.replace_at(shot.sel[i], aligned[i])
            }
          }
          shot.status = match axis {
            0 => "左对齐"
            2 => "右对齐"
            3 => "上对齐"
            _ => "下对齐"
          }
          face.repaint()
        } else if (k == "-" || k == "_" || k == "=" || k == "+") &&
          shot.sel.length() > 1 {
          // 居中与分布（`T454`）：`-` 水平居中、`=` 垂直居中（两条相邻的普通
          // 键，直觉是"收到中线"）；Shift 的 `_`/`+` 是垂直/水平等距分布。
          // 分布要三条起步，两条时给一句状态而不是静默无效。
          let picked : Array[Annot] = []
          for i in shot.sel {
            match shot.hist.items().get(i) {
              Some(a) => picked.push(a)
              None => ()
            }
          }
          let centered = k == "-" || k == "="
          if !centered && picked.length() < 3 {
            shot.status = "分布至少要选 3 条（当前 \{picked.length()} 条）"
          } else {
            let next = if centered {
              align_annots(picked, if k == "-" { 1 } else { 4 })
            } else {
              distribute_annots(picked, if k == "_" { 1 } else { 0 })
            }
            for i in 0..<shot.sel.length() {
              if i < next.length() {
                let _ = shot.hist.replace_at(shot.sel[i], next[i])
              }
            }
            shot.status = if centered {
              if k == "-" {
                "水平居中"
              } else {
                "垂直居中"
              }
            } else if k == "_" {
              "垂直等距分布"
            } else {
              "水平等距分布"
            }
          }
          face.repaint()
        } else if k == "Escape" {
          // 先退标注工具（画到一半想退出当前工具是最常见的误按），再退选中，
          // 最后才退出（`T452` 插在中间：Esc 的第一直觉是"放开我抓着的东西"）。
          if shot.rec is Some(_) {
            // 录制中 Esc = 停止并保存（与 ⌘R 停止同一条收尾），页面不动。
            rec_stop()
          } else if shot.pinmgr_open {
            shot.pinmgr_open = false
            shot.status = ""
            face.repaint()
          } else if shot.split.open {
            shot.split.open = false
            shot.status = ""
            face.repaint()
          } else if shot.recent_open {
            shot.recent_open = false
            shot.status = ""
            face.repaint()
          } else if shot.settings_open {
            shot.settings_open = false
            shot.status = ""
            face.repaint()
          } else if shot.sel.length() > 0 {
            shot.sel = []
            shot.sel_bases = []
            shot.status = "已取消选中"
            face.repaint()
          } else if shot.tool.is_annot() {
            shot.tool = Tool::Select
            shot.pending = None
            shot.drag = Drag::Idle
            shot.status = "回到选择工具"
            face.repaint()
          } else if resident {
            // 常驻（`T469`）：Esc 只回主设置页，进程不退出——托盘「退出」
            // 才是唯一真退出。主页面不是"收进托盘"：那一步是关窗（标题栏 ×）。
            exit_capture()
            println("ESC back-to-main")
          } else {
            app.quit()
          }
        }
      }
      // 右键不再退进程（`T469`）：托盘「退出」是唯一出口。截图页上的右键
      // 回到主设置页（等于"取消这次截图"）；主设置页上右键什么都不做。
      @moonui.MouseDown(_, @moonui.Right, _, _) =>
        if shot.mode is ShotPage {
          exit_capture()
        }
      _ => ()
    }
    // 每个事件收尾再摆一次放大镜：拖拽起止、双击整屏、工具键回 Idle 这些
    // "显隐该变"的点都在上面各分支里，逐条插调用既啰嗦又容易漏；`loupe_bolt`
    // 自己对显隐去重，藏着的帧不重复下发。
    loupe_bolt()
  })
  // 启动页（`T470`）：主设置窗一直显示；截图层是 `probe`/显式指定的脚本链，
  // 这种情况只亮覆盖窗（那些探针拍的是截图层）。
  if mode0 is ShotPage {
    win_shot.show()
  } else {
    win_main.show()
  }
  // 全局截屏热键（`T486`）：**默认空 = 不注册**，用户在主页第 6 行设了才装。
  // 旧的 `set_global_hotkeys` 三枚固定键（⌘⌥Space / ⌘⌥← / ⌘⌥→，播放器示例
  // 的键位）不再装——截图工具顺手劫持 ⌘⌥←/→ 是不对的，而且那三枚不可配。
  // 录制中热键的语义是「停止」（`T464`），其余时间"随时抓一张"（`T470`）。
  let hotkey_cb = fn(_code) {
    if shot.rec is Some(_) {
      rec_stop_slot() catch {
        _ => ()
      }
      return
    }
    if shot.mode is MainPage {
      enter_capture() catch {
        _ => ()
      }
    } else {
      recapture() catch {
        _ => ()
      }
    }
  }
  hotkey_apply = fn(chord) {
    @native-common.native_hotkey_bind(chord, 3, hotkey_cb)
  }
  // 探针开关需要"已装的热键"才有码可灌；没配热键的探针进程临时借
  // ⌘⌥Space 装一枚（只在这条取证路径里生效）。
  let hotkey_probe_on = @env.get_env_var("MOON_SHOT_HOTKEY_PROBE") is Some(_)
  let startup_chord = if shot.hotkey.length() > 0 {
    shot.hotkey
  } else if hotkey_probe_on {
    "cmd+alt+space"
  } else {
    ""
  }
  let hotkey_rc = hotkey_apply(startup_chord)
  if startup_chord.length() > 0 && hotkey_rc != 0 {
    println("HOTKEY bind chord=\{startup_chord} rc=\{hotkey_rc}")
    shot.status = "全局热键装不上（rc=\{hotkey_rc}）：\{startup_chord}"
  }
  // 托盘常驻（`T443`）：图标 + 三项菜单（截取 / 设置 / 分隔符 / 退出）。
  // 托盘菜单的回调是**同步**的（`T86⑥`：`NSMenu.performActionForItemAtIndex:`
  // / `WM_COMMAND` 在追踪循环里当场解析），所以这里只做轻活：重抓走
  // `recapture()`（异步 ticker），设置只翻一个布尔，退出直接置账。
  //
  // 零新 ABI：`set_tray_icon` / `set_tray_menu` 都是 `T86⑥` 的平台能力。
  // Linux 半在 `T494` 接上了 StatusNotifierItem + dbusmenu；非 KDE/没有
  // watcher 时仍返回 -1，这里 `catch` 静默收下，程序照常跑，只是没有托盘。
  //
  // 图标 stem：`assets/logo/moonshot`（mac 补 `.png`、Windows 补 `.ico`，
  // 与 Dock/任务栏同一枚）。cwd 是仓库根（`moon run` 的约定，见 moon.pkg 末尾）。
  // `T469`：托盘常驻**不再需要环境变量**——主窗口关进托盘之后，托盘就是唯一
  // 入口，没有它用户就再也叫不回来。只有脚本链（`scripted`）不装：那些探针
  // 跑完必须退出，托盘留着反而多一个悬空入口。
  let tray_on = !scripted
  // 当前的三个菜单项（`T464` 起菜单随录制状态重建）：`MOON_SHOT_TRAY_CLICK`
  // 取证开关要拿**最新**那一份去 `fire`，所以对象存放在外面，重建时就地换。
  let mut tray_item_capture = @moonui.MenuItem(tray_label(Capture))
  let mut tray_item_settings = @moonui.MenuItem(tray_label(Settings))
  let mut tray_item_quit = @moonui.MenuItem(tray_label(Quit))
  let tray_action = fn(action : TrayAction) -> Unit raise @moonui.UiError {
    println("TRAY_ACTION action=\{action.name()}")
    match action {
      Capture =>
        // 截取：进截图层并重抓一帧。`enter_capture` 在同页时会早退，所以这里
        // 先无条件把覆盖窗叫到前面——托盘点的意思就是"现在抓一张"。
        // 录制中这一项换成「停止录制」（`T464`）：覆盖窗藏着，托盘是用户
        // 点得到的入口。
        if shot.rec is Some(_) {
          rec_stop_slot()
        } else if shot.mode is MainPage {
          enter_capture()
        } else {
          win_shot.show()
          recapture()
        }
      Settings => {
        // 设置：回主设置页。`exit_capture` 会顺手把 Dock 图标补回来
        // （补修⑨：主窗口可见就亮图标）。
        exit_capture()
        println("TRAY_SETTINGS mode=main dock=visible")
      }
      Quit => {
        println("TRAY_QUIT")
        app.quit()
      }
    }
  }
  // 装/重建菜单：录制状态变了就重来一次（`T464`），第一项在「截取」与
  // 「停止录制」之间换。菜单项每次重建都新建——原生侧只认传进去的那份。
  let tray_install = fn() -> Bool {
    if !tray_on {
      return false
    }
    let rec_on = match shot.rec {
      Some(_) => true
      None => false
    }
    tray_item_capture = @moonui.MenuItem(
      if rec_on {
        "停止录制"
      } else {
        tray_label(Capture)
      },
    )
    tray_item_settings = @moonui.MenuItem(tray_label(Settings))
    tray_item_quit = @moonui.MenuItem(tray_label(Quit))
    let _ = tray_item_capture.on(fn(_) {
      tray_action(Capture) catch {
        _ => ()
      }
    })
    let _ = tray_item_settings.on(fn(_) {
      tray_action(Settings) catch {
        _ => ()
      }
    })
    let _ = tray_item_quit.on(fn(_) { tray_action(Quit) catch { _ => () } })
    let mut ok = true
    @platform-services.set_tray_menu(
      app,
      @moonui.Menu("Moon Shot", [
        @moonui.MenuNode::Item(tray_item_capture),
        Item(tray_item_settings),
        Separator,
        Item(tray_item_quit),
      ]),
    ) catch {
      _ => ok = false
    }
    ok
  }
  if tray_on {
    // 安装读数：`set_tray_icon` / `set_tray_menu` 失败才 raise，所以这里记
    // "有没有抛"；真正"装上了没有"读 `native_tray_probe`（原生对象自己的
    // 状态：位 0 建起来了 / 位 1 图标 / 位 2 菜单 / 8..23 顶层项数）。
    let mut icon_ok = true
    @platform-services.set_tray_icon(app, "assets/logo/moonshot") catch {
      _ => icon_ok = false
    }
    let menu_ok = tray_install()
    let (built, has_icon, has_menu, n_items) = @native-common.native_tray_probe()
    println(
      "TRAY icon_call=\{icon_ok} menu_call=\{menu_ok} built=\{built} icon=\{has_icon} menu=\{has_menu} items=\{n_items} resident=\{resident}",
    )
  }
  tray_refresh_slot = fn() { let _ = tray_install() }
  // 取证开关（`T443`）：`MOON_SHOT_TRAY_CLICK=<动作名>` 启动后隔一拍走一次
  // 菜单项**自己的回调**（与真点同一段 `tray_action`）。本机注入不了托盘点击
  // （辅助功能授权），这与 `T91⑥` 的 `click_tray_item` 是同一条边界：那条走
  // 原生派发（真点），这条走 Core 侧回调——验"菜单项挂上了、点下来落到同一
  // 条动作"。
  match @env.get_env_var("MOON_SHOT_TRAY_CLICK") {
    Some(name) => {
      let act = tray_action_of_name(name)
      match act {
        Some(action) => {
          let click_ticker = @moonui.Ticker()
          let start = @native-common.native_time_ms()
          let _ = app.post_animation(click_ticker, 100, fn(
            _f,
          ) -> Bool raise @moonui.UiError {
            if @native-common.native_time_ms() - start < 500 {
              return true
            }
            println("TRAY_CLICK \{name}")
            // 走菜单项对象自己的 `fire`（不经原生树）：验 Core 侧回调。
            let _ = match action {
              Capture => tray_item_capture.fire()
              Settings => tray_item_settings.fire()
              Quit => tray_item_quit.fire()
            }
            // 这一钩只跑一遍。`capture` 的重抓链是异步的（藏窗 180ms 再抓），
            // 立刻退会把读数截掉——给 1.2s 再把应用收掉；`quit` 动作自己已经
            // 置了退出账，这里只是兜底（`App::quit` 幂等）。
            let quit_ticker = @moonui.Ticker()
            let t0 = @native-common.native_time_ms()
            let _ = app.post_animation(quit_ticker, 100, fn(_f) {
              if @native-common.native_time_ms() - t0 < 1200 {
                return true
              }
              println("TRAY_CLICK done img=\{shot.iw}x\{shot.ih}")
              app.quit()
              false
            })
            false
          })
        }
        None => {
          println(
            "TRAY_CLICK 未知动作名：\{name}（capture / settings / quit）",
          )
          app.quit()
        }
      }
    }
    None => ()
  }
  // 取证开关（`T441`）：`MOON_SHOT_HOTKEY_PROBE=<命令码>[,<命令码>...]` 启动后
  // 直接调**已装的热键回调**（`native_hotkey_probe`，本机注入不了真键），每颗
  // 码之间隔 900ms（重抓链要空出来），跑完打印结果退出。这条验不到"真按键被
  // 系统识别"那一段（那是 Carbon 的事，`T208` 同类欠账），验的是"装上、码能
  // 回来、回来之后真的重抓了"。
  //
  // 边界：①键位不可配（C 半写死，配置 UI 不存在，见 `adapter.h` 热键段）；
  // ②三个码都做同一件事——这张表原本是给音乐播放器的（播放/上一首/下一首），
  // 截图这边没有"上一个/下一个"可言；③Windows 空桩、Wayland 无 portal 时
  // `set_global_hotkeys` 静默收下、回调永不触发，也就是"没有热键"，不报错。
  match @env.get_env_var("MOON_SHOT_HOTKEY_PROBE") {
    Some(v) => {
      let codes : Array[Int32] = []
      for part in v.split(",") {
        let s = part.trim()
        if s.length() > 0 {
          codes.push((@string.from_str(s[:]) : Int32) catch { _ => 0 })
        }
      }
      if codes.length() > 0 {
        let probe_ticker = @moonui.Ticker()
        let mut fired = 0
        let mut last_at = @native-common.native_time_ms()
        let started = last_at
        let _ = app.post_animation(probe_ticker, 100, fn(_f) -> Bool {
          let now = @native-common.native_time_ms()
          // 先让覆盖窗上屏 600ms（热键回调里会藏窗），之后每 900ms 灌一颗码：
          // 重抓链本身就是 180ms + 一拍，挤在一起会看到 `recapturing` 把人挡掉。
          if now - started < 600 || now - last_at < 900 {
            return true
          }
          if fired >= codes.length() {
            println(
              "HOTKEY_PROBE done fired=\{fired} img=\{shot.iw}x\{shot.ih}",
            )
            app.quit()
            return false
          }
          let code = codes[fired]
          let rc = @native-common.native_hotkey_probe(code)
          println("HOTKEY_PROBE fire code=\{code} rc=\{rc}")
          fired = fired + 1
          last_at = now
          true
        })
      }
    }
    None => ()
  }
  // 取证开关：`MOON_SHOT_DEMO_TEXT=1` 用**真 NSTextView 路径**把一段文字走完
  // 「组合 → 上屏 → 落章」，不依赖辅助功能授权（不是模拟键盘，是直接调代理
  // 的 `setMarkedText:` / `insertText:`）。
  //
  // 这条链路本来是本机验不了的：注入按键要授权，而授权按 responsible process
  // 记。替投把"代理真的收得住字、会话真的读得到"变成可复现的证据。
  // **它验不了**"用户按键 → 系统输入法 → 代理"那一段（那是系统的事）。
  // 值给 `edit` 时**停在组合中**不落章：这样离屏快照能拍到编辑态（落点框 +
  // 组合串下划线 + 光标）——落章之后那三样就没了。
  match @env.get_env_var("MOON_SHOT_DEMO_TEXT") {
    Some(mode) =>
      if shot.has_region {
        text_start(
          shot.rect.x0 + shot.rect.width() * 0.10,
          shot.rect.y0 + shot.rect.height() * 0.30,
        )
        match shot.edit {
          Some(e) =>
            if e.proxy {
              let h = win_shot.handle()
              let _ = @native-common.window_ime_compose(h, "ni hao")
              if mode != "edit" {
                let _ = @native-common.window_ime_commit(h, "你好 MoonUI")
              }
            }
          None => ()
        }
        if mode == "edit" {
          // 组合串要靠镜像才画得出来，泵的下一拍在 33ms 之后；这里先手动镜像
          // 一次，免得快照那一刻会话里还是空的。
          match shot.edit {
            Some(e) => {
              let _ = e.mirror(
                @native-common.window_ime_text(win_shot.handle()),
                @native-common.window_ime_marked(win_shot.handle()),
                @native-common.window_ime_caret(win_shot.handle()),
              )
              face.repaint()
            }
            None => ()
          }
          shot.status = "演示：组合中（快照拍编辑态）"
        } else {
          text_commit()
          shot.status = "演示文字（真 NSTextView 路径：组合 → 上屏 → 落章）"
        }
      }
    None => ()
  }
  // 文字编辑泵（`T434`）：代理的文本 / 光标是**拉**的（`canvas_ime_text` 这类
  // 同步读回），没有事件通知，所以用一条常驻节拍把变化镜像进会话。33ms 约
  // 30fps：组合串跟着打字节奏刷新，这个延迟肉眼看不出；再快只是白烧 CPU。
  //
  // 用**另一只** `Ticker`：`post_animation` 在同一只 ticker 上只认一条链
  // （`t.id is Some` 直接返回 false），与自动保存共用会把那条链挤掉。
  let pump_ticker = @moonui.Ticker()
  let _ = app.post_animation(pump_ticker, 33, fn(
    _first,
  ) -> Bool raise @moonui.UiError {
    match shot.edit {
      Some(e) =>
        if e.proxy {
          let changed = @native-common.window_ime_text(win_shot.handle())
          let marked = @native-common.window_ime_marked(win_shot.handle())
          let caret = @native-common.window_ime_caret(win_shot.handle())
          if e.mirror(changed, marked, caret) {
            face.repaint()
          }
        }
      None => ()
    }
    // 永远续下一拍：会话开/关很频繁，停链再起链容易漏一拍（关掉会话的同一圈
    // 又按了 T 就会少一次点火），而空转一拍只是一次 match。
    true
  })
  // 贴图窗的文字泵（`T462`）：代理按窗口各挂一只，所以每张有编辑会话的贴图
  // 各自拉一次。与主窗口那条同一节拍、互不干扰。
  let pin_pump = @moonui.Ticker()
  let _ = app.post_animation(pin_pump, 33, fn(_first) -> Bool {
    for p in pins {
      match p.edit {
        Some(e) =>
          if e.proxy {
            let changed = @native-common.window_ime_text(p.win.handle())
            let marked = @native-common.window_ime_marked(p.win.handle())
            let caret = @native-common.window_ime_caret(p.win.handle())
            if e.mirror(changed, marked, caret) {
              p.canvas.repaint() catch {
                _ => ()
              }
            }
          }
        None => ()
      }
    }
    true
  })
  // 跟随光标切屏（`T440` 补）：在 A 屏开始截图后把鼠标移到 B，覆盖窗自动
  // 迁到 B 并重抓一帧，用户不必退出重进。这是"单屏覆盖"取舍下的补丁——
  // **一次拖选跨两块屏仍不支持**（一只窗口只有一个 backing scale，见 `T440`
  // 段注）：手势进行中不迁，空闲且光标落到另一块屏时才迁。
  //
  // 条件刻意收得紧，任何一条不满足都保持不动：
  // - `follow_cursor`：`MOON_SHOT_DISPLAY` 显式选屏时关掉。取证开关把窗口
  //   钉在副屏上，真光标却在主屏——不关的话一拍（33ms）就被迁回来，读数全丢。
  // - 没有用户手拖的选区 / 没有手势 / 没在录屏 / 没有面板与文字编辑：这些
  //   状态下换屏会把正在进行的操作落到另一套坐标上。悬停自动框选出来的
  //   选区例外（见下面的条件注）。
  // - `from_capture`：`⌘O` 打开的图是在编辑既有图片，换屏等于把它换成桌面。
  let follow_cursor = @env.get_env_var("MOON_SHOT_DISPLAY") is None
  let switch_ticker = @moonui.Ticker()
  let mut switching = false
  // 放大镜画布的延迟解码（切屏提速）：解码一整帧是这次切换里仅次于系统抓屏的
  // 大头（实测 5120×2880 约 170–200ms，2560×1440 约 40–80ms）。它只服务放大
  // 镜取色，选框跟随完全不需要，所以先把它挪出同步链，等光标停稳再解——别在
  // 用户正拖着框的时候冻主线程。
  // 每次切换换一个代号：期间又切屏就把旧请求作废，避免把旧屏的画布装回来。
  let mut decode_gen = 0
  let mut decode_bytes : Bytes = b""
  // 光标静止检测（延迟解码用）：位置与上次比较，`<= 2` 点算没动（手抖）。
  let mut last_mx = 0
  let mut last_my = 0
  let mut last_mouse_seen = false
  let mut still_ms = 0
  // 把新抓的一帧收进会话。与 `recapture` 收敛到同一组字段，另外清掉旧屏上
  // 的选区/过渡——它们按旧屏口径算出来，留着会画在错误的位置。
  let apply_switched_capture = fn(bytes : Bytes) -> Unit raise @moonui.UiError {
    shot.scale = scale
    if bytes.length() == 0 {
      shot.status = "切换显示器后重抓失败（仍是旧图）"
    } else {
      shot.image = bytes
      shot.full = bytes
      shot.from_capture = true
      shot.iw = if bytes.length() >= 24 { be32(bytes, 16) } else { 0 }
      shot.ih = if bytes.length() >= 24 { be32(bytes, 20) } else { 0 }
      // 底图控件也得换，否则画布停在旧屏那张（与 `recapture` 同一个坑）。
      bg.set_image_bytes(bytes) catch {
        _ => ()
      }
      // 放大镜画布延迟解码（见上面变量段注）。这一段窗口里 `shot.img` 是
      // None，放大镜不画，但选框/暗化/标注都正常；复位静止计时，让解码
      // 至少等光标停稳 140ms 再动手。
      shot.img = None
      decode_gen = decode_gen + 1
      decode_bytes = bytes
      still_ms = @native-common.native_time_ms()
      shot.status = ""
    }
    shot.has_region = false
    shot.auto = false
    shot.anim = None
    shot.drag = Drag::Idle
    shot.rect = Rect::new(0.0, 0.0, 0.0, 0.0)
    shot.sel = []
    shot.sel_bases = []
    shot.sel_preview = Rect::new(0.0, 0.0, 0.0, 0.0)
    shot.pending = None
    shot.pen_pts = []
    shot.hover_ms = 0
    // 窗口列表按新屏的原点与 scale 重算（`relocate_window_list`）；放大镜
    // 的取样源与落点也换到新底图。光标按新屏本地坐标重填，否则迁移后的
    // 第一帧放大镜会停在旧位置或干脆不画。
    refresh_windows() catch {
      _ => ()
    }
    match @native-common.native_mouse_global() {
      Some((cx, cy)) => {
        let lx = cx.to_double() - disp_x
        let ly = cy.to_double() - disp_y
        shot.cursor = if lx >= 0.0 && lx <= lw && ly >= 0.0 && ly <= lh {
          Some((lx, ly))
        } else {
          None
        }
      }
      None => shot.cursor = None
    }
    loupe_bolt()
    face.repaint()
  }
  let switch_display_to = fn(idx : Int32) -> Unit raise @moonui.UiError {
    if switching || idx < 0 || idx >= displays.length() || idx == display_index {
      return
    }
    switching = true
    let t0 = @native-common.native_time_ms()
    let d = displays[idx]
    let next_scale = if d.scale_pm > 0 {
      d.scale_pm.to_double() / 1000.0
    } else {
      sys_scale
    }
    let next_pw = maxi(1, display_px_wide(d))
    let next_ph = maxi(1, display_px_high(d))
    let next_dx = d.x.to_double()
    let next_dy = d.y.to_double()
    // 抓屏**先**、挪窗**后**：抓屏在 mac 上是同步阻塞的（SCK 一整帧），
    // 期间用户还看着旧屏；先挪的话画面会先跳到一个尺寸/内容都不对的窗口上，
    // 冻结结束才刷新，看起来就是"切过去卡一下"。
    let finish = fn(
      bytes : Bytes,
      cap_ms : Int32,
    ) -> Unit raise @moonui.UiError {
      let t1 = @native-common.native_time_ms()
      display_index = idx
      scale = next_scale
      pw = next_pw
      ph = next_ph
      disp_x = next_dx
      disp_y = next_dy
      lw = next_pw.to_double() / next_scale
      lh = next_ph.to_double() / next_scale
      win_shot.set_size(@moonui.LogicalSize(lw, lh))
      win_shot.set_position(@moonui.LogicalPoint(disp_x, disp_y))
      apply_switched_capture(bytes)
      switching = false
      let t2 = @native-common.native_time_ms()
      println(
        "DISPLAY_SWITCH idx=\{display_index} view=\{lw.to_int()}x\{lh.to_int()} pos=\{disp_x.to_int()},\{disp_y.to_int()} img=\{shot.iw}x\{shot.ih} bytes=\{bytes.length()} cap_ms=\{cap_ms} apply_ms=\{t2 - t1} total_ms=\{t2 - t0}",
      )
    }
    // mac：按显示器抓屏。
    //
    // 缓存没命中（比如 `MOON_SHOT_START=capture` 直接进截图层，没走
    // `recapture`）时才走这条路：顺手把**所有**屏补齐进 `caps`，第一次跨屏
    // 付 N 次抓屏，之后都走缓存。抓屏仍发生在挪窗之前，覆盖窗还压在旧屏上。
    // Windows / Linux 没有排除档，要先把覆盖窗藏起来、等 compositor 撤掉
    // 再抓（与 `recapture` 同一纪律，节拍也用独立的 Ticker）。
    let cached = if idx < caps.length() { caps[idx] } else { b"" }
    if cached.length() > 0 {
      // 缓存命中（正常路径）：开截图层 / 热键重抓时已经把每块屏都抓过一帧，
      // 这里只换图 + 挪窗，**0 次抓屏**。切屏从 200–400ms 降到十几毫秒，
      // 与 Snow Shot"开始截图即全屏快照"是同一套语义（快照冻结在会话开始）。
      finish(cached, 0)
    } else if @native-common.native_host_platform() == 1 {
      let _ = snapshot_all()
      finish(caps[idx], @native-common.native_time_ms() - t0)
    } else {
      win_shot.hide()
      let start = @native-common.native_time_ms()
      let _ = app.post_animation(switch_ticker, 60, fn(
        _f,
      ) -> Bool raise @moonui.UiError {
        if @native-common.native_time_ms() - start < 180 {
          return true
        }
        let c0 = @native-common.native_time_ms()
        let _ = snapshot_all()
        finish(caps[idx], @native-common.native_time_ms() - c0)
        win_shot.show()
        false
      })
    }
  }
  let screen_ticker = @moonui.Ticker()
  // 切屏防抖靠**光标深度**而不是停留计时：`pick_display_inside` 在屏幕接缝
  // 两侧各留 24 点死区，光标在死区里保持当前屏，真正探进另一块屏才切。这样
  // 正常跨屏几乎无额外延迟，又不会因为接缝上的一像素抖动反复触发同步抓屏
  // （实测一次 ~120–280ms，来回抖就是"一碰一卡"）。
  let switch_margin = 24
  let _ = app.post_animation(screen_ticker, 33, fn(
    _first,
  ) -> Bool raise @moonui.UiError {
    let now = @native-common.native_time_ms()
    let mouse = @native-common.native_mouse_global()
    // 光标静止跟踪：位移 ≤2 点算没动（手抖不重置计时）。静止多久用
    // `still_ms` 记，供延迟解码挑一个"用户没在拖"的时机。
    match mouse {
      Some((mx, my)) =>
        if !last_mouse_seen ||
          absf(mx.to_double() - last_mx.to_double()) +
          absf(my.to_double() - last_my.to_double()) >
          2.0 {
          last_mx = mx
          last_my = my
          last_mouse_seen = true
          still_ms = now
        }
      None => ()
    }
    // 延迟的放大镜画布（见 `decode_gen` 段注）：切完屏先让选框跟手，等光标
    // 停稳 140ms（或已经落了选区、不再拖）再把那一帧解出来。离开截图层就
    // 作废，别在主页面解一张屏图。
    if decode_gen > 0 {
      if !(shot.mode is ShotPage) {
        decode_gen = 0
      } else if shot.has_region || now - still_ms >= 140 {
        decode_gen = 0
        shot.img = decode_png(decode_bytes)
        loupe_bolt()
        face.repaint()
      }
    }
    let ready = follow_cursor &&
      shot.mode is ShotPage &&
      !switching &&
      !recapturing &&
      // 悬停自动框选（`shot.auto`）留下的选区不算"用户已选"：光标一离开 A，
      // 覆盖窗就收不到鼠标事件了，最后一拍悬停到的窗口会一直挂在
      // `has_region` 上，把切屏条件永远挡死——这正是"鼠标移到 B 还是没反应"
      // 的根因。这种选区本来就要随旧屏一起丢掉，所以放行；用户手拖出来的
      // 选区（`!auto`）仍然挡住切换，避免误丢已调好的框。
      (!shot.has_region || shot.auto) &&
      shot.drag is Drag::Idle &&
      shot.rec is None &&
      shot.from_capture &&
      // 不要求 `image` 非空：启动那一拍抓屏失败（锁屏 / 授权刚恢复）时，
      // 允许把光标移到另一块屏再试一次，而不是把用户锁死在"抓屏失败"态。
      !shot.settings_open &&
      !shot.recent_open &&
      !shot.pinmgr_open &&
      !shot.split.open &&
      !shot.keys_open &&
      !shot.wm_open &&
      !shot.fonts_open
    if ready {
      match mouse {
        Some((cx, cy)) =>
          match pick_display_inside(displays, (cx, cy), switch_margin) {
            Some(idx) => if idx != display_index { switch_display_to(idx) }
            None => ()
          }
        None => ()
      }
    }
    true
  })
  // 无人值守自动保存：设 `MOON_SHOT_AUTOSAVE_MS=<毫秒>` 到点就走完整条
  // "藏窗 → 等 180ms → 按选区重抓 → 落盘"的链路。
  //
  // 为什么需要这条：mac 上注入按键要辅助功能授权（本机没有，实测
  // `osascript ... key code 36` 直接 -10004 权限违例），所以"按 Enter 存图"
  // 这条最常用的路径没法用模拟键盘验；而它恰恰包含"没选区 = 整屏"与"藏窗
  // 之后重抓"两个容易写错的地方。给一个定时器走同一条函数，就把整条链路
  // 变成了可脚本化的判据（配合 `MOON_SHOT_DEMO_REGION` 还能验局部保存）。
  let autosave_ms = match @env.get_env_var("MOON_SHOT_AUTOSAVE_MS") {
    Some(v) => (@string.from_str(v[:]) : Int32) catch { _ => 0 }
    None => 0
  }
  // 无人值守取色复制：`MOON_SHOT_DEMO_COPY_COLOR=x,y` 启动后按这颗逻辑坐标
  // 取色并写文本剪贴板，然后退出。`C` 那条分支原先因为没有辅助功能授权一直
  // 是空账（见 TODO「`C` 复制的真机读数」）；把取色复制抽成函数之后，这条
  // 开关就把它变成了可脚本化的读数。
  match @env.get_env_var("MOON_SHOT_DEMO_COPY_COLOR") {
    Some(v) =>
      match parse_point(v) {
        Some((cx, cy)) => {
          shot.cursor = Some((cx, cy))
          let start = @native-common.native_time_ms()
          let _ = app.post_animation(ticker, 100, fn(_f) -> Bool {
            if @native-common.native_time_ms() - start < 300 {
              return true
            }
            copy_color_now()
            app.quit()
            false
          })
        }
        None => ()
      }
    None => ()
  }
  let autosave_copy = @env.get_env_var("MOON_SHOT_AUTOSAVE_COPY") is Some(_)
  if autosave_ms > 0 && !autosave_copy {
    let autosave_start = @native-common.native_time_ms()
    let _ = app.post_animation(ticker, 100, fn(
      _f,
    ) -> Bool raise @moonui.UiError {
      if @native-common.native_time_ms() - autosave_start < autosave_ms {
        return true
      }
      save_now()
      false
    })
  }
  // 常驻链取证（`T443`）：`MOON_SHOT_TRAY=1 MOON_SHOT_TRAY_SAVE_MS=<毫秒>`
  // 到点走一次 `save_now()`，然后打印"窗还开着吗 / 进程还在吗"就读数。
  // 这条验的是常驻态的分支：保存后**藏窗不退出**（`TRAY_RESIDENT hidden`），
  // 而不是像脚本链那样 900ms 收尾退出。读数完再自己退出，否则 `moon run`
  // 永远不返回。
  if tray_opt is Some(_) && tray_save_ms > 0 {
    let save_start = @native-common.native_time_ms()
    let _ = app.post_animation(ticker, 100, fn(
      _f,
    ) -> Bool raise @moonui.UiError {
      if @native-common.native_time_ms() - save_start < tray_save_ms {
        return true
      }
      println("TRAY_SAVE resident=\{resident} before")
      save_now()
      let (_, _, _, _) = @native-common.native_tray_probe()
      println(
        "TRAY_SAVE after img=\{shot.iw}x\{shot.ih} annots=\{shot.hist.count()} saved=\{shot.saved}",
      )
      let quit_ticker = @moonui.Ticker()
      let t0 = @native-common.native_time_ms()
      let _ = app.post_animation(quit_ticker, 100, fn(_f) {
        if @native-common.native_time_ms() - t0 < 900 {
          return true
        }
        app.quit()
        false
      })
      false
    })
  }
  // 无人值守复制：设 `MOON_SHOT_AUTOSAVE_COPY=1` 与 `MOON_SHOT_AUTOSAVE_MS`
  // 一起用时，到点走**复制**而不是存盘。
  //
  // 理由与自动保存同一条：Shift+Enter 注入不了（辅助功能授权），而"剪贴板里
  // 真的是那张带标注的图"只有真跑一次才能证。跑完用 `osascript -e 'clipboard
  // info'` 就能看到 `PNG` 这一项。
  if autosave_ms > 0 && autosave_copy {
    let copy_start = @native-common.native_time_ms()
    let _ = app.post_animation(ticker, 100, fn(
      _f,
    ) -> Bool raise @moonui.UiError {
      if @native-common.native_time_ms() - copy_start < autosave_ms {
        return true
      }
      copy_now()
      finish()
      false
    })
  }
  // 无人值守贴图（`T439`）：设 `MOON_SHOT_DEMO_PIN=<张数>` 时启动后按 `P`
  // 那条路连贴 N 张（走同一个 `pin_now`，不绕过它另写一份），打印每张的尺寸/
  // 落点/窗口读数，然后退出。本机注入不了按键，这条把"贴图窗真的开出来、
  // 无边框、层级、拖动带都挂上了"变成可脚本化的读数。
  match @env.get_env_var("MOON_SHOT_DEMO_PIN") {
    Some(v) => {
      let want = (@string.from_str(v[:]) : Int32) catch { _ => 1 }
      let n_pins = maxi(1, want)
      let pin_start = @native-common.native_time_ms()
      let mut pin_done = false
      let _ = app.post_animation(pin_ticker, 100, fn(
        _f,
      ) -> Bool raise @moonui.UiError {
        if pin_done {
          return false
        }
        if @native-common.native_time_ms() - pin_start < 600 {
          return true
        }
        pin_done = true
        let mut i = 0
        while i < n_pins {
          pin_now()
          i = i + 1
        }
        let live = pins.length()
        // 管理页（`T461`）：`MOON_SHOT_DEMO_PINMGR=1` 时把 ⌘P 那条路走一遍，
        // 读出"页开了、行数与贴图数一致、行文案带真实落点"，快照那条链会
        // 把面板画进 PNG。
        if @env.get_env_var("MOON_SHOT_DEMO_PINMGR") is Some(_) {
          shot.pinmgr_open = true
          shot.settings_open = false
          shot.recent_open = false
          sync_pin_rows()
          println(
            "PINMGR open=\{shot.pinmgr_open} rows=\{shot.pin_rows.length()} live=\{live}",
          )
          let mut r = 0
          while r < shot.pin_rows.length() {
            let (rw, rh, rx, ry) = shot.pin_rows[r]
            println("PINMGR_ROW \{pinmgr_row_text(r, rw, rh, rx, ry)}")
            r = r + 1
          }
        }
        let mut j = 0
        while j < live {
          let p = pins[j].win
          let pw = pins[j].pw
          let ph = pins[j].ph
          let bits = @native-common.native_window_frameless(p.handle()) catch {
            _ => -1
          }
          let mov = @native-common.native_window_movable(p.handle()) catch {
            _ => -1
          }
          let band = @native-common.native_window_drag_band(p.handle()) catch {
            _ => -1
          }
          let (cx, cy) = @native-common.native_window_position(p.handle()) catch {
            _ => (0, 0)
          }
          println(
            "PIN #\{(j + 1)} size=\{pw.to_int()}x\{ph.to_int()} at=(\{cx},\{cy}) bits=\{bits} movable=\{mov} band=\{band}",
          )
          j = j + 1
        }
        println("PIN_TOTAL \{live}（0 = 没有图可贴）")
        // 与 `MOON_SHOT_SNAP_DIR` 一起用时**不在这里退出**：快照那条链在
        // 900ms 才拍、拍完自己退，这里再拍一遍只会把同名文件盖一次。没有
        // 快照时补一拍再退——图上屏是异步解码的，立刻退会拍到空底。
        if @env.get_env_var("MOON_SHOT_SNAP_DIR") is Some(_) {
          ()
        } else {
          let quit_at = @native-common.native_time_ms()
          let quit_ticker = @moonui.Ticker()
          let _ = app.post_animation(quit_ticker, 100, fn(_f) -> Bool {
            if @native-common.native_time_ms() - quit_at < 700 {
              return true
            }
            app.quit()
            false
          })
        }
        // 本钩子只跑一遍（`pin_done`）：返回 `true` 会把 100ms 周期继续挂着，
        // 每次醒来都再贴 N 张——第一次真跑贴出了 8 张。
        false
      })
    }
    None => ()
  }
  // 无人值守录屏（`T445`）：`MOON_SHOT_RECORD_OUT=<gif 路径>` 藏窗后按
  // `MOON_SHOT_RECORD_FRAMES`（默认 8）帧、`MOON_SHOT_RECORD_INTERVAL`
  // （默认 250ms）节拍连续抓屏，编码成 GIF 落盘，再退。
  //
  // 这一条与 `MOON_SHOT_GIF_OUT` 的分工：后者从一张现成底图合成帧、只验编码；
  // 这一条走**真抓屏**的连续帧，验"帧捕获 → 编码"整条链。节拍是"每帧自己
  // 定时"（`post_animation` 是周期回调，间隔靠时间戳累计，与冒烟那条同一套），
  // 不追求恒定帧率——GIF 每帧的延时写的是 `INTERVAL/10`，抖动只影响观感。
  let record_out = @env.get_env_var("MOON_SHOT_RECORD_OUT")
  match record_out {
    Some(path) => {
      let want = match @env.get_env_var("MOON_SHOT_RECORD_FRAMES") {
        Some(v) => ((@string.from_str(v[:]) : Int32) catch { _ => 8 }).to_int()
        None => 8
      }
      let interval = match @env.get_env_var("MOON_SHOT_RECORD_INTERVAL") {
        Some(v) =>
          ((@string.from_str(v[:]) : Int32) catch { _ => 250 }).to_int()
        None => 250
      }
      let delay = if interval < 10 { 1 } else { interval / 10 }
      win_shot.hide()
      let started = @native-common.native_time_ms()
      let frames : Array[Bytes] = []
      let tick = @moonui.Ticker()
      let _ = app.post_animation(tick, 50, fn(_f) -> Bool {
        let elapsed = @native-common.native_time_ms() - started
        // 先等 180ms 让窗真的撤下去，再按节拍抓。
        let due = 180 + frames.length() * interval
        if elapsed < due {
          return true
        }
        if frames.length() < want {
          let bytes = if display_index >= 0 {
            @native-common.native_screen_capture_display(
              display_index, 0, 0, pw, ph,
            )
          } else {
            @native-common.native_screen_capture(0, 0, pw, ph)
          }
          if bytes.length() > 0 {
            frames.push(bytes)
          }
          return true
        }
        // 帧齐了：按第一帧的尺寸编码；尺寸不一致的帧由 `gif_encode` 跳过。
        let w0 = if frames.length() > 0 { png_w(frames[0]).to_int() } else { 0 }
        let h0 = if frames.length() > 0 { png_h(frames[0]).to_int() } else { 0 }
        // APNG 走原帧（无损，`pngs` 里是抓屏 ABI 直接给的 PNG）。写在同一
        // 目录、`MOON_SHOT_RECORD_APNG` 显式给路径时才写。
        let apng_out = @env.get_env_var("MOON_SHOT_RECORD_APNG")
        match apng_out {
          Some(ap) => {
            let apng = apng_encode(frames, delay)
            if apng.length() > 0 {
              @moonui.Fs::write_bytes_atomic(ap, apng) catch {
                _ => println("RECORD APNG 写盘失败：\{ap}")
              }
              println(
                "RECORD APNG frames=\{apng_frame_count(apng)} captured=\{frames.length()} size=\{w0}x\{h0} bytes=\{apng.length()}",
              )
              println("RECORD APNG 落盘：\{ap}")
            } else {
              println("RECORD APNG 跳过（帧尺寸/格式不一致）")
            }
          }
          None => ()
        }
        let rgba : Array[Bytes] = []
        for f in frames {
          let r = gif_frame_rgba(f)
          if r.length() == w0 * h0 * 4 {
            rgba.push(r)
          }
        }
        let gif = if rgba.length() > 0 {
          gif_encode(w0, h0, rgba, delay)
        } else {
          b""
        }
        println(
          "RECORD frames=\{gif_frame_count(gif)} captured=\{frames.length()} want=\{want} size=\{w0}x\{h0} bytes=\{gif.length()} delay=\{delay}cs",
        )
        if gif.length() > 0 {
          @moonui.Fs::write_bytes_atomic(path, gif) catch {
            _ => println("RECORD 写盘失败：\{path}")
          }
          println("RECORD 落盘：\{path}")
        }
        app.quit()
        false
      })
    }
    None => ()
  }
  // 无人值守冒烟：设 `MOON_SHOT_SMOKE_MS=<毫秒>` 后到点打印抓屏结果并退出，
  // 给"抓屏 ABI 真能出图"留一条可脚本化的判据（不会落盘、不碰鼠标）。
  let smoke_ms = match @env.get_env_var("MOON_SHOT_SMOKE_MS") {
    Some(v) => (@string.from_str(v[:]) : Int32) catch { _ => 0 }
    None => 0
  }
  if smoke_ms > 0 {
    // `post_animation` 是**周期**，第一次立即触发；延迟要自己累计时间。
    let smoke_start = @native-common.native_time_ms()
    let _ = app.post_animation(ticker, 100, fn(_f) -> Bool {
      if @native-common.native_time_ms() - smoke_start < smoke_ms {
        return true
      }
      let loupe = match shot.img {
        Some(_) => "ok"
        None => "none"
      }
      let (cw, ch) = @native-common.native_window_content_size(
        win_shot.handle(),
      ) catch {
        _ => (0, 0)
      }
      let bits = @native-common.native_window_frameless(win_shot.handle()) catch {
        _ => -1
      }
      let mov = @native-common.native_window_movable(win_shot.handle()) catch {
        _ => -1
      }
      let (px, py) = @native-common.native_window_position(win_shot.handle()) catch {
        _ => (0, 0)
      }
      println(
        "SMOKE png_bytes=\{shot.image.length()} view=\{pw}x\{ph} capture=\{pw}x\{ph} disp=\{display_index} displays=\{displays.length()}  scale=\{scale} img=\{shot.iw}x\{shot.ih} content=\{cw}x\{ch} off=\{shot.off_x},\{shot.off_y} loupe=\{loupe} bits=\{bits} movable=\{mov} pos=(\{px},\{py})",
      )
      match @env.get_env_var("MOON_SHOT_DUMP") {
        Some(path) =>
          if shot.image.length() > 0 {
            @moonui.Fs::write_bytes_atomic(path, shot.image) catch {
              _ => println("DUMP failed")
            }
            println("DUMP \{path}")
          }
        None => ()
      }
      app.quit()
      false
    })
  }
  // 离屏取证：设 `MOON_SHOT_SNAP_DIR=<目录>` 到点把**自己这只窗**按视图树
  // 重绘成 PNG（`moonui_native_snapshot_all`，开发用 ABI）。
  //
  // 为什么需要它：真截图（`screencapture`）要求屏幕在用户桌面且解锁，锁屏时
  // 整屏只有登录窗——本轮取证就撞上过这个，界面看不见不等于画错了。离屏
  // 快照走 `cacheDisplayInRect:`，不需要窗口真的上屏，也就不受锁屏影响；它
  // 拍到的是**本进程的视图树**（含我们的 DrawList 与标注），正好能核对绘制。
  // 代价：拍不到屏幕上的其它窗口（那部分只有底图里那张启动快照）。
  let snap_dir = @env.get_env_var("MOON_SHOT_SNAP_DIR")
  match snap_dir {
    Some(dir) => {
      let snap_start = @native-common.native_time_ms()
      let _ = app.post_animation(ticker, 100, fn(_f) -> Bool {
        if @native-common.native_time_ms() - snap_start < 900 {
          return true
        }
        let n = @native-common.native_snapshot_all(dir)
        println("SNAP \{n} 张 -> \{dir}")
        app.quit()
        false
      })
    }
    None => ()
  }
  if png.length() > 0 {
    if mode0 is MainPage {
      println(
        "Moon Shot 已开窗：主设置页（关闭即收托盘；托盘「退出」才完全退出）",
      )
    } else {
      println(
        "Moon Shot 已开窗：截图页（拖拽框选，Enter 保存，Esc 回主页面；完全退出用托盘「退出」）（\{pw}×\{ph} 物理像素）",
      )
    }
  }
  app.run()
}
