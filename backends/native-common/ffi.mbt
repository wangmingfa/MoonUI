///|
/// 原生 Cocoa 后端的 FFI 层（设计文档 §51 的 Backend #2，macOS 半）。
///
/// 和 ../libui-common/ffi.mbt（`T82` 删）同一套 moonui_native_* 名字，但只声明 FP1 需要的窗口 +
/// 事件循环那一半——控件（Button/Label/…）在 FP2 补，补之前 backend.mbt 里对应
/// 的方法 raise Unsupported。这一层不是公共 API，服务对象是同包内的 `Backend`
/// 实现：把 `moonui_native_*` 的形状映射成 MoonBit 的、把 C 的失败形态换成 `UiError`
/// （§33）、把裸指针收进 Core 的 `HandleTable`（§6/§7）。
///
/// 这里只讲物理像素和裸整数：逻辑像素的换算属于 `Backend` 那一层（§30 要求
/// 全框架只有 `Scale` 一处换算）。只在 native 目标下编译（见 moon.pkg 的
/// targets 门控）。

///|
/// 原生状态是进程全局的：一次 init、一个事件循环。句柄表因此也放在包级，
/// 而不是每个 backend 实例一份。
let handles : @moonui.HandleTable = @moonui.HandleTable()

///|
/// C 侧一次回两个整数（尺寸、位置）时打包进一个 Int64：高 32 位前一个、低 32
/// 位后一个。用算术移位拆，负数（窗口坐标可以为负）能正确还原。
///
/// 算式本体已搬到 `@native-abi.unpack_i32_pair`（`T230`）：本包整包 `[native]`
/// 门控、加不了测试文件，那 12 处共用的拆包规则只有在零 C 的包里才能被无头
/// 判据钉住。这里留一行委托，行为逐字不变；被委托实现的判据见
/// `backends/native-abi/native_abi_test.mbt`。
fn unpack2(v : Int64) -> (Int32, Int32) {
  @native-abi.unpack_i32_pair(v)
}

///|
extern "c" fn c_init() -> Int32 = "moonui_native_init"

///|
extern "c" fn c_last_error() -> Bytes = "moonui_native_last_error"

///|
extern "c" fn c_terminate() -> Unit = "moonui_native_terminate"

///|
#borrow(title)
extern "c" fn c_window_new(
  title : Bytes,
  title_len : Int32,
  width : Int32,
  height : Int32,
) -> Int64 = "moonui_native_window_new"

///|
/// `T359` 浮层窗：owner 锚定的无边框窗，返回普通窗口句柄（可挂 Widget 树）。
/// owner 失效或平台不支持时返回 0。
extern "c" fn c_popup_window_new(
  owner : Int64,
  width : Int32,
  height : Int32,
) -> Int64 = "moonui_native_popup_window_new"

///|
extern "c" fn c_window_show(w : Int64) -> Unit = "moonui_native_window_show"

///|
extern "c" fn c_window_present(w : Int64) -> Unit = "moonui_native_window_present"

///|
extern "c" fn c_window_hide(w : Int64) -> Unit = "moonui_native_window_hide"

///|
extern "c" fn c_window_destroy(w : Int64) -> Unit = "moonui_native_window_destroy"

///|
#borrow(title)
extern "c" fn c_window_set_title(
  w : Int64,
  title : Bytes,
  title_len : Int32,
) -> Unit = "moonui_native_window_set_title"

///|
extern "c" fn c_window_set_content_size(
  w : Int64,
  width : Int32,
  height : Int32,
) -> Unit = "moonui_native_window_set_content_size"

///|
extern "c" fn c_window_content_size(w : Int64) -> Int64 = "moonui_native_window_content_size"

///|
extern "c" fn c_window_set_min_size(
  w : Int64,
  width : Int32,
  height : Int32,
) -> Unit = "moonui_native_window_set_min_size"

///|
extern "c" fn c_window_min_size(w : Int64) -> Int64 = "moonui_native_window_min_size"

///|
extern "c" fn c_window_in_live_resize(w : Int64) -> Int32 = "moonui_native_window_in_live_resize"

///|
extern "c" fn c_window_set_position(w : Int64, x : Int32, y : Int32) -> Unit = "moonui_native_window_set_position"

///|
extern "c" fn c_window_begin_move(w : Int64) -> Int32 = "moonui_native_window_begin_move"

///|
extern "c" fn c_window_position(w : Int64) -> Int64 = "moonui_native_window_position"

///|
extern "c" fn c_window_move_external(w : Int64, x : Int32, y : Int32) -> Unit = "moonui_native_window_move_external"

///|
extern "c" fn c_window_drag_step(w : Int64, x : Int32, y : Int32) -> Unit = "moonui_native_window_drag_step"

///|
extern "c" fn c_window_set_resizable(w : Int64, v : Int32) -> Unit = "moonui_native_window_set_resizable"

///|
extern "c" fn c_window_set_fullscreen(w : Int64, v : Int32) -> Unit = "moonui_native_window_set_fullscreen"

///|
extern "c" fn c_window_set_titlebar_style(w : Int64, immersive : Int32) -> Unit = "moonui_native_window_set_titlebar_style"

///|
extern "c" fn c_window_titlebar_style(w : Int64) -> Int32 = "moonui_native_window_titlebar_style"

///|
extern "c" fn c_window_set_drag_band(w : Int64, height : Int32) -> Unit = "moonui_native_window_set_drag_band"

///|
extern "c" fn c_window_drag_band(w : Int64) -> Int32 = "moonui_native_window_drag_band"

///|
extern "c" fn c_window_set_corner_radius(w : Int64, radius_pm : Int32) -> Unit = "moonui_native_window_set_corner_radius"

///|
extern "c" fn c_window_corner_radius(w : Int64) -> Int32 = "moonui_native_window_corner_radius"

///|
extern "c" fn c_window_set_traffic_light_position(
  w : Int64,
  x : Int32,
  y : Int32,
) -> Unit = "moonui_native_window_set_traffic_light_position"

///|
extern "c" fn c_window_traffic_light_position(w : Int64) -> Int64 = "moonui_native_window_traffic_light_position"

///|
#borrow(dir)
extern "c" fn c_snapshot_all(dir : Bytes, dir_len : Int32) -> Int32 = "moonui_native_snapshot_all"

///|
extern "c" fn c_screen_capture(
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Bytes = "moonui_native_screen_capture"

///|
extern "c" fn c_window_set_level(w : Int64, level : Int32) -> Unit = "moonui_native_window_set_level"

///|
extern "c" fn c_window_set_frameless(w : Int64, frameless : Int32) -> Unit = "moonui_native_window_set_frameless"

///|
extern "c" fn c_window_frameless(w : Int64) -> Int32 = "moonui_native_window_frameless"

///|
extern "c" fn c_window_set_transparent(w : Int64, on : Int32) -> Int32 = "moonui_native_window_set_transparent"

///|
extern "c" fn c_window_set_movable(w : Int64, movable : Int32) -> Unit = "moonui_native_window_set_movable"

///|
extern "c" fn c_window_movable(w : Int64) -> Int32 = "moonui_native_window_movable"

///|
extern "c" fn c_window_should_resize(
  w : Int64,
  width : Int32,
  height : Int32,
) -> Int32 = "moonui_native_window_should_resize"

///|
extern "c" fn c_window_dpi(w : Int64) -> Int32 = "moonui_native_window_dpi"

///|
extern "c" fn c_system_dpi() -> Int32 = "moonui_native_system_dpi"

///|
extern "c" fn c_screen_work_area() -> Int64 = "moonui_native_screen_work_area"

///|
extern "c" fn c_screen_bounds() -> Int64 = "moonui_native_screen_bounds"

///|
extern "c" fn c_screen_work_area_origin() -> Int64 = "moonui_native_screen_work_area_origin"

///|
extern "c" fn c_window_list() -> Bytes = "moonui_native_window_list"

///|
extern "c" fn c_window_list_excluding_window(which : Int64) -> Bytes = "moonui_native_window_list_excluding_window"

///|
extern "c" fn c_display_list() -> Bytes = "moonui_native_display_list"

///|
extern "c" fn c_mouse_global() -> Int64 = "moonui_native_mouse_global"

///|
extern "c" fn c_window_capture_at(x : Int32, y : Int32) -> Bytes = "moonui_native_window_capture_at"

///|
extern "c" fn c_screen_capture_display(
  index : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Bytes = "moonui_native_screen_capture_display"

///|
extern "c" fn c_screen_capture_display_excluding_window(
  index : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  which : Int64,
) -> Bytes = "moonui_native_screen_capture_display_excluding_window"

///|
extern "c" fn c_window_screen_origin(w : Int64) -> Int64 = "moonui_native_window_screen_origin"

///|
extern "c" fn c_window_screen_size(w : Int64) -> Int64 = "moonui_native_window_screen_size"

///|
extern "c" fn c_system_theme() -> Int32 = "moonui_native_system_theme"

///|
/// 宿主血统：1 = macOS，2 = Windows。由各平台那份 adapter 各给一个常量——
/// 共享层只负责翻译（`backend.mbt` 的 `host_platform`）。
extern "c" fn c_host_platform() -> Int32 = "moonui_native_host_platform"

///|
extern "c" fn c_prefers_reduced_motion() -> Int32 = "moonui_native_prefers_reduced_motion"

///|
extern "c" fn c_prefers_high_contrast() -> Int32 = "moonui_native_prefers_high_contrast"

///|
extern "c" fn c_window_on_closing(
  w : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_window_on_closing"

///|
extern "c" fn c_window_on_resized(
  w : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_window_on_resized"

///|
extern "c" fn c_window_on_moved(
  w : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_window_on_moved"

///|
extern "c" fn c_main_steps() -> Unit = "moonui_native_main_steps"

///|
extern "c" fn c_main_step(wait : Int32) -> Int32 = "moonui_native_main_step"

///|
extern "c" fn c_messages_pending() -> Int32 = "moonui_native_messages_pending"

///|
extern "c" fn c_wait_messages(ms : Int32) -> Int32 = "moonui_native_wait_messages"

///|
extern "c" fn c_time_ms() -> Int64 = "moonui_native_time_ms"

///|
extern "c" fn c_display_refresh_hz() -> Int32 = "moonui_native_display_refresh_hz"

///|
extern "c" fn c_quit() -> Unit = "moonui_native_quit"

///|
extern "c" fn c_quit_requested() -> Int32 = "moonui_native_quit_requested"

// ---- 控件（FP2）----
//
// 和 ../libui-common/ffi.mbt（`T82` 删）同一套 moonui_native_* 名字，但底下直写 AppKit。kind 编码
// 与 adapter.h 一致：0=Label 1=Button 2=TextInput 3=Checkbox 4=PasswordInput
// 5=Separator 13=VSeparator 14=MenuRow；Slider/Spinbox/Progress/ComboBox/
// RadioButtons/MultilineEntry/DatePicker 各有专属的 moonui_native_*_new 入口。

///|
#borrow(text)
extern "c" fn c_widget_new(
  kind : Int32,
  text : Bytes,
  text_len : Int32,
) -> Int64 = "moonui_native_widget_new"

///|
extern "c" fn c_widget_destroy(c : Int64) -> Unit = "moonui_native_widget_destroy"

///|
#borrow(text)
extern "c" fn c_widget_set_text(
  c : Int64,
  text : Bytes,
  text_len : Int32,
) -> Unit = "moonui_native_widget_set_text"

///|
extern "c" fn c_widget_text(c : Int64) -> Bytes = "moonui_native_widget_text"

///|
#borrow(text)
extern "c" fn c_widget_set_placeholder(
  c : Int64,
  text : Bytes,
  text_len : Int32,
) -> Unit = "moonui_native_widget_set_placeholder"

///|
/// T413：占位文案的颜色。alpha_permille < 0 = 撤销覆写（退回"前景色淡到 45%"）。
extern "c" fn c_widget_set_placeholder_color(
  c : Int64,
  rgb : Int64,
  alpha_permille : Int32,
) -> Int32 = "moonui_native_widget_set_placeholder_color"

///|
extern "c" fn c_widget_set_checked(c : Int64, v : Int32) -> Unit = "moonui_native_widget_set_checked"

///|
extern "c" fn c_widget_checked(c : Int64) -> Int32 = "moonui_native_widget_checked"

///|
extern "c" fn c_widget_set_insets(
  c : Int64,
  top : Int32,
  end : Int32,
  bottom : Int32,
  start : Int32,
) -> Unit = "moonui_native_widget_set_insets"

///|
/// `T353`：摘 / 装原生编辑框自带的边框。返回 1 = 变了、0 = 本来就这个档、
/// -1 = 句柄无效（调用处当"没生效"看，不抛——外观降级不该打断布局）。
extern "c" fn c_widget_set_frameless(c : Int64, frameless : Int32) -> Int32 = "moonui_native_widget_set_frameless"

///|
extern "c" fn c_widget_set_visible(c : Int64, v : Int32) -> Unit = "moonui_native_widget_set_visible"

///|
extern "c" fn c_widget_visible(c : Int64) -> Int32 = "moonui_native_widget_visible"

///|
extern "c" fn c_widget_set_enabled(c : Int64, v : Int32) -> Unit = "moonui_native_widget_set_enabled"

///|
extern "c" fn c_widget_set_opacity(c : Int64, v : Int32) -> Unit = "moonui_native_widget_set_opacity"

///|
extern "c" fn c_widget_set_style(
  c : Int64,
  bg_rgb : Int64,
  fg_rgb : Int64,
  radius_permille : Int32,
  font_permille : Int32,
  weight : Int32,
) -> Int32 = "moonui_native_widget_set_style"

///|
#borrow(name)
extern "c" fn c_widget_set_icon(
  c : Int64,
  name : Bytes,
  name_len : Int32,
) -> Int32 = "moonui_native_widget_set_icon"

///|
/// 图标（皮肤账）：mac = SF Symbols 名，Windows 半静默缺席。
pub fn native_widget_set_icon(
  h : @moonui.NativeHandle,
  name : String,
) -> Unit raise @moonui.UiError {
  let n = utf8(name)
  let _ = c_widget_set_icon(handles.resolve(h).0, n, n.length())
}

///|
#borrow(name)
extern "c" fn c_icon_resolve(name : Bytes, name_len : Int32) -> Int32 = "moonui_native_icon_resolve"

///|
/// 图标解析（`T339`）：平台给不给得出这张系统/主题图标——mac 查 SF
/// Symbols、Linux 查图标主题 hicolor、Windows 显式缺席。1 = 解析得到，
/// 0 = 缺席，-1 = 参数错。无控件句柄：解析按名字、与会话里有没有控件无关。
pub fn native_icon_resolve(name : String) -> Int32 {
  let n = utf8(name)
  c_icon_resolve(n, n.length())
}

///|

///|
#borrow(buf)
extern "c" fn c_local_date(buf : Bytes, cap : Int32) -> Int32 = "moonui_native_local_date"

///|
/// 本地日期（`T341`）：宿主本地时区的当天 ISO "YYYY-MM-DD"。缓冲按 16 字节
/// （10 字符 + NUL + 余量）；-1 = 取不到，译成 None。
pub fn native_local_date() -> String? {
  let buf = Bytes::make(16, 0)
  let n = c_local_date(buf, buf.length())
  if n <= 0 {
    return None
  }
  Some(@utf8.decode_lossy(Bytes::clamped_view(buf, start=0, end=n)))
}

///|
#borrow(buf)
extern "c" fn c_local_datetime(buf : Bytes, cap : Int32) -> Int32 = "moonui_native_local_datetime"

///|
/// 本地日期 + 时刻（`T432`）：宿主本地时区的 "YYYY-MM-DD_HH-MM-SS"。
/// 缓冲按 24 字节（19 字符 + NUL + 余量）；-1 = 取不到，译成 None。
///
/// 直接进文件名用：分隔符是 `_`/`-`，Windows 也不挑（`:` 非法，所以不套 ISO
/// 的 `T`+冒号形式）。
pub fn native_local_datetime() -> String? {
  let buf = Bytes::make(24, 0)
  let n = c_local_datetime(buf, buf.length())
  if n <= 0 {
    return None
  }
  Some(@utf8.decode_lossy(Bytes::clamped_view(buf, start=0, end=n)))
}

///|
#borrow(name)
extern "c" fn c_widget_set_font_family(
  c : Int64,
  name : Bytes,
  name_len : Int32,
) -> Int32 = "moonui_native_widget_set_font_family"

///|
/// 字体族下发（跨平台统一外观）：与 `native_widget_set_style` 分开一条独立
/// 通道——字体族是字符串，塞进那条六参数 ABI 会破坏既有 selftest 调用点。
///
/// `None` 会**真的下发一次空串**（`T314`）：这就是"切回系统默认字体"的那一
/// 步。旧实现见 None 直接返回、省一次 FFI，代价是应用级 `set_font_family(None)`
/// 之后控件还挂着上一族的字——"能切过去、切不回来"。空串那条 C 侧是幂等
/// 比较（没有 prop + 空串 = 什么都不做），所以默认应用（从没设过族）每次
/// 重排每只控件多花的只是一次空调用。
pub fn native_widget_set_font_family(
  h : @moonui.NativeHandle,
  name : String?,
) -> Unit raise @moonui.UiError {
  let bytes = match name {
    Some(n) => utf8(n)
    None => Bytes::make(0, 0)
  }
  let _ = c_widget_set_font_family(handles.resolve(h).0, bytes, bytes.length())
}

///|
/// 自绘面字族（`T314`）：应用级 `set_font_family` 只有这一条能到画布——
/// 画布的文字绘制/度量走 `moonui_canvas_*`，而 `DrawList::text` 不带字族
/// （字族是应用级选择，不是每段文字的选择）。进程一份：所有窗口共用同一
/// 份底样式，所以"当前字族"也就一个值。
///
/// `None` 发空串 = 回到各平台自己的默认字体（与控件那条同一条语义）。
#borrow(name)
extern "c" fn c_canvas_set_font_family(name : Bytes, name_len : Int32) -> Int32 = "moonui_native_set_canvas_font_family"

///|
pub fn native_canvas_set_font_family(family : String?) -> Unit {
  let bytes = match family {
    Some(f) => utf8(f)
    None => Bytes::make(0, 0)
  }
  let _ = c_canvas_set_font_family(bytes, bytes.length())
}

///|
/// 样式下发（adapter.h 皮肤通道）：各字段独立，None = -1 哨兵（"这项不动"）。
/// 颜色打包 0xRRGGBB；radius/font 换千分比过 FFI（与 opacity 同一口径）；
/// weight 0/1/2 = Regular/Medium/Bold。翻译整层在 backend 的 set_widget_style
/// ——这里只做打包与换算。
pub fn native_widget_set_style(
  h : @moonui.NativeHandle,
  background~ : @moonui.Color?,
  foreground~ : @moonui.Color?,
  radius~ : Double?,
  font_size~ : Double?,
  weight~ : Int32?,
) -> Unit raise @moonui.UiError {
  fn pack(c : @moonui.Color?) -> Int64 {
    match c {
      Some(col) =>
        (col.r.to_int64() << 16) | (col.g.to_int64() << 8) | col.b.to_int64()
      None => -1L
    }
  }
  let bg64 = pack(background)
  let fg64 = pack(foreground)
  let r = match radius {
    Some(v) => (v * 1000.0).to_int()
    None => -1
  }
  let f = match font_size {
    Some(v) => (v * 1000.0).to_int()
    None => -1
  }
  let w = match weight {
    Some(v) => v
    None => -1
  }
  let _ = c_widget_set_style(handles.resolve(h).0, bg64, fg64, r, f, w)
}

///|
extern "c" fn c_widget_enabled(c : Int64) -> Int32 = "moonui_native_widget_enabled"

///|
extern "c" fn c_widget_minimum_size(c : Int64) -> Int64 = "moonui_native_widget_minimum_size"

///|
extern "c" fn c_widget_dpi(c : Int64) -> Int32 = "moonui_native_widget_dpi"

///|
extern "c" fn c_widget_origin(c : Int64) -> Int64 = "moonui_native_widget_origin"

///|
extern "c" fn c_widget_size(c : Int64) -> Int64 = "moonui_native_widget_size"

///|
extern "c" fn c_widget_on_clicked(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_widget_on_clicked"

///|
/// 自定义绘制面的点击（`T101`）：与按钮同一条槽位/分发器机制，只是事件源在
/// C 侧那支 NSView 子类的 `mouseUp:` 里（按下并原地抬起才算一次）。
extern "c" fn c_custom_on_clicked(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_custom_on_clicked"

///|
/// 自绘面的焦点 opt-in（`T102` 第十一刀）：0 = 已设置（句柄不是自绘面时也是
/// 0，按 Core 的契约是空操作），-1 = 句柄为空，-2 = 平台如实缺席（Windows 的
/// kind 18 还没有创建分支，自绘面整个不存在）。
extern "c" fn c_custom_set_focusable(c : Int64, on : Int32) -> Int32 = "moonui_native_custom_set_focusable"

///|
/// 自绘面的鼠标穿透（`T467` ③）：0 = 已设置，-1 = 句柄为空。只对自绘面生效。
extern "c" fn c_custom_set_mouse_transparent(c : Int64, on : Int32) -> Int32 = "moonui_native_custom_set_mouse_transparent"

///|
extern "c" fn c_widget_on_text_changed(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_widget_on_text_changed"

///|
extern "c" fn c_widget_on_toggled(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_widget_on_toggled"

///|
extern "c" fn c_slider_new(min : Int32, max : Int32) -> Int64 = "moonui_native_slider_new"

///|
extern "c" fn c_slider_set_range(c : Int64, min : Int32, max : Int32) -> Unit = "moonui_native_slider_set_range"

///|
extern "c" fn c_slider_knob_probe(c : Int64, permille : Int32) -> Int64 = "moonui_native_slider_knob_probe"

///|
/// 整窗拖动探针（`T207` 迷你条拖动）：两位打包——bit0 =
/// `isMovableByWindowBackground`（mac：拖动带盖满整窗时置位的开关），
/// bit1 = 客户区中心命中 view 的 `mouseDownCanMoveWindow`（AppKit 放行拖动的
/// 另一半判据）。-1 找不到窗口。契约在 adapter.h；Windows 半恒 0
/// （那侧拖动走 WM_NCHITTEST，没有这两个 AppKit 概念）。
pub fn native_window_movable_probe(
  h : @moonui.NativeHandle,
) -> Int64 raise @moonui.UiError {
  c_window_movable_probe(handles.resolve(h).0)
}

///|
extern "c" fn c_window_movable_probe(c : Int64) -> Int64 = "moonui_native_window_movable_probe"

///|
/// 焦点探针（`T210` 双击回主控丢焦点）：这只窗此刻是不是键盘事件的落点——
/// mac 按 `[NSApp keyWindow]` 对读，Windows 按 `GetForegroundWindow() == hwnd`
/// 对读。找不到窗口回 -1。契约在 adapter.h。
pub fn native_window_is_key(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_window_is_key(handles.resolve(h).0)
}

///|
extern "c" fn c_window_is_key(c : Int64) -> Int32 = "moonui_native_window_is_key"

///|
extern "c" fn c_slider_click_probe(
  c : Int64,
  from_pm : Int32,
  to_pm : Int32,
) -> Int64 = "moonui_native_slider_click_probe"

///|
extern "c" fn c_slider_on_changed(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_slider_on_changed"

///|
extern "c" fn c_spinbox_new(min : Int32, max : Int32) -> Int64 = "moonui_native_spinbox_new"

///|
extern "c" fn c_spinbox_on_changed(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_spinbox_on_changed"

///|
extern "c" fn c_progress_new() -> Int64 = "moonui_native_progress_new"

///|
extern "c" fn c_combobox_new() -> Int64 = "moonui_native_combobox_new"

///|
extern "c" fn c_combobox_on_selected(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_combobox_on_selected"

///|
extern "c" fn c_radio_new() -> Int64 = "moonui_native_radio_new"

///|
extern "c" fn c_radio_on_selected(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_radio_on_selected"

///|
extern "c" fn c_multiline_new() -> Int64 = "moonui_native_multiline_new"

///|
extern "c" fn c_multiline_on_changed(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_multiline_on_changed"

///|
extern "c" fn c_datepicker_new() -> Int64 = "moonui_native_datepicker_new"

///|
#borrow(text)
extern "c" fn c_datepicker_set_text(
  c : Int64,
  text : Bytes,
  text_len : Int32,
) -> Int32 = "moonui_native_datepicker_set_text"

///|
extern "c" fn c_datepicker_text(c : Int64) -> Bytes = "moonui_native_datepicker_text"

///|
extern "c" fn c_datepicker_on_changed(
  c : Int64,
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_datepicker_on_changed"

///|
extern "c" fn c_widget_set_value(c : Int64, v : Int32) -> Unit = "moonui_native_widget_set_value"

///|
extern "c" fn c_widget_value(c : Int64) -> Int32 = "moonui_native_widget_value"

///|
#borrow(text)
extern "c" fn c_widget_append_option(
  c : Int64,
  text : Bytes,
  text_len : Int32,
) -> Unit = "moonui_native_widget_append_option"

///|
extern "c" fn c_widget_set_selected(c : Int64, index : Int32) -> Unit = "moonui_native_widget_set_selected"

///|
extern "c" fn c_widget_selected(c : Int64) -> Int32 = "moonui_native_widget_selected"

///|
extern "c" fn c_control_attach(w : Int64, child : Int64) -> Unit = "moonui_native_control_attach"

///|
extern "c" fn c_control_set_bounds(
  child : Int64,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
) -> Unit = "moonui_native_control_set_bounds"

///|
extern "c" fn c_control_detach(child : Int64) -> Unit = "moonui_native_control_detach"

///|
/// T74：挂进容器（滚动视口的文档区）。child 的坐标在 Core 侧已平移成
/// 文档区坐标，C 侧不再动。
extern "c" fn c_container_attach(container : Int64, child : Int64) -> Unit = "moonui_native_container_attach"

///|
/// T74：滚动视口的滚动行程。axis 0=Vertical 1=Horizontal（跟布局的
/// Axis 编码一致）。宽高是物理像素。
extern "c" fn c_scroll_set_content(
  scroll : Int64,
  axis : Int32,
  width : Int32,
  height : Int32,
) -> Unit = "moonui_native_scroll_set_content"

///|
extern "c" fn c_scroll_has_vertical_scroller(scroll : Int64) -> Int32 = "moonui_native_scroll_has_vertical_scroller"

///|
/// T413：常驻滚动条轨道宽（物理像素）。0 = 不预留（overlay 行为），> 0 = 后端
/// 切到"占位式"滚动条、视口文档区跟着收窄。
extern "c" fn c_scroll_set_gutter(
  scroll : Int64,
  axis : Int32,
  width : Int32,
) -> Unit = "moonui_native_scroll_set_gutter"

///|
extern "c" fn c_control_raise(child : Int64) -> Unit = "moonui_native_control_raise"

///|
extern "c" fn c_control_z_index(child : Int64) -> Int32 = "moonui_native_control_z_index"

///|
/// 焦点链（`T29`）：Core 声明的整份链推给后端。`ids` 是空格分隔的十进制 owner
/// 指针（MoonBit 过不来数组，序列化成文本，和 libui 那份（`T82` 删）同一招）。0 = 接好，
/// -1 = 窗口句柄不真，-2 = 链里有 owner 换不出 view，-3 = 文本解析失败。
#borrow(ids)
extern "c" fn c_set_focus_chain(
  window : Int64,
  ids : Bytes,
  ids_len : Int32,
) -> Int32 = "moonui_native_set_focus_chain"

///|
/// `T41` 无障碍语义下发。role 是 `AccessRole` 的声明序号（0..9，与
/// adapter.h 的注释同一份契约）；state 打包：bit0 = visible、bit1 = enabled、
/// bits2-3 = checked（0 = 无此态、1 = 未勾、2 = 已勾）。
#borrow(label, desc)
extern "c" fn c_set_widget_accessibility(
  c : Int64,
  role : Int32,
  label : Bytes,
  label_len : Int32,
  desc : Bytes,
  desc_len : Int32,
  state : Int32,
) -> Int32 = "moonui_native_set_widget_accessibility"

///|
/// C 侧所有字符串都是 (UTF-8 字节, 长度) 一对：MoonBit 的 `String` 内部是
/// UTF-16，`Bytes` 又不保证 NUL 结尾，把长度显式传下去是唯一不需要祈祷的形式（§29）。
fn utf8(text : String) -> Bytes {
  @utf8.encode(text)
}

///|
/// 裸指针进句柄表；0（分配失败）在这里就转成错误，Core 拿不到空指针。
fn register(
  addr : Int64,
  context : String,
) -> @moonui.NativeHandle raise @moonui.UiError {
  if addr == 0L {
    raise @moonui.OperationFailed("\{context} 返回空指针")
  }
  handles.register(@moonui.NativePtr(addr))
}

///|
fn bool_to_c(v : Bool) -> Int32 {
  if v {
    1
  } else {
    0
  }
}

///|
/// 初始化。失败时把 C 的错误串放进 `InitializationFailed`（§33）。
pub fn native_init() -> Unit raise @moonui.UiError {
  if c_init() != 0 {
    raise @moonui.InitializationFailed(@utf8.decode_lossy(c_last_error()))
  }
}

///|
/// 收尾。C 侧会注销它持有的闭包，窗口应当已经在这之前销毁。
pub fn native_terminate() -> Unit {
  c_terminate()
}

///|
/// 当前存活的原生对象数。泄漏检查用（§48 的里程碑要求关闭后归零）。
pub fn native_live_handles() -> Int32 {
  handles.live()
}

///|
/// 建窗口。宽高这里用的是物理像素整数——逻辑到物理的换算发生在 `Backend`
/// 那一层（§30），adapter 只按平台习惯收整数。
pub fn native_window_new(
  title : String,
  width : Int32,
  height : Int32,
) -> @moonui.NativeHandle raise @moonui.UiError {
  let t = utf8(title)
  register(
    c_window_new(t, t.length(), width, height),
    "moonui_native_window_new",
  )
}

///|
/// `T359`：建 owner 锚定的浮层窗。`owner` 是 Core 句柄，这里解到原生指针再下传。
/// C 侧在 owner 失效/平台不支持时返回 0，`register` 据此转 `OperationFailed`。
pub fn native_popup_window_new(
  owner : @moonui.NativeHandle,
  width : Int32,
  height : Int32,
) -> @moonui.NativeHandle raise @moonui.UiError {
  register(
    c_popup_window_new(handles.resolve(owner).0, width, height),
    "moonui_native_popup_window_new",
  )
}

///|
pub fn native_window_show(
  h : @moonui.NativeHandle,
) -> Unit raise @moonui.UiError {
  c_window_show(handles.resolve(h).0)
}

///|
/// 把这只窗口的整棵子树当场画完（`T324` 帧原子化）。Win32 侧是真落笔；
/// mac/GTK 是空实现（合成层整帧呈现，没有逐条 `WM_PAINT` 那笔账）。
pub fn native_window_present(
  h : @moonui.NativeHandle,
) -> Unit raise @moonui.UiError {
  c_window_present(handles.resolve(h).0)
}

///|
pub fn native_window_hide(
  h : @moonui.NativeHandle,
) -> Unit raise @moonui.UiError {
  c_window_hide(handles.resolve(h).0)
}

///|
/// 注销窗口句柄并销毁它。窗口不替控件收尾（§14 把布局拿回来自家做），所以所有
/// 控件必须在之前走 `native_widget_destroy`。
pub fn native_window_destroy(
  h : @moonui.NativeHandle,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  handles.unregister(h)
  c_window_destroy(ptr.0)
}

///|
pub fn native_window_set_title(
  h : @moonui.NativeHandle,
  title : String,
) -> Unit raise @moonui.UiError {
  let t = utf8(title)
  c_window_set_title(handles.resolve(h).0, t, t.length())
}

///|
/// 客户区尺寸，物理像素。
pub fn native_window_set_content_size(
  h : @moonui.NativeHandle,
  width : Int32,
  height : Int32,
) -> Unit raise @moonui.UiError {
  c_window_set_content_size(handles.resolve(h).0, width, height)
}

///|
pub fn native_window_content_size(
  h : @moonui.NativeHandle,
) -> (Int32, Int32) raise @moonui.UiError {
  unpack2(c_window_content_size(handles.resolve(h).0))
}

///|
/// 客户区最小尺寸，物理像素；(0, 0) = 清掉限制。
pub fn native_window_set_min_size(
  h : @moonui.NativeHandle,
  width : Int32,
  height : Int32,
) -> Unit raise @moonui.UiError {
  c_window_set_min_size(handles.resolve(h).0, width, height)
}

///|
/// 读回最小尺寸（物理像素）。测试用。
pub fn native_window_min_size(
  h : @moonui.NativeHandle,
) -> (Int32, Int32) raise @moonui.UiError {
  unpack2(c_window_min_size(handles.resolve(h).0))
}

///|
/// 当下是不是在**用户拖拽改尺寸**的会话里（mac 的 `inLiveResize`、Win32 的
/// WM_ENTERSIZEMOVE..WM_EXITSIZEMOVE 之间）。实时重排只认拖拽——程序化改尺寸
/// 不算（Core 的 `set_size` 自己当场重排）。
pub fn native_window_in_live_resize(
  h : @moonui.NativeHandle,
) -> Bool raise @moonui.UiError {
  c_window_in_live_resize(handles.resolve(h).0) != 0
}

///|
/// 窗口外层左上角，屏幕物理像素坐标。
pub fn native_window_set_position(
  h : @moonui.NativeHandle,
  x : Int32,
  y : Int32,
) -> Unit raise @moonui.UiError {
  c_window_set_position(handles.resolve(h).0, x, y)
}

///|
/// 交互式搬窗（`T462` 修复）：把按下的这一击交给平台接管拖动。返回 `true` =
/// 平台已接管（调用方不要再逐帧算位移）；`false` = 本平台不接管，走
/// `native_window_set_position`。
///
/// GTK4 没有 `gtk_window_move`（Wayland 更没有客户端摆位），Linux 半用
/// `gdk_toplevel_begin_move`；mac / Windows 恒 `false`（那两侧逐帧搬窗即可）。
pub fn native_window_begin_move(
  h : @moonui.NativeHandle,
) -> Bool raise @moonui.UiError {
  c_window_begin_move(handles.resolve(h).0) != 0
}

///|
pub fn native_window_position(
  h : @moonui.NativeHandle,
) -> (Int32, Int32) raise @moonui.UiError {
  unpack2(c_window_position(handles.resolve(h).0))
}

///|
/// 测试缝（只给真窗口测试用）：模拟"外部移窗"——用户拖动的中途态（mac 上是
/// WindowServer 挪了窗而 AppKit 不通知的那段时间，Windows 上是照发 WM_MOVE 的
/// 一次真移）。绕过程序化搬窗的回声抑制、不登记位置：mac 半后续由拖动期轮询
/// 从 WindowServer 发现并补报 Moved，Windows 半当场回 WM_MOVE。
pub fn native_window_move_external(
  h : @moonui.NativeHandle,
  x : Int32,
  y : Int32,
) -> Unit raise @moonui.UiError {
  c_window_move_external(handles.resolve(h).0, x, y)
}

///|
/// 测试缝（只给真窗口测试用）：喂一拍"合成拖动"——模拟用户拖着标题栏走到
/// (x, y)，走**鼠标增量预测**路径（方案 B，拖动期位置 = 锚点 + 鼠标位移）。
/// mac 半把预测原点给成 (x, y)、真把窗挪过去，并**同步**走一拍拖动期轮询
/// （发现→补报→吸附联动在返回前落定，不等定时器）；不读真实鼠标、不因松手
/// 把预测关掉。Windows 半退化成一次外部移窗（那侧 WM_MOVE 同步发）。
/// 坐标契约与 `native_window_move_external` 相同：物理像素。
pub fn native_window_drag_step(
  h : @moonui.NativeHandle,
  x : Int32,
  y : Int32,
) -> Unit raise @moonui.UiError {
  c_window_drag_step(handles.resolve(h).0, x, y)
}

///|
pub fn native_window_set_resizable(
  h : @moonui.NativeHandle,
  v : Bool,
) -> Unit raise @moonui.UiError {
  c_window_set_resizable(handles.resolve(h).0, bool_to_c(v))
}

///|
pub fn native_window_set_fullscreen(
  h : @moonui.NativeHandle,
  v : Bool,
) -> Unit raise @moonui.UiError {
  c_window_set_fullscreen(handles.resolve(h).0, bool_to_c(v))
}

///|
/// 标题栏样式（§12）。`Immersive` 在 mac 上是 fullSizeContentView + 透明标题栏 +
/// 隐藏标题文字。
pub fn native_window_set_titlebar_style(
  h : @moonui.NativeHandle,
  style : @moonui.TitlebarStyle,
) -> Unit raise @moonui.UiError {
  let immersive = match style {
    Immersive => 1
    Standard => 0
  }
  c_window_set_titlebar_style(handles.resolve(h).0, immersive)
}

///|
/// 读回标题栏样式（打包位，见 `c_window_titlebar_style`）。
pub fn native_window_titlebar_style(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_window_titlebar_style(handles.resolve(h).0)
}

///|
/// 自绘顶条的拖动带（`T116`）：外框上缘往下 `height` 个**物理像素**算标题栏
/// （`WM_NCHITTEST` 回 HTCAPTION）。Core 把顶条高按该窗缩放过再送进来。
pub fn native_window_set_drag_band(
  h : @moonui.NativeHandle,
  height : Int32,
) -> Unit raise @moonui.UiError {
  c_window_set_drag_band(handles.resolve(h).0, height)
}

///|
pub fn native_window_drag_band(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_window_drag_band(handles.resolve(h).0)
}

///|
/// 窗口圆角半径（`T295`），**物理像素千分比**，口径同 `native_widget_set_style`
/// 的 radius；`-1` = 关（回到系统默认轮廓）。Core 把半径按该窗缩放换过物理值
/// 再送进来（Linux/GTK4 的 CSS 长度单位是物理像素）。
pub fn native_window_set_corner_radius(
  h : @moonui.NativeHandle,
  radius_pm : Int32,
) -> Unit raise @moonui.UiError {
  c_window_set_corner_radius(handles.resolve(h).0, radius_pm)
}

///|
pub fn native_window_corner_radius(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_window_corner_radius(handles.resolve(h).0)
}

///|
/// 红绿灯位置（§12），物理像素，口径同 `native_window_set_position`。
pub fn native_window_set_traffic_light_position(
  h : @moonui.NativeHandle,
  x : Int32,
  y : Int32,
) -> Unit raise @moonui.UiError {
  c_window_set_traffic_light_position(handles.resolve(h).0, x, y)
}

///|
/// 读回红绿灯位置，物理像素，口径同 setter。
pub fn native_window_traffic_light_position(
  h : @moonui.NativeHandle,
) -> (Int32, Int32) raise @moonui.UiError {
  unpack2(c_window_traffic_light_position(handles.resolve(h).0))
}

///|
/// 离屏取证：让本进程把所有窗口的内容各写一张 PNG 到 `dir`，返回写成功的
/// 张数。走视图自绘通道（`cacheDisplayInRect:`），不经过屏幕采集——沙箱/
/// 无头环境里 `screencapture` 拿到的是全黑，这条拿到的是真像素。
///
/// 是开发/取证用的口子，不是产品路径：调用方要保证窗口已显示、布局已跑过
/// 一轮。返回 -3 表示本平台没有这条（Windows 半）。
pub fn native_snapshot_all(dir : String) -> Int32 {
  let d = utf8(dir)
  c_snapshot_all(d, d.length())
}

///|
/// 抓屏幕区域并返 PNG bytes。空 bytes 是失败（无权限 / 平台缺席 / 取消），
/// 调用方必须判空——不要把空 bytes 直接喂给图像控件。
/// 参数是物理像素、左上原点；这里不做 DPI 换算（换算归调用方）。
pub fn native_screen_capture(
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Bytes {
  c_screen_capture(x, y, w, h)
}

///|
/// 按**显示器**抓屏（`T440`）：`index` 是 `native_display_list` 的顺序，
/// (x, y, w, h) 是这块屏**自己的**物理像素、原点在该屏左上角。
///
/// 和 `native_screen_capture` 的区别：后者用"主屏左上原点的全局物理像素"，
/// 混合缩放时那块坐标空间不存在（副屏像素矩形会和主屏重叠），点副屏会静默
/// 截到主屏。按显示器寻址没有这个问题。空 bytes = index 越界 / 平台缺席 /
/// 抓取失败。
pub fn native_screen_capture_display(
  index : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Bytes {
  c_screen_capture_display(index, x, y, w, h)
}

///|
/// 按显示器抓屏，但只把 `which` 这一只窗从画面里摘掉（`T470`）。口径与
/// `native_screen_capture_display` 完全相同。
///
/// 给两窗形态的截图工具用：主设置窗与贴图窗要留在画面里（Snow Shot 的快捷键
/// 截图同样拍得到自己的主界面），只有整屏覆盖窗必须躲开。
///
/// 空 bytes = 平台缺席（Windows / Linux 的抓屏没有排除档）/ 抓失败。调用方在
/// 空包上走老路：藏覆盖窗、等一拍、用 `native_screen_capture_display` 抓、
/// 再叫回来。
pub fn native_screen_capture_display_excluding_window(
  index : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  which : @moonui.NativeHandle,
) -> Bytes raise @moonui.UiError {
  c_screen_capture_display_excluding_window(
    index,
    x,
    y,
    w,
    h,
    handles.resolve(which).0,
  )
}

///|
/// 按显示器抓屏并直接输出 `out_w × out_h`（`T464` 录屏提速）。
///
/// 源矩形口径与 `native_screen_capture_display` 相同；`exclude` 为 `None`
/// 时排除本进程全部窗，`Some(h)` 只排除那一只（Windows / Linux 忽略）。
/// 空 bytes = 失败 / 平台缺席，调用方回落整尺寸抓屏。
extern "c" fn c_screen_capture_display_scaled(
  index : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  out_w : Int32,
  out_h : Int32,
  exclude : Int64,
) -> Bytes = "moonui_native_screen_capture_display_scaled"

///|
/// 见 `c_screen_capture_display_scaled`。
pub fn native_screen_capture_display_scaled(
  index : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  out_w : Int32,
  out_h : Int32,
  exclude~ : @moonui.NativeHandle? = None,
) -> Bytes raise @moonui.UiError {
  let raw = match exclude {
    Some(h) => handles.resolve(h).0
    None => 0
  }
  c_screen_capture_display_scaled(index, x, y, w, h, out_w, out_h, raw)
}

///|
/// 抓屏是否带鼠标指针（`T491`）：全局开关，0 = 不带、1 = 带。只影响之后拍到的
/// 帧，不改已经拍到的。返回 0 = 已设置；-2 = 本平台缺席。mac 走 SCK 的
/// `showsCursor`；Linux 在 KDE 上走 KWin CaptureScreen 的 `include-cursor`
/// （`T499`，portal 回落路径不带指针）、返回 0；Windows 返回 -2，调用方忽略
/// 即可，别当失败。
///
/// 与录屏抓帧是同一颗开关：截屏按「截图包含鼠标」设，起录按「录屏包含鼠标」设。
extern "c" fn c_screen_capture_cursor(on : Int32) -> Int32 = "moonui_native_screen_capture_cursor"

///|
/// 见 `c_screen_capture_cursor`。
pub fn native_screen_capture_cursor(on : Bool) -> Int32 {
  c_screen_capture_cursor(bool_to_c(on))
}

///|
/// PNG → 指定矩形的 RGBA（`T464` 录屏提速）。返回 `w × h × 4`，行序与图一致。
/// 空 bytes = 解码失败 / 矩形越界 / 平台缺席（Windows/Linux 目前缺席）。
/// 声明见 adapter.h 段注。
#borrow(data)
extern "c" fn c_png_rgba_crop(
  data : Bytes,
  len : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Bytes = "moonui_native_png_rgba_crop"

///|
/// 见 `c_png_rgba_crop`。
pub fn native_png_rgba_crop(
  png : Bytes,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Bytes {
  c_png_rgba_crop(png, png.length(), x, y, w, h)
}

// ---- VideoToolbox H.264 编码（`T464`，仅 macOS）----
//
// 录屏 mp4 的原生编码档：macOS 用系统 VideoToolbox，Windows / Linux 的
// adapter 给空桩（create 返 0、其余返空包），调用方据此落回 MJPEG。句柄是
// `moonui_ptr` 形状的裸整数，生命周期归调用方（必须 destroy）。

///|
extern "c" fn c_vt_create(
  w : Int32,
  h : Int32,
  fps : Int32,
  bitrate : Int32,
) -> Int64 = "moonui_native_vt_create"

///|
#borrow(rgba)
extern "c" fn c_vt_encode(
  sess : Int64,
  rgba : Bytes,
  rgba_len : Int32,
  pts_ms : Int32,
) -> Bytes = "moonui_native_vt_encode"

///|
extern "c" fn c_vt_flush(sess : Int64) -> Bytes = "moonui_native_vt_flush"

///|
extern "c" fn c_vt_last_key(sess : Int64) -> Int32 = "moonui_native_vt_last_key"

///|
extern "c" fn c_vt_avcc(sess : Int64) -> Bytes = "moonui_native_vt_avcc"

///|
extern "c" fn c_vt_destroy(sess : Int64) -> Unit = "moonui_native_vt_destroy"

///|
/// 建 H.264 编码会话（`T464`）。宽高必须是偶数；`fps` / `bitrate` 传 0 用
/// 默认值。返回 0 = 平台没有这条（Windows / Linux）或系统拒绝。
pub fn native_vt_create(
  w : Int32,
  h : Int32,
  fps : Int32,
  bitrate : Int32,
) -> Int64 {
  c_vt_create(w, h, fps, bitrate)
}

///|
/// 同步编一帧：`rgba` 是紧打包 RGBA，`pts_ms` 是毫秒时间戳。返回 AVCC 样本
/// （4 字节 NAL 长度前缀）；空包 = 这一拍还没有样本（编码器在攒帧）或失败。
pub fn native_vt_encode(sess : Int64, rgba : Bytes, pts_ms : Int32) -> Bytes {
  c_vt_encode(sess, rgba, rgba.length(), pts_ms)
}

///|
/// 收尾排空编码器里攒着的样本，一次一个；空包 = 排完了。macOS 的
/// VideoToolbox 逐帧同步，恒为空；Windows 的 MF MFT 可能攒帧。
pub fn native_vt_flush(sess : Int64) -> Bytes {
  c_vt_flush(sess)
}

///|
/// 上一个样本是不是同步帧（写 `stss` 用）。
pub fn native_vt_last_key(sess : Int64) -> Int32 {
  c_vt_last_key(sess)
}

///|
/// `avcC` box 的载荷（SPS/PPS）；还没编出第一帧时为空包。
pub fn native_vt_avcc(sess : Int64) -> Bytes {
  c_vt_avcc(sess)
}

///|
/// 销毁会话（幂等）。
pub fn native_vt_destroy(sess : Int64) -> Unit {
  c_vt_destroy(sess)
}

///|
/// 光标在**桌面全局逻辑点坐标**里的位置（`T440`）：坐标空间与
/// `native_display_list` 相同，可直接喂 `display_at` 判"光标在哪块屏"。
///
/// 返回 `None` = 本平台读不到（Linux Wayland 诚实缺席）——调用方退回主屏，
/// 别把"不知道"当成 (0,0)（那会把覆盖窗静默开在主屏左上角）。
pub fn native_mouse_global() -> (Int32, Int32)? {
  let (x, y) = unpack2(c_mouse_global())
  // C 侧哨兵：两半都是 INT32_MIN，表示"不知道"。
  if x == -2147483647 - 1 && y == -2147483647 - 1 {
    None
  } else {
    Some((x, y))
  }
}

///|
/// 窗口层级：0 普通 / 1 浮动 / 2 屏保级。Linux Wayland 缺席（维持 compositor
/// 默认），调用不报错——它本来就没有可观测的返回值。
pub fn native_window_set_level(
  h : @moonui.NativeHandle,
  level : Int32,
) -> Unit raise @moonui.UiError {
  c_window_set_level(handles.resolve(h).0, level)
}

///|
/// 窗口无边框（`T435`）：摘掉系统标题栏 / 红绿灯 / 缩放边 / 阴影，并且让窗口
/// **不再被系统夹在可见区里**（这是它跟 `TitlebarStyle::Immersive` 的关键差别：
/// 那条只是内容铺满，`set_size(整屏)` 照样会被 AppKit 压回工作区）。
///
/// 不替你摆位：仍用 `set_size` / `set_position`，坐标契约不变（y 从可见区上边
/// 量，要压住菜单栏就给负 y）。mac 侧顺带放开 `canBecomeKeyWindow`——无边框窗
/// 默认接不住键盘，Enter / Esc / 输入法会全哑。
///
/// Linux/Wayland：只摘 CSD 装饰；Wayland 协议不提供客户端摆位，要铺满整块输出
/// 得走 fullscreen，调用方自己决定。
pub fn native_window_set_frameless(
  h : @moonui.NativeHandle,
  frameless : Bool,
) -> Unit raise @moonui.UiError {
  c_window_set_frameless(handles.resolve(h).0, bool_to_c(frameless))
}

///|
/// 读回无边框四位（给判据用）：bit0 = 没有系统标题栏、bit1 = 没有阴影、
/// bit2 = 客户区铺满整窗、bit3 = 能成为 keyWindow。`== 15` 是跨平台判据；
/// `-1` = 找不到窗口。
pub fn native_window_frameless(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_window_frameless(handles.resolve(h).0)
}

///|
/// 窗口透明底（`T464`）：`true` = 已生效，窗口没画到的像素（自绘圆角外的
/// 四角）透出桌面；`false` = 没生效（Windows 缺席恒 -2，见 adapter.h 段注），
/// 调用方按不透明处理。mac 走 `setOpaque:NO` + clearColor，Linux/GTK4 走窗口
/// CSS 透明（需要合成器）。找不到窗口抛 `@moonui.UiError`。
pub fn native_window_set_transparent(
  h : @moonui.NativeHandle,
  on : Bool,
) -> Bool raise @moonui.UiError {
  c_window_set_transparent(handles.resolve(h).0, bool_to_c(on)) == 1
}

///|
/// 用户拖不动档（`T437`）：覆盖窗要免役 macOS 的系统窗口手势（15+ 平铺 /
/// NSWindowShouldDragOnGesture 的 ⌃⌘ 拖动都抓得住满屏无边框窗，实测把覆盖窗
/// 拖小了）。mac 是 `isMovable=NO`（官方契约"相对屏幕位置会始终保留"，程序化
/// set_position 不受影响）+ 退出平铺；Win/GTK 系统本就无从下手（见 adapter.h）。
pub fn native_window_set_movable(
  h : @moonui.NativeHandle,
  movable : Bool,
) -> Unit raise @moonui.UiError {
  c_window_set_movable(handles.resolve(h).0, bool_to_c(movable))
}

///|
/// 读回：1 = 用户可拖动，0 = 不可，-1 = 找不到窗口（判据用）。
pub fn native_window_movable(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_window_movable(handles.resolve(h).0)
}

///|
/// 无边框档用户缩放的判据缝（`T437`）：透传 delegate 的
/// `windowShouldResize:toSize:`。1 = 放行，0 = 否决，-1 = 找不到窗口。
/// 宽高是物理像素、否决不读它。契约在 adapter.h。
pub fn native_window_should_resize(
  h : @moonui.NativeHandle,
  width : Int32,
  height : Int32,
) -> Int32 raise @moonui.UiError {
  c_window_should_resize(handles.resolve(h).0, width, height)
}

///|
/// 一个显示器（`T440`）。坐标是**逻辑点**、桌面全局坐标、主屏左上原点、
/// y 向下——与窗口摆位同一套单位（见 adapter.h 的 `moonui_native_display_list`）。
pub struct DisplayInfo {
  x : Int32
  y : Int32
  w : Int32
  h : Int32
  /// 该屏缩放 × 1000（2000 = Retina 2x，1000 = 1x）。
  scale_pm : Int32
  /// 1 = 硬件主屏。判断主屏只看这一位，不要假设列表第 0 个（GDK 无主屏概念）。
  is_main : Int32
}

///|
/// 枚举显示器（`T440`）。空数组 = 枚举失败或本平台诚实缺席。
///
/// 解析严格：count 为负、或任何一处越界读，都当空数组返回，不半解——半解的
/// 显示器几何会把覆盖窗铺到错误的位置，比不返回更坏。
pub fn native_display_list() -> Array[DisplayInfo] {
  native_display_list_from_bytes(c_display_list())
}

///|
/// 从一段字节解出显示器列表（`T440` 的纯解析入口，判据与
/// `native_display_list` 共用；打包布局见 adapter.h）。不碰 C，可在
/// `moon test` 里喂自造字节。
pub fn native_display_list_from_bytes(b : Bytes) -> Array[DisplayInfo] {
  let out : Array[DisplayInfo] = []
  let n_total = b.length()
  if n_total < 4 {
    return out
  }
  let count = rd_i32(b, 0)
  if count <= 0 {
    return out
  }
  let mut at = 4
  let mut i = 0
  while i < count {
    // 每条固定 24 字节：x/y/w/h/scale_pm/is_main
    if at + 24 > n_total {
      return out
    }
    let x = rd_i32(b, at)
    let y = rd_i32(b, at + 4)
    let w = rd_i32(b, at + 8)
    let h = rd_i32(b, at + 12)
    let scale_pm = rd_i32(b, at + 16)
    let is_main = rd_i32(b, at + 20)
    at = at + 24
    out.push(DisplayInfo::{ x, y, w, h, scale_pm, is_main, })
    i = i + 1
  }
  out
}

///|
/// 显示器列表的**逻辑包围盒**（`T440`）：覆盖窗要铺满所有屏时用。
///
/// 原点 (x, y) 可能是负的（副屏在主屏左边/上边），宽高取到最右/最下边。
/// 空列表返回 `None`——调用方别把 `(0,0,0,0)` 当成"量到一块零尺寸的屏"。
/// 负宽高（异常输入）的条目跳过，与 `hit_window` 同一条宽松口径。
pub fn display_bounds(
  displays : Array[DisplayInfo],
) -> (Int32, Int32, Int32, Int32)? {
  let mut x0 = 0
  let mut y0 = 0
  let mut x1 = 0
  let mut y1 = 0
  let mut first = true
  for d in displays {
    if d.w > 0 && d.h > 0 {
      if first {
        x0 = d.x
        y0 = d.y
        x1 = d.x + d.w
        y1 = d.y + d.h
        first = false
      } else {
        if d.x < x0 {
          x0 = d.x
        }
        if d.y < y0 {
          y0 = d.y
        }
        if d.x + d.w > x1 {
          x1 = d.x + d.w
        }
        if d.y + d.h > y1 {
          y1 = d.y + d.h
        }
      }
    }
  }
  if first {
    None
  } else {
    Some((x0, y0, x1 - x0, y1 - y0))
  }
}

///|
/// 命中：给定全局逻辑点，找出它落在哪块屏（`T440`）。
///
/// 压线算命中（`<=`，与 `hit_window` 同口径）；负宽高的条目跳过。没有命中
/// 返回 `None`——点在桌面之外（多屏的包围盒有空隙）是正常状态，不是错误。
pub fn display_at(
  displays : Array[DisplayInfo],
  x : Int32,
  y : Int32,
) -> DisplayInfo? {
  for d in displays {
    if d.w > 0 && d.h > 0 {
      if x >= d.x && x < d.x + d.w && y >= d.y && y < d.y + d.h {
        return Some(d)
      }
    }
  }
  None
}

///|
/// 全部屏缩放是否一致（`T440`）。跨屏拼一张光栅的前提：各屏 scale 相同才能
/// 用同一个像素坐标系；不一致时调用方不该假装能拼，应当逐屏处理或只取一屏。
pub fn displays_uniform_scale(displays : Array[DisplayInfo]) -> Bool {
  if displays.length() == 0 {
    return false
  }
  let first_scale = displays[0].scale_pm
  for d in displays {
    if d.scale_pm != first_scale {
      return false
    }
  }
  true
}

///|
/// 窗口当下的 DPI，96 = 100%。C 侧保证不返回 0。
pub fn native_window_dpi(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_window_dpi(handles.resolve(h).0)
}

///|
/// 进程 DPI，只给"还没有窗口"时的换算当基准（`screen_size`）。
pub fn native_system_dpi() -> Int32 {
  c_system_dpi()
}

///|
/// 主屏工作区（不含任务栏），物理像素。
pub fn native_screen_work_area() -> (Int32, Int32) {
  unpack2(c_screen_work_area())
}

///|
/// 主屏**整块**屏幕（含菜单栏 / Dock / 任务栏）的物理像素宽高。
///
/// 和 `native_screen_work_area` 不是一回事：那条是"放窗口的可用区"。截图工具
/// 要连菜单栏与 Dock 一起铺/一起抓，拿可用区会两边各裁掉一条（`T432`）。
pub fn native_screen_bounds() -> (Int32, Int32) {
  unpack2(c_screen_bounds())
}

///|
/// 工作区左上角在整块屏坐标系里的位置（物理像素，y 向下）——也就是系统在
/// 顶上/左边占掉多少（mac 的菜单栏、Windows 顶部任务栏）。
///
/// 覆盖窗只能摆在可见区里，窗口内容坐标比屏幕坐标低这一条；做"屏幕像素 ↔
/// 窗口内容坐标"的换算时不能猜固定值（`T432`）。
pub fn native_screen_work_area_origin() -> (Int32, Int32) {
  unpack2(c_screen_work_area_origin())
}

///|
/// 一个可见外部窗口（`T436`）。坐标物理像素、主屏左上原点、y 向下，与
/// `native_screen_capture` 同一口径——命中出来的矩形可直接当截图选区用。
pub struct WindowInfo {
  x : Int32
  y : Int32
  w : Int32
  h : Int32
  pid : Int32
  title : String
}

///|
/// 把窗口列表换算到**某块显示器的本地物理像素**（`T440`）。
///
/// `native_window_list` 报的是全局坐标的物理像素，而它的 scale 是**主屏**的；
/// 多屏缩放不同时它和所选屏的像素区间不是同一套。换算是三步：全局物理 → 全局
/// 逻辑（除主屏 scale）→ 减所选屏逻辑原点 → 乘所选屏 scale。单屏时这一趟是
/// 恒等变换（原点 0、scale 相同），除/乘同一个数不会引入可见误差。
///
/// 非正 scale 原样返回（宁可不动，也不要除以 0）。
pub fn relocate_window_list(
  wins : Array[WindowInfo],
  disp_x : Double,
  disp_y : Double,
  sys_scale : Double,
  local_scale : Double,
) -> Array[WindowInfo] {
  if sys_scale <= 0.0 || local_scale <= 0.0 {
    return wins
  }
  wins.map(fn(w) {
    let gx = w.x.to_double() / sys_scale
    let gy = w.y.to_double() / sys_scale
    WindowInfo::{
      x: ((gx - disp_x) * local_scale).round().to_int(),
      y: ((gy - disp_y) * local_scale).round().to_int(),
      w: (w.w.to_double() / sys_scale * local_scale).round().to_int(),
      h: (w.h.to_double() / sys_scale * local_scale).round().to_int(),
      pid: w.pid,
      title: w.title,
    }
  })
}

///|
/// 小端读一个 32 位（打包布局与写端一致，见 `menu_put_str`）。
fn rd_i32(b : Bytes, at : Int32) -> Int32 {
  b[at].to_int() |
  (b[at + 1].to_int() << 8) |
  (b[at + 2].to_int() << 16) |
  (b[at + 3].to_int() << 24)
}

///|
/// 枚举**当前可见**的外部窗口，按 z 序从前到后（第一个最上层）。
///
/// 空数组有三种来源，调用方一视同仁（都当"没有可框选的窗口"）：本平台诚实
/// 缺席（Linux Wayland）、当前没有任何可见窗、枚举调用失败。为什么不在返回
/// 值上区分：自动框选是"锦上添花"的悬停功能，缺席时保持手动框选即可，不该
/// 让它在 Wayland 上弹一个错误。
///
/// 解析严格：count 为负、或任何一处越界读，都当空数组返回，不半解——半解的
/// 数组会把"窗口矩形乱码"喂给选区，比不返回更坏。
pub fn native_window_list() -> Array[WindowInfo] {
  native_window_list_from_bytes(c_window_list())
}

///|
/// 同上，但**只排除 `which` 这一只窗**（`T471`）。本进程的其余窗照报——
/// 截图工具的"悬停自动框选"要把自己的主设置窗当普通窗框进来，而整屏覆盖窗
/// 必须滤掉（它盖住一切，留着等于悬停永远命中自己）。
///
/// 句柄无效时后端退回 `native_window_list` 那套"本进程全排除"，所以调用方
/// 只管传覆盖窗句柄，不必先判有效性。Linux/KWin 拿不到别家窗口的原生句柄，
/// 改用"同 pid + 同标题"认这只窗；主设置窗、贴图窗标题不同，照常留在列表里。
pub fn native_window_list_excluding_window(
  which : @moonui.NativeHandle,
) -> Array[WindowInfo] raise @moonui.UiError {
  native_window_list_from_bytes(
    c_window_list_excluding_window(handles.resolve(which).0),
  )
}

///|
/// 按点抓**某个窗口自身的内容**（`T438` 窗口截图）：入参是物理像素屏幕坐标
/// （与 `native_window_list` / `native_screen_capture` 同一坐标系），抓"该点
/// 命中的最上层外部窗口"整窗，返回 PNG；空 `Bytes` = 没命中 / 平台缺席 /
/// 抓取失败。与抓屏的区别是**不吃遮挡**（mac / Windows 首路径），Wayland 诚实
/// 缺席。调用方把空值当"这条不可用"，回落到屏幕抓屏即可。
pub fn native_window_capture_at(x : Int32, y : Int32) -> Bytes {
  c_window_capture_at(x, y)
}

///|
/// 从一段字节解出窗口列表（`T436` 的纯解析入口，判据与 `native_window_list`
/// 共用；打包布局见 adapter.h）。不碰 C，可在 `moon test` 里喂自造字节。
pub fn native_window_list_from_bytes(b : Bytes) -> Array[WindowInfo] {
  let out : Array[WindowInfo] = []
  let n_total = b.length()
  if n_total < 4 {
    return out
  }
  let count = rd_i32(b, 0)
  if count <= 0 {
    return out
  }
  let mut at = 4
  let mut i = 0
  while i < count {
    // 每条固定 20 字节（x/y/w/h/pid）+ title_len(4) + title
    if at + 20 > n_total {
      return out
    }
    let x = rd_i32(b, at)
    let y = rd_i32(b, at + 4)
    let w = rd_i32(b, at + 8)
    let h = rd_i32(b, at + 12)
    let pid = rd_i32(b, at + 16)
    at = at + 20
    if at + 4 > n_total {
      return out
    }
    let tl = rd_i32(b, at)
    at = at + 4
    if tl < 0 || at + tl > n_total {
      return out
    }
    let title = if tl == 0 {
      ""
    } else {
      @utf8.decode_lossy(Bytes::clamped_view(b, start=at, end=at + tl))
    }
    at = at + tl
    out.push(WindowInfo::{ x, y, w, h, pid, title, })
    i = i + 1
  }
  out
}

///|
/// 命中：在给定的窗口列表里找**最上层**包含 (x, y) 的那个（`T436`）。
///
/// 约定：`list` 已按 z 序从前到后（`native_window_list` 的输出就是），所以
/// 从头扫，第一个包含点的即最上层——嵌套窗口（对话框压在父窗上）自然取到
/// 对话框。压线算命中（`<=`），与 `Rect::contains` 对矩形的口径一致；负宽
/// 高（异常输入）不命中。空列表返回 `None`。
pub fn hit_window(
  list : Array[WindowInfo],
  x : Int32,
  y : Int32,
) -> WindowInfo? {
  for wi in list {
    if wi.w > 0 && wi.h > 0 {
      if x >= wi.x && x < wi.x + wi.w && y >= wi.y && y < wi.y + wi.h {
        return Some(wi)
      }
    }
  }
  None
}

///|
/// 这只窗口**当下所在那块屏**的工作区左上角，物理像素。
pub fn native_window_screen_origin(
  h : @moonui.NativeHandle,
) -> (Int32, Int32) raise @moonui.UiError {
  unpack2(c_window_screen_origin(handles.resolve(h).0))
}

///|
/// 同上，工作区的宽高，物理像素。
pub fn native_window_screen_size(
  h : @moonui.NativeHandle,
) -> (Int32, Int32) raise @moonui.UiError {
  unpack2(c_window_screen_size(handles.resolve(h).0))
}

///|
/// 系统外观是不是深色（§16）。读不到就当浅色，不报错。
pub fn native_system_theme_is_dark() -> Bool {
  c_system_theme() != 0
}

///|
/// 宿主血统的原始读数（1 = macOS，2 = Windows，其余未知）。翻译成
/// `@moonui.HostPlatform` 的活在 `backend.mbt` 那侧，这里只给数。
pub fn native_host_platform() -> Int32 {
  c_host_platform()
}

///|
/// 进程级偏好读数（`T87`③）：系统"减少动态效果"开着没有。快照式（问一次
/// 拿一份），读不到就当关，不报错。
pub fn native_prefers_reduced_motion() -> Bool {
  c_prefers_reduced_motion() != 0
}

///|
/// 进程级偏好读数（`T87`②）：系统"增强对比度"开着没有。快照式，读不到就
/// 当关，不报错。
pub fn native_prefers_high_contrast() -> Bool {
  c_prefers_high_contrast() != 0
}

///|
/// 注册"用户点了关闭按钮"。C 侧的回调一律否决 AppKit 自己的销毁动作，
/// 销毁顺序留给 Core（先内容树后窗口）。
pub fn native_window_on_close(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_window_on_closing(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("回调槽位已用满")
  }
}

///|
pub fn native_window_on_resized(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_window_on_resized(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("回调槽位已用满")
  }
}

///|
/// 注册"窗口被用户拖到新位置"。C 侧在程序化 `set_window_position` 时会把这条
/// 回声挡掉（与 `suppress_resize` 同一条约定），所以 Core 主动搬窗不会回声成
/// 一条 Moved——吸附联动（`App::follow_move`）自己搬邻居时也不会递归触发。
pub fn native_window_on_moved(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_window_on_moved(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("回调槽位已用满")
  }
}

///|
/// 循环开始前调一次：C 侧 finishLaunching，把 App 变成真正在跑的 App。
pub fn native_main_steps() -> Unit {
  c_main_steps()
}

///|
/// 泵一条原生事件。返回 false 只表示"循环已结束"（moonui_native_quit 之后）。
pub fn native_main_step(wait : Bool) -> Bool {
  c_main_step(bool_to_c(wait)) != 0
}

///|
/// 队列里有没有待处理的事件（只探测不取）。
pub fn native_messages_pending() -> Bool {
  c_messages_pending() != 0
}

///|
/// 等最多 ms 毫秒看队列里有没有事件。返回 1 = 有，0 = 超时。
pub fn native_wait_messages(ms : Int32) -> Int32 {
  c_wait_messages(ms)
}

///|
/// 单调时钟，毫秒。C 侧是 int64_t，这里按 libui 那份（`T82` 删）搬来的口径截成 Int32——
/// 事件循环的等待预算是毫秒级的 Int32，用不到 64 位。
pub fn native_time_ms() -> Int32 {
  c_time_ms().to_int()
}

///|
/// 主屏刷新率（Hz）。取不到时 0——调用方按"不知道"处理，不猜 60。
pub fn native_display_refresh_hz() -> Int32 {
  c_display_refresh_hz()
}

///|
/// 把主循环标成"跑完了"。
pub fn native_quit() -> Unit {
  c_quit()
}

///|
/// 原生侧有没有请求结束循环（`T154`）。只读那面旗，不消费队列、不唤醒 runloop。
pub fn native_quit_requested() -> Bool {
  c_quit_requested() != 0
}

// ---- 控件的 FFI 包装（FP2）----
// 形状与 ../libui-common/ffi.mbt（`T82` 删）的 native_* 那批一致，只是底下直写 AppKit。

///|
/// adapter 的 kind 编码：0=Label 1=Button 2=TextInput 3=Checkbox
/// 4=PasswordInput 5=Separator 13=VSeparator 14=MenuRow 15=Scroll（T74 起
/// 滚动视口占用一个原生对象）16=Image（`T86⑤`，解码归平台的开工决策记在
/// TODO `T86⑤`）17=Panel（皮肤账的自绘面）。其余叶子（Slider 等）各有
/// 专属的 moonui_native_*_new 入口，不走 moonui_native_widget_new；
/// 纯布局节点在 §14 里不占原生对象，走到这里
/// 就是调用方的错，所以显式报错。
///
/// 整张表已搬到 `@native-abi.widget_kind_code`（`T230`）：它是纯 `match`，
/// 却一直住在 native-only 的包里，28 个格子（含 6..12 的空洞、两类
/// Unsupported、Windows 缺席仍报 19 的 WebView）一条判据都没有。现在判据
/// 在 wasm 门里逐格钉住，这里只留一行委托，行为逐字不变。
fn kind_code(kind : @moonui.WidgetKind) -> Int32 raise @moonui.UiError {
  @native-abi.widget_kind_code(kind)
}

///|
pub fn native_widget_new(
  kind : @moonui.WidgetKind,
  text : String,
) -> @moonui.NativeHandle raise @moonui.UiError {
  let code = kind_code(kind)
  let t = utf8(text)
  register(c_widget_new(code, t, t.length()), "moonui_native_widget_new")
}

///|
pub fn native_widget_destroy(
  h : @moonui.NativeHandle,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  handles.unregister(h)
  c_widget_destroy(ptr.0)
}

///|
pub fn native_widget_set_text(
  h : @moonui.NativeHandle,
  text : String,
) -> Unit raise @moonui.UiError {
  let t = utf8(text)
  c_widget_set_text(handles.resolve(h).0, t, t.length())
}

///|
pub fn native_widget_set_placeholder(
  h : @moonui.NativeHandle,
  text : String,
) -> Unit raise @moonui.UiError {
  let t = utf8(text)
  c_widget_set_placeholder(handles.resolve(h).0, t, t.length())
}

///|
/// T413：占位文案的颜色。`rgb` 是 0xRRGGBB、`alpha` 是 0..1 的逻辑透明度；
/// `alpha < 0` = 撤销覆写、退回"前景色淡到 45%"的默认。
pub fn native_widget_set_placeholder_color(
  h : @moonui.NativeHandle,
  rgb : Int64,
  alpha : Double,
) -> Unit raise @moonui.UiError {
  if alpha < 0.0 {
    let _ = c_widget_set_placeholder_color(handles.resolve(h).0, rgb, -1)
  } else {
    let ap = (alpha * 1000.0).floor().to_int()
    let _ = c_widget_set_placeholder_color(handles.resolve(h).0, rgb, ap)
  }
}

///|
pub fn native_widget_text(
  h : @moonui.NativeHandle,
) -> String raise @moonui.UiError {
  @utf8.decode_lossy(c_widget_text(handles.resolve(h).0))
}

///|
pub fn native_widget_set_checked(
  h : @moonui.NativeHandle,
  v : Bool,
) -> Unit raise @moonui.UiError {
  c_widget_set_checked(handles.resolve(h).0, bool_to_c(v))
}

///|
pub fn native_widget_checked(
  h : @moonui.NativeHandle,
) -> Bool raise @moonui.UiError {
  c_widget_checked(handles.resolve(h).0) != 0
}

///|
/// 内边距（§51 的 MenuRow padding）：物理像素，四边各一份，口径同
/// `native_control_set_bounds`——逻辑值已在 backend.mbt 换算。
pub fn native_widget_set_insets(
  h : @moonui.NativeHandle,
  top : Int32,
  end : Int32,
  bottom : Int32,
  start : Int32,
) -> Unit raise @moonui.UiError {
  c_widget_set_insets(handles.resolve(h).0, top, end, bottom, start)
}

///|
/// `T353`：摘 / 装原生编辑框自带的边框（`UiTextInput` 的外壳要独占那一圈）。
/// 返回值只是"变没变"，Core 不拿它做判断，所以这里折成 `Bool`：变了就是 `true`。
pub fn native_widget_set_frameless(
  h : @moonui.NativeHandle,
  frameless : Bool,
) -> Bool raise @moonui.UiError {
  c_widget_set_frameless(handles.resolve(h).0, bool_to_c(frameless)) > 0
}

///|
pub fn native_widget_set_visible(
  h : @moonui.NativeHandle,
  v : Bool,
) -> Unit raise @moonui.UiError {
  c_widget_set_visible(handles.resolve(h).0, bool_to_c(v))
}

///|
pub fn native_widget_visible(
  h : @moonui.NativeHandle,
) -> Bool raise @moonui.UiError {
  c_widget_visible(handles.resolve(h).0) != 0
}

///|
pub fn native_widget_set_enabled(
  h : @moonui.NativeHandle,
  v : Bool,
) -> Unit raise @moonui.UiError {
  c_widget_set_enabled(handles.resolve(h).0, bool_to_c(v))
}

///|
pub fn native_widget_enabled(
  h : @moonui.NativeHandle,
) -> Bool raise @moonui.UiError {
  c_widget_enabled(handles.resolve(h).0) != 0
}

///|
/// 不透明度（T84 动画通道）：Core 发 0..1 的 Double，这一层乘 1000 换成
/// 千分比整数过 FFI（FFI 只有整数，与 insets 同一条口径）。出界的值夹进
/// 0..1000，C 侧还有一道同样的夹紧（§33：可疑输入在唯一一处拦住）。
pub fn native_widget_set_opacity(
  h : @moonui.NativeHandle,
  v : Double,
) -> Unit raise @moonui.UiError {
  let m = (v * 1000.0).to_int()
  let m = if m < 0 { 0 } else if m > 1000 { 1000 } else { m }
  c_widget_set_opacity(handles.resolve(h).0, m)
}

///|
/// 原生量出来的固有尺寸，物理像素。
pub fn native_widget_minimum_size(
  h : @moonui.NativeHandle,
) -> (Int32, Int32) raise @moonui.UiError {
  unpack2(c_widget_minimum_size(handles.resolve(h).0))
}

///|
pub fn native_widget_dpi(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_widget_dpi(handles.resolve(h).0)
}

///|
/// 相对父窗口客户区的左上角，物理像素。
pub fn native_widget_origin(
  h : @moonui.NativeHandle,
) -> (Int32, Int32) raise @moonui.UiError {
  unpack2(c_widget_origin(handles.resolve(h).0))
}

///|
pub fn native_widget_size(
  h : @moonui.NativeHandle,
) -> (Int32, Int32) raise @moonui.UiError {
  unpack2(c_widget_size(handles.resolve(h).0))
}

///|
pub fn native_widget_on_click(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  let rc = c_widget_on_clicked(ptr.0, fn(f) { f() }, handler)
  if rc != 0 {
    // C 侧只给一个 -1，成因至少有三种。旧文案一口咬定"槽位已用满"，
    // 2026-11-11 的 Windows 回归里把排查整整带偏一轮（真因是控件类型
    // 不支持）。把实际返回码带出来，别再让错误文本替成因做证。
    raise @moonui.OperationFailed(
      "原生点击回调登记失败（rc=\{rc}：句柄为空 / 控件类型不支持 / 回调槽位已满）",
    )
  }
}

///|
pub fn native_custom_on_click(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  let rc = c_custom_on_clicked(ptr.0, fn(f) { f() }, handler)
  if rc != 0 {
    raise @moonui.OperationFailed(
      "自定义点击回调登记失败（rc=\{rc}：句柄为空 / 控件类型不支持 / 回调槽位已满）",
    )
  }
}

///|
pub fn native_custom_set_focusable(
  h : @moonui.NativeHandle,
  on : Bool,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  let rc = c_custom_set_focusable(ptr.0, if on { 1 } else { 0 })
  if rc != 0 {
    raise @moonui.OperationFailed(
      "自绘面焦点设置失败：\{rc}（-1 句柄为空，-2 平台缺席）",
    )
  }
}

///|
pub fn native_custom_set_mouse_transparent(
  h : @moonui.NativeHandle,
  on : Bool,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  let rc = c_custom_set_mouse_transparent(ptr.0, if on { 1 } else { 0 })
  if rc != 0 {
    raise @moonui.OperationFailed(
      "自绘面鼠标穿透设置失败：\{rc}（-1 句柄为空）",
    )
  }
}

///|
pub fn native_widget_on_text_changed(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_widget_on_text_changed(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生文本变化回调槽位已用满")
  }
}

///|
pub fn native_widget_on_toggled(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_widget_on_toggled(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生勾选回调槽位已用满")
  }
}

///|
pub fn native_slider_new(
  min : Int32,
  max : Int32,
) -> @moonui.NativeHandle raise @moonui.UiError {
  register(c_slider_new(min, max), "moonui_native_slider_new")
}

///|
pub fn native_slider_set_range(
  h : @moonui.NativeHandle,
  min : Int32,
  max : Int32,
) -> Unit raise @moonui.UiError {
  c_slider_set_range(handles.resolve(h).0, min, max)
}

///|
/// 圆点跟手探针（`T150`）：把指针拖到滑块宽度的 `permille` 处，返回自绘圆点
/// 圆心与"指针能到的圆心"之差，单位百分之一点（0 = 圆点在指针底下）。
/// 契约在 adapter.h；两平台各写一份。
pub fn native_slider_knob_probe(
  h : @moonui.NativeHandle,
  permille : Int32,
) -> Int32 raise @moonui.UiError {
  c_slider_knob_probe(handles.resolve(h).0, permille).to_int()
}

///|
/// 点轨道落点探针（`T157`）：把滑块摆在 `from_pm`、等动画落定，再从**指针处**
/// 按下跳到 `to_pm`，立刻返回自绘圆点圆心与点击处之差，单位百分之一点
/// （0 = 当场落在点击处）。契约在 adapter.h。
///
/// 与 `native_slider_knob_probe` 的唯一区别是按下点（指针处 vs 拇指中心）：
/// 后者模拟拖动，这条模拟点轨道。mac 的"点轨道"是带动画的，动画途中
/// `knobRectFlipped:` 给的是途中框——照它画圆点就停半路（`T157` 的病灶）。
/// Windows 没有这段动画，那条读数恒绿（见 adapter.h 的说明）。
pub fn native_slider_click_probe(
  h : @moonui.NativeHandle,
  from_pm : Int32,
  to_pm : Int32,
) -> Int32 raise @moonui.UiError {
  c_slider_click_probe(handles.resolve(h).0, from_pm, to_pm).to_int()
}

///|
pub fn native_slider_on_changed(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_slider_on_changed(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生滑块回调槽位已用满")
  }
}

///|
pub fn native_spinbox_new(
  min : Int32,
  max : Int32,
) -> @moonui.NativeHandle raise @moonui.UiError {
  register(c_spinbox_new(min, max), "moonui_native_spinbox_new")
}

///|
pub fn native_spinbox_on_changed(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_spinbox_on_changed(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生数字框回调槽位已用满")
  }
}

///|
pub fn native_progress_new() -> @moonui.NativeHandle raise @moonui.UiError {
  register(c_progress_new(), "moonui_native_progress_new")
}

///|
pub fn native_combobox_new() -> @moonui.NativeHandle raise @moonui.UiError {
  register(c_combobox_new(), "moonui_native_combobox_new")
}

///|
pub fn native_combobox_on_selected(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_combobox_on_selected(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生下拉框回调槽位已用满")
  }
}

///|
pub fn native_radio_new() -> @moonui.NativeHandle raise @moonui.UiError {
  register(c_radio_new(), "moonui_native_radio_new")
}

///|
pub fn native_radio_on_selected(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_radio_on_selected(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生单选组回调槽位已用满")
  }
}

///|
pub fn native_multiline_new() -> @moonui.NativeHandle raise @moonui.UiError {
  register(c_multiline_new(), "moonui_native_multiline_new")
}

///|
pub fn native_multiline_on_changed(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_multiline_on_changed(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生多行文本回调槽位已用满")
  }
}

///|
pub fn native_datepicker_new() -> @moonui.NativeHandle raise @moonui.UiError {
  register(c_datepicker_new(), "moonui_native_datepicker_new")
}

///|
pub fn native_datepicker_set_text(
  h : @moonui.NativeHandle,
  text : String,
) -> Unit raise @moonui.UiError {
  let t = utf8(text)
  let rc = c_datepicker_set_text(handles.resolve(h).0, t, t.length())
  if rc != 0 {
    raise @moonui.OperationFailed("日期时间文本格式不对：\{text}")
  }
}

///|
pub fn native_datepicker_text(
  h : @moonui.NativeHandle,
) -> String raise @moonui.UiError {
  @utf8.decode_lossy(c_datepicker_text(handles.resolve(h).0))
}

///|
pub fn native_datepicker_on_changed(
  h : @moonui.NativeHandle,
  handler : () -> Unit,
) -> Unit raise @moonui.UiError {
  let ptr = handles.resolve(h)
  if c_datepicker_on_changed(ptr.0, fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生日期控件回调槽位已用满")
  }
}

///|
pub fn native_widget_set_value(
  h : @moonui.NativeHandle,
  v : Int32,
) -> Unit raise @moonui.UiError {
  c_widget_set_value(handles.resolve(h).0, v)
}

///|
pub fn native_widget_value(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_widget_value(handles.resolve(h).0)
}

///|
pub fn native_widget_append_option(
  h : @moonui.NativeHandle,
  text : String,
) -> Unit raise @moonui.UiError {
  let t = utf8(text)
  c_widget_append_option(handles.resolve(h).0, t, t.length())
}

///|
pub fn native_widget_set_selected(
  h : @moonui.NativeHandle,
  index : Int32,
) -> Unit raise @moonui.UiError {
  c_widget_set_selected(handles.resolve(h).0, index)
}

///|
pub fn native_widget_selected(
  h : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_widget_selected(handles.resolve(h).0)
}

///|
pub fn native_control_attach(
  window : @moonui.NativeHandle,
  child : @moonui.NativeHandle,
) -> Unit raise @moonui.UiError {
  c_control_attach(handles.resolve(window).0, handles.resolve(child).0)
}

///|
pub fn native_control_set_bounds(
  child : @moonui.NativeHandle,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
) -> Unit raise @moonui.UiError {
  c_control_set_bounds(handles.resolve(child).0, x, y, width, height)
}

///|
pub fn native_control_detach(
  child : @moonui.NativeHandle,
) -> Unit raise @moonui.UiError {
  c_control_detach(handles.resolve(child).0)
}

///|
/// T74：把 child 挂进容器控件的文档区（C 侧 addSubview 到 documentView）。
pub fn native_container_attach(
  container : @moonui.NativeHandle,
  child : @moonui.NativeHandle,
) -> Unit raise @moonui.UiError {
  c_container_attach(handles.resolve(container).0, handles.resolve(child).0)
}

///|
/// T74：滚动视口的滚动行程（内容完整尺寸）。Core 侧传的是逻辑尺寸，
/// 这里按视口自己的缩放换成物理像素再进 C。
pub fn native_scroll_set_content(
  scroll : @moonui.NativeHandle,
  axis : @moonui.Axis,
  size : @moonui.LogicalSize,
) -> Unit raise @moonui.UiError {
  let p = scale_of_widget(scroll).to_physical_size(size)
  let code = match axis {
    @moonui.Vertical => 0
    @moonui.Horizontal => 1
  }
  c_scroll_set_content(handles.resolve(scroll).0, code, p.width, p.height)
}

///|
/// T258：读回滚动视口纵向滚动条是否开启（1 / 0）。内容装得下视口时
/// scroller 应被关掉（不预留轨道），删掉 moonui_native_scroll_set_content 里
/// 的 0.5pt 余量判断会让这条判据红——它就是这条回归闸的被测面。
pub fn native_scroll_has_vertical_scroller(
  scroll : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_scroll_has_vertical_scroller(handles.resolve(scroll).0)
}

///|
/// T413：常驻滚动条轨道宽。Core 侧传逻辑像素，这里按视口缩放换成物理像素。
pub fn native_scroll_set_gutter(
  scroll : @moonui.NativeHandle,
  axis : @moonui.Axis,
  width : Double,
) -> Unit raise @moonui.UiError {
  let s = scale_of_widget(scroll).normalized()
  let pw = s.to_physical_size(@moonui.LogicalSize::{ width, height: 0.0, }).width
  let code = match axis {
    @moonui.Vertical => 0
    @moonui.Horizontal => 1
  }
  c_scroll_set_gutter(handles.resolve(scroll).0, code, pw)
}

///|
pub fn native_control_raise(
  child : @moonui.NativeHandle,
) -> Unit raise @moonui.UiError {
  c_control_raise(handles.resolve(child).0)
}

///|
pub fn native_control_z_index(
  child : @moonui.NativeHandle,
) -> Int32 raise @moonui.UiError {
  c_control_z_index(handles.resolve(child).0)
}

///|
/// 焦点链（`T29`）：Core 声明的整份链推给后端。`chain` 是声明顺序的 owner 指针
/// 列表，序列化成空格分隔的十进制文本过 FFI（MoonBit 过不来数组，和 libui 那份
///（`T82` 删）同一招）。这只窗口的 Tab 遍历从此按链走（链尾回链头），不再跟 z-order。
pub fn native_set_focus_chain(
  window : @moonui.NativeHandle,
  chain : Array[@moonui.NativeHandle],
) -> Unit raise @moonui.UiError {
  let mut parts = ""
  for i, h in chain {
    if i > 0 {
      parts = parts + " "
    }
    parts = parts + handles.resolve(h).0.to_string()
  }
  let ids = utf8(parts)
  @native-abi.check_two_stage_rc(
    c_set_focus_chain(handles.resolve(window).0, ids, ids.length()),
    "焦点链装不进去：窗口不在后端登记表里",
    "焦点链装不进去：链里有 owner 换不出原生 view",
  )
}

///|
/// 语义下发（`T41`）。0 = 成功，负数 = 失败（控件没有对应的原生 view 之类）。
pub fn native_set_widget_accessibility(
  h : @moonui.NativeHandle,
  role : Int32,
  label : String,
  desc : String,
  state : Int32,
) -> Unit raise @moonui.UiError {
  let l = utf8(label)
  let d = utf8(desc)
  let rc = c_set_widget_accessibility(
    handles.resolve(h).0,
    role,
    l,
    l.length(),
    d,
    d.length(),
    state,
  )
  if rc != 0 {
    raise @moonui.OperationFailed("无障碍语义下发失败")
  }
}

///|
// ---- 剪贴板 / 对话框 / 文件面板 / 菜单栏 / 应用图标（T76，§48-18/19/20、§26）----
//
// 五组入口的 ABI 契约都在 adapter.h；MoonBit 这一层和 ../libui-common/ffi.mbt
//（`T82` 删）的同名函数逐字相同——分叉只在 C（这边 adapter_native.m 直写
// AppKit，libui 那侧的 adapter_macos.m 落到同一组系统调用），§47 的"分叉只到
// C 为止"在这里就是两份 MoonBit 的复制体。下面的注释只写本侧特有的那几句，
// 其余理由原在 libui 那份的注释里，随那份文件一并删了。
extern "c" fn c_clipboard_text() -> Bytes = "moonui_native_clipboard_text"

///|
#borrow(text)
extern "c" fn c_clipboard_set_text(text : Bytes, text_len : Int32) -> Int32 = "moonui_native_clipboard_set_text"

///|
#borrow(png)
extern "c" fn c_clipboard_set_png(png : Bytes, png_len : Int32) -> Int32 = "moonui_native_clipboard_set_png"

///|
#borrow(title, text)
extern "c" fn c_dialog_message(
  title : Bytes,
  title_len : Int32,
  text : Bytes,
  text_len : Int32,
) -> Int32 = "moonui_native_dialog_message"

///|
#borrow(title, text)
extern "c" fn c_dialog_confirm(
  title : Bytes,
  title_len : Int32,
  text : Bytes,
  text_len : Int32,
) -> Int32 = "moonui_native_dialog_confirm"

///|
#borrow(title)
extern "c" fn c_open_file(title : Bytes, title_len : Int32) -> Int32 = "moonui_native_open_file"

///|
#borrow(title, default_name)
extern "c" fn c_save_file(
  title : Bytes,
  title_len : Int32,
  default_name : Bytes,
  default_name_len : Int32,
) -> Int32 = "moonui_native_save_file"

///|
#borrow(title)
extern "c" fn c_select_folder(title : Bytes, title_len : Int32) -> Int32 = "moonui_native_select_folder"

///|
extern "c" fn c_file_dialog_path() -> Bytes = "moonui_native_file_dialog_path"

///|
/// 装整棵原生菜单。`tree` 是下面 `menu_tree` 打包出来的字节串（格式在 adapter.h），
/// 回调带一个 Core 的菜单项 id。
#borrow(tree)
extern "c" fn c_set_menu_bar(
  tree : Bytes,
  tree_len : Int32,
  call_closure : FuncRef[((Int32) -> Unit, Int32) -> Unit],
  closure : (Int32) -> Unit,
) -> Int32 = "moonui_native_set_menu_bar"

///|
extern "c" fn c_menu_item_set_checked(id : Int32, checked : Int32) -> Int32 = "moonui_native_menu_item_set_checked"

///|
/// 设置应用图标（§26）。`name` 是不带扩展名的 stem，平台各自补后缀。
#borrow(name)
extern "c" fn c_set_app_icon(name : Bytes, name_len : Int32) -> Int32 = "moonui_native_set_app_icon"

///|
/// 应用显示名（`T205`）：应用菜单顶名与渲染名（mac），Windows 收下但无处显示。
#borrow(name)
extern "c" fn c_set_app_name(name : Bytes, name_len : Int32) -> Int32 = "moonui_native_set_app_name"

///|
/// Dock / 任务栏图标（`T466`）：`on = false` 让本进程成为不上托盘的辅助应用。
extern "c" fn c_set_dock_visible(on : Int32) -> Int32 = "moonui_native_set_dock_visible"

///|
extern "c" fn c_auto_dismiss_dialog(ms : Int32, index : Int32) -> Int32 = "moonui_native_auto_dismiss_dialog"

///|
#borrow(path)
extern "c" fn c_auto_answer_file_dialog(
  ms : Int32,
  path : Bytes,
  path_len : Int32,
  accept : Int32,
) -> Int32 = "moonui_native_auto_answer_file_dialog"

///|
extern "c" fn c_menu_click_item(id : Int32) -> Int32 = "moonui_native_menu_click_item"

///|
extern "c" fn c_menu_dump() -> Bytes = "moonui_native_menu_dump"

///|
extern "c" fn c_menu_tops_dump() -> Bytes = "moonui_native_menu_tops_dump"

///|
/// 只给测试用：读回 LaunchServices 眼里的显示名（mac 专用，Windows 返回空）。
extern "c" fn c_ls_name_dump() -> Bytes = "moonui_native_ls_name_dump"

///|
/// 菜单树打包：字符串写成"i32 字节数 + UTF-8 内容、不带 NUL"（§29 的进 C 形态）。
fn menu_put_str(buf : @buffer.Buffer, s : String) -> Unit {
  let b = utf8(s)
  buf.write_int_le(b.length())
  buf.write_bytesview(b)
}

///|
fn menu_put_byte(buf : @buffer.Buffer, v : Int32) -> Unit {
  buf.write_byte(v.to_byte())
}

///|
fn menu_put_bool(buf : @buffer.Buffer, v : Bool) -> Unit {
  menu_put_byte(buf, bool_to_c(v))
}

///|
fn menu_role_byte(role : @moonui.MenuRole) -> Int32 {
  match role {
    @moonui.Normal => 0
    @moonui.Check => 1
    @moonui.Radio => 2
  }
}

///|
/// 修饰键压成一个字节：bit0 ctrl、bit1 alt、bit2 shift、bit3 meta（adapter.h）。
fn menu_mods_byte(sc : @moonui.Shortcut) -> Int32 {
  let m = bool_to_c(sc.ctrl) + bool_to_c(sc.alt) * 2
  let m2 = bool_to_c(sc.shift) * 4 + bool_to_c(sc.meta) * 8
  m + m2
}

///|
fn menu_put_nodes(
  buf : @buffer.Buffer,
  nodes : Array[@moonui.MenuNode],
) -> Unit {
  for n in nodes {
    match n {
      @moonui.Item(item) => {
        menu_put_byte(buf, 0)
        menu_put_str(buf, item.label)
        buf.write_int_le(item.id)
        menu_put_byte(buf, menu_role_byte(item.role))
        menu_put_bool(buf, item.checked)
        menu_put_bool(buf, item.enabled)
        match item.shortcut {
          None => menu_put_byte(buf, 0)
          Some(sc) => {
            menu_put_byte(buf, 1)
            menu_put_byte(buf, menu_mods_byte(sc))
            menu_put_str(buf, sc.key)
          }
        }
      }
      @moonui.Separator => menu_put_byte(buf, 1)
      @moonui.Submenu(label, children) => {
        menu_put_byte(buf, 2)
        menu_put_str(buf, label)
        buf.write_int_le(children.length())
        menu_put_nodes(buf, children)
      }
    }
  }
}

///|
/// 把 Core 那棵菜单树打包成 adapter.h「菜单栏」一段说的那段字节。
///
/// 布局和 adapter.h 的说明是同一件事的两个副本，两份 C 的解析器也都照它写：改一处就得
/// 几处一起动，否则不会崩，只会「装得上但装错了」——菜单和 Core 想的不一样，那比崩难查。
/// libui 那侧的 macos_test（`T82` 删）曾是一只钉子；现在本侧与 Windows 半的
/// native_test 各断言一次 dump，钉子全对同一张布局。
fn menu_tree(bar : @moonui.MenuBar) -> Bytes {
  let buf = @buffer.Buffer()
  menu_put_byte(buf, 1)
  let menus = bar.menus()
  buf.write_int_le(menus.length())
  for m in menus {
    menu_put_str(buf, m.title())
    let nodes = m.nodes()
    buf.write_int_le(nodes.length())
    menu_put_nodes(buf, nodes)
  }
  buf.to_bytes()
}

///|
/// 读文本剪贴板（§23）。空 bytes = 现在读不到文本，统一成 `None`。
pub fn native_clipboard_text() -> String? {
  let b = c_clipboard_text()
  if b.length() == 0 {
    None
  } else {
    Some(@utf8.decode_lossy(b))
  }
}

///|
/// 写文本剪贴板。两个失败码都变成带原因的 `OperationFailed`（§33）。
pub fn native_clipboard_set_text(text : String) -> Unit raise @moonui.UiError {
  let t = utf8(text)
  @native-abi.check_two_stage_rc(
    c_clipboard_set_text(t, t.length()),
    "剪贴板打不开，可能有别的进程正占着它",
    "剪贴板拿住了但没写进去",
  )
}

///|
/// 写图片剪贴板（`T432`）：PNG 字节进系统剪贴板，下游应用粘出来就是这张图。
///
/// 为什么收 PNG 而不是收位图：三平台的落点各不相同（mac 是
/// `NSPasteboardTypePNG`、Windows 转 CF_DIB、Linux 交 `GdkTexture`），
/// 但它们共同的上游都是这份 PNG；壳侧从抓屏到标注本来就一路是 PNG，收
/// 这个形状不需要再定义一套中间位图。
///
/// 失败码分三档：`-1` 拿不到剪贴板、`-2` 拿住了没写进去（PNG 解不开也归这
/// 一档——对调用方都是"这次没成"）、`-3` 本平台没接。`-3` 单独成档是为了
/// 别让"平台不支持"伪装成一次偶发失败。
pub fn native_clipboard_set_png(png : Bytes) -> Unit raise @moonui.UiError {
  let rc = c_clipboard_set_png(png, png.length())
  if rc == 0 {
    return
  }
  if rc == -1 {
    raise @moonui.OperationFailed(
      "剪贴板打不开，可能有别的进程正占着它",
    )
  } else if rc == -3 {
    raise @moonui.OperationFailed("这个平台的图片剪贴板还没接")
  } else {
    raise @moonui.OperationFailed("剪贴板拿住了但图没写进去")
  }
}

///|
/// 弹一只只带"确定"的消息框（§24）。同步阻塞到用户把它关掉为止。
pub fn native_dialog_message(
  title : String,
  text : String,
) -> Unit raise @moonui.UiError {
  let t = utf8(title)
  let s = utf8(text)
  @native-abi.check_two_stage_rc(
    c_dialog_message(t, t.length(), s, s.length()),
    "消息框的文案没能交给系统",
    "消息框没弹出来",
  )
}

///|
/// 弹一只"是/否"确认框，`true` = 用户选了"是"（§24）。0 是"用户没同意"（答案），
/// 负数是"弹都没弹出来"（故障），两条路分开。
pub fn native_dialog_confirm(
  title : String,
  text : String,
) -> Bool raise @moonui.UiError {
  let t = utf8(title)
  let s = utf8(text)
  @native-abi.dialog_answer_rc(
    c_dialog_confirm(t, t.length(), s, s.length()),
    "确认框的文案没能交给系统",
    "确认框没弹出来",
  )
}

///|
/// 取走刚选中的路径（adapter.h 的取走语义）。空 bytes 当 `None`。
fn file_dialog_result() -> String? {
  let b = c_file_dialog_path()
  if b.length() == 0 {
    None
  } else {
    Some(@utf8.decode_lossy(b))
  }
}

///|
/// 打开文件面板（§24）。`Some(path)` = 用户选了；`None` = 用户取消；真失败 `raise`。
pub fn native_open_file(title : String) -> String? raise @moonui.UiError {
  let t = utf8(title)
  if @native-abi.dialog_answer_rc(
      c_open_file(t, t.length()),
      "文件面板的标题没能交给系统",
      "文件面板没弹出来",
    ) {
    file_dialog_result()
  } else {
    None
  }
}

///|
/// 保存文件面板（§24）。`default_name` 是文件名栏里预填的字；返回值同
/// `native_open_file`。
pub fn native_save_file(
  title : String,
  default_name : String,
) -> String? raise @moonui.UiError {
  let t = utf8(title)
  let d = utf8(default_name)
  if @native-abi.dialog_answer_rc(
      c_save_file(t, t.length(), d, d.length()),
      "保存面板的标题或默认名没能交给系统",
      "保存面板没弹出来",
    ) {
    file_dialog_result()
  } else {
    None
  }
}

///|
/// 选文件夹面板（§24）。返回值同 `native_open_file`。
pub fn native_select_folder(title : String) -> String? raise @moonui.UiError {
  let t = utf8(title)
  if @native-abi.dialog_answer_rc(
      c_select_folder(t, t.length()),
      "文件夹面板的标题没能交给系统",
      "文件夹面板没弹出来",
    ) {
    file_dialog_result()
  } else {
    None
  }
}

///|
/// 装整棵菜单栏（§25 / §48-20）。`on_click` 收到的是原生派发回来的 Core 菜单项 id，
/// 由 `NativeBackend` 把它变成 `MenuSelect` 事件。-1 是"树读不懂"（我们自己的 bug，
/// 不许咽下去），-2 是"还没初始化"。
pub fn native_set_menu_bar(
  bar : @moonui.MenuBar,
  on_click : (Int32) -> Unit,
) -> Unit raise @moonui.UiError {
  let tree = menu_tree(bar)
  @native-abi.check_two_stage_rc(
    c_set_menu_bar(tree, tree.length(), fn(f, id) { f(id) }, on_click),
    "菜单栏没装上：打包出来的树和 adapter.h 的布局对不上",
    "原生主菜单还不存在（还没初始化）",
  )
}

///|
/// 设置应用图标（§26）。`name` 是不带扩展名的 stem：C 侧各自补 `.png` / `.ico`。
pub fn native_set_app_icon(name : String) -> Unit raise @moonui.UiError {
  @native-abi.check_two_stage_rc(
    c_set_app_icon(utf8(name), name.length()),
    "图标文件读不出来（路径不对或格式不受支持）：\{name}",
    "原生应用对象还不存在（还没初始化）",
  )
}

///|
/// 应用显示名（`T205`）：应用菜单顶名、「退出 <名>」文案与菜单栏渲染名。
/// init 前后都能调。空串没意义（渲不出空菜单名），按参数错报。
pub fn native_set_app_name(name : String) -> Unit raise @moonui.UiError {
  if name.length() == 0 {
    raise @moonui.OperationFailed("应用名不能为空")
  }
  match c_set_app_name(utf8(name), name.length()) {
    0 => ()
    _ =>
      raise @moonui.OperationFailed(
        "应用名收不下来（参数不可读）",
      )
  }
}

///|
/// Dock / 任务栏图标（`T466`）。`on = false` 是"不上托盘的辅助应用"：
/// mac 摘 Dock 图标（辅助应用形态），Windows 给窗口加 `WS_EX_TOOLWINDOW`，
/// Linux 只有 X11 能请求跳过任务栏（Wayland 由 compositor 决定，协议不提供）。
///
/// **init 之前也能调**（`T469` 补修⑧）：那时只记意图，init / 建窗按它落地——
/// 这是"启动就不要 Dock 图标、且不闪一下"的唯一路径。已 init 之后随时可切，
/// 已上屏的窗也会跟着变（mac）；Windows 的 `WS_EX_TOOLWINDOW` 是逐窗口样式，
/// 已建的窗逐个补/摘。
pub fn native_set_dock_visible(on : Bool) -> Unit raise @moonui.UiError {
  match c_set_dock_visible(bool_to_c(on)) {
    0 => ()
    _ =>
      raise @moonui.OperationFailed(
        "Dock/任务栏形态设置失败（-3 = 本平台没有这个概念）",
      )
  }
}

///|
/// 测试探针：当下 activation policy 类别（mac）。0 = Regular、1 = Accessory、
/// 2 = Prohibited、-1 = 还没 init、-3 = 本平台没有这个概念。
extern "c" fn c_app_activation_policy() -> Int32 = "moonui_native_app_activation_policy"

///|
pub fn native_app_activation_policy() -> Int32 {
  c_app_activation_policy()
}

///|
/// 把 Core 改掉的勾选态推给当下那棵原生菜单（§25）。报 -1 必须变成错误而不是
/// 静悄悄什么都不做。文案和 `MockBackend` 的同名实现一致，headless 与真窗口两侧
/// 钉的是同一句话。
pub fn native_menu_item_set_checked(
  id : Int32,
  checked : Bool,
) -> Unit raise @moonui.UiError {
  match c_menu_item_set_checked(id, bool_to_c(checked)) {
    0 => ()
    _ =>
      raise @moonui.OperationFailed(
        "菜单项 \{id} 不在已安装的菜单栏里",
      )
  }
}

///|
/// 装好"ms 毫秒之后按下下一个对话框的第 index 个按钮"（0 = 第一只、1 = 否）。
/// 只给测试用：对话框同步阻塞，不在调用之前把"用户会按哪个"安排好，调用方就
/// 永远回不来。一次性的。返回 0 = 已装好，-1 = index 越界。
pub fn native_auto_dismiss_dialog(ms : Int32, index : Int32) -> Int32 {
  c_auto_dismiss_dialog(ms, index)
}

///|
/// 等价于"用户在 ms 毫秒之后对下一个文件面板按 接受（面板已经停在 path 上）/ 取消
/// （`accept` = false，此时 path 传空串）"。只给测试用。一次性的。
/// 返回 0 = 已装好，-1 = 接受但 path 为空（这条 ABI 见 adapter.h）。
pub fn native_auto_answer_file_dialog(
  ms : Int32,
  path : String,
  accept : Bool,
) -> Int32 {
  let p = utf8(path)
  c_auto_answer_file_dialog(ms, p, p.length(), if accept { 1 } else { 0 })
}

///|
/// 等价于"用户在原生菜单里点了 id 这一项"。只给测试用：真实点击由原生菜单自己
/// 报回来。0 = 已派发，-1 = 没这个 id，-2 = 有这一项但它是禁用的。
pub fn native_menu_click_item(id : Int32) -> Int32 {
  c_menu_click_item(id)
}

///|
/// 原生菜单当下的快照，格式在 adapter.h 的 `moonui_native_menu_dump` 那一段。只给测试用。
/// 空串 = 还没装过菜单。
pub fn native_menu_dump() -> String {
  @utf8.decode_lossy(c_menu_dump())
}

///|
/// 原生主菜单**全部顶**的标题（不过滤默认顶），";" 连接（`T205`）。只给测试用。
/// 空串 = 还没建过主菜单。
pub fn native_menu_tops_dump() -> String {
  @utf8.decode_lossy(c_menu_tops_dump())
}

///|
/// 只给测试用（`T205`）：LaunchServices 眼里的当前显示名——渲染名管线的观测点。
/// 空串 = 没设过名或私有符号解析不到。
pub fn native_ls_name_dump() -> String {
  @utf8.decode_lossy(c_ls_name_dump())
}

// ---- worker 与跨线程投递（`T85①`）----

///|
/// worker 投递原语（`T85①`，契约见 adapter.h 的 worker 段注）：一个 extern 装两对
/// trampoline 闭包（可行性由 /tmp 探针与 tests/ffi 同形探针钉过）——work 对在
/// 平台线程执行，land 对在 UI 线程执行。返回 0 = 线程起了，-1 = 起不来。
extern "c" fn c_worker_run(
  work_call : FuncRef[(() -> Unit) -> Unit],
  work : () -> Unit,
  land_call : FuncRef[(() -> Unit) -> Unit],
  land : () -> Unit,
) -> Int32 = "moonui_native_worker_run"

///|
/// `T85①`：worker 与跨线程投递。`work` 在平台线程执行（**不许 raise**——异常跨
/// C 帧未定义，控件回调那几条同一条纪律；worker 侧失败由调用方在闭包内部兜住）；
/// `land` 在主循环泵消息时被投回 UI 线程，落地动作是 `app.post(land)`——外来
/// 投递经投递原语变成 UI 线程投递，§27 的队列依旧只被 UI 线程碰（§47 风险 3
/// 的收口），任务本体失败仍走既有语义（run_posted 的 raise 结束循环）。
pub fn[B] worker_run(
  app : @moonui.App[B],
  work : () -> Unit,
  land : () -> Unit raise @moonui.UiError,
) -> Unit raise @moonui.UiError {
  if c_worker_run(fn(f) { f() }, work, fn(f) { f() }, fn() { app.post(land) }) !=
    0 {
    raise @moonui.OperationFailed("worker 线程没能起跑")
  }
}

// ---- 输入法组合事件源（`T85②`）----

///|
/// 进程级组合监听（`T85②`，契约见 adapter.h 的 IME 段注）：通知不带内容，
/// 相位/target/组合串三样由通知后的读口当场取。
extern "c" fn c_on_ime(
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_on_ime"

///|
extern "c" fn c_ime_target() -> Int64 = "moonui_native_ime_target"

///|
extern "c" fn c_ime_phase() -> Int32 = "moonui_native_ime_phase"

///|
extern "c" fn c_ime_text() -> Bytes = "moonui_native_ime_text"

///|
/// 装进程级组合监听。0 = 装上了，-1 = 槽位用满。
pub fn native_on_ime(handler : () -> Unit) -> Unit raise @moonui.UiError {
  if c_on_ime(fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生组合事件源没能装上")
  }
}

///|
/// 组合当下的 target（我们的控件指针或 0）。
pub fn native_ime_target() -> Int64 {
  c_ime_target()
}

///|
/// 组合相位：0 = 开始、1 = 进行、2 = 结束（adapter.h 的编码）。
pub fn native_ime_phase() -> Int32 {
  c_ime_phase()
}

///|
/// 当下的组合串（UTF-8）。开始/结束通知是空串，进行通知是标记串。
pub fn native_ime_text() -> String {
  @utf8.decode_lossy(c_ime_text())
}

// ---- 窗口态（`T86②`）----

///|
extern "c" fn c_window_set_minimized(w : Int64, v : Int32) -> Unit = "moonui_native_window_set_minimized"

///|
extern "c" fn c_window_set_maximized(w : Int64, v : Int32) -> Unit = "moonui_native_window_set_maximized"

///|
extern "c" fn c_window_state(w : Int64) -> Int32 = "moonui_native_window_state"

///|
/// 最小化/最大化下发（`T86②`）。位运算照 §47 的那条规矩拆（MoonBit 侧
/// 用 % 与 / 不写位运算符，键盘那批立的）：bit0 = 最小化、bit1 = 最大化。
pub fn native_window_set_minimized(
  h : @moonui.NativeHandle,
  v : Bool,
) -> Unit raise @moonui.UiError {
  c_window_set_minimized(handles.resolve(h).0, bool_to_c(v))
}

///|
pub fn native_window_set_maximized(
  h : @moonui.NativeHandle,
  v : Bool,
) -> Unit raise @moonui.UiError {
  c_window_set_maximized(handles.resolve(h).0, bool_to_c(v))
}

///|
/// 读回当下的窗口态（`T86②`）："读当下态"而非推送式，持久化（`T86⑦`）问一次
/// 拿一份快照。原生层是唯一事实来源，Core 不缓存。
pub fn native_window_state(
  h : @moonui.NativeHandle,
) -> @moonui.WindowState raise @moonui.UiError {
  @native-abi.window_state_of_bits(c_window_state(handles.resolve(h).0))
}

// ---- 控件级右键上下文菜单（`T86①`）----

///|
/// 弹上下文菜单（`T86①`）：树是 `menu_tree` 打包的同一棵（与 `set_menu_bar`
/// 共用打包/解析底座），展示在按下右键的控件上方、鼠标当下的位置；选中的
/// 解析发生在弹窗的同步嵌套循环内（落地注记见 trait 方法）。
#borrow(tree)
extern "c" fn c_show_context_menu(
  tree : Bytes,
  tree_len : Int32,
  call_closure : FuncRef[((Int32) -> Unit, Int32) -> Unit],
  closure : (Int32) -> Unit,
) -> Int32 = "moonui_native_show_context_menu"

///|
/// 弹一份上下文菜单（`T86①`）。`on_click` 在弹窗阻塞期间被选中项回调——
/// 勾选态改在 Core、回调当场跑（沿 `T22` 现账；回调里的异常由闭包内部兜住，
/// 异常跨 C 帧未定义）。返回码：0 = 弹过（用户选了或点了空白关掉）；
/// -1 = 树不合法；-2 = 没有可以弹菜单的窗口。
pub fn native_show_context_menu(
  bar : @moonui.MenuBar,
  on_click : (Int32) -> Unit,
) -> Unit raise @moonui.UiError {
  let tree = menu_tree(bar)
  @native-abi.check_two_stage_rc(
    c_show_context_menu(tree, tree.length(), fn(f, id) { f(id) }, on_click),
    "上下文菜单没弹出来：打包出来的树和 adapter.h 的布局对不上",
    "没有可以弹出上下文菜单的窗口",
  )
}

// ---- 文件拖入（`T86③` 第一期档案，mac 半）----

///|
/// 文件拖入监听（`T86③`）：进程一份，通知不带内容，target/paths 当场读回
/// （与键盘/组合监听同一条形状）。Windows 半欠 IDropTarget（欠账挂报告），
/// 那侧的实现返回 -1，装不上。
extern "c" fn c_on_file_drop(
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_on_file_drop"

///|
extern "c" fn c_file_drop_target() -> Int64 = "moonui_native_file_drop_target"

///|
extern "c" fn c_file_drop_paths() -> Bytes = "moonui_native_file_drop_paths"

///|
/// 装文件拖入监听（`T86③`）。0 = 装上了，-1 = 平台没接（Windows 半）。
pub fn native_on_file_drop(handler : () -> Unit) -> Unit raise @moonui.UiError {
  if c_on_file_drop(fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed(
      "文件拖入事件源没能装上（平台未接）",
    )
  }
}

///|
/// 从打包 bytes 里读小端 i32。长度不足按 0 处理（坏包顶多丢一条事件）。
fn packed_i32_at(b : Bytes, pos : Int32) -> Int32 {
  let mut v = 0
  for i = 0; i < 4; i = i + 1 {
    if pos + i < b.length() {
      v = v + b.at(pos + i).to_int() * (1 << (8 * i))
    }
  }
  v
}

///|
/// 接住拖入的那只窗口（我们的窗口指针或 0，MoonBit 侧据此丢弃）。
pub fn native_file_drop_target() -> Int64 {
  c_file_drop_target()
}

///|
/// 拖入的路径数组：打包布局 `i32 count, count × (i32 字节数, UTF-8 内容)`，
/// 顺序是平台层给的原样。坏包（长度对不上）就地截断——拖入一条坏事件不该
/// 挂掉循环。
pub fn native_file_drop_paths() -> Array[String] {
  let b = c_file_drop_paths()
  let out : Array[String] = []
  let len = b.length()
  let mut pos = 0
  if len >= 4 {
    let count = packed_i32_at(b, 0)
    pos = 4
    let mut i = 0
    while i < count {
      i = i + 1
      if pos + 4 > len {
        break
      }
      let n = packed_i32_at(b, pos)
      pos = pos + 4
      if n < 0 || pos + n > len {
        break
      }
      let buf = @buffer.Buffer()
      buf.write_bytesview(b.clamped_view(start=pos, end=pos + n))
      out.push(@utf8.decode_lossy(buf.to_bytes()))
      pos = pos + n
    }
  }
  out
}

// ---- Image 控件与资源加载（`T86⑤`，解码归平台）----

///|
#borrow(path)
extern "c" fn c_image_set_path(
  c : Int64,
  path : Bytes,
  path_len : Int32,
) -> Int32 = "moonui_native_image_set_path"

///|
#borrow(data)
extern "c" fn c_image_set_data(
  c : Int64,
  data : Bytes,
  data_len : Int32,
) -> Int32 = "moonui_native_image_set_data"

///|
/// 按路径装图像源（`T86⑤`）。0 = 装上了；-1 = 解码失败（路径不存在或格式
/// 平台不认，§33 调用方错）；-2 = 句柄不指 Image 控件。
pub fn native_image_set_path(
  h : @moonui.NativeHandle,
  path : String,
) -> Unit raise @moonui.UiError {
  let p = utf8(path)
  @native-abi.check_two_stage_rc(
    c_image_set_path(handles.resolve(h).0, p, p.length()),
    "图像读不出来（路径不对或格式不受支持）：\{path}",
    "图像源装不进去：句柄不指 Image 控件",
  )
}

///|
/// 按字节装图像源（`T86⑤`）。返回码同上。
pub fn native_image_set_data(
  h : @moonui.NativeHandle,
  data : Bytes,
) -> Unit raise @moonui.UiError {
  @native-abi.check_two_stage_rc(
    c_image_set_data(handles.resolve(h).0, data, data.length()),
    "图像解码失败（数据不是平台认得的编码格式）",
    "图像源装不进去：句柄不指 Image 控件",
  )
}

///|
extern "c" fn c_image_probe(c : Int64) -> Int64 = "moonui_native_image_probe"

///|
extern "c" fn c_image_set_fit(c : Int64, fit : Int32) -> Int32 = "moonui_native_image_set_fit"

///|
/// 设图像的适配模式（`T338`）。0 = 装上了；-1 = 该模式平台不支持（mac 的
/// `Cover`、Windows 的全族——adapter.h 契约）；-2 = 句柄不指 Image 控件。
pub fn native_image_set_fit(
  h : @moonui.NativeHandle,
  fit : Int32,
) -> Unit raise @moonui.UiError {
  @native-abi.check_two_stage_rc(
    c_image_set_fit(handles.resolve(h).0, fit),
    "该平台不支持这个图像适配模式",
    "适配模式装不进去：句柄不指 Image 控件",
  )
}

///|
/// 图像控件的探针（`T91⑤`）：`image_set_*` 的返回码只说"装上了"，这里问原生
/// 控件自己——装进去的是不是真位图、像素多大（打包见 adapter.h：bit0 有没有
/// 图、8..23 位宽、32..47 位高；`T236` 订正位域注释）。-1 = 句柄不指 Image 控件。
pub fn native_image_probe(
  h : @moonui.NativeHandle,
) -> (Bool, Int32, Int32) raise @moonui.UiError {
  let bits = c_image_probe(handles.resolve(h).0)
  if bits < 0L {
    raise @moonui.OperationFailed("图像探针：句柄不指 Image 控件")
  }
  @native-abi.unpack_image_probe(bits)
}

// ---- 系统托盘与通知（`T86⑥`）----

///|
#borrow(name)
extern "c" fn c_tray_set_icon(name : Bytes, name_len : Int32) -> Int32 = "moonui_native_tray_set_icon"

///|
/// 装托盘菜单（`T86⑥`）：树沿 `menu_tree` 同一套打包；选中的解析发生在
/// AppKit 自己的菜单追踪循环内（同 `T86①`），勾选态不回推原生（下一次装树
/// 照新快照画，落地注记）。
#borrow(tree)
extern "c" fn c_tray_set_menu(
  tree : Bytes,
  tree_len : Int32,
  call_closure : FuncRef[((Int32) -> Unit, Int32) -> Unit],
  closure : (Int32) -> Unit,
) -> Int32 = "moonui_native_tray_set_menu"

///|
#borrow(title, body)
extern "c" fn c_notify(
  title : Bytes,
  title_len : Int32,
  body : Bytes,
  body_len : Int32,
) -> Int32 = "moonui_native_notify"

///|
/// 托盘图标（`T86⑥`）。0 = 装上了；-1 = 图标文件读不出来；-2 = 还没初始化。
pub fn native_tray_set_icon(name : String) -> Unit raise @moonui.UiError {
  @native-abi.check_two_stage_rc(
    c_tray_set_icon(utf8(name), name.length()),
    "托盘图标文件读不出来（路径不对或格式不受支持）：\{name}",
    "原生托盘还不存在（还没初始化）",
  )
}

///|
/// 托盘菜单（`T86⑥`）。0 = 装上了；-1 = 树不合法；-2 = 还没初始化。
pub fn native_tray_set_menu(
  bar : @moonui.MenuBar,
  on_click : (Int32) -> Unit,
) -> Unit raise @moonui.UiError {
  let tree = menu_tree(bar)
  @native-abi.check_two_stage_rc(
    c_tray_set_menu(tree, tree.length(), fn(f, id) { f(id) }, on_click),
    "托盘菜单没装上：打包出来的树和 adapter.h 的布局对不上",
    "原生托盘还不存在（还没初始化）",
  )
}

///|
/// 系统通知（`T86⑥`）。0 = 投递请求交出去了（投递本身异步）；-1 = 文案没能
/// 交给系统；-2 = 还没初始化；-3 = 平台没接（无 bundle 的 CLI / 系统没有通知
/// 中心连接）。
pub fn native_notify(
  title : String,
  body : String,
) -> Unit raise @moonui.UiError {
  let t = utf8(title)
  let s = utf8(body)
  match c_notify(t, t.length(), s, s.length()) {
    0 => ()
    -1 => raise @moonui.OperationFailed("通知的文案没能交给系统")
    -3 =>
      raise @moonui.OperationFailed(
        "系统通知在这个进程形态下不可用（无 bundle）",
      )
    _ => raise @moonui.OperationFailed("通知中心还没初始化")
  }
}

///|
extern "c" fn c_tray_probe() -> Int64 = "moonui_native_tray_probe"

///|
/// 托盘探针（`T91⑥`）：托盘是进程级单例、不进句柄表，所以没有入参。返回
/// `(建起来了, 图标真装了, 菜单真挂了, 顶层菜单项数)`——读的都是原生对象自己
/// 的状态（打包见 adapter.h）。Windows 半的读回欠账同批（`T91⑥` 的 Win 侧）。
pub fn native_tray_probe() -> (Bool, Bool, Bool, Int32) {
  let bits = c_tray_probe()
  (
    bits % 2L == 1L,
    bits / 2L % 2L == 1L,
    bits / 4L % 2L == 1L,
    ((bits >> 8) % 65536L).to_int(),
  )
}

// ---- 进程级鼠标监听的 MoonBit 半（`T86①` 的右键事件源；ABI 在 adapter.h，
// `T39` 那批定的形状，`T82` 重链后 Windows 半的 C 一直在、mac 半本轮补右键那一支）----

///|
extern "c" fn c_on_mouse(
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_on_mouse"

///|
extern "c" fn c_mouse_target() -> Int64 = "moonui_native_mouse_target"

///|
/// 滚轮 target 改判用的第二本账（`T102` 第十二刀）：最近一次鼠标通知里
/// `hitTest` 算出的 owner 指针（0 = 空白或还没发生过事件）。与
/// `moonui_native_mouse_target` 的区别：target 恒是窗口（自绘半靠它认窗），
/// owner 才是真正被点中的控件。
extern "c" fn c_mouse_owner() -> Int64 = "moonui_native_mouse_owner"

///|
extern "c" fn c_mouse_kind_button() -> Int32 = "moonui_native_mouse_kind_button"

///|
extern "c" fn c_mouse_mods() -> Int32 = "moonui_native_mouse_mods"

///|
extern "c" fn c_mouse_pos() -> Int64 = "moonui_native_mouse_pos"

///|
extern "c" fn c_mouse_delta() -> Int64 = "moonui_native_mouse_delta"

///|
/// 装进程级鼠标监听（`T39` 的契约）。0 = 装上了，-1 = 槽位用满或平台没挂上。
pub fn native_on_mouse(handler : () -> Unit) -> Unit raise @moonui.UiError {
  if c_on_mouse(fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生鼠标事件源没能装上")
  }
}

///|
/// 这次鼠标事件命中的那个"我们的控件"指针（adapter 反查出的 owner）或 0。
pub fn native_mouse_target() -> Int64 {
  c_mouse_target()
}

///|
/// 同一次事件的 **hitTest owner**（`T102` 第十二刀），0 = 空白或还没有事件。
/// Windows 半恒 0：那边的 target 本来就落在命中控件上，不需要第二本账。
pub fn native_mouse_owner() -> Int64 {
  c_mouse_owner()
}

///|
/// kind * 8 + button（adapter.h 的鼠标编码）。
pub fn native_mouse_kind_button() -> Int32 {
  c_mouse_kind_button()
}

///|
extern "c" fn c_set_cursor(shape : Int32) = "moonui_native_set_cursor"

///|
/// 设进程级鼠标指针形状（`T380`，adapter.h 鼠标段的 0/1/2 表）：
/// 0 = 箭头、1 = 文本竖线、2 = 手型。自绘控件没有原生对象，AppKit/Win32
/// 不会替它换指针，只有调用方按命中账显式说。
pub fn native_set_cursor(shape : Int32) -> Unit {
  c_set_cursor(shape)
}

// ---- 平台 WebView（`T102` 第二十五刀；ABI 契约在 adapter.h WebView 段）----

///|
#borrow(source)
extern "c" fn c_webview_load(
  w : Int64,
  source : Bytes,
  source_len : Int32,
  is_html : Int32,
) -> Int32 = "moonui_native_webview_load"

///|
extern "c" fn c_on_webview(
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_on_webview"

///|
extern "c" fn c_webview_target() -> Int64 = "moonui_native_webview_target"

///|
extern "c" fn c_webview_phase() -> Int32 = "moonui_native_webview_phase"

///|
extern "c" fn c_webview_detail() -> Bytes = "moonui_native_webview_detail"

///|
/// 装平台 WebView 的导航生命周期监听。0 = 装上了（重复调用只换回调）；没有
/// 平台桥的后端报 -1（装不上静默缺席，与键鼠同一条规矩——那边控件都建不出
/// 来，监听没有服务对象）。
pub fn native_on_webview(handler : () -> Unit) -> Unit raise @moonui.UiError {
  if c_on_webview(fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("WebView 导航事件源没能装上")
  }
}

///|
/// 这次导航事件属于哪只 WebView（指针），0 = 没有事件。
pub fn native_webview_target() -> Int64 {
  c_webview_target()
}

///|
/// 导航相位：0 = Started、1 = Done、2 = Failed（adapter.h WebView 段的编码；
/// 表外的值 MoonBit 侧按 Done 兜——"不知道算不算完"最保守的一档是"完了"，
/// 等着下一条修正，比永远等不到一条 Started 配对诚实）。
pub fn native_webview_phase() -> Int32 {
  c_webview_phase()
}

///|
/// detail（UTF-8）：Failed 是平台错误文案，Started / Done 是本次 URL；
/// HTML 字符串加载没有 URL，是空串。
pub fn native_webview_detail() -> String {
  @utf8.decode_lossy(c_webview_detail())
}

///|
/// 装载：`is_html` false 装 URL、true 装 HTML 字符串。0 = 递进去了，-2 =
/// 目标不是我们的 WebView 或平台没有桥。
pub fn native_webview_load(
  h : @moonui.NativeHandle,
  source : String,
  is_html : Bool,
) -> Unit raise @moonui.UiError {
  let s = @utf8.encode(source)
  let flag : Int32 = if is_html { 1 } else { 0 }
  if c_webview_load(handles.resolve(h).0, s, s.length(), flag) != 0 {
    raise @moonui.OperationFailed(
      "WebView 装载失败（平台没有桥或目标不对）",
    )
  }
}

///|
/// 同一颗鼠标事件里的修饰键位（`T102` 第二十三刀）：bit0 ctrl、bit1 alt、
/// bit2 shift、bit3 meta（adapter.h 的编码，与 `native_key_modifiers`
/// 同一张表）。
pub fn native_mouse_mods() -> Int32 {
  c_mouse_mods()
}

///|
/// 客户区左上角为原点的物理像素，两个 int32 打包（高 32 位是 x）。
pub fn native_mouse_pos() -> (Int32, Int32) {
  unpack2(c_mouse_pos())
}

///|
/// 滚动增量，**逻辑像素**（C 已换算完，MoonBit 不许再除一次），两个 int32
/// 打包（高 32 位是 dx）。kind 不是 4 时是 (0, 0)。
pub fn native_mouse_delta() -> (Int32, Int32) {
  unpack2(c_mouse_delta())
}

// ---- 进程级触控板手势监听的 MoonBit 半（`T100`；ABI 在 adapter.h 手势段，
// 形状照鼠标段与键盘段：通知不带内容，四样当场读回——target / kind / phase /
// direction / value。手势量是小数，所以 value 那一格在 C 里定点成百万分之一，
// 这里除回来；其余三样都是小整数编码。----

///|
extern "c" fn c_on_gesture(
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_on_gesture"

///|
extern "c" fn c_gesture_target() -> Int64 = "moonui_native_gesture_target"

///|
extern "c" fn c_gesture_kind() -> Int32 = "moonui_native_gesture_kind"

///|
extern "c" fn c_gesture_phase() -> Int32 = "moonui_native_gesture_phase"

///|
extern "c" fn c_gesture_direction() -> Int32 = "moonui_native_gesture_direction"

///|
extern "c" fn c_gesture_value() -> Int64 = "moonui_native_gesture_value"

///|
/// 装进程级触控板手势监听（adapter.h 手势段注的契约）。0 = 装上了，
/// 非 0 = 平台没这套（Windows 恒 -1——`WM_GESTURE` 要 `SetGestureConfig`
/// 加逐窗口子类化，欠在那台机器上）。
pub fn native_on_gesture(handler : () -> Unit) -> Unit raise @moonui.UiError {
  if c_on_gesture(fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生手势事件源没能装上")
  }
}

///|
/// 这次手势命中的"我们的控件"指针（控件或窗口）或 0。
pub fn native_gesture_target() -> Int64 {
  c_gesture_target()
}

///|
/// 0 = 捏合、1 = 旋转、2 = 滑动。
pub fn native_gesture_kind() -> Int32 {
  c_gesture_kind()
}

///|
/// 0 = began、1 = changed、2 = ended、3 = cancelled。
pub fn native_gesture_phase() -> Int32 {
  c_gesture_phase()
}

///|
/// 0 = 左、1 = 右、2 = 上、3 = 下（只有滑动有意义）。
pub fn native_gesture_direction() -> Int32 {
  c_gesture_direction()
}

///|
/// 手势量：捏合是相对缩放增量、旋转是弧度。C 侧定点成百万分之一，
/// 这里除回来——除的是个整数，0.02 那一档回来仍是 0.02。
pub fn native_gesture_value() -> Double {
  c_gesture_value().to_double() / 1000000.0
}

// ---- 进程级键盘监听的 MoonBit 半（`T91` 移植；ABI 在 adapter.h 键盘段，
// `T39` 那批定的形状：通知不带内容，四样当场读回——target / is_down /
// modifiers / name。归属反查在 C 侧走焦点而不是坐标。----

///|
extern "c" fn c_on_key(
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_on_key"

///|
extern "c" fn c_key_target() -> Int64 = "moonui_native_key_target"

///|
extern "c" fn c_key_is_down() -> Int32 = "moonui_native_key_is_down"

///|
extern "c" fn c_key_modifiers() -> Int32 = "moonui_native_key_modifiers"

///|
extern "c" fn c_key_name() -> Bytes = "moonui_native_key_name"

///|
extern "c" fn c_focused_control(w : Int64) -> Int64 = "moonui_native_focused_control"

///|
extern "c" fn c_focus_control(w : Int64, c : Int64) -> Int32 = "moonui_native_focus_control"

///|
/// 装进程级键盘监听（adapter.h 键盘段注的契约——mac 半在按下前先问主菜单
/// 认不认领，Shift+Tab 拦下退一步）。0 = 装上了，-1 = 槽位用满。
pub fn native_on_key(handler : () -> Unit) -> Unit raise @moonui.UiError {
  if c_on_key(fn(f) { f() }, handler) != 0 {
    raise @moonui.OperationFailed("原生键盘事件源没能装上")
  }
}

///|
/// 这颗键归属的"我们的对象"指针（adapter 反查的 owner——焦点控件或我们的
/// 窗口）或 0。
pub fn native_key_target() -> Int64 {
  c_key_target()
}

///|
/// 1 = 按下，0 = 抬起。
pub fn native_key_is_down() -> Bool {
  c_key_is_down() != 0
}

///|
/// 修饰键位：bit0 ctrl、bit1 alt、bit2 shift、bit3 meta（adapter.h 的编码；
/// mac 的 ⌘ 是 meta、物理 Ctrl 才是 ctrl——Core 的 Shortcut 同一张表）。
pub fn native_key_modifiers() -> Int32 {
  c_key_modifiers()
}

///|
/// 键名（UTF-8，adapter.h 的词表）；空串 = 这颗键不在词表里，不该产事件。
pub fn native_key_name() -> String {
  @utf8.decode_lossy(c_key_name())
}

///|
/// 这只窗口当下把焦点给了哪个"我们的控件"（§32 的"问而不报"）；0 = 焦点
/// 不在我们的控件上（在窗口自己、或原生对象我们没记过）。句柄已失效（窗口
/// 销毁后）返回 0。
pub fn native_focused_control(w : @moonui.NativeHandle) -> Int64 {
  let ptr = handles.resolve(w) catch { _ => @moonui.NativePtr(0L) }
  c_focused_control(ptr.0)
}

///|
/// 把这只窗口的键盘焦点交给 `control`（`T359` ① 的写口，adapter.h 那条的原话）。
/// 返回 0 = 焦点已在它身上（原生回读一致）；-1 = 句柄不合法；-2 = 控件不在这只
/// 窗口里；-3 = 原生拒绝。句柄解析不出来按 -1 报——两个 0 指针进 C 会被判成
/// 「校验不过」，与"句柄本来就坏"是同一档，不额外造第五种码。
pub fn native_focus_control(
  w : @moonui.NativeHandle,
  c : @moonui.NativeHandle,
) -> Int32 {
  let wptr = handles.resolve(w) catch { _ => @moonui.NativePtr(0L) }
  let cptr = handles.resolve(c) catch { _ => @moonui.NativePtr(0L) }
  c_focus_control(wptr.0, cptr.0)
}

///|
/// ---- 音频 ABI（lunamusic 第一期，adapter.h 音频段）----
/// 这层只把 moonui_native_audio_* 映成 MoonBit 形状：错误码由壳的适配层
/// （NativeAudioEngine）翻成 lunamusic 的 AudioError，这里不做第二套解释。

///|
#borrow(path)
extern "c" fn c_audio_load(path : Bytes, path_len : Int32) -> Int32 = "moonui_native_audio_load"

///|
extern "c" fn c_audio_play() -> Int32 = "moonui_native_audio_play"

///|
extern "c" fn c_audio_pause() -> Int32 = "moonui_native_audio_pause"

///|
extern "c" fn c_audio_stop() -> Int32 = "moonui_native_audio_stop"

///|
extern "c" fn c_audio_position_ms() -> Int64 = "moonui_native_audio_position_ms"

///|
extern "c" fn c_audio_duration_ms() -> Int64 = "moonui_native_audio_duration_ms"

///|
extern "c" fn c_audio_seek_ms(ms : Int64) -> Int32 = "moonui_native_audio_seek_ms"

///|
extern "c" fn c_audio_set_volume(permille : Int32) -> Int32 = "moonui_native_audio_set_volume"

///|
extern "c" fn c_audio_is_playing() -> Int32 = "moonui_native_audio_is_playing"

///|
extern "c" fn c_audio_on_finished(
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_audio_on_finished"

///|
extern "c" fn c_audio_clear_on_finished() -> Int32 = "moonui_native_audio_clear_on_finished"

///|
/// 无缝播放（`T168`，adapter.h 音频段注）：预排下一曲 / 撤预排 / handoff
/// 回调。返回码 0 收下 / -1 没在播或链不上 / -2 文件打不开 / -3 格式不一致
/// 或平台没接——调用方静默退「播完回调→load→play」老路。
#borrow(bytes)
extern "c" fn c_audio_prime(bytes : Bytes, len : Int32) -> Int32 = "moonui_native_audio_prime"

///|
extern "c" fn c_audio_prime_clear() -> Int32 = "moonui_native_audio_prime_clear"

///|
extern "c" fn c_audio_on_primed(
  call_closure : FuncRef[(() -> Unit) -> Unit],
  closure : () -> Unit,
) -> Int32 = "moonui_native_audio_on_primed"

///|
extern "c" fn c_audio_clear_on_primed() -> Int32 = "moonui_native_audio_clear_on_primed"

///|
pub fn native_audio_prime(path : String) -> Int32 {
  let b = @utf8.encode(path)
  c_audio_prime(b, b.length())
}

///|
pub fn native_audio_prime_clear() -> Int32 {
  c_audio_prime_clear()
}

///|
pub fn native_audio_on_primed(cb : (() -> Unit)?) -> Int32 {
  match cb {
    Some(f) => c_audio_on_primed(fn(g) { g() }, f)
    None => c_audio_clear_on_primed()
  }
}

///|
/// 音量归一化（`T170`）：响度分析派后台队列，结果经回调进来（milli-LUFS
/// 走 id 参数；0 = 测不出哨兵）。返回 0 排上了 / -1 没人收或参数残缺 /
/// -2 未初始化 / -3 未实现（Windows 半）。
#borrow(path)
extern "c" fn c_audio_loudness_start(path : Bytes, len : Int32) -> Int32 = "moonui_native_audio_loudness_start"

///|
extern "c" fn c_audio_on_loudness(
  call_closure : FuncRef[((Int32) -> Unit, Int32) -> Unit],
  closure : (Int32) -> Unit,
) -> Int32 = "moonui_native_audio_on_loudness"

///|
extern "c" fn c_audio_clear_on_loudness() -> Int32 = "moonui_native_audio_clear_on_loudness"

///|
/// 响度分析开工（后台队列，不卡 UI）。结果从 `native_audio_on_loudness`
/// 挂的回调进来。
pub fn native_audio_loudness_start(path : String) -> Int32 {
  let b = @utf8.encode(path)
  c_audio_loudness_start(b, b.length())
}

///|
/// 响度结果回调：Some 挂 / None 撤，闭包纪律与 on_finished 同一条。
pub fn native_audio_on_loudness(cb : ((Int32) -> Unit)?) -> Int32 {
  match cb {
    Some(f) => c_audio_on_loudness(fn(g, v) { g(v) }, f)
    None => c_audio_clear_on_loudness()
  }
}

///|
/// 挂归一化增益：milli-dB（C 半夹 ±12000），0 = 直通。换歌时 C 半自动
/// 归零，播放中每曲现算现挂。
pub fn native_audio_set_track_gain(millidb : Int32) -> Int32 {
  c_audio_set_track_gain(millidb)
}

///|
/// 读回当下挂着的增益（milli-dB）。
pub fn native_audio_track_gain() -> Int32 {
  c_audio_track_gain()
}

///|
extern "c" fn c_audio_set_track_gain(millidb : Int32) -> Int32 = "moonui_native_audio_set_track_gain"

///|
extern "c" fn c_audio_track_gain() -> Int32 = "moonui_native_audio_track_gain"

///|
#borrow(path)
extern "c" fn c_audio_probe(path : Bytes, path_len : Int32) -> Bytes = "moonui_native_audio_probe"

///|
/// 装歌：0 成功；-1 参数残缺；-2 底层失败（文件打不开/解不了码）。
pub fn native_audio_load(path : String) -> Int32 {
  let bytes = @utf8.encode(path)
  c_audio_load(bytes, bytes.length())
}

///|
pub fn native_audio_play() -> Int32 {
  c_audio_play()
}

///|
pub fn native_audio_pause() -> Int32 {
  c_audio_pause()
}

///|
pub fn native_audio_stop() -> Int32 {
  c_audio_stop()
}

///|
pub fn native_audio_position_ms() -> Int64 {
  c_audio_position_ms()
}

///|
pub fn native_audio_duration_ms() -> Int64 {
  c_audio_duration_ms()
}

///|
pub fn native_audio_seek_ms(ms : Int64) -> Int32 {
  c_audio_seek_ms(ms)
}

///|
pub fn native_audio_set_volume(permille : Int32) -> Int32 {
  c_audio_set_volume(permille)
}

///|
pub fn native_audio_is_playing() -> Bool {
  c_audio_is_playing() != 0
}

///|
extern "c" fn c_audio_set_rate(permille : Int32) -> Int32 = "moonui_native_audio_set_rate"

///|
extern "c" fn c_audio_rate() -> Int32 = "moonui_native_audio_rate"

///|
/// 播放速率（`T171`）：千分位，1000 = 原速，0 = 只读不改。
/// 返回夹过之后的实际值（未实现的一侧返 -3、读回恒 1000）。
pub fn native_audio_set_rate(permille : Int32) -> Int32 {
  c_audio_set_rate(permille)
}

///|
/// 读回当前速率千分位。
pub fn native_audio_rate() -> Int32 {
  c_audio_rate()
}

///|
/// 播完回调：传 Some(cb) 装/换（旧闭包由 C 侧 decref），传 None 撤。
pub fn native_audio_on_finished(cb : (() -> Unit)?) -> Int32 {
  match cb {
    Some(f) => c_audio_on_finished(fn(g) { g() }, f)
    None => c_audio_clear_on_finished()
  }
}

///|
/// 元数据探针：读不出（C 侧 NULL）返回 None；读出返回打包字节
/// （布局见 adapter.h 音频段：title/artist/album/duration_ms/cover）。
pub fn native_audio_probe(path : String) -> Bytes? {
  let bytes = @utf8.encode(path)
  let packed = c_audio_probe(bytes, bytes.length())
  if packed.length() == 0 {
    None
  } else {
    Some(packed)
  }
}

///|
extern "c" fn c_audio_level(band : Int32) -> Int32 = "moonui_native_audio_level"

///|
extern "c" fn c_audio_eq_band_count() -> Int32 = "moonui_native_audio_eq_band_count"

///|
extern "c" fn c_audio_eq_set_band(band : Int32, gain_mdb : Int32) -> Int32 = "moonui_native_audio_eq_set_band"

///|
extern "c" fn c_audio_eq_band_gain(band : Int32) -> Int32 = "moonui_native_audio_eq_band_gain"

///|
extern "c" fn c_audio_eq_set_enabled(on : Int32) -> Int32 = "moonui_native_audio_eq_set_enabled"

///|
extern "c" fn c_audio_eq_enabled() -> Int32 = "moonui_native_audio_eq_enabled"

///|
/// 频谱第 band 段的能量（0..1000 千分位）。没在播/未实现都是 0。
pub fn native_audio_level(band : Int32) -> Int32 {
  c_audio_level(band)
}

///|
/// 均衡器段数：0 = 本平台没有 EQ（Windows 半），UI 侧据此不画假滑块。
pub fn native_audio_eq_band_count() -> Int32 {
  c_audio_eq_band_count()
}

///|
/// 设第 band 段的增益（milli-dB，±12000 = ±12dB）。
pub fn native_audio_eq_set_band(band : Int32, gain_mdb : Int32) -> Int32 {
  c_audio_eq_set_band(band, gain_mdb)
}

///|
/// 读回第 band 段的增益（milli-dB）。
pub fn native_audio_eq_band_gain(band : Int32) -> Int32 {
  c_audio_eq_band_gain(band)
}

///|
/// 均衡器旁路开关：on=true 走 EQ，false 直通。
pub fn native_audio_eq_set_enabled(on : Bool) -> Int32 {
  c_audio_eq_set_enabled(if on { 1 } else { 0 })
}

///|
/// 均衡器是否在链路上。
pub fn native_audio_eq_enabled() -> Bool {
  c_audio_eq_enabled() != 0
}

///|
#borrow(path)
extern "c" fn c_walk_dir(path : Bytes, path_len : Int32) -> Bytes = "moonui_native_walk_dir"

///|
/// 列一个目录的直接子项（绝对路径数组，含文件与子目录）；打不开/空返回
/// 空数组。打包布局见 adapter.h 走行段：[int32 count] + count 个 [int32 len][字节]。
///
/// 解码那一半在 `@native-abi.decode_walk_packet`（`T143`）：它零 C、零 FFI，
/// 于是"打包坏了怎么办"那串逐项隔离逻辑有无头判据。这里只留 C 调用。
pub fn native_walk_dir(path : String) -> Array[String] {
  let bytes = @utf8.encode(path)
  @native-abi.decode_walk_packet(c_walk_dir(bytes, bytes.length()))
}

///|
extern "c" fn c_audio_output_list() -> Bytes = "moonui_native_audio_output_list"

///|
extern "c" fn c_audio_output_set(index : Int32) -> Int32 = "moonui_native_audio_output_set"

///|
/// 列系统音频输出设备；`current` 是当前设备下标，-1 = 没有当前。空表 =
/// 本平台枚举不出（Windows 空桩），UI 侧据此不挂「输出设备」子菜单。
/// 打包布局见 adapter.h 输出设备段；解码在 `@native-abi.decode_audio_outputs_packet`（`T169`）。
pub fn native_audio_output_list() -> @native-abi.AudioOutputs {
  @native-abi.decode_audio_outputs_packet(c_audio_output_list())
}

///|
/// 切到表里第 index 个输出设备：0 成功 / 1 越界 / -2 失败 / -3 未实现。
/// 播放中的位置续接在 C 半收口（adapter.h 输出设备段）。
pub fn native_audio_output_set(index : Int32) -> Int32 {
  c_audio_output_set(index)
}

///|
#borrow(wav)
extern "c" fn c_sfx_play(wav : Bytes, wav_len : Int32) -> Int32 = "moonui_native_sfx_play"

///|
/// 播一段内存 WAV 音效（`T384`）：0 起播 / -1 参数残缺 / -2 起播失败 /
/// -3 本平台未实现。允许重叠（多发同时响），与单轨音乐引擎互不打扰。
pub fn native_sfx_play(wav : Bytes) -> Int32 {
  c_sfx_play(wav, wav.length())
}

///|
extern "c" fn c_media_keys_set(
  call_closure : FuncRef[((Int32) -> Unit, Int32) -> Unit],
  closure : (Int32) -> Unit,
) -> Int32 = "moonui_native_media_keys_set"

///|
extern "c" fn c_hotkeys_set(
  call_closure : FuncRef[((Int32) -> Unit, Int32) -> Unit],
  closure : (Int32) -> Unit,
) -> Int32 = "moonui_native_hotkeys_set"

///|
#borrow(title, artist)
extern "c" fn c_now_playing_set(
  title : Bytes,
  title_len : Int32,
  artist : Bytes,
  artist_len : Int32,
  elapsed_ms : Int64,
  duration_ms : Int64,
  playing : Int32,
) -> Int32 = "moonui_native_now_playing_set"

///|
/// 媒体键回调（`T181`）：0 收下 / -2 未初始化 / -3 未实现。闭包桥与托盘
/// 菜单同一条形状（call_closure + closure 成对，C 侧 incref/decref）。
pub fn native_media_keys_set(cb : (Int32) -> Unit) -> Int32 {
  c_media_keys_set(fn(f, code) { f(code) }, cb)
}

///|
/// 全局热键回调（`T181`）：键位 C 半写死（mac ⌘⌥Space/⌘⌥←/⌘⌥→），MoonBit
/// 只收命令码（adapter.h 码表）。返回码同上。
pub fn native_hotkeys_set(cb : (Int32) -> Unit) -> Int32 {
  c_hotkeys_set(fn(f, code) { f(code) }, cb)
}

///|
#borrow(chord)
extern "c" fn c_hotkey_bind(
  call_closure : FuncRef[((Int32) -> Unit, Int32) -> Unit],
  closure : (Int32) -> Unit,
  chord : Bytes,
  len : Int32,
  code : Int32,
) -> Int32 = "moonui_native_hotkey_bind"

///|
/// 自定义全局热键（`T486`）：只装 `chord` 这一枚（空串 = 撤掉），按下时把
/// `code` 投给 `cb`。返回 0 收下 / -1 chord 解析不出 / -2 未初始化 /
/// -3 系统拒绝或 portal 不可用 / -4 本平台缺席（仅 Windows；Linux 走
/// GlobalShortcuts portal，`T495`）。见 adapter.h 段注。
pub fn native_hotkey_bind(
  chord : String,
  code : Int32,
  cb : (Int32) -> Unit,
) -> Int32 {
  let b = @utf8.encode(chord)
  c_hotkey_bind(fn(f, c) { f(c) }, cb, b, b.length(), code)
}

///|
/// 向系统「正在播放」推当前曲目（`T181`）；推送时机归调用方（签名边沿）。
/// 返回码同上。
pub fn native_now_playing_set(
  title : String,
  artist : String,
  elapsed_ms : Int64,
  duration_ms : Int64,
  playing : Bool,
) -> Int32 {
  let t = @utf8.encode(title)
  let a = @utf8.encode(artist)
  c_now_playing_set(
    t,
    t.length(),
    a,
    a.length(),
    elapsed_ms,
    duration_ms,
    if playing {
      1
    } else {
      0
    },
  )
}

///|
extern "c" fn c_media_probe(code : Int32) -> Int32 = "moonui_native_media_probe"

///|
extern "c" fn c_hotkey_probe(code : Int32) -> Int32 = "moonui_native_hotkey_probe"

///|
/// 探针（真窗判据）：直接调已装的媒体键/热键回调（adapter.h 探针段）。
pub fn native_media_probe(code : Int32) -> Int32 {
  c_media_probe(code)
}

///|
pub fn native_hotkey_probe(code : Int32) -> Int32 {
  c_hotkey_probe(code)
}

///|
extern "c" fn c_hotkey_probe_id(id : Int32) -> Int32 = "moonui_native_hotkey_probe_id"

///|
/// 探针第二枚（仅 mac）：合成 Carbon 事件把注册号灌进 handler，钉「注册号
/// 0/1/2 → 命令码 0/2/1」映射表（adapter.h 探针段注）。
pub fn native_hotkey_probe_id(id : Int32) -> Int32 {
  c_hotkey_probe_id(id)
}
