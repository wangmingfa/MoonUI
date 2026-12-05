/* MoonUI 的原生后端 C ABI 头（设计文档 §5、§20；`T82` 起从 backends/libui-common
 * 移居本目录——2026-10-15 应 owner 重构决定删 libui 后端、框架收敛到原生后端单
 * 后端，这份头跟着它唯一的住户走）。
 *
 * 这一层之上只有 MoonBit，之下只有平台原生 API（macOS 直写 AppKit、Windows 直写
 * Win32）：第三方的类型、宏、HWND 一个都不许漏进 adapter.h。MoonBit 侧只认这套
 * moonui_native_* 名字（链接符号与 ffi.mbt 的 extern 同名；`T82` 起 libui 那代
 * 裸名 moonui_* 已全部退场），这就是 §5 里"隐藏第三方 API / 统一 ABI / 统一
 * 生命周期"的具体形状。
 *
 * 实现按平台分家，目录名对称：../native-windows/adapter_native.c 是 Win32 那份，
 * ../native-macos/adapter_native.m 是 Cocoa 那份。两份各 include 本文件；链接配置
 * 由 prebuild-link.js 在构建期注入（挂在 ../native-common 上顺 import 传播），本
 * 目录只有声明加共享的 ffi.mbt/backend.mbt，既没有 C 也没有 link，所以换平台不动
 * MoonBit。
 *
 * ABI 约定（§29）：
 *   - 指针一律 uintptr_t 进出，0 = 没有这个东西；
 *   - 进 C 的字符串是 (UTF-8 指针, 字节数) 两个参数——MoonBit 的 Bytes 不保证
 *     以 NUL 结尾，所以 C 侧自己复制一份再交给平台 API；
 *   - 出 C 的字符串是 moonbit_bytes_t，由 GC 回收，MoonBit 侧不需要 free；
 *   - 一次要回两个整数（尺寸、位置）时打包成一个 int64：高 32 位放前一个、
 *     低 32 位放后一个。MoonBit 侧用算术移位拆，负数符号能正确还原。
 * 单位约定：这一层只讲物理像素。逻辑像素的换算全部集中在 MoonBit 的 `Scale`
 * 里（§30 "只允许这一处换算"），所以 C 侧不做任何 DPI 数学，只报 DPI 值。
 * 句柄的 id + generation 账本在 MoonBit 的 HandleTable 里（§6/§7），C 侧不另开
 * 一份，因此 C 侧调用必须按"先 child 后 window"的顺序被使用——这条约束由
 * Backend 实现来保证，不在这里做第二套防御。
 *
 * 史注：本头原为 libui-ng 后端所写（§48 第 03/09/10 步），正文里提到 libui 的
 * 语义注记（uiNewWindow、分配审计之类）讲的是 ABI 条目的起源与行为约束，实现者
 * 现在是两份直写平台 API 的 adapter——史注保留，条目一个未动。
 */
#ifndef MOONUI_NATIVE_ADAPTER_H
#define MOONUI_NATIVE_ADAPTER_H

#include <stdint.h>

#include <moonbit.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef uintptr_t moonui_ptr;

/* MoonBit 闭包：FuncRef 桥的 C 侧形态，唯一参数是闭包本身。 */
typedef void (*moonui_closure_fn)(void *closure);

/* 带一个 id 的 MoonBit 闭包：菜单栏点击回调的形态，id 是 Core 分配的菜单项编号。 */
typedef void (*moonui_closure_id_fn)(void *closure, int id);

/* ---- 渲染后端选择（T99 B 方案：2D 与 Metal 共存的可切换后端）----
 * 枚举值跨平台中性；mac 上 `Auto` 解析为 `CoreGraphics`（默认、§52 严格路径），
 * `Metal` 在 P1 已真正实现，不可用时（无 GPU 的 headless 环境）回退 CG 并告警。
 * Windows 端无 Metal：声明在此共享，但符号只由 mac 实现、只由 mac 的 MoonBit 侧
 * 引用，windows 构建不会 link 到它们。 */
typedef enum {
  MOONUI_RENDER_AUTO = 0,
  MOONUI_RENDER_COREGRAPHICS = 1,
  MOONUI_RENDER_METAL = 2,
} MoonuiRenderBackend;

/* 解析后端名：metal → Metal；cg / coregraphics → CoreGraphics；NULL / 未知 → Auto。 */
MoonuiRenderBackend moonui_render_backend_parse(const char *s);
/* 解析当前生效后端：env `MOONUI_RENDER_BACKEND` 优先，其次用户偏好文件
 * （`$HOME/.moonui/render_backend`），最后 Auto → CoreGraphics（mac 默认）。
 * 进程内缓存一次；Metal 不可用时回退 CG 并告警一次。 */
MoonuiRenderBackend moonui_render_backend_resolve(void);
/* 测试钩子：按指定偏好文件路径解析（不缓存、不读用户 home）。 */
MoonuiRenderBackend moonui_render_backend_resolve_at(const char *pref_path);
/* 用户侧偏好读写（T190 P0.5）：write 返回 0 成功、-1 失败；UI 改完需重启生效。
 * `_at` 是测试钩子，写指定路径而非 `$HOME`。 */
int moonui_render_backend_write_pref(const char *name);
int moonui_render_backend_write_pref_at(const char *path, const char *name);
/* 测试钩子：只解析偏好文件（不套 env / Metal 回退），返回原始码；无文件 -1。 */
int moonui_render_backend_pref_code_at(const char *pref_path);
/* 回读某画布实际采用的后端（画布在 create 时按 resolve 结果记下来）。 */
int moonui_canvas_backend_of(moonui_ptr canvas);

/* 初始化。成功返回 0；失败返回非 0，原因用 moonui_native_last_error() 取。
 * libui 的初始化是进程级的，所以这一对是幂等的单例：重复 init 直接返回成功，
 * 没初始化过的 terminate 是空操作。 */
int moonui_native_init(void);

/* 失败原因（UTF-8）。成功之后调用返回空 bytes。 */
moonbit_bytes_t moonui_native_last_error(void);

/* 收尾。注销所有还在 C 侧持有的闭包，然后释放 GUI 库的全局状态。
 * 前提是所有控件和窗口已经销毁干净——libui 在退出时审计自己的分配表，
 * 发现泄漏就直接 DebugBreak。 */
void moonui_native_terminate(void);

/* ---- 窗口（§12）---- */
/* 宽高是窗口客户区的物理像素（libui 的 uiNewWindow 就是这个语义）。 */
moonui_ptr moonui_native_window_new(const char *title, int title_len, int width,
                             int height);
/* `T359` 浮层窗：owner 是宿主窗口的原生句柄，宽高是客户区物理像素。返回的是
 * **普通窗口句柄**（与 window_new 同口径），可直接挂 Widget 子树、摆位、销毁。
 * 系统保证：始终在 owner 之上、owner 最小化一起隐藏、切到别的应用被盖住——
 * 三端各用 owned window 语义达成（mac addChildWindow / Win32 owned WS_POPUP /
 * GTK transient 无边框窗），不自己模拟置顶。owner 失效或不支持时返回 0。 */
moonui_ptr moonui_native_popup_window_new(moonui_ptr owner, int width, int height);
/* 上屏并把窗带到自己应用层的最前。mac 半在进程不活跃时先发一次激活请求
 * （`activateIgnoringOtherApps:`）再 `makeKeyAndOrderFront:`——托盘叫回主窗
 * 这类场景里前台是别的应用，只 orderFront 窗会排在活跃应用的窗口后面
 * （moon-shot `T469` 用户实测：托盘「设置」开出的窗被挡住）。Windows 半
 * `ShowWindow` 的前台规则由系统管（后台进程抢焦点会被拦成任务栏闪烁），
 * 本机没有 Windows 真机证据，不动；GTK 半是 `gtk_window_present`。 */
void moonui_native_window_show(moonui_ptr w);
/* 把整棵子树当场画完（`T324` 帧原子化）。mac/GTK 是合成层整帧呈现，空实现；
 * Win32 每只控件一个 HWND、每只各欠一条 `WM_PAINT`，不在这里收笔就会被消息泵
 * 摊成 N×8ms 一帧帧长出来。 */
void moonui_native_window_present(moonui_ptr w);
void moonui_native_window_hide(moonui_ptr w);
/* 销毁窗口。§14 的布局在 MoonUI 这一侧，窗口不持有 child 的所有权，
 * 所以 child 必须已经全部销毁——DestroyWindow 会连带销毁还挂着的子窗口，
 * 之后再 destroy 一次就是野句柄。 */
void moonui_native_window_destroy(moonui_ptr w);

void moonui_native_window_set_title(moonui_ptr w, const char *title, int title_len);
/* 客户区尺寸，物理像素。libui 自己会算回外层窗口尺寸。 */
void moonui_native_window_set_content_size(moonui_ptr w, int width, int height);
/* 打包 (width, height)。 */
int64_t moonui_native_window_content_size(moonui_ptr w);
/* 客户区最小尺寸（§12），物理像素；width/height 传 0 = 清掉限制。
 *
 * 这是**系统级**钳位，不是 Core 侧的记账：Core 的夹紧只挡程序化改尺寸，用户
 * 拖窗格根本不经过 Core（Resize 事件是"已经拖完了"的回报）。mac 落
 * NSWindow.contentMinSize，Win32 落 WM_GETMINMAXINFO 的 ptMinTrackSize——
 * 两边都把"客户区"当下限口径，和 set_content_size 同一套换算。 */
void moonui_native_window_set_min_size(moonui_ptr w, int width, int height);
/* 读回最小尺寸，打包 (width, height)。真窗口测试用：断言"设了真的到了原生层"，
 * 而不是只信 setter 没报错。 */
int64_t moonui_native_window_min_size(moonui_ptr w);
/* 当下是不是在**用户拖拽改尺寸**的会话里（mac 的 NSWindow.inLiveResize、Win32 的
 * WM_ENTERSIZEMOVE..WM_EXITSIZEMOVE 之间）。实时重排（live redraw）只认拖拽：
 * 程序化改尺寸不算——Core 的 set_size 自己当场重排，mac 那侧还另有
 * suppress_resize 挡回声。返回 1/0。 */
int moonui_native_window_in_live_resize(moonui_ptr w);
/* 窗口外层左上角，屏幕物理像素坐标（Win32 的语义，不是客户区）。
 *
 * Linux：GTK4 没有 `gtk_window_move`、Wayland 协议也不给客户端摆位入口，但
 * KDE 的 KWin 脚本 API 能在合成器进程里写 `frameGeometry`（`T497` 实测会真搬
 * 窗）。实现把目标记进本窗待办，等窗口上屏（map）后由一次性 KWin 脚本落实；
 * **非 KDE 桌面仍是空操作**（脚本 API 不可用），不谎报成功。物理→逻辑的换算
 * 用主屏分数缩放，混合 DPI 多屏下是近似。 */
void moonui_native_window_set_position(moonui_ptr w, int x, int y);
/* 交互式搬窗（`T462` 修复）：把"按下的这一击"交给平台的窗口管理器 / 合成器，
 * 由它接管到松手为止的拖动。返回 1 = 平台已接管（调用方不要再自己算位移）；
 * 0 = 本平台不接管，调用方走 `set_position` 逐帧搬。
 *
 * 为什么单列一条：GTK4 去掉了 `gtk_window_move` / `gtk_window_set_position`，
 * 顶层窗口的位置归合成器；Wayland 协议更是根本没有客户端摆位的入口。Linux
 * 上唯一公开的搬窗路径是 `gdk_toplevel_begin_move`（X11 的
 * `_NET_WM_MOVERESIZE` / Wayland 的 `xdg_toplevel.move`）——它是"交互式拖动"、
 * 不是"设一个坐标"，塞不进 `set_position`。
 *
 * 调用时机：必须在左键按下那颗事件之后、松手之前。Linux 半用按下时记下的
 * 设备 / 按钮 / 时间戳 / 窗口内坐标；目标窗口对不上或还没按过键时返回 0。
 * mac / Windows 半恒返 0（那两侧 `set_position` 本来就能逐帧搬窗）。 */
int moonui_native_window_begin_move(moonui_ptr w);
/* 打包 (x, y)。mac 半要拿"当下真在哪"：拖标题栏时 NSWindow.frame 是旧值（窗由
 * WindowServer 移动、AppKit 缓存不同步），那边的实现会问 WindowServer（见
 * adapter_native.m 的 moonui_native_server_frame 段注）。
 *
 * Linux：GTK4 没有位置读口，KDE 上改读 KWin 的 `frameGeometry`（逻辑坐标 ×
 * 主屏分数缩放，`T497`）；读不到（非 KDE / 未上屏 / 脚本没回）时退回本窗最近
 * 一次 `set_position` 的目标值，再没有就 (0,0)——旧口径的兜底不变。 */
int64_t moonui_native_window_position(moonui_ptr w);
/* 测试缝（只给真窗口测试用）：模拟"WindowServer 把窗挪走了、AppKit 没有通知"
 * 的外部移动——也就是用户拖动的中途态。绕过回声抑制、不登记位置，后续由
 * mac 的拖动期轮询从 WindowServer 发现并补报 Moved。Windows 半是空操作
 * （那侧 WM_MOVE 在拖动循环里连续发，没有这个中间态）。 */
void moonui_native_window_move_external(moonui_ptr w, int x, int y);
/* 测试缝（只给真窗口测试用）：喂一拍"合成拖动"——模拟用户拖着标题栏走到
 * (x, y)，走**鼠标增量预测**路径（mac 的方案 B：拖动期位置 = 锚点+鼠标位移，
 * 不问 WindowServer）。mac 半把预测原点给成 (x, y)、真把窗挪过去（同拖动的
 * 1:1 形态），并**同步**走一拍拖动期轮询（发现→补报→吸附联动在返回前落定，
 * 不等定时器）；不读真实鼠标、不因松手把预测关掉。Windows 半退化成一次外部
 * 移窗（那侧 WM_MOVE 在拖动循环里同步发，没有"中途无通知"的中间态）。
 * x/y 口径同 set_position：物理像素。 */
void moonui_native_window_drag_step(moonui_ptr w, int x, int y);
void moonui_native_window_set_resizable(moonui_ptr w, int resizable);
void moonui_native_window_set_fullscreen(moonui_ptr w, int fullscreen);
/* 标题栏样式（§12）。immersive = 1 时 mac 走 fullSizeContentView + 透明标题栏 +
 * 隐藏标题文字（内容铺满、红绿灯浮在内容上）；immersive = 0 切回标准。Windows
 * 没有红绿灯，这条在那侧是空操作（留这条是为了跨平台 API 一致）。 */
void moonui_native_window_set_titlebar_style(moonui_ptr w, int immersive);
/* 读回标题栏样式，打包成位：bit0 = fullSizeContentView、bit1 = 标题栏透明、
 * bit2 = 标题文字隐藏。三条都置位 = 沉浸式。这条是给真窗口测试用的：断言
 * "设成 Immersive 后原生层真的变了"，而不是只信 setter 没报错。
 * Windows 半：沉浸式 = 摘掉了 WS_CAPTION（客户区铺满整窗），三条同样都置位，
 * 所以跨平台的判据是"`== 7`"，不按平台分叉。 */
int moonui_native_window_titlebar_style(moonui_ptr w);
/* 窗口无边框（`T435`）：frameless != 0 = 摘掉系统边框（标题栏 / 红绿灯 /
 * 缩放边 / 窗口阴影），0 = 装回建窗时那份风格。
 *
 * 与 `set_titlebar_style` 不是一回事：那条只是"内容铺满 + 标题栏透明"，窗仍
 * 带系统外框，**系统仍把窗口夹在可见区里**——本机实测：带标题栏的窗请求整屏
 * 高度 1440pt，`setContentSize` 只给到 1327（工作区高），客户区更只有 1299；
 * 换成无边框之后同一句请求原样给到 1440，`constrainFrameRect` 也放行
 * （探针 /tmp/frameless_probe.m，2026-11-30）。截图覆盖窗要盖住菜单栏与 Dock
 * 就必须走这条。
 *
 * mac：styleMask 换 Borderless、hasShadow=NO，并放开 `canBecomeKeyWindow`
 * （无边框窗默认不能成为 keyWindow，Enter / Esc / 输入法会全哑）。Windows：
 * 换成 WS_POPUP 并摘掉 WS_OVERLAPPEDWINDOW 那一组（外框尺寸随之 == 客户区）。
 * Linux/GTK4：`gtk_window_set_decorated(FALSE)`；Wayland 下**摆位**仍不归
 * 客户端（协议没有入口），要盖住 panel 得走 fullscreen，见 TODO。
 *
 * 三端都**不**替你摆位：位置/尺寸仍走 set_content_size / set_position，坐标
 * 契约不变（y 从可见区上边量，要压住菜单栏就给负 y）。幂等：已经是目标档时
 * 只补该档必须成立的那几位（阴影 / 键盘），不重排窗口。找不到窗口是空操作。 */
void moonui_native_window_set_frameless(moonui_ptr w, int frameless);
/* 读回打包成位（给真窗口判据用）：bit0 = 窗上没有系统标题栏、bit1 = 没有
 * 窗口阴影、bit2 = 客户区铺满整窗（内容尺寸 == 外框尺寸）、bit3 = 能成为
 * keyWindow（接得住键盘）。四条全置位 = 真无边框；`== 15` 是跨平台判据。
 * Windows / GTK 半没有读"阴影"的公开入口，bit1 按"外框 == 客户区"报告
 * （没有非客户区就没有 DWM/CSD 阴影，是同一个因）；bit3 恒 1（两侧的窗本来
 * 就能被激活）。找不到窗口回 -1。 */
int moonui_native_window_frameless(moonui_ptr w);
/* 窗口透明底（`T464`）：on != 0 = 让窗口自己那层底色透明，内容没画到的地方
 * （比如圆角外的四角）直接透出桌面；on == 0 = 装回不透明底。
 *
 * 为什么要有这条：自绘的圆角浮条（录制浮条）画在窗口里，圆角外的四角一定
 * 会露出窗口自己的底色——mac 的无边框窗默认不透明，`set_corner_radius` 在
 * mac 又是记账空操作（见上），于是四角是"白直角上叠了个黑圆角"。只有把窗口
 * 底弄透明，圆角才真的圆。
 *
 * mac：`setOpaque:NO` + `backgroundColor = clearColor`——内容视图本身没有底色
 * （自绘面是 layer-backed 且不设 backgroundColor），所以透明后四角直接透桌面。
 * 返回 1。Windows：GDI 双缓冲 BitBlt 没有 per-pixel alpha 通道（要透明只能换
 * `UpdateLayeredWindow` + 预乘 BGRA 整条绘制路径，或品红色键——后者会把实现
 * 细节漏进 ABI），本条**缺席**，返回 -2，调用方按不透明处理（四角画方）。
 * Linux/GTK4：给窗口挂 CSS 类把窗口底设成 transparent（绘制面本身透明，圆角
 * 外就是桌面）；需要合成器，没有合成器的会话里四角会露出 X11 根底，返回 1
 * 但这条边界如实记在这里。
 *
 * 返回：1 = 已生效；-2 = 本平台缺席（Windows，调用方按不透明处理）；0 = 暂时
 * 没装上（如 GTK 的 display 还没 init，可重试）；-1 = 找不到窗口。幂等。 */
int moonui_native_window_set_transparent(moonui_ptr w, int on);
/* 用户拖不动档（`T437`）：覆盖窗要免役 macOS 的系统窗口手势——15+ 的"拖窗到
 * 边缘/菜单栏平铺"和隐藏开关 NSWindowShouldDragOnGesture（⌃⌘+窗口任意处拖动，
 * 本机 defaults 实测 =1）都能把满屏无边框覆盖窗整只抓走、拖小。mac 半：
 * `isMovable = NO`（AppKit 契约：不可拖窗"其相对屏幕位置会始终保留"；程序化
 * set_position 不受影响）+ 顺带置 `fullScreenDisallowsTiling`（平铺退出位，
 * 它是那次"拖小"的另一半成因）。Win32 半：WS_POPUP 且无 WS_CAPTION /
 * WS_THICKFRAME 的窗系统本就无从下手，setter 记账、getter 照账回；GTK 半：
 * Wayland/X11 的窗口移动归合成器（CSD 拖柄），客户端既无入口也无读数，恒 0
 * ——真正按住系统手势能不能拖，只能真机验。 */
void moonui_native_window_set_movable(moonui_ptr w, int movable);
/* 读回：1 = 用户可拖动，0 = 不可，-1 = 找不到窗口。mac 读 isMovable 本尊。 */
int moonui_native_window_movable(moonui_ptr w);
/* 无边框档用户缩放的判据缝（`T437`）：透传 delegate 的
 * `windowShouldResize:toSize:`——AppKit 用户 live resize 的必经关，程序化
 * setContentSize/setFrame 不经。根因（真机调用栈实锤）：抓屏走
 * ScreenCaptureKit→ReplayKit，`-[RPScreenRecorder setWindowRotationLocked:]_block_invoke`
 * 会从 dispatch 队列对 keyWindow 调 `setStyleMask |= Resizable`，无边框窗变成
 * "无边框 + Resizable"后边缘缩放热区就活了（左上角一拖整窗缩走）。mac 半两
 * 层收口：setStyleMask 覆盖在无边框档下剥掉 Resizable（不管谁塞的）+
 * `windowShouldResize` 在无边框档下否决（宽高不看）。宽高参数是物理像素、
 * 否决不读它，只为形状对齐。1 = 放行，0 = 否决，-1 = 找不到窗口。Win/GTK 半
 * 没有这个档（无边框窗系统本就无从下手），恒 1 桩；产品路径不调用，判据缝
 * 与 scripts/abi-symbols.sh 三端对齐用。 */
int moonui_native_window_should_resize(moonui_ptr w, int width, int height);
/* 自绘顶条的拖动带（`T116` 的 Windows 半）：窗口外框上缘往下 height 个物理
 * 像素的竖条算"标题栏"，`WM_NCHITTEST` 在那里回 HTCAPTION，窗才拖得动。
 * height <= 0 = 没有拖动带（浮在桌面上的歌词条那种）。mac 半不拿带高画任何
 * 东西，但记下它做对账（见 getter），并且**盖满整窗**时点上
 * `movableByWindowBackground`——迷你条那种整窗就是一条带的窗，标题栏带之外的
 * 客户区否则拖不动（2026-11-04 迷你条第①病）。 */
void moonui_native_window_set_drag_band(moonui_ptr w, int height);
/* 读回拖动带高度，物理像素（给真窗口测试用）。 */
int moonui_native_window_drag_band(moonui_ptr w);
/* 窗口圆角半径（T295），物理像素千分比（口径同 widget 的 radius_permille）。
 * -1 = 关：回到系统默认轮廓，MoonUI 不参与窗角。为什么要这条：Linux/GTK4 的
 * CSD 只自己画标题栏那一侧的圆角，底下两个角交给窗口管理器/合成器，而常见
 * 会话的合成器并不圆底角——裸窗口开出来就「上圆下方」（T294 定性）。开这条才
 * 补得上，四角都圆。Linux 半给 window 节点下发 border-radius 真实现（GTK4 会拿
 * 它裁整个窗口的绘制，X11 与 Wayland 两路都验过底角透明）；mac 的系统标题栏
 * 自己决定半径、Windows 的外轮廓归 DWM，两侧空操作。 */
void moonui_native_window_set_corner_radius(moonui_ptr w, int radius_pm);
/* 读回半径，-1 = 关；找不到窗口也是 -1（给真窗口测试对账用）。 */
int moonui_native_window_corner_radius(moonui_ptr w);
/* 整窗拖动的探针（真窗口测试用），两位打包：
 * bit0 = `isMovableByWindowBackground`（mac：带盖满整窗时置位的那个开关；
 *        Windows：拖动走 WM_NCHITTEST、没有这个开关，恒 0）；
 * bit1 = 客户区中心命中 view 的 `mouseDownCanMoveWindow`（AppKit 放行拖动的
 *        另一半判据；Windows 同样不适用，恒 0）。
 * 找不到窗口回 -1。 */
int64_t moonui_native_window_movable_probe(moonui_ptr w);
/* 焦点探针（真窗口测试用，`T210`）：这只窗此刻是不是键盘事件的落点——mac 按
 * `[NSApp keyWindow]` 对读，Windows 按 `GetForegroundWindow() == hwnd` 对读
 * （同一问句在 Win32 的问法）。找不到窗口回 -1。 */
int moonui_native_window_is_key(moonui_ptr w);
/* 红绿灯位置（§12）。x/y 是**关闭按钮左上角**相对**窗口左上角**的物理像素
 * （和 moonui_window_set_position 同一个口径：客户区左上、物理像素）。mac 把
 * 三个红绿灯整簇挪过去，并在 resize 时重新断言（AppKit 会在 resize 时把它们
 * 摆回默认位）；Windows 没有红绿灯，是空操作。 */
void moonui_native_window_set_traffic_light_position(moonui_ptr w, int x, int y);
/* 读回红绿灯位置，打包 (x, y)，物理像素，口径同 setter。Windows 没有红绿灯，
 * 恒 (0,0)。 */
int64_t moonui_native_window_traffic_light_position(moonui_ptr w);

/* 离屏取证（开发用）：把本进程所有窗口的内容各写一张 PNG 到 dir，文件名取
 * 窗口标题（`/` 换成 `_`；同名窗按到达顺序追加 `-2`、`-3`，保证"返回几张 =
 * 真有几个文件"）。走视图自绘通道（cacheDisplayInRect:），不需要屏幕录制权限
 * ——screencapture 在沙箱/无头环境里拿到的是全黑，这条能拿到真像素。
 * 同一趟还写一份 views.txt（原生视图树的类名/frame/隐藏/翻转，窗头行带
 * visible=YES|NO 与 miniaturized=YES）：像素只说"看不见"，这份账才说"谁把它
 * 放到了哪儿、挂没挂上、当下是不是收着的"。
 * 返回写成功的张数；dir 建不出来/没有窗口 → 0。Windows 半恒 -3（未实现），
 * GTK4 半同为 -3（`T235` P6-15 / `T252`：GSK 没有公开的逐窗离屏取图入口）。 */
int moonui_native_snapshot_all(const char *dir, int dir_len);

/* 抓屏（产品路径，与上面那条开发用离屏取证不同）：把屏幕 (x, y, w, h) 的
 * **物理像素**区域抓成 PNG bytes（GC 回收，MoonBit 侧不需要 free），空 bytes
 * = 失败（无权限 / 平台不支持 / 区域无效 / 被用户取消）。坐标原点左上、
 * y 向下；高 DPI 下调用方要用 `window_dpi` / `system_dpi` 把逻辑坐标换过来。
 *
 * 三端实现：mac 走 ScreenCaptureKit 的 `SCScreenshotManager` + ImageIO（macOS
 * 15 SDK 已把 `CGDisplayCreateImageForRect` / `CGWindowListCreateImage` 标成
 * unavailable；要屏幕录制授权，无授权时空 bytes），Windows 走 GetDC(NULL) +
 * BitBlt + GDI+ PNG 编码，Linux 走 xdg-desktop-portal 的
 * org.freedesktop.portal.Screenshot（Wayland only，会弹系统授权框）+ cairo
 * 裁剪 / 编码。Linux 不做 X11 抓屏：X11 下空 bytes 是诚实的缺席，不拿
 * XGetImage 假装 Wayland 也能用。
 *
 * 返回的 PNG 可直接喂 `image_set_data` / `canvas_draw_image` / 写文件，
 * 与 T86⑤ 的图像编码约定一致。 */
moonbit_bytes_t moonui_native_screen_capture(int x, int y, int w, int h);

/* 按**显示器**抓屏（`T440`）：`index` 是 `moonui_native_display_list` 的顺序，
 * (x, y, w, h) 是该显示器**自己的**物理像素、原点在这块屏的左上角。
 *
 * 为什么不能复用 `moonui_native_screen_capture`：那条的入参是"主屏左上原点的
 * 物理像素"全局矩形，混合缩放时这个坐标空间本身不成立——本机实测主屏
 * 5120×2880@2x 的像素区间是 0..5120，副屏 2560×1440@1x 折算到同一条轴上正好
 * 落在 2560..5120，两块屏的像素矩形**重叠**；抓屏实现只按"第一个相交的屏"
 * 选目标，于是点副屏永远命中主屏、静默截错内容。按显示器寻址没有这个问题：
 * index 直接指屏，坐标在这块屏内部是唯一的。
 *
 * 返回 PNG；空包 = index 越界 / 平台缺席 / 抓取失败。调用方要跨屏拼图时，
 * 逐屏取再按 `display_list` 的几何拼（各屏 scale 一致时才能拼成一张光栅）。
 *
 * 三端：mac 走 ScreenCaptureKit，按 `[NSScreen screens][index]` 的 displayID
 * 找对应 `SCDisplay`（不能用 SCDisplay 顺序当 NSScreen 顺序，两者不保证一致）；
 * Windows 用 `EnumDisplayMonitors` 的同序第 index 块屏，从全屏 DC 按
 * `rcMonitor` 偏移 BitBlt；Linux 走 portal 整屏截图后按 monitor 偏移裁剪。 */
moonbit_bytes_t moonui_native_screen_capture_display(int index, int x, int y,
                                                     int w, int h);

/* 按显示器抓屏，但**只排除 `which` 这一只窗**（`T470` 两窗改造）。口径与
 * `moonui_native_screen_capture_display` 完全相同（index / 物理像素 / 这块屏
 * 自己的左上原点），区别只在排除集合：那条排除本进程**全部**窗，这条只摘
 * `which`。
 *
 * 为什么需要这一档：截图工具两窗形态下，主设置窗与贴图窗是"用户桌面的一部分"
 * ——Snow Shot 的快捷键截图同样能拍到自己的主界面。只有整屏覆盖窗必须藏，
 * 否则拍出来是一张盖满蓝框的自己的画。整窗排除做不到这件事。
 *
 * 三端：mac 走 SCK 的 `excludingWindows:` 只放覆盖窗那一条。Windows / Linux
 * 的抓屏没有"排除某窗"这一档（BitBlt / portal 拍屏上有什么就是什么），**不做
 * 假装**：这两端返回空 bytes（诚实缺席），调用方走老路——先把覆盖窗藏掉、等
 * 一拍再抓、抓完叫回来。两窗改造只改 mac 的行为，Windows/Linux 保持"藏覆盖
 * 窗"的既有路径。
 *
 * 空 bytes = index 越界 / `which` 无效 / 平台缺席 / 抓取失败。 */
moonbit_bytes_t
moonui_native_screen_capture_display_excluding_window(int index, int x, int y,
                                                      int w, int h,
                                                      moonui_ptr which);

/* 抓屏是否带鼠标指针（`T491`）：全局开关，0 = 不带（默认，静态截图口径），
 * 1 = 带。只影响之后拍到的帧，不改已拍到的。
 *
 * 与 `..._display_scaled`（录屏抓帧）是同一颗开关：录屏起录时按设置设 1/0，
 * 截图与保存前按截图设置设。mac 实装（SCK 配置的 `showsCursor`）；Linux 在
 * KDE 上接 KWin CaptureScreen 的 `include-cursor`（`T499`），portal 回落路径
 * 不合成指针；Windows 的抓屏本就不合成指针。Windows 返回 -2（缺席），
 * 调用方忽略即可；Linux 返回 0（已收下开关，能否带指针取决于走哪条抓图路径）。
 * 返回 0 = 已设置；-2 = 本平台缺席。 */
int moonui_native_screen_capture_cursor(int on);

/* 按显示器抓屏，并按 `out_w × out_h` 缩放输出（`T464` 录屏提速）。
 *
 * 源矩形口径与 `moonui_native_screen_capture_display` 完全相同（`x/y/w/h`
 * 是这块屏自己的物理像素），区别只在输出像素尺寸：抓到的图直接是
 * `out_w × out_h`，不用先拿整尺寸 PNG 再在 CPU 侧缩放。录屏按逻辑分辨率
 * （Retina 的一半）抓帧就是靠它——每帧 PNG 小 4 倍，解码/编码一起降。
 *
 * `exclude_window`：0 = 按老口径排除本进程全部窗；非 0 = 只排除这一只窗
 * （与 `..._excluding_window` 同一条语义）。Windows 的抓屏没有排除档，忽略该
 * 参数；Linux 在 KDE 上走 KWin CaptureScreen + 本地裁剪（`T499`），
 * `exclude_window` 是屏保级本进程窗（已写 `excludeFromCapture`）时视为已排除，
 * 其余非 0 值回空包让调用方走"藏覆盖窗"老路；非 KDE 仍忽略该参数、走 portal。
 *
 * 画面是否带鼠标指针由 `moonui_native_screen_capture_cursor` 决定（`T489`
 * 起录屏默认带、`T491` 起可配）。mac / KDE 实装；Windows 与 portal 回落路径
 * 不合成指针。
 *
 * 空 bytes = index 越界 / 尺寸非法 / 平台缺席 / 抓取失败。 */
moonbit_bytes_t moonui_native_screen_capture_display_scaled(
    int index, int x, int y, int w, int h, int out_w, int out_h,
    moonui_ptr exclude_window);

/* 把一张 PNG 直接解成指定矩形区域的 RGBA（`T464` 录屏提速）。
 *
 * 返回 `w × h × 4` 字节，行序与图一致（第 0 行是图的第 `y` 行），
 * RGBA / 预乘 alpha。空 bytes = 解码失败 / 矩形越界 / 平台缺席。
 *
 * 只给 macOS 实装：录屏停止后的逐帧解码是唯一热点，ImageIO 直解比
 * 「建画布 → NSImage/CG 绘制 → 回读」省掉两次整帧级拷贝。Windows / Linux
 * 目前缺席，调用方回落到画布路径（结果一致，只是慢一些）。 */
moonbit_bytes_t moonui_native_png_rgba_crop(const char *bytes, int len, int x,
                                            int y, int w, int h);

/* 窗口层级：0 = 普通，1 = 浮动（压在其他普通窗之上），2 = 屏保级（全屏截图
 * 覆盖窗用，高于浮动）。找不到窗口是空操作。
 *
 * Linux：GTK4 / Wayland 没有客户端置顶 API，但 KDE 的 KWin 脚本 API 能写
 * `keepAbove`（`T497` 实测读回 true）。实现把层级记进本窗待办，上屏后落实；
 * 2 级额外写 `excludeFromCapture`（`T499`），让覆盖窗与录屏 HUD 不进 KWin 的
 * ScreenShot2 抓图。**非 KDE 桌面仍是空操作**，层级维持 compositor 的默认值。 */
void moonui_native_window_set_level(moonui_ptr w, int level);

/* 窗口当下的 DPI（96 = 100%）。取不到（系统太老）时返回 96，不返回 0：
 * 0 会让 MoonBit 侧的换算变成无穷大。 */
int moonui_native_window_dpi(moonui_ptr w);
/* 进程级 DPI，只在窗口还没建出来时给 screen_size 当换算基准。 */
int moonui_native_system_dpi(void);
/* 主屏刷新率（Hz）。给自绘后端的帧节拍用：垂直同步开着时节拍要向刷新网格
 * 取整（见 canvas-macos 的 `present_interval_ms`）。
 *
 * 取不到时返回 0（"不知道"），**不猜 60**——猜错会让 120Hz 屏上的节拍被
 * 压成一半。调用方拿到 0 就退回"只按 max_fps 排"。Windows 的 `VREFRESH`
 * 在部分虚拟显示器上报 1，同样按 0 处理。 */
int moonui_native_display_refresh_hz(void);
/* 主屏工作区（不含任务栏），打包 (width, height)，物理像素。 */
int64_t moonui_native_screen_work_area(void);
/* 主屏**整块**（含菜单栏 / Dock / 任务栏），打包 (width, height)，物理像素，
 * 原点恒为 (0, 0)。与上面那条是两件事：工作区是"放窗口的可用区"，整块屏是
 * "屏幕上实际有多少像素"。
 *
 * 为什么必须分开（`T432`）：截图覆盖窗要连菜单栏与 Dock 一起铺、抓屏也要
 * 连它们一起抓，用 work_area 会两边各裁掉一条——mac 的 `visibleFrame` 少了
 * 菜单栏与 Dock、Windows 的 `SPI_GETWORKAREA` 少了任务栏。
 *
 * 三端口径：mac `[NSScreen mainScreen].frame`；Windows
 * `GetSystemMetrics(SM_CXSCREEN/SM_CYSCREEN)`（DPI 感知进程下是物理像素）；
 * Linux 用 `GdkMonitor` 的整屏 geometry，本来就**不**扣任务栏，两条同值
 * （P6-7 的已知边界）。取不到时返回 (0, 0)，调用方按"量不到屏"处理。 */
int64_t moonui_native_screen_bounds(void);
/* 工作区左上角在**整块屏**坐标系里的位置，打包 (x, y)，物理像素、y 向下。
 * 也就是"系统占掉了顶上/左边多少"：mac 上是菜单栏高度（Dock 在底部时 y 也
 * 只有菜单栏那一条）、Windows 上是任务栏在顶部/左侧时的内缩，Linux 恒 (0,0)
 * （GDK 没有 workarea 读口，两条同值）。
 *
 * 谁需要它（`T432`）：截图覆盖窗只能摆在可见区里（带标题栏的窗口上不去），
 * 于是窗口内容坐标比屏幕坐标低一条。要显示"覆盖窗真正盖住的那部分屏幕"、
 * 要把选区换算回整屏像素，就得知道这条偏移；猜一个固定值（24pt）在带
 * 自动隐藏菜单栏 / 别的语言 / Windows 上都会错。 */
int64_t moonui_native_screen_work_area_origin(void);

/* 显示器枚举（`T440`：截图工具的"选屏 / 跨屏选区"）。返回**字节包**
 * （moonbit_bytes_t，GC 回收）：空包 = 枚举失败或本平台诚实缺席。
 *
 * 坐标用**逻辑点**、桌面全局坐标、主屏左上原点、y 向下——就是窗口摆位
 * （`moonui_native_window_set_position`）那套单位，调用方不用先换算就能把
 * 覆盖窗铺到某块屏上。物理像素尺寸 = 点 × 该屏自己的 `scale_pm`。
 *
 * 为什么不用物理像素做统一坐标：几块屏缩放不同时（Retina 2x + 1x），"全局
 * 物理像素"这个坐标系根本不存在——副屏的像素原点按它自己的倍率算会和主屏
 * 的像素区间重叠（`T440` 实测：主屏 0..5120 像素、副屏从 2560 像素起）。
 * 所以 ABI 报点，调用方要跨屏拼光栅时先判 `scale_pm` 是否全一致；不一致
 * 就没有单一光栅可拼，这是坐标系的性质，不是没实现。
 *
 * 打包布局（小端、字节为界、无对齐垫）：
 *   [int32 count]
 *   count × { [int32 x][int32 y][int32 w][int32 h]   ← 逻辑点、主屏左上原点、y 向下
 *             [int32 scale_pm]                       ← 该屏 backing scale × 1000
 *             [int32 is_main] }                      ← 1 = 硬件主屏
 * 顺序按平台自己的枚举顺序（mac `[NSScreen screens]` 第 0 个就是主屏；Windows
 * `EnumDisplayMonitors`；Linux `GdkDisplay` 的 monitor 列表）。`is_main` 是
 * 判断主屏的唯一依据——不要假设第 0 个是主屏（GDK 没有主屏概念，见下）。
 *
 * 三端：mac 用 `[NSScreen screens]` 的 `frame` 与 `backingScaleFactor`（frame
 * 是点、左下原点，这里翻成主屏左上原点、y 向下）；Windows 用
 * `EnumDisplayMonitors` 的 `rcMonitor`（DPI 感知进程下是物理像素）按各屏
 * 有效 DPI 折回点，`MONITORINFOF_PRIMARY` 标主屏；Linux 用
 * `GdkMonitor` 的 geometry（本来就是点）与 `scale_factor`，`is_main` 取列表
 * 首项——GDK4 没有 primary monitor 的概念，与 `moonui_display_scale` 同一条
 * 口径，这一点是已知边界而不是诚实缺席：至少一块屏和它的几何是真的。 */
moonbit_bytes_t moonui_native_display_list(void);

/* 可见窗口枚举（`T436`：截图工具的"悬停自动框选外部窗口"与"窗口截图"共用
 * 这一份数据）。返回**字节包**（moonbit_bytes_t，GC 回收，与字符串出参同一
 * 条约定）：空包 = 枚举失败或本平台诚实缺席。
 *
 * 坐标口径与 `moonui_native_screen_capture` **完全一致**——物理像素、原点在
 * 主屏左上、y 向下，所以命中出来的矩形可以直接喂给 `save_target` / 选区换算，
 * 不需要另转一次坐标系。mac 走 `CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly)`
 * （只报**当前可见**的窗，z 序从前到后），Windows 走 `EnumWindows` + `GetWindowRect`
 * 过滤 `IsWindowVisible` 且非 cloaked，Linux Wayland **诚实缺席**（合成器不向
 * 客户端暴露全局窗口坐标，返回空包；不许用中性桩返回 0 谎报成功——`T398` 的教训）。
 *
 * 打包布局（小端、字节为界、无对齐垫）：
 *   [int32 count]
 *   count × { [int32 x][int32 y][int32 w][int32 h]   ← 物理像素、左上原点、y 向下
 *             [int32 owner_pid]
 *             [int32 title_len][title_len 字节 UTF-8] }
 * 数组已按 **z 序从前到后**排好（第一个元素是最上面的窗）；调用方"取最上层
 * 命中的那个"就是从头扫第一个包含点。空标题的窗（`title_len == 0`）也要报，
 * 命中逻辑不看标题。 */
moonbit_bytes_t moonui_native_window_list(void);

/* 可见窗口枚举，但只排除 `which` **这一只**（`T471`）。打包布局、坐标系、z 序
 * 与 `moonui_native_window_list` 逐字节相同，唯一区别是"本进程的窗怎么算"：
 *
 *   `moonui_native_window_list`   本进程的窗**一只都不报**——它服务"外部窗口"
 *                                 这个语义（窗口截图命中、取证枚举），把覆盖窗
 *                                 报进来会永远命中自己那张整屏窗。
 *   `_excluding_window`           本进程的窗**只排除 `which`**，其余照报。
 *
 * 截图工具的"悬停自动框选"要的是后者（`T471`）：主设置窗跟别人的窗一样是
 * 桌面的一部分，用户把鼠标移上去就该框它；只有整屏覆盖窗必须滤掉，否则它盖
 * 住一切、悬停永远命中它自己。
 *
 * 三端：mac / Windows 按上面的口径真过滤；Linux Wayland 诚实缺席（空包），
 * 与 `window_list` 同一条边界。`which` 无效（已销毁 / 平台没有这个句柄概念）
 * 时 mac / Windows 退回"连本进程的窗一起排除"——宁可少框一只自己的窗，也
 * 不能把整屏覆盖窗报进命中表。 */
moonbit_bytes_t moonui_native_window_list_excluding_window(moonui_ptr which);

/* 按点抓**某个窗口自身的内容**（`T438` 窗口截图）。入参是物理像素屏幕坐标
 * （与 `window_list` / `screen_capture` 同一坐标系），抓"该点命中的最上层外部
 * 窗口"整窗。返回 PNG 字节；空包 = 没命中窗口 / 平台缺席 / 抓取失败。
 *
 * 与 `moonui_native_screen_capture` 的区别是**不吃遮挡**：屏幕抓屏拿到的是
 * 屏幕上那一片像素（被别的窗口盖住就是别人的），这条要的是窗口自己的内容。
 * mac 走 ScreenCaptureKit 的 `initWithDesktopIndependentWindow:`（按
 * `CGWindowListCopyWindowInfo` 命中的 windowNumber 找对应 `SCWindow`）；
 * Windows 走 `PrintWindow(PW_RENDERFULLCONTENT)`，失败再退 `GetWindowDC` +
 * `BitBlt`（Win7 兼容，但被遮挡时拿到的是遮挡物——这时返回值仍非空，调用方
 * 无法区分，属已知边界）。Linux：KDE 上走 KWin 的 `ScreenShot2.CaptureWindow`
 * （按点用 KWin 脚本命中的 `internalId` 作 handle，`T498`），不吃遮挡；
 * 非 KDE 桌面仍返回空包（合成器不暴露别的应用的内容），调用方回落屏幕裁剪。 */
moonbit_bytes_t moonui_native_window_capture_at(int x, int y);

/* 这只窗口**当下所在那块屏**的工作区（去掉任务栏 / Dock），物理像素，分两条打包：
 * `moonui_window_screen_origin` 给 (x, y)，`moonui_window_screen_size` 给 (width, height)。
 * 上面那条 `moonui_screen_work_area` 只能量主屏（mac 的 `[NSScreen mainScreen]`、
 * Win32 的 `SPI_GETWORKAREA` 按定义都是主屏），所以副屏上的窗口拿到的是别人的数——
 * `Window::center` 就是这么把副屏上的窗口摆回主屏的（TODO `T42`）。
 *
 * **坐标空间就是本后端 `moonui_window_position` / `_set_position` 用的那一个**，
 * 这一条是这两句存在的理由：读数只有用摆位那套坐标才摆得回去，而两个平台那套坐标
 * 本身不同（libui 的 darwin 版按**窗口当下**那块屏的 visibleFrame 翻 y，所以那儿的
 * y=0 就是"该屏可见区的上边"，origin.y 恒为 0；Win32 是虚拟屏幕的绝对坐标，副屏在
 * 主屏右边时 rcWork.left 就是一个非零的绝对 x）。所以这里钉的是"同一个后端内自洽"，
 * 不是"两平台报出同一个几何"——`Window::center` 拿到的 origin/size 只用于把它自己
 * 那块屏的可用矩形算出一个摆位点，算完就交给同后端的 set_position。
 *
 * 兜底：窗口还没上屏（mac 的 `[window screen]` 为 nil）或查询失败时，退回**主屏**
 * 的工作区，和上面那条同值。为什么不返回 0 尺寸：`LogicalRect::center` 遇到
 * "窗口比屏还大"会把偏移夹成 0，于是 0 尺寸把窗口堆到左上角，看起来像"居中成功了
 * 但位置怪"，而真实症状是没读到屏。 */
int64_t moonui_native_window_screen_origin(moonui_ptr w);
int64_t moonui_native_window_screen_size(moonui_ptr w);
/* 系统外观：1 = 深色，0 = 浅色。读不到一律返回 0（当浅色），不设错误码：
 * 两侧的"读不到"都不是失败，而是这个平台上没有深色这个东西——Win32 上 Windows 7
 * 没有 AppsUseLightTheme 这个值，mac 上 NSApp 还没建出来时没有 effectiveAppearance。
 * 猜错的代价是配色跟着浅色走，和"根本没接"一模一样；把它变成错误反而会让
 * App::palette 在老系统上直接 raise。
 * mac 读的是 `NSApp.effectiveAppearance.name` 里有没有 "Dark"（DarkAqua、VibrantDark、
 * 高对比度那几支深色名都含 Dark，浅色的 Aqua / VibrantLight 都不含），也就是**原生控件
 * 接下来会按哪套画**；没设过 NSApp.appearance 时它就是桌面设置，所以和
 * `defaults read -g AppleInterfaceStyle` 对得上。Windows 读的是
 * HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\AppsUseLightTheme
 * （0 = 深色；键或值不在 = 浅色），那是桌面的设置本身。 */
int moonui_native_system_theme(void);

/* 宿主血统（§12 窗口装饰分叉）：1 = macOS，2 = Windows。编译期常量意义上的
 * 读数——同一个二进制只可能跑在一个宿主上，没有"读不到"这一支，但将来加了
 * 新宿主而共享层还没跟上时可能拿到别的数，共享层一律降级成 `Unknown`。
 * mac 有红绿灯、Windows 没有，界面据此决定窗口控制按钮要不要自绘。 */
int moonui_native_host_platform(void);

/* ---- 进程级偏好读数（`T87`②/③）----
 * 两条都是"读当下偏好"的快照式读口（`T86`② `window_state` 读回同一条纪律）：
 * 不推送、不订阅，问一次拿一份；进程级的（与外观/剪贴板同族），一个 MoonUI
 * 句柄都不占。读不到一律返回 0（偏好关），不设错误码——外观那条入口的
 * "读不到就当浅色"同一条绕行：老系统没有这个偏好就不是失败，猜错的代价是
 * 动画照跑/主题照旧，和"根本没接"语义一致；两条目前都没有失败形态可报。
 * mac 半走 NSWorkspace 的两条可访问性 BOOL 读口；Windows 半走
 * SystemParametersInfo 的两条查询（见各自实现的段注）。 */
/* 1 = 系统"减少动态效果"开着（`T87`③——动画的退场闸门：开着时泵把激活账
 * 当圈推精确落点、不跑中间帧，语义在 `app.mbt` 的 `pump_animations`）。 */
int moonui_native_prefers_reduced_motion(void);
/* 1 = 系统"增强对比度"开着（`T87`②）。首版只做读口；消费点（主题读数档
 * ——按偏好换一套配色）第二版接，首版不接主题（主题账 §15/`T40` 不夹带）。 */
int moonui_native_prefers_high_contrast(void);

/* 注册"用户点关闭按钮"回调。成功返回 0，槽位用满返回 -1。
 * 回调只做一件事：把 Close 事件放进队列。返回给 libui 的一律是 0，也就是
 * 否决 libui 自己销毁窗口的路径——销毁顺序由 Core 决定（先内容树后窗口），
 * libui 的默认行为是先拆窗口，那会让 Core 读到已经没了的原生对象。 */
int moonui_native_window_on_closing(moonui_ptr w, moonui_closure_fn fn, void *closure);
/* 注册"客户区尺寸变了"回调（同上，返回 0 表示装上了）。
 * libui 在程序化 SetContentSize 时不会触发它，所以 Core 自己发起的改尺寸
 * 不会回声成一条 Resize 事件。 */
int moonui_native_window_on_resized(moonui_ptr w, moonui_closure_fn fn, void *closure);
/* 注册"窗口被用户拖到新位置"回调（同上，返回 0 表示装上了）。
 * 程序化 set_window_position 时由两侧各自把回声挡掉（mac 走 suppress_move、
 * Win32 走 inhibit prop），所以 Core 自己发起的搬窗不会回声成一条 Moved 事件——
 * 吸附联动搬邻居时也不会递归触发。 */
int moonui_native_window_on_moved(moonui_ptr w, moonui_closure_fn fn, void *closure);

/* ---- 控件（§13）----
 * kind：0=Label 1=Button 2=TextInput 3=Checkbox 4=PasswordInput
 * 5=Separator 13=VSeparator（竖向，同一实现的另一个方向）
 * 15=Scroll（T74 起滚动视口占用一个原生对象）
 * 17=Panel（皮肤账的自绘面：占一个原生对象的容器，背景/圆角走
 * widget_set_style，子树挂进它——与 Scroll 同一条认领规则）
 * 18=Custom（`T101` 的自定义绘制面：一只空 view + layer，内容由 MoonBit
 * 侧画成位图后经 moonui_canvas_present_view 贴上来）。
 * Row/Column 这类纯布局节点不会走到这里（§14）。其余叶子（Slider 等）
 * 各有专属构造入口（见下节），不走这条。返回 0 表示这个 kind 不支持或
 * 分配失败。 */
moonui_ptr moonui_native_widget_new(int kind, const char *text, int text_len);
/* 销毁控件，并松开 C 侧替它看守的所有闭包。必须在所属窗口销毁之前调用。 */
void moonui_native_widget_destroy(moonui_ptr c);

/* 样式下发（§15/§16 的皮肤通道）：Core 沿层叠算好的生效值整份推过来。
 * 各字段是独立通道，-1（字段的"未设置"哨兵）表示这一项不动、保持上次的值：
 *   bg_rgb / fg_rgb：0xRRGGBB 打包色（不透明）
 *   radius_permille：圆角半径，逻辑点 × 1000
 *   font_permille：字号，点 × 1000；weight：0=Regular 1=Medium 2=Bold
 * 平台各按 kind 决定消费面（mac：Panel 画 layer 底+圆角，Label 用
 * setTextColor/setFont，Button 用 attributed title+layer 底；§32 对这三处
 * 定点豁免——原生控件保持系统外观的规矩不破，破的只是"样式完全不生效"
 * 这条）。不认识的 kind 静默忽略，返回 0。 */
int moonui_native_widget_set_style(moonui_ptr c,
                                   int64_t bg_rgb,
                                   int64_t fg_rgb,
                                   int radius_permille,
                                   int font_permille,
                                   int weight);
/* 占位文案的颜色（T413）。原先只能走 moonui_native_widget_set_style 里"前景色淡到
 * 45%"这一条，网页版的占位文案是另一档灰（比 45% 前景深得多），45% 的上限把那种
 * 深灰挡在外面。alpha=-1 = 撤销、退回 set_style 那套 45% 前景的默认。 */
int moonui_native_widget_set_placeholder_color(moonui_ptr c, int64_t rgb, int alpha_permille);
/* 图标（皮肤账）：按钮换图形图标。name 是平台系统图标集的名字（mac =
 * SF Symbols 名，如 "play.fill"）；平台给不出就保持文本外观，返回 0。
 * GTK4 半恒 0（`T235` P6-15 / `T252`）：GTK 主题图标名（Adwaita 的
 * "media-playback-start-symbolic"）与 SF Symbols 不是一套命名，见名映射
 * 只会装错图，所以如实保持文本外观。 */
int moonui_native_widget_set_icon(moonui_ptr c, const char *name, int name_len);

/* 图标解析（`T339`）：按名字问平台"给不给得出这张系统/主题图标"，与控件
 * 无关。name 是 UTF-8 图标名；1 = 平台解析得到（mac：SF Symbols 名，macOS
 * 11 起；Linux：当前图标主题（hicolor）里有这个名字；Windows：恒 0——
 * 没有系统图标名表，T131② 的按名矢量画就是回落），0 = 缺席（调用方回落
 * 文本外观），-1 = 参数错。与 set_icon 的差异：set_icon 是"装上"（装饰性，
 * 缺席静默），这条是"问得到吗"（供 Assets::resolve 缓存与应用做回落决策）。
 * GTK4 半这条**做真解析**：gtk_icon_theme_has_icon 查的就是主题自己的名字
 * （hicolor 命名），不存在 set_icon 那条"SF Symbols 名硬映射会装错图"的账。 */
int moonui_native_icon_resolve(const char *name, int name_len);

/* 字体族（跨平台统一外观）：把应用选定的字族名交给平台造字。
 * name 是 UTF-8 的字体族名（如 "Microsoft YaHei" / "Noto Sans CJK SC"），
 * name_len 是字节长度；name_len<=0 或平台找不到该族时保持系统字体并返回 0。
 * 与 widget_set_style 分开一条：那是每次重排整份推的生效样式，这条是字族
 * 这一个字符串——ABI 加参数会破坏六个既有 selftest 调用点，独立通道则零改动。
 * 各平台按自己的能力兑现（Windows lfFaceName / GTK CSS font-family / mac
 * NSFont name），给不出就静默保持原生外观（§32），不 raise。 */
int moonui_native_widget_set_font_family(moonui_ptr c,
                                         const char *name,
                                         int name_len);

/* 自绘面（画布）的字族（`T314`）：应用级 `App::set_font_family` 的另一半。
 *
 * 为什么控件那条不够：`DrawList::text` 只带字号/粗细/颜色，字族是**应用级**
 * 选择（一次切换全应用），所以画布这边只有一个"当前族"的入口，不在每条
 * 绘制命令里各带一份。Core 在每次重排开头（`set_theme_base`）把底样式的
 * `font_family` 推过来，之后所有 `canvas_draw_text` / `canvas_measure_text`
 * 都用它——度量与绘制因此还是同一只字。
 *
 * `name_len <= 0` = 撤掉覆盖、回到各平台自己的默认字体（Windows 系统消息字
 * 体 / GTK fontconfig 默认 / mac 系统字体）。族名不作存在性校验：Windows 交给
 * `CreateFont` 回落、GTK 交给 fontconfig、mac 拿不到就回系统字体——传错名字
 * 是"没有那一族"，不是错误。进程一份：所有窗口共用同一份底样式。 */
int moonui_native_set_canvas_font_family(const char *name, int name_len);

/* ---- 画布（§52，自绘后端的绘制通道；2026-10-17 第一期）----
 * 一只上下文 = 一段离屏位图的生命周期：begin_frame 按物理尺寸开一张
 * RGBA 位图，各绘制函数往上面画，read_pixel 供测试断言像素，end_frame
 * 收帧（第一期里位图就是帧，不上屏——上屏的 attach 在 canvas-macos
 * 后端那一批再进 ABI）。挂到真窗口渲染是 52.5 分期②的账。
 *
 * 口径：
 *   - 坐标/尺寸一律物理像素（§30，Scale 换算归实现侧）；
 *   - 颜色 0xRRGGBB 打包进 int64（与皮肤通道同一口径）；alpha 走独立 int
 *     参数（0..255，T98② 毛玻璃起）——位图本就是 RGBA 预乘，只是第一期
 *     没透明色需求才恒 255；
 *   - permille = 逻辑值 × 1000（radius、blur、font、stroke width 同此）；
 *   - weight：0=Regular 1=Medium 2=Bold（与皮肤通道同档，Medium 平台可退 Regular）；
 *   - stops（渐变端点）按 16 字节/端点打包：[int64 pos_permille][int64 rgb]，
 *     pos 千分 0..1000，序随意（实现侧按 pos 排）；
 *   - 渐变方向第一期只做垂直从上到下（fill_linear 的 x/w 限定裁剪域，
 *     色带沿 y 展开）——常见音乐客户端复刻够用，方向参数等要斜的再说；
 *   - shadow 是**状态**不是一次性格式：设了之后所有填充都带影，直到
 *     save/restore 出界或再调一次 blur=0 清零（与 CG 的状态栈同构）。
 * 返回码：0 成功；-1 参数错（空上下文/空指针/非正尺寸）；-2 平台缺席
 * （Windows 半第一期整体 -2）；-3 本期未实现（预留）。 */
moonui_ptr moonui_canvas_create(void);
/* 测试专用钩子（`T190` P1）：绕过 env resolve，强制指定后端建画布。
 * mac 半把 backend 记进结构体（验 CoreGraphics / Metal 两条路）；win 与 linux
 * 半只有一种光栅后端，忽略参数、退化成 canvas_create。生产路径不调用它——
 * 写进契约是为了让 MoonBit 侧那份 `extern` 声明在每个平台都链接得住：它一直
 * 只在 mac / win 两份 C 里有定义，Linux 那份缺（`T235` P8 的 ABI 符号核对补上
 * Linux 支后当场点名），原因是 Linux 的 moon 测试当时还是占位、从没链接到它。 */
moonui_ptr moonui_canvas_create_with_backend(int backend);
/* 运行时切换画布渲染后端（T396）：mac 半翻 c->backend 并释放对侧资源（两路
 * 共享的位图/颜色空间不动），下一帧 begin_frame 起生效；backend=Auto 时按
 * env/偏好文件重新解析，无 GPU 请求 Metal 回退 CG。win/linux 半只有一种光栅
 * 后端，no-op 成功。调用方须在两帧之间调（自绘后端 set_render_backend 这种）。 */
int moonui_canvas_set_backend(moonui_ptr canvas, int backend);
int moonui_canvas_destroy(moonui_ptr canvas);
int moonui_canvas_begin_frame(moonui_ptr canvas, int w, int h);
int moonui_canvas_end_frame(moonui_ptr canvas);
int moonui_canvas_save(moonui_ptr canvas);
int moonui_canvas_restore(moonui_ptr canvas);
int moonui_canvas_clip_rect(moonui_ptr canvas, int x, int y, int w, int h);
int moonui_canvas_translate(moonui_ptr canvas, int dx, int dy);
/* 旋转坐标系（`T466`）：绕当前原点顺时针转 deg_permille/1000 度，受
 * save/restore 管。口径与 stroke_arc 一致（y 向下、顺时针为正）。三端
 * 都作用在文字/图形/图像的上屏变换上；Metal 侧用 2×3 矩阵自行合成。 */
int moonui_canvas_rotate(moonui_ptr canvas, int deg_permille);
/* 圆角矩形填充：radius_permille < 0 时当 0（直角）。alpha 0..255（255=不透明）。 */
int moonui_canvas_fill_rect(moonui_ptr canvas, int x, int y, int w, int h,
                            int radius_permille, int64_t rgb, int alpha);
/* 区域模糊（T98② 毛玻璃的"毛"）：对位图里 (x,y,w,h) 那块做原地高斯近似
 * 模糊（三次盒式，O(W·H) 与半径无关），半径取 radius_permille/1000 物理
 * 像素。模糊的是"栏后面已画上去的内容"，不是栏自己——毛玻璃配方先调它
 * 再叠半透底。越界钳到缓冲内；radius_permille=0 是恒等。 */
int moonui_canvas_blur_region(moonui_ptr canvas, int x, int y, int w, int h,
                              int radius_permille);
/* 圆角矩形描边。width_permille 是描边宽。 */
int moonui_canvas_stroke_rect(moonui_ptr canvas, int x, int y, int w, int h,
                              int radius_permille, int64_t rgb,
                              int width_permille);
/* 垂直线性渐变填充（上→下），stops 见上面那段。 */
int moonui_canvas_fill_linear(moonui_ptr canvas, int x, int y, int w, int h,
                              moonui_ptr stops, int n);
/* 投影状态（CG 的状态栈语义，见上面那段）。 */
int moonui_canvas_shadow(moonui_ptr canvas, int dx, int dy,
                         int blur_permille, int64_t rgb);
int moonui_canvas_line(moonui_ptr canvas, int x0, int y0, int x1, int y1,
                       int64_t rgb, int width_permille);
/* 圆弧描边（T109）：圆心与半径是物理像素，起始角/扫过角是**度 × 1000**。
 * 角度口径 0° = 三点钟、顺时针为正（与位图 y 向下的坐标一致），-90° 是十二点；
 * 扫过角为负 = 逆时针，|扫过角| >= 360 画整圈（含浮点抹过头的情况）。
 * 端点方头（CG 默认）：圆头端点由调用方自己补圆——"端点长什么样"是配方的
 * 事，不是原语的事。扫过角为 0（进度 0%）什么都不画、返回 0；半径或线宽
 * 非正返回 -1（调用方算错了，别静默）。 */
int moonui_canvas_stroke_arc(moonui_ptr canvas, int cx, int cy, int r,
                             int start_deg_permille, int sweep_deg_permille,
                             int64_t rgb, int width_permille);
/* 闭合多边形填充（T109）：points 是 n × 8 字节的顶点表，每点两个 int32
 * （x、y，小端），**物理像素**。轮廓首尾相连——最后一点自动连回第一点，
 * 调用方只给轮廓上的点、不必重复首点。少于 3 点画不出面积，返回 -1。
 * alpha 0..255（255 不透明）。坐标与 canvas_line / canvas_fill_rect 同一套
 * 坐标系（位图上下文开帧时已翻成 y 向下）。 */
int moonui_canvas_fill_polygon(moonui_ptr canvas, moonui_ptr points, int n,
                               int64_t rgb, int alpha);
/* 文本度量与绘制同一套参数（量出来的就是画出来的）。y 是顶边；
 * 度量返回 (w<<32)|h 打包的 int64，物理像素。
 *
 * `weight` 是位掩码（`T463`）：bit1（2）= 粗体，bit2（4）= 斜体，可叠加
 * （6 = 粗斜）。用位而不是加参数，既有三端签名与调用方逐字不变：老值 0/2
 * 的意义不变，只是多了 bit2。三端字体创建都按 `weight & 2` / `weight & 4`
 * 取样式；度量走同一只字，斜体宽度也一致。 */
int64_t moonui_canvas_measure_text(const char *utf8, int len,
                                   int font_permille, int weight);
int moonui_canvas_draw_text(moonui_ptr canvas, const char *utf8, int len,
                            int x, int y, int font_permille, int weight,
                            int64_t rgb);
/* T480/T481/T484：带透明度、字体档位与自定义字族的文本绘制。与 `draw_text`
 * 同一套度量，尾参 alpha 0..255（255 与不带 alpha 的版本逐像素一致）、
 * family 0..3 字体档位（0 默认，1 无衬线，2 衬线，3 等宽）、
 * family_name/family_name_len 是任意已装字族名（UTF-8；len=0 表示用档位）。
 * 名字取不到就回档位、档位也取不到回默认。alpha 交给平台的文字着色。 */
int moonui_canvas_draw_text_alpha(moonui_ptr canvas, const char *utf8, int len,
                                  int x, int y, int font_permille, int weight,
                                  int64_t rgb, int alpha, int family,
                                  const char *family_name, int family_name_len);

/* T484：本机已装字族列表。UTF-8，`\n` 分隔；空 bytes = 枚举失败/本平台
 * 缺席。顺序按平台给的原序（mac 字母序 / Windows 枚举序 / Linux Pango 序），
 * 不在这里排序——UI 选择器自会分页展示。 */
moonbit_bytes_t moonui_native_font_families(void);
/* T415：带字距（letter-spacing）的文本。kern_permille 是每字推进补偿
 * （千分 px，负值收紧）；kern_permille=0 与不带 kern 的版本逐位一致。
 * 画布 ABI 加尾参，既有调用方不受影响。 */
int64_t moonui_canvas_measure_text_kern(const char *utf8, int len,
                                        int font_permille, int weight,
                                        int kern_permille);
int moonui_canvas_draw_text_kern(moonui_ptr canvas, const char *utf8, int len,
                                 int x, int y, int font_permille, int weight,
                                 int64_t rgb, int kern_permille);
/* T416：多 run 连续排字。runs_blob 是打包 run 表（每 run：int32 text_len(L) +
 * text_len 字节 UTF-8 + int64 rgb(L) + int32 weight(L) + int32 kern_permille(L)），
 * 建成一段 attributed string 整行画——行内 CJK 顿号全宽、run 间自然推进。 */
int moonui_canvas_draw_text_runs(moonui_ptr canvas, const char *runs_blob,
                                 int blob_len, int x, int y, int font_permille);
/* 位图绘制：bytes 是平台认得的图像编码（沿 T86⑤ 的解码约定）。
 *
 * **方向是平台相关的（历史行为，别拿它当口径）**：mac 半走
 * `NSImage drawInRect` 的 `respectFlipped:NO`，图在画布位图里上下颠倒
 * （画布第 r 行 = 图第 h-1-r 行，`T410` 记的就是这条）；Windows 的 GDI+
 * 与 Linux 的 cairo 侧本来就是正立的。要"图的行序 = 画布行序"一律用下面的
 * `moonui_canvas_draw_image_upright`，改这里会让 `T410`/`T129`/`T190`
 * 三条既有判据同时红（2026-11-30 试过）。 */
int moonui_canvas_draw_image(moonui_ptr canvas, const char *bytes, int len,
                             int x, int y, int w, int h);
/* 位图绘制（**正立**，T430）：参数与解码约定同 `draw_image`，唯一差别是
 * 方向——画布 y=0 对应该图的**第一行**（视觉顶部），画布第 r 行就是图第 r 行。
 * 这是三端统一的契约（mac 走 `respectFlipped:YES`；Windows / Linux 与各自
 * 的 `draw_image` 同体，因为它们本来就是正立的）。
 *
 * 为什么要单开一条而不是把 `draw_image` 改成正立：既有调用方（DrawList 的
 * 贴图、快照、`T410` 判据）全部按"mac 侧上下颠倒"写死，改语义等于一次跨
 * 后端的静默行为变更。凡是把图当**像素底**用的活（裁剪、烧标注、马赛克）
 * 都用这一条。返回码同 `draw_image`。 */
int moonui_canvas_draw_image_upright(moonui_ptr canvas, const char *bytes,
                                     int len, int x, int y, int w, int h);
/* 把画布位图的子矩形编成 PNG（T430）：(x,y,w,h) 是画布**物理像素**、左上
 * 原点、y 向下，越界部分按与位图的交集截取（交集为空返回空 bytes）。
 *
 * 行序契约：输出 PNG 的第 r 行 = 画布位图的第 r 行。配合
 * `draw_image_upright` 能无损往返（判据里用自造的 PNG 真跑过）。
 *
 * 空 bytes = 失败（没开帧 / 平台编码器不可用）。返回的 bytes 归 MoonBit
 * GC 管；C 侧临时缓冲自行释放。 */
moonbit_bytes_t moonui_canvas_export_png(moonui_ptr canvas, int x, int y,
                                         int w, int h);
/* 读一个像素（测试断言用）：rgba 位图里的 (x,y)，返回 0xRRGGBB；
 * 越界/半透明像素按预乘展开，alpha=0 返回 -1。 */
int64_t moonui_canvas_read_pixel(moonui_ptr canvas, int x, int y);
/* 批量读一块像素并**按块平均**（`T433` 马赛克）：(x, y, w, h) 是画布物理像素、
 * 左上原点、y 向下；`block` 是块的边长（物理像素，<=1 当 1 = 逐像素原样拷）。
 *
 * 输出：`ceil(cw/block) × ceil(ch/block)` 个 RGBA 像素，tight 打包（每像素 4
 * 字节、行优先、不含行尾填充），其中 `cw × ch` 是与位图的**交集**（越界按
 * `export_png` 同口径截取；交集为空返回空 bytes）。第 `by` 行第 `bx` 列那个
 * 输出像素 = 源块 `[x0+bx·block, x0+(bx+1)·block) × [y0+by·block, …)` 与交集
 * 的均值；**边缘块按实际覆盖的像素数平均**（不把界外当黑）。
 *
 * 颜色口径与 `read_pixel` 一致（非预乘：半透明像素先按 a 归一，再参与平均）；
 * 输出 alpha 是块内平均 a；整块全透明（a=0）时输出 0,0,0,0。平均在非预乘域
 * 做是因为调用方要的是"这块看起来什么颜色"——预乘域平均会让半透明区域偏暗。
 *
 * 为什么单开一条而不是让调用方循环 `read_pixel`：马赛克一块 800×600 的物理
 * 区域就是 48 万次 FFI 往返，预览每帧都做，卡到没法用。这条一次拷完，块的
 * 归并也留在 C 里（顺便省掉 MoonBit 侧每像素的边界判断）。
 *
 * 何时能调：与 `export_png` 同一条窗口——**一帧 `end_frame` 之后**。帧中读到的
 * 是还没落盘的绘制（Metal 后端更狠：GPU 上的像素还没回读，会读到上一帧）。
 * 空 bytes = 失败（没开帧 / 平台不可用 / 尺寸非法）。
 * 返回的 bytes 归 MoonBit GC 管；C 侧临时缓冲自行释放。 */
moonbit_bytes_t moonui_canvas_read_region(moonui_ptr canvas, int x, int y,
                                          int w, int h, int block);
/* 上屏（§52.5 分期②）：把画布挂到一只原生窗口上（window 是
 * moonui_native_window_new 返回的句柄；挂上时把 contentView 转成
 * layer-backed），present 把当前帧位图翻成 CGImage 贴进该 layer。
 * 一帧一贴：present 不清画布，重画靠再一轮 begin_frame。 */
int moonui_canvas_attach_window(moonui_ptr canvas, moonui_ptr window);
int moonui_canvas_present(moonui_ptr canvas);
/* 把当前帧位图贴到**指定视图**的 layer 上（`T101` 的自定义绘制面）：那块面
 * 的位图只属于它自己那只 view，不铺整窗。view 是控件句柄（与 widget_* 的
 * 句柄同一个指针）。返回码同 present：0 成功、-1 没画布/没视图/没帧。 */
int moonui_canvas_present_view(moonui_ptr canvas, moonui_ptr view);

/* ---- 画布输入法代理（`T375`）----
 * 自绘控件没有原生文本视图，macOS 的输入法只在 first responder 实现
 * `NSTextInputClient` 时才组合。这一组在窗口 contentView 上挂一只**隐形**
 * `NSTextView`（alpha 0、不画背景、hitTest 返回 nil 不抢鼠标），由自绘后端在
 * 可编辑记账取焦时立为 first responder；组合、候选窗定位、字符插入都由 AppKit
 * 现成实现负责，MoonBit 侧只镜像文本与光标、按圈差分推相位。
 *
 * 口径：
 *   - window 是 moonui_native_window_new 返回的窗口句柄；
 *   - x/y/w/h 是**窗口客户区物理像素、左上原点、y 向下**（与 canvas_* 同一套），
 *     begin/move 把它换算成 contentView 的点并摆代理框——框的位置决定输入法
 *     候选窗跟着哪儿出现；
 *   - font_px 是物理像素字号，用来让代理的排版与画布文字大致同尺（候选窗的
 *     垂直位置靠它对齐）；
 *   - begin 幂等：重复调用只挪框、重设字体并确保代理是 first responder；
 *   - end 只 resign（组合就地取消、文本留在代理里等下一次 begin 重写），代理
 *     本身保留到窗口销毁，不做逐次创建；
 *   - text/caret/marked 是同步读回：caret 与 markedRange 都是 UTF-16 下标，
 *     与 MoonBit String 的下标口径一致。
 * 返回码：0 成功；-1 窗口无效；-3 没有代理（未 begin 过）；-4 抢焦点失败。 */
int moonui_canvas_ime_begin(moonui_ptr window, int x, int y, int w, int h,
                            int font_px);
int moonui_canvas_ime_move(moonui_ptr window, int x, int y, int w, int h);
void moonui_canvas_ime_end(moonui_ptr window);
int moonui_canvas_ime_set_state(moonui_ptr window, const char *utf8, int len,
                                int caret);
moonbit_bytes_t moonui_canvas_ime_text(moonui_ptr window);
int moonui_canvas_ime_caret(moonui_ptr window);
/* 把本层的选区账推回代理（caret 活动端、sel 锚点，UTF-16 下标）：代理只镜像
 * 文本与插入点、不管理选区，拖选/点击定位/Shift 扩选后直接打字会插在旧位置，
 * 这里把 (caret, sel) 设回代理的 selectedRange。返回码同上面那组。 */
int moonui_canvas_ime_set_selection(moonui_ptr window, int caret, int sel);
moonbit_bytes_t moonui_canvas_ime_marked(moonui_ptr window);
/* 判据替投：走真实的 NSTextView 路径调 setMarkedText / insertText，让自动判据
 * 不必驱动真输入法。返回码同上面那组。 */
int moonui_canvas_ime_compose_in_window(moonui_ptr window, const char *utf8,
                                        int len);
int moonui_canvas_ime_commit_in_window(moonui_ptr window, const char *utf8,
                                       int len);

/* 文案读写。四种老控件在 Win32 里都是窗口文本（libui 自己的 getter 也只是
 * SendMessage(WM_GETTEXT)），所以这里统一走 Win32：一套代码覆盖四种控件，
 * 也不用替 libui 的 uiFreeText 记账。MultilineEntry / DatePicker 也走这对
 * 入口，按 kind 记号各译各的（multiline 在 mac 是 NSTextView 不是
 * NSTextField，datepicker 的值是 struct tm），MoonBit 侧只有 text 一条通道。
 *
 * 输入法组合进行中调用时**不许打断组合**（`T90⑤`）：原生那侧的整段换文本会把
 * 标记区间一并清掉（输入法脚下被抽走文本），mac 的做法是先取标记串、写正文、
 * 再原样标回文末；因此回读到的文本是"新正文 + 组合串"，与组合中读文本的既有
 * 语义一致。Windows 侧这一手尚未做（组合链未真跑，见 `T90①`）。 */
void moonui_native_widget_set_text(moonui_ptr c, const char *text, int text_len);
moonbit_bytes_t moonui_native_widget_text(moonui_ptr c);

/* 占位提示（TextInput / PasswordInput）：字段空且没在输入时画的灰字。text_len
 * 为 0 即清掉。与 set_text 分开一条：占位不是字段内容，不能混进文本通道
 * （widget_text 读到提示字就串了）。mac 落 NSTextField 的 placeholderString
 * （NSSecureTextField 同样接得住）；Windows 自存串、在 EDIT 子类过程里随正文
 * 一起画（`T317`）——早先落 EM_SETCUEBANNER，系统那条 cue 在聚焦 / 重画的某些
 * 时机整条不画（点进搜索框后占位消失），那是这个框唯一的提示来源，不能交给
 * 别人的重画时机。 */
void moonui_native_widget_set_placeholder(moonui_ptr c, const char *text, int text_len);

/* 勾选态。只有 Checkbox 有意义，Core 侧已经按 kind 拦住别的控件。 */
void moonui_native_widget_set_checked(moonui_ptr c, int checked);
int moonui_native_widget_checked(moonui_ptr c);

/* 可见/可用：直接 ShowWindow / EnableWindow。不走 uiControlShow 那条，
 * 因为 libui 那两个入口是按"控件在自己的容器树里"设计的，而 §14 的控件
 * 是 MoonUI 自己挂的，libui 的 visible/enabled 记账在这里是多余的第二套状态。 */
void moonui_native_widget_set_visible(moonui_ptr c, int visible);
int moonui_native_widget_visible(moonui_ptr c);
void moonui_native_widget_set_enabled(moonui_ptr c, int enabled);
int moonui_native_widget_enabled(moonui_ptr c);

/* 控件不透明度（T84 动画通道，§32 豁免破的正是这一条）。opacity 是千分比
 * 0..1000——这一层只有整数，Core 的 0..1.0 Double 在 MoonBit 侧乘 1000 换算。
 * 这是动画逐帧推进的值（激活期每帧一条、退场帧推精确落点），所以单独一条
 * ABI，不塞进"整张样式重排才推一次"的通道；样式那份照走 §32 豁免不动
 * （颜色/圆角第一版仍不读）。
 * 平台分法见两份实现：mac 半落到 NSView alphaValue（便宜）；Windows 半是
 * 分层透明（WS_EX_LAYERED + SetLayeredWindowAttributes(LWA_ALPHA)）——
 * **T89① 真跑实测（2026-10-22，Win11 22631 RDP 会话）改写了有效面**：
 * WS_EX_LAYERED 在子窗口上被系统整体拒绝（创建报 ERROR_INVALID_PARAMETER、
 * 运行时置位被静默剥掉），顶层窗口完全正常。所以这条 ABI 在 Windows 上的
 * 产品语义是"顶层生效"：对 window_new 的 HWND 调，alpha 真生效；对控件
 * （子窗口）调等于 no-op，控件级记为平台限制，等 §44 自绘/渲染器成熟后
 * 用"画布乘 alpha"覆盖（owner 2026-10-22 裁决）。
 * 1000 = 全显，那侧撤掉分层位恢复原生绘制。出界的值两侧都夹进 0..1000。
 * 没有读回口：透明度的唯一事实来源是 Core 的 shown 账（动画泵推进），
 * 回读只是把同一份数据搬两次——与样式同一条理由。 */
void moonui_native_widget_set_opacity(moonui_ptr c, int opacity);

/* ---- 无障碍语义下发（§32 / T41）----
 * Core 在每次重排里随样式把语义一并推下来。role 是 packages/moonui
 * access AccessRole 的声明序号：0=Text 1=Button 2=CheckBox 3=TextBox
 * 4=Group 5=List 6=ListItem 7=Window。state 打包：bit0=visible、
 * bit1=enabled、bits2-3=checked（0=无此态、1=未勾、2=已勾）。
 * Windows 那侧收到后只注记 role/label/description，state 刻意不覆盖——
 * MSAA 标准代理对真实 HWND 本来就动态算这三个位，注记成快照反而在
 * show 之前定格 INVISIBLE、点勾选框后不跟随（T58 真跑定的案）。 */
int moonui_native_set_widget_accessibility(moonui_ptr c, int role,
                                    const char *label, int label_len,
                                    const char *desc, int desc_len,
                                    int state);

/* 固有尺寸，打包 (width, height)，物理像素。
 * 取的是 libui 自己的最小尺寸（label 用文本 extent、button 用
 * BCM_GETIDEALSIZE 否则回落 DLU 换算），不是这里重新量一遍——自己量迟早
 * 和原生控件的真实外观分叉（§18 "字体度量属于原生层"）。 */
int64_t moonui_native_widget_minimum_size(moonui_ptr c);
/* 控件所属窗口的 DPI；还没挂进窗口时退回进程 DPI。 */
int moonui_native_widget_dpi(moonui_ptr c);
/* 相对父窗口客户区的左上角，打包 (x, y)，物理像素。 */
int64_t moonui_native_widget_origin(moonui_ptr c);
/* 控件外框尺寸，打包 (width, height)，物理像素。 */
int64_t moonui_native_widget_size(moonui_ptr c);

/* 注册点击回调（只有 Button 会真的收到 BN_CLICKED）。成功返回 0，槽满 -1。
 * C 侧会 incref closure，所以 MoonBit 不必再替它看守生命周期。 */
int moonui_native_widget_on_clicked(moonui_ptr c, moonui_closure_fn fn, void *closure);
/* 自定义绘制面的点击（`T101`）：与上面几条同形（槽位满了返回 -1），但事件源
 * 不是 target/action——那块面是空 NSView，没有 action 可接。mac 在它的
 * `mouseUp:` 里判定"按下并原地抬起"，与 Button 的 momentaryPushIn 同一条；
 * 拖出去松手不算（`T111` 起 Windows 在自绘面子窗口的 WM_LBUTTONUP 里做
 * 同一条判定）。 */
int moonui_native_custom_on_clicked(moonui_ptr c, moonui_closure_fn fn, void *closure);

/* 自绘面的焦点 opt-in（`T102` 第十一刀）：`on` 非零时那块面进入键盘焦点体系
 * （mac 的 `acceptsFirstResponder` 回答 YES，`mouseDown:` 顺手
 * `makeFirstResponder:`；于是 Tab 链停得住、点击后 KeyDown 派给面而不是窗口）。
 * 默认关：自绘面还没有键盘语义时恒 YES 会把所有面塞进 Tab 链、并从文本框手里
 * 抢走焦点（`T101` 的同一句注）。
 *
 * 返回 0 = 已设置（句柄不是自绘面时也是 0：按 Core 的契约，这条对别的控件是
 * 空操作），-1 = 句柄为空。`T111` 起 Windows 同形（focusable 标志 +
 * WS_TABSTOP，按下的那一刻 SetFocus 自己）。 */
int moonui_native_custom_set_focusable(moonui_ptr c, int on);

/* 自绘面的鼠标穿透（`T467` ③）：`on` 非零时那只指针事件的命中要跳过这块面，
 * 落到它下面那一层。
 *
 * 三端各自的原生口径：
 *   - mac：`MoonuiCustomView` 的 `-hitTest:` 恒 nil（与 `MoonuiImeProxy` 同招）
 *     ——AppKit 的命中直接穿过它，鼠标按下归下面的视图；
 *   - Windows：`moonui_native_mouse_owner_of_msg` 沿父链反查 owner 时跳过这只
 *     HWND（WH_GETMESSAGE 钩子是线程级的，自绘面子窗口没有 WM_NCHITTEST 可
 *     借，只能在这一层筛）；
 *   - GTK：`gtk_widget_set_can_target(FALSE)`，且 `moonui_owner_at` 的
 *     `gtk_widget_pick` 本来就不会返回不接事件的控件（双保险）。
 *
 * 只对自绘面（`WidgetKind::Custom`）生效；别的控件是空操作。返回 0 = 已设置，
 * -1 = 句柄为空。 */
int moonui_native_custom_set_mouse_transparent(moonui_ptr c, int on);

/* 注册"输入框里的字变了"（只有 TextInput 会真的收到）。签名与 on_clicked 完全
 * 一致，包括"回调不带文字"这一点：文字由 MoonBit 回读 moonui_widget_text，C 侧只
 * 报"出事了"——libui 的 f(uiEntry*, void*) 里那个 sender 因此被 trampoline 丢掉。
 * 程序化 set_text 不该回声成一条 Input：Win32 那份 libui 自己用 inhibitChanged 挡
 * 住了（windows/entry.cpp:68,75），darwin 那份靠 setStringValue: 不发
 * controlTextDidChange: ——mac 那半两边都由测试钉住（macos_test 的"真打字进 Input"
 * 把脚手架换成 setStringValue: 就红）。 */
int moonui_native_widget_on_text_changed(moonui_ptr c, moonui_closure_fn fn,
                                  void *closure);

/* 注册"勾选框被点了"（只有 Checkbox 会真的收到；报的是"被点了一下"，勾选态由
 * MoonBit 读 moonui_widget_checked，和文字那条同一个理由）。 */
int moonui_native_widget_on_toggled(moonui_ptr c, moonui_closure_fn fn,
                             void *closure);

/* ---- 扩展控件（§13 的 0.2 批）----
 *
 * 九种新叶子分两类。PasswordInput / Separator 与老四种同形（构造参数只有文案，
 * 文本/可见/可用/摆放走上面那套通用入口），kind 编码 4/5 进 moonui_widget_new。
 * 其余七种（Slider 6 / Spinbox 7 / Progress 8 / ComboBox 9 / MultilineEntry 10 /
 * RadioButtons 11 / DatePicker 12）构造入口分开：Slider / Spinbox 的范围是
 * 构造参数（libui 的 uiNewSlider/uiNewSpinbox 没有事后设范围的入口，Spinbox
 * 连改都没有），其余虽然无参，但 C 侧要顺手把 kind 记到原生对象上（mac 用关联
 * 对象、Windows 用 SetPropW，与 owner 反查同一套手法），下面的通用属性入口
 * 靠这份记号分派到具体的 libui 类型——libui 没有按 uiControl 统一的
 * set_value / append，两份 C 只能把 (kind, ptr) → 具体类型这步自己写。
 *
 * kind 记号是**一次写下、之后只读**的，不会和 MoonBit 侧分叉：Core 在创建
 * 时决定种类，属性调用的合法性由 Core 按 WidgetKind 拦在前头（widget.mbt 的
 * check_value_kind / check_selected_kind），C 侧的 dispatch 只是实现手段。
 * 记号不存在（老控件、或指针不是我们的控件）时通用属性入口一律按"无此属性"
 * 处理：数值读写报 0 / 不动，条目读写不动——不猜。 */

/* 构造：Slider / Spinbox 带范围；其余无参。都返回 0 表示分配失败。 */
moonui_ptr moonui_native_slider_new(int min, int max);
moonui_ptr moonui_native_spinbox_new(int min, int max);
moonui_ptr moonui_native_progress_new(void);
moonui_ptr moonui_native_combobox_new(void);
moonui_ptr moonui_native_radio_new(void);
moonui_ptr moonui_native_multiline_new(void);
moonui_ptr moonui_native_datepicker_new(void);

/* 只有 Slider 有意义（libui 没有 uiSpinboxSetRange）。 */
void moonui_native_slider_set_range(moonui_ptr c, int min, int max);

/* 通用属性，按 kind 记号分派：
 *   set_value / value —— Slider、Spinbox、Progress（0..100，-1 = 不定进度）；
 *   append_option —— ComboBox、RadioButtons，追加到列表末尾；
 *   set_selected / selected —— 同上，选中下标（-1 = 没选中，libui 的哨兵）。 */
void moonui_native_widget_set_value(moonui_ptr c, int v);
int moonui_native_widget_value(moonui_ptr c);
void moonui_native_widget_append_option(moonui_ptr c, const char *text, int text_len);
void moonui_native_widget_set_selected(moonui_ptr c, int index);
int moonui_native_widget_selected(moonui_ptr c);
/* 内缩（Padding 控件的内衬，物理像素四个方向：top、end、bottom、start——
 * 端到端按 Apple 语言的字段序）。 */
void moonui_native_widget_set_insets(moonui_ptr c, int top, int end,
                              int bottom, int start);

/* 摘掉 / 装回原生控件自己那圈边框（`T353`）。
 *
 * 为什么需要这条：自绘外壳 + 内嵌原生输入的组合（`UiTextInput`）要的是"只剩
 * 外壳那一圈"。原生编辑框自带凹陷边——Win32 是创建时的 `WS_EX_CLIENTEDGE`、
 * macOS 是 NSTextField 的 bezel——不关掉就是**两层边框**叠在一起，而这两样
 * 都不归 Style 管（§32），Core 侧没有任何别的通道能表达"我不要你的边"。
 *
 * 只对单行编辑类控件（kind 2 TextInput / 4 PasswordInput）有意义，其余 kind
 * 静默忽略并返回 0（多行、下拉、日期各自有自己的外观账，不在本条里）。
 * `frameless != 0` = 去掉，0 = 装回。返回值：1 = 状态变了，0 = 无操作，
 * -1 = 句柄无效。 */
int moonui_native_widget_set_frameless(moonui_ptr c, int frameless);

/* 多行文本与日期文本都在下面那对通用文案入口里按 kind 分派：multiline 在 mac
 * 上是 NSScrollView 包 NSTextView（不是 NSTextField），datepicker 的值根本
 * 不是文本（是 struct tm），所以 moonui_widget_set_text / _text 按记号各译
 * 各的，MoonBit 侧仍然只有 text 一条通道。 */

/* 日期时间：值为 "YYYY-MM-DD HH:MM:SS" 文本，由 C 侧与各自平台的 struct tm
 * 互转（libui 的 uiDateTimePickerTime/SetTime）。set 返回 0 = 解析成功；
 * -1 = 格式不对；-2 = 句柄不指日期控件。 */
int moonui_native_datepicker_set_text(moonui_ptr c, const char *text, int text_len);
moonbit_bytes_t moonui_native_datepicker_text(moonui_ptr c);

/* 回调，与 on_clicked 同一套槽位机制；通知一律不带内容，值由 MoonBit 回读
 * （§48-16）。返回 0 = 装上，-1 = 槽满。 */
int moonui_native_slider_on_changed(moonui_ptr c, moonui_closure_fn fn, void *closure);
int moonui_native_spinbox_on_changed(moonui_ptr c, moonui_closure_fn fn, void *closure);
int moonui_native_combobox_on_selected(moonui_ptr c, moonui_closure_fn fn,
                                void *closure);
int moonui_native_radio_on_selected(moonui_ptr c, moonui_closure_fn fn,
                             void *closure);
int moonui_native_multiline_on_changed(moonui_ptr c, moonui_closure_fn fn,
                                void *closure);
int moonui_native_datepicker_on_changed(moonui_ptr c, moonui_closure_fn fn,
                                 void *closure);

/* ---- 控件摆放（§14）----
 * attach 只负责"挂进窗口"：把 HWND 搬到目标窗口，分配控件 ID，插到 z-order
 * 末尾（z-order 就是 Tab 顺序，所以插入顺序 = 焦点顺序）。矩形由
 * moonui_control_set_bounds 单独给——Core 的调用顺序就是先 attach 再布局。 */
void moonui_native_control_attach(moonui_ptr window, moonui_ptr child);
/* T74：挂进容器控件。目前唯一的容器是滚动视口的文档区——child 的坐标在
 * Core 侧已平移成文档区坐标（原点 = 视口左上角），C 侧只管挂接，不再动。 */
void moonui_native_container_attach(moonui_ptr container, moonui_ptr child);
/* T74：滚动视口的滚动行程。axis 0=Vertical 1=Horizontal（与布局的 Axis
 * 编码一致），宽高是物理像素。视口自己的矩形走 moonui_control_set_bounds。 */
void moonui_native_scroll_set_content(moonui_ptr scroll, int axis, int width,
                               int height);
/* T258：读回滚动视口纵向滚动条是否开启（1=开 / 0=关）。内容装得下视口时
 * moonui_native_scroll_set_content 会把它关掉（不预留滚动条轨道），这条让
 * 原生判据能直接读到那一次写入，作为回归闸。 */
int32_t moonui_native_scroll_has_vertical_scroller(moonui_ptr scroll);
/* T413：常驻滚动条轨道宽（物理像素），axis 同 scroll_set_content。0 = 不预留
 * （overlay 行为）；> 0 = 后端切到"占位式"滚动条、视口文档区跟着收窄——
 * 网页版那条始终在的滚动条就是这么来的。 */
void moonui_native_scroll_set_gutter(moonui_ptr scroll, int axis, int width);
/* x/y 是窗口客户区坐标，单位物理像素。z-order 不动：否则每次 resize 都会
 * 把控件重新排一遍，Tab 顺序跟着布局抖动。 */
void moonui_native_control_set_bounds(moonui_ptr child, int x, int y, int width,
                               int height);
/* 摘下来：挂到一个自建的隐藏窗口上，控件因此不再显示，消息也进不了任何
 * libui 窗口的方法（WM_COMMAND 是发给父窗口的）。ID 清零，重新 attach 时
 * 会重新分配并插到 z-order 末尾。 */
void moonui_native_control_detach(moonui_ptr child);
/* 提到父窗口子窗口列表的最上层（§14 的 Stack：数组靠后的画在上层）。
 * SetWindowPos 会连带重排 Tab 链——原生层只有一份顺序，层叠和焦点是同一个东西，
 * 所以"既要视觉顺序又要声明顺序"在这里做不到，只能由 Core 选一头（见 raise_widget）。 */
void moonui_native_control_raise(moonui_ptr child);
/* 控件在父窗口子窗口列表里的位置，0 = 最上层（和 EnumChildWindows 的返回顺序
 * 同向）。不在任何父窗口的子列表里时返回 -1。测试断言层叠用。 */
int moonui_native_control_z_index(moonui_ptr child);

/* ---- 剪贴板（§23 / §48-19）----
 * libui-ng 不管剪贴板：ui.h 里一个剪贴板入口都没有，所以这两条是两份 C 各自直接
 * 打平台的——Win32 用 OpenClipboard/EmptyClipboard/SetClipboardData(CF_UNICODETEXT)，
 * Cocoa 用 NSPasteboard 的 generalPasteboard。两条都不带句柄参数（剪贴板是进程级
 * 的，不属于任何窗口），因此不进句柄表：读写剪贴板一个原生对象都不建。
 *
 * 读：只认文本。剪贴板空着、或里面是图片之类的非文本内容 → 空 bytes，MoonBit 侧
 * 变成 None。读路径故意没有错误码：Win32 上"打不开剪贴板"意味着别的进程正开着它，
 * 那是暂时的，对调用方和"现在没有文本"是同一个回答；要把这两种分开就得给 §23 的
 * get_text 加一条纯失败的通道，而它没有这个形态。写路径必须分成败——复制没成功
 * 却报"已复制"是用户最难发现的那类错（§33）。
 * 写：0 = 成功；-1 = 拿不到剪贴板（Win32 OpenClipboard 失败 / mac clearContents
 * 返回 NO，通常是另一个进程正开着它）；-2 = 拿住了但没写进去（GlobalAlloc、
 * SetClipboardData 失败 / mac setString:forType: 返回 NO）。 */
moonbit_bytes_t moonui_native_clipboard_text(void);
int moonui_native_clipboard_set_text(const char *text, int text_len);

/* 图片写剪贴板（`T432` 的"复制图片"）：把一段 PNG 字节放进系统剪贴板。
 *
 * 为什么传 PNG 而不是平台各自的原生位图：样本只有一个现成的编码器（截图工具
 * 落盘的就是 PNG），让每端自己解一次 PNG 会引入三份解码器与三处"解错了也看不
 * 出来"的风险。mac 直接给 `NSPasteboardTypePNG`（系统按需转 TIFF）；Windows
 * 剪贴板没有"PNG"这个公认格式（Office 认 `PNG` 私有注册名，但其它多数应用只认
 * `CF_DIB`/`CF_BITMAP`），所以那边要解一次 PNG 再转 DIB；Wayland 的 GTK 有
 * `gdk_clipboard_set_value` + `GDK_TYPE_PAINTABLE`（纹理），走 `GdkTexture`。
 *
 * 返回码与文本写同一条：0 成功 / -1 拿不到剪贴板 / -2 拿住了但没写进去 /
 * -3 本平台未实现（Linux X11 明确不做）。**空 bytes 一律 -2**：把"没图"报成
 * 成功，用户粘出来是空的，比报错更难查。 */
int moonui_native_clipboard_set_png(const char *png, int png_len);

/* ---- 对话框（§24 / §48-18）----
 * libui 只帮上一半：`uiMsgBox`（`ui.h:2020`）返回 void——它内部明明拿到了用户的
 * 选择（mac 侧 NSAlert 的 result、Windows 侧 MessageBox 的返回值），但没有对外送，
 * 而 §24 的 `confirm` 要的正是这个选择。所以两份 C 都不走 uiMsgBox，各自直接打
 * 平台的原生入口：Cocoa 用 `NSAlert`，Win32 用 `MessageBoxW`。`message` 跟着用
 * 同一套（少一个按钮），不另开第二条原生路径——一个能力两份实现没有好处，而
 * uiMsgBox 连"用户是不是按了确定"都答不了。
 *
 * 都不带窗口句柄：§24 的门面是全局形态（`app.confirm(...)`），Core 没有"这个
 * 对话框属于哪个窗口"的概念；不传句柄也就不进句柄表，和剪贴板同一个理由——
 * 弹一个对话框一个 MoonUI 句柄都不建。两份实现都自己按 modal 跑（mac 是
 * NSAlert 的 runModal，Windows 是 MessageBoxW 的任务模态循环），都不挂到某个
 * 父窗口上，所以 Core 只应在事件循环内调用它们（`dialog.mbt` 的契约）。
 *
 * 按钮的文字是后端的决定，不是 Core 的：契约只区分"确定"和"是/否"这两种形态，
 * 没给标题留参数。Windows 上这两个形态由 MB_OK / MB_YESNO 交给系统本地化；
 * mac 的 AppKit 没有公开"本地化的 是/否 按钮对"，所以标题写死在 Cocoa 那份里。
 * 返回码两边同一套：`message` 的 0 = 用户按了确定；`confirm` 的 1 = 选了"是"、
 * 0 = 选了"否"或把面板关掉（关掉就是没同意，§24 的"取消返回 false"）；
 * -1 = 文案没能交给系统（mac：UTF-8 解不开；Windows：WideCharToMultiByte 失败），
 * -2 = 对话框没弹出来。这两个负数都是真失败，MoonBit 侧变成 `OperationFailed`，
 * 不许和"用户答了否"混在一起（dialog.mbt：取消和失败是两条不同的路）。 */
int moonui_native_dialog_message(const char *title, int title_len, const char *text,
                          int text_len);
int moonui_native_dialog_confirm(const char *title, int title_len, const char *text,
                          int text_len);

/* ---- 文件对话框（§24 / §48-18）----
 * libui 在这件事上只帮一半：`uiOpenFile` / `uiSaveFile`（`ui.h:1975` / `ui.h:2004`）
 * 会开面板，但路径落在 libui 自己进程全局的字符串里，"用户取消"和"没弹出来"都是
 * 同一个 NULL——§24 的契约要的正是"取消和失败是两条路"（dialog.mbt），而选文件夹
 * 连入口都没有。所以两份 C 都不走 libui，各自直接打平台的原生入口：Cocoa 用
 * `NSOpenPanel` / `NSSavePanel`（NSOpenPanel 是 NSSavePanel 的子类，canChooseFiles
 * / canChooseDirectories 切三种形态），Win32 用 `IFileDialog`（CLSID_FileOpenDialog
 * / CLSID_FileSaveDialog，FOS_PICKFOLDERS 切文件夹形态）。
 *
 * 都不带窗口句柄（§24 的门面是全局形态，`app.open_file(...)`），不进句柄表，和
 * 剪贴板 / 对话框同一个理由：弹一次面板一个 MoonUI 句柄都不建。两份实现都自己
 * 按 modal 跑（mac 是 runModal，Windows 是 IFileDialog::Show 自己的模态循环），
 * 所以和对话框一样只能从 handler 里调。
 *
 * 返回码两边同一套：1 = 用户选了东西（路径用 moonui_file_dialog_path 取走）；
 * 0 = 用户取消；-1 = 标题或默认名不是合法 UTF-8；-2 = 面板没能弹出来（AppKit /
 * COM 失败）。取消是 0 而不是空路径："选了个空路径"不是用户做得出来的事，真拿到
 * 空就说明面板状态不对，那属于 -2。取消和失败分开，理由同对话框那段。
 *
 * 路径和返回码拆成两条调用，是因为 MoonBit 的 native FFI 每个函数只有单个返回值
 * （顶部 ABI 约定）。getter 是"取走"语义：每打开一次面板先把上次的结果清掉，
 * 取走之后内部也清空——结果只在 open/save/select_folder 返回 1 之后有意义，
 * 取消或失败之后取到的是空 bytes。default_name 只有 save_file 用：面板打开时
 * 文件名栏里预填的字，open / select_folder 没有这个形态。 */
int moonui_native_open_file(const char *title, int title_len);
int moonui_native_save_file(const char *title, int title_len, const char *default_name,
                     int default_name_len);
int moonui_native_select_folder(const char *title, int title_len);
moonbit_bytes_t moonui_native_file_dialog_path(void);

/* ---- 菜单栏（§25 / §48-20）----
 * libui 的菜单 API 在两个平台都撑不住 §25 的契约，所以整棵原生菜单是两份 C 自己
 * 搭的，libui 只留下"主菜单归谁"这一层：
 *   - darwin：`uiNewWindow` 会调 `uiprivFinalizeMenus()`（`darwin/window.m:438`），
 *     此后 `uiNewMenu` 和加条目一律 `uiprivUserBug`，也就是当场终止进程
 *     （`darwin/menu.m:339` / `:268`）——而 §25 的 `app.set_menubar` 是运行时随时
 *     可以再调一次的。`uiMenuItemSetChecked` 更干脆，入参看都不看、只翻当前态
 *     （`darwin/menu.m:252`）。
 *   - windows：窗口过程把不认识的 `WM_COMMAND` 交给 `runMenuEvent`，那里对未知 id
 *     `uiprivImplBug`（`windows/menu.cpp:296`）= `DebugBreak()`。我们的 id 是 Core 的
 *     编号，libui 的账本里没有，于是"另装一份自己的菜单"会把进程点死。
 * 两边都改打原生入口：Cocoa 往 `[NSApp mainMenu]` 追加 NSMenu——索引 0 是 `uiInit`
 * 自己建的应用菜单（`darwin/main.m:128`），我们只往后加，并且加了几顶自己记一份名单，
 * 拆旧、查 id、出快照都按名单在**主菜单里**认，不数"索引 1 往后"（那靠的是别人的顺序）；
 * Win32 给每个活窗口 `CreateMenu` 一份自己的 HMENU 再 `SetMenu`，和 libui 自己"逐窗口
 * 一份"的做法同形（`windows/window.cpp:554`），所以装菜单要兼顾两头：给当下所有活窗口
 * 各装一棵，并且记住这棵树，让之后新建的窗口也拿到它。
 *
 * Win32 那一头多一个必须算对的东西：菜单位占的是窗口的客户区，`SetMenu` 之后客户区矮掉
 * 一行，而 Core 记的是"客户区 = 我要的那个尺寸"。两种装序分开处理（`adapter.c` 的
 * `moonui_window_new` 与 `moonui_menu_apply`）：
 *   - 建窗口时就已经有一棵树 → `uiNewWindow` 最后一个参数给 1，让 libui 自己把那一行算进
 *     外框。它每次换算都现量当下挂着的那棵（`windows/winutil.cpp:80-106`：
 *     `AdjustWindowRectEx` 再补一次 `WM_NCCALCSIZE`），所以这一头什么都不用再补。
 *   - 事后才装（§25 的运行时路径）→ libui 当时按"没有菜单位"算的外框，事后并不知道。
 *     装完把外框补回来：补多少不抄 `SM_CYMENU`（不同 DPI、不同菜单字体下它不等于实际行
 *     高），而是摘掉量一次客户区、挂上再量一次，差值才是那一行真正占掉多少。补的那一步
 *     走 libui 自己的 `uiWindowSetContentSize`，它把 `changingSize` 立起来
 *     （`windows/window.cpp:368-375`），于是这次换算不会冒出一条 Core 没要求的尺寸变化。
 * 之后每次 `moonui_window_set_content_size` 都得再上这一行（只有事后才装的那些窗口上非
 * 0），拆掉菜单时跟着归零，否则 Core 读到的窗口高度、以及按这个高度摆下去的控件矩形会
 * 整体偏矮。已知的一处不完美：libui 的 `ensureMinimumWindowSize`（`window.cpp:573-586`）
 * 和 `WM_GETMINMAXINFO` 用的还是建窗口时那一位 `w->hasMenubar`，所以事后才装的窗口，
 * 最小尺寸的下限少一行菜单——这条挂在 `T45` 真跑时量。
 *
 *
 * 整棵一次装完，没有增量修改的入口：§25 的契约本来就是"换一份菜单栏"，而要改条目
 * 顺序或嵌套，重建比维护两套记账便宜。重复调用 = 先把旧的拆干净再装新的，这一步不许
 * 省——mac 的主菜单是进程全局的，留着上一棵就在同一处叠了两份。
 *
 * 整棵树打包成一段字节传进来（`tree`/`tree_len` 是任意字节，不必 NUL 结尾），因为
 * MoonBit 侧手上是引用语义的对象树，C 侧要的是"这一棵长什么样"的完整快照，而递归的
 * struct 过不了 native FFI、一次调用过一根 Bytes 可以。布局（整数一律小端 i32；
 * 字符串 = i32 字节数 + UTF-8 内容，不带 NUL）：
 *   tree = u8 version(=1), i32 menu_count, menu_count × menu
 *   menu = i32 label_len, label, i32 node_count, node_count × node
 *   node = u8 kind
 *          0 可点项： i32 label_len, label, i32 id,
 *                     u8 role(0=Normal 1=Check 2=Radio), u8 checked,
 *                     u8 enabled, u8 has_shortcut,
 *                     has_shortcut 非 0 时再接 u8 mods(bit0 ctrl, bit1 alt,
 *                     bit2 shift, bit3 meta), i32 key_len, key
 *          1 分隔线： 没有后续字段
 *          2 子菜单： i32 label_len, label, i32 node_count, node_count × node
 *                     （递归，和 menu 同一套条目）
 * id 是 Core 在整棵菜单栏里分配的唯一编号，原样放进原生对象（mac 的 `NSMenuItem.tag`；
 * Win32 的命令 id，加一个基址避开 libui 自己那些 id），点击回调再把它送回去。
 * checked/enabled 只是安装那一刻的快照，之后的变化走下面那条推。
 *
 * 返回码两边同一套：0 = 整棵装好；-1 = 树不合法（版本号不对、长度越界、kind 未知），
 * 此时旧的菜单一动不动地留着——装了一半的菜单栏比装不上更难查；-2 = 还没
 * `moonui_init`（mac 的主菜单在那之后才存在）。MoonBit 侧把任何负数变成
 * `OperationFailed`。
 *
 * 点击回调只报"哪一项被点了"，报的是原生派发这件事本身发生了：和控件那几个回调
 * 同一个理由，"这一项现在勾着没"由 MoonBit 读 Core 的状态，不让 C 再送一份可能
 * 过期的副本。closure 由 C 侧 incref 看守（全局一份，重装和 `moonui_terminate`
 * 时松开），不占控件回调那张槽位表——菜单栏全局只有一个。
 *
 * 快捷键的显示是两边真正分叉的地方，而各自都是那个平台的正确做法：
 *   - mac：字母/数字/空格/回车/Tab/Esc/退格/删除 映射成 `keyEquivalent`，修饰键
 *     **照字面**映射（ctrl→⌃、alt→⌥、shift→⇧、meta→⌘），不做"mac 上把 Ctrl 当成
 *     Cmd 用"那种替换。理由是显示和派发必须同源：`Shortcut::meta("q")` 在 Core 匹配
 *     的就是 ⌘，这里偷偷换成 ⌃ 的话，菜单上写着 ⌘Q、按下去却什么都不动。功能键和
 *     方向键在 NSMenuItem 上没有可靠的对应形态（`keyEquivalent` 收不下它们），只能
 *     整个不显示——显示不出来的组合不假装有。
 *     `T39` 接 mac 的按键源时这条兑现了：装了 `keyEquivalent` 之后 AppKit 自己就会
 *     派发这组按键，同一组合于是既有 AppKit 的菜单动作、又有 Core 的 KeyDown 匹配。
 *     处理写在下面键盘那一节——被菜单认领的组合两侧都不产 KeyDown/KeyUp。
 *   - Windows：把组合的文本用 \t 拼在标题后面显示（"Quit\tCtrl+q"），不建 accelerator
 *     table——§26 的派发在 Core 的事件循环里，不在 Win32 的加速键表里。
 * 同理，radio 的原生外观也不同：mac 显示勾（AppKit 的圆点只给同一 action 的分组，
 * 而互斥是 Core 算的），Windows 用 MFT_RADIOCHECK 的圆点（它打在 fType 里，不是状态位）。
 * 外观不同、语义相同：两者
 * 表示的都是 Core 推过来的 `checked`。 */
int moonui_native_set_menu_bar(const char *tree, int tree_len, moonui_closure_id_fn fn,
                        void *closure);

/* 把 Core 改掉的勾选态推给当下那棵原生菜单。§25 里 Checkbox/Radio 的状态只存在
 * Core——libui 那侧没有可靠的读回接口，"同组互斥"又是 Core 的规则——所以后端不可能
 * 自己发现该显示什么，只能由 Core 在点击之后逐项推过去
 * （`App::click_menu_item` → `Backend::set_menu_item_checked`）。Radio 因此是整组一起
 * 推，不只是被点的那一项。
 * 0 = 改到了；-1 = 这个 id 不在当前那棵菜单里（没装过，或装的树里没有它）。
 * 禁用项也允许改：置灰的菜单项照样要显示着勾。 */
int moonui_native_menu_item_set_checked(int id, int checked);

/* 应用图标（§26）。name 是不带扩展名的 stem：mac 侧补 .png、Windows 侧补 .ico、
 * Linux 侧补 .png，调用方一份路径三平台通用，路径相对进程 CWD 解析。
 * 0 = 装上了；-1 = 文件读不出来（路径不对或格式不受支持）；-2 = 还没初始化。
 *
 * Linux 半（`T298`）：GTK4 没有"按文件装窗口图标"的 API，应用图标归 `.desktop` 的
 * `Icon=` 与图标主题，所以无条件做那件能无条件做的——`g_set_prgname` 定下 Wayland
 * 的 app-id。不设定 GDK 就发硬编码默认 `"GTK Application"`，而 mutter 按 app-id
 * 去 `.desktop` 的**文件名**里匹配，所以没有这一步，后两件装了也白搭。
 *
 * 另设 `MOONUI_LINUX_ICON` 环境变量才做后两件（要往家目录写文件，故 opt-in）：
 * 把 `<stem>.png` 装进 `$XDG_DATA_HOME/icons/hicolor/scalable/apps/<icon>.png`、
 * 写 `<icon>.desktop` 到 `$XDG_DATA_HOME/applications/`（文件名 = app-id），其中
 * `<icon>` 是 stem 的文件名段去扩展名（`assets/logo/moonui` → `moonui`）；写完
 * 各刷一次 `gtk-update-icon-cache` 与 `update-desktop-database`。opt-in 关着时
 * 收下返 0、不写任何文件。 */
int moonui_native_set_app_icon(const char *name, int name_len);

/* 应用显示名（`T205`）。默认应用菜单的顶名、「退出 <名>」文案与菜单栏渲染名
 * 都跟着它走。未打包的可执行没有 Info.plist，mac 的渲染名退到进程名（exe 文件
 * 名）——应用用这条报一个像样的名字（"Luna Music"），在 `init` 之前或之后调
 * 都行：已装的默认菜单会拆下按新名重装。
 * 0 = 收下了（Windows 没有应用菜单可挂，收下但无处显示）；-1 = 参数不可读。 */
int moonui_native_set_app_name(const char *name, int name_len);

/* 应用图标是否出现在任务栏 / Dock（`T466`）。`on = 0` 表示"这是一只不上托盘、
 * 不进 Dock 的辅助应用"：mac 落 `NSApplicationActivationPolicyAccessory`（Dock
 * 与 ⌘Tab 里不出现，无菜单栏；窗口照常能成为 key、收键盘），Windows 给窗口加
 * `WS_EX_TOOLWINDOW`（任务栏不列，Alt-Tab 也不列），Linux 见下。`on = 1` 是默认
 * 形态（Regular / 普通窗），调用它把已经改掉的形态改回来。
 *
 * **调用时机（mac）**：`init` 之前或之后都行。`init` **之前**调是"启动就不要
 * Dock"的首选路径（`T469` 补修⑧）：那时只记意图，`init` 一步选好进取形态，
 * 不会先亮一次图标再播 tile 退场动画。`init` 之后同样可调，**包括窗口已经
 * 上屏之后**：`T466` 曾按"已 orderFront 的窗切 Accessory 不会补做摘图标"把
 * 它限制在建窗之前；`T469` 用 `/tmp/docktest/dt3` 实测推翻：Regular →
 * Accessory → Regular 三次切换，`activationPolicy` 逐次读回 0/1/0，窗口始终
 * 可 key。返回 0 = 收下（未 init 时只记账），-1 = 参数不可读，-3 = 平台无此概念。
 *
 * **Linux**：这一侧**诚实缺席**，恒返回 -3。GTK4 客户端能做的只有 X11 的
 * `_NET_WM_STATE_SKIP_TASKBAR`，要引 `gdk/x11/gdkx.h` 并做 X11/Wayland 分叉；
 * Wayland 协议本身不提供该提示（由 compositor 决定，客户端无从请求）。与其
 * 在 Wayland 上"收下但什么也没发生"，不如按"本平台形态下不可用"报出来——
 * 调用方拿到 -3 就当"这里不上托盘这条路没有"，不要把它当成功。 */
int moonui_native_set_dock_visible(int on);

/* 测试探针（仅 macOS）：当下 NSApplication 的 activation policy 类别。
 * 0 = Regular（Dock/⌘Tab 有），1 = Accessory（没有），2 = Prohibited，
 * -1 = 还没 init 或读到不认识的值。Windows / Linux 恒 -3（没有这个概念，
 * 诚实缺席不假装）。 */
int moonui_native_app_activation_policy(void);

/* 测试探针：当前进程是否已经装上过图标（0/1）。mock 之外的两份 C adapter 都给。
 * Linux 半自 `T298` 起随 set_app_icon 成功置位（此前恒 0 = 从不装）。
 * 仅 Windows 的那条近亲是下面的 window_icon_installed。 */
int moonui_native_app_icon_present(void);

/* 测试探针（仅 macOS）：最后一次装上的图标里，内容占画布的千分比。
 * 805 = 已经按 macOS 图标网格留白（824/1024），1000 = 满幅；-1 = 还没装过。
 * 为什么要有它：Dock 把图标当整块画布摆，满幅图会比邻居大一圈——这条把
 * "留白生效了"变成可断言的事实，而不是看截图猜。 */
int moonui_native_app_icon_content_permille(void);

/* ---- 键盘与焦点（§10 的 KeyDown/KeyUp、§26 的快捷键、§32 的 focused）----
 *
 * 形状和控件那三条回调不同：**监听整个进程一份**，不是每个控件一份。理由是控件的
 * view / HWND 都是 libui 建的：mac 这边不能给别人的 view 换 -keyDown:，Windows 那边
 * 给每个控件挂一次子类过程既费槽位也没好处（同一时刻只可能有一个控件收键）。按控件
 * 数乘的那笔代价因此不存在，`T39` 挂账时问的"要不要先把槽位表按种类分池"也不用付——
 * 96 格装的还是"每窗口 2 格 + 每控件 1 格 + 全局这一格"。
 *
 * 通知不带内容、内容回读，和 widget_on_text_changed 同一条约定（§48-16）：回调只说
 * "有一颗键出事了"，MoonBit 当场读下面四条快照。快照在调闭包之前写好、闭包返回之后
 * 没人再动，所以一次通知配一次读，中间插不进第二颗键。
 *
 * 归属怎么认：建窗口和建控件时，在原生对象上反记一笔"这是哪个 moonui_ptr"（mac 用
 * objc_setAssociatedObject 的 ASSIGN 策略，Windows 用 SetPropW），原生对象销毁时这条
 * 跟着没。按键和焦点都靠这一次反查认人，C 侧不另开一张活对象表——那份账 MoonBit 的
 * HandleTable 已经有了，两处记就一定分叉。
 *
 * 键名词表（两份 C 必须给同一套字符串，Core 的 Shortcut 是按字符串精确匹配的，
 * 这里不另立第二个名字空间，用的就是 event.mbt 那套）：
 *   字母、数字一律小写（"q"、"7"）——Shift 走修饰键位，不把字母变大写，否则同一个
 *   组合在两边会读出两个键名；
 *   可打印 ASCII 符号（"="、"-"、"+"、"_"、"/"、"," 等）给字符本身——Shift 已经
 *   烘进字符（Shift+= 读 "+"），修饰键位照报；
 *   空格 "Space"、回车 "Enter"、Tab "Tab"、Esc "Escape"、退格 "Backspace"、
 *   删除 "Delete"、方向 "Up"/"Down"/"Left"/"Right"、"Home"/"End"/"PageUp"/
 *   "PageDown"/"Insert"（Insert 只有 Windows 的键盘真有）、功能键 "F1".."F12"。
 *   词表以外的键（修饰键自己、输入法、媒体键）不产事件：moonui_native_key_name() 给空
 *   bytes，MoonBit 据此丢掉。
 * 归一化各自的位置：mac 先取 charactersIgnoringModifiers 的第一个码元，是字母/数字/
 * 空格就用它，是可打印 ASCII 符号就给字符本身，其余查 keyCode 表；Windows 查 VK_* 表
 * （OEM 符号键按 US 布局折成同一个字符，Shift 位取上档符号）；Linux 取 GDK keyval，
 * 可打印 ASCII 的 keyval 就是码位。同一个物理键在两边给出同一个字符串，这就是这条
 * ABI 的全部承诺。修饰键位 = bit0 ctrl、bit1 alt、bit2 shift、
 * bit3 meta，和上面 §25 那棵树里组合那一栏同一个编码。
 *
 * mac 一条必须在这里写死的规则（上面 §25 那段预告的就是它）：装了 keyEquivalent 之后
 * AppKit 自己就派发这组键，于是同一个 ⌘Q 既有菜单动作、又有 Core 的 KeyDown 匹配，
 * 处理函数跑两遍。监听因此在触发回调之前先问主菜单"这一组你收不收"——判据是照
 * keyEquivalent + keyEquivalentModifierMask 精确匹配整棵树（含子菜单、含禁用项，
 * 因为收不收是 AppKit 的事，我们只判断形状对得上对得上就不报给 Core），收就不产
 * KeyDown/KeyUp，让 MenuSelect 那条路走；不收才报。**Windows 没有这个问题**：§25 定
 * 了不建 accelerator table，组合只出现在标题文本里，派发只有 Core 一条路。这条规则
 * 的验证现状（`T96`① 撤过、`T103` 写回）：mac 由
 * `backends/native-macos/native_test.mbt` 的「⌘Q 被菜单认领只响一次且是
 * MenuSelect，KeyUp 不漏」钉住——真 NSEvent 经 `sendEvent:` 走完整条监听 + 主菜单
 * 认领 + 吞键状态机；这条真跑顺带咬出一个老 bug：`keyEquivalentModifierMask` 是
 * 旗标巨值，和四位打包直接比永远不等，⌘Q 的认领自移植以来从未匹配成功（双发），
 * 修在 `moonui_native_flags_of_mods`。Windows 有键注入脚手架可钉"⌃S 只响一次且是
 * KeyDown"，真窗断言仍欠（`T103` 尾）。 */
/* 装那份进程级键盘监听。0 = 装上了（重复调用只换回调，监听还是那一份）；
 * -1 = 槽位用满或监听没装上（mac 的 `addLocalMonitorForEventsMatchingMask:`
 * 返 nil 也走这一支，`T96②`）。 */
int moonui_native_on_key(moonui_closure_fn fn, void *closure);
/* 当下这颗键归属的那个"我们的对象"：焦点控件是我们的控件就报控件，不是就报事件所属
 * 的那只我们的窗口，两个都不是（例如另一个进程的键）报 0，MoonBit 侧据此丢弃事件。 */
moonui_ptr moonui_native_key_target(void);
/* 1 = 按下，0 = 抬起。 */
int moonui_native_key_is_down(void);
/* 修饰键位，见上面那套编码。 */
int moonui_native_key_modifiers(void);
/* 键名，UTF-8，见那张词表。空 bytes = 这颗键不在词表里，不该产事件。 */
moonbit_bytes_t moonui_native_key_name(void);

/* 焦点（§32）。不带回调，由 MoonBit 每圈事件循环问一次：这只窗口当下把焦点给了哪个
 * 我们的控件；没有（焦点在窗口自己、在 libui 内部的辅助 view、或那个原生对象我们没
 * 记过）报 0。
 * 为什么是问而不是报：两边都没有一个既及时又不侵入的"焦点变了"来源——mac 只有
 * NSWindowDidUpdateNotification（打字时每颗键都来一遍），Windows 得给每个控件挂
 * WM_KILLFOCUS/WM_SETFOCUS，两条都回到按控件乘那笔账。问还有第二个好处："上一次是
 * 谁"只有 MoonBit 记得住，去重因此发生在推事件那一步，程序自己改焦点不会多出事件
 * （真窗口测试钉这条），而 mac 读的是那只窗口自己的 firstResponder（AppKit 每只窗口
 * 各存一份），它不表示"整个应用此刻在听键盘的那只"——那是 [NSApp keyWindow] 的事。
 * 写口是紧跟着的那条 `moonui_native_focus_control`（`T359` ①）。 */
moonui_ptr moonui_native_focused_control(moonui_ptr w);

/* 焦点写口：把窗口 `w` 的键盘焦点**真的**交给控件 `c`（`T359` ①）。
 * 是上面那条读口的对偶——读口回答"现在是谁"，这条让原生那侧的 first responder /
 * 焦点真的换过去。为什么非要有：Core 自从 `T359` 起有一份焦点账（`App.focus_target`），
 * 但它只是皮肤/路由账；浮层是 owned **非激活**窗，不把原生焦点搬过去，键盘事件仍归
 * 原来那只 first responder，"浮层拿到键盘"就只在账面上成立。
 *
 * 为什么按"窗口 + 控件"两个句柄调：原生焦点是**逐窗口**的（mac 每只窗各存一个
 * firstResponder、Win32 的焦点管的是同一线程的输入队列、GTK 每只 GtkWindow 各有一个
 * focus widget），而浮层窗与 owner 窗是两只窗——只给控件的话后端得自己反查它属于
 * 哪只窗，认错就落到别人身上。
 *
 * 三端各有一句"让窗先够得着键盘"的前置动作，它不是顺手加的，是语义的一部分：
 *   - mac：无边框浮层默认 `canBecomeKeyWindow` 回 NO，先 `makeKeyAndOrderFront:` 让
 *     它成为 keyWindow 再 `makeFirstResponder:`——进程级键盘监听按 `[NSApp keyWindow]`
 *     的 firstResponder 认归属（本文件键盘段注），窗不是 key 的话焦点换了也收不到键；
 *   - Windows：`SetFocus`。浮层是 `WS_EX_NOACTIVATE` 的 owned 窗，但焦点管的是线程的
 *     输入队列，键仍会送到同一线程的焦点窗上；系统若拒绝，回读如实报 -3；
 *   - GTK4：未激活的窗上 `gtk_widget_grab_focus` 只记账不生效，先 `gtk_window_present`。
 *
 * 判据是**回读**而不是原生 API 的返回值：`makeFirstResponder:` 答应 YES 之后
 * firstResponder 仍可能顺着 responder chain 落回窗口自己（label 就是这一档，见
 * moonui_native_focus_widget_in_window 的段注）；反过来，mac 对一个
 * `acceptsFirstResponder` 回 NO 的自绘面 `makeFirstResponder:` 照样返回 YES 并
 * 真的把焦点交过去（2026-11-24 实测）——所以"该不该接"要先用原生那句表白问一遍
 * （mac 这一条就是这么写的），回读只证"到没到"。返回码：
 *   0 = 焦点已经在 c 上（回读一致）；
 *  -1 = 句柄不合法（窗口不在登记表 / 控件不是我们的控件）；
 *  -2 = 控件不在这只窗口的子树里；
 *  -3 = 原生拒绝了：控件自己不肯接键盘（mac 的 acceptsFirstResponder 回 NO、
 *       GTK 的 grab_focus 对不可聚焦控件不生效、Win 的禁用控件拿不到焦点），
 *       或答应了但回读不是它。
 * 与 `moonui_native_focus_widget_in_window` 的分工：那条是**测试脚手架**（按标题 + 坐标
 * 找窗找控件，还替你激活应用），这条是产品路径（句柄对句柄），只负责"够得着键盘"
 * 那一半，不猜布局。 */
int moonui_native_focus_control(moonui_ptr w, moonui_ptr c);

/* ---- 鼠标与滚动（§10 的 MouseDown / MouseUp / MouseMove / Scroll / DoubleClick）----
 *
 * 和键盘同一条形状：监听整个进程一份，通知不带内容，四样当场读回
 * （target / kind_button / pos / delta）。`T39` 挂账时预言的"鼠标是按控件数乘槽位
 * 的第一次"没有发生：不给 libui 建的每只 view 挂 NSTrackingArea，也不逐控件子类化收
 * WM_MOUSEMOVE——移动和滚动都由那一份进程级监听拿到，控件是靠**坐标反查**认出来的
 * （mac `-[NSView hitTest:]`、Windows `ChildWindowFromPoint`），命中的那个原生对象再
 * 顺着建对象时反记的 owner 认出它是我们的哪个控件，和键盘的焦点反查同一张表。
 * 96 格因此还是"每窗口 2 格 + 每控件 1 格 + 全局键盘 1 格 + 全局鼠标 1 格"，
 * `T38` 里"最可能先撞满槽位"那一格跟着作废。
 *
 * 命中为什么在 C 不在 Core，三条都是当前树的现状：①Core 的树里**布局节点没有矩形**
 * ——`packages/moonui/layout.mbt` 的 `layout` 只给叶子（T74 后还包括滚动视口）
 * 往 out 里放 `Placed`，`do_layout` 也只给这些项写回 bounds，Column/Row 在
 * Core 里没有 frame，一个点落在它们身上问不出答案；②Core 的 frame 是"没滚动的布局"
 * 的绝对坐标（T74 之后只在写回后端时按视口平移，Core 自己存的仍是视口前的），
 * 原生命中拿到的是用户
 * 眼睛看到的那一层；③`Event::DoubleClick(EventTarget)` 不带点，Core 要命中只能自己
 * 再存一份"上一条 MouseDown 落在哪儿"，那是把原生已经知道的东西抄一遍。命中在 C 还有
 * 一笔顺带的收入：控件没摆到 Core 以为的矩形上，命中的就是 contentView / 父窗口，这条
 * 事件在 target 那一步被丢掉，测试立刻红——和 click_button_in_window 同一个理由。
 *
 * kind 与 button 打包成一个 int：`kind * 8 + button`。
 *   kind 0 = 按下、1 = 抬起、2 = 移动或拖拽、3 = 双击、4 = 滚轮；
 *   （2026-10-17 §52 分期③）mac 半的监听 mask 另含 LeftMouseDown /
 *   LeftMouseUp，编码 kind 0 button 0（左键按下）/ kind 1 button 0（左键
 *   抬起），且**空白处也报窗口**——自绘后端的命中测试靠它们（自绘控件没有
 *   原生对象，空白即整窗）。原生后端的 MoonBit 闭包不翻译这两个编码，行为
 *   不变；Windows 半这两颗走 `WM_LBUTTONDOWN`/`WM_LBUTTONUP`，本就有。
 *   button 0 = Left、1 = Right、2 = Middle、3 = Extra1、4 = Extra2，和
 *   `packages/moonui/event.mbt` 里 `MouseButton` 的声明顺序一字不差。
 * kind 2 的 button 是"按住哪颗在拖"；kind 4 的 button 位无意义、恒
 * 0，因为 `Event::Scroll` 里没有键这一栏。kind 2 在 mac 上只来自 `*MouseDragged`：
 * 没按住键的纯光标移动要窗口 `acceptsMouseMovedEvents = YES` 才产出。libui 的
 * darwin 实现从来没设过那一句，`T146` 之前 mac 侧一个纯移动都没有，于是
 * `App::hover_track` 的 MouseEnter/MouseLeave 只靠拖拽与离开窗口两条偶发触发，
 * `hover_style` 与"悬停才显示的读数"在 mac 上等于不工作。`T146` 在
 * `moonui_native_window_new` 里打开了那一句（Luna 的音量百分比首个真需要它）。
 * 两边在这一档上有两个真差别：一是 Windows 连没按住键的纯移动也照样投
 * `WM_MOUSEMOVE`，同样一只手在窗口里抖一下，Core 收到的 `MouseMove` 条数比 mac 多；
 * 二是 Win32 的一条 `WM_MOUSEMOVE` 不带"哪颗键"，只能从 `MK_LBUTTON` 那一组标志读，
 * 没键按着时它们是空的、读回 0，于是"没人拖着"和"左键拖着"是同一个数（mac 由事件类型
 * 自己说，分得开）。第二条撞在谁身上？没有人——`Event::MouseMove` 根本没有键这一栏，
 * Core 拿不到这个歧义，所以两边都不许在这里补断言，把它当成"两边报的是同一个 0"就行。
 * 第一条撞在谁身上？也没人：Core 现在没有任何一处消费 `MouseMove`（Demo 里没画光标），
 * 所以条数差暂时只影响"队列里多几条要抽干"，测试按各侧的真值断言条数。
 * 双击只认**第二击**的按下（`clickCount == 2` 产 kind 3，第三击起回到 kind 0，
 * 不再产第二份 kind 0）：mac 的词表里双击就是第二击（NSButton 的 doubleAction
 * 同款），`T212` 起钉死在 `== 2`——一条连击序列至多一条 DoubleClick。`T209`
 * 之前写的 `>= 2` 让三连击的第三击也报双击；`T209`…`T211` 期间对齐 Win32 改
 * 偶数击 `% 2 == 0`，四连击的第四击（cc=4）又是一条双击，lunamusic 双击切迷你
 * 被翻回去。Windows 侧不跟这一改：`WM_LBUTTONDBLCLK` 是 OS 自己按偶数击发的，
 * 那半没有可改的判定。mac 半另有**激活重放挡**（`T212`）：app 未激活时第一次
 * 点击承担激活，macOS 会把整对点击原样重放一遍（同一 timestamp、同一
 * windowNumber），监听按 (timestamp, windowNumber) 与上一颗已投递的 down 对账、
 * 相同即整颗吞掉——不然首启后第一次双击是两条 kind 3，进迷你又立刻出来。
 * **抬起那一颗两边不等价**，这是继 ⌘Q 之后第二条平台差异，各侧的测试按各侧的真值断言：
 * mac 的本地监听会被控件自己的 tracking loop 绕过（`NSEvent.h` 明写嵌套循环不收监听；
 * adapter_macos.m 的「鼠标与滚动」那一节第 4 条有本机的实测），所以落在会自跑的控件
 * （NSButton 这一类）上的按下，那颗配套的抬起永远不报给 Core；落在不自跑的控件（label
 * 那一类）上时抬起照常在下一圈派发。Win32 的 `WH_GETMESSAGE` 钩子在消息离开队列之前
 * 就能看到它，两种控件都报两条。人手点击不受这条影响（`Click` 走的是 libui 自己的
 * `uiButtonOnClicked`），死的只有"抬起也报给 Core"这一档，而它现在没有 Core 侧消费者。
 * `Click` 不在这条 ABI 里——它还是 libui 自己的 `uiButtonOnClicked` 发的。总账两边
 * 不一样，这是实测订正过的（T53 真跑）：mac 是 kind 0 一条 + kind 3 一条，共 2 条
 * Click 配 1 条 DoubleClick（NSButton 的 action 在按下那颗上，第二次照样触发）；Win32
 * 是 kind 3 的四条消息里**两颗 up 各报一条 BN_CLICKED**——BUTTON 类带 CS_DBLCLKS，
 * BS_PUSHBUTTON 把 WM_LBUTTONDBLCLK 也当作一次按下，BN_DBLCLK 那一档只有 radio/
 * groupbox 那些样式才有，pushbutton 上不存在——加上 kind 0 的一条，共 3 条 Click 配
 * 1 条 DoubleClick。人手"点一下再双击"在 Core 看到的就是 3 条，各侧测试按各自真值断言。
 *
 * 两个坐标口径分开读，这一格最容易写错，负控制钉的就是它：
 *   pos —— **物理像素**，原点是客户区（mac 的 contentView、Win32 的 client area）左上角、
 *     y 向下：和 `moonui_widget_origin` 报的是同一个空间、和 `moonui_click_button_in_window`
 *     收的是同一套数。除回逻辑值是 MoonBit 的事，除的是**命中那只控件**的
 *     `moonui_widget_dpi`（控件自己问不到就按父窗口，还没挂进窗口退回进程 DPI）。
 *     §30 那句"鼠标的点是物理的、适配器入队前要除以该窗口的 Scale"落的正是这里。
 *   delta —— **已经是逻辑像素**，MoonBit 不许再除一次。两边的原生单位本来都不是像素：
 *     mac 的 `scrollingDeltaX/Y` 在 `hasPreciseScrollingDeltas` 时已经是点，逐行的滚轮
 *     （那个旗标为 0 时读回来的两个数就是行数）要乘 `CGEventSourceGetPixelsPerLine(NULL)`
 *     才换成点——本机实测 10.0，别把它当常数写死。AppKit 自己不做这次乘法，实测过：
 *     写 3 行进、读回 3.000 行。Windows 给的是 `WHEEL_DELTA` 的格数，乘
 *     `SPI_GETWHEELSCROLLLINES`（横向是 `SPI_GETWHEELSCROLLCHARS`）换成行、乘消息字体的
 *     `tmHeight` 换成像素、再除以 (dpi/96) 才是逻辑像素。三步都在 C 里做完，因为用的那几个数只在各自平台存在。
 *     Windows 那一侧有两条设置是让这条链走到头的：SPI 报回 -1 原话是"一格滚一页"，
 *     "一页"归收件控件自己定，没有出处的数就不许乘出一个有出处的像素，于是那份实现
 *     把整条滚动事件丢掉而不是猜；报回 0 是有意义的（用户选了"滚动鼠标时不滚动"），
 *     换算出来就是 0。
 *   方向：正 = 往下读 / 往右读（滚动偏移增大，内容在屏幕上往左上走）。mac 必须按
 *     `isDirectionInvertedFromDevice` 决定是否取反——AppKit 对 `NSScrollWheel` 已经照
 *     系统"自然滚动"的偏好翻过一次（NSEvent.h 的原话是 inverted according to the user's
 *     preferences … compensate by multiplying -1 if needed），所以这里读那个旗标而不是
 *     猜一个方向；真手指和这条约定的对应关系本机自动化量不到（合成事件进的是同一个监听），
 *     由下面那条脚手架反向钉住往返，剩下那一半要人在 examples 里看一眼。
 *
 * target 只认**我们的控件**：命中的对象往上退到第一个打过 owner 标记的原生对象（mac 的
 * superview 链、Windows 的 GetParent 链），退不到报 0，MoonBit 据此丢掉整条事件。这里
 * 不猜"那应该是窗口自己吧"：Core 现在没有任何一处消费落在空白处的鼠标事件（§32 的
 * focused 改由点击驱动是 `T41` 那一格），猜来的那条只是往 target 的 id 空间里多塞一个
 * 窗口。落在控件之间空隙上的滚轮因此没有收件人，那是同一格欠账——视口在 Core 里还不是
 * 一个有原生对象的东西。
 *
 * 悬停通道（皮肤账那批）给"移动"破了一条口子：kind 2 = 移动、kind 5 = cursor
 * 离开窗口。这两支在空白处**报窗口自己**（MoonBit 侧认得出那是 unhover），
 * 其余 kind 空白处照旧整条丢弃。离开窗口用 kind 5 而不是词表里的 kind 3：
 * kind 3 留给双击（Windows 的 WM_*BUTTONDBLCLK 一直报 kind 3），mac 原来拿
 * kind 3 当"离开"是悬停通道那批的临时占位，`T98①` 双击进这条 ABI 时让出来、
 * 离开挪到词表外的 kind 5（两个 MoonBit 闭包的"移动/离开"判定同步从 ==3 改
 * 成 ==5）。
 *
 * 滚轮/中键/双击（`T98①`）：mac 半的监听 mask 现含 ScrollWheel / OtherMouseDown /
 * OtherMouseUp，左键 clickCount==2 报 kind 3（第二次按下不再产 kind 0，与
 * Windows 同一条）。滚轮/中键/双击在空白处**报窗口自己**（自绘后端的命中测试
 * 靠坐标反查，空白即整窗）；原生后端的闭包对这三类编码不翻译（滚轮归
 * NSScrollView 自己、中键/双击无原生消费者），行为不变。
 *
 * 指针捕获（`T102` 第十三刀，只 mac 有）：左键在**自绘面**上按下之后，这颗
 * 左键的拖拽（kind 2）与抬起（kind 1）不再按 `hitTest` 报收件人，而是恒报
 * 按下的那块面，直到抬起那一颗投完才放开。没按住时面外的移动照旧按命中走。
 * 为什么只在 C 侧做：`hitTest` 是平台自带的"事件归谁"，而"按下之后这条拖拽
 * 归谁"AppKit 只替原生控件（tracking loop）管，裸 `NSView` 自绘面不管——拖出
 * 面外后 hitTest 报的是空白或别的控件，`MouseMove` / `MouseUp` 就再也回不到
 * 面里（`DataGrid` 的拖拽重排因此提交不了）。原生控件一位都不变：它们的
 * 按下/抬起配对本就由 AppKit 保证，这里不给它们记捕获。Windows 半没有对应
 * 实现——那边的 kind 18 自绘面在 `widget_new` 里就没有分支，这条捕获没有
 * 服务对象。 */
/* 装那份进程级鼠标监听。0 = 装上了（重复调用只换回调，监听还是那一份）；
 * -1 = 槽位用满或者平台没给挂上。 */
int moonui_native_on_mouse(moonui_closure_fn fn, void *closure);
/* 当下这次鼠标事件命中的那个"我们的控件"，见上面 target 那段。 */
moonui_ptr moonui_native_mouse_target(void);
/* kind * 8 + button，见上面那套编码。 */
int moonui_native_mouse_kind_button(void);
/* 同一颗鼠标事件里的修饰键（`T102` 第二十三刀），四位打包：bit0 ctrl /
 * bit1 alt / bit2 shift / bit3 meta——与键盘那半 `moonui_native_key_modifiers`
 * 同一张表、同一份语义（mac：物理 ⌘ 记 meta，物理 Ctrl 记 ctrl）。两平台
 * 都实现：mac 从事件自己的 modifierFlags 读（与事件同源，不读全局当下值），
 * Windows 从 GetKeyState 读（钩子 proc 里当场读，是"正在处理的那条消息"
 * 时刻的状态）。没有任何修饰键按下时是 0。 */
int moonui_native_mouse_mods(void);
/* 合成鼠标事件的修饰键覆盖（`T102` 第二十三刀，只有测试脚手架消费）：
 * -1 = 恢复"按各平台真键盘状态"（mac 合成事件构造回旗标位恒 0、Windows
 * 钩子读 GetKeyState）；>= 0 = 此后合成的鼠标事件按这个四位打包带修饰键。
 * 粘性直到再设——测试设一次、用完还回 -1。 */
void moonui_native_synth_mouse_mods_set(int mods);
/* 客户区左上角为原点的物理像素，两个 int32 打包（高 32 位是 x）。 */
int64_t moonui_native_mouse_pos(void);
/* 光标在**桌面全局逻辑点坐标**里的位置（`T440`），打包 (x, y)，高 32 位是 x。
 * 坐标空间与 `moonui_native_display_list` **完全相同**（主屏左上原点、y 向下），
 * 所以调用方可以直接拿它去 `display_at` 判"光标在哪块屏上"。
 *
 * 为什么需要这条：混合缩放的多屏里，"覆盖窗该开在哪块屏"只能由光标决定
 * （用户按快捷键时看的是光标所在那块），而 `mouse_pos` 是客户区相对坐标，
 * 窗口还没建出来时无从换算。
 *
 * 取不到时返回 `INT32_MIN, INT32_MIN`（两半都是 0x80000000）——调用方按
 * "不知道"处理，退回主屏。mac 用 `[NSEvent mouseLocation]` 翻一次 y；Windows
 * 用 `GetCursorPos`（物理像素）按该点所在屏的有效 DPI 折成点；Linux 诚实
 * 缺席：GDK4 没有无 surface 的全局指针读口（Wayland 安全模型），恒哨兵值。 */
int64_t moonui_native_mouse_global(void);
/* 滚动增量，逻辑像素，两个 int32 打包（高 32 位是 dx）；kind 不是 4 时是 0。
 * 两平台都实现（`T98①` 起 mac 半补上）：Windows 从 WHEEL_DELTA 格数换算，
 * mac 从 scrollingDeltaX/Y（hasPreciseScrollingDeltas 时已是点，逐行滚轮乘
 * CGEventSourceGetPixelsPerLine 换点）换算，方向按 isDirectionInvertedFromDevice
 * 取反。换算全在 C 里做完，MoonBit 不许再除一次。 */
int64_t moonui_native_mouse_delta(void);

/* 同一颗鼠标事件里 `hitTest` 算出的 owner 指针（`T102` 第十二刀）。为什么
 * 要第二本账：`mouse_target` 在 mac 半上**滚轮与空白恒报窗口**——自绘后端
 * 按 target 反查窗口，报控件会让它整条丢；而滚轮要能落到自绘面身上（那张
 * 面没有原生滚动容器，没有别的路）。于是 target 保持原样认窗，owner 单独
 * 报"真正被命中的控件"，由 MoonBit 侧只在它**是自绘面**时改判。
 *
 * 0 = 空白，或者还没有发生过鼠标事件。Windows 半恒 0：那边 target 本来就
 * 落在命中控件上，不需要第二本账。 */
moonui_ptr moonui_native_mouse_owner(void);

/* 鼠标指针形状（`T380`，自绘后端）：0 = 箭头、1 = 文本竖线（I-beam）、
 * 2 = 手型。自绘控件没有原生对象，AppKit 不会替它换指针——点过输入框后光标
 * 一直是竖线、移到空白也不回去（真窗口反馈）。由 CanvasBackend 在悬停命中
 * 变化时调一次；这是**进程级**状态（与 NSCursor 的单例一致），不是逐窗属性。
 * mac 半走 NSCursor；Windows 半走 SetCursor；Linux 半留空（画布后端只有 mac，
 * 这条 ABI 先占位，Linux 的 GTK 控件本就自己管指针）。 */
void moonui_native_set_cursor(int shape);

/* ---- 触控板手势（`T100`，§44 的 Touch 在桌面侧的落地形状）----
 *
 * 与鼠标那条 ABI 分开一节，因为**量的类型不同**：鼠标通道是整数（坐标 +
 * 整数增量），手势量是小数（`NSEvent.magnification` 一步常在 ±0.02 量级，
 * `rotation` 是角度），塞进整数通道会整条归零。所以这里走"通知不带内容、
 * 四样当场读回"的同一套形状（与键盘段同形），只是 value 那一格是定点的。
 *
 * 编码（三条读回口子合起来描述一次手势）：
 *   kind      0 = 捏合（magnify）、1 = 旋转（rotate）、2 = 双指滑动（swipe）
 *   phase     0 = began、1 = changed、2 = ended、3 = cancelled
 *             （`NSEventPhase` 那一组；swipe 是离散事件，phase 恒 1）
 *   direction 0 = 左、1 = 右、2 = 上、3 = 下（只有 kind 2 有意义，其余恒 0）
 *   value     **定点，单位百万分之一**（`round(v * 1e6)`）：kind 0 是相对缩放
 *             增量（与 `NSEvent.magnification` 同义——"加在当前缩放上取新值"，
 *             即 `1 + d`，不是倍数）、kind 1 是**弧度**、逆时针为正（`NSEvent.rotation`
 *             给的是角度，`M_PI / 180` 的换算在 C 里做完，与鼠标 delta 那条
 *             "换算是 C 的事"同一条纪律）、kind 2 是 0。
 *             用定点不用 `double` 返回：这条 ABI 其余口子全是整数，
 *             1e-6 的粒度对 0.02 量级的增量相当于 5 位有效数字，够且不引入
 *             一个新的 ABI 类型。
 *
 * 方向约定与 AppKit 同义（`NSEvent.h` 的原话）：`deltaX` 为 -1 是向右滑、
 * +1 是向左滑；`deltaY` 为 -1 是向下滑、+1 是向上滑。即方向说的是**手指往
 * 哪儿划**，不是"内容往哪儿滚"。
 *
 * target 与滚轮同一条口径：手势落下那一刻命中的"我们的控件"，落空报**窗口
 * 自己**（手势同滚轮一样是整窗的，没有原生控件级消费者；报控件反而会让自绘
 * 半按 ptr 反查不到窗口整条丢掉）。反查走坐标命中（`moonui_native_hit_owner`
 * 那条 superview 链），不走焦点——手势落在指针下方，不落在焦点上。
 *
 * **平台差**：mac 半真接（`NSEventTypeMagnify` / `Rotate` / `Swipe` 进本地
 * 监听）；Windows 半自 `T106` 真接——建窗逐窗口 `SetGestureConfig` 开
 * `GID_ZOOM`/`GID_ROTATE`，手势以 `WM_GESTURE` 落到顶层窗口过程（那只过程
 * 本就是我们的，不需要子类化）。Win32 给的是自 GF_BEGIN 起的**累计**缩放比
 * （×65536）与累计角度（×100，1/100 度），换算成 ABI 要的步进增量在 C 里
 * 做完（累计账自家记、GF_BEGIN 归零）。`GID_PAN` 不接：Win32 的 pan 是连续
 * 双指拖动、mac 的 swipe 是离散事件，硬翻会把一条拖动报成几十次滑动——
 * **Windows 因此恒不产 kind 2**（平台限制，记在此）。
 *
 * **自动化能验到哪儿**：AppKit 没有公开入口造一条 gesture `NSEvent`（`otherEventWithType:`
 * 不收这几个类型，`CGEvent` 也没有对应的事件类型），所以"真捏一下"这条路只
 * 能人手走。下面那三支脚手架投的是**派发之后**的那一段（与监听处理器共用同一个
 * `moonui_native_gesture_dispatch`）：命中反查、四样读回、闭包过 C 帧、MoonBit
 * 翻译成 `Event::Gesture`、Core 派发，全在断言里；剩下"AppKit 会不会真把
 * magnify 事件交给本地监听"这一格，与托盘真弹窗同档（`T91⑥`），退回人手一次。 */
/* 装那份进程级手势监听。0 = 装上了（重复调用只换回调，监听还是那一份）；
 * -1 = 装不上或者平台没这套（Windows 恒 -1）。 */
int moonui_native_on_gesture(moonui_closure_fn fn, void *closure);
/* 当下这次手势命中的"我们的控件"或窗口，见上面 target 那段；0 = 没命中。 */
moonui_ptr moonui_native_gesture_target(void);
/* 0 捏合 / 1 旋转 / 2 滑动，见上面那套编码。 */
int moonui_native_gesture_kind(void);
/* 0 began / 1 changed / 2 ended / 3 cancelled。 */
int moonui_native_gesture_phase(void);
/* 0 左 / 1 右 / 2 上 / 3 下（只有 kind 2 有意义）。 */
int moonui_native_gesture_direction(void);
/* 定点百万分之一，见上面 value 那段。 */
int64_t moonui_native_gesture_value(void);

/* ---- 平台 WebView（`T102` 第二十五刀，§15 之后的平台桥）----
 *
 * 一只真正的网页视图控件：布局交给通用树（kind 19，声明尺寸走 custom_size
 * 机制），导航生命周期走事件。与手势段同一套形状——通知不带内容、四样当场
 * 读回——因为 URL / 错误文案是变长字符串，整数通道装不下。
 *
 * 编码（四条读回口子合起来描述一次导航事件）：
 *   phase   0 = Started、1 = Done、2 = Failed。WKNavigationDelegate 的
 *           didFailProvisionalNavigation 与 didFailNavigation 同报 2
 *           （"加载没成"这一格两种失败不细分），didCommit + didFinish
 *           同报 1（产品口径的"完成"以提交为准，finish 只是再补一刀）。
 *   detail  UTF-8：Failed = 平台错误文案（`localizedDescription`），
 *           Started / Done = 本次 URL；`loadHTMLString` 没有 URL，空串。
 *
 * target 是"这次导航属于哪只 WebView"的指针，与控件指针同源（mac 半是
 * WKWebView 自己的地址，过 MoonBit 的 `handle_of_ptr` 反查）。监听没装上
 * 时事件没人收、读回全零——与键鼠段"没有监听就白发"同一条。
 *
 * **平台差**：mac 半真接（WKWebView + WKNavigationDelegate，weak 委托
 * 静态自持一份）；Windows 半如实缺席——widget_new 的 kind 19 没有分支
 * 建不出控件（MoonBit 侧 register 即报 OperationFailed），五条口子全是
 * 缺席形状（on → -1、读回恒零、load → -2），真接等宿主选定后原位换。
 * CanvasBackend 同缺席（`webview_load` 报 Unsupported）。
 *
 * **自动化能验到哪儿**：`loadHTMLString` 本地内容不走出进程，判据投
 * HTML 后轮询等 Started / Done 配对（墙钟上限），不需要网络；"真网页
 * 加载失败"那格依赖外网，退回人手（与托盘真弹窗同档，`T91⑥`）。 */

/* 装那份 WebView 导航监听。0 = 装上了（重复调用只换回调）；-1 = 平台没
 * 有桥（Windows 半缺席形状之一，静默——调用方在建控件那步就停了）。 */
int moonui_native_on_webview(moonui_closure_fn fn, void *closure);
/* 当下这次导航事件属于哪只 WebView（控件指针）；0 = 没有事件。 */
moonui_ptr moonui_native_webview_target(void);
/* 0 Started / 1 Done / 2 Failed，见上面那套编码。 */
int moonui_native_webview_phase(void);
/* detail（UTF-8 bytes），口径见上面那段。 */
moonbit_bytes_t moonui_native_webview_detail(void);
/* 装载：is_html 0 装 URL、非 0 装 HTML 字符串。0 = 递进去了；
 * -2 = 目标不是我们的 WebView 或平台没有桥；-1 = URL 解析失败。 */
int moonui_native_webview_load(moonui_ptr w, const char *source,
                               int source_len, int is_html);

/* ---- 事件循环（§10）---- */
void moonui_native_main_steps(void);
/* 走一步。返回 0 表示循环已经结束（收到 WM_QUIT）；返回 1 只说明"这一步没结束"，
 * 处理了一条消息和队列本来就空着都是 1，所以调用方要自己问还剩不剩。 */
int moonui_native_main_step(int wait);
/* 队列里还有消息可取吗（PeekMessage + PM_NOREMOVE，只探测不取）。 */
int moonui_native_messages_pending(void);
/* 等消息，最多 ms 毫秒。返回 1 = 有新消息，0 = 超时。
 * 注意"新"是相对上次唤醒算的：队列里有积压时它照样报超时，所以这个返回值
 * 只能当唤醒用，判断有没有活要干得靠 moonui_messages_pending。 */
int moonui_native_wait_messages(int ms);
/* 单调时钟，毫秒。给 poll_event 的等待预算当墙钟截止点：预算的含义是
 * "最多等这么久"，不是"最多空转这么多轮"。 */
int64_t moonui_native_time_ms(void);
void moonui_native_quit(void);
/* 原生侧有没有请求结束循环（`T154`）：只读 `moonui_native_quit` 立的那面旗，
 * 不消费队列、不唤醒 runloop。
 *
 * 为什么需要这一条：`moonui_native_quit` 只立旗，而 MoonBit 侧以前唯一的读法
 * 是"`main_step` 返回 0"——那个返回又在**进门那一刻**就判定了。于是退出请求
 * 落在一圈之内（默认菜单的 ⌘Q 就是在 `main_step` 的 `sendEvent:` 里立的旗）时，
 * 这一圈照旧返回 1，而下一圈可能根本没有原生消息可泵，`main_step` 一次都不再
 * 被调用——旗立起来了，却没有任何人再去读它。真机上就是"播着音乐按 ⌘Q 卡死"。
 * 有了这条只读探针，`pump` 每一圈都能自己问一遍，不依赖还有没有消息。 */
int moonui_native_quit_requested(void);

/* ---- 测试脚手架（三平台真窗测试共用的投递与探针；逐条正文标明哪半有实现）----
 * 投递一律走真事件而不是"把回调调一遍"：Windows 发对应的原生消息、mac 造真
 * NSEvent 交给 `[NSApp sendEvent:]`，于是监听、菜单认领、控件自己的 action 都被
 * 真跑一遍。`T103`（2026-10-20）起 mac 补齐了键盘与坐标点击这一组——
 * `T96`① 撤下的 ⌘Q 判据随 `send_key_in_window` 写回键盘段注。
 *
 * **Linux / GTK4 半没有合成投递**（`T235` P6-15 / `T252`）：GDK4 的 gdkevents.h
 * 只有 getter / ref / unref，没有 `gdk_event_new` 之类公开构造入口；GTK4 的
 * gtktestutils.h 也只剩 wait_for_draw（`gtk_test_widget_send_key` /
 * `gtk_test_widget_click` 在 4.x 已不存在）。所以投递类在 GTK4 上整段如实报
 * -1（"造不出事件"），不返 0 假装投过；真输入判据由
 * `scripts/gtk-xinput-check.sh` 用 xdotool 从另一进程投真事件（`T235` P9），
 * 比 C 内合成更接近用户。上面标"Windows 半专属"或只 mac 有的探针在 GTK4 上
 * 同样没有对应物，按各自契约里"问不到 / 取图失败 / 没初始化"的那一档给常量；
 * 那些码只表示**本平台问不到**，不表示"已确认不存在"。
 *
 * 产品路径不需要这一节：真实点击由控件自己的 action 路由送进来，关闭由标题栏按钮。 */

/* 等价于"用户在窗口客户区的 (x, y) 处按了一下鼠标"。
 *
 * 两平台都按窗口标题找回真窗口、对坐标做命中测试，再让命中的按钮走自己的
 * action 路由：Windows 发 BM_CLICK（BN_CLICKED/WM_COMMAND 那条），mac 调
 * `-[NSButton performClick:]`——合成的 mouseDown 会让按钮进 tracking 嵌套循环
 * 等一颗不在队列里的抬起，当场挂死（`T103` 真跑量出来的；与鼠标段那条"嵌套
 * 循环不收监听"是同一个 AppKit 事实）。于是 §48 的回调链路是被真实验证的，
 * 不是被 mock 出来的。
 * 按坐标而不是"取第一个按钮"是为了让布局结果本身参与验证：控件没摆到
 * MoonUI 以为的矩形上就命中不到。
 * 返回 0 表示消息已发出；-1 编码失败，-2 找不到窗口，-3 命不中任何子窗口，
 * -4 命中的不是按钮（含命中空白处）。 */
int moonui_native_click_button_in_window(const char *title, int title_len, int x,
                                  int y);

/* `T101`：在自定义绘制面（kind 18）上的 (x, y) 处点一下。**只 mac 有**。
 *
 * 为什么不能复用上面那条：那个口子判的是 `NSButton` 且用 `performClick:` 触发，
 * 而自定义面是裸 NSView、没有 target/action。这里按坐标命中 → 判 kind 18 →
 * 造一对真 NSEvent 依次交给那只 view 自己的 `mouseDown:` / `mouseUp:`：
 * `MoonuiCustomView` 的 mouseDown: 只置一个按下旗标就返回（不开 tracking 循环，
 * 所以不必像按钮那样先把抬起排进队列），mouseUp: 复核"抬起点仍在自己矩形内"
 * 再派发 Click——跑的是与真人点击同一段代码，不是把 dispatcher 调一遍。
 * 不走 `[NSApp sendEvent:]`（右键那条的路）是因为测试进程不是前台应用，左键
 * 首击会被 AppKit 的"激活点击"逻辑吞掉（`T101` 真跑量到：像素读得到、Click
 * 不回来）；那是应用激活语义，不是控件语义。
 * 坐标口径同 click_button_in_window（客户区左上原点、物理像素）；返回 0 = 已
 * 派发，-1 造事件失败，-2 找不到窗口，-3 命不中（点在客户区外），-4 命中处不是
 * 自定义绘制面（含空白与别的控件）。 */
int moonui_native_click_custom_in_window(const char *title, int title_len, int x,
                                         int y);

/* 等价于"用户在自定义绘制面上按下、**按住不抬**"（`T102` 第十三刀的测试
 * 入口，`T111` 起 Windows 有）：SendMessage 一颗 WM_LBUTTONDOWN 给命中的
 * 自绘面——它的 SetCapture 在本函数返回时已经生效，测试可以在"按住"状态
 * 下继续投移动/抬起（send_mouse_in_window 会按 GetCapture 路由）。捕获/
 * 拖拽语义的判据靠这一颗，product 面没有对等入口。坐标口径同上；返回
 * 0 = 已按下，-2 找不到窗口，-4 命中处不是自定义绘制面，-1 = 造不出事件
 * （GTK4 半：没有公开的事件构造入口，见本节段注）。mac 半未实现。 */
int moonui_native_press_custom_in_window(const char *title, int title_len,
                                         int x, int y);

/* 分层 alpha 读回探针（`T89①` 的真跑判据，测试脚手架口）：set_opacity
 * 置/撤 WS_EX_LAYERED 与 LWA_ALPHA 有没有真落到 HWND 上，只有这里能对账
 * （product ABI 有意不设读回口——透明度唯一事实来源是 Core 的 shown 账，
 * 见 moonui_native_widget_set_opacity 的段注；这条是脚手架，不算那笔账）。
 * 坐标是根窗口客户区坐标，命中走 ChildWindowFromPoint（与自绘面探针同一把
 * 尺）；**负坐标 = 问顶层窗口自己**——Windows 半 opacity 的有效面在顶层
 * （子分层被系统剥掉，见 set_opacity 段注），顶层路径是这条探针的主断言。
 * 返回：0..255 = 分层 alpha 字节；-1 = 没置 WS_EX_LAYERED（全显态，
 * opacity 1000 撤位后的正身）；-2 = 找不到窗口；-3 = 坐标上没有控件。
 * Windows 半专属（mac 的 alphaValue 便宜读，不缺探针）。 */
int moonui_native_widget_alpha_probe(const char *title, int title_len,
                                     int x, int y);

/* 子控件兄弟裁剪读回探针（脚手架，2026-10-22 lunamusic"整窗空白"那条的
 * 判据）：逐只直接子窗口点一遍 WS_CLIPSIBLINGS。缺这一位的子控件重画时会把
 * 自己的整块矩形刷成类底色，把压在上面的兄弟整片盖住——现象是"打开全空白，
 * 鼠标划过的地方才显形"。返回打包值：高 32 位 = 缺位控件数，低 32 位 = 扫过
 * 的直接子窗口数；-2 = 找不到窗口。两档判据（全齐 / 还有几只漏）都在这一个
 * 数里，句柄值不进断言。Windows 半专属（mac 的 NSView 没有这道兄弟裁剪账）。 */
int64_t moonui_native_clipsiblings_probe(const char *title, int title_len);

/* 自绘面板类（`MoonuiPanelClass`）的 GCL_STYLE 读回探针（`T333` 判据）。返回
 * 窗口类样式原始值；`-2` = 类没注册（探针拿不到窗口类）。判据只断言
 * `CS_DBLCLKS` 位：行是 Panel、行内 Label 又是 WS_EX_TRANSPARENT（鼠标穿透到
 * Panel），缺这一位 OS 就不发 WM_LBUTTONDBLCLK，挂在 Panel 上的双击收不到。
 * Windows 半专属（mac 的 NSView 没有窗口类样式这道账）。 */
int64_t moonui_native_panel_class_style_probe(void);

/* 滚动之后还有多少**待画区**留着（脚手架，`T319` 判据的辅助一条）：视口本身
 * 与视口内每只可见的直属子窗，更新区都得是空的。
 *
 * 一次翻页要画的是"视口底色 + 每块面板 + 每只标签"，在 Windows 上是每只窗口
 * 各一条 `WM_PAINT`；只标脏的话整帧要好几轮消息才补完，中间那几轮屏幕上就是
 * 空行（owner 2026-11-18：滚动时新露出来的行先空白、再一行行冒字）。
 *
 * 注意它**分不出"画完了"和"根本没让画"**——没人标脏就没有欠账，同样读 0。所以
 * `T319` 的主判据读 `paint_probe` 的"谁真收到过 WM_PAINT"，这条只补一句"落完
 * 笔之后别留欠账"。
 *
 * 返回：≥ 0 = 还欠着的窗口数（0 才是不留空白）；-2 = 没有这只窗口；-3 = 窗口
 * 里没有 kind 15 视口；-4 = 取不到客户区。Windows 半专属（mac 的 NSView 没有
 * 这条更新区账，判据不引用）。
 */
int64_t moonui_native_scroll_blank_probe(const char *title, int title_len);

/* 子控件 `WS_EX_TRANSPARENT` 双向读回探针（脚手架，`T117` 那条的判据）：它是
 * 上面那条的孪生，管的是另一半裁剪账。
 *
 * 缺 WS_CLIPSIBLINGS 的症状是"下面的兄弟把上面盖掉"；缺 WS_EX_TRANSPARENT 的
 * 症状相反——**一只自己什么都不画的子窗口**（滚动视口 kind 15、透明面板）会
 * 留下一个谁都不落笔的洞：父窗带 WS_CLIPCHILDREN、跳过子窗口矩形，底下的兄弟
 * 带 WS_CLIPSIBLINGS、画时又被上面这位裁掉。两边都不画，DWM 就把后面的窗口
 * 透出来（lunamusic 播放列表里露出背后的终端，鼠标划过才补上）。
 *
 * **这位不能无条件挂**，而这条探针正是为了把这句话钉住：WS_EX_TRANSPARENT 的
 * 语义是"把重画的裁剪顺序拧成先兄弟后我"，于是这一只被排到所有兄弟**之后**
 * 再画。给真透明的窗口正好；给铺满整窗的不透明面板，它就变成压在一切之上的
 * 覆盖层（打开一片蓝、鼠标划过才冒出几颗按钮）。所以判据是**双向**的：
 *   - `hole`   = 不画却没带 → 会留洞；
 *   - `overlay`= 会画却带了 → 压住兄弟。
 * 两个都必须是 0。返回打包值，每档 16 位：
 * `(overlay << 48) | (hole << 32) | (first_hole_kind << 16) | scanned`，
 * 其中 `first_hole_kind` 是"第一只留洞的子窗口的 kind + 1"（0 = 没有），红的时候
 * 直接告诉你是哪一种控件出的问题。`-2` = 找不到窗口。Windows 半专属（mac 的
 * NSView 没有这道账）。 */
int64_t moonui_native_transparent_probe(const char *title, int title_len);

/* 透明标签的联动失效读回探针（脚手架，`T140` 那条的判据）。它是上面那位的
 * 下半截：`WS_EX_TRANSPARENT` 只解决"同一轮更新里谁后画"，解决不了"这一轮有
 * 没有轮到标签"——底下那层重画时标签不在更新区里，字就被新底盖掉（真窗量到的
 * 样子：顶部条 `0,0 380x30` 单独失效一遍，压在上面的标题框 `6,4 47x17` 颜色
 * 种类从 29 掉到 1，此后不再自愈；鼠标划过触发整树重推样式，于是整批字轮流
 * 掉下去）。
 *
 * 量的是**这次重画有没有轮到标签**。`T318` 之前量的是更新区（脏没脏）：
 * 底失效之后标签的更新区跟着脏，同一轮 GDI 自下而上落笔时标签排在后头，字
 * 自然回位。`T318` 之后这两笔收进了同一次调用（失效完随即 `UpdateWindow`
 * 落底、再逐个把标签投一次 `WM_PAINT` 落字），更新区随即清空，所以位 10 改记
 * **配对计数**的增量——那是同一件事更靠前的证据，且不受"画得多快"影响。
 *
 * 样本口径：窗口直属子窗口里第一只带 `WS_EX_TRANSPARENT` 的（= 标签），再配
 * 一只与它相交、自己会画底、且同父的兄弟。打包：位 0..7 = 状态（0 成功 /
 * 1 找不到窗口 / 2 没有透明标签 / 3 没有压在它下面的底）；位 8 = 开测前标签
 * 就是脏的（应为 0）；位 9 = 底失效之后标签脏了（`T318` 之后恒 0，保留读回
 * 供诊断）；位 10 = 这次失效配对上了标签（1 才对，0 = 配对没生效）；
 * 位 16..31 = 带这一位的子窗口数；位 32..47 = 配对表条目数；位 48..63 = 扫过
 * 的直属子窗口数。Windows 半专属（mac 的 NSView 没有这条更新区账）。 */
int64_t moonui_native_overlay_probe(const char *title, int title_len);

/* 皮肤通道的像素读回探针（脚手架，Panel 底色 + 圆角那条的判据）：把命中处
 * 的 kind 17 面板按**它自己那份画法**离屏重画一遍（WM_PRINTCLIENT，与
 * WM_PAINT 共用同一个绘制函数），再取中心与四角像素。读像素而不是读属性表
 * 的值，是因为要证的正是"画出来的东西"——类背景刷把角刷平、WM_PAINT 没接、
 * GDI+ 起不来，这三种失效在属性表上全都长得一样。
 * 坐标是根窗口客户区坐标（与 alpha / custom 两条探针同一把尺），可落在面板
 * 内任意一点。打包：位 0..47 = 中心像素 B,G,R；位 48 = 中心是否与下发的
 * 底色逐位相同；位 49..52 = 四角各一位，1 = 该角**不是**面色（TL/TR/BL/BR）；
 * 位 56..63 = 状态（0 成功 / 1 找不到窗口 / 2 坐标处不是 Panel / 3 宽高非正
 * 或取图失败）。直角面板四角全 0、圆角面板四角全 1，这是负控制的两端。
 * Windows 半专属（mac 的 layer 底色/圆角由 AppKit 自己画，没有等价的离屏
 * 重画入口，那边靠真窗截图对账）。 */
int64_t moonui_native_panel_probe(const char *title, int title_len, int x,
                                  int y);

/* 皮肤通道的像素读回探针（脚手架，平面钮 `T115`① 那条的判据）：把命中处的
 * Button(1) / MenuRow(14) 按**它自己那份画法**离屏重画一遍（WM_PRINTCLIENT，
 * 与 WM_PAINT 共用同一个绘制函数），再取中心与左上角内侧一点。
 *
 * 为什么按钮要单独一条：`background` 在按钮上曾经是"属性表里一直有、画出来
 * 始终是系统主题脸"——读属性表的判据从头到尾是绿的，只有读像素才咬得出来。
 *
 * 坐标是根窗口客户区坐标（与 panel / alpha / custom 三条探针同一把尺）。
 * 判据不取单点（按钮正中是标题，单点随时落在字上）：数整块矩形里**正好是
 * 下发底色**的像素百分比。
 * 打包：位 0..23 = 中心像素 B,G,R（对照用）；位 40..47 = 底色像素百分比
 * （0..100）；位 48 = 左上角是否**不是**面色（圆角切掉的那块）；位 50..53 =
 * 此刻的画态（0 正常 / 1 悬停 / 2 按下 / 3 禁用），断言可对照；
 * 位 56..63 = 状态（0 成功 / 1 找不到窗口 / 2 坐标处不是 Button|MenuRow /
 * 3 宽高非正或取图失败）。直角钮位 48 = 0、圆角钮位 48 = 1，是负控制的两端。
 * Windows 半专属（mac 的 layer 底色/圆角由 AppKit 自己画）。 */
int64_t moonui_native_button_probe(const char *title, int title_len, int x,
                                   int y);

/* 图标姿态读回探针（脚手架，`T130` 那条的判据）。**只 mac 有**：Windows 半
 * set_icon 静默缺席、控件保持文本外观，没有这条账（与上面那条正好互补——
 * 那条 Windows 专属、mac 靠真窗截图对账；这条读的是 AppKit 自己的字段）。
 *
 * 为什么读 imagePosition 而不是读像素：缺陷的全部证据就是 AppKit 在
 * setAttributedTitle:/setTitle: 里把 imagePosition 从 NSImageOnly(1) 悄悄
 * 重置回 NSImageOverlaps(6)（lunamusic 走带取证：set_icon 装好 pos=1，下一次
 * 样式下发读回 pos=6，emoji 浮在 SF Symbol 上、前景与背景错位叠画）。像素
 * 判据在 mac 上没有确定入口（layer 底色由 AppKit 自己画，没有离屏重画），
 * 姿态字段是这条契约的直接读回。
 *
 * 按客户区坐标命中 Button（kind 1），坐标口径同 drag_hit_probe（左上原点、
 * 物理像素）。返回打包：位 0..7 = 此刻 imagePosition（AppKit 枚举原值：
 * 1=NSImageOnly，6=NSImageOverlaps）；位 8 = 装了图；位 9 = contentTintColor
 * 非空（图标前景跟皮肤文字色那半条契约）；位 16..23 = 状态
 * （0 成功 / 1 找不到窗口 / 2 命中处不是 Button / 3 点在客户区外）。 */
int64_t moonui_native_icon_pose_probe(const char *title, int title_len, int x,
                                      int y);

/* 沉浸式标题栏的读回探针（脚手架，`T116` 那条的判据）：一次把三件事问回来，
 * 全是"摘干净了没有"的直接证据，不是读我们自己记的旗标——
 *   ① GWL_STYLE 里 WS_CAPTION 在不在（沉浸式该是 0，标准态是 1）；
 *   ② 窗口有没有挂菜单条（GetMenu != 0，沉浸式该是 0）；
 *   ③ 客户区矩形与外框矩形是不是**同一块**（差值为 (0,0,0,0)）——这是
 *      WM_NCCALCSIZE 真回了整窗、`moonui_native_outer_size` 真走恒等那支的
 *      合成判据。少了这一条，客户区与非客户区各错一半也能骗过前两条。
 * 返回打包：位 0 = WS_CAPTION 在；位 1 = 挂着菜单；位 2 = 客户区 == 外框；
 * 位 4..7 = 状态（0 成功 / 1 找不到窗口）；位 16..47 = 非客户区四边宽度
 * （每边 8 位，顺序 left / top / right / bottom，诊断用）。
 *
 * 位 5（`T124`）= 客户区顶上那点**真屏面像素**在"点一下窗口"（一对
 * WM_NCACTIVATE）前后变了，即系统仍把非客户区画在我们的客户区上。只在沉浸式
 * 态下才有意义：标准态的客户区起点本就在标题栏下方，探针取的那一行不落进
 * 系统非客户区的绘制范围，实测位 5 为 0（不是"自然为 1"）。mac 半没有这一位。 */
int64_t moonui_native_immersive_probe(const char *title, int title_len);

/* 等价于"用户点了标题匹配窗口的关闭按钮"：PostMessage 一条 WM_CLOSE。
 * 返回 0 = 已投递（消息在之后的事件循环里才被处理），-1 编码失败，
 * -2 找不到窗口。 */
int moonui_native_request_window_close(const char *title, int title_len);

/* 等价于"用户在客户区 (x, y) 处按了一下右键（按下+抬起一对）"。**只 mac 有**
 * （`T91①` 补的）：Windows 那侧右键投递走 `send_mouse_in_window` 的同一颗
 * 消息，坐标/编码不必再来一套。
 *
 * 为什么不是 `send_mouse_in_window` 的 mac 半：那条的契约含左键按下/抬起与
 * 双击，而 AppKit 的按钮/滚动条在合成的 mouseDown 里会开 tracking 嵌套循环
 * 等一颗**不在队列里**的抬起（`T103` 量到的同一件事），要先把抬起 postEvent
 * 排进队列才敢发按下——一整条泵消息的时序账。右键菜单这条测试只需要"一组
 * 真 NSEvent 进 sendEvent:"：右键按下在默认的 NSView 上不开循环，进程级鼠标
 * 监听（`on_mouse`）在 sendEvent 里同步跑掉，于是 target/位置/kind 全是原生
 * 给的，不是把回调调一遍。左键那一半的 mac 投递仍是欠账（挂在 `T91①` 尾）。
 *
 * 坐标口径同 click_button_in_window（客户区左上原点、物理像素）；命中不到
 * （点在客户区外）报 -3。**编辑中的文本控件上方别用这条**：NSTextView 的
 * 默认 rightMouseDown: 会弹它自己的系统菜单（一层同步追踪循环），测试会挂
 * 在那儿——adapter.h 文件拖入段记的 field editor 边界是同一个 AppKit 事实。
 * 返回 0 = 一对已派发（监听在本次调用里跑完）；-1 造不出事件，-2 找不到窗口，
 * -3 点在客户区外。 */
int moonui_native_right_click_in_window(const char *title, int title_len, int x,
                                 int y);

/* 这里没有"量一次 Tab 方向"的脚手架：合成 VK_TAB 要先让进程拿到前台，
 * 而前台归属是这台机器的用户状态，量出来的落点跟着激活时序漂。层叠的代价
 * 只需要"绘画顺序和 Tab 顺序是同一条原生子窗口列表"这一条事实，它是 Win32
 * 的定义；列表本身的方向由 moonui_control_z_index 在测试里钉住。 */

/* 等价于"用户在窗口客户区 (x, y) 处那个输入框里打出 text"（两平台都有实现；
 * mac 半由 `T103` 补上，段头同证）。
 *
 * 按坐标命中再判种类，和 click_button_in_window 同一个理由：控件没摆到 MoonUI
 * 以为的矩形上就命不中，布局因此参与验证。三步是：命中、把插入点放到文末、
 * 然后走"真人打字"的那条路。中间那步不放不行——控件里的初始文字前面会变成
 * 新字的落点，而"往哪儿插"是测试自己定的前提，不该跟着默认选中区漂：
 * Windows 是 EM_SETSEL 到末尾，再逐字符 SendMessage(WM_CHAR)。edit 自己的窗口
 * 过程处理 WM_CHAR 并对外发 EN_CHANGE，这正是 TranslateMessage 之后真人按键的
 * 落点；不用 EM_REPLACESEL（跳过字符处理，不是打字）。mac 是
 * makeFirstResponder: 让控件拿到共享 field editor、先把插入点收到文末（不收的话
 * field editor 初始的全选态会把预置文字整串替换掉——`T103` 真跑咬出），再
 * insertText: 整串一次；通知粒度因此是"一次 Input 带整串"，与 Windows 的逐字符
 * 不同，测试按各侧真值断言。
 * 返回 0 = 文字已进到控件里；-1 编码失败，-2 找不到窗口，-3 命不中子控件，
 * -4 命中的不是输入框，-5 命中了但拿不到可编辑的文本栈。 */
int moonui_native_type_text_in_window(const char *title, int title_len, int x, int y,
                               const char *text, int text_len);

/* 输入法组合的真窗替投（`T90①` Windows 半；mac 半是 `ime_compose/commit_in_window`
 * 那对真方法脚手架，见 native-macos）。真输入法驱动不了，这里替它经 IMM 把
 * 组合生命周期走给坐标命中的编辑框（kind 2/4/10）：
 * `ime_compose_in_window` = "组合串是 text"——ImmSetCompositionStringW
 *   (SCS_SETSTR) 写进输入上下文，真 IME 自己发 WM_IME_STARTCOMPOSITION
 *   （切换沿）与 WM_IME_COMPOSITION(GCS_COMPSTR)；产品代码（EDIT 子类
 *   过程）在真消息的处理间隙当场经 ImmGetContext/ImmGetCompositionStringW
 *   读回同一串——消息间隙前提与 GCS_COMPSTR 字节计数（快照多给一格 WCHAR
 *   兜 NUL）都在这条真序列上过秤。写入异步生效，脚手架每步带一圈有界泵。
 * `ime_commit_in_window` = "定稿"——ImmNotifyIME(NI_COMPOSITIONSTR,
 *   CPS_COMPLETE) 让 IME 定稿**当前组合串**（与 mac 侧"commit 带任意文本"
 *   不同：IMM 没有结果串写口，定稿的就是组合串本身；mac 测试里"ni→nihao→
 *   你好"的拼音→汉字转换属于真输入法，替投里组合串直接就是定稿串）。系统
 *   EDIT 把结果串插进正文、EN_CHANGE 同步回流 Core；text 空串 = 取消
 *   （CPS_CANCEL，组合撤掉不留痕）。
 * 返回码两侧同一阶梯：0 成功；-1 编码失败；-2 找不到窗口；-3 命中处不是
 * 子窗口；-4 命中的不是编辑控件；-5 拿不到输入上下文。 */
int moonui_native_ime_compose_in_window(const char *title, int title_len,
                                        int x, int y, const char *text,
                                        int text_len);
int moonui_native_ime_commit_in_window(const char *title, int title_len,
                                       int x, int y, const char *text,
                                       int text_len);

/* 等价于"用户在窗口客户区 (x, y) 处给出一次鼠标动作"：kind_button 是上面那套打包，
 * x/y 是那个空间里的物理像素，dx/dy 是 Core 该看到的那两个逻辑像素（非滚轮时给 0,0）。
 * 参数这一侧不打包——只有返回值才需要挤进一个 Int64，进来从来都是两个 Int。
 *
 * delta 为什么给"Core 该看到的数"而不是"原生那一格的数"：产品路径上这两个数隔着各
 * 平台一次换算（mac 的旗标取反，Windows 的格→行→像素→除以 dpi）。脚手架要是也从原生
 * 那一格给，测试断的只剩"我们把同一个换算写了两遍、并且两遍写得很一致"；从反方向给
 * （C 内部按同一个旗标把数送成原生事件），往返自逆就把"换算只做一次、方向不漂"钉住了：
 * 旗标读反、多除一次 Scale、符号丢在某一支，都红在这里。仍然钉不住的是"真手指往下推到
 * 底是不是正"，那一半自动化拿不到，要人在 examples 里用眼睛对。
 *
 * 投递走真事件，不是"把回调调一遍"。**mac 半 `T108`（2026-10-20）补上**：左键
 * 那一支卡的两笔 AppKit 账都在本仓别的口子上验过解法了——①会自跑的控件
 * （NSButton、滚动条）在 `trackMouse:` 里从队列取那颗配套的抬起，取不到就出不来
 * （测试表现为挂住而不是红），所以抬起**先 `postEvent:atStart:NO` 排进队列**再发
 * 按下；②测试进程不是前台应用时左键首击被 AppKit 当激活点击消费掉（`T101` 量到：
 * Click 一次都不回来），所以投之前把窗口变成 key（right_click_in_window、
 * send_key_in_window 同款）。派发仍走 `[NSApp sendEvent:]` 而不是直调 view 的
 * mouseDown:——这条 ABI 的消费者是**进程级监听**，监听挂在 NSApp 的派发路径上，
 * 绕开它就一条都收不到（自定义面那条口子走的是控件回调，没有这层依赖，所以那边
 * 直调）。滚轮走 `CGEventCreateScrollWheelEvent` 的像素单位，旗标按
 * `isDirectionInvertedFromDevice` 从事件自身读（不猜）。button 3/4（Extra1/Extra2）
 * 在 AppKit 里没有对应事件类型，造不出来报 -1，不挑一个近似类型假装投了。
 *
 * **mac 半的前置动作（`T102` 第二十二刀，2026-10-21）**：激活之后**等到
 * `isKeyWindow` 再投**（至多 300ms）。`activateIgnoringOtherApps:` 是排请求、不是
 * 已生效；不等到位，首击照样被当激活点击吞掉——测试那边看到的是"少一条 Click /
 * 抬起落点漂"这种不着边际的红。等不到也不拦，照常投：那种情况该红在断言里，不该
 * 挂在这里。
 *
 * **投送侧比监听侧严一格**：监听侧滚轮/移动落在空白报窗口自己（自绘后端靠坐标
 * 反查），投送侧要求真命中我们的控件（空白 -4）——否则一侧投一侧拒，测试要去猜。
 * `T91①` 早先单列的 `right_click_in_window`（右键在默认 NSView 上不开 tracking
 * 循环，一对事件直发就够）因此回到这条的 button 1 那一支上，两条并存。
 * Windows 给命中的控件 `PostMessageW` 一条对应的鼠标消息（双击那颗用
 * `WM_(L|R)BUTTONDBLCLK`，滚轮用 `WM_MOUSEWHEEL`/`WM_MOUSEHWHEEL`），同一个
 * `WH_GETMESSAGE` 钩子看得见它，`DefWindowProc` 也照常处理；lParam 两个空间按文档分开——
 * 非滚轮是收件控件自己的客户区，滚轮是屏幕坐标，投出去之前换一次，钩子读回来时换回来。
 * 按下和双击在这边同样要配一颗抬起，但配的是 `BN_CLICKED`：按钮给父窗口发那条通知的
 * 一步在 `WM_*BUTTONUP` 上，少了它 `uiButtonOnClicked` 这条 Click 在测试里永远不出现。
 * 命中测试的理由和上面两条一样：摆错了就命不中，返回值当场报回去。Windows 的投递是
 * 异步的，调用返回时钩子必然还一口都没咬，"有没有被监听认领"在那边比不出结果，所以
 * 那边没有这一比（将来 mac 半补上时才需要它：事件被别的进程窗口挡住要被报成 -1，
 * 不是假绿成"已送达"）。
 * 返回 0 = 已送达；-1 = 标题编码失败、原生造不出事件、或者 PostMessage 失败，
 * -2 = 找不到窗口，-3 = 命不中子控件，-4 = 命中的不是我们的控件
 * （含落在空白处），-5 = kind 或 button 不在这套编码里、或者滚轮两轴同时非 0，什么都没发生。
 *
 * 钉不住的三条，都记在这里而不是等下一个人重新发现：①"真手指往下推到底是不是正"；
 * ②自然滚动旗标为 1 的那一支——本机读到的是 0（系统设置里自然滚动关着），于是
 * "反向给数"和"读回时取反"两步都是空操作，往返断言在两种旗标下都成立，但只有开着那一档
 * 的机器才真能钉住它。改这两支之前先想想有没有一台旗标为 1 的机器在跑这条测试。
 * ③Windows 那一侧滚轮的**量级**：mac 的事件带得动任意整数像素（逐行换算不过去就走
 * 像素单位），往返能把请求里那个数原样读回来；Windows 的原生单位是 `WHEEL_DELTA` 的格，
 * 一格等于多少逻辑像素取决于三个测试侧问不到的数（一格几行、消息字体的行高、这只窗口的
 * dpi），四舍五入之后几乎不可能正好还原请求值，所以那边的 Scroll 用例只钉方向和
 * "这一格走没走"。量级那一半归 `T53` 那台机器——改换算之前先在那边看一眼实际读数。 */
int moonui_native_send_mouse_in_window(const char *title, int title_len,
                                int kind_button, int x, int y, int dx, int dy);

/* 等价于"用户在 ms 毫秒之后按下了下一个对话框里的第 index 个按钮"（0 起算）。
 *
 * 上一条是必须的而不是偷懒：§24 的对话框是同步阻塞的（`Backend::confirm` 要当场
 * 返回用户的选择），真窗口测试若不在调用之前把"用户会按哪个"安排好，调用方就永远
 * 回不来。装好之后由对话框自己认领（一次性的：认领它的同时把装好的参数清空），
 * mac 在 NSAlert 的 runModal 之前往当前 runloop 的 NSModalPanelRunLoopMode 里挂
 * 一只 NSTimer，Windows 起一条 helper 线程等 `#32770` 出现再按控件 ID 点它。
 * 点的是真按钮（`performClick:` / `BM_CLICK`），于是回答来自原生对话框自己的
 * modal session，不是脚手架直接改返回值——和 click_button_in_window 同一个理由。
 *
 * 只有两种按钮形态可点：`message` 一只（index 只能是 0），`confirm` 两只
 * （0 = 是，1 = 否）。越界的 index 在这里就报回去，不许留到运行时"什么也没按下"
 * ——那是一条挂住的测试，而不是一条红的。
 * 返回 0 = 已装好（下一个对话框会认领它）；-1 = index 越界。
 * 要是装好之后一直没有对话框来认领，这发就留在进程里，下一个对话框会被它按掉。 */
int moonui_native_auto_dismiss_dialog(int ms, int index);

/* 等价于"用户在 ms 毫秒之后点了上下文菜单的第 index 项"（0 起算；-1 = 点空白
 * 把它关掉）。上下文菜单的展示同样是同步阻塞的（`popUpMenuPositioningItem:` /
 * `TrackPopupMenuEx` 的 TPM_RETURNCMD），不先安排"用户选哪个"，调用方就永远
 * 回不来——和上面那条对话框替按是同一个形状。
 *
 * mac 把定时器挂进 `NSEventTrackingRunLoopMode`（菜单追踪循环就跑在那档；只挂
 * 默认档的定时器在追踪期间永远不 fire），到点对**正在追踪的那只 NSMenu** 调
 * `performActionForItemAtIndex:`（走 item 自己的 target/action → Core 的菜单
 * 语义），再 `cancelTracking` 结束循环。装好之后由下一个上下文菜单认领（一次
 * 性的：认领时把参数清空）。index 越界时只 cancel、不派发——写错的脚手架红在
 * "没收到回调"的断言上，不变成一条挂住的测试。
 * Windows 半的等价物随 `T91①` 的 Win 侧一起补（TPM_RETURNCMD + 一条按坐标
 * 发的鼠标消息）。
 * 返回 0 = 已装好；-1 = index 小于 -1（写下不存在的值）。 */
int moonui_native_auto_pick_context_menu(int ms, int index);

/* 等价于"用户在 ms 毫秒之后对下一个文件面板按 接受 / 取消，并且面板已经停在
 * path 上"。和上一条是同一个问题的两个形状：文件面板也是同步阻塞的（§24 的
 * open_file 要当场给路径），不先安排"用户怎么答"就永远不会返回。
 *
 * 差别只在选项：对话框的选项是"第几只按钮"，文件面板的选项是"接受还是取消 +
 * 接受时面板停在哪条路径上"。路径必须由脚手架给——真面板的当前位置是"用户上次
 * 去过哪"的进程全局状态，测试里不可复现。按下的必须是真按钮（Windows 是导航到
 * path 再点 IDOK，走的是 IFileDialog::SetFileName 的全路径形态），返回的路径
 * 也必须是原生对话框自己的答案（GetResult），不是脚手架编的——和
 * click_button_in_window 同一条理由。
 *
 * 接受这一支在 mac 上做不到，当场报 -2：macOS 15.6 的打开 / 保存面板跑在系统 XPC
 * 服务里（com.apple.appkit.xpc.openAndSavePanelService），放行 OK 的代码长在服务
 * 进程里，客户端这侧 [panel ok:] 是个桩（AppKit 自己的日志 "-[NSSavePanel ok:] :
 * not implemented"，抛 NSGenericException）；兜底的 cancel: / stopModalWithCode: /
 * endSheet:returnCode: 能把 modal 结束但拿回来 [panel URL] 是 nil——选中的东西只活
 * 在服务里，只有服务自己结束会话才送得回客户端；合成按键也到不了服务进程。真人在
 * 真 App 里按 OK 的产品路径不受影响，死的只有"自动化替按"这一条（证据是
 * 2026-10-09 一串带看门狗的探针，结论抄在 TODO 的 T21 那行）。
 *
 * accept = 0（取消）时 path 允许为空；accept 非 0 时 path 为空一律在装的那一步报
 * -1——面板停在哪儿都不知道的"接受"不可复现，与"越界的按钮 index"同一条规矩：写错
 * 的脚手架要红在断言上，不要变成一条挂住的测试。ms 为负按 0 算。
 * 返回 0 = 已装好（下一个文件面板认领它）；-1 = 接受但 path 为空；
 * -2 = 本平台不支持替按接受（当前只有 mac）。和上一条一样：一直没面板来认领就留在
 * 进程里，下一个面板会被它答掉。 */
int moonui_native_auto_answer_file_dialog(int ms, const char *path, int path_len,
                                   int accept);

/* 等价于"用户在原生菜单里点了 id 这一项"：mac 走 `performActionForItemAtIndex:`，
 * Windows 给目标窗口 `SendMessageW` 一条 `WM_COMMAND`（`lParam=0`、`HIWORD(wParam)=0`，
 * 也就是菜单自己发上来的那个形状）。选 SendMessage 而不是 PostMessage 是因为下面那条
 * "回调在本次调用里已经跑过"：投递的那一条要等下一次循环才醒，脚手架就没法当场报这句。
 * 于是原生派发、点击回调、`MenuSelect` 事件、handler 改完勾选态再推回原生这一整条链路
 * 是被真窗口跑过的，不是 mock 出来的——和 `moonui_click_button_in_window` 同一条理由。
 *
 * 禁用项必须不派发，而两边原来的位置不一样：mac 的 `performActionForItemAtIndex:`
 * 自己就尊重 `isEnabled`，Windows 这条消息却绕过置灰直接进窗口过程。所以 Windows 那份
 * 在发之前先查条目自己的 `MF_GRAYED`/`MF_DISABLED` 位，命中禁用就报 -2、什么都不发——
 * 两边报回同一套码，测试钉住的才是同一件事。
 * 返回 0 = 已派发（回调在本次调用里已经跑过），-1 = 当下这棵菜单里没有这个 id，
 * -2 = 有这一项但它是禁用的、什么都没发生。Windows 那边还有第三种 -1：没有活窗口也就没
 * 有地方可问，和"没这一项"是同一条返回值，所以那边的测试要先开着窗口再问 -1。 */
int moonui_native_menu_click_item(int id);

/* 原生菜单当下的快照，用来验证"Core 那棵树"和"装进系统的那棵树"是同一份东西。
 * 五个 getter（顶层标题、某项的文案/勾选/可用/在不在）在这里塌成一根文本，是因为要验的
 * 本来就是整棵树的形状：逐个问既放不下子菜单的嵌套，也要两份 C 各维护五条形状相同的
 * 入口。格式两边必须一模一样（这根文本就是给两个平台对拍用的），而且只被测试断言、
 * 永远不解析回去：
 *   顶层菜单之间用 ";" 相连，每个顶层 = label{条目,条目,…}
 *   条目：分隔线 = "-"
 *         可点项 = "#<id>:<role><check><enabled>:<label>:<sc>"
 *                  role = n/c/r（Normal/Check/Radio）；
 *                  check = "+" 勾着、"-" 没勾（只对 c/r），n 恒为 "."；
 *                  enabled = e/d；
 *                  sc = 这一项当下携带的组合，"." 表示没有，否则是修饰键字母
 *                       （固定顺序 C=ctrl、A=alt、S=shift、M=meta，一个都没有时
 *                       写 "-"）紧跟键名：字母小写、数字原样，键名一律用 Core
 *                       自己那套词（event.mbt）——空格/回车/Tab/Esc/退格 分别写
 *                       `Space`/`Enter`/`Tab`/`Escape`/`Backspace`，其余键原样。
 *                       这一栏读的是**原生项自己的状态**（mac 的 keyEquivalent +
 *                       keyEquivalentModifierMask，Windows 标题里 \t 之后那段），
 *                       所以它证明的是"组合真的落到了菜单项上"。上面那条 mac 不认
 *                       功能键的分叉在这里看得见：同一个 `Shortcut::new("F5")`，
 *                       mac 报 "."，Windows 报 "-F5"——测试因此只用两边都认的组合。
 *         子菜单 = "+<label>{…}"，里面递归用同一套
 * label 原样照抄，所以测试里的标签不许含 ";"、"{"、"}"、","、":"、"-" 打头这些
 * 结构字符（这根快照只给人和测试读，产品路径没有人解析它；Windows 为了填 `<sc>`
 * 会把自己标题里 \t 之后那段拆出来，那属于脚手架）。
 *
 * 两边都从**真正挂在系统上的那棵**读，而不是从自己记的那份名单读：mac 走
 * `[NSApp mainMenu]`、按"是不是我们追加的那几顶"筛（`uiInit` 建的应用菜单在索引 0，
 * 不属于 §25 那棵树，所以这里不数索引），Windows 走活窗口的 `GetMenu`。理由是这根
 * 快照要钉的正是"装上了"：只抄名单的话，`addItem:` / `SetMenu` 那一步整段删掉也能绿。
 * Windows 因此没有活窗口时读不出东西，报空——那边的测试会开一只真窗口，顺带把
 * "菜单位挤出来的那一行高有没有补回去"一起量了（见 `moonui_set_menu_bar` 那段）。
 * 只覆盖我们自己那部分；没装过菜单时返回空 bytes。 */
moonbit_bytes_t moonui_native_menu_dump(void);

/* 只给测试用（`T205`）：主菜单**全部顶**的标题，按当下顺序 ";" 连接——与
 * `moonui_native_menu_dump` 不同，不过滤默认顶。mac 钉"应用菜单在 index 0、
 * 顶名是 set_app_name 报的名字"；Windows 没有对应的单一主菜单概念，返回空。
 * 没建过主菜单时返回空 bytes。 */
moonbit_bytes_t moonui_native_menu_tops_dump(void);

/* 只给测试用（`T205`）：读回 LaunchServices 眼里的当前显示名（菜单栏渲染名
 * 的真来源）。mac 上配 `moonui_native_set_app_name` 的判据；Windows 无此概念，
 * 返回空 bytes。读不到（没设过名 / 私有符号解析不到）返回空 bytes。
 * GTK4 半同样返回空包（`T235` P6-15 / `T252`）：没有 LaunchServices 这一层。 */
moonbit_bytes_t moonui_native_ls_name_dump(void);

/* 等价于"用户在键盘上按了（或抬起了）一颗键"。
 *
 * Windows 往当下有焦点的那个控件 PostMessage 一条 WM_KEYDOWN/WM_KEYUP，消息要等
 * 事件循环取出来时才触发 WH_GETMESSAGE 那份 hook——和真键盘同一条路，不是"把回调
 * 调一遍"。mac 造一条真 NSEvent（KeyDown/KeyUp）交给 `[NSApp sendEvent:]`——
 * 进程内监听、主菜单"收不收这组"的判断、first responder 的后续处理全被真跑一遍，
 * 而且**同步完成**（`T103` 补上，2026-10-20）。mac 的前提比 Windows 多一条：窗口
 * 得是 key、焦点得落在我们的控件上（监听按 `[NSApp keyWindow]` 的 firstResponder
 * 解析归属），前置不满足时如实报 -3，不造一条"归窗口自己"的假绿事件。
 *
 * 归属靠的是焦点而不是坐标，所以调用方要先让焦点落在想按的那个控件上（下一条脚手架
 * 干这件事）；没落上时事件照样产，只是 target 变成窗口自己，测试里那就是一条假绿。
 * key/mods 用键盘那一节的词表和编码；down 非 0 = 按下，0 = 抬起。
 * 返回 0 = 已派发，-1 = 编码失败，-2 = 找不到窗口，-3 = 这只窗口里没有我们的控件
 * 拿着焦点，-4 = 键不在词表里。mac 半另有 -5：app 不 active 时脚手架直派
 * 编辑菜单动作（⌘A/⌘C/⌘V/⌘X，见 T244），当前 responder 链上没人接就报
 * -5，不返回 0 谎报"键已送到"；其它平台不会产生这个值。跑回调要等下一次
 * 取消息，测试先 step 再断言。 */
int moonui_native_send_key_in_window(const char *title, int title_len,
                              const char *key, int key_len, int mods, int down);

/* 等价于"用户把焦点挪到客户区 (x, y) 处那个控件上"（两平台都有实现；mac 半由
 * `T103` 补上，走 makeFirstResponder:，判据同样用回读）。
 *
 * Windows 是对命中的 HWND 调 SetFocus。按坐标而不是"取第几只控件"，理由和
 * click_button_in_window 一样：布局摆错了这里就命不中。
 * 为什么不开"按一次 Tab"的脚手架：Tab 的落点是 z-order 里的下一个，而 §14 的 z-order
 * 就是 Tab 顺序——那要合成 VK_TAB，得先让进程拿到前台，而前台归属是这台机器的用户
 * 状态，量出来的落点跟着激活时序漂（上面那条"这里没有量 Tab 的脚手架"说的就是它）。
 * 返回 0 = 焦点已给出去，-1 = 编码失败，-2 = 找不到窗口，-3 = 命不中子控件，
 * -4 = 命中了但焦点没落到我们的控件上。判据是回读（跟 moonui_focused_control 同一个）：
 * 命中的不是我们的控件（窗口里的空白处就是这一档），或者原生答应了却没给——本机实测
 * label 的 makeFirstResponder: 返回 YES，而 firstResponder 顺着 responder chain 落回窗口
 * 自己。两边同一套码：mac 原来那条"是我们的控件但拿不了焦点"的 -5 删了，因为回读分不出
 * "命中的不是我们的控件"和"是我们的控件却没拿到"，Windows 的禁用控件也是同一档。
 * Windows 那一边"点在客户区的空白处"能不能落到 -4 还有一层没定：命中的很可能是那只列自己
 * 的 container 窗口，而列是 Core 创建的控件、HWND 上打过标记，于是往上退那一步当场就命中，
 * 返回值改由"容器 HWND 能不能拿焦点"说了算——那句不在文档里，归 TODO `T46` 量（mac 的空白处
 * 是实测 -4）。 */
int moonui_native_focus_widget_in_window(const char *title, int title_len, int x,
                                  int y);

/* 等价于"输入法正在组合，标记串是 text"（`T90④`）。**只 mac 有**：mac 的相位推导
 * 挂在文本视图的选择区通知上，替投输入法真正调的那两个 NSTextInputClient 方法
 * （`setMarkedText:selectedRange:replacementRange:` 与 `insertText:replacementRange:`）
 * 就够；Windows 半没有对应物——组合串只能从 IMM 上下文读，而上下文里的组合是系统 IME
 * 自己维护的，测试进程合成不出"IME 真的在组合"这层状态（PostMessage 一条
 * WM_IME_* 只会让系统 EDIT 过程去找一个不存在的组合上下文）。Windows 侧的接法与 mac
 * 同形（`ES_MULTILINE` 的 EDIT 也换子类过程分流三类 WM_IME_*），真跑归 `T90` 的
 * Windows 账。
 *
 * 手段与其余脚手架一致：按坐标命中控件（命中不到报 -3/-4，布局摆错了当场现形）、
 * 焦点摆过去、然后调原生那条方法。它们直接改文本存储，所以相位推导、文本变化观察、
 * 控件自己的 delegate 全照真人那条路走——断言读的是 Core 收到的事件序列，不是"把
 * 回调调一遍"。
 * 返回 0 = 已投递，-1 = 编码失败，-2 = 找不到窗口，-3 = 命不中子控件，-4 = 命中的
 * 不是文本控件（只有 kind 2/4/10 收），-5 = 焦点没落上或拿不到编辑视图。 */
int moonui_native_ime_compose_in_window(const char *title, int title_len, int x,
                                        int y, const char *text, int text_len);

/* 等价于"输入法上屏"（`T90④`）：`insertText:` 把标记串换成 text 并清掉标记区间，
 * 相位收"结束"，全文随既有文本变化通道回 Core。text 传空串 = 取消这次组合（标记串
 * 被删掉，文本里不留内容），相位同样收"结束"。返回码同上。 */
int moonui_native_ime_commit_in_window(const char *title, int title_len, int x,
                                       int y, const char *text, int text_len);

/* 等价于"用户把文件拖进窗口客户区然后松手"（`T91③`）。
 * mac：造一只真的唯一名 NSPasteboard 写进 file URL，走 destination 自己用的
 * 打包/通知路。Windows：把 '\n' 分隔的路径拼成一只内存 DROPFILES（fWide=1、
 * 双 NUL 收尾，载体必须是 GlobalAlloc 的 HGLOBAL——处理体收尾的 DragFinish
 * 对 HDROP 做的就是 GlobalFree），SendMessage WM_DROPFILES 给标题命中的
 * 顶层窗，DragQueryFileW 读的是与真拖同一只结构。
 * 于是"路径 → UTF-8 → i32 打包 → MoonBit 侧 unpack"的往返是真的被跑过的，
 * 不是把回调调一遍。`paths` 以 '\n' 分隔（测试自己的编码——路径里没有换行）。
 * 返回 0 = 已投递（监听没装时静默不产事件，与产品路径一致）；-1 = 没有路径或
 * 编码不了；-2 = 找不到窗口。 */
int moonui_native_simulate_file_drop(const char *title, int title_len,
                              const char *paths, int paths_len);

/* 拖入这条链的三个事实（`T91③` 的判据，位打包）：
 * 低 3 位 = bit0 监听装着（destination 的接受门）、bit1 窗口登记了 file URL 这一
 * 档拖入类型（Windows 半 = WS_EX_ACCEPTFILES，DragAcceptFiles 落没落由系统
 * 样式自己作证）、bit2 上一次替投真被接住；-2 = 找不到窗口。 */
int64_t moonui_native_file_drop_probe(const char *title, int title_len);

/* "拖到这个点上，这次拖拽由谁接？"（`T91③` 的 field editor 拦截边界）：
 * 1 = 命中的是编辑中的 field editor（NSTextView 自己就是 NSDraggingDestination，
 * AppKit 在它那一层就停住了，窗口的 destination 不会被叫）；0 = 命中的是我们的
 * 非文本控件或窗口本体（递退到窗口这一层）；-2 = 找不到窗口，-3 = 点在客户区外。
 * 这条只回答"谁接"，不模拟拖拽本身——真机的光标形状与接受动画仍要人眼。
 * **只 mac 有**：Windows 的 EDIT 不自带拖拽 destination，没有这条边界可问。 */
int moonui_native_drag_hit_probe(const char *title, int title_len, int x, int y);

/* "圆点还在指针底下吗"（`T150` 的判据）：把指针拖到滑块宽度的 `permille`
 * 处，返回**自绘圆点圆心与"指针能到的圆心"之差**，单位百分之一点、四舍五入
 * 到整数（0 = 圆点在指针底下，正数 = 圆点偏右）；-2147483648 = 句柄不指滑块。
 *
 * 基准刻意选**指针**而不是真拇指框：真拇指框就是跟踪循环/轨道条的输出，用它
 * 当基准等于让画法自己给自己判分。两端按可达区间比——拇指走到头后圆心被自己
 * 的半宽挡住，指针还能继续往外走，那不是漂（mac 取 `clamp(px, kt/2, W-kt/2)`，
 * Windows 取通道框里拇指圆心的可达区间）。
 *
 * **两平台各写一份**：mac 真走一遍 `NSSliderCell` 跟踪循环（指针是真输入），
 * Windows 用 `TBM_GETCHANNELRECT` 推可达区间（弱一份——真机把指针换算成值的
 * 那几步本机复现不了，见 `T150` 的欠条）。 */
int64_t moonui_native_slider_knob_probe(moonui_ptr c, int permille);

/* "在轨道上点一下跳到 from_pm，圆点当场落在哪儿？"（`T157` 的判据）。
 * 返回**自绘圆点圆心与点击处之差**，单位百分之一点、四舍五入到整数；
 * -2147483648 = 句柄不指滑块。
 *
 * 与 `slider_knob_probe` 的区别只在按下点的选法：那条从**拇指中心**按下去
 * （模拟拖动），这条从**指针处**按下去（模拟点轨道）。AppKit 对后者的处理是
 * "值立刻跳到点击处、拇指用约 270ms 的动画滑过去"——动画途中
 * `knobRectFlipped:` 返回的是途中框，照它画就把圆点钉在半路，正是 owner 报的
 * "点一下只走一部分，鼠标再动一下才走到点击处"。判据因此必须在**按下之后
 * 立刻**取值，中途不许推进 runloop，否则动画收尾、缺陷自己藏起来。
 *
 * 前置：滑块得先摆到 `from_pm` 并让动画收尾（调用方负责），否则量的是上一跳
 * 的残余。
 *
 * **两平台各写一份，但只有 mac 这一份能红**：Windows 轨道条的点击本来就是瞬时
 * 的（`WM_LBUTTONDOWN` 直接把 pos 挪到点击处，没有动画），所以那边这条探针与
 * `slider_knob_probe` 读数相同、恒绿——它存在的理由是 ABI 两半形状对齐（声明
 * 只有一份，`scripts/abi-symbols.sh` 要求两份都有定义），以及把"Windows 不存在
 * 这个缺陷"写成可执行的事实而不是注释。 */
int64_t moonui_native_slider_click_probe(moonui_ptr c, int from_pm, int to_pm);

/* 测试探针（`T65` 的登记表推路）：按标题找回那只窗口，读回它的 WM_SETICON 图标、
 * 和已装的那两只比指针。位 0 = 推到了窗口图标；位 1 = 窗口**类**图标也是它
 * （`T316`：系统的兜底顺序是 WM_GETICON → 类图标 → exe 图标，类图标此前钉在
 * IDI_APPLICATION，兜底一落就是那只通用白窗口）；0 = 没装过或两份都没推到这只
 * 窗口（比对的是 HICON 原值，不是"非空就算"）；-2 = 找不到窗口。**只 Windows 有**：
 * mac 的图标挂在 NSApp 上、没有逐窗口的对应物（§26），macos_test 那侧不引用它。
 * GTK4 半恒 0（`T235` P6-15 / `T252`）：同样没有逐窗图标——图标归 .desktop，
 * 0 就是契约里"没装过"的如实读数。 */
int moonui_native_window_icon_installed(const char *title, int title_len);

/* "这只图像控件里真装着一张图吗、那张图多大"（`T91⑤` 的判据）。
 *
 * `image_set_path` / `image_set_data` 的返回码只说明"装上了"，装进去的是不是真位图、
 * 像素尺寸对不对，得问原生控件自己：mac 读 NSImageView.image 的各 rep 的
 * pixelsWide/pixelsHigh（取最大那份，走 init 的多帧图也一样）；Windows 半要在
 * `T91⑤` 的 Win 侧一起补（读 STM_GETIMAGE 的那只 HBITMAP，GetObject 拿尺寸）。
 * 打包成 i64 的三段（与 pack2 的邻居同一套挤法，避免为一条测试探针新增 out 参数）：
 * 低 1 位 = 有没有图（0/1），8..23 位 = 像素宽，32..47 位 = 像素高
 * （两侧 C 都是 `1 | (w << 8) | (h << 32)`；旧注释写 24..39 是漂移，`T236` 订正）。
 * GTK4 半（`T235` P6-15 / `T252`）读 GtkPicture 的 paintable：是 GdkTexture 就
 * 取其宽高，同一打包；还没装图 / 不是纹理时低 1 位 0。
 * -1 = 句柄不指图像控件（kind 记号不是 16）。 */
int64_t moonui_native_image_probe(moonui_ptr c);

/* 托盘当下长什么样（`T91⑥` 的判据）：位打包，低 8 位是三个存在位
 * （bit0 = NSStatusItem 建起来了、bit1 = 图标真装在按钮上、bit2 = 菜单真挂上去了），
 * 8..23 位 = 顶层菜单项数（没挂菜单时 0）。
 * 托盘是进程级单例，不进句柄表，所以这里没有入参；没初始化时返回 0。
 * Windows 半（`T91⑥`）同字段读自己的 NOTIFYICONDATAW 副本（Shell_NotifyIcon
 * 没有"读回来"的口子），并多打包两项定宽截断的复核口：24..31 位 =
 * szInfoTitle 的字符数（上限 63+终止符）、32..39 位 = szInfo 的字符数
 * （上限 255+终止符）——mac 半这两段恒 0。
 * GTK4 半（`T494`）同字段读 StatusNotifierItem 的状态：bit0 = 已注册到
 * `org.kde.StatusNotifierWatcher`、bit1 = IconPixmap 装上了、bit2 = dbusmenu
 * 树挂上了；8..23 位同样是顶层项数。非 KDE/没有 watcher 时恒 0。 */
int64_t moonui_native_tray_probe(void);

/* 派发托盘菜单第 index 项的选中（`T91⑥` 的"点一下"那半，mac 半）。
 *
 * `performActionForItemAtIndex:` 走 item 自己的 target/action → Core 的
 * `bar.click` 语义，与用户点中这一项同一条路，只是不经过菜单弹窗：真弹窗
 * （`performClick:` + 追踪循环）在并行测试里会挂死（moon 把同一可执行里的测试
 * 分发到多线程，而菜单追踪是主线程的模态循环），那半退回人手一次。
 * 返回码：0 = 派发过（项被禁用/是分隔符时不出回调）；-1 = 没有状态项或它没挂
 * 菜单；-2 = index 越界；-3 = 还没初始化。只 mac 有：Windows 的
 * Shell_NotifyIcon 没有等价入口（真实点击靠 WM_CONTEXTMENU / NIN_SELECT，
 * 欠账同 `T91⑥` 的 Win 侧）。 */
int moonui_native_click_tray_item(int index);

/* 等价于"用户在窗口客户区 (x, y) 处捏了一下（`T100`）"：三支投递各对应
 * AppKit 的一个手势回调（`magnifyWithEvent:` / `rotateWithEvent:` /
 * `swipeWithEvent:`）。mac 投"派发之后"的那一段（真 NSEvent 造不出来）；
 * Windows 半（`T106`）没有这条路：WM_GESTURE 合成不进去（SendMessageW/
 * PostMessageW 都被 user32 拒收、返回 0 且窗口过程一无所知，最小窗口
 * 2026-10-22 量过），所以 magnify/rotate 投"解析之后"的那一段——先把
 * value_micro 累成 GID_ZOOM/GID_ROTATE 的 ullArguments 原始口径（×65536
 * / 1/100 度，产品换算的逆运算）再直接进产品解析入口，定点换算、累计账、
 * 命中归属、四样读回全条被跑过，只有 GetGestureInfo 那只真句柄（真手指
 * 才有）留给人手验证；swipe 在 Win32 没有对应物，直走 dispatch 只验共享层
 * 翻译。
 *
 * 投的不是真 NSEvent——AppKit 没有公开入口造 gesture 事件
 * （`otherEventWithType:` 不收这三个类型、`CGEvent` 也没有对应类型），
 * 所以这三支投的是"监听处理器算完之后的那一步"：与监听共用同一个
 * `moonui_native_gesture_dispatch`，于是命中反查、四样读回、闭包过 C 帧、
 * MoonBit 翻译、Core 派发都在断言里，只有"AppKit 会不会真把事件交给本地
 * 监听"这一格退回人手一次（adapter.h 手势段注记了口径）。
 *
 * value 对 magnify 是**相对增量**（1 + d，与 `NSEvent.magnification` 同义）、
 * 对 rotate 是**角度**（与 `NSEvent.rotation` 同义——换算成弧度的
 * `moonui_native_rad_of_deg` 与产品路径共用同一个函数，于是"只换一次、换的
 * 方向对"被断言钉住）；swipe 忽略它（方向走 direction）。坐标口径同
 * click_button_in_window（客户区左上原点、物理像素）。
 * 返回 0 = 已派发；-1 造不出/编码失败，-2 找不到窗口，-3 点在客户区外。 */
int moonui_native_magnify_in_window(const char *title, int title_len, int x, int y,
                                    int64_t value_micro, int phase);
int moonui_native_rotate_in_window(const char *title, int title_len, int x, int y,
                                   int64_t value_micro, int phase);
int moonui_native_swipe_in_window(const char *title, int title_len, int x, int y,
                                  int direction);

/* 自定义绘制面的像素探针（`T101`）：读窗口标题命中的那只 **Custom 视图**的
 * layer.contents（present 贴上来的那张 CGImage）在 (x, y) 处的像素。
 *
 * 为什么读 layer 而不是重放一遍清单：present 之后这块面唯一的事实就是图层里
 * 那张位图——它就是 begin_frame 开出来的缓冲区本身。重放只能证明清单对，
 * 证明不了"位图真贴到了这只 view 上"。代价写明：它证明"我们的图层里有这些
 * 像素"，不证明"合成器把它们扫到了屏幕上"（那要真人看，与托盘真弹窗同档）。
 *
 * 坐标口径同 click_button_in_window（客户区左上原点、物理像素）；点在这块面
 * 的矩形内才读得到。返回 0xRRGGBBAA（预乘、255 不透明时就是原色）；
 * -1 找不到窗口 / 编码失败，-2 这一处不是自定义绘制面（含空白与别的控件），
 * -3 面在但还没 present 过（图层没内容）。`T111` 起 Windows 同形（读画布帧）。
 * GTK4 半（`T235` P6-15 / `T252`）恒 -1：GSK 没有公开的逐控件像素读回入口
 * （`-1` 在本平台表示"问不到"，不是"这块面不存在"）。 */
int64_t moonui_native_custom_probe(const char *title, int title_len, int x, int y);

/* 自绘面「补底」的像素探针（脚手架，`T311` 那条的判据）。**只 Windows 有**
 * （mac 的图层本来就按 alpha 与底下那块视图合成，没有"补底"这一步要验）。
 *
 * 读的是**合成之后**那块面显示出来的色，不是画布帧：自己开一张填满洋红哨兵
 * 的位图、把 `WM_PRINTCLIENT` 打给这块面，再取 (x,y) 那一点。为什么不能直接
 * 取屏幕——屏幕这块原本是什么由环境决定（桌面、背后的窗口），2026-11-17 那个
 * bug 的现场正是"背后窗口的一张快照"，拿屏幕当期望值等于把别人的界面写进判据。
 *
 * 与 `moonui_native_custom_probe` 配对使用才有区分力：那条读画布帧（可以整块
 * 透明，判据期望 0），这条读合成结果（应当是底下那块 Panel 的底色）。
 *
 * 坐标口径同 click_button_in_window（客户区左上原点、物理像素）。返回
 * 0xRRGGBB；-1 找不到窗口 / -2 这一处不是自绘面 / -3 取图失败。读回 `0xFF00FF`
 * 就是"哨兵没被盖掉"，即补底没发生。 */
int64_t moonui_native_custom_under_probe(const char *title, int title_len, int x,
                                         int y);

/* Core 声明的焦点链（§48-16 的 `T29` 第二格，`T66`）：整份替换，一次一整棵树。
 * `ids` 是空格分隔的十进制 owner 指针（MoonBit 的 FFI 过不来数组，文本序列化，
 * 菜单树同一招）；空串 = 清空这只窗口的链。之后这只窗口的 Tab 遍历按链走
 * （Shift 反向、链尾回链头），不再跟 z-order——含 Stack 的树里两者分道。
 * 事件流不动：Core 照旧在按下那一刻的持有者身上看到 KeyDown/KeyUp。
 * 返回 0 = 收下，-1 = 窗口不真（Windows：不在登记表；mac：换不出 NSWindow），
 * -2 = 链里有 owner 换不出控件（mac 侧独有，整份丢弃不半推），-3 = 文本解析失败。
 * 两侧的接线法各按平台：Windows 在键盘钩子里拦 VK_TAB 按链 SetFocus；mac 把
 * 声明序装进每只 view 的 nextKeyView 接成环（关掉 autorecalc 让它不被 AppKit
 * 重算盖掉），空串在 Windows 清回 z-order 序、在 mac 交还 autorecalc。 */
int moonui_native_set_focus_chain(moonui_ptr window, const char *ids, int ids_len);

/* ---- worker 与跨线程投递（`T85①`，§27 / §47 风险 3）----
 *
 * §27 的任务队列住在 MoonBit 侧（Core 的 `App.posted`），只被 UI 线程碰；跨线程
 * 的收口是**这条 ABI**：worker 线程跑完任务闭包后，C 把落地闭包投回主线程，主
 * 循环泵消息时（Win32 的 WM_APP 由 GetMessage/PeekMessage 取出、Cocoa 的主队列
 * block 由 nextEventMatchingMask 的 runloop 泵运走、GTK4 半的 idle 源由
 * g_main_context_iteration 每圈取走）落地回调在 **UI 线程**执行——
 * 落地动作是 MoonBit 侧的 `app.post(...)`，于是外来投递经投递原语变成了 UI 线程
 * 投递，队列依旧无锁（§47 风险 3 的记账：不加锁，靠投递原语收口）。
 *
 * worker 为什么不是 MoonBit 侧一条（`T18` 的形状判据）：MoonBit 侧没有线程 API，
 * native 运行时也没有跨线程形态的文档承诺——所以 worker 是平台线程（mac 半
 * pthread_create 一小段、Win32 半 CreateThread 一小段、GTK4 半同样 pthread_create
 * 一小段，三份 C 同形各一遍），线程
 * 起不来时零分叉地失败。跨线程调用 MoonBit 闭包走 FuncRef+closure trampoline
 * （tests/ffi 的 store_callback 那套 incref 看守），"闭包跨线程回来仍是活体"与
 * "跨线程 decref"都由 2026-10-15 的 pthread 探针在本工具链（moon 0.1.20261012）
 * 上钉过；引用回收统一在接收侧（worker 只 decref work 闭包自己那份），不新增
 * 并发回收形态。
 *
 * 两支闭包的契约：
 *   - work 闭包在 worker 线程执行，**不许 raise**（异常跨 C 帧未定义——控件回调
 *     那几条同一条纪律），worker 侧失败由调用方在闭包内部兜住；
 *   - land 闭包在 UI 线程执行，同样不许 raise，它的职责只是落地（MoonBit 侧把
 *     `land` 排进 §27 的任务队列，任务本体失败仍走既有语义——run_posted 的 raise
 *     结束循环），不许在原生回调栈里直接碰控件树；
 *   - work 必须返回（不返回 = 线程与两份引用一起泄漏），一次投递一次线程。
 * 返回 0 = 线程起了（落地一定会发生或进程退出）；-1 = 参数残缺或线程起不来，
 * 什么都没发生。 */
int moonui_native_worker_run(moonui_closure_fn work_call, void *work_closure,
                      moonui_closure_fn land_call, void *land_closure);

/* ---- 输入法组合事件源（`T85②`，§32 的组合相位通知）----
 *
 * 形状沿进程级键盘监听那套：**监听进程一份**（组合相位一次只属于焦点所在的
 * 一只文本控件，按控件乘槽位没有收益），通知不带内容，相位/target/组合串三样
 * 当场读回——快照在调闭包之前写好、闭包返回之后没人再动，一次通知配一次读。
 *
 * 相位编码：0 = 组合开始、1 = 组合进行、2 = 组合结束。开始通知**不带组合串**
 * （与 Win32 的 WM_IME_STARTCOMPOSITION 对齐——它同样不带内容；mac 半从标记串
 * 从无到有的切换沿推这条，串跟在同一条序列的下一条通知上）；进行通知携带当下
 * 的组合串（mac 半是 field editor 标记串的子串，Win32 半是 WM_IME_COMPOSITION
 * 的 GCS_COMPSTR）；结束通知不带组合串（上屏的全文随既有文本变化通道走，即
 * §32 的原生红利，Core 收 `Input`）。组合中的 target 是正在组合的那只我们的
 * 文本控件，反查不到（已销毁、或焦点不在我们的控件上）报 0，MoonBit 侧据此
 * 丢弃——悬垂组合命中死控件由句柄表的 generation 自动挡住（`T49`/`T57`）。
 *
 * 覆盖三类文本控件：单行（TextInput）、密码（PasswordInput）、多行
 * （MultilineEntry，`T90④` 补的那一半）。Core 侧三类走同一个安装入口
 * （`NativeBackend::install_ime`），两边 C 只是"编辑视图从哪儿取"不同：单行/
 * 密码是窗口的共享 field editor，多行是容器自己的 NSTextView。
 *
 * 平台分法见两份实现：mac 半从文本视图的标记串（NSTextView.markedRange）
 * 在选择区通知上取样推相位（`T90④` 真跑订正：`controlTextDidChange:` 在组合
 * **进行中根本不发**，而编辑/选择区那几轮通知里只有选择区的最后一轮能读到新的
 * 标记区间；"结束"另走一拍——输入法替换标记串时会先 unmark，同一批通知里读到
 * 的永远是中间态，所以文本变化只记一笔待定、由下一拍判定仍无标记才算收尾）；
 * Win32 半在创建文本控件时换上子类过程（单行/密码在 native_widget_new、
 * 多行在自己的创建入口，`T90④` 补的），把
 * WM_IME_STARTCOMPOSITION / WM_IME_COMPOSITION / WM_IME_ENDCOMPOSITION 从焦点
 * EDIT 的窗口过程里分流出来（组合消息进的是焦点窗口的过程，顶层窗口过程
 * 看不见它们；ES_MULTILINE 的 EDIT 照样收这三类，子类过程不用分叉）。读组合串要过 IMM 的 ImmGetCompositionStringW，链接时那侧要补
 * -limm32（`T85②` 的 Windows 真跑欠账一并挂）。
 *
 * **GTK4 半（`T235 P6-13` / `T251`）从控件自己的 IM context 旁听**：GTK4 删掉了
 * GTK3 的 `gtk_editable_get_im_context`，`gtk_editable_set_input_interceptor` 又
 * 是 4.24 才有的；但 4.0 起有两条公开 API 能取出控件正在用的那份
 * `GtkIMContext`——`gtk_widget_observe_controllers()` 枚举控件挂着的 controller，
 * 其中 `GTK_IS_EVENT_CONTROLLER_KEY` 的那只的
 * `gtk_event_controller_key_get_im_context()` 就是它。单行 / 密码的编辑视图是
 * GtkEntry / GtkPasswordEntry 内部的 GtkText（经 `gtk_editable_get_delegate()`
 * 取到），多行就是 GtkTextView 自己。接线只是 `g_signal_connect` 旁听
 * `preedit-start` / `preedit-changed` / `preedit-end` / `commit`，不换、不新挂
 * context，按键归属仍是 GTK 自己；相位语义（开始不带串、进行带串、同串去重、
 * 结束只发一次）对齐 mac 半。真 GTK 信号驱动判据见 canvas-pixel 闸的 P6-14 组；
 * ibus / fcitx5 真输入法在组合中途的行为仍待 Linux 真机复验（`T251` 余项）。
 * on_ime 仍回 0（不是 -1）：文本控件建的时候就装这份监听，负码会被 Core 译成
 * 建控件失败，Linux 上所有输入框都建不出来。 */
/* 装那份进程级组合监听。0 = 装上了（重复调用只换回调，监听还是那一份）；
 * -1 = 槽位用满。 */
int moonui_native_on_ime(moonui_closure_fn fn, void *closure);
/* 组合当下的 target：正在组合的那只我们的文本控件；反查不到报 0。 */
moonui_ptr moonui_native_ime_target(void);
/* 组合相位，见上面那套编码。 */
int moonui_native_ime_phase(void);
/* 当下的组合串，UTF-8。开始/结束通知是空 bytes，进行通知是标记串子串。 */
moonbit_bytes_t moonui_native_ime_text(void);

/* ---- 控件级右键上下文菜单（`T86①`）----
 * 与 `moonui_set_menu_bar` 共用打包/派发底座：整棵树打包成同一段字节传进来
 * （布局见菜单栏那段，一字不差），读坏报 -1、旧状态一动不动。展示在鼠标当下
 * 的位置（右键按到的那只控件上方——上下文菜单的标准位置就是按下点），展示
 * 这一步同步阻塞：mac 半 `popUpMenuPositioningItem:`、Windows 半
 * `TrackPopupMenuEx(TPM_RETURNCMD|TPM_NONOTIFY)`，用户选完或点空白才返回，
 * 所以选中的解析发生在同步嵌套循环内——点击回调按菜单栏同一个签名
 * （`moonui_closure_id_fn`）带 Core 的条目 id 报回来，勾选态的更新照 §25 的
 * 契约改在 Core（`MenuBar::click` 那一条），回调里的异常由闭包内部兜住
 * （异常跨 C 帧未定义，worker 同一条纪律）。
 * 两处与本头既有条目的刻意不同，都记在这里：①上下文菜单的选中不回流成事件
 * 队列（菜单栏的选中沿 `moonui_on_key` 那批的 Event 契约走 MenuSelect），
 * 因为它的条目不属于安装的菜单栏、MenuSelect 的按菜单栏路由接不住它们——
 * 同步解析的语义沿 T22 现账；②点击后的勾选态**不回推原生**：弹窗是一次性的，
 * 下一次展示按 Core 的新快照画（菜单栏的勾选回推走 `moonui_menu_item_set_checked`，
 * 因为它的条目常驻屏幕）。回调是进程一份的独立槽位，与菜单栏那份互不覆盖。
 * 返回码两边同一套：0 = 弹过（用户选了或点了空白关掉）；-1 = 树不合法；
 * -2 = 没有可以弹菜单的窗口（mac 连 keyWindow 都没有 / Windows 没有活窗口）。 */
int moonui_native_show_context_menu(const char *tree, int tree_len,
                            moonui_closure_id_fn fn, void *closure);

/* 上下文菜单的替按（`T91①` Windows 半的自动化入口，mac 半的
 * `auto_pick_context_menu` 同一判据位；真显那半由 owner 人手一次）。
 * 在弹出**之前**武装：Sleep(ms) 后找本进程的 #32768 菜单窗，
 * GetMenuItemRect 量第 index 项，把一对 WM_LBUTTONDOWN/UP Post 进菜单窗——
 * TrackPopupMenuEx 的模态循环取到的正是投递消息，选中按 TPM_RETURNCMD 的
 * 同步路径当场回流。返回 0 = 已武装；-1 = 装备失败。 */
int moonui_native_auto_pick_context_menu(int ms, int index);

/* ---- 窗口态（`T86②`）----
 * 两条 setter 加一条读回。语义两边都是"只在差异上动"：mac 半
 * miniaturize:/zoom:、Windows 半 ShowWindow 的 SW_ 系列，它们本身是开关型
 * 动作（zoom 字面义就是 toggle），先问当下态、真的要变才调——程序重发同一条
 * 意图不让窗口抖一下。恢复那半各走各的恢复路径（deminiaturize:/SW_RESTORE），
 * "进最大化之前是什么样"由窗口系统自己记着，这层不存第二份前置状态。
 * 读回打包成位：bit0 = 最小化（mac 的 isMiniaturized、Win32 的 IsIconic）、
 * bit1 = 最大化（isZoomed/IsZoomed）。读回口径是"读当下态"而非推送式——
 * 批三的窗口持久化（`T86⑦`）要的是"存档时刻窗口是什么态"，问一次拿一份
 * 快照正合适；原生层是唯一事实来源，MoonBit 侧不缓存。Windows 半照这一批的
 * 口径只到 mingw 语法闸门，真跑欠账挂报告。 */
void moonui_native_window_set_minimized(moonui_ptr w, int minimized);
void moonui_native_window_set_maximized(moonui_ptr w, int maximized);
int moonui_native_window_state(moonui_ptr w);

/* ---- 文件拖入（`T86③` 第一期档案）----
 * 只做"外部文件拖入"这一档（形状判据"拖入文件路径事件"），控件间拖动与
 * 数据格式打包是第二期的账（`T86③` 分期）。形状沿键盘/鼠标/组合那套共同
 * 约定：监听进程一份、通知不带内容、target/paths 当场读回——快照在调闭包
 * 之前写好、闭包返回之后没人再动，一次通知配一次读。
 * mac 半是 NSDraggingDestination：窗口自己接文件 URL 的拖入（没有更深的 view
 * 认文件 URL 时拖拽递退到窗口这一层），拖进来的路径数组原样打包成一段字节：
 *   paths = i32 count, count × (i32 字节数, UTF-8 内容)（整数一律小端 i32，
 *   与菜单树同一套 "i32 长度 + 内容"）
 * Windows 半（2026-10-22 owner 裁决）走 DragAcceptFiles/WM_DROPFILES 的便宜
 * 路径——第一期范围"只做外部文件拖入"正好是它的全部语义；IDropTarget 的
 * DoP/DragOver 协议与格式协商仍是第二期的账。建窗即 DragAcceptFiles(TRUE)，
 * WM_DROPFILES 在顶层窗口过程里解 DragQueryFileW、按同一套布局打包。
 * 已知边界记在这里：编辑中的文本控件上方拖拽可能被 field editor 拦住
 * （NSTextView 自己实现了拖拽 destination），真拖验证欠账挂在 `T86③` 的
 * 报告里。 */
int moonui_native_on_file_drop(moonui_closure_fn fn, void *closure);
/* 接住拖入的那只"我们的窗口"，反查不到（另一个进程的窗口）报 0，MoonBit 侧
 * 据此丢弃整条事件。 */
moonui_ptr moonui_native_file_drop_target(void);
/* 拖入的路径数组，按上面的打包布局。空 bytes = 没有路径（反查不到 target 的
 * 那一条本来就不该产事件，这里是双保险）。 */
moonbit_bytes_t moonui_native_file_drop_paths(void);

/* ---- 图像控件与资源加载（`T86⑤`）----
 * 开工决策（记在 TODO `T86⑤`）：解码归平台（mac 半 NSImage 的两条 initWith、
 * Windows 半 WIC 解码到 HBITMAP），不走纯 MoonBit 解码器——MoonBit 侧 inflate
 * 是一整块新地基，平台解码 mac 半二十行，§15 零分叉优先在这里让位；绘制归
 * 原生 Image view（mac 半 NSImageView、Windows 半 SS_BITMAP 的 STATIC 只到
 * mingw 语法闸门），MoonBit 侧零解码、平台侧零自绘。
 * kind 编码：Image = 16，进 `moonui_widget_new` 的通用构造（构造参数只有文案，
 * 图像控件的文案恒空）。两条加载通道都是**整源替换**：后一次调用覆盖前一次，
 * 没有"清空图像源"的第三条（装空路径/空数据按解码失败报 -1）。
 * 返回码两边同一套：0 = 装上了；-1 = 解码失败（路径不存在、数据不是平台认得
 * 的编码格式，§33 的调用方错）；-2 = 句柄不指图像控件（kind 记号不是 16）。 */
int moonui_native_image_set_path(moonui_ptr c, const char *path, int path_len);
int moonui_native_image_set_data(moonui_ptr c, const char *data, int data_len);

/* 设图像的适配模式（`T338`）。`fit` 是 Core `Fit::code()` 的码——对齐
 * GdkContentFit 的枚举序：0 = Fill（两轴拉伸铺满）、1 = Contain（等比装下）、
 * 2 = Cover（等比铺满裁切）、3 = ScaleDown（只缩不放）。返回 0 = 装上了；
 * -1 = 该模式平台不支持（mac 的 NSImageView 没有 Cover 的对应物；Windows 的
 * STATIC + SS_BITMAP 没有任何缩放分支，全族缺席）；-2 = 句柄不指 Image 控件。
 * 缺席是**显式契约**不是没做完：Core 侧译成 OperationFailed，应用按平台探测
 * （装一次看报不报错），不按平台分叉调用面。
 *
 * 各半映射：mac → NSImageView.imageScaling（Fill=NSImageScaleAxesIndependently、
 * Contain=NSImageScaleProportionallyUpOrDown、ScaleDown=
 * NSImageScaleProportionallyDown；Cover 没有对应物，回 -1）。GTK 半恒 -1：
 * 映射本体是一行（GdkContentFit 四值一一对应），但那是 4.8 的 API，sysroot
 * 闸的 GDK_VERSION_MAX_ALLOWED=4.6 抓一切新 API——等抬最低口径的裁决再接；
 * Windows 半恒 -1（STATIC 无缩放分支）。 */
int moonui_native_image_set_fit(moonui_ptr c, int fit);

/* ---- 系统托盘与通知（`T86⑥`）----
 * 托盘是进程级单例（一个应用一只 NSStatusItem / 一只 NOTIFYICONDATAW /
 * 一只 StatusNotifierItem），不进
 * 句柄表：装一只托盘一个 MoonUI 句柄都不建，与剪贴板/对话框同一条理由。图标
 * 参数沿 `moonui_set_app_icon` 的 stem 约定（mac 半补 ".png" 画在状态条上、
 * Windows 半补 ".ico" 走 LoadImageW、Linux 半补 ".png" 缩成 32×32 写
 * IconPixmap）。菜单沿 `moonui_set_menu_bar` 同一份
 * 打包树建（共用读游标/填充底座），可点项指向托盘自己的回调槽位（独立于
 * 菜单栏与上下文菜单那两份）：mac 半 AppKit 点击自动弹（同步阻塞）、Windows
 * 半 park 窗口收托盘回调消息的左键抬起弹（TPM_RETURNCMD）、Linux 半走
 * `com.canonical.dbusmenu`（`ItemIsMenu=true`，左键由桌面壳弹菜单，
 * `Event(clicked)` 回 MoonBit 闭包）。选中的解析同
 * `moonui_show_context_menu`：同步嵌套循环内、勾选态不回推（下一次装树照新
 * 快照画），缺席的理由与那条一致。
 * 图标这条先装也行（起 NSStatusItem / 注册 SNI）、菜单这条先装也行（空图标
 * 的菜单托盘照在，图标随后补）。
 * 通知走现代的 UNUserNotificationCenter（NSUserNotification 自 10.14 起已
 * 废弃，查证记在 `T86⑥` 的报告里）。通知中心只对打进 bundle 的应用有连接：
 * 无 bundle 的进程（CLI、测试二进制）问 bundleIdentifier 就返回 -3，不做无
 * 把握的投递。授权是异步请求（第一版不等待、不挂点击动作——点击动作欠账），
 * add 那一发照投，未授权的那次失败由 completion 吞掉：投递是异步的，返回码
 * 只表达"投递请求交出去了"。Windows 半是 NIF_INFO 气球（NIM_MODIFY 的
 * szInfoTitle/szInfo，定宽就地截断），气球的载体就是托盘图标，没装过托盘报
 * -1；这半照这一批的口径只到 mingw 语法闸门。Linux 半没有可挂的通知中心
 * （不建 GtkApplication），通知恒 -3。
 * 返回码三边同一套：0 = 装上了 / 投递请求交出去了；-1 = 图标读不出来 /
 * 树不合法 / 文案没能交给系统（含没托盘）；-2 = 还没初始化；-3 = 通知在这个
 * 进程形态下不可用（无 bundle）。 */
int moonui_native_tray_set_icon(const char *name, int name_len);
int moonui_native_tray_set_menu(const char *tree, int tree_len,
                        moonui_closure_id_fn fn, void *closure);
int moonui_native_notify(const char *title, int title_len, const char *body,
                 int body_len);

/* ---- 音频（lunamusic，`DESIGN.md examples/lunamusic` C-04；
 * 解码与元数据解析都归原生层，MoonBit 侧零解码——与 Image 的 T86⑤ 先例同形。
 * 一次只装一首歌：播放器是进程级单例，load 新歌即换掉旧的。
 * mac 半 2026-10-18 起是 **AVAudioEngine**（AVAudioPlayerNode → AVAudioUnitEQ
 * → mainMixerNode），因为均衡器与频谱都要挂在链路上，AVAudioPlayer 是黑盒，
 * 给不出这两样；Ogg Vorbis 是例外——AVFoundation 不认 Ogg 容器，mac 半对
 * ogg 退到 vendored 的 stb_vorbis（backends/native-common/third-party/，
 * `T166`）：装载整文件解成 PCM buffer 一次驻留，探针读 info + Vorbis comment，
 * 打包布局与下面探针段完全同一份。Windows 半（Media Foundation）只有播放
 * 这一段（FP4 的档），均衡器与频谱在那侧恒为空实现（见下面那两段的注释）。
 * 返回码统一：0 = 成功；-1 = 参数残缺/没装歌；-2 = 底层调用失败
 * （文件打不开、解码不了——调用方退回文件名兜底，DESIGN.md C-10 风险 4）；
 * -3 = 本平台未实现。
 *
 * 读 -3 的是**应用壳**，不是框架：framework 那两层（backends/native-common 的
 * ffi.mbt / backend.mbt）只把码原样递出去，UiError 与 Backend trait 都不认识
 * 音频返回码。壳里的 audio_load_error / audio_play_error
 * （examples/lunamusic-shell/shell.mbt）把 load / play / unpause 的 -3 映射成
 * AudioError::Unsupported，其余非零维持 LoadFailed / PlayFailed——会抛的就这三
 * 个入口：trait 里 pause / stop / seek / set_volume / set_rate / set_track_gain /
 * on_finished / on_primed_start / prime_next / eq_apply 一律不 raise，码在壳里
 * `let _ =` 丢掉（loudness_start 也同一处理，它不在 trait 里、只在壳的后台分析
 * 排队那一处调），未实现的平台上它们回 -3 也不出声（`T326` 之后 Windows 只剩
 * `set_rate` 与 EQ / 频谱 / 响度那几档如此，见本节末）。Player 再按 Unsupported 这一
 * 档一次止损（不逐首重试整队列），状态行说「本平台还没接音频」（`T38` 的错误码
 * 那一半，判据在 examples/lunamusic-shell/shell_wbtest.mbt 与
 * examples/lunamusic/lunamusic_wbtest.mbt）。
 *
 * 下面这几条是**刻意**的静默降级，不是漏读——加了新码表判据时别把它们一起卷进来：
 * 媒体键与 now-playing（moonui_native_media_keys_set / _now_playing_set：注册不上
 * 就是"这侧没有耳机线控"，用户没主动要什么，没有可说的话）；set_rate（菜单项照旧
 * 能点、只是不起作用，弹"不支持"比一颗菜单项该有的分量重）；prime / prime_clear
 * （无缝衔接是加分项，链不上退"播完回调→load→play"老路，听感只差一个气口）；
 * loudness_start（响度测不出就恒挂 0 dB 直通，归一化照旧开关）；输出设备切换
 * output_set（失败静默，菜单勾留在原处，UI 侧拿 output_current 重读即真）；
 * EQ 与频谱（读回侧用 0 表达"没有"：eq_band_count 返 0 = 这侧没有 EQ，level 返
 * 0 = 没有读数，UI 据此不画假滑块，所以 eq_set_band / eq_set_enabled 那两发的
 * -3 本来就没人需要区分）。探针 audio_probe 也不在这个口径里：它的"读不出"用
 * **空包**表达，MoonBit 侧退 Track::from_path 的文件名兜底。
 * mac 半的 audio_load 里也写着两处 -3（moonui_ae_ensure() 失败那一支，
 * adapter_native.m），但**今天发不出来**：ensure 两条 return 都是 0（建图本身
 * 不返回失败），所以那两处是死枝——mac 的"文件读不出"实测恒为 -2。真码按平台
 * 各钉各的（`T18` 口径），别把这张码表当成两侧都会走满。
 *
 * `T326`（2026-11-19）：**Windows 半不再是空桩**。`load / play / pause / stop /
 * position / duration / seek / set_volume / is_playing / on_finished` 已用
 * Media Foundation（解码）+ WASAPI（输出）接成真实现，所以 `audio_load` 在
 * Windows 上回 0 或 -2（打不开 / 解不了），不再是 -3。仍欠的两档：`set_rate`
 * 回 -3（速率要重采样，留给后面）；ogg 能不能播取决于系统解码器有没有装
 * `stb_vorbis` 那条替代路径（见 `backends/native-windows/fixtures/README.md`）。
 *
 * `T326` 补记（2026-11-20）：Windows 的 `audio_play` 多一档 **-4**——「这台机器
 * 没有可用的输出端点」（无声卡的 CI runner、音频服务没起、端点被独占）。
 * 解码照旧成功、时长照旧读得出，只是放不出声；把它和 -2（文件打不开/解不了）
 * 混成一个码，判据在 CI 上就分不清"机器没扬声器"和"解码坏了"。壳里 -4 与 -2
 * 同落 `PlayFailed`（`audio_play_error` 只特判 -3），消费侧不用动。 */
int     moonui_native_audio_load(const char *path, int len);
int     moonui_native_audio_play(void);
int     moonui_native_audio_pause(void);
int     moonui_native_audio_stop(void);      /* 停并卸载 */
int64_t moonui_native_audio_position_ms(void);
int64_t moonui_native_audio_duration_ms(void); /* 没装歌/读不出返 -1 */
int     moonui_native_audio_seek_ms(int64_t ms);
int     moonui_native_audio_set_volume(int permille); /* 0..1000 */
int     moonui_native_audio_is_playing(void);   /* 0/1；没装歌 0 */

/* 播放速率（`T171`）：千分位，1000 = 原速，0 = 读回当前值而**不改**。
 * 与音量同一个单位口径（复用 `permille` 这个既有形状，不新开一种"倍速浮点"）。
 * 夹在 250..4000（0.25x..4x）：再慢只剩噪声、再快听不清词，两个边界都是产品
 * 判断而不是技术限制（`AVAudioUnitTimePitch` 允许 1/32..32）。
 *
 * 保音高：mac 半插 `AVAudioUnitTimePitch`（node → timePitch → EQ → mixer），
 * 2 倍速下人声不变调——这不是"加快播放"而是"重采样播放"，两者听感差很远。
 * 没装歌时设进去也记着（下一首按同一速率起），不算错。
 * 未实现的一侧（Windows，与上面几条同一批空桩）返 -3、读回恒 1000。 */
int     moonui_native_audio_set_rate(int permille);
int     moonui_native_audio_rate(void);         /* 读回千分位；未实现 1000 */

/* 自然播完回调（不含手动 stop/pause）。回调投回 **UI 线程** 执行（worker 的
 * T85① 同一条投递纪律：跨线程闭包 incref/decref 配对，投递原语收口）；重复
 * 调用只换回调（旧闭包 decref）。传 fn = NULL 撤回调。返回 0 = 收下。 */
int moonui_native_audio_on_finished(moonui_closure_fn fn, void *closure);
/* 撤播完回调（等价 on_finished(NULL)——MoonBit 侧传不出 NULL 闭包，单开一条）。 */
int moonui_native_audio_clear_on_finished(void);
/* 无缝播放（`T168`）：EOS 之前把下一文件的段 scheduleSegment/scheduleBuffer
 * 串在当前段后面（同一 player 节点），EOS 一到渲染线程自己续上——不经
 * 「播完回调→load→play」，衔接处听不出间隙。
 *
 * prime：预排下一曲。返回 0 = 链上了；-1 = 没在播（链不上）/当前段已到尾；
 * -2 = 文件打不开；-3 = 格式与当前曲不一致（跨采样率/声道数的换轨 v1 不
 * 做）。失败调用方退现行路径，行为与未预排完全一致。撤预排用 prime_clear；
 * 已链上的段没有单段移除，撤 = 整条重排当前段把它挤掉。
 * on_primed：handoff 回调——预排曲真正开始出声（当前段 EOS）时触发一次，
 * 与 on_finished 互斥（链着预排的 EOS 不再发"播完"）。触发时引擎已经接上：
 * 位置归零、播着不变、时长已换成预排曲的，MoonBit 侧只推进「当前曲」指针，
 * 不 load 不 play。闭包纪律与 on_finished 同一条（incref/decref 配对、
 * 主队列投递）。mac 半才有真实现；Windows 空桩 -3，调用方静默退老路。 */
int moonui_native_audio_prime(const char *path, int len);
int moonui_native_audio_prime_clear(void);
int moonui_native_audio_on_primed(moonui_closure_fn fn, void *closure);
int moonui_native_audio_clear_on_primed(void);

/* ---- 音量归一化（`T170`；lunamusic）----
 * 响度：按 ITU-R BS.1770-4 / EBU R128 测整曲综合响度（integrated，
 * K 加权双滤波 + 400ms 块 + 绝对门 -70 LUFS/相对门 -10 LU 双门控）。
 * loudness_start 把分析派到**后台串行队列**（MoonBit 单线程 UI，同步探针
 * 会卡 UI），测完经 on_loudness 回调投回主队列，milli-LUFS 从 id 参数进来；
 * 测不出（打不开/短于 400ms/全静音）回 **0 哨兵**——合法测值恒为负（满幅
 * 立体声正弦也只有 -691 milli-LUFS），0 撞不上。回调没挂上时 start 返 -1
 * 不开工。on_loudness 闭包纪律与 on_finished 同一条（Some 挂/None 撤、
 * incref/decref 配对、主队列投递）。
 * gain：播放链 eq 之后的专用高搁架级（拐点 20Hz，人耳不可闻，以上近乎
 * 平直），milli-dB 口径夹 ±12000，0 = 直通。换歌时 C 半自动归零——新曲的
 * 增益由调用方按开关与测值现算现挂，normalize off = 直通才成立。
 * mac 半真实现；Windows 半：loudness_start 恒 -3（测不出哨兵语义）、
 * set_track_gain 直通空桩返 0、track_gain 恒 0、回调 -3。 */
int moonui_native_audio_loudness_start(const char *path, int len);
int moonui_native_audio_on_loudness(moonui_closure_id_fn fn, void *closure);
int moonui_native_audio_clear_on_loudness(void);
int moonui_native_audio_set_track_gain(int millidb);
int moonui_native_audio_track_gain(void);

/* ---- 频谱与均衡器（lunamusic 第二期；Luna那两块招牌零件）----
 * 频谱：装歌播放期间，mac 半在 mainMixerNode 的输出上装一条 1024 点 tap，
 * vDSP 实数 FFT 后按对数分成 **16 段**能量（60Hz→14kHz）。`audio_level(band)`
 * 回读该段的 0..1000 千分位；band 越界、没在播都返回 0（没在播时每读衰减
 * 15%，条子自然落回）。未实现的一侧（Windows）：band_count 记 0、level 恒 0。
 *
 * 均衡器：**10 段参量滤波**，中心频率固定在 60/170/310/600/1K/3K/6K/12K/
 * 14K/16K，增益单位 **milli-dB**（±12000 = ±12dB，0 = 平直）。预设（流行/
 * 摇滚/古典…）不做在 C 里——那是一张 MoonBit 侧的表，调这些 ABI 逐段落。
 * 未实现的一侧：`eq_band_count` 返 0，set_* 返 -3，enabled 恒 0。 */
int     moonui_native_audio_level(int band);          /* 0..1000；越界/未实现 0 */
int     moonui_native_audio_eq_band_count(void);      /* 10；未实现 0 */
int     moonui_native_audio_eq_set_band(int band, int gain_mdb);
int     moonui_native_audio_eq_band_gain(int band);   /* 读回 milli-dB */
int     moonui_native_audio_eq_set_enabled(int on);   /* 0/1；旁路开关 */
int     moonui_native_audio_eq_enabled(void);         /* 0/1 */

/* ---- 输出设备（T169，lunamusic「播放→输出设备」子菜单的底层半）----
 * 枚举：列系统全部音频输出设备的名字（小端、字节为界）：
 *   [int32 count][int32 current] 后跟 count 个 [int32 len][len 字节 UTF-8 名]
 * `current` 是**当前默认输出**在表里的下标（mac 半对 kAudioHardwareProperty
 * DefaultOutputDevice 逐项比对得出），找不到记 -1（系统没接输出等极端态）。
 * 枚举不出设备（Windows 空桩）：返回只含 [0][−1] 的 8 字节包——仍不许返 NULL
 * （同上，MoonBit 侧直接 .length()）。
 * 切换：`set(index)` 把播放引擎的输出换到表里第 index 个设备，返回 0 = 成功、
 * 1 = 下标越界、-2 = 底层切换失败、-3 = 未实现（Windows 空桩）。播放中切换的
 * 位置续接在 C 半收口（stop → 换设备 → 按现位置重排续播——与 seek 同一条
 * 路径），调用方无感；没装歌时只换设备不动引擎。 */
moonui_ptr moonui_native_audio_output_list(void);
int     moonui_native_audio_output_set(int index);

/* ---- 游戏音效（short SFX；`T384`）----
 * 播一段内存里的 WAV：游戏里的一次射击 / 爆炸 / 音阶。与上面的单轨音乐引擎
 * **分开**——SFX 允许重叠（多发同时响），每次调用独立起一个短生命周期的播放
 * 器，播完自动回收，互不打断。参数是 WAV 文件的完整字节（RIFF 头 + PCM）。
 *
 * 返回码：0 = 已起播；-1 = 参数残缺（空指针 / 长度 ≤ 0）；-2 = 底层起播失败
 * （数据不是合法 WAV / 解码不了）；-3 = 本平台未实现（Windows / Linux；游戏
 * 照常运行，只是没声）。 */
int moonui_native_sfx_play(const char *wav, int len);

/* ---- 媒体键与全局热键（`T181`，lunamusic 耳机线控/控制中心/全局快捷键）----
 * **命令码表**（媒体键与全局热键共用一张，表外静默不猜）：
 *   0 = 播放/暂停切换   1 = 下一首   2 = 上一首
 *
 * media_keys_set：装系统媒体键回调。mac 半是 MPRemoteCommandCenter 的
 * togglePlayPause/nextTrack/previousTrack 三条命令挂同一只回调，handler 投回
 * **主队列**再调 closure（不在系统调用帧里碰 MoonBit，`T85①` 同一条纪律）。
 * hotkeys_set：装全局热键。mac 半 Carbon RegisterEventHotKey，键位 **C 半写死**
 * ——⌘⌥Space / ⌘⌥← / ⌘⌥→ 分别映到命令码 0 / 2 / 1（owner 拍板，无配置 UI），
 * MoonBit 侧只收命令码。窗口不在前台也收得到。
 * 两条装法同一条闭包纪律（`moonui_closure_id_fn`）：装时 incref、换/撤 decref，
 * 重复调用换回调。返回 0 = 收下；-2 = 还没初始化；-3 = 本平台没接（Windows
 * 空桩，WM_APPCOMMAND 留 Windows 例行复验那批）。
 *
 * now_playing_set：向系统「正在播放」（mac 半 MPNowPlayingInfoCenter，控制
 * 中心/Touch Bar 那块）推当前曲目。title/artist UTF-8；duration_ms <= 0 不推
 * 时长键；playing 0/1 同时决定 PlaybackRate（1.0 / 0.0——暂停时系统据此冻结
 * 进度条）。**推送时机归 MoonBit 侧**（签名边沿，变了才推），C 只做一次性换
 * 整份字典。返回 0 = 收下；-2 = 未初始化；-3 = 本平台没接。
 *
 * 探针（真窗判据用）：拿不到真耳机/真键盘就造不出系统事件，探针直接调**已装
 * 的**回调（同样投主队列）——验"装得上、码能回来"，系统那头留给真跑。 */
int moonui_native_media_keys_set(moonui_closure_id_fn fn, void *closure);
int moonui_native_hotkeys_set(moonui_closure_id_fn fn, void *closure);
int moonui_native_now_playing_set(const char *title, int title_len,
                                  const char *artist, int artist_len,
                                  int64_t elapsed_ms, int64_t duration_ms,
                                  int playing);
int moonui_native_media_probe(int code);
int moonui_native_hotkey_probe(int code);
/* 探针第二枚（实现在 mac）：合成一枚 Carbon 事件把**注册号**灌进 handler——
 * 「注册号 0/1/2 → 命令码 0/2/1」的映射表在 handler 内部，probe 直灌命令码
 * 够不着。Windows 回 -1（没这东西），但**必须留桩**：符号在本表里，
 * `scripts/abi-symbols.sh` 按表要求两侧都有定义，缺一个就是真链接期的缺符号。 */
int moonui_native_hotkey_probe_id(int id);
/* 自定义全局热键（`T486`）：与 `hotkeys_set` 同一套闭包纪律，但**只装 chord
 * 这一枚**，不碰那三枚固定键（`hotkeys_set` 的 ⌘⌥Space/←/→ 是播放器示例的
 * 键位，截图工具不能顺手劫持）。按下时把 `code` 投给 fn。
 *
 * chord：小写、`+` 连接，形如 `cmd+shift+4` / `ctrl+alt+a`。修饰键按
 * cmd / ctrl / alt / shift 认（至少要有一个非 shift 的修饰键，否则等于劫持
 * 全局打字）；键名走 `a`..`z` / `0`..`9` / `space` / `enter` / `tab` /
 * `escape` / `backspace` / `left` / `right` / `up` / `down` / `f1`..`f12` /
 * `,` `.` `/` `;` `'` `[` `]` `-` `=` `` ` `` `\`。空串 = 撤掉当前这一枚并
 * 清回调。同一时刻只记一枚：再调先撤上一枚。
 *
 * mac：Carbon RegisterEventHotKey（注册号 200，与固定三键共用一个事件 handler，
 * 键名表按 HIToolbox 物理键码）。
 * Linux（`T495`）：GlobalShortcuts portal，**独立会话**——portal 协议规定一个
 * 会话只能 BindShortcuts 一次，所以这枚不能和固定三键挤在一起。chord 按桌面转
 * preferred-trigger：KDE 走 XDG shortcuts spec（LOGO/CTRL/ALT/SHIFT + xkb
 * keysym，`cmd` 映射到 LOGO/Super），GNOME 等走 GTK accelerator（`<Super>`/
 * `<Ctrl>`/...）。异步武装：0 = 已请求，用户授权对话框同意后才 firing；换键/
 * 撤键会关旧会话再开新会话，可能重新弹一次授权框。
 * 注意 KDE 的 portal 要求 host app id（systemd app scope + 对应 `.desktop`）：
 * 从终端直跑没有 app id，CreateSession 回 NotAllowed，本函数按 -3 返回并往
 * stderr 打 portal 原因；从桌面菜单/`.desktop` 启动才有宿主身份。
 * Windows：**缺席**（热键段整体是空桩），返回 -4。
 *
 * 返回：0 = 收下；-1 = chord 解析不出 / 没有有效修饰键；-2 = 未初始化或装不上
 * 事件 handler；-3 = 系统拒绝 / portal 或会话不可用（Linux 的"组合被占"由系统
 * 授权对话框异步裁决，这里同步拿不到）；-4 = 本平台缺席（仅 Windows）。 */
int moonui_native_hotkey_bind(moonui_closure_id_fn fn, void *closure,
                              const char *chord, int len, int code);

/* 元数据探针：不装歌、不动播放器，只读文件。返回打包字节（moonbit_bytes_t，
 * GC 回收，与字符串出参同一条约定），读不出元数据返回 **空包（0 字节）**——调用方
 * 退回文件名（DESIGN.md C-10 风险 4）。打包布局（小端、字节为界，无对齐垫）：
 *   [int32 title_len ][title_len 字节 UTF-8]
 *   [int32 artist_len][artist_len 字节 UTF-8]
 *   [int32 album_len ][album_len 字节 UTF-8]
 *   [int64 duration_ms]
 *   [int32 cover_len ][cover_len 字节 PNG]（0 = 没有封面）
 *   [int32 lyrics_len][lyrics_len 字节 UTF-8]（0 = 没有内嵌歌词，`T180`；
 *     解码侧按严格顺序读——缺了这一段整个包按坏包处理）
 * 长度全部按字节数记，字符串不补 NUL。读不出返回 **空包（0 字节）**——不许返
 * NULL：MoonBit 包装函数拿返回值直接 .length()，NULL 会在那里解引用空指针
 * 闪退（2026-10-16 选目录闪退案的修法）。mac 半走 AVAsset 的常见元数据
 * （title/artist/albumItem/artworkItem），给不了的字段长度记 0。
 * 内嵌歌词（`T180`）：AVFoundation 的 commonKey 空间**没有**歌词映射
 * （AVMetadataFormat.h 只有 Title/Artist/Album/Artwork 那二十来个），按
 * keyspace 专属键取——mp3 走 ID3 USLT（UnsynchronizedLyric）、m4a 走 iTunes
 * Lyrics（©lyr）、flac 顺手按 "vorb" keyspace 认 LYRICS/UNSYNCEDLYRICS；
 * ogg 在 stb_vorbis 分支按 Vorbis comment 键取。文本一律过 fix_tag_encoding
 * （T218 教训：编码路径必须复用）。SYLT（同步歌词）不取——stringValue 给的
 * 不是逐行文本，真要做同步内嵌得自己拆帧，等有带 SYLT 的真文件再说。 */
moonui_ptr moonui_native_audio_probe(const char *path, int len);

/* ---- 目录行走（lunamusic 第一期，DESIGN.md C-05 的扫描半）----
 * 列一个目录的**直接**子项（绝对路径数组，文件与子目录都给；调用方的
 * MoonBit 侧做白名单过滤与递归——C 只干 readdir 这一件真阻塞的事）。
 * 打包布局（小端、字节为界）：
 *   [int32 count] 后跟 count 个 [int32 len][len 字节 UTF-8 绝对路径]
 * 出参是 moonbit_bytes_t（GC 回收，与字符串出参同一条约定）；打不开的目录
 * 返回**空包（0 字节）**（调用方当空目录处理——扫描逐项隔离失败，不阻塞，
 * C-10 风险 4）。不许返 NULL：MoonBit 包装函数拿返回值直接 .length()，NULL
 * 会在那里解引用空指针闪退（2026-10-16 选目录闪退案的修法）。
 * 为什么住在 adapter 而不是应用的 native-stub：仓库唯一的 C 编译通道就是
 * prebuild 的两份平台 adapter（T82 起没有第二个 C 编译形态）；这项不是 GUI
 * 能力，但与音频同一批落地、同一套打包/回收约定。Windows 半 FP4 前恒 NULL。 */
moonui_ptr moonui_native_walk_dir(const char *path, int len);

/* ---- HUD 置顶窗（`T343`）----
 * 一只独立的、鼠标穿透的透明置顶窗，专门给性能读数这类"随手贴一片字"用。
 * 与自绘面分家是有意的：HUD 自己不进主窗的 z 序/重绘账，既不改主窗的帧
 * 内容，也不会把 HUD 的刷新混进被测的 FPS。
 *
 * create: x/y/w/h 是**物理像素**、屏幕坐标（左上原点）。返回句柄；平台
 *   不支持（mac/linux 第一期）或创建失败返回 0。
 * create_attached（`T349`）：应用内档。owner 是宿主窗口的原生句柄，HUD 变成
 *   它的 owned window——系统保证始终在 owner 之上，owner 最小化时一起隐藏，
 *   切到别的应用则被盖住（这才是"应用内"，区别于全局档的 TOPMOST）。
 *   corner：0=左上 1=上中 2=右上 3=左中 4=正中 5=右中 6=左下 7=下中 8=右下；
 *   dx/dy 是在该锚点上的**物理像素**偏移。位置由 owner 客户区算出，owner
 *   移动/缩放时框架自己重摆，不用调用方跟。
 * update: text 是 UTF-8，行用 '\n' 分隔；窗口按行画成半透明圆角卡片。
 *   返回 0 = 成功；-1 = 句柄无效或未实现。
 * move: 全局档是新的屏幕坐标；attached 档是相对锚点的新偏移（x/y 当 dx/dy）。
 * close: 幂等；close 之后句柄作废，不许再用。
 */
moonui_ptr moonui_native_hud_create(int x, int y, int w, int h);
moonui_ptr moonui_native_hud_create_attached(moonui_ptr owner, int corner,
                                             int dx, int dy, int w, int h);
int moonui_native_hud_update(moonui_ptr hud, const char *text, int len);
int moonui_native_hud_move(moonui_ptr hud, int x, int y);
int moonui_native_hud_close(moonui_ptr hud);

/* 本地日期（`T341`）：返回宿主本地时区的当天日期，UTF-8 的 ISO 形式
 * "YYYY-MM-DD"（零填充）。应用层（todo-native 的"今天"视图、到期判定）
 * 需要日历日期，而 `time_ms` 是开机毫秒（单调钟），换算不出日历——宁可
 * 新开一条诚实 ABI。成功返回写入的字节数；缓冲不足或平台取日期失败
 * 返回 -1（buf 首字节置 '\0'，若有缓冲）。 */
int moonui_native_local_date(char *buf, int cap);
/* 本地日期 + 时刻（`T432`）：本地时区的 "YYYY-MM-DD_HH-MM-SS"（零填充、24 小时）。
 * 给"按时间命名"的落盘文件用（截图工具），分隔符用 `_` 与 `-` 是为了直接进
 * 文件名（Windows 不允许 `:`）。
 *
 * 为什么不复用上面那条再拼时刻：时刻同样要**本地时区**，而 MoonBit 侧只有
 * epoch 毫秒（UTC），自己拼出来的会是 UTC 时刻——东八区差 8 小时，看着像
 * 时间戳坏了。成功返回写入的字节数；缓冲不足/失败 -1。 */
int moonui_native_local_datetime(char *buf, int cap);

/* ---- 平台 H.264 视频轨编码器（`T464` macOS / `T476` Windows）----
 *
 * 录屏 mp4 的原生编码档：macOS 用系统 VideoToolbox（硬件 H.264），Windows
 * 用 Media Foundation 的同步 H.264 编码 MFT；MoonBit 侧负责把 AVCC 样本
 * 装进 MP4（`mp4.mbt` 的 `mp4_encode_h264`）。Linux 的 adapter 仍给空桩
 * （create 返回 0、encode/flush/avcc 返回空包），调用方据此落回 MJPEG。
 *
 * 口径：
 *   - create: 宽高必须是**偶数**（H.264 色度块要求），否则返回 0。fps/bitrate
 *     传 0 = 用默认值。返回会话句柄；0 = 平台缺席或系统拒绝。
 *   - encode: rgba 是紧打包 RGBA（w*h*4），pts_ms 是毫秒时间戳。同步返回一个
 *     AVCC 样本（4 字节 NAL 长度前缀）；空包 = 这一拍还没有样本（编码器在
 *     攒帧）或失败。
 *   - flush: 收尾时排空编码器里攒着的样本，一次一个；返回空包 = 排完了。
 *     macOS 的 VideoToolbox 逐帧同步，恒为空；Windows 的 MF MFT 可能攒帧。
 *   - last_key: 上一个样本是不是同步帧（写 stss 用）。
 *   - avcc: `avcC` box 的载荷（SPS/PPS）；还没编出第一帧时为空包。
 *   - destroy: 幂等；之后句柄作废。
 */
moonui_ptr moonui_native_vt_create(int width, int height, int fps, int bitrate);
moonbit_bytes_t moonui_native_vt_encode(moonui_ptr session, const char *rgba,
                                        int rgba_len, int pts_ms);
moonbit_bytes_t moonui_native_vt_flush(moonui_ptr session);
int moonui_native_vt_last_key(moonui_ptr session);
moonbit_bytes_t moonui_native_vt_avcc(moonui_ptr session);
void moonui_native_vt_destroy(moonui_ptr session);

#ifdef __cplusplus
}
#endif

#endif /* MOONUI_NATIVE_ADAPTER_H */
