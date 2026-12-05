/*
 * MoonUI 原生后端 · Linux / GTK4 适配器（T235 P3–P6，自动生成）。
 *
 * 已接真实 GTK4 实现的：P3 的窗口 / 事件循环 / 键盘 / 鼠标 / 手势，
 * P4 的画布 24 条（cairo，住 canvas_gtk.inc），P6-1 的控件挂载层
 * （widgets_gtk.inc：窗口内容容器 GtkOverlay→GtkFixed、Panel/Custom 两种
 * 控件、attach/摆放/层叠、命中反查），P6-2 的剪贴板 2 条（clipboard_gtk.inc；
 * GTK4 的读是异步的，所以那片在 C 里泵临时 GMainLoop 到回调为止），
 * P6-3 的对话框与文件面板 8 条（dialogs_gtk.inc：GtkMessageDialog +
 * GtkFileChooserNative，4.6 上唯一可用的形态；GTK4 已没有同步的 run，
 * 同样靠临时 GMainLoop 等 response）；P6-4a 的菜单栏与上下文菜单 7 条
 * （menus_gtk.inc：GtkPopoverMenuBar + GMenuModel + GSimpleActionGroup）；
 * P6-4b 的系统外观与控件样式 2 条（theme_gtk.inc：GtkSettings 两代
 * 深色读口 + 每 widget 一只 GtkCssProvider；CSS 文本拼串在下面 prelude）；
 * P6-4c 的无障碍 4 条（a11y_gtk.inc：GtkAccessible 的 role/LABEL/
 * DESCRIPTION/CHECKED、两条系统偏好读数、自绘面焦点 opt-in；state 的
 * DISABLED/HIDDEN 由 GTK 按活值自己算，T58 定案不注记快照）；
 * P6-5 的控件叶子 8 条（leaves_gtk.inc：文案/占位/勾选/三条回调；
 * widget_new 在 widgets_gtk.inc 里从 2 种扩到 10 种 kind，kind 映射表
 * 是 prelude 里唯一那份）；
 * P6-5b 的焦点链/自绘面点击 4 条（focus_gtk.inc）、滚动内容 1 条
 * （scroll_gtk.inc），widget_new 再扩 14 MenuRow / 15 Scroll 两种 kind。
 * `T359` ① 的焦点写口 focus_control 也落在 focus_gtk.inc（第 5 条）：
 * 逐窗口焦点在 GTK 上是 gtk_widget_grab_focus，未激活的窗上它只记账不
 * 生效，所以先 gtk_window_is_active 判、必要时 gtk_window_present，再用
 * gtk_window_get_focus 回读答。Wayland 下 present 之后合成器给不给焦点
 * 不归我们定（同 T354 的如实边界），回读答 -3 就是那一档。
 * P6-5c 的七构造族（widgets2_gtk.inc：Slider/Spinbox/Progress/
 * ComboBox/MultilineEntry/RadioButtons/DatePicker）与 P8 真窗判据已落地；
 * P6-6 的窗口状态与尺寸下限 9 条 + P6-7 的窗口几何口径 15 条
 * （windows_gtk.inc：前者 min_size/resizable/fullscreen/minimized/
 * maximized/state/is_key/request_close；后者 screen_work_area /
 * window_screen_origin/size 用 GdkMonitor 整屏 geometry 真实现，
 * 任务栏/Dock 不扣除是已知边界；其余 12 条位置/标题栏/拖动带/
 * 红绿灯/live-resize 是 mac/Win32 概念，按契约空操作或兜底常量）。
 * render_backend 6 条（parse/resolve/resolve_at/write_pref/
 * write_pref_at/pref_code_at）在 REAL 段纯逻辑实现：名字表与 mac
 * 同构，resolve 在 Linux 恒 Auto（没有 Metal/CG 二选一）。
 * P6-8 的应用身份 5 条 + 目录行走 1 条：walk_dir 是 POSIX readdir
 * 真实现（打包与 mac 半逐字同构）、set_app_name 调 g_set_application_name；
 * set_app_icon 见 T298——无条件 g_set_prgname 定 app-id（GTK4 不读
 * GTK_APPLICATION_ID 环境变量，不设就发硬编码默认 "GTK Application"），
 * 另设 MOONUI_LINUX_ICON 才按 opt-in 把 PNG 装进 hicolor/scalable/apps/
 * 并写同名 .desktop（要往家目录写文件，故不默认做）；
 * app_icon_present 随 set_app_icon 成功置位（从没装过如实回 0）、
 * host_platform 恒 0（= 共享层 Unknown，本平台正确读数）。
 * app_icon_content_permille / notify / tray 两条进显式缺席。
 * P6-9 的图像源 2 条（REAL 段）：set_path / set_data 走 GdkTexture
 * （4.6 起就有）解码后装进控件；kind 16 的构造同片由 GtkImage 换成
 * GtkPicture——GtkImage 按固有尺寸出画、连 can-shrink 都没有，对不上 mac
 * 的 NSImageScaleProportionallyUpOrDown，GtkPicture 的 CONTAIN +
 * can-shrink 才是同一语义。可解码格式取决于已装的 gdk-pixbuf loader，
 * 动图只取首帧；image_probe 等探针仍不动（T233 方向）。
 * P6-10 的文件拖入 3 条（REAL 段 + prelude）：每个窗口建窗即挂一只
 * GtkDropTarget（GDK_TYPE_FILE_LIST，4.6 起可用），drop 时把路径按
 * i32 count + count×(i32 len, UTF-8) 打包成快照，再调进程级闭包；
 * on_file_drop 恒 0（单槽只换回调），target / paths 就地读回。
 * P6-11 的 WebView 5 条：GTK4 本体没有网页视图，接入 WebKitGTK 是新的
 * 运行时依赖决策，故按 Windows 半的缺席形状收口（on → -1、target 0 /
 * phase 0 / detail 空包、load → -2）；kind 19 的 leaf 是 NONE，
 * widget_new 回 0，控件那一步本来就建不出来。
 * P6-12 的后台任务 1 条（REAL 段 + prelude）：worker_run 照 mac 半的
 * pthread_create + detach 起一条线程跑 work 闭包，落地用 g_idle_add
 * 投回默认主上下文（UI 线程），一次投递一条线程；四参数任一为 NULL 回
 * -1，起线程失败把两份引用退干净，投递失败由 worker 自退 land 引用。
 * P6-13 / T251 的输入法组合 4 条（REAL 段 + prelude）：相位源是控件
 * 自己那份 GtkIMContext 的 preedit 信号，经 4.0 起就有的
 * gtk_widget_observe_controllers + gtk_event_controller_key_get_im_context
 * 旁听（GtkEntry / GtkPasswordEntry 经 gtk_editable_get_delegate 取内部
 * GtkText，GtkTextView 就是自己）。不换、不新挂 IM context，不抢键；
 * 开始 / 进行 / 结束三相位与同串去重对齐 mac 半，上屏文本仍走文本变化
 * 通道。真 GTK 信号驱动判据见 canvas-pixel 闸的 P6-14 组；ibus / fcitx5
 * 真输入法仍待 Linux 真机复验。
 * 19 WebView 见上 P6-11：已按显式缺席收口（此前是中性桩的谎报）。
 * 十五片手写实现都被本文件 #include 进同一个翻译单元。
 * T306 媒体键 / 正在播放走 MPRIS（mpris_gtk.inc）；T308 固定三键与
 * T495 自定义一枚都走 GlobalShortcuts portal（hotkeys_gtk.inc，两个独立
 * 会话：portal 一个会话只能 BindShortcuts 一次）。异步武装：返 0 =「已
 * 请求」，用户授权对话框同意后才 firing；portal 缺席 → -3。
 * P5 的音频 34 条是**显式缺席**：不写 GStreamer/ALSA
 * （T237 裁决③），但按 adapter.h 的口径逐条给 -3 / 哨兵值——中性桩的
 * return 0 在 audio_load 上会被壳当成「歌装上了」。P6-6 那 9 条只真跑
 * 验到「set→get 往返 + 焦点 A/B」；fullscreen 回落与 minimized 状态
 * 在 mac 私有运行时读不回，要 CI 的 4.6 / X11，见 windows_gtk.inc 头注。
 * P6-7 的 12 条空操作只验「兜底常量守约 + 不破坏几何」；screen_* 与
 * GdkMonitor 读数对拍（真 GTK4 4.24/Quartz 本机可跑）。
 * P6-15 / T252 把剩余 37 条自动桩逐条定性：4 条按契约给如实读数
 * （widget_set_icon / ls_name_dump / window_icon_installed 恒 0 或空包，
 * image_probe 真读 GtkPicture 的纹理尺寸）；30 条进显式
 * 缺席——合成键鼠 / 输入法 / 拖入 / 手势在 GTK4 没有公开事件构造入口
 * （gdkevents.h 无 gdk_event_new、gtktestutils.h 只剩 wait_for_draw），
 * 一律如实报 -1；Windows/mac 专属探针按各自契约的「问不到」档给常量。
 * 托盘 3 条（tray_set_icon / tray_set_menu / tray_probe）由 tray_gtk.inc
 * 用 StatusNotifierItem + dbusmenu 真实现（T494）。
 * P6-16（T235 收口）把最后 2 条从留桩改成真实现：
 *   - file_drop_probe 在 probes_gtk.inc（与 drag_hit_probe 同片）：bit0 读监听闭包、
 *     bit1 读建窗时挂 GtkDropTarget(GDK_TYPE_FILE_LIST) 落下的账、bit2 恒 0 因为 GTK4
 *     没有替投路径（simulate_file_drop 就是显式 -1）；
 *   - drag_hit_probe 在 probes_gtk.inc：真窗 gtk_widget_pick（未上屏
 *     退回 set_bounds 账，与焦点同口径）判落点归属，编辑控件
 *     （Entry/Password/TextView 的 kind 2/4/10）回 1，其余回 0。
 * 真输入判据走 scripts/gtk-xinput-check.sh 的 xdotool 外部投递
 * （P9），不在 C 内合成。
 * 生成方式：node scripts/gen-native-linux-gtk.js
 *   解析源是 backends/native-common/adapter.h（保证签名与 ABI 头逐字一致）。
 * 验证：真头编译由 scripts/gtk4-sysroot-check.sh 在本机做（私有 sysroot
 * + 4.6 最低版本闸，该闸已写进下面的 prelude 而不只靠 -D）；假头语法与
 * 纯逻辑判据见 scripts/mock-gtk-check.sh；画布像素 / 控件层结构 / 剪贴板
 * 写读 / 对话框 / 菜单 / 主题 / 无障碍 / 控件叶子 / 焦点链真跑的**真链接 +
 * 真跑判据**见 scripts/canvas-pixel-check.sh；主题 / CSS / 无障碍 /
 * 控件叶子 / 焦点链与自绘面点击的纯逻辑另见假头闸第 10、11、12、13 组；
 * render_backend 的名字表与偏好文件往返见第 16 组；P6-9 图像源两条的
 * 返回码 / 错误释放 / 引用配对见第 18 组（真 GTK 解码见 canvas-pixel 闸）。
 * xvfb 真窗由 CI 的 linux-backend-link job 负责。
 */

#include "adapter.h"
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <sys/stat.h>
#include <errno.h>

#if defined(__GNUC__) || defined(__clang__)
#pragma GCC diagnostic ignored "-Wunused-parameter"
#pragma GCC diagnostic ignored "-Wunused-function"
#endif

/* moonbit.h 中 moonbit_bytes_t=uint8_t*、moonbit_string_t=uint16_t* 均
 * 为指针，故 return 0 对全部非 void 返回类型均合法（指针→NULL，整数→0）。
 * 桩体一律空/return 0；P3/P4 真实实现见下方。 */

/* ===================== P3 真实实现区间（GTK4） ===================== */
/* 最低版本闸写进**编译单元自身**，不只靠构建脚本传 -D：
 *   - GDK_VERSION_MIN_REQUIRED = 4.6 有两个作用，缺一不可：
 *     ① 用了比 4.6 新的 API 时，GDK_AVAILABLE_IN_4_x 展开成 "unavailable" 报错
 *        （看 gdk-visibility.h：`#if GDK_VERSION_MIN_REQUIRED < GDK_VERSION_4_8`
 *        时才把 4.8 的接口标成不可用）；
 *     ② **4.10 起弃用的 API 不再报弃用**——同样是上面那个 #if 的另一半
 *        （`#if GDK_VERSION_MIN_REQUIRED >= GDK_VERSION_4_10` 才标 GDK_DEPRECATED）。
 *        语义是对的：还要支持 4.6 的人，4.10 才弃用的接口就是他唯一的选择。
 *        P6-3 的对话框正卡在这条上：4.6 上只有 GtkMessageDialog /
 *        GtkFileChooserNative 可用（GtkAlertDialog / GtkFileDialog 要 4.10），
 *        不写这一行，2026-11-08 实测每条都刷一遍 -Wdeprecated-declarations。
 *   - GDK_VERSION_MAX_ALLOWED = 4.6 是传统那半（对齐 gtk4-sysroot-check.sh 的
 *     -D 口径），把"更高版本才有的东西"也一并钉住。
 *   - GLIB_VERSION_{MIN_REQUIRED,MAX_ALLOWED} = 2.72 是同一条口径的 **glib 半**
 *     （T235 CI 首跑② 记下的第三枚缺口，2026-11-10 补）：README 的最低口径是
 *     GTK 4.6 / Ubuntu 22.04，那份系统的 glib 是 2.72；而 g_free(mem) 在
 *     glib >= 2.78 的 gmem.h 里是宏，会展开成
 *     g_free_sized(mem, __builtin_object_size(..))，不钉住就隐含依赖 2.78+
 *     的符号，在 22.04 上要到链接期才炸。**两条必须成对**：只写 MAX 时
 *     gversionmacros.h 的 sanity check 会 #error（MIN 默认 CUR_STABLE > MAX），
 *     而 gstring.h 的 g_string_free 宏按 MIN >= 2.76 展开成 2.76 的
 *     g_string_free_and_steal，在 -Werror=deprecated-declarations 下把 glib
 *     自己的头判成红。设 MIN 之后这两条一起消失，且 GLIB_AVAILABLE_IN_2_74
 *     /2_76 那批新 API 变成编译期可见的 "Not available"。
 * 宏体里的版本常量此刻还没定义，但宏是延迟展开的：首次求值发生在
 * gdkversionmacros.h / glib 的 gversionmacros.h 内部的 #if，那时版本宏早已
 * 定义（见 gdkversionmacros.h 99 行起）。
 * 假头构建（MOONUI_MOCK_GTK）没有这些宏，整段跳过。 */
#ifndef MOONUI_MOCK_GTK
#ifndef GDK_VERSION_MIN_REQUIRED
#define GDK_VERSION_MIN_REQUIRED GDK_VERSION_4_6
#endif
#ifndef GDK_VERSION_MAX_ALLOWED
#define GDK_VERSION_MAX_ALLOWED GDK_VERSION_4_6
#endif
#ifndef GLIB_VERSION_MIN_REQUIRED
#define GLIB_VERSION_MIN_REQUIRED GLIB_VERSION_2_72
#endif
#ifndef GLIB_VERSION_MAX_ALLOWED
#define GLIB_VERSION_MAX_ALLOWED GLIB_VERSION_2_72
#endif
#endif

#include <gtk/gtk.h>
#include <gdk/gdk.h>
#include <math.h>
/* T235 P6-8：walk_dir 的 opendir 族与 malloc/free。两个都是 libc 头，假头闸
 * （MOONUI_MOCK_GTK）下照常成立——mock-gtk-check 在 mac 上编的是同一份代码。 */
#include <dirent.h>
#include <stdlib.h>
/* T235 P6-12：worker_run 的平台线程（与 mac 半同一个 pthread 形状）。
 * g_idle_add 在 glib 里，GTK 头已经带上；-pthread 由 prebuild 的 Linux 分支
 * 显式补（compile + link），不隐含依赖 glib 的 .pc 有没有替我们写。 */
#include <pthread.h>

/* 全局状态：与 mac adapter 同形的「全局回调 + 读回」pull 模型。
 * MoonBit 侧每次事件循环先读回状态访问器，再处理；C 侧只负责在
 * 事件到来时填状态 + 触发闭包。 */
static gboolean moonui_inited = FALSE;
static gboolean moonui_quit_flag = FALSE;
/* T298：这个进程有没有装过应用图标（`app_icon_present` 的读数）。
 * 只由 set_app_icon 的成功支置位，terminate 复位。 */
static gboolean moonui_app_icon_installed = FALSE;
/* 失败原因（adapter.h：成功之后调用返回空 bytes）。UTF-8，静态缓冲足够——
 * 目前唯一的写入者是 init 打不开显示器那一支。 */
static char moonui_last_error_buf[192];

#define MOONUI_WIN_SLOTS 64
typedef struct MoonuiWinSlot {
  GtkWidget *win;
  moonui_closure_fn closing_fn; void *closing_cl;
  moonui_closure_fn resized_fn; void *resized_cl;
  moonui_closure_fn moved_fn;   void *moved_cl;
  double last_zoom;
  double last_angle;
  /* 几何读数（见 moonui_poll_geometry）：上一圈量到的客户区尺寸、有没有拿到过
   * 基准、下一次变化是不是我们自己发起的（一次性的回声挡）。 */
  int last_w, last_h;
  int geometry_seen;
  int suppress_resize;
  /* 内容容器（T235 P6）：overlay 是窗口唯一 child，fixed 是它里面那层绝对摆放
   * 容器（控件挂在这层）。两个都**惰性创建**——不摆控件也不上画布的窗口一个
   * 字节都不多花，而一旦创建就跟着窗口活到销毁。 */
  GtkWidget *overlay;
  GtkWidget *fixed;
  /* 菜单栏（T235 P6-4）：装了菜单栏的窗口，唯一 child 从 overlay 换成一只
   * GtkBox[menubar, overlay]，root 记的就是那只 box（没装菜单时两者都是 NULL，
   * 窗口结构因此与 P6-1 完全一致）。menubar 我们自己持一份引用——`gtk_box_remove`
   * 会放掉容器那份，不留一份的话「换一棵菜单」那一步就对着已释放的控件操作。 */
  GtkWidget *root;
  GtkWidget *menubar;
  /* P6-5b 焦点链：Core 整份推来的 owner 指针序列（按声明序）。Tab 由
   * moonui_gtk_focus_tab_step 按它推进。内嵌固定数组——窗口槽被 memset 时
   * 链随之清空，不用单独释放（T110 登记表跟销毁同步销账）。 */
  moonui_ptr focus_chain[64];
  int focus_chain_len;
  /* P6-16（T235 剩余 2 条）：建窗时挂了 GdkFileList 拖入落点。拖入探针的 bit1
   * 读的就是这条账——它是"这扇窗登记了文件 URL 这一档拖入类型"的事实来源
   * （对应 Windows 的 WS_EX_ACCEPTFILES、mac 的 registeredDraggedTypes）。 */
  int filedrop_attached;
} MoonuiWinSlot;
static MoonuiWinSlot moonui_wins[MOONUI_WIN_SLOTS];

/* 菜单栏装到新窗口上的钩子（T235 P6-4）。menus_gtk.inc 在第一次装菜单时把它
 * 指到实现上，拆掉菜单时清回 NULL；假头构建里那份实现整片被跳过，于是这里
 * 始终是 NULL，`window_new` 那句调用就是空操作——不需要在假头里给 GMenu 的
 * 形状，也不会出现"声明了但没有实现"的静态函数。 */
static void (*moonui_gtk_menu_attach_hook)(GtkWidget *win) = NULL;

/* MPRIS 收尾钩子（T306）：mpris_gtk.inc 第一次装媒体键时把它指到实现，
 * terminate 经它撤总线名 / 注销对象 / 松闭包；假头构建里那份实现整片被跳过，
 * 钩子恒 NULL，terminate 那句调用就是空操作（与 menu_attach_hook 同一形状）。 */
static void (*moonui_gtk_mpris_clear_hook)(void) = NULL;

/* 全局热键收尾钩子（T308）：hotkeys_gtk.inc 第一次装热键时把它指到实现，
 * terminate 经它退订阅 / 关 portal 会话 / 松闭包；假头构建里那份实现整片被跳过，
 * 钩子恒 NULL，terminate 那句调用就是空操作（与 mpris_clear_hook 同一形状）。 */
static void (*moonui_gtk_hotkeys_clear_hook)(void) = NULL;

/* ---- 控件登记表（T235 P6）----
 * 每个经 moonui_native_widget_new 造出来的控件在这里记一行 GtkWidget* → kind。
 * 为什么需要这本账：GTK4 的控件是统一类型，`gtk_widget_get_type()` 问不出"这是
 * Label 还是 Panel"（我们用容器与绘制面拼，类型未必不同），而 set_style /
 * 命中反查 / z 序这些入口都要按 kind 分派。mac 半用 objc_setAssociatedObject
 * 存 kind+1、Windows 半用 SetPropW——同一本账的三种落法，这里用静态表（与
 * 窗口登记表、画布上屏面登记表同一套形状）。
 *
 * 存 kind+1、0 表示空槽：kind 0 是 Label，用 0 当"空"会把 Label 读成没登记。
 * 登记/销账必须跟着 create/destroy 走（`T110` 那条老课：后端自建的"身份登记表"
 * 不同步销账，后来新建的控件会"继承"上一任的身份）。
 */
#define MOONUI_WIDGET_SLOTS 256
typedef struct MoonuiWidgetSlot {
  GtkWidget *w;
  int kind1; /* kind + 1；0 = 空槽 */
  /* 最近一次 control_set_bounds 落下的**逻辑**坐标/尺寸。raise 得重挂（GtkFixed
   * 没有"提到最上层"的 API，只能摘下来再放回去），而重挂会把位置清零，靠这份
   * 复原。 */
  int has_bounds;
  int bx, by, bw, bh;
  /* P6-5 控件叶子：一条 action 槽（clicked / toggled 共用，与 mac 的 wire_action
   * 同形）+ 一条 text 槽（changed）。inhibit 挡"程序化改值"的回声：真 GTK4 探针
   * 实测 gtk_editable_set_text 会发 changed、gtk_check_button_set_active 会发
   * toggled，而 ABI 契约要求程序化设置不回声（mac/win 两侧都钉着）。 */
  moonui_closure_fn action_fn;
  void *action_cl;
  moonui_closure_fn text_fn;
  void *text_cl;
  int action_connected;
  int text_connected;
  int inhibit;
  /* P6-5b 自绘面点击：与 action/text 分开一条槽——两条 ABI 是独立的，
   * 共用 action 槽会让「换一条」悄悄改掉另一条。gesture 存 void*：假头
   * 构建里没有 GtkGesture 的具体形状，而登记表本身两边都要编译。 */
  moonui_closure_fn custom_fn;
  void *custom_cl;
  int custom_connected;
  double custom_press_x, custom_press_y;
  int custom_press_armed;
  void *custom_gesture;
  /* kind 15 Scroll 的文档区 GtkFixed（不占控件槽：它是实现细节，不是 Core
   * 造出来的控件）。container_attach / is_container 靠它把子控件挂进去。 */
  GtkWidget *scroll_content;
  /* P6-5c 七构造族：一条 change 槽（6 个 on_* 回调共用，与 action/text 分开，
   * 不能共用 action 槽否则"换一条"会悄悄改掉另一条）/ Progress 的值缓存
   * （-1 = 不定进度，GTK 自身读不回）/ DatePicker 文本缓存（GtkCalendar 只认
   * 日期、时间会丢，原文往返靠这里）/ ComboBox 选中跟踪（GtkDropDown 不支持
   * "无选中"，初始默认选 0，探针实测 set_selected(INVALID) 是 no-op）。 */
  moonui_closure_fn change_fn;
  void *change_cl;
  int change_connected;
  int progress_val;
  char *date_cache;
  int combo_has_sel;
  /* T280：文本通道最近一次**派发/同步**过的内容（堆副本，NULL = 还没记）。
   * GTK 的 preedit 每变一次就发 "changed"，而上屏/取消还会多发一两条；读回的
   * gtk_editable_get_text 不含 preedit，所以这些回声文本都一样。Core 要的是
   * "文本真的变了"，这里按读回值去重。程序化 set_text 不派发（inhibit），但
   * 必须同步这份账，否则下一次真实编辑会拿旧基准比。 */
  char *last_text;
} MoonuiWidgetSlot;
static MoonuiWidgetSlot moonui_widgets[MOONUI_WIDGET_SLOTS];

/* 指针捕获（T355，同 mac 半 moonui_native_mouse_capture）：左键在自绘面
 * （kind 18）上按下时记下它，按下期间（拖拽/抬起）的命中反查不再作数，事件
 * 恒投给这块面——手指拖出面外时下面命中的是空白或别的控件，但这一串动作仍然
 * 属于那块面（UiSlider 拖出轨道边界还要跟手，靠的就是这个）。只对自绘面开：
 * 原生控件有自己的 GTK 手势循环，GTK 已把按下/抬起配对管住了，这里再插一杠
 * 只会改掉按钮行为（同 mac 的 isKindOfClass:[MoonuiCustomView class] 口径）。
 * _win 记按下时的窗口：拖到别的窗口上那一串不属于这块面（同 mac 的
 * [e window] == [capture window]）。销毁在 moonui_wslot_free 里同步清，
 * 免得按下期间面被拆掉后 capture 悬空。 */
static GtkWidget *moonui_mouse_capture = NULL;
static GtkWidget *moonui_mouse_capture_win = NULL;

static MoonuiWidgetSlot *moonui_wslot_of(GtkWidget *w) {
  int i;
  if (w == NULL) return NULL;
  for (i = 0; i < MOONUI_WIDGET_SLOTS; ++i) {
    if (moonui_widgets[i].kind1 != 0 && moonui_widgets[i].w == w) {
      return &moonui_widgets[i];
    }
  }
  return NULL;
}
static MoonuiWidgetSlot *moonui_wslot_alloc(GtkWidget *w, int kind) {
  MoonuiWidgetSlot *s;
  int i;
  if (w == NULL || kind < 0) return NULL;
  s = moonui_wslot_of(w);
  if (s != NULL) {
    s->kind1 = kind + 1;
    return s;
  }
  for (i = 0; i < MOONUI_WIDGET_SLOTS; ++i) {
    if (moonui_widgets[i].kind1 == 0) {
      memset(&moonui_widgets[i], 0, sizeof(MoonuiWidgetSlot));
      moonui_widgets[i].w = w;
      moonui_widgets[i].kind1 = kind + 1;
      return &moonui_widgets[i];
    }
  }
  return NULL; /* 表满：调用方按"造不出来"处理（宁可不给，也不给半个控件） */
}
static void moonui_ime_forget(GtkWidget *w);
static void moonui_wslot_free(GtkWidget *w) {
  MoonuiWidgetSlot *s = moonui_wslot_of(w);
  if (s == NULL) return;
  /* 销账要连闭包一起松：Core 交给 C 看的 closure 是 MoonBit 对象，漏一次就漏
   * 一个引用（T110 那条"登记表要跟销毁同步销账"的同一课，这次是引用不是指针）。 */
  if (s->action_cl != 0) moonbit_decref(s->action_cl);
  if (s->text_cl != 0) moonbit_decref(s->text_cl);
  if (s->custom_cl != 0) moonbit_decref(s->custom_cl);
  if (s->change_cl != 0) moonbit_decref(s->change_cl);
  if (s->date_cache != 0) free(s->date_cache);
  if (s->last_text != 0) free(s->last_text);
  /* 输入法快照跟着控件走：单行/多行销毁都经这里（P6-14 的清账前置）。 */
  moonui_ime_forget(w);
  /* 捕获的面被拆：capture 悬空会让按下期间的拖拽投给一块不存在的面，
   * 在这里同步清（指针捕获 T355）。 */
  if (moonui_mouse_capture == w) {
    moonui_mouse_capture = NULL;
    moonui_mouse_capture_win = NULL;
  }
  memset(s, 0, sizeof(MoonuiWidgetSlot));
}
/* -1 = 不是我们造的控件（或空指针）。 */
static int moonui_widget_kind_of(GtkWidget *w) {
  MoonuiWidgetSlot *s = moonui_wslot_of(w);
  return s == NULL ? -1 : s->kind1 - 1;
}

/* 命中反查（`mouse_owner`）：从 pick 到的那个 widget 沿父链往上找，第一个
 * "登记表里有"的就是 owner。找不到（点到空白、点到窗口自己）返回 0——ABI 的
 * "0 = 空白"。为什么要沿父链：GTK4 里控件的内部分件会被 pick 命中，而 Core
 * 要的是那个控件句柄（mac 半靠 hitTest + owner 记号做同一件事，见 `T86①`）。 */
static moonui_ptr moonui_owner_at(GtkWidget *win, double lx, double ly) {
  GtkWidget *hit;
  if (win == NULL) return 0;
  hit = gtk_widget_pick(win, lx, ly, GTK_PICK_DEFAULT);
  while (hit != NULL) {
    if (moonui_widget_kind_of(hit) >= 0) return (moonui_ptr)(uintptr_t)hit;
    if (hit == win) break;
    hit = gtk_widget_get_parent(hit);
  }
  return 0;
}

/* 层叠序号（ABI：0 = 最上层）。GtkFixed 的绘制顺序就是子节点顺序、后来的在上，
 * 所以"最上层"是子链表的最后一个——从尾数，不从头数。 */
static int moonui_widget_z_index(GtkWidget *w) {
  GtkWidget *parent, *it;
  int total = 0, pos = -1;
  if (w == NULL) return -1;
  parent = gtk_widget_get_parent(w);
  if (parent == NULL) return -1;
  for (it = gtk_widget_get_first_child(parent); it != NULL;
       it = gtk_widget_get_next_sibling(it)) {
    if (it == w) pos = total;
    total++;
  }
  if (pos < 0) return -1;
  return total - 1 - pos;
}

/* 键盘全局状态 */
static moonui_closure_fn moonui_key_fn = 0;
static void *moonui_key_closure = 0;
static moonui_ptr moonui_key_target_ptr = 0;
static int moonui_key_down = 0;
static int moonui_key_mods = 0;
static char moonui_key_name_buf[32];

/* 鼠标全局状态 */
static moonui_closure_fn moonui_mouse_fn = 0;
static void *moonui_mouse_closure = 0;
static moonui_ptr moonui_mouse_target_ptr = 0;
static moonui_ptr moonui_mouse_owner_ptr = 0;
static int moonui_mouse_code = 0;
static int moonui_mouse_mods_val = 0;
static int moonui_mouse_px = 0, moonui_mouse_py = 0;
/* 上一颗鼠标事件的**整窗 widget 逻辑坐标**。px/py 按契约是客户区原点，而
 * moonui_owner_at 走 gtk_widget_pick(win,…) 要整窗坐标；滚轮自己不带坐标、
 * 只能复用上一颗的位置反查 owner，故另存一份整窗的（T335）。 */
static double moonui_mouse_wx = 0, moonui_mouse_wy = 0;
static int moonui_mouse_ldx = 0, moonui_mouse_ldy = 0;

/* 交互式搬窗（T462 修复）：左键按下那一刻的设备 / 按钮 / 时间戳 / 窗口内坐标。
 * Core 处理完这次按下后才来调 moonui_native_window_begin_move，GTK 的信号早已
 * 返回、get_current_event 取不到，只能按下时先记一笔。只记左键，每颗新按下
 * 覆盖上一颗。 */
static GtkWidget *moonui_press_win = NULL;
static GdkDevice *moonui_press_device = NULL;
static guint moonui_press_button = 1;
static guint32 moonui_press_time = 0;
static double moonui_press_x = 0, moonui_press_y = 0;

/* 手势全局状态 */
static moonui_closure_fn moonui_gesture_fn = 0;
static void *moonui_gesture_closure = 0;
static moonui_ptr moonui_gesture_target_ptr = 0;
static int moonui_gesture_kind = 0;
static int moonui_gesture_phase = 0;
static int moonui_gesture_dir = 0;
static int64_t moonui_gesture_value = 0;

/* ---- 工具 ---- */
/* 高 32 位放 a、低 32 位放 b（adapter.h 的 pack2 口径）。中转必须是无符号：
 * 有符号负数左移 32 位在 C 里是未定义行为（先转 int64 再左移同样 UB），
 * 先取 uint32 再拼才确定。负坐标（副屏在负半轴）真会走到这里。 */
static int64_t moonui_pack2(int a, int b) {
  return (int64_t)(((uint64_t)(uint32_t)a << 32) | (uint64_t)(uint32_t)b);
}
/* 取缩放因子。**GTK4 没有 gdk_display_get_scale_factor**（那是 GTK3 的 API，
 * 真头下编译直接报 undeclared）：缩放挂在 surface / monitor 上。
 *
 * T241（2026-11-10）：以前 w == NULL 时直接回 1，理由是「窗口还没 realize
 * 时没有 surface，未上屏谈缩放没有意义」。这句对 surface 成立，对 display
 * 不成立——GDK 的 monitor 列表在 gtk_init 之后就有，且 gtk_window_new()
 * 造出来的窗口未 realize 时 gtk_widget_get_scale_factor 已经报 2（本机 mac
 * 2x 屏实测：display 有两块 monitor，scale 分别 2 与 1，裸窗口报 2）。
 * 于是 window_new(320,240) 按 1 换算成 320 逻辑点，而 content_size 按
 * 2 读回，报 640x480；system_dpi 也跟着谎报 96。两处口径不一致的根因
 * 都在这一行，所以只改这里：w == NULL 时取 display 第一块 monitor 的 scale。
 *
 * 取第一块的理由：GDK4 没有 primary monitor 这个概念，列表首项正是
 * gtk_widget_get_scale_factor 对未上屏窗口用的那一块（实测同为 2）。
 * 窗口拖到另一块屏之后 scale_of(win) 会跟着变，那条由 Core 的
 * ScaleChanged 重排管，不在本函数里补。 */
static int moonui_display_scale(void) {
  GdkDisplay *d = gdk_display_get_default();
  GListModel *mons;
  GdkMonitor *m;
  int s = 1;
  if (d == NULL) return 1;
  mons = gdk_display_get_monitors(d);
  if (mons == NULL || g_list_model_get_n_items(mons) == 0) return 1;
  m = (GdkMonitor *)g_list_model_get_item(mons, 0);
  if (m != NULL) {
    s = gdk_monitor_get_scale_factor(m);
    g_object_unref(m);
  }
  return s > 0 ? s : 1;
}
static int moonui_scale_of(GtkWidget *w) {
  int s = 0;
  if (w != NULL) {
    GdkSurface *surf;
    s = gtk_widget_get_scale_factor(w);
    if (s <= 0) {
      surf = gtk_native_get_surface(GTK_NATIVE(w));
      if (surf != NULL) s = gdk_surface_get_scale_factor(surf);
    }
  } else {
    s = moonui_display_scale();
  }
  return s > 0 ? s : 1;
}
static char *moonui_dup(const char *s, int len) {
  char *out;
  if (len < 0) return 0;
  out = (char *)malloc((size_t)len + 1u);
  if (out == 0) return 0;
  if (len > 0) memcpy(out, s, (size_t)len);
  out[len] = '\0';
  return out;
}
static moonbit_bytes_t moonui_bytes_of(const char *s) {
  int n = (int)strlen(s);
  moonbit_bytes_t out = moonbit_make_bytes(n, 0);
  if (n > 0) memcpy(out, s, (size_t)n);
  return out;
}
/* ---- 渲染后端偏好文件的三个帮手（T235 P6-7，与 mac 半同构）----
 * 路径默认 $HOME/.moonui/render_backend，内容是一行后端名。Linux 的
 * resolve 不用它们（本平台恒 Auto），但 write_pref* / pref_code_at 三条 ABI
 * 要用：写的是用户偏好，读回来的名字要能被 parse 看见原始码。 */
static int moonui_render_pref_default_path(char *buf, size_t n) {
  const char *home = getenv("HOME");
  int written;
  if (home == NULL || home[0] == '\0') {
    return 0;
  }
  written = snprintf(buf, n, "%s/.moonui/render_backend", home);
  return written > 0 && (size_t)written < n;
}
/* 读 path 第一行并去掉尾部空白进 buf：读到非空内容返回 1，否则 0。 */
static int moonui_render_pref_read_line(const char *path, char *buf, size_t n) {
  FILE *f;
  size_t len;
  if (path == NULL || buf == NULL || n == 0) {
    return 0;
  }
  f = fopen(path, "rb");
  if (f == NULL) {
    return 0;
  }
  if (fgets(buf, (int)n, f) == NULL) {
    fclose(f);
    return 0;
  }
  fclose(f);
  len = strlen(buf);
  while (len > 0 && (buf[len - 1] == '\n' || buf[len - 1] == '\r' ||
                     buf[len - 1] == ' ' || buf[len - 1] == '\t')) {
    buf[--len] = '\0';
  }
  return len > 0;
}
/* 把后端名覆盖写进 path：0 成功、-1 失败。 */
static int moonui_render_pref_write_line(const char *path, const char *name) {
  FILE *f;
  int ok;
  if (path == NULL || name == NULL) {
    return -1;
  }
  f = fopen(path, "wb");
  if (f == NULL) {
    return -1;
  }
  ok = fprintf(f, "%s\n", name) >= 0;
  if (fclose(f) != 0) {
    ok = 0;
  }
  return ok ? 0 : -1;
}
static int moonui_mods_of(GdkModifierType state) {
  int m = 0;
  if (state & GDK_CONTROL_MASK) m |= 1;
  if (state & GDK_ALT_MASK)     m |= 2;
  if (state & GDK_SHIFT_MASK)   m |= 4;
  if (state & (GDK_SUPER_MASK | GDK_META_MASK)) m |= 8;
  return m;
}
/* GTK 的键钮号 → ABI 的 button 位（0 Left / 1 Right / 2 Middle / 3 Extra1 /
 * 4 Extra2，见 adapter.h）。8/9 是 GTK 的侧键；其余不认识的返回 -1，调用方
 * 整条丢掉——宁可不报，也不报一个 Core 的枚举里没有的号。 */
/* kind 2 的 button 位是"按住哪颗在拖"（adapter.h）。GTK 的 GdkModifierType
 * 里 BUTTON1..5 那几位就是按住状态（1<<8 起，和修饰键那几位不重叠）。 */
static int moonui_held_button(GdkModifierType st) {
  if (st & GDK_BUTTON1_MASK) return 0;
  if (st & GDK_BUTTON3_MASK) return 1;
  if (st & GDK_BUTTON2_MASK) return 2;
  return 0;
}

static int moonui_map_button(int gtkb) {
  switch (gtkb) {
    case 1: return 0; /* Left */
    case 2: return 2; /* Middle（GTK 的 2 是中键，ABI 的 2 也是中键，这里不是笔误） */
    case 3: return 1; /* Right */
    case 8: return 3; /* Extra1 */
    case 9: return 4; /* Extra2 */
    default: return -1;
  }
}

/* ---- 键名词表 ----
 * adapter.h 键盘段钉的口径是「同一个物理键在两边给出同一个字符串」，而那张
 * 词表的正本是 mac 的 `moonui_native_key_name_of_code`（Enter / Tab / Escape /
 * Backspace / Delete / Home / End / PageUp / PageDown / Left / Right / Up /
 * Down / F1..F12 + 单个小写字母 + 单个数字 + Space）。
 * gdk_keyval_name 给的拼法有 5 处不同（Return / BackSpace / Page_Up /
 * Page_Down / space），其余同名；词表以外的键（修饰键自己、输入法、媒体键）
 * 一律留空串，调用方据此**不产事件**——同 mac 的 `moonui_native_key_notify`
 * 那一句「宁可不报，也不产一个 Core 匹配不到的名字」。 */
static const char *moonui_key_special(const char *n) {
  static const char *const kNames[] = {
      "Tab",   "Escape", "Delete", "Home", "End",   "Left",  "Right",
      "Up",    "Down",   "F1",     "F2",   "F3",    "F4",    "F5",
      "F6",    "F7",     "F8",     "F9",   "F10",   "F11",   "F12",
  };
  size_t i;
  for (i = 0; i < sizeof(kNames) / sizeof(kNames[0]); ++i) {
    if (strcmp(n, kNames[i]) == 0) return kNames[i];
  }
  return NULL;
}
static void moonui_key_name_store(guint keyval) {
  const char *n = gdk_keyval_name(keyval);
  const char *canon;
  moonui_key_name_buf[0] = '\0';
  if (n == NULL) return;
  /* 可打印 ASCII：GDK 的 keyval 就是码位（标点各自有 "plus"/"equal" 之类拼法，
   * 不能靠 gdk_keyval_name）。Shift 已烘进 keyval（Shift+= 是 '+'），与
   * adapter.h 词表段、mac/Windows 的口径一致；字母折小写。 */
  if (keyval > 0x20 && keyval <= 0x7e) {
    char c = (char)keyval;
    if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
    moonui_key_name_buf[0] = c;
    moonui_key_name_buf[1] = '\0';
    return;
  }
  /* 小键盘运算符：keyval 不在 ASCII 段，但 mac/Windows 给的是同一个字符 */
  switch (keyval) {
    case 0xffab: canon = "+"; break; /* KP_Add */
    case 0xffad: canon = "-"; break; /* KP_Subtract */
    case 0xffaa: canon = "*"; break; /* KP_Multiply */
    case 0xffaf: canon = "/"; break; /* KP_Divide */
    case 0xffae: canon = "."; break; /* KP_Decimal */
    default: canon = NULL; break;
  }
  if (canon != NULL) {
    moonui_key_name_buf[0] = canon[0];
    moonui_key_name_buf[1] = '\0';
    return;
  }
  /* 单字符：字母折小写（Shift+a 的 keyval 是 'A'，mac 那侧同样折成 'a'，
   * 大写由修饰键位表达）、数字原样。 */
  if (n[1] == '\0') {
    char c = n[0];
    if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
    if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
      moonui_key_name_buf[0] = c;
      moonui_key_name_buf[1] = '\0';
      return;
    }
  }
  /* 小键盘回车（T432）：GDK 给它单独的名字 KP_Enter（keyval 0xFF8D），
   * 与主键盘的 Return 不是同一个名字，归到词表里唯一的 Enter。 */
  if (strcmp(n, "Return") == 0 || strcmp(n, "KP_Enter") == 0) canon = "Enter";
  else if (strcmp(n, "BackSpace") == 0) canon = "Backspace";
  else if (strcmp(n, "Page_Up") == 0) canon = "PageUp";
  else if (strcmp(n, "Page_Down") == 0) canon = "PageDown";
  else if (strcmp(n, "space") == 0) canon = "Space";
  else canon = moonui_key_special(n);
  if (canon == NULL) return; /* 词表外：留空串，调用方不产事件 */
  strncpy(moonui_key_name_buf, canon, sizeof(moonui_key_name_buf) - 1);
  moonui_key_name_buf[sizeof(moonui_key_name_buf) - 1] = '\0';
}

/* ---- 窗口登记表 ---- */
static MoonuiWinSlot *moonui_win_slot_of(GtkWidget *w) {
  int i;
  /* P6-5b 真跑判据抓到的既有缺陷：空槽的 win 也是 NULL，不先挡住这句，
   * 传 NULL 会命中第一只空槽——set_focus_chain(0, ...) 因此谎报「收下」
   * （契约要求 -1）。窗口登记表按指针身份查，NULL 不是任何窗口的身份。 */
  if (w == NULL) return NULL;
  for (i = 0; i < MOONUI_WIN_SLOTS; ++i)
    if (moonui_wins[i].win == w) return &moonui_wins[i];
  return NULL;
}
static MoonuiWinSlot *moonui_win_slot_alloc(GtkWidget *w) {
  int i;
  for (i = 0; i < MOONUI_WIN_SLOTS; ++i) {
    if (moonui_wins[i].win == NULL) {
      memset(&moonui_wins[i], 0, sizeof(MoonuiWinSlot));
      moonui_wins[i].win = w;
      return &moonui_wins[i];
    }
  }
  return NULL;
}

/* ---- 内容容器（T235 P6）----
 * 窗口的唯一 child 是一只 GtkOverlay：主位（child）放整窗画布，overlay 位放
 * 绝对摆放层 GtkFixed（控件都挂在那层）。为什么不直接拿 GtkFixed 当窗口
 * child：整窗画布要跟着窗口尺寸自动铺满，而 GtkFixed 的子节点不会自动铺满，
 * 得在每圈几何轮询里手动跟；GtkOverlay 的主位天然铺满，省掉这套跟账。层叠也
 * 因此是对的——主位在下、overlay 位在上，正好是"画布当底、控件压在上面"。
 *
 * 两者都惰性创建。窗口已经带别的内容（不是我们造的）时一律不接：宁可如实
 * 返回 NULL 让调用方拿到 -1，也不去猜该怎么和别人的布局混排。
 */
static int moonui_gtk_is_container(GtkWidget *w) {
  int i;
  if (w == NULL) return 0;
  if (moonui_widget_kind_of(w) == 17) return 1; /* Panel 也是 GtkFixed */
  for (i = 0; i < MOONUI_WIN_SLOTS; ++i) {
    if (moonui_wins[i].win != NULL && moonui_wins[i].fixed == w) return 1;
  }
  /* kind 15 Scroll 的文档区：控件挂进它之后 control_set_bounds / origin /
   * raise 都要认它是容器，否则子树整体摆不了位置。 */
  for (i = 0; i < MOONUI_WIDGET_SLOTS; ++i) {
    if (moonui_widgets[i].kind1 - 1 == 15 &&
        moonui_widgets[i].scroll_content == w) return 1;
  }
  return 0;
}

static GtkWidget *moonui_gtk_window_overlay(GtkWidget *win, int create) {
  MoonuiWinSlot *s;
  GtkWidget *cur;
  if (win == NULL) return NULL;
  s = moonui_win_slot_of(win);
  if (s == NULL) return NULL; /* 不是 window_new 造出来的窗口 */
  if (s->overlay != NULL) return s->overlay;
  cur = gtk_window_get_child(GTK_WINDOW(win));
  if (cur != NULL) return NULL; /* 已有别人的内容：不接管 */
  if (!create) return NULL;
  s->overlay = gtk_overlay_new();
  if (s->overlay == NULL) return NULL;
  gtk_window_set_child(GTK_WINDOW(win), s->overlay);
  return s->overlay;
}

static GtkWidget *moonui_gtk_window_fixed(GtkWidget *win, int create) {
  GtkWidget *overlay;
  MoonuiWinSlot *s;
  if (win == NULL) return NULL;
  s = moonui_win_slot_of(win);
  if (s == NULL) return NULL;
  if (s->fixed != NULL) return s->fixed;
  overlay = moonui_gtk_window_overlay(win, create);
  if (overlay == NULL) return NULL;
  if (!create) return NULL;
  s->fixed = gtk_fixed_new();
  if (s->fixed == NULL) return NULL;
  /* overlay 位不参与测量（否则空摆放层会把窗口撑成 0×0 以外的最小值），铺满
   * 整块 overlay：这样控件坐标就是客户区坐标，与 mac 的 contentView 同口径。 */
  gtk_widget_set_halign(s->fixed, GTK_ALIGN_FILL);
  gtk_widget_set_valign(s->fixed, GTK_ALIGN_FILL);
  gtk_widget_set_hexpand(s->fixed, TRUE);
  gtk_widget_set_vexpand(s->fixed, TRUE);
  gtk_overlay_add_overlay(GTK_OVERLAY(overlay), s->fixed);
  return s->fixed;
}

/* ---- 菜单栏容器（T235 P6-4）----
 * 装了菜单栏的窗口，唯一 child 从 GtkOverlay 换成 GtkBox[GtkPopoverMenuBar, overlay]。
 * **只在真装了菜单栏时才换**：没菜单的窗口结构一动不动（P6-1 那些结构判据的形状
 * 因此不变），装菜单时换过去，菜单拆掉时再换回来。
 *
 * 为什么必须做这层容器，而不是把菜单栏叠在 overlay 上：GTK4 没有"窗口菜单栏"这个
 * 概念，控件只能进内容区；叠着放会盖住客户区顶部那一条，而 MoonUI 是整窗自绘的
 * （画布铺满客户区），被盖住的是界面本身。容器化之后客户区真的少了那一行，
 * 于是 window_content_size / set_content_size 要跟着补偿——与 Win32 半
 * 「SetMenu 之后客户区矮掉一行」是同一个问题（adapter.h 菜单栏段那段长注）。
 *
 * 引用账（GTK4 控件是 GInitiallyUnowned，这一步很容易写错）：
 *   - 换容器时 overlay 要在"两棵树之间"活着：先 g_object_ref 拿一份临时的，
 *     unparent 之后再挂进 box，最后放掉临时的。
 *   - 菜单栏由调用方自持一份（menus_gtk.inc 建它时就 ref_sink 了），这里只负责
 *     挂上/摘下，不在摘的时候销毁它。
 */

static void moonui_gtk_window_set_menubar(GtkWidget *win, GtkWidget *bar) {
  MoonuiWinSlot *s = moonui_win_slot_of(win);
  GtkWidget *overlay;
  if (s == NULL) return;
  if (s->menubar == bar) return;
  overlay = moonui_gtk_window_overlay(win, 1);
  if (overlay == NULL) return; /* 窗口带了别人的内容：不接管（与内容容器同一口径） */
  if (bar != NULL) {
    if (s->root == NULL) {
      GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
      if (box == NULL) return;
      g_object_ref(overlay);
      gtk_widget_unparent(overlay);
      gtk_window_set_child(GTK_WINDOW(win), box);
      gtk_box_append(GTK_BOX(box), overlay);
      g_object_unref(overlay);
      s->root = box;
    }
    if (s->menubar != NULL) {
      gtk_box_remove(GTK_BOX(s->root), s->menubar);
    }
    gtk_box_prepend(GTK_BOX(s->root), bar);
    s->menubar = bar;
  } else {
    if (s->menubar != NULL) {
      gtk_box_remove(GTK_BOX(s->root), s->menubar);
      s->menubar = NULL;
    }
    if (s->root != NULL) {
      g_object_ref(overlay);
      gtk_box_remove(GTK_BOX(s->root), overlay);
      gtk_window_set_child(GTK_WINDOW(win), overlay);
      g_object_unref(overlay);
      /* 上一步 set_child 已经把 box 从窗口上摘下来（它是唯一引用，就此销毁）；
       * 这里只清指针，不再 unparent，免得对着已释放对象操作。 */
      s->root = NULL;
    }
  }
  /* 装/拆菜单栏会改变客户区高度，但这不是 Core 要求的改尺寸：挡掉下一圈轮询的
   * 那次回声，别让它冒成一条 Resize 事件（adapter.h 的 on_resized 契约）。 */
  s->suppress_resize = 1;
}

/* 菜单栏占掉的逻辑像素高度（没有菜单栏 / 还没排版时是 0）。measure 而不是读
 * allocated height：`set_content_size` 可能发生在窗口上屏之前，那时分配尺寸还是
 * 0，而首选高度已经量得出来（本机实测菜单栏 24）。 */
static int moonui_gtk_menubar_height(GtkWidget *win) {
  MoonuiWinSlot *s = moonui_win_slot_of(win);
  int minimum = 0;
  int natural = 0;
  if (s == NULL || s->menubar == NULL) return 0;
  if (!gtk_widget_get_visible(s->menubar)) return 0;
  gtk_widget_measure(s->menubar, GTK_ORIENTATION_VERTICAL, -1, &minimum, &natural,
                     NULL, NULL);
  if (natural < 0) natural = 0;
  return natural;
}

/* 窗口销毁时把菜单栏那份自持引用放掉（控件树本身由 GTK 拆，这里只管我们自己
 * 拿的那一份）。幂等：没装菜单时什么都不做。 */
static void moonui_gtk_window_release_menu(GtkWidget *win) {
  MoonuiWinSlot *s = moonui_win_slot_of(win);
  if (s == NULL) return;
  if (s->menubar != NULL) {
    g_object_unref(s->menubar);
    s->menubar = NULL;
  }
  s->root = NULL;
}

/* 窗口被 GTK 直接销毁（不是走 Core 的 window_destroy）时的兜底清账：登记表不能
 * 留一个已释放的窗口指针，否则下一个同地址窗口会"继承"它的槽位（`T110` 那条老课）。
 * Core 主动销毁时 slot 已经先被清掉，这里查不到、什么都不做。 */
static void moonui_gtk_on_window_destroy(GtkWidget *win, gpointer data) {
  MoonuiWinSlot *s = moonui_win_slot_of(win);
  (void)data;
  if (s == NULL) return;
  moonui_gtk_window_release_menu(win);
  if (s->closing_cl != 0) moonbit_decref(s->closing_cl);
  if (s->resized_cl != 0) moonbit_decref(s->resized_cl);
  if (s->moved_cl != 0) moonbit_decref(s->moved_cl);
  memset(s, 0, sizeof(MoonuiWinSlot));
}

/* 闭包槽位换人：先把旧的那份松掉再装新的。mac 那侧 `moonui_native_take_slot`
 * 与 `moonui_native_key_drop_closure` 是同一件事（adapter.h 的「重复调用只换
 * 回调」），不松就每换一次漏一个 MoonBit 对象。 */
/* 带 id 的那一族闭包（菜单栏 / 上下文菜单）用这一条：`moonui_closure_replace`
 * 收的是 `void (*)(void *)`，而菜单回调是 `void (*)(void *, int)`——C 里这两个
 * 函数指针类型不兼容，硬转过去在 `-Werror` 下编不过（也不该转）。 */
static void moonui_closure_id_replace(moonui_closure_id_fn *slot_fn,
                                      void **slot_cl, moonui_closure_id_fn fn,
                                      void *closure) {
  if (*slot_cl != 0 && *slot_cl != closure) {
    moonbit_decref(*slot_cl);
  }
  *slot_fn = fn;
  *slot_cl = closure;
  if (closure != 0) {
    moonbit_incref(closure);
  }
}

static void moonui_closure_replace(moonui_closure_fn *slot_fn, void **slot_cl,
                                   moonui_closure_fn fn, void *closure) {
  if (*slot_cl != 0 && *slot_cl != closure) {
    moonbit_decref(*slot_cl);
  }
  *slot_fn = fn;
  *slot_cl = closure;
  if (closure != 0) {
    moonbit_incref(closure);
  }
}

/* 客户区尺寸变化走**轮询**（同 mac 侧的 T24/T39 那套「每圈问一次、只在差异上
 * 发」）。为什么不用信号：GTK4 的 GdkSurface 在 Wayland 下既不保证「窗口被挪」
 * 可读（客户端拿不到自己的位置），`layout`/`resize` 也不区分有没有真变，而
 * `gtk_widget_get_width/height` 是确定有的读数、且和 content_size 同一套口径。
 * 回声挡：程序自己 `set_content_size` 之后置 suppress_resize，下一圈看见的第一次
 * 变化按基准吞掉，不对 Core 报 Resize（adapter.h 那句「Core 自己发起的改尺寸
 * 不会回声成一条 Resize 事件」）。 */
static void moonui_poll_geometry(void) {
  int i;
  for (i = 0; i < MOONUI_WIN_SLOTS; ++i) {
    MoonuiWinSlot *s = &moonui_wins[i];
    int w, h;
    if (s->win == NULL) continue;
    /* 轮询量的是**客户区**（overlay，内容容器），不是整窗：GTK4 的 window
     * widget 把 CSD 标题栏也算在里头，量整窗会让 Core 以为客户区比实际高
     * （T297：Todo 的 Scroll 视口被量高 39px，滚到底也差一截）。overlay 还没
     * 建（没设内容）时退回整窗尺寸——那本来就是还没内容的窗口，量不到客户区。 */
    if (s->overlay != NULL) {
      w = gtk_widget_get_width(s->overlay);
      h = gtk_widget_get_height(s->overlay);
    } else {
      w = gtk_widget_get_width(s->win);
      h = gtk_widget_get_height(s->win);
    }
    if (w <= 0 || h <= 0) continue; /* 还没上屏：不算变化，也不算基准 */
    if (!s->geometry_seen) {
      s->geometry_seen = 1;
      s->last_w = w;
      s->last_h = h;
      s->suppress_resize = 0;
      /* 首次量到客户区时，它可能比建窗请求值矮一行（CSD 标题栏占了
       * default_size 里的一截，而 Core 初排用的是请求值）。发现不一致就补一条
       * Resize，把 Core 的布局校正到真实客户区（T297）。之后每圈的差异检测
       * 由下面照旧跑，不再走这里。 */
      if (s->resized_fn != 0 && s->overlay != NULL) {
        int dw = 0, dh = 0;
        gtk_window_get_default_size(GTK_WINDOW(s->win), &dw, &dh);
        if (w != dw || h != dh) s->resized_fn(s->resized_cl);
      }
      continue;
    }
    if (s->suppress_resize) {
      s->suppress_resize = 0;
      s->last_w = w;
      s->last_h = h;
      continue;
    }
    if (w == s->last_w && h == s->last_h) continue;
    s->last_w = w;
    s->last_h = h;
    if (s->resized_fn) s->resized_fn(s->resized_cl);
  }
}

/* ---- 文件拖入（T235 P6-10）----
 * 形状沿键盘/鼠标/组合那套共同约定：监听进程一份、通知不带内容、target 与
 * paths 当场读回（快照在调闭包之前写好，闭包返回之后没人再动）。
 *
 * GTK4 的接法是 GtkDropTarget + GDK_TYPE_FILE_LIST：GdkFileList 与
 * gdk_file_list_get_files 都是 4.6 引入的，正好落在本后端的最低版本闸上，
 * 没有跨版本分叉。落点挂在**窗口**上：GtkWindow 是 native surface 的拖拽
 * 目的地，窗口里的 GtkFixed / GtkDrawingArea 不消费文件拖拽（没有别的
 * GtkDropTarget 时事件沿父链递到窗口），与 mac 半「没有更深的 view 认文件
 * URL 时递退到窗口」同形，也与 Windows 半建窗即 DragAcceptFiles 同一位置。
 *
 * paths 的打包与 adapter.h 逐字一致：i32 count, count × (i32 字节数, UTF-8
 * 内容)，整数小端。C 侧只存这一份快照；读回复制成 moonbit_bytes_t，不做
 * 第二份缓存。空路径数组按「没有路径」清空快照——ABI 的读回口径是空 bytes
 * = 没有路径，与「反查不到 target」给出同一个回答。 */
static moonui_closure_fn moonui_drop_fn = 0;
static void *moonui_drop_closure = 0;
static moonui_ptr moonui_drop_target_ptr = 0;
static unsigned char *moonui_drop_paths_buf = 0;
static int moonui_drop_paths_len = 0;

static void moonui_drop_put_i32(unsigned char *p, int v) {
  p[0] = (unsigned char)(v & 0xFF);
  p[1] = (unsigned char)((v >> 8) & 0xFF);
  p[2] = (unsigned char)((v >> 16) & 0xFF);
  p[3] = (unsigned char)((v >> 24) & 0xFF);
}

static void moonui_drop_snapshot_clear(void) {
  if (moonui_drop_paths_buf != 0) free(moonui_drop_paths_buf);
  moonui_drop_paths_buf = 0;
  moonui_drop_paths_len = 0;
  moonui_drop_target_ptr = 0;
}

/* 0 = 快照已写好（count <= 0 表示清空）；-1 = 分配失败，快照保持空。 */
static int moonui_drop_snapshot_set(moonui_ptr target, char **paths, int count) {
  int i, total, off;
  unsigned char *buf;
  if (count <= 0) {
    moonui_drop_snapshot_clear();
    return 0;
  }
  total = 4;
  for (i = 0; i < count; ++i) total += 4 + (int)strlen(paths[i]);
  buf = (unsigned char *)malloc((size_t)total);
  if (buf == 0) {
    moonui_drop_snapshot_clear();
    return -1;
  }
  moonui_drop_put_i32(buf, count);
  off = 4;
  for (i = 0; i < count; ++i) {
    int n = (int)strlen(paths[i]);
    moonui_drop_put_i32(buf + off, n);
    off += 4;
    if (n > 0) memcpy(buf + off, paths[i], (size_t)n);
    off += n;
  }
  if (moonui_drop_paths_buf != 0) free(moonui_drop_paths_buf);
  moonui_drop_paths_buf = buf;
  moonui_drop_paths_len = total;
  moonui_drop_target_ptr = target;
  return 0;
}

/* "drop" 信号：value 里是 GdkFileList（boxed 传值）。刻意**非 static**：
 * canvas-pixel 真跑判据与生成物是两个翻译单元，要 extern 到它才能用真
 * GdkFileList 驱动一次完整的分发（与 moonui_gtk_focus_tab_step 同一条理由；
 * prelude 不参与生成器的 ABI 名字扫描，所以这不是一条 adapter.h ABI）。 */
gboolean moonui_gtk_on_file_drop(GtkDropTarget *target, const GValue *value,
                                 double x, double y, gpointer data) {
  GdkFileList *list;
  GSList *files, *it;
  char **paths;
  int count = 0, n = 0, i;
  (void)target;
  (void)x;
  (void)y;
  list = (GdkFileList *)g_value_get_boxed(value);
  if (list == NULL) {
    moonui_drop_snapshot_clear();
    return FALSE;
  }
  files = gdk_file_list_get_files(list);
  for (it = files; it != NULL; it = it->next) count += 1;
  if (count <= 0) {
    moonui_drop_snapshot_clear();
    return TRUE;
  }
  paths = (char **)calloc((size_t)count, sizeof(char *));
  if (paths == 0) return FALSE;
  for (it = files; it != NULL && n < count; it = it->next) {
    char *p = g_file_get_path((GFile *)it->data);
    if (p != NULL) paths[n++] = p;
  }
  moonui_drop_snapshot_set((moonui_ptr)(uintptr_t)data, paths, n);
  for (i = 0; i < n; ++i) g_free(paths[i]);
  free(paths);
  /* 约定「拖入的是文件」：一条路径都取不到（比如拖的是别的东西、GFile 没有
   * 本地路径）就不产事件，快照已在 set 里清空。 */
  if (moonui_drop_paths_len > 0 && moonui_drop_fn != 0) {
    moonui_drop_fn(moonui_drop_closure);
  }
  return TRUE;
}

static void moonui_gtk_filedrop_attach(GtkWidget *win) {
  GtkDropTarget *t;
  MoonuiWinSlot *s;
  if (win == NULL) return;
  t = gtk_drop_target_new(GDK_TYPE_FILE_LIST, GDK_ACTION_COPY);
  if (t == NULL) return;
  g_signal_connect(t, "drop", G_CALLBACK(moonui_gtk_on_file_drop), win);
  gtk_widget_add_controller(win, GTK_EVENT_CONTROLLER(t));
  /* 拖入探针 bit1 的账（P6-16）：落到 controller 上就以这条为准，不另设影子
   * 状态。槽在建窗时已经分配好（window_new → wslot_alloc 在前）。 */
  s = moonui_win_slot_of(win);
  if (s != NULL) s->filedrop_attached = 1;
}

/* ---- 输入法组合（T235 P6-13 / T251）----
 * adapter.h 的组合三问（target / phase / text）与 on_ime 监听是一套快照形状：
 * 通知不带内容，闭包在回调里当场读回。
 *
 * 相位源是控件自己那份 GtkIMContext 的 preedit 信号——**旁听，不接管**。
 * GTK3 的 gtk_editable_get_im_context 在 GTK4 被删，替代品
 * gtk_editable_set_input_interceptor 是 4.24 才有的；但 4.0 起另有两条公开
 * API 能把控件正在用的那份 context 取出来：
 *   - gtk_widget_observe_controllers() 枚举控件挂着的 controller；
 *   - 其中 GTK_IS_EVENT_CONTROLLER_KEY 的那只，
 *     gtk_event_controller_key_get_im_context() 就是它正在用来过滤按键的
 *     GtkIMContext。
 * GTK 4.6.9 源码是这条路的根据：gtktext.c 在 init 里建 im_context 并
 * gtk_event_controller_key_set_im_context() 设到自己的 key controller 上
 * （1943-1951）；GtkEntry / GtkPasswordEntry 的编辑视图是内部的 GtkText，
 * 经 gtk_editable_get_delegate() 取到（gtkentry.c 1081-1086 / 1483）；
 * GtkTextView 的 im_context 就在自己身上（gtktextview.c 2023-2030）。
 * 只是 g_signal_connect 旁听 preedit-start / preedit-changed / preedit-end /
 * commit，不换、不新挂 context，按键归属仍是 GTK 自己——与"自建 context 挂
 * 上去抢键"那条死路区别就在这里。
 *
 * 相位语义对齐 mac 半：从无到有发"开始"（相位 0，不带串）再发"进行"（相位 1，
 * 带当下组合串）；同一串不重复发"进行"；结束只发一次（相位 2，不带串），上屏
 * 全文仍走既有文本变化通道。changed 先于 start 到达时补发 start（有的输入法
 * 不发 preedit-start）。 */
static moonui_closure_fn moonui_ime_fn = 0;
static void *moonui_ime_closure = 0;

/* 快照：target 是外层 moonui 控件（0 = 没有），phase 见 adapter.h 编码。 */
static GtkWidget *moonui_ime_target_widget = 0;
static int moonui_ime_phase_now = 0;
static char *moonui_ime_text_now = 0;
/* 组合前态与上一轮发出的串（进程一份：组合一次只属于焦点所在的一只控件）。 */
static int moonui_ime_composing = 0;
static char *moonui_ime_last = 0;

static char *moonui_ime_dup(const char *s) {
  size_t n;
  char *out;
  if (s == 0) s = "";
  n = strlen(s);
  out = (char *)malloc(n + 1);
  if (out == 0) return 0;
  memcpy(out, s, n + 1);
  return out;
}

static void moonui_ime_clear_snapshot(void) {
  moonui_ime_target_widget = 0;
  moonui_ime_phase_now = 0;
  if (moonui_ime_text_now != 0) {
    free(moonui_ime_text_now);
    moonui_ime_text_now = 0;
  }
}

static void moonui_ime_reset_state(void) {
  moonui_ime_clear_snapshot();
  moonui_ime_composing = 0;
  if (moonui_ime_last != 0) {
    free(moonui_ime_last);
    moonui_ime_last = 0;
  }
}

static void moonui_ime_drop_listener(void) {
  if (moonui_ime_closure != 0) {
    moonbit_decref(moonui_ime_closure);
    moonui_ime_closure = 0;
  }
  moonui_ime_fn = 0;
}

/* 控件被销毁：只清"它的"快照（别的控件可能正接上）。 */
static void moonui_ime_forget(GtkWidget *w) {
  if (w != 0 && moonui_ime_target_widget == w) {
    moonui_ime_clear_snapshot();
    moonui_ime_composing = 0;
  }
}

/* 写快照再调监听（text 可为 0 = 这条相位不带串）。 */
static void moonui_ime_notify(GtkWidget *owner, int phase, const char *text) {
  if (moonui_ime_fn == 0) return;
  moonui_ime_target_widget = owner;
  moonui_ime_phase_now = phase;
  if (moonui_ime_text_now != 0) {
    free(moonui_ime_text_now);
    moonui_ime_text_now = 0;
  }
  moonui_ime_text_now = moonui_ime_dup(text);
  moonui_ime_fn(moonui_ime_closure);
}

/* 组合开始的公共前段：换 owner 时把上一只控件的状态清掉。 */
static void moonui_ime_begin(GtkWidget *owner) {
  if (moonui_ime_target_widget != owner) {
    moonui_ime_composing = 0;
    if (moonui_ime_last != 0) {
      free(moonui_ime_last);
      moonui_ime_last = 0;
    }
  }
  moonui_ime_notify(owner, 0, 0);
  moonui_ime_composing = 1;
  if (moonui_ime_last != 0) {
    free(moonui_ime_last);
    moonui_ime_last = 0;
  }
}

static void moonui_ime_on_start(GtkIMContext *ctx, gpointer data) {
  (void)ctx;
  if (moonui_ime_fn == 0) return;
  moonui_ime_begin((GtkWidget *)data);
}

static void moonui_ime_on_changed(GtkIMContext *ctx, gpointer data) {
  GtkWidget *owner = (GtkWidget *)data;
  char *str = 0;
  if (moonui_ime_fn == 0) return;
  if (moonui_ime_target_widget != owner) {
    moonui_ime_composing = 0;
    if (moonui_ime_last != 0) {
      free(moonui_ime_last);
      moonui_ime_last = 0;
    }
  }
  gtk_im_context_get_preedit_string(ctx, &str, 0, 0);
  if (str == 0 || str[0] == '\0') {
    if (moonui_ime_composing) {
      moonui_ime_composing = 0;
      moonui_ime_notify(owner, 2, 0);
      if (moonui_ime_last != 0) {
        free(moonui_ime_last);
        moonui_ime_last = 0;
      }
    }
  } else if (moonui_ime_composing != 0 && moonui_ime_last != 0 &&
             strcmp(moonui_ime_last, str) == 0) {
    /* 同串回声：不重复发"进行"。 */
  } else {
    if (!moonui_ime_composing) {
      moonui_ime_begin(owner);
    }
    moonui_ime_notify(owner, 1, str);
    if (moonui_ime_last != 0) free(moonui_ime_last);
    moonui_ime_last = moonui_ime_dup(str);
  }
  if (str != 0) g_free(str);
}

static void moonui_ime_on_end(GtkIMContext *ctx, gpointer data) {
  (void)ctx;
  if (moonui_ime_fn == 0) return;
  if (moonui_ime_target_widget != (GtkWidget *)data) return;
  if (!moonui_ime_composing) return;
  moonui_ime_composing = 0;
  moonui_ime_notify((GtkWidget *)data, 2, 0);
}

static void moonui_ime_on_commit(GtkIMContext *ctx, const char *str, gpointer data) {
  (void)ctx;
  (void)str;
  if (moonui_ime_fn == 0) return;
  if (moonui_ime_target_widget != (GtkWidget *)data) return;
  if (!moonui_ime_composing) return;
  moonui_ime_composing = 0;
  moonui_ime_notify((GtkWidget *)data, 2, 0);
}

/* 挂旁听。只在文本控件构造时调一次。 */
static void moonui_gtk_ime_attach(GtkWidget *w) {
  GtkWidget *edit = w;
  GListModel *model;
  GtkIMContext *ctx = 0;
  guint n, i;
  if (w == 0) return;
  if (GTK_IS_EDITABLE(w)) {
    GtkEditable *delegate = gtk_editable_get_delegate(GTK_EDITABLE(w));
    if (delegate != 0) edit = GTK_WIDGET(delegate);
  }
  model = gtk_widget_observe_controllers(edit);
  if (model == 0) return;
  n = g_list_model_get_n_items(model);
  for (i = 0; i < n && ctx == 0; ++i) {
    gpointer item = g_list_model_get_item(model, i);
    if (item != 0) {
      if (GTK_IS_EVENT_CONTROLLER_KEY(item)) {
        ctx = gtk_event_controller_key_get_im_context(GTK_EVENT_CONTROLLER_KEY(item));
      }
      g_object_unref(item);
    }
  }
  g_object_unref(model);
  if (ctx == 0) return;
  g_signal_connect(ctx, "preedit-start", G_CALLBACK(moonui_ime_on_start), w);
  g_signal_connect(ctx, "preedit-changed", G_CALLBACK(moonui_ime_on_changed), w);
  g_signal_connect(ctx, "preedit-end", G_CALLBACK(moonui_ime_on_end), w);
  g_signal_connect(ctx, "commit", G_CALLBACK(moonui_ime_on_commit), w);
}

/* ---- 后台任务（T235 P6-12）----
 * adapter.h 的 worker_run 契约：work 闭包在 worker 线程跑、land 闭包投回 UI
 * 线程；两支闭包各拿一份引用，各自的执行点回收；一次投递一条线程（detach）。
 *
 * 为什么线程落地在 C 里而不是 MoonBit：MoonBit 侧没有线程 API，native 运行时
 * 也没有跨线程形态的承诺（adapter.h 1837-1844 的判据）。这里照 mac 半的
 * pthread_create + detach 同形，只把「投回主线程」从 dispatch_async 换成
 * glib 的 g_idle_add——事件循环每圈 g_main_context_iteration 会把默认主上下文
 * 的 idle 源取走，落地因此总在 UI 线程、且不在泵的原生回调栈里。
 * 起跑失败的每一步都把两份引用退干净；投递失败（g_idle_add 回 0）由 worker
 * 自己退 land 那份——ABI 已经返回 0，只能保证不泄漏。 */
typedef struct MoonuiWorkerTask {
  moonui_closure_fn work_call;
  void *work_closure;
  moonui_closure_fn land_call;
  void *land_closure;
} MoonuiWorkerTask;

static gboolean moonui_worker_land(gpointer data) {
  MoonuiWorkerTask *t = (MoonuiWorkerTask *)data;
  t->land_call(t->land_closure);
  moonbit_decref(t->land_closure);
  free(t);
  return FALSE; /* G_SOURCE_REMOVE：一次投递只落地一次 */
}

static void *moonui_worker_main(void *arg) {
  MoonuiWorkerTask *t = (MoonuiWorkerTask *)arg;
  t->work_call(t->work_closure);
  moonbit_decref(t->work_closure);
  if (g_idle_add(moonui_worker_land, t) == 0) {
    moonbit_decref(t->land_closure);
    free(t);
  }
  return 0;
}

static int moonui_worker_spawn(moonui_closure_fn work_call, void *work_closure,
                               moonui_closure_fn land_call, void *land_closure) {
  pthread_t thread;
  MoonuiWorkerTask *t;
  if (work_call == 0 || work_closure == 0 || land_call == 0 || land_closure == 0) {
    return -1;
  }
  /* 引用在 spawn 前拿住、各自的执行点回收（mac 半同一条写法）。 */
  moonbit_incref(work_closure);
  moonbit_incref(land_closure);
  t = (MoonuiWorkerTask *)malloc(sizeof(MoonuiWorkerTask));
  if (t == 0) {
    moonbit_decref(work_closure);
    moonbit_decref(land_closure);
    return -1;
  }
  t->work_call = work_call;
  t->work_closure = work_closure;
  t->land_call = land_call;
  t->land_closure = land_closure;
  if (pthread_create(&thread, 0, moonui_worker_main, t) != 0) {
    moonbit_decref(work_closure);
    moonbit_decref(land_closure);
    free(t);
    return -1;
  }
  pthread_detach(thread);
  return 0;
}

/* ---- 信号处理器前向声明（静态，供 REAL 函数连接）---- */
/* P6-5b：Tab 焦点链定义在 prelude 末尾（那里窗口槽与控件槽都已就绪）。
 * 刻意非 static：canvas-pixel 真跑判据与生成物是两个翻译单元，要 extern 到
 * 它才能驱动「按链推进」；prelude 不参与生成器的 ABI 名字扫描（那只扫
 * IMPL_FILES 的 .inc），所以这不是一条 adapter.h ABI。 */
int moonui_gtk_focus_tab_step(GtkWidget *win, int backward);
/* Scroll 文档区的内容指针定义在 scroll_gtk.inc；widgets_gtk.inc 的
 * container_attach 在它之前 include，所以这里给一份前向声明。 */
static GtkWidget *moonui_gtk_scroll_content(GtkWidget *sw);
static gboolean moonui_on_close_request(GtkWindow *win, gpointer data);
static gboolean moonui_key_pressed(GtkEventControllerKey *self, guint keyval, guint keycode, GdkModifierType state, gpointer data);
static void moonui_key_released(GtkEventControllerKey *self, guint keyval, guint keycode, GdkModifierType state, gpointer data);
/* 自绘输入法键过滤（T392 ①的另半）：真实现定义在 canvas_gtk.inc（real 段，
 * 经 include 进同一份翻译单元）；mock 构建没有那份（.inc 在 #ifndef
 * MOONUI_MOCK_GTK 里），给一个"不吞键"的回退——mock 头也没有 GTK IM 类型，
 * 回退体不能引用它们。 */
#ifdef MOONUI_MOCK_GTK
static int moonui_canvas_ime_filter_key(GtkEventController *controller,
                                        GtkWidget *win) {
  (void)controller;
  (void)win;
  return 0;
}
#else
static int moonui_canvas_ime_filter_key(GtkEventController *controller,
                                        GtkWidget *win);
#endif
static void moonui_motion(GtkEventControllerMotion *self, double x, double y, gpointer data);
static void moonui_motion_leave(GtkEventControllerMotion *self, gpointer data);
static void moonui_click_pressed(GtkGestureClick *gesture, int n_press, double x, double y, gpointer data);
static void moonui_click_released(GtkGestureClick *gesture, int n_press, double x, double y, gpointer data);
static gboolean moonui_scroll(GtkEventControllerScroll *self, double dx, double dy, gpointer data);
static void moonui_gesture_zoom_begin(GtkGesture *g, GdkEvent *e, gpointer data);
static void moonui_gesture_zoom_scale(GtkGestureZoom *g, double scale, gpointer data);
static void moonui_gesture_zoom_end(GtkGesture *g, GdkEvent *e, gpointer data);
static void moonui_gesture_rotate_begin(GtkGesture *g, GdkEvent *e, gpointer data);
static void moonui_gesture_rotate_angle(GtkGestureRotate *g, double angle, double delta, gpointer data);
static void moonui_gesture_rotate_end(GtkGesture *g, GdkEvent *e, gpointer data);
static void moonui_gesture_swipe(GtkGestureSwipe *g, double vx, double vy, gpointer data);

/* ---- 信号处理器（静态，供 REAL 函数连接）---- */
static gboolean moonui_on_close_request(GtkWindow *win, gpointer data) {
  MoonuiWinSlot *slot = moonui_win_slot_of(GTK_WIDGET(win));
  (void)data;
  if (slot == NULL || slot->closing_fn == 0) {
    /* 没人订阅就放行 GTK 默认销毁——订阅了才由 Core 决定顺序（同 mac 的
     * windowShouldClose 返 NO 只在有回调时）。 */
    return FALSE;
  }
  slot->closing_fn(slot->closing_cl);
  return TRUE;
}
static gboolean moonui_key_pressed(GtkEventControllerKey *self, guint keyval, guint keycode, GdkModifierType state, gpointer data) {
  GtkWidget *win = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(self));
  const char *kn;
  int is_tab, backward, handled = 0, ime_consumed;
  (void)keycode; (void)data;
  moonui_key_name_store(keyval);
  /* 自绘输入法先看键（T392 ①的另半）：ime_active 时把窗口键喂给
   * GtkIMContext 的 filter_keypress。吞了只影响「GTK 默认」与「Tab 焦点链」——
   * 事件流照旧给 MoonBit 报 KeyDown（对齐 mac 的进程级监听先于 first
   * responder，且 apply_edit 在 ime 接管期间本就闸着，不会双插），不让 IM 吞
   * 键把按键对应用藏掉。 */
  ime_consumed = moonui_canvas_ime_filter_key(GTK_EVENT_CONTROLLER(self), win);
  /* 两条早退改写成条件块：Tab 无论如何都要走到下面的焦点链拦截，而事件流
   * 不动——Core 照旧在按下那一刻的持有者身上看到 KeyDown/KeyUp（adapter.h
   * :1806 的契约），只是 GTK 默认那套 z 序遍历被我们接管。 */
  if (moonui_key_name_buf[0] != '\0' && moonui_key_fn != 0) {
    /* adapter.h 的 target 契约：焦点控件是我们的控件就报控件，不是才报
     * 事件所属的窗口。tetris 的 KeyDown 订阅挂在 focusable 的自绘面上，
     * Core 派发按 target 精确匹配订阅——报窗口的话控件的订阅永远收不到
     * （niri 实测：空格开始不了游戏）。 */
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(win));
    moonui_key_target_ptr =
        (moonui_ptr)(uintptr_t)(focus != NULL && moonui_wslot_of(focus) != NULL
                                    ? focus
                                    : win);
    moonui_key_down = 1;
    moonui_key_mods = moonui_mods_of(state);
    moonui_key_fn(moonui_key_closure);
  }
  if (ime_consumed) return TRUE; /* IM 吞了：不给 GTK 默认、不走焦点链 */
  kn = gdk_keyval_name(keyval);
  /* 按 gdk_keyval_name 的**名字**认，不硬编码 keyval 数值（P6-4c 的 GEnum
   * 按名字查同一条纪律）。Shift+Tab 在 GDK 上是 ISO_Left_Tab，也有合成器
   * 报 Tab+Shift，两条都收。 */
  is_tab = (kn != NULL && (strcmp(kn, "Tab") == 0 ||
                           strcmp(kn, "ISO_Left_Tab") == 0));
  backward = (kn != NULL && strcmp(kn, "ISO_Left_Tab") == 0) ||
             ((state & GDK_SHIFT_MASK) != 0);
  if (is_tab) handled = moonui_gtk_focus_tab_step(win, backward);
  /* 有链并接管了才吞：空链交回 GTK 自己的 z 序（契约：空串 = 清空链）。 */
  return handled ? TRUE : FALSE;
}
static void moonui_key_released(GtkEventControllerKey *self, guint keyval, guint keycode, GdkModifierType state, gpointer data) {
  GtkWidget *win = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(self));
  (void)keycode; (void)data;
  moonui_key_name_store(keyval);
  if (moonui_key_name_buf[0] == '\0') return;
  if (moonui_key_fn == 0) return;
  {
    /* 与 pressed 同一张 target 契约（焦点控件优先）。 */
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(win));
    moonui_key_target_ptr =
        (moonui_ptr)(uintptr_t)(focus != NULL && moonui_wslot_of(focus) != NULL
                                    ? focus
                                    : win);
  }
  moonui_key_down = 0;
  moonui_key_mods = moonui_mods_of(state);
  moonui_key_fn(moonui_key_closure);
}
/* 手势挂在 GtkWindow 上，报的 (x,y) 是**整窗 widget 坐标**：GTK4 的 CSD 把标题栏
 * 算进 window widget（T296 量过 39px），装了菜单栏时客户区还在菜单栏下面一行。
 * 而 adapter.h 的鼠标坐标契约要**客户区原点**物理像素（mac 半转 contentView 同一
 * 课），canvas 的命中反查也拿客户区坐标对 bounds 账。不转的话每颗点击/悬停整体
 * 偏下「标题栏+菜单栏」高度，按钮全点不中、表格行点不中（T335）。overlay 就是客户
 * 区容器（content_size 同口径），canvas 面铺满它，故转到的 overlay 即客户区原点。
 * 窗口还没内容容器（overlay 为 NULL）或翻译失败时退回裸坐标，保持旧行为不崩。
 * GTK4.12 起这条 API 弃用（推荐 gtk_widget_compute_point），但后者 4.6 / 4.10 上
 * 没有，本仓最低口径是 4.6，所以仍用它（编译带弃用告警，不致命）。 */
static void moonui_client_xy(GtkWidget *win, double x, double y, double *cx, double *cy) {
  MoonuiWinSlot *s = moonui_win_slot_of(win);
  double tx = x, ty = y;
  if (s != NULL && s->overlay != NULL &&
      gtk_widget_translate_coordinates(win, s->overlay, x, y, &tx, &ty)) {
    *cx = tx; *cy = ty;
  } else {
    *cx = x; *cy = y;
  }
}
/* 指针捕获（T355）：三条纯函数，把命中反查结果按捕获态改写。为什么不直接
 * 写在 handler 里：mock 构建的 gtk_event_controller_get_current_event 恒返
 * NULL，handler 的按钮位/修饰位进不去，scripts/mock-gtk-selftest.c 只能拿
 * 显式 st / button 驱动纯函数，判据才是确定性真跑的。语义见 capture 全局量
 * 那段的注释（同 mac 半只认 LeftMouseDragged、只认同窗）。 */
static moonui_ptr moonui_capture_apply(moonui_ptr owner, GtkWidget *win,
                                       GdkModifierType st) {
  if (moonui_mouse_capture != NULL && moonui_mouse_capture_win == win &&
      (st & GDK_BUTTON1_MASK)) {
    return (moonui_ptr)(uintptr_t)moonui_mouse_capture;
  }
  return owner;
}
static void moonui_capture_pressed(moonui_ptr owner, GtkWidget *win, int button) {
  if (button != 0) {
    return;
  }
  if (owner != 0 &&
      moonui_widget_kind_of((GtkWidget *)(uintptr_t)owner) == 18) {
    moonui_mouse_capture = (GtkWidget *)(uintptr_t)owner;
    moonui_mouse_capture_win = win;
  } else {
    /* 左键按在非自绘面上则清掉旧捕获——防御：上一串的抬起若落在别的窗口
     * （GTK 不保证把抬起投回本窗），捕获会悬着，下一次按下无论落在哪都先
     * 重置，免得把拖拽投给一块早就不该接收的面。 */
    moonui_mouse_capture = NULL;
    moonui_mouse_capture_win = NULL;
  }
}
static moonui_ptr moonui_capture_release_owner(moonui_ptr owner, GtkWidget *win,
                                               int button) {
  if (button == 0 && moonui_mouse_capture != NULL &&
      moonui_mouse_capture_win == win) {
    moonui_ptr cap = (moonui_ptr)(uintptr_t)moonui_mouse_capture;
    moonui_mouse_capture = NULL;
    moonui_mouse_capture_win = NULL;
    return cap;
  }
  return owner;
}
static void moonui_motion(GtkEventControllerMotion *self, double x, double y, gpointer data) {
  GtkWidget *win = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(self));
  GdkEvent *ev = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(self));
  int scale = moonui_scale_of(win);
  GdkModifierType st = ev ? gdk_event_get_modifier_state(ev) : (GdkModifierType)0;
  double cx, cy;
  (void)data;
  moonui_client_xy(win, x, y, &cx, &cy);
  /* 命中反查在这里做、不在读回口子做：ABI 要的是"**这一颗**事件命中谁"，
   * 读回时再 pick 一次读到的是当时指针的位置，是另一件事。pick 要整窗坐标。 */
  moonui_mouse_owner_ptr = moonui_owner_at(win, x, y);
  /* 指针捕获（T355，同 mac 半只认 LeftMouseDragged）：左键在自绘面上按下后，
   * 这一串拖拽的命中反查不再作数，事件恒投给按下时的那块面——拖出面外/拖到
   * 别的控件上，动作仍属于起点面（UiSlider 拖出轨道边界跟手）。 */
  moonui_mouse_owner_ptr = moonui_capture_apply(moonui_mouse_owner_ptr, win, st);
  /* target 随命中（同 mac 半 hitTest 的分支）：命中控件报控件、空白报窗口，
   * Core 按 target 把 MouseMove 路由给控件（T355：此前恒报窗口，MouseMove
   * 到不了控件，UiSlider 拖不动）。canvas 的 DrawingArea 不进控件登记表，
   * owner_at 恒 0 → canvas 照旧拿 target=窗口认窗，两半都不受影响。 */
  moonui_mouse_target_ptr = moonui_mouse_owner_ptr != 0
      ? moonui_mouse_owner_ptr
      : (moonui_ptr)(uintptr_t)win;
  /* kind 2：没按住键是悬停移动、按住键是拖拽——两种在 ABI 里同一个 kind，
   * 差别只在 button 位（同 mac 的 *MouseDragged 与 hover 通道合流）。 */
  moonui_mouse_code = 2 * 8 + moonui_held_button(st);
  moonui_mouse_mods_val = moonui_mods_of(st);
  moonui_mouse_px = (int)llround(cx * scale);
  moonui_mouse_py = (int)llround(cy * scale);
  moonui_mouse_wx = x; moonui_mouse_wy = y;
  moonui_mouse_ldx = 0; moonui_mouse_ldy = 0;
  if (moonui_mouse_fn) moonui_mouse_fn(moonui_mouse_closure);
}
static void moonui_motion_leave(GtkEventControllerMotion *self, gpointer data) {
  GtkWidget *win = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(self));
  (void)data;
  moonui_mouse_target_ptr = (moonui_ptr)(uintptr_t)win;
  moonui_mouse_owner_ptr = 0;
  moonui_mouse_code = 5 * 8 + 0; /* kind 5 离开窗口 */
  moonui_mouse_mods_val = 0;
  if (moonui_mouse_fn) moonui_mouse_fn(moonui_mouse_closure);
}
static void moonui_click_pressed(GtkGestureClick *gesture, int n_press, double x, double y, gpointer data) {
  GtkWidget *win = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(gesture));
  GdkEvent *ev = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(gesture));
  int scale = moonui_scale_of(win);
  int button = ev ? moonui_map_button((int)gdk_button_event_get_button(ev)) : 0;
  int kind = (n_press == 2) ? 3 : 0; /* 第二击=双击（同 mac clickCount==2）；其余=按下 */
  double cx, cy;
  (void)data;
  if (button < 0) return; /* ABI 里没有这颗钮，整条丢掉 */
  /* T462：记下这一击，供 moonui_native_window_begin_move 交给合成器。 */
  if (ev != NULL && button == 0) {
    moonui_press_win = win;
    moonui_press_device = gdk_event_get_device(ev);
    moonui_press_button = gdk_button_event_get_button(ev);
    moonui_press_time = gdk_event_get_time(ev);
    moonui_press_x = x;
    moonui_press_y = y;
  }
  moonui_client_xy(win, x, y, &cx, &cy);
  moonui_mouse_owner_ptr = moonui_owner_at(win, x, y);
  /* 指针捕获（T355，同 mac 半）：左键在自绘面（kind 18）上按下 → 记下这块面，
   * 按下期间的拖拽/抬起都投给它；左键按在非自绘面上则清掉旧捕获（防御）。 */
  moonui_capture_pressed(moonui_mouse_owner_ptr, win, button);
  /* target 随命中（同 mac 半）：按下落在控件上报控件，空白报窗口（T355）。 */
  moonui_mouse_target_ptr = moonui_mouse_owner_ptr != 0
      ? moonui_mouse_owner_ptr
      : (moonui_ptr)(uintptr_t)win;
  moonui_mouse_code = kind * 8 + button;
  moonui_mouse_mods_val = ev ? moonui_mods_of(gdk_event_get_modifier_state(ev)) : 0;
  moonui_mouse_px = (int)llround(cx * scale);
  moonui_mouse_py = (int)llround(cy * scale);
  moonui_mouse_wx = x; moonui_mouse_wy = y;
  moonui_mouse_ldx = 0; moonui_mouse_ldy = 0;
  if (moonui_mouse_fn) moonui_mouse_fn(moonui_mouse_closure);
}
static void moonui_click_released(GtkGestureClick *gesture, int n_press, double x, double y, gpointer data) {
  GtkWidget *win = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(gesture));
  GdkEvent *ev = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(gesture));
  int scale = moonui_scale_of(win);
  int button = ev ? moonui_map_button((int)gdk_button_event_get_button(ev)) : 0;
  double cx, cy;
  (void)n_press; (void)data;
  if (button < 0) return;
  moonui_client_xy(win, x, y, &cx, &cy);
  moonui_mouse_owner_ptr = moonui_owner_at(win, x, y);
  /* 指针捕获（T355，同 mac 半）：左键抬起这一颗，若捕获在且同窗，投给捕获的
   * 那块面——抬起位置在面外时命中反查会指到空白/别的控件，但动作属于起点面；
   * 抬起这一颗投完捕获就清（之后面外的移动照旧按命中反查走）。 */
  moonui_mouse_owner_ptr =
      moonui_capture_release_owner(moonui_mouse_owner_ptr, win, button);
  /* target 随命中（同 mac 半）：抬起落在控件上报控件，空白报窗口（T355）。 */
  moonui_mouse_target_ptr = moonui_mouse_owner_ptr != 0
      ? moonui_mouse_owner_ptr
      : (moonui_ptr)(uintptr_t)win;
  moonui_mouse_code = 1 * 8 + button; /* kind 1 抬起 */
  moonui_mouse_mods_val = ev ? moonui_mods_of(gdk_event_get_modifier_state(ev)) : 0;
  moonui_mouse_px = (int)llround(cx * scale);
  moonui_mouse_py = (int)llround(cy * scale);
  moonui_mouse_wx = x; moonui_mouse_wy = y;
  moonui_mouse_ldx = 0; moonui_mouse_ldy = 0;
  if (moonui_mouse_fn) moonui_mouse_fn(moonui_mouse_closure);
}
static gboolean moonui_scroll(GtkEventControllerScroll *self, double dx, double dy, gpointer data) {
  GtkWidget *win = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(self));
  GdkEvent *ev = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(self));
  (void)data;
  moonui_mouse_target_ptr = (moonui_ptr)(uintptr_t)win;
  /* 滚轮事件自己不带坐标，命中反查只能拿上一颗鼠标事件的位置凑——这也是
   * mac 半的口径（滚轮落到自绘面身上靠的就是"光标当下在谁上面"）。pick 要整窗
   * 坐标，故用另存的 wx/wy，而不是客户区原点的 px/py（T335）。 */
  moonui_mouse_owner_ptr = moonui_owner_at(win, moonui_mouse_wx, moonui_mouse_wy);
  moonui_mouse_code = 4 * 8 + 0; /* kind 4 滚轮；button 位恒 0 */
  moonui_mouse_mods_val = ev ? moonui_mods_of(gdk_event_get_modifier_state(ev)) : 0;
  /* 这一格是**已知未校准**的转换，别当它已经对好了。T235 P8 把三个未知里
   * 两个查清、一个坐实为「当前口径下无解」：
   * ① 单位——ABI 要逻辑像素，而 mac 那边"一格滚轮 ≈ 3 行 × 每行 10 px = 30"。
   *    GTK 的文档把两种单位分得很清（gdk/gdkevents.h 的 GdkScrollUnit）：
   *    `GDK_SCROLL_UNIT_WHEEL` 是**格数**（1.0 = 一格），`GDK_SCROLL_UNIT_SURFACE`
   *    才是表面逻辑像素。要按单位分档乘倍数，本来该读
   *    `gtk_event_controller_scroll_get_unit()`——但它是 **GTK 4.8 起**才有的
   *    （头里 GDK_AVAILABLE_IN_4_8，GdkScrollUnit 也是 Since 4.8），而本后端的最低
   *    口径是 4.6（Ubuntu 22.04 系统那份），用了就过不了
   *    scripts/gtk4-sysroot-check.sh 的第二档。所以这里**原值透传**：读得到的就是
   *    GtkEventControllerScroll 给的 delta（不带 DISCRETE 旗标时 GTK 自己已把离散
   *    滚轮插值成 smooth 值）。要对齐 mac 那个 30，只有两条路——把最低版本抬到
   *    4.8，或在真机上量一次后按平台定倍数；两条都写在 TODO T235 P8 里。
   * ② 方向——ABI 正 = 往下/往右读；GTK 的 dy 正也是"内容往上走"，同向。
   *    "自然滚动"取反要等真机量（`isDirectionInvertedFromDevice` 的对位物）；
   *    GTK 4.20 才有 `GTK_EVENT_CONTROLLER_SCROLL_PHYSICAL_DIRECTION`，同样高于
   *    我们的最低口径，不能用来区分。
   * ③ pos——滚轮事件没有坐标，这里留的是上一颗鼠标事件的位置；ABI 的
   *    `Event::Scroll` 只带 delta、不消费 pos，所以不影响 Core。
   *
   * 顺带记一条 P8 查实的事：**GTK4 的公开头里没有任何 GdkEvent 构造函数**
   * （`gdk_event_new` / `gdk_key_event_new` / `gdk_scroll_event_new` 全都没有，
   * gdk_display_put_event 自 4.10 起弃用且仍要一个既存事件），所以"合成一个真
   * 事件喂进去"在进程内做不到。滚轮 delta 与 Tab 真派发都只能由**外部输入**驱动
   * （X 下 xdotool），即只能在 CI 的 xvfb 里量。 */
  moonui_mouse_ldx = (int)llround(dx);
  moonui_mouse_ldy = (int)llround(dy);
  if (moonui_mouse_fn) moonui_mouse_fn(moonui_mouse_closure);
  return FALSE;
}
/* 手势（P3.1，GTK4 触控板）：pinch/rotate/swipe。若 Linux 真机编译不过，可临时
 * 注释本段并把 moonui_native_on_gesture 改成 `return -1;`（同 Windows 口径）。 */
static void moonui_gesture_zoom_begin(GtkGesture *g, GdkEvent *e, gpointer data) {
  MoonuiWinSlot *slot = (MoonuiWinSlot *)data;
  (void)g; (void)e;
  moonui_gesture_kind = 0; moonui_gesture_phase = 0; /* began */
  moonui_gesture_target_ptr = (moonui_ptr)(uintptr_t)gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g));
  moonui_gesture_dir = 0; moonui_gesture_value = 0;
  if (slot) slot->last_zoom = 1.0;
  if (moonui_gesture_fn) moonui_gesture_fn(moonui_gesture_closure);
}
static void moonui_gesture_zoom_scale(GtkGestureZoom *g, double scale, gpointer data) {
  MoonuiWinSlot *slot = (MoonuiWinSlot *)data;
  double d = scale - (slot ? slot->last_zoom : 1.0);
  if (slot) slot->last_zoom = scale;
  (void)g;
  moonui_gesture_kind = 0; moonui_gesture_phase = 1; /* changed */
  moonui_gesture_value = (int64_t)llround(d * 1e6); /* 定点百万分之一 */
  if (moonui_gesture_fn) moonui_gesture_fn(moonui_gesture_closure);
}
static void moonui_gesture_zoom_end(GtkGesture *g, GdkEvent *e, gpointer data) {
  (void)g; (void)e; (void)data;
  moonui_gesture_kind = 0; moonui_gesture_phase = 2; /* ended */
  if (moonui_gesture_fn) moonui_gesture_fn(moonui_gesture_closure);
}
static void moonui_gesture_rotate_begin(GtkGesture *g, GdkEvent *e, gpointer data) {
  MoonuiWinSlot *slot = (MoonuiWinSlot *)data;
  (void)g; (void)e;
  moonui_gesture_kind = 1; moonui_gesture_phase = 0;
  moonui_gesture_target_ptr = (moonui_ptr)(uintptr_t)gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g));
  if (slot) slot->last_angle = 0.0;
  if (moonui_gesture_fn) moonui_gesture_fn(moonui_gesture_closure);
}
static void moonui_gesture_rotate_angle(GtkGestureRotate *g, double angle, double delta, gpointer data) {
  MoonuiWinSlot *slot = (MoonuiWinSlot *)data;
  (void)g; (void)slot;
  moonui_gesture_kind = 1; moonui_gesture_phase = 1;
  moonui_gesture_value = (int64_t)llround(delta * (180.0 / G_PI) * 1e6); /* 弧度→角度→定点 */
  if (moonui_gesture_fn) moonui_gesture_fn(moonui_gesture_closure);
}
static void moonui_gesture_rotate_end(GtkGesture *g, GdkEvent *e, gpointer data) {
  (void)g; (void)e; (void)data;
  moonui_gesture_kind = 1; moonui_gesture_phase = 2;
  if (moonui_gesture_fn) moonui_gesture_fn(moonui_gesture_closure);
}
static void moonui_gesture_swipe(GtkGestureSwipe *g, double vx, double vy, gpointer data) {
  (void)data;
  moonui_gesture_kind = 2; moonui_gesture_phase = 1; /* swipe 是离散事件，phase 恒 1 */
  moonui_gesture_target_ptr = (moonui_ptr)(uintptr_t)gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g));
  /* 方向：手指往哪儿划；vx<0 向右、>0 向左；vy<0 向下、>0 向上（同 mac 口径） */
  if (vx < 0) moonui_gesture_dir = 1;
  else if (vx > 0) moonui_gesture_dir = 0;
  else if (vy < 0) moonui_gesture_dir = 3;
  else if (vy > 0) moonui_gesture_dir = 2;
  else moonui_gesture_dir = 0;
  moonui_gesture_value = 0;
  if (moonui_gesture_fn) moonui_gesture_fn(moonui_gesture_closure);
}

/* ---- 对话框的 response → ABI 返回码（T235 P6-3）----
 * 这两条是**纯映射**，所以放在 prelude 而不是 dialogs_gtk.inc：假头构建会跳过
 * 那片手写实现（它要真 GtkMessageDialog），但映射本身与 GTK 无关，放在这里
 * scripts/mock-gtk-selftest.c 就能真跑判据。口径与 mac 那半逐字对齐（见
 * adapter_native.m 的 moonui_native_dialog_message / _confirm 返回处）：
 *   - message：只有一只按钮，"按了确定"与"面板被关掉"对调用方是同一件事（§24 的
 *     message 返回 Unit，这个区别没有地方放），一律 0；
 *   - confirm：只有 GTK_RESPONSE_YES 算"同意"，其余（NO / CANCEL / DELETE_EVENT /
 *     Esc / 直接关窗）一律 0——§24 的"取消返回 false"。 */
static int moonui_dialog_message_result(int response) {
  (void)response;
  return 0;
}
static int moonui_dialog_confirm_result(int response) {
  return response == GTK_RESPONSE_YES ? 1 : 0;
}

/* ---- 菜单树（T235 P6-4）----
 * 字节布局见 adapter.h 的菜单栏段（整数一律小端 i32；字符串 = i32 字节数 + UTF-8，
 * 不带 NUL）。这里把它解析成下面这棵结构，随后由 menus_gtk.inc 译成 GMenuModel。
 *
 * **为什么放在 prelude 而不是 menus_gtk.inc**：解析与格式化都不碰 GTK，假头构建
 * 照样能真跑判据（与 P6-3 那两条 response → 返回码同一考虑）。menus_gtk.inc 要
 * 真 GMenu/GtkPopoverMenuBar，在假头构建里整片被跳过，只在真链接闸里跑。
 *
 * 树是**一次调用的快照**：装完就没人再读它（dump 走原生模型，见 menus_gtk.inc），
 * 所以解析出来用完即释放，不做增量修改。
 */

#define MOONUI_MENU_ITEM 0
#define MOONUI_MENU_SEP 1
#define MOONUI_MENU_SUB 2

#define MOONUI_MENU_MAX_DEPTH 32

typedef struct MoonuiMenuNode MoonuiMenuNode;
struct MoonuiMenuNode {
  int kind;      /* MOONUI_MENU_ITEM / _SEP / _SUB */
  char *label;   /* 可点项与子菜单的文案；分隔线为 NULL */
  int id;        /* 可点项的 Core 编号（原样放进行动名，点击时送回） */
  int role;      /* 0 = Normal 1 = Check 2 = Radio */
  int checked;
  int enabled;
  int has_shortcut;
  int mods;      /* bit0 ctrl bit1 alt bit2 shift bit3 meta */
  char *key;     /* Core 词表的键名（event.mbt）；无组合时 NULL */
  MoonuiMenuNode *children;
  int child_count;
};

typedef struct {
  char *label;
  MoonuiMenuNode *nodes;
  int node_count;
} MoonuiMenu;

typedef struct {
  MoonuiMenu *menus;
  int menu_count;
} MoonuiMenuTree;

/* 解析游标。`bad` 一旦立起来，后面每个读口都只返回零值——调用方只在最后看一次，
 * 不在每个字段后写检查（半棵树的状态没有意义，装一半的菜单栏比装不上更难查）。 */
typedef struct {
  const unsigned char *p;
  int len;
  int pos;
  int bad;
} MoonuiMenuCursor;

static int moonui_menu_u8(MoonuiMenuCursor *c) {
  if (c->bad || c->pos >= c->len) {
    c->bad = 1;
    return 0;
  }
  return (int)c->p[c->pos++];
}

static int moonui_menu_i32(MoonuiMenuCursor *c) {
  unsigned v;
  if (c->bad || c->pos + 4 > c->len) {
    c->bad = 1;
    return 0;
  }
  v = (unsigned)c->p[c->pos] | ((unsigned)c->p[c->pos + 1] << 8) |
      ((unsigned)c->p[c->pos + 2] << 16) | ((unsigned)c->p[c->pos + 3] << 24);
  c->pos += 4;
  return (int)v;
}

static char *moonui_menu_str(MoonuiMenuCursor *c) {
  int n = moonui_menu_i32(c);
  char *s;
  if (c->bad || n < 0 || n > c->len - c->pos) {
    c->bad = 1;
    return NULL;
  }
  s = (char *)malloc((size_t)n + 1);
  if (s == NULL) {
    c->bad = 1;
    return NULL;
  }
  if (n > 0) memcpy(s, c->p + c->pos, (size_t)n);
  s[n] = '\0';
  c->pos += n;
  return s;
}

static void moonui_menu_nodes_free(MoonuiMenuNode *nodes, int count) {
  int i;
  if (nodes == NULL) return;
  for (i = 0; i < count; ++i) {
    free(nodes[i].label);
    free(nodes[i].key);
    moonui_menu_nodes_free(nodes[i].children, nodes[i].child_count);
  }
  free(nodes);
}

static void moonui_menu_tree_free(MoonuiMenuTree *t) {
  int i;
  if (t == NULL) return;
  for (i = 0; i < t->menu_count; ++i) {
    free(t->menus[i].label);
    moonui_menu_nodes_free(t->menus[i].nodes, t->menus[i].node_count);
  }
  free(t->menus);
  memset(t, 0, sizeof(*t));
}

/* 解析 n 个同级节点。递归由 depth 兜底：故意做深的树（或坏输入造成的环状读法）
 * 在这里被拒，而不是把栈打穿。 */
static MoonuiMenuNode *moonui_menu_nodes(MoonuiMenuCursor *c, int n, int depth,
                                         int *out_count) {
  MoonuiMenuNode *nodes;
  int i;
  *out_count = 0;
  if (c->bad || n < 0) {
    c->bad = 1;
    return NULL;
  }
  if (n == 0) return NULL;
  if (depth > MOONUI_MENU_MAX_DEPTH) {
    c->bad = 1;
    return NULL;
  }
  nodes = (MoonuiMenuNode *)calloc((size_t)n, sizeof(MoonuiMenuNode));
  if (nodes == NULL) {
    c->bad = 1;
    return NULL;
  }
  for (i = 0; i < n; ++i) {
    int kind = moonui_menu_u8(c);
    if (c->bad) break;
    nodes[i].kind = kind;
    if (kind == MOONUI_MENU_SEP) {
      continue;
    }
    if (kind == MOONUI_MENU_ITEM) {
      nodes[i].label = moonui_menu_str(c);
      nodes[i].id = moonui_menu_i32(c);
      nodes[i].role = moonui_menu_u8(c);
      nodes[i].checked = moonui_menu_u8(c);
      nodes[i].enabled = moonui_menu_u8(c);
      nodes[i].has_shortcut = moonui_menu_u8(c);
      if (nodes[i].has_shortcut) {
        nodes[i].mods = moonui_menu_u8(c);
        nodes[i].key = moonui_menu_str(c);
      }
    } else if (kind == MOONUI_MENU_SUB) {
      int sub_n;
      nodes[i].label = moonui_menu_str(c);
      sub_n = moonui_menu_i32(c);
      if (c->bad) break;
      nodes[i].children = moonui_menu_nodes(c, sub_n, depth + 1,
                                            &nodes[i].child_count);
      if (c->bad) break;
    } else {
      /* 未知 kind：整棵树作废（adapter.h 的 -1 那一支）。 */
      c->bad = 1;
      break;
    }
  }
  if (c->bad) {
    moonui_menu_nodes_free(nodes, n);
    return NULL;
  }
  *out_count = n;
  return nodes;
}

/* 顶层：version(1) + menu_count(i32) + menu_count × menu。
 * 最短合法树是 5 字节（空的菜单栏 = 把菜单拆掉）。返回 0 / -1。
 * 与 mac 半同一口径：不要求把字节读干净（多出来的尾巴不看）。 */
static int moonui_menu_parse(const char *data, int len, MoonuiMenuTree *out) {
  MoonuiMenuCursor c;
  int version;
  int count;
  int i;
  memset(out, 0, sizeof(*out));
  if (data == NULL || len < 5) return -1;
  c.p = (const unsigned char *)data;
  c.len = len;
  c.pos = 0;
  c.bad = 0;
  version = moonui_menu_u8(&c);
  count = moonui_menu_i32(&c);
  if (c.bad || version != 1 || count < 0 || count > 4096) return -1;
  if (count == 0) return 0;
  out->menus = (MoonuiMenu *)calloc((size_t)count, sizeof(MoonuiMenu));
  if (out->menus == NULL) return -1;
  out->menu_count = count;
  for (i = 0; i < count; ++i) {
    int node_n;
    out->menus[i].label = moonui_menu_str(&c);
    node_n = moonui_menu_i32(&c);
    if (c.bad) {
      moonui_menu_tree_free(out);
      return -1;
    }
    out->menus[i].nodes =
        moonui_menu_nodes(&c, node_n, 1, &out->menus[i].node_count);
    if (c.bad) {
      moonui_menu_tree_free(out);
      return -1;
    }
  }
  return 0;
}

/* ---- dump 的字符串拼接（不用 GString：这一段要在假头构建里也能编）---- */

typedef struct {
  char *p;
  size_t len;
  size_t cap;
} MoonuiMenuText;

static void moonui_menu_text_putn(MoonuiMenuText *t, const char *s, size_t n) {
  if (t->len + n + 1 > t->cap) {
    size_t cap = t->cap == 0 ? 64 : t->cap;
    while (cap < t->len + n + 1) cap *= 2;
    {
      char *p = (char *)realloc(t->p, cap);
      if (p == NULL) return; /* 内存没了：保留已有前缀，判据会红在内容上 */
      t->p = p;
      t->cap = cap;
    }
  }
  if (n > 0) memcpy(t->p + t->len, s, n);
  t->len += n;
  t->p[t->len] = '\0';
}

static void moonui_menu_text_put(MoonuiMenuText *t, const char *s) {
  if (s != NULL) moonui_menu_text_putn(t, s, strlen(s));
}

static void moonui_menu_text_put_int(MoonuiMenuText *t, int v) {
  char buf[16];
  int i = 0;
  unsigned u;
  if (v < 0) {
    moonui_menu_text_put(t, "-");
    u = (unsigned)(-(v + 1)) + 1u;
  } else {
    u = (unsigned)v;
  }
  do {
    buf[i++] = (char)('0' + (u % 10u));
    u /= 10u;
  } while (u > 0 && i < (int)sizeof(buf));
  while (i > 0) moonui_menu_text_putn(t, &buf[--i], 1);
}

/* 组合这一栏：与 mac / Windows 两份逐字符一致（adapter.h 那段）。
 * 有组合时是"修饰键字母 + 键名"，一个修饰键都没有写 "-"；没有组合写 "."。 */
static void moonui_menu_format_combo(MoonuiMenuText *t, int has_shortcut,
                                     int mods, const char *key) {
  if (!has_shortcut || key == NULL) {
    moonui_menu_text_put(t, ".");
    return;
  }
  if (mods & 1) moonui_menu_text_put(t, "C");
  if (mods & 2) moonui_menu_text_put(t, "A");
  if (mods & 4) moonui_menu_text_put(t, "S");
  if (mods & 8) moonui_menu_text_put(t, "M");
  if (mods == 0) moonui_menu_text_put(t, "-");
  moonui_menu_text_put(t, key);
}

/* 可点项那一段：#<id>:<role><check><enabled>:<label>:<sc>
 * 单独成函数是为了让 menus_gtk.inc 的"走原生模型"那份能逐字复用同一套格式
 * ——判据比对的就是同一个拼法，不给两边写歪的机会。 */
static void moonui_menu_format_item(MoonuiMenuText *t, int id, int role,
                                    int checked, int enabled, const char *label,
                                    int has_shortcut, int mods,
                                    const char *key) {
  moonui_menu_text_put(t, "#");
  moonui_menu_text_put_int(t, id);
  moonui_menu_text_put(t, ":");
  if (role == 1) {
    moonui_menu_text_put(t, checked ? "c+" : "c-");
  } else if (role == 2) {
    moonui_menu_text_put(t, checked ? "r+" : "r-");
  } else {
    moonui_menu_text_put(t, "n.");
  }
  moonui_menu_text_put(t, enabled ? "e" : "d");
  moonui_menu_text_put(t, ":");
  moonui_menu_text_put(t, label != NULL ? label : "");
  moonui_menu_text_put(t, ":");
  moonui_menu_format_combo(t, has_shortcut, mods, key);
}

/* 一棵解析好的树 → adapter.h 约定的那根文本。只给纯逻辑判据用（真后端那份
 * 读的是原生模型，见 menus_gtk.inc），两边的拼法共用上面两个 format 函数。 */
static void moonui_menu_dump_nodes(MoonuiMenuText *t, const MoonuiMenuNode *nodes,
                                   int count) {
  int i;
  for (i = 0; i < count; ++i) {
    const MoonuiMenuNode *n = &nodes[i];
    if (i > 0) moonui_menu_text_put(t, ",");
    if (n->kind == MOONUI_MENU_SEP) {
      moonui_menu_text_put(t, "-");
    } else if (n->kind == MOONUI_MENU_SUB) {
      moonui_menu_text_put(t, "+");
      moonui_menu_text_put(t, n->label != NULL ? n->label : "");
      moonui_menu_text_put(t, "{");
      moonui_menu_dump_nodes(t, n->children, n->child_count);
      moonui_menu_text_put(t, "}");
    } else {
      moonui_menu_format_item(t, n->id, n->role, n->checked, n->enabled,
                              n->label, n->has_shortcut, n->mods, n->key);
    }
  }
}

static void moonui_menu_dump_tree(MoonuiMenuText *t, const MoonuiMenuTree *tree) {
  int i;
  for (i = 0; i < tree->menu_count; ++i) {
    if (i > 0) moonui_menu_text_put(t, ";");
    moonui_menu_text_put(t, tree->menus[i].label != NULL ? tree->menus[i].label
                                                         : "");
    moonui_menu_text_put(t, "{");
    moonui_menu_dump_nodes(t, tree->menus[i].nodes, tree->menus[i].node_count);
    moonui_menu_text_put(t, "}");
  }
}

/* ---- 主题 / 样式的纯逻辑（T235 P6-4b）----
 * 与 P6-3 的 response 映射同一条理由：放 prelude，假头构建里也能真跑
 * （scripts/mock-gtk-selftest.c 第 10 组）。真 GTK 对象那半在 theme_gtk.inc。
 *
 * CSS 口径（2026-11-09 真 GTK4 4.24 探针实测）：
 *   - font-size / border-radius 写 px，小数三位也能吃（14.500px → 14.5px，
 *     Pango 读到 14.5×1024）；pt 与 px 在 Pango 读数上无差别，不绕 pt。
 *   - font-weight 400/500/700 三档都能被 Pango 兑现（mac 半只有两档，Medium
 *     退 Regular——各平台按自己的能力消费，不改契约）。
 *   - font-family 只写进 use_fg 的 kind；族名加双引号、内部的 " 与 \ 逐个
 *     反斜杠转义（族名可含空格，如 "Noto Sans CJK SC"，不加引号会被 CSS 拆成
 *     多个标识符）；NULL / 空串不写这一行（§32 的"空串 = 系统默认"）。
 *   - 每个 widget 一条 .moonui-w-<hex> 规则，由唯一 CSS class 认领；同一只
 *     provider 重灌 load_from_data 会即时更新，不需要重建 provider。 */

/* permille → "N.mmm"（不引 stdio：生成物只有 string.h / stdlib.h）。 */
static void moonui_menu_text_put_permille(MoonuiMenuText *t, int v) {
  int frac;
  if (v < 0) return;
  moonui_menu_text_put_int(t, v / 1000);
  moonui_menu_text_put(t, ".");
  frac = v % 1000;
  if (frac < 100) moonui_menu_text_put(t, "0");
  if (frac < 10) moonui_menu_text_put(t, "0");
  moonui_menu_text_put_int(t, frac);
}

static int moonui_gtk_style_weight_css(int weight) {
  if (weight == 2) return 700;
  if (weight == 1) return 500;
  return 400; /* 0 = Regular；未知值也按 Regular，不发明第四档 */
}

/* 按 kind 决定消费面（与 mac 半 adapter_native.m 的三处定点豁免同形）：
 *   17 Panel / 1 Button / 14 MenuRow / 2 TextInput / 4 Password /
 *   10 Multiline 吃 bg + radius；
 *   0 Label / 1 Button / 14 MenuRow / 2 TextInput / 4 Password /
 *   10 Multiline 吃 fg + font + weight。
 * 14 与 Button 同形：MenuRow 是「选中高亮的扁平行」，T115① 在 mac/win 上
 * 就是那块实色铺底。2 TextInput 是 T340 niri 订正补的消费面：整窗强制
 * 浅色后，输入框还是 GTK 主题深色件，应用下发的白底深字落不进去。
 * 4 Password / 10 Multiline 与 2 同形（T397）：它们也是编辑控件，深色皮肤
 * 下框内同样是主题色件，缺了这两只，密码框/多行框在深色皮肤里露系统白底。
 * 其余 kind 返回 -1（调用方据此"静默忽略、返回 0"）。
 * -1 是"未设置"哨兵：那一项不写进 CSS；state 里保留上次的值，由调用方累积。 */
static int moonui_gtk_style_css(MoonuiMenuText *t, const char *cls, int kind,
                                int64_t bg, int64_t fg, int radius_pm,
                                int font_pm, int weight, const char *family,
                                int64_t ph_rgb, int ph_alpha) {
  int use_bg = (kind == 17 || kind == 1 || kind == 14 || kind == 2 ||
                kind == 4 || kind == 10);
  int use_fg = (kind == 0 || kind == 1 || kind == 14 || kind == 2 ||
                kind == 4 || kind == 10);
  if (t == NULL || cls == NULL || (!use_bg && !use_fg)) return -1;
  moonui_menu_text_put(t, ".");
  moonui_menu_text_put(t, cls);
  moonui_menu_text_put(t, " {\n");
  if (use_bg && bg >= 0) {
    moonui_menu_text_put(t, "  background-color: rgb(");
    moonui_menu_text_put_int(t, (int)((bg >> 16) & 0xFF));
    moonui_menu_text_put(t, ",");
    moonui_menu_text_put_int(t, (int)((bg >> 8) & 0xFF));
    moonui_menu_text_put(t, ",");
    moonui_menu_text_put_int(t, (int)(bg & 0xFF));
    moonui_menu_text_put(t, ");\n");
  }
  if (use_bg && radius_pm >= 0) {
    moonui_menu_text_put(t, "  border-radius: ");
    moonui_menu_text_put_permille(t, radius_pm);
    moonui_menu_text_put(t, "px;\n");
  }
  if (use_fg && fg >= 0) {
    moonui_menu_text_put(t, "  color: rgb(");
    moonui_menu_text_put_int(t, (int)((fg >> 16) & 0xFF));
    moonui_menu_text_put(t, ",");
    moonui_menu_text_put_int(t, (int)((fg >> 8) & 0xFF));
    moonui_menu_text_put(t, ",");
    moonui_menu_text_put_int(t, (int)(fg & 0xFF));
    moonui_menu_text_put(t, ");\n");
  }
  if (use_fg && font_pm >= 0) {
    moonui_menu_text_put(t, "  font-size: ");
    moonui_menu_text_put_permille(t, font_pm);
    moonui_menu_text_put(t, "px;\n");
  }
  if (use_fg && weight >= 0) {
    moonui_menu_text_put(t, "  font-weight: ");
    moonui_menu_text_put_int(t, moonui_gtk_style_weight_css(weight));
    moonui_menu_text_put(t, ";\n");
  }
  if (use_fg && family != NULL && family[0] != '\0') {
    /* 字体族名加引号、反斜杠转义——族名可含空格（"Noto Sans CJK SC"），
     * 不加引号会被 CSS 拆成多个标识符。单引号/双引号统一转成 \"。 */
    const char *p;
    moonui_menu_text_put(t, "  font-family: \"");
    for (p = family; *p != '\0'; ++p) {
      if (*p == '"' || *p == '\\') moonui_menu_text_put(t, "\\");
      moonui_menu_text_putn(t, p, 1);
    }
    moonui_menu_text_put(t, "\";\n");
  }
  moonui_menu_text_put(t, "}\n");
  /* `T501` 占位文案颜色：GtkText 的 CSS 节点树是 text > placeholder
   * （docs.gtk.org/gtk4/class.Text.html），用后代替选择器避开中间节点名。
   * 只对单行输入（2）/密码框（4）生效——多行 GtkTextView 没有占位属性。 */
  if ((kind == 2 || kind == 4) && ph_rgb >= 0 && ph_alpha >= 0) {
    moonui_menu_text_put(t, ".");
    moonui_menu_text_put(t, cls);
    moonui_menu_text_put(t, " placeholder {\n  color: rgba(");
    moonui_menu_text_put_int(t, (int)((ph_rgb >> 16) & 0xFF));
    moonui_menu_text_put(t, ",");
    moonui_menu_text_put_int(t, (int)((ph_rgb >> 8) & 0xFF));
    moonui_menu_text_put(t, ",");
    moonui_menu_text_put_int(t, (int)(ph_rgb & 0xFF));
    moonui_menu_text_put(t, ",");
    moonui_menu_text_put_permille(t, ph_alpha);
    moonui_menu_text_put(t, ");\n}\n");
  }
  return (int)t->len;
}

/* 系统深色的判定（4.6 与 4.20+ 两条读口都覆盖）。
 * scheme 是 gtk-interface-color-scheme 的当前值；dark_value / light_value 是
 * 运行时按 GEnum nick 查出来的枚举值（-1 = 4.6 上没有这个属性）。
 * 口径：新属性明确 DARK → 1、明确 LIGHT → 0（不再看老属性，避免"系统说浅色、
 * 应用偏好说深色"时撒谎）；DEFAULT / UNSUPPORTED / 属性不存在 → 回落到
 * 4.0 起就有的 prefer-dark 与 gtk-theme-name（Adwaita:dark / Adwaita-dark）。
 * 全都读不到一律 0（adapter.h：读不到不是失败，猜错的代价与"没接"相同）。 */
static int moonui_gtk_theme_dark(int scheme, int dark_value, int light_value,
                                 int prefer_dark, const char *theme_name) {
  char lower[128];
  int i;
  if (dark_value >= 0 && scheme == dark_value) return 1;
  if (light_value >= 0 && scheme == light_value) return 0;
  if (prefer_dark) return 1;
  if (theme_name == NULL) return 0;
  for (i = 0; theme_name[i] != '\0' && i < (int)sizeof(lower) - 1; ++i) {
    char c = theme_name[i];
    lower[i] = (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c;
  }
  lower[i] = '\0';
  return strstr(lower, "dark") != NULL ? 1 : 0;
}

/* ---- 无障碍的纯逻辑（T235 P6-4c）----
 * 放 prelude 的同一条理由：假头构建里也能真跑（scripts/mock-gtk-selftest.c
 * 第 11 组）。真 GTK 对象那半在 a11y_gtk.inc。
 *
 * 口径（2026-11-09 真 GTK4 4.24 探针实测）：
 *   - role 是 Core 的 AccessRole 声明序号 0..9；这里只给 GTK 枚举**名字**，
 *     真 GTK 侧按名字查 GEnum 值（4.6 / 4.24 枚举值若增删都不会写错）。
 *   - state 位包 bit0=visible、bit1=enabled、bits2-3=checked。前两位是 GTK
 *     按 widget 活值自己算的（set_sensitive 一调 DISABLED 立刻变），注记快照
 *     会像 T58 的 MSAA 那样撒谎，所以这里**只解 checked**。
 *   - 4.20+ 的 gtk-interface-contrast 是 MORE/LESS/NO_PREFERENCE/UNSUPPORTED
 *     四档；4.6 上属性不存在，回落到 gtk-theme-name / gtk-icon-theme-name
 *     里的 HighContrast 线索。GNOME 的高对比主题叫 HighContrast，不是 "dark"。
 *   - (ptr,len) 是 UTF-8 字节串、不保证 NUL 结尾，也可能内嵌 NUL；按长度复制。
 */

/* role 序号 → GTK 枚举名字（名字是 4.0 就有的，编译期引用常量值反而脆）。 */
static const char *moonui_gtk_a11y_role_name(int role) {
  static const char *const names[] = {
    "GTK_ACCESSIBLE_ROLE_LABEL",         /* 0 Text（静态文本）*/
    "GTK_ACCESSIBLE_ROLE_BUTTON",        /* 1 Button */
    "GTK_ACCESSIBLE_ROLE_CHECKBOX",      /* 2 CheckBox */
    "GTK_ACCESSIBLE_ROLE_TEXT_BOX",      /* 3 TextBox */
    "GTK_ACCESSIBLE_ROLE_GROUP",         /* 4 Group */
    "GTK_ACCESSIBLE_ROLE_LIST",          /* 5 List */
    "GTK_ACCESSIBLE_ROLE_LIST_ITEM",     /* 6 ListItem */
    "GTK_ACCESSIBLE_ROLE_WINDOW",        /* 7 Window */
    "GTK_ACCESSIBLE_ROLE_SLIDER",        /* 8 SliderRole */
    "GTK_ACCESSIBLE_ROLE_PROGRESS_BAR"   /* 9 ProgressRole */
  };
  if (role < 0 || role >= (int)(sizeof(names) / sizeof(names[0]))) return NULL;
  return names[role];
}

/* 只取 bits2-3：0=无此态、1=未勾、2=已勾、3=混合。bit0/bit1 显式不读。 */
static int moonui_gtk_a11y_checked(int state) {
  return (state >> 2) & 3;
}

/* (ptr,len) → NUL 结尾副本；NULL / len<=0 给 NULL（调用方据此 reset 属性）。
 * 不能用 strdup：Core 的 Bytes 是 UTF-8 字节串，不保证以 NUL 结尾。 */
static char *moonui_gtk_a11y_text(const char *p, int len) {
  char *out;
  if (p == NULL || len <= 0) return NULL;
  out = (char *)calloc((size_t)len + 1, 1);
  if (out == NULL) return NULL;
  memcpy(out, p, (size_t)len);
  return out;
}

/* 主题名里有没有高对比线索（大小写归一 + 子串，与 P6-4b 判 dark 同形）。
 * 是启发式：Adwaita-highcontrastish 这类名字也会被算进来，边界记在 TODO。 */
static int moonui_gtk_a11y_hc_name(const char *name) {
  char lower[128];
  int i;
  if (name == NULL) return 0;
  for (i = 0; name[i] != '\0' && i < (int)sizeof(lower) - 1; ++i) {
    char c = name[i];
    lower[i] = (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c;
  }
  lower[i] = '\0';
  return (strstr(lower, "highcontrast") != NULL ||
          strstr(lower, "high-contrast") != NULL) ? 1 : 0;
}

/* 减少动态效果：gtk-enable-animations 的反面。读不到一律 0（偏好关）。 */
static int moonui_gtk_a11y_reduced_motion(int has_prop, int enable_animations) {
  if (!has_prop) return 0;
  return enable_animations ? 0 : 1;
}

/* 高对比读数。more/less/no_pref/unsupported 是运行时按 GEnum 名字查出来的值
 * （-1 = 4.6 上属性不存在）。明确 MORE → 1、明确 LESS → 0（都不看主题名）；
 * NO_PREFERENCE / UNSUPPORTED / 属性不存在 → 回落主题名；未来冒出的未知枚举
 * 不乱猜，按没开。 */
static int moonui_gtk_a11y_high_contrast(int contrast, int more, int less,
                                          int no_pref, int unsupported,
                                          const char *theme,
                                          const char *icon_theme) {
  if (more >= 0 && contrast == more) return 1;
  if (less >= 0 && contrast == less) return 0;
  if (more >= 0 && contrast >= 0 &&
      contrast != no_pref && contrast != unsupported) return 0;
  return (moonui_gtk_a11y_hc_name(theme) ||
          moonui_gtk_a11y_hc_name(icon_theme)) ? 1 : 0;
}

/* ---- 控件叶子 / 焦点链 / 自绘面点击的纯逻辑（T235 P6-5 + P6-5b）----
 * 放 prelude 的同一条理由：不碰 GTK，假头构建也能真跑（scripts/
 * mock-gtk-selftest.c 第 12、13 组）。真 GTK 对象那半在 leaves_gtk.inc /
 * focus_gtk.inc / scroll_gtk.inc。
 *
 * 这里是**唯一**一张 kind 到构造形态的映射：widget_new 与文案/勾选/回调那几条
 * 都从它派生，不在 .inc 里再写一遍 kind 列表。P6-4b 那次负控制全绿的成因就是
 * "两处各写一遍护栏，只拆一处是等价变换"，别再踩。
 *
 * kind 编码来自 adapter.h 控件段与 native-abi/native_abi.mbt 的 kind_code：
 * 0 Label / 1 Button / 2 TextInput / 3 Checkbox / 4 PasswordInput /
 * 5 Separator / 13 VSeparator / 14 MenuRow / 15 Scroll / 16 Image /
 * 17 Panel / 18 Custom / 19 WebView；6..12 走专属构造入口，不进这张表。
 * P6-5b 起 14（GtkToggleButton）与 15（GtkScrolledWindow + GtkViewport +
 * GtkFixed 文档区）落地；19 WebView 仍**如实缺席**——GTK4 本体没有 WebView，
 * WebKitGTK 是另一份依赖，不在这套 4.6 sysroot 里，造空壳冒充控件会让 Core
 * 以为建成了（与中性桩 return 0 那种谎报同款）。6..12 七个专属构造族同理
 * 另起一片（P6-5c）：探针已证 4.6 上七个原生对象都在，但每族自带
 * 属性/回调/探针，是 25 条 ABI 的独立一整片。
 */
#define MOONUI_LEAF_NONE     0
#define MOONUI_LEAF_LABEL    1
#define MOONUI_LEAF_BUTTON   2
#define MOONUI_LEAF_ENTRY    3
#define MOONUI_LEAF_PASSWORD 4
#define MOONUI_LEAF_CHECK    5
#define MOONUI_LEAF_SEP_H    6
#define MOONUI_LEAF_SEP_V    7
#define MOONUI_LEAF_IMAGE    8
#define MOONUI_LEAF_PANEL    9
#define MOONUI_LEAF_CUSTOM  10
#define MOONUI_LEAF_MENUROW 11
#define MOONUI_LEAF_SCROLL  12
#define MOONUI_LEAF_TEXTVIEW 13

static int moonui_gtk_leaf_of_kind(int kind) {
  switch (kind) {
    case 0:  return MOONUI_LEAF_LABEL;
    case 1:  return MOONUI_LEAF_BUTTON;
    case 2:  return MOONUI_LEAF_ENTRY;
    case 3:  return MOONUI_LEAF_CHECK;
    case 4:  return MOONUI_LEAF_PASSWORD;
    case 5:  return MOONUI_LEAF_SEP_H;
    case 13: return MOONUI_LEAF_SEP_V;
    case 14: return MOONUI_LEAF_MENUROW;
    case 15: return MOONUI_LEAF_SCROLL;
    case 16: return MOONUI_LEAF_IMAGE;
    case 17: return MOONUI_LEAF_PANEL;
    case 18: return MOONUI_LEAF_CUSTOM;
    case 10: return MOONUI_LEAF_TEXTVIEW; /* P6-5c 多行文本 */
    default: return MOONUI_LEAF_NONE; /* 19 WebView 如实缺席 */
  }
}

/* 文案落到 GTK 的哪一类 API。这一层不碰 GTK 类型，纯粹是分派号。
 * 14 归 BUTTON：真 GTK4 探针实测 GTK_IS_BUTTON(GtkToggleButton)=1，
 * gtk_button_set_label 在它身上照常生效。 */
#define MOONUI_LEAF_TEXT_NONE     0
#define MOONUI_LEAF_TEXT_LABEL    1
#define MOONUI_LEAF_TEXT_BUTTON   2
#define MOONUI_LEAF_TEXT_CHECK    3
#define MOONUI_LEAF_TEXT_EDITABLE 4
#define MOONUI_LEAF_TEXT_VIEW     5
static int moonui_gtk_leaf_text_channel(int leaf) {
  switch (leaf) {
    case MOONUI_LEAF_LABEL:    return MOONUI_LEAF_TEXT_LABEL;
    case MOONUI_LEAF_BUTTON:
    case MOONUI_LEAF_MENUROW:  return MOONUI_LEAF_TEXT_BUTTON;
    case MOONUI_LEAF_CHECK:    return MOONUI_LEAF_TEXT_CHECK;
    case MOONUI_LEAF_ENTRY:
    case MOONUI_LEAF_PASSWORD: return MOONUI_LEAF_TEXT_EDITABLE;
    case MOONUI_LEAF_TEXTVIEW:  return MOONUI_LEAF_TEXT_VIEW;
    default:                   return MOONUI_LEAF_TEXT_NONE;
  }
}

/* 勾选态落到 GTK 的哪一类 API。GtkCheckButton 与 GtkToggleButton **不是**
 * 同一族（探针实测 GTK_IS_BUTTON(GtkCheckButton)=0），不能共用一个宏；
 * 这一层同样只是分派号。 */
#define MOONUI_LEAF_ACTIVE_NONE   0
#define MOONUI_LEAF_ACTIVE_CHECK  1
#define MOONUI_LEAF_ACTIVE_TOGGLE 2
static int moonui_gtk_leaf_active_channel(int leaf) {
  switch (leaf) {
    case MOONUI_LEAF_CHECK:   return MOONUI_LEAF_ACTIVE_CHECK;
    case MOONUI_LEAF_MENUROW: return MOONUI_LEAF_ACTIVE_TOGGLE;
    default:                  return MOONUI_LEAF_ACTIVE_NONE;
  }
}

/* 判据对拍用：名字是写死的期望值，不与实现共用一张表。 */
static const char *moonui_gtk_leaf_name(int leaf) {
  static const char *const names[] = {
    "NONE", "LABEL", "BUTTON", "ENTRY", "PASSWORD",
    "CHECK", "SEP_H", "SEP_V", "IMAGE", "PANEL", "CUSTOM",
    "MENUROW", "SCROLL", "TEXTVIEW"
  };
  if (leaf < 0 || leaf >= (int)(sizeof(names) / sizeof(names[0]))) return NULL;
  return names[leaf];
}

/* (ptr,len) 到 NUL 结尾副本。Core 的 Bytes 不保证 NUL 结尾，也可能内嵌 NUL；
 * 文本通道里空串/NULL/负长度是"清空"，不是"保留旧值"（与 a11y 那条给 NULL
 * 表示 reset 不同，两条语义分开写，别复用错了）。 */
static char *moonui_gtk_leaf_dup_text(const char *p, int len) {
  char *out;
  if (p == NULL || len <= 0) return (char *)calloc(1, 1);
  out = (char *)calloc((size_t)len + 1, 1);
  if (out == NULL) return NULL;
  memcpy(out, p, (size_t)len);
  return out;
}

/* ---- P6-5c 纯逻辑：日期文本 "YYYY-MM-DD HH:MM:SS" 解析 ----
 * (ptr,len) 不保证 NUL 结尾。返回 1 = 解析成功且各字段在合理范围，
 * 0 = 格式不符 / 字段越界 / 有多余字符。手动扫十进制（不碰 sscanf / strtoull，
 * 同 focus_parse 的取舍），并强制 i==len 杜绝尾部垃圾。时间组件单独校验是因为
 * GTK 的 GtkCalendar 只认日期、会丢掉时间（实现侧靠 date_cache 缓存原文往返），
 * 但解析本身是纯逻辑、可脱离 GTK 真跑（mock 第 14 组逐字钉死）。 */
static int moonui_gtk_parse_datetime(const char *p, int len, int *Y, int *M,
                                      int *D, int *h, int *mi, int *sd) {
  int i = 0;
  if (p == NULL || len < 19 || len > 31) return 0; /* 最短 19 字符 */
#define MOONUI_RD_DT(F) do {     unsigned long long v = 0; int d = 0;     if (i >= len || p[i] < '0' || p[i] > '9') return 0;     while (i < len && p[i] >= '0' && p[i] <= '9') {       v = v * 10ULL + (unsigned long long)(p[i] - '0'); d++; i++;       if (v > 99999ULL) return 0;     }     if (d == 0) return 0;     *(F) = (int)v;   } while (0)
  MOONUI_RD_DT(Y);
  if (i >= len || p[i++] != '-') return 0;
  MOONUI_RD_DT(M);
  if (i >= len || p[i++] != '-') return 0;
  MOONUI_RD_DT(D);
  if (i >= len || p[i++] != ' ') return 0;
  MOONUI_RD_DT(h);
  if (i >= len || p[i++] != ':') return 0;
  MOONUI_RD_DT(mi);
  if (i >= len || p[i++] != ':') return 0;
  MOONUI_RD_DT(sd);
  if (i != len) return 0; /* 不能有多余字符 */
#undef MOONUI_RD_DT
  if (*Y < 1 || *Y > 9999) return 0;
  if (*M < 1 || *M > 12) return 0;
  if (*D < 1 || *D > 31) return 0;
  if (*h < 0 || *h > 23) return 0;
  if (*mi < 0 || *mi > 59) return 0;
  if (*sd < 0 || *sd > 59) return 0;
  return 1;
}

/* ---- P6-5b 纯逻辑之一：焦点链文本 ----
 * ids 是「空格分隔的十进制 owner 指针」，(ptr,len) 不保证 NUL 结尾。
 * 返回条数（0 = 空链，清空），-3 = 文本解析失败（非数字 / 负号 / 溢出 /
 * 超过容量）。按长度扫、不碰 strtoull，免得 locale 与 NUL 结尾的假设混进来。
 *
 * 容量 256 与控件槽表 MOONUI_WIDGET_SLOTS 对齐：焦点链是叶子控件的声明顺序，
 * 长度不可能超过登记控件数。mac / Windows 半按 token 数动态 malloc（无固定上限），
 * Linux 这半用定长数组，原先 64 偏小——lunamusic-native 真窗壳整套 UI 的叶子超
 * 64，focus_parse 溢出返 -3 → set_focus_chain 抛错启动崩（T334）。 */
#define MOONUI_FOCUS_CHAIN_MAX 256
static int moonui_gtk_focus_parse(const char *s, int len, moonui_ptr *out,
                                  int cap) {
  int i = 0, n = 0;
  if (len < 0) return -3;
  if (s == NULL || len == 0) return 0;
  while (i < len) {
    unsigned long long v = 0;
    int digits = 0;
    while (i < len && s[i] == ' ') i++;
    if (i >= len) break;
    while (i < len && s[i] >= '0' && s[i] <= '9') {
      int d = s[i] - '0';
      if (v > ((unsigned long long)(~(moonui_ptr)0) - (unsigned long long)d) /
                  10ULL) return -3;
      v = v * 10ULL + (unsigned long long)d;
      digits++;
      i++;
    }
    if (digits == 0) return -3;
    if (i < len && s[i] != ' ') return -3;
    if (n >= cap) return -3;
    out[n++] = (moonui_ptr)v;
  }
  return n;
}

/* 纯逻辑之二：链里的下一跳。cur = 当前焦点在链里的下标（-1 = 焦点不在链上）。
 * 尾回链头、Shift 反向；没有链返回 -1（交回 GTK 自己的 z 序）。 */
static int moonui_gtk_focus_next_index(int len, int cur, int backward) {
  if (len <= 0) return -1;
  if (cur < 0 || cur >= len) return backward ? len - 1 : 0;
  return backward ? (cur - 1 + len) % len : (cur + 1) % len;
}

/* 纯逻辑之三：自绘面「按下并原地抬起」。slop 与 mac/Win 的判定同一口径
 * （拖出去松手不算、多击不算、没按下过的 released 不算）。pressed 记下
 * 起点，released 返回「要不要派发回调」，两种相位都只碰登记表。 */
#define MOONUI_CUSTOM_CLICK_SLOP 4.0
static int moonui_gtk_custom_click_edge(MoonuiWidgetSlot *s, int n_press,
                                        double x, double y, int release) {
  double dx, dy;
  if (s == NULL) return 0;
  if (!release) {
    if (n_press != 1) {
      s->custom_press_armed = 0;
      return 0;
    }
    s->custom_press_x = x;
    s->custom_press_y = y;
    s->custom_press_armed = 1;
    return 0;
  }
  if (!s->custom_press_armed || n_press != 1) {
    s->custom_press_armed = 0;
    return 0;
  }
  s->custom_press_armed = 0;
  dx = x - s->custom_press_x;
  if (dx < 0) dx = -dx;
  dy = y - s->custom_press_y;
  if (dy < 0) dy = -dy;
  return (dx <= MOONUI_CUSTOM_CLICK_SLOP &&
          dy <= MOONUI_CUSTOM_CLICK_SLOP) ? 1 : 0;
}

/* 焦点落点反查：真 GTK4 探针实测 gtk_window_get_focus 对 GtkEntry 返回内部
 * GtkText，沿父链才找得到 Entry；Button / ToggleButton 则直接返回自己。
 * 与 P6-1 的 moonui_owner_at 是同一课，只是这里从焦点而不是 pick 出发。 */
static moonui_ptr moonui_focus_owner_of(GtkWidget *w) {
  while (w != NULL) {
    if (moonui_widget_kind_of(w) >= 0) return (moonui_ptr)(uintptr_t)w;
    w = gtk_widget_get_parent(w);
  }
  return 0;
}

/* Tab 按链推进（定义在这里是因为要用上面那些纯逻辑 + 两张登记表）。
 * 返回 1 = 我们接管了这颗 Tab，key-pressed 因此返回 TRUE 吞掉 GTK 默认遍历；
 * 0 = 没有链或链里没有活控件，交回 GTK 自己的 z 序。
 * 非 static 只为让 canvas-pixel 真跑判据能 extern 到它（prelude 不参与
 * 生成器的 ABI 名字扫描，这不是一条 adapter.h ABI）。 */
int moonui_gtk_focus_tab_step(GtkWidget *win, int backward) {
  MoonuiWinSlot *ws = moonui_win_slot_of(win);
  GtkWidget *target;
  moonui_ptr owner;
  int cur = -1, i, next;
  if (ws == NULL || ws->focus_chain_len <= 0) return 0;
  owner = moonui_focus_owner_of(gtk_window_get_focus(GTK_WINDOW(win)));
  for (i = 0; i < ws->focus_chain_len; ++i) {
    if (ws->focus_chain[i] == owner) {
      cur = i;
      break;
    }
  }
  next = moonui_gtk_focus_next_index(ws->focus_chain_len, cur, backward);
  if (next < 0) return 0;
  target = (GtkWidget *)(uintptr_t)ws->focus_chain[next];
  if (moonui_wslot_of(target) == NULL)
    return 0; /* 链里是已销毁/不认识的 owner：不把野指针喂给 GTK */
  gtk_widget_grab_focus(target);
  return 1;
}

/* 真跑判据要拿到自绘面上那只手势控制器（canvas-pixel selftest 与生成物是
 * 两个翻译单元，static 拿不到）。同样不是 adapter.h 的 ABI。 */
void *moonui_gtk_probe_gesture_of(GtkWidget *w) {
  MoonuiWidgetSlot *s = moonui_wslot_of(w);
  return s == NULL ? NULL : s->custom_gesture;
}

/* 把一张解码好的纹理装进图像控件（T235 P6-9）。整源替换：set_paintable 换掉
 * 前一张，控件自己持一份引用，所以这里放掉我们这份。
 *
 * 为什么是 GtkPicture 而不是 GtkImage：kind 16 的对照物是 mac 的 NSImageView +
 * NSImageScaleProportionallyUpOrDown（等比、上下都缩、不裁切）。GtkImage 是图标
 * 控件——按图像固有尺寸出画，不随分配缩放，连 can-shrink 这个属性都没有（真
 * 4.24 头 gtkimage.h 里查不到）。GtkPicture 才是"按可用空间等比装下"的内容图
 * 控件：默认 content-fit = CONTAIN、can-shrink = TRUE，正好对上 mac 那份语义。
 * can-shrink 仍显式写一遍——"默认值"在这条通道上是行为契约的一部分，不该由库的
 * 默认值替我们保证（与 widget_new 里 set_can_target(TRUE) 同一理由）。
 *
 * 边界（要人眼核，别当已对齐）：插值滤镜与放大时的观感在两边（Gsk 的
 * GL/Vulkan 渲染器 vs CoreAnimation）不完全一致；裁切策略两边都是"不裁"，但
 * CONTAIN 在极端长宽比下留白的位置由 GTK 决定。 */
static int moonui_gtk_image_take(GtkWidget *w, GdkTexture *tex) {
  gtk_picture_set_paintable(GTK_PICTURE(w), GDK_PAINTABLE(tex));
  gtk_picture_set_can_shrink(GTK_PICTURE(w), TRUE);
  g_object_unref(tex);
  return 0;
}

/* ---- MPRIS 媒体键 / 正在播放的纯逻辑（T306）----
 * 不碰 GDBus / GTK，假头构建也能真跑（mock-gtk-selftest 第 25 组）。真实现
 * （占名 / 注册对象 / 发信号）在 mpris_gtk.inc，只在那边消费这几个帮手。
 * 命令码表与 mac 半 MPRemoteCommandCenter 共用一张（adapter.h 媒体键段）。 */

/* MPRIS 方法名 → 命令码：0 播放暂停 / 1 下一首 / 2 上一首；表外回 -1（不猜）。 */
static int moonui_mpris_method_code(const char *method) {
  if (method == NULL) return -1;
  if (strcmp(method, "PlayPause") == 0) return 0;
  if (strcmp(method, "Next") == 0) return 1;
  if (strcmp(method, "Previous") == 0) return 2;
  return -1;
}

/* ABI 的毫秒 → MPRIS 的微秒（mpris:length / Position 都以 µs 计）。 */
static int64_t moonui_mpris_us(int64_t ms) {
  return ms > 0 ? ms * 1000 : 0;
}

/* PlaybackStatus 三态：推过曲目（has_track）才谈 Playing/Paused，没推过一律
 * Stopped——桌面据此决定要不要显示媒体控件。 */
static const char *moonui_mpris_status(int playing, int has_track) {
  if (!has_track) return "Stopped";
  return playing ? "Playing" : "Paused";
}

/* 总线名 org.mpris.MediaPlayer2.<suffix>：suffix 只留 [A-Za-z0-9_]，其余折成
 * '_'（MPRIS 唯一名段不允许点 / 空格）；prgname 空或 NULL 回落 "moonui"。
 * 写进 buf（NUL 收尾），返回 suffix 的字符数。 */
static int moonui_mpris_bus_name(const char *prgname, char *buf, size_t n) {
  static const char prefix[] = "org.mpris.MediaPlayer2.";
  size_t plen = sizeof(prefix) - 1u;
  size_t i;
  const char *p = prgname;
  if (n == 0) return 0;
  if (plen >= n) { buf[0] = '\0'; return 0; }
  memcpy(buf, prefix, plen);
  i = plen;
  if (p != NULL) {
    for (; *p != '\0' && i + 1 < n; ++p) {
      char c = *p;
      int ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
               (c >= '0' && c <= '9') || c == '_';
      buf[i++] = ok ? c : '_';
    }
  }
  if (i == plen) {
    const char *fb = "moonui";
    size_t j = 0;
    for (; fb[j] != '\0' && i + 1 < n; ++j) buf[i++] = fb[j];
  }
  buf[i] = '\0';
  return (int)(i - plen);
}

/* trackid 必须是合法对象路径：/org/mpris/MediaPlayer2/Track/<n>，n 从 1 起，
 * 每推一首新曲递增（桌面据此区分曲目）。 */
static int moonui_mpris_trackid(char *buf, size_t n, int64_t counter) {
  return snprintf(buf, n, "/org/mpris/MediaPlayer2/Track/%lld", (long long)counter);
}

/* ---- 全局热键的纯逻辑（T308 / T495）----
 * 不碰 GDBus / GTK，假头构建也能真跑（mock-gtk-selftest 第 26 组）。真实现
 * （GlobalShortcuts portal 客户端）在 hotkeys_gtk.inc，只在那边消费这几个帮手。
 * 命令码 / 注册号表与 mac 半 Carbon RegisterEventHotKey 共用一张（adapter.h 热键段）；
 * 自定义键的 chord → preferred-trigger 映射（T495）也在这里，两套格式由调用方选。 */

/* 注册号 → 命令码（与 mac 半 hotkey_handler 的 switch 逐字对齐）：
 * 0(Space)→0 播放暂停、1(Left)→2 上一首、2(Right)→1 下一首；表外按 mac default 落 0。 */
static int moonui_hotkey_id_to_code(int id) {
  if (id == 1) return 2;
  if (id == 2) return 1;
  return 0;
}

/* portal Activated 给的 shortcut_id（"moonui-<idx>"）→ 注册号 0/1/2；不认得回 -1。
 * idx 与 BindShortcuts 里三条快捷键的顺序一致（0 Space / 1 Left / 2 Right）。 */
static int moonui_hotkey_idx_of_shortcut(const char *id) {
  if (id == NULL) return -1;
  if (strncmp(id, "moonui-", 7) != 0) return -1;
  if (id[7] == '0' && id[8] == '\0') return 0;
  if (id[7] == '1' && id[8] == '\0') return 1;
  if (id[7] == '2' && id[8] == '\0') return 2;
  return -1;
}

/* 第 idx 条快捷键的 preferred-trigger（portal 语法：<Ctrl><Alt> + 键名），与 mac
 * 半 ⌘⌥Space/←/→ 对位（Ctrl≈⌘、Alt≈⌥）。表外回空串。 */
static const char *moonui_hotkey_trigger(int idx) {
  if (idx == 0) return "<Ctrl><Alt>space";
  if (idx == 1) return "<Ctrl><Alt>Left";
  if (idx == 2) return "<Ctrl><Alt>Right";
  return "";
}

/* 第 idx 条快捷键的人类可读描述（portal 授权对话框里显示）。表外回空串。 */
static const char *moonui_hotkey_desc(int idx) {
  if (idx == 0) return "Play/Pause";
  if (idx == 1) return "Previous track";
  if (idx == 2) return "Next track";
  return "";
}

/* 自定义全局热键的 chord 解析（T495）——纯逻辑，假头构建也真跑。
 *
 * adapter.h 的 chord 契约：小写、'+' 连接，修饰键 cmd/ctrl/alt/shift，至少
 * 一枚非 shift；键名 a..z / 0..9 / space / enter / tab / escape / backspace /
 * left / right / up / down / f1..f12 / 标点。输出 portal BindShortcuts 的
 * preferred_trigger：
 *   fmt 0 = XDG shortcuts spec：LOGO+CTRL+ALT+SHIFT+<xkb keysym>
 *   fmt 1 = GTK accelerator：<Super><Ctrl><Alt><Shift><GDK keyval>
 * 两种格式的键名同源（xkb keysym / GDK keyval），只有修饰键写法不同。
 * 空串回 0 且 out 为空；解析失败回 -1。 */
static int moonui_hotkey_append(char *out, int *o, int out_len, const char *s) {
  int n = (int)strlen(s);
  if (*o + n >= out_len) return -1;
  memcpy(out + *o, s, (size_t)n);
  *o += n;
  return 0;
}

static int moonui_hotkey_parse_chord(const char *chord, int len, int fmt,
                                     char *out, int out_len) {
  char buf[128];
  char key[32];
  char kname[32];
  int i, start, tl, j, o;
  int cmd = 0, ctrl = 0, alt = 0, shift = 0, seen_key = 0;
  if (out == NULL || out_len <= 0) return -1;
  out[0] = '\0';
  if (len == 0) return 0;
  if (chord == NULL || len < 0 || len >= (int)sizeof(buf)) return -1;
  memcpy(buf, chord, (size_t)len);
  buf[len] = '\0';
  key[0] = '\0';
  i = 0;
  while (i < len) {
    start = i;
    while (i < len && buf[i] != '+') i += 1;
    tl = i - start;
    if (tl == 0) return -1;
    for (j = start; j < i; j += 1) {
      char c = buf[j];
      if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
      buf[j] = c;
    }
    if (tl == 3 && memcmp(buf + start, "cmd", 3) == 0) {
      cmd = 1;
    } else if ((tl == 4 && memcmp(buf + start, "ctrl", 4) == 0) ||
               (tl == 7 && memcmp(buf + start, "control", 7) == 0)) {
      ctrl = 1;
    } else if ((tl == 3 && memcmp(buf + start, "alt", 3) == 0) ||
               (tl == 6 && memcmp(buf + start, "option", 6) == 0)) {
      alt = 1;
    } else if (tl == 5 && memcmp(buf + start, "shift", 5) == 0) {
      shift = 1;
    } else {
      if (seen_key || tl >= (int)sizeof(key)) return -1;
      memcpy(key, buf + start, (size_t)tl);
      key[tl] = '\0';
      seen_key = 1;
    }
    if (i < len) i += 1; /* 跳过 '+' */
  }
  if (!seen_key) return -1;
  if (!(cmd || ctrl || alt)) return -1;
  if (strlen(key) == 1) {
    char c = key[0];
    if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
      kname[0] = c;
      kname[1] = '\0';
    } else if (c == ',') {
      strcpy(kname, "comma");
    } else if (c == '.') {
      strcpy(kname, "period");
    } else if (c == '/') {
      strcpy(kname, "slash");
    } else if (c == ';') {
      strcpy(kname, "semicolon");
    } else if (c == '\'') {
      strcpy(kname, "apostrophe");
    } else if (c == '[') {
      strcpy(kname, "bracketleft");
    } else if (c == ']') {
      strcpy(kname, "bracketright");
    } else if (c == '-') {
      strcpy(kname, "minus");
    } else if (c == '=') {
      strcpy(kname, "equal");
    } else if ((int)c == 96) {
      strcpy(kname, "grave");
    } else if ((int)c == 92) {
      strcpy(kname, "backslash");
    } else {
      return -1;
    }
  } else if (strcmp(key, "space") == 0) {
    strcpy(kname, "space");
  } else if (strcmp(key, "enter") == 0 || strcmp(key, "return") == 0) {
    strcpy(kname, "Return");
  } else if (strcmp(key, "tab") == 0) {
    strcpy(kname, "Tab");
  } else if (strcmp(key, "escape") == 0 || strcmp(key, "esc") == 0) {
    strcpy(kname, "Escape");
  } else if (strcmp(key, "backspace") == 0) {
    strcpy(kname, "BackSpace");
  } else if (strcmp(key, "left") == 0) {
    strcpy(kname, "Left");
  } else if (strcmp(key, "right") == 0) {
    strcpy(kname, "Right");
  } else if (strcmp(key, "up") == 0) {
    strcpy(kname, "Up");
  } else if (strcmp(key, "down") == 0) {
    strcpy(kname, "Down");
  } else if (key[0] == 'f' && key[1] >= '1' && key[1] <= '9' &&
             key[2] == '\0') {
    kname[0] = 'F';
    kname[1] = key[1];
    kname[2] = '\0';
  } else if (key[0] == 'f' && key[1] == '1' && key[2] >= '0' && key[2] <= '2' &&
             key[3] == '\0') {
    kname[0] = 'F';
    kname[1] = '1';
    kname[2] = key[2];
    kname[3] = '\0';
  } else {
    return -1;
  }
  o = 0;
  if (fmt == 0) {
    if (cmd && moonui_hotkey_append(out, &o, out_len, "LOGO+") != 0) return -1;
    if (ctrl && moonui_hotkey_append(out, &o, out_len, "CTRL+") != 0) return -1;
    if (alt && moonui_hotkey_append(out, &o, out_len, "ALT+") != 0) return -1;
    if (shift && moonui_hotkey_append(out, &o, out_len, "SHIFT+") != 0) return -1;
  } else {
    if (cmd && moonui_hotkey_append(out, &o, out_len, "<Super>") != 0) return -1;
    if (ctrl && moonui_hotkey_append(out, &o, out_len, "<Ctrl>") != 0) return -1;
    if (alt && moonui_hotkey_append(out, &o, out_len, "<Alt>") != 0) return -1;
    if (shift && moonui_hotkey_append(out, &o, out_len, "<Shift>") != 0) return -1;
  }
  if (moonui_hotkey_append(out, &o, out_len, kname) != 0) return -1;
  out[o] = '\0';
  return 0;
}

/* ===================== 以下为 P3 真实函数体（由 REAL 字典注入） ===================== */


/* 手写实现（同一翻译单元）。假头构建跳过：mock-gtk.h 里没有 cairo/
 * pango/gdk-pixbuf，这几片的真实实现在那个构建里由文件末尾的同签名桩顶上。 */
#ifndef MOONUI_MOCK_GTK
#include "widgets_gtk.inc"
#include "leaves_gtk.inc"
#include "canvas_gtk.inc"
#include "clipboard_gtk.inc"
#include "dialogs_gtk.inc"
#include "menus_gtk.inc"
#include "theme_gtk.inc"
#include "a11y_gtk.inc"
#include "focus_gtk.inc"
#include "scroll_gtk.inc"
#include "widgets2_gtk.inc"
#include "windows_gtk.inc"
#include "tray_gtk.inc"
#include "notify_gtk.inc"
#include "mpris_gtk.inc"
#include "hotkeys_gtk.inc"
#include "probes_gtk.inc"
#include "icons_gtk.inc"
#include "hud_gtk.inc"
#include "popup_gtk.inc"
#include "screen_gtk.inc"
#include "video_gtk.inc"
#endif
MoonuiRenderBackend moonui_render_backend_parse(const char *s) {
  if (s == NULL) {
    return MOONUI_RENDER_AUTO;
  }
  if (strncmp(s, "metal", 5) == 0) {
    return MOONUI_RENDER_METAL;
  }
  if (strncmp(s, "cg", 2) == 0) {
    return MOONUI_RENDER_COREGRAPHICS;
  }
  if (strncmp(s, "coregraphics", 12) == 0) {
    return MOONUI_RENDER_COREGRAPHICS;
  }
  return MOONUI_RENDER_AUTO; /* auto / 未知 → Auto */
}

MoonuiRenderBackend moonui_render_backend_resolve(void) {
  /* Linux 只有 cairo/pixman 一种光栅后端，没有 CoreGraphics / Metal 的选择，
   * 所以生效后端恒为 Auto（Core 侧 render_backend_of_code(0) → Auto）。
   * env `MOONUI_RENDER_BACKEND` 与偏好文件在 Linux 上不改变绘制路径——写了
   * `metal` 也不会生效；偏好文件仍可读写，只是不影响 resolve。结果与输入
   * 无关，不做进程内缓存。 */
  return MOONUI_RENDER_AUTO;
}

MoonuiRenderBackend moonui_render_backend_resolve_at(const char *pref_path) {
  /* 测试钩子与 resolve 同口径：Linux 上没有「按偏好文件切换后端」这回事，
   * 恒 Auto。要看偏好文件里存的名字，用 pref_code_at（原始码，不是生效后端）。 */
  (void)pref_path;
  return MOONUI_RENDER_AUTO;
}

int moonui_render_backend_write_pref(const char *name) {
  char path[1024];
  char dir[1024];
  const char *home = getenv("HOME");
  if (home == NULL || home[0] == '\0') {
    return -1;
  }
  if (snprintf(dir, sizeof(dir), "%s/.moonui", home) <= 0) {
    return -1;
  }
  mkdir(dir, 0755); /* 已存在（EEXIST）也无妨 */
  if (!moonui_render_pref_default_path(path, sizeof(path))) {
    return -1;
  }
  return moonui_render_pref_write_line(path, name);
}

int moonui_render_backend_write_pref_at(const char *path, const char *name) {
  return moonui_render_pref_write_line(path, name);
}

int moonui_render_backend_pref_code_at(const char *pref_path) {
  char pref[32];
  if (!moonui_render_pref_read_line(pref_path, pref, sizeof(pref))) {
    return -1;
  }
  return (int)moonui_render_backend_parse(pref);
}

int moonui_native_init(void) {
  if (moonui_inited) return 0;
  moonui_last_error_buf[0] = '\0';
  moonui_quit_flag = FALSE;
  /* gtk_init_check 而不是 gtk_init：后者打不开显示器直接 abort，CI 上那种
   * 失败只会留下一句 "cannot open display" 就没了；前者让我们把原因带回
   * MoonBit（moonui_native_last_error），失败也是一条可读的账。 */
  if (!gtk_init_check()) {
    strncpy(moonui_last_error_buf, "GTK4 初始化失败：打不开显示器（DISPLAY/WAYLAND_DISPLAY 没设？）",
            sizeof(moonui_last_error_buf) - 1);
    return -1;
  }
  moonui_inited = TRUE;
  return 0;
}

moonbit_bytes_t moonui_native_last_error(void) {
  return moonui_bytes_of(moonui_last_error_buf);
}

void moonui_native_terminate(void) {
  int i;
  /* 收尾：把还挂着的窗口拆掉、所有闭包松掉、状态归零。前提是 Core 已经把
   * 控件和窗口销毁干净（adapter.h 的 terminate 契约），这里对残留窗口做的是
   * 兜底——不拆的话下一次 init 的窗口表会带着上一轮的指针。 */
  for (i = 0; i < MOONUI_WIN_SLOTS; ++i) {
    MoonuiWinSlot *s = &moonui_wins[i];
    if (s->win != NULL) {
      gtk_window_destroy(GTK_WINDOW(s->win));
    }
    if (s->closing_cl) moonbit_decref(s->closing_cl);
    if (s->resized_cl) moonbit_decref(s->resized_cl);
    if (s->moved_cl) moonbit_decref(s->moved_cl);
    memset(s, 0, sizeof(MoonuiWinSlot));
  }
  if (moonui_key_closure) { moonbit_decref(moonui_key_closure); moonui_key_closure = 0; }
  if (moonui_mouse_closure) { moonbit_decref(moonui_mouse_closure); moonui_mouse_closure = 0; }
  if (moonui_gesture_closure) { moonbit_decref(moonui_gesture_closure); moonui_gesture_closure = 0; }
  if (moonui_drop_closure) { moonbit_decref(moonui_drop_closure); moonui_drop_closure = 0; }
  moonui_ime_drop_listener();
  moonui_ime_reset_state();
  moonui_key_fn = 0;
  moonui_mouse_fn = 0;
  moonui_gesture_fn = 0;
  moonui_drop_fn = 0;
  /* 拖入快照是 malloc 的整块，terminate 不释放就跨 init/terminate 逐轮泄漏。 */
  moonui_drop_snapshot_clear();
  moonui_key_target_ptr = 0;
  moonui_mouse_target_ptr = 0;
  moonui_mouse_owner_ptr = 0;
  moonui_gesture_target_ptr = 0;
  moonui_key_name_buf[0] = '\0';
  moonui_quit_flag = FALSE;
  /* T345：投影位图缓存两张是进程一份，跟 initialize/terminate 同生命周期。
   * mock 构建下投影缓存（canvas_gtk.inc 的真实现区）整段被排除，无需收口。
   * 用 #if !defined 的写法：p66-static 判据靠「最后一个 #ifndef
   * MOONUI_MOCK_GTK」取非 mock 段切片，这段守卫不能再用同款字面量劫持它。 */
#if !defined(MOONUI_MOCK_GTK)
  moonui_canvas_shadow_cache_clear();
#endif
  moonui_inited = FALSE;
  /* prgname 是进程级的、不设回 NULL（g_set_prgname 不接受 NULL），但"装没装过"
   * 这本账跟 inited 一起复位，跨 init/terminate 不残留。 */
  moonui_app_icon_installed = FALSE;
  /* MPRIS（T306）：撤总线名 / 注销对象 / 松媒体键闭包，不留幽灵条目（mac 半
   * terminate 清 MPNowPlayingInfoCenter 同一课）。没装过媒体键时钩子是 NULL。 */
  if (moonui_gtk_mpris_clear_hook != NULL) moonui_gtk_mpris_clear_hook();
  /* 全局热键（T308）：退订阅 / 关 portal 会话 / 松热键闭包。没装过热键时钩子 NULL。 */
  if (moonui_gtk_hotkeys_clear_hook != NULL) moonui_gtk_hotkeys_clear_hook();
}

moonui_ptr moonui_native_window_new(const char *title, int title_len, int width, int height) {
  GtkWidget *win;
  MoonuiWinSlot *slot;
  char *t;
  int scale = moonui_scale_of(NULL);
  int wpt = (int)llround((double)width / scale);
  int hpt = (int)llround((double)height / scale);
  t = moonui_dup(title, title_len);
  win = gtk_window_new();
  gtk_window_set_title(GTK_WINDOW(win), t ? t : "");
  gtk_window_set_default_size(GTK_WINDOW(win), wpt, hpt);
  if (t) free(t);
  slot = moonui_win_slot_alloc(win);
  if (slot == NULL) {
    gtk_window_destroy(GTK_WINDOW(win));
    return 0;
  }
  g_signal_connect(win, "close-request", G_CALLBACK(moonui_on_close_request), NULL);
  /* GTK 自己把窗口销毁时（不是走 Core 的 window_destroy）也要把登记表清干净，
   * 否则槽位里留着一个已释放的指针（`T110` 那条老课）。 */
  g_signal_connect(win, "destroy", G_CALLBACK(moonui_gtk_on_window_destroy), NULL);
  /* 菜单栏是应用级的：装过菜单之后新建的窗口也要补上（T235 P6-4）。没装过菜单
   * 时这个钩子是 NULL，这一句是空操作。 */
  if (moonui_gtk_menu_attach_hook != NULL) moonui_gtk_menu_attach_hook(win);
  /* 文件拖入的落点（T235 P6-10）：建窗即挂，与 mac 半 registerForDraggedTypes、
   * Windows 半 DragAcceptFiles 同一时机——闭包可以晚装（on_file_drop 是进程级
   * 单槽），装了之后拖进来的第一颗事件就能报。 */
  moonui_gtk_filedrop_attach(win);
  {
    GtkEventController *kc = gtk_event_controller_key_new();
    gtk_widget_add_controller(win, kc);
    g_signal_connect(kc, "key-pressed", G_CALLBACK(moonui_key_pressed), NULL);
    g_signal_connect(kc, "key-released", G_CALLBACK(moonui_key_released), NULL);
  }
  {
    GtkEventController *mc = gtk_event_controller_motion_new();
    gtk_widget_add_controller(win, mc);
    g_signal_connect(mc, "motion", G_CALLBACK(moonui_motion), NULL);
    g_signal_connect(mc, "leave", G_CALLBACK(moonui_motion_leave), NULL);
  }
  {
    GtkGesture *gc = gtk_gesture_click_new();
    gtk_widget_add_controller(win, GTK_EVENT_CONTROLLER(gc));
    g_signal_connect(gc, "pressed", G_CALLBACK(moonui_click_pressed), NULL);
    g_signal_connect(gc, "released", G_CALLBACK(moonui_click_released), NULL);
  }
  {
    GtkEventController *sc = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
    gtk_widget_add_controller(win, sc);
    g_signal_connect(sc, "scroll", G_CALLBACK(moonui_scroll), NULL);
  }
  {
    GtkGesture *zc = gtk_gesture_zoom_new();
    gtk_widget_add_controller(win, GTK_EVENT_CONTROLLER(zc));
    g_signal_connect(zc, "begin", G_CALLBACK(moonui_gesture_zoom_begin), slot);
    g_signal_connect(zc, "scale-changed", G_CALLBACK(moonui_gesture_zoom_scale), slot);
    g_signal_connect(zc, "end", G_CALLBACK(moonui_gesture_zoom_end), slot);
  }
  {
    GtkGesture *rc = gtk_gesture_rotate_new();
    gtk_widget_add_controller(win, GTK_EVENT_CONTROLLER(rc));
    g_signal_connect(rc, "begin", G_CALLBACK(moonui_gesture_rotate_begin), slot);
    g_signal_connect(rc, "angle-changed", G_CALLBACK(moonui_gesture_rotate_angle), slot);
    g_signal_connect(rc, "end", G_CALLBACK(moonui_gesture_rotate_end), slot);
  }
  {
    GtkGesture *sw = gtk_gesture_swipe_new();
    gtk_widget_add_controller(win, GTK_EVENT_CONTROLLER(sw));
    g_signal_connect(sw, "swipe", G_CALLBACK(moonui_gesture_swipe), slot);
  }
  (void)slot;
  return (moonui_ptr)(uintptr_t)win;
}

void moonui_native_window_show(moonui_ptr w) {
  gtk_window_present(GTK_WINDOW((GtkWidget *)(uintptr_t)w));
}

void moonui_native_window_present(moonui_ptr w) {
  /* T324：GTK4 是合成层整帧呈现，没有 Win32 那笔"每只控件一条 WM_PAINT、
   * 泵一条睡 8ms"的账。符号只为同一份 ABI，Core 那条 present 在这里是空操作。 */
  (void)w;
}

void moonui_native_window_hide(moonui_ptr w) {
  /* gtk_widget_hide 自 4.10 弃用（真头下 -Wall 报 deprecated），
   * set_visible(FALSE) 语义相同。 */
  gtk_widget_set_visible((GtkWidget *)(uintptr_t)w, FALSE);
}

void moonui_native_window_destroy(moonui_ptr w) {
  GtkWidget *win = (GtkWidget *)(uintptr_t)w;
  MoonuiWinSlot *slot = moonui_win_slot_of(win);
  if (slot) {
    /* 菜单栏那份引用是我们自持的（换菜单时要活过 gtk_box_remove），窗口没了
     * 就放掉；控件树本身由 gtk_window_destroy 拆。 */
    moonui_gtk_window_release_menu(win);
    if (slot->closing_cl) moonbit_decref(slot->closing_cl);
    if (slot->resized_cl) moonbit_decref(slot->resized_cl);
    if (slot->moved_cl)   moonbit_decref(slot->moved_cl);
    memset(slot, 0, sizeof(MoonuiWinSlot));
  }
  /* 拖入快照若指着这只窗口，窗口没了就一并清：否则 file_drop_target 会继续
   * 把已销毁的句柄交出去（下一次拖入之前没人会覆盖它）。 */
  if (w != 0 && moonui_drop_target_ptr == w) moonui_drop_snapshot_clear();
  if (win) gtk_window_destroy(GTK_WINDOW(win));
}

void moonui_native_window_set_title(moonui_ptr w, const char *title, int title_len) {
  char *t = moonui_dup(title, title_len);
  gtk_window_set_title(GTK_WINDOW((GtkWidget *)(uintptr_t)w), t ? t : "");
  if (t) free(t);
}

void moonui_native_window_set_content_size(moonui_ptr w, int width, int height) {
  GtkWidget *win = (GtkWidget *)(uintptr_t)w;
  MoonuiWinSlot *slot = moonui_win_slot_of(win);
  int scale = moonui_scale_of(win);
  int wpt = (int)llround((double)width / scale);
  int hpt = (int)llround((double)height / scale);
  /* **GTK4 删掉了 gtk_window_resize**（GTK3 才有；真头下报 undeclared）。
   * 拆成两条：default_size 管"还没上屏时的请求值"，size_request 管"已上屏后
   * 真把窗口撑到这么大"。两个都设是因为 Core 两个阶段都会调过来（先摆尺寸再
   * show、以及 show 之后改），只设任一条都会有一边不生效。 */
  /* 装了菜单栏的窗口，Core 要的是**客户区**这个尺寸，而窗口尺寸还得加上菜单栏
   * 那一行——与 Win32 半"SetMenu 之后客户区矮一行"同一个问题，只是这边补在
   * 请求值上（GTK 没有事后改外框的入口，只能一开始就把这一行算进去）。 */
  hpt += moonui_gtk_menubar_height(win);
  gtk_window_set_default_size(GTK_WINDOW(win), wpt, hpt);
  gtk_widget_set_size_request(win, wpt, hpt);
  /* 这是 Core 自己发起的改尺寸：下一圈轮询看到的那一次变化按基准吞掉，不回声
   * 成一条 Resize（adapter.h 的 on_resized 契约）。 */
  if (slot != NULL) slot->suppress_resize = 1;
}

int64_t moonui_native_window_content_size(moonui_ptr w) {
  GtkWidget *win = (GtkWidget *)(uintptr_t)w;
  MoonuiWinSlot *slot = moonui_win_slot_of(win);
  int scale = moonui_scale_of(win);
  int width = 0, height = 0;
  /* 上了屏就用真实客户区尺寸（与核心布局看到的一致），没上屏退回 default-size
   * ——后者是请求值，可能还没被窗口管理器兑现。
   *
   * 客户区是**overlay（内容容器）下面那块**，不是整窗：GTK4 的 window widget
   * 把 CSD 标题栏也算在里头（T296 量过：360x240 的窗口，child 只有 360x201，
   * 标题栏 39px），回报整窗高度会让 Core 以为下面还有空间——Todo 的 Scroll
   * 视口被量成比实际可见区高 39px，滚到底也差一截（T297）。装了菜单栏时
   * 客户区同样在 overlay 里（menubar 之上还有标题栏），所以无论有没有菜单栏
   * 都用 overlay 尺寸。overlay 还没排版（上屏前）就按请求值减掉装饰行，
   * 两边因此是同一个口径。 */
  if (win != NULL) {
    if (slot != NULL && slot->overlay != NULL) {
      width = gtk_widget_get_width(slot->overlay);
      height = gtk_widget_get_height(slot->overlay);
      if (width > 0 && height > 0) {
        return moonui_pack2((int)llround(width * scale),
                            (int)llround(height * scale));
      }
    }
    width = gtk_widget_get_width(win);
    height = gtk_widget_get_height(win);
  }
  if (width <= 0 || height <= 0) {
    gtk_window_get_default_size(GTK_WINDOW(win), &width, &height);
    if (slot != NULL && slot->menubar != NULL) {
      height -= moonui_gtk_menubar_height(win);
      if (height < 0) height = 0;
    }
  }
  return moonui_pack2((int)llround(width * scale), (int)llround(height * scale));
}


/* ---- 本平台未实现（T235 P5）：码按 adapter.h 口径 ----
 * 这些不是中性桩。中性桩 return 0，而 0 在 ABI 上多数是「成功」——
 * 对「这侧根本没接」的功能，返 0 就是谎报（audio_load 返 0 会被壳
 * 当成「歌装上了」，播放器画得出来却永远不出声）。码表与 Windows 半
 * 的音频段逐条一致；壳把 -3 映射成 AudioError::Unsupported。
 * 音频不在框架承诺范围（T237 裁决③），故这里不写 GStreamer/ALSA。 */
int moonui_native_snapshot_all(const char *dir, int dir_len) {
  return -3;
}

moonbit_bytes_t moonui_native_png_rgba_crop(const char *bytes, int len, int x,
                                            int y, int w, int h) {
  return moonbit_make_bytes(0, 0);
}

int moonui_native_window_dpi(moonui_ptr w) {
  return 96 * moonui_scale_of((GtkWidget *)(uintptr_t)w);
}

int moonui_native_system_dpi(void) {
  return 96 * moonui_scale_of(NULL);
}

int moonui_native_display_refresh_hz(void) { return 0; }
int moonui_native_host_platform(void) {
  /* 0 = 共享层降级 Unknown。Linux 既不是 mac 的红绿灯也不是 Windows 的
   * 自绘钮，本平台**没有**第三个宿主码可回（adapter.h 只定义 1=macOS、
   * 2=Windows）。Core 今天只用这条裁决标准组合是 ⌘ 还是 Ctrl，Unknown 与
   * Windows 同路径（Ctrl），正是 Linux 要的。将来若真长出按宿主分叉的消费
   * 方，再连同 adapter.h 的码表一起加 3，别在这里先编一个数。 */
  return 0;
}

int moonui_native_window_on_closing(moonui_ptr w, moonui_closure_fn fn, void *closure) {
  MoonuiWinSlot *s = moonui_win_slot_of((GtkWidget *)(uintptr_t)w);
  if (!s) return -1;
  moonui_closure_replace(&s->closing_fn, &s->closing_cl, fn, closure);
  return 0;
}

int moonui_native_window_on_resized(moonui_ptr w, moonui_closure_fn fn, void *closure) {
  MoonuiWinSlot *s = moonui_win_slot_of((GtkWidget *)(uintptr_t)w);
  if (!s) return -1;
  moonui_closure_replace(&s->resized_fn, &s->resized_cl, fn, closure);
  return 0;
}

int moonui_native_window_on_moved(moonui_ptr w, moonui_closure_fn fn, void *closure) {
  MoonuiWinSlot *s = moonui_win_slot_of((GtkWidget *)(uintptr_t)w);
  if (!s) return -1;
  /* GTK4 / Wayland 下客户端读不到自己窗口的位置，这条回调**装得上但永不触发**
   * （见本函数上方的说明）。装而不报不是撒谎：Core 摆位只靠自己的账本，位置
   * 读数（moonui_native_window_position）同样是 stub。 */
  moonui_closure_replace(&s->moved_fn, &s->moved_cl, fn, closure);
  return 0;
}

int moonui_native_widget_set_icon(moonui_ptr c, const char *name, int name_len) {
  /* adapter.h 299-301：平台给不出就保持文本外观，返回 0。GTK 主题图标名
   * （Adwaita 的 "media-playback-start-symbolic"）与 mac 的 SF Symbols 不是
   * 一套命名，做名字映射只会把对不上的图标装错，故如实保持文本外观。 */
  (void)c;
  (void)name;
  (void)name_len;
  return 0;
}

/* T298：Linux 的应用图标由三件拼成，缺一颗 dock 上就不出（2026-11-16 真机
 * 逐条量定）：
 *
 * ① Wayland 的 app-id。来自 `g_get_prgname()`；没人调过 `g_set_prgname` 时 GDK
 *    发硬编码默认 `"GTK Application"`（`WAYLAND_DEBUG=1` 实测
 *    `xdg_toplevel.set_app_id("GTK Application")`）。注意 GTK4 **从不读**
 *    `GTK_APPLICATION_ID` 环境变量——用 `LD_PRELOAD` 拦 `getenv` 量整条启动路径，
 *    4900 次查询里它出现 0 次（`WAYLAND_DISPLAY` 6 次、`GDK_BACKEND` 1 次都读到，
 *    探针有效）；`g_get_prgname()` 的默认值是 **NULL** 不是 argv[0]。
 * ② 桌面项。mutter 拿 app-id 去 `.desktop` 的**文件名**里匹配；匹配不上，
 *    `Icon=` 写得再对也没用（第一版手工验证就栽在这：app-id 是 "GTK Application"，
 *    却写了 `com.moonui.TodoNative.desktop`，两边永远对不上）。
 * ③ 图标主题。`Icon=` 的名字按 hicolor 索引去 `scalable/apps/` 找 PNG。
 *
 * ① 是应用自己的身份、没有文件 IO，无条件做；②③ 要往家目录写文件，只在
 * `MOONUI_LINUX_ICON` 设着的时候做（opt-in，见 adapter.h 那条声明）。 */

/* stem 的文件名段当 app-id：`assets/logo/moonui` → `moonui`。去目录段、去扩展名
 * （mac 补 .png、Win32 补 .ico，同一份 stem 三平台共用）；结果归调用方 free。 */
static char *moonui_gtk_icon_id(const char *stem, int stem_len) {
  char *s = moonui_dup(stem, stem_len);
  char *slash, *dot;
  if (s == NULL) return NULL;
  slash = strrchr(s, '/');
  if (slash != NULL) memmove(s, slash + 1, strlen(slash + 1) + 1u);
  dot = strrchr(s, '.');
  if (dot != NULL && dot != s) *dot = '\0';
  if (s[0] == '\0') {
    free(s);
    return NULL;
  }
  return s;
}

/* 逐级 mkdir，已存在（EEXIST）不算失败。`~/.local/share` 那三四级通常一次就成，
 * 但 `XDG_DATA_HOME` 指到别处时要逐级补，不假设父目录都在。循环只在遇到 `/` 时
 * 建一截，所以**最后一段自己建不了**——补一次 mkdir(dir) 收尾。 */
static int moonui_gtk_mkdirs(const char *dir) {
  const char *p;
  char step[1024];
  size_t n;
  for (p = dir + 1; *p != '\0'; ++p) {
    if (*p != '/') continue;
    n = (size_t)(p - dir);
    if (n >= sizeof(step)) return -1;
    memcpy(step, dir, n);
    step[n] = '\0';
    if (mkdir(step, 0755) != 0 && errno != EEXIST) return -1;
  }
  return mkdir(dir, 0755) == 0 || errno == EEXIST ? 0 : -1;
}

/* 两份索引各自的缓存：不刷的话 mutter 看不见新 .desktop、GTK 看不见新图标。
 * 找不到工具或跑失败都不当错误——刷缓存是锦上添花，装文件本身才是正事。
 * 两路输出都接走：沙箱里可能没有 index.theme，工具会把 "No theme index file."
 * 打到 stderr，不该让应用自己的日志替它背锅。 */
static void moonui_gtk_refresh_index(const char *tool, const char *arg,
                                     const char *target) {
  char *argv[4] = { (char *)tool, (char *)arg, (char *)target, NULL };
  char *out = NULL, *err = NULL;
  g_spawn_sync(NULL, argv, NULL, G_SPAWN_SEARCH_PATH, NULL, NULL,
               &out, &err, NULL, NULL);
  g_free(out);
  g_free(err);
}

/* ③ 图标 PNG 进 hicolor/scalable/apps/ + ② 桌面项。任一步失败回 -1（adapter.h
 * 的口径就是"文件读不出来"）。路径拼不下就失败——截断会把文件写到错的地方。 */
static int moonui_gtk_install_icon_files(const char *stem, const char *icon_id) {
  const char *udir;
  char src[1024], theme[2048], icondir[2200], appsdir[2200];
  char dest[2400], desktop[2400], body[1400];
  FILE *in, *out;
  char *png;
  size_t png_len;
  long sz;

  if (snprintf(src, sizeof(src), "%s.png", stem) >= (int)sizeof(src)) return -1;
  in = fopen(src, "rb");
  if (in == NULL) return -1;
  if (fseek(in, 0, SEEK_END) != 0) { fclose(in); return -1; }
  sz = ftell(in);
  if (sz <= 0) { fclose(in); return -1; }
  png_len = (size_t)sz;
  png = (char *)malloc(png_len);
  if (png == NULL) { fclose(in); return -1; }
  if (fseek(in, 0, SEEK_SET) != 0) goto fail;
  if (fread(png, 1, png_len, in) != png_len) goto fail;
  fclose(in);

  /* $XDG_DATA_HOME，缺省 ~/.local/share；GLib 自己兜底，返回的指针归它不 free。 */
  udir = g_get_user_data_dir();
  if (udir == NULL) goto fail;
  if (snprintf(theme, sizeof(theme), "%s/icons/hicolor", udir) >= (int)sizeof(theme)) goto fail;
  if (snprintf(icondir, sizeof(icondir), "%s/scalable/apps", theme) >= (int)sizeof(icondir)) goto fail;
  if (snprintf(appsdir, sizeof(appsdir), "%s/applications", udir) >= (int)sizeof(appsdir)) goto fail;
  if (snprintf(dest, sizeof(dest), "%s/%s.png", icondir, icon_id) >= (int)sizeof(dest)) goto fail;
  if (snprintf(desktop, sizeof(desktop), "%s/%s.desktop", appsdir, icon_id) >= (int)sizeof(desktop)) goto fail;
  if (moonui_gtk_mkdirs(icondir) != 0) goto fail;
  if (moonui_gtk_mkdirs(appsdir) != 0) goto fail;

  out = fopen(dest, "wb");
  if (out == NULL) goto fail;
  if (fwrite(png, 1, png_len, out) != png_len) { fclose(out); remove(dest); goto fail; }
  if (fclose(out) != 0) { remove(dest); goto fail; }

  /* 桌面项：文件名 = app-id（mutter 按它匹配），Name= 给 dock 的悬浮名。 */
  if (snprintf(body, sizeof(body),
                "[Desktop Entry]\nType=Application\nName=%s\nIcon=%s\n"
                "Terminal=false\n", icon_id, icon_id) >= (int)sizeof(body)) goto fail;
  out = fopen(desktop, "wb");
  if (out == NULL) goto fail;
  if (fwrite(body, 1, strlen(body), out) != strlen(body)) {
    fclose(out);
    remove(desktop);
    goto fail;
  }
  if (fclose(out) != 0) { remove(desktop); goto fail; }

  moonui_gtk_refresh_index("gtk-update-icon-cache", "-f", theme);
  moonui_gtk_refresh_index("update-desktop-database", "-q", appsdir);
  free(png);
  return 0;
fail:
  free(png);
  return -1;
}

int moonui_native_set_app_icon(const char *name, int name_len) {
  char *id;
  if (name == NULL || name_len <= 0) return -1;
  id = moonui_gtk_icon_id(name, name_len);
  if (id == NULL) return -1;
  /* ① app-id：无条件。gtk_init 之后设也来得及——GDK 在 xdg_toplevel 建出来
   * （gtk_window_present）那一刻才读 prgname，示例都是 init → set_icon → 建窗。 */
  g_set_prgname(id);
  moonui_app_icon_installed = TRUE;
  if (getenv("MOONUI_LINUX_ICON") == NULL) {
    free(id);
    return 0;
  }
  if (moonui_gtk_install_icon_files(name, id) != 0) {
    free(id);
    return -1;
  }
  free(id);
  return 0;
}

int moonui_native_set_app_name(const char *name, int name_len) {
  char *s;
  if (name == NULL || name_len <= 0) {
    return -1;
  }
  s = moonui_dup(name, name_len);
  if (s == NULL) {
    return -1;
  }
  /* GLib 的应用名：gnome-shell 的分组名、Wayland 的 app_id 兜底、部分桌面
   * 环境的窗口标题回落都读它。GTK4 没有 mac 那顶"应用菜单"，所以与 Windows
   * 半同口径——挂到平台能用的地方，没有可显示处也不报错。 */
  g_set_application_name(s);
  free(s);
  return 0;
}

int moonui_native_set_dock_visible(int on) {
  return -3;
}

int moonui_native_app_activation_policy(void) {
  return -3;
}

int moonui_native_app_icon_present(void) {
  /* T298：set_app_icon 成功走过一次就回 1（app-id 已定，opt-in 时图标与桌面项
   * 也装了）；从没装过如实回 0——不是"还没来得及写"的中性桩。 */
  return moonui_app_icon_installed ? 1 : 0;
}

int moonui_native_app_icon_content_permille(void) {
  return -1;
}

int moonui_native_on_key(moonui_closure_fn fn, void *closure) {
  moonui_closure_replace(&moonui_key_fn, &moonui_key_closure, fn, closure);
  return 0;
}

moonui_ptr moonui_native_key_target(void) { return moonui_key_target_ptr; }

int moonui_native_key_is_down(void) { return moonui_key_down; }

int moonui_native_key_modifiers(void) { return moonui_key_mods; }

moonbit_bytes_t moonui_native_key_name(void) { return moonui_bytes_of(moonui_key_name_buf); }

int moonui_native_on_mouse(moonui_closure_fn fn, void *closure) {
  moonui_closure_replace(&moonui_mouse_fn, &moonui_mouse_closure, fn, closure);
  return 0;
}

moonui_ptr moonui_native_mouse_target(void) { return moonui_mouse_target_ptr; }

int moonui_native_mouse_kind_button(void) { return moonui_mouse_code; }

int moonui_native_mouse_mods(void) { return moonui_mouse_mods_val; }

void moonui_native_synth_mouse_mods_set(int mods) {
  (void)mods;
}

int64_t moonui_native_mouse_pos(void) { return moonui_pack2(moonui_mouse_px, moonui_mouse_py); }

int64_t moonui_native_mouse_global(void) {
  return moonui_pack2((int32_t)(-2147483647 - 1), (int32_t)(-2147483647 - 1));
}

int64_t moonui_native_mouse_delta(void) { return moonui_pack2(moonui_mouse_ldx, moonui_mouse_ldy); }

int moonui_native_on_gesture(moonui_closure_fn fn, void *closure) {
  moonui_closure_replace(&moonui_gesture_fn, &moonui_gesture_closure, fn, closure);
  return 0;
}

moonui_ptr moonui_native_gesture_target(void) { return moonui_gesture_target_ptr; }

int moonui_native_gesture_kind(void) { return moonui_gesture_kind; }

int moonui_native_gesture_phase(void) { return moonui_gesture_phase; }

int moonui_native_gesture_direction(void) { return moonui_gesture_dir; }

int64_t moonui_native_gesture_value(void) { return moonui_gesture_value; }

int moonui_native_on_webview(moonui_closure_fn fn, void *closure) {
  return -1;
}

moonui_ptr moonui_native_webview_target(void) {
  return 0;
}

int moonui_native_webview_phase(void) {
  return 0;
}

moonbit_bytes_t moonui_native_webview_detail(void) {
  return moonbit_make_bytes(0, 0);
}

int moonui_native_webview_load(moonui_ptr w, const char *source,
                               int source_len, int is_html) {
  return -2;
}

void moonui_native_main_steps(void) {
  /* GTK4 无需 finishLaunching 类比；gtk_init 已在 init 完成。 */
}

int moonui_native_main_step(int wait) {
  (void)wait;
  if (moonui_quit_flag) return 0;
  g_main_context_iteration(NULL, FALSE);
  /* 尺寸变化是轮询出来的（见 moonui_poll_geometry），所以每泵一圈都要量一次；
   * 放在 iteration 之后，这一圈刚被窗口管理器改过的尺寸当圈就能报出去。 */
  moonui_poll_geometry();
  return 1;
}

int moonui_native_messages_pending(void) {
  return g_main_context_pending(NULL) ? 1 : 0;
}

/* 有界睡眠 + 顺带泵消息：MoonBit 侧（native-common/backend.mbt）把这条**只当
 * 有界睡眠用**，返回值不参与判断（`let _ = native_wait_messages(...)`），
 * 所以这里返回"睡完还有没有活"只是尽量接近 mac 那侧的语义。用
 * g_main_context_iteration 而不是阻塞式等待，是因为要跟着 ms 到点就走。 */
int moonui_native_wait_messages(int ms) {
  gint64 deadline;
  if (g_main_context_pending(NULL)) return 1;
  deadline = g_get_monotonic_time() + (gint64)ms * 1000;
  do {
    g_main_context_iteration(NULL, FALSE);
    if (g_main_context_pending(NULL)) return 1;
    g_usleep(2000);
  } while (g_get_monotonic_time() < deadline);
  return g_main_context_pending(NULL) ? 1 : 0;
}

int64_t moonui_native_time_ms(void) {
  /* 单调时钟（glib 的 monotonic 就是 mac 那侧 mach_absolute_time 的对位物），
   * 单位毫秒。动画/计时全部吃这条，返回 0 会让每一帧都是"时间没走"。 */
  return (int64_t)(g_get_monotonic_time() / 1000);
}

void moonui_native_quit(void) { moonui_quit_flag = TRUE; }

int moonui_native_quit_requested(void) { return moonui_quit_flag; }

int moonui_native_click_button_in_window(const char *title, int title_len, int x,
                                  int y) {
  return -1;
}

int moonui_native_click_custom_in_window(const char *title, int title_len, int x,
                                         int y) {
  return -1;
}

int moonui_native_press_custom_in_window(const char *title, int title_len,
                                         int x, int y) {
  return -1;
}

int moonui_native_widget_alpha_probe(const char *title, int title_len,
                                     int x, int y) {
  return -1;
}

int64_t moonui_native_clipsiblings_probe(const char *title, int title_len) {
  return -2;
}

int64_t moonui_native_panel_class_style_probe(void) { return 0; }
int64_t moonui_native_scroll_blank_probe(const char *title, int title_len) { return 0; }
int64_t moonui_native_transparent_probe(const char *title, int title_len) {
  return -2;
}

int64_t moonui_native_overlay_probe(const char *title, int title_len) {
  return 2;
}

int64_t moonui_native_panel_probe(const char *title, int title_len, int x,
                                  int y) {
  return (int64_t)3 << 56;
}

int64_t moonui_native_button_probe(const char *title, int title_len, int x,
                                   int y) {
  return (int64_t)3 << 56;
}

int64_t moonui_native_icon_pose_probe(const char *title, int title_len, int x,
                                      int y) {
  return (int64_t)1 << 16;
}

int64_t moonui_native_immersive_probe(const char *title, int title_len) {
  return (int64_t)1 << 4;
}

int moonui_native_right_click_in_window(const char *title, int title_len, int x,
                                 int y) {
  return -1;
}

int moonui_native_type_text_in_window(const char *title, int title_len, int x, int y,
                               const char *text, int text_len) {
  return -1;
}

int moonui_native_ime_compose_in_window(const char *title, int title_len,
                                        int x, int y, const char *text,
                                        int text_len) {
  return -1;
}

int moonui_native_ime_commit_in_window(const char *title, int title_len,
                                       int x, int y, const char *text,
                                       int text_len) {
  return -1;
}

int moonui_native_send_mouse_in_window(const char *title, int title_len,
                                int kind_button, int x, int y, int dx, int dy) {
  return -1;
}

moonbit_bytes_t moonui_native_ls_name_dump(void) {
  /* adapter.h 1597-1600：Windows 无此概念返回空 bytes；Linux 同样没有
   * LaunchServices 名字，返回空包（非 NULL，ABI 约定）。 */
  return moonbit_make_bytes(0, 0);
}

int moonui_native_send_key_in_window(const char *title, int title_len,
                              const char *key, int key_len, int mods, int down) {
  return -1;
}

int moonui_native_simulate_file_drop(const char *title, int title_len,
                              const char *paths, int paths_len) {
  return -1;
}

int64_t moonui_native_slider_knob_probe(moonui_ptr c, int permille) {
  return -2147483647 - 1;
}

int64_t moonui_native_slider_click_probe(moonui_ptr c, int from_pm, int to_pm) {
  return -2147483647 - 1;
}

int moonui_native_window_icon_installed(const char *title, int title_len) {
  /* adapter.h 1731-1734：0 = 没装过或没推到这只窗口。Linux 没有逐窗图标
   * （图标归 .desktop），这个读数是如实的，不是"还没写"。 */
  (void)title;
  (void)title_len;
  return 0;
}

int64_t moonui_native_image_probe(moonui_ptr c) {
  /* adapter.h 1737-1746：低 1 位有没有图，8..23 宽，32..47 高。装进去的是
   * 不是真位图问原生控件自己——GtkPicture 的 paintable 就是 set_data /
   * set_path 装进去的那张 GdkTexture。没有可读的纹理时 0 = 没有图，与契约
   * 同义；句柄不是 kind 16 回 -1。 */
  GtkWidget *w = (GtkWidget *)(uintptr_t)c;
  GdkPaintable *p;
  if (w == NULL || moonui_widget_kind_of(w) != 16) {
    return -1;
  }
  p = gtk_picture_get_paintable(GTK_PICTURE(w));
  if (p == NULL || !GDK_IS_TEXTURE(p)) {
    return 0;
  }
  return 1 | ((int64_t)gdk_texture_get_width(GDK_TEXTURE(p)) << 8) |
         ((int64_t)gdk_texture_get_height(GDK_TEXTURE(p)) << 32);
}

int moonui_native_click_tray_item(int index) {
  return -3;
}

int moonui_native_magnify_in_window(const char *title, int title_len, int x, int y,
                                    int64_t value_micro, int phase) {
  return -1;
}

int moonui_native_rotate_in_window(const char *title, int title_len, int x, int y,
                                   int64_t value_micro, int phase) {
  return -1;
}

int moonui_native_swipe_in_window(const char *title, int title_len, int x, int y,
                                  int direction) {
  return -1;
}

int64_t moonui_native_custom_probe(const char *title, int title_len, int x, int y) {
  return -1;
}

int64_t moonui_native_custom_under_probe(const char *title, int title_len, int x,
                                         int y) { return 0; }
int moonui_native_worker_run(moonui_closure_fn work_call, void *work_closure,
                                                moonui_closure_fn land_call, void *land_closure) {
  return moonui_worker_spawn(work_call, work_closure, land_call, land_closure);
}

int moonui_native_on_ime(moonui_closure_fn fn, void *closure) {
  moonui_ime_drop_listener();
  moonui_ime_fn = fn;
  moonui_ime_closure = closure;
  if (closure != 0) moonbit_incref(closure);
  return 0;
}

moonui_ptr moonui_native_ime_target(void) {
  return (moonui_ptr)(uintptr_t)moonui_ime_target_widget;
}

int moonui_native_ime_phase(void) {
  return moonui_ime_phase_now;
}

moonbit_bytes_t moonui_native_ime_text(void) {
  int n = 0;
  moonbit_bytes_t out;
  if (moonui_ime_text_now != 0) n = (int)strlen(moonui_ime_text_now);
  out = moonbit_make_bytes(n, 0);
  if (n > 0) memcpy(out, moonui_ime_text_now, (size_t)n);
  return out;
}

int moonui_native_on_file_drop(moonui_closure_fn fn, void *closure) {
  /* 进程级单槽：重复调用只换回调（与 on_key / on_mouse 同一口径）。落点本身在
   * 每个窗口建窗时就装好了，所以这里没有「装不上」的分支，恒 0。 */
  moonui_closure_replace(&moonui_drop_fn, &moonui_drop_closure, fn, closure);
  return 0;
}

moonui_ptr moonui_native_file_drop_target(void) {
  return moonui_drop_target_ptr;
}

moonbit_bytes_t moonui_native_file_drop_paths(void) {
  /* 拷贝而不是把缓冲区交出去：下一次拖入会覆盖/释放同一块，而 MoonBit 侧的
   * 读回只在闭包内有效（adapter.h「一次通知配一次读」）。长度 0 给空包而不是
   * NULL——MoonBit 直接 .length()，NULL 会解引用闪退（T86 那条老课）。 */
  moonbit_bytes_t out = moonbit_make_bytes(moonui_drop_paths_len, 0);
  if (moonui_drop_paths_len > 0) {
    memcpy(out, moonui_drop_paths_buf, (size_t)moonui_drop_paths_len);
  }
  return out;
}

int moonui_native_image_set_path(moonui_ptr c, const char *path, int path_len) {
  GtkWidget *w = (GtkWidget *)(uintptr_t)c;
  GdkTexture *tex;
  GError *err = NULL;
  char *p;
  if (w == NULL || moonui_widget_kind_of(w) != 16) {
    return -2;
  }
  /* 空路径按"解码失败"报 -1（adapter.h 的契约），不另造第三条"清空"语义。 */
  if (path == NULL || path_len <= 0) {
    return -1;
  }
  p = moonui_dup(path, path_len);
  if (p == NULL) {
    return -1;
  }
  tex = gdk_texture_new_from_filename(p, &err);
  free(p);
  if (tex == NULL) {
    /* 打不开/解不开时 GdkTexture 会填一个 GError；不管读不读都得放，否则每次
     * 坏路径漏一条 GLib 错误对象。 */
    if (err != NULL) g_error_free(err);
    return -1;
  }
  return moonui_gtk_image_take(w, tex);
}

int moonui_native_image_set_data(moonui_ptr c, const char *data, int data_len) {
  GtkWidget *w = (GtkWidget *)(uintptr_t)c;
  GBytes *bytes;
  GdkTexture *tex;
  GError *err = NULL;
  if (w == NULL || moonui_widget_kind_of(w) != 16) {
    return -2;
  }
  if (data == NULL || data_len <= 0) {
    return -1;
  }
  /* g_bytes_new 会把这一段**复制**进自己的存储，所以 MoonBit 那块 Bytes 在
   * 调用返回后就可以被 GC 回收，C 侧不留引用（与 mac 的 NSData
   * dataWithBytes:length: 同形：都是拷一份）。 */
  bytes = g_bytes_new(data, (gsize)data_len);
  tex = gdk_texture_new_from_bytes(bytes, &err);
  g_bytes_unref(bytes);
  if (tex == NULL) {
    if (err != NULL) g_error_free(err);
    return -1;
  }
  return moonui_gtk_image_take(w, tex);
}

int moonui_native_image_set_fit(moonui_ptr c, int fit) {
  /* T338：GTK 半**全族显式缺席**，恒 -1。映射本体是一行——GtkPicture 的
   * content-fit 四值与 Core 的码表一一对应——但那是 4.8 的 API，而 sysroot
   * 闸的 GDK_VERSION_MAX_ALLOWED=4.6 抓一切比最低口径新的 API（运行期守卫
   * 也过不了这道编译期闸）。等"抬最低口径到 4.8+"的裁决再接，按 T18 判据谈。
   * Windows 半同缺席（STATIC 无缩放分支），四平台里只有 mac 有真映射。 */
  (void)c;
  (void)fit;
  return -1;
}

int moonui_native_audio_load(const char *path, int len) {
  return -3;
}

int moonui_native_audio_play(void) {
  return -3;
}

int moonui_native_audio_pause(void) {
  return -3;
}

int moonui_native_audio_stop(void) {
  return -3;
}

int64_t moonui_native_audio_position_ms(void) {
  return -1;
}

int64_t moonui_native_audio_duration_ms(void) {
  return -1;
}

int moonui_native_audio_seek_ms(int64_t ms) {
  return -3;
}

int moonui_native_audio_set_volume(int permille) {
  return -3;
}

int moonui_native_audio_is_playing(void) {
  return 0;
}

int moonui_native_audio_set_rate(int permille) {
  return -3;
}

int moonui_native_audio_rate(void) {
  return 1000;
}

int moonui_native_audio_on_finished(moonui_closure_fn fn, void *closure) {
  return -3;
}

int moonui_native_audio_clear_on_finished(void) {
  return -3;
}

int moonui_native_audio_prime(const char *path, int len) {
  return -3;
}

int moonui_native_audio_prime_clear(void) {
  return -3;
}

int moonui_native_audio_on_primed(moonui_closure_fn fn, void *closure) {
  return -3;
}

int moonui_native_audio_clear_on_primed(void) {
  return -3;
}

int moonui_native_audio_loudness_start(const char *path, int len) {
  return -3;
}

int moonui_native_audio_on_loudness(moonui_closure_id_fn fn, void *closure) {
  return -3;
}

int moonui_native_audio_clear_on_loudness(void) {
  return -3;
}

int moonui_native_audio_set_track_gain(int millidb) {
  return 0;
}

int moonui_native_audio_track_gain(void) {
  return 0;
}

int moonui_native_audio_level(int band) {
  return 0;
}

int moonui_native_audio_eq_band_count(void) {
  return 0;
}

int moonui_native_audio_eq_set_band(int band, int gain_mdb) {
  return -3;
}

int moonui_native_audio_eq_band_gain(int band) {
  return 0;
}

int moonui_native_audio_eq_set_enabled(int on) {
  return -3;
}

int moonui_native_audio_eq_enabled(void) {
  return 0;
}

moonui_ptr moonui_native_audio_output_list(void) {
  static const unsigned char empty[8] = {0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF};
  moonbit_bytes_t packed = moonbit_make_bytes(8, 0);
  memcpy(packed, empty, 8);
  return (moonui_ptr)packed;
}

int moonui_native_audio_output_set(int index) {
  return -3;
}

int moonui_native_sfx_play(const char *wav, int len) {
  return -3;
}

moonui_ptr moonui_native_audio_probe(const char *path, int len) {
  return (moonui_ptr)moonbit_make_bytes(0, 0);
}

moonui_ptr moonui_native_walk_dir(const char *path, int len) {
  /* 直接子项、绝对路径、不排序，与 mac 半（adapter_native.m 的同名函数）
   * 同构：打包 [int32 count] + count×[int32 len][len 字节绝对路径]。
   * 打不开/空/NULL 一律 0 字节空包，**绝不 NULL**——MoonBit 包装函数拿返回
   * 值直接 .length()（adapter.h 里记着 2026-10-16 选目录闪退案）。
   * 文件名是字节串：Linux 上本来就是 UTF-8（除少数非法编码的遗留文件），
   * 原样透传，不做转码，也不 stat（不区分文件与目录，由调用方自己判）。 */
  char *dir;
  DIR *d;
  char **items = NULL;
  size_t count = 0;
  size_t cap = 0;
  size_t i;
  size_t total;
  size_t off;
  size_t dlen;
  size_t sep;
  struct dirent *e;
  moonbit_bytes_t out;
  char *b;
  if (path == NULL || len <= 0) {
    return (moonui_ptr)moonbit_make_bytes(0, 0);
  }
  dir = moonui_dup(path, len);
  if (dir == NULL) {
    return (moonui_ptr)moonbit_make_bytes(0, 0);
  }
  d = opendir(dir);
  if (d == NULL) {
    free(dir);
    return (moonui_ptr)moonbit_make_bytes(0, 0);
  }
  dlen = strlen(dir);
  sep = dlen > 0 && dir[dlen - 1] != '/' ? 1u : 0u;
  while ((e = readdir(d)) != NULL) {
    size_t nlen;
    char *full;
    if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) {
      continue;
    }
    nlen = strlen(e->d_name);
    full = (char *)malloc(dlen + sep + nlen + 1u);
    if (full == NULL) {
      break;
    }
    memcpy(full, dir, dlen);
    if (sep != 0) {
      full[dlen] = '/';
    }
    memcpy(full + dlen + sep, e->d_name, nlen + 1u);
    if (count == cap) {
      size_t ncap = cap == 0 ? 16u : cap * 2u;
      char **grown = (char **)realloc(items, ncap * sizeof(char *));
      if (grown == NULL) {
        free(full);
        break;
      }
      items = grown;
      cap = ncap;
    }
    items[count++] = full;
  }
  closedir(d);
  free(dir);
  total = 4u;
  for (i = 0; i < count; i++) {
    total += 4u + strlen(items[i]);
  }
  if (total > 2147483647u) {
    for (i = 0; i < count; i++) {
      free(items[i]);
    }
    free(items);
    return (moonui_ptr)moonbit_make_bytes(0, 0);
  }
  out = moonbit_make_bytes((int)total, 0);
  b = (char *)out;
  {
    int n = (int)count;
    memcpy(b, &n, 4);
  }
  off = 4u;
  for (i = 0; i < count; i++) {
    size_t nlen = strlen(items[i]);
    int n = (int)nlen;
    memcpy(b + off, &n, 4);
    off += 4u;
    memcpy(b + off, items[i], nlen);
    off += nlen;
    free(items[i]);
  }
  free(items);
  return (moonui_ptr)out;
}


#ifdef MOONUI_MOCK_GTK
/* 假头构建专用：手写实现文件的替身，保住"每个 ABI 符号都有定义"。 */
int moonui_canvas_backend_of(moonui_ptr canvas) { return 0; }
moonui_ptr moonui_native_popup_window_new(moonui_ptr owner, int width, int height) { return 0; }
void moonui_native_window_set_min_size(moonui_ptr w, int width, int height) { }
int64_t moonui_native_window_min_size(moonui_ptr w) { return 0; }
int moonui_native_window_in_live_resize(moonui_ptr w) { return 0; }
void moonui_native_window_set_position(moonui_ptr w, int x, int y) { }
int moonui_native_window_begin_move(moonui_ptr w) { return 0; }
int64_t moonui_native_window_position(moonui_ptr w) { return 0; }
void moonui_native_window_move_external(moonui_ptr w, int x, int y) { }
void moonui_native_window_drag_step(moonui_ptr w, int x, int y) { }
void moonui_native_window_set_resizable(moonui_ptr w, int resizable) { }
void moonui_native_window_set_fullscreen(moonui_ptr w, int fullscreen) { }
void moonui_native_window_set_titlebar_style(moonui_ptr w, int immersive) { }
int moonui_native_window_titlebar_style(moonui_ptr w) { return 0; }
void moonui_native_window_set_frameless(moonui_ptr w, int frameless) { }
int moonui_native_window_frameless(moonui_ptr w) { return 0; }
int moonui_native_window_set_transparent(moonui_ptr w, int on) { return 0; }
void moonui_native_window_set_movable(moonui_ptr w, int movable) { }
int moonui_native_window_movable(moonui_ptr w) { return 0; }
int moonui_native_window_should_resize(moonui_ptr w, int width, int height) { return 0; }
void moonui_native_window_set_drag_band(moonui_ptr w, int height) { }
int moonui_native_window_drag_band(moonui_ptr w) { return 0; }
void moonui_native_window_set_corner_radius(moonui_ptr w, int radius_pm) { }
int moonui_native_window_corner_radius(moonui_ptr w) { return 0; }
int64_t moonui_native_window_movable_probe(moonui_ptr w) { return 0; }
int moonui_native_window_is_key(moonui_ptr w) { return 0; }
void moonui_native_window_set_traffic_light_position(moonui_ptr w, int x, int y) { }
int64_t moonui_native_window_traffic_light_position(moonui_ptr w) { return 0; }
moonbit_bytes_t moonui_native_screen_capture(int x, int y, int w, int h) { return 0; }
moonbit_bytes_t moonui_native_screen_capture_display(int index, int x, int y,
                                                     int w, int h) { return 0; }
moonbit_bytes_t moonui_native_screen_capture_display_excluding_window(int index, int x, int y,
                                                      int w, int h,
                                                      moonui_ptr which) { return 0; }
int moonui_native_screen_capture_cursor(int on) { return 0; }
moonbit_bytes_t moonui_native_screen_capture_display_scaled(int index, int x, int y, int w, int h, int out_w, int out_h,
    moonui_ptr exclude_window) { return 0; }
void moonui_native_window_set_level(moonui_ptr w, int level) { }
int64_t moonui_native_screen_work_area(void) { return 0; }
int64_t moonui_native_screen_bounds(void) { return 0; }
int64_t moonui_native_screen_work_area_origin(void) { return 0; }
moonbit_bytes_t moonui_native_display_list(void) { return 0; }
moonbit_bytes_t moonui_native_window_list(void) { return 0; }
moonbit_bytes_t moonui_native_window_list_excluding_window(moonui_ptr which) { return 0; }
moonbit_bytes_t moonui_native_window_capture_at(int x, int y) { return 0; }
int64_t moonui_native_window_screen_origin(moonui_ptr w) { return 0; }
int64_t moonui_native_window_screen_size(moonui_ptr w) { return 0; }
int moonui_native_system_theme(void) { return 0; }
int moonui_native_prefers_reduced_motion(void) { return 0; }
int moonui_native_prefers_high_contrast(void) { return 0; }
moonui_ptr moonui_native_widget_new(int kind, const char *text, int text_len) { return 0; }
void moonui_native_widget_destroy(moonui_ptr c) { }
int moonui_native_widget_set_style(moonui_ptr c,
                                   int64_t bg_rgb,
                                   int64_t fg_rgb,
                                   int radius_permille,
                                   int font_permille,
                                   int weight) { return 0; }
int moonui_native_widget_set_placeholder_color(moonui_ptr c, int64_t rgb, int alpha_permille) { return 0; }
int moonui_native_icon_resolve(const char *name, int name_len) { return 0; }
int moonui_native_widget_set_font_family(moonui_ptr c,
                                         const char *name,
                                         int name_len) { return 0; }
int moonui_native_set_canvas_font_family(const char *name, int name_len) { return 0; }
moonui_ptr moonui_canvas_create(void) { return 0; }
moonui_ptr moonui_canvas_create_with_backend(int backend) { return 0; }
int moonui_canvas_set_backend(moonui_ptr canvas, int backend) { return 0; }
int moonui_canvas_destroy(moonui_ptr canvas) { return 0; }
int moonui_canvas_begin_frame(moonui_ptr canvas, int w, int h) { return 0; }
int moonui_canvas_end_frame(moonui_ptr canvas) { return 0; }
int moonui_canvas_save(moonui_ptr canvas) { return 0; }
int moonui_canvas_restore(moonui_ptr canvas) { return 0; }
int moonui_canvas_clip_rect(moonui_ptr canvas, int x, int y, int w, int h) { return 0; }
int moonui_canvas_translate(moonui_ptr canvas, int dx, int dy) { return 0; }
int moonui_canvas_rotate(moonui_ptr canvas, int deg_permille) { return 0; }
int moonui_canvas_fill_rect(moonui_ptr canvas, int x, int y, int w, int h,
                            int radius_permille, int64_t rgb, int alpha) { return 0; }
int moonui_canvas_blur_region(moonui_ptr canvas, int x, int y, int w, int h,
                              int radius_permille) { return 0; }
int moonui_canvas_stroke_rect(moonui_ptr canvas, int x, int y, int w, int h,
                              int radius_permille, int64_t rgb,
                              int width_permille) { return 0; }
int moonui_canvas_fill_linear(moonui_ptr canvas, int x, int y, int w, int h,
                              moonui_ptr stops, int n) { return 0; }
int moonui_canvas_shadow(moonui_ptr canvas, int dx, int dy,
                         int blur_permille, int64_t rgb) { return 0; }
int moonui_canvas_line(moonui_ptr canvas, int x0, int y0, int x1, int y1,
                       int64_t rgb, int width_permille) { return 0; }
int moonui_canvas_stroke_arc(moonui_ptr canvas, int cx, int cy, int r,
                             int start_deg_permille, int sweep_deg_permille,
                             int64_t rgb, int width_permille) { return 0; }
int moonui_canvas_fill_polygon(moonui_ptr canvas, moonui_ptr points, int n,
                               int64_t rgb, int alpha) { return 0; }
int64_t moonui_canvas_measure_text(const char *utf8, int len,
                                   int font_permille, int weight) { return 0; }
int moonui_canvas_draw_text(moonui_ptr canvas, const char *utf8, int len,
                            int x, int y, int font_permille, int weight,
                            int64_t rgb) { return 0; }
int moonui_canvas_draw_text_alpha(moonui_ptr canvas, const char *utf8, int len,
                                  int x, int y, int font_permille, int weight,
                                  int64_t rgb, int alpha, int family,
                                  const char *family_name, int family_name_len) { return 0; }
moonbit_bytes_t moonui_native_font_families(void) { return 0; }
int64_t moonui_canvas_measure_text_kern(const char *utf8, int len,
                                        int font_permille, int weight,
                                        int kern_permille) { return 0; }
int moonui_canvas_draw_text_kern(moonui_ptr canvas, const char *utf8, int len,
                                 int x, int y, int font_permille, int weight,
                                 int64_t rgb, int kern_permille) { return 0; }
int moonui_canvas_draw_text_runs(moonui_ptr canvas, const char *runs_blob,
                                 int blob_len, int x, int y, int font_permille) { return 0; }
int moonui_canvas_draw_image(moonui_ptr canvas, const char *bytes, int len,
                             int x, int y, int w, int h) { return 0; }
int moonui_canvas_draw_image_upright(moonui_ptr canvas, const char *bytes,
                                     int len, int x, int y, int w, int h) { return 0; }
moonbit_bytes_t moonui_canvas_export_png(moonui_ptr canvas, int x, int y,
                                         int w, int h) { return 0; }
int64_t moonui_canvas_read_pixel(moonui_ptr canvas, int x, int y) { return 0; }
moonbit_bytes_t moonui_canvas_read_region(moonui_ptr canvas, int x, int y,
                                          int w, int h, int block) { return 0; }
int moonui_canvas_attach_window(moonui_ptr canvas, moonui_ptr window) { return 0; }
int moonui_canvas_present(moonui_ptr canvas) { return 0; }
int moonui_canvas_present_view(moonui_ptr canvas, moonui_ptr view) { return 0; }
int moonui_canvas_ime_begin(moonui_ptr window, int x, int y, int w, int h,
                            int font_px) { return 0; }
int moonui_canvas_ime_move(moonui_ptr window, int x, int y, int w, int h) { return 0; }
void moonui_canvas_ime_end(moonui_ptr window) { }
int moonui_canvas_ime_set_state(moonui_ptr window, const char *utf8, int len,
                                int caret) { return 0; }
moonbit_bytes_t moonui_canvas_ime_text(moonui_ptr window) { return 0; }
int moonui_canvas_ime_caret(moonui_ptr window) { return 0; }
int moonui_canvas_ime_set_selection(moonui_ptr window, int caret, int sel) { return 0; }
moonbit_bytes_t moonui_canvas_ime_marked(moonui_ptr window) { return 0; }
int moonui_canvas_ime_compose_in_window(moonui_ptr window, const char *utf8,
                                        int len) { return 0; }
int moonui_canvas_ime_commit_in_window(moonui_ptr window, const char *utf8,
                                       int len) { return 0; }
void moonui_native_widget_set_text(moonui_ptr c, const char *text, int text_len) { }
moonbit_bytes_t moonui_native_widget_text(moonui_ptr c) { return 0; }
void moonui_native_widget_set_placeholder(moonui_ptr c, const char *text, int text_len) { }
void moonui_native_widget_set_checked(moonui_ptr c, int checked) { }
int moonui_native_widget_checked(moonui_ptr c) { return 0; }
void moonui_native_widget_set_visible(moonui_ptr c, int visible) { }
int moonui_native_widget_visible(moonui_ptr c) { return 0; }
void moonui_native_widget_set_enabled(moonui_ptr c, int enabled) { }
int moonui_native_widget_enabled(moonui_ptr c) { return 0; }
void moonui_native_widget_set_opacity(moonui_ptr c, int opacity) { }
int moonui_native_set_widget_accessibility(moonui_ptr c, int role,
                                    const char *label, int label_len,
                                    const char *desc, int desc_len,
                                    int state) { return 0; }
int64_t moonui_native_widget_minimum_size(moonui_ptr c) { return 0; }
int moonui_native_widget_dpi(moonui_ptr c) { return 0; }
int64_t moonui_native_widget_origin(moonui_ptr c) { return 0; }
int64_t moonui_native_widget_size(moonui_ptr c) { return 0; }
int moonui_native_widget_on_clicked(moonui_ptr c, moonui_closure_fn fn, void *closure) { return 0; }
int moonui_native_custom_on_clicked(moonui_ptr c, moonui_closure_fn fn, void *closure) { return 0; }
int moonui_native_custom_set_focusable(moonui_ptr c, int on) { return 0; }
int moonui_native_custom_set_mouse_transparent(moonui_ptr c, int on) { return 0; }
int moonui_native_widget_on_text_changed(moonui_ptr c, moonui_closure_fn fn,
                                  void *closure) { return 0; }
int moonui_native_widget_on_toggled(moonui_ptr c, moonui_closure_fn fn,
                             void *closure) { return 0; }
moonui_ptr moonui_native_slider_new(int min, int max) { return 0; }
moonui_ptr moonui_native_spinbox_new(int min, int max) { return 0; }
moonui_ptr moonui_native_progress_new(void) { return 0; }
moonui_ptr moonui_native_combobox_new(void) { return 0; }
moonui_ptr moonui_native_radio_new(void) { return 0; }
moonui_ptr moonui_native_multiline_new(void) { return 0; }
moonui_ptr moonui_native_datepicker_new(void) { return 0; }
void moonui_native_slider_set_range(moonui_ptr c, int min, int max) { }
void moonui_native_widget_set_value(moonui_ptr c, int v) { }
int moonui_native_widget_value(moonui_ptr c) { return 0; }
void moonui_native_widget_append_option(moonui_ptr c, const char *text, int text_len) { }
void moonui_native_widget_set_selected(moonui_ptr c, int index) { }
int moonui_native_widget_selected(moonui_ptr c) { return 0; }
void moonui_native_widget_set_insets(moonui_ptr c, int top, int end,
                              int bottom, int start) { }
int moonui_native_widget_set_frameless(moonui_ptr c, int frameless) { return 0; }
int moonui_native_datepicker_set_text(moonui_ptr c, const char *text, int text_len) { return 0; }
moonbit_bytes_t moonui_native_datepicker_text(moonui_ptr c) { return 0; }
int moonui_native_slider_on_changed(moonui_ptr c, moonui_closure_fn fn, void *closure) { return 0; }
int moonui_native_spinbox_on_changed(moonui_ptr c, moonui_closure_fn fn, void *closure) { return 0; }
int moonui_native_combobox_on_selected(moonui_ptr c, moonui_closure_fn fn,
                                void *closure) { return 0; }
int moonui_native_radio_on_selected(moonui_ptr c, moonui_closure_fn fn,
                             void *closure) { return 0; }
int moonui_native_multiline_on_changed(moonui_ptr c, moonui_closure_fn fn,
                                void *closure) { return 0; }
int moonui_native_datepicker_on_changed(moonui_ptr c, moonui_closure_fn fn,
                                 void *closure) { return 0; }
void moonui_native_control_attach(moonui_ptr window, moonui_ptr child) { }
void moonui_native_container_attach(moonui_ptr container, moonui_ptr child) { }
void moonui_native_scroll_set_content(moonui_ptr scroll, int axis, int width,
                               int height) { }
int32_t moonui_native_scroll_has_vertical_scroller(moonui_ptr scroll) { return 0; }
void moonui_native_scroll_set_gutter(moonui_ptr scroll, int axis, int width) { }
void moonui_native_control_set_bounds(moonui_ptr child, int x, int y, int width,
                               int height) { }
void moonui_native_control_detach(moonui_ptr child) { }
void moonui_native_control_raise(moonui_ptr child) { }
int moonui_native_control_z_index(moonui_ptr child) { return 0; }
moonbit_bytes_t moonui_native_clipboard_text(void) { return 0; }
int moonui_native_clipboard_set_text(const char *text, int text_len) { return 0; }
int moonui_native_clipboard_set_png(const char *png, int png_len) { return 0; }
int moonui_native_dialog_message(const char *title, int title_len, const char *text,
                          int text_len) { return 0; }
int moonui_native_dialog_confirm(const char *title, int title_len, const char *text,
                          int text_len) { return 0; }
int moonui_native_open_file(const char *title, int title_len) { return 0; }
int moonui_native_save_file(const char *title, int title_len, const char *default_name,
                     int default_name_len) { return 0; }
int moonui_native_select_folder(const char *title, int title_len) { return 0; }
moonbit_bytes_t moonui_native_file_dialog_path(void) { return 0; }
int moonui_native_set_menu_bar(const char *tree, int tree_len, moonui_closure_id_fn fn,
                        void *closure) { return 0; }
int moonui_native_menu_item_set_checked(int id, int checked) { return 0; }
moonui_ptr moonui_native_focused_control(moonui_ptr w) { return 0; }
int moonui_native_focus_control(moonui_ptr w, moonui_ptr c) { return 0; }
moonui_ptr moonui_native_mouse_owner(void) { return 0; }
void moonui_native_set_cursor(int shape) { }
int moonui_native_request_window_close(const char *title, int title_len) { return 0; }
int moonui_native_auto_dismiss_dialog(int ms, int index) { return 0; }
int moonui_native_auto_pick_context_menu(int ms, int index) { return 0; }
int moonui_native_auto_answer_file_dialog(int ms, const char *path, int path_len,
                                   int accept) { return 0; }
int moonui_native_menu_click_item(int id) { return 0; }
moonbit_bytes_t moonui_native_menu_dump(void) { return 0; }
moonbit_bytes_t moonui_native_menu_tops_dump(void) { return 0; }
int moonui_native_focus_widget_in_window(const char *title, int title_len, int x,
                                  int y) { return 0; }
int64_t moonui_native_file_drop_probe(const char *title, int title_len) { return 0; }
int moonui_native_drag_hit_probe(const char *title, int title_len, int x, int y) { return 0; }
int64_t moonui_native_tray_probe(void) { return 0; }
int moonui_native_set_focus_chain(moonui_ptr window, const char *ids, int ids_len) { return 0; }
int moonui_native_show_context_menu(const char *tree, int tree_len,
                            moonui_closure_id_fn fn, void *closure) { return 0; }
void moonui_native_window_set_minimized(moonui_ptr w, int minimized) { }
void moonui_native_window_set_maximized(moonui_ptr w, int maximized) { }
int moonui_native_window_state(moonui_ptr w) { return 0; }
int moonui_native_tray_set_icon(const char *name, int name_len) { return 0; }
int moonui_native_tray_set_menu(const char *tree, int tree_len,
                        moonui_closure_id_fn fn, void *closure) { return 0; }
int moonui_native_notify(const char *title, int title_len, const char *body,
                 int body_len) { return 0; }
int moonui_native_media_keys_set(moonui_closure_id_fn fn, void *closure) { return 0; }
int moonui_native_hotkeys_set(moonui_closure_id_fn fn, void *closure) { return 0; }
int moonui_native_now_playing_set(const char *title, int title_len,
                                  const char *artist, int artist_len,
                                  int64_t elapsed_ms, int64_t duration_ms,
                                  int playing) { return 0; }
int moonui_native_media_probe(int code) { return 0; }
int moonui_native_hotkey_probe(int code) { return 0; }
int moonui_native_hotkey_probe_id(int id) { return 0; }
int moonui_native_hotkey_bind(moonui_closure_id_fn fn, void *closure,
                              const char *chord, int len, int code) { return 0; }
moonui_ptr moonui_native_hud_create(int x, int y, int w, int h) { return 0; }
moonui_ptr moonui_native_hud_create_attached(moonui_ptr owner, int corner,
                                             int dx, int dy, int w, int h) { return 0; }
int moonui_native_hud_update(moonui_ptr hud, const char *text, int len) { return 0; }
int moonui_native_hud_move(moonui_ptr hud, int x, int y) { return 0; }
int moonui_native_hud_close(moonui_ptr hud) { return 0; }
int moonui_native_local_date(char *buf, int cap) { return 0; }
int moonui_native_local_datetime(char *buf, int cap) { return 0; }
moonui_ptr moonui_native_vt_create(int width, int height, int fps, int bitrate) { return 0; }
moonbit_bytes_t moonui_native_vt_encode(moonui_ptr session, const char *rgba,
                                        int rgba_len, int pts_ms) { return 0; }
moonbit_bytes_t moonui_native_vt_flush(moonui_ptr session) { return 0; }
int moonui_native_vt_last_key(moonui_ptr session) { return 0; }
moonbit_bytes_t moonui_native_vt_avcc(moonui_ptr session) { return 0; }
void moonui_native_vt_destroy(moonui_ptr session) { }
#endif
