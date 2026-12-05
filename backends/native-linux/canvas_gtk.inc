/*
 * MoonUI 原生后端 · Linux / GTK4 · 画布（Cairo 光栅）——T235 P4。
 *
 * 本文件被 adapter_native_gtk.c 用 #include 收进**同一个翻译单元**（所以能看见
 * 那边的 static 状态，也不新增 prebuild 的编译单元）。生成器扫描本文件里定义的
 * moonui_* 符号并从"桩"里剔除，两边不会重定义。
 *
 * 与 mac 半（adapter_native.m 画布段）的分工完全对应，一眼可以并排看：
 *
 *   mac                                 这里
 *   --------------------------------    --------------------------------
 *   CGBitmapContext + malloc RGBA 缓冲   cairo_image_surface（ARGB32）+ cairo_t
 *   同一条绘制 API，read_pixel 读缓冲     同一套 ABI，read_pixel 读表面数据
 *   present → 位图贴 layer.contents      present → GtkDrawingArea 的 draw func
 *
 * 口径（与 adapter.h 画布段逐条对齐，别在这里改）：
 *   - 坐标/尺寸一律**物理像素**；cairo 的原生坐标就是左上原点、y 向下，与 ABI
 *     完全同向，所以这里**不像 mac 那样翻 CTM**（CG 是左下原点才要翻）。
 *     凡涉及 y 的公式都与 mac 那份字面一致，不是巧合；
 *   - 颜色 0xRRGGBB 打包进 int64、alpha 独立 0..255（预乘由 cairo 自己算）；
 *   - permille = 逻辑值 × 1000（radius / blur / font / 线宽同此）；
 *   - 返回码：0 成功、-1 参数错或没有帧/平台没上屏目标。
 *
 * 位图格式：cairo 的 CAIRO_FORMAT_ARGB32 是**预乘**、按宿主字节序排的 32 位，
 * 与 mac 那份"预乘 RGBA、R 在第 0 字节"不同。凡是直接摸像素的地方
 * （read_pixel / blur / 贴图）一律按 32 位整数取（0xAARRGGBB），不按字节序取，
 * 这样大小端都对；只有"逐通道模糊"那处按 4 字节一组处理，因为模糊与通道顺序无关。
 */

#ifndef MOONUI_MOCK_GTK /* 假头（scripts/mock-gtk.h）不带 cairo/pango/pixbuf，见 mock-gtk-check.sh */
#include <cairo.h>
#include <pango/pangocairo.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <gio/gio.h>
#endif

#define MOONUI_CANVAS_AREAS 32

typedef struct MoonuiCanvasGtk MoonuiCanvasGtk;
typedef struct MoonuiCanvasArea {
  GtkWidget *area;
  MoonuiCanvasGtk *canvas;
} MoonuiCanvasArea;

struct MoonuiCanvasGtk {
  cairo_surface_t *surface; /* ARGB32 图像表面；begin_frame 之前为 NULL */
  cairo_t *cr;              /* 绑在 surface 上的绘制上下文 */
  uint8_t *data;            /* 表面像素基址（读像素/模糊要直接摸） */
  int w, h, stride;
  /* 上屏目标：attach_window 记的窗口；area 是我们自己往窗口里塞的绘制面。 */
  GtkWidget *window;
  GtkWidget *area;
  /* 投影是**状态**（adapter.h）：设了之后所有填充都带影，save/restore 出界或
   * 再调一次 blur<=0 清零。开帧时归零（与 CG 新建 context 无影同构）。 */
  int shadow_on;
  int shadow_dx, shadow_dy, shadow_blur;
  int64_t shadow_rgb;
};

/* 上屏面登记表：present_view 会把画布挂到别人的绘制面上。画布销毁时要把这些
 * 引用逐一摘掉——不然那块面的 draw func 拿着一个已 free 的指针（`T110` 那条
 * "身份登记表要跟销毁同步销账"的同一课）。 */
static MoonuiCanvasArea moonui_canvas_areas[MOONUI_CANVAS_AREAS];

static MoonuiCanvasGtk *moonui_canvas_gtk_of(moonui_ptr p) {
  if (p == 0) {
    return NULL;
  }
  /* 与 mac 的 moonui_canvas_of 同一个口径：不做"是不是画布"的核验。 */
  return (MoonuiCanvasGtk *)(uintptr_t)p;
}

/* ---- 颜色 / 路径 ---- */

/* 颜色下发：rgb 是 0xRRGGBB，alpha 0..255。cairo 自己按目标格式预乘。 */
static void moonui_gtk_set_rgb(cairo_t *cr, int64_t rgb, int alpha) {
  double a = (double)alpha / 255.0;
  if (a < 0.0) {
    a = 0.0;
  }
  if (a > 1.0) {
    a = 1.0;
  }
  cairo_set_source_rgba(cr, (double)((rgb >> 16) & 0xFF) / 255.0,
                        (double)((rgb >> 8) & 0xFF) / 255.0,
                        (double)(rgb & 0xFF) / 255.0, a);
}

typedef struct MoonuiGtkRectPath {
  double x, y, w, h, r;
} MoonuiGtkRectPath;

/* 圆角矩形路径。半径按 mac 那份夹：负数当 0、上限 min(w,h)/2、小于 0.5 走直角。
 * 正圆（半径 = 半宽半高，滑条拇指）单独走一条整圆：四段弧拼出来在接点留抗锯齿
 * 缝（`T101` 那轮在 CG 上实测过，cairo 上同理）。 */
static void moonui_gtk_path_rect(cairo_t *cr, const void *arg) {
  const MoonuiGtkRectPath *a = (const MoonuiGtkRectPath *)arg;
  double r = a->r;
  double hw = a->w / 2.0;
  double hh = a->h / 2.0;
  cairo_new_path(cr);
  if (r < 0) {
    r = 0;
  }
  if (r > hw) {
    r = hw;
  }
  if (r > hh) {
    r = hh;
  }
  if (r < 0.5) {
    cairo_rectangle(cr, a->x, a->y, a->w, a->h);
    return;
  }
  if (r >= hw - 0.001 && r >= hh - 0.001) {
    cairo_arc(cr, a->x + hw, a->y + hh, hw < hh ? hw : hh, 0, 2.0 * M_PI);
    cairo_close_path(cr);
    return;
  }
  /* y 向下时角度增大 = 屏幕顺时针，与 ABI 的"0° 三点钟、顺时针为正"同向。 */
  cairo_move_to(cr, a->x + r, a->y);
  cairo_line_to(cr, a->x + a->w - r, a->y);
  cairo_arc(cr, a->x + a->w - r, a->y + r, r, -M_PI / 2.0, 0);
  cairo_line_to(cr, a->x + a->w, a->y + a->h - r);
  cairo_arc(cr, a->x + a->w - r, a->y + a->h - r, r, 0, M_PI / 2.0);
  cairo_line_to(cr, a->x + r, a->y + a->h);
  cairo_arc(cr, a->x + r, a->y + a->h - r, r, M_PI / 2.0, M_PI);
  cairo_line_to(cr, a->x, a->y + r);
  cairo_arc(cr, a->x + r, a->y + r, r, M_PI, 1.5 * M_PI);
  cairo_close_path(cr);
}

typedef struct MoonuiGtkArcPath {
  double cx, cy, r, a0, sweep;
} MoonuiGtkArcPath;

/* 圆弧路径。角度是弧度、起止已由调用方夹好（|sweep| <= 2π）。
 * 负扫角走 cairo_arc_negative：把负 delta 交给 cairo_arc 会被它按"补到起点"
 * 理解，画出来是剩下那一大圈（mac 那份注释里同样的坑，只是那边用采样绕开）。 */
static void moonui_gtk_path_arc(cairo_t *cr, const void *arg) {
  const MoonuiGtkArcPath *a = (const MoonuiGtkArcPath *)arg;
  cairo_new_path(cr);
  if (fabs(a->sweep) >= 2.0 * M_PI - 0.001) {
    cairo_arc(cr, a->cx, a->cy, a->r, 0, 2.0 * M_PI);
    return;
  }
  if (a->sweep >= 0) {
    cairo_arc(cr, a->cx, a->cy, a->r, a->a0, a->a0 + a->sweep);
  } else {
    cairo_arc_negative(cr, a->cx, a->cy, a->r, a->a0, a->a0 + a->sweep);
  }
}

typedef struct MoonuiGtkPolyPath {
  const int32_t *pts;
  int n;
} MoonuiGtkPolyPath;

/* 闭合多边形。首尾自动相连（adapter.h：调用方不必重复首点）；填充规则用 cairo
 * 默认的 nonzero winding，与 mac 的 kCGPathFill 同一档——even-odd 会把自交的
 * 面积图挖出洞来。 */
static void moonui_gtk_path_poly(cairo_t *cr, const void *arg) {
  const MoonuiGtkPolyPath *a = (const MoonuiGtkPolyPath *)arg;
  int i;
  cairo_new_path(cr);
  if (a->n <= 0) {
    return;
  }
  cairo_move_to(cr, (double)a->pts[0], (double)a->pts[1]);
  for (i = 1; i < a->n; i++) {
    cairo_line_to(cr, (double)a->pts[i * 2], (double)a->pts[i * 2 + 1]);
  }
  cairo_close_path(cr);
}

/* ---- 盒式模糊（毛玻璃与投影共用）----
 * 三次盒式模糊的 running-sum 版本：O(W·H)，与半径无关（mac 那份 blur_region 的
 * 同一套算法，只是这边按"任意子矩形 + 任意跨距"参数化）。三遍之后近似高斯。
 * 直接动像素，调用方负责 cairo_surface_flush / mark_dirty。 */
static void moonui_gtk_box_blur(uint8_t *base, int stride, int x0, int y0, int w,
                                int h, int r) {
  uint8_t *src;
  uint8_t *dst;
  int win;
  int inv;
  int i, j, k;
  if (r <= 0 || w <= 0 || h <= 0) {
    return;
  }
  win = 2 * r + 1;
  /* `T345` 对齐 Windows 半：每像素每通道一次 `s / win` 的除法在全帧尺度上
   * 是最贵的一条（niri 2x 缩放 194 万像素 × 3 pass × 2 向 × 4 通道）。
   * 预计算 1/win 的 Q16 定点，写回改乘移位，误差 ≤1/65536（判据像素无感）。 */
  inv = (1 << 16) / win;
  src = (uint8_t *)calloc((size_t)w * (size_t)h * 4, 1);
  dst = (uint8_t *)calloc((size_t)w * (size_t)h * 4, 1);
  if (src == NULL || dst == NULL) {
    free(src);
    free(dst);
    return;
  }
  /* 先把子矩形抠进 src（行跨距可能与 w*4 不同）。 */
  for (j = 0; j < h; j++) {
    memcpy(src + (size_t)j * (size_t)w * 4,
           base + (size_t)(y0 + j) * (size_t)stride + (size_t)x0 * 4,
           (size_t)w * 4);
  }
  for (k = 0; k < 3; k++) {
    /* 每一遍都是「水平 src→dst，再垂直 dst→src」，所以每遍**结束时结果都在
     * src**。别写成"in/out 按 k 奇偶交替"：那样第二遍会从上一遍的**中间结果**
     * （水平糊完、还没垂直糊的那份）起算，糊出来是错的。2026-11-08 实测症状：
     * 横线模糊后纹丝不动、矩形阴影歪成斜块——只在跨行读写时才看得出来。 */
    uint8_t *in = src;
    uint8_t *out = dst;
    for (j = 0; j < h; j++) {
      int64_t s0 = 0, s1 = 0, s2 = 0, s3 = 0;
      for (i = 0; i < w; i++) {
        int ri = i + r;
        if (ri >= w) {
          ri = w - 1;
        }
        s0 += in[(size_t)(j * w + ri) * 4 + 0];
        s1 += in[(size_t)(j * w + ri) * 4 + 1];
        s2 += in[(size_t)(j * w + ri) * 4 + 2];
        s3 += in[(size_t)(j * w + ri) * 4 + 3];
        if (i - win >= 0) {
          int li = i - win;
          s0 -= in[(size_t)(j * w + li) * 4 + 0];
          s1 -= in[(size_t)(j * w + li) * 4 + 1];
          s2 -= in[(size_t)(j * w + li) * 4 + 2];
          s3 -= in[(size_t)(j * w + li) * 4 + 3];
        }
        out[(size_t)(j * w + i) * 4 + 0] = (uint8_t)((s0 * inv) >> 16);
        out[(size_t)(j * w + i) * 4 + 1] = (uint8_t)((s1 * inv) >> 16);
        out[(size_t)(j * w + i) * 4 + 2] = (uint8_t)((s2 * inv) >> 16);
        out[(size_t)(j * w + i) * 4 + 3] = (uint8_t)((s3 * inv) >> 16);
      }
    }
    for (i = 0; i < w; i++) {
      int64_t s0 = 0, s1 = 0, s2 = 0, s3 = 0;
      for (j = 0; j < h; j++) {
        int rj = j + r;
        if (rj >= h) {
          rj = h - 1;
        }
        s0 += out[(size_t)(rj * w + i) * 4 + 0];
        s1 += out[(size_t)(rj * w + i) * 4 + 1];
        s2 += out[(size_t)(rj * w + i) * 4 + 2];
        s3 += out[(size_t)(rj * w + i) * 4 + 3];
        if (j - win >= 0) {
          int lj = j - win;
          s0 -= out[(size_t)(lj * w + i) * 4 + 0];
          s1 -= out[(size_t)(lj * w + i) * 4 + 1];
          s2 -= out[(size_t)(lj * w + i) * 4 + 2];
          s3 -= out[(size_t)(lj * w + i) * 4 + 3];
        }
        in[(size_t)(j * w + i) * 4 + 0] = (uint8_t)((s0 * inv) >> 16);
        in[(size_t)(j * w + i) * 4 + 1] = (uint8_t)((s1 * inv) >> 16);
        in[(size_t)(j * w + i) * 4 + 2] = (uint8_t)((s2 * inv) >> 16);
        in[(size_t)(j * w + i) * 4 + 3] = (uint8_t)((s3 * inv) >> 16);
      }
    }
  }
  /* 三遍落在 src，写回子矩形。 */
  for (j = 0; j < h; j++) {
    memcpy(base + (size_t)(y0 + j) * (size_t)stride + (size_t)x0 * 4,
           src + (size_t)j * (size_t)w * 4, (size_t)w * 4);
  }
  free(src);
  free(dst);
}

/* 整张表面模糊（投影用）：radius 是设备像素。 */
static void moonui_gtk_blur_surface(cairo_surface_t *s, int radius) {
  int w, h, stride;
  uint8_t *data;
  if (s == NULL || radius <= 0) {
    return;
  }
  if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS) {
    return;
  }
  cairo_surface_flush(s);
  data = cairo_image_surface_get_data(s);
  if (data == NULL) {
    return;
  }
  stride = cairo_image_surface_get_stride(s);
  w = cairo_image_surface_get_width(s);
  h = cairo_image_surface_get_height(s);
  moonui_gtk_box_blur(data, stride, 0, 0, w, h, radius);
  cairo_surface_mark_dirty(s);
}

/* 带投影的一次填充：先把同一个路径画进临时表面、糊一遍、按 (dx,dy) 合成上来，
 * 再画本体。CG 的 SetShadowWithColor 是引擎级的事，cairo 没有对等物，只能这么
 * 摊开做——代价是投影开着时每次填充多一张表面，**默认关着**所以不在热路径上。
 * 模糊半径取 shadow_blur/2：CG 的 blur 参数是"模糊半径"，三次盒式每遍半径 r
 * 的合成 σ 约等于 r/2 那个量级，取一半是让观感接近，不追求逐像素相同（判据
 * 只断言"有影/没影/影在偏移那一侧"，不验衰减曲线）。 */
/* `T345` 对齐 Windows 半：投影位图缓存两张——键含路径参数与影参数全量，
 * 命中即逐位等价（省掉临时表面 + 三遍全帧模糊）。缓存图只覆盖路径 bbox
 * 加模糊蔓延余量（路径局部化画法；整帧模糊在余量外为零，两者在重叠区
 * 逐位一致），合成只刷 bbox 区域——2x 缩放下一帧 7.8MB 的整帧合成在
 * 60fps 预算里装不下。terminate 里经 moonui_canvas_shadow_cache_clear
 * 收口。 */
static cairo_surface_t *moonui_shadow_cache[2];
static MoonuiGtkRectPath moonui_shadow_key[2];
static int moonui_shadow_blur_cache[2];
static int64_t moonui_shadow_rgb_cache[2];
static int moonui_shadow_pw[2];
static int moonui_shadow_ph[2];
static int moonui_shadow_next = 0;

static void moonui_canvas_shadow_cache_clear(void);

static void moonui_canvas_shadow_cache_clear(void) {
  int i;
  for (i = 0; i < 2; ++i) {
    if (moonui_shadow_cache[i] != NULL) {
      cairo_surface_destroy(moonui_shadow_cache[i]);
      moonui_shadow_cache[i] = NULL;
    }
  }
}

static int moonui_shadow_rect_key_eq(const MoonuiGtkRectPath *a,
                                     const MoonuiGtkRectPath *b) {
  return a->x == b->x && a->y == b->y && a->w == b->w && a->h == b->h &&
         a->r == b->r;
}

static void moonui_gtk_fill_path(MoonuiCanvasGtk *c, void (*path)(cairo_t *, const void *),
                                 const void *arg, int64_t rgb, int alpha) {
  int r;
  if (c->shadow_on) {
    int slot = -1;
    if (path == moonui_gtk_path_rect) {
      /* 矩形路径：参数全量进键，命中即逐位等价，直接合成。 */
      const MoonuiGtkRectPath *p = (const MoonuiGtkRectPath *)arg;
      int i;
      for (i = 0; i < 2; ++i) {
        if (moonui_shadow_cache[i] != NULL &&
            moonui_shadow_blur_cache[i] == c->shadow_blur &&
            moonui_shadow_rgb_cache[i] == c->shadow_rgb &&
            moonui_shadow_rect_key_eq(&moonui_shadow_key[i], p)) {
          slot = i;
          break;
        }
      }
      if (slot < 0) {
        /* 局部化画法：投影图只覆盖路径 bbox 加模糊蔓延余量（pad = 3r，
         * 三遍盒式模糊的 clamp 边界够不着内容区，与整帧模糊逐位一致）。 */
        int pad, pw, ph;
        cairo_surface_t *tmp;
        cairo_t *tc;
        r = c->shadow_blur / 2;
        if (r < 1) {
          r = 1;
        }
        pad = r * 3;
        pw = (int)p->w + pad * 2;
        ph = (int)p->h + pad * 2;
        if (pw <= 0 || ph <= 0 || p->w <= 0 || p->h <= 0) {
          return;
        }
        tmp = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, pw, ph);
        if (cairo_surface_status(tmp) == CAIRO_STATUS_SUCCESS) {
          tc = cairo_create(tmp);
          if (cairo_status(tc) == CAIRO_STATUS_SUCCESS) {
            cairo_translate(tc, pad - p->x, pad - p->y);
            path(tc, arg);
            moonui_gtk_set_rgb(tc, c->shadow_rgb, 255);
            cairo_fill(tc);
          }
          cairo_destroy(tc);
          moonui_gtk_blur_surface(tmp, r);
          slot = moonui_shadow_next;
          moonui_shadow_next = (moonui_shadow_next + 1) % 2;
          if (moonui_shadow_cache[slot] != NULL) {
            cairo_surface_destroy(moonui_shadow_cache[slot]);
          }
          moonui_shadow_cache[slot] = tmp; /* 所有权转入缓存 */
          moonui_shadow_key[slot] = *p;
          moonui_shadow_blur_cache[slot] = c->shadow_blur;
          moonui_shadow_rgb_cache[slot] = c->shadow_rgb;
          moonui_shadow_pw[slot] = pw;
          moonui_shadow_ph[slot] = ph;
        } else {
          cairo_surface_destroy(tmp);
        }
      }
      if (slot >= 0) {
        /* 只合成 bbox 区域：save/clip 圈住缓存图覆盖的矩形再 paint，别把
         * 整帧当 source 平铺（2x 缩放下一帧 7.8MB×2 的合成刷不进预算）。 */
        double ox = moonui_shadow_key[slot].x - (double)(r * 3) +
                    (double)c->shadow_dx;
        double oy = moonui_shadow_key[slot].y - (double)(r * 3) +
                    (double)c->shadow_dy;
        cairo_save(c->cr);
        cairo_set_source_surface(c->cr, moonui_shadow_cache[slot], ox, oy);
        cairo_rectangle(c->cr, ox, oy, (double)moonui_shadow_pw[slot],
                        (double)moonui_shadow_ph[slot]);
        cairo_clip(c->cr);
        cairo_paint(c->cr);
        cairo_restore(c->cr);
      }
    } else {
      /* 非矩形路径维持旧画法（arg 内容逐帧可变，不进缓存）。 */
      cairo_surface_t *tmp =
          cairo_image_surface_create(CAIRO_FORMAT_ARGB32, c->w, c->h);
      if (cairo_surface_status(tmp) == CAIRO_STATUS_SUCCESS) {
        cairo_t *tc = cairo_create(tmp);
        if (cairo_status(tc) == CAIRO_STATUS_SUCCESS) {
          path(tc, arg);
          moonui_gtk_set_rgb(tc, c->shadow_rgb, 255);
          cairo_fill(tc);
        }
        cairo_destroy(tc);
        r = c->shadow_blur / 2;
        if (r < 1) {
          r = 1;
        }
        moonui_gtk_blur_surface(tmp, r);
        cairo_set_source_surface(c->cr, tmp, (double)c->shadow_dx,
                                (double)c->shadow_dy);
        cairo_paint(c->cr);
      }
      cairo_surface_destroy(tmp);
    }
  }
  path(c->cr, arg);
  moonui_gtk_set_rgb(c->cr, rgb, alpha);
  cairo_fill(c->cr);
}

/* ---- 画布生命周期 ---- */

int moonui_canvas_backend_of(moonui_ptr canvas) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL) {
    return -1;
  }
  /* Linux 只有一个光栅后端（cairo/pixman），没有 mac 那种 CG/Metal 二选一，
   * 所以恒报 AUTO。Core 侧 render_backend_of_code(0) 落到 Auto，不会误判成
   * "用户显式选了 CoreGraphics"。 */
  return 0;
}

moonui_ptr moonui_canvas_create(void) {
  MoonuiCanvasGtk *c = (MoonuiCanvasGtk *)calloc(1, sizeof(MoonuiCanvasGtk));
  if (c == NULL) {
    return 0;
  }
  return (moonui_ptr)(uintptr_t)c;
}

/* 测试专用钩子（与 Windows 半同形，`T190` P1 那条 ABI 的另一半）：Core 在
 * native-common/canvas.mbt 里声明了它，mac / win 都有定义，而 Linux 这份从 P4
 * 起一直缺——**本机没有任何门禁会红**，因为 backends/native-linux 的 moon 测试
 * 当时还是占位 `return ()`，从没链接到过它。T235 P8 把 ABI 符号核对补上 Linux
 * 支（scripts/abi-symbols.sh）的第一天就点名了这一条。
 * Linux 只有一种光栅后端（cairo/pixman），没有 mac 那种 CG / Metal 二选一，
 * 所以 backend 直接忽略、退化成普通画布创建，不影响任何生产路径。 */
moonui_ptr moonui_canvas_create_with_backend(int backend) {
  (void)backend;
  return moonui_canvas_create();
}

/* 运行时切换渲染后端（`T396`）：Linux 只有一种光栅后端（cairo/pixman），
 * 没有 mac 那种 CG / Metal 二选一，no-op 成功（与 Windows 半同形）。 */
int moonui_canvas_set_backend(moonui_ptr canvas, int backend) {
  (void)canvas;
  (void)backend;
  return 0;
}

int moonui_canvas_destroy(moonui_ptr canvas) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  int i;
  if (c == NULL) {
    return -1;
  }
  /* 先摘上屏面：那块面的 draw func 还拿着这个指针，晚一步就是 use-after-free。 */
  for (i = 0; i < MOONUI_CANVAS_AREAS; i++) {
    if (moonui_canvas_areas[i].canvas == c) {
      if (moonui_canvas_areas[i].area != NULL) {
        gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(moonui_canvas_areas[i].area),
                                       NULL, NULL, NULL);
      }
      moonui_canvas_areas[i].area = NULL;
      moonui_canvas_areas[i].canvas = NULL;
    }
  }
  if (c->cr != NULL) {
    cairo_destroy(c->cr);
  }
  if (c->surface != NULL) {
    cairo_surface_destroy(c->surface);
  }
  free(c);
  return 0;
}

int moonui_canvas_begin_frame(moonui_ptr canvas, int w, int h) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || w <= 0 || h <= 0) {
    return -1;
  }
  if (c->cr != NULL) {
    cairo_destroy(c->cr);
    c->cr = NULL;
  }
  if (c->surface != NULL) {
    cairo_surface_destroy(c->surface);
    c->surface = NULL;
  }
  c->surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  if (cairo_surface_status(c->surface) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(c->surface);
    c->surface = NULL;
    return -1;
  }
  c->cr = cairo_create(c->surface);
  if (cairo_status(c->cr) != CAIRO_STATUS_SUCCESS) {
    cairo_destroy(c->cr);
    c->cr = NULL;
    cairo_surface_destroy(c->surface);
    c->surface = NULL;
    return -1;
  }
  /* 开帧即"全透明"。cairo 的新图像表面本来就是全 0（透明黑），不用 paint 一遍；
   * 这里显式写成注释是为了不让后来人以为"忘了清屏"。 */
  c->w = w;
  c->h = h;
  c->stride = cairo_image_surface_get_stride(c->surface);
  c->data = cairo_image_surface_get_data(c->surface);
  /* 投影状态不跨帧（CG 新建 context 也是无影）。 */
  c->shadow_on = 0;
  c->shadow_blur = 0;
  return 0;
}

int moonui_canvas_end_frame(moonui_ptr canvas) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || c->surface == NULL) {
    return -1;
  }
  /* 帧就是位图，收帧只做到点确认（与 mac 同一条）。 */
  return 0;
}

/* ---- 上屏（GtkDrawingArea）---- */

static void moonui_gtk_on_area_draw(GtkDrawingArea *area, cairo_t *cr, int width,
                                    int height, gpointer user_data) {
  MoonuiCanvasGtk *c = (MoonuiCanvasGtk *)user_data;
  int sw, sh;
  (void)area;
  if (c == NULL || c->surface == NULL) {
    return;
  }
  sw = cairo_image_surface_get_width(c->surface);
  sh = cairo_image_surface_get_height(c->surface);
  if (sw <= 0 || sh <= 0) {
    return;
  }
  cairo_save(cr);
  /* 位图是**物理像素**、area 的 width/height 是**逻辑像素**（GTK4 的 draw func
   * 按控件坐标给）。按两者之比缩放，等价于 mac 那边把 layer.contentsScale 对齐
   * 到窗口 backing scale：HiDPI 下 1 物理像素 = 1/scale 逻辑点，位图不会被当成
   * "逻辑尺寸的图"缩小到一半。 */
  if (width > 0 && height > 0) {
    cairo_scale(cr, (double)width / (double)sw, (double)height / (double)sh);
  }
  cairo_set_source_surface(cr, c->surface, 0, 0);
  cairo_paint(cr);
  cairo_restore(cr);
}

/* 登记一块上屏面（同一块重复登记只更新 canvas）。 */
static void moonui_gtk_area_register(GtkWidget *area, MoonuiCanvasGtk *canvas) {
  int i;
  int free_slot = -1;
  for (i = 0; i < MOONUI_CANVAS_AREAS; i++) {
    if (moonui_canvas_areas[i].area == area) {
      moonui_canvas_areas[i].canvas = canvas;
      return;
    }
    if (free_slot < 0 && moonui_canvas_areas[i].area == NULL) {
      free_slot = i;
    }
  }
  if (free_slot < 0) {
    return; /* 表满：安静放弃（上屏是可选通道，不该因此让绘制整条失败） */
  }
  moonui_canvas_areas[free_slot].area = area;
  moonui_canvas_areas[free_slot].canvas = canvas;
}

/* `T503`：自绘后端的进程级指针形状（0 箭头 / 1 文本竖线 / 2 手型）。
 *
 * GTK4 的 cursor 是**逐控件**的（没有 NSCursor 那种进程单例），但这里要的
 * 效果是"指针指向哪块自绘面，那块面就换成对应形状"：给登记表里所有自绘面
 * 都设一遍即可——指针只可能落在其中一块上。原生控件（kind 15 等）各自管
 * 自己的指针，不动它们。未知 shape 按箭头，与 mac 半"不认识就回默认"同口径。 */
void moonui_native_set_cursor(int shape) {
  const char *name;
  int i;
  if (shape == 1) name = "text";
  else if (shape == 2) name = "pointer";
  else name = "default";
  for (i = 0; i < MOONUI_CANVAS_AREAS; i++) {
    if (moonui_canvas_areas[i].area != NULL) {
      gtk_widget_set_cursor_from_name(moonui_canvas_areas[i].area, name);
    }
  }
}

/* 面被销毁时摘表（GtkWidget::destroy）。留着空槽会被下一次登记复用，所以这里
 * 只清内容、不搬动其它槽位。
 *
 * 顺手把画布自己那格 `area` 也清掉：窗口一销毁，GTK 会销毁它的整棵子树，而
 * 画布对象可能比窗口活得久。不清的话，之后一次 present 就会对着已经没了的
 * GtkWidget 调 queue_draw（`T110` 那条"身份登记表要跟销毁同步销账"的同一课）。 */
static void moonui_gtk_on_area_destroy(GtkWidget *area, gpointer user_data) {
  int i;
  (void)user_data;
  for (i = 0; i < MOONUI_CANVAS_AREAS; i++) {
    if (moonui_canvas_areas[i].area == area) {
      MoonuiCanvasGtk *c = moonui_canvas_areas[i].canvas;
      if (c != NULL && c->area == area) {
        c->area = NULL;
      }
      moonui_canvas_areas[i].area = NULL;
      moonui_canvas_areas[i].canvas = NULL;
    }
  }
}

int moonui_canvas_attach_window(moonui_ptr canvas, moonui_ptr window) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  GtkWidget *win = (GtkWidget *)(uintptr_t)window;
  GtkWidget *overlay;
  if (c == NULL || win == NULL) {
    return -1;
  }
  if (c->area == NULL) {
    c->area = gtk_drawing_area_new();
    if (c->area == NULL) {
      return -1;
    }
    gtk_widget_set_hexpand(c->area, TRUE);
    gtk_widget_set_vexpand(c->area, TRUE);
    g_signal_connect(c->area, "destroy", G_CALLBACK(moonui_gtk_on_area_destroy),
                     NULL);
  }
  /* 上屏面挂在窗口内容容器的**主位**（GtkOverlay 的 child）：主位天然跟着窗口
   * 铺满，控件层（overlay 位）压在它上面。这条容器由 widgets_gtk.inc 建，见
   * prelude 的 moonui_gtk_window_overlay——P4 那会儿直接 gtk_window_set_child，
   * 结果是"窗口已经有控件就挂不上画布"，P6-1 起不再有这个限制。 */
  overlay = moonui_gtk_window_overlay(win, 1);
  if (overlay == NULL) {
    return -1; /* 窗口带了别人的内容：不接管 */
  }
  if (gtk_overlay_get_child(GTK_OVERLAY(overlay)) != c->area) {
    if (gtk_overlay_get_child(GTK_OVERLAY(overlay)) != NULL) {
      return -1; /* 主位已被另一块画布占着：一块窗只能挂一张整窗画布 */
    }
    gtk_overlay_set_child(GTK_OVERLAY(overlay), c->area);
  }
  c->window = win;
  gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(c->area),
                                 moonui_gtk_on_area_draw, c, NULL);
  moonui_gtk_area_register(c->area, c);
  return 0;
}

int moonui_canvas_present(moonui_ptr canvas) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || c->surface == NULL || c->area == NULL) {
    return -1;
  }
  /* 一帧一贴：不清画布、不改状态，只是让 GTK 调一次 draw func 把当前位图铺上去。
   * 重画靠再一轮 begin_frame。 */
  gtk_widget_queue_draw(c->area);
  return 0;
}

int moonui_canvas_present_view(moonui_ptr canvas, moonui_ptr view) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  GtkWidget *v = (GtkWidget *)(uintptr_t)view;
  if (c == NULL || v == NULL || c->surface == NULL) {
    return -1;
  }
  /* 只有绘制面能当上屏目标。P6-1 起 `widget_new(18)`（Custom）在 GTK4 侧落地
   * 成 GtkDrawingArea，所以自绘面走的就是这一条——判据就在 GTK_IS_DRAWING_AREA
   * 这一句上，不用按"是不是我们造的"再分一次（attach_window 造的那块也是它）。 */
  if (!GTK_IS_DRAWING_AREA(v)) {
    return -1;
  }
  gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(v), moonui_gtk_on_area_draw, c,
                                 NULL);
  /* 这块面被销毁时摘表（窗口销毁会连带销毁子树，那条路不经过 attach/detach）。
   * 重复挂同一个回调是无害的：摘表本身幂等。不挂的话登记表里会留一个已释放的
   * 面，下一次 present 就对着它 queue_draw。 */
  g_signal_connect(v, "destroy", G_CALLBACK(moonui_gtk_on_area_destroy), NULL);
  moonui_gtk_area_register(v, c);
  gtk_widget_queue_draw(v);
  return 0;
}

/* ---- 状态栈 ---- */

int moonui_canvas_save(moonui_ptr canvas) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  cairo_save(c->cr);
  return 0;
}

int moonui_canvas_restore(moonui_ptr canvas) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  cairo_restore(c->cr);
  return 0;
}

int moonui_canvas_clip_rect(moonui_ptr canvas, int x, int y, int w, int h) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  /* cairo 的 clip 是**累积交集**且受 save/restore 管，与 CG 的 ClipToRect 同构。 */
  cairo_rectangle(c->cr, (double)x, (double)y, (double)w, (double)h);
  cairo_clip(c->cr);
  return 0;
}

int moonui_canvas_translate(moonui_ptr canvas, int dx, int dy) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  cairo_translate(c->cr, (double)dx, (double)dy);
  return 0;
}

int moonui_canvas_rotate(moonui_ptr canvas, int deg_permille) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  /* 顺时针为正（y 向下），与 CG / GDI+ 同口径；cairo 的角度是弧度。 */
  cairo_rotate(c->cr,
               (double)deg_permille / 1000.0 * 3.14159265358979323846 / 180.0);
  return 0;
}

/* ---- 绘制 ---- */

int moonui_canvas_fill_rect(moonui_ptr canvas, int x, int y, int w, int h,
                            int radius_permille, int64_t rgb, int alpha) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  MoonuiGtkRectPath p;
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  if (w <= 0 || h <= 0) {
    return 0; /* 空矩形不是错，什么都不画 */
  }
  p.x = (double)x;
  p.y = (double)y;
  p.w = (double)w;
  p.h = (double)h;
  p.r = (double)radius_permille / 1000.0;
  moonui_gtk_fill_path(c, moonui_gtk_path_rect, &p, rgb, alpha);
  return 0;
}

int moonui_canvas_blur_region(moonui_ptr canvas, int x, int y, int w, int h,
                              int radius_permille) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  int r, x0, y0, x1, y1;
  if (c == NULL || c->surface == NULL || c->data == NULL || w <= 0 || h <= 0) {
    return -1;
  }
  r = radius_permille / 1000;
  if (r < 0) {
    r = 0;
  }
  if (r == 0) {
    return 0; /* 半径 0 是恒等（adapter.h） */
  }
  /* 区域钳到缓冲内：栏贴边时 x/y 可能为 0、w/h 可能越界。 */
  x0 = x < 0 ? 0 : x;
  y0 = y < 0 ? 0 : y;
  x1 = x + w;
  y1 = y + h;
  if (x1 > c->w) {
    x1 = c->w;
  }
  if (y1 > c->h) {
    y1 = c->h;
  }
  if (x1 <= x0 || y1 <= y0) {
    return 0;
  }
  /* 直接改表面像素：cairo 要求先 flush（把可能挂起的绘制落盘）、改完 mark_dirty
   * （让缓存失效），否则后面 read_pixel 或 present 读到的还是旧内容。 */
  cairo_surface_flush(c->surface);
  moonui_gtk_box_blur(c->data, c->stride, x0, y0, x1 - x0, y1 - y0, r);
  cairo_surface_mark_dirty(c->surface);
  return 0;
}

int moonui_canvas_stroke_rect(moonui_ptr canvas, int x, int y, int w, int h,
                              int radius_permille, int64_t rgb,
                              int width_permille) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  MoonuiGtkRectPath p;
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  p.x = (double)x;
  p.y = (double)y;
  p.w = (double)w;
  p.h = (double)h;
  p.r = (double)radius_permille / 1000.0;
  moonui_gtk_path_rect(c->cr, &p);
  moonui_gtk_set_rgb(c->cr, rgb, 255);
  cairo_set_line_width(c->cr, (double)width_permille / 1000.0);
  cairo_stroke(c->cr);
  return 0;
}

int moonui_canvas_fill_linear(moonui_ptr canvas, int x, int y, int w, int h,
                              moonui_ptr stops, int n) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  typedef struct {
    double pos, r, g, b;
  } Stop;
  const int64_t *raw;
  Stop *s;
  cairo_pattern_t *pat;
  int i, j;
  if (c == NULL || c->cr == NULL || stops == 0 || n < 2 || w <= 0 || h <= 0) {
    return -1;
  }
  raw = (const int64_t *)(uintptr_t)stops;
  s = (Stop *)calloc((size_t)n, sizeof(Stop));
  if (s == NULL) {
    return -1;
  }
  for (i = 0; i < n; i++) {
    double pos = (double)raw[i * 2] / 1000.0;
    int64_t rgb = raw[i * 2 + 1];
    if (pos < 0) {
      pos = 0;
    }
    if (pos > 1) {
      pos = 1;
    }
    s[i].pos = pos;
    s[i].r = (double)((rgb >> 16) & 0xFF) / 255.0;
    s[i].g = (double)((rgb >> 8) & 0xFF) / 255.0;
    s[i].b = (double)(rgb & 0xFF) / 255.0;
  }
  /* cairo 要求 offset 非递减（会给 warning 且结果不可预期），ABI 说端点序随意，
   * 所以这里按 pos 插排（n 是个位数）。 */
  for (i = 1; i < n; i++) {
    Stop key = s[i];
    j = i - 1;
    while (j >= 0 && s[j].pos > key.pos) {
      s[j + 1] = s[j];
      j--;
    }
    s[j + 1] = key;
  }
  /* 垂直从上到下（adapter.h 第一期口径），色带沿 y 展开。 */
  pat = cairo_pattern_create_linear((double)x, (double)y, (double)x,
                                    (double)(y + h));
  if (cairo_pattern_status(pat) != CAIRO_STATUS_SUCCESS) {
    cairo_pattern_destroy(pat);
    free(s);
    return -1;
  }
  for (i = 0; i < n; i++) {
    cairo_pattern_add_color_stop_rgb(pat, s[i].pos, s[i].r, s[i].g, s[i].b);
  }
  free(s);
  cairo_save(c->cr);
  cairo_rectangle(c->cr, (double)x, (double)y, (double)w, (double)h);
  cairo_clip(c->cr);
  cairo_set_source(c->cr, pat);
  cairo_paint(c->cr);
  cairo_restore(c->cr);
  cairo_pattern_destroy(pat);
  return 0;
}

int moonui_canvas_shadow(moonui_ptr canvas, int dx, int dy, int blur_permille,
                         int64_t rgb) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  if (blur_permille <= 0) {
    /* 清零口：显式关掉投影（状态语义，见 adapter.h）。 */
    c->shadow_on = 0;
    c->shadow_blur = 0;
    return 0;
  }
  c->shadow_on = 1;
  c->shadow_dx = dx;
  c->shadow_dy = dy;
  c->shadow_blur = blur_permille / 1000;
  if (c->shadow_blur < 1) {
    c->shadow_blur = 1;
  }
  c->shadow_rgb = rgb;
  return 0;
}

int moonui_canvas_line(moonui_ptr canvas, int x0, int y0, int x1, int y1,
                       int64_t rgb, int width_permille) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  cairo_new_path(c->cr);
  cairo_move_to(c->cr, (double)x0, (double)y0);
  cairo_line_to(c->cr, (double)x1, (double)y1);
  moonui_gtk_set_rgb(c->cr, rgb, 255);
  /* 默认线帽是 BUTT（方头不延伸），与 CG 的 kCGLineCapButt 同档。 */
  cairo_set_line_width(c->cr, (double)width_permille / 1000.0);
  cairo_stroke(c->cr);
  return 0;
}

int moonui_canvas_stroke_arc(moonui_ptr canvas, int cx, int cy, int r,
                             int start_deg_permille, int sweep_deg_permille,
                             int64_t rgb, int width_permille) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  MoonuiGtkArcPath a;
  double sweep;
  if (c == NULL || c->cr == NULL) {
    return -1;
  }
  if (r <= 0 || width_permille <= 0) {
    return -1;
  }
  if (sweep_deg_permille == 0) {
    /* 进度 0% 是正常状态，不是错误：什么都不画。 */
    return 0;
  }
  /* 度 × 1000 → 弧度。y 向下时"角度增大 = 屏幕顺时针"，与 ABI 的定义同向，
   * 所以不需要像 CG 那样再翻一层（CG 的弧按 y 向上定义，mac 那份是采样折线
   * 绕开的）。 */
  a.cx = (double)cx;
  a.cy = (double)cy;
  a.r = (double)r;
  a.a0 = (double)start_deg_permille / 1000.0 * M_PI / 180.0;
  sweep = (double)sweep_deg_permille / 1000.0 * M_PI / 180.0;
  if (sweep >= 2.0 * M_PI) {
    sweep = 2.0 * M_PI;
  } else if (sweep <= -2.0 * M_PI) {
    sweep = -2.0 * M_PI;
  }
  a.sweep = sweep;
  moonui_gtk_path_arc(c->cr, &a);
  moonui_gtk_set_rgb(c->cr, rgb, 255);
  cairo_set_line_width(c->cr, (double)width_permille / 1000.0);
  cairo_stroke(c->cr);
  return 0;
}

int moonui_canvas_fill_polygon(moonui_ptr canvas, moonui_ptr points, int n,
                               int64_t rgb, int alpha) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  MoonuiGtkPolyPath p;
  if (c == NULL || c->cr == NULL || points == 0 || n < 3) {
    return -1;
  }
  p.pts = (const int32_t *)(uintptr_t)points;
  p.n = n;
  moonui_gtk_fill_path(c, moonui_gtk_path_poly, &p, rgb, alpha);
  return 0;
}

/* ---- 文本（Pango）----
 * mac 用 CoreText，这边用 Pango——两者都不保证与对方逐像素相同，所以 ABI 只承诺
 * "量出来的就是画出来的"（度量与绘制共用同一套参数、同一个 layout 构造），跨平台
 * 的字号/字体族由各自系统决定。 */

/* 应用级字族（`T314`）：`App::set_font_family` 推来的 UTF-8 族名，"" = 跟随
 * fontconfig 默认。进程一份（所有窗口共用同一份底样式）。Pango 自己会按
 * fontconfig 做回退，族名写错不会崩、只会落到默认那一族。 */
static char moonui_gtk_canvas_family[128];

int moonui_native_set_canvas_font_family(const char *name, int name_len) {
  int n = 0;
  if (name != NULL && name_len > 0) {
    n = name_len;
    if (n >= (int)sizeof(moonui_gtk_canvas_family)) {
      n = (int)sizeof(moonui_gtk_canvas_family) - 1;
    }
    memcpy(moonui_gtk_canvas_family, name, (size_t)n);
  }
  moonui_gtk_canvas_family[n] = '\0';
  return 0;
}

/* 字号口径：adapter.h 的 font_permille 是"点 × 1000"，而 mac 的位图上下文里
 * 1 点 = 1 设备像素。Pango 的 point size 走 96dpi（13pt 会画成 17px），所以这里
 * 用 **absolute size**（device unit = 像素），让 13pt 在这边也是 13px —— 否则
 * 同一个设计在 Linux 上字会比 mac 大 33%。 */
static PangoFontDescription *moonui_gtk_font_desc(int font_permille, int weight) {
  PangoFontDescription *d = pango_font_description_new();
  double px = (double)font_permille / 1000.0;
  if (px <= 0) {
    px = 12.0;
  }
  pango_font_description_set_absolute_size(d, px * (double)PANGO_SCALE);
  /* 应用级字族（`T314`）：没设过就一个字都不设，仍是 fontconfig 默认
   * （`T313` 之前的口径）；设了就量/画都按这一族走。 */
  if (moonui_gtk_canvas_family[0] != '\0') {
    pango_font_description_set_family(d, moonui_gtk_canvas_family);
  }
  if (weight & 2) {
    pango_font_description_set_weight(d, PANGO_WEIGHT_BOLD);
  } else if (weight & 1) {
    pango_font_description_set_weight(d, PANGO_WEIGHT_MEDIUM);
  } else {
    pango_font_description_set_weight(d, PANGO_WEIGHT_NORMAL);
  }
  /* `T463`：weight 的 bit2 是斜体（位掩码见 adapter.h）。Pango 的 style 与
   * weight 正交，粗斜可以同时生效。 */
  if (weight & 4) {
    pango_font_description_set_style(d, PANGO_STYLE_ITALIC);
  }
  return d;
}

/* 一个 layout，字体族走 fontconfig 的默认 sans（mac 那边是系统字体，同样是
 * "平台自己的默认"，不在适配器里钉字体名——字族是 Core 的设计决定）。 */
static PangoLayout *moonui_gtk_layout(const char *utf8, int len,
                                      int font_permille, int weight) {
  PangoFontMap *fm = pango_cairo_font_map_get_default();
  PangoContext *ctx;
  PangoLayout *l;
  PangoFontDescription *d;
  if (fm == NULL || utf8 == NULL || len <= 0) {
    return NULL;
  }
  ctx = pango_font_map_create_context(fm);
  if (ctx == NULL) {
    return NULL;
  }
  l = pango_layout_new(ctx);
  g_object_unref(ctx);
  if (l == NULL) {
    return NULL;
  }
  d = moonui_gtk_font_desc(font_permille, weight);
  pango_layout_set_font_description(l, d);
  pango_font_description_free(d);
  pango_layout_set_text(l, utf8, len);
  return l;
}

/* T481/T484：按字体档位/自定义族名建 layout。0 默认；1 无衬线 / 2 衬线 /
 * 3 等宽；name/len 非空时优先用任意已装族名（UTF-8）。名字交给 fontconfig
 * 匹配，缺字族会自然回退到本机近似族（截图水印是装饰，不因此整段消失）。 */
static PangoLayout *moonui_gtk_layout_family(const char *utf8, int len,
                                             int font_permille, int weight,
                                             int family, const char *name,
                                             int name_len) {
  PangoLayout *l = moonui_gtk_layout(utf8, len, font_permille, weight);
  const PangoFontDescription *d;
  PangoFontDescription *copy;
  char *want = NULL;
  const char *preset = NULL;
  if (l == NULL) {
    return l;
  }
  if (name != NULL && name_len > 0) {
    want = g_strndup(name, (gsize)name_len);
  } else if (family == 1) {
    preset = "DejaVu Sans";
  } else if (family == 2) {
    preset = "DejaVu Serif";
  } else if (family == 3) {
    preset = "DejaVu Sans Mono";
  }
  if (want == NULL && preset == NULL) {
    return l;
  }
  d = pango_layout_get_font_description(l);
  if (d == NULL) {
    g_free(want);
    return l;
  }
  copy = pango_font_description_copy(d);
  if (copy == NULL) {
    g_free(want);
    return l;
  }
  pango_font_description_set_family(copy, want != NULL ? want : preset);
  pango_layout_set_font_description(l, copy);
  pango_font_description_free(copy);
  g_free(want);
  return l;
}

/* T484：枚举已装字族（Pango 列表，fontconfig 序）。UTF-8 + '\n'。 */
moonbit_bytes_t moonui_native_font_families(void) {
  PangoFontMap *fm = pango_cairo_font_map_get_default();
  PangoFontFamily **fams = NULL;
  GString *acc;
  moonbit_bytes_t out;
  int n = 0;
  int i;
  if (fm == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  pango_font_map_list_families(fm, &fams, &n);
  if (fams == NULL || n <= 0) {
    g_free(fams);
    return moonbit_make_bytes(0, 0);
  }
  acc = g_string_new(NULL);
  for (i = 0; i < n; i++) {
    const char *name = pango_font_family_get_name(fams[i]);
    if (name == NULL) {
      continue;
    }
    g_string_append(acc, name);
    g_string_append_c(acc, '\n');
  }
  g_free(fams);
  if (acc->len == 0) {
    g_string_free(acc, TRUE);
    return moonbit_make_bytes(0, 0);
  }
  out = moonbit_make_bytes((int32_t)acc->len, 0);
  memcpy(out, acc->str, acc->len);
  g_string_free(acc, TRUE);
  return out;
}

/* T414：带字距（letter-spacing）的 layout。kern_permille 是每字推进补偿
 * （千分 px，负值收紧）；用 PangoAttrLetterSpacing 把整段包一层。 */
static PangoLayout *moonui_gtk_layout_kern(const char *utf8, int len,
                                           int font_permille, int weight,
                                           int kern_permille) {
  PangoLayout *l = moonui_gtk_layout(utf8, len, font_permille, weight);
  if (l == NULL || kern_permille == 0) {
    return l;
  }
  PangoAttrList *attrs = pango_attr_list_new();
  if (attrs == NULL) {
    return l;
  }
  PangoAttribute *a = pango_attr_letter_spacing_new(kern_permille);
  if (a != NULL) {
    pango_attr_list_insert(attrs, a);
    pango_layout_set_attributes(l, attrs);
  }
  pango_attr_list_unref(attrs);
  return l;
}

int64_t moonui_canvas_measure_text(const char *utf8, int len,
                                   int font_permille, int weight) {
  PangoLayout *l;
  PangoRectangle logical;
  if (utf8 == NULL || len <= 0) {
    return -1;
  }
  l = moonui_gtk_layout(utf8, len, font_permille, weight);
  if (l == NULL) {
    return -1;
  }
  /* logical extents 是"行框"（宽 + 行高，含 ascent/descent），与 mac 的
   * NSAttributedString -size 同一档；ink extents 只包住墨迹，会把行高算小。 */
  pango_layout_get_pixel_extents(l, NULL, &logical);
  g_object_unref(l);
  return ((int64_t)logical.width << 32) | (int64_t)(uint32_t)logical.height;
}

int moonui_canvas_draw_text(moonui_ptr canvas, const char *utf8, int len, int x,
                            int y, int font_permille, int weight, int64_t rgb) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  PangoLayout *l;
  if (c == NULL || c->cr == NULL || utf8 == NULL || len <= 0) {
    return -1;
  }
  l = moonui_gtk_layout(utf8, len, font_permille, weight);
  if (l == NULL) {
    return -1;
  }
  cairo_save(c->cr);
  /* y 是**顶边**（adapter.h）：layout 的原点就是首行的左上，直接放过去。
   * update_layout 必须在 move_to 之后、show 之前：它把 layout 的 context 换成
   * 跟着这个 cairo_t 的那一份（含 CTM 与字体选项），漏了这句，translate/save
   * 之后画出来的位置与度量就对不上。 */
  cairo_move_to(c->cr, (double)x, (double)y);
  moonui_gtk_set_rgb(c->cr, rgb, 255);
  pango_cairo_update_layout(c->cr, l);
  pango_cairo_show_layout(c->cr, l);
  cairo_restore(c->cr);
  g_object_unref(l);
  return 0;
}

/* T480/T481/T484：带透明度、字体档位与自定义字族的文本。cairo 的 source
 * 用 rgba，alpha 直接进颜色；family/name 选字族。 */
int moonui_canvas_draw_text_alpha(moonui_ptr canvas, const char *utf8, int len,
                                  int x, int y, int font_permille, int weight,
                                  int64_t rgb, int alpha, int family,
                                  const char *family_name,
                                  int family_name_len) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  PangoLayout *l;
  if (c == NULL || c->cr == NULL || utf8 == NULL || len <= 0) {
    return -1;
  }
  if (alpha < 0) {
    alpha = 0;
  }
  if (alpha > 255) {
    alpha = 255;
  }
  l = moonui_gtk_layout_family(utf8, len, font_permille, weight, family,
                               family_name, family_name_len);
  if (l == NULL) {
    return -1;
  }
  cairo_save(c->cr);
  cairo_move_to(c->cr, (double)x, (double)y);
  moonui_gtk_set_rgb(c->cr, rgb, alpha);
  pango_cairo_update_layout(c->cr, l);
  pango_cairo_show_layout(c->cr, l);
  cairo_restore(c->cr);
  g_object_unref(l);
  return 0;
}

int64_t moonui_canvas_measure_text_kern(const char *utf8, int len,
                                        int font_permille, int weight,
                                        int kern_permille) {
  PangoLayout *l;
  PangoRectangle logical;
  if (utf8 == NULL || len <= 0) {
    return -1;
  }
  l = moonui_gtk_layout_kern(utf8, len, font_permille, weight, kern_permille);
  if (l == NULL) {
    return -1;
  }
  pango_layout_get_pixel_extents(l, NULL, &logical);
  g_object_unref(l);
  return ((int64_t)logical.width << 32) | (int64_t)(uint32_t)logical.height;
}

int moonui_canvas_draw_text_kern(moonui_ptr canvas, const char *utf8, int len,
                                 int x, int y, int font_permille, int weight,
                                 int64_t rgb, int kern_permille) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  PangoLayout *l;
  if (c == NULL || c->cr == NULL || utf8 == NULL || len <= 0) {
    return -1;
  }
  l = moonui_gtk_layout_kern(utf8, len, font_permille, weight, kern_permille);
  if (l == NULL) {
    return -1;
  }
  cairo_save(c->cr);
  cairo_move_to(c->cr, (double)x, (double)y);
  moonui_gtk_set_rgb(c->cr, rgb, 255);
  pango_cairo_update_layout(c->cr, l);
  pango_cairo_show_layout(c->cr, l);
  cairo_restore(c->cr);
  g_object_unref(l);
  return 0;
}

/* T416：多 run 连续排字。runs_blob 打包（每 run：int32 text_len(L) +
 * text_len 字节 UTF-8 + int64 rgb(L) + int32 weight(L) + int32 kern_permille(L)）。
 * 把各 run 文本拼成**一段** layout（Pango 本来就连续排字，行首标点全宽、
 * run 间自然推进），再按字节区间挂前景色/字重/字距属性。 */
int moonui_canvas_draw_text_runs(moonui_ptr canvas, const char *runs_blob,
                                 int blob_len, int x, int y, int font_permille) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  const unsigned char *p = (const unsigned char *)runs_blob;
  GString *text;
  PangoLayout *l;
  PangoAttrList *attrs;
  int off = 0;
  int total = 0;
  if (c == NULL || c->cr == NULL || runs_blob == NULL || blob_len <= 0) {
    return -1;
  }
  text = g_string_new(NULL);
  attrs = pango_attr_list_new();
  while (off + 4 <= blob_len) {
    int32_t text_len = (int32_t)((uint32_t)p[off] | ((uint32_t)p[off + 1] << 8) |
                                 ((uint32_t)p[off + 2] << 16) |
                                 ((uint32_t)p[off + 3] << 24));
    off += 4;
    if (off + text_len + 8 + 4 + 4 > blob_len) {
      break;
    }
    g_string_append_len(text, (const char *)(p + off), (gsize)text_len);
    off += text_len;
    int64_t rgb = (int64_t)((uint64_t)p[off] | ((uint64_t)p[off + 1] << 8) |
                            ((uint64_t)p[off + 2] << 16) |
                            ((uint64_t)p[off + 3] << 24) |
                            ((uint64_t)p[off + 4] << 32) |
                            ((uint64_t)p[off + 5] << 40) |
                            ((uint64_t)p[off + 6] << 48) |
                            ((uint64_t)p[off + 7] << 56));
    off += 8;
    int32_t weight = (int32_t)((uint32_t)p[off] | ((uint32_t)p[off + 1] << 8) |
                               ((uint32_t)p[off + 2] << 16) |
                               ((uint32_t)p[off + 3] << 24));
    off += 4;
    int32_t kern = (int32_t)((uint32_t)p[off] | ((uint32_t)p[off + 1] << 8) |
                             ((uint32_t)p[off + 2] << 16) |
                             ((uint32_t)p[off + 3] << 24));
    off += 4;
    if (text_len <= 0) {
      continue;
    }
    int start = total;
    int end = total + text_len;
    /* 前景色（含 alpha 0）：Pango 的前景色是 0xRRGGBB 无 alpha，把 rgb 的
     * 低 24 位拿来用。 */
    PangoAttribute *fg = pango_attr_foreground_new(
      (guint)((rgb >> 16) & 0xFF), (guint)((rgb >> 8) & 0xFF), (guint)(rgb & 0xFF));
    if (fg != NULL) {
      fg->start_index = (guint)start;
      fg->end_index = (guint)end;
      pango_attr_list_insert(attrs, fg);
    }
    if (weight >= 2) {
      PangoAttribute *w = pango_attr_weight_new(PANGO_WEIGHT_BOLD);
      if (w != NULL) {
        w->start_index = (guint)start;
        w->end_index = (guint)end;
        pango_attr_list_insert(attrs, w);
      }
    } else if (weight == 1) {
      PangoAttribute *w = pango_attr_weight_new(PANGO_WEIGHT_MEDIUM);
      if (w != NULL) {
        w->start_index = (guint)start;
        w->end_index = (guint)end;
        pango_attr_list_insert(attrs, w);
      }
    }
    if (kern != 0) {
      PangoAttribute *k = pango_attr_letter_spacing_new(kern);
      if (k != NULL) {
        k->start_index = (guint)start;
        k->end_index = (guint)end;
        pango_attr_list_insert(attrs, k);
      }
    }
    total = end;
  }
  if (total <= 0) {
    g_string_free(text, TRUE);
    pango_attr_list_unref(attrs);
    return -1;
  }
  l = moonui_gtk_layout(text->str, (int)text->len, font_permille, 0);
  g_string_free(text, TRUE);
  if (l == NULL) {
    pango_attr_list_unref(attrs);
    return -1;
  }
  pango_layout_set_attributes(l, attrs);
  pango_attr_list_unref(attrs);
  cairo_save(c->cr);
  cairo_move_to(c->cr, (double)x, (double)y);
  pango_cairo_update_layout(c->cr, l);
  pango_cairo_show_layout(c->cr, l);
  cairo_restore(c->cr);
  g_object_unref(l);
  return 0;
}

/* ---- 位图 ---- */

int moonui_canvas_draw_image(moonui_ptr canvas, const char *bytes, int len, int x,
                             int y, int w, int h) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  GBytes *gb;
  GInputStream *in;
  GdkPixbuf *pb;
  GdkPixbuf *scaled;
  GError *err = NULL;
  cairo_surface_t *tmp;
  uint8_t *dst_base;
  int dst_stride;
  int row, col;
  int nch, pstride;
  const guchar *src;
  if (c == NULL || c->cr == NULL || bytes == NULL || len <= 0 || w <= 0 ||
      h <= 0) {
    return -1;
  }
  /* 解码走 gdk-pixbuf：GTK4 生态里它就是"平台认得的图像编码"的入口
   * （adapter.h 沿 T86⑤ 的约定，mac 那边是 NSImage）。 */
  gb = g_bytes_new(bytes, (gsize)len);
  in = g_memory_input_stream_new_from_bytes(gb);
  pb = gdk_pixbuf_new_from_stream(in, NULL, &err);
  g_object_unref(in);
  g_bytes_unref(gb);
  if (pb == NULL) {
    if (err != NULL) {
      g_error_free(err);
    }
    return -1;
  }
  scaled = gdk_pixbuf_scale_simple(pb, w, h, GDK_INTERP_BILINEAR);
  g_object_unref(pb);
  if (scaled == NULL) {
    return -1;
  }
  /* 转成 cairo 的预乘 ARGB32：pixbuf 给的是**未预乘**的 R G B [A]，cairo 要
   * 0xAARRGGBB 且已预乘。按 32 位整数写（而不是按字节写），大小端都对。 */
  tmp = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  if (cairo_surface_status(tmp) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(tmp);
    g_object_unref(scaled);
    return -1;
  }
  dst_base = cairo_image_surface_get_data(tmp);
  dst_stride = cairo_image_surface_get_stride(tmp);
  nch = gdk_pixbuf_get_n_channels(scaled);
  pstride = gdk_pixbuf_get_rowstride(scaled);
  src = gdk_pixbuf_read_pixels(scaled);
  if (dst_base == NULL || src == NULL) {
    cairo_surface_destroy(tmp);
    g_object_unref(scaled);
    return -1;
  }
  for (row = 0; row < h; row++) {
    uint32_t *d = (uint32_t *)(void *)(dst_base + (size_t)row * (size_t)dst_stride);
    const guchar *s = src + (size_t)row * (size_t)pstride;
    for (col = 0; col < w; col++) {
      uint32_t r = s[0];
      uint32_t g = s[1];
      uint32_t b = s[2];
      uint32_t a = (nch == 4) ? s[3] : 255u;
      d[col] = (a << 24) | (((r * a) / 255u) << 16) | (((g * a) / 255u) << 8) |
               ((b * a) / 255u);
      s += nch;
    }
  }
  cairo_surface_mark_dirty(tmp);
  g_object_unref(scaled);
  cairo_set_source_surface(c->cr, tmp, (double)x, (double)y);
  cairo_paint(c->cr);
  cairo_surface_destroy(tmp);
  return 0;
}

/* 正立贴图（T430）：cairo 的坐标本来就是左上原点、y 向下（本文件头注那条
 * "这里不像 mac 那样翻 CTM"），`draw_image` 也把 pixbuf 的第 0 行画到表面第
 * 0 行，所以两条逐字同体。三端里只有 mac 需要为这条契约多走一分支。 */
int moonui_canvas_draw_image_upright(moonui_ptr canvas, const char *bytes,
                                     int len, int x, int y, int w, int h) {
  return moonui_canvas_draw_image(canvas, bytes, len, x, y, w, h);
}

/* PNG 流式写的落点：自己攒一段 buffer（不走 GByteArray——这片的真实实现已经
 * 是 cairo/pixbuf 那一层，少牵一个 glib 容器就少一条 mock/真头两条构建的
 * 差异）。一倍一倍扩容，失败就把 oom 立起来，回调返回 WRITE_ERROR 让 cairo
 * 自己收尾。 */
typedef struct {
  unsigned char *p;
  size_t len;
  size_t cap;
  int oom;
} MoonuiGtkPngBuf;

static cairo_status_t moonui_gtk_png_write(void *closure,
                                           const unsigned char *data,
                                           unsigned int length) {
  MoonuiGtkPngBuf *b = (MoonuiGtkPngBuf *)closure;
  unsigned char *np;
  size_t cap;
  if (b->oom != 0) {
    return CAIRO_STATUS_WRITE_ERROR;
  }
  if (b->len + (size_t)length > b->cap) {
    cap = b->cap != 0 ? b->cap : 65536u;
    while (cap < b->len + (size_t)length) {
      cap *= 2u;
    }
    np = (unsigned char *)realloc(b->p, cap);
    if (np == NULL) {
      b->oom = 1;
      return CAIRO_STATUS_WRITE_ERROR;
    }
    b->p = np;
    b->cap = cap;
  }
  memcpy(b->p + b->len, data, (size_t)length);
  b->len += (size_t)length;
  return CAIRO_STATUS_SUCCESS;
}

/* 画布位图 → PNG（子矩形，T430）：先在同等大小的临时表面上把源表面按
 * (-x0,-y0) 贴一遍（cairo_paint 自带裁剪，越界部分自然被丢掉），再
 * `cairo_surface_write_to_png_stream` 编码。
 *
 * 行序：cairo 图像表面第 0 行就是顶行，源与目标的偏移都是整像素，所以
 * 输出 PNG 第 r 行 = 画布第 r 行，与 mac / Windows 同一契约。 */
moonbit_bytes_t moonui_canvas_export_png(moonui_ptr canvas, int x, int y, int w,
                                         int h) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  cairo_surface_t *crop;
  cairo_t *cr;
  cairo_status_t st;
  MoonuiGtkPngBuf buf;
  moonbit_bytes_t out = moonbit_make_bytes(0, 0);
  int x0, y0, x1, y1;
  if (c == NULL || c->surface == NULL || c->data == NULL) {
    return out;
  }
  x0 = x < 0 ? 0 : x;
  y0 = y < 0 ? 0 : y;
  x1 = (x + w) > c->w ? c->w : (x + w);
  y1 = (y + h) > c->h ? c->h : (y + h);
  if (x1 <= x0 || y1 <= y0) {
    return out;
  }
  /* 直接读表面上那块像素前必须 flush：cairo 可能还有没落到缓冲里的绘制。 */
  cairo_surface_flush(c->surface);
  crop = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, x1 - x0, y1 - y0);
  if (cairo_surface_status(crop) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(crop);
    return out;
  }
  cr = cairo_create(crop);
  if (cairo_status(cr) != CAIRO_STATUS_SUCCESS) {
    cairo_destroy(cr);
    cairo_surface_destroy(crop);
    return out;
  }
  cairo_set_source_surface(cr, c->surface, (double)(-x0), (double)(-y0));
  cairo_paint(cr);
  cairo_destroy(cr);
  cairo_surface_mark_dirty(crop);
  memset(&buf, 0, sizeof(buf));
  st = cairo_surface_write_to_png_stream(crop, moonui_gtk_png_write, &buf);
  cairo_surface_destroy(crop);
  if (st == CAIRO_STATUS_SUCCESS && buf.oom == 0 && buf.len > 0) {
    out = moonbit_make_bytes((int)buf.len, 0);
    memcpy(out, buf.p, buf.len);
  }
  if (buf.p != NULL) {
    free(buf.p);
  }
  return out;
}

int64_t moonui_canvas_read_pixel(moonui_ptr canvas, int x, int y) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  uint32_t p;
  uint32_t a;
  if (c == NULL || c->surface == NULL || c->data == NULL) {
    return -1;
  }
  if (x < 0 || y < 0 || x >= c->w || y >= c->h) {
    return -1;
  }
  /* 直接读表面像素前必须 flush：cairo 可能还有没落到缓冲里的绘制。 */
  cairo_surface_flush(c->surface);
  memcpy(&p, c->data + (size_t)y * (size_t)c->stride + (size_t)x * 4, 4);
  a = (p >> 24) & 0xFFu;
  if (a == 0) {
    return -1; /* 全透明：ABI 约定返回 -1（"没有像素"） */
  }
  /* 预乘展开：a=255 时逐位精确，半透明按 a 归一回 0xRRGGBB。与 mac 那份同一算式
   * （只是通道位置不同：cairo 的 ARGB32 里 R 在高位）。 */
  return (int64_t)((uint32_t)(((p >> 16) & 0xFFu) * 255u / a) << 16) |
         (int64_t)((uint32_t)(((p >> 8) & 0xFFu) * 255u / a) << 8) |
         (int64_t)(uint32_t)((p & 0xFFu) * 255u / a);
}

/* 批量读一块像素并按块平均（`T433` 马赛克，契约见 adapter.h 同名片）。
 *
 * 与 mac 那份同一套算式，只换通道位置：cairo 的 ARGB32 是**预乘**、按 32 位
 * 整数取（`0xAARRGGBB`，大小端都对，见本节头注），所以 R 在高位；累加时先
 * 按 a 归一再平均，与 `read_pixel` 的口径一致。a=0 的像素不参与平均（它没有
 * 颜色，算进去只会把整块拉黑）。
 *
 * 读之前必须 `cairo_surface_flush`：cairo 可能还有没落到缓冲里的绘制（同
 * `read_pixel` 与 `export_png`）。 */
moonbit_bytes_t moonui_canvas_read_region(moonui_ptr canvas, int x, int y,
                                          int w, int h, int block) {
  MoonuiCanvasGtk *c = moonui_canvas_gtk_of(canvas);
  moonbit_bytes_t out = moonbit_make_bytes(0, 0);
  uint8_t *dst;
  int x0, y0, x1, y1, ow, oh, bx, by;
  size_t need;
  if (c == NULL || c->surface == NULL || c->data == NULL) {
    return out;
  }
  cairo_surface_flush(c->surface);
  if (block < 1) {
    block = 1;
  }
  x0 = x < 0 ? 0 : x;
  y0 = y < 0 ? 0 : y;
  x1 = (x + w) > c->w ? c->w : (x + w);
  y1 = (y + h) > c->h ? c->h : (y + h);
  if (x1 <= x0 || y1 <= y0) {
    return out;
  }
  ow = (x1 - x0 + block - 1) / block;
  oh = (y1 - y0 + block - 1) / block;
  need = (size_t)ow * (size_t)oh * 4u;
  if (need == 0 || need > (size_t)0x7FFFFFFF) {
    return out;
  }
  out = moonbit_make_bytes((int)need, 0);
  dst = out;
  for (by = 0; by < oh; by++) {
    int ry0 = y0 + by * block;
    int ry1 = ry0 + block;
    int i;
    if (ry1 > y1) {
      ry1 = y1;
    }
    for (bx = 0; bx < ow; bx++) {
      int rx0 = x0 + bx * block;
      int rx1 = rx0 + block;
      uint32_t sr = 0, sg = 0, sb = 0, sa = 0, n = 0;
      int j;
      if (rx1 > x1) {
        rx1 = x1;
      }
      for (i = ry0; i < ry1; i++) {
        const uint8_t *row = c->data + (size_t)i * (size_t)c->stride;
        for (j = rx0; j < rx1; j++) {
          uint32_t p;
          uint32_t a;
          memcpy(&p, row + (size_t)j * 4, 4);
          a = (p >> 24) & 0xFFu;
          if (a == 0) {
            continue;
          }
          if (a == 255u) {
            sr += (p >> 16) & 0xFFu;
            sg += (p >> 8) & 0xFFu;
            sb += p & 0xFFu;
          } else {
            sr += (((p >> 16) & 0xFFu) * 255u) / a;
            sg += (((p >> 8) & 0xFFu) * 255u) / a;
            sb += ((p & 0xFFu) * 255u) / a;
          }
          sa += a;
          n++;
        }
      }
      if (n == 0) {
        dst[0] = 0;
        dst[1] = 0;
        dst[2] = 0;
        dst[3] = 0;
      } else {
        dst[0] = (uint8_t)(sr / n);
        dst[1] = (uint8_t)(sg / n);
        dst[2] = (uint8_t)(sb / n);
        dst[3] = (uint8_t)(sa / n);
      }
      dst += 4;
    }
  }
  return out;
}

/* ---- 画布输入法代理（T392）----
 * 自绘控件没有原生文本视图，macOS 挂一只隐形 NSTextView 当 first responder 接
 * 输入法；Linux 没有"文本视图"这回事——GtkIMContext 只是键过滤 + preedit/
 * commit 信号，不持文本。所以这里维护一份 C 侧**状态镜像**（全文 + 插入点 +
 * 组合串），10 条 canvas_ime_* 读写这份镜像，语义与 mac 的隐形 NSTextView 对
 * 齐（adapter.h 那段的契约：text/caret/marked 同步读回、caret 与 marked 都是
 * UTF-16 下标、compose/commit 是判据替投）。
 *
 * 真输入法（GtkIMContext 过滤键 + preedit/commit 信号）在下一刀接：镜像已就
 * 位，信号的 handler 只需写这份镜像（与注入路径同一条写口），键路由是自绘面
 * 没有原生文本控件、窗口 key controller 的键要先进 GtkIMContext 那一半。
 */

typedef struct MoonuiCanvasImeProxy {
  char *text;    /* 全文 UTF-8（含组合串），NUL 结尾；空 = 空文本 */
  int caret;     /* UTF-16 下标，插入点（活动端） */
  int sel;       /* UTF-16 下标，选区锚点（caret==sel 即无选区） */
  char *marked;  /* 组合串 UTF-8，NUL 结尾；空 = 无组合 */
  int font_px;   /* 字号（物理像素），候选窗对齐用 */
  /* 真输入法（T392 ①的另半）：每窗一份 GtkIMMulticontext（走系统 IM 模块
   * 如 fcitx/ibus），begin 时 focus_in、end 时 focus_out；窗口键在
   * `moonui_key_pressed` 里先喂它（ime_active 时），吞了就只给 MoonBit 报
   * KeyDown（对齐 mac 的进程级监听先于 first responder），不再放行 GTK 默认。
   * 信号（preedit-changed / commit）写这份镜像——与判据注入（compose/commit
   * _in_window）同一条写口，真键与注入共用镜像。 */
  GtkIMContext *ctx;
  int ime_active; /* begin→end 之间为 1，键路由才喂 ctx */
  int rect_x, rect_y, rect_w, rect_h; /* 候选窗定位：客户区物理像素矩形 */
} MoonuiCanvasImeProxy;

static const char *const moonui_canvas_ime_key = "moonui-canvas-ime";

/* UTF-16 码元数（MoonBit String 的下标口径；4 字节 UTF-8 = 代理对 = 2 码元）。
 * 空指针按 0。 */
static int moonui_utf16_len(const char *s) {
  int n = 0;
  if (s == NULL) {
    return 0;
  }
  while (*s) {
    unsigned char c = (unsigned char)*s;
    if (c < 0x80) {
      n += 1;
      s += 1;
    } else if ((c >> 5) == 6) {
      n += 1;
      s += 2;
    } else if ((c >> 4) == 14) {
      n += 1;
      s += 3;
    } else {
      n += 2;
      s += 4;
    }
  }
  return n;
}

/* UTF-16 下标 → 字节偏移（idx 夹到 [0, utf16_len]）。 */
static int moonui_utf16_to_byte(const char *s, int idx) {
  const char *p = s;
  int n = 0;
  if (s == NULL || idx <= 0) {
    return 0;
  }
  while (*p && n < idx) {
    unsigned char c = (unsigned char)*p;
    if (c < 0x80) {
      p += 1;
      n += 1;
    } else if ((c >> 5) == 6) {
      p += 2;
      n += 1;
    } else if ((c >> 4) == 14) {
      p += 3;
      n += 1;
    } else {
      p += 4;
      n += 2;
    }
  }
  return (int)(p - s);
}

/* 代理挂窗口：g_object_set_data（GTK 的"关联对象"等价物），窗口销毁时清。 */
static MoonuiCanvasImeProxy *moonui_canvas_ime_proxy_of(moonui_ptr window) {
  GtkWidget *win = (GtkWidget *)(uintptr_t)window;
  if (win == NULL || !GTK_IS_WIDGET(win)) {
    return NULL;
  }
  return (MoonuiCanvasImeProxy *)g_object_get_data(G_OBJECT(win),
                                                   moonui_canvas_ime_key);
}

static void moonui_canvas_ime_proxy_free(MoonuiCanvasImeProxy *p) {
  if (p == NULL) {
    return;
  }
  if (p->ctx != NULL) {
    g_object_unref(p->ctx);
  }
  if (p->text != NULL) {
    free(p->text);
  }
  if (p->marked != NULL) {
    free(p->marked);
  }
  free(p);
}

/* 组合开始：preedit-changed 第一次带非空串（有的输入法不发 preedit-start）。
 * 组合结束：preedit 变空串（preedit-end 前常有一拍空）。 */
/* 前向声明：信号 handler（下面）用到的镜像写口定义在其后（set_marked /
 * compose_proxy / commit_proxy），C 要先用后定。 */
static void moonui_canvas_ime_set_marked(MoonuiCanvasImeProxy *p, const char *s,
                                         int len);
static int moonui_canvas_ime_compose_proxy(MoonuiCanvasImeProxy *p,
                                           const char *utf8, int len);
static int moonui_canvas_ime_commit_proxy(MoonuiCanvasImeProxy *p,
                                          const char *utf8, int len);

static void moonui_canvas_ime_on_preedit(GtkIMContext *ctx, gpointer data) {
  GtkWidget *win = (GtkWidget *)data;
  MoonuiCanvasImeProxy *p;
  char *preedit = NULL;
  if (win == NULL) return;
  p = moonui_canvas_ime_proxy_of((moonui_ptr)(uintptr_t)win);
  if (p == NULL) return;
  gtk_im_context_get_preedit_string(ctx, &preedit, NULL, NULL);
  if (preedit == NULL) preedit = g_strdup("");
  if (preedit[0] == '\0') {
    /* 组合就地结束（取消，或上屏前的一拍空）：把既有组合区从文本里撤掉。
     * 若是上屏，commit 紧随其后插在同一插入点（此时 marked 已空，commit 的
     * commit_proxy 走"无组合插 caret"分支，结果与直接替换组合区一致）；若是
     * 取消（无 commit），组合区就此消失。不清这一刀的话，IM 在 commit 前发
     * 空 preedit（ibus 常见）会让 commit 变成**插入**而非替换组合区。 */
    moonui_canvas_ime_commit_proxy(p, "", 0);
  } else {
    moonui_canvas_ime_compose_proxy(p, preedit, (int)strlen(preedit));
  }
  g_free(preedit);
}

/* 上屏：组合串（或直接输入的字）交给镜像，与注入 commit_in_window 同一条写口。
 * 组合中替换组合区；无组合（如纯 ASCII 直上屏）插在 caret。 */
static void moonui_canvas_ime_on_commit(GtkIMContext *ctx, const char *str,
                                        gpointer data) {
  GtkWidget *win = (GtkWidget *)data;
  MoonuiCanvasImeProxy *p;
  (void)ctx;
  if (win == NULL || str == NULL) return;
  p = moonui_canvas_ime_proxy_of((moonui_ptr)(uintptr_t)win);
  if (p == NULL) return;
  moonui_canvas_ime_commit_proxy(p, str, (int)strlen(str));
}

/* 真输入法键过滤（T392 ①的另半）：窗口键在 ime_active 时喂给 GtkIMContext。
 * 返回 1 = 输入法吞了这颗键（调用方不再放行 GTK 默认）。 */
static int moonui_canvas_ime_filter_key(GtkEventController *controller,
                                        GtkWidget *win) {
  MoonuiCanvasImeProxy *p;
  GdkEvent *ev;
  if (win == NULL) return 0;
  p = moonui_canvas_ime_proxy_of((moonui_ptr)(uintptr_t)win);
  if (p == NULL || !p->ime_active || p->ctx == NULL) return 0;
  ev = gtk_event_controller_get_current_event(controller);
  if (ev == NULL) return 0;
  return gtk_im_context_filter_keypress(p->ctx, ev) ? 1 : 0;
}

/* 候选窗定位：begin/move 给的客户区物理矩形 → 客户端 widget 的逻辑坐标
 * （除以 scale），喂给 IM context 让候选窗跟着光标出现。 */
static void moonui_canvas_ime_place(MoonuiCanvasImeProxy *p, GtkWidget *win) {
  int scale;
  GdkRectangle r;
  if (p == NULL || p->ctx == NULL) return;
  if (p->rect_w <= 0 && p->rect_h <= 0) return; /* 还没摆过框 */
  scale = gtk_widget_get_scale_factor(win);
  if (scale <= 0) scale = 1;
  r.x = p->rect_x / scale;
  r.y = p->rect_y / scale;
  r.width = p->rect_w / scale;
  r.height = p->rect_h / scale;
  gtk_im_context_set_cursor_location(p->ctx, &r);
}

/* 惰性建代理（begin 调）。窗口无效返回 NULL。 */
static MoonuiCanvasImeProxy *moonui_canvas_ime_proxy_ensure(moonui_ptr window) {
  GtkWidget *win = (GtkWidget *)(uintptr_t)window;
  MoonuiCanvasImeProxy *p;
  if (win == NULL || !GTK_IS_WIDGET(win)) {
    return NULL;
  }  p = moonui_canvas_ime_proxy_of(window);
  if (p != NULL) {
    return p;
  }
  p = (MoonuiCanvasImeProxy *)calloc(1, sizeof(MoonuiCanvasImeProxy));
  if (p == NULL) {
    return NULL;
  }
  p->text = strdup("");
  p->marked = strdup("");
  /* 真输入法：GtkIMMulticontext 走系统 IM 模块（fcitx/ibus，GTK_IM_MODULE），
   * 与 GtkText/GtkEntry 用的同一只类型。客户端 widget 用 overlay（客户区），
   * 候选窗坐标才对齐 begin/move 的客户区口径。 */
  p->ctx = gtk_im_multicontext_new();
  if (p->ctx != NULL) {
    GtkWidget *overlay = moonui_gtk_window_overlay(win, 0);
    gtk_im_context_set_client_widget(
        p->ctx, overlay != NULL ? overlay : win);
    g_signal_connect(p->ctx, "preedit-changed",
                     G_CALLBACK(moonui_canvas_ime_on_preedit), win);
    g_signal_connect(p->ctx, "commit",
                     G_CALLBACK(moonui_canvas_ime_on_commit), win);
  }
  g_object_set_data(G_OBJECT(win), moonui_canvas_ime_key, p);
  /* 窗口销毁连带清代理：g_object_set_data 不取所有权，不接这个会悬空。 */
  g_signal_connect_swapped(win, "destroy", G_CALLBACK(moonui_canvas_ime_proxy_free),
                           p);
  return p;
}

/* 全文（UTF-8 字节串）写入代理。s==NULL 或 len<=0 清成空串。 */
static void moonui_canvas_ime_set_text(MoonuiCanvasImeProxy *p, const char *s,
                                       int len) {
  if (p->text != NULL) {
    free(p->text);
  }
  if (s == NULL || len <= 0) {
    p->text = strdup("");
    return;
  }
  p->text = (char *)malloc((size_t)len + 1);
  if (p->text == NULL) {
    p->text = strdup("");
    return;
  }
  memcpy(p->text, s, (size_t)len);
  p->text[len] = '\0';
}

/* 组合串写入代理（s==NULL 或 len<=0 清成无组合）。 */
static void moonui_canvas_ime_set_marked(MoonuiCanvasImeProxy *p, const char *s,
                                         int len) {
  if (p->marked != NULL) {
    free(p->marked);
  }
  if (s == NULL || len <= 0) {
    p->marked = strdup("");
    return;
  }
  p->marked = (char *)malloc((size_t)len + 1);
  if (p->marked == NULL) {
    p->marked = strdup("");
    return;
  }
  memcpy(p->marked, s, (size_t)len);
  p->marked[len] = '\0';
}

/* 把 [lo, hi)（UTF-16 下标）这一段替换成 repl（UTF-8 字节串），返回新的插入点
 *（UTF-16 下标，= lo + utf16_len(repl)）。代理的 caret/sel 由调用方再摆。 */
static void moonui_canvas_ime_replace(MoonuiCanvasImeProxy *p, int lo, int hi,
                                      const char *repl, int repl_len) {
  int text_len = (int)strlen(p->text);
  int bl = moonui_utf16_to_byte(p->text, lo);
  int bh = moonui_utf16_to_byte(p->text, hi);
  int head_len = bl;
  int tail_len = text_len - bh;
  char *out;
  if (bh < bl) {
    bh = bl;
  }
  out = (char *)malloc((size_t)head_len + (size_t)repl_len + (size_t)tail_len + 1);
  if (out == NULL) {
    return;
  }
  memcpy(out, p->text, (size_t)head_len);
  if (repl != NULL && repl_len > 0) {
    memcpy(out + head_len, repl, (size_t)repl_len);
  }
  memcpy(out + head_len + repl_len, p->text + bh, (size_t)tail_len);
  out[head_len + repl_len + tail_len] = '\0';
  if (p->text != NULL) {
    free(p->text);
  }
  p->text = out;
}

int moonui_canvas_ime_begin(moonui_ptr window, int x, int y, int w, int h,
                            int font_px) {
  MoonuiCanvasImeProxy *p;
  p = moonui_canvas_ime_proxy_ensure(window);
  if (p == NULL) {
    return -1;
  }
  p->font_px = font_px;
  p->rect_x = x;
  p->rect_y = y;
  p->rect_w = w;
  p->rect_h = h;
  /* 真输入法接管：activate + focus_in（让 IM 模块知道有客户端在组合），
   * 摆候选窗位置。幂等：重复 begin 只重摆并确保 active。 */
  p->ime_active = 1;
  if (p->ctx != NULL) {
    GtkWidget *overlay =
        moonui_gtk_window_overlay((GtkWidget *)(uintptr_t)window, 0);
    gtk_im_context_set_client_widget(
        p->ctx, overlay != NULL ? overlay : (GtkWidget *)(uintptr_t)window);
    gtk_im_context_focus_in(p->ctx);
    moonui_canvas_ime_place(p, (GtkWidget *)(uintptr_t)window);
  }
  return 0;
}

int moonui_canvas_ime_move(moonui_ptr window, int x, int y, int w, int h) {
  MoonuiCanvasImeProxy *p = moonui_canvas_ime_proxy_of(window);
  if (p == NULL) {
    return -3;
  }
  p->rect_x = x;
  p->rect_y = y;
  p->rect_w = w;
  p->rect_h = h;
  moonui_canvas_ime_place(p, (GtkWidget *)(uintptr_t)window);
  return 0;
}

void moonui_canvas_ime_end(moonui_ptr window) {
  MoonuiCanvasImeProxy *p = moonui_canvas_ime_proxy_of(window);
  if (p == NULL) {
    return;
  }
  /* 真输入法撤手：组合就地取消 + focus_out（镜像清组合串；文本留着等下一次
   * begin 的 set_state 重写）。 */
  p->ime_active = 0;
  if (p->ctx != NULL) {
    gtk_im_context_focus_out(p->ctx);
  }
  moonui_canvas_ime_set_marked(p, NULL, 0);
}

int moonui_canvas_ime_set_state(moonui_ptr window, const char *utf8, int len,
                                int caret) {
  MoonuiCanvasImeProxy *p = moonui_canvas_ime_proxy_of(window);
  int limit;
  if (p == NULL) {
    return -3;
  }
  moonui_canvas_ime_set_text(p, utf8, len);
  moonui_canvas_ime_set_marked(p, NULL, 0);
  limit = moonui_utf16_len(p->text);
  if (caret < 0) {
    caret = 0;
  }
  if (caret > limit) {
    caret = limit;
  }
  p->caret = caret;
  p->sel = caret;
  return 0;
}

moonbit_bytes_t moonui_canvas_ime_text(moonui_ptr window) {
  MoonuiCanvasImeProxy *p = moonui_canvas_ime_proxy_of(window);
  if (p == NULL || p->text == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  return moonui_bytes_of(p->text);
}

int moonui_canvas_ime_caret(moonui_ptr window) {
  MoonuiCanvasImeProxy *p = moonui_canvas_ime_proxy_of(window);
  if (p == NULL) {
    return 0;
  }
  return p->caret;
}

int moonui_canvas_ime_set_selection(moonui_ptr window, int caret, int sel) {
  MoonuiCanvasImeProxy *p = moonui_canvas_ime_proxy_of(window);
  int limit;
  if (p == NULL) {
    return -3;
  }
  limit = moonui_utf16_len(p->text);
  if (caret < 0) {
    caret = 0;
  }
  if (sel < 0) {
    sel = 0;
  }
  if (caret > limit) {
    caret = limit;
  }
  if (sel > limit) {
    sel = limit;
  }
  p->caret = caret;
  p->sel = sel;
  return 0;
}

moonbit_bytes_t moonui_canvas_ime_marked(moonui_ptr window) {
  MoonuiCanvasImeProxy *p = moonui_canvas_ime_proxy_of(window);
  if (p == NULL || p->marked == NULL || p->marked[0] == '\0') {
    return moonbit_make_bytes(0, 0);
  }
  return moonui_bytes_of(p->marked);
}

/* 组合串写镜像（proxy 层，信号 handler 与注入共用）：替换既有组合区，无则插
 * caret。返回 0。 */
static int moonui_canvas_ime_compose_proxy(MoonuiCanvasImeProxy *p,
                                           const char *utf8, int len) {
  int caret;
  int marked_units;
  int lo;
  caret = p->caret;
  marked_units = moonui_utf16_len(p->marked);
  if (marked_units > 0) {
    /* 组合中：新组合串**替换**既有组合区（mac 的 setMarkedText 替换当前选区，
     * 组合中选区 = 组合区）。 */
    lo = caret - marked_units;
    if (lo < 0) {
      lo = 0;
    }
  } else {
    /* 无组合：插在插入点（选区折叠到 caret）。 */
    lo = caret;
  }
  moonui_canvas_ime_replace(p, lo, caret, utf8, len);
  moonui_canvas_ime_set_marked(p, utf8, len);
  p->caret = lo + moonui_utf16_len(p->marked);
  p->sel = p->caret;
  return 0;
}

int moonui_canvas_ime_compose_in_window(moonui_ptr window, const char *utf8,
                                        int len) {
  MoonuiCanvasImeProxy *p;
  if (window == 0 || !GTK_IS_WIDGET((GtkWidget *)(uintptr_t)window)) {
    return -1;
  }
  p = moonui_canvas_ime_proxy_of(window);
  if (p == NULL) {
    return -3;
  }
  return moonui_canvas_ime_compose_proxy(p, utf8, len);
}

/* 上屏写镜像（proxy 层，信号 handler 与注入共用）：替换组合区（无则插 caret/
 * 替换选区），清 marked。返回 0。 */
static int moonui_canvas_ime_commit_proxy(MoonuiCanvasImeProxy *p,
                                          const char *utf8, int len) {
  int marked_units;
  int lo;
  int hi;
  marked_units = moonui_utf16_len(p->marked);
  if (marked_units > 0) {
    /* 组合中：替换组合区 [caret - marked_units, caret)。 */
    hi = p->caret;
    lo = hi - marked_units;
    if (lo < 0) {
      lo = 0;
    }
    moonui_canvas_ime_replace(p, lo, hi, utf8, len);
    p->caret = lo + moonui_utf16_len(utf8);
  } else {
    /* 无组合：替换当前选区 [min(sel,caret), max(sel,caret))（折叠即插点）。 */
    lo = p->caret < p->sel ? p->caret : p->sel;
    hi = p->caret > p->sel ? p->caret : p->sel;
    moonui_canvas_ime_replace(p, lo, hi, utf8, len);
    p->caret = lo + moonui_utf16_len(utf8);
  }
  p->sel = p->caret;
  moonui_canvas_ime_set_marked(p, NULL, 0);
  return 0;
}

int moonui_canvas_ime_commit_in_window(moonui_ptr window, const char *utf8,
                                       int len) {
  MoonuiCanvasImeProxy *p;
  if (window == 0 || !GTK_IS_WIDGET((GtkWidget *)(uintptr_t)window)) {
    return -1;
  }
  p = moonui_canvas_ime_proxy_of(window);
  if (p == NULL) {
    return -3;
  }
  return moonui_canvas_ime_commit_proxy(p, utf8, len);
}
