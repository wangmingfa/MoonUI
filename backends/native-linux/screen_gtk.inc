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
  GVariant *path_value = 0;
  const gchar *request_path = 0;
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

  g_variant_get(reply, "(o)", &path_value);
  if (path_value == 0) {
    g_variant_unref(reply);
    g_object_unref(conn);
    return moonbit_make_bytes(0, 0);
  }
  request_path = g_variant_get_string(path_value, 0);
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
  g_variant_unref(path_value);
  g_variant_unref(reply);
  g_object_unref(conn);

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
