/* =========================================================================
 * T235 P6-6：窗口状态与尺寸下限（第十二片 IMPL_FILES）
 *
 * 九条 ABI：window_set_min_size / window_min_size / window_set_resizable /
 *          window_set_fullscreen / window_set_minimized /
 *          window_set_maximized / window_state / window_is_key /
 *          request_window_close。
 *
 * 形态由 2026-11-10 的 /tmp 探针（moonui-p66-probe{,2}.c，真 GTK 4.24.1 /
 * GdkMacosDisplay、4.6 最低版本宏下编译）实测定下，不是照 mac 抄：
 *   ① set_resizable / set_decorated / size_request / maximize+is_maximized
 *      都是真 set→get 往返；present 之后 mapped=1 / is_active=1。
 *   ② 两只窗 present A → active(A)=1,active(B)=0；present B → 0/1；
 *      present A again → 1/0。所以 window_is_key 的焦点 A/B 能真跑。
 *   ③ size_request 清限制要用 -1：set(0,0) 会把窗口钳成 0x0，而契约里
 *      的「传 0 = 清掉限制」要先转成 -1（读回 -1 再转成打包的 0）。
 *   ④ **unfullscreen 之后 is_fullscreen 仍读 1**（泵 400 / 1600 轮都不回落，
 *      Quartz 侧还报 _gdk_macos_surface_update_fullscreen_state 断言）；
 *      minimize / unminimize 的 mapped / active 全不变。也就是这两组状态
 *      在本机私有运行时里**读不回**，判据只能验「真 API 被调用 + 属性往返」，
 *      状态真生效归 CI 的 4.6 / X11 + xvfb，不能拿本机恒 1 当绿。
 *
 * 证据边界：4.6 真头里这些 API 全在（gtkwindow.h / gdktoplevel.h /
 * gtkwidget.h），但本机真跑的是 4.24.1 / Quartz；minimized 位、全屏回落、
 * Wayland 下的窗口位置都不由本机证明。
 *
 * P6-6 本片**不碰**下面 15 条窗口 ABI（position / screen_* / titlebar_style /
 * drag_band / traffic_light / live_resize / 各类 probe）：GTK4 4.6 没有
 * gtk_window_move / gdk_monitor_get_workarea，红绿灯与拖动带是 mac/Win32
 * 专属。更关键的是它们多数是**打包坐标的 getter**，契约要求兜底而不是错误码
 * （adapter.h:214-217 明写 0 尺寸会让 Window::center 把窗口堆到左上角），
 * 逐条改成 -3 类缺席码会直接破坏 Core 摆位。这 15 条的口径在下方 P6-7 段
 * 落地：3 条 screen_* 用 GdkMonitor 整屏 geometry 真实现，12 条按契约空操作 /
 * 兜底常量（2026-11-10）。
 * ========================================================================= */

/* 内部帮手一律 static：生成器只把**非 static** 的 moonui_* 定义认作 ABI 符号。
 * 只认我们自己登记过的窗口——外面随手造的 GtkWindow 不归这条 ABI 管。 */
static GtkWidget *moonui_p66_win(moonui_ptr w) {
  GtkWidget *win = (GtkWidget *)(uintptr_t)w;
  if (win == NULL || moonui_win_slot_of(win) == NULL) return NULL;
  return win;
}

/* 客户区最小尺寸（§12），物理像素；width/height <= 0 = 清掉限制。
 * GTK4 没有「窗口级最小尺寸」这个独立开关，唯一对位是 widget 的 size
 * request，单位是**逻辑点**，所以按 set_content_size 同一套 scale 换算
 * （prelude 的 moonui_scale_of，T241 已把 NULL 与 display 口径统一）。
 * 与 mac 的 contentMinSize / Win32 的 ptMinTrackSize 的差别：GTK4 把
 * headerbar 也算在 window widget 里，所以这里的下限含标题栏那一行；
 * 契约要的是客户区，这个差在装了菜单栏的窗口上会多一行，如实留着。 */
void moonui_native_window_set_min_size(moonui_ptr w, int width, int height) {
  GtkWidget *win = moonui_p66_win(w);
  int scale, wpt, hpt;
  if (win == NULL) return;
  scale = moonui_scale_of(win);
  wpt = width <= 0 ? -1 : (int)llround((double)width / scale);
  hpt = height <= 0 ? -1 : (int)llround((double)height / scale);
  gtk_widget_set_size_request(win, wpt, hpt);
}

/* 读回最小尺寸，打包 (width, height)，物理像素。GTK 用 -1 表示无限制，
 * 契约用 0，两者在这里对齐。 */
int64_t moonui_native_window_min_size(moonui_ptr w) {
  GtkWidget *win = moonui_p66_win(w);
  int mw = -1, mh = -1, scale;
  if (win == NULL) return moonui_pack2(0, 0);
  gtk_widget_get_size_request(win, &mw, &mh);
  scale = moonui_scale_of(win);
  if (mw < 0) mw = 0;
  if (mh < 0) mh = 0;
  return moonui_pack2((int)llround((double)mw * scale),
                      (int)llround((double)mh * scale));
}

void moonui_native_window_set_resizable(moonui_ptr w, int resizable) {
  GtkWidget *win = moonui_p66_win(w);
  if (win != NULL) gtk_window_set_resizable(GTK_WINDOW(win), resizable != 0);
}

void moonui_native_window_set_fullscreen(moonui_ptr w, int fullscreen) {
  GtkWidget *win = moonui_p66_win(w);
  if (win == NULL) return;
  if (fullscreen) gtk_window_fullscreen(GTK_WINDOW(win));
  else gtk_window_unfullscreen(GTK_WINDOW(win));
}

void moonui_native_window_set_minimized(moonui_ptr w, int minimized) {
  GtkWidget *win = moonui_p66_win(w);
  if (win == NULL) return;
  if (minimized) gtk_window_minimize(GTK_WINDOW(win));
  else gtk_window_unminimize(GTK_WINDOW(win));
}

void moonui_native_window_set_maximized(moonui_ptr w, int maximized) {
  GtkWidget *win = moonui_p66_win(w);
  if (win == NULL) return;
  if (maximized) gtk_window_maximize(GTK_WINDOW(win));
  else gtk_window_unmaximize(GTK_WINDOW(win));
}

/* bit0 = 最小化、bit1 = 最大化（adapter.h:1931，与 mac/Win 半同位）。
 * GTK4 4.6 没有 gtk_window_is_minimized，最小化那一位只能读 GdkToplevel
 * 的 state（gdktoplevel.h:107）；未上屏时 surface 为 NULL，按「没最小化」兜底。
 * 最大化用 gtk_window_is_maximized（探针真往返验过）。 */
int moonui_native_window_state(moonui_ptr w) {
  GtkWidget *win = moonui_p66_win(w);
  GdkSurface *surf;
  int bits = 0;
  if (win == NULL) return 0;
  surf = gtk_native_get_surface(GTK_NATIVE(win));
  if (surf != NULL &&
      (gdk_toplevel_get_state(GDK_TOPLEVEL(surf)) & GDK_TOPLEVEL_STATE_MINIMIZED) != 0) {
    bits |= 1;
  }
  if (gtk_window_is_maximized(GTK_WINDOW(win))) bits |= 2;
  return bits;
}

/* 焦点探针（T210）：GTK4 的对位是 gtk_window_is_active。
 * 找不到窗口回 -1（契约），别把「没这只窗」报成「不是 key」。 */
int moonui_native_window_is_key(moonui_ptr w) {
  GtkWidget *win = moonui_p66_win(w);
  if (win == NULL) return -1;
  return gtk_window_is_active(GTK_WINDOW(win)) ? 1 : 0;
}

/* 等价于「用户点了标题匹配窗口的关闭按钮」。0 = 已投递、-1 编码失败、
 * -2 找不到窗口（adapter.h:1340-1343）。只在登记表里按标题找，与
 * focus_gtk.inc 的找窗同一口径。
 * 与 Win32 PostMessage(WM_CLOSE) 的差别：gtk_window_close() 是**当场**发
 * close-request（同步走我们的 on_close_request 回调），不是「之后事件循环
 * 才处理」；Core 只用返回码判断有没有找到窗口，这个时序差如实留着。 */
int moonui_native_request_window_close(const char *title, int title_len) {
  char *dup = moonui_dup(title, title_len);
  int i;
  if (dup == NULL) return -1;
  for (i = 0; i < MOONUI_WIN_SLOTS; ++i) {
    MoonuiWinSlot *s = &moonui_wins[i];
    const char *t;
    if (s->win == NULL) continue;
    t = gtk_window_get_title(GTK_WINDOW(s->win));
    if (t != NULL && strcmp(t, dup) == 0) {
      free(dup);
      gtk_window_close(GTK_WINDOW(s->win));
      return 0;
    }
  }
  free(dup);
  return -2;
}

/* =========================================================================
 * T235 P6-7：窗口几何与平台专属读数的口径（第十二片续）
 *
 * 15 条窗口 ABI 在 P6-6 之后还剩这些。它们分成两半：
 *   ① **真实现**（3 条）：`screen_work_area` / `window_screen_origin` /
 *      `window_screen_size`。GDK4 没有 workarea 读口，用 GdkMonitor 的**整屏
 *      geometry** 兜底（任务栏/Dock 不扣除，已知边界），保证 `Window::center`
 *      在多屏上至少拿到非 0 的可用矩形，而不是把窗口堆到左上角
 *      （adapter.h:214-217）。
 *   ② **如实不接**（12 条）：GTK4 没有窗口位置读写、没有拖动带、没有红绿灯、
 *      没有 live-resize 会话通知，这些是 mac/Win32 的窗口管理概念。按契约给
 *      空操作或兜底常量，**不**返回 -3 类缺席码——它们多数是打包坐标/位标志
 *      的 getter，错误码会被 Core 当成几何或状态用。
 *
 * 坐标口径：GdkMonitor 的 geometry 是**逻辑点**，ABI 要物理像素，所以乘该
 * monitor 的 scale factor。混合 DPI 下「monitor 局部逻辑坐标 × 该屏 scale」
 * 是近似（GDK 没有跨屏统一的物理坐标口径），如实留在注释里。
 * 窗口位置 `position()` 在 Linux 恒 (0,0)（GTK4 无读口），所以
 * `screen_origin` 与 `Window::center` 的配合是「同一后端内自洽」：origin/size
 * 给摆位算点，算完再交给同后端的 set_position（那一条在 Linux 是空操作）。
 * ========================================================================= */

/* monitor 的分数缩放真值：125% 报 1.25，整数 API 会取整成 2。
 * gdk_monitor_get_scale 是 4.14 的接口；仓库最低口径是 4.6（见
 * adapter_native_gtk.c 的 GDK_VERSION_MIN_REQUIRED 段注），老 GTK 回落整数
 * API——没有分数缩放协议的合成器上，整数读数在那个语境里本来就成立。 */
static double moonui_monitor_scale_frac(GdkMonitor *m) {
#if GTK_CHECK_VERSION(4, 14, 0)
  /* 上面这行编译闸保证只在 4.14+ 才引用这个符号；MIN_REQUIRED=4.6 的口径
   * 下编译器仍会刷弃用警告，这里局部压掉（老版本走 #else 的整数 API）。 */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
  double s = gdk_monitor_get_scale(m);
#pragma GCC diagnostic pop
  if (s > 0) return s;
  return 1.0;
#else
  int s = gdk_monitor_get_scale_factor(m);
  return s > 0 ? (double)s : 1.0;
#endif
}

/* 窗口所在 monitor 的整屏 geometry（逻辑点）与该屏 scale（分数，125% 报
 * 1.25 而不是整数 API 取整出的 2—— GDK 的 scale_factor 是 int，Wayland
 * 分数缩放下会向上取整，× 几何得到的"物理像素"凭空多出 60%，抓屏整条链
 * 的目标面因此被放大，portal 图只填得满左上角）。 */
static void moonui_p67_monitor_geometry(GtkWidget *win, GdkRectangle *geo,
                                        double *scale) {
  GdkDisplay *d = NULL;
  GdkMonitor *m = NULL;
  int full_ref = 0;
  geo->x = 0;
  geo->y = 0;
  geo->width = 0;
  geo->height = 0;
  *scale = 1.0;
  if (win != NULL) {
    GdkSurface *surf = gtk_native_get_surface(GTK_NATIVE(win));
    if (surf != NULL) {
      d = gdk_surface_get_display(surf);
      if (d == NULL) d = gdk_display_get_default();
      if (d != NULL) m = gdk_display_get_monitor_at_surface(d, surf);
      /* transfer none：不做 unref。 */
    }
  }
  if (m == NULL) {
    if (d == NULL) {
      d = win != NULL ? gtk_widget_get_display(win) : gdk_display_get_default();
    }
    if (d != NULL) {
      GListModel *mons = gdk_display_get_monitors(d);
      if (mons != NULL && g_list_model_get_n_items(mons) > 0) {
        /* transfer full：下面读完要 unref，否则每次 center 漏一块 monitor。 */
        m = (GdkMonitor *)g_list_model_get_item(mons, 0);
        full_ref = 1;
      }
    }
  }
  if (m != NULL) {
    gdk_monitor_get_geometry(m, geo);
    /* 分数缩放真值（GTK 4.14+），整数 API 会把 1.25 取整成 2。 */
    *scale = moonui_monitor_scale_frac(m);
    if (*scale <= 0) *scale = 1.0;
    if (full_ref) g_object_unref(m);
  }
}

/* 当前窗口所在屏（没有窗口就用 monitor 列表首项），transfer-full。
 * GDK4 没有 primary monitor 概念，与 moonui_p67_monitor_geometry 同一条
 * 口径：先按窗口实际所在屏取，取不到再退列表首项。 */
static GdkMonitor *moonui_p67_current_monitor(void) {
  GdkDisplay *d = NULL;
  GdkMonitor *m = NULL;
  GList *wins, *l;

  wins = gtk_window_list_toplevels();
  for (l = wins; l != NULL; l = l->next) {
    GtkWidget *w = GTK_WIDGET(l->data);
    GdkSurface *s = gtk_native_get_surface(GTK_NATIVE(w));
    if (s != NULL) {
      d = gdk_surface_get_display(s);
      if (d != NULL) m = gdk_display_get_monitor_at_surface(d, s);
      if (m != NULL) break;
    }
  }
  g_list_free(wins);
  if (m == NULL) {
    if (d == NULL) d = gdk_display_get_default();
    if (d != NULL) {
      GListModel *mons = gdk_display_get_monitors(d);
      if (mons != NULL && g_list_model_get_n_items(mons) > 0) {
        m = (GdkMonitor *)g_list_model_get_item(mons, 0);
      }
    }
  }
  return m;
}

/* `T504`：当前窗口所在屏的刷新率（Hz）。GDK 的读数单位是**毫赫兹**
 * （`gdk_monitor_get_refresh_rate` 文档口径），除以 1000 四舍五入；取不到
 * 或虚拟显示器给出 1 mHz 这类无效值时返回 0（"不知道"），由调用方退回
 * 只按 max_fps 排帧——不猜 60。 */
int moonui_native_display_refresh_hz(void) {
  GdkMonitor *m = moonui_p67_current_monitor();
  int mhz, hz;
  if (m == NULL) return 0;
  mhz = gdk_monitor_get_refresh_rate(m);
  g_object_unref(m);
  if (mhz <= 1) return 0;
  hz = (mhz + 500) / 1000;
  return hz > 1 ? hz : 0;
}

/* 主屏整屏尺寸，打包 (width, height)，物理像素。
 * 主屏 = monitor 列表首项（GDK4 没有 primary monitor 的概念，与
 * moonui_display_scale 同一条理由）。**不减任务栏**：GDK4 没有 workarea
 * 读口，这是已知边界，不拿猜测（例如减一个固定高度）冒充真实可用区。 */
int64_t moonui_native_screen_work_area(void) {
  GdkRectangle geo;
  double scale;
  moonui_p67_monitor_geometry(NULL, &geo, &scale);
  return moonui_pack2((int)(geo.width * scale + 0.5),
                      (int)(geo.height * scale + 0.5));
}

/* 显示器枚举（`T440`）：布局见 adapter.h 的 `moonui_native_display_list`
 * 段注。GDK4 的 monitor geometry 本来就是点（逻辑坐标）、同一桌面点空间；
 * `scale_factor` 是该屏缩放整数倍。`is_main` 取列表首项——GDK4 没有
 * primary monitor 概念，与 `moonui_display_scale` / `screen_bounds` 同一条
 * 口径（已知边界，不是缺席：几何与缩放都是真读数）。 */
moonbit_bytes_t moonui_native_display_list(void) {
  GdkDisplay *d;
  GListModel *mons;
  guint n = 0;
  guint i;
  moonbit_bytes_t out;
  int at = 0;
  d = gdk_display_get_default();
  if (d == NULL) return moonbit_make_bytes(0, 0);
  mons = gdk_display_get_monitors(d);
  if (mons == NULL) return moonbit_make_bytes(0, 0);
  n = g_list_model_get_n_items(mons);
  if (n == 0) return moonbit_make_bytes(0, 0);
  out = moonbit_make_bytes((int)(4 + n * 24), 0);
{
#define MWRITE32(v)                                                            \
  do {                                                                         \
    int32_t _v = (int32_t)(v);                                                 \
    out[at + 0] = (uint8_t)(_v & 0xFF);                                        \
    out[at + 1] = (uint8_t)((_v >> 8) & 0xFF);                                 \
    out[at + 2] = (uint8_t)((_v >> 16) & 0xFF);                                \
    out[at + 3] = (uint8_t)((_v >> 24) & 0xFF);                                \
    at += 4;                                                                   \
  } while (0)
  MWRITE32((int32_t)n);
  for (i = 0; i < n; i++) {
    GdkMonitor *m = (GdkMonitor *)g_list_model_get_item(mons, i);
    GdkRectangle geo;
    if (m == NULL) {
      /* 取不到就当一块 1×1 的零屏不如直接跳过：条目数会与 count 不符，
       * 读端按 count 严格解析就会判整包无效（见 ffi.mbt 的解析器）。 */
      MWRITE32(0);
      MWRITE32(0);
      MWRITE32(0);
      MWRITE32(0);
      MWRITE32(1000);
      MWRITE32(0);
      continue;
    }
    gdk_monitor_get_geometry(m, &geo);
    /* 分数缩放真值（GTK 4.14+），按 per-mille 上报：125% → 1250。
     * 整数 API gdk_monitor_get_scale_factor 会把 1.25 取整成 2。 */
    {
      double fs = moonui_monitor_scale_frac(m);
      if (fs <= 0) fs = 1.0;
      MWRITE32(geo.x);
      MWRITE32(geo.y);
      MWRITE32(geo.width);
      MWRITE32(geo.height);
      MWRITE32((int32_t)(fs * 1000.0 + 0.5));
      MWRITE32(i == 0 ? 1 : 0);
    }
    g_object_unref(m);
  }
#undef MWRITE32
}
  return out;
}

/* 整块屏（含任务栏/Dock）的物理像素（`T432`）。Linux 这条本来就整屏量
 * （P6-7 的已知边界：任务栏不扣除），所以和 screen_work_area 同值——三端里
 * 只有 mac / Windows 上两条会不一样。别图省事写成转发 work_area：哪天有人
 * 按"工作区"该有的语义把那边扣掉面板，这条会跟着悄悄少一条。 */
int64_t moonui_native_screen_bounds(void) {
  GdkRectangle geo;
  double scale;
  moonui_p67_monitor_geometry(NULL, &geo, &scale);
  return moonui_pack2((int)(geo.width * scale + 0.5),
                      (int)(geo.height * scale + 0.5));
}

/* 工作区相对整块屏的偏移（`T432`）。这条在 Linux 上恒 (0,0)：GDK4 没有
 * workarea 读口，`screen_work_area` 报的就是整屏 geometry（P6-7 的已知边界），
 * 两者同源，偏移自然为零。真机上 compositor 要扣面板也不会反映到这里——这是
 * 与 screen_work_area 同一条已知边界，不是新的。 */
int64_t moonui_native_screen_work_area_origin(void) {
  return moonui_pack2(0, 0);
}

/* 窗口当下所在那块屏的左上角，打包 (x, y)，物理像素。
 * 窗口未上屏 / 查不到 / 句柄不认识 → 主屏（和 screen_work_area 同值），
 * 与 adapter.h 的兜底口径一致。 */
int64_t moonui_native_window_screen_origin(moonui_ptr w) {
  GtkWidget *win = moonui_p66_win(w);
  GdkRectangle geo;
  double scale;
  moonui_p67_monitor_geometry(win, &geo, &scale);
  return moonui_pack2((int)(geo.x * scale + 0.5), (int)(geo.y * scale + 0.5));
}

/* 窗口所在那块屏的整屏尺寸，打包 (width, height)，物理像素；兜底同 origin。 */
int64_t moonui_native_window_screen_size(moonui_ptr w) {
  GtkWidget *win = moonui_p66_win(w);
  GdkRectangle geo;
  double scale;
  moonui_p67_monitor_geometry(win, &geo, &scale);
  return moonui_pack2((int)(geo.width * scale + 0.5),
                      (int)(geo.height * scale + 0.5));
}

/* 当下是不是在用户拖拽改尺寸的会话里。GTK4 把交互式 resize 交给合成器，
 * 客户端没有 inLiveResize 的对位，恒 0（程序化改尺寸本来也不算，Core 的
 * set_size 自己当场重排）。 */
int moonui_native_window_in_live_resize(moonui_ptr w) {
  (void)w;
  return 0;
}

/* KWin 窗口控制（`T497`）：定义在本文件末尾「KWin 窗口控制」段。先用后定义，
 * 这里只声明。 */
/* 桌面探测（`T496`）：定义在「KWin 窗口控制」段，窗口枚举也要用。 */
static int moonui_kwin_enabled(void);

static void moonui_kwin_ctl_set_position(GtkWidget *win, int px, int py);
static void moonui_kwin_ctl_set_level(GtkWidget *win, int level);
static int moonui_kwin_ctl_get_position(GtkWidget *win, int *px, int *py);
static int moonui_kwin_ctl_window_at(int px, int py, char *out, int cap);
static int moonui_kwin_ctl_is_excluded_window(moonui_ptr w);

/* 窗口外层左上角摆位（物理像素，adapter.h 口径）。
 * GTK4 4.6 已没有 gtk_window_move（4.0 起移除），Wayland 也不给客户端摆位入口；
 * 但在 KDE 上合成器有官方旁路——KWin 脚本能写 `frameGeometry`（2026-12-05 实测
 * 会真搬窗）。这里把目标记进本窗待办，等窗口真上屏（map）后由一次性脚本落实；
 * 非 KDE 桌面脚本不可用，退回原来的空操作，不谎报成功。 */
void moonui_native_window_set_position(moonui_ptr w, int x, int y) {
  GtkWidget *win = moonui_p66_win(w);
  if (win == NULL) return;
  moonui_kwin_ctl_set_position(win, x, y);
}

/* 窗口层级：0 普通 / 1 浮动 / 2 屏保级（与 mac/Win32 同码）。
 * KDE 上 0/1 写 KWin 的 `keepAbove`；2 再加 `excludeFromCapture`——覆盖窗与
 * 录屏 HUD 不该被 KWin 的 ScreenShot2 抓进去（`T499`）。非 KDE 仍是空操作。 */
void moonui_native_window_set_level(moonui_ptr w, int level) {
  GtkWidget *win = moonui_p66_win(w);
  if (win == NULL) return;
  moonui_kwin_ctl_set_level(win, level);
}

/* 交互式搬窗（T462 修复）。GTK4 没有 gtk_window_move、Wayland 也没有客户端
 * 摆位的入口，但有一条「把这一击交给合成器拖动」的公开路径：
 * gdk_toplevel_begin_move（X11 走 _NET_WM_MOVERESIZE，Wayland 走
 * xdg_toplevel.move）。它接管到松手，正是拖动贴图窗要的手感。
 *
 * 设备 / 按钮 / 时间戳 / 坐标都取 moonui_click_pressed 记下的那一颗（信号早已
 * 返回，get_current_event 拿不到）。只在左键按下之后、松手之前有效；窗口对不
 * 上或还没按过键就返 0，让 Core 退回逐帧路径（那条在 Linux 上是空操作）。 */
int moonui_native_window_begin_move(moonui_ptr w) {
  GtkWidget *win = moonui_p66_win(w);
  GdkSurface *surf;
  if (win == NULL || moonui_press_win != win || moonui_press_device == NULL) {
    return 0;
  }
  surf = gtk_native_get_surface(GTK_NATIVE(win));
  if (surf == NULL || !GDK_IS_TOPLEVEL(surf)) {
    return 0;
  }
  gdk_toplevel_begin_move(GDK_TOPLEVEL(surf), moonui_press_device,
                          (int)moonui_press_button, moonui_press_x,
                          moonui_press_y, moonui_press_time);
  return 1;
}

/* 读窗口位置（物理像素）。KDE 上从 KWin 的 `frameGeometry` 真读（逻辑坐标 ×
 * 主屏分数缩放）；读不到（非 KDE / 窗口未上屏 / 脚本没回）时退回本窗最近一次
 * `set_position` 的目标值，再没有就 (0,0)——与旧口径的兜底一致。 */
int64_t moonui_native_window_position(moonui_ptr w) {
  GtkWidget *win = moonui_p66_win(w);
  int x = 0;
  int y = 0;
  if (win != NULL && moonui_kwin_ctl_get_position(win, &x, &y)) {
    return moonui_pack2(x, y);
  }
  return moonui_pack2(0, 0);
}

/* 测试缝：模拟 WindowServer 把窗挪走、AppKit 没通知的中间态——mac 专属。
 * Linux 的窗口移动由合成器直接完成，没有这个中间态，空操作。 */
void moonui_native_window_move_external(moonui_ptr w, int x, int y) {
  (void)w;
  (void)x;
  (void)y;
}

/* 测试缝：喂一拍合成拖动（mac 方案 B）。Linux 没有可读的拖动期位置，
 * 空操作。 */
void moonui_native_window_drag_step(moonui_ptr w, int x, int y) {
  (void)w;
  (void)x;
  (void)y;
}

/* 标题栏样式（沉浸式 = 内容铺满 + 标题栏透明 + 隐藏标题文字）。GTK4 4.6
 * 没有按窗口控制这三条的 API：标题栏由 CSD 主题/合成器决定，客户端只能
 * 整只开关装饰（gtk_window_set_decorated），语义对不上，所以空操作。 */
void moonui_native_window_set_titlebar_style(moonui_ptr w, int immersive) {
  (void)w;
  (void)immersive;
}

/* 读回标题栏样式位。setter 是空操作，恒非沉浸（0）；
 * 契约的三位置 1 只属于 mac/Win32。 */
int moonui_native_window_titlebar_style(moonui_ptr w) {
  (void)w;
  return 0;
}

/* 窗口无边框（`T435`）：摘掉 GTK 的 CSD（标题栏 / 装饰 / 阴影）。这是 GTK4
 * 里唯一"客户端说了算"的那一层。Wayland 下**位置**仍不归客户端（协议没有
 * 入口，见上面 set_position），要把窗铺满整块输出得走 fullscreen——那一步
 * 由调用方自己决定，这条 ABI 不替它做（否则贴图那种小窗也会被铺满）。 */
void moonui_native_window_set_frameless(moonui_ptr w, int frameless) {
  GtkWidget *win = moonui_p66_win(w);
  if (win == NULL) return;
  gtk_window_set_decorated(GTK_WINDOW(win), frameless ? FALSE : TRUE);
}

/* 读回无边框四位（adapter.h 有完整口径）。GTK4 没有读 CSD 阴影的公开入口：
 * 没有装饰就没有阴影，bit1 按 bit0 同值报告（是同一个因）；客户区铺满整窗
 * 也归同一个开关——decorated=FALSE 时 GtkWindow 不再给内容让出标题栏。
 * bit3（能成为 keyWindow）恒 1：GTK 的窗本来就能被激活。 */
int moonui_native_window_frameless(moonui_ptr w) {
  int bits = 0;
  GtkWidget *win = moonui_p66_win(w);
  if (win == NULL) return -1;
  if (!gtk_window_get_decorated(GTK_WINDOW(win))) bits |= 1;
  if (bits & 1) bits |= 2 | 4;
  bits |= 8;
  return bits;
}

/* `T437`：Wayland/X11 的窗口移动归合成器（X11 走 WWM 移动、Wayland 走
 * super+拖或 CSD 拄），客户端既没有"禁止用户拖动"的入口也没有读数。无装饰
 * 窗没有 CSD 拄、系统平铺手势也不存在（那是 macOS 15+ / Win11 的东西）——
 * setter 空操作、getter 恒 0（系统手势本就拖不动），与 Win32 同口径。
 * 真正按住 super+拖能不能拖，只能真机验。 */
void moonui_native_window_set_movable(moonui_ptr w, int movable) {
  (void)w;
  (void)movable;
}

int moonui_native_window_movable(moonui_ptr w) {
  (void)w;
  return 0;
}

/* `T437` 判据缝恒 1 桩：无边框否决档是 mac 独有（ReplayKit 塞 Resizable 的
 * 根因在那边），GTK 半的窗口缩放归合成器/CSD。见 adapter.h 的段注。 */
int moonui_native_window_should_resize(moonui_ptr w, int width, int height) {
  (void)w;
  (void)width;
  (void)height;
  return 1;
}

/* 自绘顶条的拖动带高度。那是 Win32 的 WM_NCHITTEST / mac 的
 * movableByWindowBackground 概念；GTK4 的窗口拖动由合成器按 CSD 决定，
 * 空操作。 */
void moonui_native_window_set_drag_band(moonui_ptr w, int height) {
  (void)w;
  (void)height;
}

/* 读回拖动带高度：没有这个概念，恒 0。 */
int moonui_native_window_drag_band(moonui_ptr w) {
  (void)w;
  return 0;
}

/* 整窗拖动探针的两位（isMovableByWindowBackground / mouseDownCanMoveWindow）
 * 都是 AppKit 概念，Win32 半同样恒 0；Linux 保留 -1 = 找不到窗口的契约。 */
int64_t moonui_native_window_movable_probe(moonui_ptr w) {
  if (moonui_p66_win(w) == NULL) return -1;
  return 0;
}

/* 红绿灯位置。GTK4 的窗口控制按钮由 CSD 主题摆放，没有按窗口挪红绿灯的
 * API；空操作。 */
void moonui_native_window_set_traffic_light_position(moonui_ptr w, int x,
                                                     int y) {
  (void)w;
  (void)x;
  (void)y;
}

/* 读回红绿灯位置：没有红绿灯，恒 (0,0)（与 Windows 半同口径）。 */
int64_t moonui_native_window_traffic_light_position(moonui_ptr w) {
  (void)w;
  return moonui_pack2(0, 0);
}

/* =========================================================================
 * T295：窗口圆角（开关 + 半径）
 *
 * 给 window 节点下发 border-radius，GTK4 就用 rounded clip 裁**整个窗口**的
 * 绘制——四个角都变透明，**包括底下两个角**。
 *
 * 实证（2026-11-16，/tmp 探针 + 截图，裸 gtk_window_new()、titlebar 恒 NULL）：
 *   - X11（Xvfb 截图）：对照四角都是 (224,32,32)，加 `window { border-radius:
 *     12px }` 后四角全变 (0,0,0)、底边中点仍红，红像素 86109 → 86015。
 *   - Wayland（weston 15 的 x11 backend 截图，抓的是真合成结果）：四角非红、
 *     底边中点仍红。
 * 所以**不需要** libadwaita、不需要 AdwWindow、不需要 set_decorated(FALSE)
 * 改成自绘——GTK4 自己就会拿 window 节点的圆角裁绘制。CSS 长度单位是物理
 * 像素，上层（native-common）已按该窗缩放换过物理值再送来。
 *
 * per-window 一份 provider：与 theme_gtk.inc 的 moonui-gtk-style 同一套引用
 * 账（display 持一份、我们持一份，窗口 finalize 时先 remove 再 unref）。
 * class 名带窗口地址的十六进制——两个窗口的半径不同也不能互相串，那是
 * T110 记过的老课。半径千分比，-1 = 关（摘 class，回到系统默认轮廓）。
 * ========================================================================= */

typedef struct {
  GtkCssProvider *provider;
  GdkDisplay *display;
  int attached;
  int radius_pm; /* -1 = 关 */
  char cls[48];  /* moonui-cr-<十六进制地址> */
} MoonuiWinCorners;

static void moonui_gtk_win_corners_free(gpointer data) {
  MoonuiWinCorners *c = (MoonuiWinCorners *)data;
  if (c == NULL) return;
  if (c->provider != NULL) {
    GdkDisplay *now = gdk_display_get_default();
    if (c->attached && now != NULL && now == c->display) {
      gtk_style_context_remove_provider_for_display(
          now, GTK_STYLE_PROVIDER(c->provider));
    }
    g_object_unref(c->provider);
  }
  free(c);
}

static void moonui_gtk_win_corners_class(char *out, int cap, GtkWidget *win) {
  static const char hex[] = "0123456789abcdef";
  unsigned long long v = (unsigned long long)(uintptr_t)win;
  char buf[20];
  int i = 0, j;
  memcpy(out, "moonui-cr-", 10);
  j = 10;
  if (v == 0) buf[i++] = '0';
  while (v > 0 && i < (int)sizeof(buf)) {
    buf[i++] = hex[v & 0xFULL];
    v >>= 4;
  }
  while (i > 0 && j < cap - 1) out[j++] = buf[--i];
  out[j < cap ? j : cap - 1] = '\0';
}

static void moonui_gtk_win_corners_css(MoonuiMenuText *t, const char *cls,
                                       int radius_pm) {
  moonui_menu_text_put(t, "window.");
  moonui_menu_text_put(t, cls);
  moonui_menu_text_put(t, " { border-radius: ");
  moonui_menu_text_put_permille(t, radius_pm);
  moonui_menu_text_put(t, "px; }\n");
}

static void moonui_gtk_win_corners_set(GtkWidget *win, int radius_pm) {
  MoonuiWinCorners *c;
  GdkDisplay *d;
  MoonuiMenuText text = {0};
  c = (MoonuiWinCorners *)g_object_get_data(G_OBJECT(win), "moonui-win-corners");
  if (radius_pm < 0) {
    /* 关：摘 class、把这份 CSS 清掉，窗口回到主题默认的轮廓。provider 留着，
     * 下一次设半径能复用，不用再来回挂 display。 */
    if (c != NULL) {
      gtk_widget_remove_css_class(win, c->cls);
      gtk_css_provider_load_from_data(c->provider, "", 0);
      c->radius_pm = -1;
    }
    return;
  }
  d = gdk_display_get_default();
  if (d == NULL) return; /* 还没 init：不是失败 */
  if (c == NULL) {
    c = (MoonuiWinCorners *)calloc(1, sizeof(*c));
    if (c == NULL) return;
    c->radius_pm = -1;
    moonui_gtk_win_corners_class(c->cls, (int)sizeof(c->cls), win);
  }
  if (c->provider == NULL) {
    c->provider = gtk_css_provider_new();
    if (c->provider == NULL) return;
    c->display = d;
    gtk_style_context_add_provider_for_display(
        d, GTK_STYLE_PROVIDER(c->provider),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    c->attached = 1;
    gtk_widget_add_css_class(win, c->cls);
    /* 窗口 finalize 时自动摘 provider（theme_gtk.inc 同一手法）。 */
    g_object_set_data_full(G_OBJECT(win), "moonui-win-corners", c,
                           moonui_gtk_win_corners_free);
  }
  c->radius_pm = radius_pm;
  moonui_gtk_win_corners_css(&text, c->cls, radius_pm);
  gtk_css_provider_load_from_data(c->provider, text.p, (gssize)text.len);
  free(text.p);
}

/* 四角圆角半径，千分比物理像素；-1 = 关（系统默认轮廓）。 */
void moonui_native_window_set_corner_radius(moonui_ptr w, int radius_pm) {
  GtkWidget *win = moonui_p66_win(w);
  if (win == NULL) return;
  moonui_gtk_win_corners_set(win, radius_pm);
}

/* 窗口透明底（`T464`）：GTK4 的窗口底是主题 CSS 画在窗口上的（`window {
 * background-color: ... }`），自绘面本身透明——把挂在这扇窗上那个 class 的
 * 窗口底改成 transparent，自绘圆角外的四角就透出桌面。与圆角那条一样挂
 * display 级 provider，窗口 finalize 时自动摘。
 *
 * 边界：需要合成器。没有合成器的裸 X11 会话里透明像素会露出根窗口底色
 * （与 set_corner_radius 的底角透明同一条边界，见 adapter.h）。 */
typedef struct {
  GtkCssProvider *provider;
  int on;
} MoonuiWinTransparent;

static void moonui_gtk_win_transparent_free(gpointer p) {
  MoonuiWinTransparent *t = (MoonuiWinTransparent *)p;
  if (t == NULL) return;
  if (t->provider != NULL) {
    g_object_unref(t->provider);
  }
  free(t);
}

int moonui_native_window_set_transparent(moonui_ptr w, int on) {
  GtkWidget *win = moonui_p66_win(w);
  MoonuiWinTransparent *t;
  GdkDisplay *d;
  if (win == NULL) return -1;
  t = (MoonuiWinTransparent *)g_object_get_data(G_OBJECT(win),
                                                "moonui-win-transparent");
  if (!on) {
    if (t != NULL) {
      gtk_widget_remove_css_class(win, "moonui-win-transparent");
      t->on = 0;
    }
    return 1;
  }
  d = gdk_display_get_default();
  if (d == NULL) return 0; /* 还没 init：不是失败，但也没装上 */
  if (t == NULL) {
    t = (MoonuiWinTransparent *)calloc(1, sizeof(*t));
    if (t == NULL) return 0;
    t->provider = gtk_css_provider_new();
    if (t->provider == NULL) {
      free(t);
      return 0;
    }
    gtk_css_provider_load_from_data(
        t->provider,
        "window.moonui-win-transparent { background-color: transparent;"
        " background-image: none; }",
        -1);
    gtk_style_context_add_provider_for_display(
        d, GTK_STYLE_PROVIDER(t->provider),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_set_data_full(G_OBJECT(win), "moonui-win-transparent", t,
                           moonui_gtk_win_transparent_free);
  }
  t->on = 1;
  gtk_widget_add_css_class(win, "moonui-win-transparent");
  return 1;
}

/* 读回半径（千分比），-1 = 关。找不到窗口也是 -1。 */
int moonui_native_window_corner_radius(moonui_ptr w) {
  GtkWidget *win = moonui_p66_win(w);
  MoonuiWinCorners *c;
  if (win == NULL) return -1;
  c = (MoonuiWinCorners *)g_object_get_data(G_OBJECT(win), "moonui-win-corners");
  return c == NULL ? -1 : c->radius_pm;
}

/* ---- KWin 窗口枚举（`T436` 悬停框选的 Linux/Wayland 半）----
 *
 * Wayland 协议不允许普通客户端枚举其他窗口的几何（安全模型），这条路在
 * mac（CGWindowList）/ Windows（EnumWindows）上现成、在 Wayland 上不存在。
 * KDE 的合成器给了一条官方旁路：KWin 脚本 API 在合成器进程里能拿到全部
 * 窗口的几何，经 D-Bus 回传给本进程。零新依赖（GDBus 已随 GTK 链入）。
 *
 * 结构：
 *   1. 本进程在 session bus 上认领名字 org.moonshot.KWinBridge，挂一个
 *      org.moonshot.Bridge 对象收 KWin 脚本的 Report 回传；
 *   2. 每次枚举：把一段一次性 KWin 脚本写到 /tmp，loadScript + start；
 *      脚本遍历 workspace 的窗，逐窗 callDBus 回传（x,y,w,h,标题,pid），
 *      全部回传后发 Done；
 *   3. 回传结果落进缓存，下一次枚举调用时把**上一轮**缓存打包返回——
 *      调用方按 250ms 节流轮询，一轮延迟无感。
 *
 * 非 KDE / KWin 不在：loadScript 报错即返回空包，与缺席语义一致。
 * 坐标口径按实测（2026-12-05，Plasma 6 / 125% 分数缩放）：KWin 脚本的
 * frameGeometry 是**逻辑坐标**、全局原点（整屏窗报 1536×864），打包时按
 * 主屏分数缩放换成物理像素，与 adapter.h 的窗口列表契约一致。 */
#include <unistd.h>
#include <stdio.h>

static GDBusConnection *moonui_kwin_conn = NULL;
static guint moonui_kwin_own_id = 0;
static int moonui_kwin_script_id = -1;
static int moonui_kwin_pid = 0;

#define MOONUI_KWIN_MAX 256
typedef struct MoonuiKWinRect {
  int x, y, w, h, pid;
  char title[256];
} MoonuiKWinRect;
static MoonuiKWinRect moonui_kwin_cache[MOONUI_KWIN_MAX];
static int moonui_kwin_n = 0;
static int moonui_kwin_done = 1;

/* `T497` 控制脚本的同步回传（读位置 / 按点找窗）。与枚举的 Report 分开：
 * 枚举是"上一轮缓存、这一轮刷新"的异步流，控制是"发一轮、等这一轮"的同步
 * 往返，两者共用一只对象但不能共用 done 标志。 */
typedef struct MoonuiKWinCtrlReply {
  int done;
  int found;
  int x, y, w, h;
  char id[160];
} MoonuiKWinCtrlReply;
static MoonuiKWinCtrlReply moonui_kctrl;

static const gchar moonui_kwin_introspection_xml[] =
    "<node>"
    "<interface name='org.moonshot.Bridge'>"
    "<method name='Report'>"
    "<arg type='i' direction='in'/>"
    "<arg type='i' direction='in'/>"
    "<arg type='i' direction='in'/>"
    "<arg type='i' direction='in'/>"
    "<arg type='s' direction='in'/>"
    "<arg type='i' direction='in'/>"
    "</method>"
    "<method name='Done'/>"
    "<method name='CtrlReport'>"
    "<arg type='b' direction='in'/>"
    "<arg type='i' direction='in'/>"
    "<arg type='i' direction='in'/>"
    "<arg type='i' direction='in'/>"
    "<arg type='i' direction='in'/>"
    "<arg type='s' direction='in'/>"
    "</method>"
    "<method name='CtrlDone'/>"
    "</interface>"
    "</node>";

static void moonui_kwin_method_call(GDBusConnection *conn, const gchar *sender,
                                    const gchar *object_path,
                                    const gchar *interface_name,
                                    const gchar *method_name,
                                    GVariant *parameters,
                                    GDBusMethodInvocation *invocation,
                                    gpointer user_data) {
  (void)conn;
  (void)sender;
  (void)object_path;
  (void)interface_name;
  (void)invocation;
  (void)user_data;
  if (g_strcmp0(method_name, "Report") == 0 && !moonui_kwin_done) {
    MoonuiKWinRect *r;
    const gchar *title = "";
    gint32 x = 0, y = 0, w = 0, h = 0, pid = 0;
    if (moonui_kwin_n >= MOONUI_KWIN_MAX) return;
    if (!g_variant_is_of_type(parameters,
                              G_VARIANT_TYPE("(iiiisi)"))) {
      return;
    }
    g_variant_get(parameters, "(iiiisi)", &x, &y, &w, &h, &title, &pid);
    r = &moonui_kwin_cache[moonui_kwin_n++];
    r->x = x;
    r->y = y;
    r->w = w;
    r->h = h;
    r->pid = pid;
    snprintf(r->title, sizeof(r->title), "%s", title);
  } else if (g_strcmp0(method_name, "Done") == 0) {
    moonui_kwin_done = 1;
  } else if (g_strcmp0(method_name, "CtrlReport") == 0) {
    gboolean found = FALSE;
    gint32 x = 0, y = 0, w = 0, h = 0;
    const gchar *id = "";
    if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(biiiis)"))) return;
    g_variant_get(parameters, "(biiiis)", &found, &x, &y, &w, &h, &id);
    moonui_kctrl.found = found ? 1 : 0;
    moonui_kctrl.x = x;
    moonui_kctrl.y = y;
    moonui_kctrl.w = w;
    moonui_kctrl.h = h;
    snprintf(moonui_kctrl.id, sizeof(moonui_kctrl.id), "%s", id);
  } else if (g_strcmp0(method_name, "CtrlDone") == 0) {
    moonui_kctrl.done = 1;
  }
}

/* KWin 脚本给的是合成器**逻辑坐标**（实测 125% 下整屏窗报 1536×864），
 * 窗口列表契约是物理像素——按主屏分数缩放置换。 */
static double moonui_kwin_scale(void) {
  GdkDisplay *d = gdk_display_get_default();
  GListModel *mons;
  GdkMonitor *m;
  double s;
  if (d == NULL) return 1.0;
  mons = gdk_display_get_monitors(d);
  if (mons == NULL || g_list_model_get_n_items(mons) == 0) return 1.0;
  m = (GdkMonitor *)g_list_model_get_item(mons, 0);
  if (m == NULL) return 1.0;
  s = moonui_monitor_scale_frac(m);
  g_object_unref(m);
  return s > 0 ? s : 1.0;
}

static void moonui_kwin_ensure(void) {
  GError *err = NULL;
  /* 只写公开的三个函数指针；尾部 padding 是私有数组，零初始化即可。
   * 用指定初始化器，避免 -Wmissing-braces / -Wmissing-field-initializers。 */
  static const GDBusInterfaceVTable vtable = {
      .method_call = moonui_kwin_method_call,
      .get_property = NULL,
      .set_property = NULL};
  GDBusNodeInfo *node;
  if (moonui_kwin_conn != NULL) return;
  moonui_kwin_conn = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
  if (moonui_kwin_conn == NULL) {
    if (err != NULL) g_error_free(err);
    return;
  }
  node = g_dbus_node_info_new_for_xml(moonui_kwin_introspection_xml, NULL);
  g_dbus_connection_register_object(
      moonui_kwin_conn, "/org/moonshot/bridge", node->interfaces[0], &vtable,
      NULL, NULL, NULL);
  moonui_kwin_pid = (int)getpid();
  moonui_kwin_own_id = g_bus_own_name_on_connection(
      moonui_kwin_conn, "org.moonshot.KWinBridge",
      G_BUS_NAME_OWNER_FLAGS_ALLOW_REPLACEMENT, NULL, NULL, NULL, NULL);
  (void)moonui_kwin_own_id;
}

/* 跑一轮 KWin 脚本枚举。失败的步骤都静默放过：非 KDE / 接口变了，行为
 * 退回"空列表缺席"，调用方照契约处理。 */
static void moonui_kwin_enumerate(void) {
  char path[256];
  FILE *f;
  GVariant *idv;
  GError *err = NULL;
  int id = -1;
  char obj[128];
  GVariant *rv;

  if (moonui_kwin_conn == NULL) return;
  /* 上一轮脚本没卸干净就再叠一只：卸了再装。 */
  if (moonui_kwin_script_id >= 0) {
    snprintf(obj, sizeof(obj), "/Scripting/Script%d", moonui_kwin_script_id);
    rv = g_dbus_connection_call_sync(
        moonui_kwin_conn, "org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting",
        "unloadScript", g_variant_new("(i)", moonui_kwin_script_id),
        G_VARIANT_TYPE("(i)"), G_DBUS_CALL_FLAGS_NONE, 1000, NULL, NULL);
    if (rv != NULL) g_variant_unref(rv);
    moonui_kwin_script_id = -1;
    (void)obj;
  }
  snprintf(path, sizeof(path), "/tmp/moonshot-kwin-%d.js", moonui_kwin_pid);
  f = fopen(path, "w");
  if (f == NULL) return;
  fprintf(f,
          "let wins = [];\n"
          "if (workspace.stackingOrder !== undefined) {\n"
          "  wins = workspace.stackingOrder;\n"
          "} else if (workspace.windowList) {\n"
          "  wins = workspace.windowList();\n"
          "} else {\n"
          "  wins = workspace.windows || [];\n"
          "}\n"
          /* KWin 6 的 stackingOrder 会短暂留着已退出客户端的窗（deleted /
           * unmanaged，pid 已死），windowList() 只给活着的窗。按 internalId
           * 取交集，既丢掉僵尸又保住 z 序——真机上这曾是"枚举到已死的
           * Moon Shot 覆盖窗、按它的中心抓图拿到 0 字节"的直接原因。 */
          "if (workspace.windowList && workspace.stackingOrder !== undefined) {\n"
          "  const live = {};\n"
          "  for (const w of workspace.windowList())"
          " live[String(w.internalId)] = true;\n"
          "  wins = wins.filter(w => live[String(w.internalId)]);\n"
          "}\n"
          "wins = wins.slice().reverse();\n" /* 底→顶反转成最上优先 */
          "for (const w of wins) {\n"
          "  if (w.minimized) continue;\n"
          "  if (w.hidden) continue;\n"
          "  if (w.desktopWindow) continue;\n" /* 桌面壳盖满全屏，悬停空地不该命中它 */
          /* 只留用户能看到的普通应用窗（`T492`）：面板 / 通知 / 桌面 / 壳层
           * 覆盖窗都不是框选目标。Quickshell（`qs`）的全屏覆盖层是
           * normalWindow=1 但 layer=9、skipTaskbar=1、onAllDesktops=1，
           * 只按 desktopWindow/minimized 过滤会把它当普通窗先命中。 */
          "  if (w.dock) continue;\n"
          "  if (!w.normalWindow && !w.dialog) continue;\n"
          "  if (w.skipTaskbar) continue;\n"
          /* layer 2 普通 / 3 置顶 / 5 活动全屏；后两类也是用户能看到的
           * 应用窗。本工具自己的覆盖窗是 layer=5，靠 pid + 标题排除。 */
          "  if (w.layer !== 2 && w.layer !== 3 && w.layer !== 5) continue;\n"
          "  const g = w.frameGeometry;\n" /* KWin 6：属性，不是方法 */
          "  callDBus('org.moonshot.KWinBridge', '/org/moonshot/bridge',"
          " 'org.moonshot.Bridge', 'Report',\n"
          "    Math.round(g.x), Math.round(g.y), Math.round(g.width),"
          " Math.round(g.height), w.caption || '', w.pid || 0);\n"
          "}\n"
          "callDBus('org.moonshot.KWinBridge', '/org/moonshot/bridge',"
          " 'org.moonshot.Bridge', 'Done');\n");
  fclose(f);

  idv = g_dbus_connection_call_sync(
      moonui_kwin_conn, "org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting",
      "loadScript", g_variant_new("(s)", path), G_VARIANT_TYPE("(i)"),
      G_DBUS_CALL_FLAGS_NONE, 1000, NULL, &err);
  if (idv == NULL) {
    if (err != NULL) g_error_free(err);
    return;
  }
  g_variant_get(idv, "(i)", &id);
  g_variant_unref(idv);
  if (id < 0) return;
  moonui_kwin_script_id = id;

  snprintf(obj, sizeof(obj), "/Scripting/Script%d", id);
  rv = g_dbus_connection_call_sync(
      moonui_kwin_conn, "org.kde.KWin", obj, "org.kde.kwin.Script", "run",
      NULL, NULL, G_DBUS_CALL_FLAGS_NONE, 1000, NULL, NULL);
  if (rv != NULL) g_variant_unref(rv);
}

/* 打包缓存为 adapter.h 的窗口列表字节包：count + n×(x,y,w,h,pid,标题长,
 * utf8 标题）。标题长为字节长；空列表只回 count=0。
 *
 * `exclude_own`：本进程窗全部排除（句柄无效时的兜底口径）。
 * `exclude_title`：只排除本进程里标题相同的**那一只**窗——覆盖窗的标题
 * （"Moon Shot Capture"）与主设置窗/贴图窗不同，这样主设置窗仍能作为普通
 * 窗参与悬停框选（与 mac 按 NSWindow 身份排除对齐，`T471`）。 */
static int moonui_kwin_is_excluded(const MoonuiKWinRect *r, int exclude_own,
                                   const char *exclude_title) {
  if (r->pid != moonui_kwin_pid) return 0;
  if (exclude_title != NULL && exclude_title[0] != '\0' &&
      strcmp(r->title, exclude_title) == 0)
    return 1;
  return exclude_own;
}

static moonbit_bytes_t moonui_kwin_pack(int exclude_own,
                                        const char *exclude_title) {
  int n = 0;
  int i;
  int total = 4;
  moonbit_bytes_t out;
  int at;
  double scale = moonui_kwin_scale();
  for (i = 0; i < moonui_kwin_n; i++) {
    MoonuiKWinRect *r = &moonui_kwin_cache[i];
    if (moonui_kwin_is_excluded(r, exclude_own, exclude_title)) continue;
    /* 24 + tl：x/y/w/h(16) + pid(4) + 标题长字段(4) + utf8 标题，与下面
     * 第二轮的逐字段写入严格对称——少算标题长字段会每窗越界写 4 字节。 */
    n++;
    total += 24 + (int)strlen(r->title);
  }
  out = moonbit_make_bytes(total, 0);
  at = 0;
  out[at + 0] = (uint8_t)(n & 0xFF);
  out[at + 1] = (uint8_t)((n >> 8) & 0xFF);
  out[at + 2] = (uint8_t)((n >> 16) & 0xFF);
  out[at + 3] = (uint8_t)((n >> 24) & 0xFF);
  at += 4;
  for (i = 0; i < moonui_kwin_n; i++) {
    MoonuiKWinRect *r = &moonui_kwin_cache[i];
    int tl = (int)strlen(r->title);
    int j;
    int vs[4];
    if (moonui_kwin_is_excluded(r, exclude_own, exclude_title)) continue;
    /* 逻辑 → 物理（×分数缩放，四舍五入），契约见 adapter.h。 */
    vs[0] = (int)(r->x * scale + 0.5);
    vs[1] = (int)(r->y * scale + 0.5);
    vs[2] = (int)(r->w * scale + 0.5);
    vs[3] = (int)(r->h * scale + 0.5);
    for (j = 0; j < 4; j++) {
      out[at + 0] = (uint8_t)(vs[j] & 0xFF);
      out[at + 1] = (uint8_t)((vs[j] >> 8) & 0xFF);
      out[at + 2] = (uint8_t)((vs[j] >> 16) & 0xFF);
      out[at + 3] = (uint8_t)((vs[j] >> 24) & 0xFF);
      at += 4;
    }
    out[at + 0] = (uint8_t)(r->pid & 0xFF);
    out[at + 1] = (uint8_t)((r->pid >> 8) & 0xFF);
    out[at + 2] = (uint8_t)((r->pid >> 16) & 0xFF);
    out[at + 3] = (uint8_t)((r->pid >> 24) & 0xFF);
    at += 4;
    out[at + 0] = (uint8_t)(tl & 0xFF);
    out[at + 1] = (uint8_t)((tl >> 8) & 0xFF);
    out[at + 2] = (uint8_t)((tl >> 16) & 0xFF);
    out[at + 3] = (uint8_t)((tl >> 24) & 0xFF);
    at += 4;
    for (j = 0; j < tl; j++) {
      out[at + j] = (uint8_t)r->title[j];
    }
    at += tl;
  }
  return out;
}

moonbit_bytes_t moonui_native_window_list(void) {
  moonui_kwin_n = 0;
  moonui_kwin_done = 0;
  /* `T496`：非 KDE 桌面没有 KWin 脚本通道，直接回空包——不再为一次注定
   * 失败的 loadScript 在主 context 上空等 500ms。moon-shot 悬停期间每
   * 250ms 调一次，GNOME 等桌面会把应用逻辑卡住半秒。`moonui_kwin_enabled`
   * 自带一次性的桌面探测与缓存（环境变量 + session bus 名字属主），
   * KDE 上仍走原路。 */
  if (!moonui_kwin_enabled()) return moonui_kwin_pack(0, NULL);
  moonui_kwin_enumerate();
  {
    gint64 deadline = g_get_monotonic_time() + 500 * 1000;
    while (!moonui_kwin_done && g_get_monotonic_time() < deadline) {
      g_main_context_iteration(NULL, FALSE);
      g_usleep(2000);
    }
  }
  return moonui_kwin_pack(0, NULL);
}

moonbit_bytes_t moonui_native_window_list_excluding_window(moonui_ptr which) {
  GtkWidget *win = moonui_p66_win(which);
  const char *title = NULL;
  int exclude_own;
  if (win != NULL && GTK_IS_WINDOW(win)) {
    title = gtk_window_get_title(GTK_WINDOW(win));
  }
  /* 拿得到标题：只滤这一只覆盖窗；拿不到（句柄无效/没设标题）：退回
   * "本进程全排除"。 */
  exclude_own = title == NULL || title[0] == '\0';
  moonui_kwin_n = 0;
  moonui_kwin_done = 0;
  /* `T496`：非 KDE 桌面直接回空包，同 `moonui_native_window_list`。 */
  if (!moonui_kwin_enabled()) return moonui_kwin_pack(exclude_own, title);
  moonui_kwin_enumerate();
  /* KWin 脚本是异步回传的（callDBus 落在我们的 session 连接上），在**当前
   * 线程**泵主 context 等它收完——与 portal 抓屏同一条等待纪律，上限 500ms
   * 防住 KWin 不在/脚本挂了的情形（KDE 上脚本仍可能超时）。 */
  {
    gint64 deadline = g_get_monotonic_time() + 500 * 1000;
    while (!moonui_kwin_done && g_get_monotonic_time() < deadline) {
      g_main_context_iteration(NULL, FALSE);
      g_usleep(2000);
    }
  }
  return moonui_kwin_pack(exclude_own, title);
}

/* =========================================================================
 * `T497` KWin 窗口控制脚本（置顶 / 摆位 / 读位 / 按点找窗）
 *
 * 与上面的枚举共用一只 D-Bus 桥（org.moonshot.KWinBridge），区别是这里要让
 * KWin **改状态**、并且有时要同步拿回读值（位置 / internalId）：
 *   - 桥上新挂 `CtrlReport(found,x,y,w,h,id)` / `CtrlDone`；
 *   - 一次性脚本按「本进程 pid + 标题」找窗（贴图窗标题带序号，保证唯一）；
 *   - 写状态（keepAbove / excludeFromCapture / frameGeometry）的脚本不等回传；
 *   - 读状态（位置 / 按点命中的 internalId）的脚本在当前线程泵 main context
 *     等 CtrlDone，上限 400ms。
 *
 * 证据（2026-12-05，Plasma 6.8.4 / KWin 6.8.4 / 125%）：
 *   - `w.keepAbove = true` 读回 true；
 *   - `w.excludeFromCapture = true` 读回 true（KWin 6.8 有此可写属性）；
 *   - `w.frameGeometry = {x,y,width,height}` 真把窗搬到目标点（宽高保留旧值）；
 *   - `w.internalId` 是带花括号的 QUuid，可直接喂 ScreenShot2 的 CaptureWindow；
 *   - `w.pid` / `w.caption` 可定位本进程窗。
 *
 * 非 KDE 桌面：`moonui_kwin_enabled` 直接失败，上面三条窗口 ABI 退回旧口径
 * （set 空操作、position 回最近目标或 0,0），不谎报成功。
 * ========================================================================= */

typedef struct MoonuiKWinCtl {
  int has_level;
  int level;
  int has_pos;
  int px, py; /* 物理像素，最近一次目标（读不到真值时兜底） */
  int apply_scheduled;
  int map_hooked;
  char caption[256];
} MoonuiKWinCtl;

static int moonui_kwin_ctl_script_id = -1;

/* 桌面探测只做一次：KDE/Plasma 环境变量是快路径；否则问 session bus 上
 * `org.kde.KWin` 有没有名字属主（嵌套/自启场景环境变量可能缺）。 */
static int moonui_kwin_enabled(void) {
  static int cached = -1;
  if (cached >= 0) return cached;
  cached = 0;
  {
    const char *d = g_getenv("XDG_CURRENT_DESKTOP");
    if (d != NULL && (strstr(d, "KDE") != NULL || strstr(d, "Plasma") != NULL)) {
      cached = 1;
      return cached;
    }
  }
  moonui_kwin_ensure();
  if (moonui_kwin_conn != NULL) {
    GVariant *r = g_dbus_connection_call_sync(
        moonui_kwin_conn, "org.freedesktop.DBus", "/org/freedesktop/DBus",
        "org.freedesktop.DBus", "NameHasOwner",
        g_variant_new("(s)", "org.kde.KWin"), G_VARIANT_TYPE("(b)"),
        G_DBUS_CALL_FLAGS_NONE, 1000, NULL, NULL);
    if (r != NULL) {
      gboolean has = FALSE;
      g_variant_get(r, "(b)", &has);
      cached = has ? 1 : 0;
      g_variant_unref(r);
    }
  }
  return cached;
}

static void moonui_kwin_js_preamble(GString *js) {
  g_string_append(js,
                  "let moonuiWins = [];\n"
                  "if (workspace.stackingOrder !== undefined) {\n"
                  "  moonuiWins = workspace.stackingOrder;\n"
                  "} else if (workspace.windowList) {\n"
                  "  moonuiWins = workspace.windowList();\n"
                  "} else {\n"
                  "  moonuiWins = workspace.windows || [];\n"
                  "}\n"
                  /* 同 moonui_kwin_enumerate 的僵尸过滤：按 internalId 与
                   * windowList() 取交集，留住 z 序、丢掉已退出的客户端。 */
                  "if (workspace.windowList && workspace.stackingOrder"
                  " !== undefined) {\n"
                  "  const moonuiLive = {};\n"
                  "  for (const w of workspace.windowList())"
                  " moonuiLive[String(w.internalId)] = true;\n"
                  "  moonuiWins = moonuiWins.filter(w =>"
                  " moonuiLive[String(w.internalId)]);\n"
                  "}\n");
}

/* 标题按 JSON/JS 双引号字符串转义；UTF-8 字节原样写（KWin 按 UTF-8 读脚本）。 */
static void moonui_kwin_js_quote(GString *js, const char *s) {
  const unsigned char *p = (const unsigned char *)s;
  g_string_append_c(js, '"');
  for (; *p != '\0'; p++) {
    switch (*p) {
      case '\\': g_string_append(js, "\\\\"); break;
      case '"': g_string_append(js, "\\\""); break;
      case '\n': g_string_append(js, "\\n"); break;
      case '\r': g_string_append(js, "\\r"); break;
      case '\t': g_string_append(js, "\\t"); break;
      default: g_string_append_c(js, (char)*p); break;
    }
  }
  g_string_append_c(js, '"');
}

static void moonui_kwin_js_find_by_caption(GString *js, const char *caption) {
  g_string_append(js, "let moonuiW = null;\nfor (const w of moonuiWins) {\n");
  g_string_append_printf(js, "  if (w.pid === %d && (w.caption || '') === ",
                         moonui_kwin_pid);
  moonui_kwin_js_quote(js, caption);
  g_string_append(js, ") { moonuiW = w; break; }\n}\n");
}

static void moonui_kwin_js_ctrl_done(GString *js) {
  g_string_append(js,
                  "callDBus('org.moonshot.KWinBridge', '/org/moonshot/bridge',"
                  " 'org.moonshot.Bridge', 'CtrlDone');\n");
}

static void moonui_kwin_js_report(GString *js, const char *found_expr) {
  g_string_append(js,
                  "callDBus('org.moonshot.KWinBridge', '/org/moonshot/bridge',"
                  " 'org.moonshot.Bridge', 'CtrlReport', ");
  g_string_append(js, found_expr);
  g_string_append(js, ");\n");
}

/* 把一段一次性控制脚本交给 KWin，跑完不等待（写状态脚本都不需要回传）。
 * 上一只控制脚本先卸掉；枚举脚本有自己的 id，两边互不干扰。 */
static void moonui_kwin_ctl_run(const char *js) {
  char path[256];
  char obj[128];
  FILE *f;
  GVariant *idv;
  GVariant *rv;
  GError *err = NULL;
  int id = -1;

  if (!moonui_kwin_enabled()) return;
  moonui_kwin_ensure();
  if (moonui_kwin_conn == NULL) return;
  if (moonui_kwin_ctl_script_id >= 0) {
    rv = g_dbus_connection_call_sync(
        moonui_kwin_conn, "org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting",
        "unloadScript", g_variant_new("(i)", moonui_kwin_ctl_script_id),
        G_VARIANT_TYPE("(i)"), G_DBUS_CALL_FLAGS_NONE, 1000, NULL, NULL);
    if (rv != NULL) g_variant_unref(rv);
    moonui_kwin_ctl_script_id = -1;
  }
  snprintf(path, sizeof(path), "/tmp/moonshot-kwin-ctl-%d.js", moonui_kwin_pid);
  f = fopen(path, "w");
  if (f == NULL) return;
  fputs(js, f);
  fclose(f);
  idv = g_dbus_connection_call_sync(
      moonui_kwin_conn, "org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting",
      "loadScript", g_variant_new("(s)", path), G_VARIANT_TYPE("(i)"),
      G_DBUS_CALL_FLAGS_NONE, 1000, NULL, &err);
  if (idv == NULL) {
    if (err != NULL) g_error_free(err);
    return;
  }
  g_variant_get(idv, "(i)", &id);
  g_variant_unref(idv);
  if (id < 0) return;
  moonui_kwin_ctl_script_id = id;
  snprintf(obj, sizeof(obj), "/Scripting/Script%d", id);
  rv = g_dbus_connection_call_sync(
      moonui_kwin_conn, "org.kde.KWin", obj, "org.kde.kwin.Script", "run",
      NULL, NULL, G_DBUS_CALL_FLAGS_NONE, 1000, NULL, NULL);
  if (rv != NULL) g_variant_unref(rv);
}

static int moonui_kwin_ctl_wait(int ms) {
  gint64 deadline = g_get_monotonic_time() + (gint64)ms * 1000;
  while (!moonui_kctrl.done && g_get_monotonic_time() < deadline) {
    g_main_context_iteration(NULL, FALSE);
    g_usleep(1000);
  }
  return moonui_kctrl.done;
}

static void moonui_kwin_ctl_free(gpointer p) { free(p); }

static MoonuiKWinCtl *moonui_kwin_ctl_state(GtkWidget *win) {
  MoonuiKWinCtl *c = g_object_get_data(G_OBJECT(win), "moonui-kwin-ctl");
  if (c == NULL) {
    c = calloc(1, sizeof(*c));
    if (c != NULL) {
      g_object_set_data_full(G_OBJECT(win), "moonui-kwin-ctl", c,
                             moonui_kwin_ctl_free);
    }
  }
  return c;
}

static void moonui_kwin_ctl_caption(GtkWidget *win, MoonuiKWinCtl *c) {
  const char *t;
  if (c->caption[0] != '\0') return;
  t = gtk_window_get_title(GTK_WINDOW(win));
  if (t != NULL) snprintf(c->caption, sizeof(c->caption), "%s", t);
}

/* 把本窗的待办落到 KWin：先 keepAbove，再（屏保级）excludeFromCapture，
 * 最后搬 frameGeometry（保留现有宽高）。 */
static void moonui_kwin_ctl_apply(GtkWidget *win, MoonuiKWinCtl *c) {
  GString *js;
  double scale;
  int lx;
  int ly;

  if (c == NULL || (!c->has_level && !c->has_pos)) return;
  if (!moonui_kwin_enabled() || !gtk_widget_get_mapped(win)) return;
  moonui_kwin_ctl_caption(win, c);
  if (c->caption[0] == '\0') return;
  js = g_string_new(NULL);
  moonui_kwin_js_preamble(js);
  moonui_kwin_js_find_by_caption(js, c->caption);
  g_string_append(js, "if (moonuiW) {\n");
  if (c->has_level) {
    g_string_append_printf(js, "  moonuiW.keepAbove = %s;\n",
                           c->level >= 1 ? "true" : "false");
    g_string_append_printf(js,
                           "  try { if (moonuiW.excludeFromCapture !== undefined)"
                           " moonuiW.excludeFromCapture = %s; } catch (e) {}\n",
                           c->level >= 2 ? "true" : "false");
  }
  if (c->has_pos) {
    scale = moonui_kwin_scale();
    lx = (int)llround((double)c->px / scale);
    ly = (int)llround((double)c->py / scale);
    g_string_append_printf(
        js,
        "  const moonuiG = moonuiW.frameGeometry;\n"
        "  moonuiW.frameGeometry = { x: %d, y: %d, width: moonuiG.width,"
        " height: moonuiG.height };\n",
        lx, ly);
  }
  g_string_append(js, "}\n");
  moonui_kwin_ctl_run(js->str);
  g_string_free(js, TRUE);
}

static gboolean moonui_kwin_ctl_flush(gpointer data) {
  GtkWidget *win = GTK_WIDGET(data);
  MoonuiKWinCtl *c = g_object_get_data(G_OBJECT(win), "moonui-kwin-ctl");
  if (c != NULL) {
    c->apply_scheduled = 0;
    moonui_kwin_ctl_apply(win, c);
  }
  g_object_unref(win);
  return G_SOURCE_REMOVE;
}

/* map 之后补两拍：30ms 通常够合成器把新窗记进 stackingOrder；350ms 那一拍
 * 挡住 Wayland 提交与脚本执行之间的偶发延迟。 */
static gboolean moonui_kwin_ctl_apply_later(gpointer data) {
  GtkWidget *win = GTK_WIDGET(data);
  MoonuiKWinCtl *c = g_object_get_data(G_OBJECT(win), "moonui-kwin-ctl");
  if (c != NULL) moonui_kwin_ctl_apply(win, c);
  g_object_unref(win);
  return G_SOURCE_REMOVE;
}

static void moonui_kwin_ctl_on_map(GtkWidget *win, gpointer data) {
  (void)data;
  g_object_ref(win);
  g_timeout_add(30, moonui_kwin_ctl_apply_later, win);
  g_object_ref(win);
  g_timeout_add(350, moonui_kwin_ctl_apply_later, win);
}

static void moonui_kwin_ctl_schedule(GtkWidget *win) {
  MoonuiKWinCtl *c = moonui_kwin_ctl_state(win);
  if (c == NULL) return;
  if (!c->map_hooked) {
    c->map_hooked = 1;
    g_signal_connect(win, "map", G_CALLBACK(moonui_kwin_ctl_on_map), NULL);
  }
  if (c->apply_scheduled) return;
  c->apply_scheduled = 1;
  g_object_ref(win);
  g_timeout_add(30, moonui_kwin_ctl_flush, win);
}

static void moonui_kwin_ctl_set_position(GtkWidget *win, int px, int py) {
  MoonuiKWinCtl *c = moonui_kwin_ctl_state(win);
  if (c == NULL) return;
  c->has_pos = 1;
  c->px = px;
  c->py = py;
  moonui_kwin_ctl_schedule(win);
}

static void moonui_kwin_ctl_set_level(GtkWidget *win, int level) {
  MoonuiKWinCtl *c = moonui_kwin_ctl_state(win);
  if (c == NULL) return;
  c->has_level = 1;
  c->level = level;
  moonui_kwin_ctl_schedule(win);
}

/* 读窗位（物理像素）。窗口没上屏 / 非 KDE / 脚本没回 → 退回最近目标。
 * 真读成功时把读值写回缓存，用户用合成器原生拖动搬过窗之后也能拿到新值。 */
static int moonui_kwin_ctl_get_position(GtkWidget *win, int *px, int *py) {
  MoonuiKWinCtl *c = moonui_kwin_ctl_state(win);
  GString *js;
  double scale;

  if (c == NULL) return 0;
  moonui_kwin_ctl_caption(win, c);
  if (!moonui_kwin_enabled() || !gtk_widget_get_mapped(win) ||
      c->caption[0] == '\0') {
    if (c->has_pos) {
      *px = c->px;
      *py = c->py;
      return 1;
    }
    return 0;
  }
  moonui_kctrl.done = 0;
  moonui_kctrl.found = 0;
  moonui_kctrl.id[0] = '\0';
  js = g_string_new(NULL);
  moonui_kwin_js_preamble(js);
  moonui_kwin_js_find_by_caption(js, c->caption);
  moonui_kwin_js_report(
      js,
      "!!moonuiW, moonuiW ? Math.round(moonuiW.frameGeometry.x) : 0,"
      " moonuiW ? Math.round(moonuiW.frameGeometry.y) : 0,"
      " moonuiW ? Math.round(moonuiW.frameGeometry.width) : 0,"
      " moonuiW ? Math.round(moonuiW.frameGeometry.height) : 0,"
      " moonuiW ? String(moonuiW.internalId || moonuiW.windowId || '') : ''");
  moonui_kwin_js_ctrl_done(js);
  moonui_kwin_ctl_run(js->str);
  g_string_free(js, TRUE);
  moonui_kwin_ctl_wait(400);
  if (moonui_kctrl.found) {
    scale = moonui_kwin_scale();
    *px = (int)llround((double)moonui_kctrl.x * scale);
    *py = (int)llround((double)moonui_kctrl.y * scale);
    c->has_pos = 1;
    c->px = *px;
    c->py = *py;
    return 1;
  }
  if (c->has_pos) {
    *px = c->px;
    *py = c->py;
    return 1;
  }
  return 0;
}

/* 显示器逻辑矩形 → KWin 输出名的最近一次解析结果（按帧复用的缓存）。
 * name 与 MoonuiKWinCtrlReply.id 同宽：KWin 的 internalId 原样拷进来，不截断
 * ——截断会拿到半个无法用于 CaptureWindow 的 handle（glibc 的
 * -Wformat-truncation 也会报 128 vs 160）。 */
typedef struct {
  int gx;
  int gy;
  int gw;
  int gh;
  int valid;
  char name[160];
} MoonuiKWinScreenName;
static MoonuiKWinScreenName moonui_kwin_screen_name;

/* `T499`：把 GDK 的显示器逻辑矩形翻译成 KWin 输出名（CaptureScreen 按名字
 * 抓屏）。按几何匹配而不是索引顺序——GDK 的 monitor 顺序与 KWin 的
 * `workspace.screens` 不保证一致。拿不到名字回 0，调用方回落 portal。 */
static int moonui_kwin_ctl_find_screen(int gx, int gy, int gw, int gh,
                                       char *out, int cap) {
  GString *js;

  if (!moonui_kwin_enabled()) return 0;
  /* 录屏每帧都要这块屏的输出名。KWin 脚本一次往返虽快，按帧 load/unload
   * 脚本不值得——按 GDK 逻辑矩形缓存最近一次结果，几何变了才重问。 */
  if (moonui_kwin_screen_name.valid && moonui_kwin_screen_name.gx == gx &&
      moonui_kwin_screen_name.gy == gy && moonui_kwin_screen_name.gw == gw &&
      moonui_kwin_screen_name.gh == gh) {
    snprintf(out, (size_t)cap, "%s", moonui_kwin_screen_name.name);
    return 1;
  }
  moonui_kctrl.done = 0;
  moonui_kctrl.found = 0;
  moonui_kctrl.id[0] = '\0';
  js = g_string_new(NULL);
  g_string_append_printf(js,
                         "const moonuiX = %d, moonuiY = %d,"
                         " moonuiW = %d, moonuiH = %d;\n"
                         "let moonuiS = null;\n"
                         "const moonuiScreens = workspace.screens || [];\n"
                         "for (const s of moonuiScreens) {\n"
                         "  try {\n"
                         "    const g = s.geometry;\n"
                         "    if (Math.round(g.x) === moonuiX &&"
                         " Math.round(g.y) === moonuiY &&"
                         " Math.round(g.width) === moonuiW &&"
                         " Math.round(g.height) === moonuiH) {"
                         " moonuiS = s; break; }\n"
                         "  } catch (e) {}\n"
                         "}\n",
                         gx, gy, gw, gh);
  moonui_kwin_js_report(js,
                        "!!moonuiS, 0, 0, 0, 0,"
                        " moonuiS ? String(moonuiS.name || '') : ''");
  moonui_kwin_js_ctrl_done(js);
  moonui_kwin_ctl_run(js->str);
  g_string_free(js, TRUE);
  moonui_kwin_ctl_wait(400);
  if (!moonui_kctrl.found || moonui_kctrl.id[0] == '\0') return 0;
  snprintf(moonui_kwin_screen_name.name, sizeof(moonui_kwin_screen_name.name),
           "%s", moonui_kctrl.id);
  moonui_kwin_screen_name.gx = gx;
  moonui_kwin_screen_name.gy = gy;
  moonui_kwin_screen_name.gw = gw;
  moonui_kwin_screen_name.gh = gh;
  moonui_kwin_screen_name.valid = 1;
  snprintf(out, (size_t)cap, "%s", moonui_kctrl.id);
  return 1;
}

/* 按点找最上层外部窗，回它的 KWin internalId（ScreenShot2 CaptureWindow 的
 * handle）。过滤条件与 window_list 一致（normalWindow/dialog、layer 2/3/5、
 * 非 skipTaskbar/dock/桌面/最小化/隐藏），并**排除本应用**——与 mac 的
 * window_capture_at 同一条「外部窗」口径。这里按 app-id（KWin 的
 * `resourceClass`，本进程由 `g_set_prgname` 定成图标 stem）而不是只看 pid：
 * 被 kill 掉的旧实例在合成器里可能还留一段时间的窗口，pid 已死、app-id 不会变，
 * 只看 pid 会把它们当成"外部窗"去拍，结果拿到空图。stackingOrder 是底→顶，
 * 反向遍历取最上层。 */
static int moonui_kwin_ctl_window_at(int px, int py, char *out, int cap) {
  GString *js;
  double scale;
  int lx;
  int ly;
  const char *prg = g_get_prgname();

  if (!moonui_kwin_enabled()) return 0;
  scale = moonui_kwin_scale();
  lx = (int)llround((double)px / scale);
  ly = (int)llround((double)py / scale);
  moonui_kctrl.done = 0;
  moonui_kctrl.found = 0;
  moonui_kctrl.id[0] = '\0';
  js = g_string_new(NULL);
  moonui_kwin_js_preamble(js);
  g_string_append(js, "const moonuiApp = ");
  moonui_kwin_js_quote(js, prg != NULL && prg[0] != '\0' ? prg
                                                       : "__moonui_no_prg__");
  g_string_append_printf(js,
                         ";\nconst moonuiX = %d, moonuiY = %d;\n"
                         "let moonuiW = null;\n"
                         "for (let i = moonuiWins.length - 1; i >= 0; i--) {\n"
                         "  const w = moonuiWins[i];\n"
                         "  try {\n",
                         lx, ly);
  g_string_append_printf(js, "    if (w.pid === %d) continue;\n", moonui_kwin_pid);
  g_string_append(js,
                  "    if ((w.resourceClass || '') === moonuiApp) continue;\n"
                  "    if (w.excludeFromCapture) continue;\n"
                  "    if (w.minimized || w.hidden || w.desktopWindow || w.dock)"
                  " continue;\n"
                  "    if (!w.normalWindow && !w.dialog) continue;\n"
                  "    if (w.skipTaskbar) continue;\n"
                  "    if (w.layer !== 2 && w.layer !== 3 && w.layer !== 5)"
                  " continue;\n"
                  "    const g = w.frameGeometry;\n"
                  "    if (moonuiX >= g.x && moonuiX < g.x + g.width &&"
                  " moonuiY >= g.y && moonuiY < g.y + g.height) {"
                  " moonuiW = w; break; }\n"
                  "  } catch (e) {}\n"
                  "}\n");
  moonui_kwin_js_report(
      js,
      "!!moonuiW, moonuiW ? Math.round(moonuiW.frameGeometry.x) : 0,"
      " moonuiW ? Math.round(moonuiW.frameGeometry.y) : 0,"
      " moonuiW ? Math.round(moonuiW.frameGeometry.width) : 0,"
      " moonuiW ? Math.round(moonuiW.frameGeometry.height) : 0,"
      " moonuiW ? String(moonuiW.internalId || moonuiW.windowId || '') : ''");
  moonui_kwin_js_ctrl_done(js);
  moonui_kwin_ctl_run(js->str);
  g_string_free(js, TRUE);
  moonui_kwin_ctl_wait(400);
  if (moonui_kctrl.found && moonui_kctrl.id[0] != '\0') {
    snprintf(out, cap, "%s", moonui_kctrl.id);
    return 1;
  }
  return 0;
}

/* 交给 ScreenShot2 的 `exclude_window` 判断：只有本进程里真被标成屏保级
 * （level >= 2，即已设 excludeFromCapture）的窗，才允许"排除它再抓"这条
 * 路径；别的窗 KWin 没有按只排除一只的口子。 */
static int moonui_kwin_ctl_is_excluded_window(moonui_ptr w) {
  GtkWidget *win = (GtkWidget *)(uintptr_t)w;
  MoonuiKWinCtl *c;
  if (win == NULL) return 0;
  c = g_object_get_data(G_OBJECT(win), "moonui-kwin-ctl");
  return c != NULL && c->has_level && c->level >= 2;
}
