/* 抓屏（Wayland only）：走 xdg-desktop-portal 的 Screenshot 接口。
 *
 * 为什么不写 X11 那条：用户已裁决 Linux 只做 Wayland。XGetImage 在 Wayland
 * 会话里拿不到别的窗口（只会得到黑图 / 自己窗口），与其谎报成功不如在 X11
 * 下返回空 bytes——调用方按契约提示"本平台不支持"，这是诚实的缺席。
 *
 * Screenshot 是异步 portal 调用（会弹系统授权框）：先同步拿到 Request 对象
 * 路径，订阅它的 Response 信号，再在**当前线程**泵 main context 等结果。
 * 这一步会阻塞 UI 线程，但这段时间本来就在等用户授权，example 侧已先把
 * 覆盖窗藏起来；收到 uri 后用 cairo 解码、按物理像素裁剪、再编回 PNG。
 *
 * 零新依赖：GDBus / GVariant 在 gio-2.0（gtk4 已链），cairo 本来就在
 * prebuild 的 linuxNativeLinkFlags 里。假头构建（MOONUI_MOCK_GTK）不 include
 * 本文件，由 gen 脚本生成的同签名桩顶上。
 */

#include <cairo/cairo.h>
#include <fcntl.h>
#include <gio/gunixfdlist.h>
#include <poll.h>
#include <unistd.h>

typedef struct MoonuiScreenCaptureState {
  int done;
  char *uri;
} MoonuiScreenCaptureState;

static void moonui_screen_on_response(
    GDBusConnection *conn, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *signal_name, GVariant *parameters,
    gpointer user_data) {
  MoonuiScreenCaptureState *st = (MoonuiScreenCaptureState *)user_data;
  guint32 response = 1;
  GVariant *results = 0;
  const gchar *uri = 0;

  (void)conn;
  (void)sender;
  (void)object_path;
  (void)interface_name;
  (void)signal_name;

  g_variant_get(parameters, "(u@a{sv})", &response, &results);
  if (response == 0 && results != 0) {
    if (g_variant_lookup(results, "uri", "&s", &uri) && uri != 0) {
      st->uri = g_strdup(uri);
    }
  }
  if (results != 0) {
    g_variant_unref(results);
  }
  st->done = 1;
}

/* cairo 写内存流的回调：直接 append 到 GByteArray，最后拷进 moonbit_bytes_t。 */
static cairo_status_t moonui_screen_write_cb(void *closure,
                                             const unsigned char *data,
                                             unsigned int length) {
  g_byte_array_append((GByteArray *)closure, data, length);
  return CAIRO_STATUS_SUCCESS;
}

/* surface → PNG 字节。`ok` 只在编码成功时置 1——调用方拿它决定要不要回落到
 * portal（空包本身也可能是合法的 0 字节，不能靠长度判断）。 */
static moonbit_bytes_t moonui_screen_surface_png_ok(cairo_surface_t *surf,
                                                    int *ok) {
  GByteArray *bytes;
  moonbit_bytes_t out;
  *ok = 0;
  if (surf == NULL) return moonbit_make_bytes(0, 0);
  bytes = g_byte_array_new();
  if (cairo_surface_write_to_png_stream(surf, moonui_screen_write_cb, bytes) !=
      CAIRO_STATUS_SUCCESS) {
    g_byte_array_unref(bytes);
    return moonbit_make_bytes(0, 0);
  }
  out = moonbit_make_bytes((int)bytes->len, 0);
  if (bytes->len > 0) {
    memcpy(out, bytes->data, (size_t)bytes->len);
  }
  g_byte_array_unref(bytes);
  *ok = 1;
  return out;
}

/* =========================================================================
 * `T498` / `T499`：KWin ScreenShot2 抓图
 *
 * KWin 6 在合成器进程里导出 `org.kde.KWin.ScreenShot2`，绕过 portal 的整屏
 * 截图：`CaptureWindow(handle, opts, pipe)` 只拍一只窗（handle 是 KWin 的
 * `internalId` QUuid），`CaptureArea(x,y,w,h,opts,pipe)` 拍一块区域；两者都把
 * 原始像素写进 pipe，元数据（width/height/stride/format/type）作为 D-Bus
 * 返回值。实测（2026-12-05，Plasma 6.8.4 / 125%）：
 *   - `CaptureArea` 的 x/y/w/h 是**逻辑坐标**；加 `native-resolution=true`
 *     后输出按物理像素（100 逻辑 → 125 物理），`format` 实测为 16（RGBX8888）；
 *   - `CaptureWindow` 输出 `format=18`（RGBA8888_Premultiplied），宽高即客户区
 *     物理像素；
 *   - `include-cursor` 选项对 CaptureArea 有效（默认不带指针）。
 *
 * 实现纪律：D-Bus 调用必须**异步**发起，当前线程边泵 main context 边从 pipe
 * 非阻塞读——同步调用会在图大于 pipe 缓冲（64KB）时和 KWin 的写入互相等死。
 * 元数据回来后按 stride×height 读满即停（KWin 写完不保证关 fd）。
 * ========================================================================= */

typedef struct MoonuiKWinShotState {
  int done;
  GVariant *reply;
  GError *err;
} MoonuiKWinShotState;
static MoonuiKWinShotState moonui_kwin_shot_state;

static void moonui_kwin_shot_on_reply(GObject *src, GAsyncResult *res,
                                      gpointer user_data) {
  MoonuiKWinShotState *st = (MoonuiKWinShotState *)user_data;
  (void)src;
  st->reply = g_dbus_connection_call_with_unix_fd_list_finish(
      moonui_kwin_conn, NULL, res, &st->err);
  st->done = 1;
}

static unsigned char moonui_kwin_pm8(unsigned int c, unsigned int a) {
  return (unsigned char)((c * a + 127) / 255);
}

/* QImage 原始像素 → cairo ARGB32 surface（小端主机）。只认 KWin 实际会回的
 * 几种格式：4 RGB32 / 5 ARGB32 / 6 ARGB32_Premultiplied / 16 RGBX8888 /
 * 17 RGBA8888 / 18 RGBA8888_Premultiplied；别的格式回 NULL，让调用方回落。 */
static cairo_surface_t *moonui_kwin_raw_surface(const unsigned char *raw,
                                                size_t len, int w, int h,
                                                int stride, int format) {
  cairo_surface_t *surf;
  unsigned char *dst;
  int dst_stride;
  int y;
  int x;

  if (raw == NULL || w <= 0 || h <= 0 || stride < w * 4 ||
      len < (size_t)stride * (size_t)h) {
    return NULL;
  }
  if (format != 4 && format != 5 && format != 6 && format != 16 &&
      format != 17 && format != 18) {
    return NULL;
  }
  surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  if (cairo_surface_status(surf) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(surf);
    return NULL;
  }
  cairo_surface_flush(surf);
  dst = cairo_image_surface_get_data(surf);
  dst_stride = cairo_image_surface_get_stride(surf);
  for (y = 0; y < h; y++) {
    const unsigned char *s = raw + (size_t)y * (size_t)stride;
    unsigned char *d = dst + (size_t)y * (size_t)dst_stride;
    for (x = 0; x < w; x++) {
      unsigned char r, g, b, a;
      if (format == 16 || format == 17 || format == 18) {
        /* 字节序 R,G,B(,A) */
        r = s[0];
        g = s[1];
        b = s[2];
        a = format == 16 ? 255 : s[3];
      } else {
        /* 小端 0xAARRGGBB / 0xffRRGGBB 在内存里是 B,G,R(,A) */
        b = s[0];
        g = s[1];
        r = s[2];
        a = format == 4 ? 255 : s[3];
      }
      if (format == 17 || format == 5) {
        /* 非预乘 → cairo 要预乘 */
        d[0] = moonui_kwin_pm8(b, a);
        d[1] = moonui_kwin_pm8(g, a);
        d[2] = moonui_kwin_pm8(r, a);
        d[3] = a;
      } else {
        d[0] = b;
        d[1] = g;
        d[2] = r;
        d[3] = a;
      }
      s += 4;
      d += 4;
    }
  }
  cairo_surface_mark_dirty(surf);
  return surf;
}

/* 调一次 ScreenShot2。mode：0 = CaptureArea，1 = CaptureWindow，2 =
 * CaptureScreen。返回原生分辨率的 cairo surface；任何一步失败回 NULL。
 *
 * `T499` 真机取证（2026-12-05，Plasma 6.8.4 / KWin 6.8.4 / 125%）：CaptureArea
 * 对非交互调用方返回**全黑**帧（DPMS off 时黑、开屏后白），同参数换
 * CaptureScreen 就是真实桌面（与 spectacle 输出一致）；CaptureWindow 也正常。
 * 所以录屏这条路用 CaptureScreen 抓整块屏、再在本地裁请求矩形。 */
static cairo_surface_t *moonui_kwin_shoot(const char *arg, int ax, int ay,
                                          int aw, int ah, int include_cursor,
                                          int mode) {
  GDBusConnection *conn;
  GError *err = NULL;
  int fds[2];
  GUnixFDList *fdlist;
  int idx;
  GVariantBuilder opts;
  GVariant *params;
  GVariant *map;
  GVariant *typev;
  const char *type = NULL;
  const char *method;
  guint32 w = 0;
  guint32 h = 0;
  guint32 stride = 0;
  guint32 format = 0;
  unsigned char *raw = NULL;
  size_t need;
  size_t got = 0;
  gint64 deadline;
  cairo_surface_t *surf = NULL;

  if (!moonui_kwin_enabled()) return NULL;
  moonui_kwin_ensure();
  conn = moonui_kwin_conn;
  if (conn == NULL) return NULL;
  if (pipe(fds) != 0) return NULL;
  fdlist = g_unix_fd_list_new();
  idx = g_unix_fd_list_append(fdlist, fds[1], &err);
  /* 本进程持有的写端副本立刻关掉；GUnixFDList 自己 dup 了一份。 */
  close(fds[1]);
  if (idx < 0) {
    if (err != NULL) g_error_free(err);
    close(fds[0]);
    g_object_unref(fdlist);
    return NULL;
  }
  fcntl(fds[0], F_SETFL, O_NONBLOCK);
  g_variant_builder_init(&opts, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&opts, "{sv}", "native-resolution",
                        g_variant_new_boolean(TRUE));
  g_variant_builder_add(&opts, "{sv}", "include-cursor",
                        g_variant_new_boolean(include_cursor != 0));
  if (mode == 1) {
    method = "CaptureWindow";
    params = g_variant_new("(sa{sv}h)", arg, &opts, (gint32)idx);
  } else if (mode == 2) {
    method = "CaptureScreen";
    params = g_variant_new("(sa{sv}h)", arg, &opts, (gint32)idx);
  } else {
    method = "CaptureArea";
    params = g_variant_new("(iiuua{sv}h)", ax, ay, (guint32)aw, (guint32)ah,
                           &opts, (gint32)idx);
  }
  moonui_kwin_shot_state.done = 0;
  moonui_kwin_shot_state.reply = NULL;
  moonui_kwin_shot_state.err = NULL;
  g_dbus_connection_call_with_unix_fd_list(
      conn, "org.kde.KWin.ScreenShot2", "/org/kde/KWin/ScreenShot2",
      "org.kde.KWin.ScreenShot2", method, params, G_VARIANT_TYPE("(a{sv})"),
      G_DBUS_CALL_FLAGS_NONE, 3000, fdlist, NULL, moonui_kwin_shot_on_reply,
      &moonui_kwin_shot_state);
  deadline = g_get_monotonic_time() + 3 * G_USEC_PER_SEC;
  while (!moonui_kwin_shot_state.done &&
         g_get_monotonic_time() < deadline) {
    g_main_context_iteration(NULL, FALSE);
    g_usleep(1000);
  }
  g_object_unref(fdlist);
  if (moonui_kwin_shot_state.reply == NULL) {
    if (moonui_kwin_shot_state.err != NULL) {
      g_error_free(moonui_kwin_shot_state.err);
      moonui_kwin_shot_state.err = NULL;
    }
    close(fds[0]);
    return NULL;
  }
  map = g_variant_get_child_value(moonui_kwin_shot_state.reply, 0);
  typev = g_variant_lookup_value(map, "type", G_VARIANT_TYPE_STRING);
  if (typev != NULL) type = g_variant_get_string(typev, NULL);
  if (type == NULL || strcmp(type, "raw") != 0 ||
      !g_variant_lookup(map, "width", "u", &w) ||
      !g_variant_lookup(map, "height", "u", &h) ||
      !g_variant_lookup(map, "stride", "u", &stride) ||
      !g_variant_lookup(map, "format", "u", &format) || w == 0 || h == 0 ||
      stride < w * 4) {
    goto done;
  }
  need = (size_t)stride * (size_t)h;
  raw = malloc(need);
  if (raw == NULL) goto done;
  while (got < need && g_get_monotonic_time() < deadline) {
    struct pollfd pfd = {fds[0], POLLIN, 0};
    if (poll(&pfd, 1, 50) > 0) {
      ssize_t n = read(fds[0], raw + got, need - got);
      if (n > 0) {
        got += (size_t)n;
      } else if (n == 0) {
        break;
      }
    }
    g_main_context_iteration(NULL, FALSE);
  }
  if (got >= need) {
    surf = moonui_kwin_raw_surface(raw, got, (int)w, (int)h, (int)stride,
                                   (int)format);
  }
done:
  if (typev != NULL) g_variant_unref(typev);
  if (map != NULL) g_variant_unref(map);
  g_variant_unref(moonui_kwin_shot_state.reply);
  moonui_kwin_shot_state.reply = NULL;
  free(raw);
  close(fds[0]);
  return surf;
}

/* 按点抓最上层外部窗口（`T438` 契约，`T498` Linux 真实现）。两步：KWin 脚本
 * 按点找窗拿 `internalId`，再让 ScreenShot2 的 CaptureWindow 只拍它——不吃遮挡，
 * 与 mac 的 SCContentFilter(desktopIndependentWindow:) 同一效果。
 * 找不到窗 / 非 KDE / 格式不认识 → 空包，调用方回落到屏幕裁剪。 */
moonbit_bytes_t moonui_native_window_capture_at(int x, int y) {
  char id[160];
  cairo_surface_t *surf;
  moonbit_bytes_t out;
  int ok = 0;

  if (!moonui_kwin_ctl_window_at(x, y, id, (int)sizeof(id))) {
    return moonbit_make_bytes(0, 0);
  }
  surf = moonui_kwin_shoot(id, 0, 0, 0, 0, 0, 1);
  if (surf == NULL) return moonbit_make_bytes(0, 0);
  out = moonui_screen_surface_png_ok(surf, &ok);
  cairo_surface_destroy(surf);
  return ok ? out : moonbit_make_bytes(0, 0);
}

/* 抓屏是否带鼠标指针（`T491`）。KWin 路径读这个进程级开关（`include-cursor`），
 * portal 回落路径本来就不合成指针。0 = 成功收下。 */
static int moonui_screen_cursor_on = 0;

int moonui_native_screen_capture_cursor(int on) {
  moonui_screen_cursor_on = on != 0;
  return 0;
}

moonbit_bytes_t moonui_native_screen_capture(int x, int y, int w, int h) {
  GDBusConnection *conn;
  GError *err = 0;
  GVariantBuilder opts;
  GVariant *params;
  GVariant *reply;
  /* "(o)" 的 o 取的是字符串指针（g_variant_get 内部会复制），不是 GVariant*；
   * 用完 g_free。 */
  gchar *request_path = 0;
  guint sub;
  MoonuiScreenCaptureState st;
  gint64 deadline;
  char *filename;
  cairo_surface_t *src;
  cairo_surface_t *surf;
  cairo_t *cr;
  GByteArray *bytes;
  moonbit_bytes_t out;

  if (w <= 0 || h <= 0) {
    return moonbit_make_bytes(0, 0);
  }
  conn = g_bus_get_sync(G_BUS_TYPE_SESSION, 0, &err);
  if (conn == 0) {
    if (err != 0) {
      g_error_free(err);
    }
    return moonbit_make_bytes(0, 0);
  }

  g_variant_builder_init(&opts, G_VARIANT_TYPE("a{sv}"));
  /* interactive=false：由 example 自己的覆盖窗做选区，不再弹 portal 的选区 UI；
   * 但 portal 实现仍可能按自己的策略要求授权，那是系统的决定。 */
  g_variant_builder_add(&opts, "{sv}", "interactive", g_variant_new_boolean(FALSE));
  params = g_variant_new("(sa{sv})", "", &opts);
  reply = g_dbus_connection_call_sync(
      conn, "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
      "org.freedesktop.portal.Screenshot", "Screenshot", params, 0,
      G_DBUS_CALL_FLAGS_NONE, 10000, 0, &err);
  if (reply == 0) {
    if (err != 0) {
      g_error_free(err);
    }
    g_object_unref(conn);
    return moonbit_make_bytes(0, 0);
  }

  g_variant_get(reply, "(o)", &request_path);
  if (request_path == 0) {
    g_variant_unref(reply);
    g_object_unref(conn);
    return moonbit_make_bytes(0, 0);
  }
  st.done = 0;
  st.uri = 0;
  sub = g_dbus_connection_signal_subscribe(
      conn, "org.freedesktop.portal.Desktop", "org.freedesktop.portal.Request",
      "Response", request_path, 0, G_DBUS_SIGNAL_FLAGS_NONE,
      moonui_screen_on_response, &st, 0);

  deadline = g_get_monotonic_time() + 15 * G_USEC_PER_SEC;
  while (!st.done && g_get_monotonic_time() < deadline) {
    g_main_context_iteration(0, FALSE);
    g_usleep(10000);
  }
  g_dbus_connection_signal_unsubscribe(conn, sub);
  g_variant_unref(reply);
  g_object_unref(conn);
  g_free(request_path);

  if (st.uri == 0) {
    /* 取消 / 超时 / X11 下 portal 不存在：空 bytes 是契约里的失败。 */
    return moonbit_make_bytes(0, 0);
  }
  filename = g_filename_from_uri(st.uri, 0, 0);
  g_free(st.uri);
  if (filename == 0) {
    return moonbit_make_bytes(0, 0);
  }

  src = cairo_image_surface_create_from_png(filename);
  g_free(filename);
  if (cairo_surface_status(src) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(src);
    return moonbit_make_bytes(0, 0);
  }
  surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  cr = cairo_create(surf);
  cairo_set_source_surface(cr, src, (double)-x, (double)-y);
  cairo_paint(cr);
  cairo_destroy(cr);
  cairo_surface_destroy(src);

  bytes = g_byte_array_new();
  if (cairo_surface_write_to_png_stream(surf, moonui_screen_write_cb, bytes) !=
      CAIRO_STATUS_SUCCESS) {
    g_byte_array_unref(bytes);
    cairo_surface_destroy(surf);
    return moonbit_make_bytes(0, 0);
  }
  cairo_surface_destroy(surf);
  out = moonbit_make_bytes((int)bytes->len, 0);
  if (bytes->len > 0) {
    memcpy(out, bytes->data, (size_t)bytes->len);
  }
  g_byte_array_unref(bytes);
  return out;
}

/* 按显示器抓屏（`T440`）：声明与口径见 adapter.h 的
 * `moonui_native_screen_capture_display` 段注。
 *
 * portal 的 Screenshot 只给"整块桌面"一张图，没有按显示器抓的口子，所以这里
 * 先走同一条整屏截图链，再按第 index 块 monitor 的偏移裁剪。坐标口径：portal
 * 图是全桌面**物理像素**、原点在桌面左上；GDK 的 monitor geometry 是**点**，
 * 乘该屏 scale 变成物理像素。混合 DPI 下这份换算与合成器实际合成不一定逐像素
 * 吻合（已知边界），单屏 / 同倍率多屏是对的。
 *
 * 与 `screen_capture` 共用响应订阅与 PNG 编解码，代码原样复用：截整屏 → 按
 * monitor 物理矩形裁。 */
static cairo_surface_t *moonui_screen_portal_whole(void) {
  GDBusConnection *conn;
  GError *err = 0;
  GVariantBuilder opts;
  GVariant *params;
  GVariant *reply;
  /* 同上："(o)" 直接取字符串指针，用完 g_free。 */
  gchar *request_path = 0;
  guint sub;
  MoonuiScreenCaptureState st;
  gint64 deadline;
  char *filename;
  cairo_surface_t *surf;

  conn = g_bus_get_sync(G_BUS_TYPE_SESSION, 0, &err);
  if (conn == 0) {
    if (err != 0) {
      g_error_free(err);
    }
    return 0;
  }
  g_variant_builder_init(&opts, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&opts, "{sv}", "interactive", g_variant_new_boolean(FALSE));
  params = g_variant_new("(sa{sv})", "", &opts);
  reply = g_dbus_connection_call_sync(
      conn, "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
      "org.freedesktop.portal.Screenshot", "Screenshot", params, 0,
      G_DBUS_CALL_FLAGS_NONE, 10000, 0, &err);
  if (reply == 0) {
    if (err != 0) {
      g_error_free(err);
    }
    g_object_unref(conn);
    return 0;
  }
  g_variant_get(reply, "(o)", &request_path);
  if (request_path == 0) {
    g_variant_unref(reply);
    g_object_unref(conn);
    return 0;
  }
  st.done = 0;
  st.uri = 0;
  sub = g_dbus_connection_signal_subscribe(
      conn, "org.freedesktop.portal.Desktop", "org.freedesktop.portal.Request",
      "Response", request_path, 0, G_DBUS_SIGNAL_FLAGS_NONE,
      moonui_screen_on_response, &st, 0);
  deadline = g_get_monotonic_time() + 15 * G_USEC_PER_SEC;
  while (!st.done && g_get_monotonic_time() < deadline) {
    g_main_context_iteration(0, FALSE);
    g_usleep(10000);
  }
  g_dbus_connection_signal_unsubscribe(conn, sub);
  g_variant_unref(reply);
  g_object_unref(conn);
  g_free(request_path);
  if (st.uri == 0) {
    return 0;
  }
  filename = g_filename_from_uri(st.uri, 0, 0);
  g_free(st.uri);
  if (filename == 0) {
    return 0;
  }
  surf = cairo_image_surface_create_from_png(filename);
  g_free(filename);
  if (cairo_surface_status(surf) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(surf);
    return 0;
  }
  return surf;
}

moonbit_bytes_t moonui_native_screen_capture_display(int index, int x, int y,
                                                     int w, int h) {
  GdkDisplay *d;
  GListModel *mons;
  GdkMonitor *m;
  GdkRectangle geo;
  double scale = 1.0;
  cairo_surface_t *whole;
  cairo_surface_t *surf;
  cairo_t *cr;
  GByteArray *bytes;
  moonbit_bytes_t out;
  if (index < 0 || w <= 0 || h <= 0) {
    return moonbit_make_bytes(0, 0);
  }
  d = gdk_display_get_default();
  if (d == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  mons = gdk_display_get_monitors(d);
  if (mons == NULL || (guint)index >= g_list_model_get_n_items(mons)) {
    return moonbit_make_bytes(0, 0);
  }
  m = (GdkMonitor *)g_list_model_get_item(mons, (guint)index);
  if (m == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  gdk_monitor_get_geometry(m, &geo);
  /* 分数缩放真值（125% → 1.25）：portal 图是物理像素，逻辑点 × 它才是物理
   * 偏移；整数 API 会把 1.25 取整成 2，偏移凭空放大。 */
  {
    double fs = moonui_monitor_scale_frac(m);
    if (fs <= 0) fs = 1.0;
    scale = fs;
  }
  g_object_unref(m);
  whole = moonui_screen_portal_whole();
  if (whole == 0) {
    return moonbit_make_bytes(0, 0);
  }
  surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  cr = cairo_create(surf);
  /* portal 图是物理像素；monitor geometry 是点。源偏移 = 屏点在桌面的物理
   * 位置 + 块内物理偏移。 */
  cairo_set_source_surface(cr, whole,
                           (double)-(geo.x * scale + x),
                           (double)-(geo.y * scale + y));
  cairo_paint(cr);
  cairo_destroy(cr);
  cairo_surface_destroy(whole);
  bytes = g_byte_array_new();
  if (cairo_surface_write_to_png_stream(surf, moonui_screen_write_cb, bytes) !=
      CAIRO_STATUS_SUCCESS) {
    g_byte_array_unref(bytes);
    cairo_surface_destroy(surf);
    return moonbit_make_bytes(0, 0);
  }
  cairo_surface_destroy(surf);
  out = moonbit_make_bytes((int)bytes->len, 0);
  if (bytes->len > 0) {
    memcpy(out, bytes->data, (size_t)bytes->len);
  }
  g_byte_array_unref(bytes);
  return out;
}

/* `T499` 录屏的 KWin 路径：按显示器抓一块物理矩形，先求它的全局逻辑矩形
 * （monitor 逻辑原点 + 块内逻辑偏移），用 CaptureArea + native-resolution 拿
 * 物理像素，再缩到 out_w×out_h。成功时 *ok=1。 */
static moonbit_bytes_t moonui_screen_capture_display_scaled_kwin(
    int index, int x, int y, int w, int h, int out_w, int out_h, int *ok) {
  GdkDisplay *d;
  GListModel *mons;
  GdkMonitor *m;
  GdkRectangle geo;
  char screen[128];
  int sw;
  int sh;
  cairo_surface_t *src;
  cairo_surface_t *dst;
  cairo_t *cr;
  moonbit_bytes_t out;

  *ok = 0;
  if (w <= 0 || h <= 0 || out_w <= 0 || out_h <= 0) {
    return moonbit_make_bytes(0, 0);
  }
  d = gdk_display_get_default();
  if (d == NULL) return moonbit_make_bytes(0, 0);
  mons = gdk_display_get_monitors(d);
  if (mons == NULL || (guint)index >= g_list_model_get_n_items(mons)) {
    return moonbit_make_bytes(0, 0);
  }
  m = (GdkMonitor *)g_list_model_get_item(mons, (guint)index);
  if (m == NULL) return moonbit_make_bytes(0, 0);
  gdk_monitor_get_geometry(m, &geo);
  g_object_unref(m);
  /* CaptureArea 对非交互调用方回黑帧（真机取证见 moonui_kwin_shoot 段注），
   * 改用 CaptureScreen 抓整块屏再本地裁 (x,y,w,h)。 */
  if (!moonui_kwin_ctl_find_screen(geo.x, geo.y, geo.width, geo.height, screen,
                                   (int)sizeof(screen))) {
    return moonbit_make_bytes(0, 0);
  }
  src = moonui_kwin_shoot(screen, 0, 0, 0, 0, moonui_screen_cursor_on, 2);
  if (src == NULL) return moonbit_make_bytes(0, 0);
  sw = cairo_image_surface_get_width(src);
  sh = cairo_image_surface_get_height(src);
  if (sw <= 0 || sh <= 0) {
    cairo_surface_destroy(src);
    return moonbit_make_bytes(0, 0);
  }
  dst = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, out_w, out_h);
  if (cairo_surface_status(dst) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(dst);
    cairo_surface_destroy(src);
    return moonbit_make_bytes(0, 0);
  }
  cr = cairo_create(dst);
  /* 请求矩形是块内物理偏移；整屏物理帧里裁出它，再缩到 out 尺寸。 */
  cairo_scale(cr, (double)out_w / (double)w, (double)out_h / (double)h);
  cairo_set_source_surface(cr, src, (double)-x, (double)-y);
  cairo_paint(cr);
  cairo_destroy(cr);
  cairo_surface_destroy(src);
  out = moonui_screen_surface_png_ok(dst, ok);
  cairo_surface_destroy(dst);
  return out;
}

/* 按显示器抓屏并缩放输出（`T464` 录屏提速）：`T499` 起 KDE 上先走 KWin 的
 * CaptureScreen（物理分辨率，可带/不带指针；覆盖窗与录屏 HUD 因
 * `excludeFromCapture` 天然不进帧），本地裁出请求矩形再缩放；失败再回落 portal
 * 整屏截图。CaptureArea 不用——它对非交互调用方回黑帧（见
 * `moonui_kwin_shoot` 段注）。portal 没有排除档，`which != 0` 时与
 * `..._excluding_window` 同口径诚实返回空包——除非那只窗是已标屏保级
 * （level >= 2）的本进程窗，KWin 的排除已经生效。 */
moonbit_bytes_t moonui_native_screen_capture_display_scaled(
    int index, int x, int y, int w, int h, int out_w, int out_h,
    moonui_ptr which) {
  GdkDisplay *d;
  GListModel *mons;
  GdkMonitor *m;
  GdkRectangle geo;
  double scale = 1.0;
  cairo_surface_t *whole;
  cairo_surface_t *surf;
  cairo_t *cr;
  GByteArray *bytes;
  moonbit_bytes_t out;
  if (index < 0 || w <= 0 || h <= 0 || out_w <= 0 || out_h <= 0) {
    return moonbit_make_bytes(0, 0);
  }
  if (which == 0 || moonui_kwin_ctl_is_excluded_window(which)) {
    int ok = 0;
    moonbit_bytes_t kb = moonui_screen_capture_display_scaled_kwin(
        index, x, y, w, h, out_w, out_h, &ok);
    if (ok) return kb;
  }
  if (which != 0) {
    return moonbit_make_bytes(0, 0);
  }
  d = gdk_display_get_default();
  if (d == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  mons = gdk_display_get_monitors(d);
  if (mons == NULL || (guint)index >= g_list_model_get_n_items(mons)) {
    return moonbit_make_bytes(0, 0);
  }
  m = (GdkMonitor *)g_list_model_get_item(mons, (guint)index);
  if (m == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  gdk_monitor_get_geometry(m, &geo);
  /* 分数缩放真值，同上一条。 */
  {
    double fs = moonui_monitor_scale_frac(m);
    if (fs <= 0) fs = 1.0;
    scale = fs;
  }
  g_object_unref(m);
  whole = moonui_screen_portal_whole();
  if (whole == 0) {
    return moonbit_make_bytes(0, 0);
  }
  surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, out_w, out_h);
  cr = cairo_create(surf);
  /* 先缩放用户坐标，再裁源偏移：源偏移仍是"屏点在桌面的物理位置 + 块内
   * 物理偏移"，CTM 会把它按 1:1 采样到缩放后的目标上。 */
  cairo_scale(cr, (double)out_w / (double)w, (double)out_h / (double)h);
  cairo_set_source_surface(cr, whole, (double)-(geo.x * scale + x),
                           (double)-(geo.y * scale + y));
  cairo_paint(cr);
  cairo_destroy(cr);
  cairo_surface_destroy(whole);
  bytes = g_byte_array_new();
  if (cairo_surface_write_to_png_stream(surf, moonui_screen_write_cb, bytes) !=
      CAIRO_STATUS_SUCCESS) {
    g_byte_array_unref(bytes);
    cairo_surface_destroy(surf);
    return moonbit_make_bytes(0, 0);
  }
  cairo_surface_destroy(surf);
  out = moonbit_make_bytes((int)bytes->len, 0);
  if (bytes->len > 0) {
    memcpy(out, bytes->data, (size_t)bytes->len);
  }
  g_byte_array_unref(bytes);
  return out;
}

/* "只排除这一只窗"的按显示器抓屏（`T470`）：声明见 adapter.h 段注。
 *
 * portal 的截图没有排除档（它给的是 compositor 合成后的整张屏），所以这里
 * 诚实返回空包，调用方走"藏覆盖窗 → 等一拍 → 抓 → 叫回来"的老路。Wayland
 * 下调用方本来也把 `display_index` 留在 -1（走 `screen_capture` 那条），
 * 这条在 Linux 上目前只是形状对齐。 */
moonbit_bytes_t moonui_native_screen_capture_display_excluding_window(
    int index, int x, int y, int w, int h, moonui_ptr which) {
  (void)index;
  (void)x;
  (void)y;
  (void)w;
  (void)h;
  (void)which;
  return moonbit_make_bytes(0, 0);
}
