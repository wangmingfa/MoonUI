///|
/// `MockBackend` 的控件侧实现（§13、§37 第一层）。
///
/// mock 存在的意义是让 Widget 层的生命周期、所有权和布局不依赖任何 GUI 库
/// 就能被断言：属性读写、父子挂接、句柄误用都必须有确定的行为。
/// 固有尺寸用"码元数 × 8.0 × 字号缩放 + 内边距"这种确定性启发式，绝不依赖字体系统，
/// 否则快照测试会在不同机器上漂移。

///|
#derive(Debug, Eq)
pub struct MockWidget {
  kind : WidgetKind
  mut text : String
  /// 占位提示最近一次推下来的值（TextInput / PasswordInput）；空串 = 没设过。
  /// mock 无绘制载体，存下只为测试能断言"语义真的到了后端"。
  mut placeholder : String
  /// 占位文案的颜色（`T413`）：(r,g,b,a)，a 是 0..255 的 8 位透明度；
  /// a < 0 = 撤销覆写、退回"前景色淡到 45%"的默认。None = 没设过。
  mut placeholder_color : (Int32, Int32, Int32, Int32)?
  mut checked : Bool
  mut visible : Bool
  mut enabled : Bool
  mut bounds : LogicalRect
  mut parent : NativeHandle?
  mut intrinsic : LogicalSize
  /// §15/§16 下发的生效样式；`widget_intrinsic_size` 就是按它重算度量的。
  /// 未推过样式时是 `None`，度量退回 12.0 基准，所以没接样式的老断言逐条不变。
  mut style : Style?
  /// §32 的语义最近一次下发的内容（`T41`）；`None` = 还没随重排推过。
  /// 测试靠它断言"语义真的到了后端"，而不是 Core 里算得对就算完。
  mut accessibility : Accessibility?
  /// 数值控件的当前值（Slider / Spinbox / Progress）。
  mut value : Int32
  /// 条目控件（ComboBox / RadioButtons）的选项与选中下标；`selected = -1`
  /// 是沿 libui 的"没选中"哨兵。选项数组本身不需要 `mut`：MoonBit 数组是引用
  /// 语义，`push` 改内容不改引用。
  options : Array[String]
  mut selected : Int32
  /// DatePicker 的值（"YYYY-MM-DD HH:MM:SS"）。空串 = 没设过。
  mut datetime : String
  /// 滚动视口最近一次推下来的内容尺寸与方向（`T74`）；None = 没推过。
  /// 测试靠它断言"滚动行程真的到了后端"。
  mut scroll_content : (Axis, LogicalSize)?
  /// 最近一次推下来的常驻滚动条轨道宽（`T413`）；逻辑像素，0 = 没推过 / 不预留。
  mut scroll_gutter : Double
  /// 图标名（皮肤账）：set_widget_icon 记账，mock 无绘制载体。
  mut icon : String?
  /// MenuRow 内边距最近一次推下来的值（§51）；零值 = 没推过。测量账归 Core
  /// （`to_layout_spec` 统一加），mock 无绘制载体——存下只为测试能断言
  /// "语义真的到了后端"。
  mut insets : EdgeInsets
  /// `T353` 原生边框档：`true` = 已按调用方要求摘掉自带边框（TextInput /
  /// PasswordInput）。mock 本来就没有原生边框，存下只为断言"语义到了后端"。
  mut frameless : Bool
  /// T84 opacity 通道（§32 豁免破的那条）最近一次推下来的值（0..1）；
  /// 1.0 = 没推过（全显默认）。测试靠它断言中间帧与落点真的到了后端。
  mut opacity : Double
  /// `T86⑤` 图像源记账：按路径装的最后一次路径、按字节装的字节数。
  /// mock 无屏幕不解码——记账只为断言"源真的到了后端"。
  mut image_path : String
  mut image_len : Int32
  /// `T338` 图像适配模式与内在尺寸的记账：fit 记最后一次的 ABI 码（默认 1 =
  /// Contain）；natural 记测试注入的内在尺寸（mock 无解码器，真值只能由判据
  /// 自己装——`install_image_natural`），None = 还没装源。
  mut image_fit : Int32
  mut image_natural : (Int32, Int32)?
  /// 自定义绘制面（`T101`）最近一次拿到的整份清单；None = 还没画过。
  /// mock 没有像素，这份清单就是"这一帧画了什么"的全部真话。
  mut custom_draw : DrawList?
  /// 自绘面的焦点 opt-in（`T102` 第十一刀）。mock 没有原生焦点，只记下
  /// "这块面声明了要键盘"，测试靠它断言"声明真的到了后端"。
  mut focusable : Bool
  /// 自绘面的鼠标穿透（`T467` ③）：`set_custom_mouse_transparent` 的记账。
  /// mock 没有原生命中，这条就是"穿透声明到了后端"的全部事实。
  mut mouse_transparent : Bool
  /// `T102` 第二十五刀 WebView 装载记账：最后一次的源与通道（false = URL、
  /// true = HTML）与累计次数。mock 没有真 WebView，"装了什么"就是全部
  /// 可观察事实。
  mut webview_source : String
  mut webview_is_html : Bool
  mut webview_loads : Int32
}

///|
/// mock 的字号缩放：相对 12.0 基准线性放大。没有 `font_size` 就是 1.0，
/// 这是"样式没下发"和"样式下发了但没写字号"共同的退路。
fn mock_font_scale(s : Style?) -> Double {
  match s {
    Some(st) =>
      match st.font_size {
        Some(f) => f / 12.0
        None => 1.0
      }
    None => 1.0
  }
}

///|
fn mock_intrinsic(kind : WidgetKind, text : String, s : Style?) -> LogicalSize {
  let scale = mock_font_scale(s)
  let is_bold = match s {
    Some(st) => st.font_weight == Some(Bold)
    None => false
  }
  // 只有文字部分随字号与字重变：宽度里那 8.0/24.0 是控件内边距，
  // TextInput 的 160.0 是默认字段宽，两者都跟字号无关（真机上是原生层的事，§18）。
  let text_width = text.length().to_double() *
    8.0 *
    scale *
    (if is_bold { 1.25 } else { 1.0 })
  match kind {
    Label => LogicalSize(text_width + 8.0, 20.0 * scale)
    Button => LogicalSize(text_width + 24.0, 28.0 * scale)
    TextInput | PasswordInput => LogicalSize(160.0, 24.0 * scale)
    Checkbox => LogicalSize(text_width + 24.0, 20.0 * scale)
    Slider => LogicalSize(120.0, 24.0 * scale)
    Spinbox => LogicalSize(80.0, 24.0 * scale)
    Progress => LogicalSize(120.0, 16.0 * scale)
    Separator => LogicalSize(2.0, 2.0)
    VSeparator => LogicalSize(2.0, 2.0)
    ComboBox => LogicalSize(120.0, 24.0 * scale)
    MultilineEntry => LogicalSize(200.0, 80.0 * scale)
    RadioButtons => LogicalSize(120.0, 20.0 * scale)
    DatePicker => LogicalSize(160.0, 24.0 * scale)
    // 扁平可点文本行（§51 画册左栏）：宽度随文案 + 左右内边距，高度一行
    MenuRow => LogicalSize(text_width + 16.0, 24.0 * scale)
    // 图像（`T86⑤`）：mock 里没有解码信息，固有值报一个固定的默认位——
    // 真后端量的是原生 view 的 fittingSize（字体度量属于原生层，§18）。
    Image => LogicalSize(64.0, 64.0)
    // 自定义绘制面（`T101`）：固有尺寸是**应用声明的**，Core 在
    // `Widget::leaf_intrinsic` 一处读 `custom_size` 盖掉后端报的值——这里报零
    // 就是"后端没有意见"，与 Panel/Scroll 同一句真话。
    Custom => LogicalSize::zero()
    // 平台 WebView（`T102` 第二十五刀）：与 Custom 同一条——固有尺寸是应用
    // 声明的，Core 拿 `custom_size` 盖掉，mock 报零即"没有意见"。
    WebView => LogicalSize::zero()
    // 纯布局节点（§14）不会拿到原生对象，这条分支只是穷尽性兜底。
    // Panel 占原生对象但尺寸全由布局定（= 子树 + padding），与 Scroll 同款
    // 报零——它自己的矩形由布局写回，不进测量。
    Row
    | Column
    | Padding
    | Spacer
    | Center
    | Stack
    | Grid
    | Scroll
    | Panel
    | Sized
    | Reactive
    | For => LogicalSize::zero()
  }
}

///|
/// 条目控件（ComboBox / RadioButtons）的固有尺寸随选项走：宽度取最长选项，
/// 高度一行一条（RadioButtons）/ 固定一行（ComboBox）。mock 里没有这个信息
/// 就只能报固定值，追加选项的断言会漂，所以由 `append_widget_option` 和
/// `set_widget_text` 的同一条规矩在选项变化时重算。
fn mock_options_intrinsic(
  kind : WidgetKind,
  options : Array[String],
  s : Style?,
) -> LogicalSize {
  let scale = mock_font_scale(s)
  let mut text_width = 0.0
  for o in options {
    let w = o.length().to_double() * 8.0 * scale
    if w > text_width {
      text_width = w
    }
  }
  let height = match kind {
    RadioButtons => 20.0 * scale * options.length().to_double()
    _ => 24.0 * scale
  }
  LogicalSize(text_width + 24.0, height)
}

///|
pub impl Backend for MockBackend with fn create_widget(self, kind, text) -> NativeHandle raise UiError {
  self.check_initialized()
  self.push_mock_widget(kind, text, 0, 0)
}

///|
/// `create_widget` 与 `create_ranged_widget` 的公共底座。
fn MockBackend::push_mock_widget(
  self : MockBackend,
  kind : WidgetKind,
  text : String,
  min : Int32,
  max : Int32,
) -> NativeHandle {
  // 不 raise：两条公开通道（create_widget / create_ranged_widget）各自做种类
  // 校验后再进这里，底座没有可失败的分支。
  let index = self.widgets.length()
  self.widgets.push(MockWidget::{
    kind,
    text,
    placeholder: "",
    placeholder_color: None,
    checked: false,
    visible: true,
    enabled: true,
    bounds: LogicalRect(LogicalPoint(0.0, 0.0), LogicalSize::zero()),
    parent: None,
    intrinsic: mock_intrinsic(kind, text, None),
    style: None,
    accessibility: None,
    value: min,
    options: [],
    selected: -1,
    datetime: "",
    scroll_content: None,
    scroll_gutter: 0.0,
    insets: EdgeInsets::zero(),
    frameless: false,
    icon: None,
    opacity: 1.0,
    image_path: "",
    image_len: 0,
    image_fit: 1,
    image_natural: None,
    webview_source: "",
    webview_is_html: false,
    webview_loads: 0,
    custom_draw: None,
    focusable: false,
    mouse_transparent: false,
  })
  let h = self.handles.register(NativePtr((index * 2 + 1).to_int64()))
  // mock 不存范围（没有要夹紧的行为），值从 min 起步只是沿 libui 的
  // "初始值等于最小值"口径，让跨后端断言可比。
  let _ = (min, max)
  h
}

///|
pub impl Backend for MockBackend with fn create_ranged_widget(
  self,
  kind,
  min,
  max,
) -> NativeHandle raise UiError {
  self.check_initialized()
  match kind {
    Slider | Spinbox => self.push_mock_widget(kind, "", min, max)
    _ =>
      raise Unsupported("只有 Slider / Spinbox 走带范围的创建通道")
  }
}

///|
/// parent 是窗口时从它的层叠表里摘掉 `h`；parent 是容器控件（T74 的 Scroll
/// 文档区）时什么都不用做——容器子控件本来就不在窗口的 z_order 里。
fn MockBackend::remove_from_parent_z(
  self : MockBackend,
  w : MockWidget,
  h : NativeHandle,
) -> Unit raise UiError {
  match w.parent {
    Some(p) => {
      // 偶数指针是窗口、奇数是控件（见 slot_of 的对表）
      let NativePtr(ptr) = self.handles.resolve(p)
      if ptr % 2 == 0 {
        match self.windows_at(self.window_slot(p)) {
          Some(win) => win.z_order = z_order_without(win.z_order, h)
          None => ()
        }
      }
    }
    None => ()
  }
}

///|
pub impl Backend for MockBackend with fn destroy_widget(self, h) -> Unit raise UiError {
  let w = self.widget(h)
  // 先断开父子关系再注销，避免遗留一个指向已销毁句柄的父指针
  self.remove_from_parent_z(w, h)
  w.parent = None
  self.handles.unregister(h)
}

///|
pub impl Backend for MockBackend with fn set_widget_text(self, h, text) -> Unit raise UiError {
  let w = self.widget(h)
  w.text = text
  w.intrinsic = mock_intrinsic(w.kind, text, w.style)
}

///|
pub impl Backend for MockBackend with fn widget_text(self, h) -> String raise UiError {
  let w = self.widget(h)
  w.text
}

///|
pub impl Backend for MockBackend with fn set_widget_placeholder(self, h, text) -> Unit raise UiError {
  let w = self.widget(h)
  match w.kind {
    TextInput | PasswordInput => w.placeholder = text
    _ => raise Unsupported("该控件没有占位提示")
  }
}

///|
/// 占位文案的颜色（`T413`）：mock 只记账——画什么色归原生层，这里证明"语义真的
/// 到了后端"。`a < 0` = 撤销覆写（记成 Some((0,0,0,-1))，与"从没设过"的 None 分开）。
pub impl Backend for MockBackend with fn set_widget_placeholder_color(
  self,
  h,
  r,
  g,
  b,
  a,
) -> Unit raise UiError {
  let w = self.widget(h)
  match w.kind {
    TextInput | PasswordInput => w.placeholder_color = Some((r, g, b, a))
    _ => raise Unsupported("该控件没有占位提示")
  }
}

///|
pub impl Backend for MockBackend with fn set_widget_value(self, h, v) -> Unit raise UiError {
  let w = self.widget(h)
  match w.kind {
    Slider | Spinbox | Progress => w.value = v
    _ => raise Unsupported("该控件没有数值属性")
  }
}

///|
pub impl Backend for MockBackend with fn widget_value(self, h) -> Int32 raise UiError {
  let w = self.widget(h)
  match w.kind {
    Slider | Spinbox | Progress => w.value
    _ => raise Unsupported("该控件没有数值属性")
  }
}

///|
pub impl Backend for MockBackend with fn set_widget_range(self, h, min, max) -> Unit raise UiError {
  let w = self.widget(h)
  match w.kind {
    Slider =>
      // mock 里不存范围本身，只把越界的当前值夹回新范围——真后端由原生控件夹。
      w.value = if w.value < min {
        min
      } else if w.value > max {
        max
      } else {
        w.value
      }
    _ => raise Unsupported("只有 Slider 能改范围")
  }
}

///|
pub impl Backend for MockBackend with fn append_widget_option(self, h, text) -> Unit raise UiError {
  let w = self.widget(h)
  match w.kind {
    ComboBox | RadioButtons => {
      w.options.push(text)
      mock_recompute(w)
    }
    _ => raise Unsupported("该控件没有选项属性")
  }
}

///|
pub impl Backend for MockBackend with fn set_widget_selected(self, h, index) -> Unit raise UiError {
  let w = self.widget(h)
  match w.kind {
    ComboBox | RadioButtons => w.selected = index
    _ => raise Unsupported("该控件没有选项属性")
  }
}

///|
pub impl Backend for MockBackend with fn widget_selected(self, h) -> Int32 raise UiError {
  let w = self.widget(h)
  match w.kind {
    ComboBox | RadioButtons => w.selected
    _ => raise Unsupported("该控件没有选项属性")
  }
}

///|
pub impl Backend for MockBackend with fn set_widget_datetime(self, h, text) -> Unit raise UiError {
  let w = self.widget(h)
  match w.kind {
    DatePicker => w.datetime = text
    _ => raise Unsupported("只有 DatePicker 有日期时间属性")
  }
}

///|
pub impl Backend for MockBackend with fn widget_datetime(self, h) -> String raise UiError {
  let w = self.widget(h)
  match w.kind {
    DatePicker => w.datetime
    _ => raise Unsupported("只有 DatePicker 有日期时间属性")
  }
}

///|
pub impl Backend for MockBackend with fn set_widget_checked(self, h, v) -> Unit raise UiError {
  let w = self.widget(h)
  if w.kind != Checkbox && w.kind != MenuRow {
    raise Unsupported("只有复选框和菜单行有勾选状态")
  }
  w.checked = v
}

///|
pub impl Backend for MockBackend with fn widget_checked(self, h) -> Bool raise UiError {
  let w = self.widget(h)
  if w.kind != Checkbox && w.kind != MenuRow {
    raise Unsupported("只有复选框和菜单行有勾选状态")
  }
  w.checked
}

///|
pub impl Backend for MockBackend with fn set_widget_insets(self, h, v) -> Unit raise UiError {
  let w = self.widget(h)
  if w.kind != MenuRow {
    raise Unsupported("只有菜单行有内边距")
  }
  // 只存不消费：测量账归 Core（`to_layout_spec` 统一加），mock 没有绘制载体。
  // 同 accessibility / scroll_content 的先例——存下让测试能断言"语义真的
  // 到了后端"，而不是 Core 里算得对就算完。
  w.insets = v
}

///|
pub impl Backend for MockBackend with fn set_widget_frameless(self, h, v) -> Unit raise UiError {
  let w = self.widget(h)
  if w.kind != TextInput && w.kind != PasswordInput {
    raise Unsupported("只有单行编辑框有自带边框可摘")
  }
  // 只存不消费（同 insets 的先例）：mock 没有原生边框，这条的判据只能断言
  // "语义到了后端"；真机上有没有摘干净归真窗判据。
  w.frameless = v
}

///|
pub impl Backend for MockBackend with fn set_widget_visible(self, h, v) -> Unit raise UiError {
  let w = self.widget(h)
  w.visible = v
}

///|
pub impl Backend for MockBackend with fn widget_visible(self, h) -> Bool raise UiError {
  let w = self.widget(h)
  w.visible
}

///|
pub impl Backend for MockBackend with fn set_widget_enabled(self, h, v) -> Unit raise UiError {
  let w = self.widget(h)
  w.enabled = v
}

///|
pub impl Backend for MockBackend with fn widget_enabled(self, h) -> Bool raise UiError {
  let w = self.widget(h)
  w.enabled
}

///|
pub impl Backend for MockBackend with fn set_widget_bounds(self, h, rect) -> Unit raise UiError {
  let w = self.widget(h)
  w.bounds = rect.normalized()
  // T84 判据③的流水（加法）：既有行为一个字不变，只多记一笔账
  self.bounds_log.push((h.id, w.bounds))
}

///|
/// T84 opacity 通道（§32 豁免破的那条）：mock 无绘制载体，只存最近一帧
/// （中间帧与落点逐帧覆盖），流水在 `opacity_log`。测试靠它断言"动画真的
/// 逐帧推到了后端"，而不是 Core 里算得对就算完。
pub impl Backend for MockBackend with fn set_widget_opacity(self, h, v) -> Unit raise UiError {
  let w = self.widget(h)
  w.opacity = v
  self.opacity_log.push((h.id, v))
}

///|
pub impl Backend for MockBackend with fn widget_bounds(self, h) -> LogicalRect raise UiError {
  let w = self.widget(h)
  w.bounds
}

///|
pub impl Backend for MockBackend with fn set_widget_accessibility(self, h, a) -> Unit raise UiError {
  let w = self.widget(h)
  w.accessibility = Some(a)
}

///|
/// 度量的统一重算入口：条目控件随选项表走，其余随文案走。`set_widget_text`
/// / `append_widget_option` / `set_widget_style` 三处都从这进，
/// 不然三处各算各的迟早漂。
fn mock_recompute(w : MockWidget) -> Unit {
  w.intrinsic = match w.kind {
    ComboBox | RadioButtons =>
      mock_options_intrinsic(w.kind, w.options, w.style)
    _ => mock_intrinsic(w.kind, w.text, w.style)
  }
}

///|
pub impl Backend for MockBackend with fn set_widget_style(self, h, s) -> Unit raise UiError {
  let w = self.widget(h)
  w.style = Some(s)
  // 与 set_widget_text 同一条规矩：影响度量的属性一变更就重算，
  // 这样 widget_intrinsic_size 永远反映后端当下的状态（§18 的唯一事实来源）
  mock_recompute(w)
}

///|
/// 图标（皮肤账）：mock 只记账——判据（dump 里出现图标名）与真实现
/// （mac 的 SF Symbols）各说各的账，这里不猜像素。
pub impl Backend for MockBackend with fn set_widget_icon(self, h, name : String) -> Unit raise UiError {
  let w = self.widget(h)
  w.icon = Some(name)
}

///|
/// 图标解析（`T339`）：mock 无头，没有系统图标表——应用经 `Assets::register`
/// 登记的名字由注册表那层在更上面就放行，到不了这里；到这里的（未注册）
/// 一律缺席。这正是一条可断言的 mock 判据形状：resolve 的假只可能来自平台。
pub impl Backend for MockBackend with fn icon_resolved(_self, name : String) -> Bool {
  let _ = name
  false
}

///|
/// 本地日期（`T341`）：mock 无头没有日历钟——`local_date` 字段（pub 注入
/// 底座）给什么就回什么，默认 None。
pub impl Backend for MockBackend with fn local_date(self) -> String? {
  self.local_date
}

///|
/// 注入"今天"（`T341` 测试缝）：ISO "YYYY-MM-DD"。wbtest 里先设它再建树，
/// "今天"视图的判定才可复现。
pub fn MockBackend::set_local_date(self : MockBackend, iso : String?) -> Unit {
  self.local_date = iso
}

///|
/// 主题底样式（皮肤账）：mock 记账，"继承 vs 显式"的分野是原生后端的事。
pub impl Backend for MockBackend with fn set_theme_base(self, s : Style) -> Unit raise UiError {
  self.theme_base = Some(s)
}

///|
/// 读的是当下持有的样式所对应的度量，所以调用方必须先 `set_widget_style` 再测量
/// （trait 里那条"先推样式、再测量"的契约）。
pub impl Backend for MockBackend with fn widget_intrinsic_size(self, h) -> LogicalSize raise UiError {
  let w = self.widget(h)
  w.intrinsic
}

///|
/// 自定义绘制面（`T101`）：mock 没有像素，把整份清单**存下来**——测试读
/// `MockWidget::custom_draw` 断言"画了什么、按什么参数画"，与 RecordCanvas
/// 的录制式判据同一条思路。存的就是拿到的那一份（不复制、不解释）。
pub impl Backend for MockBackend with fn draw_custom(self, h, dl : DrawList) -> Unit raise UiError {
  let w = self.widget(h)
  w.custom_draw = Some(dl)
}

///|
/// 文本度量（`T101` 的绘制回调要用）：`T405` 起走**真字体表**——内置参考
/// 字体的 `advance=1000/unitsPerEm=1500`（= 2/3 em）、`ascent=2000`
/// （= 4/3 em），与旧「每字符 8 × 字号/12、行高 16 × 字号/12」逐位同值，
/// 但不再是估算：量宽来自 TTF 的 head/hhea/hmtx 三表，纯 MoonBit、不读盘、
/// 不依赖机器装了什么字体。粗体仍按 1.25 倍（与 `mock_intrinsic` 同口径）。
pub impl Backend for MockBackend with fn measure_text(_self, text, size, bold) -> (
  Double,
  Double,
) raise UiError {
  let font = FontMetrics::reference()
  let w = font.text_width(text, size) * (if bold { 1.25 } else { 1.0 })
  (w, font.line_height(size))
}

///|
pub impl Backend for MockBackend with fn measure_text_tabular(
  self,
  text,
  size,
  bold,
) -> (Double, Double) raise UiError {
  Backend::measure_text(self, text, size, bold)
}

///|
pub impl Backend for MockBackend with fn attach_widget(self, window, child) -> Unit raise UiError {
  let win = self.window(window)
  let c = self.widget(child)
  c.parent = Some(window)
  // 插到最底层：抄 Win32 的 SetWindowPos(HWND_BOTTOM)，挂载顺序就是 Tab 顺序，
  // 后挂的画在下面。层叠要反过来就得靠 raise_widget。
  win.z_order = z_order_move(win.z_order, child, false)
}

///|
/// 挂进容器（`T74`）：只记父子关系，不动窗口层叠——容器子控件不在窗口的
/// z_order 里，mock 的整份层叠由 `set_paint_order` 一次推平，这里没有增量可做。
pub impl Backend for MockBackend with fn attach_widget_to(
  self,
  container,
  child,
) -> Unit raise UiError {
  let c = self.widget(child)
  c.parent = Some(container)
}

///|
/// 滚动行程（`T74`）：记在控件上，测试读它断言"内容尺寸真的到了后端"。
pub impl Backend for MockBackend with fn set_scroll_content(
  self,
  scroll,
  axis,
  size,
) -> Unit raise UiError {
  let w = self.widget(scroll)
  match w.kind {
    Scroll => w.scroll_content = Some((axis, size))
    _ => raise Unsupported("只有 Scroll 有滚动行程")
  }
}

///|
/// 常驻滚动条轨道（`T413`）：mock 无绘制载体，记成账供判据读。
pub impl Backend for MockBackend with fn set_scroll_gutter(
  self,
  scroll,
  axis,
  width,
) -> Unit raise UiError {
  let _ = axis
  let w = self.widget(scroll)
  match w.kind {
    Scroll => w.scroll_gutter = width
    _ => raise Unsupported("只有 Scroll 有滚动条轨道")
  }
}

///|
pub impl Backend for MockBackend with fn detach_widget(self, child) -> Unit raise UiError {
  let c = self.widget(child)
  self.remove_from_parent_z(c, child)
  c.parent = None
}

///|
pub impl Backend for MockBackend with fn raise_widget(self, child) -> Unit raise UiError {
  // 不管落不落得到窗口级 z_order，先把调用记下来（`T265`）：容器子控件的层叠
  // 在 mock 里没有底座，判据只能靠这条流水验"Core 真的提了、提的是谁"。
  self.raised_log.push(child)
  let c = self.widget(child)
  // 容器子控件（T74）不在任何窗口的 z_order 里，提层是空操作
  match c.parent {
    Some(p) => {
      let NativePtr(ptr) = self.handles.resolve(p)
      if ptr % 2 == 0 {
        match self.windows_at(self.window_slot(p)) {
          Some(win) => win.z_order = z_order_move(win.z_order, child, true)
          None => ()
        }
      }
    }
    None => ()
  }
}

///|
/// 整窗绘画顺序（`T29`）：mock 没有原生 z-order，这份列表就是它的全部层叠状态，
/// 直接存进 `z_order`（从顶层到底层，和 `child_z_order` 的读法同向）。Core 算好
/// 整份推下来，mock 不再靠 attach/raise 的增量去凑——这正是自绘后端的形状。
pub impl Backend for MockBackend with fn set_paint_order(self, window, order) -> Unit raise UiError {
  let win = self.window(window)
  win.z_order = order
}

///|
/// 控件最近一次推下来的滚动行程（`T74`），测试侧读数口；不是 Scroll 或还没推过
/// 都是 `None`。
pub fn MockBackend::scroll_content_of(
  self : MockBackend,
  widget : NativeHandle,
) -> (Axis, LogicalSize)? raise UiError {
  self.widget(widget).scroll_content
}

///|
/// 控件最近一次收到的常驻滚动条轨道宽（`T413`），逻辑像素；0 = 没推过。
/// 与 `scroll_content_of` 同一条理由：mock 的账本得能被读，否则"轨道预留了
/// 没有"只能靠肉眼看窗口。
pub fn MockBackend::scroll_gutter_of(
  self : MockBackend,
  widget : NativeHandle,
) -> Double raise UiError {
  self.widget(widget).scroll_gutter
}

///|
/// 控件最近一次收到的占位文案颜色（`T413`），(r,g,b,a)；None = 没设过。
/// 与 `scroll_gutter_of` 同一条理由：mock 的账本得能被读，否则"颜色真的到了后端"
/// 只能靠肉眼看窗口。
pub fn MockBackend::placeholder_color_of(
  self : MockBackend,
  widget : NativeHandle,
) -> (Int32, Int32, Int32, Int32)? raise UiError {
  self.widget(widget).placeholder_color
}

///|
/// 图像控件最近一次收到的源字节数（`T174`）：0 = 从没装过源。
///
/// mock 无屏幕不解码，这一格只证明"字节真的到了后端"。与 `scroll_content_of`
/// 同一条理由——mock 的账本要能被读，否则应用包只能靠肉眼看窗口里有没有图。
pub fn MockBackend::image_len_of(
  self : MockBackend,
  widget : NativeHandle,
) -> Int32 raise UiError {
  self.widget(widget).image_len
}

///|
/// 图像控件最近一次收到的适配模式 ABI 码（`T338`）：1 = Contain（默认）。
/// 与 `image_len_of` 同一条理由——mock 的账本要能被读。
pub fn MockBackend::image_fit_of(
  self : MockBackend,
  widget : NativeHandle,
) -> Int32 raise UiError {
  self.widget(widget).image_fit
}

///|
/// 控件最近一次收到的整份下发样式（`T337`）：颜色账逐帧走 `set_widget_style`
/// 整份下发，判据要从这本账里读"当下显示的前景色"。None = 还没推过样式。
pub fn MockBackend::style_of(
  self : MockBackend,
  widget : NativeHandle,
) -> Style? raise UiError {
  self.widget(widget).style
}

///|
/// 自绘面最近一次收到的整份清单（`T93①` 的判据读数口）。`None` = 还没画过；
/// 与 `scroll_content_of` 同一条思路——"画了什么"必须能从 mock 账本读出来，
/// 否则覆盖层是否真的描了框只能靠肉眼看窗口。
pub fn MockBackend::custom_draw_of(
  self : MockBackend,
  widget : NativeHandle,
) -> DrawList? raise UiError {
  self.widget(widget).custom_draw
}

///|
/// 焦点链（`T29`）：mock 没有原生焦点机制，这份声明顺序列表就是它的全部焦点状态，
/// 直接存进 `focus_chain`。和 `set_paint_order` 分开存：Stack 里层叠是倒序、焦点是
/// 声明序，两者不同，测试靠 `focus_chain` 读它断言"声明顺序真的到了后端"。
pub impl Backend for MockBackend with fn set_focus_chain(self, window, chain) -> Unit raise UiError {
  let win = self.window(window)
  win.focus_chain = chain
}

///|
/// 这条记账能不能拿键盘焦点（`T359` ①）：自绘面看显式 opt-in，可编辑那四类
/// 天然能拿（`TextInput` / `PasswordInput` / `Spinbox` / `MultilineEntry`）。
/// 与自绘后端 `CwRec::editable` 同一张表——两处判据一致，"给 label 设焦点会被
/// 拒"才在三份后端上是同一件事。
fn MockWidget::can_take_focus(self : MockWidget) -> Bool {
  if self.focusable {
    return true
  }
  match self.kind {
    TextInput | PasswordInput | Spinbox | MultilineEntry => true
    _ => false
  }
}

///|
/// 自绘面的焦点 opt-in（`T102` 第十一刀）：mock 只记账。"不是自定义面就
/// 空操作"这条在 mock 上也照守——Core 的契约是那条，后端不该各自解释得
/// 比它更宽，否则 `Widget::custom` 之外的调用在 mock 上会红、在原生上不会。
pub impl Backend for MockBackend with fn set_custom_focusable(self, widget, on) -> Unit raise UiError {
  let w = self.widget(widget)
  if w.kind == Custom {
    w.focusable = on
  }
}

///|
/// 自绘面的鼠标穿透（`T467` ③）：mock 只记账，判据断言"声明真的到了后端"。
/// "不是自定义面就空操作"照守——与 `set_custom_focusable` 同一条契约。
pub impl Backend for MockBackend with fn set_custom_mouse_transparent(
  self,
  widget,
  on,
) -> Unit raise UiError {
  let w = self.widget(widget)
  if w.kind == Custom {
    w.mouse_transparent = on
  }
}

///|
/// 焦点写口（`T359` ①）：mock 侧同样**真有一份原生焦点账**（`native_focus`），
/// 拒绝的规则照真后端的形状来——能不能拿焦点是控件自己的属性（自绘面要看
/// `focusable`，可编辑那四类天然能拿），不是调用方说了算。这样"给 label 设焦点"
/// 在 mock 上也会如实回 false，判据才有负控制的着力点。
///
/// 与真后端的两处差别：①不校验控件在这只窗口里（mock 的控件记账没有归属链，
/// 而真后端那一步是 -2）；②窗口句柄只查活不活（`window_slot`），不查"是不是
/// 浮层"。两处都不影响 Core 要看的东西——"Call 到了后端没有、原生收没收"。
pub impl Backend for MockBackend with fn focus_widget(self, window, widget) -> Bool raise UiError {
  let _ = self.window_slot(window)
  let w = self.widget(widget)
  let ok = w.can_take_focus()
  self.focus_calls.push((window, widget, ok))
  if ok {
    self.native_focus = Some(widget)
  }
  ok
}

///|
test "mock 控件按种类给出确定性固有尺寸" {
  let b = MockBackend()
  Backend::init(b)
  assert_eq(
    Backend::widget_intrinsic_size(b, Backend::create_widget(b, Label, "Hello")),
    LogicalSize(48.0, 20.0),
  )
  assert_eq(
    Backend::widget_intrinsic_size(b, Backend::create_widget(b, Button, "Go")),
    LogicalSize(40.0, 28.0),
  )
  assert_eq(
    Backend::widget_intrinsic_size(b, Backend::create_widget(b, TextInput, "")),
    LogicalSize(160.0, 24.0),
  )
  assert_eq(
    Backend::widget_intrinsic_size(
      b,
      Backend::create_widget(b, Checkbox, "记住我"),
    ),
    LogicalSize(48.0, 20.0),
  )
}

///|
/// §15/§16 的"先推样式、再测量"契约在 mock 上的落点：文字部分随字号与字重变，
/// 控件内边距与 TextInput 的默认字段宽不变。没推样式时退回 12.0 基准，
/// 所以这条测试的对照组就是上面那条"按种类给出确定性固有尺寸"。
test "mock 度量跟着下发的样式走" {
  let b = MockBackend()
  Backend::init(b)
  let w = Backend::create_widget(b, Label, "Hello")
  assert_eq(Backend::widget_intrinsic_size(b, w), LogicalSize(48.0, 20.0))
  Backend::set_widget_style(b, w, style(font_size=Some(24.0)))
  assert_eq(Backend::widget_intrinsic_size(b, w), LogicalSize(88.0, 40.0))
  // 字重在 mock 里是 1.25 倍宽：只为让"样式进度量"有第二条可断言的轴
  Backend::set_widget_style(
    b,
    w,
    style(font_size=Some(24.0), font_weight=Some(Bold)),
  )
  assert_eq(Backend::widget_intrinsic_size(b, w), LogicalSize(108.0, 40.0))
  // 样式之后改文本，重算必须沿用后端持有的那份样式：忽略样式的话这里会是 104.0
  Backend::set_widget_style(
    b,
    w,
    style(font_size=Some(24.0), font_weight=Some(Bold)),
  )
  Backend::set_widget_text(b, w, "Hello MoonUI")
  assert_eq(Backend::widget_intrinsic_size(b, w), LogicalSize(248.0, 40.0))
  // 样式里没写字号就是 1.0 缩放，和没下发样式同值——区分开"没设"与"设了别的"
  Backend::set_widget_style(b, w, style(background=Some(Color::rgb(1, 2, 3))))
  assert_eq(Backend::widget_intrinsic_size(b, w), LogicalSize(104.0, 20.0))
  // TextInput 的 160.0 是默认字段宽，不随字号变，高度照变
  let field = Backend::create_widget(b, TextInput, "")
  Backend::set_widget_style(b, field, style(font_size=Some(6.0)))
  assert_eq(Backend::widget_intrinsic_size(b, field), LogicalSize(160.0, 12.0))
}

///|
test "控件属性读写、窗口句柄不能当控件用" {
  let b = MockBackend()
  Backend::init(b)
  let w = Backend::create_widget(b, Label, "one")
  Backend::set_widget_text(b, w, "two")
  assert_eq(Backend::widget_text(b, w), "two")
  assert_eq(Backend::widget_visible(b, w), true)
  Backend::set_widget_visible(b, w, false)
  assert_false(Backend::widget_visible(b, w))
  Backend::set_widget_enabled(b, w, false)
  assert_false(Backend::widget_enabled(b, w))
  Backend::set_widget_bounds(
    b,
    w,
    LogicalRect(LogicalPoint(4.0, 6.0), LogicalSize(40.0, 20.0)),
  )
  assert_eq(Backend::widget_bounds(b, w).origin, LogicalPoint(4.0, 6.0))
  // 文本变了，固有尺寸必须跟着变（真实后端就是重新测量文本）
  Backend::set_widget_text(b, w, "hello")
  assert_eq(Backend::widget_intrinsic_size(b, w), LogicalSize(48.0, 20.0))
  // 勾选状态只属于 Checkbox 与 MenuRow（Label 没有）
  let msg = try {
    Backend::set_widget_checked(b, w, true)
    None
  } catch {
    e => Some(UiError::message(e))
  }
  assert_eq(
    msg,
    Some("不支持的操作：只有复选框和菜单行有勾选状态"),
  )
  // 窗口句柄不能用于控件操作
  let win = b.create_window("W", LogicalSize(10.0, 10.0))
  let msg2 = try {
    let _ = Backend::widget_text(b, win)
    None
  } catch {
    e => Some(UiError::message(e))
  }
  assert_eq(msg2, Some("无效的原生句柄"))
  assert_eq(b.live(), 2)
}

///|
test "占位提示：单行输入族记账，别的控件拒收" {
  let b = MockBackend()
  Backend::init(b)
  let input = Backend::create_widget(b, TextInput, "")
  Backend::set_widget_placeholder(b, input, "搜索标题 / 歌手")
  assert_eq(b.widget(input).placeholder, "搜索标题 / 歌手")
  // 空串 = 清掉（契约与 set_widget_text 同一条）
  Backend::set_widget_placeholder(b, input, "")
  assert_eq(b.widget(input).placeholder, "")
  let secret = Backend::create_widget(b, PasswordInput, "")
  Backend::set_widget_placeholder(b, secret, "密码")
  assert_eq(b.widget(secret).placeholder, "密码")
  // 占位不改文案通道：text 还是建控件时那份
  assert_eq(Backend::widget_text(b, input), "")
  // 种类门：Label 没有占位
  let lbl = Backend::create_widget(b, Label, "x")
  let msg = try {
    Backend::set_widget_placeholder(b, lbl, "nope")
    None
  } catch {
    e => Some(UiError::message(e))
  }
  assert_eq(msg, Some("不支持的操作：该控件没有占位提示"))
  Backend::terminate(b)
}

///|
test "控件挂到窗口、摘下来、销毁" {
  let b = MockBackend()
  Backend::init(b)
  let win = b.create_window("W", LogicalSize(200.0, 200.0))
  let child = Backend::create_widget(b, Button, "A")
  Backend::attach_widget(b, win, child)
  assert_eq(b.widget(child).parent, Some(win))
  Backend::detach_widget(b, child)
  assert_eq(b.widget(child).parent, None)
  // 控件句柄不能当窗口用
  let msg = try {
    Backend::attach_widget(b, child, child)
    None
  } catch {
    e => Some(UiError::message(e))
  }
  assert_eq(msg, Some("无效的原生句柄"))
  Backend::attach_widget(b, win, child)
  Backend::destroy_widget(b, child)
  assert_eq(b.live(), 1)
  // 销毁后的句柄再读写都是无效句柄
  let msg2 = try {
    let _ = Backend::widget_text(b, child)
    None
  } catch {
    e => Some(UiError::message(e))
  }
  assert_eq(msg2, Some("无效的原生句柄"))
  Backend::terminate(b)
  assert_eq(b.live(), 0)
}
