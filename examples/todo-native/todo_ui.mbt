///|
/// OpenTodo 复刻件的摆位层（`T409`）。
///
/// 这一层把 `todo.mbt` 的数据与 `painter.mbt` 的绘制拼成控件树：侧栏、顶栏、
/// 主卡（头部 / 快速添加 / 分组 / 任务行 / 提醒条）。像素口径全部来自
/// `DESIGN.md` §48 的量测（2026-11-26 在 demo.open-todo.app 的 1000×700 视口）。
///
/// 框架能力缺的三处都在这里补：
/// - `Style` 没有 border 字段 → 圆角描边画在 `Stack` 顶层的一块 `Custom` 上
///   （`with_expand(true)` 让它在 `layout_stack` 里铺满整个叠放区，`env.size`
///   就是真实显示尺寸）；
/// - 文字没有字重 650 档 → 600/650 一律取 `Bold`；
/// - 列表行悬停才出现的操作簇 → `Widget::on_bubble` 收 `MouseEnter/Leave`，
///   翻转 `set_visible`（框架没有 opacity 过渡）。
///
/// 所有构造器都 `raise @moonui.UiError`：控件不吞异常（§33），调用侧自己决定
/// 怎么接。纯数据 / 绘制（`painter`）不 raise，只有碰原生层的地方 raise。

///|
/// 颜色快捷口（`rgb` 的别名，少打一层限定符）。
fn cx(v : Int32) -> @moonui.Color {
  rgb(v)
}

///|
/// 把字符串截到不超过 `maxw` 宽（按 `env` 量宽），尾部补 "…"。
/// 项目名是纯 ASCII（"Home renovation" 等），按字节截断安全。
/// 取前缀走 `clamped_view`（`String::substring` 已废弃）；`end` 超过字节数时
/// 它自己收口，末字符正好落在边界上也不会错。
fn truncate_to(
  s : String,
  maxw : Double,
  size : Double,
  env : @moonui.PaintEnv,
) -> String {
  let (w, _) = env.measure_text(s, size, false)
  if w <= maxw {
    return s
  }
  let mut lo = 0
  let mut hi = s.length()
  while lo < hi {
    let mid = (lo + hi + 1) / 2
    let t = s[0:mid].to_owned() + "…"
    let (tw, _) = env.measure_text(t, size, false)
    if tw <= maxw {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  s[0:lo].to_owned() + "…"
}

///|
/// 带 1px 描边的圆角盒子。
///
/// 做法：`Panel`（底色 + 圆角）垫底，`Stack` 顶层叠一块 `Custom` 只画描边。
/// `Custom` 叶子开 `expand`，`layout_stack` 按 `is_flex_stack_child` 把它量成
/// 整个叠放区，于是 `env.size` 与盒子的实际尺寸同值，描边正好落在一周。
fn[B : @moonui.Backend] box1(
  b : B,
  w : Double,
  h : Double,
  fill : Int32,
  radius : Double,
  edge : Int32,
  child : @moonui.Widget[B],
) -> @moonui.Widget[B] raise @moonui.UiError {
  let p = @moonui.Widget::panel(b, child)
  let _ = p.set_style(
    Some(@moonui.style(background=Some(cx(fill)), radius=Some(radius))),
  )
  // 叠放面里非弹性子项按"测量尺寸"摆——`panel` 不参与弹性分配（非 layout-only），
  // 直接放进去只会拿内容高度（卡片那次是 229 而不是 647，列表区整个是黑的）。
  // 把 panel 包进 `sized(w,h)` 让它拿到整块 w×h 帧，内容（含弹性 scroll）再自己分。
  let body = @moonui.Widget::sized(b, Some(w), Some(h), p)
  let ov = @moonui.Widget::custom(b, @moonui.LogicalSize(w, h), fn(dl, env) {
    outline(dl, env, radius, edge)
  })
  let _ = ov.with_expand(true)
  // 叠放面本身不带尺寸账——不包 `sized` 的话，它在 Column 那种"主轴无界"的
  // 约束下会被 overlay 的 `with_expand` 撑成无限高（开帧 2GB 位图直接失败）。
  // 包一层把整块叠放区钉死在 w×h。
  @moonui.Widget::sized(
    b,
    Some(w),
    Some(h),
    @moonui.Widget::stack(b, [body, ov]),
  )
}

///|
/// 无边框的圆角色块（分组头 / 卡片 / 侧栏分组行）。
fn[B : @moonui.Backend] slab(
  b : B,
  w : Double,
  h : Double,
  fill : Int32,
  radius : Double,
  child : @moonui.Widget[B],
) -> @moonui.Widget[B] raise @moonui.UiError {
  let p = @moonui.Widget::panel(b, child)
  let _ = p.set_style(
    Some(@moonui.style(background=Some(cx(fill)), radius=Some(radius))),
  )
  @moonui.Widget::sized(b, Some(w), Some(h), p)
}

///|
/// 固定宽高的一块自绘面。
fn[B : @moonui.Backend] face(
  b : B,
  w : Double,
  h : Double,
  paint : (@moonui.DrawList, @moonui.PaintEnv) -> Unit,
) -> @moonui.Widget[B] raise @moonui.UiError {
  @moonui.Widget::custom(b, @moonui.LogicalSize(w, h), paint)
}

///|
/// 一块弹性空白。
fn[B : @moonui.Backend] gap(b : B) -> @moonui.Widget[B] raise @moonui.UiError {
  @moonui.Widget::spacer(b).with_expand(true)
}

///|
/// 一块固定宽高的空白（占位用的行内间隔）。
fn[B : @moonui.Backend] blank(
  b : B,
  w : Double,
  h : Double,
) -> @moonui.Widget[B] raise @moonui.UiError {
  face(b, w, h, fn(_dl, _env) {  })
}

///|
/// 左右各 12px 的水平内缩（侧栏条目 / 行块都在 12px 边上；只有全宽分隔线不缩）。
fn[B : @moonui.Backend] hpad(
  b : B,
  k : @moonui.Widget[B],
) -> @moonui.Widget[B] raise @moonui.UiError {
  @moonui.Widget::padding(b, @moonui.EdgeInsets::symmetric(0.0, 12.0), k)
}

///|
/// 一枚图标面：`box` 见方面，图标画在左上 `(ox, oy)`，边长 `sz`。
fn[B : @moonui.Backend] ico(
  b : B,
  name : String,
  box : Double,
  ox : Double,
  oy : Double,
  sz : Double,
  c : Int32,
) -> @moonui.Widget[B] raise @moonui.UiError {
  face(b, box, box, fn(dl, _env) { glyph(dl, name, ox, oy, sz, c) })
}

///|
/// 一枚可点的图标面（幽灵图标钮，32×32 里画 16px 图标）。
fn[B : @moonui.Backend] ico_click(
  b : B,
  name : String,
  box : Double,
  ox : Double,
  oy : Double,
  sz : Double,
  c : Int32,
  f : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let w = ico(b, name, box, ox, oy, sz, c)
  let _ = w.on_click(fn() raise @moonui.UiError { f() })
  w
}

///|
/// T423：一枚可点的自绘面（`ico_click` 的面板版本——整块可点，不是图标）。
fn[B : @moonui.Backend] ico_click_face(
  b : B,
  w : Double,
  h : Double,
  paint : (@moonui.DrawList, @moonui.PaintEnv) -> Unit,
  f : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let wg = face(b, w, h, paint)
  let _ = wg.on_click(fn() raise @moonui.UiError { f() })
  wg
}

///|
/// T423：一枚可点的弱字标签（侧栏「个人」工作区名）。悬停给一点浅底。
fn[B : @moonui.Backend] ghost_click_label(
  b : B,
  s : String,
  c : Int32,
  size : Double,
  f : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let l = @moonui.Widget::label(b, s).foreground(cx(c)).font_size(size)
  let p = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::symmetric(1.0, 3.0),
    @moonui.Widget::row(b, 0.0, [l]).cross_align(@moonui.CrossAlign::Center),
  )
  let _ = p.set_style(Some(@moonui.style(radius=Some(4.0))))
  let _ = p.set_hover_style(Some(@moonui.style(background=Some(cx(0xF1F3F5)))))
  let _ = p.on_click(fn() raise @moonui.UiError { f() })
  p
}

///|
/// 圆角 + 底色的行块（侧栏条目 / 任务行 / 分组头），可带悬停底色。
fn[B : @moonui.Backend] padrow(
  b : B,
  w : Double,
  h : Double,
  fill : Int32,
  radius : Double,
  child : @moonui.Widget[B],
  hover~ : Int32? = None,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let p = @moonui.Widget::panel(b, child)
  let _ = p.set_style(
    Some(@moonui.style(background=Some(cx(fill)), radius=Some(radius))),
  )
  match hover {
    Some(hv) => p.set_hover_style(Some(@moonui.style(background=Some(cx(hv)))))
    None => ()
  }
  @moonui.Widget::sized(b, Some(w), Some(h), p)
}

///|
/// 带 1px 描边的圆角行块（快速添加条 / 主卡）。
fn[B : @moonui.Backend] boxrow(
  b : B,
  w : Double,
  h : Double,
  fill : Int32,
  radius : Double,
  edge : Int32,
  child : @moonui.Widget[B],
) -> @moonui.Widget[B] raise @moonui.UiError {
  box1(b, w, h, fill, radius, edge, child)
}

///|
/// 一枚扁平按钮：底 + 圆角 + 内缩文案（可带图标与快捷键徽标）。
fn[B : @moonui.Backend] fbtn(
  b : B,
  w : Double,
  h : Double,
  fill : Int32,
  fg : Int32,
  radius : Double,
  edge : Int32?,
  icon : String?,
  label : String,
  kbd : String?,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let kids : Array[@moonui.Widget[B]] = []
  match icon {
    Some(n) => kids.push(ico(b, n, 16.0, 0.0, 0.0, 16.0, fg))
    None => ()
  }
  kids.push(
    @moonui.Widget::label(b, label)
    .foreground(cx(fg))
    .font_size(13.0)
    .font_weight(@moonui.FontWeight::Medium),
  )
  match kbd {
    Some(k) => {
      let kb = @moonui.Widget::label(b, k)
        .foreground(cx(fg))
        .font_size(11.5)
        .font_weight(@moonui.FontWeight::Bold)
      kids.push(
        @moonui.Widget::panel(
          b,
          @moonui.Widget::padding(b, @moonui.EdgeInsets::all(3.0), kb),
        ).with_style(
          Some(
            @moonui.style(
              background=Some(cx(mix(fg, 32, fill))),
              radius=Some(4.0),
            ),
          ),
        ),
      )
    }
    None => ()
  }
  let r = @moonui.Widget::row(b, 6.0, kids).cross_align(
    @moonui.CrossAlign::Center,
  )
  let body = @moonui.Widget::row(b, 0.0, [gap(b), r, gap(b)]).cross_align(
    @moonui.CrossAlign::Center,
  )
  let inner = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::symmetric(0.0, 10.0),
    body,
  )
  match edge {
    Some(e) => boxrow(b, w, h, fill, radius, e, inner)
    None => slab(b, w, h, fill, radius, inner)
  }
}

///|
/// T414：可点的幽灵链接（分组头「全部移至今天」/「重新安排…」、侧栏「全部」）。
/// 与 `ghostlink` 同一副皮，多挂一个点击回调。
fn[B : @moonui.Backend] ghostlink_click(
  b : B,
  s : String,
  c : Int32,
  f : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let l = @moonui.Widget::label(b, s)
    .foreground(cx(c))
    .font_size(12.5)
    .font_weight(@moonui.FontWeight::Medium)
  let p = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::symmetric(4.0, 10.0),
    @moonui.Widget::row(b, 0.0, [l]).cross_align(@moonui.CrossAlign::Center),
  )
  let _ = p.set_style(Some(@moonui.style(radius=Some(7.0))))
  let _ = p.set_hover_style(Some(@moonui.style(background=Some(cx(0xF1F3F5)))))
  let _ = p.on_click(fn() raise @moonui.UiError { f() })
  p
}

///|
/// T423：侧栏组头的一枚小幽灵钮（「全部项目」「在侧边栏中查找」「新建标签」…）。
/// 12 号弱字 + 小内缩，压在 22px 组头行里不顶高。
fn[B : @moonui.Backend] head_btn(
  b : B,
  s : String,
  c : Int32,
  f : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let l = @moonui.Widget::label(b, s)
    .foreground(cx(c))
    .font_size(12.0)
    .font_weight(@moonui.FontWeight::Medium)
  let p = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::symmetric(2.0, 7.0),
    @moonui.Widget::row(b, 0.0, [l]).cross_align(@moonui.CrossAlign::Center),
  )
  let _ = p.set_style(Some(@moonui.style(radius=Some(5.0))))
  let _ = p.set_hover_style(Some(@moonui.style(background=Some(cx(0xF1F3F5)))))
  let _ = p.on_click(fn() raise @moonui.UiError { f() })
  p
}

///|
/// 顶栏（37px 消息条 + 底部 1px 细线）。
pub fn[B : @moonui.Backend] banner(
  b : B,
  p : Palette,
  w : Double,
  on_more : () -> Unit raise @moonui.UiError,
  on_help : () -> Unit raise @moonui.UiError,
  on_close : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let msg = @moonui.Widget::label(
      b, "演示：私人沙盒，闲置 2 小时后自动删除。请勿存储任何个人隐私内容。",
    )
    .foreground(cx(p.info_text))
    .font_size(13.0)
  // 右端：了解更多（主色）+ 帮助 + 关闭。T414：三处都接了——原先只是画着。
  let more = @moonui.Widget::label(b, "了解更多")
    .foreground(cx(p.accent))
    .font_size(13.0)
    .font_weight(@moonui.FontWeight::Medium)
  let more_p = @moonui.Widget::panel(b, more)
  let _ = more_p.set_style(Some(@moonui.style(radius=Some(4.0))))
  let _ = more_p.set_hover_style(
    Some(@moonui.style(background=Some(cx(0xDCE7FE)))),
  )
  let _ = more_p.on_click(fn() raise @moonui.UiError { on_more() })
  let help = ico_click(b, "help", 16.0, 0.0, 0.0, 16.0, p.muted, on_help)
  let close = ico_click(b, "close", 16.0, 0.0, 0.0, 16.0, p.muted, on_close)
  let r = @moonui.Widget::row(b, 8.0, [msg, gap(b), more_p, help, close]).cross_align(
    @moonui.CrossAlign::Center,
  )
  let body = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::symmetric(0.0, 16.0),
    r,
  )
  let top = @moonui.Widget::panel(b, body)
  let _ = top.set_style(Some(@moonui.style(background=Some(cx(p.info_soft)))))
  // —— 顶栏 36px 蓝底（网页 2x 实测 PNG y0..71 是浅蓝，y72..73 是深蓝底边线，
  // 那条线改由 `build_root` 里的 gutter 面统一画，见 T411：原先这里单独挂一块
  // 1px 面，实测整块落低 2 个物理行）。
  @moonui.Widget::sized(b, Some(w), Some(36.0), top)
}

///|
/// 侧栏：空间切换 + 任务/笔记分段 + 添加任务 + 目的地与分组 + 底部账号。
pub fn[B : @moonui.Backend] sidebar(
  b : B,
  p : Palette,
  h : Double,
  dests : Array[Dest],
  groups : Array[SideGroup],
  st : SideState,
  on_pick : (String) -> Unit raise @moonui.UiError,
  on_mode : (String) -> Unit raise @moonui.UiError,
  on_more : () -> Unit raise @moonui.UiError,
  on_all : () -> Unit raise @moonui.UiError,
  on_add : () -> Unit raise @moonui.UiError,
  on_feedback : () -> Unit raise @moonui.UiError,
  on_row_menu : (String) -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let w = 256.0
  let rw = 232.0 // 行宽（左右各留 12px）
  let kids : Array[@moonui.Widget[B]] = []
  // —— 空间切换行（"个" 首字徽章 + "个人" + 右端下拉箭头 + 搜索）
  // T412：参考把箭头 + 搜索钉在行右端（实测箭头中心 x≈379、搜索中心 x≈447 设备），
  // "个人" 与它们之间是弹性空白。行宽钉 210 + 左侧 8 内缩 = 218（top_pad 的内缩行宽），
  // gap 填中间弹性；**必须先给行钉死宽度**——gap 是 `spacer().with_expand(true)`，
  // 在无宽父列里自参考父列宽度导致整列回流（那是 9.84% 那次的原因）。
  kids.push(
    @moonui.Widget::padding(
      b,
      @moonui.EdgeInsets::{ top: 0.0, end: 0.0, bottom: 0.0, start: 8.0, },
      @moonui.Widget::sized(
        b,
        Some(210.0),
        None,
        @moonui.Widget::row(b, 8.0, [
          // T423：「工作区：个人」原先整块死着（点了没反应）；现在徽章 + 名字
          // 都可点——唤提醒条当"工作区切换"回执（复刻件没有多工作区）。
          ico_click_face(
            b,
            20.0,
            20.0,
            fn(dl, env) {
              // T412：徽章底是 sunken（参考量得 (242,243,245)），不是纯白——原先铺 surface
              // 白，量出来是一枚比参考亮得多的小方块。
              dl.fill_rect(0.5, 0.5, 19.0, 19.0, radius=5.0, rgb=p.sunken)
              outline(dl, env, 5.0, p.border)
              let (tw, _th) = env.measure_text("个", 13.0, false)
              dl.text("个", (20.0 - tw) / 2.0, 3.0, size=13.0, rgb=p.strong)
            },
            on_feedback,
          ),
          ghost_click_label(b, "个人", p.strong, 13.0, on_feedback),
          gap(b),
          // T414：空间切换行的下拉箭头与搜索原先只是画着；现在箭头开"更多"档、
          // 搜索把光标送进快速添加条（复刻件没有独立搜索浮层，先给回执）。
          ico_click(b, "chevron_down", 16.0, 0.0, 0.0, 16.0, p.faint, on_more),
          ico_click(b, "search", 16.0, 0.0, 0.0, 16.0, p.muted, on_add),
        ]).cross_align(@moonui.CrossAlign::Center),
      ),
    ),
  )
  // T412：空间切换行与分段控件之间的空白。参考逐段实测：个人→分段 pitch 78 设备行
  // （10 处空白 + 4px 列间距），原先写 14 多补了 8 设备行。
  kids.push(blank(b, rw, 10.0))
  // —— 任务 / 笔记 分段控件
  let seg = fn(
    name : String,
    on : Bool,
    key : String,
  ) -> @moonui.Widget[B] raise @moonui.UiError {
    let l = @moonui.Widget::label(b, name)
      .foreground(cx(if on { p.strong } else { p.muted }))
      .font_size(12.5)
      .font_weight(@moonui.FontWeight::Medium)
    let r = @moonui.Widget::row(b, 0.0, [gap(b), l, gap(b)]).cross_align(
      @moonui.CrossAlign::Center,
    )
    let pl = @moonui.Widget::panel(b, r)
    let _ = pl.set_style(
      Some(
        @moonui.style(
          // T412：活跃段纯白、非活跃段与容器同色（sunken）——参考量得容器
          // (242,243,245)，活跃滑块 (255,255,255)。非活跃段不再用 raised。
          background=Some(cx(if on { p.surface } else { p.sunken })),
          radius=Some(6.0),
        ),
      ),
    )
    // T414：分段控件原先写死（任务恒真、笔记恒假）；现在按 `st.mode` 走，点它切换。
    let _ = pl.on_click(fn() raise @moonui.UiError { on_mode(key) })
    @moonui.Widget::sized(b, Some(113.0), Some(24.0), pl)
  }
  let tabs = @moonui.Widget::row(b, 0.0, [
    seg("任务", st.mode == "tasks", "tasks"),
    seg("笔记", st.mode == "notes", "notes"),
  ]).cross_align(@moonui.CrossAlign::Center)
  // T412：分段框实测外沿 y178..238（30 CSS，含上下各 1px 描边），内腔 28 CSS、
  // 白色活跃滑块 24 CSS（y184..231）。原先按 32/26/3 铺，整框高 4 CSS、滑块高 2。
  let tabs_box = @moonui.Widget::padding(b, @moonui.EdgeInsets::all(2.0), tabs)
  kids.push(boxrow(b, rw, 30.0, p.sunken, 9.0, p.border, tabs_box))
  // T412：分段框底与"添加任务"行之间只留 4（pitch 实测 78 设备行 = 39 CSS，
  // 分段框 30 + 列间距 2 + 4 = 36，再加添加行的半高 16 落到 52… 逐段顶到参考）。
  kids.push(blank(b, rw, 4.0))
  // —— 添加任务入口（T414：点它 = 把光标送进快速添加条，网页那一档）
  let add_row = padrow(
    b,
    rw,
    32.0,
    p.canvas,
    7.0,
    @moonui.Widget::row(b, 8.0, [
      face(b, 20.0, 20.0, fn(dl, _env) {
        dl.fill_rect(2.0, 2.0, 16.0, 16.0, radius=8.0, rgb=p.accent)
        dl.line(10.0, 6.0, 10.0, 14.0, rgb=0xFFFFFF, width=1.6)
        dl.line(6.0, 10.0, 14.0, 10.0, rgb=0xFFFFFF, width=1.6)
      }),
      @moonui.Widget::label(b, "添加任务")
      .foreground(cx(p.muted))
      .font_size(13.0),
      gap(b),
    ]).cross_align(@moonui.CrossAlign::Center),
    hover=Some(p.hover),
  )
  let _ = add_row.on_click(fn() raise @moonui.UiError { on_add() })
  kids.push(add_row)
  // —— 目的地条目
  let row_of = fn(
    d : Dest,
    h : Double,
  ) -> @moonui.Widget[B] raise @moonui.UiError {
    let sel = d.selected
    // T412：dim（Work）行文字参考量得 (175,178,182)——是 muted 在画布上 ~46% 不透明度，
    // 不是整枚 faint (98,104,111)。原先用 p.faint，量出来 Work 一行深了一截。
    let fg = if sel {
      p.strong
    } else if d.dim {
      mix(p.muted, 117, p.canvas)
    } else {
      p.muted
    }
    // 前置块：收藏夹条目画彩色列表图标（list/bars），项目画"缩进 + 色点"（弱化子项目
    // 多一枚折叠 chevron），其余画单色线性图标。
    let is_col = d.icon == "list" || d.icon == "bars"
    let is_proj = !is_col &&
      (match d.dot {
        Some(_) => true
        None => false
      })
    let lead = if is_col {
      let col = match d.dot {
        Some(c) => c
        None => p.muted
      }
      face(b, 20.0, 20.0, fn(dl, _env) {
        glyph(dl, d.icon, 2.0, 2.0, 16.0, col)
      })
    } else if is_proj {
      // 项目行：前置折叠 chevron（弱化）/ 占位（普通），再接 14px 色点；两者都让
      // 名字落在 x≈64（比收藏夹条目 x≈48 深 16px）。
      let pre = if d.dim {
        ico(b, "chevron_right", 14.0, 0.0, 0.0, 14.0, p.faint)
      } else {
        @moonui.Widget::sized(
          b,
          Some(14.0),
          Some(14.0),
          face(b, 14.0, 14.0, fn(_dl, _env) {  }),
        )
      }
      @moonui.Widget::row(b, 8.0, [
        pre,
        face(b, 14.0, 14.0, fn(dl, _env) {
          let c = match d.dot {
            Some(c) => if d.dim { mix(c, 139, p.surface) } else { c }
            None => p.faint
          }
          dot(dl, 7.0, 7.0, 5.0, c)
        }),
      ]).cross_align(@moonui.CrossAlign::Center)
    } else {
      match d.dot {
        Some(c) =>
          face(b, 20.0, 20.0, fn(dl, _env) { dot(dl, 10.0, 10.0, 5.0, c) })
        None =>
          // T412：侧栏导航图标（收件箱/今天/即将到来/日历）参考量得墨迹 25..27 设备
          // px（≈13.5 CSS），本端 sz=20 画出来 33..38 设备——整枚大 ~30%。改 sz=15、
          // 居中对齐 20px 盒（ox=oy=2.5 保持墨迹中心不动）。参考是 lucide 24 viewBox
          // 里 16px 图标的口径，本端 16 网格 sz=15 与之相当。
          ico(
            b,
            d.icon,
            20.0,
            2.5,
            2.5,
            15.0,
            if sel {
              p.strong
            } else {
              p.faint
            },
          )
      }
    }
    // 名字：项目名按参考截到 ~103px（"Home renovat…"），其余用普通 label。
    let lbl = if is_proj {
      face(b, 103.0, 18.0, fn(dl, env) {
        let t = truncate_to(d.name, 96.0, 13.0, env)
        dl.text(t, 0.0, 1.0, size=13.0, rgb=fg)
      })
    } else {
      @moonui.Widget::label(b, d.name)
      .foreground(cx(fg))
      .font_size(13.0)
      .font_weight(
        if sel {
          @moonui.FontWeight::Medium
        } else {
          @moonui.FontWeight::Regular
        },
      )
    }
    // 条目数：项目行不显示（网页只画色点 + 名字 + 共享图标）。
    let tail = if is_proj {
      gap(b)
    } else {
      match d.count {
        Some(n) =>
          @moonui.Widget::label(b, n.to_string())
          .foreground(cx(p.faint))
          .font_size(12.5)
        None => gap(b)
      }
    }
    // 共享项目：名字后跟一枚人像图标（参考是"一个人"的头像轮廓，不是双圆）。
    let shared = match d.note {
      Some(_) =>
        face(b, 16.0, 16.0, fn(dl, _env) {
          glyph(dl, "person", 0.0, 0.0, 16.0, p.faint)
        })
      None => gap(b)
    }
    // T423：整行可点导航收到**导航区**（图标 + 名字）上；行尾「⋯」是独立子件，不与
    // 导航区双触发（框架没有 stop-propagation，可点子件放进整行可点里会双触发
    // 导航+菜单——这是 T414 后一直留着的侧栏行尾「⋯」缺口，现按"导航区 / 菜单钮"
    // 拆开）。收藏夹 / 项目行带「⋯」，悬停才出现（网页 `group-hover` 同一档）。
    let has_menu = is_col || is_proj
    // 导航区 = 图标 + 名字 + 共享 + 条目数（收藏夹的计数也在导航区；项目的 tail 是
    // expand spacer、让导航区撑满、把「⋯」推到右端）。
    let nav = @moonui.Widget::row(b, 8.0, [lead, lbl, shared, tail]).cross_align(
      @moonui.CrossAlign::Center,
    )
    let _ = nav.on_bubble(
      fn(ev) {
        match ev {
          @moonui.Click(_, _) => true
          _ => false
        }
      },
      fn(_) raise @moonui.UiError { on_pick(d.key) },
    )
    let dots = if has_menu {
      let dd = ico_click(b, "dots", 20.0, 2.0, 2.0, 16.0, p.faint, fn() raise @moonui.UiError {
        on_row_menu(d.key)
      })
      let _ = dd.set_visible(false)
      dd
    } else {
      gap(b)
    }
    let wgt = @moonui.Widget::row(b, 8.0, [nav, gap(b), dots]).cross_align(
      @moonui.CrossAlign::Center,
    )
    let wrow = padrow(
      b,
      rw,
      h,
      if sel {
        p.selected
      } else {
        p.canvas
      },
      7.0,
      @moonui.Widget::padding(b, @moonui.EdgeInsets::symmetric(0.0, 8.0), wgt),
      hover=Some(p.hover),
    )
    // T423：悬停进出翻「⋯」显隐（导航区 / 菜单钮拆开后，行本身的 Click 已交回 nav）。
    let _ = wrow.on_bubble(
      fn(ev) {
        match ev {
          @moonui.MouseEnter(_) => true
          @moonui.MouseLeave(_) => true
          _ => false
        }
      },
      fn(ev) raise @moonui.UiError {
        match ev {
          @moonui.MouseEnter(_) => if has_menu { dots.set_visible(true) }
          @moonui.MouseLeave(_) => dots.set_visible(false)
          _ => ()
        }
      },
    )
    wrow
  }
  // 组头：收藏夹 无 chevron / 无条目数；项目 有 chevron / 无条目数；标签/视图 两者都有。
  // 参考（DOM）：收藏夹 y347 "收藏夹"，项目 y491 "⌄ 项目 全部"，标签 "⌄ 标签 4 全部"。
  let mk_head = fn(g : SideGroup) -> @moonui.Widget[B] raise @moonui.UiError {
    let chev = g.name != "收藏夹"
    let show_count = g.name != "项目"
    let hk : Array[@moonui.Widget[B]] = []
    if chev {
      // T414：组头的 chevron / 「全部」原先只是画着；现在都走"全部"那一档（收/展）。
      let ch = ico_click(
        b,
        "chevron_down",
        12.0,
        1.0,
        1.0,
        10.0,
        p.faint,
        on_all,
      )
      let _ = ch.set_hover_style(
        Some(@moonui.style(background=Some(cx(p.sunken)), radius=Some(4.0))),
      )
      hk.push(ch)
    }
    hk.push(
      @moonui.Widget::label(b, g.name)
      .foreground(cx(p.muted))
      .font_size(11.5)
      .font_weight(@moonui.FontWeight::Medium),
    )
    if show_count && g.count > 0 {
      hk.push(
        @moonui.Widget::label(b, g.count.to_string())
        .foreground(cx(p.faint))
        .font_size(11.5),
      )
    }
    hk.push(gap(b))
    // T423：网页组头还有一组动作钮——项目：全部项目 / 在侧边栏中查找 /
    // 添加或折叠项目；标签：全部标签（≈「全部」链接）+ 新建标签；视图：全部视图
    // （≈「全部」链接）。全部接真实档：「全部项目/全部标签/全部视图」走「全部」
    // 收/展（`on_all`），其余唤提醒条当回执（`on_feedback`）。原先组头只有
    // chevron + 名字，右侧全空（点了没反应）。
    match g.name {
      "项目" => {
        hk.push(head_btn(b, "全部项目", p.muted, on_all))
        hk.push(head_btn(b, "在侧边栏中查找", p.muted, on_feedback))
        hk.push(head_btn(b, "添加或折叠项目", p.muted, on_all))
      }
      "标签" => hk.push(head_btn(b, "新建标签", p.muted, on_feedback))
      _ => ()
    }
    match g.link {
      Some(ln) => hk.push(ghostlink_click(b, ln, p.muted, on_all))
      None => hk.push(gap(b))
    }
    @moonui.Widget::row(b, 6.0, hk).cross_align(@moonui.CrossAlign::Center)
  }
  // 四条主目的地
  let n = dests.length()
  for i in 0..<min(4, n) {
    kids.push(row_of(dests[i], 32.0))
  }
  // —— "更多" 折叠行（日历 与 收藏夹 之间）。T414：原先只是画着，点它开"更多"档。
  let more_row = padrow(
    b,
    rw,
    32.0,
    p.canvas,
    7.0,
    @moonui.Widget::row(b, 8.0, [
      face(b, 20.0, 20.0, fn(dl, _env) {
        glyph(
          dl,
          if st.more_on {
            "chevron_down"
          } else {
            "chevron_right"
          },
          2.0,
          2.0,
          16.0,
          p.faint,
        )
      }),
      @moonui.Widget::label(b, "更多").foreground(cx(p.muted)).font_size(13.0),
      gap(b),
    ]).cross_align(@moonui.CrossAlign::Center),
    hover=Some(p.hover),
  )
  let _ = more_row.on_click(fn() raise @moonui.UiError { on_more() })
  kids.push(more_row)
  // —— 分组（收藏夹 / 项目）：先画前两组。Work 行是唯一 dim 行（紧凑），挪到下方
  // 全宽区（与全宽分隔线叠画），这里跳过。
  let ngroups = groups.length()
  for i in 0..<min(2, ngroups) {
    let g = groups[i]
    // T412：两组组头前的空白不同——参考实测"更多→收藏夹" pitch 80 设备行、
    // "Weekly review→项目" 90.5 设备行，差 10 设备行。原先两组同写 7，第二组系统性
    // 少 16 设备行（组头整体偏高）。
    kids.push(blank(b, rw, if i == 0 { 9.0 } else { 15.0 }))
    let head = mk_head(g)
    let head_box = @moonui.Widget::padding(
      b,
      @moonui.EdgeInsets::symmetric(2.0, 8.0),
      head,
    )
    kids.push(@moonui.Widget::sized(b, Some(rw), Some(22.0), head_box))
    // T412：组头与首个条目之间只留 1——参考 pitch 66.5 设备行（组头 22 + 列间距
    // 2 + 1 + 2 = 27 CSS… 原先写 6，每组多补 10 设备行，三四个条目累计就肉眼可见）。
    kids.push(blank(b, rw, 1.0))
    // T414：「全部」链接点了收起组里的条目（再点展开）。
    if st.all_on {
      for idx in g.rows {
        if idx < n {
          if dests[idx].dim {
            () // Work：挪到下半区全宽段（紧凑行 + 全宽分隔线）
          } else {
            kids.push(row_of(dests[idx], 32.0))
          }
        }
      }
    }
  }
  // —— 上半区（内缩 12px，行宽 232）收口
  let top_body = @moonui.Widget::column(b, 2.0, kids)
  let top_pad = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::{ top: 11.0, end: 12.0, bottom: 0.0, start: 12.0, },
    top_body,
  )
  // —— 下半区（全宽 256）：Work（dim 紧凑 20.5）内嵌一条全宽分隔线，再日程/账号。
  // T412：参考量得——Work 文字中心 1127 设备、分隔线 1142.5（中心下 7.75 CSS）且全宽
  // (0..256)、日程中心 1183.5、Alex 1279.5、OpenTodo 1351.5。原先 Work 行高 32、分隔线是
  // 232 内缩的独立行（且上下垫 2+4 空白），把分隔线/日程/账号整体压低 10~12 CSS。
  let bk : Array[@moonui.Widget[B]] = []
  let mut work_idx = 0
  for i in 0..<n {
    if dests[i].dim {
      work_idx = i
    }
  }
  let work_row = row_of(dests[work_idx], 20.5)
  let divider = @moonui.Widget::sized(
    b,
    Some(w),
    Some(1.0),
    face(b, w, 1.0, fn(dl, _env) {
      dl.fill_rect(0.0, 0.0, w, 1.0, rgb=p.border)
    }),
  )
  let divider_ov = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::{ top: 17.5, end: 0.0, bottom: 0.0, start: 0.0, },
    divider,
  )
  bk.push(blank(b, rw, 4.5))
  bk.push(@moonui.Widget::stack(b, [hpad(b, work_row), divider_ov]))
  // T414：日程行原先只是画着；现在点它 = 开"更多"档（复刻件没有日历页，先给回执）。
  let cal_row = padrow(
    b,
    rw,
    32.0,
    p.canvas,
    7.0,
    @moonui.Widget::row(b, 8.0, [
      face(b, 20.0, 20.0, fn(dl, _env) {
        glyph(dl, "chevron_right", 2.0, 2.0, 16.0, p.faint)
      }),
      @moonui.Widget::label(b, "日程").foreground(cx(p.muted)).font_size(13.0),
      gap(b),
    ]).cross_align(@moonui.CrossAlign::Center),
    hover=Some(p.hover),
  )
  let _ = cal_row.on_click(fn() raise @moonui.UiError { on_more() })
  bk.push(hpad(b, cal_row))
  // —— 底部账号区
  // T412：日程→账号 pitch 实测 81.5 设备行（40.75 CSS），账号→OpenTodo dev 88.5 设备行。
  // 头像改 24 CSS 浅薰衣草底 (227,231,253) + 深紫 "AD"（参考量得 (73,29,120)）。
  bk.push(blank(b, rw, 6.75))
  // —— Alex 账号行：参考量得（CSS，侧栏坐标）——头像 24 浅薰衣草 (227,231,253)+深紫 AD、
  // 中心 (29.75, 639.75)；"Alex Demo" 13 strong 从 x50.5；铃（细描边 12.5×11+铃舌）
  // x189.5..204、中心 y638；徽章"2" 15.5 accent 绿、x204..219.5、y618..633.5（上探出）；
  // 圆点 7.5 accent、中心 (231.75, 639.75)。本行画成一张 232×34 的面（内容 x12 起，
  // 内部 x0 = 侧栏 x12），徽章上探、其余元素在面内绝对摆位——row 会因徽章上探把行高
  // 顶高、cross_align 让头像/文字偏移，这里绕开。
  // T414：账号行原先只是画着（铃 / 徽章都在面上）；点它 = 唤提醒条当"通知中心"回执。
  let acct = face(b, 232.0, 34.0, fn(dl, env) {
    dl.fill_rect(6.0, 10.0, 24.0, 24.0, radius=12.0, rgb=0xE3E7FD)
    let (aw, ah) = env.measure_text("AD", 10.8, true)
    dl.text(
      "AD",
      6.0 + (24.0 - aw) / 2.0,
      10.0 + (24.0 - ah) / 2.0,
      size=10.8,
      bold=true,
      rgb=0x491D78,
    )
    dl.text("Alex Demo", 36.5, 14.25, size=13.0, rgb=p.faint)
    glyph(dl, "bell", 176.4, 16.3, 14.7, p.muted)
    badge(dl, env, "2", 15.5, p.accent, 0xFFFFFF, 192.0, 0.0)
    dot(dl, 219.75, 21.75, 3.75, p.accent)
  })
  let _ = acct.on_click(fn() raise @moonui.UiError { on_feedback() })
  bk.push(hpad(b, acct))
  // T422：原 12.75 的空白 + dev_p 底内边距 4 让内容高出视口 ~8 CSS（常驻滚动条）。
  // 参考侧栏收在 OpenTodo dev 行（装得下）；各减 4 CSS 让内容回到视口内、滚动条
  // 消失，dev 行位置仍贴近参考。见 T422 条目。
  bk.push(blank(b, rw, 8.75))
  // T414：OpenTodo dev 行原先只是画着；点它 = 唤提醒条当回执（复刻件没有工作区切换页）。
  let dev_row = @moonui.Widget::row(b, 6.0, [
    ico(b, "logo", 14.0, 0.0, 0.0, 14.0, p.muted),
    @moonui.Widget::label(b, "OpenTodo dev")
    .foreground(cx(p.muted))
    .font_size(12.5),
    gap(b),
  ]).cross_align(@moonui.CrossAlign::Center)
  let dev_p = @moonui.Widget::padding(
    b,
    // T422：底内边距 4→0（上面空白已各减 4 CSS），内容不再超出视口。
    @moonui.EdgeInsets::{ top: 4.0, end: 6.0, bottom: 0.0, start: 6.0, },
    dev_row,
  )
  let _ = dev_p.set_style(Some(@moonui.style(radius=Some(6.0))))
  let _ = dev_p.set_hover_style(
    Some(@moonui.style(background=Some(cx(p.sunken)))),
  )
  let _ = dev_p.on_click(fn() raise @moonui.UiError { on_feedback() })
  bk.push(hpad(b, dev_p))
  // —— 分组（标签 / 视图）：T422——参考的侧栏**没有**这两组（内容收在 OpenTodo dev
  // 行、装得下不滚，无滚动条）；本端原先无条件下画在 dev 之下、把内容顶出视口 ~38
  // 设备、多出一条参考没有的常驻滚动条（轨道 x484..509 + 拇指 y94..129）。参考的
  // 这两组是「更多」档的附加内容（默认折叠），改随 `more_on` 走——默认不画（内容
  // 收在 dev 行、滚动条消失、与参考一致），点「更多」才展开。
  if st.more_on {
    for i in 2..<ngroups {
      let g = groups[i]
      bk.push(blank(b, rw, 7.0))
      let head = mk_head(g)
      let head_box = @moonui.Widget::padding(
        b,
        @moonui.EdgeInsets::symmetric(8.0, 8.0),
        head,
      )
      bk.push(hpad(b, @moonui.Widget::sized(b, Some(rw), Some(24.0), head_box)))
      bk.push(blank(b, rw, 6.0))
      if st.all_on {
        for idx in g.rows {
          if idx < n {
            bk.push(hpad(b, row_of(dests[idx], 32.0)))
          }
        }
      }
    }
  }
  // T422：结尾不能再放 `gap(b)`（= `spacer().with_expand(true)`）——这列在滚动视图
  // 里，主轴方向无界，expand spacer 会把内容高度撑到巨大（拇指 34/1293、内容 ~38×
  // 视口），常驻滚动条因此出现。参考侧栏内容收在 OpenTodo dev 行（自然高度，装得下），
  // 删掉这个 expand 尾巴让内容回到自然高度、滚动条消失。见 T422 条目。
  let bot_body = @moonui.Widget::column(b, 2.0, bk)
  let body = @moonui.Widget::column(b, 0.0, [top_pad, bot_body])
  let pad = @moonui.Widget::padding(
    b,
    // T422：侧栏内容（含 16 CSS 底内边距）比滚动视口高 ~4 CSS，常驻滚动条就出现了。
    // 参考侧栏内容收在 OpenTodo dev 行（装得下、无滚动条）；把底内边距拿掉让内容
    // 装进视口，滚动条消失。见 T422 条目。
    @moonui.EdgeInsets::{ top: 0.0, end: 0.0, bottom: 0.0, start: 0.0, },
    body,
  )
  let p2 = @moonui.Widget::panel(b, pad)
  // T412：侧栏底色是画布灰（网页侧栏没有白卡，条目直接压在画布上）。之前用
  // p.surface 把整栏铺白，量出来整片侧栏白对灰。改成画布色，条目的选中高亮
  // (p.selected) 与悬停 (p.hover) 照旧叠在其上。
  let _ = p2.set_style(Some(@moonui.style(background=Some(cx(p.canvas)))))
  // 侧栏内容比视口高（标签 / 视图 折叠在 OpenTodo dev 之下），整栏滚动
  let sc = @moonui.Widget::scroll(b, @moonui.Axis::Vertical, p2)
  sc.set_hover_style(None)
  @moonui.Widget::sized(b, Some(w), Some(h), sc)
}

///|
fn min(a : Int32, b : Int32) -> Int32 {
  if a < b {
    a
  } else {
    b
  }
}

///|
/// 主卡头部。
///
/// "今天"是大字号档（28/650 标题 + 15 号日期副标题 + 15 号简报）；其余视图是
/// 14/600 小标题 + 12.5 号副信息。右侧那簇"整理 + 三枚幽灵图标钮"两档都有。
pub fn[B : @moonui.Backend] card_head(
  b : B,
  p : Palette,
  hd : Head,
  w : Double,
  on_tidy : () -> Unit raise @moonui.UiError,
  on_filter : () -> Unit raise @moonui.UiError,
  on_display : () -> Unit raise @moonui.UiError,
  on_sliders : () -> Unit raise @moonui.UiError,
  on_more : () -> Unit raise @moonui.UiError,
  on_help : () -> Unit raise @moonui.UiError,
  on_brief : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  // 右侧操作簇：整理（仅收件箱）+ 筛选 / 日历 / 滑杆 / 更多 / 帮助 五枚幽灵图标钮
  let right_kids : Array[@moonui.Widget[B]] = []
  if hd.tidy {
    // T414：「整理」原先只是画着；现在点它 = 按优先级重排。
    let tidy = fbtn(
      b,
      92.0,
      32.0,
      p.accent,
      0xFFFFFF,
      7.0,
      None,
      None,
      "整理",
      Some("P"),
    )
    let _ = tidy.on_click(fn() raise @moonui.UiError { on_tidy() })
    right_kids.push(tidy)
  }
  // T412：这排图标钮 pitch 试过 72 设备行（32 CSS 框 + 4 CSS 间距，与参考量得的
  // 72..76 一致），整图反而 8.35→8.37——参考的整排还整体偏左 30 设备行（卡右缘
  // 1952 对 1982，差的正是滚动条预留的 15 CSS），pitch 对齐救不了那个整体偏移。
  // 保持 gap 0（pitch 64）：末枚是右对齐锚点，5 枚的累计位置差最小。
  // T414：五枚图标钮原先只是画着；现在点开各自的下拉（筛选 / 显示 / 排序 / 更多 / 帮助）。
  right_kids.push(
    ico_click(b, "filter", 32.0, 8.0, 8.0, 16.0, p.muted, on_filter),
  )
  right_kids.push(
    ico_click(b, "monitor", 32.0, 8.0, 8.0, 16.0, p.muted, on_display),
  )
  right_kids.push(
    ico_click(b, "sliders", 32.0, 8.0, 8.0, 16.0, p.muted, on_sliders),
  )
  right_kids.push(ico_click(b, "dots", 32.0, 8.0, 8.0, 16.0, p.muted, on_more))
  right_kids.push(ico_click(b, "help", 32.0, 8.0, 8.0, 16.0, p.muted, on_help))
  let right = @moonui.Widget::row(b, 0.0, right_kids).cross_align(
    @moonui.CrossAlign::Center,
  )
  if hd.big {
    let title = @moonui.Widget::label(b, hd.title)
      .foreground(cx(p.strong))
      .font_size(28.0)
      .font_weight(@moonui.FontWeight::Bold)
    // meta 用 top:7 内缩再参与行内 Center 对齐，让它的基线与 28px 标题基线持平
    // （网页标题 / 元信息是 baseline 对齐，框架 CrossAlign 只有 Start/Center/End）。
    let meta = @moonui.Widget::padding(
      b,
      @moonui.EdgeInsets::{ top: 9.0, end: 0.0, bottom: 0.0, start: 0.0, },
      @moonui.Widget::label(b, hd.meta).foreground(cx(p.muted)).font_size(15.0),
    )
    let trow = @moonui.Widget::row(b, 12.0, [title, meta]).cross_align(
      @moonui.CrossAlign::Center,
    )
    // 简报：加粗引导 + 红色逾期 + warning 尾巴 + "和Sam"（muted），续行 "Rivera 回复了…"。
    // 网页是**自然换行**：整段连续排字，"和Sam" 恰好落在第一行行尾、"Rivera…" 折到
    // 第二行。参考量得第一行墨迹 x579..1875（宽 648 CSS px）、第二行自 y387 起。
    //
    // 实测本端字体的推进宽度比网页窄约 2.2%（同 15px 字号下第一行只有 634 对 648），
    // 所以给每段的起点叠一个补偿斜率 `stretch`，把累计 x 顶到网页的长度上，让行尾
    // 墨迹与折行点都对得上。`T412` 记的三个方向（去 4px 间距 / 只按 run 边界折行 /
    // 换字族）都补不上这个宽度差，就是这个原因。
    //
    // 两段基线：第一行起点 `fx=1.0` 对齐参考的 x579；行内基线 `8.5` 与续行
    // `line_h = 32.0` 是在 `T412` 把卡内边距从 39 收到 30 之后重测的补偿值
    // （卡的整列上移了 9 CSS px，简报是本地钉在面上的，要跟着补回来）。
    // 参考量得第一行 y339、第二行 y387 起。
    let briefing = face(b, 670.0, 52.0, fn(dl, env) {
      let line_h = 32.0
      // T412：换 Inter 后本端推进宽度与网页一致，不再需要逐段 stretch 缝隙
      //（SF Pro 比 Inter 窄 ~8.7%，stretch=6.0 是补那个缺口；现在缺口没了，
      // 缝隙反而让行变宽、run 边界出现参考没有的空格）。
      let stretch = 0.0
      let runs : Array[(String, Int32, Bool)] = []
      runs.push((hd.brief_lead, p.strong, true))
      if hd.brief_danger.length() > 0 {
        runs.push((hd.brief_danger, p.danger, false))
      }
      if hd.brief_rest.length() > 0 {
        runs.push((hd.brief_rest, p.warning, false))
      }
      if hd.brief_mid.length() > 0 {
        runs.push((hd.brief_mid, p.strong, false))
      }
      let mut fx = 1.0
      for e in runs {
        let s = e.0
        let c = e.1
        let bold = e.2
        let w = env.measure_text(s, 15.0, bold).0
        dl.text(s, fx, 8.5, size=15.0, bold~, rgb=c)
        // 补偿斜率：逐段累加，把累计 x 顶到网页的长度上
        fx = fx + w + stretch
      }
      match hd.brief_tail {
        // 续行是单段，没法用逐段补偿斜率顶宽度：本端同字号推进宽度比网页窄，
        // 这里按 8.7% 的缺口把字号提到 16.45 补回来（参考量得跨 808 设备行）。
        // x 起点 1.5 对齐参考的 x581。
        // T412：换 Inter 后缺口消失，字号回到 15（网页口径），跨宽应与参考一致。
        Some(s) => dl.text(s, 1.5, line_h, size=15.0, rgb=p.strong)
        None => ()
      }
    })
    // T423：简报里的「10 项任务已逾期」/「Get three quotes for the kitchen」是
    // 网页的可点链接（a11y 树里是 link）。复刻件没有详情/逾期筛选浮层，整块简报
    // 接「给你看一条消息」的回执档——原先这块死着（点了没反应）。
    let _ = briefing.on_click(fn() raise @moonui.UiError { on_brief() })
    // 网页把操作图标排在标题**上方**的右上角（今天 y≈92，标题 y≈128）；
    // 这里 icons_row 顶到头部首行、gap 把图标推到右缘，trow / briefing 依次下行。
    let icons_row = @moonui.Widget::row(b, 0.0, [gap(b), right]).cross_align(
      @moonui.CrossAlign::Center,
    )
    let col = @moonui.Widget::column(b, 0.0, [
      icons_row,
      @moonui.Widget::padding(
        b,
        @moonui.EdgeInsets::{ top: 16.0, end: 0.0, bottom: 0.0, start: 0.0, },
        trow,
      ),
      @moonui.Widget::padding(
        b,
        @moonui.EdgeInsets::{ top: 3.0, end: 0.0, bottom: 0.0, start: 0.0, },
        briefing,
      ),
    ])
    // T414：头部 146->148——快速添加盒的顶/底描边在卡里比参考高 2 CSS
    // （REF 分隔线 y472/y574；MINE y468/y570）。头部加 2，盒整体下移 2；
    // 列表内容在 scoll 里上移 2 抵消（list_pad top 12->10）。
    @moonui.Widget::sized(b, Some(w), Some(148.0), col)
  } else {
    let title = @moonui.Widget::label(b, hd.title)
      .foreground(cx(p.strong))
      .font_size(14.0)
      .font_weight(@moonui.FontWeight::Bold)
    let meta = @moonui.Widget::label(b, hd.meta)
      .foreground(cx(p.muted))
      .font_size(12.5)
    let left = @moonui.Widget::row(b, 8.0, [title, meta, gap(b)]).cross_align(
      @moonui.CrossAlign::Center,
    )
    let r = @moonui.Widget::row(b, 0.0, [left, right]).cross_align(
      @moonui.CrossAlign::Center,
    )
    @moonui.Widget::sized(b, Some(w), Some(34.0), r)
  }
}

///|
/// 快速添加条：1px 边 + 圆角 7，左侧绿色 "+"，中间输入，右侧四枚 28×28 工具钮。
///
/// 返回（控件, 输入框）：输入框的句柄要交出去挂 `bind_input` 与回车录入。
pub fn[B : @moonui.Backend] quick_add(
  b : B,
  p : Palette,
  w : Double,
  placeholder : String,
  on_add : () -> Unit raise @moonui.UiError,
  on_due : () -> Unit raise @moonui.UiError,
  on_prio : () -> Unit raise @moonui.UiError,
  on_project : () -> Unit raise @moonui.UiError,
  on_label : () -> Unit raise @moonui.UiError,
) -> (@moonui.Widget[B], @moonui.Widget[B]) raise @moonui.UiError {
  // T414：绿 + 原先只是画着；点它 = 提交快速添加条的当前内容（与回车同一条路）。
  let plus = ico_click(b, "plus", 18.0, 1.0, 1.0, 18.0, p.accent, on_add)
  let _ = plus.set_hover_style(
    Some(@moonui.style(background=Some(cx(p.sunken)), radius=Some(6.0))),
  )
  let input = @moonui.Widget::text_input(b, "")
  let _ = input.set_frameless(true)
  let _ = input.set_placeholder(placeholder)
  // T413：占位文案的灰是网页自定的一档（实测 (99,104,111)），比"前景色淡到 45%"
  // 深得多——原先只能走 set_widget_style 里那条 fg@45% 的上限，到不了这种深灰。
  let _ = input.font_size(13.0)
  let _ = input.foreground(cx(p.strong))
  let _ = input.set_placeholder_color(@moonui.Color::rgb(99, 104, 111))
  // `text_input` 是换行态的多行编辑面：不钉住高度它会吃掉整条 52 的高度，
  // 占位文案按多行文路的顶端对齐就飘到条子上沿。钉成 485×20，行的 Center
  // 把它压回竖中线，与网页的居中占位一致。
  // T412：宽度按参考成品量——参考第一枚工具钮中心 x1665 设备、本端行内起点
  // x600 设备，反解输入框宽 485 CSS（原先 476 少了 9，四枚工具钮整体左偏
  // 14 设备行）。
  // 宽也得钉死：`with_expand` 挂在展开态的输入框上会让宽度量成无穷大
  // （`Sized(None, …)` 挡不住），行里的工具钮被推到 2³⁰ 以外。
  // **回传句柄仍是 input 本体**——sized 包装是 Sized kind，`bind_input` 里的
  // `set_text` 会拒绝没有文本属性的容器。
  let field = @moonui.Widget::sized(b, Some(485.0), Some(17.0), input)
  // T414：四枚工具钮是**待套用**的修饰——点一下记着，回车录入时套在新建的条目上。
  let tool = fn(
    name : String,
    f : () -> Unit raise @moonui.UiError,
  ) -> @moonui.Widget[B] raise @moonui.UiError {
    let w = ico_click(b, name, 28.0, 6.0, 6.0, 16.0, p.muted, f)
    let _ = w.set_hover_style(
      Some(@moonui.style(background=Some(cx(p.sunken)), radius=Some(6.0))),
    )
    w
  }
  // T412：四枚工具钮自成一行、行内间距 0。参考量得钮间距 56 设备行 = 28 CSS
  // 正好等于钮宽，即**网页这排没有 gap**（原先吃外层行的 8，pitch 变成 36，
  // 最后一枚钮比参考右偏 29 设备行）。嵌套成一层 row 才不影响 plus/field 的间距。
  let tools = @moonui.Widget::row(b, 0.0, [
    tool("calendar_small", on_due),
    tool("flag", on_prio),
    tool("folder", on_project),
    tool("tag", on_label),
  ]).cross_align(@moonui.CrossAlign::Center)
  let row = @moonui.Widget::row(b, 8.0, [plus, field, tools]).cross_align(
    @moonui.CrossAlign::Center,
  )
  let body = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::symmetric(0.0, 12.0),
    row,
  )
  // T414：快速添加盒的填充参考量得 (242,243,245)，不是 p.hover(248,248,248)——原先
  // 填 hover 比参考亮 6，是分隔线之间那条"灰带"颜色不对的主因。
  let box = boxrow(b, w, 52.0, 0xF2F3F5, 7.0, p.border_soft, body)
  let wrap = @moonui.Widget::column(b, 0.0, [gap(b), box])
  (@moonui.Widget::sized(b, Some(w), Some(56.0), wrap), input)
}

///|
/// 分组头：raised 底 + 圆角 6 + 32 高，右侧两条幽灵链接。
pub fn[B : @moonui.Backend] group_head(
  b : B,
  p : Palette,
  s : Section,
  w : Double,
  on_fold : (String) -> Unit raise @moonui.UiError,
  on_move_all : (String) -> Unit raise @moonui.UiError,
  on_reschedule : (String) -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  // T414：折叠时 chevron 转向右（网页那档），整枚仍可点、点它展开。
  let chev = ico_click(
    b,
    if s.folded {
      "chevron_right"
    } else {
      "chevron_down"
    },
    20.0,
    0.0,
    0.0,
    20.0,
    p.muted,
    fn() raise @moonui.UiError { on_fold(s.title) },
  )
  let nm = @moonui.Widget::label(b, s.title)
    .foreground(cx(p.strong))
    .font_size(12.5)
    .font_weight(@moonui.FontWeight::Medium)
  let cnt = @moonui.Widget::label(b, s.count.to_string())
    .foreground(cx(p.faint))
    .font_size(12.5)
  let r = @moonui.Widget::row(b, 6.0, [
    chev,
    nm,
    cnt,
    gap(b),
    ghostlink_click(b, "全部移至今天", p.muted, fn() raise @moonui.UiError {
      on_move_all(s.title)
    }),
    ghostlink_click(b, "重新安排…", p.muted, fn() raise @moonui.UiError {
      on_reschedule(s.title)
    }),
  ]).cross_align(@moonui.CrossAlign::Center)
  let body = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::symmetric(0.0, 8.0),
    r,
  )
  slab(b, w, 32.0, p.raised, 6.0, body)
}

///|
/// 行的正文块：标题一行 + 元信息一行。
///
/// 整块自绘而不是一串 `Label`：元信息是**混排**（多种颜色、带浅底 chip、圆点），
/// 框架没有 attributed text 通道；自绘面里用 `measure_text` 逐段量着摆，正好是
/// 网页那套 inline 流的等价物。
///
/// `read` 每帧读任务（而不是捕获一份拷贝）：勾选切换只 `repaint`，画出来的就是
/// 最新状态，行不必重建。
pub fn[B : @moonui.Backend] body_face(
  b : B,
  p : Palette,
  w : Double,
  read : () -> Task,
) -> @moonui.Widget[B] raise @moonui.UiError {
  face(b, w, 44.0, fn(dl, env) {
    let t = read()
    let fg = if t.done { p.faint } else { p.strong }
    let (tw, th) = env.measure_text(t.title, 13.0, false)
    dl.text(t.title, 0.0, 1.0, size=13.0, rgb=fg)
    // 完成态的删除线：框架没有 text-decoration，自己画一条 1px
    if t.done {
      dl.line(0.0, 1.0 + th / 2.0, tw, 1.0 + th / 2.0, width=1.0, rgb=p.faint)
    }
    // —— 标题行尾的徽记（网页摆在 title 同一行、紧跟标题之后）
    let mut bx = tw + 14.0
    // 优先级信号条（1..=3 才有；4 = 无优先级不画）
    if t.priority >= 1 && t.priority <= 3 {
      glyph(dl, "signal", bx, 1.0, 16.0, prio_line(p, t.priority))
      bx = bx + 16.0
    }
    // 子任务进度：圆圈 + "1/3"
    if t.sub_total > 0 {
      glyph(dl, "check_circle", bx, 2.0, 16.0, p.faint)
      let s = t.sub_done.to_string() + "/" + t.sub_total.to_string()
      dl.text(s, bx + 18.0, 2.0, size=12.5, rgb=p.muted)
      let (dw, _h) = env.measure_text(s, 12.5, false)
      bx = bx + 18.0 + dw + 6.0
    }
    // 备注
    if t.has_notes {
      glyph(dl, "note", bx, 2.0, 16.0, p.faint)
      bx = bx + 16.0
    }
    // 评论数：气泡 + "N"
    if t.comments > 0 {
      glyph(dl, "comment", bx, 2.0, 16.0, p.faint)
      let s = t.comments.to_string()
      dl.text(s, bx + 18.0, 2.0, size=12.5, rgb=p.muted)
      let (dw, _h) = env.measure_text(s, 12.5, false)
      bx = bx + 18.0 + dw + 6.0
    }
    // 重复：网页把循环图标摆在 title 同一行、紧跟标题徽记之后（不是元信息行）。
    match t.repeat {
      Some(_) => {
        glyph(dl, "repeat", bx, 1.0, 16.0, p.muted)
        bx = bx + 16.0
      }
      None => ()
    }
    // —— 元信息行（12.5 号，"·" 分隔）
    // T418：元信息行整体右移 2 CSS（x 0→2）——参考 6 行的 meta 墨起全在 x821，
    // 本端 817（-2 CSS），整行系统性偏左；对齐后 meta 左墨 6 行全部 d=0。
    let mut x = 2.0
    // T417：元信息行比参考低 1 CSS（title→meta 本端 52 vs 参考 52/54 亚像素），
    // my 24→26 与 content 顶内衬 +1 一起把 title d=0、meta d=0/+2 对齐。
    let my = 26.0
    let mut first = true
    let sep = fn() -> Unit {
      if first {
        first = false
      } else {
        dl.text("·", x + 4.0, my, size=12.5, rgb=p.faint)
        let (sw, _h) = env.measure_text("·", 12.5, false)
        x = x + sw + 8.0
      }
    }
    // 到期日：只在"不是今天"时进元信息（今天的任务不写日期；网页口径）。
    // 逾期的用红、其余用弱色，均不加粗（网页 fw=400）。
    match t.due {
      Some(d) =>
        if day_diff(d) != 0 {
          let s = due_text(d)
          // T419：网页 `.tabular-nums` 把日期数字做成等宽（每个数字与 "0" 同宽，
          // 0.63em vs Inter 比例 "1" 的 0.41em）——比例 "1" 每字窄 6 设备，
          // 把整行元信息推左 13-20。tabular=true 让日期数字同宽，推进对齐参考。
          dl.text(s, x, my, size=12.5, rgb=due_tone(d, p), tabular=true)
          // T419：日期画成 tabular（数字同宽），推进也按 tabular 量——否则按
          // 比例量会少算 ~11 设备，把后面的 "·"/项目点/标签推左重叠。
          let (dw, _h) = env.measure_text_tabular(s, 12.5, false)
          x = x + dw
          first = false
        }
      None => ()
    }
    match project_of(t.project) {
      Some(pr) => {
        sep()
        dot(dl, x + 4.0, my + 8.0, 4.0, pr.color)
        let nm = pr.name
        dl.text(nm, x + 13.0, my, size=12.5, rgb=p.muted)
        let (dw, _h) = env.measure_text(nm, 12.5, false)
        x = x + 13.0 + dw
      }
      None => ()
    }
    // 标签：chips 之间只有间隙、不画 "·"（网页的 label pill 自带边距）。
    for lk in t.labels {
      match label_of(lk) {
        Some(l) => {
          let nm = l.name
          let (lw, _lh) = env.measure_text(nm, 12.5, false)
          let cw = lw + 12.0
          if first {
            first = false
          } else {
            x = x + 4.0
          }
          // T412：chip 浅底/文字用参考实测成品色（简单 RGB mix 推不出参考的
          // OKLab color-mix 结果）。
          // T414：chip 参考量得 22 CSS 高（y1234..1277 = 44 设备），不是 18。
          // 向上长 4（底不变），文字基线跟着上移 2 保持居中。
          dl.fill_rect(x, my - 5.0, cw, 22.0, radius=4.0, rgb=l.soft)
          dl.text(nm, x + 6.0, my - 1.5, size=12.5, rgb=l.text)
          x = x + cw + 4.0
        }
        None => ()
      }
    }
    if t.estimate > 0 {
      let s = estimate_text(t.estimate)
      sep()
      dl.text(s, x, my, size=12.5, rgb=p.muted)
      let (dw, _h) = env.measure_text(s, 12.5, false)
      x = x + dw
    }
    // 指派人：网页画一个 16px 头像 + 名字（"你" 或人名）。
    match t.assignee {
      Some(a) => {
        sep()
        glyph(dl, "person", x, my - 1.0, 16.0, p.muted)
        let nm = if a == "me" { "你" } else { a }
        dl.text(nm, x + 18.0, my, size=12.5, rgb=p.muted)
        let (dw, _h) = env.measure_text(nm, 12.5, false)
        x = x + 18.0 + dw
      }
      None => ()
    }
    if t.via_api {
      sep()
      let s = "<> 通过 API 添加 · 2 天前"
      dl.text(s, x, my, size=12.5, rgb=p.faint)
    }
  })
}

///|
/// 行内时间列：固定 55px、12.5 号。
fn[B : @moonui.Backend] time_face(
  b : B,
  at : String?,
  tone : Int32,
) -> @moonui.Widget[B] raise @moonui.UiError {
  face(b, 55.0, 20.0, fn(dl, env) {
    match at {
      Some(s) => {
        let (_tw, th) = env.measure_text(s, 12.5, false)
        // 网页把时刻靠左排在环右侧（不右对齐），时刻列固定 55 宽给标题让位。
        // T412：参考量得时刻墨起 x700、勾选环右缘 681.5 + 列间距 12 = 693.5，
        // 时刻字还再往里 6.5 设备行——原先从列首画，靠左 2.5 CSS。
        dl.text(s, 2.5, (20.0 - th) / 2.0, size=12.5, rgb=tone)
      }
      None => ()
    }
  })
}

///|
/// 悬停才出现的右侧操作簇：白底 + 1px 边 + 圆角 7，四枚 32×32 幽灵图标钮。
fn[B : @moonui.Backend] action_cluster(
  b : B,
  p : Palette,
  on_edit : () -> Unit raise @moonui.UiError,
  on_schedule : () -> Unit raise @moonui.UiError,
  on_prio : () -> Unit raise @moonui.UiError,
  on_more : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let mk = fn(
    name : String,
    f : () -> Unit raise @moonui.UiError,
  ) -> @moonui.Widget[B] raise @moonui.UiError {
    let f2 = fn() raise @moonui.UiError { f() }
    ico_click(b, name, 32.0, 8.0, 8.0, 16.0, p.muted, f2)
  }
  let r = @moonui.Widget::row(b, 0.0, [
    mk("pencil", on_edit),
    mk("calendar_small", on_schedule),
    mk("flag", on_prio),
    mk("dots", on_more),
  ])
  boxrow(b, 130.0, 34.0, p.surface, 7.0, p.border, r)
}

///|
/// 一条任务行：60 高、圆角 7、内缩 8。
///
/// 悬停时整行亮起 `hover` 底、勾选环换成浅绿底、右侧浮出操作簇（网页用
/// `opacity` 过渡，这里直接切显隐——静态态与网页一致）。
///
/// 行内可变的两处都走信号：`hot_sig` 是悬停档（`MouseEnter/Leave` 翻），
/// `task_sig` 是这条任务本身（勾选切换时由 `todo_app` 更新）。勾选环的自绘面
/// 每帧读这两个信号，`repaint` 只重画这一小面，行不必重建。
pub fn[B : @moonui.Backend] task_row(
  b : B,
  p : Palette,
  t : Task,
  w : Double,
  read : (Int32) -> Task,
  on_toggle : (Int32) -> Unit raise @moonui.UiError,
  on_prio : (Int32) -> Unit raise @moonui.UiError,
  on_open : (Int32) -> Unit raise @moonui.UiError,
  on_schedule : (Int32) -> Unit raise @moonui.UiError,
  on_more : (Int32) -> Unit raise @moonui.UiError,
  sel : Int32,
  density : String,
  on_grip : (Int32) -> Unit,
  on_drop : (Int32, Int32) -> Unit raise @moonui.UiError,
) -> (@moonui.Widget[B], @moonui.Widget[B], @moonui.Widget[B]) raise @moonui.UiError {
  let id = t.id
  // T423：卡片头「显示」的紧凑/宽松——行高随 `density` 变（标准档保持 60 + 现有
  // 内衬，默认像素不变）。compact=48、spacious=72；内容 44 高，非标准档上下对称
  // 居中，标准档沿用 T417 的 9/7 顶偏。
  let row_h = match density {
    "compact" => 48.0
    "spacious" => 72.0
    _ => 60.0
  }
  let pad_top = if density == "standard" { 9.0 } else { (row_h - 44.0) / 2.0 }
  let pad_bottom = if density == "standard" {
    7.0
  } else {
    (row_h - 44.0) / 2.0
  }
  let tone = match t.due {
    Some(d) => due_tone(d, p)
    None => p.muted
  }
  let task_sig = @moonui.Signal(t)
  let hot_sig = @moonui.Signal(false)
  let tk_of = fn() -> Task { task_sig.get() catch { _ => read(id) } }
  let hot_of = fn() -> Bool { hot_sig.peek() }
  // 勾选环：面里读 `tk_of()` / `hot_of()` 的最新状态
  let r = face(b, 20.0, 20.0, fn(dl, _env) {
    let tk = tk_of()
    ring(dl, p, tk.priority, tk.done, hot_of(), 0.0, 0.0, 20.0)
  })
  let _ = r.on_click(fn() raise @moonui.UiError { on_toggle(id) })
  let time = time_face(b, t.at, tone)
  let body = body_face(b, p, w - 154.0, tk_of)
  // T423：网页上任务**标题**（body）本身可点——点它把这一条记为「当前点开的」
  // （行高亮 + 侧栏计数跟着走），与参考站标题钮 `expanded=false` 的选中态同一条账。
  // 原先 body 是死的（点了没反应）。
  let _ = body.on_click(fn() raise @moonui.UiError { on_open(id) })
  // 悬停才出现的右侧操作簇。T414：四枚钮全接上了——编辑（铅笔）原先是
  // `raise Unsupported`（点上去直接报错），排期（日历）同理。
  // T423：「更多操作」（dots）不再是直接删——它弹真菜单（完成/编辑/移至废纸篓…），
  // 见 `TodoApp::task_menu`。
  let cluster = action_cluster(
    b,
    p,
    fn() raise @moonui.UiError { on_open(id) },
    fn() raise @moonui.UiError { on_schedule(id) },
    fn() raise @moonui.UiError { on_prio(id) },
    fn() raise @moonui.UiError { on_more(id) },
  )
  let gripw = grip(b, p)
  let _ = gripw.set_visible(false)
  // T423：握把按下 = 发起拖放会话（载荷 = 任务 id）。`begin_drag` 要在派发途中
  // 调（锚点账），`on_bubble(MouseDown)` 正是派发途中的冒泡口。
  let _ = gripw.on_bubble(
    fn(ev) {
      match ev {
        @moonui.MouseDown(_, _, _, _) => true
        _ => false
      }
    },
    // `begin_drag` 不抛（返回 Bool），这里不必声明 raise——冒泡口是 raising 型，
    // 非 raising 闭包按子型收。
    fn(_) { on_grip(id) },
  )
  let content = @moonui.Widget::row(b, 6.0, [
    gripw,
    r,
    time,
    body,
    gap(b),
    cluster,
  ]).cross_align(@moonui.CrossAlign::Start)
  let _ = cluster.set_visible(false)
  let sized_content = @moonui.Widget::sized(
    b,
    Some(w - 19.0),
    Some(44.0),
    content,
  )
  // T412：左内缩 11（原先 8）——参考量得勾选环中心 x661.5、标题墨起 x821，
  // 本端原本整行靠左 3 CSS。
  let pad = @moonui.Widget::padding(
    b,
    // T417：内容整体下移 1（top 8→9、bottom 8→7，行高仍 60）——参考行标题
    // 墨顶比本端低 2 设备（title -2、circle -3），顶内衬加 1 对齐。
    // T423：非标准档上下对称居中（`pad_top`/`pad_bottom` 按 `row_h` 反解）。
    @moonui.EdgeInsets::{
      top: pad_top,
      end: 8.0,
      bottom: pad_bottom,
      start: 11.0,
    },
    sized_content,
  )
  // T414：点开的这一条（铅笔）用选中色调铺底——网页那档点开有可见的选中态。
  let row = padrow(
    b,
    w,
    row_h,
    if id == sel {
      p.selected
    } else {
      p.surface
    },
    7.0,
    pad,
    hover=Some(0xFAFAFA),
  )
  // 悬停进出：翻面与网页的 `group-hover` 同一条账（握把 + 动作簇一起进出）
  let _ = row.on_bubble(
    fn(ev) {
      match ev {
        @moonui.MouseEnter(_) => true
        @moonui.MouseLeave(_) => true
        _ => false
      }
    },
    fn(ev) raise @moonui.UiError {
      match ev {
        @moonui.MouseEnter(_) => {
          hot_sig.set(true)
          cluster.set_visible(true)
          gripw.set_visible(true)
          r.repaint()
        }
        @moonui.MouseLeave(_) => {
          hot_sig.set(false)
          cluster.set_visible(false)
          gripw.set_visible(false)
          r.repaint()
        }
        _ => ()
      }
    },
  )
  // T423：落在这行（或其任一子件上，冒泡收齐）＝ 把拖着的任务移到这行前。
  // 载荷是 `begin_drag` 声明的任务 id 字符串。
  let _ = row.on_bubble(
    fn(ev) {
      match ev {
        @moonui.DragDrop(_, _, _) => true
        _ => false
      }
    },
    fn(ev) raise @moonui.UiError {
      match ev {
        @moonui.DragDrop(_, _, payload) => on_drop(parse_drag_id(payload), id)
        _ => ()
      }
    },
  )
  (row, r, cluster)
}

///|
/// T423：拖放载荷（任务 id 字符串）回读成 Int32；不认非数字（载荷是自造的，
/// 但别让坏载荷把账写歪）。
fn parse_drag_id(s : String) -> Int32 {
  let t = s.trim()
  if t.length() == 0 {
    return -1
  }
  let cs = t.to_array()
  let mut acc : Int32 = 0
  for i in 0..<cs.length() {
    let c = cs[i].to_int()
    if c < 48 || c > 57 {
      return -1
    }
    acc = acc * 10 + (c - 48)
  }
  acc.to_int()
}

///|
/// 拖拽握把（16×44 面，六个点画在上半段）。
fn[B : @moonui.Backend] grip(
  b : B,
  p : Palette,
) -> @moonui.Widget[B] raise @moonui.UiError {
  face(b, 16.0, 44.0, fn(dl, _env) { grip_glyph(dl, 0.0, 1.0, p.faint) })
}

///|
/// 一栏：分组头（可无）+ 若干行。
pub fn[B : @moonui.Backend] section_view(
  b : B,
  p : Palette,
  s : Section,
  w : Double,
  read : (Int32) -> Task,
  on_toggle : (Int32) -> Unit raise @moonui.UiError,
  on_prio : (Int32) -> Unit raise @moonui.UiError,
  on_fold : (String) -> Unit raise @moonui.UiError,
  on_move_all : (String) -> Unit raise @moonui.UiError,
  on_reschedule : (String) -> Unit raise @moonui.UiError,
  on_open : (Int32) -> Unit raise @moonui.UiError,
  on_schedule : (Int32) -> Unit raise @moonui.UiError,
  on_more : (Int32) -> Unit raise @moonui.UiError,
  sel : Int32,
  density : String,
  on_grip : (Int32) -> Unit,
  on_drop : (Int32, Int32) -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let kids : Array[@moonui.Widget[B]] = []
  if s.title.length() > 0 {
    // T414：分组头那三处（chevron / 全部移至今天 / 重新安排…）都能点了。
    kids.push(group_head(b, p, s, w, on_fold, on_move_all, on_reschedule))
  }
  // T417：浏览器亚像素把每组列表前 ~3 行排紧（参考行距 119/120/124…），本端
  // 均匀 124 使第 3 行起整体 +6 设备。把前 3 行放 gap=0 子列（行距 120）、
  // 其余 gap=2（行距 124），与参考 119/120/124 对齐。网页子像素是渲染器行为，
  // 本端无法逐行复刻，这里按实测补前 3 行（2026-11-28 对参考图量得）。
  if !s.folded {
    let tight : Array[@moonui.Widget[B]] = []
    let rest : Array[@moonui.Widget[B]] = []
    for i, t in s.tasks {
      let (row, _r, _body) = task_row(
        b, p, t, w, read, on_toggle, on_prio, on_open, on_schedule, on_more, sel,
        density, on_grip, on_drop,
      )
      if i < 3 {
        tight.push(row)
      } else {
        rest.push(row)
      }
    }
    if tight.length() > 1 {
      kids.push(@moonui.Widget::column(b, 0.0, tight))
    } else if tight.length() == 1 {
      kids.push(tight[0])
    }
    if rest.length() > 0 {
      kids.push(@moonui.Widget::column(b, 2.0, rest))
    }
  }
  @moonui.Widget::column(b, 2.0, kids)
}

///|
/// T423：卡片底「每日收尾」按钮（参考站 a11y 树里有，`list.evening`/`go.dailyNote`
/// 动作键）。参考把它放在滚动内容的折下面（静态参考图量不到），这里同样挂在列表
/// 末尾、随内容滚——默认视口不画（像素不变），滚下去才见、可点。
pub fn[B : @moonui.Backend] daily_wrap(
  b : B,
  p : Palette,
  w : Double,
  on_click : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let l = @moonui.Widget::label(b, "每日收尾")
    .foreground(cx(p.muted))
    .font_size(12.5)
    .font_weight(@moonui.FontWeight::Medium)
  let ico_w = ico(b, "alarm", 16.0, 0.0, 0.0, 16.0, p.muted)
  let r = @moonui.Widget::row(b, 6.0, [ico_w, l]).cross_align(
    @moonui.CrossAlign::Center,
  )
  let body = @moonui.Widget::row(b, 0.0, [gap(b), r, gap(b)]).cross_align(
    @moonui.CrossAlign::Center,
  )
  let inner = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::symmetric(0.0, 10.0),
    body,
  )
  let btn = slab(b, w, 40.0, p.sunken, 8.0, inner)
  let _ = btn.set_hover_style(Some(@moonui.style(background=Some(cx(p.hover)))))
  let _ = btn.on_click(fn() raise @moonui.UiError { on_click() })
  btn
}

///|
/// 提醒 Toast：右下角 352×104 白卡 + warning 色 1px 边。
///
/// 为什么整卡自绘（不用 `boxrow` 装内容列）：`boxrow` 的 `sized(352,104)` 里装
/// 一列无弹性内容（标题 + 按钮）时，面板内容会被量成"自然尺寸"、从盒子左上角
/// 起摆，而盒子本身在弹性定位里拿到的是整块帧——两者错位，内容溢出盒子。
/// 卡片的 `boxrow` 之所以能装满是因为它体内有一块弹性 `Scroll` 撑开。提醒条
/// 没有可弹性填充的块，干脆整卡画死：背景 + 边框 + 铃铛 + 两行字 + 四枚钮，
/// 几何全部按网页实测（见 `docs` 里 OpenTodo 复刻口径的 toast 行）。
pub fn[B : @moonui.Backend] toast(
  b : B,
  p : Palette,
  on_snooze : (Int32) -> Unit raise @moonui.UiError,
  on_dismiss : () -> Unit raise @moonui.UiError,
) -> @moonui.Widget[B] raise @moonui.UiError {
  let w = 352.0
  let h = 104.0
  // 按钮几何（网页 2x 实测）：顶 y=59、高 31.5；边框起 17/109/164.5，忽略钮 298。
  let btn = fn(
    dl : @moonui.DrawList,
    env : @moonui.PaintEnv,
    x : Double,
    bw : Double,
    label : String,
    fill : Int32,
    fg : Int32,
    edge : Int32?,
  ) {
    dl.fill_rect(x, 59.0, bw, 31.5, radius=7.0, rgb=fill)
    match edge {
      Some(e) => dl.stroke_rect(x, 59.0, bw, 31.5, radius=7.0, rgb=e, width=1.0)
      None => ()
    }
    let (tw, _th) = env.measure_text(label, 13.0, false)
    dl.text(
      label,
      x + (bw - tw) / 2.0,
      59.0 + (31.5 - 13.0) / 2.0 - 1.0,
      size=13.0,
      rgb=fg,
    )
  }
  // T414：四枚钮的命中层。整卡自绘、钮画在面上拿不到各自的命中，所以在面上叠一层
  // 透明的"命中面"，每枚钮一块、按钮的实测几何用 padding 摆到同一处。不叠的话
  // 点哪一枚都落到整卡那一档，分不清是哪枚。
  let hit = fn(
    x : Double,
    bw : Double,
    f : () -> Unit raise @moonui.UiError,
  ) -> @moonui.Widget[B] raise @moonui.UiError {
    let hf = face(b, bw, 31.5, fn(_dl, _env) {  })
    let _ = hf.on_click(fn() raise @moonui.UiError { f() })
    @moonui.Widget::padding(
      b,
      @moonui.EdgeInsets::{ top: 59.0, end: 0.0, bottom: 0.0, start: x, },
      hf,
    )
  }
  let hits = @moonui.Widget::stack(b, [
    hit(17.0, 79.5, fn() raise @moonui.UiError { on_snooze(0) }),
    hit(109.0, 43.0, fn() raise @moonui.UiError { on_snooze(1) }),
    hit(164.5, 73.5, fn() raise @moonui.UiError { on_snooze(2) }),
    hit(298.0, 40.5, fn() raise @moonui.UiError { on_dismiss() }),
  ])
  let t = face(b, w, h, fn(dl, env) {
    // 白底 + warning 边框
    dl.fill_rect(0.0, 0.0, w, h, radius=7.0, rgb=p.surface)
    outline(dl, env, 7.0, p.warning)
    // 铃铛（左内缩 13.5，垂直居中于标题块）
    glyph(dl, "alarm", 13.5, 16.5, 15.0, p.muted)
    // 标题 + 副标题
    dl.text(
      "Get three quotes for the kitchen",
      38.0,
      15.5,
      size=13.0,
      bold=true,
      rgb=p.strong,
    )
    dl.text("提醒 · 11月26日, 9:30", 38.0, 34.5, size=12.5, rgb=p.muted)
    // 按钮行
    btn(
      dl,
      env,
      17.0,
      79.5,
      "延后 10 分钟",
      p.surface,
      p.strong,
      Some(p.border),
    )
    btn(dl, env, 109.0, 43.0, "1 小时", p.surface, p.strong, Some(p.border))
    btn(
      dl,
      env,
      164.5,
      73.5,
      "明天 09:00",
      p.surface,
      p.strong,
      Some(p.border),
    )
    btn(dl, env, 298.0, 40.5, "忽略", p.accent, 0xFFFFFF, None)
  })
  // 四枚钮各自一档（延后 10 分钟 / 1 小时 / 明天 09:00 / 忽略）；命中层在面上方。
  @moonui.Widget::stack(b, [t, hits])
}
