/* ================= Linux 桌面通知（org.freedesktop.Notifications） =========
 *
 * GTK4 没有"通知"API；桌面通知的标准通道是 session bus 上的
 * `org.freedesktop.Notifications.Notify`（dunst / Plasma / GNOME 是同一个
 * 接口，服务由 D-Bus 按需拉起）。这里同步把一条通知交给服务，成功即返回 0
 * ——契约要的是"投递请求交出去了"，不等用户真看到。
 *
 * 码表（adapter.h）：0 = 已交给系统；-1 = 文案没交出去；-2 = 还没 init；
 * -3 = 平台没接（连不上 session bus / 没有通知服务）。与 mac/Windows 半
 * 同一口径。
 *
 * `T500`：此前这里整条在 ABSENT 表里返 -3，`@platform-services.notify` 在
 * Linux 上只能抛 OperationFailed；现在接上标准 D-Bus 服务，不再需要新的
 * GTK/GtkApplication 依赖。
 */

int moonui_native_notify(const char *title, int title_len, const char *body,
                         int body_len) {
  GDBusConnection *conn;
  GVariantBuilder actions;
  GVariantBuilder hints;
  GVariant *rv;
  GError *err = NULL;
  const char *app;
  char *t;
  char *b;

  if (!moonui_inited) return -2;
  t = moonui_dup(title, title_len);
  b = moonui_dup(body, body_len);
  if (t == NULL && title_len > 0) return -1;
  if (b == NULL && body_len > 0) {
    free(t);
    return -1;
  }
  app = g_get_prgname();
  if (app == NULL || app[0] == '\0') app = "MoonUI";

  conn = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
  if (conn == NULL) {
    if (err != NULL) g_error_free(err);
    free(t);
    free(b);
    return -3;
  }
  g_variant_builder_init(&actions, G_VARIANT_TYPE("as"));
  g_variant_builder_init(&hints, G_VARIANT_TYPE("a{sv}"));
  /* Notify(app_name, replaces_id, app_icon, summary, body, actions, hints,
   * expire_timeout)：actions/hints 都空，超时 -1 交给服务默认。 */
  rv = g_dbus_connection_call_sync(
      conn, "org.freedesktop.Notifications",
      "/org/freedesktop/Notifications", "org.freedesktop.Notifications",
      "Notify",
      g_variant_new("(susssasa{sv}i)", app, (guint32)0, "",
                    t != NULL ? t : "", b != NULL ? b : "", &actions, &hints,
                    (gint32)-1),
      G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 1000, NULL, &err);
  g_object_unref(conn);
  free(t);
  free(b);
  if (rv == NULL) {
    if (err != NULL) g_error_free(err);
    return -3;
  }
  g_variant_unref(rv);
  return 0;
}
