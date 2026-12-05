/* ===================== Linux 托盘（StatusNotifierItem） =====================
 *
 * GTK4 没有 GtkStatusIcon 一类的托盘 API；这里直接实现 freedesktop 的
 * `org.kde.StatusNotifierItem` + `com.canonical.dbusmenu`，挂在 session bus
 * 上，由桌面壳（Plasma 等）托管图标与菜单。
 *
 * 与 adapter.h 的进程级托盘 ABI 对应：
 *   set_icon：读 `<name>.png`，缩到 32×32，写 `IconPixmap`；
 *   set_menu：解析 menu_tree 字节包（ffi.mbt），建 dbusmenu 树并接管点击回调；
 *   probe：位打包读本文件记的状态（built / icon / menu / 顶层项数）。
 *
 * 线程：连接用 `g_bus_get_sync` 在主线程建，方法调用回调也落在主 context，
 * 与 GTK 主循环同线程，所以点击回调可以直接调 MoonBit 闭包。
 * 连接/对象只注册一次；`set_menu` 反复调用只换树并发 `LayoutUpdated`。
 */

#include <gdk-pixbuf/gdk-pixbuf.h>

/* dbusmenu 里分隔符/子菜单没有 Core id，给它们一段远离真实 id 的合成号。 */
#define MOONUI_TRAY_SYNTH_BASE 0x40000000

typedef struct MoonuiTrayNode {
  int kind;    /* 0 = 普通项，1 = 分隔符，2 = 子菜单 */
  int id;      /* dbusmenu id；普通项 = Core id，其余为合成 id */
  int core_id; /* 普通项的 Core id；分隔符/子菜单为 0 */
  int role;    /* 0 = Normal，1 = Check，2 = Radio（ffi.mbt 的 menu_role_byte） */
  int checked;
  int enabled;
  char *label;
  struct MoonuiTrayNode *children;
  int child_count;
} MoonuiTrayNode;

typedef struct MoonuiTrayTree {
  const unsigned char *p;
  int len;
  int pos;
  int bad;
} MoonuiTrayTree;

static GDBusConnection *moonui_tray_conn = NULL;
static GDBusNodeInfo *moonui_tray_sni_info = NULL;
static GDBusNodeInfo *moonui_tray_menu_info = NULL;
static guint moonui_tray_sni_reg = 0;
static guint moonui_tray_menu_reg = 0;
static int moonui_tray_built = 0;
static GVariant *moonui_tray_icon = NULL;
static MoonuiTrayNode *moonui_tray_root = NULL;
static int moonui_tray_top_count = 0;
static int moonui_tray_has_menu = 0;
static moonui_closure_id_fn moonui_tray_fn = NULL;
static void *moonui_tray_closure = NULL;
static guint32 moonui_tray_revision = 1;
static int moonui_tray_synth = 0;

/* ---- menu_tree 字节包解析（小端 i32，布局见 ffi.mbt 的 menu_tree） ---- */

static int moonui_tray_tree_need(MoonuiTrayTree *t, int n) {
  if (t->bad || n < 0 || t->pos + n > t->len) {
    t->bad = 1;
    return 0;
  }
  return 1;
}

static int moonui_tray_tree_u8(MoonuiTrayTree *t) {
  if (!moonui_tray_tree_need(t, 1)) return 0;
  return (int)t->p[t->pos++];
}

static int moonui_tray_tree_i32(MoonuiTrayTree *t) {
  int i;
  int v = 0;
  if (!moonui_tray_tree_need(t, 4)) return 0;
  for (i = 0; i < 4; i++) {
    v |= ((int)t->p[t->pos + i]) << (8 * i);
  }
  t->pos += 4;
  return v;
}

/* i32 长度 + UTF-8，返回 g_strndup 的副本（调用方 g_free）。 */
static char *moonui_tray_tree_str(MoonuiTrayTree *t) {
  int n = moonui_tray_tree_i32(t);
  char *s;
  if (t->bad || n < 0 || !moonui_tray_tree_need(t, n)) return NULL;
  s = g_strndup((const char *)(t->p + t->pos), n);
  t->pos += n;
  return s;
}

static void moonui_tray_free_nodes(MoonuiTrayNode *nodes, int n) {
  int i;
  if (nodes == NULL) return;
  for (i = 0; i < n; i++) {
    g_free(nodes[i].label);
    if (nodes[i].kind == 2) {
      moonui_tray_free_nodes(nodes[i].children, nodes[i].child_count);
    }
  }
  g_free(nodes);
}

static MoonuiTrayNode *moonui_tray_parse_nodes(MoonuiTrayTree *t, int n) {
  int i;
  MoonuiTrayNode *nodes;
  if (t->bad || n < 0 || n > t->len - t->pos) return NULL;
  nodes = g_new0(MoonuiTrayNode, n > 0 ? n : 1);
  for (i = 0; i < n; i++) {
    int kind = moonui_tray_tree_u8(t);
    if (t->bad) goto fail;
    if (kind == 0) {
      char *label = moonui_tray_tree_str(t);
      int id = moonui_tray_tree_i32(t);
      int role = moonui_tray_tree_u8(t);
      int checked = moonui_tray_tree_u8(t);
      int enabled = moonui_tray_tree_u8(t);
      int has_shortcut = moonui_tray_tree_u8(t);
      if (t->bad || label == NULL || !g_utf8_validate(label, -1, NULL) ||
          id < 0 || role < 0 || role > 2) {
        g_free(label);
        goto fail;
      }
      if (has_shortcut != 0) {
        (void)moonui_tray_tree_u8(t);
        g_free(moonui_tray_tree_str(t));
        if (t->bad) {
          g_free(label);
          goto fail;
        }
      }
      nodes[i].kind = 0;
      /* Core 的菜单 id 从 0 起（menu.mbt 的 next_id），而 dbusmenu 把 0 留给
       * 根节点；偏移 1 后两者互不打架，回调仍回原来的 Core id。 */
      nodes[i].id = id + 1;
      nodes[i].core_id = id;
      nodes[i].role = role;
      nodes[i].checked = checked != 0;
      nodes[i].enabled = enabled != 0;
      nodes[i].label = label;
    } else if (kind == 1) {
      nodes[i].kind = 1;
      nodes[i].id = MOONUI_TRAY_SYNTH_BASE + (++moonui_tray_synth);
      nodes[i].label = g_strdup("");
      nodes[i].enabled = 1;
    } else if (kind == 2) {
      char *label = moonui_tray_tree_str(t);
      int count = moonui_tray_tree_i32(t);
      if (t->bad || label == NULL || !g_utf8_validate(label, -1, NULL) ||
          count < 0 || count > t->len - t->pos) {
        g_free(label);
        goto fail;
      }
      nodes[i].kind = 2;
      nodes[i].id = MOONUI_TRAY_SYNTH_BASE + (++moonui_tray_synth);
      nodes[i].label = label;
      nodes[i].enabled = 1;
      nodes[i].children = moonui_tray_parse_nodes(t, count);
      nodes[i].child_count = count;
      if (t->bad || (count > 0 && nodes[i].children == NULL)) goto fail;
    } else {
      goto fail;
    }
  }
  return nodes;
fail:
  moonui_tray_free_nodes(nodes, n);
  return NULL;
}

static int moonui_tray_parse_tree(const char *tree, int len,
                                  MoonuiTrayNode **out, int *out_count) {
  MoonuiTrayTree t;
  MoonuiTrayNode *root = NULL;
  int total = 0;
  int menus;
  int m;
  if (tree == NULL || len < 5) return -1;
  t.p = (const unsigned char *)tree;
  t.len = len;
  t.pos = 0;
  t.bad = 0;
  moonui_tray_synth = 0;
  if (moonui_tray_tree_u8(&t) != 1) return -1;
  menus = moonui_tray_tree_i32(&t);
  if (t.bad || menus < 1) return -1;
  for (m = 0; m < menus; m++) {
    char *title = moonui_tray_tree_str(&t);
    int count = moonui_tray_tree_i32(&t);
    MoonuiTrayNode *nodes;
    g_free(title);
    if (t.bad || count < 0 || count > t.len - t.pos) goto fail;
    if (count == 0) continue;
    nodes = moonui_tray_parse_nodes(&t, count);
    if (nodes == NULL) goto fail;
    root = g_realloc(root, sizeof(MoonuiTrayNode) * (total + count));
    memcpy(root + total, nodes, sizeof(MoonuiTrayNode) * count);
    g_free(nodes);
    total += count;
  }
  if (t.bad) goto fail;
  *out = root;
  *out_count = total;
  return 0;
fail:
  moonui_tray_free_nodes(root, total);
  return -1;
}

/* ---- dbusmenu 布局 ---- */

static GVariant *moonui_tray_node_props(const MoonuiTrayNode *node) {
  GVariantBuilder b;
  g_variant_builder_init(&b, G_VARIANT_TYPE("a{sv}"));
  if (node == NULL) {
    /* 根节点：告诉宿主「有子菜单」。 */
    g_variant_builder_add(&b, "{sv}", "children-display",
                          g_variant_new_string("submenu"));
    return g_variant_builder_end(&b);
  }
  g_variant_builder_add(&b, "{sv}", "label",
                        g_variant_new_string(node->label != NULL ? node->label
                                                                 : ""));
  g_variant_builder_add(&b, "{sv}", "enabled",
                        g_variant_new_boolean(node->enabled != 0));
  g_variant_builder_add(&b, "{sv}", "visible", g_variant_new_boolean(TRUE));
  if (node->kind == 1) {
    g_variant_builder_add(&b, "{sv}", "type",
                          g_variant_new_string("separator"));
  } else if (node->kind == 2) {
    g_variant_builder_add(&b, "{sv}", "children-display",
                          g_variant_new_string("submenu"));
  }
  if (node->kind == 0 && node->role != 0) {
    g_variant_builder_add(
        &b, "{sv}", "toggle-type",
        g_variant_new_string(node->role == 2 ? "radio" : "check"));
    g_variant_builder_add(&b, "{sv}", "toggle-state",
                          g_variant_new_int32(node->checked ? 1 : 0));
  }
  return g_variant_builder_end(&b);
}

static GVariant *moonui_tray_layout(const MoonuiTrayNode *node, int id,
                                    const MoonuiTrayNode *children,
                                    int child_count) {
  GVariantBuilder layout;
  GVariantBuilder kids;
  int i;
  g_variant_builder_init(&layout, G_VARIANT_TYPE("(ia{sv}av)"));
  g_variant_builder_add(&layout, "i", id);
  g_variant_builder_add_value(&layout, moonui_tray_node_props(node));
  g_variant_builder_init(&kids, G_VARIANT_TYPE("av"));
  for (i = 0; i < child_count; i++) {
    g_variant_builder_add(
        &kids, "v",
        moonui_tray_layout(&children[i], children[i].id, children[i].children,
                           children[i].child_count));
  }
  g_variant_builder_add_value(&layout, g_variant_builder_end(&kids));
  return g_variant_builder_end(&layout);
}

static MoonuiTrayNode *moonui_tray_find_in(MoonuiTrayNode *nodes, int n,
                                           int id) {
  int i;
  MoonuiTrayNode *hit;
  for (i = 0; i < n; i++) {
    if (nodes[i].id == id) return &nodes[i];
    if (nodes[i].kind == 2) {
      hit = moonui_tray_find_in(nodes[i].children, nodes[i].child_count, id);
      if (hit != NULL) return hit;
    }
  }
  return NULL;
}

static MoonuiTrayNode *moonui_tray_find(int id) {
  if (id == 0 || moonui_tray_root == NULL) return NULL;
  return moonui_tray_find_in(moonui_tray_root, moonui_tray_top_count, id);
}

static GVariant *moonui_tray_group_props_item(int id,
                                              const MoonuiTrayNode *node) {
  return g_variant_new("(i@a{sv})", id, moonui_tray_node_props(node));
}

static void moonui_tray_group_all(GVariantBuilder *out, MoonuiTrayNode *nodes,
                                  int n) {
  int i;
  for (i = 0; i < n; i++) {
    g_variant_builder_add_value(
        out, moonui_tray_group_props_item(nodes[i].id, &nodes[i]));
    if (nodes[i].kind == 2) {
      moonui_tray_group_all(out, nodes[i].children, nodes[i].child_count);
    }
  }
}

/* ---- 点击回 MoonBit ---- */

static void moonui_tray_click(int id) {
  MoonuiTrayNode *node = moonui_tray_find(id);
  if (node == NULL || node->kind != 0) return;
  if (moonui_tray_fn == NULL || moonui_tray_closure == NULL) return;
  moonui_tray_fn(moonui_tray_closure, node->core_id);
}

/* ---- StatusNotifierItem ---- */

static const char moonui_tray_sni_xml[] =
    "<node>"
    " <interface name='org.kde.StatusNotifierItem'>"
    "  <property name='Category' type='s' access='read'/>"
    "  <property name='Id' type='s' access='read'/>"
    "  <property name='Title' type='s' access='read'/>"
    "  <property name='Status' type='s' access='read'/>"
    "  <property name='WindowId' type='i' access='read'/>"
    "  <property name='IconName' type='s' access='read'/>"
    "  <property name='IconPixmap' type='a(iiay)' access='read'/>"
    "  <property name='OverlayIconName' type='s' access='read'/>"
    "  <property name='OverlayIconPixmap' type='a(iiay)' access='read'/>"
    "  <property name='AttentionIconName' type='s' access='read'/>"
    "  <property name='AttentionIconPixmap' type='a(iiay)' access='read'/>"
    "  <property name='AttentionMovieName' type='s' access='read'/>"
    "  <property name='ToolTip' type='(sa(iiay)ss)' access='read'/>"
    "  <property name='ItemIsMenu' type='b' access='read'/>"
    "  <property name='Menu' type='o' access='read'/>"
    "  <signal name='NewIcon'/>"
    "  <signal name='NewStatus'><arg type='s'/></signal>"
    "  <signal name='NewTitle'/>"
    "  <signal name='NewToolTip'/>"
    "  <method name='ContextMenu'><arg direction='in' type='i'/><arg direction='in' type='i'/></method>"
    "  <method name='Activate'><arg direction='in' type='i'/><arg direction='in' type='i'/></method>"
    "  <method name='SecondaryActivate'><arg direction='in' type='i'/><arg direction='in' type='i'/></method>"
    "  <method name='Scroll'><arg direction='in' type='i'/><arg direction='in' type='s'/></method>"
    " </interface>"
    "</node>";

static GVariant *moonui_tray_empty_pixmaps(void) {
  GVariantBuilder b;
  g_variant_builder_init(&b, G_VARIANT_TYPE("a(iiay)"));
  return g_variant_builder_end(&b);
}

static GVariant *moonui_tray_sni_prop(const gchar *name, GError **error) {
  if (g_strcmp0(name, "Category") == 0) {
    return g_variant_new_string("ApplicationStatus");
  }
  if (g_strcmp0(name, "Id") == 0) {
    return g_variant_new_string("moon-shot");
  }
  if (g_strcmp0(name, "Title") == 0) {
    return g_variant_new_string("Moon Shot");
  }
  if (g_strcmp0(name, "Status") == 0) {
    return g_variant_new_string("Active");
  }
  if (g_strcmp0(name, "WindowId") == 0) {
    return g_variant_new_int32(0);
  }
  if (g_strcmp0(name, "IconName") == 0) {
    return g_variant_new_string("");
  }
  if (g_strcmp0(name, "IconPixmap") == 0) {
    if (moonui_tray_icon != NULL) return g_variant_ref(moonui_tray_icon);
    return moonui_tray_empty_pixmaps();
  }
  if (g_strcmp0(name, "OverlayIconName") == 0 ||
      g_strcmp0(name, "AttentionIconName") == 0 ||
      g_strcmp0(name, "AttentionMovieName") == 0) {
    return g_variant_new_string("");
  }
  if (g_strcmp0(name, "OverlayIconPixmap") == 0 ||
      g_strcmp0(name, "AttentionIconPixmap") == 0) {
    return moonui_tray_empty_pixmaps();
  }
  if (g_strcmp0(name, "ToolTip") == 0) {
    GVariant *pix = moonui_tray_icon != NULL ? g_variant_ref(moonui_tray_icon)
                                             : moonui_tray_empty_pixmaps();
    return g_variant_new("(s@a(iiay)ss)", "", pix, "Moon Shot", "");
  }
  if (g_strcmp0(name, "ItemIsMenu") == 0) {
    return g_variant_new_boolean(TRUE);
  }
  if (g_strcmp0(name, "Menu") == 0) {
    return g_variant_new_object_path("/MenuBar");
  }
  g_set_error(error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_PROPERTY,
              "unknown property %s", name);
  return NULL;
}

static GVariant *moonui_tray_sni_get_property(
    GDBusConnection *conn, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *property_name, GError **error,
    gpointer user_data) {
  (void)conn;
  (void)sender;
  (void)object_path;
  (void)interface_name;
  (void)user_data;
  return moonui_tray_sni_prop(property_name, error);
}

static void moonui_tray_sni_method_call(
    GDBusConnection *conn, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *method_name, GVariant *parameters,
    GDBusMethodInvocation *invocation, gpointer user_data) {
  (void)conn;
  (void)sender;
  (void)object_path;
  (void)interface_name;
  (void)parameters;
  (void)user_data;
  /* ContextMenu / Activate / SecondaryActivate / Scroll：ItemIsMenu=true 时
   * 左键菜单由宿主自己开，这里没有额外动作。 */
  if (g_strcmp0(method_name, "ContextMenu") == 0 ||
      g_strcmp0(method_name, "Activate") == 0 ||
      g_strcmp0(method_name, "SecondaryActivate") == 0 ||
      g_strcmp0(method_name, "Scroll") == 0) {
    g_dbus_method_invocation_return_value(invocation, NULL);
    return;
  }
  g_dbus_method_invocation_return_error(
      invocation, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_METHOD,
      "unknown method %s", method_name);
}

/* ---- com.canonical.dbusmenu ---- */

static const char moonui_tray_menu_xml[] =
    "<node>"
    " <interface name='com.canonical.dbusmenu'>"
    "  <method name='GetLayout'>"
    "   <arg direction='in' type='i' name='parentId'/>"
    "   <arg direction='in' type='i' name='recursionDepth'/>"
    "   <arg direction='in' type='as' name='propertyNames'/>"
    "   <arg direction='out' type='u' name='revision'/>"
    "   <arg direction='out' type='(ia{sv}av)' name='layout'/>"
    "  </method>"
    "  <method name='GetGroupProperties'>"
    "   <arg direction='in' type='ai' name='ids'/>"
    "   <arg direction='in' type='as' name='propertyNames'/>"
    "   <arg direction='out' type='a(ia{sv})' name='properties'/>"
    "  </method>"
    "  <method name='GetProperty'>"
    "   <arg direction='in' type='i' name='id'/>"
    "   <arg direction='in' type='s' name='name'/>"
    "   <arg direction='out' type='v' name='value'/>"
    "  </method>"
    "  <method name='Event'>"
    "   <arg direction='in' type='i' name='id'/>"
    "   <arg direction='in' type='s' name='eventId'/>"
    "   <arg direction='in' type='v' name='data'/>"
    "   <arg direction='in' type='u' name='timestamp'/>"
    "  </method>"
    "  <method name='EventGroup'>"
    "   <arg direction='in' type='a(isvu)' name='events'/>"
    "   <arg direction='out' type='ai' name='idErrors'/>"
    "  </method>"
    "  <method name='AboutToShow'>"
    "   <arg direction='in' type='i' name='id'/>"
    "   <arg direction='out' type='b' name='needUpdate'/>"
    "  </method>"
    "  <method name='AboutToShowGroup'>"
    "   <arg direction='in' type='ai' name='ids'/>"
    "   <arg direction='out' type='ai' name='updatesNeeded'/>"
    "   <arg direction='out' type='ai' name='idErrors'/>"
    "  </method>"
    "  <signal name='ItemsPropertiesUpdated'>"
    "   <arg type='a(ia{sv})'/>"
    "   <arg type='a(ias)'/>"
    "  </signal>"
    "  <signal name='LayoutUpdated'><arg type='u'/><arg type='i'/></signal>"
    "  <property name='Version' type='u' access='read'/>"
    "  <property name='TextDirection' type='s' access='read'/>"
    "  <property name='Status' type='s' access='read'/>"
    "  <property name='IconThemePath' type='as' access='read'/>"
    " </interface>"
    "</node>";

static GVariant *moonui_tray_menu_prop(const gchar *name, GError **error) {
  if (g_strcmp0(name, "Version") == 0) {
    return g_variant_new_uint32(3);
  }
  if (g_strcmp0(name, "TextDirection") == 0) {
    return g_variant_new_string("ltr");
  }
  if (g_strcmp0(name, "Status") == 0) {
    return g_variant_new_string("normal");
  }
  if (g_strcmp0(name, "IconThemePath") == 0) {
    return g_variant_new_strv(NULL, 0);
  }
  g_set_error(error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_PROPERTY,
              "unknown property %s", name);
  return NULL;
}

static GVariant *moonui_tray_menu_get_property(
    GDBusConnection *conn, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *property_name, GError **error,
    gpointer user_data) {
  (void)conn;
  (void)sender;
  (void)object_path;
  (void)interface_name;
  (void)user_data;
  return moonui_tray_menu_prop(property_name, error);
}

static GVariant *moonui_tray_item_prop(const MoonuiTrayNode *node,
                                       const gchar *name) {
  if (node == NULL) {
    if (g_strcmp0(name, "children-display") == 0) {
      return g_variant_new_string("submenu");
    }
    if (g_strcmp0(name, "visible") == 0) return g_variant_new_boolean(TRUE);
    return NULL;
  }
  if (g_strcmp0(name, "label") == 0) {
    return g_variant_new_string(node->label != NULL ? node->label : "");
  }
  if (g_strcmp0(name, "enabled") == 0) {
    return g_variant_new_boolean(node->enabled != 0);
  }
  if (g_strcmp0(name, "visible") == 0) return g_variant_new_boolean(TRUE);
  if (g_strcmp0(name, "type") == 0) {
    return g_variant_new_string(node->kind == 1 ? "separator" : "standard");
  }
  if (g_strcmp0(name, "children-display") == 0 && node->kind == 2) {
    return g_variant_new_string("submenu");
  }
  if (g_strcmp0(name, "toggle-type") == 0 && node->kind == 0 &&
      node->role != 0) {
    return g_variant_new_string(node->role == 2 ? "radio" : "check");
  }
  if (g_strcmp0(name, "toggle-state") == 0 && node->kind == 0 &&
      node->role != 0) {
    return g_variant_new_int32(node->checked ? 1 : 0);
  }
  return NULL;
}

static void moonui_tray_menu_method_call(
    GDBusConnection *conn, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *method_name, GVariant *parameters,
    GDBusMethodInvocation *invocation, gpointer user_data) {
  (void)conn;
  (void)sender;
  (void)object_path;
  (void)interface_name;
  (void)user_data;

  if (g_strcmp0(method_name, "GetLayout") == 0) {
    gint32 parent = 0;
    gint32 depth = 0;
    GVariant *names = NULL;
    GVariant *layout;
    if (g_variant_is_of_type(parameters, G_VARIANT_TYPE("(iias)"))) {
      g_variant_get(parameters, "(ii@as)", &parent, &depth, &names);
      g_variant_unref(names);
    }
    if (parent == 0) {
      layout = moonui_tray_layout(NULL, 0, moonui_tray_root,
                                  moonui_tray_top_count);
    } else {
      MoonuiTrayNode *node = moonui_tray_find(parent);
      if (node != NULL) {
        layout = moonui_tray_layout(node, node->id, node->children,
                                    node->child_count);
      } else {
        layout = moonui_tray_layout(NULL, parent, NULL, 0);
      }
    }
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(u@(ia{sv}av))", moonui_tray_revision,
                                  layout));
    return;
  }

  if (g_strcmp0(method_name, "GetGroupProperties") == 0) {
    GVariant *ids = NULL;
    GVariant *names = NULL;
    GVariantBuilder out;
    g_variant_builder_init(&out, G_VARIANT_TYPE("a(ia{sv})"));
    if (g_variant_is_of_type(parameters, G_VARIANT_TYPE("(aias)"))) {
      g_variant_get(parameters, "(@ai@as)", &ids, &names);
      g_variant_unref(names);
      {
        GVariantIter it;
        gint32 id;
        g_variant_iter_init(&it, ids);
        if (g_variant_iter_n_children(&it) == 0) {
          g_variant_builder_add_value(
              &out, moonui_tray_group_props_item(0, NULL));
          moonui_tray_group_all(&out, moonui_tray_root,
                                moonui_tray_top_count);
        } else {
          while (g_variant_iter_next(&it, "i", &id)) {
            MoonuiTrayNode *node = moonui_tray_find(id);
            if (id == 0 || node != NULL) {
              g_variant_builder_add_value(
                  &out, moonui_tray_group_props_item(id, node));
            }
          }
        }
      }
      g_variant_unref(ids);
    }
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(@a(ia{sv}))",
                                  g_variant_builder_end(&out)));
    return;
  }

  if (g_strcmp0(method_name, "GetProperty") == 0) {
    gint32 id = 0;
    const gchar *name = "";
    GVariant *value;
    if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(is)"))) {
      g_dbus_method_invocation_return_error(
          invocation, G_DBUS_ERROR, G_DBUS_ERROR_INVALID_ARGS,
          "GetProperty expects (is)");
      return;
    }
    g_variant_get(parameters, "(i&s)", &id, &name);
    value = moonui_tray_item_prop(id == 0 ? NULL : moonui_tray_find(id), name);
    if (value == NULL) {
      g_dbus_method_invocation_return_error(
          invocation, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_PROPERTY,
          "unknown property %s", name);
      return;
    }
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(v)", value));
    return;
  }

  if (g_strcmp0(method_name, "Event") == 0) {
    gint32 id = 0;
    const gchar *event = "";
    GVariant *data = NULL;
    guint32 timestamp = 0;
    if (g_variant_is_of_type(parameters, G_VARIANT_TYPE("(isvu)"))) {
      g_variant_get(parameters, "(i&s@vu)", &id, &event, &data, &timestamp);
      g_variant_unref(data);
      if (g_strcmp0(event, "clicked") == 0) moonui_tray_click(id);
    }
    g_dbus_method_invocation_return_value(invocation, NULL);
    return;
  }

  if (g_strcmp0(method_name, "EventGroup") == 0) {
    GVariant *events;
    GVariantIter it;
    gint32 id;
    const gchar *event;
    GVariant *data;
    guint32 timestamp;
    if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(a(isvu))"))) {
      g_dbus_method_invocation_return_value(
          invocation,
          g_variant_new("(@ai)", g_variant_new_array(
                                     G_VARIANT_TYPE_INT32, NULL, 0)));
      return;
    }
    events = g_variant_get_child_value(parameters, 0);
    g_variant_iter_init(&it, events);
    while (g_variant_iter_next(&it, "(i&s@vu)", &id, &event, &data,
                               &timestamp)) {
      g_variant_unref(data);
      if (g_strcmp0(event, "clicked") == 0) moonui_tray_click(id);
    }
    g_variant_unref(events);
    g_dbus_method_invocation_return_value(
        invocation,
        g_variant_new("(@ai)", g_variant_new_array(G_VARIANT_TYPE_INT32, NULL,
                                                   0)));
    return;
  }

  if (g_strcmp0(method_name, "AboutToShow") == 0) {
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(b)", FALSE));
    return;
  }

  if (g_strcmp0(method_name, "AboutToShowGroup") == 0) {
    GVariant *empty_updates =
        g_variant_new_array(G_VARIANT_TYPE_INT32, NULL, 0);
    GVariant *empty_errors =
        g_variant_new_array(G_VARIANT_TYPE_INT32, NULL, 0);
    g_dbus_method_invocation_return_value(
        invocation,
        g_variant_new("(@ai@ai)", empty_updates, empty_errors));
    return;
  }

  g_dbus_method_invocation_return_error(
      invocation, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_METHOD,
      "unknown method %s", method_name);
}

/* ---- 图标与注册 ---- */

static GVariant *moonui_tray_pixmap(GdkPixbuf *pb) {
  int w = gdk_pixbuf_get_width(pb);
  int h = gdk_pixbuf_get_height(pb);
  int nch = gdk_pixbuf_get_n_channels(pb);
  int stride = gdk_pixbuf_get_rowstride(pb);
  const guchar *src = gdk_pixbuf_read_pixels(pb);
  gsize size = (gsize)w * (gsize)h * 4;
  guchar *argb = g_malloc(size);
  GVariantBuilder b;
  GVariant *bytes;
  int x;
  int y;
  for (y = 0; y < h; y++) {
    for (x = 0; x < w; x++) {
      const guchar *p = src + (gsize)y * stride + (gsize)x * nch;
      guchar *q = argb + ((gsize)y * w + x) * 4;
      guchar a = nch >= 4 ? p[3] : 255;
      /* SNI 的 ARGB32 是网络字节序（A,R,G,B），与 pixbuf 的 R,G,B,A 不同。 */
      q[0] = a;
      q[1] = p[0];
      q[2] = p[1];
      q[3] = p[2];
    }
  }
  bytes = g_variant_new_from_data(G_VARIANT_TYPE("ay"), argb, size, TRUE,
                                  g_free, argb);
  g_variant_builder_init(&b, G_VARIANT_TYPE("a(iiay)"));
  g_variant_builder_add(&b, "(ii@ay)", w, h, bytes);
  return g_variant_ref_sink(g_variant_builder_end(&b));
}

/* 只注册一次。返回 0 = 托盘服务已在 session bus 上挂好。 */
static int moonui_tray_ensure(void) {
  static const GDBusInterfaceVTable sni_vtable = {
      .method_call = moonui_tray_sni_method_call,
      .get_property = moonui_tray_sni_get_property,
      .set_property = NULL};
  static const GDBusInterfaceVTable menu_vtable = {
      .method_call = moonui_tray_menu_method_call,
      .get_property = moonui_tray_menu_get_property,
      .set_property = NULL};
  GError *err = NULL;
  GVariant *reply;
  if (moonui_tray_built) return 0;
  if (moonui_tray_conn == NULL) {
    moonui_tray_conn = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
    if (moonui_tray_conn == NULL) {
      if (err != NULL) g_error_free(err);
      return -1;
    }
  }
  /* node info 留在进程里不释放：注册对象要它一直有效，两棵小树不值得冒险。 */
  if (moonui_tray_sni_info == NULL) {
    moonui_tray_sni_info =
        g_dbus_node_info_new_for_xml(moonui_tray_sni_xml, &err);
    if (moonui_tray_sni_info == NULL) {
      if (err != NULL) g_error_free(err);
      return -1;
    }
  }
  if (moonui_tray_menu_info == NULL) {
    moonui_tray_menu_info =
        g_dbus_node_info_new_for_xml(moonui_tray_menu_xml, &err);
    if (moonui_tray_menu_info == NULL) {
      if (err != NULL) g_error_free(err);
      return -1;
    }
  }
  if (moonui_tray_sni_reg == 0) {
    moonui_tray_sni_reg = g_dbus_connection_register_object(
        moonui_tray_conn, "/StatusNotifierItem",
        moonui_tray_sni_info->interfaces[0], &sni_vtable, NULL, NULL, &err);
    if (moonui_tray_sni_reg == 0) {
      if (err != NULL) g_error_free(err);
      return -1;
    }
  }
  if (moonui_tray_menu_reg == 0) {
    moonui_tray_menu_reg = g_dbus_connection_register_object(
        moonui_tray_conn, "/MenuBar", moonui_tray_menu_info->interfaces[0],
        &menu_vtable, NULL, NULL, &err);
    if (moonui_tray_menu_reg == 0) {
      if (err != NULL) g_error_free(err);
      return -1;
    }
  }
  /* 传对象路径（不是 well-known name）：watcher 认发送者连接上的这只对象，
   * 多开进程也不会为服务名打架。 */
  reply = g_dbus_connection_call_sync(
      moonui_tray_conn, "org.kde.StatusNotifierWatcher",
      "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
      "RegisterStatusNotifierItem", g_variant_new("(s)", "/StatusNotifierItem"),
      NULL, G_DBUS_CALL_FLAGS_NONE, 1000, NULL, &err);
  if (reply == NULL) {
    if (err != NULL) g_error_free(err);
    return -1;
  }
  g_variant_unref(reply);
  moonui_tray_built = 1;
  return 0;
}

int moonui_native_tray_set_icon(const char *name, int name_len) {
  char *stem;
  char *path;
  GdkPixbuf *pb;
  GError *err = NULL;
  GVariant *pix;
  if (name == NULL || name_len <= 0) return -1;
  stem = g_strndup(name, name_len);
  path = g_strconcat(stem, ".png", NULL);
  g_free(stem);
  pb = gdk_pixbuf_new_from_file_at_scale(path, 32, 32, TRUE, &err);
  g_free(path);
  if (pb == NULL) {
    if (err != NULL) g_error_free(err);
    return -1;
  }
  pix = moonui_tray_pixmap(pb);
  g_object_unref(pb);
  if (pix == NULL) return -1;
  if (moonui_tray_ensure() != 0) {
    g_variant_unref(pix);
    return -1;
  }
  if (moonui_tray_icon != NULL) g_variant_unref(moonui_tray_icon);
  moonui_tray_icon = pix;
  g_dbus_connection_emit_signal(
      moonui_tray_conn, NULL, "/StatusNotifierItem",
      "org.kde.StatusNotifierItem", "NewIcon", g_variant_new("()"), NULL);
  return 0;
}

int moonui_native_tray_set_menu(const char *tree, int tree_len,
                                moonui_closure_id_fn fn, void *closure) {
  MoonuiTrayNode *root = NULL;
  int count = 0;
  if (moonui_tray_parse_tree(tree, tree_len, &root, &count) != 0) return -1;
  if (moonui_tray_ensure() != 0) {
    moonui_tray_free_nodes(root, count);
    return -1;
  }
  moonui_tray_free_nodes(moonui_tray_root, moonui_tray_top_count);
  moonui_tray_root = root;
  moonui_tray_top_count = count;
  moonui_tray_has_menu = 1;
  if (moonui_tray_closure != NULL) {
    moonbit_decref(moonui_tray_closure);
    moonui_tray_closure = NULL;
  }
  moonui_tray_fn = fn;
  if (closure != NULL) {
    moonbit_incref(closure);
    moonui_tray_closure = closure;
  }
  moonui_tray_revision++;
  g_dbus_connection_emit_signal(
      moonui_tray_conn, NULL, "/MenuBar", "com.canonical.dbusmenu",
      "LayoutUpdated", g_variant_new("(ui)", moonui_tray_revision, 0), NULL);
  return 0;
}

int64_t moonui_native_tray_probe(void) {
  int64_t bits = 0;
  int64_t count = 0;
  if (!moonui_tray_built) return 0;
  bits = 1;
  if (moonui_tray_icon != NULL) bits |= 2;
  if (moonui_tray_has_menu) {
    bits |= 4;
    count = moonui_tray_top_count;
  }
  return bits | (count << 8);
}
