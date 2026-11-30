# 07 后端与 FFI

相关目录：

- [backends/native-common](../../backends/native-common)
- [backends/native-windows](../../backends/native-windows)
- [backends/native-macos](../../backends/native-macos)
- [backends/canvas-common](../../backends/canvas-common)
- [backends/canvas-macos](../../backends/canvas-macos)
- [prebuild-link.js](../../prebuild-link.js)

## 7.1 三层结构

```
MoonBit Core（逻辑像素、句柄、事件、布局）
        │  trait Backend（静态分发）
        ▼
native-common（MoonBit）      canvas-common（MoonBit，纯绘制配方）
  backend.mbt  Backend 实现      painter.mbt  Painter trait + replay + RecordCanvas
  ffi.mbt      extern "c"        widgets.mbt  绘制配方（panel / label / slider ...）
  canvas.mbt   Canvas 封装
  adapter.h    C ABI 头
        │  moonui_native_* / moonui_canvas_*
        ▼
native-windows/adapter_native.c   native-macos/adapter_native.m
  Win32 直写                        Cocoa 直写
```

四条硬规矩（写在 [adapter.h](../../backends/native-common/adapter.h) 头注）：

1. **ABI 只有 `moonui_*`**：第三方的 `HWND`、`NSView*`、libui 类型一个都不许出现在头里。
2. **指针用 `uintptr_t` 进出，0 表示无**；句柄的 `id + generation` 账本只在 MoonBit 的 `HandleTable`，C 侧不另开一份。
3. **字符串入 C 用 (UTF-8 指针, 字节数)**，MoonBit 的 `Bytes` 不保证 NUL 结尾，C 自己复制；**出 C 用 `moonbit_bytes_t`**，GC 回收，MoonBit 不需要 free。
4. **C 侧只讲物理像素**，DPI 数学只在 MoonBit 的 `Scale`；C 只报 DPI 值。

## 7.2 `native-common`

### 7.2.1 `ffi.mbt`

唯一允许出现平台函数名的 MoonBit 文件。模式：

```moonbit
extern "c" fn c_window_new(title : Bytes, title_len : Int32, width : Int32, height : Int32) -> Int64
  = "moonui_native_window_new"
```

要点：

- 包级 `let handles : @moonui.HandleTable`：原生初始化是**进程级单例**，一次 init、一个事件循环，所以句柄表也放在包级而不是 backend 实例里。
- `unpack2(v : Int64) -> (Int32, Int32)`：C 一次返回两个整数时打包，高 32 位是第一个，低 32 位是第二个；用算术移位拆，负坐标（窗口位置可以为负）能正确还原。
- `#borrow(...)` 标注借用的 `Bytes` 参数，避免不必要的复制。
- Canvas 相关 `moonui_canvas_*` 也在这里声明；Windows 半第一期整体缺席（C 返回 -2），声明照常存在，不链接不炸。

### 7.2.2 `backend.mbt`

`NativeBackend` 字段与职责（[backend.mbt#L15](../../backends/native-common/backend.mbt#L15)）：

| 字段 | 作用 |
| --- | --- |
| `queue : Array[Event]` | 原生事件入队，`poll_event` 排空 |
| `live_windows` / `live_widgets` | 存活对象，用于退出审计与批量清理 |
| `wait_budget_ms` | 事件等待预算；`-1` = 一直等（产品语义：空闲 GUI 不自己退出），测试用有限值 |
| `loop_ended` | 原生循环结束（quit） |
| `initialized` | init 幂等标志 |
| `ime_installed` / `mouse_installed` / `drag_installed` / `gesture_installed` / `key_installed` | 进程级监听是否已装；装不上静默缺席，不挡开窗 |
| `last_focus` | 焦点账：每圈问 `focused_control`，变了才推 `Focus`/`Blur` |
| `theme_base` | 最近一次 `set_theme_base`；用于区分"继承"与"显式"样式，保原生外观 |
| `live_dispatch` | 实时通道回调（live resize/move 同步派发） |
| `live_redraws` | 逐窗 live redraw 开关；**缺席 = 开** |
| `custom_canvases` / `custom_faces` | 自绘面（`Custom`）的位图画布与登记 |

`NativeBackend()` 创建空队列、`wait_budget_ms = -1`。`for_testing()` 换成有限等待预算，供真窗口测试用。

`Backend` 实现里的通用翻译：

- `poll_event`：先排 `queue`，再调 C 泵；空则按 `wait_budget_ms` 等待。
- 事件入队前把物理坐标除以 `window_scale`。
- 失败统一转 `UiError`；`moonui_native_last_error()` 取原因。
- 菜单点击通过 `moonui_closure_id_fn` 桥接，id 是 Core 分配的菜单项编号。

### 7.2.3 `canvas.mbt`

```moonbit
pub(all) struct Canvas { ptr : Int64 }   // 0 = 无效
```

- `moonui_canvas_create/destroy/begin_frame/end_frame/save/restore/clip_rect/translate/fill_rect/...`
- 第一期只做**离屏位图帧**：`begin_frame(w, h)` 开物理像素位图，各 `canvas_*` 往上画，`read_pixel` 供测试断言；上屏 attach 由 canvas-macos 使用。
- 全物理像素；逻辑换算在调用方（`CanvasPainter`）。
- 颜色、半径、线宽的 `*_permille` 参数是千分比整数，避免浮点 ABI。

## 7.3 平台 adapter

### 7.3.1 `native-windows/adapter_native.c`

- Win32 直写：窗口（`CreateWindowExW`、DPI 感知）、原生控件（按钮、编辑框、trackbar、progress、combobox、日期选择器等）、菜单（`HMENU`）、托盘（`Shell_NotifyIconW`）、剪贴板、通用对话框、GDI 绘制。
- 每只窗口一个消息循环入口；自定义消息把事件推回 MoonBit。
- 用户拖动产生的 `Moved` 与 Core 自己 `set_position` 的 `Moved` 要区分：后者抑制（`suppress_resize` 同款约定）。
- 失败通过 `moonui_native_last_error()` 返回 UTF-8 字符串。

### 7.3.2 `native-macos/adapter_native.m`

- Cocoa 直写：`NSWindow`、`NSView` 子类、`NSButton`/`NSTextField`/`NSSlider`/`NSProgressIndicator`/`NSPopUpButton`/`NSDatePicker`、`NSMenu`、`NSStatusItem`、`NSPasteboard`、`NSOpenPanel`/`NSSavePanel`、`NSImage`。
- 自绘窗口按钮（交通灯）位置可调（`set_traffic_light_position`），配合沉浸式标题栏。
- 输入法组合来自 field editor 的标记串；键盘、鼠标、文件拖入、触控板手势是**进程级监听**，装一次。
- 画布：`moonui_canvas_attach_window` + `present` 把位图贴到窗口的 `NSView` 上。

### 7.3.3 两平台必须一致的行为

- 逻辑坐标、事件顺序、句柄生命周期与 `MockBackend` 可逐值比对。
- `Moved` 只报用户拖动；`Resize` 在 live resize 期间可走实时通道。
- `request_redraw` 后必须至少一条 `Frame`（自绘后端强制）。
- 不支持的能力必须返回错误或明确缺席，不能假装成功。

## 7.4 链接：`prebuild-link.js`

### 为什么需要

`moon.pkg` 的 `link` 只在被链接的可执行包里生效，库包声明的不顺 import 传播；`moon.pkg` 也不能按宿主 OS 分支。于是用 moon 的 `--moonbit-unstable-prebuild`：构建前跑一次脚本，向 stdout 输出 JSON，其中 `link_configs` 挂到指定包并**顺 import 传播**给所有下游可执行包。

### 它做什么

1. 用 `MOON_HOST_OS`（兜底 `process.platform`）判断宿主；
2. 按宿主编译对应 adapter：
   - macOS：`cc -c -Wall -Wextra -x objective-c -Ibackends/native-macos -Ibackends/native-common -I~/.moon/include`，产物 `_build/prebuild/adapter_native.o`，再 `ar rcs` 成 `libadapter_native.a`；
   - Windows：`cl /utf-8 /c /I...`，产物 `_build/prebuild/adapter_native.obj`；
3. **mtime 缓存**：源文件或 `adapter.h` 更新才重编；
4. 输出**唯一一份** `link_configs`，挂在 `wangmingfa/MoonUI/backends/native-common` 上：
   - macOS：`-lobjc -framework Cocoa -framework UserNotifications -framework AVFoundation -framework CoreMedia -framework Accelerate -Wl,-no_warn_duplicate_libraries` + `libadapter_native.a`
   - Windows：`-link user32.lib kernel32.lib gdi32.lib comctl32.lib uxtheme.lib comdlg32.lib ole32.lib oleaut32.lib oleacc.lib uuid.lib advapi32.lib shell32.lib` + `adapter_native.obj`

### 为什么挂在 `native-common` 而不是平台包

测试二进制住在后端包里。配置若挂在 `native-macos` / `native-windows`，moon 会对"包库 + 测试可执行"各应用一次，adapter 对象被链接两遍，撞重复符号。挂 `native-common` 后，所有下游（示例壳、测试二进制）只沿 import 链拿到一份。

### 运维含义

- 所有 `moon` 命令**必须在仓库根**执行（脚本里是相对路径）。
- PATH 里要有 `node`；Windows 还要有 MSVC 环境（`cl`），macOS 要有 `cc` / `ar`。
- `moon check` 与 wasm 目标不跑 prebuild，所以不需要 C 工具链。
- 打开 `MOONUI_NATIVE_TRACE=1` 会给 C 侧加 `-DMOONUI_TRACE`，每次 FFI 调用即时 `fflush`，用于定位"死在哪一次调用"。

## 7.5 自绘后端

### 7.5.1 `canvas-common`

纯 MoonBit，**零 C、零 FFI**，所以 wasm 也能编译。

```moonbit
pub(open) trait Painter {
  // 基本图元：save/restore/clip/translate/fill_rect/stroke_rect/fill_linear/
  // shadow/line/stroke_arc/fill_polygon/blur_region/text/image
}
```

- 配方（`paint_panel`、`paint_gradient_panel`、`paint_frosted_panel`、`paint_label`、`paint_slider`、`paint_text_input`、`paint_icon_button`、`paint_menu_row`、`paint_separator`、`paint_checkbox`、`paint_progress`、`paint_spinbox`、`paint_radio_options`、`paint_combo_box`、`paint_multiline_entry`、`paint_date_picker`）住在 `widgets.mbt`，只依赖 `Painter`；`replay`（`painter.mbt`）是唯一一处对 `DrawCmd` 的穷尽匹配，把 `DrawList` 重放给任意画笔。
- `RecordCanvas`：录制式实现，用来断言"画了什么、按什么参数画"，无需屏幕。
- 控件 kind → 配方的分派在 `canvas-macos/frame.mbt`（`paint_rec_body`），不在 `canvas-common`。

### 7.5.2 `canvas-macos`

`CanvasBackend`（[backend.mbt#L16](../../backends/canvas-macos/backend.mbt#L16)）**包住** `NativeBackend`：

- 窗口、事件循环、剪贴板/对话框/菜单/托盘全部复用原生后端；自绘后端只接管"控件"。
- `create_widget` 不创建 `NSView`，而是开一条记账 `CwRec`：kind、text、placeholder、bounds、visible、enabled、focusable、caret、bg/bg_gradient/bg_alpha、fg、radius、backdrop_blur、font_size、bold、checked、min/max/value、selected、datetime、options、icon、image、`scroll_parent`、`draw`。
- 句柄表把 `NativeHandle ↔ 记账索引` 映射，`ptr` 存索引 + 基数 `0x7F0000000000`，与堆指针不撞。
- 任何记账变动把全窗标脏。

帧循环（[frame.mbt](../../backends/canvas-macos/frame.mbt)）：

```
repaint(wi)
  scale = inner.window_scale(handle)
  pw/ph = round(logical × scale)
  canvas = 缓存 ?: canvas_create + canvas_attach_window
  canvas_begin_frame(canvas, pw, ph)
  paint_panel(窗口底，主题背景或默认色)
  从 paint order 尾部到头逐条：
    滚动偏移 → 窗口绝对坐标
    若在 Scroll 内 → save/clip/restore（errdefer 保证配对）
    按 kind 选配方绘制；已销毁句柄跳过
  canvas_end_frame + canvas_present
  dirty = false
```

方向很关键：Core 的 paint order 是**顶层在前**（`L[0]` 最上），即时模式里后画在上，所以画布**从尾往头**画；正着画会把底层画到最上，毛玻璃面板会盖住自己的子项。

鼠标：自绘控件没有原生对象，C 只报到窗口；`CanvasBackend` 自己装鼠标闭包，做命中测试、合成 `MouseDown`/`MouseUp`/`Click`/`MouseMove`/悬停。左键的按下/抬起只对自绘面翻译，原生控件仍走原生回调。

键盘（`T369`）：同一条"认控件只能在记账侧发生"——C 的键监听只能把 `KeyDown`/`KeyUp` 报到窗口，`poll_event` 按焦点账改写 target。焦点账两半：`set_focus_chain` 存 Core 推来的声明序，`set_custom_focusable` 标哪些面要键盘（`Widget::custom(focusable=true)`）。左键点中 focusable 记账取焦；`Tab`/`Shift+Tab` 在链里循环（跳过不可见/禁用/非 focusable），先按旧焦点报这颗键、再补 `Blur`/`Focus`；销毁记账或收回 focusable 会清焦点并补 `Blur`。没有焦点时键照旧落回窗口，窗口级订阅仍可用。焦点环（`T370`）：正握焦点的记账在 `paint_rec` 里沿 bounds 内缩 1px 画 2px 强调色描边，圆角取该记账解析后的圆角（与按钮底面同源），焦点变化即标窗脏。键窗生命周期（`T371`）：每圈向原生后端问一次 `window_is_key`——失键清焦点并补 `Blur`，重新成键且没有有效焦点时把首焦点交回链头（原生 first responder 的对应物）；焦点环颜色取 `style_base` 下发的 `accent`，没有主题底才退回强调蓝。输入法见下一段。

文本编辑（`T374`）：编辑状态同样落在记账侧——`CwRec.caret` 存字符下标，文本仍走 `CwRec.text`；`focusable_of` 把 TextInput / PasswordInput / Spinbox / MultilineEntry 视为**默认**可聚焦（不必等 Core 的 `set_custom_focusable`），`move_focus` 进入可编辑记账时把 Spinbox 的值起稿进 `text` 并把光标落到末尾。`apply_edit` 只吃 `Space`、单字符键名（Shift 字母补大写）、`Backspace`、`Left`/`Right`，带 ctrl/alt/meta 的组合留给应用；事件先入队 `KeyDown` 再入队 `Input`，文本没变不产 `Input`，外部 `set_widget_text` 回声只夹光标不重置。多行第一刀只编辑首个 `\n` 之前；密码存明文、掩码在配方层，光标按明文字符数天然对齐。光标由 `caret_of(wi,h,rec)` 只在"本窗焦点 == 该记账且 enabled"时传给配方，失焦不画。配方遇空串不量也不画——原生 `canvas_measure_text/draw_text` 对空串返回失败会 raise，会把整条配方连同焦点环一起丢掉。选区与拖选（`T387`/`T388`）：记账再加 `CwRec.sel`（**锚点**），`caret` 是**活动端**，`sel == caret` 即无选区；无 shift 的移动/Home/End 把两者折回同一点，Shift+方向键/Home/End 只动活动端，插入/退格/前删在存在选区时作用于整段 `[lo,hi)`。⌘/Ctrl+C/V/X 走 `impl.mbt` 的 `clip_probe`（测试探针，生产 None 时落原生）。点击定位光标与双击选词在 `mouse.mbt`：按落点量字符前缀宽（`char_at_x`，密码按掩码串、多行只认首行）定下标。拖选记在 `CanvasBackend.drag`（记账句柄, 窗下标）：左键在可编辑记账上按下即起拖（锚点落在按下处），移动时 `caret_seek(..., anchor=false)` **只带活动端**、锚点钉住，抬起或焦点真转移（`move_focus`）清掉；移动用记住的那只记账而非当前命中，拖出控件边界时命中会变窗口但拖选继续、光标夹在首尾。选区由 `paint_selection` 画半透明蓝叠在文字上（画前先画字再叠，空前缀不量）。跨行与换行（`T389`）：`canvas-common/lines.mbt` 排一张**可视行表**——`wrap_lines` 按 `\n` 断硬行、再在框宽内按词换行、超宽词按字符硬断，得 `Array[VLine]`（`start`/`end`/`width`，整串绝对下标），绘制、光标、选区、点击定位**共用这一张表**，四种几何同源光标才不落错行。`edit_limit` 不再限首行：多行框编辑整串，Backspace/Delete 天然跨 `\n`（`s[0:caret-1] + s[caret:]` 自动并行）。选区默认**反白式**（`sel_solid=true`：底色画实 alpha255、选中段用 `sel_fg` 白重画；`sel_solid=false` 保留旧半透明叠蓝）。`CwRec.scroll_y` 只给 MultilineEntry 用，`caret_scroll` 只补看得见的最小量。Home/End 按**可视行**首尾（软换行后 Home 到断行后半行首），↑/↓ 按 x 对齐目标行（`nearest_char` 平局取右、行尾精确落回行尾）。⌘A 全选置 `sel=0`、`caret=limit`（横跨 `\n`）。量字失败一律 catch 成退化路径，不让整帧编辑挂掉。IME 接管与选区（`T393`）：`T375` 的隐形 NSTextView 代理接管期间，**文本编辑键**（字符/退格/前删/粘贴/剪切）由代理自己做（本层 `apply_edit` 跳过，否则双插）；**导航/选区键**（方向键/Home/End/Shift/⌘A/⌘C）仍归本层——代理只镜像文本与插入点、不管理选区账，真窗里曾因此 Shift+方向键与拖选选不中。`ime_pump` 只在文本或组合真变了才从代理同步光标（纯导航/拖选不被下一圈折叠回插入点）。光标与选区绘制（`T394`）：`caret_of` 只还**下标**（焦点且启用时给真实光标位、失焦 -1），光标线的明暗独立成 `caret_visible_of`（闪烁相位）——否则光标暗相位把 `caret` 一并带回 -1，选区条件 `caret>=0` 跟着断，选区就随光标一起闪（真窗反馈「选中文本背景色随光标闪烁」）。三只可编辑配方（`paint_text_input`/`paint_spinbox`/`paint_multiline_entry`）各加 `caret_visible~`，只门光标线、不门选区。IME 接管时把选区推回代理（`T395`，`T393` 已知边界收口）：代理只镜像文本与插入点、不管理选区账，拖选/点击定位/Shift 扩选后代理的 `selectedRange` 还停在旧插入点，直接打字会插在旧位置而不是选区活动端——`caret_seek`/`word_select`/`apply_edit` 在改完本层 (caret, sel) 后调 `ime_sync_sel`，经新 C 接口 `canvas_ime_set_selection`（`moonui_canvas_ime_set_selection`）把选区推回代理；组合中不推（会弄乱组合串的 marked range）。

渲染后端运行期切换（`T399`）：`MoonuiCanvas.backend`（adapter_native.m）**每帧都读**——begin_frame 与每个 fill_rect/clip_rect/save/restore/present 都按 `MOONUI_RENDER_METAL` 分发，两帧之间翻掉它下一帧就换光栅器；两路**共用同一块位图与同一条上屏路**（Metal 是 GPU 光栅→GPU→CPU 回读进 `c->data`→同一条 `present_into` 贴 layer），切换只换「谁往里画」。`native-common/canvas.mbt` 的 `canvas_set_backend(c, backend)`（新 C 接口 `moonui_canvas_set_backend`，Windows/Linux 单光栅后端 no-op 成功）在切换时释放**对侧**资源——Metal→CG 收 `mtl_*`（encoder 若活着先 `endEncoding`）+ 位图（CG begin_frame 只在 ctx!=nil 时清 data，不清会漏掉 Metal 帧那块）；CG→Metal 释放 CGContext；共享位图/颜色空间不动；`Auto` 重新走 env/偏好解析、无 GPU 请求 Metal 回退 CG。`RenderBackend` 从 `pub enum` 改 **`pub(all) enum`**（`pub enum` 的变体对包外只读、应用跨包构造不了 `Metal`）。应用侧 `CanvasBackend::set_render_backend(~backend)`（canvas-shared）：记字段、遍历已挂窗画布逐张切换、标脏整帧重画——`app.backend().set_render_backend(~backend: @native-common.RenderBackend::Metal)` 一句即切、**下一帧生效、免重启**；尚未挂过画布的窗下次 `repaint` 建画布时读字段（`Auto` 走 `canvas_create()` env 解析、显式走 `canvas_create_with_backend`）。

输入法（`T375`）：macOS 只在 first responder 实现 `NSTextInputClient` 时才开组合，而自绘控件没有原生对象。做法是**每窗一只隐形 `NSTextView` 代理**（`alpha=0`、文字与插入点透明、`hitTest` 返回 nil、换行/制表键置空、不换行容器、左边距 8pt、垂直居中）：可编辑记账取焦时把 first responder 交给它，组合期间**代理即真相**，`CanvasBackend` 每圈在 `poll_event` 顶部（`sync_activation` 之后、`flush_dirty` 之前）读「文本 / 光标 / marked 串」快照做相位差分——空→非空报 `ImeStart`、非空变化报 `ImeCompose`、非空→空报 `ImeEnd`，并把镜像文本写回记账；上屏后再补一条 `Input`。相位目标钉在 `CwWin.ime_target`（不是泵时的焦点），Tab 换焦时 `ImeEnd` 仍报给旧控件。代理接管期间（`CwWin.ime`）`translate_key` 不再 `apply_edit`，避免"代理插入一遍、后端再插一遍"。C ABI 是 `moonui_canvas_ime_*` 九只（`adapter.h` 画布段），只收窗口客户区物理像素，逻辑/滚动换算在 `backends/canvas-macos/ime.mbt`。`for_testing(budget_ms, ime_proxy~=false)` 默认关代理，T374 的裸键判据照旧跑无代理回退路径。

滚动：Core 把 Scroll 文档区子树按**文档坐标**推下来，画布按窗口绝对坐标画，需要沿 `scroll_parent` 链把每层 Scroll 的视口原点加回去，并裁剪到最近视口。

### 7.5.3 当前覆盖面

有真配方的 kind（[frame.mbt#L107-L510](../../backends/canvas-macos/frame.mbt#L107-L510)）：`Panel`（含渐变与毛玻璃分支）、`Label`、`Button`、`Slider`、`MenuRow`、`TextInput`、`PasswordInput`（掩码后复用文本框配方）、`Checkbox`、`Progress`（0..100，`-1` 画不定段）、`Spinbox`、`RadioButtons`、`ComboBox`（收起态：当前选项 + 下折线箭头）、`MultilineEntry`（`wrap_lines` 按词换行、内部滚动锁在框内）、`DatePicker`（日期文本 + 日历字形）、`Separator`、`VSeparator`、`Image`、`Custom`（重放 `DrawList`）。`Scroll` 走**透明**分支（视口不画面：它最后画，画底会盖住整片滚动内容；裁剪与偏移由 `scroll_clip_rect` / `scroll_offset` 负责）。只剩平台视图（`WebView`）没有位图通道、画占位面；它要真视图，归原生半。

## 7.6 接一个新平台（如 Linux）的检查表

1. 新建 `backends/native-linux`：`adapter_native.c`（GTK3 直写）、`moon.pkg`（不声明 `native-stub`）、`native_test.mbt`。
2. `prebuild-link.js` 加 Linux 分支：编译 adapter、给 `pkg-config gtk+-3.0` 那串链接参数，仍然挂在 `native-common`。
3. 实现 `adapter.h` 全部条目；不一致的地方优先改 C，不改 MoonBit。
4. 用 `MockBackend` 已写好的断言逐条对齐语义（句柄、坐标、事件顺序、窗口态）。
5. 不需要改 Core，也不需要改 `native-common` 的 `backend.mbt` / `ffi.mbt`。

下一篇：[08 组件与示例](08-components-and-examples.md)。
