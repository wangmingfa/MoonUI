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
}

///|
struct Shot {
  mut rect : Rect
  mut drag : Drag
  mut has_region : Bool
  mut saved : Bool
  /// 当前工具（`Select` = 框选/调整，其余 = 画标注）。
  mut tool : Tool
  /// 已提交的标注 + 撤销/重做栈。
  hist : History
  /// 正在画的那一条（松手才进历史）；`None` = 没在画。
  mut pending : Annot?
  /// 画笔/高亮的采样点。与 `pending` 分开存是因为每来一个鼠标点都要往里
  /// push，而 `Annot` 是不可变的（每次都要重建）。
  mut pen_pts : Array[(Double, Double)]
  /// 光标位置（逻辑坐标）；`None` = 光标不在窗内，不画放大镜。
  mut cursor : (Double, Double)?
  /// 启动时抓到的整屏 PNG 解出来的画布（取色用）；解码失败时为 `None`。
  img : @native-common.Canvas?
  /// 画布尺寸（PNG 的物理像素宽高）。
  iw : Int32
  ih : Int32
  scale : Double
  /// 窗口盖住的那块屏幕的 PNG（显示 / 放大镜取色用，与内容坐标 1:1）。
  /// `T435` 起窗口是无边框整屏窗，所以它就是整屏那张。
  image : Bytes
  /// 整屏 PNG（`T432`）：没选框时原样落盘，这样菜单栏与 Dock 也在文件里。
  /// `T435` 之后与 `image` 是同一批像素，留这个字段当"落盘走整屏"的读数。
  full : Bytes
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
  mut status : String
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
/// 放大镜：光标周围 13×13 逻辑点、每点 10pt 的方块，中心格红框标出，下方
/// 跟一行 HEX。
///
/// 每帧读 169 个像素（一次 C 调用一个），但只在鼠标移动或有改动的帧跑，且
/// 不需要重抓屏幕——像素来自启动时那张图，所以"取色"是零副作用的。
fn draw_loupe(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  st : Shot,
  img : @native-common.Canvas,
  cx : Double,
  cy : Double,
) -> Unit {
  let n = 13
  let half = n / 2
  let cell = 10.0
  let box = n.to_double() * cell
  let (ox, oy) = magnifier_origin(cx, cy, box, env.size.width, env.size.height)
  let mut j = 0
  while j < n {
    let mut i = 0
    while i < n {
      let c = sample_color(
        img,
        st.iw,
        st.ih,
        cx + (i - half).to_double(),
        cy + (j - half).to_double(),
        st.scale,
      )
      // 取样失败画成底色而不是跳过：跳一格会留下洞，看起来像绘制 bug。
      let rgb = if c < 0 { 0x203040 } else { c }
      dl.fill_rect(
        ox + i.to_double() * cell,
        oy + j.to_double() * cell,
        cell,
        cell,
        rgb~,
      )
      i = i + 1
    }
    j = j + 1
  }
  dl.stroke_rect(ox, oy, box, box, width=1.5, rgb=0x4C9AFF)
  dl.stroke_rect(
    ox + half.to_double() * cell,
    oy + half.to_double() * cell,
    cell,
    cell,
    width=1.5,
    rgb=0xFF3B30,
  )
  let center = sample_color(img, st.iw, st.ih, cx, cy, st.scale)
  let hex = if center < 0 { "#??????" } else { color_hex(center) }
  let label = "\{hex}    C 复制"
  let (tw, _) = env.measure_text(label, 12.0, true)
  dl.fill_rect(
    ox,
    oy + box + 6.0,
    maxf(tw + 14.0, box),
    22.0,
    radius=4.0,
    rgb=0x1B2431,
    alpha=235,
  )
  dl.text(label, ox + 7.0, oy + box + 10.0, size=12.0, bold=true, rgb=0xE8F0FC)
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
    _ => 0xFF3B30
  }
}

///|
/// 线宽（或该工具的"唯一连续参数"）。高亮要粗（它是"划过一片区域"，不是画
/// 线），马赛克这里是**块边长**（逻辑点，12pt 在 Retina 上约 24 物理像素，
/// 与上游观感接近），其余 3pt——1pt 在 Retina 的整屏截图里细到几乎看不见。
///
/// 序号不用这个函数：它的半径跟编号位数走（`Annot::badge` 里定），1 和 12
/// 要的圆不一样大。
fn annot_width(t : Tool) -> Double {
  match t {
    Tool::Highlighter => 16.0
    Tool::Mosaic => 12.0
    Tool::Pen => 3.0
    _ => 3.0
  }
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
    Tool::Number =>
      if a.pts.length() >= 1 {
        let (cx, cy) = a.pts[0]
        dl.fill_polygon(circle_points(cx, cy, a.width, 36), rgb=a.rgb)
        let label = a.label.to_string()
        let (tw, th) = measure(label, BADGE_FONT, true)
        dl.text(
          label,
          cx - tw / 2.0,
          cy - th / 2.0 + 1.0,
          size=BADGE_FONT,
          bold=true,
          rgb=0xFFFFFF,
        )
      }
    // 文字：落点是首行顶边，字号存在 `width` 里（与序号复用同一个"连续参数"）。
    Tool::Text =>
      if a.text.length() > 0 {
        dl.text(a.text, a.x0, a.y0, size=a.width, rgb=a.rgb)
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
) -> Unit {
  let size = TEXT_FONT
  let color = annot_color(Tool::Text)
  // 落点框：编辑态必须有视觉反馈，否则用户不知道自己在打字还是在改快捷键。
  let (tw, _) = env.measure_text(e.text, size, false)
  let box_w = maxf(48.0, tw + 12.0)
  let box_h = size * TEXT_LINE + 6.0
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
  if e.text.length() > 0 {
    dl.text(e.text, e.x, e.y, size~, rgb=color)
  }
  // 组合串下划线：代理的 `string` 是"已定稿 + 组合串"，组合串紧贴插入点左边，
  // 所以从 `caret` 往回数 `marked` 的长度，而不用另存一个组合区起点——那会多
  // 一份要与代理对齐的账。
  if e.marked.length() > 0 {
    let n = e.text.length()
    let c = clamp_i32(e.caret, 0, n)
    let m = e.marked.length()
    let s0 = if c - m < 0 { 0 } else { c - m }
    let (w0, _) = env.measure_text(e.text[0:s0].to_owned(), size, false)
    let (w1, _) = env.measure_text(e.text[0:c].to_owned(), size, false)
    dl.fill_rect(
      e.x + w0,
      e.y + size * 1.06,
      maxf(1.0, w1 - w0),
      1.5,
      rgb=color,
    )
  }
  // 光标：插入点前那一段的宽度。常亮不闪——闪要另起一条节拍，而这个工具的
  // 编辑会话通常只有几秒，闪不闪不影响"看到插入点在哪"。
  let (cw, _) = env.measure_text(e.prefix(), size, false)
  dl.fill_rect(e.x + cw, e.y + 1.0, 1.5, size * TEXT_LINE - 2.0, rgb=color)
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
  let (fx, fy, _, fh) = cells[0]
  let (lx, _, lw, _) = cells[cells.length() - 1]
  dl.fill_rect(
    fx - 8.0,
    fy - 8.0,
    lx + lw - fx + 16.0,
    fh + 16.0,
    radius=12.0,
    rgb=0x11161F,
    alpha=225,
  )
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    let t = tools[i]
    let active = t == st.tool
    if active {
      dl.fill_rect(cx, cy, cw, ch, radius=8.0, rgb=0x2B6CB0)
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
      rgb=if active { 0xFFFFFF } else { 0xB8C4D6 },
    )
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
  let foot = "按 Esc 退出；授权并重开后再跑一次。"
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
    "Moon Shot · MoonUI    抓屏失败（原因见画面中间）    Esc 退出",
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
  // 没有底图（抓屏失败）：只画说明卡。别继续画暗化层/选区/工具条——那些控件
  // 看着能点、其实底下什么也没有，用户只会看到"一片灰"（`T431`）。
  if st.image.length() == 0 {
    draw_capture_error(dl, env)
    return
  }
  // 底图由下层原生 Image 控件铺（方向交给平台，不用 `DrawList::image`——
  // 那条在 mac 上按 T410 契约是 y 反的，拿来铺正立桌面会倒置）。
  let x0 = st.rect.x0
  let y0 = st.rect.y0
  let rw = st.rect.width()
  let rh = st.rect.height()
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
          let (hx, hy) = st.rect.handle_point(hd)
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
  while i < items.length() {
    draw_annot(dl, measure, items[i], st.img, st.iw, st.ih, st.scale)
    i = i + 1
  }
  match st.pending {
    Some(a) => draw_annot(dl, measure, a, st.img, st.iw, st.ih, st.scale)
    None => ()
  }
  // 编辑中的文字（`T434`）：画在标注层之上、放大镜之下——它是最新的一层，
  // 但放大镜是"取色用的浮窗"，压住它更好（用户取色时要看清色值）。
  match st.edit {
    Some(e) => draw_text_edit(dl, env, e)
    None => ()
  }
  // 放大镜：拖拽中不画（正忙着框选，盖住光标反而碍事）；像素来自启动时
  // 那张图，不需要重抓屏幕。
  if !dragging(st.drag) {
    match st.cursor {
      Some((cx, cy)) =>
        match st.img {
          Some(img) => draw_loupe(dl, env, st, img, cx, cy)
          None => ()
        }
      None => ()
    }
  }
  let bar_h = 40.0
  dl.fill_rect(0.0, 0.0, w, bar_h, rgb=0x11161F, alpha=235)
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
    "Moon Shot · MoonUI    拖角/边调整 · 拖内部平移    R/E/A/L/P/H/M/N/T 画标注    ⌘Z 撤销    Enter 保存"
  } else {
    "Moon Shot · MoonUI    拖拽框选    Enter 保存整屏（或双击选整屏）    Esc 退出"
  }
  dl.text(hint, 16.0, 12.0, size=13.0, bold=true, rgb=0xE8F0FC)
  if st.status.length() > 0 {
    let (tw, _) = env.measure_text(st.status, 12.0, false)
    dl.text(st.status, maxf(16.0, w - tw - 16.0), 13.0, size=12.0, rgb=0x9FE6B8)
  }
  if st.saved {
    dl.fill_rect(0.0, h - 44.0, w, 44.0, rgb=0x14301F, alpha=240)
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
    dl.text(done, 16.0, h - 30.0, size=13.0, bold=true, rgb=0x9FE6B8)
  }
  // 工具条最后画：它要压住标注与放大镜（点工具条时不该被自己的画挡住）。
  // 保存提示条那 44pt 与工具条重叠时把工具条让开，避免两个面板叠在一起。
  if !st.saved {
    draw_toolbar(dl, env, st)
  }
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
/// 落盘路径：桌面目录 + `MoonShot_<本地时间>.png`（`T432`，对齐 PixPin 那种
/// `PixPin_2026-09-24_11-31-58.png` 的形状）。
///
/// 以前是固定的 `moonui-shot.png`，第二次保存就静默覆盖第一张——截图工具里这
/// 是最烦人的一种"数据丢失"（还没提示）。时间戳取自**本地时区**的
/// `native_local_datetime`，不用 epoch 自己拼：拼出来的是 UTC，东八区差 8 小时。
///
/// 取不到本地时间（`None`）时退回 epoch 秒，仍然唯一、只是不好读——比给一个
/// 固定名覆盖别人强。同秒连拍会撞名，这是可接受的：一次保存后 900ms 就退出。
fn shot_path() -> String {
  let home = home_dir()
  let stamp = match @native-common.native_local_datetime() {
    Some(t) => t
    None => "epoch-\{@native-common.native_time_ms() / 1000}"
  }
  let name = "MoonShot_" + stamp + ".png"
  if home.length() == 0 {
    return @moonui.Fs::temp_dir() + name
  }
  let sep = if @env.get_env_var("USERPROFILE") is Some(_) &&
    @env.get_env_var("HOME") is None {
    "\\"
  } else {
    "/"
  }
  home + sep + "Desktop" + sep + name
}

///|
fn main raise {
  let app = @moonui-app.new_app()
  let b = app.backend()
  // 整块屏（含菜单栏与 Dock / 任务栏），不是工作区（`T432`）：抓屏要连它们
  // 一起抓。用 `screen_work_area` 会两边各裁一条，存出来的图缺菜单栏和 Dock
  // ——用户人工体验时报的就是这个。
  let (sw, sh) = @native-common.native_screen_bounds()
  // 覆盖窗是**无边框**的（`T435`），整块屏都是它的：窗口与底图都按整屏走，
  // 内容坐标 == 屏幕坐标（`off` 恒 0）。这条是 `T432` 那半边账的收尾——带
  // 标题栏的窗会被 AppKit 夹进可见区：本机请求整屏高 2880 只给到 2654，客户区
  // 更只剩 2598（还要减标题栏），菜单栏与 Dock 那两条永远盖不住。
  //
  // 摆位仍按可见区左上量（ABI 坐标契约没变）：要窗顶压到屏幕顶，y 给
  // `-off_y`；`off_y` 就是菜单栏那条（本机 50 物理像素）。x 同理，左边有
  // Dock 时工作区原点不在 0。
  let (off_x, off_y) = @native-common.native_screen_work_area_origin()
  // 抓屏必须发生在建窗之前：窗口一旦落地（哪怕还没 show），有的平台会把它
  // 画进合成层，快照里就多出一只自己的窗。scale 用进程 DPI 算，不依赖窗口。
  let dpi = @native-common.native_system_dpi().to_double()
  let scale = if dpi < 96.0 { 1.0 } else { dpi / 96.0 }
  let pw = maxi(1, sw)
  let ph = maxi(1, sh)
  let lw = pw.to_double() / scale
  let lh = ph.to_double() / scale
  // 一张图两个身份：显示底图与"没选框时原样落盘"的整屏图现在是同一块像素
  // （窗口盖住的就是整屏）。`png_full` 留名是给落盘那条分支一个明确的读数。
  let mut png = @native-common.native_screen_capture(0, 0, pw, ph)
  let mut png_full = png
  // 取证开关：`MOON_SHOT_FORCE_NO_CAPTURE=1` 把抓到的图丢掉，走"没有底图"那条
  // 分支。本机有屏幕录制授权，真跑不出失败态；不做成可复现的，改完这段提示就
  // 只能靠别人在别的机器上截一张图来验。
  if @env.get_env_var("MOON_SHOT_FORCE_NO_CAPTURE") is Some(_) {
    png = b""
    png_full = b""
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
  let shot = Shot::{
    rect: Rect::new(0.0, 0.0, 0.0, 0.0),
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
    off_x: 0,
    off_y: 0,
    baked: false,
    edit: None,
    status: if png.length() == 0 {
      "抓屏失败：检查屏幕录制授权"
    } else {
      ""
    },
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
  let win = app.create_window("Moon Shot", @moonui.LogicalSize(lw, lh))
  win.set_title("Moon Shot")
  // 无边框（`T435`）：**先**换风格，再摆尺寸与位置——换风格之前，任何"整屏"
  // 请求都会被 AppKit 压回工作区（见上面那段注）。mac 侧顺带放开
  // `canBecomeKeyWindow`：无边框窗默认接不住键盘，Enter 保存 / Esc 退出 /
  // 文字工具的输入法会全哑。
  @native-common.native_window_set_frameless(win.handle(), true) catch {
    _ => ()
  }
  // 用户拖不动档（`T437`）：系统手势（15+ 平铺 / ⌃⌘ 随处拖）抓得住满屏无边框
  // 窗，实测能把覆盖窗整只拖走拖小。isMovable=NO 时程序化 set_position 不受影响。
  @native-common.native_window_set_movable(win.handle(), false) catch {
    _ => ()
  }
  win.set_size(@moonui.LogicalSize(lw, lh))
  // 整屏钉到屏幕原点：y 给 `-off_y` 才压得住菜单栏那条（x 同理，左边有 Dock
  // 时工作区原点不在 0）。**位置可以为负**——Core 那条换算以前把负数夹成 0，
  // 于是 `(0, -off_y)` 静默变成 `(0, 0)`、上边总差一条菜单栏（`T432` 那次
  // "试验"就是这么失败的；`T435` 修在 `NativeBackend::set_window_position`）。
  win.set_position(
    @moonui.LogicalPoint(-off_x.to_double() / scale, -off_y.to_double() / scale),
  )
  let root = @moonui.Widget::stack(b, [bg, face])
  root.set_expand(true) catch {
    _ => ()
  }
  win.set_content(root)
  // 屏保级：压住普通窗口。Linux Wayland 缺席（compositor 决定层级），新窗
  // 通常已在栈顶，够第一期用；稳定置顶要另立 layer-surface，见 TODO。
  @native-common.native_window_set_level(win.handle(), 2) catch {
    _ => ()
  }
  let ticker = @moonui.Ticker()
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
  // 演示 / 取证开关：设 `MOON_SHOT_DEMO_ANNOT=1` 时往选区里塞六条标注
  // （每种工具各一条）。本机注入不了鼠标（没有辅助功能授权），"点工具条 →
  // 拖一笔"这条链路没法用模拟输入验；把成品直接摆上去，至少能截图核对外观。
  // **它验不了交互**——按下/拖动/松手的分支只由判据与手验覆盖。
  if @env.get_env_var("MOON_SHOT_DEMO_ANNOT") is Some(_) && shot.has_region {
    let rx = shot.rect.x0
    let ry = shot.rect.y0
    let rw = shot.rect.width()
    let rh = shot.rect.height()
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
    shot.hist.push(Annot::badge(1, rx + rw * 0.06, ry + rh * 0.52, 0xFF3B30))
    shot.hist.push(Annot::badge(2, rx + rw * 0.72, ry + rh * 0.86, 0xFF3B30))
    shot.status = "演示标注：9 条（矩形/椭圆/箭头/直线/画笔/高亮/马赛克/序号×2）"
  }
  // 取证开关：`MOON_SHOT_NO_BAKE=1` 强制走"藏窗重抓"那条老路。留着是为了
  // A/B 对照——两条路落盘的是两张不同的图（一张含标注、一张只有原图），
  // 肉眼一看就知道这次跑的是哪条，也方便证明"回落分支真的会执行"。
  let no_bake = match @env.get_env_var("MOON_SHOT_NO_BAKE") {
    Some(_) => true
    None => false
  }
  // 保存收尾：把覆盖窗放回去、重画一次，再等 900ms 让提示条被看见后退出。
  // 烧入与回落两条路共用这一段（两条各写一份的话，退出与画布销毁迟早只在
  // 一条上改）。
  let finish = fn() -> Unit raise @moonui.UiError {
    win.show()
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
  let save_now = fn() raise @moonui.UiError {
    // 没选区就等于"存整屏"：决策在 `save_target`（纯函数，带判据），这里
    // 只拿结果。上游 snow-shot 也是这个口径（Enter 一步到位）。
    let target = save_target(shot.has_region, shot.rect, lw, lh)
    let path = shot_path()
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
    } else if shot.has_region {
      bake_png(shot.image, shot.iw, shot.ih, target, scale, shot.hist.items())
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
    let x0 = target.x0 * scale
    let y0 = target.y0 * scale
    let rw = maxf(1.0, target.width()) * scale
    let rh = maxf(1.0, target.height()) * scale
    win.hide()
    let wait_start = @native-common.native_time_ms()
    let _ = app.post_animation(ticker, 60, fn(
      _first,
    ) -> Bool raise @moonui.UiError {
      if @native-common.native_time_ms() - wait_start < 180 {
        return true
      }
      let px = clampf(x0, 0.0, pw.to_double()).to_int()
      let py = clampf(y0, 0.0, ph.to_double()).to_int()
      let pwd = clampf(rw, 1.0, pw.to_double() - px.to_double()).to_int()
      let phd = clampf(rh, 1.0, ph.to_double() - py.to_double()).to_int()
      // 加回窗口相对屏幕的偏移（`T432`）：`target` 是内容坐标，屏幕抓屏要的是
      // 屏幕坐标；漏了这一条，回落路径存下来的图会整块上移一个菜单栏。
      let out = @native-common.native_screen_capture(
        px + shot.off_x,
        py + shot.off_y,
        pwd,
        phd,
      )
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
          println(
            "saved(raw) \{pwd}×\{phd} annots=\{shot.hist.count()} -> \{path}",
          )
        }
      }
      finish()
      false
    })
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
            @native-common.window_ime_text(win.handle()),
            @native-common.window_ime_marked(win.handle()),
            @native-common.window_ime_caret(win.handle()),
          )
          @native-common.window_ime_end(win.handle())
        }
        match e.to_annot(annot_color(Tool::Text)) {
          Some(a) => {
            shot.hist.push(a)
            shot.status = "已加文字（\{a.text.length()} 字）"
          }
          None => shot.status = "空文字，没落下"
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
          @native-common.window_ime_end(win.handle())
        }
        shot.edit = None
        shot.status = "已取消这段文字"
        face.repaint()
      }
    }
  }
  let text_start = fn(x : Double, y : Double) -> Unit raise @moonui.UiError {
    let handle = win.handle()
    // 代理框是**客户区物理像素、左上原点**（与 `canvas_*` 同尺），逻辑坐标
    // 必须乘 scale；宽度只决定候选窗的水平位置，给一个字宽就够。
    let font_px = maxi(8, (TEXT_FONT * scale + 0.5).to_int())
    let line_px = maxi(8, (TEXT_FONT * TEXT_LINE * scale + 0.5).to_int())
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
    shot.edit = Some(TextEdit::new(x, y, proxy))
    shot.status = if proxy {
      "输入文字…"
    } else {
      "输入文字（无输入法：仅 ASCII）"
    }
    face.repaint()
  }
  let _ = face.on_any(fn(ev) -> Unit raise @moonui.UiError {
    match ev {
      @moonui.MouseDown(_, @moonui.Left, p, _) => {
        // 点任何地方都先给正在编辑的文字收尾：点空白 = 确认、点工具条 = 确认
        // 之后切工具。不先收尾的话那段字会跟着会话一起消失（用户已经看见它了）。
        text_commit()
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
                shot.hist.push(Annot::badge(n, px, py, annot_color(shot.tool)))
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
                    annot_color(shot.tool),
                    annot_width(shot.tool),
                  ),
                )
                shot.status = ""
              }
              shot.saved = false
              face.repaint()
            } else {
              // 命中热区 7pt：手柄方块 7pt 宽 + 手抖余量。放大到 10 会让 20×20
              // 的小选区整块变成热区，永远判不到 Body（也就永远平移不了）。
              let tol = 7.0
              let mut started = false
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
                shot.drag = Drag::Drawing(p.x, p.y)
                shot.rect = Rect::new(p.x, p.y, p.x, p.y)
                shot.has_region = false
              }
              shot.saved = false
              shot.status = ""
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
          Drag::Annotating(x0, y0) => {
            let px = clampf(p.x, 0.0, lw)
            let py = clampf(p.y, 0.0, lh)
            if shot.tool == Tool::Pen || shot.tool == Tool::Highlighter {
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
                  annot_color(shot.tool),
                  annot_width(shot.tool),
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
                  annot_color(shot.tool),
                  annot_width(shot.tool),
                ),
              )
            }
            face.repaint()
          }
          Drag::Idle => {
            shot.cursor = Some((p.x, p.y))
            face.repaint()
          }
        }
      @moonui.MouseLeave(_) => {
        shot.cursor = None
        face.repaint()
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
          Drag::Annotating(x0, y0) => {
            let px = clampf(p.x, 0.0, lw)
            let py = clampf(p.y, 0.0, lh)
            let a = if shot.tool == Tool::Pen || shot.tool == Tool::Highlighter {
              // 提交时再 `dedupe` 一次并**拷成新数组**：`pending` 里存的是
              // `shot.pen_pts` 本身，直接把同一个数组交给历史，下一笔 push
              // 进去会把已提交的标注也改长。
              Annot::stroke(
                shot.tool,
                dedupe(shot.pen_pts, 1.5),
                annot_color(shot.tool),
                annot_width(shot.tool),
              )
            } else {
              Annot::shape(
                shot.tool,
                x0,
                y0,
                px,
                py,
                annot_color(shot.tool),
                annot_width(shot.tool),
              )
            }
            if a.is_meaningful() {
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
      @moonui.DoubleClick(_) => {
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
        // 编辑态优先：整段键位都归这段文字。代理接管时字符由 AppKit 送进代理
        // （我们只是镜像），这里只收尾（Enter 确认 / Esc 取消）；裸键回落时
        // 才自己插字符。**不能让下面的工具快捷键生效**——打字打到 "t" 就把
        // 工具切成文字工具、打到 "r" 就变矩形，是最典型的"输入框抢了快捷键"。
        if shot.edit is Some(e) {
          if k == "Escape" {
            text_cancel()
          } else if k == "Enter" || k == "Return" {
            text_commit()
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
        } else if k == "Enter" || k == "Return" {
          // 没有底图时无可存之物：`bake_png` 只会返回空，回落那条又藏窗重抓
          // （拿不到就再失败一次），白闪一下窗口。只留 Esc。
          if shot.image.length() > 0 {
            save_now() catch {
              _ => {
                shot.status = "保存失败"
                face.repaint()
              }
            }
          }
        } else if mod && (k == "z" || k == "Z") {
          // Shift+⌘Z 是重做（mac 与 Windows 的老习惯），Ctrl+Y 也收——两种
          // 都有人用，收两个比让用户猜便宜。
          let ok = if kp.shift { shot.hist.redo() } else { shot.hist.undo() }
          shot.status = if ok {
            "当前 \{shot.hist.count()} 条标注"
          } else if kp.shift {
            "没有可重做的"
          } else {
            "没有可撤销的"
          }
          face.repaint()
        } else if mod && (k == "y" || k == "Y") {
          let ok = shot.hist.redo()
          shot.status = if ok {
            "当前 \{shot.hist.count()} 条标注"
          } else {
            "没有可重做的"
          }
          face.repaint()
        } else if mod == false && (k == "c" || k == "C") {
          // 取色复制：值来自启动时那张图（同 `draw_loupe` 的取样），所以复制的
          // 就是放大镜中心格显示的那个颜色，不会因为多抓一次屏而漂。
          match shot.cursor {
            Some((cx, cy)) =>
              match shot.img {
                Some(img) => {
                  let c = sample_color(
                    img,
                    shot.iw,
                    shot.ih,
                    cx,
                    cy,
                    shot.scale,
                  )
                  if c >= 0 {
                    let hex = color_hex(c)
                    app.set_clipboard_text(hex) catch {
                      _ => shot.status = "剪贴板写入失败"
                    }
                    shot.status = "已复制 \{hex}"
                  }
                }
                None => ()
              }
            None => ()
          }
          face.repaint()
        } else if k == "Escape" {
          // 先退标注工具（画到一半想退出当前工具是最常见的误按），再退出。
          if shot.tool.is_annot() {
            shot.tool = Tool::Select
            shot.pending = None
            shot.drag = Drag::Idle
            shot.status = "回到选择工具"
            face.repaint()
          } else {
            app.quit()
          }
        } else if k == " " || k == "Space" {
          // 空格也退出工具：与上游一致，且不依赖 Esc 被系统截走与否。
          if shot.tool.is_annot() {
            shot.tool = Tool::Select
            shot.status = "回到选择工具"
            face.repaint()
          }
        } else if mod == false && tool_by_key(k) is Some(t) {
          shot.tool = t
          shot.pending = None
          shot.drag = Drag::Idle
          shot.status = "工具：\{t.label()}（\{t.hotkey().to_upper()}）"
          face.repaint()
        }
      }
      @moonui.MouseDown(_, @moonui.Right, _, _) => app.quit()
      _ => ()
    }
  })
  win.show()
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
              let h = win.handle()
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
                @native-common.window_ime_text(win.handle()),
                @native-common.window_ime_marked(win.handle()),
                @native-common.window_ime_caret(win.handle()),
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
          let changed = @native-common.window_ime_text(win.handle())
          let marked = @native-common.window_ime_marked(win.handle())
          let caret = @native-common.window_ime_caret(win.handle())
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
  if autosave_ms > 0 {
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
      let (cw, ch) = @native-common.native_window_content_size(win.handle()) catch {
        _ => (0, 0)
      }
      let bits = @native-common.native_window_frameless(win.handle()) catch {
        _ => -1
      }
      let mov = @native-common.native_window_movable(win.handle()) catch {
        _ => -1
      }
      let (px, py) = @native-common.native_window_position(win.handle()) catch {
        _ => (0, 0)
      }
      println(
        "SMOKE png_bytes=\{shot.image.length()} view=\{pw}x\{ph} bounds=\{sw}x\{sh} scale=\{scale} img=\{shot.iw}x\{shot.ih} content=\{cw}x\{ch} off=\{shot.off_x},\{shot.off_y} loupe=\{loupe} bits=\{bits} movable=\{mov} pos=(\{px},\{py})",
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
    println(
      "Moon Shot 已开窗：拖拽框选（松手后可拖手柄调整/拖内部平移），Enter 保存，Esc 退出（\{pw}×\{ph} 物理像素）",
    )
  }
  app.run()
}
