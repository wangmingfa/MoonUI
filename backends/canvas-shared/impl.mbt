///|
/// Backend 契约的自绘实现：窗口/系统服务整批转发给内嵌的原生后端，控件
/// 批走记账（backend.mbt / frame.mbt）。转发用 `@moonui.Backend::` 显式
/// 调（不靠方法提升），后端可换这一语义在类型上就成立。
pub impl @moonui.Backend for CanvasBackend with fn init(self) -> Unit raise @moonui.UiError {
  @moonui.Backend::init(self.inner)
}

///|
/// 图标解析（`T339`）：按名字的解析与自绘面无关，整批转发 inner 的口径。
pub impl @moonui.Backend for CanvasBackend with fn icon_resolved(
  self,
  name : String,
) -> Bool {
  @moonui.Backend::icon_resolved(self.inner, name)
}

///|
/// 本地日期（`T341`）：与自绘面无关，整批转发 inner 的口径。
pub impl @moonui.Backend for CanvasBackend with fn local_date(self) -> String? {
  @moonui.Backend::local_date(self.inner)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn terminate(self) {
  // 画布先于窗口销毁（挂窗账：present 贴的是 layer，不持有窗口，但
  // begin_frame 后的位图还在，先收干净）
  for w in self.windows {
    match w.canvas {
      Some(c) => @native-common.canvas_destroy(c) catch { _ => () }
      None => ()
    }
  }
  self.windows = []
  self.recs = []
  self.free = []
  self.press = None
  self.key_echo = []
  self.mouse_installed = false // C 闭包随 inner 的 terminate 松开
  @moonui.Backend::terminate(self.inner)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn poll_event(self) -> @moonui.Event? {
  // 键窗状态先同步再收脏帧（`T371`）：失键清焦点、成键落首焦点，画面同一帧
  // 跟上，焦点环不在失活/重新激活之间多留一帧
  self.sync_activation()
  // 输入法镜像（`T375`）：上一圈由代理（隐形 NSTextView）改出来的文本、光标、
  // 组合标记在这里变成 `Input`/`Ime*` 事件；先泵完再收脏帧，组合串同一圈上屏。
  self.ime_pump_all()
  // 光标闪烁（`T379`）：相位到点就标脏 + 补一条 Frame，画面与"应用还在跑"
  // 两件事一起落；必须在收脏帧之前，翻转的那一帧才画得出来。
  self.caret_tick()
  // 先收脏帧再泵：Core 的 step 每圈都来问，脏帧最多迟到一圈
  self.flush_dirty() catch {
    _ => ()
  }
  // 脏帧被节流顺延时，把等待上限收到"下一拍还剩多久"（见 forward_wait_cap）
  self.forward_wait_cap()
  match @moonui.Backend::poll_event(self.inner) {
    Some(ev) => {
      // 回声门（`T378`）：`key_echo` 里有相等的一条，说明这是**自己**改写并投回
      // 队列的键事件，原样交出去；再进一次翻译会让 Tab 一次走两步。
      if self.key_echo.length() > 0 && self.key_echo[0] == ev {
        let _ = self.key_echo.remove(0)
        return Some(ev)
      }
      // 键盘路由（`T369`）：inner 报来的键 target 只可能是窗口，按焦点账改写。
      // 没有焦点、也不是 Tab 时 `translate_key` 返回 false，原事件照旧放行。
      // 改写后的事件由 `translate_key` 投回同一条队列（`T378`），这里取队头的
      // 一条交出去——投递顺序就是派发顺序。
      match ev {
        @moonui.KeyDown(t, kp) =>
          match self.window_of_target(t) {
            Some(h) =>
              if self.translate_key(h, kp, true) {
                @moonui.Backend::poll_event(self.inner)
              } else {
                Some(ev)
              }
            None => Some(ev)
          }
        @moonui.KeyUp(t, kp) =>
          match self.window_of_target(t) {
            Some(h) =>
              if self.translate_key(h, kp, false) {
                @moonui.Backend::poll_event(self.inner)
              } else {
                Some(ev)
              }
            None => Some(ev)
          }
        _ => Some(ev)
      }
    }
    None => {
      // 内层回来 `None` 有两种情形：循环真的结束了，或者**等待上限到点**
      // （`wait_cap`，`T152`/`T378`）。后者是正常唤醒——节流顺延的脏帧正等
      // 这一拍上屏；把它当"循环结束"交给 Core，`App::step` 会直接收循环，
      // 真窗上就是"点一下/敲一个字，窗口自己没了"。这里先把欠着的脏帧落到
      // 像素上再重新等；只有内层确认退出（或确实无事可做）才如实报 `None`。
      self.caret_tick()
      if @moonui.Backend::quit_pending(self.inner) || !self.has_dirty() {
        None
      } else {
        self.flush_dirty() catch {
          _ => ()
        }
        self.forward_wait_cap()
        @moonui.Backend::poll_event(self.inner)
      }
    }
  }
}

///|
/// `T154`：自绘半自己不持有事件循环，退出标志全在内嵌的原生后端上，直接转发。
pub impl @moonui.Backend for CanvasBackend with fn quit_pending(self) -> Bool {
  @moonui.Backend::quit_pending(self.inner)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn request_redraw(self, h) -> Unit raise @moonui.UiError {
  match self.win_idx(h) {
    Some(i) => self.windows[i].dirty = true
    None => () // 控件句柄：整帧重画的口径里全窗已经标了
  }
}

///|
pub impl @moonui.Backend for CanvasBackend with fn create_window(
  self,
  title,
  size,
) -> @moonui.NativeHandle raise @moonui.UiError {
  let h = @moonui.Backend::create_window(self.inner, title, size)
  self.windows.push(CwWin::{
    handle: h,
    order: [],
    canvas: None,
    dirty: true,
    chain: [],
    focus: None,
    was_key: false,
    ime: false,
    ime_text: "",
    ime_marked: "",
    ime_target: None,
    ime_pre: "",
    ime_box: None,
  })
  // inner 的 create_window 首窗惰性装它自己的鼠标闭包，这里顶成自绘的
  // 翻译闭包（命中测试在记账侧，见 mouse.mbt）
  self.install_mouse()
  h
}

///|
/// `T359`：自绘后端没有独立的 owned 浮层窗通道，回退成普通窗——Core 的浮层
/// 逻辑（栈、点外部关闭、焦点转移）照跑，只是窗管语义由自绘后端自己的 z 序
/// 负责（它本就把每只窗的绘制顺序当 z 序）。
pub impl @moonui.Backend for CanvasBackend with fn create_popup_window(
  self,
  _owner,
  size,
) -> @moonui.NativeHandle raise @moonui.UiError {
  @moonui.Backend::create_window(self, "popup", size)
}

///|
/// `T359` ①：自绘后端的焦点写口。自绘面没有原生 first responder，本后端的
/// "焦点"就是每窗那份 `CwWin.focus` 账——Tab 环、文本光标、焦点环全读它，所以
/// 写这份账就是自绘侧的真接管。
///
/// **只写账、不补事件**：`App::set_focus` 已经派过 Blur/Focus 了，这里再走
/// `move_focus` 会让订阅者收两遍。真后端那边是同步 `last_focus` 去重，同一个
/// 道理，只是那边去重的是"轮询账"、这边是"事件账"。
///
/// 拒绝规则与 `focusable_of` 一字不差（记账还在、可聚焦、可见、启用）——这样
/// "给不可聚焦的记账设焦点"在三份后端上都回 `false`，判据能一视同仁。
pub impl @moonui.Backend for CanvasBackend with fn focus_widget(
  self,
  win,
  widget,
) -> Bool raise @moonui.UiError {
  match self.win_idx(win) {
    Some(wi) =>
      if self.focusable_of(widget) {
        self.windows[wi].focus = Some(widget)
        self.windows[wi].dirty = true
        true
      } else {
        false
      }
    None => raise @moonui.InvalidHandle
  }
}

///|
pub impl @moonui.Backend for CanvasBackend with fn destroy_window(self, h) -> Unit raise @moonui.UiError {
  let kept : Array[CwWin] = []
  for w in self.windows {
    if w.handle != h {
      kept.push(w)
    } else {
      match w.canvas {
        Some(c) => @native-common.canvas_destroy(c) catch { _ => () }
        None => ()
      }
    }
  }
  self.windows = kept
  @moonui.Backend::destroy_window(self.inner, h)
}

///|
/// —— 窗口属性与系统服务：整批转发 ——
pub impl @moonui.Backend for CanvasBackend with fn set_window_title(
  self,
  h,
  title,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_title(self.inner, h, title)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_size(
  self,
  h,
  size,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_size(self.inner, h, size)
  match self.win_idx(h) {
    Some(i) => self.windows[i].dirty = true
    None => ()
  }
}

///|
pub impl @moonui.Backend for CanvasBackend with fn show_window(self, h) -> Unit raise @moonui.UiError {
  @moonui.Backend::show_window(self.inner, h)
  match self.win_idx(h) {
    Some(i) => self.windows[i].dirty = true
    None => ()
  }
}

///|
/// 帧原子化（`T324`）转发给内层原生后端：canvas 那层没有自己的像素账，
/// 落笔与否由 `inner` 按平台决定（Win32 真收笔，mac 空实现）。
pub impl @moonui.Backend for CanvasBackend with fn present(self, h) -> Unit raise @moonui.UiError {
  @moonui.Backend::present(self.inner, h)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn hide_window(self, h) -> Unit raise @moonui.UiError {
  @moonui.Backend::hide_window(self.inner, h)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn window_scale(self, h) -> @moonui.Scale raise @moonui.UiError {
  @moonui.Backend::window_scale(self.inner, h)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn screen_size(self) -> @moonui.LogicalSize raise @moonui.UiError {
  @moonui.Backend::screen_size(self.inner)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn window_work_area(self, h) -> @moonui.LogicalRect raise @moonui.UiError {
  @moonui.Backend::window_work_area(self.inner, h)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn system_theme(self) -> @moonui.Theme raise @moonui.UiError {
  @moonui.Backend::system_theme(self.inner)
}

///|
/// 血统跟着内层原生后端走：画布后端也是 mac 上的进程，红绿灯一样存在。
pub impl @moonui.Backend for CanvasBackend with fn host_platform(self) -> @moonui.HostPlatform {
  @moonui.Backend::host_platform(self.inner)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn get_prefers_reduced_motion(
  self,
) -> Bool raise @moonui.UiError {
  @moonui.Backend::get_prefers_reduced_motion(self.inner)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn get_prefers_high_contrast(
  self,
) -> Bool raise @moonui.UiError {
  @moonui.Backend::get_prefers_high_contrast(self.inner)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn window_size(self, h) -> @moonui.LogicalSize raise @moonui.UiError {
  @moonui.Backend::window_size(self.inner, h)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_position(
  self,
  h,
  p,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_position(self.inner, h, p)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn window_position(self, h) -> @moonui.LogicalPoint raise @moonui.UiError {
  @moonui.Backend::window_position(self.inner, h)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_resizable(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_resizable(self.inner, h, v)
}

///|
/// 窗口最小尺寸原样交给原生窗口（canvas 后端自己不画窗口边框，钳位是系统的事）。
pub impl @moonui.Backend for CanvasBackend with fn set_window_min_size(
  self,
  h,
  size,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_min_size(self.inner, h, size)
}

///|
/// 实时重排开关原样交给原生窗口（拖拽钳位与回声都是系统窗口的事，canvas 只
/// 自绘内容）。
pub impl @moonui.Backend for CanvasBackend with fn set_window_live_redraw(
  self,
  h,
  on,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_live_redraw(self.inner, h, on)
}

///|
/// 实时直达通道转交内层（Resize 由内层的原生窗口产生，分流也在那条
/// `push_resize` 里）。
pub impl @moonui.Backend for CanvasBackend with fn set_live_dispatch(self, f) -> Unit {
  @moonui.Backend::set_live_dispatch(self.inner, f)
}

///|
/// `T152`：定时投递的等待上限转交内层——自绘壳的 `poll_event` 最后落进
/// `inner`，这条不转发等于定时账在 canvas 壳上失效。
///
/// 帧率节流（`T367`）之后这里只**记**上限，真正转发的值在
/// `poll_event` 的 `forward_wait_cap` 里与"下一拍还剩多久"取小——否则脏帧
/// 被顺延时，事件循环会一直睡到下一个原生事件，画面停在脏帧上。
pub impl @moonui.Backend for CanvasBackend with fn set_wait_cap(self, ms) -> Unit {
  self.app_wait_cap = ms
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_fullscreen(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_fullscreen(self.inner, h, v)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_titlebar_style(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_titlebar_style(self.inner, h, v)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_traffic_light_position(
  self,
  h,
  p,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_traffic_light_position(self.inner, h, p)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_drag_band(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_drag_band(self.inner, h, v)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_corner_radius(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_corner_radius(self.inner, h, v)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_minimized(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_minimized(self.inner, h, v)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_window_maximized(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_window_maximized(self.inner, h, v)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn window_state(self, h) -> @moonui.WindowState raise @moonui.UiError {
  @moonui.Backend::window_state(self.inner, h)
}

///|
/// 剪贴板（`T387` 文本编辑第二刀）：测试探针在时读写探针——无头环境没有
/// 真系统剪贴板，判据要验证 ⌘C/⌘V/⌘X 只能钉在本后端上；生产路径（`None`）
/// 走 inner 的原生剪贴板。
pub impl @moonui.Backend for CanvasBackend with fn clipboard_text(self) -> String? raise @moonui.UiError {
  match self.clip_probe {
    Some(s) => Some(s)
    None => @moonui.Backend::clipboard_text(self.inner)
  }
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_clipboard_text(
  self,
  text,
) -> Unit raise @moonui.UiError {
  if self.clip_probe is Some(_) {
    self.clip_probe = Some(text)
  } else {
    @moonui.Backend::set_clipboard_text(self.inner, text)
  }
}

///|
pub impl @moonui.Backend for CanvasBackend with fn show_message(
  self,
  title,
  text,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::show_message(self.inner, title, text)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn confirm(self, title, text) -> Bool raise @moonui.UiError {
  @moonui.Backend::confirm(self.inner, title, text)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn open_file(self, title) -> String? raise @moonui.UiError {
  @moonui.Backend::open_file(self.inner, title)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn save_file(self, title, name) -> String? raise @moonui.UiError {
  @moonui.Backend::save_file(self.inner, title, name)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn select_folder(self, title) -> String? raise @moonui.UiError {
  @moonui.Backend::select_folder(self.inner, title)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_menu_bar(self, menu) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_menu_bar(self.inner, menu)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_menu_item_checked(
  self,
  id,
  checked,
) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_menu_item_checked(self.inner, id, checked)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_app_icon(self, name) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_app_icon(self.inner, name)
}

///|
/// 应用显示名（`T205`）：转发给内层后端（原生半落 C 全局，mock 半记账）。
pub impl @moonui.Backend for CanvasBackend with fn set_app_name(self, name) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_app_name(self.inner, name)
}

///|
/// Dock / 任务栏图标（`T466`）：转发给内层后端（自绘半不另记账）。
pub impl @moonui.Backend for CanvasBackend with fn set_dock_visible(self, on) -> Unit raise @moonui.UiError {
  @moonui.Backend::set_dock_visible(self.inner, on)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn show_context_menu(self, menu) -> Unit raise @moonui.UiError {
  @moonui.Backend::show_context_menu(self.inner, menu)
}

///|
/// `T231`（2026-11-08）：平台能力从 `Backend` 拆成独立的
/// `@platform-services.PlatformServices` 之后，这 6 条改挂到新 trait，实现体逐字不变
/// （转发给内嵌的 `NativeBackend`）。
///
/// 为什么这里仍要实现：本后端要跑 `examples/lunamusic-canvas-native`
/// （`@lunamusic-shell.launch(app)` → `LunaMusicApp[B, A]`），而 lunamusic 需要
/// 托盘 / 媒体键 / Now Playing，泛型 B 统一约束 `PlatformServices`。**能力是否
/// 需要由应用决定，不是由后端决定**；`Backend` 的 87 个方法里已经不含这 6 条，
/// 纯 GUI 的第三后端可以完全不实现 `PlatformServices`——这是编译期事实，由
/// `detlint` 的 `backend-platform-capability` 基线 0 钉着。
pub impl @platform-services.PlatformServices for CanvasBackend with fn set_tray_icon(
  self,
  name,
) -> Unit raise @moonui.UiError {
  @platform-services.PlatformServices::set_tray_icon(self.inner, name)
}

///|
pub impl @platform-services.PlatformServices for CanvasBackend with fn set_tray_menu(
  self,
  menu,
) -> Unit raise @moonui.UiError {
  @platform-services.PlatformServices::set_tray_menu(self.inner, menu)
}

///|
pub impl @platform-services.PlatformServices for CanvasBackend with fn notify(
  self,
  title,
  body,
) -> Unit raise @moonui.UiError {
  @platform-services.PlatformServices::notify(self.inner, title, body)
}

///|
/// 媒体键/全局热键/正在播放（`T181`）：委托给内里的原生后端，同一套不 raise。
pub impl @platform-services.PlatformServices for CanvasBackend with fn on_media_key(
  self,
  cb : (Int32) -> Unit,
) -> Unit {
  @platform-services.PlatformServices::on_media_key(self.inner, cb)
}

///|
pub impl @platform-services.PlatformServices for CanvasBackend with fn set_global_hotkeys(
  self,
  cb : (Int32) -> Unit,
) -> Unit {
  @platform-services.PlatformServices::set_global_hotkeys(self.inner, cb)
}

///|
pub impl @platform-services.PlatformServices for CanvasBackend with fn set_now_playing(
  self,
  title : String,
  artist : String,
  elapsed_ms : Int64,
  duration_ms : Int64,
  playing : Bool,
) -> Unit {
  @platform-services.PlatformServices::set_now_playing(
    self.inner,
    title,
    artist,
    elapsed_ms,
    duration_ms,
    playing,
  )
}

///|
/// —— 控件批：记账 ——
pub impl @moonui.Backend for CanvasBackend with fn create_widget(
  self,
  kind,
  text,
) -> @moonui.NativeHandle raise @moonui.UiError {
  self.mark_dirty()
  self.alloc(kind, text)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn create_ranged_widget(
  self,
  kind,
  min,
  max,
) -> @moonui.NativeHandle raise @moonui.UiError {
  let h = self.alloc(kind, "")
  let rec = self.rec_of(h)
  rec.min = min
  rec.max = max
  self.mark_dirty()
  h
}

///|
pub impl @moonui.Backend for CanvasBackend with fn destroy_widget(self, h) -> Unit raise @moonui.UiError {
  let idx = self.idx_of(h)
  self.recs[idx] = None
  self.free.push(idx)
  let _ = self.table.unregister(h)
  // 焦点账跟着销毁走（`T369`）：正握着焦点的记账没了，键不能继续投给死句柄。
  for i = 0; i < self.windows.length(); i = i + 1 {
    if self.windows[i].focus == Some(h) {
      self.windows[i].focus = None
      self.post(@moonui.Blur(@moonui.EventTarget::of(h)))
    }
  }
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_text(
  self,
  h,
  text,
) -> Unit raise @moonui.UiError {
  let rec = self.rec_of(h)
  rec.text = text
  // 外部回写（应用的 `on_input → set_text` 回声）只夹光标，不重置到末尾——
  // 用户正在打字时光标要留在原处（`T374`）。
  let lim = rec.edit_limit()
  if rec.caret > lim {
    rec.caret = lim
  }
  // 输入法代理接管时把外部回写同步进代理（`T375`）：否则代理里仍是旧文本，
  // 下一圈会把用户刚敲的字当成新输入再镜像回来。组合中不碰——这时代理的文本
  // 归输入法，覆盖会打断候选。文本本来就一样也不动，避免重置选区。
  for wi = 0; wi < self.windows.length(); wi = wi + 1 {
    if self.windows[wi].ime &&
      self.focus_of(wi) == Some(h) &&
      self.windows[wi].ime_marked == "" &&
      self.windows[wi].ime_text != text {
      let ptr = @native-common.NativeBackend::window_ptr(
        self.inner,
        self.windows[wi].handle,
      )
      @native-common.canvas_ime_set_state(ptr, text, rec.caret)
      self.windows[wi].ime_text = text
      self.windows[wi].ime_pre = text
    }
  }
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn widget_text(self, h) -> String raise @moonui.UiError {
  self.rec_of(h).text
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_placeholder(
  self,
  h,
  text,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).placeholder = text
  self.mark_dirty()
}

///|
/// T413：占位文案的颜色。自绘后端还没有画占位字的实现，先认账不做事。
pub impl @moonui.Backend for CanvasBackend with fn set_widget_placeholder_color(
  _self,
  _h,
  _r,
  _g,
  _b,
  _a,
) -> Unit raise @moonui.UiError {

}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_checked(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).checked = v
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn widget_checked(self, h) -> Bool raise @moonui.UiError {
  self.rec_of(h).checked
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_insets(
  _self,
  _h,
  _insets,
) -> Unit raise @moonui.UiError {
  // 自绘控件没有原生的内容边距账；Core 的 padding 在布局侧已算进 bounds
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_frameless(
  _self,
  _h,
  _frameless,
) -> Unit raise @moonui.UiError {
  // 自绘后端的"边框"就是 Core 下发的样式，没有原生的那圈要摘
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_value(self, h, v) -> Unit raise @moonui.UiError {
  let rec = self.rec_of(h)
  rec.value = v
  // Spinbox 的文本是后端草稿（`T374`）：没在编辑时清掉，让显示回到"值即真相"；
  // 正在编辑时保留用户打的草稿，不因应用同步值而跳字。
  if rec.kind is @moonui.Spinbox {
    let mut focused = false
    for w in self.windows {
      if w.focus == Some(h) {
        focused = true
      }
    }
    if !focused {
      rec.text = ""
      rec.caret = 0
    }
  }
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn widget_value(self, h) -> Int32 raise @moonui.UiError {
  self.rec_of(h).value
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_range(
  self,
  h,
  min,
  max,
) -> Unit raise @moonui.UiError {
  let rec = self.rec_of(h)
  rec.min = min
  rec.max = max
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn append_widget_option(
  self,
  h,
  option,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).options.push(option)
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_selected(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).selected = v
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn widget_selected(self, h) -> Int32 raise @moonui.UiError {
  self.rec_of(h).selected
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_datetime(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).datetime = v
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn widget_datetime(self, h) -> String raise @moonui.UiError {
  self.rec_of(h).datetime
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_visible(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).visible = v
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn widget_visible(self, h) -> Bool raise @moonui.UiError {
  self.rec_of(h).visible
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_enabled(
  self,
  h,
  v,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).enabled = v
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn widget_enabled(self, h) -> Bool raise @moonui.UiError {
  self.rec_of(h).enabled
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_opacity(
  _self,
  _h,
  _v,
) -> Unit raise @moonui.UiError {
  // 透明度通道等画布 ABI 支持 alpha 混合的配方（第一刀不吃）
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_style(
  self,
  h,
  style,
) -> Unit raise @moonui.UiError {
  let rec = self.rec_of(h)
  match style.background {
    Some(c) => {
      rec.bg = Some(pack_color(c))
      // alpha 单独记（pack_color 丢 alpha 的旧账，T98② 毛玻璃起补上）
      rec.bg_alpha = Some(c.a)
    }
    None => ()
  }
  // 渐变底（§15）：整体覆盖（None 也要清掉旧渐变，重排时样式整份重推）
  rec.bg_gradient = style.background_gradient
  match style.foreground {
    Some(c) => rec.fg = Some(pack_color(c))
    None => ()
  }
  match style.radius {
    Some(v) => rec.radius = Some(v)
    None => ()
  }
  match style.backdrop_blur {
    Some(v) => rec.backdrop_blur = Some(v)
    None => ()
  }
  match style.font_size {
    Some(v) => rec.font_size = Some(v)
    None => ()
  }
  match style.font_weight {
    Some(w) => rec.bold = w == Bold
    None => ()
  }
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_icon(
  self,
  h,
  name,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).icon = name
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_theme_base(self, style) -> Unit raise @moonui.UiError {
  self.theme_base = style
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_accessibility(
  _self,
  _h,
  _a,
) -> Unit raise @moonui.UiError {
  // 自绘控件的无障碍账在分期③（画布层要先有语义树）
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_bounds(
  self,
  h,
  rect,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).bounds = rect
  self.mark_dirty()
}

///|
pub impl @moonui.Backend for CanvasBackend with fn widget_bounds(self, h) -> @moonui.LogicalRect raise @moonui.UiError {
  self.rec_of(h).bounds
}

///|
/// 自定义绘制面（`T101`）：清单记账、整窗标脏，重画时由 `frame.mbt` 的
/// Custom 分支重放。自绘后端不需要位图缓存——它本来每一帧就把整窗重画一遍，
/// 清单直接进帧就是最省的做法。
pub impl @moonui.Backend for CanvasBackend with fn draw_custom(
  self,
  h,
  dl : @moonui.DrawList,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).draw = Some(dl)
  self.mark_dirty()
}

///|
/// 文本度量（`T101` 的绘制回调要用）：与 `widget_intrinsic_size` 同一支
/// `moonui_canvas_measure_text`——度量与绘制共用一份字形账。
pub impl @moonui.Backend for CanvasBackend with fn measure_text(
  _self,
  text,
  size,
  bold,
) -> (Double, Double) raise @moonui.UiError {
  @native-common.canvas_measure_text(text, size, bold~)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn measure_text_tabular(
  _self,
  text,
  size,
  bold,
) -> (Double, Double) raise @moonui.UiError {
  @native-common.canvas_measure_text_tabular(text, size, bold~)
}

///|
/// 度量走画布的字形账（量出来的就是画出来的）；尺寸字段的显式账优先。
pub impl @moonui.Backend for CanvasBackend with fn widget_intrinsic_size(
  self,
  h,
) -> @moonui.LogicalSize raise @moonui.UiError {
  let rec = self.rec_of(h)
  let (w, th) = @native-common.canvas_measure_text(
    if rec.text != "" {
      rec.text
    } else {
      "Ag"
    },
    self.font_size_of(rec),
    bold=rec.bold,
  )
  @moonui.LogicalSize(w, th)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn attach_widget(
  _self,
  _win,
  _child,
) -> Unit raise @moonui.UiError {
  // 自绘没有挂接动作：paint order 才是层级账，attach 只是窗口记账路过
}

///|
pub impl @moonui.Backend for CanvasBackend with fn attach_widget_to(
  self,
  container,
  child,
) -> Unit raise @moonui.UiError {
  // 记 child 的最近认领祖先（container 的记账索引）。Core 把 Scroll 文档区子树
  // 按**文档坐标**推给后端（减去最近 Scroll 的视口原点），原生后端对（NSScrollView
  // 的 documentView 原点=视口左上），画布按**窗口绝对坐标**画——重画/命中时沿这条
  // 链把每层 Scroll 的视口原点加回去（scroll_offset）。Panel 也认领子树但不贡献
  // 原点，链穿过它才能到外层 Scroll。先序挂接保证链上每个节点的 scroll_parent
  // 在子节点之前已就位；换树时旧树整棵销毁、新树记账全新，不跨树留旧链。
  let cidx = self.idx_of(container)
  self.rec_of(child).scroll_parent = Some(cidx)
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_scroll_content(
  _self,
  _h,
  _axis,
  _size,
) -> Unit raise @moonui.UiError {
  // 滚动视口的裁剪/偏移在下一刀接（先把不滚动的画对）
}

///|
/// T413：自绘后端还没有滚动条轨道的画法，先认账不做事。
pub impl @moonui.Backend for CanvasBackend with fn set_scroll_gutter(
  _self,
  _h,
  _axis,
  _width,
) -> Unit raise @moonui.UiError {

}

///|
pub impl @moonui.Backend for CanvasBackend with fn detach_widget(_self, _child) -> Unit raise @moonui.UiError {
  // 同 attach：层级只认 paint order
}

///|
pub impl @moonui.Backend for CanvasBackend with fn raise_widget(_self, _child) -> Unit raise @moonui.UiError {
  // 层级由 Core 每次整份推（set_paint_order），单项提层没有账
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_paint_order(
  self,
  win,
  order,
) -> Unit raise @moonui.UiError {
  match self.win_idx(win) {
    Some(i) => {
      self.windows[i].order = order
      self.windows[i].dirty = true
    }
    None => ()
  }
}

///|
/// 焦点链（`T369`）：整份存进 `CwWin.chain`，Tab / Shift+Tab 按它循环。链换了
/// 之后原焦点若不在链上（行增删后句柄换代）或已不可聚焦，清掉焦点——键落回
/// 窗口，不补事件（这不是焦点迁移，是焦点目标消失了）。
pub impl @moonui.Backend for CanvasBackend with fn set_focus_chain(
  self,
  win,
  chain,
) -> Unit raise @moonui.UiError {
  match self.win_idx(win) {
    Some(wi) => {
      self.windows[wi].chain = chain
      match self.windows[wi].focus {
        Some(h) => {
          let mut found = false
          for c in chain {
            if c == h {
              found = true
              break
            }
          }
          if !found || !self.focusable_of(h) {
            self.windows[wi].focus = None
            self.windows[wi].dirty = true // 焦点环跟着消失（`T370`）
          }
        }
        None => ()
      }
    }
    None => ()
  }
}

///|
/// 自绘面的鼠标穿透（`T467` ③）：只要记账——命中也走绘制序，
/// `hit_test` 跳过为真的那条即可，画布后端没有原生对象要另开一次口子。
pub impl @moonui.Backend for CanvasBackend with fn set_custom_mouse_transparent(
  self,
  h,
  on,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).mouse_transparent = on
}

///|
/// 自绘面的键盘焦点 opt-in（`T369`）：`Widget::custom(focusable=true)` 落成
/// `CwRec.focusable`。收回权限时若它正握着焦点，补一条 `Blur` 再清焦点（它已
/// 经不该收键了，事件让 Core 知道"这块面失焦"）。
pub impl @moonui.Backend for CanvasBackend with fn set_custom_focusable(
  self,
  h,
  on,
) -> Unit raise @moonui.UiError {
  self.rec_of(h).focusable = on
  if !on {
    for i = 0; i < self.windows.length(); i = i + 1 {
      if self.windows[i].focus == Some(h) {
        self.windows[i].focus = None
        self.windows[i].dirty = true // 焦点环跟着消失（`T370`）
        self.post(@moonui.Blur(@moonui.EventTarget::of(h)))
        break
      }
    }
  }
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_image_path(
  _self,
  _h,
  _path,
) -> Unit raise @moonui.UiError {
  // draw_image 的配方在分期③（现在 Image 画占位面）
}

///|
pub impl @moonui.Backend for CanvasBackend with fn set_widget_image_bytes(
  self,
  h,
  bytes,
) -> Unit raise @moonui.UiError {
  // 原样记账（解码归画布那头的平台层，moonui_canvas_draw_image）
  self.rec_of(h).image = bytes
  self.mark_dirty()
}

///|
/// 图像适配模式（`T338`）：画布后端如实缺席——这里没有原生 view 层的
/// imageScaling 可设，fit 的落点在分期③的 draw_image 配方里。
pub impl @moonui.Backend for CanvasBackend with fn set_widget_image_fit(
  _self,
  _h,
  _code,
) -> Unit raise @moonui.UiError {
  raise @moonui.Unsupported("画布后端没有图像适配通道")
}

///|
/// 内在像素尺寸（`T338`）：画布后端没有探针口（解码归画布那头），如实 `None`。
pub impl @moonui.Backend for CanvasBackend with fn image_natural_size(_self, _h) -> (
  Int32,
  Int32,
)? raise @moonui.UiError {
  None
}

///|
/// WebView 在画布后端如实缺席（`T102` 第二十五刀）：画布后端没有原生
/// view 层，WKWebView 没有地方挂。装载也就无从谈起。
pub impl @moonui.Backend for CanvasBackend with fn webview_load(
  _self,
  _h,
  _source,
  _is_html,
) -> Unit raise @moonui.UiError {
  raise @moonui.Unsupported("画布后端没有 WebView 平台桥")
}

///|
/// 显式把 Backend 方法挂成 CanvasBackend 的普通方法（新语法要求，避免隐式提升的弃用告警）。
pub extend CanvasBackend with @moonui.Backend::{
  append_widget_option,
  draw_custom,
  measure_text,
  attach_widget,
  attach_widget_to,
  clipboard_text,
  confirm,
  create_ranged_widget,
  create_widget,
  create_window,
  destroy_widget,
  destroy_window,
  detach_widget,
  get_prefers_high_contrast,
  get_prefers_reduced_motion,
  hide_window,
  init,
  open_file,
  poll_event,
  quit_pending,
  raise_widget,
  request_redraw,
  save_file,
  screen_size,
  select_folder,
  set_app_icon,
  set_app_name,
  set_clipboard_text,
  set_dock_visible,
  set_focus_chain,
  set_custom_focusable,
  set_custom_mouse_transparent,
  set_live_dispatch,
  set_menu_bar,
  set_menu_item_checked,
  set_paint_order,
  set_scroll_content,
  set_scroll_gutter,
  set_theme_base,
  set_window_live_redraw,
  set_window_min_size,
  set_wait_cap,
  set_widget_accessibility,
  set_widget_bounds,
  set_widget_checked,
  set_widget_datetime,
  set_widget_enabled,
  set_widget_icon,
  set_widget_image_bytes,
  set_widget_image_path,
  set_widget_image_fit,
  image_natural_size,
  set_widget_insets,
  set_widget_frameless,
  webview_load,
  set_widget_opacity,
  set_widget_placeholder,
  set_widget_placeholder_color,
  set_widget_range,
  set_widget_selected,
  set_widget_style,
  set_widget_text,
  set_widget_value,
  set_widget_visible,
  set_window_fullscreen,
  set_window_maximized,
  set_window_minimized,
  set_window_position,
  set_window_resizable,
  set_window_size,
  set_window_title,
  set_window_titlebar_style,
  set_window_traffic_light_position,
  set_window_drag_band,
  set_window_corner_radius,
  show_context_menu,
  show_message,
  show_window,
  system_theme,
  host_platform,
  terminate,
  widget_bounds,
  widget_checked,
  widget_datetime,
  widget_enabled,
  widget_intrinsic_size,
  widget_selected,
  widget_text,
  widget_value,
  widget_visible,
  window_position,
  window_scale,
  window_size,
  window_state,
  window_work_area,
}

///|
/// `T231`：平台服务的点号方法单独一份清单（上面那份只列 `Backend` 的 87 个）。
pub extend CanvasBackend with @platform-services.PlatformServices::{
  set_tray_icon,
  set_tray_menu,
  notify,
  on_media_key,
  set_global_hotkeys,
  set_now_playing,
}
