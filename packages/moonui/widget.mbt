///|
/// Widget（设计文档 §13、§8、§9，开发顺序 §48 第 10~15 步）。
///
/// 本版本 MoonBit 没有 `dyn`，`children` 装不下异构的 trait 对象，所以 Widget 用
/// **单结构体 + 种类标签**：所有 §13 列出的基础能力（visible / enabled / width /
/// height / position / style / parent / children / event handlers）都是这张表上的
/// 字段和方法。代价是种类错误（比如给 Label 设勾选状态）只能在运行期靠
/// `Unsupported` 拦住，编译期不管——这是当前工具链下换整棵异构树的唯一可行形态。
///
/// §14 的另一条决定在这里落地：Row/Column/Padding/Center/Spacer 是 **纯布局节点**，
/// 不占原生对象。布局由 MoonUI 自己算绝对边界，所有叶子控件的原生父级都是窗口。
/// libui-ng 的 uiBox 是堆叠式容器（该库已随 `T82` 删去，这条判据是当时接库时量的），
/// 塞不进这套绝对定位模型，所以后端只需要
/// `attach_widget(window, child)` 一个挂接动作（§20 接上时可以直接验证这一点）。
///
/// §32 的无障碍语义也挂在这张表上：三个可覆盖字段（role / label / description）
/// 加上从事件订阅推导出的 Actions，构成 `accessibility.mbt` 里那份与平台无关的
/// 视图。之所以只存"覆盖值"而不是整份 Accessibility，是因为 State 的事实来源在
/// 后端（visible / enabled / checked），Core 缓存一份就会和原生层分叉。

///|
#derive(Debug, Eq)
pub(all) enum WidgetKind {
  Label
  Button
  TextInput
  Checkbox
  PasswordInput
  Separator
  Slider
  Spinbox
  Progress
  ComboBox
  MultilineEntry
  RadioButtons
  DatePicker
  /// 扁平可点文本行（macOS 设置那种"一行一项"的侧栏菜单项，§51 的 Backend #2
  /// 画册左栏要的形状）。叶子控件：有原生对象、可点（`on_click`）、有文本
  /// （`text`/`set_text`），选中态复用 `checked` 通道（`set_checked`/`checked`）
  /// ——菜单项的"选中"就是一个布尔，和复选框的勾选同一条语义，不另开属性。
  MenuRow
  VSeparator
  Row
  Column
  Padding
  Spacer
  Center
  Stack
  /// 自绘面板（皮肤账的载体）：占一个原生对象的容器，背景/圆角吃自己的
  /// Style（§32 的豁免对它**不适用**——它存在的意义就是画样式）。子树挂进
  /// 它自己（与 Scroll 同一条认领规则），padding 也写在样式里。
  Panel
  Grid
  Scroll
  Sized
  /// 图像（`T86⑤`，§31 的最小落地形状——开工决策记在 TODO `T86⑤`）：有原生
  /// 对象、无文案无交互，图像源按路径/按字节两条通道装（`set_image_path` /
  /// `set_image_bytes`），解码与绘制都归原生层（mac 半 NSImage + NSImageView），
  /// MoonBit 侧零解码。
  Image
  /// 自定义绘制面（`T101`，§17 的 CustomWidget）：占一个原生对象、尺寸由应用
  /// 声明（`Widget::custom` 的 `size`），内容是绘制回调写进 `DrawList` 的
  /// 一串命令。它不是容器——子树挂不进来（要组合请用 Row/Column/Padding 把
  /// 它与别的控件摆在一起）；也不是文本/数值控件，`set_text` 这类属性对它报
  /// `Unsupported`。
  Custom
  /// 平台 WebView（`T102` 第二十五刀）：占一个原生对象、尺寸由应用声明
  /// （与 Custom 同一条"声明尺寸"规矩——WebView 没有固有尺寸可量）。装载走
  /// `load_url` / `load_html`，导航生命周期沿 `Event::Navigate` 回流。平台桥
  /// 归后端：mac 半 WKWebView；没有对应实现的后端（Windows 半、mock 之外）
  /// 在创建时报 `OperationFailed`——如实缺席，不拿别的 view 假装。
  WebView
  /// 响应式容器（`T285`，§53.5 的 Layer 3 占位）：纯布局节点，像 Padding 一样
  /// 持一个子控件，但子控件是 `reactive` 的 `build` 每次依赖变时重建出来的。
  /// 没有原生对象；布局上透明透传子项（`to_layout_spec` 直接返回子项的 spec）。
  /// 真后端的子树重挂（`attach_widget`）需要 window 链，记入完整 Layer 3。
  Reactive
  /// 键控列表（`T286`，§53.5 的 keyed `For`）：纯布局节点，垂直 Column 形态，
  /// 子项由 `items` 信号的键控 diff 维护——增删/重排时匹配的行**实例保留**
  /// （不重建，保住行内状态：勾选/输入文案/焦点），只有新增行调 `build`、
  /// 删除行 `close_tree`。键与数据账在构造闭包里（Widget 结构体不能加泛型
  /// 字段，与 `reactive_build` 同模式）。真后端的子树重挂同 `Reactive` 缺口。
  For
}

///|
/// 纯布局节点没有原生对象，其余种类都必须向后端要一个句柄。
///
/// `Scroll` 例外：它**占用一个原生对象**（`T74`）——滚动视口本身是后端的原生
/// 容器（原生后端 mac 半的 NSScrollView / Windows 半
/// 的裁剪 HWND），子树挂进它的文档区、按"文档坐标"摆放（原点 = 视口左上角），
/// 裁剪与滚动条都归它。Core 侧仍然只算绝对矩形，推给后端那一刻才平移成文档
/// 坐标（见 `Widget::set_bounds` 的翻译与 `do_layout` 的滚动行程推送）。
pub fn WidgetKind::is_layout_only(self : WidgetKind) -> Bool {
  match self {
    WidgetKind::Row
    | WidgetKind::Column
    | WidgetKind::Padding
    | WidgetKind::Spacer
    | WidgetKind::Center
    | WidgetKind::Stack
    | WidgetKind::Grid
    | WidgetKind::Sized
    | WidgetKind::Reactive
    | WidgetKind::For => true
    _ => false
  }
}

///|
/// 一条控件侧的事件订阅（§9 的 Widget └ EventHandlers）。
/// `accept` 是事件过滤器：`on_click` 只放行 `Click`，`on_any_event` 全放行。
pub(all) struct HandlerEntry {
  id : Int32
  accept : (Event) -> Bool
  call : (Event) -> Unit raise UiError
}

///|
/// 一条传播阶段的订阅（§9/§10，`T86⑨`）。与 `HandlerEntry` 分开两张表：
/// 直派的那张是既有账（语义一字不动），capture/bubble 各一张新表——
/// 没装这两张口的控件，两张表恒空，传播阶段路过时一次调用都不发生。
///
/// `call` 返回 Bool 只有 capture 用得上：false = 拦截，停止后续阶段
/// （target 直派与冒泡都不跑）。bubble 的订阅包一层恒真，签名两臂共用。
pub(all) struct PhaseEntry {
  id : Int32
  accept : (Event) -> Bool
  call : (Event) -> Bool raise UiError
}

///|
pub struct Widget[B] {
  backend : B
  mut handle : NativeHandle?
  kind : WidgetKind
  mut frame : LogicalRect
  mut expand : Bool
  mut spacing : Double
  /// 线性容器（Row/Column/For）的交叉轴对齐，默认 Start。见 layout.mbt 的 CrossAlign。
  mut cross_align : CrossAlign
  /// 内边距，两种语义共用一个账：Padding 容器是布局内缩（容器 = 子项 + insets），
  /// MenuRow 是 CSS padding（背景画满整块、文字缩进，固有尺寸 = 内容 + insets）。
  /// 测量账都在 Core——容器的在 layout.mbt，MenuRow 的在 `to_layout_spec`。
  mut insets : EdgeInsets
  mut columns : Int32
  mut axis : Axis
  /// 常驻滚动条轨道宽（`T413`）：逻辑像素，0 = 没要求过。只有 Scroll 会读它。
  mut gutter_width : Double
  /// Sized 容器（§14）的定尺寸：Some 的那维在测量时盖掉子项固有值，
  /// None 的那维透传。只有 `WidgetKind::Sized` 会读它。
  mut fixed_w : Double?
  mut fixed_h : Double?
  mut style : Style?
  /// 悬停样式（皮肤账）：hovered 时叠在 resolved_style 最上层。独立于
  /// `style` 存——它是"这一层悬停时要覆盖什么"，与普通局部样式分账。
  mut hover_style : Style?
  /// 悬停中标记（App::hover_track 维护，只在那处翻）
  mut hovered : Bool
  /// 键盘焦点的 opt-in 账（`T359` ①）：`Widget::custom(focusable=true)` 与
  /// `Widget::set_focusable` 会翻它。Core 靠它回答"浮层里第一个可聚焦控件
  /// 是谁"，与推给后端的 `set_custom_focusable` 是同一份声明的两处记账——
  /// 后端那份管原生 first responder，这份管 Core 能不能在树里找到它。
  mut focusable : Bool
  /// 鼠标穿透的 opt-in 账（`T467` ③）：`Widget::set_mouse_transparent(true)`
  /// 翻它，自绘面变成"只看不抓"的一层——Core 的 `hit_test` 跳过它，后端
  /// 的原生命中（mac `hitTest`、Windows 鼠标钩子反查、GTK `pick`）也跳过。
  ///
  /// 为什么需要：放大镜是根自绘面里的一块浮层，每移动一像素都重画。若它自己
  /// 是命中层，后端会把每个 MouseMove 派给它而不是根面（消费顺序按层叠来），
  /// 根面的框选/平移/悬停全哑；若干脆不做成独立面，就只能每帧重画整张全屏
  /// 面（包含底图暗化与所有标注），跟随延迟就出在这里。
  mut mouse_transparent : Bool
  mut access_role : AccessRole?
  mut access_label : String?
  mut access_description : String?
  /// T84 动画记录（加法）：`.animation(curve~)` 存的曲线（None = 没配动画），
  /// 与两条激活期的插值账（bounds / opacity）。曲线不在 Style 上存值——样式
  /// 层叠一个字不动，动画配置是控件自己的属性。
  mut animation_curve : AnimationCurve?
  /// 动画时长（`T337`）：`.animation_ms` 的逐控件档，None = 全局 300ms
  /// （`ANIMATION_DURATION_MS`）。记账时落到 span 的 `duration_ms` 上。
  mut anim_duration_ms : Int32?
  /// 动画重复模式（`T337`）：`.animation` / `.animation_ms` 的可选项，记账时
  /// 落到 span 的 `repeat` 上。默认 Once（第一版四本账的既有语义）。
  mut anim_repeat : RepeatMode
  /// 前景色账（`T337`）：`apply_styles` 记的激活期插值账；后端当下显示的
  /// 前景色（被中断的动画从显示值续跑才不会跳）。None = 没推过色。
  mut color_anim : ColorSpan?
  mut shown_foreground : Color?
  mut bounds_anim : BoundsSpan?
  mut opacity_anim : OpacitySpan?
  /// 后端**当下显示的值**（最近一次真推下去的 bounds / opacity），动画变更
  /// 检测的对照值：被中断的动画从显示值续跑才不会跳。None = 还没推过
  /// （首推建立初始态，不做动画——与 SwiftUI 同一条规则：初次出现不过渡）。
  /// bounds 存的是推下去那份（Scroll 文档区坐标），frame 存的仍是绝对真相。
  mut shown_bounds : LogicalRect?
  mut shown_opacity : Double?
  /// 显示偏移（`T264`）：只叠在推给后端的 bounds 上，**不进布局、不回写
  /// `frame`、不影响命中测试**。拖动中"浮起来"的那一行靠它跟手，其余行靠它
  /// 让位——布局真相整片不动，所以行序、滚动行程、槽位账全都不需要跟着抖。
  ///
  /// 三份值与 bounds 同构：`display_offset` 是真相（要停在哪），`shown_offset`
  /// 是后端当下显示的那份（插值从它续跑），`offset_anim` 是激活期的账。
  mut display_offset : LogicalPoint
  mut shown_offset : LogicalPoint
  mut offset_anim : OffsetSpan?
  /// 动画泵的树级旗标（只有 root 那份被 App 读）：树上有激活期插值账才置位，
  /// App 的 pump 靠它零开销跳过无动画的树——"无激活动画零开销退回现状"。
  mut needs_anim : Bool
  mut children : Array[Widget[B]]
  mut parent : Widget[B]?
  mut attached : Bool
  mut closed : Bool
  mut needs_layout : Bool
  /// 控件级右键上下文菜单（`T86①`）：Some = 右键按到这只控件时按这份菜单弹出。
  /// 配置存在 Core（菜单条目与回调都在 Core），弹出经 `Backend::show_context_menu`。
  mut context_menu : Menu?
  mut context_menu_installed : Bool
  mut handlers : Array[HandlerEntry]
  mut next_handler_id : Int32
  /// 传播阶段订阅（`T86⑨`，加法）：capture 自根向 target、bubble 自 target
  /// 向根。恒空 = 这只控件没参与传播，阶段路过零开销、零语义变化。
  mut capture_handlers : Array[PhaseEntry]
  mut bubble_handlers : Array[PhaseEntry]
  /// 自定义绘制面（`T101`）的声明尺寸：`WidgetKind::Custom` 的固有尺寸就取它
  /// （后端不知道这块面"想多大"——那是应用的事，与原生控件的 fittingSize
  /// 正相反）。其余 kind 恒为零，不读。
  mut custom_size : LogicalSize
  /// 自定义绘制面的绘制回调（`T101`）：参数是清单与环境，写入即"这一帧画这些"。
  /// 只有 `WidgetKind::Custom` 会读它；回调不存在时这块面是空的（合法状态——
  /// 先把面摆出来、后接上画法，与给图片控件后补图像源同一条路）。
  mut custom_paint : ((DrawList, PaintEnv) -> Unit)?
  /// 图像适配模式（`T338`）：只有 `WidgetKind::Image` 读它。默认 `Contain`，
  /// 与三平台第一版的显示语义同一条（`T86⑤`）。
  mut image_fit : Fit
  /// 响应式容器的构建函数（`T285`，§53.5）：只有 `WidgetKind::Reactive` 读它。
  /// 每次依赖变时 effect 重跑它，得新子树替换旧子树。None = 不是响应式容器。
  mut reactive_build : (() -> Widget[B] raise UiError)?
  /// 响应式容器的 effect 句柄（`T285`）：`close_tree` 时 `stop` 掉，订阅不悬空。
  /// 只有 `WidgetKind::Reactive` 读它。
  mut reactive_effect : Effect?
  /// 键控列表的 effect 句柄（`T286`）：与 `reactive_effect` 同一条规矩——
  /// `close_tree` 时 `stop` 掉。键/数据账（`old_keys` 与 reconcile 闭包）在
  /// `for_list` 构造器里，不进字段（Widget 结构体不能加泛型字段）。
  mut for_effect : Effect?
  /// 内容树根上的窗口句柄（`T287`，§53.10-⑪ 的 window 链）。只有
  /// `Window::set_content` 装入的**根**存它（`close_tree` 清掉）；其余节点
  /// 沿 `parent` 链上溯到根读——不在每个节点上存一份，树形一变就得整树刷新。
  /// `reactive` 换子树 / `For` 增删行靠它补挂新叶子的原生 view（`attach_subtree`）。
  ///
  /// 纯实现细节（同 Window 的两条链缓存）：不进 `.mbti` 公开面，外部写不到——
  /// 乱写会让补挂找错窗口，或让已销毁的句柄留在链上。
  priv mut window : NativeHandle?
}

///|
/// 只攒结构、不建原生对象：`make` 与 `make_ranged` 的公共底座。
fn[B] Widget::from_parts(
  backend : B,
  kind : WidgetKind,
  handle : NativeHandle?,
) -> Widget[B] {
  Widget::{
    backend,
    handle,
    kind,
    frame: LogicalRect(LogicalPoint(0.0, 0.0), LogicalSize::zero()),
    expand: false,
    spacing: 0.0,
    cross_align: Start,
    insets: EdgeInsets::zero(),
    columns: 1,
    axis: Vertical,
    gutter_width: 0.0,
    fixed_w: None,
    fixed_h: None,
    style: None,
    hover_style: None,
    hovered: false,
    focusable: false,
    mouse_transparent: false,
    access_role: None,
    access_label: None,
    access_description: None,
    animation_curve: None,
    anim_duration_ms: None,
    anim_repeat: Once,
    color_anim: None,
    shown_foreground: None,
    bounds_anim: None,
    opacity_anim: None,
    shown_bounds: None,
    shown_opacity: None,
    display_offset: LogicalPoint(0.0, 0.0),
    shown_offset: LogicalPoint(0.0, 0.0),
    offset_anim: None,
    needs_anim: false,
    children: [],
    parent: None,
    attached: false,
    closed: false,
    needs_layout: false,
    context_menu: None,
    context_menu_installed: false,
    handlers: [],
    next_handler_id: 0,
    capture_handlers: [],
    bubble_handlers: [],
    custom_size: LogicalSize::zero(),
    custom_paint: None,
    image_fit: Contain,
    reactive_build: None,
    reactive_effect: None,
    for_effect: None,
    window: None,
  }
}

///|
fn[B : Backend] Widget::make(
  backend : B,
  kind : WidgetKind,
  text : String,
) -> Widget[B] raise UiError {
  let handle = if kind.is_layout_only() {
    None
  } else {
    Some(Backend::create_widget(backend, kind, text))
  }
  Widget::from_parts(backend, kind, handle)
}

///|
/// Slider / Spinbox 的创建通道：范围当构造参数是 libui 定下的口径
/// （`uiNewSlider(min, max)`），没有"先建再设范围"的入口，所以 trait 单独
/// 开了 `create_ranged_widget`，其余种类仍走 `create_widget`。
fn[B : Backend] Widget::make_ranged(
  backend : B,
  kind : WidgetKind,
  min : Int32,
  max : Int32,
) -> Widget[B] raise UiError {
  Widget::from_parts(
    backend,
    kind,
    Some(Backend::create_ranged_widget(backend, kind, min, max)),
  )
}

///|
pub fn[B : Backend] Widget::label(
  backend : B,
  text : String,
) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::Label, text)
}

///|
pub fn[B : Backend] Widget::button(
  backend : B,
  text : String,
) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::Button, text)
}

///|
pub fn[B : Backend] Widget::text_input(
  backend : B,
  text : String,
) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::TextInput, text)
}

///|
pub fn[B : Backend] Widget::checkbox(
  backend : B,
  text : String,
  checked : Bool,
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Checkbox, text)
  w.set_checked(checked)
  w
}

///|
/// 密码输入框：和 TextInput 同一条文本通道，但内容以圆点遮盖显示
/// （沿 libui `uiNewPasswordEntry` 的口径，两边平台都由系统画遮盖）。
pub fn[B : Backend] Widget::password_input(
  backend : B,
  text : String,
) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::PasswordInput, text)
}

///|
/// 分隔线（Element UI 的 Divider）：一条细线，没有文案与交互。
pub fn[B : Backend] Widget::separator(backend : B) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::Separator, "")
}

///|
/// 竖分隔线：和 `Widget::separator` 同一条原生实现，方向竖转。画册的
/// "左栏 | 右栏"分界靠它——横线（`Widget::separator`）在 mac 上是
/// `uiNewHorizontalSeparator`，把窗口竖切成两半需要的是竖的那条。
pub fn[B : Backend] Widget::vseparator(backend : B) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::VSeparator, "")
}

///|
/// 滑块（Element UI 的 Slider）：范围在创建时定死——沿 libui 的
/// 口径（`uiNewSlider(min, max)` 是唯一带范围入口，事后只有 `uiSliderSetRange`
/// 一条改口），所以构造参数就是范围。拖动产生 `Change`，值由 `value()` 回读。
pub fn[B : Backend] Widget::slider(
  backend : B,
  min : Int32,
  max : Int32,
) -> Widget[B] raise UiError {
  Widget::make_ranged(backend, WidgetKind::Slider, min, max)
}

///|
/// 数字输入框（Element UI 的 InputNumber）：带上下箭头的整数输入，
/// 范围在创建时定死（沿 libui 的口径——没有 uiSpinboxSetRange），行为同 Slider。
pub fn[B : Backend] Widget::spinbox(
  backend : B,
  min : Int32,
  max : Int32,
) -> Widget[B] raise UiError {
  Widget::make_ranged(backend, WidgetKind::Spinbox, min, max)
}

///|
/// 进度条（Element UI 的 Progress）。`value` 0–100；传 -1 进"不定进度"
/// （两端原生层都把 -1 当动画滚动条，沿 libui 的约定）。
pub fn[B : Backend] Widget::progress(backend : B) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::Progress, "")
}

///|
/// 下拉选择（Element UI 的 Select）。选项在创建时按序填入，选中项的
/// **下标**可读写；换选产生 `Change`，下标由 `selected()` 回读。
///
/// **这一档是系统原生封装**（Win `CBS_DROPDOWNLIST` / mac `NSComboBox` /
/// Linux `GtkDropDown`）：下拉由 OS 弹，我们只管触发器那一条。`T359` 之后
/// 套件里另有自绘的 `@widgets.UiComboBox`（`packages/widgets/ui_combobox.mbt`，
/// 浮层 + 自绘选项），两档并存不互相替代——`T359` ④ 的裁决就是这一句：
///
/// - **要配色/间距/圆角跟主题走、要自己控制命中与键盘** → 用 `UiComboBox`。
///   原生那半的下拉配色不在我们手里（Win 连 `WM_CTLCOLORLISTBOX` 都没接，
///   mac 是系统的选择器窗口）。
/// - **要系统级无障碍朗读、要输入法过滤、要超长列表由 OS 滚动** → 用这一档。
///   `UiComboBox` 这三样现在都还没有（自绘列表 `focusable=false`、没有
///   `accessible` 账、不做滚动），补齐之前别把原生这条删掉。
///
/// 两档的事件契约一致（换选发 `Change`、下标回读），所以控件可以随时换，
/// 不用改调用方的逻辑。
pub fn[B : Backend] Widget::combobox(
  backend : B,
  options : Array[String],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::ComboBox, "")
  for o in options {
    w.append_option(o)
  }
  w
}

///|
/// 多行文本域（Element UI 的 Textarea）。文本走 `text` / `set_text`
/// 同一条通道，编辑产生 `Input`（带全文，§10）。
pub fn[B : Backend] Widget::multiline(
  backend : B,
  text : String,
) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::MultilineEntry, text)
}

///|
/// 单选组（Element UI 的 Radio）：一组互斥的选项，一个原生控件。
/// 选项在创建时按序填入，选中下标可读写；换选产生 `Change`。
pub fn[B : Backend] Widget::radio_buttons(
  backend : B,
  options : Array[String],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::RadioButtons, "")
  for o in options {
    w.append_option(o)
  }
  w
}

///|
/// 日期时间选择（Element UI 的 DateTimePicker）。0.1 的值口径是
/// `"YYYY-MM-DD HH:MM:SS"` 文本，由后端格式化/解析（两端原生层的字段集
/// 都来自 `struct tm`，打包成 int64 过不了 native FFI 的单返回值）。
/// 改值产生 `Change`。
pub fn[B : Backend] Widget::date_picker(backend : B) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::DatePicker, "")
}

///|
/// 扁平可点文本行（§51 的 Backend #2 画册左栏）。`selected` 是选中态：
/// 走 `checked` 通道（`set_checked`/`checked`），建完即按它置位——和
/// `Widget::checkbox` 的 `checked` 参数同一条规矩。点击产生 `Click`，
/// 由 `on_click` 订阅；选中高亮由后端按 `checked` 画（原生层的事，§32）。
pub fn[B : Backend] Widget::menu_row(
  backend : B,
  text : String,
  selected : Bool,
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::MenuRow, text)
  w.set_checked(selected)
  w
}

///|
/// 图像的适配模式（`T338`）：图像源与控件布局矩形的关系。编码对齐
/// GdkContentFit（0..3），C 侧按同一张码表收。默认 `Contain`——与三平台
/// 第一版（`T86⑤`）的显示语义一致（mac 的 NSImageScaleProportionallyUpOrDown、
/// GTK 的 content-fit=CONTAIN）；Windows 的 STATIC 没有缩放分支，fit 全族在该
/// 平台显式缺席（adapter.h 契约）。
#derive(Debug, Eq)
pub(all) enum Fit {
  /// 两轴独立拉伸，铺满整个布局矩形（不保比例）。
  Fill
  /// 等比缩放到完整落进布局矩形为止（可能留白）。
  Contain
  /// 等比缩放到铺满布局矩形为止（可能裁切）。
  Cover
  /// 只缩不放：图比布局矩形大时等比缩小，小时原样显示。
  ScaleDown
}

///|
/// Fit 的 ABI 码（对齐 GdkContentFit 的枚举序，mac/Windows 半按这张表译）。
pub fn Fit::code(self : Fit) -> Int32 {
  match self {
    Fill => 0
    Contain => 1
    Cover => 2
    ScaleDown => 3
  }
}

///|
/// 图像（`T86⑤`）：创建时无源，装源走 `set_image_path` / `set_image_bytes`
/// （解码归平台——开工决策记在 TODO `T86⑤`，MoonBit侧零解码）。
pub fn[B : Backend] Widget::image(backend : B) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::Image, "")
}

///|
/// 自定义绘制面（`T101`，§17）：一块由应用自己画的控件。
///
/// `size` 是**声明尺寸**，也就是它在布局里的固有尺寸——与原生控件的
/// "问系统要 fittingSize"正相反：这块面没有系统外观，多大是应用的账。
/// 想让它跟着容器缩放，照常 `.expand(true)` 或外层套 `Widget::sized`。
///
/// `paint` 在每一次"这块面脏了"的时候被调用（首次摆出来、改了尺寸、或应用
/// 显式 `repaint`），参数是这份帧的 `DrawList` 与 `PaintEnv`。回调里画什么、
/// 按不按 `env.size` 自适应，都是应用的事；框架只保证：
/// - 坐标是**控件局部**的逻辑像素，原点在左上角、y 向下；
/// - 回调返回后这份清单会被立刻交给后端，所以清单不是"攒起来的"；
/// - 回调不 raise（画清单不会失败），失败只可能发生在后端重放时。
///
/// 事件：这块面是一个真的原生对象，点击/悬停照常按 `EventTarget` 派发——
/// `on_click`、`on_hover` 这些都用得上。首版只到"按下并原地抬起 = 一次
/// `Click`"（与 Button 的判定同一条），拖动与滚轮留给后面按需要接。
///
/// `focusable=true` 是**键盘焦点的 opt-in**（`T102` 第十一刀）：这块面点一下
/// 就能成为 first responder、Tab 也会停在它上面，于是订阅到的 `KeyDown` 派给
/// 的是它而不是窗口。默认关——自绘面是裸 `NSView`，恒开会把每个"只画点东西"
/// 的面塞进 Tab 链、还会从文本框手里抢走焦点（`Backend::set_custom_focusable`
/// 段注）。要键盘语义的面（如 `DataGrid`）自己声明。
pub fn[B : Backend] Widget::custom(
  backend : B,
  size : LogicalSize,
  paint : (DrawList, PaintEnv) -> Unit,
  focusable~ : Bool = false,
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Custom, "")
  w.custom_size = LogicalSize(
    if size.width > 0.0 {
      size.width
    } else {
      0.0
    },
    if size.height > 0.0 {
      size.height
    } else {
      0.0
    },
  )
  w.custom_paint = Some(paint)
  w.set_focusable(focusable)
  w
}

///|
/// 翻这块面的键盘焦点 opt-in。与构造时的 `focusable~` 等价——两处都写同一份
/// 账（Core 的 `Widget.focusable` + 后端的 `set_custom_focusable`），供构造
/// 之后才决定要不要进焦点链的场景（行是数据驱动建出来的那类）。
pub fn[B : Backend] Widget::set_focusable(
  self : Widget[B],
  on : Bool,
) -> Unit raise UiError {
  self.focusable = on
  match self.handle() {
    Some(h) => Backend::set_custom_focusable(self.backend, h, on)
    None => ()
  }
}

///|
/// 翻这块自绘面的**鼠标穿透**（`T467` ③）：打开后指针事件不再落到这一层，
/// 点击/拖动/悬停都穿到它下面的兄弟与父面。
///
/// 与 `set_focusable` 同一形状（Core 一本账 + 后端一本账），但语义是反向的：
/// 焦点是"我要键盘"，穿透是"我不要鼠标"。两者互不牵连——穿透层照旧可以
/// 不可聚焦，也不该因为它挡不挡鼠标而改变 Tab 链。
///
/// 只对 `WidgetKind::Custom` 有意义；其它 kind 是空操作（原生控件不该需要
/// 这一层：它是给"画在上面、但不参与交互"的浮层用的）。
pub fn[B : Backend] Widget::set_mouse_transparent(
  self : Widget[B],
  on : Bool,
) -> Unit raise UiError {
  self.check_open()
  self.mouse_transparent = on
  match self.handle() {
    Some(h) => Backend::set_custom_mouse_transparent(self.backend, h, on)
    None => ()
  }
}

///|
/// 平台 WebView（`T102` 第二十五刀）：占一个原生对象、尺寸由应用声明（没有
/// 固有尺寸可量，与 Custom 同一条规矩）。装载走 `load_url` / `load_html`，
/// 导航生命周期沿 `Event::Navigate` 回流；加载是异步的——`load_*` 返回只
/// 说明"请求递进去了"，到没到看事件。后端没有平台桥时构造直接报
/// `OperationFailed`（如实缺席）。
pub fn[B : Backend] Widget::webview(
  backend : B,
  size : LogicalSize,
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::WebView, "")
  w.custom_size = LogicalSize(
    if size.width > 0.0 {
      size.width
    } else {
      0.0
    },
    if size.height > 0.0 {
      size.height
    } else {
      0.0
    },
  )
  w
}

///|
/// WebView 检查（与 `check_image_kind` 同一条 kind 规矩）。
fn[B] Widget::check_webview_kind(self : Widget[B]) -> Unit raise UiError {
  if self.kind != WidgetKind::WebView {
    raise Unsupported("只有 WebView 控件能装载内容")
  }
}

///|
/// 装载一个 URL（http/https/file/about 等 WebView 认得的都行）。异步：
/// 返回时请求已递进平台层，结果沿 `Event::Navigate` 回流。
pub fn[B : Backend] Widget::load_url(
  self : Widget[B],
  url : String,
) -> Unit raise UiError {
  self.check_webview_kind()
  match self.handle {
    Some(h) => Backend::webview_load(self.backend, h, url, false)
    None => raise Destroyed
  }
}

///|
/// 装载一段 HTML（`loadHTMLString` 的包装，base URL 为空）。异步同上。
pub fn[B : Backend] Widget::load_html(
  self : Widget[B],
  html : String,
) -> Unit raise UiError {
  self.check_webview_kind()
  match self.handle {
    Some(h) => Backend::webview_load(self.backend, h, html, true)
    None => raise Destroyed
  }
}

///|
/// 图像源检查（`T86⑤`）：与 value/checked/datetime 同一条 kind 规矩——
/// 哪种控件有哪种属性由 Core 按 kind 拦在前头。
fn[B] Widget::check_image_kind(self : Widget[B]) -> Unit raise UiError {
  if self.kind != WidgetKind::Image {
    raise Unsupported("只有 Image 控件有图像源")
  }
}

///|
/// 按路径装图像源（`T86⑤`）。整源替换：后一次调用覆盖前一次。解码失败由
/// 后端报 `OperationFailed`（路径不存在 / 格式不支持）。
pub fn[B : Backend] Widget::set_image_path(
  self : Widget[B],
  path : String,
) -> Unit raise UiError {
  self.check_image_kind()
  match self.handle {
    Some(h) => Backend::set_widget_image_path(self.backend, h, path)
    None => raise Destroyed
  }
}

///|
/// 按字节装图像源（`T86⑤`）：字节数据（PNG/JPEG 等平台认得的编码格式）由
/// 调用方拿到（读文件、网络），解码归平台。
pub fn[B : Backend] Widget::set_image_bytes(
  self : Widget[B],
  data : Bytes,
) -> Unit raise UiError {
  self.check_image_kind()
  match self.handle {
    Some(h) => Backend::set_widget_image_bytes(self.backend, h, data)
    None => raise Destroyed
  }
}

///|
/// 设图像的适配模式（`T338`）。Core 存配置、后端按同一张码表收——原生层负责
/// 把布局矩形里的图按该模式显示。平台缺席的模式（mac 的 `Cover`、Windows 的
/// 全族，见 adapter.h 契约）在后端实现层报 `OperationFailed`，配置本身照存。
pub fn[B : Backend] Widget::set_fit(
  self : Widget[B],
  fit : Fit,
) -> Unit raise UiError {
  self.check_image_kind()
  self.image_fit = fit
  match self.handle {
    Some(h) => Backend::set_widget_image_fit(self.backend, h, fit.code())
    None => raise Destroyed
  }
}

///|
/// 图像源的内在像素尺寸（`T338`）：还没装源 / 平台读不到内在尺寸时 `None`。
/// 读数走既有的图像探针 ABI（`T91⑤` 打包里本来就带着宽高），不新增 C 口；
/// 探针量的是位图像素，与布局坐标无关，不做缩放换算。
pub fn[B : Backend] Widget::natural_size(
  self : Widget[B],
) -> (Int32, Int32)? raise UiError {
  self.check_image_kind()
  match self.handle {
    Some(h) => Backend::image_natural_size(self.backend, h)
    None => raise Destroyed
  }
}

///|
/// 配置控件级右键上下文菜单（`T86①`）。菜单本体（条目、勾选态、回调）存在
/// Core：右键按到这只控件时，框架沿 `Backend::show_context_menu` 把这份菜单
/// 弹出来，选中的语义沿 `T22` 现账（勾选态改在 Core、回调当场跑）。重复配置
/// 整体替换，装过的框架订阅只留一份（替换配置不再叠订阅）。
///
/// 订阅挂在**冒泡口**而不是直派口（`T141`）：原生后端命中反查报的是最里面那
/// 只有原生视图的控件（列表行命中的是标题 Label，不是它外面那圈 Row/Panel —
/// 布局节点在原生层根本没有可命中的对象），直派口只在"这只控件自己就是命中
/// 目标"时才跑，挂在容器上的菜单于是永远弹不出来。冒泡自命中控件向根走，
/// 声明了菜单的祖先在右键落到它的子孙时收到——与悬停账同一条祖先语义。树上
/// 多层都声明菜单时各弹一次（外层覆盖内层是调用方要自己避免的，见 `T141`）。
pub fn[B : Backend] Widget::set_context_menu(
  self : Widget[B],
  menu : Menu,
) -> Unit raise UiError {
  if !self.context_menu_installed {
    self.context_menu_installed = true
    // 框架订阅用控件既有的冒泡机制（`Widget::on_bubble`）：右键按下的事件
    // 到达这只控件**或其子孙**时才请求弹出——事件先到 MoonBit（`T86①` 的开工
    // 决策），命中反查后才回调平台。
    let _ = self.on_bubble(
      ev => {
        match ev {
          MouseDown(_, MouseButton::Right, _, _) => true
          _ => false
        }
      },
      fn(_) raise UiError {
        match self.context_menu {
          Some(m) => Backend::show_context_menu(self.backend, m)
          None => ()
        }
      },
    )
  }
  self.context_menu = Some(menu)
}

///|
/// 横向容器（§14）。`spacing` 只加在相邻子项之间。
pub fn[B : Backend] Widget::row(
  backend : B,
  spacing : Double,
  children : Array[Widget[B]],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Row, "")
  w.spacing = spacing
  for c in children {
    w.add_child(c)
  }
  w
}

///|
/// 线性容器的交叉轴对齐（§14）：Row 竖直方向、Column 水平方向。`Start` 是
/// 默认（贴行首），`Center` 让每个子项在自己那格交叉轴里居中——跨平台的
/// Todo 行靠它把 checkbox/按钮与文字对齐，不依赖两端原生控件高度碰巧相同。
pub fn[B] Widget::cross_align(
  self : Widget[B],
  align : CrossAlign,
) -> Widget[B] {
  self.cross_align = align
  self
}

///|
/// 纵向容器（§14）。
pub fn[B : Backend] Widget::column(
  backend : B,
  spacing : Double,
  children : Array[Widget[B]],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Column, "")
  w.spacing = spacing
  for c in children {
    w.add_child(c)
  }
  w
}

///|
pub fn[B : Backend] Widget::padding(
  backend : B,
  insets : EdgeInsets,
  child : Widget[B],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Padding, "")
  w.insets = insets
  w.add_child(child)
  w
}

///|
/// 定尺寸容器（§14）：`Some` 的那一维在测量时盖掉子项固有值（布局时子项
/// 铺满这一维），`None` 的那一维透传子项。给"侧栏一列等宽按钮"这类
/// "宽度由设计定、不由内容定"的构图用——Row/Column 只按固有尺寸摆固定项，
/// 没有 Sized 就只能让每个按钮各宽各的。
pub fn[B : Backend] Widget::sized(
  backend : B,
  width : Double?,
  height : Double?,
  child : Widget[B],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Sized, "")
  w.fixed_w = width
  w.fixed_h = height
  w.add_child(child)
  w
}

///|
pub fn[B : Backend] Widget::center(
  backend : B,
  child : Widget[B],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Center, "")
  w.add_child(child)
  w
}

///|
/// 响应式容器（`T285`，§53.5 的 Layer 3 占位）。
///
/// `build` 每次依赖变时重跑，得新子树替换旧子树：关旧（`close_tree` 释放句柄）
/// → 换 `children[0]` → `mark_needs_layout`（下轮 `App::flush_layout` 重排并给新
/// 叶子推边界）。`build` 里读的 `Signal` 就是依赖——`Signal::get` 把本 effect 注册
/// 成订阅者，`set` 时 effect 重跑（默认同步）。构造即求值一次（首跑建子控件）。
///
/// **占位一期边界**：布局透传、句柄回收与依赖重建在 mock 上验证；真后端的
/// 子树重挂（新叶子的原生 view 要 `attach_widget` 进窗口/最近 Scroll 容器）
/// 需要 widget→window 链，记入完整 Layer 3（`T285` 完成注）。
pub fn[B : Backend] Widget::reactive(
  backend : B,
  build : () -> Widget[B] raise UiError,
) -> Widget[B] raise UiError {
  let node = Widget::make(backend, WidgetKind::Reactive, "")
  node.reactive_build = Some(build)
  // effect 构造即求值一次：首跑建子控件并挂到节点（此时节点还没进树，无需重排）。
  let eff = effect(fn() raise UiError {
    if node.closed {
      return
    }
    let new_child = build()
    node.swap_reactive_child(new_child)
  })
  node.reactive_effect = Some(eff)
  node
}

///|
/// 换响应式容器的子控件（`T285`）：首跑 `add_child`，之后关旧换新并标脏重排。
/// `build` 由 effect 闭包持有，本方法只处理"把新子树摆到节点上"。
fn[B : Backend] Widget::swap_reactive_child(
  self : Widget[B],
  new_child : Widget[B],
) -> Unit raise UiError {
  if self.children.length() == 0 {
    self.add_child(new_child)
    // `T287`：首跑通常在构造期（节点还没进树），`owner_window` 为 None 时
    // `attach_subtree` 是空操作；真在树里就先补挂。
    new_child.attach_subtree()
  } else {
    let old = self.children[0]
    old.close_tree()
    self.children[0] = new_child
    new_child.parent = Some(self)
    new_child.attached = true
    // `T287`：新子树的原生 view 补挂进窗口/最近的 Scroll 容器——`set_content`
    // 的挂接遍历只覆盖换树前已在的叶子。窗口链不存在（还没装进窗口）时无事
    // 可做，随后 `set_content` 会整棵挂。
    new_child.attach_subtree()
    // 重排推边界（顺带在下一轮 `relayout` 里重推层叠/焦点链）。
    self.mark_needs_layout()
  }
}

///|
/// 键控列表（`T286`，§53.5 的 keyed `For`）。
///
/// 垂直 Column 形态的列表，子项由 `items` 信号驱动：`items.set`/`update` 触发
/// effect 重跑 → 键控 diff（`for_apply`）。匹配的行**实例保留**（不重建，保住
/// 行内状态：勾选/输入文案/焦点），新增行调 `build`、删除行 `close_tree`（句柄
/// 回收）、重排只换 `children` 顺序。键 = `key_of(item)`（独立于可变内容，
/// Todo 用 `id`——文案/勾选变了不算换键）。
///
/// 布局上就是 `Widget::column(backend, spacing, rows)`：`to_layout_spec` 返回
/// `LayoutSpec::Column`。行内可变数据（勾选/文案）应走信号绑定（`bind_*`），
/// 增删才走 `items` diff——两件事分开，行状态保留才有意义。
///
/// **占位一期边界**：diff/句柄回收/行状态保留在 mock 上验证；真后端的
/// 新行挂接（`attach_widget`）同 `Reactive` 的 window 链缺口，记入完整 Layer 3。
pub fn[B : Backend, K, Key : Eq] Widget::for_list(
  backend : B,
  items : Signal[Array[K]],
  key_of : (K) -> Key,
  build : (K) -> Widget[B] raise UiError,
  spacing : Double,
) -> Widget[B] raise UiError {
  let node = Widget::make(backend, WidgetKind::For, "")
  node.spacing = spacing
  // 旧键账在闭包里（Widget 结构体不能加泛型字段，`for_effect` 只停 effect）。
  // `let mut` 被闭包捕获按引用（§53.10-⑩ 实测）：每次 diff 后更新。
  let mut old_keys : Array[Key] = []
  let eff = effect(fn() raise UiError {
    if node.closed {
      return
    }
    let arr = items.get()
    let new_keys = node.for_apply(arr, key_of, build, old_keys)
    // 键序列没变（长度、内容、顺序都同）→ 零变化，不重排。
    if new_keys != old_keys {
      old_keys = new_keys
      node.mark_needs_layout()
    } else {
      old_keys = new_keys
    }
  })
  node.for_effect = Some(eff)
  node
}

///|
/// 键控 diff（`T286`）：`old_keys` 与 `self.children` 同下标对齐，对 `arr` 的
/// 每个键在旧子项里找匹配（`==` 且未用），找到就保留实例、找不到就 `build`
/// 新行；未匹配的旧行 `close_tree`（句柄回收）。返回新键序列，调用方据此
/// 判断"到底变没变"。
///
/// 复杂度：小列表线性扫 O(n²)（`keyed_index_threshold=32` 以下），≥32 建
/// key→下标 Map 转 O(n) 的优化留待需要时——`Key` 只有 `Eq` 约束，stdlib
/// `HashMap` 的键要 `Hash + Eq`，加约束会波及所有调用方（落地偏差记
/// §53.10-⑫）。
fn[B : Backend, K, Key : Eq] Widget::for_apply(
  self : Widget[B],
  arr : Array[K],
  key_of : (K) -> Key,
  build : (K) -> Widget[B] raise UiError,
  old_keys : Array[Key],
) -> Array[Key] raise UiError {
  let old_count = old_keys.length()
  let used : Array[Bool] = Array::make(old_count, false)
  let new_children : Array[Widget[B]] = []
  let new_keys : Array[Key] = []
  for i = 0; i < arr.length(); i = i + 1 {
    let k = key_of(arr[i])
    new_keys.push(k)
    let mut found : Int32? = None
    for j = 0; j < old_count; j = j + 1 {
      if !used[j] && old_keys[j] == k {
        found = Some(j)
        break
      }
    }
    match found {
      Some(j) => {
        used[j] = true
        new_children.push(self.children[j])
      }
      None => {
        let w = build(arr[i])
        w.parent = Some(self)
        w.attached = true
        // `T287`：新行当场补挂（窗口链在就 attach，不在就等 `set_content`）。
        // 必须在 `w` 的 parent 链接上之后再挂——容器/窗口都沿链找。
        w.attach_subtree()
        new_children.push(w)
      }
    }
  }
  // 未匹配的旧行关掉（句柄回收）。匹配的行实例原样保留。
  for j = 0; j < old_count; j = j + 1 {
    if !used[j] {
      self.children[j].close_tree()
    }
  }
  // 换子项数组。匹配的行 parent 已是 self；新增行补 parent/attached。
  // 无条件赋值（幂等）——Widget 无 `Eq`，`is not Some(self)` 语法也不被
  // 当前工具链识别，匹配行的冗余赋值无害。
  for i = 0; i < new_children.length(); i = i + 1 {
    let c = new_children[i]
    c.parent = Some(self)
    c.attached = true
  }
  self.children = new_children
  new_keys
}

///|
/// 弹性占位：把主轴剩余空间均分给各个 Spacer（§14）。
pub fn[B : Backend] Widget::spacer(backend : B) -> Widget[B] raise UiError {
  Widget::make(backend, WidgetKind::Spacer, "")
}

///|
/// 叠放容器（§14）：子项共用同一个原点，数组靠后的画在上层。
pub fn[B : Backend] Widget::stack(
  backend : B,
  children : Array[Widget[B]],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Stack, "")
  for c in children {
    w.add_child(c)
  }
  w
}

///|
/// 均匀网格（§14）。`columns` 小于 1 按 1 处理、负间距按 0 处理，
/// 夹紧规则和布局引擎共用同一套语义，避免两处各说各话。
pub fn[B : Backend] Widget::grid(
  backend : B,
  columns : Int32,
  spacing : Double,
  children : Array[Widget[B]],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Grid, "")
  w.columns = if columns < 1 { 1 } else { columns }
  w.spacing = if spacing < 0.0 { 0.0 } else { spacing }
  for c in children {
    w.add_child(c)
  }
  w
}

///|
/// 滚动视口（§14，`T74`）。视口本身占用一个原生对象，子树挂进它的文档区、
/// 按完整尺寸摆放（可以超出视口——这就是滚动行程）；裁剪与滚动条由后端的原生
/// 容器负责。Core 不存滚动偏移——那是后端的事实，Core 存了也不会生效，反而骗人。
pub fn[B : Backend] Widget::scroll(
  backend : B,
  axis : Axis,
  child : Widget[B],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Scroll, "")
  w.axis = axis
  w.add_child(child)
  w
}

///|
/// 自绘面板：单子容器，背景/圆角/内边距全来自它自己的 Style（§32 的豁免
/// 不适用——这是皮肤账的载体，样式就是它的本职）。子树在 mac 上挂进它
/// 的原生 view，背景由原生侧按 set_widget_style 下发的值画。
pub fn[B : Backend] Widget::panel(
  backend : B,
  child : Widget[B],
) -> Widget[B] raise UiError {
  let w = Widget::make(backend, WidgetKind::Panel, "")
  w.add_child(child)
  w
}

///|
/// 渐变面板（§15 渐变的跨后端落地）：把线性渐变分解成 N 条等高/等宽的实色
/// 条带，每带一只 Panel。原生皮肤通道只吃单色、拿不到"渐变笔"，所以真渐变
/// 靠子控件铺出来——这条在 mac/win/canvas/mock 四后端行为一致，无需平台代码。
///
/// 条带用 `expand` 均分主轴剩余空间，因此它自身要有确定的主轴尺寸（放进定高
/// 容器、或用 `sized`/`with_expand(true)` 约束）。返回 Column（垂直）或 Row
/// （水平）；要与内容叠放，套一层 `Widget::stack` 把内容放数组后面。
pub fn[B : Backend] Widget::gradient_panel(
  backend : B,
  g : Gradient,
  total~ : Double,
  width~ : Double? = None,
  bands~ : Int32 = 24,
) -> Widget[B] raise UiError {
  // 定长条带（关键）：每条带的高度（或宽度）在**建树时**就写死成 total/n，
  // 不靠 expand 撑满。expand 的语义是"吃父容器主轴剩余空间"——放进 Stack
  // 这类用无界上限测量的容器里，主轴剩余就是 Infinity，条带会被量成 1e18
  // （或反过来塌成 0）。定长后它与测量上下文无关：Stack / Column / 窗口根
  // 里行为一致，四后端也一样。
  let n : Int32 = if bands < 2 { 2 } else { bands }
  let total : Double = if total <= 0.0 { 1.0 } else { total }
  let seg : Double = total / n.to_double()
  let kids : Array[Widget[B]] = []
  for i = 0; i < n; i = i + 1 {
    let t : Double = i.to_double() / (n - 1).to_double()
    // 最后一条吃掉取整余量，保证 N 条加起来正好等于 total（不留 1px 缝）。
    let len : Double = if i == n - 1 {
      total - seg * (n - 1).to_double()
    } else {
      seg
    }
    // 交叉轴：条带自己是 Panel，固有尺寸为 0——用一条「撑满交叉轴」的 filler
    // 让它长成整行宽（垂直渐变）/ 整列高（水平渐变）。
    let filler = match g.dir {
      Vertical =>
        Widget::row(backend, 0.0, [Widget::spacer(backend).with_expand(true)])
      Horizontal =>
        Widget::column(backend, 0.0, [Widget::spacer(backend).with_expand(true)])
    }
    let band = Widget::panel(backend, filler)
    let _ = band.set_style(Some(style(background=Some(g.at(t)))))
    let fixed = match g.dir {
      Vertical => Widget::sized(backend, width, Some(len), band)
      Horizontal => Widget::sized(backend, Some(len), None, band)
    }
    kids.push(fixed)
  }
  match g.dir {
    Vertical => Widget::column(backend, 0.0, kids)
    Horizontal => Widget::row(backend, 0.0, kids)
  }
}

///|
pub fn[B] Widget::kind(self : Widget[B]) -> WidgetKind {
  self.kind
}

///|
pub fn[B] Widget::handle(self : Widget[B]) -> NativeHandle? {
  self.handle
}

///|
/// 事件订阅用的目标 id。纯布局节点收不到原生事件，因此没有 target。
pub fn[B] Widget::target(self : Widget[B]) -> EventTarget raise UiError {
  match self.handle {
    Some(h) => EventTarget::of(h)
    None =>
      raise Unsupported("布局节点没有原生对象，不能订阅事件")
  }
}

///|
pub fn[B] Widget::is_closed(self : Widget[B]) -> Bool {
  self.closed
}

///|
pub fn[B] Widget::is_attached(self : Widget[B]) -> Bool {
  self.attached
}

///|
pub fn[B] Widget::children(self : Widget[B]) -> Array[Widget[B]] {
  self.children
}

///|
pub fn[B] Widget::parent(self : Widget[B]) -> Widget[B]? {
  self.parent
}

///|
pub fn[B] Widget::check_open(self : Widget[B]) -> Unit raise UiError {
  if self.closed {
    raise Destroyed
  }
}

///|
/// 取原生句柄。布局节点在这里报 `Unsupported`，绝不把空句柄递到后端。
fn[B] Widget::need_handle(self : Widget[B]) -> NativeHandle raise UiError {
  self.check_open()
  match self.handle {
    Some(h) => h
    None => raise Unsupported("布局节点没有原生对象")
  }
}

///|
/// 文本类控件才有文本（§13）。种类不符时是明确错误，不是静默无效。
fn[B] Widget::check_text_kind(self : Widget[B]) -> Unit raise UiError {
  match self.kind {
    WidgetKind::Label
    | WidgetKind::Button
    | WidgetKind::TextInput
    | WidgetKind::Checkbox
    | WidgetKind::PasswordInput
    | WidgetKind::MultilineEntry
    | WidgetKind::MenuRow => ()
    _ => raise Unsupported("该控件没有文本属性")
  }
}

///|
/// 数值属性（Slider / Spinbox / Progress 的 value）只对这三种有意义。
fn[B] Widget::check_value_kind(self : Widget[B]) -> Unit raise UiError {
  match self.kind {
    WidgetKind::Slider | WidgetKind::Spinbox | WidgetKind::Progress => ()
    _ => raise Unsupported("该控件没有数值属性")
  }
}

///|
/// 条目属性（ComboBox / RadioButtons 的选中下标与选项列表）。
fn[B] Widget::check_selected_kind(self : Widget[B]) -> Unit raise UiError {
  match self.kind {
    WidgetKind::ComboBox | WidgetKind::RadioButtons => ()
    _ => raise Unsupported("该控件没有选项属性")
  }
}

///|
pub fn[B : Backend] Widget::text(self : Widget[B]) -> String raise UiError {
  self.check_text_kind()
  Backend::widget_text(self.backend, self.need_handle())
}

///|
pub fn[B : Backend] Widget::set_text(
  self : Widget[B],
  text : String,
) -> Unit raise UiError {
  self.check_text_kind()
  Backend::set_widget_text(self.backend, self.need_handle(), text)
  self.mark_needs_layout()
}

///|
/// 占位提示（TextInput / PasswordInput）：字段空且没在输入时画的灰字提示。
/// 空串 = 清掉。不走文案通道——`text` 始终是用户输入，占位只是原生层的
/// 装饰事实，不动测量账（mock 的 TextInput 固有宽度与占位无关）。
pub fn[B : Backend] Widget::set_placeholder(
  self : Widget[B],
  text : String,
) -> Unit raise UiError {
  match self.kind {
    WidgetKind::TextInput | WidgetKind::PasswordInput => ()
    _ => raise Unsupported("该控件没有占位提示")
  }
  Backend::set_widget_placeholder(self.backend, self.need_handle(), text)
}

///|
/// 占位文案的颜色（`T413`）：字段空时那行灰字的配色。原先占位色只能走
/// "前景色淡到 45%"这一条（`set_widget_style` 里的 fg），比 45% 更深的灰到不了。
/// `a < 0` = 撤销覆写、退回默认。
pub fn[B : Backend] Widget::set_placeholder_color(
  self : Widget[B],
  c : Color,
) -> Unit raise UiError {
  match self.kind {
    WidgetKind::TextInput | WidgetKind::PasswordInput => ()
    _ => raise Unsupported("该控件没有占位提示")
  }
  Backend::set_widget_placeholder_color(
    self.backend,
    self.need_handle(),
    c.r,
    c.g,
    c.b,
    c.a,
  )
}

///|
/// 摘 / 装原生编辑框自带的边框（`T353`）。
///
/// 给"自绘外壳 + 内嵌原生输入"这一路用（`packages/widgets` 的 `UiTextInput`）：
/// 外壳自己画 1px 圆角边，原生那圈——Win32 创建 `edit` 时的 `WS_EX_CLIENTEDGE`、
/// macOS `NSTextField` 的 bezel——必须能关掉，否则两层边叠在一起（壳的圆角
/// 边里还套着一圈系统方边）。这两样都不归 Style 管（§32：原生控件外观归系统），
/// 所以只能单开一条通道。
///
/// 只对 `TextInput` / `PasswordInput` 有效；其余种类抛 `Unsupported`——这不是
/// 通用的"去所有原生外观"口子，§32 仍然成立，放开的是"不要边"这一种档。
pub fn[B : Backend] Widget::set_frameless(
  self : Widget[B],
  frameless : Bool,
) -> Unit raise UiError {
  match self.kind {
    WidgetKind::TextInput | WidgetKind::PasswordInput => ()
    _ => raise Unsupported("该控件没有自带边框可摘")
  }
  Backend::set_widget_frameless(self.backend, self.need_handle(), frameless)
}

///|
/// 文案变了、固有尺寸就可能变了，而 Core 的 frame 只在布局时才写回原生层——
/// 不喊一声重排，标签就顶着旧 frame 裁新文案（Counter 的 "Count: 15" 截字）。
/// 只挂到根上：`App::step` 每轮只看各窗口根的这一位，谁来 relayout 谁清。
fn[B] Widget::mark_needs_layout(self : Widget[B]) -> Unit {
  let mut cur : Widget[B]? = Some(self)
  while cur is Some(w) {
    w.needs_layout = true
    cur = w.parent
  }
}

///|
pub fn[B : Backend] Widget::checked(self : Widget[B]) -> Bool raise UiError {
  Backend::widget_checked(self.backend, self.need_handle())
}

///|
pub fn[B : Backend] Widget::set_checked(
  self : Widget[B],
  v : Bool,
) -> Unit raise UiError {
  Backend::set_widget_checked(self.backend, self.need_handle(), v)
  // 勾选态进无障碍语义（`T41`），改了就标脏让下一轮 step 把 State 补推给后端。
  self.mark_needs_layout()
}

///|
/// 数值读写（Slider / Spinbox / Progress）。Progress 传 -1 = 不定进度。
pub fn[B : Backend] Widget::set_value(
  self : Widget[B],
  v : Int32,
) -> Unit raise UiError {
  self.check_value_kind()
  Backend::set_widget_value(self.backend, self.need_handle(), v)
  self.mark_needs_layout()
}

///|
pub fn[B : Backend] Widget::value(self : Widget[B]) -> Int32 raise UiError {
  self.check_value_kind()
  Backend::widget_value(self.backend, self.need_handle())
}

///|
/// 改范围（只有 Slider：这条限制沿 libui 的事实——它的 Spinbox 没有事后
/// 改范围的原生入口、范围只能构造时给；`T82` 删 libui，限制保留）。
pub fn[B : Backend] Widget::set_range(
  self : Widget[B],
  min : Int32,
  max : Int32,
) -> Unit raise UiError {
  match self.kind {
    WidgetKind::Slider => {
      Backend::set_widget_range(self.backend, self.need_handle(), min, max)
      self.mark_needs_layout()
    }
    _ => raise Unsupported("只有 Slider 能改范围")
  }
}

///|
/// 追加一个选项（ComboBox / RadioButtons）。
pub fn[B : Backend] Widget::append_option(
  self : Widget[B],
  text : String,
) -> Unit raise UiError {
  self.check_selected_kind()
  Backend::append_widget_option(self.backend, self.need_handle(), text)
  self.mark_needs_layout()
}

///|
/// 选中下标读写（ComboBox / RadioButtons）。越界行为由后端定义：
/// 沿 libui 的口径：`uiComboboxSetSelected` 不做范围检查，传出去前由调用方自律。
pub fn[B : Backend] Widget::set_selected(
  self : Widget[B],
  index : Int32,
) -> Unit raise UiError {
  self.check_selected_kind()
  Backend::set_widget_selected(self.backend, self.need_handle(), index)
  self.mark_needs_layout()
}

///|
pub fn[B : Backend] Widget::selected(self : Widget[B]) -> Int32 raise UiError {
  self.check_selected_kind()
  Backend::widget_selected(self.backend, self.need_handle())
}

///|
/// 日期时间读回，格式 `"YYYY-MM-DD HH:MM:SS"`（DatePicker）。
pub fn[B : Backend] Widget::datetime_text(
  self : Widget[B],
) -> String raise UiError {
  match self.kind {
    WidgetKind::DatePicker => ()
    _ => raise Unsupported("只有 DatePicker 有日期时间属性")
  }
  Backend::widget_datetime(self.backend, self.need_handle())
}

///|
/// 设置日期时间（DatePicker），格式同上；解析不了由后端报 `OperationFailed`。
pub fn[B : Backend] Widget::set_datetime_text(
  self : Widget[B],
  text : String,
) -> Unit raise UiError {
  match self.kind {
    WidgetKind::DatePicker => ()
    _ => raise Unsupported("只有 DatePicker 有日期时间属性")
  }
  Backend::set_widget_datetime(self.backend, self.need_handle(), text)
  self.mark_needs_layout()
}

///|
/// 可见性对容器生效意味着整棵子树一起隐藏——叶子控件的原生父级是窗口，
/// 容器本身没有原生对象可以藏，所以必须自己递归。
pub fn[B : Backend] Widget::set_visible(
  self : Widget[B],
  v : Bool,
) -> Unit raise UiError {
  self.check_open()
  // T89③ 可见性过渡（owner 口径：只做淡入）：显示时 opacity 0 → 真值淡入，
  // 隐藏仍立即直切。判据④不动——藏的落点 opacity 真值仍是样式那份，不推迟
  // `set_widget_visible` 的推送语义。
  //
  // 只对**有句柄的叶子**起淡入：容器 alpha 会盖住子树（mac `alphaValue` 对
  // 子视图生效），子树再各自淡入就是双重淡入。前置条件先看 curve 再读后端，
  // 没配动画的树连一次 `widget_visible` 都不多花（"无动画零开销"）。
  if v && self.animation_curve is Some(_) && self.children.is_empty() {
    match self.handle {
      Some(h) =>
        // 确实此前隐藏才淡入：已经可见时再 set_visible(true) 不重播。
        if !Backend::widget_visible(self.backend, h) {
          // 隐藏期间可能还留着未退场的旧 span；不清掉的话旧 from 会在泵里
          // 覆盖掉这次推下去的 0。
          self.opacity_anim = None
          self.shown_opacity = Some(0.0)
          Backend::set_widget_opacity(self.backend, h, 0.0)
        }
      None => ()
    }
  }
  match self.handle {
    Some(h) => Backend::set_widget_visible(self.backend, h, v)
    None => ()
  }
  for c in self.children {
    c.set_visible(v)
  }
  // 可见性同样进无障碍语义（`T41`），标脏理由与 set_checked 相同。
  self.mark_needs_layout()
}

///|
/// 读取可见性：容器返回"子树是否全部可见"，叶子读原生状态。
pub fn[B : Backend] Widget::visible(self : Widget[B]) -> Bool raise UiError {
  self.check_open()
  let own = match self.handle {
    Some(h) => Backend::widget_visible(self.backend, h)
    None => true
  }
  let mut all = own
  for c in self.children {
    if !c.visible() {
      all = false
    }
  }
  all
}

///|
pub fn[B : Backend] Widget::set_enabled(
  self : Widget[B],
  v : Bool,
) -> Unit raise UiError {
  self.check_open()
  match self.handle {
    Some(h) => Backend::set_widget_enabled(self.backend, h, v)
    None => ()
  }
  // 可用性同样进无障碍语义（`T41`），标脏理由与 set_checked 相同。
  self.mark_needs_layout()
}

///|
pub fn[B : Backend] Widget::enabled(self : Widget[B]) -> Bool raise UiError {
  self.check_open()
  match self.handle {
    Some(h) => Backend::widget_enabled(self.backend, h)
    None => true
  }
}

///|
pub fn[B] Widget::expand(self : Widget[B]) -> Bool {
  self.expand
}

///|
/// `expand=true` 的叶子与 `Spacer` 一起参与弹性分配（§14）。
pub fn[B] Widget::set_expand(self : Widget[B], v : Bool) -> Unit raise UiError {
  self.check_open()
  if self.kind == WidgetKind::Spacer && !v {
    raise Unsupported("Spacer 本身就是弹性项")
  }
  self.expand = v
  // 弹性分配变了布局分配就变——存值必标脏（T55 那笔账的同形缺口：
  // 当时点了 set_text/set_style/set_insets，expand 漏了；真窗批 T89②
  // 的 expand 收缩触发在案钉住这条）。
  self.mark_needs_layout()
}

///|
pub fn[B] Widget::spacing(self : Widget[B]) -> Double raise UiError {
  self.check_open()
  match self.kind {
    WidgetKind::Row | WidgetKind::Column | WidgetKind::Grid => self.spacing
    _ => raise Unsupported("只有 Row/Column/Grid 有间距")
  }
}

///|
pub fn[B] Widget::set_spacing(
  self : Widget[B],
  v : Double,
) -> Unit raise UiError {
  self.check_open()
  match self.kind {
    WidgetKind::Row | WidgetKind::Column | WidgetKind::Grid =>
      self.spacing = if v < 0.0 { 0.0 } else { v }
    _ => raise Unsupported("只有 Row/Column/Grid 有间距")
  }
}

///|
/// Grid 的列数（其余种类没有这个属性）。
pub fn[B] Widget::columns(self : Widget[B]) -> Int32 raise UiError {
  self.check_open()
  match self.kind {
    WidgetKind::Grid => self.columns
    _ => raise Unsupported("只有 Grid 有列数")
  }
}

///|
/// Scroll 的滚动方向（其余种类没有轴向）。
pub fn[B] Widget::axis(self : Widget[B]) -> Axis raise UiError {
  self.check_open()
  match self.kind {
    WidgetKind::Scroll => self.axis
    _ => raise Unsupported("只有 Scroll 有滚动方向")
  }
}

///|
pub fn[B] Widget::insets(self : Widget[B]) -> EdgeInsets raise UiError {
  self.check_open()
  match self.kind {
    WidgetKind::Padding | WidgetKind::MenuRow => self.insets
    _ => raise Unsupported("只有 Padding 与 MenuRow 有内边距")
  }
}

///|
pub fn[B : Backend] Widget::set_insets(
  self : Widget[B],
  v : EdgeInsets,
) -> Unit raise UiError {
  self.check_open()
  match self.kind {
    // 内边距一变固有尺寸就变（`T55`）：不标脏的话，没有别的事顺手触发重排，
    // 控件就顶着旧矩形——同 set_text 那笔账（b6537ce）同一个理由。
    WidgetKind::Padding => {
      self.insets = v
      self.mark_needs_layout()
    }
    // MenuRow 的 CSS padding：测量账（固有 = 内容 + insets）在 Core 的
    // `to_layout_spec` 一处记；绘制语义（文字缩进）推给后端——背景画在按钮
    // 自己的 bounds 里，bounds 长大背景自动长大，绘制侧只欠"文字往哪缩"。
    WidgetKind::MenuRow => {
      self.insets = v
      Backend::set_widget_insets(self.backend, self.need_handle(), v)
      self.mark_needs_layout()
    }
    _ => raise Unsupported("只有 Padding 与 MenuRow 有内边距")
  }
}

///|
pub fn[B] Widget::style(self : Widget[B]) -> Style? {
  self.style
}

///|
/// 局部样式覆盖（§15）。这里只存"这一层要覆盖什么"，
/// 真正的生效值由 `resolved_style` 沿祖先链算出来。
/// 字号一变固有尺寸就变，所以存值之后标脏、由下一轮 `App::step` 补排
/// （`T55`，形状同 set_text 那笔 b6537ce 的账）。真后端上这一条**有意不生效**
/// （§32 保原生外观，`T30` 的豁免）——标脏照挂，只是后端那个度量不理它。
pub fn[B] Widget::set_style(self : Widget[B], s : Style?) -> Unit raise UiError {
  self.check_open()
  self.style = s
  self.mark_needs_layout()
}

///|
/// 图标（皮肤账）：给按钮类控件换图形图标。名字走平台的系统图标集
/// （mac = SF Symbols 名，Windows 半缺席）——名字与图形的对应归平台，
/// Core 只转发。装饰性：后端给不出图标就保持文本外观，不报错。
pub fn[B : Backend] Widget::set_icon(
  self : Widget[B],
  name : String,
) -> Unit raise UiError {
  self.check_open()
  let h = self.need_handle()
  match self.kind {
    WidgetKind::Button | WidgetKind::MenuRow | WidgetKind::Label =>
      Backend::set_widget_icon(self.backend, h, name)
    _ => raise Unsupported("只有 Button/MenuRow/Label 有图标通道")
  }
}

///|
/// 悬停样式（皮肤账）：hovered 时由 `resolved_style` 叠在最上层。存"悬停
/// 这一层要覆盖什么"，生效时机归 App 的悬停账（`hover_track`）——普通调用
/// 方只需要把样式交进来，翻面/重推都不到这。
pub fn[B] Widget::set_hover_style(
  self : Widget[B],
  s : Style?,
) -> Unit raise UiError {
  self.check_open()
  self.hover_style = s
  // 悬停中的时候立即换脸（下一轮 step 补推）；不在悬停中就只记账。
  if self.hovered {
    self.mark_needs_layout()
  }
}

///|
/// 样式层叠解析（§15/§16）：Theme 默认样式 -> 祖先链（由外向内）-> 自身。
/// `base` 来自 `App::style_base`；每层只覆盖显式设置的字段。
///
/// 祖先链不会成环：进入树里的控件都被标了 `attached`，而 `add_child` 与
/// `Window::set_content` 都拒绝已归属的控件，所以这里不需要访问标记。
pub fn[B] Widget::resolved_style(self : Widget[B], base : Style) -> Style {
  let inherited = match self.parent {
    Some(p) => p.resolved_style(base)
    None => base
  }
  let own = match self.style {
    Some(s) => s
    None => Style::empty()
  }
  let merged = inherited.layer(own)
  // 悬停样式叠最上层（皮肤账）：只在这只控件 hovered 时参与层叠。
  match self.hover_style {
    Some(h) => if self.hovered { merged.layer(h) } else { merged }
    None => merged
  }
}

///|
/// 把解析好的生效样式下发到后端的每个叶子（§15/§16）。`base` 来自
/// `App::style_base`，由 `Window::relayout` 在布局**之前**调用——后端测量的正是
/// 这份样式下的文字，顺序反了就会拿到上一个字号的度量去排这一版的矩形。
///
/// 每个节点各算一次 `resolved_style(base)`：它自己沿 parent 链把祖先的覆盖叠进来，
/// 所以往下传的一直是同一个 `base`，不做逐层累加，否则祖先的覆盖会被叠两遍。
/// 纯布局节点（§14）没有原生对象、不下发，但它的覆盖照样进子树的解析结果。
fn[B : Backend] Widget::apply_styles(
  self : Widget[B],
  base : Style,
) -> Unit raise UiError {
  self.check_open()
  let resolved = self.resolved_style(base)
  // Label 只画字：继承来的 `background` 是"这块字站在什么底上"的描述，铺那块底
  // 的人（Panel / 渐变带 / 兄弟窗口）才是该画它的人。直接下发会被后端当成
  // "把整块矩形填成这个色"——Windows 半就是 `OPAQUE` + 实色刷填满客户区，
  // 在纯色底上看不出，一旦底下是渐变或叠层，每只 Label 就露出一块突兀的方块
  // （`T139`：脸面上 `00:00` / `立体声` / `状态:` 五处）。mac 半本来就不给
  // NSTextField 画底，两侧因此还不一致；抹成 None 这一句把两头对齐。
  // **自己显式设过底色**的 Label 照旧画（`self.style` 是局部那一层，不是解析
  // 结果）——那是"这块字要一块底色"，与继承不是一回事。
  let pushed = match self.kind {
    WidgetKind::Label =>
      match self.style {
        Some(s) =>
          match s.background {
            Some(_) => resolved
            None => Style::{ ..resolved, background: None, }
          }
        None => Style::{ ..resolved, background: None, }
      }
    _ => resolved
  }
  // `T337` 前景色账：解析前景变了、控件又配了动画，就把变更点记成 ColorSpan
  // （from = 后端**当下显示的色**，被中断的动画从显示值续跑才不会跳），并把
  // 本帧下发的样式换成显示值——落点由泵逐帧追，与 bounds 同一条"变更点记账、
  // 显示归泵"的纪律。首推建立初始态的那次不过渡。激活期里重排的下发也换成
  // 显示值（真相照常进 span 的 to）。没配动画时 shown 跟着真相走。
  let pushed = match self.color_anim {
    Some(_) =>
      match self.shown_foreground {
        Some(c) => Style::{ ..pushed, foreground: Some(c), }
        None => pushed
      }
    None =>
      match self.animation_curve {
        Some(curve) =>
          match pushed.foreground {
            Some(to) =>
              match self.shown_foreground {
                None => {
                  self.shown_foreground = Some(to)
                  pushed
                }
                Some(shown) =>
                  if to != shown {
                    self.color_anim = Some(ColorSpan::{
                      curve,
                      start_ms: None,
                      from: shown,
                      to,
                      style: pushed,
                      duration_ms: match self.anim_duration_ms {
                        Some(d) => d
                        None => ANIMATION_DURATION_MS
                      },
                      repeat: self.anim_repeat,
                    })
                    self.mark_anim()
                    Style::{ ..pushed, foreground: Some(shown), }
                  } else {
                    pushed
                  }
              }
            None => pushed
          }
        None => {
          self.shown_foreground = pushed.foreground
          pushed
        }
      }
  }
  match self.handle {
    Some(h) => {
      Backend::set_widget_style(self.backend, h, pushed)
      // §32 的语义跟着样式一起下发（`T41`）：State 是现读的（visible/enabled/
      // checked 都问后端），所以每次重排都推一遍而不是只在建控件时推一次——
      // 改了勾选、禁用之后，下一次重排把语义追上。没有角色的控件没有语义，
      // 一次 FFI 都不多花。
      match self.accessibility() {
        Some(a) => Backend::set_widget_accessibility(self.backend, h, a)
        None => ()
      }
      // T84 opacity 通道（§32 豁免破的那一条）：透明度是动画逐帧推进的值，
      // 单独走 `set_widget_opacity`，变更检测与 bounds 同账（真相 = 激活期
      // span 的 to）。解析值就用上面刚算完的 resolved（Theme -> 祖先 -> 自身
      // 同一条层叠账，不另立第二把尺）。样式那份照走豁免——颜色/圆角第一版不动。
      self.apply_opacity(resolved.opacity)
    }
    None => ()
  }
  for c in self.children {
    c.apply_styles(base)
  }
}

///|
/// T84 opacity 通道的变更检测与下发。`resolved` 是刚沿层叠账算完的生效值
/// （None = 整条链都没写）。零开销闸门：链上没写 opacity、控件也没配动画时，
/// 这条通道一个 FFI 都不花（"无激活动画零开销退回现状"）。首推建立初始态
/// 不过渡（shown 为 None 时直接落）；激活期真相未动就不动显示（泵拥有它）；
/// 变更点配了曲线就记 span、没配就直接落。
fn[B : Backend] Widget::apply_opacity(
  self : Widget[B],
  resolved : Double?,
) -> Unit raise UiError {
  match self.handle {
    Some(h) => {
      let v = anim_clamp01(
        match resolved {
          Some(o) => o
          None => 1.0
        },
      )
      match self.shown_opacity {
        None =>
          if resolved is Some(_) || self.animation_curve is Some(_) {
            self.shown_opacity = Some(v)
            Backend::set_widget_opacity(self.backend, h, v)
          }
        Some(shown) => {
          let target = match self.opacity_anim {
            Some(s) => s.to
            None => shown
          }
          if v == target {
            return
          }
          match self.animation_curve {
            Some(curve) => {
              self.opacity_anim = Some(OpacitySpan::{
                curve,
                start_ms: None,
                from: shown,
                to: v,
                duration_ms: match self.anim_duration_ms {
                  Some(d) => d
                  None => ANIMATION_DURATION_MS
                },
                repeat: self.anim_repeat,
              })
              self.mark_anim()
            }
            None => {
              self.shown_opacity = Some(v)
              Backend::set_widget_opacity(self.backend, h, v)
            }
          }
        }
      }
    }
    None => ()
  }
}

///|
pub fn[B] Widget::frame(self : Widget[B]) -> LogicalRect {
  self.frame
}

///|
/// 绝对边界（逻辑像素）：Core 记下它，叶子同时推给后端。
///
/// `T74` 之后的翻译规则：控件的 Core 侧 `frame` 永远是**窗口内容区的绝对坐标**
/// （`hit_test` / 回读都按它对表），但挂在 Scroll 文档区里的子树，推给后端的
/// 必须是**文档坐标**——原点 = 视口左上角。所以这里沿祖先链找最近的 Scroll，
/// 把它的视口原点平移掉再推。嵌套 Scroll 自动正确：叶子只减最近一层视口的
/// 原点，得到的就是那层文档的坐标；外层的翻译在滚动容器自己被推 bounds 时
/// （它是外层文档的成员）已经完成。
pub fn[B : Backend] Widget::set_bounds(
  self : Widget[B],
  rect : LogicalRect,
) -> Unit raise UiError {
  self.check_open()
  let r = rect.normalized()
  // T84 变更检测对照的是"当下真相"：激活期的真相是 span 的 to（后端显示由
  // 动画泵逐帧追），没在激活期就是上一份 frame。真相没动就不记动画——激活期
  // 的每一次无关重排都不该打扰进行中的插值（显示仍由泵拥有）。
  let target = match self.bounds_anim {
    Some(s) => s.to
    None => self.frame
  }
  if r == target {
    self.frame = r
    // 真相未动：既有语义原样——每次重排都推 bounds，零动画的树一个字不变。
    self.push_bounds_displayed(r)
    return
  }
  self.frame = r
  match self.animation_curve {
    // 变更点记成动画起点（from/to/curve）：from 是后端**当下显示的值**（shown，
    // 被中断的动画从显示值续跑才不会跳），to 是新真相。变更点本身零推送——
    // 显示由泵逐帧追、落点由退场那一帧推（首推建立初始态的那次不过渡）。
    Some(curve) if self.shown_bounds is Some(_) => {
      let from = match self.shown_bounds {
        Some(b) => b
        None => r
      }
      self.bounds_anim = Some(BoundsSpan::{
        curve,
        start_ms: None,
        from,
        to: r,
        duration_ms: match self.anim_duration_ms {
          Some(d) => d
          None => ANIMATION_DURATION_MS
        },
        repeat: self.anim_repeat,
      })
      self.mark_anim()
    }
    // 没配动画（或还没建立显示初值）：变更点即落点，照旧直接落。
    _ => self.push_bounds_displayed(r)
  }
}

///|
/// 祖先链上**显示中**的偏移之和（含自己，`T264`）。
///
/// 为什么要把自己的也算进来、而不是只算祖先：偏移只有落在有句柄的控件上才推
/// 得动（`Sized` 这类纯布局节点零句柄），而"整行浮起来"是行根的事、真正要动的
/// 是行内的面板与文字。所以偏移沿祖先链累加，谁推 bounds 谁就叠上整条链——
/// 行根设一次，行内每个叶子各自带上同一份平移，视觉上整行一起走。
///
/// 读的是 `shown_offset`（显示值）不是真相：让位动画的中间帧要落在两端之间，
/// 读真相的话每一帧都会直接跳到终点，平滑就没了。
fn[B] Widget::shown_offset_total(self : Widget[B]) -> LogicalPoint {
  let mut x = self.shown_offset.x
  let mut y = self.shown_offset.y
  let mut p = self.parent
  while p is Some(w) {
    x = x + w.shown_offset.x
    y = y + w.shown_offset.y
    p = w.parent
  }
  LogicalPoint(x, y)
}

///|
/// T84 动画泵的 bounds 落点：把一份**绝对坐标**矩形按 `set_bounds` 的同一条
/// 翻译规则（Scroll 文档区平移）推给后端，并记入 shown。激活期的每一帧与
/// 退场帧都走 `set_widget_bounds` 现有 ABI——动画不走第二条几何通道。
///
/// `T264`：推之前先叠上祖先链的显示偏移（`shown_offset_total`）。平移在
/// **绝对坐标域**做，落在减视口原点之前——偏移是"相对布局位置的视觉平移"，
/// 与滚动翻译是两件事、先后不能换。
fn[B : Backend] Widget::push_bounds_displayed(
  self : Widget[B],
  absolute : LogicalRect,
) -> Unit raise UiError {
  match self.handle {
    Some(h) => {
      let o = self.shown_offset_total()
      let shifted = LogicalRect(
        LogicalPoint(absolute.origin.x + o.x, absolute.origin.y + o.y),
        absolute.size,
      )
      let push = match self.enclosing_scroll_origin() {
        Some(so) =>
          LogicalRect(
            LogicalPoint(shifted.origin.x - so.x, shifted.origin.y - so.y),
            shifted.size,
          )
        None => shifted
      }
      self.shown_bounds = Some(push)
      Backend::set_widget_bounds(self.backend, h, push)
      // 自定义绘制面（`T101`）：几何变了就得重画——尺寸变了而清单不重算，
      // 画面会停在上一帧的大小上。放在 bounds 之后（后端此时才知道这块面
      // 多大，物理像素由它自己按 Scale 换）。零尺寸的帧直接跳过：窗口还没
      // 摆出来时每只控件都是 0×0，那种帧没有任何东西可画。
      if self.kind == WidgetKind::Custom {
        self.paint_custom(push.size)
      }
    }
    None => ()
  }
}

///|
/// 自定义绘制面的绘制一趟（`T101`）：调一次回调、把清单交给后端。
///
/// 为什么清单**不**在 Core 里缓存：这份清单的唯一消费者是后端，Core 留着它
/// 只会多出一份可能过期的真话；应用要重画就显式 `repaint`，比"猜缓存何时
/// 失效"可靠。
fn[B : Backend] Widget::paint_custom(
  self : Widget[B],
  size : LogicalSize,
) -> Unit raise UiError {
  match (self.custom_paint, self.handle) {
    (Some(paint), Some(h)) => {
      if size.width <= 0.0 || size.height <= 0.0 {
        return
      }
      let dl = DrawList()
      // 度量委托给后端（字体度量属于原生层，§18）。失败给 (0,0)：绘制回调
      // 不许 raise，而"量不到"在正常路径上只可能是空串。
      let backend = self.backend
      let env = PaintEnv::{
        size,
        measure: fn(text, font, bold) {
          Backend::measure_text(backend, text, font, bold) catch {
            _ => (0.0, 0.0)
          }
        },
        measure_tabular: fn(text, font, bold) {
          Backend::measure_text_tabular(backend, text, font, bold) catch {
            _ => (0.0, 0.0)
          }
        },
      }
      paint(dl, env)
      Backend::draw_custom(self.backend, h, dl)
    }
    _ => ()
  }
}

///|
/// 当前显示偏移的**真相**（`T264`）。拖动账要按"上一帧浮到哪儿"续算时读它；
/// 后端显示值那份不对外——显示永远只是真相的追赶。
pub fn[B] Widget::display_offset(self : Widget[B]) -> LogicalPoint {
  self.display_offset
}

///|
/// 设显示偏移，**立即**落到后端（`T264`）。跟手的那一行用它：拖动中每次移动
/// 都要当场对准指针，过场只会让手感发黏。
///
/// 写的是"相对布局位置的平移量"，不是绝对坐标：`(0, 0)` = 回到布局给它的位置。
/// 布局真相、命中测试、滚动行程一律不动（`Widget` 的 `frame` 仍是布局值）。
pub fn[B : Backend] Widget::set_display_offset(
  self : Widget[B],
  dx : Double,
  dy : Double,
) -> Unit raise UiError {
  self.check_open()
  let to = LogicalPoint(dx, dy)
  self.offset_anim = None
  self.display_offset = to
  self.shown_offset = to
  self.repush_offset_subtree()
}

///|
/// 这棵子树里有没有**任何一个**带原生句柄的控件（`T267`）。
///
/// 为什么需要它：偏移账的宿主常常是零句柄的布局节点（`VirtualList` 的行是
/// `Sized` 锁高壳，`Column` / `Row` / `Center` 也是），而 `shown_bounds` 只有
/// 自己带句柄时才被写（`push_bounds_displayed` 的 `Some(h)` 分支）。拿
/// `shown_bounds` 当"上没上屏"的判据在这些宿主上恒为 `None`——那一支会把
/// 每一趟让位都当成首推、当圈落到终点，视觉上就是"没有过场、瞬间到位"。
///
/// 真正决定"屏上有没有东西"的是子树里有没有句柄：行壳自己没有，行里的面板
/// 与文字有。已关闭的节点不算（它下面的句柄都归还了）。
fn[B] Widget::subtree_has_handle(self : Widget[B]) -> Bool {
  if self.closed {
    return false
  }
  match self.handle {
    Some(_) => true
    None => {
      for c in self.children {
        if c.subtree_has_handle() {
          return true
        }
      }
      false
    }
  }
}

///|
/// 设显示偏移，带过场（`T264`）。让位的行用它：位置从旧值平滑滑到新值。
///
/// 与 `set_display_offset` 共用同一本账，差别只在"落点还是过场"。真相没变
/// （`display_offset` 已是这个值）就零操作——进行中的插值不该被同一目标反复
/// 打断（与 `set_bounds` 的变更检测同一条原则）。
///
/// 还没上屏的控件不过场（首推建立初始态，SwiftUI 同规则）：拖动前行都在屏上，
/// 这一支只是兜底。"上没上屏"按**子树里有没有句柄**判（`T267`），不是按
/// 自己有没有 `shown_bounds`——行壳这类零句柄容器正是偏移的主要宿主。
pub fn[B] Widget::set_display_offset_animated(
  self : Widget[B],
  dx : Double,
  dy : Double,
  curve : AnimationCurve,
) -> Unit raise UiError {
  self.set_display_offset_animated_ms(dx, dy, curve, ANIMATION_DURATION_MS)
}

///|
/// 带**自定义时长**的偏移动画（`T266`）：与上一条同语义，只把 300ms 的默认档
/// 换成调用方给的毫秒数。
///
/// 为什么需要这一档：让位的"挤开"要慢于默认档才看得出连续——300ms 时相邻行
/// 一让就到位，观感偏"跳一下"；落位滑动仍要利落，所以不能把全局常量调大（那
/// 会把 bounds / opacity / move 三本账一起拖慢）。偏移这本账因此单独允许逐次
/// 指定时长，其余三本不变。
///
/// 契约：`duration_ms <= 0` 按默认档处理（不造"零时长动画"那种要额外一路分支
/// 的形状——零时长本来就该直接 `set_display_offset`）。
pub fn[B] Widget::set_display_offset_animated_ms(
  self : Widget[B],
  dx : Double,
  dy : Double,
  curve : AnimationCurve,
  duration_ms : Int32,
) -> Unit raise UiError {
  self.check_open()
  let to = LogicalPoint(dx, dy)
  if self.display_offset == to {
    return
  }
  self.display_offset = to
  let span = if duration_ms > 0 { duration_ms } else { ANIMATION_DURATION_MS }
  // "上没上屏"看子树（`T267`）：自己带句柄就一定在屏上；零句柄容器则由子树
  // 里那批有句柄的面板/文字代言。两者都没有才是真·没上屏。
  let painted = match self.shown_bounds {
    Some(_) => true
    None => self.subtree_has_handle()
  }
  if painted {
    self.offset_anim = Some(OffsetSpan::{
      curve,
      start_ms: None,
      from: self.shown_offset,
      to,
      duration_ms: span,
      repeat: Once,
    })
    self.mark_anim()
  } else {
    self.shown_offset = to
    self.offset_anim = None
  }
}

///|
/// 按当前 `shown_offset` 重推本子树（`T264`）：偏移一变，整棵子树都要跟着挪。
///
/// 为什么必须递归：偏移只有落在有句柄的控件上才推得动，而"整行浮起来"是在
/// 行根上设的——行根本身往往是零句柄的 `Sized`，真正要动的是行内的面板与
/// 文字。它们各自的 `frame` 是绝对坐标、不含偏移，所以每次偏移变化都得由
/// 它们自己重推一遍；`shown_offset_total` 会把整条链的和叠上去。
fn[B : Backend] Widget::repush_offset_subtree(
  self : Widget[B],
) -> Unit raise UiError {
  if self.closed {
    return
  }
  self.push_bounds_displayed(self.frame)
  for c in self.children {
    c.repush_offset_subtree()
  }
}

///|
/// 让这块自定义绘制面重画一次（`T101`）。用当前显示尺寸调一遍绘制回调，再
/// 把新清单交给后端——应用的数据变了（播放进度、频谱、表格内容）就调它。
///
/// 尺寸取"后端当下显示的那份"（`shown_bounds`，动画期也准），没推过就从
/// 布局的绝对矩形兜底；两者都没有（还没摆出来）就什么都不做——摆出来那次
/// 会自动画第一帧。
///
/// 非 Custom 控件调用它是空操作，不报错也不 raise：与 `set_text` 那类"有
/// 没有这个属性"的检查不是一回事——重画请求对任何控件都无意义，多调一次
/// 不该是个错误。
pub fn[B : Backend] Widget::repaint(self : Widget[B]) -> Unit raise UiError {
  self.check_open()
  if self.kind != WidgetKind::Custom {
    return
  }
  let size = match self.shown_bounds {
    Some(r) => r.size
    None => self.frame.size
  }
  self.paint_custom(size)
}

///|
/// 改自绘面的声明尺寸（`T350`）：文案变了、整块面要按新的字宽重新量时用它。
///
/// 与 `.width()` / `.height()` 的分工：那两条改的是**样式覆盖**（调用方按设计
/// 钉死的那一维），这一条改的是控件自己声明的**固有**尺寸——两者叠加时覆盖
/// 仍然赢，所以"按钮自适应文案"与"侧栏里一排等宽按钮"能同时成立。
///
/// 只标脏、不在这里画：新尺寸要等下一次布局把 bounds 推到后端（`set_bounds`
/// 里那次 `paint_custom`）才算数，当场画出来的仍是旧矩形。`mark_needs_layout`
/// 沿 parent 上溯到根，`App::step` 的 `flush_layout` 只看根那一位。
pub fn[B] Widget::set_custom_size(
  self : Widget[B],
  size : LogicalSize,
) -> Unit raise UiError {
  self.check_open()
  if self.kind != WidgetKind::Custom {
    raise Unsupported("只有自定义绘制面有声明尺寸")
  }
  let w = if size.width > 0.0 { size.width } else { 0.0 }
  let h = if size.height > 0.0 { size.height } else { 0.0 }
  if w == self.custom_size.width && h == self.custom_size.height {
    return
  }
  self.custom_size = LogicalSize(w, h)
  self.mark_needs_layout()
}

///|
/// 把"树上有动画账"的旗标立到 root 上（span 创建时调用）。只有 root 那份
/// 被 App 的泵读，泵靠它零开销跳过无动画的树。
fn[B] Widget::mark_anim(self : Widget[B]) -> Unit {
  let mut top = self
  while top.parent is Some(p) {
    top = p
  }
  top.needs_anim = true
}

///|
/// T84 动画泵的树级推进：本节点两条 span 各推进一帧，再递归子树。返回
/// (本圈是否真的推送过帧、树里还剩几条激活账)——run 的主循环拿第一项判断
/// "这圈有没有进展"，App 拿第二项收拾 root 的旗标与帧钟开关。
///
/// 推进规则（bounds 与 opacity 同一套）：`start_ms` 还是 `None` 是起跑圈——补记
/// 时刻、零推送（后端此刻显示的正是 from）；`0 < elapsed < 时长` 推中间帧（曲线进度
/// 的线性混合，走 `set_widget_bounds` / `set_widget_opacity` 现有 ABI）；
/// `elapsed >= 时长` 是退场——推**精确的 to** 不做插值（浮点上 lerp(a,b,1)
/// 未必逐位等 b，判据④靠这条绕行），账清零。时刻 `now` 由 pump 的调用方
/// 注入，动画模块一行不读时钟。
/// 起跑与否认 `None`，不认时刻的符号：注入钟 `native_time_ms` 是 int64 开机毫秒
/// 截成 Int32，开机满 2^31 毫秒（≈24.85 天）本身就读负数，`T219` 用 `start_ms < 0`
/// 当哨兵那一版在这种机器上每圈都"未起跑"，动画永不推进也永不退场。
/// 差值口径不受这条影响：Int32 减法的回绕补码正好给出真实差。
fn[B : Backend] Widget::pump_anim_tree(
  self : Widget[B],
  now : Int32,
) -> (Bool, Int32) raise UiError {
  if self.closed {
    return (false, 0)
  }
  let mut did = false
  let mut remain = 0
  match self.bounds_anim {
    Some(s) => {
      let elapsed = match s.start_ms {
        None => {
          s.start_ms = Some(now)
          0
        }
        Some(t) => now - t
      }
      // `T337`：相位由 anim_phase 统一算——Once 退场推精确 to 的浮点纪律
      // 不动；Loop/PingPong 永不退场，逐帧按折返后的相位插值。
      let (phase, done) = anim_phase(s.repeat, elapsed, s.duration_ms)
      if done {
        self.push_bounds_displayed(s.to)
        self.bounds_anim = None
        did = true
      } else if elapsed > 0 {
        let k = s.curve.progress(phase)
        self.push_bounds_displayed(anim_lerp_rect(s.from, s.to, k))
        did = true
        remain = remain + 1
      } else {
        remain = remain + 1
      }
    }
    None => ()
  }
  match self.opacity_anim {
    Some(s) => {
      let elapsed = match s.start_ms {
        None => {
          s.start_ms = Some(now)
          0
        }
        Some(t) => now - t
      }
      let (phase, done) = anim_phase(s.repeat, elapsed, s.duration_ms)
      if done {
        self.push_opacity_displayed(s.to)
        self.opacity_anim = None
        did = true
      } else if elapsed > 0 {
        let k = s.curve.progress(phase)
        self.push_opacity_displayed(anim_lerp_scalar(s.from, s.to, k))
        did = true
        remain = remain + 1
      } else {
        remain = remain + 1
      }
    }
    None => ()
  }
  match self.offset_anim {
    Some(s) => {
      let elapsed = match s.start_ms {
        None => {
          s.start_ms = Some(now)
          0
        }
        Some(t) => now - t
      }
      // `T337`：偏移恒 Once，相位统一走 anim_phase（行为与原来逐位同值）。
      let (phase, done) = anim_phase(s.repeat, elapsed, s.duration_ms)
      if done {
        // 退场帧推**精确的 to**（同 bounds 那条浮点绕行）
        self.shown_offset = s.to
        self.repush_offset_subtree()
        self.offset_anim = None
        did = true
      } else if elapsed > 0 {
        let k = s.curve.progress(phase)
        self.shown_offset = anim_lerp_point(s.from, s.to, k)
        self.repush_offset_subtree()
        did = true
        remain = remain + 1
      } else {
        remain = remain + 1
      }
    }
    None => ()
  }
  match self.color_anim {
    Some(s) => {
      let elapsed = match s.start_ms {
        None => {
          s.start_ms = Some(now)
          0
        }
        Some(t) => now - t
      }
      let (phase, done) = anim_phase(s.repeat, elapsed, s.duration_ms)
      if done {
        // 退场帧推精确的 to（同 bounds 的浮点绕行）
        self.push_foreground_displayed(s.style, s.to)
        self.color_anim = None
        did = true
      } else if elapsed > 0 {
        let k = s.curve.progress(phase)
        self.push_foreground_displayed(
          s.style,
          anim_lerp_color(s.from, s.to, k),
        )
        did = true
        remain = remain + 1
      } else {
        remain = remain + 1
      }
    }
    None => ()
  }
  for c in self.children {
    let (cd, cr) = c.pump_anim_tree(now)
    if cd {
      did = true
    }
    remain = remain + cr
  }
  (did, remain)
}

///|
/// T84 动画泵的 opacity 落点：把一份 0..1 的透明度真推给后端并记入 shown。
/// 激活期的每一帧与退场帧都走 `set_widget_opacity` 现有 ABI（`T84` 破 §32
/// 豁免的那条通道）。
fn[B : Backend] Widget::push_opacity_displayed(
  self : Widget[B],
  v : Double,
) -> Unit raise UiError {
  match self.handle {
    Some(h) => {
      self.shown_opacity = Some(v)
      Backend::set_widget_opacity(self.backend, h, v)
    }
    None => ()
  }
}

///|
/// `T337` 动画泵的前景色落点：把一份插值出来的颜色塞进记账时的那份样式，
/// 走 `set_widget_style` 现有通道整份下发（样式是逐字段 Option 的值类型，
/// 只换 foreground 一格；背景/字号等照旧），并记入 shown。
fn[B : Backend] Widget::push_foreground_displayed(
  self : Widget[B],
  style : Style,
  c : Color,
) -> Unit raise UiError {
  match self.handle {
    Some(h) => {
      self.shown_foreground = Some(c)
      Backend::set_widget_style(self.backend, h, Style::{
        ..style,
        foreground: Some(c),
      })
    }
    None => ()
  }
}

///|
/// T84 没接帧钟时的退化路径：所有激活账当圈直接落**精确的 to**、账清零——
/// 变更点即落点，与无动画树逐位同值（判据④的无动画基线就是这么保持的）。
/// 返回 (是否推送过、剩余账数恒为 0)。
fn[B : Backend] Widget::retire_anim_tree(
  self : Widget[B],
) -> (Bool, Int32) raise UiError {
  if self.closed {
    return (false, 0)
  }
  let mut did = false
  match self.bounds_anim {
    Some(s) => {
      self.push_bounds_displayed(s.to)
      self.bounds_anim = None
      did = true
    }
    None => ()
  }
  match self.opacity_anim {
    Some(s) => {
      self.push_opacity_displayed(s.to)
      self.opacity_anim = None
      did = true
    }
    None => ()
  }
  match self.offset_anim {
    Some(s) => {
      self.shown_offset = s.to
      self.repush_offset_subtree()
      self.offset_anim = None
      did = true
    }
    None => ()
  }
  match self.color_anim {
    Some(s) => {
      self.push_foreground_displayed(s.style, s.to)
      self.color_anim = None
      did = true
    }
    None => ()
  }
  let mut remain = 0
  for c in self.children {
    let (cd, cr) = c.retire_anim_tree()
    if cd {
      did = true
    }
    remain = remain + cr
  }
  (did, remain)
}

///|
/// 最近一层滚动容器的视口原点（绝对坐标），没有则 `None`。
/// `set_bounds` 用它把绝对矩形平移成文档坐标；scroll 自己的 `frame`
/// 由 `do_layout` 先序写回（Scroll 的 Placed 排在其子树之前），所以
/// 走到这里时祖先的视口原点总是已知的。
fn[B] Widget::enclosing_scroll_origin(self : Widget[B]) -> LogicalPoint? {
  let mut p = self.parent
  let mut found : LogicalPoint? = None
  while p is Some(w) {
    if w.kind == WidgetKind::Scroll {
      found = Some(w.frame.origin)
      break
    }
    p = w.parent
  }
  found
}

///|
/// 把滚动内容区的尺寸（滚动行程）推给后端：后端据此给文档视图定尺寸
/// （NSScrollView 的 documentView）、并按主轴配滚动条。约束与 `layout_scroll`
/// 里那一次测量**同一份**（松约束 + 主轴放开），所以推下去的数就是布局
/// 刚刚算出的内容尺寸，两个地方不会各说各话。
fn[B : Backend] Widget::push_scroll_content(
  self : Widget[B],
) -> Unit raise UiError {
  match self.handle {
    Some(h) => {
      let child = self.only_child("Scroll")
      let c = BoxConstraints::loose(
        self.frame.size.width,
        self.frame.size.height,
      )
      let content = measure(
        child.to_layout_spec(),
        unbounded_main(self.axis, c),
      )
      Backend::set_scroll_content(self.backend, h, self.axis, content)
      self.push_scroll_gutter()
    }
    None => ()
  }
}

///|
/// 应用要求的常驻滚动条轨道宽（`T413`）：逻辑像素，0 = 没要求（沿用后端的
/// overlay 默认）。`push_scroll_content` 每次推内容尺寸时顺手推一次，所以"轨道
/// 在不在这"跟内容尺寸走同一条布局通道、不会各说各话。
fn[B] Widget::set_scroll_gutter_width(
  self : Widget[B],
  width : Double,
) -> Unit raise UiError {
  self.check_open()
  if self.kind != WidgetKind::Scroll {
    raise Unsupported("只有 Scroll 有滚动条轨道")
  }
  self.gutter_width = width
}

///|
/// 把常驻轨道的意愿推给后端。宽度 0 = 从没要求过：不推，后端的 overlay 默认
/// 继续生效（不改变任何既有窗口的外观）。
fn[B : Backend] Widget::push_scroll_gutter(
  self : Widget[B],
) -> Unit raise UiError {
  if self.gutter_width <= 0.0 {
    return
  }
  match self.handle {
    Some(h) =>
      Backend::set_scroll_gutter(self.backend, h, self.axis, self.gutter_width)
    None => ()
  }
}

///|
pub fn[B : Backend] Widget::bounds(
  self : Widget[B],
) -> LogicalRect raise UiError {
  self.check_open()
  match self.handle {
    Some(h) => Backend::widget_bounds(self.backend, h)
    None => self.frame
  }
}

///|
/// 原生固有尺寸：叶子问后端（字体度量属于原生层，§18），布局节点为零。
pub fn[B : Backend] Widget::intrinsic_size(
  self : Widget[B],
) -> LogicalSize raise UiError {
  match self.handle {
    Some(h) => self.leaf_intrinsic(h)
    None => LogicalSize::zero()
  }
}

///|
/// MenuRow 的 CSS padding 账：内容尺寸由后端报（字体度量属于原生层，§18），
/// padding 由 Core 在这一处加（宽 +左右、高 +上下）——零 insets 是 no-op，
/// 其余叶子不设 insets。`intrinsic_size` 读回与 `to_layout_spec` 的固有值
/// 共用这个账，不出现"读回一个样、摆出来另一个样"。背景画在按钮自己的
/// bounds 里，加 padding 即背景长大。
///
/// 定宽/定高覆盖（`T94`）也在这一处消费：外观链 `.width()`/`.height()` 存进
/// 自层样式（同 `own_margin` 的口径——非继承，不经祖先链层叠），Some 的那维
/// 盖掉的就是**最终那一维**——MenuRow 的 insets 只在未覆盖时才加进去，覆盖
/// 生效时 100.0 就是 100.0，不再叠 insets。普通叶子与 MenuRow 因此同一语义。
///
/// 只服务叶子（带句柄的控件）；Row/Column/Scroll 等纯布局节点走各自的 spec
/// 分支，`.width()` 打在上面会被存下但无人消费——容器定宽请用
/// `Widget::sized`（评审中项记案）。
fn[B : Backend] Widget::leaf_intrinsic(
  self : Widget[B],
  h : NativeHandle,
) -> LogicalSize raise UiError {
  let base = Backend::widget_intrinsic_size(self.backend, h)
  // 自层样式的两维覆盖直读（不构造空样式——无样式叶子每次测量零开销）。
  let own_w = match self.style {
    Some(s) => s.width
    None => None
  }
  let own_h = match self.style {
    Some(s) => s.height
    None => None
  }
  match self.kind {
    WidgetKind::MenuRow =>
      LogicalSize(
        match own_w {
          Some(fixed) => fixed
          None => base.width + self.insets.horizontal()
        },
        match own_h {
          Some(fixed) => fixed
          None => base.height + self.insets.vertical()
        },
      )
    // 自定义绘制面（`T101`）：固有尺寸取声明值，不问后端——那块面没有系统
    // 外观，多大是应用的账（后端那边量出来只会是 0）。`.width()`/`.height()`
    // 的覆盖在这里同样生效，与普通叶子一条规矩。
    WidgetKind::Custom | WidgetKind::WebView =>
      LogicalSize(
        match own_w {
          Some(fixed) => fixed
          None => self.custom_size.width
        },
        match own_h {
          Some(fixed) => fixed
          None => self.custom_size.height
        },
      )
    _ =>
      LogicalSize(
        match own_w {
          Some(fixed) => fixed
          None => base.width
        },
        match own_h {
          Some(fixed) => fixed
          None => base.height
        },
      )
  }
}

///|
/// 挂接子控件（§8）。已被持有的控件不能二次归属，否则窗口销毁时会出现
/// 两个父级各自销毁同一个原生对象——文档 §47 风险 2 的另一种形态。
pub fn[B] Widget::add_child(
  self : Widget[B],
  child : Widget[B],
) -> Unit raise UiError {
  self.check_open()
  if self.kind == WidgetKind::Spacer {
    raise Unsupported("Spacer 不能有子控件")
  }
  if child.closed {
    raise Destroyed
  }
  if child.attached {
    raise AlreadyOwned
  }
  child.attached = true
  child.parent = Some(self)
  self.children.push(child)
}

///|
/// 销毁控件：先销毁叶子（原生对象在这里消失），再清 Core 引用。
/// 子树整棵一起关闭，因为 §8 的所有权是"容器持有子项"。
/// 0.1 不提供"从父级摘下单个控件"——那需要控件的引用身份比较，等 §40 的
/// 动态列表真要用时再设计，避免现在塞进一个语义含糊的 API。
pub fn[B : Backend] Widget::close_tree(self : Widget[B]) -> Unit raise UiError {
  if self.closed {
    raise Destroyed
  }
  // 响应式容器（`T285`）：先停 effect 再关子树——effect 的闭包捕获本节点，
  // 若不摘，关树后信号一变它会再跑（虽被 `closed` 挡下，订阅仍悬空）。
  match self.reactive_effect {
    Some(e) => e.stop()
    None => ()
  }
  // 键控列表（`T286`）：同一条规矩。
  match self.for_effect {
    Some(e) => e.stop()
    None => ()
  }
  // 内容树根上的窗口链（`T287`）：根关掉后链作废，别留给已销毁的句柄表。
  self.window = None
  for c in self.children {
    c.close_tree()
  }
  self.children = []
  match self.handle {
    Some(h) => {
      Backend::destroy_widget(self.backend, h)
      self.handle = None
    }
    None => ()
  }
  self.handlers = []
  // 传播阶段的两张表跟直派那张一起清（§47 风险 1 的闭包泄漏检查同账）
  self.capture_handlers = []
  self.bubble_handlers = []
  self.parent = None
  self.attached = false
  self.closed = true
}

///|
/// 树中叶子控件数（含自身），用来断言"销毁后后端句柄归零"。
pub fn[B] Widget::leaf_count(self : Widget[B]) -> Int32 {
  let mut n = match self.handle {
    Some(_) => 1
    None => 0
  }
  for c in self.children {
    n = n + c.leaf_count()
  }
  n
}

///|
/// 收集子树里所有叶子的原生句柄，供 `Window::set_content` 挂接到窗口（§8）。
/// 布局节点没有句柄，因此不出现在结果里——这正是 §14 那条决定的直接体现。
fn[B] Widget::collect_native(
  self : Widget[B],
  out : Array[NativeHandle],
) -> Unit {
  match self.handle {
    Some(h) => out.push(h)
    None => ()
  }
  for c in self.children {
    c.collect_native(out)
  }
}

///|
/// 内容树里**声明序第一个**可聚焦控件（`T359` ①）。先序、含自身——纯布局
/// 容器没有 `focusable`，自然被跳过；已关掉的子树不参与（浮层刚关时树上还
/// 留着残影，不该被选中）。
fn[B] Widget::first_focusable(self : Widget[B]) -> Widget[B]? {
  if self.focusable && !self.closed {
    return Some(self)
  }
  for c in self.children {
    match c.first_focusable() {
      Some(w) => return Some(w)
      None => ()
    }
  }
  None
}

///|
/// 按挂接目标收集 (容器, 叶子) 对（`T74`）：`None` = 挂进窗口。Scroll 有原生
/// 对象，它的子树挂进**它**而不是窗口；嵌套 Scroll 时每层子树认自己那层。
/// 先序遍历，与 `collect_native` 同序——挂接顺序就是 Tab 顺序（§14）。
fn[B] Widget::collect_attach(
  self : Widget[B],
  container : NativeHandle?,
  out : Array[(NativeHandle?, NativeHandle)],
) -> Unit {
  match self.handle {
    Some(h) => {
      out.push((container, h))
      // Scroll / Panel 认领自己的子树；其余带句柄的都是叶子（§14），没有子树
      // 可言。Panel 与 Scroll 同形：它的原生 view 是子树的挂接容器。
      let claims = self.kind == WidgetKind::Scroll ||
        self.kind == WidgetKind::Panel
      let inner = if claims { Some(h) } else { container }
      for c in self.children {
        c.collect_attach(inner, out)
      }
    }
    None =>
      for c in self.children {
        c.collect_attach(container, out)
      }
  }
}

///|
/// 沿 `parent` 链上溯到内容树根，读根上注入的窗口句柄（`T287`，§53.10-⑪）。
/// 只有 `Window::set_content` 装入的根存 `window`，其余节点不各存一份——树形
/// 一变（换根、包覆盖层）只需刷根，子节点沿链读到的一定是最新的那一份。
fn[B] Widget::owner_window(self : Widget[B]) -> NativeHandle? {
  let mut cur = self
  while true {
    match cur.parent {
      Some(p) => cur = p
      None => break
    }
  }
  cur.window
}

///|
/// 把**刚加进树**的子树补挂到后端（`T287`，§53.10-⑪ 的 window 链）。
///
/// `Window::set_content` 只挂"装树那一刻已经在的叶子"；`reactive` 换子树、
/// `For` 增删行是在之后发生的，新叶子的原生 view 没人挂——真窗上就是"树上
/// 有了、屏幕上没有"。这里按 `collect_attach` 同一条规则给新子树补挂：
/// 最近的认领子树祖先（Scroll / Panel）当容器，没有就挂窗口。
///
/// 删除侧的回收不在这里做：`Widget::close_tree` 的 `destroy_widget` 本来就会
/// 把 view 从 superview 摘下（mac 半 `removeFromSuperview`、mock 半摘 z_order），
/// 多调一次 `detach_widget` 反而要区分"容器子控件不在窗口级列表"。
fn[B : Backend] Widget::attach_subtree(self : Widget[B]) -> Unit raise UiError {
  let window = self.owner_window()
  match window {
    None => () // 还没装进窗口：`set_content` 会整棵挂，这里不抢跑
    Some(wh) => {
      // 最近的 Scroll/Panel 祖先认领它的子树（与 `collect_attach` 同规则）。
      let mut container : NativeHandle? = None
      let mut cur = self
      while true {
        match cur.parent {
          Some(p) => {
            match p.handle {
              Some(h) =>
                if p.kind == WidgetKind::Scroll || p.kind == WidgetKind::Panel {
                  container = Some(h)
                  break
                }
              None => ()
            }
            cur = p
          }
          None => break
        }
      }
      let pairs : Array[(NativeHandle?, NativeHandle)] = []
      self.collect_attach(container, pairs)
      for pair in pairs {
        match pair.0 {
          Some(c) => Backend::attach_widget_to(self.backend, c, pair.1)
          None => Backend::attach_widget(self.backend, wh, pair.1)
        }
      }
      // 新子树还没有帧（`do_layout` 只写已在那轮布局里的项），沿父链标脏，
      // 下轮 `App::flush_layout` 重排时连新叶子一起写。换树类调用方
      // （`reactive`/`For`）也各自标过，这里是幂等的。
      self.mark_needs_layout()
    }
  }
}

///|
/// 按坐标命中子树里的叶子（`Window::widget_at` 的实现）。
///
/// 只有**叶子**在 Core 里有矩形：`do_layout` 写回的是 `Placed` 那批带 id 的项，而纯布局
/// 节点没有句柄、也就没有 id，进不了那批项（上面 `do_layout` 里 `find_by_id` 那一步）。
/// 所以这里不是在矩形之间做层叠挑选，而是按绘制顺序走一遍树、留**最后一个**含住这个点的
/// 叶子：`Stack` 的数组靠后画在上层（§14、`apply_layers` 那段），其余容器互不重叠，
/// 于是"后遍历到的赢"这一条对所有容器都恰好正确。
fn[B] Widget::hit_test(self : Widget[B], p : LogicalPoint) -> Widget[B]? {
  // 鼠标穿透层（`T467` ③）整棵子树都不参与命中：它画在最上面、只为看，
  // 抓住指针就会把下面那层的框选/悬停全截走。子树也跳过——穿透的是一层
  // 浮层，不是"这块面自己不收、里面的子控件照收"。
  if self.mouse_transparent {
    return None
  }
  let here : Widget[B]? = match self.handle {
    Some(_) => if self.frame.contains(p) { Some(self) } else { None }
    None => None
  }
  let mut found = here
  for c in self.children {
    // 后画的盖住先画的（§14：Stack 数组靠后的在上层，其余容器互不重叠），
    // 同一个点被两层都含住时取后面那一次。
    found = match c.hit_test(p) {
      None => found
      deeper => deeper
    }
  }
  found
}

///|
/// 算出整棵子树的**绘画顺序**（从顶层到底层），`Window::set_content` 在挂载之后
/// 调，把结果整份推给后端（`Backend::set_paint_order`，`T29`）。
///
/// 规则就是 §14 的层叠契约本身，不再借原生 z-order 的增量去凑：
/// - 普通容器（Row / Column / …）：先序、数组顺序——先声明的画在上层。
/// - `Stack`：把整棵子树的叶子按先序收齐后**倒过来**——数组靠后的画在上层。
///   Stack 因此"认领"它下面所有叶子（含嵌套容器里的），和旧实现里 `raise_leaves`
///   递归整棵子树是同一件事，只是这里一次算清、不再逐个 raise。
///
/// 为什么能整份推而不是逐个 raise：`raise_widget` 假定"层叠 = 原生 z-order"，自绘
/// 后端（§51 的 Backend #2）没有 z-order，它要的正是这份列表。Core 只说"顺序是什么"，
/// 后端自己决定怎么落（原生控件后端翻译成 z-order，自绘后端存下来当绘制顺序）。
fn[B] Widget::paint_order(self : Widget[B], out : Array[NativeHandle]) -> Unit {
  if self.kind == WidgetKind::Stack {
    let leaves : Array[NativeHandle] = []
    self.collect_native(leaves)
    for i = leaves.length() - 1; i >= 0; i = i - 1 {
      out.push(leaves[i])
    }
  } else if self.kind == WidgetKind::Panel {
    // 面板是**背景**：它必须垫在子控件下面，不能盖住自己的内容。先序会把它
    // 推在子控件之前（= 更靠顶层，见 §14 的层叠契约），那样面板的不透明底色
    // 会把整段文字/按钮抹掉——真窗上的现象就是"只有一条条纯色带，字和控件
    // 全不见"。所以面板这一格反过来：先收子树，最后推自己。
    for c in self.children {
      c.paint_order(out)
    }
    match self.handle {
      Some(h) => out.push(h)
      None => ()
    }
  } else {
    match self.handle {
      Some(h) => out.push(h)
      None => ()
    }
    for c in self.children {
      c.paint_order(out)
    }
  }
}

///|
/// 把这棵子树整体提到兄弟之上（`T265`）。
///
/// 为什么要整棵子树、而不是只提自己一格：真正决定"谁盖住谁"的是每个**有句柄**
/// 的原生视图各自的 z 序。只提面板会让面板反过来压住自己的文字——`paint_order`
/// 里 Panel 是背景、故意垫在子控件下面（那条注释记的就是"只有纯色带、字全不见"
/// 的真窗事故）。所以照 `paint_order` 收齐整棵子树，再**倒序** raise：先提最
/// 底层的、最后提最顶层的，子树内部的相对层叠原样保留，整棵一起浮到最上。
///
/// 与 `set_paint_order` 的关系是分工，不是抢位：那条是"整窗顺序照声明算"，
/// 这条是"临时把这一棵提到最上"。两者不打架——`relayout` 只在树形变了才重推
/// 整份顺序（`push_order_chains` 先比对、相等就跳过），所以重复提是幂等的；
/// 行重建时整份顺序重推，提升自动失效、不必手动复原。
///
/// **调用频率按语义定，不按最便宜的那股后端定**（`T269`）：mac 的 `addSubview`
/// 很便宜，GTK 那股却没有 z-order 重排 API——提层只能 `unparent` + 重新挂进
/// `GtkFixed`，等于 unmap/map 一整轮。所以别"每帧都调"，只在层叠可能变了的
/// 时刻调（lunamusic 是跨槽位那一下，见 `raise_drag_row`）；每帧调在 Linux 上
/// 会每帧重 realize 几个控件，肉眼可见地闪。
///
/// 后端给不出层叠就静默缺席（自绘后端、GTK 的假头构建那一支）：层叠是观感
/// 事实，不进布局测量、不进命中测试，不是任何判据的输入，所以这里不 raise。
pub fn[B : Backend] Widget::bring_to_front(self : Widget[B]) -> Unit {
  let order : Array[NativeHandle] = []
  self.paint_order(order)
  for i = order.length() - 1; i >= 0; i = i - 1 {
    Backend::raise_widget(self.backend, order[i]) catch {
      _ => ()
    }
  }
}

///|
/// 沿 Core 树找叶子控件；`do_layout` 用它把算好的矩形写回控件。
/// id 来自全局句柄表，所以窗口与控件不会互相冒充（§6）。
pub fn[B] Widget::find_by_id(self : Widget[B], id : Int32) -> Widget[B]? {
  match self.handle {
    Some(mine) =>
      if mine.id == id {
        Some(self)
      } else {
        lookup_children(self.children, id)
      }
    None => lookup_children(self.children, id)
  }
}

///|
/// 按整个 `EventTarget`（id + generation，`T49`）在树里找控件。和 `find_by_id`
/// 同一条遍历，命中条件多了 generation——`do_layout` 那个调用点按 `Placed.id`
/// 找控件，没有 generation 可比，仍走 `find_by_id`。
pub fn[B] Widget::find_by_target(
  self : Widget[B],
  t : EventTarget,
) -> Widget[B]? {
  match self.handle {
    Some(mine) =>
      if EventTarget::of(mine) == t {
        Some(self)
      } else {
        lookup_children_target(self.children, t)
      }
    None => lookup_children_target(self.children, t)
  }
}

///|
fn[B] lookup_children_target(
  children : Array[Widget[B]],
  t : EventTarget,
) -> Widget[B]? {
  let mut found : Widget[B]? = None
  for c in children {
    match c.find_by_target(t) {
      Some(w) => found = Some(w)
      None => ()
    }
  }
  found
}

///|
fn[B] lookup_children(children : Array[Widget[B]], id : Int32) -> Widget[B]? {
  let mut found : Widget[B]? = None
  for c in children {
    match c.find_by_id(id) {
      Some(w) => found = Some(w)
      None => ()
    }
  }
  found
}

///|
/// 接入 §14 的布局引擎：控件树 -> LayoutSpec。
/// 叶子的固有尺寸来自后端测量，容器用 Core 侧的 spacing/insets。
pub fn[B : Backend] Widget::to_layout_spec(
  self : Widget[B],
) -> LayoutSpec raise UiError {
  match self.kind {
    WidgetKind::Spacer => LayoutSpec::Spacer
    WidgetKind::Row =>
      LayoutSpec::Row(LineSpec::{
        axis: Horizontal,
        spacing: self.spacing,
        children: self.child_specs(),
        cross_align: self.cross_align,
      })
    WidgetKind::Column =>
      LayoutSpec::Column(LineSpec::{
        axis: Vertical,
        spacing: self.spacing,
        children: self.child_specs(),
        cross_align: self.cross_align,
      })
    WidgetKind::Padding => {
      let child = self.only_child("Padding")
      LayoutSpec::Padding(PaddingSpec::{
        insets: self.insets,
        child: child.to_layout_spec(),
      })
    }
    WidgetKind::Center => {
      let child = self.only_child("Center")
      LayoutSpec::Center(CenterSpec::{ child: child.to_layout_spec(), })
    }
    WidgetKind::Stack =>
      LayoutSpec::Stack(StackSpec::{ children: self.child_specs(), })
    WidgetKind::Grid =>
      LayoutSpec::Grid(GridSpec::{
        columns: self.columns,
        spacing: self.spacing,
        children: self.child_specs(),
      })
    WidgetKind::Scroll => {
      let child = self.only_child("Scroll")
      LayoutSpec::Scroll(ScrollSpec::{
        id: self.need_handle().id,
        axis: self.axis,
        child: child.to_layout_spec(),
      })
    }
    WidgetKind::Panel => {
      let child = self.only_child("Panel")
      let insets = match self.style {
        Some(s) =>
          match s.padding {
            Some(e) => e
            None => EdgeInsets::zero()
          }
        None => EdgeInsets::zero()
      }
      LayoutSpec::Panel(PanelSpec::{
        id: self.need_handle().id,
        insets,
        child: child.to_layout_spec(),
      })
    }
    WidgetKind::Sized => {
      let child = self.only_child("Sized")
      LayoutSpec::Sized(SizedSpec::{
        width: self.fixed_w,
        height: self.fixed_h,
        child: child.to_layout_spec(),
      })
    }
    // 响应式容器（`T285`）：布局上透明——子项按响应式节点的框架原样摆放，
    // 容器自己不占矩形、不产生 Placed。子项由 effect 每次依赖变时重建。
    WidgetKind::Reactive => self.only_child("Reactive").to_layout_spec()
    // 键控列表（`T286`）：垂直 Column 形态。子项数组由键控 diff 维护，
    // 布局侧与 Column 完全同构（spacing 透传、child_specs 逐行）。
    WidgetKind::For =>
      LayoutSpec::Column(LineSpec::{
        axis: Vertical,
        spacing: self.spacing,
        children: self.child_specs(),
        cross_align: self.cross_align,
      })
    _ => {
      let h = self.need_handle()
      LayoutSpec::Leaf(LeafSpec::{
        id: h.id,
        intrinsic: self.leaf_intrinsic(h),
        expand: self.expand,
        // MenuRow 要铺满交叉轴（画册左栏一行一项，选中高亮铺满整行宽度），主轴保持
        // 固有——见 LeafSpec.fill_cross 的说明。其余叶子保持固有尺寸。
        fill_cross: self.kind == WidgetKind::MenuRow,
      })
    }
  }
}

///|
/// `T87①` 的 margin 读取口：只读这一层自己的 Style（§15 的局部覆盖）。
/// margin 非继承（CSS 的 margin 同一条规矩）——容器设的 margin 是"容器这层
/// 与周围拉开多少"，不该漏给子项；Theme 第一版也不给 margin（主题只给配色/
/// 字号，§16 的默认样式表里没有它），所以自层直读就是全部语义，不经
/// `resolved_style` 的祖先链去层叠。
fn[B] Widget::own_margin(self : Widget[B]) -> EdgeInsets? {
  match self.style {
    Some(s) => s.margin
    None => None
  }
}

///|
fn[B : Backend] Widget::child_specs(
  self : Widget[B],
) -> Array[LayoutSpec] raise UiError {
  let out : Array[LayoutSpec] = []
  for c in self.children {
    let mut s = c.to_layout_spec()
    // `T87①` 外边距进布局：容器摆子项 = 子项 + margin（"这一层和周围拉开
    // 多少"，与 insets 的"容器把子项往里压多少"各归各——条目原句）。载体是
    // 既有 `Padding` 节点：外扩（占用长大）与内缩（frame 缩进）的几何账都在
    // layout.mbt 的 measure/layout 同一处算（§14 的归属不动，`T55` 标脏语义
    // 同族——margin 变了 `set_style` 已经标脏，下一轮 step 重排就追上），这里
    // 不立第二把尺。包层顺序在 Expand **里面**：弹性项的 margin 先吃掉自己
    // 这一圈、再谈吃剩余空间——`count_expand` 认的还是最外层 Expand。
    // 未设置或全零不包节点：spec 逐位不变，无 margin 的树布局账逐位照旧。
    let mut wrapped = false
    match c.own_margin() {
      Some(e) =>
        if e.horizontal() > 0.0 || e.vertical() > 0.0 {
          s = LayoutSpec::Padding(PaddingSpec::{ insets: e, child: s, })
          wrapped = true
        }
      None => ()
    }
    // 叶子的弹性记在 LeafSpec.expand 上；容器要参与剩余空间分配，只能在它
    // 外面包一层 Expand——否则它后面兄弟项会被推进无限区。Scroll 虽然占用
    // 原生对象（T74），但在行里同样靠 Expand 吃剩余主轴（右栏滚动的宽度、
    // 列表滚动的剩余高度都从这来），所以它也走这一包。配了 margin 的弹性
    // 子项（叶子也含）同账：margin 包层在外面再包 Expand，弹性才认得。
    out.push(
      if c.expand &&
        (c.kind.is_layout_only() || c.kind == WidgetKind::Scroll || wrapped) {
        LayoutSpec::Expand(s)
      } else {
        s
      },
    )
  }
  out
}

///|
fn[B] Widget::only_child(
  self : Widget[B],
  what : String,
) -> Widget[B] raise UiError {
  if self.children.length() != 1 {
    raise OperationFailed("\{what} 必须恰好有一个子控件")
  }
  self.children[0]
}

///|
/// 测量整棵子树的固有尺寸（§14）。
pub fn[B : Backend] Widget::measure(
  self : Widget[B],
  c : BoxConstraints,
) -> LogicalSize raise UiError {
  measure(self.to_layout_spec(), c)
}

///|
/// 在给定框架内布局，把每个叶子的绝对边界写回后端（§14、§18 的公共入口）。
/// 返回值与 `layout` 的一致，方便断言。
pub fn[B : Backend] Widget::do_layout(
  self : Widget[B],
  frame : LogicalRect,
) -> Array[Placed] raise UiError {
  self.check_open()
  let placed : Array[Placed] = []
  layout(self.to_layout_spec(), frame, placed)
  for p in placed {
    match self.find_by_id(p.id) {
      Some(w) => {
        // `T74`：滚动容器的视口先就位，内容尺寸（滚动行程）紧跟着推——
        // 后端要先有视口与文档尺寸，子树的文档坐标才有处可落。
        w.set_bounds(p.frame)
        if w.kind == WidgetKind::Scroll {
          w.push_scroll_content()
        }
      }
      None => raise InvalidHandle
    }
  }
  placed
}

///|
/// 通用订阅：`accept` 决定放行哪些事件，返回 handler id。
/// handler 失败会沿 `dispatch` 传出，控件不吞异常（§33）。
pub fn[B] Widget::on(
  self : Widget[B],
  accept : (Event) -> Bool,
  handler : (Event) -> Unit raise UiError,
) -> Int32 raise UiError {
  self.check_open()
  let id = self.next_handler_id
  self.next_handler_id = id + 1
  self.handlers.push(HandlerEntry::{ id, accept, call: handler, })
  id
}

///|
/// 当前 handler 数：`close_tree` 之后应为 0（§47 风险 1 的闭包泄漏检查）。
pub fn[B] Widget::handler_count(self : Widget[B]) -> Int32 {
  self.handlers.length()
}

///|
/// 派发一个事件到本控件的 handler，返回调用次数。
///
/// 先把本轮开始的 handler 快照出来再遍历：只快照长度的写法会在
/// "handler 把自家控件关掉"（换整棵内容树，例如列表删除一行）之后按下标读到
/// 已经被 `close_tree` 清空的数组，越界崩溃。快照之后还多一道闸门——控件一旦
/// 被销毁，本轮剩余 handler 不再调用，它们绑定的原生对象已经不在了。
pub fn[B] Widget::fire(self : Widget[B], ev : Event) -> Int32 raise UiError {
  self.fire_round(ev, self.handlers, None)
}

///|
/// 直派回合的公共芯（`T88①` 抽出，`fire` 与直派账共用一份回合账）：快照 →
/// 逐格 accept → 放行调用。`record` 只在开账时非 None；挡下的格子也记
/// （"accept 与否"的另一半）。语义与旧 fire 逐位同值——accept 每格恰好
/// 裁决一次、快照后中途关账的剩余格子既不调用也不记。
fn[B] Widget::fire_round(
  self : Widget[B],
  ev : Event,
  entries : Array[HandlerEntry],
  record : ((Bool) -> Unit)?,
) -> Int32 raise UiError {
  if self.closed {
    raise Destroyed
  }
  let round : Array[HandlerEntry] = []
  let n = entries.length()
  for i = 0; i < n; i = i + 1 {
    round.push(entries[i])
  }
  let mut hits = 0
  for e in round {
    if self.closed {
      ()
    } else {
      let accepted = (e.accept)(ev)
      match record {
        Some(rec) => rec(accepted)
        None => ()
      }
      if accepted {
        (e.call)(ev)
        hits = hits + 1
      }
    }
  }
  hits
}

///|
/// 传播阶段的拦截口（§9/§10 的 capture 语义，`T86⑨`）：capture 自根向 target
/// 走，中途某只控件的拦截口返回 false 即停止后续阶段——target 直派（既有账）
/// 与冒泡都不跑。装了拦截口而不返回 false，对事件路径零影响。
///
/// handler 的失败沿 `dispatch` 传出（§33，与直派同账）；handler id 与 `on`
/// 的直派订阅同一个编号空间（`close_tree` 一起清零）。
pub fn[B] Widget::on_capture(
  self : Widget[B],
  accept : (Event) -> Bool,
  handler : (Event) -> Bool raise UiError,
) -> Int32 raise UiError {
  self.check_open()
  let id = self.next_handler_id
  self.next_handler_id = id + 1
  self.capture_handlers.push(PhaseEntry::{ id, accept, call: handler, })
  id
}

///|
/// 传播阶段的冒泡口（`T86⑨`）：target 直派既有账跑完之后，自 target 向根路过
/// 装了冒泡口的控件。冒泡口是观察者——不能拦截（"停止后续阶段"只有 capture
/// 有，`on_capture` 的段注），返回值被包装层恒真吃掉。
pub fn[B] Widget::on_bubble(
  self : Widget[B],
  accept : (Event) -> Bool,
  handler : (Event) -> Unit raise UiError,
) -> Int32 raise UiError {
  self.check_open()
  let id = self.next_handler_id
  self.next_handler_id = id + 1
  self.bubble_handlers.push(PhaseEntry::{
    id,
    accept,
    call: fn(ev) raise UiError {
      handler(ev)
      true
    },
  })
  id
}

///|
/// 自 target 向根收出一条控件链（`T86⑨` 的两阶段共用）：链上含 target 自己。
/// 祖先链不成环的证明与 `resolved_style` 同一句——进树的控件都标了 `attached`，
/// `add_child` / `set_content` 拒绝二次归属（§8）。
fn[B] Widget::phase_chain(self : Widget[B], out : Array[Widget[B]]) -> Unit {
  let mut cur : Widget[B]? = Some(self)
  while cur is Some(w) {
    out.push(w)
    cur = w.parent
  }
}

///|
/// 跑一遍一张阶段表的快照（`T86⑨`；`T88①` 加记录口）。纪律沿 `fire`：先快照
/// 再遍历，handler 把自家控件关掉之后本轮剩余条目不再调用（控件没了，绑定的
/// 原生对象也不在了）。`stop_on_false` 只有 capture 用：返回 false 即向调用方
/// 喊停——拦截的那格已记账（accepted = true：跑了才拦得住），本格之后的剩余
/// 条目既不调用也不记（它们没跑，账上是缺席不是挡下）。`record` 只在开账时
/// 非 None（`T88①`）——挡下的格子同样记账（"accept 与否"的另一半），语义与
/// 旧账逐位同值：accept 每格恰好裁决一次。
fn[B] Widget::run_phase_entries(
  self : Widget[B],
  entries : Array[PhaseEntry],
  ev : Event,
  stop_on_false : Bool,
  record : ((Bool) -> Unit)?,
) -> Bool raise UiError {
  if self.closed {
    return true
  }
  let round : Array[PhaseEntry] = []
  let n = entries.length()
  for i = 0; i < n; i = i + 1 {
    round.push(entries[i])
  }
  for e in round {
    if self.closed {
      ()
    } else {
      let accepted = (e.accept)(ev)
      match record {
        Some(rec) => rec(accepted)
        None => ()
      }
      if accepted {
        let again = (e.call)(ev)
        if stop_on_false && !again {
          return false
        }
      }
    }
  }
  true
}

///|
/// capture 阶段（`T86⑨`；`T88①` 加逐格记账）：自根向 target（含 target 自己）
/// 路过装了拦截口的控件，逐格记账；返回 false = 有人拦截，调用方在账上立
/// `intercepted` 位、停止后续阶段（target 直派与冒泡全部停止）。
fn[B] Widget::run_capture_phase(
  self : Widget[B],
  ev : Event,
  accum : DispatchTrace?,
) -> Bool raise UiError {
  let chain : Array[Widget[B]] = []
  self.phase_chain(chain)
  for i = chain.length() - 1; i >= 0; i = i - 1 {
    let w = chain[i]
    let record = match accum {
      Some(t) =>
        Some(
          trace_record(fn(t, stop) { t.capture.push(stop) }, t, w.trace_owner()),
        )
      None => None
    }
    if !w.run_phase_entries(w.capture_handlers, ev, true, record) {
      match accum {
        Some(t) => t.intercepted = true
        None => ()
      }
      return false
    }
  }
  true
}

///|
/// 冒泡阶段（`T86⑨`；`T88①` 加逐格记账）：自 target 向根（含 target 自己）
/// 路过装了冒泡口的控件。观察者阶段——没人能在这里喊停（拦截是 capture 的
/// 特权，`on_capture` 段注），账上 accepted = true 的格子才是跑了的格子。
fn[B] Widget::run_bubble_phase(
  self : Widget[B],
  ev : Event,
  accum : DispatchTrace?,
) -> Unit raise UiError {
  let chain : Array[Widget[B]] = []
  self.phase_chain(chain)
  for i = 0; i < chain.length(); i = i + 1 {
    let w = chain[i]
    let record = match accum {
      Some(t) =>
        Some(
          trace_record(fn(t, stop) { t.bubble.push(stop) }, t, w.trace_owner()),
        )
      None => None
    }
    let _ = w.run_phase_entries(w.bubble_handlers, ev, false, record)
  }
}

///|
/// 路由到 target 时的事件路径（§9/§10，`T86⑨`；`T88①` 加记录口）：
/// capture（根→target，可拦截）→ target 直派（既有账，`fire` 的芯原位共用）
/// → 冒泡（target→根，观察者）。没装拦截口/冒泡口的树两阶段恒空、一次调用
/// 都不发生——账上也恒空，缺席与缺席互证；关账（accum = None）逐位走旧账。
fn[B] Widget::route_with_phases(
  self : Widget[B],
  ev : Event,
  accum : DispatchTrace?,
) -> Unit raise UiError {
  if !self.run_capture_phase(ev, accum) {
    return
  }
  let record = match accum {
    Some(t) =>
      Some(
        trace_record(fn(t, stop) { t.direct.push(stop) }, t, self.trace_owner()),
      )
    None => None
  }
  let _ = self.fire_round(ev, self.handlers, record)
  self.run_bubble_phase(ev, accum)
}

///|
/// §10 的高级 API：`button.on_click(...)`。种类不匹配不会报错——
/// 事件本来就可能来自任何地方，过滤器只在真的收到时放行。
pub fn[B] Widget::on_click(
  self : Widget[B],
  f : () -> Unit raise UiError,
) -> Int32 raise UiError {
  self.on(
    ev => {
      match ev {
        Click(_, _) => true
        _ => false
      }
    },
    fn(_) raise UiError { f() },
  )
}

///|
/// 双击订阅（§10）。挂在**冒泡口**而不是直派口（`T141`，与 `set_context_menu`
/// 同一条理由）：双击的命中目标是"被点到的那只控件"，列表行这类容器在原生层
/// 没有可命中的对象（命中的总是它里面的 Label），直派口于是永远不跑。冒泡自
/// 命中控件向根走，声明了双击的祖先收得到；控件自己就是命中目标时（按钮那类）
/// 链上含它自己，既有语义一字不变。
pub fn[B] Widget::on_double_click(
  self : Widget[B],
  f : () -> Unit raise UiError,
) -> Int32 raise UiError {
  self.on_bubble(
    ev => {
      match ev {
        DoubleClick(_) => true
        _ => false
      }
    },
    fn(_) raise UiError { f() },
  )
}

///|
pub fn[B] Widget::on_change(
  self : Widget[B],
  f : () -> Unit raise UiError,
) -> Int32 raise UiError {
  self.on(
    ev => {
      match ev {
        Change(_) => true
        _ => false
      }
    },
    fn(_) raise UiError { f() },
  )
}

///|
/// 文本变化，携带变化后的全文（§10 的 `Input`）。
pub fn[B] Widget::on_input(
  self : Widget[B],
  f : (String) -> Unit raise UiError,
) -> Int32 raise UiError {
  self.on(
    ev => {
      match ev {
        Input(_, _) => true
        _ => false
      }
    },
    fn(ev) raise UiError {
      match ev {
        Input(_, text) => f(text)
        _ => ()
      }
    },
  )
}

///|
pub fn[B] Widget::on_focus(
  self : Widget[B],
  f : () -> Unit raise UiError,
) -> Int32 raise UiError {
  self.on(
    ev => {
      match ev {
        Focus(_) => true
        _ => false
      }
    },
    fn(_) raise UiError { f() },
  )
}

///|
pub fn[B] Widget::on_blur(
  self : Widget[B],
  f : () -> Unit raise UiError,
) -> Int32 raise UiError {
  self.on(
    ev => {
      match ev {
        Blur(_) => true
        _ => false
      }
    },
    fn(_) raise UiError { f() },
  )
}

///|
/// 不过滤任何事件，用于集成测试与全局观察。
pub fn[B] Widget::on_any(
  self : Widget[B],
  handler : (Event) -> Unit raise UiError,
) -> Int32 raise UiError {
  self.on(_ => true, handler)
}

///|
fn mock_widgets() -> MockBackend raise UiError {
  let b = MockBackend()
  Backend::init(b)
  b
}

///|
/// §33：控件不吞 handler 的异常，测试里统一用它把错误收成语明。
fn widget_error(body : () -> Unit raise UiError) -> String? {
  let out : String? = try {
    body()
    None
  } catch {
    e => Some(UiError::message(e))
  }
  out
}

///|
fn rect(x : Double, y : Double, w : Double, h : Double) -> LogicalRect {
  LogicalRect(LogicalPoint(x, y), LogicalSize(w, h))
}

///|
test "叶子控件的属性读写都走 Backend，种类守卫拦住误用" {
  let b = mock_widgets()
  let label = Widget::label(b, "Title")
  assert_eq(label.kind(), WidgetKind::Label)
  assert_true(label.handle() is Some(_))
  assert_eq(label.text(), "Title")
  assert_eq(label.intrinsic_size(), LogicalSize(48.0, 20.0))
  label.set_text("Longer title")
  assert_eq(label.text(), "Longer title")
  // 文本变长，固有尺寸跟着变——真实后端就是重新测量
  assert_eq(label.intrinsic_size().width, 104.0)
  label.set_visible(false)
  assert_false(label.visible())
  label.set_enabled(false)
  assert_false(label.enabled())
  label.set_style(Some(Style::empty()))
  assert_eq(label.style(), Some(Style::empty()))

  let btn = Widget::button(b, "Ok")
  assert_eq(btn.intrinsic_size(), LogicalSize(40.0, 28.0))
  let input = Widget::text_input(b, "")
  assert_eq(input.intrinsic_size(), LogicalSize(160.0, 24.0))
  let cb = Widget::checkbox(b, "On", true)
  assert_true(cb.checked())
  cb.set_checked(false)
  assert_false(cb.checked())

  // 属性种类守卫：每个误用都是明确错误，不是静默无效
  assert_eq(
    widget_error(fn() raise UiError { label.set_checked(true) }),
    Some("不支持的操作：只有复选框和菜单行有勾选状态"),
  )
  assert_eq(
    widget_error(fn() raise UiError { label.set_spacing(4.0) }),
    Some("不支持的操作：只有 Row/Column/Grid 有间距"),
  )
  assert_eq(
    widget_error(fn() raise UiError { label.set_insets(EdgeInsets::zero()) }),
    Some("不支持的操作：只有 Padding 与 MenuRow 有内边距"),
  )
  assert_eq(widget_error(fn() raise UiError { btn.set_text("x") }), None)
  let row0 = Widget::row(b, 0.0, [])
  assert_eq(
    widget_error(fn() raise UiError { row0.set_text("x") }),
    Some("不支持的操作：该控件没有文本属性"),
  )
}

///|
/// MenuRow 的内边距走 CSS 账（§51）：加 padding 即背景长大——固有 = 内容 +
/// insets，读回（intrinsic_size）与摆出来（to_layout_spec）共用 leaf_intrinsic
/// 一个账，不出现"读回一个样、摆出来另一个样"；绘制语义（文字缩进）推给后端，
/// mock 记下最近一次推的值，测试断言"语义真的到了后端"，而不是 Core 里算得
/// 对就算完（同 accessibility / scroll_content 先例）。
test "MenuRow 内边距：固有尺寸长大，绘制语义推到后端" {
  let b = mock_widgets()
  let row = Widget::menu_row(b, "Label 文本", false)
  let base = row.intrinsic_size()
  row.set_insets(EdgeInsets::all(8.0))
  // 读回长大：宽 +左右（16）、高 +上下（16）
  assert_eq(
    row.intrinsic_size(),
    LogicalSize(base.width + 16.0, base.height + 16.0),
  )
  assert_eq(row.insets(), EdgeInsets::all(8.0))
  // 标脏（T55）：内边距一变固有尺寸就变，没有别的事顺手触发重排，
  // 控件就顶着旧矩形——构造时 set_checked 已把整条脏链点亮过，这里再点亮一次
  assert_true(row.needs_layout)
  // 摆出来同一个账：to_layout_spec 的固有值等于读回值
  assert_eq(
    row.to_layout_spec(),
    LayoutSpec::Leaf(LeafSpec::{
      id: row.need_handle().id,
      intrinsic: LogicalSize(base.width + 16.0, base.height + 16.0),
      expand: false,
      fill_cross: true,
    }),
  )
  // 绘制语义真的到了后端：mock 把最近一次推下来的 insets 记在控件上
  assert_eq(b.widget(row.need_handle()).insets, EdgeInsets::all(8.0))
}

///|
/// §8：容器持有子项。已被持有的控件不能二次归属，否则销毁时会有两个父级
/// 各自销毁同一个原生对象。
test "容器持有子项，二次归属与已销毁子项都被拒绝" {
  let b = mock_widgets()
  let btn = Widget::button(b, "Ok")
  let row1 = Widget::row(b, 0.0, [btn])
  let row2 = Widget::column(b, 0.0, [])
  assert_true(btn.is_attached())
  assert_eq(
    widget_error(fn() raise UiError { row2.add_child(btn) }),
    Some("该控件已被其他容器持有"),
  )
  assert_eq(row1.children().length(), 1)
  assert_eq(row2.children().length(), 0)

  let orphan = Widget::label(b, "Gone")
  orphan.close_tree()
  assert_eq(
    widget_error(fn() raise UiError { row2.add_child(orphan) }),
    Some("对象已销毁"),
  )
  // 关闭后的控件任何操作都是 Destroyed
  assert_eq(
    widget_error(fn() raise UiError { let _ = orphan.text() }),
    Some("对象已销毁"),
  )
  // Spacer 是终端节点
  let sp = Widget::spacer(b)
  assert_eq(
    widget_error(fn() raise UiError { sp.add_child(btn) }),
    Some("不支持的操作：Spacer 不能有子控件"),
  )
  assert_eq(
    widget_error(fn() raise UiError { sp.set_expand(false) }),
    Some("不支持的操作：Spacer 本身就是弹性项"),
  )
}

///|
/// Row 的绝对边界：主轴按固有尺寸累加、间距只加在相邻项之间，
/// 交叉轴保持固有尺寸，算完写回后端（§14）。
test "Row 布局把绝对边界写回每个叶子控件" {
  let b = mock_widgets()
  let label = Widget::label(b, "Ab")
  let btn = Widget::button(b, "Ok")
  let row = Widget::row(b, 10.0, [label, btn])
  let placed = row.do_layout(rect(20.0, 30.0, 400.0, 200.0))
  assert_eq(placed.length(), 2)
  // "Ab" -> 2*8+8 = 24 x 20；"Ok" -> 2*8+24 = 40 x 28
  assert_eq(label.bounds(), rect(20.0, 30.0, 24.0, 20.0))
  assert_eq(btn.bounds(), rect(54.0, 30.0, 40.0, 28.0))
  assert_eq(label.frame(), rect(20.0, 30.0, 24.0, 20.0))
}

///|
/// Column + Padding + Center 组合：内缩先减边距，居中用余量的一半。
test "Column 套 Padding 再 Center，边界逐级传递" {
  let b = mock_widgets()
  let a = Widget::label(b, "A")
  let c = Widget::label(b, "B")
  let col = Widget::column(b, 6.0, [a, c])
  let pad = Widget::padding(b, EdgeInsets::all(10.0), col)
  let center = Widget::center(b, pad)
  // 两个 16x20 的标签 + 6 间距 -> 16x46；内边距 10 -> 36x66
  assert_eq(
    pad.measure(BoxConstraints::loose(200.0, 100.0)),
    LogicalSize(36.0, 66.0),
  )
  let placed = center.do_layout(rect(0.0, 0.0, 200.0, 100.0))
  assert_eq(placed.length(), 2)
  // 居中后的 Padding 外框 (82,17)，内缩 10 -> 内容起点 (92,27)
  assert_eq(a.bounds(), rect(92.0, 27.0, 16.0, 20.0))
  assert_eq(c.bounds(), rect(92.0, 53.0, 16.0, 20.0))
}

///|
/// 弹性分配：Spacer 与 expand 叶子均分剩余主轴空间（§14）。
test "Spacer 吃掉 Row 的剩余空间" {
  let b = mock_widgets()
  let btn = Widget::button(b, "Ok")
  let sp = Widget::spacer(b)
  let label = Widget::label(b, "Ab")
  let row = Widget::row(b, 0.0, [btn, sp, label])
  let placed = row.do_layout(rect(0.0, 0.0, 200.0, 100.0))
  // 固定项 40 + 24 = 64，剩余 136 归 Spacer，标签被推到 176
  assert_eq(placed.length(), 2)
  assert_eq(btn.bounds(), rect(0.0, 0.0, 40.0, 28.0))
  assert_eq(label.bounds(), rect(176.0, 0.0, 24.0, 20.0))
  // expand 的叶子参与同一轮分配
  let label2 = Widget::label(b, "Ab")
  let input = Widget::text_input(b, "")
  let grow = Widget::row(b, 0.0, [label2, input])
  input.set_expand(true)
  assert_true(input.expand())
  let _ = grow.do_layout(rect(0.0, 0.0, 200.0, 40.0))
  assert_eq(input.bounds(), rect(24.0, 0.0, 176.0, 40.0))
}

///|
/// 可见性对容器递归：叶子的原生父级是窗口，容器自己没有原生对象可藏。
test "容器可见性递归到整棵子树" {
  let b = mock_widgets()
  let label = Widget::label(b, "A")
  let btn = Widget::button(b, "Ok")
  let row = Widget::row(b, 0.0, [label, btn])
  assert_true(row.visible())
  row.set_visible(false)
  assert_false(label.visible())
  assert_false(btn.visible())
  assert_false(row.visible())
  label.set_visible(true)
  // 子树里还有一个隐藏的叶子，容器就不算可见
  assert_false(row.visible())
  assert_true(label.visible())
  btn.set_visible(true)
  assert_true(row.visible())
}

///|
test "布局节点不占原生对象，也没有事件目标" {
  let b = mock_widgets()
  let label = Widget::label(b, "A")
  let btn = Widget::button(b, "Ok")
  let row = Widget::row(b, 4.0, [label, btn])
  assert_true(row.handle() is None)
  assert_eq(row.leaf_count(), 2)
  // 只有两个叶子向后端要过对象
  assert_eq(b.live(), 2)
  assert_eq(
    widget_error(fn() raise UiError { let _ = row.target() }),
    Some(
      "不支持的操作：布局节点没有原生对象，不能订阅事件",
    ),
  )
  assert_eq(
    widget_error(fn() raise UiError { row.set_bounds(rect(0.0, 0.0, 1.0, 1.0)) }),
    None,
  )
  assert_eq(row.spacing(), 4.0)
}

///|
/// §47 风险 1：关闭子树后原生句柄必须全部归还，handler 引用链同时清空。
test "close_tree 释放整棵子树的原生句柄与闭包" {
  let b = mock_widgets()
  let label = Widget::label(b, "A")
  let btn = Widget::button(b, "Ok")
  let row = Widget::row(b, 0.0, [label, btn])
  let _ = btn.on_click(fn() { () })
  assert_eq(b.live(), 2)
  assert_eq(btn.handler_count(), 1)
  row.close_tree()
  assert_eq(b.live(), 0)
  assert_eq(btn.handler_count(), 0)
  assert_eq(row.children().length(), 0)
  assert_true(row.is_closed())
  assert_true(btn.handle() is None)
  assert_eq(
    widget_error(fn() raise UiError { row.close_tree() }),
    Some("对象已销毁"),
  )
  Backend::terminate(b)
}

///|
/// §9/§10：`on_click` 之类是 `Event` 的过滤器糖，命中才调用。
test "on_click 只放行 Click，handler 的异常沿 fire 传出" {
  let b = mock_widgets()
  let btn = Widget::button(b, "Ok")
  let log : Array[String] = []
  let _ = btn.on_click(fn() { log.push("click") })
  let _ = btn.on_input(fn(s) { log.push("input:\{s}") })
  let _ = btn.on_change(fn() { log.push("change") })
  let t = btn.target()
  assert_eq(btn.fire(Event::Click(t, MouseButton::Left)), 1)
  assert_eq(btn.fire(Event::Change(t)), 1)
  assert_eq(btn.fire(Event::Input(t, "abc")), 1)
  assert_eq(btn.fire(Event::Focus(t)), 0)
  assert_eq(log, ["click", "change", "input:abc"])

  // handler 失败不被控件吞掉（§33）
  let boom = Widget::button(b, "Boom")
  let _ = boom.on_any(fn(_) raise UiError {
    raise OperationFailed("handler 内部失败")
  })
  assert_eq(
    widget_error(fn() raise UiError {
      let _ = boom.fire(Event::Click(boom.target(), MouseButton::Left))
    }),
    Some("操作失败：handler 内部失败"),
  )
  // 关闭后的控件不能再派发
  boom.close_tree()
  assert_eq(
    widget_error(fn() raise UiError {
      let _ = boom.fire(
        Event::Click(
          EventTarget::{ id: 999, generation: 0, },
          MouseButton::Left,
        ),
      )
    }),
    Some("对象已销毁"),
  )
}

///|
/// §49 Todo Demo 逼出来的一条：删除按钮的 handler 会关掉按钮自己所在的树。
/// `fire` 先快照本轮 handler，再在每次调用前复查 `closed`——只快照长度、
/// 仍按下标读活数组的写法，在 `close_tree` 清空数组后越界。
test "handler 销毁自家控件后，本轮剩余 handler 不再被调用" {
  let b = mock_widgets()
  let btn = Widget::button(b, "x")
  let row = Widget::row(b, 0.0, [btn])
  let log : Array[String] = []
  let _ = btn.on_click(fn() { log.push("first") })
  let _ = btn.on_click(fn() raise UiError {
    row.close_tree()
    log.push("destroy")
  })
  let _ = btn.on_click(fn() { log.push("never") })
  assert_eq(btn.fire(Event::Click(btn.target(), MouseButton::Left)), 2)
  assert_eq(log, ["first", "destroy"])
  assert_true(btn.is_closed())
  assert_eq(b.live(), 0)
  Backend::terminate(b)
}

///|
test "find_by_id 沿 Core 树找回叶子控件" {
  let b = mock_widgets()
  let label = Widget::label(b, "Aim")
  let btn = Widget::button(b, "Ok")
  let row = Widget::row(b, 0.0, [label, btn])
  let t = label.target()
  let found = row.find_by_id(t.id)
  assert_true(found is Some(_))
  match found {
    Some(w) => assert_eq(w.text(), "Aim")
    None => ()
  }
  assert_true(row.find_by_id(-7) is None)
}

///|
/// §15/§16 的层叠语义：稀疏覆盖表逐层合并，自身最优先，没写的字段才往下继承。
/// 配色不缓存，`set_theme` 之后下一次解析就生效。
test "样式按 Theme -> 父容器 -> 自身 层叠" {
  let b = mock_widgets()
  let app = App(b)
  app.set_theme(Dark)
  assert_eq(app.theme(), Dark)
  assert_eq(app.appearance(), Dark)
  let dark = Theme::dark_palette()
  let base = app.style_base()
  assert_eq(base.background, Some(dark.surface))
  assert_eq(base.foreground, Some(dark.text))

  let row = Widget::row(b, 0.0, [])
  let label = Widget::label(b, "A")
  row.add_child(label)
  row.set_style(Some(style(font_size=Some(18.0))))
  label.set_style(Some(style(foreground=Some(Color::rgb(200, 30, 30)))))
  let s = label.resolved_style(base)
  // 字号来自父容器，前景色来自自身，底色仍来自 Theme
  assert_eq(s.font_size, Some(18.0))
  assert_eq(s.foreground, Some(Color::rgb(200, 30, 30)))
  assert_eq(s.background, Some(dark.surface))
  assert_eq(s.radius, None)
  // 父容器不吃子控件的覆盖
  assert_eq(row.resolved_style(base).foreground, Some(dark.text))

  // System 落到 Backend 报告的外观上
  app.set_theme(System)
  b.set_appearance(Light)
  assert_eq(app.appearance(), Light)
  let light = Theme::light_palette()
  assert_eq(
    label.resolved_style(app.style_base()).background,
    Some(light.surface),
  )
  b.set_appearance(Dark)
  assert_eq(app.appearance(), Dark)
  assert_eq(
    label.resolved_style(app.style_base()).background,
    Some(dark.surface),
  )
  // 自身覆盖始终压过主题与父级
  assert_eq(
    label.resolved_style(app.style_base()).foreground,
    Some(Color::rgb(200, 30, 30)),
  )
}

///|
/// 层叠的结果必须真的走到后端（§15/§16 的下发那一步），否则上一条测试证明的
/// 只是"Core 里算得对"。这里断言的是后端当下持有的那份样式。
test "解析好的样式下发到叶子，换主题会重推" {
  let b = mock_widgets()
  let app = App(b)
  let win = app.create_window("样式", LogicalSize(400.0, 300.0))
  let label = Widget::label(b, "Ab")
  win.set_content(Widget::column(b, 0.0, [label]))
  let h = check_nonnull(label.handle(), "叶子控件必须有原生对象")
  // 控件自己没设过样式，下发的是 Theme 解析出来的那份——但 **底色不发**：
  // Label 只画字，继承来的底由铺底的人画（`T139`，见 `apply_styles` 段注），
  // 下发它会让 Windows 半把客户区整块填成主题面色。
  assert_true(label.style() is None)
  let light = Theme::light_palette()
  let pushed = check_nonnull(
    b.widget(h).style,
    "叶子必须收到下发的样式",
  )
  assert_eq(pushed.foreground, Some(light.text))
  assert_eq(pushed.background, None)
  assert_eq(pushed.font_size, app.style_base().font_size)
  app.set_theme(Dark)
  let dark = Theme::dark_palette()
  let repushed = check_nonnull(b.widget(h).style, "换主题必须重推")
  assert_eq(repushed.foreground, Some(dark.text))
  assert_true(repushed != pushed)
  // 主题里没有字号，所以换主题不改度量：这条尺寸断言和没接样式时同值
  assert_eq(b.widget(h).intrinsic, LogicalSize(24.0, 20.0))
}

///|
test "Stack 的叶子叠在同一原点，容器本身不占原生对象" {
  let b = mock_widgets()
  let back = Widget::label(b, "Ab")
  let badge = Widget::button(b, "Ok")
  assert_true(WidgetKind::Stack.is_layout_only())
  let stack = Widget::stack(b, [back, badge])
  assert_eq(stack.kind(), WidgetKind::Stack)
  assert_true(stack.handle() is None)
  assert_eq(stack.leaf_count(), 2)
  // 只有两个叶子向后端要过对象
  assert_eq(b.live(), 2)
  let placed = stack.do_layout(rect(5.0, 7.0, 200.0, 200.0))
  assert_eq(placed.length(), 2)
  assert_eq(back.bounds(), rect(5.0, 7.0, 24.0, 20.0))
  assert_eq(badge.bounds(), rect(5.0, 7.0, 40.0, 28.0))
}

///|
test "Grid 均匀单元格，非法列数与负间距在构造时夹紧" {
  let b = mock_widgets()
  let a = Widget::label(b, "Ab")
  let c = Widget::label(b, "Abcd")
  let d = Widget::label(b, "A")
  let grid = Widget::grid(b, 2, 4.0, [a, c, d])
  assert_true(WidgetKind::Grid.is_layout_only())
  assert_eq(grid.columns(), 2)
  assert_eq(grid.spacing(), 4.0)
  // 单元格取最大固有尺寸 40x20；2 列 2 行 => 40*2+4=84，20*2+4=44
  assert_eq(
    grid.measure(BoxConstraints::loose(300.0, 300.0)),
    LogicalSize(84.0, 44.0),
  )
  let placed = grid.do_layout(rect(0.0, 0.0, 300.0, 300.0))
  assert_eq(placed.length(), 3)
  assert_eq(a.bounds(), rect(0.0, 0.0, 24.0, 20.0))
  assert_eq(c.bounds(), rect(44.0, 0.0, 40.0, 20.0))
  assert_eq(d.bounds(), rect(0.0, 24.0, 16.0, 20.0))

  let e = Widget::label(b, "Ab")
  let f = Widget::label(b, "Ab")
  let one_col = Widget::grid(b, 0, -4.0, [e, f])
  assert_eq(one_col.columns(), 1)
  assert_eq(one_col.spacing(), 0.0)
  let _ = one_col.do_layout(rect(0.0, 0.0, 100.0, 100.0))
  assert_eq(f.bounds(), rect(0.0, 20.0, 24.0, 20.0))
}

///|
test "Scroll 把内容按完整高度排布，超出视口的部分即滚动行程" {
  let b = mock_widgets()
  let x = Widget::button(b, "A")
  let y = Widget::button(b, "A")
  let z = Widget::button(b, "A")
  let col = Widget::column(b, 0.0, [x, y, z])
  let sc = Widget::scroll(b, Axis::Vertical, col)
  assert_false(WidgetKind::Scroll.is_layout_only())
  assert_eq(sc.axis(), Axis::Vertical)
  // T74：视口占用一个原生对象
  assert_true(sc.handle() is Some(_))
  // 视口主轴铺满给到的 30，交叉轴随内容收缩到 32
  assert_eq(
    sc.measure(BoxConstraints::loose(200.0, 30.0)),
    LogicalSize(32.0, 30.0),
  )
  let placed = sc.do_layout(rect(0.0, 0.0, 200.0, 30.0))
  // 视口先入表，三个按钮跟在后面
  assert_eq(placed.length(), 4)
  assert_eq(sc.bounds(), rect(0.0, 0.0, 200.0, 30.0))
  assert_eq(y.bounds(), rect(0.0, 28.0, 32.0, 28.0))
  // 第三个按钮整体落在视口之外，后端沿 y 平移内容就能滚到它
  assert_eq(z.bounds(), rect(0.0, 56.0, 32.0, 28.0))
  // 滚动行程（内容完整高度 84）推给了后端，方向跟 axis
  let h = match sc.handle() {
    Some(h) => h
    None => abort("unreachable")
  }
  assert_eq(
    b.scroll_content_of(h),
    Some((Axis::Vertical, LogicalSize(32.0, 84.0))),
  )
}

///|
/// T413：常驻滚动条轨道宽。应用声明一个 > 0 的宽，Core 在推滚动行程时顺手把它
/// 推给后端；没声明（0）时不推，后端的 overlay 默认继续生效——既有的任何窗口
/// 因此外观不变，这条就是那层"默认不改变"的闸。
test "Scroll 的常驻滚动条轨道宽随滚动行程一起推给后端（T413）" {
  let b = mock_widgets()
  let sc = Widget::scroll(
    b,
    Axis::Vertical,
    Widget::column(b, 0.0, [Widget::button(b, "a")]),
  )
  let h = match sc.handle() {
    Some(h) => h
    None => abort("unreachable")
  }
  // 没要求过：不推，账上是 0
  let _ = sc.do_layout(rect(0.0, 0.0, 200.0, 30.0))
  assert_eq(b.scroll_gutter_of(h), 0.0)
  // 要求 15 逻辑像素的轨道后，下一次布局把它推下去
  let _ = sc.with_scroll_gutter(15.0)
  let _ = sc.do_layout(rect(0.0, 0.0, 200.0, 30.0))
  assert_eq(b.scroll_gutter_of(h), 15.0)
}

///|
/// T413：占位文案的颜色是应用的选择，不是平台兜底。原先只能走"前景色淡到 45%"
/// 这一条，比 45% 更深的灰到不了；这条口把那种深灰放行。判据只证明"语义真的到
/// 了后端"——画什么色归原生层（mac 走 attributed placeholder）。
test "占位文案的颜色记账，且只有单行输入族收（T413）" {
  let b = mock_widgets()
  let input = Widget::text_input(b, "")
  let h = match input.handle() {
    Some(h) => h
    None => abort("unreachable")
  }
  assert_eq(b.placeholder_color_of(h), None)
  let _ = input.set_placeholder_color(Color::rgb(99, 104, 111))
  assert_eq(b.placeholder_color_of(h), Some((99, 104, 111, 255)))
  // 种类守卫：非输入族拒收，与 set_placeholder 同一条
  let lbl = Widget::label(b, "x")
  let msg = try {
    let _ = lbl.set_placeholder_color(Color::rgb(1, 2, 3))
    None
  } catch {
    e => Some(UiError::message(e))
  }
  assert_eq(msg, Some("不支持的操作：该控件没有占位提示"))
}

///|
/// 行容器里的 Scroll：交叉轴铺满行的可用尺寸，而不是被无界约束量成"无限"
/// （真机上后端会收到 INT_MAX 大的视口矩形，永远装得下、永远不出滚动条）。
/// 主轴真无界的退路是内容全长；expand 的 Scroll 另外吃剩余主轴——T74 起
/// Scroll 不是 layout-only，得靠 child_specs 的 Expand 包装才能参与弹性。
test "行容器里的 Scroll：交叉轴铺满、无界主轴退内容、expand 吃剩余" {
  let b = mock_widgets()
  // 两个按钮各 32x28，一列 56 高——三个场景共用的内容形状。
  fn two_buttons() -> Widget[MockBackend] raise UiError {
    Widget::column(b, 0.0, [Widget::button(b, "a"), Widget::button(b, "b")])
  }
  // 横向 Row 里的 Scroll：交叉轴（高度）铺满行高 100，而不是被量成"无限"。
  let sc1 = Widget::scroll(b, Axis::Vertical, two_buttons())
  let row = Widget::row(b, 0.0, [sc1])
  let _ = row.do_layout(rect(0.0, 0.0, 60.0, 100.0))
  assert_eq(sc1.bounds(), rect(0.0, 0.0, 32.0, 100.0))
  let h1 = match sc1.handle() {
    Some(h) => h
    None => abort("unreachable")
  }
  assert_eq(
    b.scroll_content_of(h1),
    Some((Axis::Vertical, LogicalSize(32.0, 56.0))),
  )
  // 竖向 Column 里的非 expand Scroll：主轴（高度）无界，视口退内容全长 56，
  // 不再是垃圾的无限矩形。
  let sc2 = Widget::scroll(b, Axis::Vertical, two_buttons())
  let col = Widget::column(b, 0.0, [sc2])
  let _ = col.do_layout(rect(0.0, 0.0, 60.0, 100.0))
  assert_eq(sc2.bounds(), rect(0.0, 0.0, 32.0, 56.0))
  // expand 的 Scroll 吃剩余主轴：Column 里再垫一个 20 高的标题，剩 80 归它；
  // 弹性项的交叉轴（宽度）按规则铺满 60。
  let sc3 = Widget::scroll(b, Axis::Vertical, two_buttons())
  sc3.set_expand(true)
  let title = Widget::label(b, "标题")
  let col2 = Widget::column(b, 0.0, [title, sc3])
  let _ = col2.do_layout(rect(0.0, 0.0, 60.0, 100.0))
  assert_eq(sc3.bounds(), rect(0.0, 20.0, 60.0, 80.0))
}

///|
test "Scroll 必须恰好一个子控件，Grid/Scroll 属性有种类守卫" {
  let b = mock_widgets()
  let one = Widget::label(b, "Ab")
  let two = Widget::label(b, "Cd")
  let sc = Widget::scroll(b, Axis::Vertical, one)
  sc.add_child(two)
  assert_eq(
    widget_error(fn() raise UiError {
      let _ = sc.measure(BoxConstraints::loose(100.0, 100.0))
    }),
    Some("操作失败：Scroll 必须恰好有一个子控件"),
  )
  let plain = Widget::label(b, "Ab")
  assert_eq(
    widget_error(fn() raise UiError { let _ = plain.columns() }),
    Some("不支持的操作：只有 Grid 有列数"),
  )
  assert_eq(
    widget_error(fn() raise UiError { let _ = plain.axis() }),
    Some("不支持的操作：只有 Scroll 有滚动方向"),
  )
  let grid = Widget::grid(b, 3, 0.0, [])
  assert_eq(
    widget_error(fn() raise UiError { let _ = grid.axis() }),
    Some("不支持的操作：只有 Scroll 有滚动方向"),
  )
  assert_eq(
    widget_error(fn() raise UiError { let _ = grid.target() }),
    Some(
      "不支持的操作：布局节点没有原生对象，不能订阅事件",
    ),
  )
}

///|
/// 容器上声明 `set_expand(true)` 会包成 `LayoutSpec::Expand` 参与弹性分配：
/// 面板吃掉 Column 的剩余高度，它后面的兄弟项留在可视区内。
test "容器上的 set_expand 参与剩余空间分配（§14）" {
  let b = mock_widgets()
  let top = Widget::label(b, "T")
  let inner = Widget::button(b, "I")
  let panel = Widget::row(b, 0.0, [inner])
  panel.set_expand(true)
  let bottom = Widget::label(b, "B")
  let col = Widget::column(b, 4.0, [top, panel, bottom])
  assert_eq(panel.expand(), true)
  let placed = col.do_layout(rect(0.0, 0.0, 200.0, 100.0))
  assert_eq(placed.length(), 3)
  // 两个标签各 20 高，间距 2*4 -> 弹性面板得 52，底部标签贴到 80
  assert_eq(top.frame(), rect(0.0, 0.0, 16.0, 20.0))
  assert_eq(inner.frame(), rect(0.0, 24.0, 32.0, 28.0))
  assert_eq(bottom.frame(), rect(0.0, 80.0, 16.0, 20.0))
  Backend::terminate(b)
}
