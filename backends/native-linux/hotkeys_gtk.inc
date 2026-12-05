/* =========================================================================
 * MoonUI 原生后端 · Linux / GTK4 · 全局热键（GlobalShortcuts portal）——
 * T308（固定三键）+ T495（自定义一枚）。
 *
 * 本文件被 adapter_native_gtk.c 用 #include 收进**同一个翻译单元**（能看见
 * 那边的 static 状态与 prelude 的纯逻辑帮手，也不新增 prebuild 编译单元）。
 * 生成器扫描本文件里非 static 的 moonui_* 定义并从桩里剔除。
 *
 * 契约在 adapter.h 的「媒体键与全局热键」段（T181），本片接四条：
 *   hotkeys_set(fn, closure)  装固定三键回调（0 / -2 未初始化 / -3 portal 不可用）
 *   hotkey_probe(code)        探针：直接调已装回调（0 / -1 未装）
 *   hotkey_probe_id(id)       探针：走「注册号→命令码」映射表再调（0 / -1）
 *   hotkey_bind(fn, cl, chord, len, code)  自定义一枚（T495）
 * 固定三键的命令码与 mac 半 Carbon RegisterEventHotKey 共用一张：0 播放暂停 /
 * 1 下一首 / 2 上一首；注册号 0(Space)→0、1(Left)→2、2(Right)→1。
 *
 * 为什么是 portal 而不是 XGrabKey：Wayland 客户端不能像 X11 那样全局抓键
 * （compositor 独占输入），正路是 xdg-desktop-portal 的 GlobalShortcuts 接口
 * （GNOME 48+ / KDE 实现）。零新依赖：GDBus 住在 gio-2.0，gtk4 已链。
 *
 * 协议（本机 GNOME 51.1 / xdg-desktop-portal 1.22.1 实测，接口 version 2）：
 *   ① CreateSession(options{handle_token, session_handle_token}) → Request 路径；
 *      会话句柄经该 Request 的 Response(u, a{sv}) 信号回来（results.session_handle）。
 *      **session_handle_token 必给**——portal 1.22 缺它会断言崩溃（xdp-session.c:296
 *      session->token != NULL），不是回错误码，是把整只 portal 服务打崩。
 *   ② BindShortcuts(session, a(sa{sv}) shortcuts, parent_window, options{handle_token})
 *      → Request 路径；**这一步弹用户授权对话框**，用户同意/改键后 Response(0) 才算绑上。
 *      协议明写「一个会话只能 BindShortcuts 一次」——所以固定三键与自定义一枚
 *      必须各开一个会话，不能挤在同一条 BindShortcuts 里（T495）。
 *   ③ Activated(session, shortcut_id, timestamp, options) 信号：用户按下绑定的快捷键。
 *   ④ Session.Close：terminate / 换键时关会话，portal 释放快捷键。
 *
 * 异步武装语义（owner 拍板，与 mac 静默注册不同，写进契约）：hotkeys_set /
 * hotkey_bind 同步发 CreateSession 验 portal 可用性（不在 → -3，不谎报装上），
 * 随后立即返 0 =「已请求」，**不代表已生效**——BindShortcuts 的用户授权对话框
 * 同意后快捷键才真 firing。probe / probe_id 不依赖 portal，本地直接回流命令码。
 * 自定义键换键/撤键会关旧会话再开新会话，可能重新弹一次授权框；这是 portal
 * 契约决定的，不是实现偷懒。
 *
 * 线程纪律（T85①，与 mac handler 投主队列、MPRIS 投 g_idle_add 同一条）：
 * Activated 信号 handler 本就在主循环线程派发，但仍经 g_idle_add 投一拍再调
 * MoonBit 闭包。闭包纪律：复用 prelude 的 moonui_closure_id_replace。terminate
 * 经 moonui_gtk_hotkeys_clear_hook 收尾（两个槽一起清）。
 *
 * 证据边界（写清楚，别把判据绿当「桌面上一定对」）：
 *   - CI 跑 xvfb，没有 portal → hotkeys_set 走 -3 那条，真授权流在 CI 上跑不了。
 *     判据只钉「portal 缺席 → -3」「probe/probe_id 本地回流」「chord 纯逻辑映射」。
 *   - BindShortcuts 会弹对话框，自动化判据**不**真发它（不能在用户桌面上弹窗），
 *     真授权 + 真按快捷键的回流留 Linux 真机人工复验（linux-real-check.sh 清单 E 项）。
 *   - KDE 还要求 host app id（systemd app scope + 对应 `.desktop`）：终端直跑
 *     CreateSession 回 NotAllowed "An app id is required"，hotkey_bind 按 -3 并
 *     往 stderr 打原因；从桌面菜单/`.desktop` 启动才有宿主身份（T495 边界）。
 *   - 用户取消授权（Response≠0）时快捷键不 firing，但 probe 仍可验码回流；会话
 *     仍在，不重试绑定（再装一次只换回调，不重弹对话框）。自定义键下一次 bind
 *     会先关旧会话再开新会话，此时会重新弹框。
 * ========================================================================= */

#ifndef MOONUI_MOCK_GTK /* 假头不带 gio 的 GDBus，见 mock-gtk-check.sh */
#include <gio/gio.h>
#endif

#define MOONUI_PORTAL_DEST "org.freedesktop.portal.Desktop"
#define MOONUI_PORTAL_PATH "/org/freedesktop/portal/desktop"
#define MOONUI_GS_IFACE "org.freedesktop.portal.GlobalShortcuts"
#define MOONUI_REQ_IFACE "org.freedesktop.portal.Request"
#define MOONUI_SESS_IFACE "org.freedesktop.portal.Session"

#define MOONUI_HOTKEY_CUSTOM_ID "moonui-custom"

/* ---- 两个独立槽：固定三键（T308）与自定义一枚（T495）----
 * portal 的「一个会话只能 BindShortcuts 一次」把两者逼成了两个会话：各自
 * CreateSession / BindShortcuts / Activated，互不干扰。固定三键沿用 GTK
 * accelerator 写法（GNOME portal 前端按它解析）；自定义键按桌面选格式
 * （KDE 走 XDG shortcuts spec 的 LOGO/CTRL/ALT/SHIFT + xkb keysym，其余走
 * GTK accelerator），见 prelude 的 moonui_hotkey_parse_chord。 */
typedef struct MoonuiHotkeySlot {
  moonui_closure_id_fn fn;
  void *closure;
  GDBusConnection *conn;   /* g_bus_get_sync 给的，我们持一份 */
  char *session;           /* 会话对象路径（Response 给的） */
  char *pending_req;       /* 当前待响应的 Request 路径 */
  guint req_sub;           /* Request.Response 订阅 */
  guint activated_sub;     /* Activated 订阅（arg0 过滤本会话） */
  int stage;               /* 0 idle / 1 建会话 / 2 绑定 / 3 已绑 */
  int token;               /* handle_token 计数器，防路径撞 */
  int serial;              /* 关闭/换键时递增，作废旧异步回调 */
  int active;              /* 这一槽当前是否要装 */
  int kind;                /* 0 固定三键 / 1 自定义一枚 */
  int code;                /* 自定义槽用；固定槽忽略 */
  char *trigger;           /* 自定义槽的 preferred-trigger；固定槽 NULL */
} MoonuiHotkeySlot;

static MoonuiHotkeySlot moonui_hotkey_fixed = {0};
static MoonuiHotkeySlot moonui_hotkey_custom = {.kind = 1};

/* ---- 投主循环再调闭包（T85①）---- */
typedef struct MoonuiHotkeyEvent {
  MoonuiHotkeySlot *slot;
  int serial;
  int code;
} MoonuiHotkeyEvent;

static gboolean moonui_hotkey_dispatch_idle(gpointer data) {
  MoonuiHotkeyEvent *ev = (MoonuiHotkeyEvent *)data;
  MoonuiHotkeySlot *slot = ev->slot;
  /* 读到的是**当下**的闭包：terminate / 换键若已清掉或换新，按 serial 作废旧事件。 */
  if (slot != NULL && ev->serial == slot->serial && slot->fn != 0 &&
      slot->closure != 0) {
    slot->fn(slot->closure, ev->code);
  }
  g_free(ev);
  return G_SOURCE_REMOVE;
}

static void moonui_hotkey_dispatch(MoonuiHotkeySlot *slot, int code) {
  MoonuiHotkeyEvent *ev;
  if (slot == NULL || slot->fn == 0 || slot->closure == 0) {
    return;
  }
  ev = g_new0(MoonuiHotkeyEvent, 1);
  ev->slot = slot;
  ev->serial = slot->serial;
  ev->code = code;
  g_idle_add(moonui_hotkey_dispatch_idle, ev);
}

/* ---- Activated：用户按下绑定的快捷键 ---- */
static void moonui_hotkey_on_activated(GDBusConnection *conn,
                                       const gchar *sender,
                                       const gchar *path,
                                       const gchar *iface,
                                       const gchar *signal,
                                       GVariant *params,
                                       gpointer user_data) {
  MoonuiHotkeySlot *slot = (MoonuiHotkeySlot *)user_data;
  const gchar *sid = NULL;
  GVariant *opts = NULL;
  (void)conn; (void)sender; (void)path; (void)iface; (void)signal;
  /* params: (o session_handle, s shortcut_id, t timestamp, a{sv} options) */
  g_variant_get(params, "(&o&s&t@a{sv})", NULL, &sid, NULL, &opts);
  if (slot != NULL && sid != NULL) {
    if (slot->kind == 1) {
      if (g_strcmp0(sid, MOONUI_HOTKEY_CUSTOM_ID) == 0) {
        moonui_hotkey_dispatch(slot, slot->code);
      }
    } else {
      int idx = moonui_hotkey_idx_of_shortcut(sid);
      if (idx >= 0) {
        moonui_hotkey_dispatch(slot, moonui_hotkey_id_to_code(idx));
      }
    }
  }
  if (opts != NULL) {
    g_variant_unref(opts);
  }
}

/* ---- 异步 BindShortcuts 的调用上下文：serial 防旧回调写进新会话 ---- */
typedef struct MoonuiHotkeyCall {
  MoonuiHotkeySlot *slot;
  int serial;
} MoonuiHotkeyCall;

static void moonui_hotkey_bind_cb(GObject *src, GAsyncResult *res,
                                  gpointer user_data) {
  MoonuiHotkeyCall *call = (MoonuiHotkeyCall *)user_data;
  MoonuiHotkeySlot *slot = call != NULL ? call->slot : NULL;
  GVariant *ret = NULL;
  GError *err = NULL;
  ret = g_dbus_connection_call_finish(G_DBUS_CONNECTION(src), res, &err);
  if (err != NULL) {
    /* 诊断用：BindShortcuts 失败通常意味用户取消了授权，或桌面不认这个
     * preferred-trigger；落到 stderr（桌面菜单启动时进 journal）便于排查。 */
    g_printerr("moonui: GlobalShortcuts BindShortcuts failed: %s\n",
               err->message);
    g_error_free(err);
    if (slot != NULL && call->serial == slot->serial) {
      slot->stage = 0;
    }
  } else if (ret != NULL) {
    if (slot != NULL && call->serial == slot->serial) {
      const gchar *req = NULL;
      g_variant_get(ret, "(&o)", &req);
      g_free(slot->pending_req);
      slot->pending_req = g_strdup(req);
    }
    g_variant_unref(ret);
  }
  g_free(call);
}

/* ---- 关会话（不碰闭包/trigger；换键与 terminate 共用）---- */
static void moonui_hotkey_slot_close_session(MoonuiHotkeySlot *slot) {
  if (slot == NULL) return;
  slot->serial += 1;
  if (slot->conn != NULL) {
    if (slot->req_sub != 0) {
      g_dbus_connection_signal_unsubscribe(slot->conn, slot->req_sub);
      slot->req_sub = 0;
    }
    if (slot->activated_sub != 0) {
      g_dbus_connection_signal_unsubscribe(slot->conn, slot->activated_sub);
      slot->activated_sub = 0;
    }
    if (slot->session != NULL) {
      /* 关会话（异步，不阻塞主循环）：portal 释放绑定的快捷键。 */
      g_dbus_connection_call(slot->conn, MOONUI_PORTAL_DEST, slot->session,
                             MOONUI_SESS_IFACE, "Close", NULL, NULL,
                             G_DBUS_CALL_FLAGS_NONE, -1, NULL, NULL, NULL);
    }
    g_object_unref(slot->conn);
    slot->conn = NULL;
  }
  g_free(slot->session);
  slot->session = NULL;
  g_free(slot->pending_req);
  slot->pending_req = NULL;
  slot->stage = 0;
}

/* ---- 清一槽（关会话 + 松闭包 + 清 trigger）---- */
static void moonui_hotkey_slot_clear(MoonuiHotkeySlot *slot) {
  if (slot == NULL) return;
  moonui_hotkey_slot_close_session(slot);
  if (slot->closure != 0) {
    moonbit_decref(slot->closure);
    slot->closure = 0;
  }
  slot->fn = 0;
  g_free(slot->trigger);
  slot->trigger = NULL;
  slot->code = 0;
  slot->active = 0;
}

static void moonui_hotkeys_clear_all(void) {
  moonui_hotkey_slot_clear(&moonui_hotkey_fixed);
  moonui_hotkey_slot_clear(&moonui_hotkey_custom);
  moonui_gtk_hotkeys_clear_hook = NULL;
}

/* ---- 发起 BindShortcuts（弹用户授权对话框；异步，不阻塞主循环）---- */
static void moonui_hotkey_slot_bind_now(MoonuiHotkeySlot *slot) {
  GVariantBuilder shortcuts, opts, params;
  GVariant *sc, *op, *args;
  MoonuiHotkeyCall *call;
  char tok[64];
  int i;
  if (slot == NULL || slot->conn == NULL || slot->session == NULL) return;
  slot->stage = 2;
  slot->token += 1;
  snprintf(tok, sizeof(tok), "moonui_hk_bind_%d_%d", slot->kind, slot->token);
  g_variant_builder_init(&shortcuts, G_VARIANT_TYPE("a(sa{sv})"));
  if (slot->kind == 0) {
    for (i = 0; i < 3; ++i) {
      char id[16];
      GVariantBuilder one;
      GVariant *onev;
      snprintf(id, sizeof(id), "moonui-%d", i);
      g_variant_builder_init(&one, G_VARIANT_TYPE("a{sv}"));
      g_variant_builder_add(&one, "{sv}", "description",
                            g_variant_new_string(moonui_hotkey_desc(i)));
      g_variant_builder_add(&one, "{sv}", "preferred-trigger",
                            g_variant_new_string(moonui_hotkey_trigger(i)));
      /* 先 end 成 GVariant 再以 "(s@a{sv})" 加入：格式里裸 "a{sv}" 让 GLib 期望
       * 一个 GVariantBuilder*，嵌在元组格式里会错乱地把外层 shortcuts builder 判
       * 成 invalid（builder_end 返 NULL → g_variant_new 拿 null 数组 abort，真机
       * 启动即崩）。"@a{sv}" 收已构建的 GVariant*，是嵌套容器的正路（/tmp 探针实证）。 */
      onev = g_variant_builder_end(&one);
      g_variant_builder_add(&shortcuts, "(s@a{sv})", id, onev);
    }
  } else {
    GVariantBuilder one;
    GVariant *onev;
    g_variant_builder_init(&one, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&one, "{sv}", "description",
                          g_variant_new_string("Screenshot"));
    g_variant_builder_add(&one, "{sv}", "preferred-trigger",
                          g_variant_new_string(slot->trigger != NULL
                                                   ? slot->trigger
                                                   : ""));
    onev = g_variant_builder_end(&one);
    g_variant_builder_add(&shortcuts, "(s@a{sv})", MOONUI_HOTKEY_CUSTOM_ID, onev);
  }
  sc = g_variant_builder_end(&shortcuts);
  g_variant_builder_init(&opts, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&opts, "{sv}", "handle_token", g_variant_new_string(tok));
  op = g_variant_builder_end(&opts);
  /* params: (o session, a(sa{sv}) shortcuts, s parent_window, a{sv} options)。
   * 用 builder 拼整条，避免 g_variant_new 对嵌套数组的格式歧义。容器参数同样
   * 用 "@" 前缀收已构建的 GVariant*（sc / op），不用裸数组格式（同上一课）。 */
  g_variant_builder_init(&params, G_VARIANT_TYPE("(oa(sa{sv})sa{sv})"));
  g_variant_builder_add(&params, "o", slot->session);
  g_variant_builder_add(&params, "@a(sa{sv})", sc);
  g_variant_builder_add(&params, "s", "");
  g_variant_builder_add(&params, "@a{sv}", op);
  args = g_variant_builder_end(&params);
  call = g_new0(MoonuiHotkeyCall, 1);
  call->slot = slot;
  call->serial = slot->serial;
  g_dbus_connection_call(slot->conn, MOONUI_PORTAL_DEST, MOONUI_PORTAL_PATH,
                         MOONUI_GS_IFACE, "BindShortcuts", args,
                         G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, -1, NULL,
                         moonui_hotkey_bind_cb, call);
}

/* ---- Request.Response：建会话 / 绑定两步都经它（按槽的 pending_req 过滤）---- */
static void moonui_hotkey_on_response(GDBusConnection *conn,
                                      const gchar *sender,
                                      const gchar *path,
                                      const gchar *iface,
                                      const gchar *signal,
                                      GVariant *params,
                                      gpointer user_data) {
  MoonuiHotkeySlot *slot = (MoonuiHotkeySlot *)user_data;
  guint32 response = 1;
  GVariant *results = NULL;
  (void)conn; (void)sender; (void)iface; (void)signal;
  if (slot == NULL || slot->pending_req == NULL ||
      g_strcmp0(path, slot->pending_req) != 0) {
    return;
  }
  /* params: (u response, a{sv} results) */
  g_variant_get(params, "(u@a{sv})", &response, &results);
  if (slot->stage == 1) {
    /* CreateSession 的响应：results.session_handle 是会话对象路径。
     * 它在 a{sv} 里是 v(s)——portal 发的是字符串 s 而非对象路径 o，故
     * g_variant_lookup("&o") 类型不符取不到。用 lookup_value(NULL) 自动拆 v
     * 拿内层值，再 get_string（s/o 都吃得）。 */
    if (response == 0 && results != NULL) {
      GVariant *sess_val = g_variant_lookup_value(results, "session_handle", NULL);
      if (sess_val != NULL) {
        const gchar *sess = g_variant_get_string(sess_val, NULL);
        if (sess != NULL) {
          slot->session = g_strdup(sess);
          /* 订阅 Activated，arg0 过滤本会话（只收我们这条会话的快捷键）。 */
          slot->activated_sub = g_dbus_connection_signal_subscribe(
              slot->conn, MOONUI_PORTAL_DEST, MOONUI_GS_IFACE, "Activated",
              NULL, slot->session, G_DBUS_SIGNAL_FLAGS_NONE,
              moonui_hotkey_on_activated, slot, NULL);
          moonui_hotkey_slot_bind_now(slot);
        }
        g_variant_unref(sess_val);
      }
    }
    if (slot->session == NULL) {
      /* 建会话失败：复位。hotkeys_set / hotkey_bind 早已返 0，这条路静默不通
       *（证据边界）。 */
      slot->stage = 0;
    }
  } else if (slot->stage == 2) {
    /* 绑定响应：0 = 用户授权成功；非 0 = 取消，快捷键不 firing（probe 仍可验）。 */
    slot->stage = (response == 0) ? 3 : 0;
  }
  if (results != NULL) {
    g_variant_unref(results);
  }
  g_free(slot->pending_req);
  slot->pending_req = NULL;
}

/* ---- 按桌面选 preferred-trigger 写法 ----
 * portal 的契约指向 XDG shortcuts spec（KDE 按它解析：LOGO/CTRL/ALT/SHIFT +
 * xkb keysym）；GNOME 的 portal 前端历史上按 GTK accelerator 收。两者键名
 * 同源，只差修饰键写法。默认 spec（KDE 是本刀目标），GNOME 走 GTK 写法。 */
static int moonui_hotkey_trigger_format(void) {
  const char *d = g_getenv("XDG_CURRENT_DESKTOP");
  if (d == NULL) d = g_getenv("XDG_SESSION_DESKTOP");
  if (d == NULL) return 0;
  if (strstr(d, "KDE") != NULL || strstr(d, "Plasma") != NULL) return 0;
  return 1;
}

/* ---- 确保会话已请求（同步 CreateSession；异步绑定在 Response 里接）---- */
static int moonui_hotkey_slot_ensure(MoonuiHotkeySlot *slot) {
  GError *err = NULL;
  GVariant *ret = NULL;
  GVariantBuilder opts;
  char sess_tok[64], req_tok[64];
  const gchar *req = NULL;
  GVariant *dict;
  if (slot == NULL) return -2;
  if (slot->stage != 0) return 0; /* 已武装或在途：只换回调，不重弹对话框 */
  if (slot->conn != NULL || slot->session != NULL) {
    moonui_hotkey_slot_close_session(slot);
  }
  slot->conn = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
  if (err != NULL || slot->conn == NULL) {
    if (err != NULL) {
      g_printerr("moonui: GlobalShortcuts session bus failed: %s\n",
                 err->message);
      g_error_free(err);
    }
    return -3; /* 无会话总线 / portal 不可用：诚实报缺席，不谎报装上。 */
  }
  /* 先订阅 Request.Response（按 pending_req 路径过滤），再发 CreateSession，
   * 免得响应先到、订阅在后漏掉。 */
  slot->req_sub = g_dbus_connection_signal_subscribe(
      slot->conn, MOONUI_PORTAL_DEST, MOONUI_REQ_IFACE, "Response",
      NULL, NULL, G_DBUS_SIGNAL_FLAGS_NONE, moonui_hotkey_on_response, slot, NULL);
  slot->token += 1;
  snprintf(sess_tok, sizeof(sess_tok), "moonui_hk_sess_%d_%d", slot->kind,
           slot->token);
  snprintf(req_tok, sizeof(req_tok), "moonui_hk_req_%d_%d", slot->kind,
           slot->token);
  g_variant_builder_init(&opts, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&opts, "{sv}", "handle_token",
                        g_variant_new_string(req_tok));
  g_variant_builder_add(&opts, "{sv}", "session_handle_token",
                        g_variant_new_string(sess_tok));
  /* CreateSession 同步发：portal 不在（xvfb / 非 GNOME）这里就报错 → -3。
   * session_handle_token 必给——portal 1.22 缺它会断言崩溃（见头注）。
   * 参数必须是元组 (a{sv})，不能是裸 a{sv}：裸字典会被序列化成空体 ()，portal
   * 回 InvalidArgs，而 call_sync 把这条错误吞成 NULL/无 err——真机上会误判 -3。
   * 用 g_variant_new_tuple 包一层（BindShortcuts 的 builder 本就是元组，无此坑）。 */
  dict = g_variant_builder_end(&opts);
  ret = g_dbus_connection_call_sync(slot->conn, MOONUI_PORTAL_DEST,
                                    MOONUI_PORTAL_PATH, MOONUI_GS_IFACE,
                                    "CreateSession", g_variant_new_tuple(&dict, 1),
                                    G_VARIANT_TYPE("(o)"),
                                    G_DBUS_CALL_FLAGS_NONE, -1, NULL, &err);
  if (err != NULL || ret == NULL) {
    if (err != NULL) {
      /* KDE 上最常见的失败：terminal/Chromium scope 没有 app id →
       * NotAllowed "An app id is required"；从桌面菜单/应用 scope 启动才有，
       * 见 T495 的边界。 */
      g_printerr("moonui: GlobalShortcuts CreateSession failed: %s\n",
                 err->message);
      g_error_free(err);
    }
    g_dbus_connection_signal_unsubscribe(slot->conn, slot->req_sub);
    slot->req_sub = 0;
    g_object_unref(slot->conn);
    slot->conn = NULL;
    return -3;
  }
  g_variant_get(ret, "(&o)", &req);
  slot->pending_req = g_strdup(req);
  g_variant_unref(ret);
  slot->stage = 1;
  return 0; /* 异步武装：会话已请求，绑定授权后才 firing（证据边界见头注）。 */
}

/* ---- 四条 ABI ---- */
int moonui_native_hotkeys_set(moonui_closure_id_fn fn, void *closure) {
  if (!moonui_inited) {
    return -2;
  }
  moonui_closure_id_replace(&moonui_hotkey_fixed.fn,
                            &moonui_hotkey_fixed.closure, fn, closure);
  moonui_hotkey_fixed.active = 1;
  /* 无论 portal 成败，terminate 都要松这份闭包：钩子先挂上。portal 缺席返 -3 时
   * 闭包已装（probe / probe_id 仍可验码回流），但 stage 留 0、不挂会话。 */
  moonui_gtk_hotkeys_clear_hook = moonui_hotkeys_clear_all;
  if (moonui_hotkey_fixed.stage != 0) {
    return 0; /* 已武装：只换回调，不重弹对话框（mac 半重复调用同口径）。 */
  }
  return moonui_hotkey_slot_ensure(&moonui_hotkey_fixed);
}

int moonui_native_hotkey_bind(moonui_closure_id_fn fn, void *closure,
                              const char *chord, int len, int code) {
  char trig[160];
  int fmt;
  if (!moonui_inited) {
    return -2;
  }
  fmt = moonui_hotkey_trigger_format();
  if (moonui_hotkey_parse_chord(chord, len, fmt, trig, (int)sizeof(trig)) != 0) {
    return -1;
  }
  if (trig[0] == '\0') {
    /* 空串 = 撤掉当前这一枚并清回调。 */
    moonui_hotkey_slot_clear(&moonui_hotkey_custom);
    return 0;
  }
  /* 换键先把旧会话关掉：portal 一个会话只能 BindShortcuts 一次，且旧键位
   * 必须先释放。旧闭包在下面 replace 时退引用。 */
  moonui_hotkey_slot_close_session(&moonui_hotkey_custom);
  g_free(moonui_hotkey_custom.trigger);
  moonui_hotkey_custom.trigger = g_strdup(trig);
  moonui_hotkey_custom.code = code;
  moonui_hotkey_custom.active = 1;
  moonui_hotkey_custom.kind = 1;
  moonui_closure_id_replace(&moonui_hotkey_custom.fn,
                            &moonui_hotkey_custom.closure, fn, closure);
  moonui_gtk_hotkeys_clear_hook = moonui_hotkeys_clear_all;
  if (moonui_hotkey_slot_ensure(&moonui_hotkey_custom) != 0) {
    moonui_hotkey_slot_clear(&moonui_hotkey_custom);
    return -3;
  }
  return 0; /* 异步武装：系统授权对话框同意后才 firing。 */
}

int moonui_native_hotkey_probe(int code) {
  if (moonui_hotkey_fixed.fn == 0 || moonui_hotkey_fixed.closure == 0) {
    return -1;
  }
  moonui_hotkey_dispatch(&moonui_hotkey_fixed, code);
  return 0;
}

/* 探针第二枚：走「注册号→命令码」映射表（与 mac 半 probe_id 灌 handler 同义），
 * 钉的是 id_to_code 那张表，probe 直灌命令码够不着它。 */
int moonui_native_hotkey_probe_id(int id) {
  if (moonui_hotkey_fixed.fn == 0 || moonui_hotkey_fixed.closure == 0) {
    return -1;
  }
  moonui_hotkey_dispatch(&moonui_hotkey_fixed, moonui_hotkey_id_to_code(id));
  return 0;
}
