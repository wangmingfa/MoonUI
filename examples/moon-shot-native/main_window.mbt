///|
/// 主设置页（`T469` → `T470` 两窗）：启动先给一页"应用首页"，所有设置项在
/// 这里；截图是**另一只**整屏无边框窗（`win_shot`），进截图层只切显隐，主设置
/// 窗不藏——它本来就是桌面的一部分，抓屏也只排除覆盖窗。
///
/// 这一页要的账很具体：
/// ①启动就能看到设置（不是空白覆盖层）；
/// ②点「开始截图」或托盘「截取」才进截图层；
/// ③关掉这一页只是收进托盘（`CloseAction::Hide`），真退出只有托盘「退出」
///   ——所以这一页**不放**退出按钮；Dock 图标跟着主窗口走：这一页可见就亮，
///   收进托盘就摘，被托盘「设置」叫回来再补上（`T469` 补修⑨）；
/// ④布局与命中用**同一份坐标**（同 `toolbar_layout` / `settings_layout` 的
///   纪律），纯函数，判据在 `main_window_wbtest.mbt`。

///|
/// 当前页。`MainPage` = 主设置窗（普通窗、常驻、可见时 Dock 图标在；
/// 收进托盘后摘掉，见 `T469` 补修⑨），`ShotPage` = 整屏截图覆盖窗（无边框置顶，
/// 只在截图层显示）。
#derive(Debug, Eq)
pub(all) enum UiMode {
  MainPage
  ShotPage
}

///|
pub fn UiMode::name(self : UiMode) -> String {
  match self {
    MainPage => "main"
    ShotPage => "capture"
  }
}

///|
/// 主设置页上点到了什么。`Row(i)` 是设置行（0 保存目录 / 1 默认颜色 /
/// 2 默认线宽 / 3 主题 / 4 录制格式 / 5 全局截屏快捷键 / 6 截图包含鼠标 /
/// 7 录屏包含鼠标），`StartShot` 是开始截图；`Miss` = 空白处。
#derive(Debug, Eq)
pub(all) enum MainHit {
  Row(Int32)
  /// 录制格式分段开关（`T464`）：0 = MP4，1 = GIF。
  Format(Int32)
  StartShot
  Miss
}

///|
/// 主设置页的几何：8 行设置 + 「开始截图」。标题与脚注只给绘制用（不参与
/// 命中）。
pub(all) struct MainLayout {
  rows : Array[(Double, Double, Double, Double)]
  /// 录制格式开关的轨道与两格（左 MP4 / 右 GIF），画与判共用。
  format_track : (Double, Double, Double, Double)
  formats : Array[(Double, Double, Double, Double)]
  start : (Double, Double, Double, Double)
  title_x : Double
  title_y : Double
  hint_y : Double
}

///|
/// 内容总高（`T491` 主页面可滚动）：标题区 96 + 卡片 + 脚注区。
/// 窗口比它矮的部分就是可滚动的行程。
fn main_content_height() -> Double {
  let row_h = 44.0
  let block_h = row_h * 8.0 + 18.0 + 46.0
  96.0 + block_h + 44.0
}

///|
/// 主页面的最大滚动行程（`T491`）：0 = 一屏放得下，不滚。
pub fn main_window_max_scroll(vh : Double) -> Double {
  maxf(0.0, main_content_height() - vh)
}

///|
/// 滚动条轨道几何（`T491`）：返回 `(轨道 y, 轨道高, 滑块高)`。不可滚时 `None`。
/// 画、抓、拖三处共用这一份，避免各算各的对不上。
pub fn main_scroll_metrics(vh : Double) -> (Double, Double, Double)? {
  let max_scroll = main_window_max_scroll(vh)
  if max_scroll <= 0.0 {
    return None
  }
  let track_y = 12.0
  let track_h = maxf(vh - 24.0, 1.0)
  let thumb_h = maxf(32.0, track_h * vh / (vh + max_scroll))
  Some((track_y, track_h, thumb_h))
}

///|
/// 滑块矩形 `(x, y, w, h)`；不可滚时 `None`。滑块的 y 由滚动位置按比例算。
pub fn main_scroll_thumb(
  vw : Double,
  vh : Double,
  scroll_y : Double,
) -> (Double, Double, Double, Double)? {
  match main_scroll_metrics(vh) {
    None => None
    Some((track_y, track_h, thumb_h)) => {
      let max_scroll = main_window_max_scroll(vh)
      let ratio = clampf(scroll_y, 0.0, max_scroll) / max_scroll
      Some((vw - 10.0, track_y + (track_h - thumb_h) * ratio, 4.0, thumb_h))
    }
  }
}

///|
/// 抓取区（`T491`）：右侧 16pt 整条都算滚动条——4pt 的细条太难点中。只有内容
/// 真的放不下时才吃这一条，否则右边缘照旧可以被下面的行命中。
pub fn main_scroll_hit(
  vw : Double,
  vh : Double,
  x : Double,
  y : Double,
) -> Bool {
  main_window_max_scroll(vh) > 0.0 && x >= vw - 16.0 && y >= 0.0 && y <= vh
}

///|
/// 按压 / 拖到某个 y 时该滚到哪（`T491`）：滑块中心跟着指针走，两端夹住。
pub fn main_scroll_from_y(vh : Double, y : Double) -> Double {
  match main_scroll_metrics(vh) {
    None => 0.0
    Some((track_y, track_h, thumb_h)) => {
      let span = track_h - thumb_h
      if span <= 0.0 {
        0.0
      } else {
        let ratio = clampf((y - track_y - thumb_h / 2.0) / span, 0.0, 1.0)
        ratio * main_window_max_scroll(vh)
      }
    }
  }
}

///|
/// 布局：一块卡片居中，行序（0 目录 / 1 颜色 / 2 线宽 / 3 主题 / 4 录制格式 /
/// 5 全局截屏快捷键 / 6 截图包含鼠标 / 7 录屏包含鼠标）。窗口可缩放，整块内容
/// 随高度居中，但顶部至少留 96pt 给标题。窗口矮到放不下时整块内容改为可滚动，
/// `scroll_y` 是已经滚过的距离（调用方夹在 `main_window_max_scroll` 内）。
pub fn main_window_layout(
  vw : Double,
  vh : Double,
  scroll_y~ : Double = 0.0,
) -> MainLayout {
  let card_w = clampf(vw - 64.0, 280.0, 440.0)
  let x0 = (vw - card_w) / 2.0
  let row_h = 44.0
  let row_n = 8.0
  let block_h = row_h * row_n + 18.0 + 46.0
  let max_scroll = main_window_max_scroll(vh)
  // 放得下就居中（忽略 scroll，窗口从小拖大时不留空白）；放不下就从标题区
  // 顶部起排、按 `scroll_y` 上移。上移量在这里夹一次，画与判共用同一份坐标。
  let top = if max_scroll > 0.0 {
    96.0 - clampf(scroll_y, 0.0, max_scroll)
  } else {
    maxf(96.0, (vh - block_h) / 2.0 + 24.0)
  }
  let rows : Array[(Double, Double, Double, Double)] = []
  let mut i = 0
  while i.to_double() < row_n {
    rows.push((x0, top + i.to_double() * row_h, card_w, row_h))
    i = i + 1
  }
  let by = top + row_h * row_n + 18.0
  let start = (x0, by, card_w, 46.0)
  // 录制格式左右分段开关：轨道 96×28 靠右，两格各 46×24，间距 2。
  let (rx, ry, rw, rh) = rows[4]
  let track_w = 96.0
  let cell_w = (track_w - 4.0) / 2.0
  let tx = rx + rw - 12.0 - track_w
  let ty = ry + (rh - 28.0) / 2.0
  let formats : Array[(Double, Double, Double, Double)] = [
    (tx + 2.0, ty + 2.0, cell_w, 24.0),
    (tx + 2.0 + cell_w, ty + 2.0, cell_w, 24.0),
  ]
  MainLayout::{
    rows,
    format_track: (tx, ty, track_w, 28.0),
    formats,
    start,
    title_x: x0,
    title_y: top - 56.0,
    hint_y: by + 46.0 + 28.0,
  }
}

///|
fn main_inside(
  c : (Double, Double, Double, Double),
  x : Double,
  y : Double,
) -> Bool {
  let (cx, cy, cw, ch) = c
  x >= cx && x < cx + cw && y >= cy && y < cy + ch
}

///|
/// 命中：按钮优先于行（它们不重叠，但顺序写死更不容易被后改的布局咬到）。
pub fn main_window_hit(
  vw : Double,
  vh : Double,
  x : Double,
  y : Double,
  scroll_y~ : Double = 0.0,
) -> MainHit {
  let l = main_window_layout(vw, vh, scroll_y~)
  if main_inside(l.start, x, y) {
    return StartShot
  }
  let mut k = 0
  while k < l.formats.length() {
    if main_inside(l.formats[k], x, y) {
      return Format(k)
    }
    k = k + 1
  }
  let mut i = 0
  while i < l.rows.length() {
    if main_inside(l.rows[i], x, y) {
      return Row(i)
    }
    i = i + 1
  }
  Miss
}

///|
/// 启动页判定（`T469`）：默认主设置页；取证 / 脚本链（`probe`）直接进截图层，
/// 否则那些无人值守的探针全得先"点一下开始截图"。`MOON_SHOT_START=capture|
/// main` 显式覆盖两边。
pub fn start_mode(probe : Bool, explicit : String?) -> UiMode {
  match explicit {
    Some(v) =>
      if v == "main" {
        MainPage
      } else if v == "capture" {
        ShotPage
      } else if probe {
        ShotPage
      } else {
        MainPage
      }
    None => if probe { ShotPage } else { MainPage }
  }
}

///|
/// 目录回显：左侧超宽时留尾部（`…/last/seg`）——用户认的是末尾那两级，截头
/// 比截尾有用。
fn main_elide_left(
  env : @moonui.PaintEnv,
  text : String,
  size : Double,
  maxw : Double,
) -> String {
  let (tw, _) = env.measure_text(text, size, false)
  if tw <= maxw || text.length() <= 3 {
    return text
  }
  let mut cut = text.length() - 3
  while cut < text.length() {
    let out = "…" + text[cut:].to_owned()
    let (w, _) = env.measure_text(out, size, false)
    if w <= maxw {
      return out
    }
    cut = cut + 1
  }
  text
}

///|
/// 主设置页绘制。值那一列与截图页的设置面板同一套口径（颜色块 / 线宽条 /
/// 主题名），所以两页看到的当前值不会打架。
pub fn draw_main_window(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  theme : Theme,
  save_dir_text : String,
  color_idx : Int32,
  width_idx : Int32,
  rec_format : String,
  hotkey_text : String,
  shot_cursor : Bool,
  rec_cursor : Bool,
  scroll_y : Double,
  status : String,
) -> Unit {
  let w = env.size.width
  let h = env.size.height
  let ui = chrome(theme)
  let l = main_window_layout(w, h, scroll_y~)
  dl.fill_rect(0.0, 0.0, w, h, rgb=ui.bar_bg, alpha=255)
  dl.text(
    "Moon Shot",
    l.title_x,
    l.title_y,
    size=22.0,
    bold=true,
    rgb=ui.bar_text,
  )
  dl.text(
    "截图 · 标注 · 贴图 —— 设置",
    l.title_x,
    l.title_y + 32.0,
    size=12.0,
    rgb=ui.dim_text,
  )
  let labels : Array[String] = [
    "保存目录", "默认颜色", "默认线宽", "主题", "录制格式", "全局截屏快捷键",
    "截图包含鼠标", "录屏包含鼠标",
  ]
  let (cx0, cy0, cw0, _) = l.rows[0]
  let (_, cy1, _, ch1) = l.rows[l.rows.length() - 1]
  dl.fill_rect(
    cx0 - 10.0,
    cy0 - 8.0,
    cw0 + 20.0,
    cy1 + ch1 - cy0 + 16.0,
    radius=12.0,
    rgb=ui.panel_bg,
    alpha=252,
  )
  dl.stroke_rect(
    cx0 - 10.0,
    cy0 - 8.0,
    cw0 + 20.0,
    cy1 + ch1 - cy0 + 16.0,
    radius=12.0,
    width=1.0,
    rgb=ui.panel_row,
  )
  let mut i = 0
  while i < l.rows.length() {
    let (cx, cy, cw, ch) = l.rows[i]
    if i > 0 {
      dl.fill_rect(cx, cy - 1.0, cw, 1.0, rgb=ui.panel_row)
    }
    dl.text(
      labels[i],
      cx + 12.0,
      cy + ch / 2.0 - 8.0,
      size=13.0,
      rgb=ui.bar_text,
    )
    if i == 0 {
      let shown = main_elide_left(env, save_dir_text, 11.0, cw - 120.0)
      let (tw, _) = env.measure_text(shown, 11.0, false)
      dl.text(
        shown,
        cx + cw - 12.0 - tw,
        cy + ch / 2.0 - 7.0,
        size=11.0,
        rgb=ui.dim_text,
      )
    } else if i == 1 {
      let rgb = style_colors()[clamp_i32(
          color_idx,
          0,
          style_colors().length() - 1,
        )]
      dl.fill_rect(
        cx + cw - 38.0,
        cy + ch / 2.0 - 10.0,
        26.0,
        20.0,
        radius=4.0,
        rgb~,
      )
    } else if i == 2 {
      let wd = style_widths()[clamp_i32(
          width_idx,
          0,
          style_widths().length() - 1,
        )]
      let bar = minf(wd, 12.0)
      dl.fill_rect(
        cx + cw - 38.0,
        cy + ch / 2.0 - bar / 2.0,
        26.0,
        bar,
        radius=minf(2.0, bar / 2.0),
        rgb=ui.bar_text,
      )
    } else if i == 3 {
      let name = theme.name()
      let (tw, _) = env.measure_text(name, 12.0, true)
      dl.text(
        name,
        cx + cw - 12.0 - tw,
        cy + ch / 2.0 - 8.0,
        size=12.0,
        bold=true,
        rgb=ui.dim_text,
      )
    } else if i == 4 {
      // 录制格式：左右分段开关（选中的一侧填强调色）。
      let (tx, ty, tw, th) = l.format_track
      dl.fill_rect(tx, ty, tw, th, radius=6.0, rgb=ui.bar_bg)
      dl.stroke_rect(tx, ty, tw, th, radius=6.0, width=1.0, rgb=ui.panel_row)
      let mut k = 0
      while k < l.formats.length() {
        let (sx2, sy2, sw2, sh2) = l.formats[k]
        let on = if k == 0 { rec_format != "gif" } else { rec_format == "gif" }
        if on {
          dl.fill_rect(sx2, sy2, sw2, sh2, radius=4.0, rgb=ui.accent)
        }
        let txt = if k == 0 { "MP4" } else { "GIF" }
        let (tw2, th2) = env.measure_text(txt, 11.0, true)
        dl.text(
          txt,
          sx2 + (sw2 - tw2) / 2.0,
          sy2 + (sh2 - th2) / 2.0,
          size=11.0,
          bold=true,
          rgb=if on { 0xFFFFFF } else { ui.dim_text },
        )
        k = k + 1
      }
    } else if i == 5 {
      // 全局截屏快捷键（`T486`）：右侧回显 chord；空 = 「未设置」，点了
      // 进捕获态（整行高亮，等一次按键）。
      let (tw2, th2) = env.measure_text(hotkey_text, 12.0, true)
      dl.text(
        hotkey_text,
        cx + cw - 12.0 - tw2,
        cy + ch / 2.0 - th2 / 2.0,
        size=12.0,
        bold=true,
        rgb=ui.dim_text,
      )
    } else {
      // 截图 / 录屏是否带鼠标指针（`T491`）：右侧画一枚 44×24 的开关轨道，
      // 开启填强调色、圆钮靠右。
      let on = if i == 6 { shot_cursor } else { rec_cursor }
      let track_w = 44.0
      let track_h = 24.0
      let tx = cx + cw - 12.0 - track_w
      let ty = cy + (ch - track_h) / 2.0
      dl.fill_rect(
        tx,
        ty,
        track_w,
        track_h,
        radius=track_h / 2.0,
        rgb=if on { ui.accent } else { ui.panel_row },
      )
      let knob = 20.0
      let kx = if on { tx + track_w - knob - 2.0 } else { tx + 2.0 }
      dl.fill_rect(kx, ty + 2.0, knob, knob, radius=knob / 2.0, rgb=0xFFFFFF)
    }
    i = i + 1
  }
  let (sx, sy, sw, sh) = l.start
  dl.fill_rect(sx, sy, sw, sh, radius=10.0, rgb=ui.accent)
  let start_label = "开始截图"
  let (slw, slh) = env.measure_text(start_label, 14.0, true)
  dl.text(
    start_label,
    sx + (sw - slw) / 2.0,
    sy + (sh - slh) / 2.0 + 1.0,
    size=14.0,
    bold=true,
    rgb=0xFFFFFF,
  )
  dl.text(
    "关闭本窗口后仍在托盘运行；完全退出请用托盘菜单「退出」",
    l.title_x,
    l.hint_y,
    size=11.0,
    rgb=ui.dim_text,
  )
  if status.length() > 0 {
    // 状态条（`T491`）：主页可滚动后，底部固定的一行会和滚上来的内容叠字；
    // 铺一层不透明底把它隔开，读起来仍是"底部状态栏"。
    dl.fill_rect(0.0, h - 30.0, w, 30.0, rgb=ui.bar_bg)
    dl.text(status, l.title_x, h - 24.0, size=11.0, rgb=ui.ok_text)
  }
  // 滚动条（`T491`）：窗口放不下整页时右侧画一条细轨与滑块；滑块可拖动，
  // 几何与 `main_scroll_thumb` 同一份，画到哪就能抓到哪。
  match main_scroll_metrics(h) {
    Some((track_y, track_h, _)) => {
      let track_x = w - 10.0
      dl.fill_rect(track_x, track_y, 4.0, track_h, radius=2.0, rgb=ui.panel_row)
      match main_scroll_thumb(w, h, scroll_y) {
        Some((_, thumb_y, _, thumb_h)) =>
          dl.fill_rect(
            track_x,
            thumb_y,
            4.0,
            thumb_h,
            radius=2.0,
            rgb=ui.dim_text,
          )
        None => ()
      }
    }
    None => ()
  }
}
