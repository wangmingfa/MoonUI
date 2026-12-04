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

/* 按显示器抓屏并缩放输出（`T464` 录屏提速）：与上一条同一份 portal 源，
 * 区别是目标 surface 直接建成 `out_w × out_h`，用 `cairo_scale` 在采样阶段
 * 缩好。portal 没有排除档，`which != 0` 时与 `..._excluding_window` 同口径
 * 诚实返回空包。 */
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
  if (which != 0) {
    return moonbit_make_bytes(0, 0);
  }
  if (index < 0 || w <= 0 || h <= 0 || out_w <= 0 || out_h <= 0) {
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
