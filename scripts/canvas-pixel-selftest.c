/*
 * MoonUI · Linux/GTK4 画布（P4）——**真跑**的像素判据。
 *
 * 这个文件直接对着 backends/native-linux/adapter_native_gtk.c 里那份**真实现**
 * 链接（不是复制一份代码），所以判据绿 = 发布出去的那份 C 行为正确。
 *
 * 为什么能在 macOS 上跑：画布这一层只用 cairo（软件光栅，pixman）+ pango +
 * gdk-pixbuf，不碰显示服务器；脚本从 brew bottle 拼出的私有 dylib 目录就能跑。
 * 见 scripts/macos-cairo-runtime.js 与 scripts/canvas-pixel-check.sh 的头注。
 *
 * 边界（写清楚，别把这里的绿当"Linux 上一定绿"）：
 *   - 字体：本机 fontconfig 与 Linux 的字体栈不同，所以文本只验"量得出、画得上"，
 *     **不验**具体像素宽度/字形位置；量不出字体时打 SKIP（不是 PASS）。
 *   - 上屏（attach_window / present / present_view）需要真窗口**系统**，这里只验
 *     "挂上了、present 不报错"以及失败路径；真上屏在 Linux 真机 + xvfb。
 *   - P6-1 起还验控件层**结构**（造 / 挂 / 摆 / 层叠 / 摘挂 / 与画布共存）：无显示器
 *     下 gtk_init_check 也成立，所以这一层是真 GTK4 真跑；但"上屏之后的实际分配
 *     尺寸"要排版，留给 P8。
 *   - P6-2 的剪贴板判据**会临时占用系统剪贴板**（每条先备份、出口恢复，实测跑完
 *     不留痕）；原本是图片之类的非文本内容会被清掉，因为 ABI 只有文本这一形。
 *     这里验的是"自己写、自己读回"，**不验跨进程交接**（那是真机上的事）。
 *   - P6-3 的消息框判据是**真跑**（无显示器下也能 present，靠 auto_dismiss 替按
 *     真按钮），代价是**桌面上会闪一下**原生对话框。文件面板那组只在
 *     MOONUI_FILE_PANEL=1 时跑——GtkFileChooserNative 缺 GSettings schema 时是
 *     `g_error()` 直接 abort，那不能让判据来承担。
 *   - P6-4b 的主题判据读真 GtkSettings / 真 GtkCssProvider / GTK 的样式级联，
 *     但**背景色与圆角上屏后的像素**、Label/Button 的前景色与字号要 P6-5 造出
 *     控件叶子之后才验得了（现在只造得出 Panel/Custom 两种控件）。
 *   - P6-4c 的无障碍判据读真 GtkAccessible 与 GTK 自己的 test AT context
 *     （gtk_test_accessible_check_*），验的是「GTK 收下了什么」，**不是**
 *     AT-SPI 上读屏器最终念什么、也不是 4.6 真机上没有新属性时的回落。
 *   - P6-5b 的焦点判据读的是**未上屏窗口**的 gtk_window_get_focus：能验焦点
 *     按声明链移动、沿父链反查到 Entry，验不了 Tab 键的真派发与 GTK 默认遍历
 *     有没有被 key-pressed 的 TRUE 吞掉（那要 P8 的 xvfb 真窗）。自绘面点击
 *     是 g_signal_emit_by_name 驱动的 GtkGestureClick，不是真人上屏点击。
 *   - 抗锯齿边缘（圆角/弧/斜线）：只断言"该有的地方有色、该空的地方透明"，
 *     不断言边缘像素的具体灰度值——那是渲染器的自由。
 *   - P6-9 的图像源判据是**真解码**（GdkTexture 的两个 4.6 入口），验到纹理的
 *     像素尺寸与 return code 三态；上屏之后 GtkPicture 的等比缩放 / 留白观感
 *     与 mac 的 NSImageView 怎么对照，仍要人眼核，不在本闸。
 *
 * 用法：bash scripts/canvas-pixel-check.sh
 */
#include "adapter.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <unistd.h>

/* P6-4b 起判据要直接读真 GTK 对象（GtkSettings / GtkCssProvider / CSS class），
 * 不再只经 ABI 观察。编译口径由 canvas-pixel-check.sh 给：私有 sysroot 的
 * gtk-4.0 头 + 4.6 最低版本闸，和生成物那份是同一套。 */
#include <gtk/gtk.h>

/* P6-5b：prelude 里两条刻意非 static 的 helper（不是 adapter.h 的 ABI）。
 * 真跑判据与生成物是两个翻译单元，靠它们驱动 Tab 推进与自绘面手势。 */
int moonui_gtk_focus_tab_step(GtkWidget *win, int backward);
/* T235 P6-10：文件拖入的 "drop" 分发（生成物 prelude 里刻意非 static 的
 * 那一只，理由见 gen-native-linux-gtk.js）。这里用真 GdkFileList 驱动它。 */
gboolean moonui_gtk_on_file_drop(GtkDropTarget *target, const GValue *value,
                                 double x, double y, gpointer data);
void *moonui_gtk_probe_gesture_of(GtkWidget *w);

static int g_pass = 0;
static int g_fail = 0;
static int g_skip = 0;
/* 「因为拿不到显示而跳过」单独计数（T235 P7）：Linux 上没有 DISPLAY 时
 * gtk_init 会失败，三十来组判据全部走 SKIP，而 fail=0 → 进程照样返 0。那正是
 * 本仓最难查的一种假绿（xvfb 没装/没起，闸却报 OK）。所以这一类跳过在 main
 * 末尾一律升级成 FAIL。 */
static int g_nodisplay = 0;
/* 「这一段的环境前提不成立」单独计数（P6-6 最大化）：X11 的 maximize 请求要由
 * 窗口管理器兑现，裸 xvfb 没有 WM。本机裸跑时如实 NOTE、不硬红；CI 环境里
 * 必须有人（openbox）兑现，否则 main 收尾把它升级成 FAIL，不许假绿。 */
static int g_nowm = 0;
/* 「没有会话总线」单独计数（T306 MPRIS）：真 D-Bus 判据要一只 session bus。
 * 本机裸跑没有 dbus-daemon 时如实 SKIP；CI 里 canvas 步骤会自起一只私有
 * dbus-daemon，所以 CI 下这一档跳过会被 main 收尾升级成 FAIL（不许假绿）。 */
static int g_nodbus = 0;

static void ok(const char *name) {
  g_pass++;
  printf("PASS  %s\n", name);
}

static void bad(const char *name, const char *detail) {
  g_fail++;
  printf("FAIL  %s  (%s)\n", name, detail);
}

/* 一条判据的收尾：中途出过 FAIL 就不再记 PASS（否则日志里同一行既 FAIL 又
 * PASS，"pass 数"还会把红的算成绿的——这正是本仓反复栽过的"判据不可观测"）。 */
static void finish(const char *name, int fail_before) {
  if (g_fail == fail_before) {
    ok(name);
  }
}

static void skip(const char *name, const char *why) {
  g_skip++;
  if (why != NULL && strstr(why, "gtk_init 失败") != NULL) {
    g_nodisplay++;
  }
  printf("SKIP  %s  (%s)\n", name, why);
}

/* 造一只 w×h 已开帧的画布。 */
static moonui_ptr canvas_new(int w, int h) {
  moonui_ptr c = moonui_canvas_create();
  if (c == 0) {
    return 0;
  }
  if (moonui_canvas_begin_frame(c, w, h) != 0) {
    moonui_canvas_destroy(c);
    return 0;
  }
  return c;
}

#define RGB(r, g, b) (((int64_t)(r) << 16) | ((int64_t)(g) << 8) | (int64_t)(b))

static int chan(int64_t rgb, int shift) { return (int)((rgb >> shift) & 0xFF); }

/* 颜色近似比较：抗锯齿/预乘取整都会抖动，容差给 3。 */
static int near(int64_t got, int64_t want) {
  if (got < 0) {
    return 0;
  }
  return chan(got, 16) - chan(want, 16) <= 3 && chan(want, 16) - chan(got, 16) <= 3 &&
         chan(got, 8) - chan(want, 8) <= 3 && chan(want, 8) - chan(got, 8) <= 3 &&
         chan(got, 0) - chan(want, 0) <= 3 && chan(want, 0) - chan(got, 0) <= 3;
}

/* 断言某点"是某色"（容差内）。 */
static void expect_rgb(const char *name, const char *what, moonui_ptr c, int x,
                       int y, int64_t want) {
  char detail[160];
  int64_t got = moonui_canvas_read_pixel(c, x, y);
  if (near(got, want)) {
    return;
  }
  snprintf(detail, sizeof(detail), "%s (%d,%d) 期望 %06llx 实际 %s%06llx", what, x,
           y, (unsigned long long)want,
           got < 0 ? "<透明/越界> " : "", (unsigned long long)(got < 0 ? 0 : got));
  bad(name, detail);
}

/* 断言某点"没有像素"（全透明）。 */
static void expect_empty(const char *name, const char *what, moonui_ptr c, int x,
                         int y) {
  char detail[160];
  int64_t got = moonui_canvas_read_pixel(c, x, y);
  if (got < 0) {
    return;
  }
  snprintf(detail, sizeof(detail), "%s (%d,%d) 期望透明，实际 %06llx", what, x, y,
           (unsigned long long)got);
  bad(name, detail);
}

/* 断言返回值。 */
static void expect_rc(const char *name, const char *what, int got, int want) {
  char detail[160];
  if (got == want) {
    return;
  }
  snprintf(detail, sizeof(detail), "%s 期望返回 %d，实际 %d", what, want, got);
  bad(name, detail);
}

/* 断言一个整数读数（P6-14 的相位 / 次数用它，省得每组手写 snprintf）。 */
static void expect_ll(const char *name, const char *what, long long got,
                      long long want) {
  char detail[160];
  if (got == want) {
    return;
  }
  snprintf(detail, sizeof(detail), "%s 期望 %lld，实际 %lld", what, want, got);
  bad(name, detail);
}

/* ---- 1. 填充与读回 ---- */
static void t_fill_rect_opaque(void) {
  const char *nm = "fill_rect 不透明填充铺满矩形";
  int before = g_fail;
  moonui_ptr c = canvas_new(10, 10);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  expect_rc(nm, "fill_rect", moonui_canvas_fill_rect(c, 0, 0, 10, 10, 0, RGB(255, 0, 0), 255), 0);
  expect_rgb(nm, "左上", c, 0, 0, RGB(255, 0, 0));
  expect_rgb(nm, "中心", c, 5, 5, RGB(255, 0, 0));
  expect_rgb(nm, "右下", c, 9, 9, RGB(255, 0, 0));
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_fill_rect_rounded(void) {
  const char *nm = "fill_rect 圆角把四角裁掉、中心保留";
  int before = g_fail;
  /* 20×20、半径 10000‰ = 10px = 半宽 → 正圆。 */
  moonui_ptr c = canvas_new(20, 20);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  moonui_canvas_fill_rect(c, 0, 0, 20, 20, 10000, RGB(0, 128, 0), 255);
  expect_rgb(nm, "中心", c, 10, 10, RGB(0, 128, 0));
  expect_empty(nm, "左上角外侧", c, 0, 0);
  expect_empty(nm, "右下角外侧", c, 19, 19);
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_fill_rect_alpha(void) {
  const char *nm = "fill_rect 半透明叠加按预乘混色";
  int before = g_fail;
  moonui_ptr c = canvas_new(4, 4);
  int64_t px;
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  moonui_canvas_fill_rect(c, 0, 0, 4, 4, 0, RGB(255, 255, 255), 255);
  moonui_canvas_fill_rect(c, 0, 0, 4, 4, 0, RGB(255, 0, 0), 128);
  /* 白底 + 50% 红：R 仍是 255，G/B 落在中间带（取整会有 ±2 抖动）。 */
  px = moonui_canvas_read_pixel(c, 2, 2);
  if (px < 0) {
    bad(nm, "叠完变透明了");
  } else if (chan(px, 16) < 250) {
    bad(nm, "R 通道被压低了（半透明混色不对）");
  } else if (chan(px, 8) < 100 || chan(px, 8) > 160) {
    bad(nm, "G 通道不在 100..160（预乘展开算错）");
  } else {
    moonui_canvas_destroy(c);
    finish(nm, before);
    return;
  }
  moonui_canvas_destroy(c);
}

static void t_read_pixel_bounds(void) {
  const char *nm = "read_pixel 越界与全透明都返回 -1";
  int before = g_fail;
  moonui_ptr c = canvas_new(4, 4);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  if (moonui_canvas_read_pixel(c, -1, 0) != -1 || moonui_canvas_read_pixel(c, 4, 0) != -1 ||
      moonui_canvas_read_pixel(c, 0, 4) != -1) {
    bad(nm, "越界没有返回 -1");
  } else if (moonui_canvas_read_pixel(c, 1, 1) != -1) {
    bad(nm, "空画布中心不是 -1（开帧没清成透明）");
  } else {
    moonui_canvas_destroy(c);
    finish(nm, before);
    return;
  }
  moonui_canvas_destroy(c);
}

/* ---- 2. 状态栈 ---- */
static void t_clip_rect(void) {
  const char *nm = "clip_rect 之后画到界外的部分被裁掉";
  int before = g_fail;
  moonui_ptr c = canvas_new(10, 10);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  moonui_canvas_clip_rect(c, 0, 0, 5, 5);
  moonui_canvas_fill_rect(c, 0, 0, 10, 10, 0, RGB(0, 0, 255), 255);
  expect_rgb(nm, "裁剪区内", c, 2, 2, RGB(0, 0, 255));
  expect_empty(nm, "裁剪区外", c, 7, 7);
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_translate_save_restore(void) {
  const char *nm = "translate 累积、save/restore 能撤回";
  int before = g_fail;
  moonui_ptr c = canvas_new(10, 10);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  moonui_canvas_save(c);
  moonui_canvas_translate(c, 5, 5);
  moonui_canvas_fill_rect(c, 0, 0, 2, 2, 0, RGB(255, 0, 0), 255);
  expect_rgb(nm, "平移后落点", c, 5, 5, RGB(255, 0, 0));
  expect_empty(nm, "原点上没东西", c, 0, 0);
  moonui_canvas_restore(c);
  moonui_canvas_fill_rect(c, 0, 0, 2, 2, 0, RGB(0, 255, 0), 255);
  expect_rgb(nm, "restore 后落回原点", c, 0, 0, RGB(0, 255, 0));
  moonui_canvas_destroy(c);
  finish(nm, before);
}

/* ---- 3. 线 / 弧 / 多边形 ---- */
static void t_line(void) {
  const char *nm = "line 画在两点之间、外侧不染";
  int before = g_fail;
  moonui_ptr c = canvas_new(10, 10);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  moonui_canvas_line(c, 0, 5, 9, 5, RGB(255, 0, 0), 1000);
  expect_rgb(nm, "线上", c, 5, 5, RGB(255, 0, 0));
  expect_empty(nm, "线外", c, 5, 2);
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_arc_full(void) {
  const char *nm = "stroke_arc 整圈画出圆环（中间是空的）";
  int before = g_fail;
  moonui_ptr c = canvas_new(40, 40);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  /* 圆心 (20,20) 半径 10、线宽 1、扫过 360°。 */
  expect_rc(nm, "stroke_arc", moonui_canvas_stroke_arc(c, 20, 20, 10, 0, 360000, RGB(255, 0, 0), 1000), 0);
  expect_rgb(nm, "顶部环上", c, 20, 10, RGB(255, 0, 0));
  expect_rgb(nm, "底部环上", c, 20, 30, RGB(255, 0, 0));
  expect_rgb(nm, "右侧环上", c, 30, 20, RGB(255, 0, 0));
  expect_empty(nm, "圆心是空的", c, 20, 20);
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_arc_half_direction(void) {
  const char *nm = "stroke_arc 从 0° 顺时针扫 180°：下半圈有、上半圈没有";
  int before = g_fail;
  moonui_ptr c = canvas_new(40, 40);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  /* ABI：0° = 三点钟、顺时针为正，位图 y 向下 → 扫过的正是下半圈。 */
  moonui_canvas_stroke_arc(c, 20, 20, 10, 0, 180000, RGB(0, 0, 255), 1000);
  expect_rgb(nm, "六点钟方向", c, 20, 30, RGB(0, 0, 255));
  expect_empty(nm, "十二点钟方向", c, 20, 10);
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_arc_zero_sweep(void) {
  const char *nm = "stroke_arc 扫过角为 0 是正常状态（不画、返回 0）";
  int before = g_fail;
  moonui_ptr c = canvas_new(20, 20);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  expect_rc(nm, "sweep=0", moonui_canvas_stroke_arc(c, 10, 10, 5, 0, 0, RGB(255, 0, 0), 1000), 0);
  expect_empty(nm, "什么都没画", c, 10, 15);
  expect_rc(nm, "半径非正", moonui_canvas_stroke_arc(c, 10, 10, 0, 0, 90000, RGB(255, 0, 0), 1000), -1);
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_fill_polygon(void) {
  const char *nm = "fill_polygon 填充闭合三角形、少于 3 点报错";
  int before = g_fail;
  int32_t pts[6] = {5, 5, 15, 5, 10, 15};
  moonui_ptr c = canvas_new(20, 20);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  expect_rc(nm, "三角形", moonui_canvas_fill_polygon(c, (moonui_ptr)(uintptr_t)pts, 3, RGB(255, 0, 0), 255), 0);
  expect_rgb(nm, "形内", c, 10, 8, RGB(255, 0, 0));
  expect_empty(nm, "形外", c, 2, 2);
  expect_rc(nm, "只有 2 点", moonui_canvas_fill_polygon(c, (moonui_ptr)(uintptr_t)pts, 2, RGB(255, 0, 0), 255), -1);
  moonui_canvas_destroy(c);
  finish(nm, before);
}

/* ---- 4. 渐变 / 模糊 / 投影 ---- */
static void t_fill_linear(void) {
  const char *nm = "fill_linear 上→下渐变、stops 乱序也按 pos 排";
  int before = g_fail;
  /* 端点故意反着给（先 1000 再 0），验实现自己排序。 */
  int64_t stops[4] = {1000, RGB(0, 0, 255), 0, RGB(255, 0, 0)};
  moonui_ptr c = canvas_new(10, 100);
  int64_t top, bottom;
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  expect_rc(nm, "fill_linear", moonui_canvas_fill_linear(c, 0, 0, 10, 100, (moonui_ptr)(uintptr_t)stops, 2), 0);
  top = moonui_canvas_read_pixel(c, 5, 2);
  bottom = moonui_canvas_read_pixel(c, 5, 97);
  if (top < 0 || bottom < 0) {
    bad(nm, "渐变没铺满");
  } else if (chan(top, 16) < 200 || chan(top, 0) > 60) {
    bad(nm, "顶端不是起点色（红）—— 起点/终点定义反了？");
  } else if (chan(bottom, 0) < 200 || chan(bottom, 16) > 60) {
    bad(nm, "底端不是终点色（蓝）");
  } else {
    moonui_canvas_destroy(c);
    finish(nm, before);
    return;
  }
  moonui_canvas_destroy(c);
}

static void t_blur_region(void) {
  const char *nm = "blur_region 把区域内 1px 红线糊开、区域外不动";
  int before = g_fail;
  moonui_ptr c = canvas_new(40, 40);
  int64_t center, neighbor;
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  /* **白底** + 一条 1px 竖红线。白底不是为了好看：read_pixel 会把颜色按 alpha
   * 反预乘回来，所以"很淡的红"照样读成 0xFF0000 —— 只看 R 通道永远看不出模糊
   * 有没有发生。糊开之后红被摊薄，G 通道从 0 抬起来，那才是可观测的量。 */
  moonui_canvas_fill_rect(c, 0, 0, 40, 40, 0, RGB(255, 255, 255), 255);
  /* 线宽 2px：1px 的线画在整数坐标上只覆盖半个像素，抗锯齿后读回来是 ff7f7f，
   * 那是**正确**行为，不该拿来当"纯红"的基准（第一版判据就栽在这）。 */
  moonui_canvas_line(c, 20, 0, 20, 39, RGB(255, 0, 0), 2000);
  expect_rgb(nm, "模糊前中心是纯红", c, 20, 20, RGB(255, 0, 0));
  expect_rgb(nm, "模糊前邻点是纯白", c, 22, 20, RGB(255, 255, 255));
  expect_rc(nm, "blur_region", moonui_canvas_blur_region(c, 10, 0, 20, 40, 3000), 0);
  center = moonui_canvas_read_pixel(c, 20, 20);
  neighbor = moonui_canvas_read_pixel(c, 22, 20);
  if (center < 0 || neighbor < 0) {
    bad(nm, "模糊之后读了透明（白底不该透明）");
  } else if (chan(center, 8) < 20) {
    bad(nm, "中心仍是纯红：模糊没把强度摊开");
  } else if (chan(neighbor, 8) > 250) {
    bad(nm, "邻点仍是纯白：模糊没把颜色铺出去");
  }
  /* 区域外（x=37 离模糊域 7px 以上）仍应是纯白。 */
  expect_rgb(nm, "区域外未被波及", c, 37, 20, RGB(255, 255, 255));
  expect_rc(nm, "半径 0 是恒等", moonui_canvas_blur_region(c, 10, 0, 20, 40, 0), 0);
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_shadow(void) {
  const char *nm = "shadow 是状态：设了有影、blur=0 清零后无影";
  int before = g_fail;
  moonui_ptr c = canvas_new(40, 40);
  moonui_ptr d;
  int64_t px;
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  moonui_canvas_fill_rect(c, 0, 0, 40, 40, 0, RGB(255, 255, 255), 255);
  expect_rc(nm, "shadow", moonui_canvas_shadow(c, 4, 4, 4000, RGB(0, 0, 0)), 0);
  moonui_canvas_fill_rect(c, 10, 10, 10, 10, 0, RGB(255, 255, 255), 255);
  /* 阴影往右下偏 4px，所以右边外侧 (24,24) 应该被压暗一点。 */
  px = moonui_canvas_read_pixel(c, 24, 24);
  if (px < 0) {
    bad(nm, "阴影位置读了透明（白底不该透明）");
  } else if (chan(px, 16) > 250 && chan(px, 8) > 250) {
    bad(nm, "偏移方向上没有阴影");
  }
  moonui_canvas_destroy(c);

  /* 清零口：同一个渲染流程、不设影 → 同一位置必须纯白。 */
  d = canvas_new(40, 40);
  if (d == 0) {
    bad(nm, "第二只画布造不出来");
    return;
  }
  moonui_canvas_fill_rect(d, 0, 0, 40, 40, 0, RGB(255, 255, 255), 255);
  moonui_canvas_shadow(d, 4, 4, 4000, RGB(0, 0, 0));
  expect_rc(nm, "shadow 清零", moonui_canvas_shadow(d, 0, 0, 0, RGB(0, 0, 0)), 0);
  moonui_canvas_fill_rect(d, 10, 10, 10, 10, 0, RGB(255, 255, 255), 255);
  expect_rgb(nm, "清零后该处纯白", d, 24, 24, RGB(255, 255, 255));
  moonui_canvas_destroy(d);
  finish(nm, before);
}

/* ---- 5. 文本 ---- */
static void t_measure_text(void) {
  const char *nm = "measure_text 量得出宽高、空串报错";
  int before = g_fail;
  int64_t packed = moonui_canvas_measure_text("Hello", 5, 13000, 0);
  int64_t w = packed >> 32;
  int64_t h = packed & 0xFFFFFFFF;
  if (packed < 0) {
    bad(nm, "测量返回负数");
  } else if (w <= 0 || h <= 0) {
    bad(nm, "宽或高是 0（字体没装上？）");
  } else if (h < 8 || h > 40) {
    bad(nm, "行高不在 8..40（13px 字号的行高应该在这个带里）");
  } else if (moonui_canvas_measure_text("", 0, 13000, 0) != -1) {
    bad(nm, "空串没有返回 -1");
  } else {
    finish(nm, before);
    return;
  }
}

static void t_draw_text(void) {
  const char *nm = "draw_text 真的把像素染上";
  int before = g_fail;
  moonui_ptr c;
  int x, y;
  int inked = 0;
  /* 先确认字体栈可用：测不出宽度就说明这台机器没字体，判据不可观测 → SKIP。 */
  if (moonui_canvas_measure_text("W", 1, 16000, 0) <= 0) {
    skip(nm, "这台机器量不出字宽（无字体栈），文本像素判据不可观测");
    return;
  }
  c = canvas_new(80, 30);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  expect_rc(nm, "draw_text", moonui_canvas_draw_text(c, "Wg", 2, 2, 2, 16000, 0, RGB(0, 0, 0)), 0);
  for (y = 0; y < 30; y++) {
    for (x = 0; x < 80; x++) {
      if (moonui_canvas_read_pixel(c, x, y) >= 0) {
        inked++;
      }
    }
  }
  if (inked < 20) {
    bad(nm, "画了字但几乎没有染上的像素");
  } else {
    finish(nm, before);
  }
  moonui_canvas_destroy(c);
}

/* ---- 6. 位图 ---- */
/* 2×2 四色 PNG（76 字节，`T274`）：
 *
 *        (0,0) 红   (1,0) 绿
 *        (0,1) 蓝   (1,1) 白
 *
 * 这里原先放的是 PPM（P6，手写 12 字节像素）。当时的理由是"pnm 解码器不依赖
 * 外部库，判据不必背一份 PNG 字节流"——**那条理由在 mac 上是错的**：pnm 是
 * gdk-pixbuf 的**独立模块**（`libpixbufloader-pnm.so`，要靠 `loaders.cache`
 * 才认得出），而本机私有运行时（`scripts/macos-cairo-runtime.js` 拼的那份）
 * 只带 dylib、不带模块目录与缓存，于是 `gdk_pixbuf_new_from_stream` 恒解不出
 * 来，这条判据本机从落地起一直是 SKIP（跳过语写的是"真机/CI 上验"）。
 *
 * PNG 反过来是**编进 libgdk_pixbuf 本体**的（2.42 起 png/jpeg 不再走模块），
 * 所以它才是"两边都一定认得"的那一种；顺带也更贴近产品：用户拖进来的图就是
 * PNG/JPEG，没有 PPM。
 *
 * 四色而不是纯红：纯红图**分不出缩放对不对**——不管实现把 2×2 缩放成 4×4、
 * 还是原样只贴 2×2、还是上下颠倒，贴图区里反正都是红的。四色之后"哪个角是
 * 什么颜色"成了可观测量，缩放的朝向与覆盖范围才真被钉住。 */
static const char kPng[] =
  "\x89\x50\x4e\x47\x0d\x0a\x1a\x0a\x00\x00\x00\x0d"
  "\x49\x48\x44\x52\x00\x00\x00\x02\x00\x00\x00\x02"
  "\x08\x06\x00\x00\x00\x72\xb6\x0d\x24\x00\x00\x00"
  "\x13\x49\x44\x41\x54\x78\x9c\x63\xf8\xcf\xc0\xf0"
  "\x1f\x0c\x19\x18\xfe\x83\x01\x00\x49\xc8\x09\xf7"
  "\x14\x63\x32\x9d\x00\x00\x00\x00\x49\x45\x4e\x44"
  "\xae\x42\x60\x82";

static void t_draw_image(void) {
  const char *nm = "draw_image 解码并缩放贴到指定矩形";
  int before = g_fail;
  moonui_ptr c = canvas_new(8, 8);
  int rc;
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  rc = moonui_canvas_draw_image(c, kPng, (int)sizeof(kPng) - 1, 0, 0, 4, 4);
  if (rc != 0) {
    skip(nm, "本机 gdk-pixbuf 解不出 PNG（2.42 起应编在库内，缺了就是这套运行时有问题）");
    moonui_canvas_destroy(c);
    return;
  }
  /* 2×2 → 4×4 正好 2 倍：每个源像素铺成 2×2 一块。取每块的**外侧角**（0 / 3），
   * 离插值边界最远——2 倍双线性在这几个点上就是源值本身。 */
  expect_rgb(nm, "左上角", c, 0, 0, RGB(255, 0, 0));
  expect_rgb(nm, "右上角", c, 3, 0, RGB(0, 255, 0));
  expect_rgb(nm, "左下角", c, 0, 3, RGB(0, 0, 255));
  expect_rgb(nm, "右下角", c, 3, 3, RGB(255, 255, 255));
  expect_empty(nm, "矩形外", c, 6, 6);
  moonui_canvas_destroy(c);
  finish(nm, before);
}

/* ---- T430：正立贴图 + 导出 PNG ----
 *
 * 这两条是 example（`examples/snow-shot-native`）烧标注要用的地基，也是
 * "方向约定"在三端里唯一能在本机真跑的一份证据：cairo 的坐标本来就是左上
 * 原点（canvas_gtk.inc 头注那条），本组用一张已知 2×2 PNG 把
 * "画布第 r 行 = 图第 r 行"这条契约逐行钉住。
 *
 * 证不了的：Windows 的 GDI+ 一半与 mac 的 NSImage 一半（各自平台真机/CI）。
 */
static void t_draw_image_upright(void) {
  const char *nm = "T430 draw_image_upright：图顶行落画布第 0 行（不缩放，逐格核）";
  int before = g_fail;
  moonui_ptr c = canvas_new(2, 2);
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  /* 1:1 贴（2×2 → 2×2）：不经过任何缩放/插值，四格就是源图四格。 */
  if (moonui_canvas_draw_image_upright(c, kPng, (int)sizeof(kPng) - 1, 0, 0, 2,
                                       2) != 0) {
    skip(nm, "本机 gdk-pixbuf 解不出 PNG");
    moonui_canvas_destroy(c);
    return;
  }
  expect_rgb(nm, "第 0 行左（源图顶）", c, 0, 0, RGB(255, 0, 0));
  expect_rgb(nm, "第 0 行右（源图顶）", c, 1, 0, RGB(0, 255, 0));
  expect_rgb(nm, "第 1 行左（源图底）", c, 0, 1, RGB(0, 0, 255));
  expect_rgb(nm, "第 1 行右（源图底）", c, 1, 1, RGB(255, 255, 255));
  if (moonui_canvas_draw_image_upright(c, kPng, (int)sizeof(kPng) - 1, 0, 0, 0,
                                       2) != -1) {
    bad(nm, "0 宽没被拒");
  }
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_export_png(void) {
  const char *nm = "T430 export_png：PNG 签名 + IHDR 尺寸 + 行序往返 + 子矩形裁剪";
  int before = g_fail;
  moonui_ptr src = canvas_new(2, 2);
  moonbit_bytes_t png;
  moonui_ptr back;
  moonui_ptr cropc;
  moonbit_bytes_t cut;
  if (src == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  if (moonui_canvas_draw_image_upright(src, kPng, (int)sizeof(kPng) - 1, 0, 0, 2,
                                       2) != 0) {
    skip(nm, "本机 gdk-pixbuf 解不出 PNG");
    moonui_canvas_destroy(src);
    return;
  }
  png = moonui_canvas_export_png(src, 0, 0, 2, 2);
  if (png == 0 || Moonbit_array_length(png) < 33) {
    bad(nm, "整幅导出没拿到 PNG（空 or 太短）");
    moonui_canvas_destroy(src);
    return;
  }
  if (!(png[0] == 0x89 && png[1] == 'P' && png[2] == 'N' && png[3] == 'G')) {
    bad(nm, "导出物不是 PNG（签名不对）");
  } else if (!(png[16] == 0 && png[17] == 0 && png[18] == 0 && png[19] == 2 &&
               png[20] == 0 && png[21] == 0 && png[22] == 0 && png[23] == 2)) {
    bad(nm, "IHDR 宽高不是 2×2");
  }
  /* 往返：把导出的 PNG 再贴回来（正立），四格必须原样。这条同时钉住
   * "编码行序"与"贴图行序"是同一把尺——两处一起翻就会在这里对上而在
   * 真实截图里上下颠倒，所以下面还有一条裁剪用例从另一头夹住它。 */
  back = canvas_new(2, 2);
  if (back == 0) {
    bad(nm, "回读画布造不出来");
  } else {
    if (moonui_canvas_draw_image_upright(back, png, Moonbit_array_length(png),
                                         0, 0, 2, 2) != 0) {
      bad(nm, "导出的 PNG 贴不回去");
    }
    expect_rgb(nm, "往返后 (0,0)", back, 0, 0, RGB(255, 0, 0));
    expect_rgb(nm, "往返后 (1,0)", back, 1, 0, RGB(0, 255, 0));
    expect_rgb(nm, "往返后 (0,1)", back, 0, 1, RGB(0, 0, 255));
    expect_rgb(nm, "往返后 (1,1)", back, 1, 1, RGB(255, 255, 255));
    moonui_canvas_destroy(back);
  }
  /* 裁剪：只取右列（x=1，宽 1、高 2）→ 1×2，上绿下白。裁剪原点按**左上**
   * 量（行序契约），这里取错就会拿到左列的"红/蓝"。 */
  cut = moonui_canvas_export_png(src, 1, 0, 1, 2);
  if (cut == 0 || Moonbit_array_length(cut) < 33) {
    bad(nm, "裁剪导出没拿到 PNG");
  } else if (!(cut[16] == 0 && cut[17] == 0 && cut[18] == 0 && cut[19] == 1 &&
               cut[20] == 0 && cut[21] == 0 && cut[22] == 0 && cut[23] == 2)) {
    bad(nm, "裁剪后 IHDR 不是 1×2");
  } else {
    cropc = canvas_new(1, 2);
    if (cropc == 0) {
      bad(nm, "裁剪回读画布造不出来");
    } else {
      if (moonui_canvas_draw_image_upright(cropc, cut, Moonbit_array_length(cut),
                                           0, 0, 1, 2) != 0) {
        bad(nm, "裁剪 PNG 贴不回去");
      }
      expect_rgb(nm, "裁剪 (0,0) 应是右列上格", cropc, 0, 0, RGB(0, 255, 0));
      expect_rgb(nm, "裁剪 (0,1) 应是右列下格", cropc, 0, 1, RGB(255, 255, 255));
      moonui_canvas_destroy(cropc);
    }
  }
  /* 只取下半（y=1 起）：y 原点必须按**左上**量。应用侧整幅导出（0,0,w,h）
   * 看不出这个错，所以这里专门给一个非零 y 的用例。 */
  {
    moonbit_bytes_t low = moonui_canvas_export_png(src, 0, 1, 2, 1);
    moonui_ptr lc;
    if (low == 0 || Moonbit_array_length(low) < 33) {
      bad(nm, "下半条带导出没拿到 PNG");
    } else {
      lc = canvas_new(2, 1);
      if (lc == 0) {
        bad(nm, "下半条带回读画布造不出来");
      } else {
        if (moonui_canvas_draw_image_upright(lc, low, Moonbit_array_length(low),
                                             0, 0, 2, 1) != 0) {
          bad(nm, "下半条带 PNG 贴不回去");
        }
        expect_rgb(nm, "下半条带 (0,0) 应是源图底行左", lc, 0, 0,
                   RGB(0, 0, 255));
        expect_rgb(nm, "下半条带 (1,0) 应是源图底行右", lc, 1, 0,
                   RGB(255, 255, 255));
        moonui_canvas_destroy(lc);
      }
    }
  }
  /* 越界/空交集：如实返回空 bytes，不许给一张全透明的"成功图"。 */
  if (Moonbit_array_length(moonui_canvas_export_png(src, 9, 9, 4, 4)) != 0) {
    bad(nm, "区域整个在画布外却导出了东西");
  }
  if (Moonbit_array_length(moonui_canvas_export_png(src, 0, 0, 0, 0)) != 0) {
    bad(nm, "0×0 区域却导出了东西");
  }
  moonui_canvas_destroy(src);
  finish(nm, before);
}

/* ---- 7. 失败路径（上屏类只能验这些，真窗在 Linux 真机）---- */
/* ---- T433：批量读像素 + 块平均（马赛克的地基） ----
 *
 * 真值用"纯色象限"造：4×4 的四个 2×2 象限各一色。块边长 2 时每个块正好是
 * 一个象限，块平均 = 该象限的纯色；块边长 1 时逐像素原样。再把一条 4×1 的
 * 灰阶（0,100,200,255）用 block=4 读一次：平均 138.75 → 138，**取块中心那个
 * 像素**会得到 100 或 200，差 38 以上，容差兜不住。 */
static void t_read_region(void) {
  const char *nm = "T433 read_region：逐像素 / 块平均 / 交集 / 空结果";
  int before = g_fail;
  moonui_ptr c = canvas_new(4, 4);
  moonui_ptr g;
  moonbit_bytes_t b;
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  /* 四个 2×2 象限：左上红、右上蓝、左下绿、右下白。 */
  moonui_canvas_fill_rect(c, 0, 0, 2, 2, 0, RGB(255, 0, 0), 255);
  moonui_canvas_fill_rect(c, 2, 0, 2, 2, 0, RGB(0, 0, 255), 255);
  moonui_canvas_fill_rect(c, 0, 2, 2, 2, 0, RGB(0, 255, 0), 255);
  moonui_canvas_fill_rect(c, 2, 2, 2, 2, 0, RGB(255, 255, 255), 255);
  moonui_canvas_end_frame(c);

  /* ① block=1：逐像素原样，每像素 4 字节，alpha = 255。 */
  b = moonui_canvas_read_region(c, 0, 0, 4, 4, 1);
  if (b == 0 || Moonbit_array_length(b) != 4 * 4 * 4) {
    bad(nm, "block=1 的输出长度不是 4×4×4");
  } else {
    expect_ll(nm, "block=1 (0,0) R", b[0], 255);
    expect_ll(nm, "block=1 (0,0) G", b[1], 0);
    expect_ll(nm, "block=1 (0,0) B", b[2], 0);
    expect_ll(nm, "block=1 (0,0) A", b[3], 255);
    /* 第 3 行第 4 列（右下）= 白：下标 (3*4+3)*4 = 60。行优先且 tight，错了
     * 就会读到别的行（行尾填充 / 列优先都会在这里偏）。 */
    expect_ll(nm, "block=1 (3,3) R", b[60], 255);
    expect_ll(nm, "block=1 (3,3) G", b[61], 255);
    expect_ll(nm, "block=1 (3,3) B", b[62], 255);
  }

  /* ② block=2：四格，各自是所在象限的纯色。 */
  b = moonui_canvas_read_region(c, 0, 0, 4, 4, 2);
  if (b == 0 || Moonbit_array_length(b) != 4 * 4) {
    bad(nm, "block=2 的输出长度不是 2×2×4");
  } else {
    expect_ll(nm, "块(0,0) 左上红 R", b[0], 255);
    expect_ll(nm, "块(0,0) 左上红 G", b[1], 0);
    expect_ll(nm, "块(1,0) 右上蓝 B", b[6], 255);
    expect_ll(nm, "块(0,1) 左下绿 G", b[9], 255);
    expect_ll(nm, "块(1,1) 右下白 G", b[13], 255);
  }

  /* ③ 交集：从 (-1,-1) 读 3×3 → 实际是 (0,0)-(2,2) 的 2×2；块边长 1。 */
  b = moonui_canvas_read_region(c, -1, -1, 3, 3, 1);
  if (b == 0 || Moonbit_array_length(b) != 2 * 2 * 4) {
    bad(nm, "越界读没有按交集缩成 2×2");
  } else {
    expect_ll(nm, "交集 (0,0) 仍是左上红 R", b[0], 255);
    expect_ll(nm, "交集 (1,1) 仍是左上红 R", b[12], 255);
    expect_ll(nm, "交集 (1,1) 的 B 是 0", b[14], 0);
  }

  /* ④ 完全越界 → 空 bytes（"没有像素"与"读到黑"必须分得开）。 */
  b = moonui_canvas_read_region(c, 10, 10, 4, 4, 1);
  expect_ll(nm, "越界读返回长度", b == 0 ? 0 : Moonbit_array_length(b), 0);

  /* ⑤ 块平均：4×1 灰阶 0/100/200/255，block=4 → 138。 */
  g = canvas_new(4, 1);
  if (g == 0) {
    bad(nm, "灰阶画布造不出来");
  } else {
    moonui_canvas_fill_rect(g, 0, 0, 1, 1, 0, RGB(0, 0, 0), 255);
    moonui_canvas_fill_rect(g, 1, 0, 1, 1, 0, RGB(100, 100, 100), 255);
    moonui_canvas_fill_rect(g, 2, 0, 1, 1, 0, RGB(200, 200, 200), 255);
    moonui_canvas_fill_rect(g, 3, 0, 1, 1, 0, RGB(255, 255, 255), 255);
    moonui_canvas_end_frame(g);
    b = moonui_canvas_read_region(g, 0, 0, 4, 1, 4);
    if (b == 0 || Moonbit_array_length(b) != 4) {
      bad(nm, "block=4 的输出长度不是 1×4");
    } else {
      /* (0+100+200+255)/4 = 138.75 → 138（整数除法，向下取整）。取块中心
       * 会得到 100 或 200；取块首会得到 0。 */
      expect_ll(nm, "4 像素平均 R", b[0], 138);
      expect_ll(nm, "4 像素平均 A", b[3], 255);
    }
    moonui_canvas_destroy(g);
  }
  moonui_canvas_destroy(c);
  finish(nm, before);
}

static void t_error_paths(void) {
  const char *nm = "参数错 / 没开帧 / 没挂窗 都返回 -1";
  int before = g_fail;
  moonui_ptr c = moonui_canvas_create();
  if (c == 0) {
    bad(nm, "画布造不出来");
    return;
  }
  if (moonui_canvas_begin_frame(c, 0, 10) != -1) {
    bad(nm, "0 宽的帧没有被拒");
  } else if (moonui_canvas_fill_rect(c, 0, 0, 1, 1, 0, RGB(255, 0, 0), 255) != -1) {
    bad(nm, "没开帧就画没报错");
  } else if (moonui_canvas_end_frame(c) != -1) {
    bad(nm, "没开帧就收帧没报错");
  } else if (moonui_canvas_present(c) != -1) {
    bad(nm, "没挂窗就 present 没报错");
  } else if (moonui_canvas_attach_window(c, 0) != -1) {
    bad(nm, "挂空窗口没报错");
  } else if (moonui_canvas_present_view(c, 0) != -1) {
    bad(nm, "贴空视图没报错");
  } else if (moonui_canvas_backend_of(c) != 0) {
    bad(nm, "backend_of 不是 AUTO(0)");
  } else if (moonui_canvas_destroy(0) != -1) {
    bad(nm, "销毁空画布没报错");
  } else {
    moonui_canvas_destroy(c);
    finish(nm, before);
    return;
  }
  moonui_canvas_destroy(c);
}

/* ---- P6-1 控件挂载层：真 GTK4 的结构判据 ----
 *
 * 2026-11-08 实测：`gtk_init_check()` 在 macOS **没有显示器**时也返回 1，
 * `gtk_fixed_new` / `gtk_drawing_area_new` / `gtk_overlay_new` 都造得出来。所以
 * 控件这一层的**结构**（造得出来、挂得上、摆得进、层叠顺序、摘得下、画布与控件
 * 共存）能在本机真跑——不是靠假 widget 树（那是 scripts/mock-gtk-selftest.c 第
 * 7 组的做法，只验纯指针逻辑）。
 *
 * 仍然证不了的：真上屏之后的分配尺寸、命中反查（要先排版）、坐标在 HiDPI 下的
 * 实际观感——那些留给 Linux 真机（P8）。
 */
static int64_t px_pack(int a, int b) {
  return (int64_t)(((uint64_t)(uint32_t)a << 32) | (uint64_t)(uint32_t)b);
}

static void t_widget_new_kinds(void) {
  const char *nm = "P6-5b 控件叶子：十二种 kind 造出对应的真 GTK 对象，缺席的如实返回 0";
  int before = g_fail;
  static const struct {
    int kind;
    const char *type;
    int orientation; /* -1 = 不适用 */
  } cases[] = {
    {0,  "GtkLabel", -1},
    {1,  "GtkButton", -1},
    {2,  "GtkEntry", -1},
    {3,  "GtkCheckButton", -1},
    {4,  "GtkPasswordEntry", -1},
    {5,  "GtkSeparator", GTK_ORIENTATION_HORIZONTAL},
    {13, "GtkSeparator", GTK_ORIENTATION_VERTICAL},
    {16, "GtkPicture", -1},
    {17, "GtkFixed", -1},
    {18, "GtkDrawingArea", -1},
    {14, "GtkToggleButton", -1},
    {15, "GtkScrolledWindow", -1}
  };
  /* 19 WebView 仍如实缺席（要 WebKitGTK 外部依赖）；6..12 走专属构造入口
   * （P6-5c，见 t_widget_p65c_controls），不走这套 (kind,text) 通用工厂。
   * 20/-1 是越界与负 kind 的护栏。 */
  static const int absent[] = {6, 7, 8, 9, 10, 11, 12, 19, 20, -1};
  moonui_ptr hs[12];
  int i;

  if (moonui_native_init() != 0) {
    skip(nm, "gtk_init 失败（无显示器）");
    return;
  }
  for (i = 0; i < 12; ++i) {
    char d[160];
    GtkWidget *w;
    hs[i] = moonui_native_widget_new(cases[i].kind, "x", 1);
    if (hs[i] == 0) {
      snprintf(d, sizeof(d), "kind %d（%s）造不出来", cases[i].kind, cases[i].type);
      bad(nm, d);
      continue;
    }
    /* 读 GTK 自己那份类型名，不读实现存过的 kind：造错对象（比如把 Label
     * 造成 Button）这条才会红。期望值写死在本表里。 */
    w = (GtkWidget *)(uintptr_t)hs[i];
    if (strcmp(G_OBJECT_TYPE_NAME(G_OBJECT(w)), cases[i].type) != 0) {
      snprintf(d, sizeof(d), "kind %d 期望 %s，实际 %s", cases[i].kind,
               cases[i].type, G_OBJECT_TYPE_NAME(G_OBJECT(w)));
      bad(nm, d);
    }
    /* 两个 Separator 是同一类型、不同方向：只读类型名会把 5/13 对调放过。 */
    if (cases[i].orientation >= 0 &&
        gtk_orientable_get_orientation(GTK_ORIENTABLE(w)) != cases[i].orientation) {
      snprintf(d, sizeof(d), "kind %d 分隔符方向错（期望 %d，实际 %d）",
               cases[i].kind, cases[i].orientation,
               (int)gtk_orientable_get_orientation(GTK_ORIENTABLE(w)));
      bad(nm, d);
    }
    /* 14 MenuRow：只读类型名分不出 ToggleButton 与普通 Button 的差别，
     * 再验它真的能接 clicked / active（探针实测 GTK_IS_BUTTON=1）。 */
    if (cases[i].kind == 14 &&
        (!GTK_IS_TOGGLE_BUTTON(w) || !GTK_IS_BUTTON(w))) {
      bad(nm, "kind 14 不是可勾选的 GtkToggleButton");
    }
    /* 15 Scroll：光造出 GtkScrolledWindow 不算数，文档区必须真的建起来
     * （4.24 探针实测 set_child(GtkFixed) 会自动包 GtkViewport）。 */
    if (cases[i].kind == 15) {
      GtkWidget *vp = gtk_scrolled_window_get_child(GTK_SCROLLED_WINDOW(w));
      GtkWidget *doc = (vp != NULL && GTK_IS_VIEWPORT(vp))
                           ? gtk_viewport_get_child(GTK_VIEWPORT(vp)) : NULL;
      if (vp == NULL || !GTK_IS_VIEWPORT(vp)) {
        bad(nm, "kind 15 没有 GTK 自动包的 GtkViewport");
      } else if (doc == NULL ||
                 strcmp(G_OBJECT_TYPE_NAME(G_OBJECT(doc)), "GtkFixed") != 0) {
        snprintf(d, sizeof(d), "kind 15 文档区不是 GtkFixed，实际 %s",
                 doc != NULL ? G_OBJECT_TYPE_NAME(G_OBJECT(doc)) : "NULL");
        bad(nm, d);
      }
    }
  }
  for (i = 0; i < (int)(sizeof(absent) / sizeof(absent[0])); ++i) {
    char d[96];
    moonui_ptr h = moonui_native_widget_new(absent[i], "", 0);
    if (h != 0) {
      snprintf(d, sizeof(d), "缺席的 kind %d 被当成造出来了", absent[i]);
      bad(nm, d);
      moonui_native_widget_destroy(h);
    }
  }
  for (i = 0; i < 12; ++i) moonui_native_widget_destroy(hs[i]);
  finish(nm, before);
}

static void t_widget_props(void) {
  const char *nm = "widget 的可见/可用往返（真 GTK4 的 visible/sensitive）";
  int before = g_fail;
  moonui_ptr w = moonui_native_widget_new(18, "", 0);
  if (w == 0) {
    bad(nm, "Custom 造不出来");
    return;
  }
  if (moonui_native_widget_visible(w) != 1) {
    /* GTK4 的控件**默认可见**（4.0 起没有 gtk_widget_show，visible 的默认值就是
     * TRUE），与 mac 的 NSView（hidden=NO）同义。这条钉的是那个默认值——写成
     * 0 的话每个新控件都得靠 Core 先 show 一次才画得出来。 */
    bad(nm, "新控件初始不是「可见」（GTK4 的 visible 默认 TRUE，与 NSView 同义）");
  } else if (moonui_native_widget_set_visible(w, 0),
             moonui_native_widget_visible(w) != 0) {
    bad(nm, "set_visible(0) 之后读回不是 0");
  } else if (moonui_native_widget_set_visible(w, 1),
             moonui_native_widget_visible(w) != 1) {
    bad(nm, "set_visible(1) 之后读回不是 1");
  } else if (moonui_native_widget_enabled(w) != 1) {
    bad(nm, "新控件初始不是「可用」（GTK 的 sensitive 默认 TRUE）");
  } else if (moonui_native_widget_set_enabled(w, 0),
             moonui_native_widget_enabled(w) != 0) {
    bad(nm, "set_enabled(0) 之后读回不是 0");
  } else {
    moonui_native_widget_set_opacity(w, 2000); /* 越界要夹，不该崩 */
    moonui_native_widget_set_opacity(w, -5);
    finish(nm, before);
  }
  moonui_native_widget_destroy(w);
}

static void t_widget_attach_z(void) {
  const char *nm = "control_attach / z 序 / raise / detach（真 GtkFixed 的子节点顺序）";
  int before = g_fail;
  moonui_ptr win = moonui_native_window_new("w", 1, 320, 240);
  moonui_ptr a = moonui_native_widget_new(17, "", 0);
  moonui_ptr b = moonui_native_widget_new(18, "", 0);
  if (win == 0 || a == 0 || b == 0) {
    bad(nm, "窗口或控件造不出来");
    return;
  }
  if (moonui_native_control_z_index(a) != -1) {
    bad(nm, "还没挂的控件 z 序不是 -1");
  } else {
    moonui_native_control_attach(win, a);
    moonui_native_control_attach(win, b);
    /* 后挂的在上：ABI 的 0 = 最上层 */
    if (moonui_native_control_z_index(b) != 0 ||
        moonui_native_control_z_index(a) != 1) {
      bad(nm, "attach 之后的层叠不是「后挂的在上」");
    } else {
      /* raise 是"摘下来再放回去"（GtkFixed 没有重排 API），要真把顺序换过来 */
      moonui_native_control_raise(a);
      if (moonui_native_control_z_index(a) != 0 ||
          moonui_native_control_z_index(b) != 1) {
        bad(nm, "raise 之后顺序没换过来");
      } else if (moonui_native_control_detach(b),
                 moonui_native_control_z_index(b) != -1) {
        bad(nm, "detach 之后 z 序不是 -1");
      } else if (moonui_native_control_attach(win, b),
                 moonui_native_control_z_index(b) != 0) {
        /* 这一条同时验了「detach 不销毁」：被摘下来的控件还能挂回去。
         * 若 detach 顺手把对象释放了，这里就是一次自由后使用。 */
        bad(nm, "detach 之后重新 attach 挂不回去（控件被提前销毁了？）");
      } else {
        finish(nm, before);
      }
    }
  }
  moonui_native_widget_destroy(a);
  moonui_native_widget_destroy(b);
  moonui_native_window_destroy(win);
}

/* T272：提层的**代价**是可观测的事实，不是读代码推出来的印象。
 *
 * `T269` 把 lunamusic 的提层调用从"每帧一次"收到"跨槽位一次"，理由写着
 * "GTK 那股没有 z-order 重排 API，提层只能 unparent + gtk_fixed_put，等于
 * unmap/map 一整轮"。这句话当时只由代码形状支撑（`widgets_gtk.inc` 里那三行），
 * 没有任何判据量过它到底发不发 unmap/map。这里把两只信号计数器挂到被提的
 * 控件上：真发一对 = 上面那句成立；一条都不发 = 那句话是错的（等于"提层其实
 * 只是改了父级顺序"，那么 `T269` 收频率就没有必要，得回去重判）。
 *
 * 同时钉住省下来的那一半：**已经在最上层时早退**。`raise` 开头那句
 * `if (moonui_widget_z_index(w) == 0) return;` 被删掉时，重复提会再摘挂一轮
 * ——判据第二段当场红（负控制实测就是这个形状）。 */
typedef struct {
  int map;
  int unmap;
} RaiseCost;

static void raise_cost_on_map(GtkWidget *w, gpointer data) {
  RaiseCost *c = (RaiseCost *)data;
  (void)w;
  c->map++;
}

static void raise_cost_on_unmap(GtkWidget *w, gpointer data) {
  RaiseCost *c = (RaiseCost *)data;
  (void)w;
  c->unmap++;
}

static void t_widget_raise_cost(void) {
  const char *nm = "control_raise 在 GTK 上是「摘挂一轮」：提层真发 unmap+map，"
                   "已在最上层时零 churn（T269/T272）";
  int before = g_fail;
  moonui_ptr win = 0, a = 0, b = 0;
  GtkWidget *ga;
  RaiseCost cost = { 0, 0 };
  char d[512];
  int i, mapped_ok = 0;
  if (moonui_native_init() != 0) {
    skip(nm, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("p61-raise-cost", 9, 300, 200);
  a = moonui_native_widget_new(17, "", 0);
  b = moonui_native_widget_new(17, "", 0);
  if (win == 0 || a == 0 || b == 0) {
    bad(nm, "窗口或控件造不出来");
    return;
  }
  ga = (GtkWidget *)(uintptr_t)a;
  /* 先挂计数再上屏：初次 map 也进账，随后清零，只留下提层那一段 */
  g_signal_connect(ga, "map", G_CALLBACK(raise_cost_on_map), &cost);
  g_signal_connect(ga, "unmap", G_CALLBACK(raise_cost_on_unmap), &cost);
  moonui_native_control_attach(win, a);
  moonui_native_control_attach(win, b);
  moonui_native_window_show(win);
  for (i = 0; i < 200; ++i) {
    g_main_context_iteration(NULL, FALSE);
    g_usleep(5000);
    if (gtk_widget_get_mapped(ga)) {
      mapped_ok = 1;
      break;
    }
  }
  if (!mapped_ok) {
    /* 没有帧钟/没有显示时 map 可能永远不来：那种环境下"提层发不发 unmap"
     * 不可观测。按 T238 口径如实跳过，不把 SKIP 算成 PASS。 */
    moonui_native_widget_destroy(a);
    moonui_native_widget_destroy(b);
    moonui_native_window_destroy(win);
    skip(nm, "控件始终没 map（无显示器 / 无帧钟），提层的 churn 不可观测");
    return;
  }
  if (moonui_native_control_z_index(a) != 1) {
    snprintf(d, sizeof(d),
             "前置不成立：a 的 z 序是 %d（attach 之后 b 该在最上、a 该是 1）",
             moonui_native_control_z_index(a));
    bad(nm, d);
  } else {
    cost.map = 0;
    cost.unmap = 0;
    moonui_native_control_raise(a);
    for (i = 0; i < 200 && cost.map == 0; ++i) {
      g_main_context_iteration(NULL, FALSE);
      g_usleep(5000);
    }
    if (cost.unmap < 1 || cost.map < 1) {
      snprintf(d, sizeof(d),
               "提层没有发出 unmap+map（unmap=%d map=%d）——"
               "要么 GTK 改成了真重排（得回头重判 `T269` 的频率口径），"
               "要么这条判据挂错了对象",
               cost.unmap, cost.map);
      bad(nm, d);
    } else if (moonui_native_control_z_index(a) != 0) {
      bad(nm, "提层之后 a 的 z 序不是 0（摘挂一轮却没到最上层）");
    } else if (!gtk_widget_get_mapped(ga)) {
      bad(nm, "提层之后控件没有重新 map（那在真机上就是「提一次闪一下」）");
    } else {
      /* 第二段：已经是顶层，再提一次必须**零 churn**（早退那一句） */
      cost.map = 0;
      cost.unmap = 0;
      moonui_native_control_raise(a);
      for (i = 0; i < 20; ++i) {
        g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
      }
      if (cost.unmap != 0 || cost.map != 0) {
        snprintf(d, sizeof(d),
                 "已在最上层再提一次仍然摘挂了（unmap=%d map=%d）——"
                 "早退那句没了，跨槽位一次也会变成每次都重挂",
                 cost.unmap, cost.map);
        bad(nm, d);
      } else {
        finish(nm, before);
      }
    }
  }
  moonui_native_widget_destroy(a);
  moonui_native_widget_destroy(b);
  moonui_native_window_destroy(win);
}

static void t_widget_bounds_origin(void) {
  const char *nm = "control_set_bounds → widget_origin 读回（物理像素 ↔ 逻辑单位换算）";
  int before = g_fail;
  moonui_ptr win = moonui_native_window_new("w", 1, 320, 240);
  moonui_ptr w = moonui_native_widget_new(18, "", 0);
  int scale, ex, ey;
  int64_t org;
  if (win == 0 || w == 0) {
    bad(nm, "窗口或控件造不出来");
    return;
  }
  moonui_native_control_attach(win, w);
  scale = moonui_native_widget_dpi(w) / 96;
  if (scale <= 0) scale = 1;
  moonui_native_control_set_bounds(w, 20, 10, 100, 50);
  org = moonui_native_widget_origin(w);
  /* 进参是物理像素，落地时除以缩放因子换成 GTK 的逻辑单位；读回再乘回去。
   * 20 与 10 都能被常见的 scale（1/2/3）整除，所以期望值是精确的。 */
  ex = (20 / scale) * scale;
  ey = (10 / scale) * scale;
  if ((int)((org >> 32) & 0x7FFFFFFF) != ex || (int)(org & 0x7FFFFFFF) != ey) {
    bad(nm, "origin 读回与 set_bounds 的进参对不上（scale 换算错）");
  } else {
    /* origin 读的是我们自己摆的那份账（见 widgets_gtk.inc 的注释：GTK 4.24 的
     * gtk_fixed_get_child_position 布局前恒报 0,0）。所以这里再验一条**真 GTK 的
     * 事实**：尺寸请求有没有真落进控件——minimum_size 走 gtk_widget_measure，
     * 数不对就说明 set_size_request 根本没执行到。 */
    int64_t mn = moonui_native_widget_minimum_size(w);
    if ((int)((mn >> 32) & 0x7FFFFFFF) != (100 / scale) * scale ||
        (int)(mn & 0x7FFFFFFF) != (50 / scale) * scale) {
      bad(nm, "minimum_size 没跟着 set_bounds 的尺寸走（GTK 没收到 set_size_request）");
    } else {
      finish(nm, before);
    }
  }
  moonui_native_widget_destroy(w);
  moonui_native_window_destroy(win);
}

static void t_canvas_on_widget_window(void) {
  const char *nm = "画布与控件共存（P4 缺口）：先挂控件再 attach_window 也成功";
  int before = g_fail;
  moonui_ptr win = moonui_native_window_new("w", 1, 320, 240);
  moonui_ptr panel = moonui_native_widget_new(17, "", 0);
  moonui_ptr custom = moonui_native_widget_new(18, "", 0);
  moonui_ptr c = canvas_new(64, 64);
  moonui_ptr c2;
  if (win == 0 || panel == 0 || custom == 0 || c == 0) {
    bad(nm, "窗口 / 控件 / 画布有一个造不出来");
    return;
  }
  moonui_native_control_attach(win, panel); /* 控件先挂：窗口内容容器此刻才建出来 */
  if (moonui_canvas_attach_window(c, win) != 0) {
    bad(nm, "窗口已有控件时 attach_window 仍然失败（P4 那条缺口又回来了）");
  } else if (moonui_canvas_present(c) != 0) {
    bad(nm, "挂上之后 present 报错");
  } else if ((c2 = canvas_new(8, 8)) != 0 &&
             moonui_canvas_attach_window(c2, win) != -1) {
    bad(nm, "同一扇窗挂第二张整窗画布没被拒（会互相盖住）");
    moonui_canvas_destroy(c2);
  } else {
    if (c2 != 0) moonui_canvas_destroy(c2);
    /* present_view：自绘面（kind 18）能当上屏目标，Panel（kind 17）不能 */
    if (moonui_canvas_present_view(c, custom) != 0) {
      bad(nm, "present_view 认不出 Custom 自绘面");
    } else if (moonui_canvas_present_view(c, panel) != -1) {
      bad(nm, "present_view 把 Panel 也当成自绘面了");
    } else {
      finish(nm, before);
    }
  }
  moonui_canvas_destroy(c);
  moonui_native_widget_destroy(panel);
  moonui_native_widget_destroy(custom);
  moonui_native_window_destroy(win);
}

/* ---- P6-2：剪贴板（真 GTK4 真跑）----
 *
 * 本自检只链 libmoonbitrun.o，里面**没有** `moonbit_make_bytes`，而剪贴板那条 ABI
 * 的返回值要造 bytes。同 `gdk_keyval_name` / `moonbit_make_bytes` 那招：补一个
 * "声明有、实现不在"的符号。
 *
 * 但这一条比前面几个替身严格——**布局必须与真运行时逐字节一致**：对象头是
 * `{ int32_t rc; uint32_t meta; }` 紧贴在 payload 之前，all-scalar array（bytes 就是）
 * 的 meta 就是元素个数。判据靠 `Moonbit_array_length` 读长度，所以这里写错的话
 * 长度判据会直接红（那不是"判据错"，是这个替身错——两条都得对）。 */
moonbit_bytes_t moonbit_make_bytes(int32_t size, int value) {
  struct moonbit_object *hdr;
  uint8_t *payload;
  if (size < 0) {
    size = 0;
  }
  hdr = (struct moonbit_object *)malloc(sizeof(struct moonbit_object) + (size_t)size);
  if (hdr == NULL) {
    abort();
  }
  hdr->rc = (int32_t)(((uint32_t)1 << MOONBIT_RC_COUNT_SHIFT) |
                      (uint32_t)moonbit_BLOCK_KIND_VAL_ARRAY);
  hdr->meta = (uint32_t)size;
  payload = (uint8_t *)(hdr + 1);
  memset(payload, value, (size_t)size);
  return payload;
}

/* ---- T235 P6-12：worker_run 的引用计数计数桩 ----
 * libmoonbitrun.o 不导出 moonbit_incref / moonbit_decref（此前作为未定义符号被
 * dynamic_lookup 放行，因为自检从不碰真闭包）。这个组的闭包是假指针，只量
 * "拿了几次、退了几次"，给计数桩比接真 GC 更直接，也不会对假指针做真操作。 */
static int g_worker_incref = 0;
static int g_worker_decref = 0;
void moonbit_incref(void *obj) {
  (void)obj;
  g_worker_incref++;
}
void moonbit_decref(void *obj) {
  (void)obj;
  g_worker_decref++;
}

/* 把 ABI 返回的 bytes 拷成可 strcmp 的 C 串。Bytes 不保证 NUL 结尾，长度只能从
 * 对象头拿（见上面那个替身的注释）。 */
static char *clip_text_dup(void) {
  moonbit_bytes_t b = moonui_native_clipboard_text();
  int32_t n;
  char *s;
  if (b == NULL) {
    return NULL;
  }
  n = (int32_t)Moonbit_array_length(b);
  s = (char *)malloc((size_t)n + 1);
  if (s == NULL) {
    return NULL;
  }
  if (n > 0) {
    memcpy(s, (const void *)b, (size_t)n);
  }
  s[n] = '\0';
  return s;
}

/* 往剪贴板写一段 C 串，长度按 UTF-8 字节数给（ABI 要的是字节数，不是字符数）。 */
static int clip_put(const char *s) {
  return moonui_native_clipboard_set_text(s, (int)strlen(s));
}

/* 写 → 读回 → 恢复。**这个判据会临时占用系统剪贴板**，所以进了就先备份、
 * 每条出口都恢复。原本是图片之类的非文本内容会被清掉——ABI 只有文本这一形，
 * 保不真（证据边界写在 TODO）。 */
static void t_clipboard_roundtrip(void) {
  const char *name = "clipboard 写读往返（UTF-8 中文）";
  const char *want = "moonui-剪贴板-42";
  int before = g_fail;
  char *old = clip_text_dup();
  char *got;
  int rc;
  if (old == NULL) {
    skip(name, "读剪贴板返回 NULL（不该发生：空也应是空 bytes）");
    return;
  }
  rc = clip_put(want);
  if (rc == -1) {
    free(old);
    skip(name, "没有可用的剪贴板（没有 GDK 后端 / 无 display）");
    return;
  }
  if (rc != 0) {
    bad(name, "set_text 返回了 0/-1 之外的码");
  } else {
    got = clip_text_dup();
    if (got == NULL || strcmp(got, want) != 0) {
      bad(name, "读回与写入不一致（写进去了但读出来不是那段）");
    }
    free(got);
  }
  /* 恢复：顺带验"写空串"这条不崩（原剪贴板为空时就是它）。 */
  if (clip_put(old) != 0) {
    bad(name, "恢复原剪贴板失败——本机剪贴板已被这次测试改掉");
  }
  free(old);
  finish(name, before);
}

/* 覆盖语义 + 长度维度。长度这一维必须单独钉：只比内容的话，返回多带/少带几个
 * 字节的实现在 strcmp 上照样绿（"判据不可观测"那个坑）。 */
static void t_clipboard_overwrite(void) {
  const char *name = "clipboard 覆盖不追加 + 长度是 UTF-8 字节数";
  const char *cn = "中文测试"; /* 4 个汉字，UTF-8 12 字节 */
  int before = g_fail;
  char *old = clip_text_dup();
  char *got;
  moonbit_bytes_t b;
  if (old == NULL) {
    skip(name, "读剪贴板返回 NULL");
    return;
  }
  if (clip_put("a") == -1) {
    free(old);
    skip(name, "没有可用的剪贴板");
    return;
  }
  if (clip_put(cn) != 0) {
    bad(name, "第二次写返回非 0");
  } else {
    b = moonui_native_clipboard_text();
    if (b == NULL || (int32_t)Moonbit_array_length(b) != 12) {
      bad(name, "读回长度不是 12（按字节数算；“中文测试”=4 汉字×3 字节）");
    } else if (memcmp((const void *)b, cn, 12) != 0) {
      bad(name, "读回内容不是第二段（覆盖变成追加了？）");
    }
  }
  got = clip_text_dup();
  if (got != NULL && strcmp(got, "a") == 0) {
    bad(name, "读回还是第一段（没覆盖成功）");
  }
  free(got);
  if (clip_put(old) != 0) {
    bad(name, "恢复原剪贴板失败");
  }
  free(old);
  finish(name, before);
}

/* 参数错必须报 -2（"拿住了但没写进去"这一档），不能悄悄当成功。
 * 这条不改剪贴板内容，所以不备份。 */
static void t_clipboard_bad_args(void) {
  const char *name = "clipboard 参数错误报 -2，不谎报成功";
  int before = g_fail;
  if (moonui_native_clipboard_set_text(NULL, 0) != -2) {
    bad(name, "text=NULL 没有报 -2");
  }
  if (moonui_native_clipboard_set_text("x", -1) != -2) {
    bad(name, "text_len<0 没有报 -2");
  }
  finish(name, before);
}

/* ---- P6-3 对话框与文件面板（真 GtkMessageDialog / 真 GtkFileChooserNative）----
 *
 * 消息框这组是**真跑**的：2026-11-08 探针实测，无显示器下 `gtk_window_present`
 * 照样能 present，我们自己的 GMainLoop 收到 response（点是 -8、点否 -9、确定 -5），
 * 所以"点了按钮之后 ABI 返回什么"这条能在本机验。注意这会**在桌面上闪一下**原生
 * 对话框（0ms 后就被替按掉），这是真跑的代价，不是故障。
 *
 * 文件面板那组默认 SKIP：GtkFileChooserNative 一 show 就去读
 * `org.gtk.Settings.FileChooser`，schema 不可用时 GTK 是 `g_error()`（直接把进程
 * 带走，不是返回错误码）。所以由 check 脚本先编译 schema 并导出
 * MOONUI_FILE_PANEL=1，只有这时候才跑——"判据把测试进程干掉"不能当成一条红。
 *
 * 仍然证不了的：真机上"用户真按了按钮"的完整路径（这里只证明应答通路与码表）、
 * portal 下的面板（本机走的是内置 GtkFileChooserDialog）。
 *
 * 2026-11-15 Fedora 45 真机（T283）：**Wayland 宿主会走 portal 而不是内置对话框**，
 * 且 0ms 自动取消与 portal 异步建窗有竞态——`gtk_native_dialog_destroy` 在 portal
 * 建窗之前触发，GTK 4.24 的 `gtk_file_chooser_native_portal_hide` 里
 * `if (data->portal_handle) send_close(data)` 因 handle 未就绪不发关闭请求
 * （gtkfilechoosernativeportal.c:560-568），portal 对话框建好窗后无人关，**窗口
 * 残留**（判据的 title="t" 正是 save/folder 传的 title 参数）。所以 check 脚本在
 * Wayland 宿主（WAYLAND_DISPLAY 在）不导出 MOONUI_FILE_PANEL，这组 SKIP；取消
 * 路径的码表由 CI 的 xvfb（X11 → 内置对话框，0ms 取消正常关闭）真跑验。 */

/* ABI 返回的 bytes → 可 strcmp 的 C 串（长度只能从对象头拿，见 moonbit_make_bytes
 * 替身的注释）。空包返回空串而不是 NULL，判据里就能直接比 ""。 */
static char *dlg_bytes_dup(moonbit_bytes_t b) {
  int32_t n;
  char *s;
  if (b == NULL) {
    return NULL;
  }
  n = (int32_t)Moonbit_array_length(b);
  s = (char *)malloc((size_t)n + 1);
  if (s == NULL) {
    return NULL;
  }
  if (n > 0) {
    memcpy(s, b, (size_t)n);
  }
  s[n] = '\0';
  return s;
}

static int file_panel_ready(void) {
  const char *v = getenv("MOONUI_FILE_PANEL");
  /* T283：Wayland 宿主下 check 脚本不导出 MOONUI_FILE_PANEL（portal 与 0ms 自动
   * 取消竞态残留窗口，见本组头注），这里只认导出的 1。 */
  return v != NULL && strcmp(v, "1") == 0;
}

/* message：只有一只按钮，"按了确定"与"面板被关掉"对调用方是同一件事，都返回 0。 */
static void t_dialog_message(void) {
  const char *name =
      "dialog_message：点确定返回 0（真 GtkMessageDialog + 自动应答）";
  int before = g_fail;
  int rc;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  if (moonui_native_auto_dismiss_dialog(0, 0) != 0) {
    bad(name, "装自动应答失败（index=0 是合法值）");
  } else {
    rc = moonui_native_dialog_message("title", 5, "body", 4);
    if (rc != 0) {
      bad(name, "返回码不是 0");
    }
  }
  finish(name, before);
}

/* confirm：GTK_RESPONSE_YES 才算同意。两条分开验——只验一条的话，"非 NO 即同意"
 * 那种写法（把 CANCEL/DELETE 也算成是）照样绿。 */
static void t_dialog_confirm_yes(void) {
  const char *name =
      "dialog_confirm：选「是」返回 1（只有 YES 算同意）";
  int before = g_fail;
  int rc;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  if (moonui_native_auto_dismiss_dialog(0, 0) != 0) {
    bad(name, "装自动应答失败（index=0 是合法值）");
  } else {
    rc = moonui_native_dialog_confirm("title", 5, "sure?", 5);
    if (rc != 1) {
      bad(name, "返回码不是 1（选了「是」却不算同意）");
    }
  }
  finish(name, before);
}

static void t_dialog_confirm_no(void) {
  const char *name = "dialog_confirm：选「否」返回 0（不是 -1，取消与失败要分开）";
  int before = g_fail;
  int rc;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  if (moonui_native_auto_dismiss_dialog(0, 1) != 0) {
    bad(name, "装自动应答失败（index=1 是 confirm 的合法值）");
  } else {
    rc = moonui_native_dialog_confirm("title", 5, "sure?", 5);
    if (rc != 0) {
      bad(name, "返回码不是 0（把「否」报成了失败或同意）");
    }
  }
  finish(name, before);
}

/* 文案不是合法 UTF-8 → -1（"文案没能交给系统"），不许弹一个空对话框冒充成功。
 * 这条不弹窗，所以不需要自动应答。 */
static void t_dialog_bad_utf8(void) {
  const char *name = "dialog 文案不是合法 UTF-8 时报 -1（不谎报成功）";
  int before = g_fail;
  /* 0xFF 在 UTF-8 里是非法起始字节。 */
  if (moonui_native_dialog_message("t", 1, "\xff", 1) != -1) {
    bad(name, "message 没有报 -1");
  }
  if (moonui_native_dialog_confirm("t", 1, "\xff", 1) != -1) {
    bad(name, "confirm 没有报 -1");
  }
  if (moonui_native_open_file("\xff", 1) != -1) {
    bad(name, "open_file 的标题不是合法 UTF-8 时没有报 -1");
  }
  finish(name, before);
}

/* 越界的按钮序号在**装的那一步**就报回去：留到运行时"什么也没按下"是一条挂住的
 * 测试，不是一条红的。 */
static void t_dialog_dismiss_bounds(void) {
  const char *name = "auto_dismiss_dialog：越界 index 当场报 -1";
  int before = g_fail;
  if (moonui_native_auto_dismiss_dialog(10, 2) != -1) {
    bad(name, "index=2 没有报 -1");
  }
  if (moonui_native_auto_dismiss_dialog(10, -1) != -1) {
    bad(name, "index=-1 没有报 -1");
  }
  finish(name, before);
}

/* 文件面板取消：auto_answer 替按取消之后，open_file 返回 0（取消），file_dialog_path
 * 取到空 bytes。
 *
 * **这里只验取消侧**，不验"取走即清"：取走语义只有在 accept 之后（result 里真放了
 * 一条路径）才有东西可取，而 accept 在本平台的 public API 上做不到（见
 * dialogs_gtk.inc 的 auto_answer_file_dialog）。取消路径上 result 恒为 NULL，所以
 * "第二次取走是否为空"这条判据在这条路上**不可观测**——改坏取走逻辑它照样绿。
 * 与其留一条假装在验的判据，不如把边界写在这里：取走即清由代码与 Linux 真机的
 * accept 路径（P8，走真实用户操作）保证。 */
static void t_file_dialog_cancel(void) {
  const char *name =
      "open_file：自动应答取消返回 0、路径为空（真 GtkFileChooserNative）";
  int before = g_fail;
  char *p;
  if (!file_panel_ready()) {
    skip(name, "缺 GSettings schema（内置文件面板一 show 就 g_error，见本组头注）");
    return;
  }
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  if (moonui_native_auto_answer_file_dialog(0, NULL, 0, 0) != 0) {
    bad(name, "装自动取消失败");
  } else if (moonui_native_open_file("title", 5) != 0) {
    bad(name, "取消没有返回 0（取消与失败必须分开）");
  } else {
    p = dlg_bytes_dup(moonui_native_file_dialog_path());
    if (p == NULL || p[0] != '\0') {
      bad(name, "取消之后路径不是空包");
    }
    free(p);
  }
  finish(name, before);
}

/* 三种形态都要能开、能取消——save 带默认名（走 set_current_name 那一支），
 * select_folder 走 SELECT_FOLDER 动作。只验 open 的话，"save 拼错 action 导致面板
 * 以打开文件的形态弹出"这类错就漏了。 */
static void t_file_dialog_save_folder(void) {
  const char *name = "save_file（带默认名）/ select_folder 也能开、能取消";
  int before = g_fail;
  if (!file_panel_ready()) {
    skip(name, "缺 GSettings schema（内置文件面板一 show 就 g_error，见本组头注）");
    return;
  }
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  if (moonui_native_auto_answer_file_dialog(0, NULL, 0, 0) != 0) {
    bad(name, "装自动取消失败（save）");
  } else if (moonui_native_save_file("t", 1, "out.txt", 7) != 0) {
    bad(name, "save_file 取消没有返回 0");
  }
  if (moonui_native_auto_answer_file_dialog(0, NULL, 0, 0) != 0) {
    bad(name, "装自动取消失败（folder）");
  } else if (moonui_native_select_folder("t", 1) != 0) {
    bad(name, "select_folder 取消没有返回 0");
  }
  finish(name, before);
}

/* auto_answer 的合法/非法形态：接受这一支在 4.24 的 public API 上做不到，如实报 -2
 * （与 mac 那半结论相同、理由不同）；接受但没给路径报 -1；取消报 0。 */
static void t_auto_answer_codes(void) {
  const char *name = "auto_answer_file_dialog：接受报 -2、空路径报 -1、取消报 0";
  int before = g_fail;
  if (moonui_native_auto_answer_file_dialog(10, "/tmp/x", 6, 0) != 0) {
    bad(name, "取消形态没有返回 0");
  }
  if (moonui_native_auto_answer_file_dialog(10, NULL, 0, 1) != -1) {
    bad(name, "接受但 path 为空没有报 -1");
  }
  if (moonui_native_auto_answer_file_dialog(10, "/tmp/x", 6, 1) != -2) {
    bad(name, "接受形态没有如实报 -2（本平台替按不到接受）");
  }
  finish(name, before);
}

/* ---- P6-4：菜单栏与上下文菜单（真 GTK4 真跑）----
 *
 * 这一组的判据读的都是**原生侧**，不是我们自己的账：
 *   - menu_dump 从 gtk_popover_menu_bar_get_menu_model 读，也就是真正挂在窗口上
 *     那个模型（只抄自己那份名字的话，"addItem 那一步整段删掉"照样能绿）；
 *   - 点击走 GActionGroup 的 activate_action，与用户点菜单项同一条派发；
 *   - 窗口结构用 gtk_window_get_child / first_child / next_sibling 真读。
 *
 * 菜单栏的容器结构（GtkBox[bar, overlay]）也在这组钉住：它是"客户区少一行"这件事
 * 的落点，结构一歪，content_size 的补偿就跟着歪。
 */

typedef struct {
  unsigned char buf[1024];
  int len;
} MenuBlob;

static void mb_u8(MenuBlob *b, int v) {
  if (b->len < (int)sizeof(b->buf)) b->buf[b->len] = (unsigned char)(v & 0xFF);
  b->len++;
}
static void mb_i32(MenuBlob *b, int v) {
  mb_u8(b, v);
  mb_u8(b, v >> 8);
  mb_u8(b, v >> 16);
  mb_u8(b, v >> 24);
}
static void mb_str(MenuBlob *b, const char *s) {
  int n = (int)strlen(s);
  int i;
  mb_i32(b, n);
  for (i = 0; i < n; ++i) mb_u8(b, (unsigned char)s[i]);
}
static void mb_item(MenuBlob *b, const char *label, int id, int role, int checked,
                    int enabled, int has_sc, int mods, const char *key) {
  mb_u8(b, 0);
  mb_str(b, label);
  mb_i32(b, id);
  mb_u8(b, role);
  mb_u8(b, checked);
  mb_u8(b, enabled);
  mb_u8(b, has_sc);
  if (has_sc) {
    mb_u8(b, mods);
    mb_str(b, key);
  }
}

/* File{New(Ctrl+Q), Auto(勾着), —, Off(禁用), More{Sub}}; Edit{A(单选勾着)} */
static void build_menu_tree(MenuBlob *b) {
  b->len = 0;
  mb_u8(b, 1);
  mb_i32(b, 2);
  /* menu 0：File */
  mb_str(b, "File");
  mb_i32(b, 5);
  mb_item(b, "New", 10, 0, 0, 1, 1, 1, "q");
  mb_item(b, "Auto", 11, 1, 1, 1, 0, 0, NULL);
  mb_u8(b, 1); /* 分隔线 */
  mb_item(b, "Off", 12, 0, 0, 0, 0, 0, NULL);
  mb_u8(b, 2); /* 子菜单 */
  mb_str(b, "More");
  mb_i32(b, 1);
  mb_item(b, "Sub", 13, 0, 0, 1, 0, 0, NULL);
  /* menu 1：Edit */
  mb_str(b, "Edit");
  mb_i32(b, 1);
  mb_item(b, "A", 20, 2, 1, 1, 0, 0, NULL);
}

/* 上下文菜单：Ctx{One(30), Two(31)}（一行两条，方便按 index 选）。 */
static void build_ctx_tree(MenuBlob *b) {
  b->len = 0;
  mb_u8(b, 1);
  mb_i32(b, 1);
  mb_str(b, "Ctx");
  mb_i32(b, 2);
  mb_item(b, "One", 30, 0, 0, 1, 0, 0, NULL);
  mb_item(b, "Two", 31, 0, 0, 1, 0, 0, NULL);
}

static int g_menu_click_id;
static int g_menu_click_count;

/* 客户区高度（ABI 回报值，pack2 的低 32 位）。
 *
 * 菜单栏那一行在 ABI 上有**两个**可观测口径：设尺寸时补进窗口请求值（+h），读回时
 * 从请求值里减出来（-h）。所以这条判据能从外面看见结构，不必去摸 GtkWidget——
 * 这个文件只 include adapter.h，没有 GTK 头（P6-1 那几条控件判据同理，全走 ABI）。
 * 两个口径合起来也正好把"量出来的高度"与"补进去的值必须是同一个数"钉住。 */
static int content_h(moonui_ptr win) {
  return (int)(moonui_native_window_content_size(win) & 0xFFFFFFFF);
}

/* T241（2026-11-10）：window_new 与 content_size / dpi 必须是同一套缩放口径。
 * ABI 的尺寸是物理像素：window_new(320,240) 之后立刻读回就该是 320x240，
 * 2x 屏上读成 640x480 就是「建窗按 1x、读回按 2x」那处老 bug（system_dpi
 * 同时谎报 96 而 window_dpi 报 192）。
 * 这条在 1x 的 xvfb 上平凡绿（1 是恒等），牙齿由本机 2x 屏真跑与
 * mock-gtk-selftest.c 第 15 组的注入判据给；两边合起来才盖住两种宿主。 */
static void t_window_new_scale_roundtrip(void) {
  const char *name = "T241：window_new / content_size / dpi 同一缩放口径（物理像素往返）";
  int before = g_fail;
  char d[256];
  moonui_ptr win;
  int64_t sz;
  int w, h, sd, wd;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("scale", 5, 320, 240);
  if (win == 0) {
    bad(name, "窗口造不出来");
    return;
  }
  sz = moonui_native_window_content_size(win);
  w = (int)(sz >> 32);
  h = (int)(sz & 0xFFFFFFFFLL);
  if (w != 320 || h != 240) {
    snprintf(d, sizeof(d),
             "window_new(320,240) 读回 %dx%d，期望 320x240（物理像素）", w, h);
    bad(name, d);
  }
  sd = moonui_native_system_dpi();
  wd = moonui_native_window_dpi(win);
  if (sd <= 0 || sd != wd) {
    snprintf(d, sizeof(d),
             "system_dpi=%d 与 window_dpi=%d 不同口径（期望相等且 > 0）", sd, wd);
    bad(name, d);
  }
  /* 只在未上屏的窗口上验「设完再读回」：上屏后 GTK 会保留已分配的尺寸，
   * set_content_size 改的是请求值，那是另一笔账（P6-4 的菜单栏判据绕开它）。 */
  moonui_native_window_set_content_size(win, 200, 160);
  sz = moonui_native_window_content_size(win);
  w = (int)(sz >> 32);
  h = (int)(sz & 0xFFFFFFFFLL);
  if (w != 200 || h != 160) {
    snprintf(d, sizeof(d),
             "set_content_size(200,160) 读回 %dx%d，期望 200x160", w, h);
    bad(name, d);
  }
  moonui_native_window_destroy(win);
  finish(name, before);
}

static void on_menu_click(void *closure, int id) {
  (void)closure;
  g_menu_click_id = id;
  ++g_menu_click_count;
}

static const char *menu_dump_str(void) {
  return dlg_bytes_dup(moonui_native_menu_dump());
}

static void t_menu_install_dump(void) {
  const char *name =
      "set_menu_bar：装进真窗口，menu_dump 与树一致（勾选/禁用/组合/子菜单/分隔）";
  const char *want =
      "File{#10:n.e:New:Cq,#11:c+e:Auto:.,-,#12:n.d:Off:.,+More{#13:n.e:Sub:.}};"
      "Edit{#20:r+e:A:.}";
  int before = g_fail;
  MenuBlob b;
  moonui_ptr win;
  char *got;
  char *tops;
  int h0;
  int h_bar;
  int h_set;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("w", 1, 320, 240);
  if (win == 0) {
    bad(name, "窗口造不出来");
    return;
  }
  /* T241 修好之后 window_new 与 content_size 同口径，基准可以直接量。
   * 以前这里要先走一次 set_content_size 绕开「建窗按 1x、读回按 2x」的
   * 不一致（2x 屏上 window_new(320,240) 曾报回 480，set 之后才是 240）；
   * 那行绕开会把口径倒退抹平，所以删掉，让这条判据也盯住同一处根因。 */
  h0 = content_h(win);
  g_menu_click_count = 0;
  build_menu_tree(&b);
  if (moonui_native_set_menu_bar((const char *)b.buf, b.len, on_menu_click,
                                 NULL) != 0) {
    bad(name, "set_menu_bar 返回非 0");
  } else {
    got = (char *)menu_dump_str();
    if (got == NULL || strcmp(got, want) != 0) {
      printf("       got  = %s\n       want = %s\n", got ? got : "(null)", want);
      bad(name, "menu_dump 与树不一致");
    }
    free(got);
    tops = dlg_bytes_dup(moonui_native_menu_tops_dump());
    if (tops == NULL || tops[0] != '\0') {
      bad(name, "menu_tops_dump 在 Linux 上应当是空（没有应用菜单这个概念）");
    }
    free(tops);
    /* 客户区真的让出了一行（菜单栏挂在窗口上，高度是 gtk_widget_measure 量的
     * 真值）：回报值于是比请求值少那一行。 */
    h_bar = content_h(win);
    if (h0 - h_bar <= 0) {
      printf("       h0 = %d  h_bar = %d\n", h0, h_bar);
      bad(name, "装上菜单栏之后客户区没有变矮（bar 没挂上，或高度被量成 0）");
    }
    /* 再设一次内容尺寸：补进去的与减出来的必须是同一个数，所以回报值要回到 h0。
     * 少了"补"那一步就是 h0 - 一行（= h_bar），少了"减"那一步就是 h0 + 一行。 */
    moonui_native_window_set_content_size(win, 320, 240);
    h_set = content_h(win);
    if (h_set != h0) {
      printf("       h0 = %d  h_bar = %d  h_set = %d\n", h0, h_bar, h_set);
      bad(name, "设了内容尺寸 240 之后回报的不是 240（菜单栏那一行没补进窗口请求值）");
    }
  }
  moonui_native_window_destroy(win);
  finish(name, before);
}

static void t_menu_set_checked(void) {
  const char *name = "menu_item_set_checked：推勾选真的落到原生动作上（unknown 报 -1）";
  int before = g_fail;
  MenuBlob b;
  moonui_ptr win;
  char *got;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("w", 1, 320, 240);
  if (win == 0) {
    bad(name, "窗口造不出来");
    return;
  }
  build_menu_tree(&b);
  if (moonui_native_set_menu_bar((const char *)b.buf, b.len, on_menu_click,
                                 NULL) != 0) {
    bad(name, "set_menu_bar 返回非 0");
  } else if (moonui_native_menu_item_set_checked(11, 0) != 0) {
    bad(name, "推 check 项的新状态失败");
  } else {
    got = (char *)menu_dump_str();
    if (got == NULL || strstr(got, "#11:c-e:Auto") == NULL) {
      bad(name, "dump 里 Auto 没有变成没勾（c-）");
    }
    free(got);
    if (moonui_native_menu_item_set_checked(999, 1) != -1) {
      bad(name, "不存在的 id 没有报 -1");
    }
    /* Normal 项没有状态：允许推、报"找到了"（与 mac 半同一口径），不改任何东西。 */
    if (moonui_native_menu_item_set_checked(10, 1) != 0) {
      bad(name, "Normal 项推勾选没有报 0");
    }
  }
  moonui_native_window_destroy(win);
  finish(name, before);
}

static void t_menu_click(void) {
  const char *name = "menu_click_item：走真 GAction（禁用项 -2、不存在的 -1）";
  int before = g_fail;
  MenuBlob b;
  moonui_ptr win;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("w", 1, 320, 240);
  if (win == 0) {
    bad(name, "窗口造不出来");
    return;
  }
  build_menu_tree(&b);
  if (moonui_native_set_menu_bar((const char *)b.buf, b.len, on_menu_click,
                                 NULL) != 0) {
    bad(name, "set_menu_bar 返回非 0");
  } else {
    g_menu_click_id = -1;
    g_menu_click_count = 0;
    if (moonui_native_menu_click_item(10) != 0) {
      bad(name, "点正常项没有返回 0");
    } else if (g_menu_click_count != 1 || g_menu_click_id != 10) {
      bad(name, "点击回调没有带回正确的 id");
    }
    if (moonui_native_menu_click_item(12) != -2) {
      bad(name, "禁用项没有报 -2（那就等于绕过置灰真派发了）");
    }
    if (moonui_native_menu_click_item(999) != -1) {
      bad(name, "不存在的 id 没有报 -1");
    }
  }
  moonui_native_window_destroy(win);
  finish(name, before);
}

static void t_menu_uninstall(void) {
  const char *name = "拆菜单（空树）：菜单栏真的摘掉，客户区回到整窗";
  int before = g_fail;
  MenuBlob b;
  moonui_ptr win;
  moonui_ptr base; /* 基准：装菜单之前建的、尺寸相同的窗口 */
  moonui_ptr win2;
  char *got;
  int h_base;
  int h_win0;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("w", 1, 320, 240);
  if (win == 0) {
    bad(name, "窗口造不出来");
    return;
  }
  /* 菜单栏是**进程全局**的：上一组装过的那一棵到现在还挂在所有窗口上，连新窗口
   * 都被钩子补了一行。所以先把基准恢复成"没有菜单"，否则下面两个基准值都偏一行
   * （实测 h_win0 读到 432 而不是 480）。 */
  b.len = 0;
  mb_u8(&b, 1);
  mb_i32(&b, 0);
  if (moonui_native_set_menu_bar((const char *)b.buf, b.len, on_menu_click,
                                 NULL) != 0) {
    bad(name, "清空残留菜单失败");
    moonui_native_window_destroy(win);
    finish(name, before);
    return;
  }
  h_win0 = content_h(win);
  /* 基准窗口要在**装菜单之前**建：它的客户区就是"没有菜单栏"那个数。拿它跟后来
   * 新建的窗口比，比的是同一个代码路径，缩放因子的差别（window_new 与
   * content_size 各按自己的口径除/乘）不会混进来。 */
  base = moonui_native_window_new("b", 1, 200, 160);
  if (base == 0) {
    bad(name, "基准窗口造不出来");
    moonui_native_window_destroy(win);
    return;
  }
  h_base = content_h(base);
  moonui_native_window_destroy(base);
  build_menu_tree(&b);
  if (moonui_native_set_menu_bar((const char *)b.buf, b.len, on_menu_click,
                                 NULL) != 0) {
    bad(name, "set_menu_bar 返回非 0");
  } else {
    /* 装过菜单之后新建的窗口要自动补上（钩子那条路）：同样 200x160，客户区比
     * 基准少一行，就是"补上了"的铁证。 */
    win2 = moonui_native_window_new("w2", 2, 200, 160);
    if (win2 == 0) {
      bad(name, "第二个窗口造不出来");
    } else {
      if (content_h(win2) >= h_base) {
        printf("       base = %d  win2 = %d\n", h_base, content_h(win2));
        bad(name, "装过菜单之后新建的窗口没有补上菜单栏（客户区没让出一行）");
      }
      moonui_native_window_destroy(win2);
    }
    b.len = 0;
    mb_u8(&b, 1);
    mb_i32(&b, 0);
    if (moonui_native_set_menu_bar((const char *)b.buf, b.len, on_menu_click,
                                   NULL) != 0) {
      bad(name, "拆菜单（menu_count=0）返回非 0");
    } else {
      /* 空树 = 没有菜单栏：客户区回到建窗口时那个数，dump 也变空。
       *
       * 这条钉的是"空树真的把旧菜单换下去了"（旧树留着的话两个都红）。它**不**
       * 钉"空 bar 没有挂上去"：一只没有条目的 GtkPopoverMenuBar 高度实测是 0，
       * 挂不挂客户区都一样（负控制验过），所以别在这条上加那个说法。 */
      if (content_h(win) != h_win0) {
        printf("       h_win0 = %d  now = %d\n", h_win0, content_h(win));
        bad(name, "拆掉菜单之后客户区没回到整窗（旧菜单还挂着？）");
      }
      got = (char *)menu_dump_str();
      if (got == NULL || got[0] != '\0') {
        bad(name, "拆掉菜单之后 dump 不是空");
      }
      free(got);
    }
  }
  moonui_native_window_destroy(win);
  finish(name, before);
}

static void t_menu_context(void) {
  const char *name = "上下文菜单：替按第 2 项派发真回调；index=-1 只关不派发";
  int before = g_fail;
  MenuBlob b;
  moonui_ptr win;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("w", 1, 320, 240);
  if (win == 0) {
    bad(name, "窗口造不出来");
    return;
  }
  build_ctx_tree(&b);
  g_menu_click_id = -1;
  g_menu_click_count = 0;
  if (moonui_native_auto_pick_context_menu(0, 1) != 0) {
    bad(name, "装替按失败");
  } else if (moonui_native_show_context_menu((const char *)b.buf, b.len,
                                             on_menu_click, NULL) != 0) {
    bad(name, "show_context_menu 返回非 0");
  } else if (g_menu_click_count != 1 || g_menu_click_id != 31) {
    bad(name, "替按第 2 项没有派发 id 31（回调没跑到或跑错项）");
  }
  /* -1 = 点空白关掉：必须不派发。 */
  g_menu_click_count = 0;
  if (moonui_native_auto_pick_context_menu(0, -1) != 0) {
    bad(name, "装\"点空白\"失败");
  } else if (moonui_native_show_context_menu((const char *)b.buf, b.len,
                                             on_menu_click, NULL) != 0) {
    bad(name, "点空白那一次 show_context_menu 返回非 0");
  } else if (g_menu_click_count != 0) {
    bad(name, "点空白也派发了回调");
  }
  if (moonui_native_auto_pick_context_menu(0, -2) != -1) {
    bad(name, "越界 index（-2）没有当场报 -1");
  }
  if (moonui_native_show_context_menu("abc", 3, on_menu_click, NULL) != -1) {
    bad(name, "树太短没有报 -1");
  }
  moonui_native_window_destroy(win);
  finish(name, before);
}

/* ==================== P6-4b：系统外观 + 样式下发（真 GTK4 对象层） ====================
 * 这一层读的是 GTK 自己的对象：
 *   - system_theme 的输入由 g_object_set 改真 GtkSettings，期望值是硬编码的 1/0；
 *   - CSS 读 gtk_css_provider_to_string，那是 GTK 的 CSS 解析器**规范化后**的文本
 *     （我们写 12.000px，它输出 12px），不是实现自己那份待办账；
 *   - class 挂载读 gtk_widget_get_css_classes；provider 有没有真挂到 display 由
 *     **样式级联**验（往实现那只 provider 追加 color 规则，读同款 class 的
 *     GtkLabel 算出来的颜色；只看 provider 自己的 CSS 文本会漏掉这一层）。
 * 证不了的：背景/圆角**上屏后的像素**（要排版+渲染，只有 Linux 真机 + xvfb），
 * 以及 Label/Button 的前景色与字号（P6-5 才造得出这两类控件，见 TODO）。
 * ==================================================================================== */

typedef struct {
  gboolean prefer_dark;
  char *theme_name;
  int scheme;
  int has_scheme;
} ThemeSettingsBackup;

/* 枚举值按 **nick** 查（实现按 name 查），两套查法互为对拍；不硬编码 2/3。 */
static int theme_enum_by_nick(GObject *obj, const char *prop, const char *nick) {
  GParamSpec *ps = g_object_class_find_property(G_OBJECT_GET_CLASS(obj), prop);
  GEnumClass *ec;
  GEnumValue *v;
  int out = -1;
  if (ps == NULL || !G_IS_PARAM_SPEC_ENUM(ps)) return -1;
  ec = (GEnumClass *)g_type_class_ref(G_PARAM_SPEC_VALUE_TYPE(ps));
  if (ec != NULL) {
    v = g_enum_get_value_by_nick(ec, nick);
    if (v != NULL) out = v->value;
    g_type_class_unref(ec);
  }
  return out;
}

static void theme_settings_save(ThemeSettingsBackup *b) {
  GtkSettings *s = gtk_settings_get_default();
  memset(b, 0, sizeof(*b));
  if (s == NULL) return;
  g_object_get(s, "gtk-application-prefer-dark-theme", &b->prefer_dark,
               "gtk-theme-name", &b->theme_name, NULL);
  b->has_scheme = g_object_class_find_property(
      G_OBJECT_GET_CLASS(s), "gtk-interface-color-scheme") != NULL;
  if (b->has_scheme)
    g_object_get(s, "gtk-interface-color-scheme", &b->scheme, NULL);
}

static void theme_settings_restore(const ThemeSettingsBackup *b) {
  GtkSettings *s = gtk_settings_get_default();
  if (s == NULL) return;
  if (b->has_scheme)
    g_object_set(s, "gtk-interface-color-scheme", b->scheme, NULL);
  g_object_set(s, "gtk-application-prefer-dark-theme", b->prefer_dark,
               "gtk-theme-name", b->theme_name, NULL);
  g_free(b->theme_name);
}

static void t_theme_system_dark(void) {
  const char *name = "system_theme：读真 GtkSettings，两代属性与主题名都可 A/B";
  int before = g_fail;
  ThemeSettingsBackup b;
  GtkSettings *s;
  int dark_v = -1, light_v = -1, default_v = -1;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  s = gtk_settings_get_default();
  if (s == NULL) {
    skip(name, "拿不到 GtkSettings");
    return;
  }
  theme_settings_save(&b);
  if (b.has_scheme) {
    dark_v = theme_enum_by_nick(G_OBJECT(s), "gtk-interface-color-scheme", "dark");
    light_v = theme_enum_by_nick(G_OBJECT(s), "gtk-interface-color-scheme", "light");
    default_v = theme_enum_by_nick(G_OBJECT(s), "gtk-interface-color-scheme", "default");
    if (dark_v < 0 || light_v < 0 || default_v < 0) {
      bad(name, "枚举 nick 查不到 dark/light/default");
      theme_settings_restore(&b);
      return;
    }
  }

  /* GTK 4.24 会把两代属性**联动**：设 prefer-dark=TRUE → scheme=DARK，
   * FALSE → scheme=LIGHT（2026-11-09 探针实测）。而实现按"新属性明确
   * DARK/LIGHT 优先"处理，所以每次改完老属性/主题名之后都要把 scheme 显式
   * 复位成 default，才能测到 4.6 那条**回落**分支；探针另证"先设 pref、再设
   * scheme=default"两者可以共存。不复位的话，theme-name 那两条会被 LIGHT
   * 抢先返回 0，看起来像实现漏读 theme-name。 */
  g_object_set(s, "gtk-application-prefer-dark-theme", FALSE,
               "gtk-theme-name", "Adwaita", NULL);
  if (b.has_scheme) g_object_set(s, "gtk-interface-color-scheme", default_v, NULL);
  if (moonui_native_system_theme() != 0) bad(name, "全浅却报深色");

  /* 4.6 真机唯一的读口：prefer-dark */
  g_object_set(s, "gtk-application-prefer-dark-theme", TRUE, NULL);
  if (b.has_scheme) g_object_set(s, "gtk-interface-color-scheme", default_v, NULL);
  if (moonui_native_system_theme() != 1)
    bad(name, "prefer-dark=TRUE 没读到深色（4.6 真机走这条）");

  /* theme-name 的 :dark：探针实测它不会联动 prefer-dark，必须单独读 */
  g_object_set(s, "gtk-application-prefer-dark-theme", FALSE,
               "gtk-theme-name", "Adwaita:dark", NULL);
  if (b.has_scheme) g_object_set(s, "gtk-interface-color-scheme", default_v, NULL);
  if (moonui_native_system_theme() != 1)
    bad(name, "theme-name 的 :dark 漏报");
  g_object_set(s, "gtk-theme-name", "ADWAITA-Dark", NULL);
  if (b.has_scheme) g_object_set(s, "gtk-interface-color-scheme", default_v, NULL);
  if (moonui_native_system_theme() != 1)
    bad(name, "theme-name 的 DARK 大小写没归一");

  if (b.has_scheme) {
    /* 4.20+ 明确 DARK（scheme 最后设，别被联动覆盖） */
    g_object_set(s, "gtk-application-prefer-dark-theme", FALSE, NULL);
    g_object_set(s, "gtk-interface-color-scheme", dark_v, NULL);
    if (moonui_native_system_theme() != 1)
      bad(name, "color-scheme=DARK 没读到深色");
    /* 明确 LIGHT 时不能被老属性盖掉（优先级的钉子） */
    g_object_set(s, "gtk-application-prefer-dark-theme", TRUE, NULL);
    g_object_set(s, "gtk-interface-color-scheme", light_v, NULL);
    if (moonui_native_system_theme() != 0)
      bad(name, "color-scheme=LIGHT 被 prefer-dark 盖掉了");
  }
  theme_settings_restore(&b);
  finish(name, before);
}

static int has_style_class(GtkWidget *w) {
  char **classes = gtk_widget_get_css_classes(w);
  int i, found = 0;
  for (i = 0; classes != NULL && classes[i] != NULL; ++i) {
    if (strncmp(classes[i], "moonui-w-", 9) == 0) found = 1;
  }
  g_strfreev(classes);
  return found;
}

static void t_theme_panel_css(void) {
  const char *name = "widget_set_style：Panel 的 CSS 真挂上 GTK，-1 哨兵不动旧值";
  int before = g_fail;
  moonui_ptr c;
  GtkWidget *w;
  GtkCssProvider *prov;
  char *css;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  c = moonui_native_widget_new(17, "", 0);
  if (c == 0) {
    bad(name, "Panel 造不出来");
    return;
  }
  w = (GtkWidget *)(uintptr_t)c;
  if (moonui_native_widget_set_style(c, RGB(10, 20, 30), -1, 7250, -1, -1) != 0)
    bad(name, "set_style 返回非 0");
  if (!has_style_class(w))
    bad(name, "widget 上找不到 moonui-w-* CSS class");

  /* 拿到的是实现借出的真 GtkCssProvider；to_string 是 GTK 解析器规范化后的文本。 */
  prov = (GtkCssProvider *)g_object_get_data(G_OBJECT(w),
                                             "moonui-gtk-css-provider");
  if (prov == NULL) {
    bad(name, "拿不到 provider（样式没落到 GTK 对象上）");
  } else {
    css = gtk_css_provider_to_string(prov);
    if (css == NULL || strstr(css, "background-color: rgb(10,20,30)") == NULL)
      bad(name, "GTK 解析后没有背景色 rgb(10,20,30)");
    if (css == NULL || strstr(css, "7.25px") == NULL)
      bad(name, "GTK 解析后没有 7.25px 圆角（7250 permille）");
    if (css != NULL && strstr(css, "\n  color:") != NULL)
      bad(name, "Panel 不该消费 fg 通道");
    if (css != NULL && strstr(css, "font-size") != NULL)
      bad(name, "Panel 不该消费 font 通道");
    g_free(css);

    /* 增量下发：只改 radius，其余全 -1，bg 必须还在（"这一项不动"的钉子）。 */
    if (moonui_native_widget_set_style(c, -1, -1, 12000, -1, -1) != 0)
      bad(name, "增量 set_style 返回非 0");
    css = gtk_css_provider_to_string(prov);
    if (css == NULL || strstr(css, "background-color: rgb(10,20,30)") == NULL)
      bad(name, "-1 哨兵把旧背景色弄丢了");
    if (css == NULL || strstr(css, "12px") == NULL)
      bad(name, "新的 12000 permille 没落到 12px 圆角");
    g_free(css);
  }
  moonui_native_widget_destroy(c);
  finish(name, before);
}

/* P6-4b：provider 是否**真挂到 display**。
 * 上面那条读的是 provider 自己的 CSS 文本（是原生 GTK 对象，但没证"挂上了"）：
 * 若有人把 add_provider_for_display 删掉，to_string 与 css class 两条照样绿。
 * 这里改用 GTK 的样式**级联**观察：往实现那只 provider 里追加一条 color 规则，
 * 再新建一只带同款 class 的 GtkLabel，读它 style context 算出来的颜色。
 * 没挂到 display 就永远走默认色——这条会红，而且红在真实 GTK 对象上。
 * 探针（/tmp/p64b-probe.c）实测：无显示器、未排版时 get_color 也能读到
 * display 级 provider 的级联结果，plain label 是 1,1,1。 */
static void t_theme_provider_on_display(void) {
  const char *name = "widget_set_style：provider 真挂到 display（样式级联读得到）";
  int before = g_fail;
  moonui_ptr c;
  GtkWidget *w, *probe, *plain;
  GtkCssProvider *prov;
  char cls[64] = "";
  char **classes;
  char *orig, *patched;
  GdkRGBA got_probe, got_plain;
  int i;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  c = moonui_native_widget_new(17, "", 0);
  if (c == 0) {
    bad(name, "Panel 造不出来");
    return;
  }
  w = (GtkWidget *)(uintptr_t)c;
  if (moonui_native_widget_set_style(c, RGB(1, 2, 3), -1, 1000, -1, -1) != 0)
    bad(name, "set_style 返回非 0");
  prov = (GtkCssProvider *)g_object_get_data(G_OBJECT(w),
                                             "moonui-gtk-css-provider");
  classes = gtk_widget_get_css_classes(w);
  for (i = 0; classes != NULL && classes[i] != NULL; ++i) {
    if (strncmp(classes[i], "moonui-w-", 9) == 0) {
      snprintf(cls, sizeof(cls), "%s", classes[i]);
      break;
    }
  }
  g_strfreev(classes);
  if (prov == NULL || cls[0] == '\0') {
    bad(name, "拿不到 provider 或 class（样式根本没落到 GTK 对象上）");
  } else {
    orig = gtk_css_provider_to_string(prov);
    patched = g_strconcat(orig != NULL ? orig : "", ".", cls,
                          " { color: rgb(11,22,33); }\n", NULL);
    gtk_css_provider_load_from_data(prov, patched, -1);

    probe = gtk_label_new("probe");
    plain = gtk_label_new("probe");
    g_object_ref_sink(probe);
    g_object_ref_sink(plain);
    gtk_widget_add_css_class(probe, cls);
    gtk_style_context_get_color(gtk_widget_get_style_context(probe), &got_probe);
    gtk_style_context_get_color(gtk_widget_get_style_context(plain), &got_plain);

    /* rgb(11,22,33) → 0.043 / 0.086 / 0.129，误差带各 ±0.01。 */
    if (got_probe.red < 0.035 || got_probe.red > 0.055 ||
        got_probe.green < 0.078 || got_probe.green > 0.098 ||
        got_probe.blue < 0.121 || got_probe.blue > 0.141) {
      char d[160];
      snprintf(d, sizeof(d),
               "级联读到的不是 rgb(11,22,33)：实际 %.3f,%.3f,%.3f",
               got_probe.red, got_probe.green, got_probe.blue);
      bad(name, d);
    }
    /* 对照组：没挂 class 的 label 不该被这条规则染到；否则我们读到的可能
     * 只是全局默认色恰好撞上，判据就又变成"看不出差别"了。 */
    if (got_plain.red > 0.035 && got_plain.red < 0.055 &&
        got_plain.green > 0.078 && got_plain.green < 0.098 &&
        got_plain.blue > 0.121 && got_plain.blue < 0.141)
      bad(name, "没挂 class 的对照 label 也被染成同一个颜色");

    g_object_unref(probe);
    g_object_unref(plain);
    /* 复原：让实现自己重灌一次 CSS，别把探针追加的颜色留给后续判据。 */
    moonui_native_widget_set_style(c, -1, -1, -1, -1, -1);
    g_free(patched);
    g_free(orig);
  }
  moonui_native_widget_destroy(c);
  finish(name, before);
}

static void t_theme_kind_guard(void) {
  const char *name = "widget_set_style：不认识的 kind 静默忽略，空句柄报 -1";
  int before = g_fail;
  moonui_ptr c;
  GtkWidget *w;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  if (moonui_native_widget_set_style(0, RGB(1, 2, 3), RGB(4, 5, 6),
                                    1000, 14000, 2) != -1)
    bad(name, "空句柄没报 -1");
  c = moonui_native_widget_new(18, "", 0); /* Custom：不在三处消费面里 */
  if (c == 0) {
    bad(name, "Custom 造不出来");
    return;
  }
  w = (GtkWidget *)(uintptr_t)c;
  if (moonui_native_widget_set_style(c, RGB(1, 2, 3), RGB(4, 5, 6),
                                    1000, 14000, 2) != 0)
    bad(name, "Custom 不该返回非 0");
  if (has_style_class(w))
    bad(name, "Custom 被偷偷挂了 CSS class");
  if (g_object_get_data(G_OBJECT(w), "moonui-gtk-css-provider") != NULL)
    bad(name, "Custom 被偷偷建了 provider");
  moonui_native_widget_destroy(c);
  finish(name, before);
}

/* ==================== P6-4c：无障碍（真 GTK4 对象层） ====================
 * 尺子是 GTK 自己那份账（不是实现自己的待办账）：
 *   - role 读 gtk_accessible_get_accessible_role（期望值写死成 GTK 常量）；
 *   - LABEL / DESCRIPTION / CHECKED 用 gtk_test_accessible_check_property/state，
 *     它返回的字符串就是 GTK 的 AT context 里的**实际值**（"undefined" /
 *     "false" / 旧文本），错误信息里期望与实际都有，不会只报一边的空话；
 *   - DISABLED / HIDDEN 也用同一把尺子，验的是「实现没把重排快照盖到 GTK 的
 *     活值上」（T58 定案：set_sensitive / set_visible 一改 GTK 自己就跟随）。
 * 证不了的：AT-SPI 消费端 / 真人听朗读、4.6 真机上属性不存在时的回落（那半在
 * 假头闸第 11 组逐分支钉住）、Tab 链真遍历（P8 xvfb 真窗）。
 * ==================================================================================== */

static const char *a11y_tri_name(GtkAccessibleTristate t) {
  if (t == GTK_ACCESSIBLE_TRISTATE_TRUE) return "TRUE";
  if (t == GTK_ACCESSIBLE_TRISTATE_FALSE) return "FALSE";
  return "MIXED";
}

/* want=NULL 表示「这个属性应该是 undefined」。 */
static void a11y_prop(moonui_ptr c, GtkAccessibleProperty prop,
                      const char *want, const char *name, const char *what) {
  char *got = gtk_test_accessible_check_property(
      GTK_ACCESSIBLE((GtkWidget *)(uintptr_t)c), prop, want);
  if (got != NULL) {
    char d[256];
    snprintf(d, sizeof(d), "%s：期望 %s，实际 %s", what,
             want != NULL ? want : "(undefined)", got);
    bad(name, d);
    g_free(got);
  }
}

static void a11y_checked(moonui_ptr c, GtkAccessibleTristate want,
                         const char *name, const char *what) {
  char *got = gtk_test_accessible_check_state(
      GTK_ACCESSIBLE((GtkWidget *)(uintptr_t)c),
      GTK_ACCESSIBLE_STATE_CHECKED, want);
  if (got != NULL) {
    char d[256];
    snprintf(d, sizeof(d), "%s：期望 %s，实际 %s", what, a11y_tri_name(want), got);
    bad(name, d);
    g_free(got);
  }
}

static void a11y_bool_state(moonui_ptr c, GtkAccessibleState st, gboolean want,
                            const char *name, const char *what) {
  char *got = gtk_test_accessible_check_state(
      GTK_ACCESSIBLE((GtkWidget *)(uintptr_t)c), st, want);
  if (got != NULL) {
    char d[256];
    snprintf(d, sizeof(d), "%s：期望 %s，实际 %s", what,
             want ? "true" : "false", got);
    bad(name, d);
    g_free(got);
  }
}

static void a11y_role(moonui_ptr c, GtkAccessibleRole want,
                      const char *name, const char *what) {
  GtkAccessibleRole got = gtk_accessible_get_accessible_role(
      GTK_ACCESSIBLE((GtkWidget *)(uintptr_t)c));
  if (got != want) {
    char d[160];
    snprintf(d, sizeof(d), "%s：期望 role %d，实际 %d", what, (int)want, (int)got);
    bad(name, d);
  }
}

/* role=2 CheckBox / state=0x0B（visible+enabled+已勾）全量下发，读 GTK 的账。 */
static void t_a11y_semantics(void) {
  const char *name = "set_widget_accessibility：role/LABEL/DESCRIPTION/CHECKED 真落到 GTK";
  int before = g_fail;
  moonui_ptr c, other;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  c = moonui_native_widget_new(17, "", 0);
  other = moonui_native_widget_new(17, "", 0);
  if (c == 0 || other == 0) {
    bad(name, "Panel 造不出来");
    if (c != 0) moonui_native_widget_destroy(c);
    if (other != 0) moonui_native_widget_destroy(other);
    return;
  }
  if (moonui_native_set_widget_accessibility(c, 2, "登录按钮", 12,
                                             "点它提交表单", 18, 0x0B) != 0)
    bad(name, "全量下发没返回 0");
  a11y_role(c, GTK_ACCESSIBLE_ROLE_CHECKBOX, name, "role=2 应落 CHECKBOX");
  a11y_prop(c, GTK_ACCESSIBLE_PROPERTY_LABEL, "登录按钮", name, "LABEL（CJK 12 字节）");
  a11y_prop(c, GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, "点它提交表单", name,
            "DESCRIPTION（CJK 18 字节）");
  a11y_checked(c, GTK_ACCESSIBLE_TRISTATE_TRUE, name, "state 0x0B 的 checked=2");
  /* 对照组：另一只控件不该继承这一只的语义。 */
  a11y_prop(other, GTK_ACCESSIBLE_PROPERTY_LABEL, NULL, name,
            "另一只 Panel 的 LABEL 应 undefined");
  a11y_role(other, GTK_ACCESSIBLE_ROLE_GENERIC, name,
            "另一只 Panel 的 role 应仍是 GENERIC");
  if (moonui_native_set_widget_accessibility(0, 1, "x", 1, "y", 1, 0) != -1)
    bad(name, "空句柄没报 -1");
  moonui_native_widget_destroy(c);
  moonui_native_widget_destroy(other);
  finish(name, before);
}

/* 按 (ptr,len) 复制、空串清属性、未知 role 不丢整轮、两只控件互不污染。 */
static void t_a11y_text_edges(void) {
  const char *name = "set_widget_accessibility：按长度复制 / 空串清空 / 未知 role / 多控件隔离";
  int before = g_fail;
  moonui_ptr c, other;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  c = moonui_native_widget_new(17, "", 0);
  other = moonui_native_widget_new(17, "", 0);
  if (c == 0 || other == 0) {
    bad(name, "Panel 造不出来");
    if (c != 0) moonui_native_widget_destroy(c);
    if (other != 0) moonui_native_widget_destroy(other);
    return;
  }
  /* 内嵌 NUL：只取前 12 字节，尾巴不许漏进 LABEL。 */
  if (moonui_native_set_widget_accessibility(c, 99, "登录按钮\0尾巴ABCDEF", 12,
                                             "点它提交表单", 18, 0x08) != 0)
    bad(name, "内嵌 NUL 那次没返回 0");
  a11y_prop(c, GTK_ACCESSIBLE_PROPERTY_LABEL, "登录按钮", name,
            "LABEL 只应到 NUL 前的 12 字节");
  a11y_prop(c, GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, "点它提交表单", name,
            "DESCRIPTION 应同时下发");
  a11y_role(c, GTK_ACCESSIBLE_ROLE_GENERIC, name,
            "未知 role 99 不该改 widget 默认角色");

  /* 空 label 要清成 undefined，desc 换新值，checked 从 TRUE 翻 FALSE。 */
  if (moonui_native_set_widget_accessibility(c, 1, "", 0, "新描述", 9, 0x04) != 0)
    bad(name, "空串那次没返回 0");
  a11y_prop(c, GTK_ACCESSIBLE_PROPERTY_LABEL, NULL, name,
            "空 LABEL 应被 reset 成 undefined（不能留旧名字）");
  a11y_prop(c, GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, "新描述", name,
            "DESCRIPTION 应换成新描述");
  a11y_role(c, GTK_ACCESSIBLE_ROLE_BUTTON, name, "role=1 应落 BUTTON");
  a11y_checked(c, GTK_ACCESSIBLE_TRISTATE_FALSE, name, "checked=1 应落 FALSE");

  /* 给另一只下发，第一只不许被染到。 */
  if (moonui_native_set_widget_accessibility(other, 5, "另一个", 9,
                                             "别的描述", 12, 0) != 0)
    bad(name, "第二只控件下发没返回 0");
  a11y_prop(other, GTK_ACCESSIBLE_PROPERTY_LABEL, "另一个", name,
            "第二只的 LABEL");
  a11y_prop(c, GTK_ACCESSIBLE_PROPERTY_LABEL, NULL, name,
            "第一只的 LABEL 不该跟着变");
  a11y_prop(c, GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, "新描述", name,
            "第一只的 DESCRIPTION 不该跟着变");
  a11y_role(other, GTK_ACCESSIBLE_ROLE_LIST, name, "role=5 应落 LIST");
  moonui_native_widget_destroy(c);
  moonui_native_widget_destroy(other);
  finish(name, before);
}

/* state 的 bit0/bit1 不许注记：GTK 自己按 sensitive/visible 活算 DISABLED/HIDDEN。
 * 两条反向 A/B 都能区分「注记了快照」与「留给 GTK 活值」——只测一条会假绿。 */
static void t_a11y_state_alive(void) {
  const char *name = "set_widget_accessibility：DISABLED/HIDDEN 留给 GTK 活值，CHECKED 三档跟随";
  int before = g_fail;
  moonui_ptr c;
  GtkWidget *w;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  c = moonui_native_widget_new(17, "", 0);
  if (c == 0) {
    bad(name, "Panel 造不出来");
    return;
  }
  w = (GtkWidget *)(uintptr_t)c;
  gtk_widget_set_sensitive(w, TRUE);
  /* state 说 disabled（bit1=0），但控件活值是 enabled：注记快照会让 DISABLED 变 true。 */
  if (moonui_native_set_widget_accessibility(c, 2, "x", 1, "y", 1, 0x00) != 0)
    bad(name, "第一次下发没返回 0");
  a11y_bool_state(c, GTK_ACCESSIBLE_STATE_DISABLED, FALSE, name,
                  "state bit1=0 但 widget sensitive 时 DISABLED 应仍 false");

  /* 反过来：state 说 enabled（bit1=1），但控件活值 disabled。 */
  gtk_widget_set_sensitive(w, FALSE);
  if (moonui_native_set_widget_accessibility(c, 2, "x", 1, "y", 1, 0x02) != 0)
    bad(name, "第二次下发没返回 0");
  a11y_bool_state(c, GTK_ACCESSIBLE_STATE_DISABLED, TRUE, name,
                  "state bit1=1 但 widget insensitive 时 DISABLED 应仍 true");
  gtk_widget_set_sensitive(w, TRUE);

  /* CHECKED 三档 + reset（0 表示"无此态"，不是"未勾"）。 */
  moonui_native_set_widget_accessibility(c, 2, "x", 1, "y", 1, 0x04);
  a11y_checked(c, GTK_ACCESSIBLE_TRISTATE_FALSE, name, "checked=1 → FALSE");
  moonui_native_set_widget_accessibility(c, 2, "x", 1, "y", 1, 0x08);
  a11y_checked(c, GTK_ACCESSIBLE_TRISTATE_TRUE, name, "checked=2 → TRUE");
  moonui_native_set_widget_accessibility(c, 2, "x", 1, "y", 1, 0x0C);
  a11y_checked(c, GTK_ACCESSIBLE_TRISTATE_MIXED, name, "checked=3 → MIXED");
  moonui_native_set_widget_accessibility(c, 2, "x", 1, "y", 1, 0x00);
  if (gtk_test_accessible_has_state(GTK_ACCESSIBLE(w),
                                    GTK_ACCESSIBLE_STATE_CHECKED))
    bad(name, "checked=0 之后 CHECKED 应被 reset，实际还有这个 state");
  moonui_native_widget_destroy(c);
  finish(name, before);
}

/* 两条进程级偏好：真 GtkSettings 上 A/B。contrast 与 color-scheme / prefer-dark /
 * theme-name 都不联动（2026-11-09 探针实测），所以不必像 P6-4b 那样复位 scheme。 */
static void t_a11y_preferences(void) {
  const char *name = "无障碍偏好：真 GtkSettings 的动画开关与两代高对比读口 A/B";
  int before = g_fail;
  GtkSettings *s;
  GParamSpec *ps;
  gboolean anim0 = FALSE, ok_init;
  char *theme0 = NULL, *icon0 = NULL;
  int contrast0 = 0, more = -1, less = -1, no_pref = -1, unsupported = -1;

  ok_init = (moonui_native_init() == 0);
  if (!ok_init) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  s = gtk_settings_get_default();
  if (s == NULL) {
    skip(name, "拿不到 GtkSettings");
    return;
  }
  g_object_get(s, "gtk-enable-animations", &anim0,
               "gtk-theme-name", &theme0,
               "gtk-icon-theme-name", &icon0, NULL);
  ps = g_object_class_find_property(G_OBJECT_GET_CLASS(s),
                                    "gtk-interface-contrast");
  if (ps != NULL) {
    g_object_get(s, "gtk-interface-contrast", &contrast0, NULL);
    /* 判据按 **nick** 查，实现按 GEnum **name** 查，两套查法互为对拍。 */
    more = theme_enum_by_nick(G_OBJECT(s), "gtk-interface-contrast", "more");
    less = theme_enum_by_nick(G_OBJECT(s), "gtk-interface-contrast", "less");
    no_pref = theme_enum_by_nick(G_OBJECT(s), "gtk-interface-contrast",
                                 "no-preference");
    unsupported = theme_enum_by_nick(G_OBJECT(s), "gtk-interface-contrast",
                                     "unsupported");
  }

  /* 干净基线：动画开、两个主题名普通、contrast 没表态。 */
  g_object_set(s, "gtk-enable-animations", TRUE,
               "gtk-theme-name", "Adwaita",
               "gtk-icon-theme-name", "Adwaita", NULL);
  if (ps != NULL && no_pref >= 0)
    g_object_set(s, "gtk-interface-contrast", no_pref, NULL);

  g_object_set(s, "gtk-enable-animations", FALSE, NULL);
  if (moonui_native_prefers_reduced_motion() != 1)
    bad(name, "关掉 gtk-enable-animations 后 reduced_motion 应为 1");
  g_object_set(s, "gtk-enable-animations", TRUE, NULL);
  if (moonui_native_prefers_reduced_motion() != 0)
    bad(name, "打开 gtk-enable-animations 后 reduced_motion 应为 0");

  if (ps != NULL) {
    if (more < 0 || less < 0 || no_pref < 0 || unsupported < 0) {
      bad(name, "contrast 枚举 nick 查不齐 more/less/no-preference/unsupported");
    } else {
      g_object_set(s, "gtk-interface-contrast", more, NULL);
      if (moonui_native_prefers_high_contrast() != 1)
        bad(name, "明确 MORE（普通主题名）时 high_contrast 应为 1");

      g_object_set(s, "gtk-theme-name", "HighContrast", NULL);
      g_object_set(s, "gtk-interface-contrast", less, NULL);
      if (moonui_native_prefers_high_contrast() != 0)
        bad(name, "明确 LESS 应压过主题名里的 HighContrast");

      g_object_set(s, "gtk-interface-contrast", no_pref, NULL);
      if (moonui_native_prefers_high_contrast() != 1)
        bad(name, "NO_PREFERENCE 应回落到 gtk-theme-name=HighContrast");

      g_object_set(s, "gtk-theme-name", "Adwaita", NULL);
      g_object_set(s, "gtk-icon-theme-name", "Adwaita-High-Contrast", NULL);
      g_object_set(s, "gtk-interface-contrast", unsupported, NULL);
      if (moonui_native_prefers_high_contrast() != 1)
        bad(name, "UNSUPPORTED 应回落到 icon theme 的 High-Contrast");

      g_object_set(s, "gtk-icon-theme-name", "Adwaita", NULL);
      if (moonui_native_prefers_high_contrast() != 0)
        bad(name, "两个主题名都普通时 high_contrast 应为 0");
    }
  }

  /* 复原，别把偏好留给后面几组判据。 */
  if (ps != NULL) g_object_set(s, "gtk-interface-contrast", contrast0, NULL);
  g_object_set(s, "gtk-enable-animations", anim0,
               "gtk-theme-name", theme0 != NULL ? theme0 : "Default",
               "gtk-icon-theme-name", icon0 != NULL ? icon0 : "Adwaita", NULL);
  g_free(theme0);
  g_free(icon0);
  finish(name, before);
}

/* 自绘面焦点 opt-in：只对 kind 18 生效，别的控件空操作、空句柄报 -1。 */
static void t_a11y_focusable(void) {
  const char *name = "custom_set_focusable：自绘面进焦点体系，别的控件空操作";
  int before = g_fail;
  moonui_ptr custom, panel;
  GtkWidget *wc, *wp;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  custom = moonui_native_widget_new(18, "", 0);
  panel = moonui_native_widget_new(17, "", 0);
  if (custom == 0 || panel == 0) {
    bad(name, "Custom / Panel 造不出来");
    if (custom != 0) moonui_native_widget_destroy(custom);
    if (panel != 0) moonui_native_widget_destroy(panel);
    return;
  }
  wc = (GtkWidget *)(uintptr_t)custom;
  wp = (GtkWidget *)(uintptr_t)panel;
  if (moonui_native_custom_set_focusable(custom, 1) != 0)
    bad(name, "Custom 设置没返回 0");
  if (!gtk_widget_get_focusable(wc))
    bad(name, "Custom 期望 focusable=TRUE，实际 FALSE");
  if (moonui_native_custom_set_focusable(custom, 0) != 0)
    bad(name, "Custom 关闭没返回 0");
  if (gtk_widget_get_focusable(wc))
    bad(name, "Custom 期望 focusable=FALSE，实际 TRUE");
  if (moonui_native_custom_set_focusable(panel, 1) != 0)
    bad(name, "Panel 空操作应返回 0");
  if (gtk_widget_get_focusable(wp))
    bad(name, "Panel 不该被设成 focusable（契约：空操作）");
  if (moonui_native_custom_set_focusable(0, 1) != -1)
    bad(name, "空句柄没报 -1");
  moonui_native_widget_destroy(custom);
  moonui_native_widget_destroy(panel);
  finish(name, before);
}

/* T281：已 realize 的控件重复推同一 accessible-role 不再刷 GTK-CRITICAL。
 *
 * 真机探针 30 秒刷了 234 条 `Widget of type “GtkEntry” already has an accessible
 * role of type “GTK_ACCESSIBLE_ROLE_TEXT_BOX”`：Core 每轮重排都推完整语义，而
 * GTK 4.24 的 gtk_widget_set_accessible_role()（gtk/gtkwidget.c:904-929）在 AT
 * context realized 之后不允许改角色，且**不比较值**——再设同一个也 g_critical。
 * 这里把真窗口 present 出来（realize 窗口时 gtk_widget_realize_at_context 一并
 * 跑），装一个 Gtk 域 critical 计数器，连推三次同角色：一条都不许有。
 *
 * 负控制：删掉 a11y_gtk.inc 里那行 `gtk_accessible_get_accessible_role() != ...`
 * 比较，第一次下发就会计数到 1，这条当场红。
 *
 * 计数通道：glib 2.80 起 g_critical 走结构化日志，且**一旦装了自定义
 * writer_func，CRITICAL 就会中止进程**（实测 role-writer.c 核心转储）——所以
 * 不能 g_log_set_writer_func 去拦。这里改成把 fd 2 换成一截管道，让默认
 * writer 照常把 Gtk-CRITICAL 打进管道，再数里面的出现次数；数完还原 fd。 */
static int g_gtk_criticals = 0;
static int count_substr(const char *hay, const char *needle) {
  int n = 0;
  const char *p = hay;
  while ((p = strstr(p, needle)) != NULL) {
    n += 1;
    p += strlen(needle);
  }
  return n;
}

static void t_a11y_role_realized(void) {
  const char *name = "T281 已 realize 的控件重复推同一 role 不再刷 GTK-CRITICAL";
  int before = g_fail;
  moonui_ptr win, e;
  GtkWidget *gw;
  int i;
  char d[192];

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("t281", 4, 240, 120);
  e = moonui_native_widget_new(2, "", 0);
  if (win == 0 || e == 0) {
    bad(name, "窗口或输入框造不出来");
    if (e != 0) moonui_native_widget_destroy(e);
    if (win != 0) moonui_native_window_destroy(win);
    return;
  }
  moonui_native_control_attach(win, e);
  moonui_native_control_set_bounds(e, 10, 10, 180, 34);
  moonui_native_window_show(win);
  gw = (GtkWidget *)(uintptr_t)win;
  for (i = 0; i < 400; ++i) {
    if (gtk_widget_get_mapped(gw)) break;
    g_main_context_iteration(NULL, FALSE);
    g_usleep(5000);
  }
  if (!gtk_widget_get_mapped(gw)) {
    bad(name, "present 之后 2s 内没映射（xvfb / 窗口管理器没起来？）");
    moonui_native_widget_destroy(e);
    moonui_native_window_destroy(win);
    return;
  }

  /* 让输入框的 AT context **确定性地** realized：GTK 只在窗口 show 时 realize
   * 自己那层 context，子控件的要等 AT-SPI / AccessKit 来枚举（真机上有没有
   * 完全看桌面）。`gtk_accessible_set_accessible_parent` 是公开 API，而它的
   * maybe_realize_context 会在父 context 已 realized 时把子 context 一起
   * realize（gtkatcontext.c:586-591）——窗口刚 show 过，这层父 context 是
   * realized 的。没这一句，负控制（去掉比较）在这台机器上也刷不出那条
   * Gtk-CRITICAL，判据会变成"测了但什么也没测"。 */
  gtk_accessible_set_accessible_parent(
      GTK_ACCESSIBLE((GtkWidget *)(uintptr_t)e), GTK_ACCESSIBLE(gw), NULL);

  g_gtk_criticals = 0;
  {
    /* 把 stderr 换成管道：默认 writer 照常打 Gtk-CRITICAL，我们数出现次数。 */
    int sv, p[2];
    char buf[4096];
    int got = 0;
    ssize_t r;
    memset(buf, 0, sizeof(buf));
    fflush(stderr);
    if (pipe(p) != 0) {
      bad(name, "pipe 建不起来（无法数 Gtk-CRITICAL）");
      moonui_native_widget_destroy(e);
      moonui_native_window_destroy(win);
      return;
    }
    sv = dup(2);
    dup2(p[1], 2);
    close(p[1]);
    /* role 3 = TextBox，与 GtkEntry 的默认角色相同；state 0x03 = visible+enabled，
     * checked 位不设。连推三次等价于三次重排。 */
    for (i = 0; i < 3; ++i)
      moonui_native_set_widget_accessibility(e, 3, "输入框", 9, "", 0, 0x03);
    fflush(stderr);
    dup2(sv, 2);
    close(sv);
    while ((r = read(p[0], buf + got, (size_t)(sizeof(buf) - 1 - got))) > 0)
      got += (int)r;
    close(p[0]);
    buf[got] = '\0';
    g_gtk_criticals = count_substr(buf, "Gtk-CRITICAL");
  }
  if (g_gtk_criticals != 0) {
    snprintf(d, sizeof(d),
             "realize 后连推 3 次同角色刷了 %d 条 Gtk-CRITICAL（应 0）",
             g_gtk_criticals);
    bad(name, d);
  }
  moonui_native_widget_destroy(e);
  moonui_native_window_destroy(win);
  finish(name, before);
}

/* ==================== P6-5：控件叶子（真 GTK4 对象层） ====================
 * 尺子一律是 GTK 自己的读数（gtk_label_get_text / gtk_button_get_label /
 * gtk_check_button_get_active / gtk_editable_get_text / gtk_entry_get_placeholder_text
 * / G_OBJECT_TYPE_NAME），不是实现存过的那份账。回调那组用 g_signal_emit_by_name
 * 驱动 GTK 的信号：这能证"注册与接线"，不等于真人上屏点击（P8 xvfb 真窗）。
 * ==================================================================================== */

static int g_leaf_clicks = 0, g_leaf_clicks2 = 0;
static int g_leaf_texts = 0, g_leaf_toggles = 0;
static void leaf_cb_click(void *cl) { (void)cl; g_leaf_clicks += 1; }
static void leaf_cb_click2(void *cl) { (void)cl; g_leaf_clicks2 += 1; }
static void leaf_cb_text(void *cl) { (void)cl; g_leaf_texts += 1; }
static void leaf_cb_toggle(void *cl) { (void)cl; g_leaf_toggles += 1; }

/* widget_text 返回的是 MoonBit Bytes：长度要从对象头读，只 strcmp 会漏掉
 * "少抄/多抄几个字节"（判据口径见 criteria.md）。 */
static void leaf_text_is(moonui_ptr h, const char *want, const char *name,
                         const char *what) {
  moonbit_bytes_t b = moonui_native_widget_text(h);
  char *got = dlg_bytes_dup(b);
  int n = (b == NULL) ? -1 : (int)Moonbit_array_length(b);
  char d[256];
  if (got == NULL) {
    bad(name, "widget_text 返回 NULL（ABI 要给空 Bytes，不能给空指针）");
    return;
  }
  if (strcmp(got, want) != 0 || n != (int)strlen(want)) {
    snprintf(d, sizeof(d), "%s：期望 [%s] / %d 字节，实际 [%s] / %d 字节",
             what, want, (int)strlen(want), got, n);
    bad(name, d);
  }
  free(got);
}

static const char *leaf_native_text(moonui_ptr h, int kind) {
  GtkWidget *w = (GtkWidget *)(uintptr_t)h;
  switch (kind) {
    case 0:  return gtk_label_get_text(GTK_LABEL(w));
    case 1:  return gtk_button_get_label(GTK_BUTTON(w));
    case 3:  return gtk_check_button_get_label(GTK_CHECK_BUTTON(w));
    default: return gtk_editable_get_text(GTK_EDITABLE(w));
  }
}

static void t_leaf_text(void) {
  const char *name = "P6-5 文案：五个通道按 (ptr,len) 往返，占位不混进文本";
  int before = g_fail;
  static const int kinds[] = {0, 1, 2, 3, 4};
  int i;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  for (i = 0; i < 5; ++i) {
    moonui_ptr h = moonui_native_widget_new(kinds[i], "初值", 6);
    const char *native;
    char d[192];
    if (h == 0) {
      bad(name, "文本类控件造不出来");
      continue;
    }
    leaf_text_is(h, "初值", name, "构造时的初值");
    /* 内嵌 NUL：Core 给的是字节串，按长度复制后 C 串截断在前段。 */
    moonui_native_widget_set_text(h, "AB\0CD", 5);
    leaf_text_is(h, "AB", name, "内嵌 NUL 只取前 5 字节的前段");
    /* 同一件事再用 GTK 自己的 getter 对拍一次，防实现读的是自己那份账。 */
    native = leaf_native_text(h, kinds[i]);
    if (native == NULL || strcmp(native, "AB") != 0) {
      snprintf(d, sizeof(d), "kind %d 的 GTK getter 读到 [%s]，期望 [AB]",
               kinds[i], native != NULL ? native : "(null)");
      bad(name, d);
    }
    moonui_native_widget_set_text(h, "", 0);
    leaf_text_is(h, "", name, "空串清空");
    moonui_native_widget_set_text(h, NULL, 0);
    leaf_text_is(h, "", name, "NULL / 0 长度也清空");
    moonui_native_widget_destroy(h);
  }
  /* 非文本类：文案通道是空操作，读回空包（不能把别的东西当文案念出来）。 */
  {
    moonui_ptr img = moonui_native_widget_new(16, "", 0);
    moonui_ptr panel = moonui_native_widget_new(17, "", 0);
    moonui_native_widget_set_text(img, "不该进去", 12);
    moonui_native_widget_set_text(panel, "不该进去", 12);
    leaf_text_is(img, "", name, "Image 不消费文案");
    leaf_text_is(panel, "", name, "Panel 不消费文案");
    leaf_text_is(0, "", name, "空句柄给空包");
    moonui_native_widget_destroy(img);
    moonui_native_widget_destroy(panel);
  }
  finish(name, before);
}

static void t_leaf_placeholder(void) {
  const char *name = "P6-5 占位：TextInput / PasswordInput 各落各的，且不动文本";
  int before = g_fail;
  moonui_ptr e, p, l;
  GtkWidget *we, *wp;
  char *hint = NULL;
  const char *got;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  e = moonui_native_widget_new(2, "", 0);
  p = moonui_native_widget_new(4, "", 0);
  l = moonui_native_widget_new(0, "文字", 6);
  if (e == 0 || p == 0 || l == 0) {
    bad(name, "输入框 / Label 造不出来");
    return;
  }
  we = (GtkWidget *)(uintptr_t)e;
  wp = (GtkWidget *)(uintptr_t)p;
  moonui_native_widget_set_placeholder(e, "请输入", 9);
  got = gtk_entry_get_placeholder_text(GTK_ENTRY(we));
  if (got == NULL || strcmp(got, "请输入") != 0)
    bad(name, "GtkEntry 的 placeholder-text 不是 [请输入]");
  leaf_text_is(e, "", name, "设占位不能混进 widget_text");
  moonui_native_widget_set_placeholder(e, "", 0);
  got = gtk_entry_get_placeholder_text(GTK_ENTRY(we));
  if (got != NULL && got[0] != 0)
    bad(name, "空串占位没清掉");
  moonui_native_widget_set_placeholder(p, "密码提示", 12);
  g_object_get(G_OBJECT(wp), "placeholder-text", &hint, NULL);
  if (hint == NULL || strcmp(hint, "密码提示") != 0)
    bad(name, "GtkPasswordEntry 的 placeholder-text 不是 [密码提示]");
  g_free(hint);
  leaf_text_is(p, "", name, "密码框占位也不混进文本");
  moonui_native_widget_set_placeholder(l, "不该生效", 12);
  leaf_text_is(l, "文字", name, "Label 不该消费占位，原文本不能被改掉");
  moonui_native_widget_destroy(e);
  moonui_native_widget_destroy(p);
  moonui_native_widget_destroy(l);
  finish(name, before);
}

static void t_leaf_checked(void) {
  const char *name = "P6-5 勾选：真 GtkCheckButton 的 active 跟随，别的 kind 报 0";
  int before = g_fail;
  moonui_ptr c, l;
  GtkWidget *w;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  c = moonui_native_widget_new(3, "勾", 3);
  l = moonui_native_widget_new(0, "字", 3);
  if (c == 0 || l == 0) {
    bad(name, "Checkbox / Label 造不出来");
    return;
  }
  w = (GtkWidget *)(uintptr_t)c;
  moonui_native_widget_set_checked(c, 1);
  if (moonui_native_widget_checked(c) != 1 ||
      !gtk_check_button_get_active(GTK_CHECK_BUTTON(w)))
    bad(name, "set_checked(1) 之后 active 应为 TRUE");
  moonui_native_widget_set_checked(c, 0);
  if (moonui_native_widget_checked(c) != 0 ||
      gtk_check_button_get_active(GTK_CHECK_BUTTON(w)))
    bad(name, "set_checked(0) 之后 active 应为 FALSE");
  moonui_native_widget_set_checked(c, 2);
  if (moonui_native_widget_checked(c) != 1)
    bad(name, "非 0 就是勾上（Bool 口径），读回应是 1");
  moonui_native_widget_set_checked(l, 1);
  if (moonui_native_widget_checked(l) != 0)
    bad(name, "Label 不该有勾选态");
  moonui_native_widget_destroy(c);
  moonui_native_widget_destroy(l);
  finish(name, before);
}

static void t_leaf_callbacks(void) {
  const char *name = "P6-5 回调：clicked/changed/toggled 接线 + 程序化改值不回声";
  int before = g_fail;
  moonui_ptr b, e, ck, l;
  GtkWidget *wb, *we, *wc;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  g_leaf_clicks = g_leaf_clicks2 = g_leaf_texts = g_leaf_toggles = 0;
  b = moonui_native_widget_new(1, "点", 3);
  e = moonui_native_widget_new(2, "", 0);
  ck = moonui_native_widget_new(3, "勾", 3);
  l = moonui_native_widget_new(0, "字", 3);
  if (b == 0 || e == 0 || ck == 0 || l == 0) {
    bad(name, "叶子控件造不出来");
    return;
  }
  wb = (GtkWidget *)(uintptr_t)b;
  we = (GtkWidget *)(uintptr_t)e;
  wc = (GtkWidget *)(uintptr_t)ck;
  if (moonui_native_widget_on_clicked(b, leaf_cb_click, NULL) != 0)
    bad(name, "Button 装 clicked 回调没返回 0");
  g_signal_emit_by_name(wb, "clicked");
  if (g_leaf_clicks != 1)
    bad(name, "clicked 信号没派发到刚装的回调");
  /* 重复注册只换回调，不是叠加一份（不然一次点击会派发两次）。 */
  if (moonui_native_widget_on_clicked(b, leaf_cb_click2, NULL) != 0)
    bad(name, "重复注册应返回 0（单槽可换人）");
  g_signal_emit_by_name(wb, "clicked");
  if (g_leaf_clicks != 1 || g_leaf_clicks2 != 1)
    bad(name, "重复注册后旧回调还在或新回调没接上");

  if (moonui_native_widget_on_text_changed(e, leaf_cb_text, NULL) != 0)
    bad(name, "TextInput 装 changed 回调没返回 0");
  /* 探针实测：gtk_editable_set_text 会发 changed。ABI 契约要求程序化改值
   * 不回声，inhibit 摘掉这条就红。 */
  moonui_native_widget_set_text(e, "程序化", 9);
  moonui_native_widget_set_placeholder(e, "提示", 6);
  if (g_leaf_texts != 0)
    bad(name, "程序化 set_text / set_placeholder 回声成了 Input");
  /* T280：文本没变的 changed 是组合期间的回声（GTK 每次 preedit 变化都发
   * changed，而读回值不含 preedit），去重后不许派发。删掉 leaves_gtk.inc 的
   * last_text 比较，这一条当场红。 */
  g_signal_emit_by_name(we, "changed");
  if (g_leaf_texts != 0)
    bad(name, "同文本 changed 回声没被去重（组合期间会刷满 Input）");
  /* 文本真变了才派发。直接走 GTK 的插入（不经过我们的 inhibit），它自己会发
   * 一条 changed；去重若把正路也吞了，这里就红。用 insert_text 而不是
   * set_text：GtkEntry 整串替换是先删后插两步，会发两条（"" + 新串），那两条
   * 都是真的文本变化，不该被去重，但不适合当"恰好一条"的判据。 */
  {
    int pos = 9;
    gtk_editable_insert_text(GTK_EDITABLE(we), "x", 1, &pos);
  }
  if (g_leaf_texts != 1)
    bad(name, "文本真变了却没派发（去重把正路也吞了）");
  g_signal_emit_by_name(we, "changed");
  if (g_leaf_texts != 1)
    bad(name, "改完文本后的回声又派发了一次");

  if (moonui_native_widget_on_toggled(ck, leaf_cb_toggle, NULL) != 0)
    bad(name, "Checkbox 装 toggled 回调没返回 0");
  moonui_native_widget_set_checked(ck, 1);
  if (g_leaf_toggles != 0)
    bad(name, "程序化 set_checked 回声成了 Change");
  g_signal_emit_by_name(wc, "toggled");
  if (g_leaf_toggles != 1)
    bad(name, "真实 toggled 信号没派发");

  if (moonui_native_widget_on_clicked(l, leaf_cb_click, NULL) != -1)
    bad(name, "Label 没有点击语义，注册该报 -1");
  if (moonui_native_widget_on_text_changed(b, leaf_cb_text, NULL) != -1)
    bad(name, "Button 没有文本变化语义，注册该报 -1");
  if (moonui_native_widget_on_clicked(0, leaf_cb_click, NULL) != -1)
    bad(name, "空句柄注册该报 -1");
  moonui_native_widget_destroy(b);
  moonui_native_widget_destroy(e);
  moonui_native_widget_destroy(ck);
  moonui_native_widget_destroy(l);
  finish(name, before);
}

/* P6-4b 落地注②留下的缺口：fg / font / weight 三条通道当时只有纯逻辑判据，
 * 因为 widget_new 造不出 Label。现在拿真 GtkLabel 补上：CSS 文本读 GTK 解析器
 * 规范化后的结果，颜色读 GTK 样式级联，字号/字重读 Pango context。 */
static void t_leaf_style(void) {
  const char *name = "P6-5 外观：真 GtkLabel 上 fg / font / weight 三通道落到 GTK";
  int before = g_fail;
  moonui_ptr c;
  GtkWidget *w, *plain;
  GtkCssProvider *prov;
  GtkStyleContext *sc;
  GdkRGBA got, plain_col;
  const PangoFontDescription *fd;
  char *css;
  char d[256];
  int sz, wt;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  c = moonui_native_widget_new(0, "文字", 6);
  if (c == 0) {
    bad(name, "Label 造不出来");
    return;
  }
  w = (GtkWidget *)(uintptr_t)c;
  if (moonui_native_widget_set_style(c, -1, RGB(11, 22, 33), -1, 14000, 2) != 0)
    bad(name, "set_style 返回非 0");
  prov = (GtkCssProvider *)g_object_get_data(G_OBJECT(w),
                                             "moonui-gtk-css-provider");
  if (prov == NULL) {
    bad(name, "真 Label 上没挂 provider");
  } else {
    css = gtk_css_provider_to_string(prov);
    if (css == NULL || strstr(css, "color: rgb(11,22,33)") == NULL)
      bad(name, "GTK 解析后的 CSS 里没有 fg 色 rgb(11,22,33)");
    if (css == NULL || strstr(css, "font-size: 14") == NULL)
      bad(name, "GTK 解析后的 CSS 里没有 14px 字号（14000 permille）");
    if (css == NULL || strstr(css, "font-weight: 700") == NULL)
      bad(name, "GTK 解析后的 CSS 里没有 700 字重（weight=2 Bold）");
    g_free(css);
  }
  /* 级联：provider 挂在 display 级，颜色是 GTK 自己算出来的，不是读 CSS 文本。 */
  plain = gtk_label_new("plain");
  g_object_ref_sink(plain);
  sc = gtk_widget_get_style_context(w);
  gtk_style_context_get_color(sc, &got);
  gtk_style_context_get_color(gtk_widget_get_style_context(plain), &plain_col);
  if (got.red < 0.035 || got.red > 0.055 ||
      got.green < 0.078 || got.green > 0.098 ||
      got.blue < 0.121 || got.blue > 0.141) {
    snprintf(d, sizeof(d), "级联读到的不是 rgb(11,22,33)：实际 %.3f,%.3f,%.3f",
             got.red, got.green, got.blue);
    bad(name, d);
  }
  if (plain_col.red < 0.99 || plain_col.green < 0.99 || plain_col.blue < 0.99)
    bad(name, "对照用的 plain Label 也被染了色（判据失去对照）");
  fd = pango_context_get_font_description(gtk_widget_get_pango_context(w));
  sz = pango_font_description_get_size(fd);
  wt = pango_font_description_get_weight(fd);
  if (sz < 14000 || sz > 15000) {
    snprintf(d, sizeof(d), "Pango 字号期望约 14336（14px × PANGO_SCALE），实际 %d", sz);
    bad(name, d);
  }
  if (wt != 700) {
    snprintf(d, sizeof(d), "Pango 字重期望 700（Bold），实际 %d", wt);
    bad(name, d);
  }
  g_object_unref(plain);
  moonui_native_widget_destroy(c);
  finish(name, before);
}

/* T397：4 Password / 10 Multiline 与 2 TextInput 同一消费面——深色皮肤下
 * 应用下发的 bg/fg 要落进编辑控件框内，否则这两只框内还是 GTK 主题色件、
 * 露系统白底。判据读 GTK 解析后的 CSS 文本（证明双层护栏都放行）+ 样式级联
 * 算出的颜色（证明 provider 真挂到 display），与 t_leaf_style 同口径。
 * 构造：Password 走通用工厂（kind 4）；Multiline 走专用入口
 * moonui_native_multiline_new（kind 10 是 P6-5c 的专属构造族，通用工厂
 * 对 6..12 一律回 0）。 */
static void t_leaf_edit_style(void) {
  const char *name = "T397 Password/Multiline：set_style 的 bg/fg 落到真编辑控件";
  int before = g_fail;
  struct { int kind; moonui_ptr (*make)(void); } kinds[2];
  int i;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  kinds[0].kind = 4;
  kinds[0].make = (moonui_ptr (*)(void))0; /* 占位，见下 */
  kinds[1].kind = 10;
  kinds[1].make = moonui_native_multiline_new;
  for (i = 0; i < 2; ++i) {
    moonui_ptr c;
    GtkWidget *w, *plain;
    GtkCssProvider *prov;
    GtkStyleContext *sc;
    GdkRGBA got, plain_col;
    char *css;
    char d[256];

    if (kinds[i].make != 0) {
      c = kinds[i].make();
    } else {
      c = moonui_native_widget_new(4, "text", 4);
    }
    if (c == 0) {
      char e[96];
      snprintf(e, sizeof(e), "kind %d 造不出来", kinds[i].kind);
      bad(name, e);
      continue;
    }
    w = (GtkWidget *)(uintptr_t)c;
    if (moonui_native_widget_set_style(c, RGB(1, 2, 3), RGB(11, 22, 33),
                                       1000, -1, -1) != 0) {
      char e[96];
      snprintf(e, sizeof(e), "kind %d 的 set_style 返回非 0", kinds[i].kind);
      bad(name, e);
      moonui_native_widget_destroy(c);
      continue;
    }
    prov = (GtkCssProvider *)g_object_get_data(G_OBJECT(w),
                                               "moonui-gtk-css-provider");
    if (prov == NULL) {
      char e[96];
      snprintf(e, sizeof(e), "kind %d 上没挂 provider（没进消费面）",
               kinds[i].kind);
      bad(name, e);
      moonui_native_widget_destroy(c);
      continue;
    }
    css = gtk_css_provider_to_string(prov);
    if (css == NULL || strstr(css, "background-color: rgb(1,2,3)") == NULL) {
      snprintf(d, sizeof(d), "kind %d 的 CSS 里没有底色 rgb(1,2,3)",
               kinds[i].kind);
      bad(name, d);
    }
    if (css == NULL || strstr(css, "color: rgb(11,22,33)") == NULL) {
      snprintf(d, sizeof(d), "kind %d 的 CSS 里没有前景色 rgb(11,22,33)",
               kinds[i].kind);
      bad(name, d);
    }
    g_free(css);
    /* 级联：颜色是 GTK 自己算出来的（provider 挂 display 级），不是读文本。 */
    plain = gtk_label_new("plain");
    g_object_ref_sink(plain);
    sc = gtk_widget_get_style_context(w);
    gtk_style_context_get_color(sc, &got);
    gtk_style_context_get_color(gtk_widget_get_style_context(plain),
                                &plain_col);
    if (got.red < 0.035 || got.red > 0.055 ||
        got.green < 0.078 || got.green > 0.098 ||
        got.blue < 0.121 || got.blue > 0.141) {
      snprintf(d, sizeof(d),
               "kind %d 级联读到的不是 rgb(11,22,33)：实际 %.3f,%.3f,%.3f",
               kinds[i].kind, got.red, got.green, got.blue);
      bad(name, d);
    }
    if (plain_col.red < 0.99 || plain_col.green < 0.99 ||
        plain_col.blue < 0.99)
      bad(name, "对照用的 plain Label 也被染了色（判据失去对照）");
    g_object_unref(plain);
    moonui_native_widget_destroy(c);
  }
  finish(name, before);
}


/* ==================== P6-5b：菜单行 / 滚动 / 自绘面点击 / 焦点链 ====================
 * 真 GTK4 4.24 探针（/tmp/p65b-probe{,2}.c）量出来的形状写进各自注释。
 * 判据一律读 GTK 自己那份对象（类型名 / active / policy / measure / 焦点），
 * 不读实现存过的账；期望值写死在这里。
 */
static int g_p65b_clicks = 0, g_p65b_clicks2 = 0;
static void p65b_cb_click(void *cl) { (void)cl; g_p65b_clicks += 1; }
static void p65b_cb_click2(void *cl) { (void)cl; g_p65b_clicks2 += 1; }

/* 14 MenuRow = GtkToggleButton：文案走 gtk_button_set_label、勾选走
 * gtk_toggle_button_set_active（探针实测 set_active 会发一条 toggled，
 * 所以程序化设置要 inhibit），点击走 clicked；样式与 Button 同一消费面。 */
static void t_p65b_menurow(void) {
  const char *name = "P6-5b MenuRow：文案/勾选/点击/样式在真 GtkToggleButton 上";
  int before = g_fail;
  moonui_ptr c, ck;
  GtkWidget *w;
  GtkCssProvider *prov;
  char *css;
  char d[192];

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  g_p65b_clicks = g_p65b_clicks2 = 0;
  c = moonui_native_widget_new(14, "旧", 3);
  ck = moonui_native_widget_new(3, "勾", 3);
  if (c == 0 || ck == 0) {
    bad(name, "MenuRow / Checkbox 造不出来");
    return;
  }
  w = (GtkWidget *)(uintptr_t)c;

  /* 文案按 (ptr,len) 往返，读 GTK 的 label getter（不是实现的账）。 */
  moonui_native_widget_set_text(c, "中文测试", 12);
  if (gtk_button_get_label(GTK_BUTTON(w)) == NULL ||
      strcmp(gtk_button_get_label(GTK_BUTTON(w)), "中文测试") != 0) {
    snprintf(d, sizeof(d), "文案没落到 GTK：实际 %s",
             gtk_button_get_label(GTK_BUTTON(w)) != NULL
                 ? gtk_button_get_label(GTK_BUTTON(w)) : "NULL");
    bad(name, d);
  }
  moonui_native_widget_set_text(c, "", 0);
  if (moonui_native_widget_text(c) == NULL) bad(name, "空文案读回 NULL");

  /* 勾选：真 active 跟随（GtkToggleButton，不是 GtkCheckButton）。 */
  moonui_native_widget_set_checked(c, 1);
  if (!gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(w)) ||
      moonui_native_widget_checked(c) != 1)
    bad(name, "set_checked(1) 之后 GTK 的 active 或读回不是 1");
  moonui_native_widget_set_checked(c, 0);
  if (gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(w)) ||
      moonui_native_widget_checked(c) != 0)
    bad(name, "set_checked(0) 之后 GTK 的 active 或读回不是 0");

  /* 回调：程序化 set_checked 不回声（set_active 发的是 toggled，clicked
   * 不该被触发），真实 clicked 派发；重复注册只换人。 */
  if (moonui_native_widget_on_clicked(c, p65b_cb_click, NULL) != 0)
    bad(name, "MenuRow 装 clicked 没返回 0");
  moonui_native_widget_set_checked(c, 1);
  if (g_p65b_clicks != 0)
    bad(name, "程序化 set_checked 回声成了 Click");
  g_signal_emit_by_name(w, "clicked");
  if (g_p65b_clicks != 1)
    bad(name, "真实 clicked 没派发到刚装的回调");
  if (moonui_native_widget_on_clicked(c, p65b_cb_click2, NULL) != 0)
    bad(name, "重复注册应返回 0（单槽可换人）");
  g_signal_emit_by_name(w, "clicked");
  if (g_p65b_clicks != 1 || g_p65b_clicks2 != 1)
    bad(name, "重复注册后旧回调还在或新回调没接上");
  /* Core 对 MenuRow 只装 on_clicked（backend.mbt:1274），别给它连 toggled。 */
  if (moonui_native_widget_on_toggled(c, p65b_cb_click, NULL) != -1)
    bad(name, "MenuRow 装 on_toggled 应报 -1（否则一次点击会派发两条）");
  /* Checkbox 的勾选通道没被 14 的分支带歪（P6-5 回归）。 */
  moonui_native_widget_set_checked(ck, 1);
  if (moonui_native_widget_checked(ck) != 1)
    bad(name, "Checkbox 的勾选通道被 MenuRow 分支带歪");

  /* 样式：kind 14 与 Button 同一消费面，CSS 文本读 GTK 解析器规范化后的结果。
   * 护栏是双层的（prelude 的 style_css + theme_gtk.inc 的 kind 判断），
   * 只改一处不会红——负控制里两处一起拆。 */
  if (moonui_native_widget_set_style(c, RGB(1, 2, 3), RGB(4, 5, 6),
                                     7250, 14000, 2) != 0)
    bad(name, "MenuRow 的 set_style 返回非 0");
  prov = (GtkCssProvider *)g_object_get_data(G_OBJECT(w),
                                             "moonui-gtk-css-provider");
  if (prov == NULL) {
    bad(name, "真 MenuRow 上没挂 provider（kind 14 没进消费面）");
  } else {
    css = gtk_css_provider_to_string(prov);
    if (css == NULL || strstr(css, "background-color: rgb(1,2,3)") == NULL)
      bad(name, "MenuRow 的 CSS 里没有底色 rgb(1,2,3)");
    if (css == NULL || strstr(css, "color: rgb(4,5,6)") == NULL)
      bad(name, "MenuRow 的 CSS 里没有前景色 rgb(4,5,6)");
    if (css == NULL || strstr(css, "font-weight: 700") == NULL)
      bad(name, "MenuRow 的 CSS 里没有 700 字重");
    /* GTK 解析器会把 border-radius 展开成四个角，读的是规范化后的文本
     * （P6-4b 同一条：7.250px → 7.25px）。 */
    if (css == NULL ||
        strstr(css, "border-top-left-radius: 7.25px") == NULL) {
      snprintf(d, sizeof(d), "MenuRow 的圆角没落到 CSS（实际 %s）",
               css != NULL ? css : "NULL");
      bad(name, d);
    }
    g_free(css);
  }
  moonui_native_widget_destroy(c);
  moonui_native_widget_destroy(ck);
  finish(name, before);
}

/* 15 Scroll：文档区挂接 + set_bounds 的坐标账 + 两轴滚动行程。 */
static void t_p65b_scroll(void) {
  const char *name = "P6-5b Scroll：文档区挂接 / 坐标账 / 两轴滚动行程";
  int before = g_fail;
  moonui_ptr sc, child;
  GtkWidget *w, *vp, *doc;
  GtkPolicyType hp, vpol;
  int mw = 0, nat = 0, mh = 0, nath = 0, base_w = 0, base_h = 0;
  char d[160];

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  sc = moonui_native_widget_new(15, "", 0);
  child = moonui_native_widget_new(0, "内容", 6);
  if (sc == 0 || child == 0) {
    bad(name, "Scroll / Label 造不出来");
    return;
  }
  w = (GtkWidget *)(uintptr_t)sc;
  vp = gtk_scrolled_window_get_child(GTK_SCROLLED_WINDOW(w));
  doc = (vp != NULL && GTK_IS_VIEWPORT(vp))
            ? gtk_viewport_get_child(GTK_VIEWPORT(vp)) : NULL;
  if (doc == NULL) {
    bad(name, "Scroll 没有可挂接的文档区");
    return;
  }
  /* container_attach 挂进文档区（不是 ScrolledWindow 自己）。 */
  moonui_native_container_attach(sc, child);
  if (gtk_widget_get_parent((GtkWidget *)(uintptr_t)child) != doc) {
    snprintf(d, sizeof(d), "child 的父级不是文档区，实际 %s",
             gtk_widget_get_parent((GtkWidget *)(uintptr_t)child) != NULL
                 ? G_OBJECT_TYPE_NAME(
                       G_OBJECT(gtk_widget_get_parent((GtkWidget *)(uintptr_t)child)))
                 : "NULL");
    bad(name, d);
  }
  /* 文档区被认成容器之后，set_bounds 才落得下、origin 才读得回。 */
  moonui_native_control_set_bounds(child, 10, 20, 100, 30);
  if (moonui_native_widget_origin(child) != px_pack(10, 20)) {
    snprintf(d, sizeof(d), "文档区里 widget_origin 不是 (10,20)：%lld",
             (long long)moonui_native_widget_origin(child));
    bad(name, d);
  }
  /* axis 0 = Vertical：横向 NEVER、纵向 ALWAYS，行程取 size_request。 */
  moonui_native_scroll_set_content(sc, 0, 640, 1200);
  gtk_scrolled_window_get_policy(GTK_SCROLLED_WINDOW(w), &hp, &vpol);
  if (hp != GTK_POLICY_NEVER || vpol != GTK_POLICY_ALWAYS) {
    snprintf(d, sizeof(d), "axis=0 的 policy 期望 NEVER/ALWAYS，实际 %d/%d",
             (int)hp, (int)vpol);
    bad(name, d);
  }
  gtk_widget_measure(doc, GTK_ORIENTATION_HORIZONTAL, -1,
                     &mw, &nat, NULL, NULL);
  gtk_widget_measure(doc, GTK_ORIENTATION_VERTICAL, -1,
                     &mh, &nath, NULL, NULL);
  if (mw != 640 || mh != 1200) {
    snprintf(d, sizeof(d), "axis=0 的行程期望 640x1200，实际 %dx%d", mw, mh);
    bad(name, d);
  }
  /* axis 1 = Horizontal：横向 AUTOMATIC、纵向 NEVER。 */
  moonui_native_scroll_set_content(sc, 1, 300, 200);
  gtk_scrolled_window_get_policy(GTK_SCROLLED_WINDOW(w), &hp, &vpol);
  if (hp != GTK_POLICY_AUTOMATIC || vpol != GTK_POLICY_NEVER) {
    snprintf(d, sizeof(d), "axis=1 的 policy 期望 AUTOMATIC/NEVER，实际 %d/%d",
             (int)hp, (int)vpol);
    bad(name, d);
  }
  mw = mh = 0;
  gtk_widget_measure(doc, GTK_ORIENTATION_HORIZONTAL, -1,
                     &mw, &nat, NULL, NULL);
  gtk_widget_measure(doc, GTK_ORIENTATION_VERTICAL, -1,
                     &mh, &nath, NULL, NULL);
  if (mw != 300 || mh != 200) {
    snprintf(d, sizeof(d), "axis=1 的行程期望 300x200，实际 %dx%d", mw, mh);
    bad(name, d);
  }
  /* 负尺寸夹到 0。GTK 的 measure 读的是「max(size_request, 子树 natural
   * minimum)」：文档区里挂着一只 Label，请求 0x0 时读回的是那只 Label 的
   * 最小尺寸（本机实测 55x25），不是 0。所以拿 0x0 请求当基线，负尺寸
   * 必须与它逐位相同——否则就是把负数/巨大值喂给了 GTK。 */
  moonui_native_scroll_set_content(sc, 0, 0, 0);
  mw = mh = 0;
  gtk_widget_measure(doc, GTK_ORIENTATION_HORIZONTAL, -1,
                     &mw, &nat, NULL, NULL);
  gtk_widget_measure(doc, GTK_ORIENTATION_VERTICAL, -1,
                     &mh, &nath, NULL, NULL);
  base_w = mw;
  base_h = mh;
  moonui_native_scroll_set_content(sc, 0, -5, -6);
  mw = mh = 0;
  gtk_widget_measure(doc, GTK_ORIENTATION_HORIZONTAL, -1,
                     &mw, &nat, NULL, NULL);
  gtk_widget_measure(doc, GTK_ORIENTATION_VERTICAL, -1,
                     &mh, &nath, NULL, NULL);
  if (mw != base_w || mh != base_h) {
    snprintf(d, sizeof(d),
             "负尺寸没夹到 0（应与 0x0 请求的 %dx%d 相同）：实际 %dx%d",
             base_w, base_h, mw, mh);
    bad(name, d);
  }
  moonui_native_scroll_set_content(sc, 7, 111, 222);
  gtk_scrolled_window_get_policy(GTK_SCROLLED_WINDOW(w), &hp, &vpol);
  if (hp != GTK_POLICY_NEVER || vpol != GTK_POLICY_ALWAYS) {
    bad(name, "未知 axis 不该改滚动策略");
  }
  mw = mh = 0;
  gtk_widget_measure(doc, GTK_ORIENTATION_HORIZONTAL, -1,
                     &mw, &nat, NULL, NULL);
  gtk_widget_measure(doc, GTK_ORIENTATION_VERTICAL, -1,
                     &mh, &nath, NULL, NULL);
  if (mw != 111 || mh != 222) {
    snprintf(d, sizeof(d), "未知 axis 仍该落尺寸 111x222，实际 %dx%d", mw, mh);
    bad(name, d);
  }
  /* 非 Scroll 句柄是空操作：Label 的尺寸请求不该被改。 */
  moonui_native_scroll_set_content(child, 0, 999, 999);
  gtk_widget_measure((GtkWidget *)(uintptr_t)child,
                     GTK_ORIENTATION_HORIZONTAL, -1, &mw, &nat, NULL, NULL);
  if (mw >= 999) bad(name, "非 Scroll 句柄被当成滚动视口改了尺寸");
  moonui_native_widget_destroy(sc);
  moonui_native_widget_destroy(child);
  finish(name, before);
}

/* 自绘面点击：GtkGestureClick 的 pressed/released 真派发 + 原地判定。 */
static void t_p65b_custom_click(void) {
  const char *name = "P6-5b 自绘面点击：按下并原地抬起才派发，拖出/多击不算";
  int before = g_fail;
  moonui_ptr c, lab;
  GtkGesture *g;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  g_p65b_clicks = g_p65b_clicks2 = 0;
  c = moonui_native_widget_new(18, "", 0);
  lab = moonui_native_widget_new(0, "字", 3);
  if (c == 0 || lab == 0) {
    bad(name, "Custom / Label 造不出来");
    return;
  }
  if (moonui_native_custom_on_clicked(c, p65b_cb_click, NULL) != 0)
    bad(name, "Custom 装点击回调没返回 0");
  g = (GtkGesture *)moonui_gtk_probe_gesture_of((GtkWidget *)(uintptr_t)c);
  if (g == NULL) {
    bad(name, "Custom 上没装 GtkGestureClick");
  } else {
    g_signal_emit_by_name(g, "pressed", 1, 10.0, 10.0);
    g_signal_emit_by_name(g, "released", 1, 10.0, 10.0);
    if (g_p65b_clicks != 1)
      bad(name, "原地抬起没派发到回调");
    g_signal_emit_by_name(g, "pressed", 1, 10.0, 10.0);
    g_signal_emit_by_name(g, "released", 1, 40.0, 10.0);
    if (g_p65b_clicks != 1)
      bad(name, "拖出去松手也算了一次点击");
    g_signal_emit_by_name(g, "pressed", 2, 10.0, 10.0);
    g_signal_emit_by_name(g, "released", 1, 10.0, 10.0);
    if (g_p65b_clicks != 1)
      bad(name, "多击（n_press=2）也算了一次点击");
    if (moonui_native_custom_on_clicked(c, p65b_cb_click2, NULL) != 0)
      bad(name, "重复注册应返回 0（单槽可换人）");
    g_signal_emit_by_name(g, "pressed", 1, 10.0, 10.0);
    g_signal_emit_by_name(g, "released", 1, 12.0, 12.0);
    if (g_p65b_clicks != 1 || g_p65b_clicks2 != 1)
      bad(name, "重复注册后旧回调还在或新回调没接上");
  }
  if (moonui_native_custom_on_clicked(lab, p65b_cb_click, NULL) != -1)
    bad(name, "非自绘面装点击回调应报 -1");
  if (moonui_native_custom_on_clicked(0, p65b_cb_click, NULL) != -1)
    bad(name, "空句柄装点击回调应报 -1");
  moonui_native_widget_destroy(c);
  moonui_native_widget_destroy(lab);
  finish(name, before);
}

/* 焦点链：按声明序推进 / 回绕 / Shift 反向；focused_control 沿父链反查
 * （GtkEntry 的焦点落在内部 GtkText，探针实测）。 */
static void t_p65b_focus_chain(void) {
  const char *name = "P6-5b 焦点链：按声明序推进/回绕/反向 + focused_control 沿父链反查";
  int before = g_fail;
  moonui_ptr win, w[3];
  GtkWidget *gw;
  char ids[128];
  char d[160];
  int i;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("focus-chain", 11, 320, 240);
  w[0] = moonui_native_widget_new(2, "", 0);  /* GtkEntry：焦点在内部 GtkText */
  w[1] = moonui_native_widget_new(1, "b", 1);
  w[2] = moonui_native_widget_new(3, "c", 3);
  if (win == 0 || w[0] == 0 || w[1] == 0 || w[2] == 0) {
    bad(name, "窗口或三只控件造不出来");
    return;
  }
  for (i = 0; i < 3; ++i) moonui_native_control_attach(win, w[i]);
  gw = (GtkWidget *)(uintptr_t)win;
  snprintf(ids, sizeof(ids), "%llu %llu %llu",
           (unsigned long long)(uintptr_t)w[0],
           (unsigned long long)(uintptr_t)w[1],
           (unsigned long long)(uintptr_t)w[2]);
  if (moonui_native_set_focus_chain(win, ids, (int)strlen(ids)) != 0)
    bad(name, "set_focus_chain 没返回 0");
  /* 焦点当下不在链上，正向从链首开始；每一步都读 GTK 的焦点状态。 */
  if (moonui_gtk_focus_tab_step(gw, 0) != 1)
    bad(name, "正向 Tab 没接管（空链？）");
  if (moonui_native_focused_control(win) != w[0]) {
    snprintf(d, sizeof(d), "第 1 跳焦点不在链首：实际 %p，期望 %p",
             (void *)(uintptr_t)moonui_native_focused_control(win),
             (void *)(uintptr_t)w[0]);
    bad(name, d);
  }
  if (moonui_gtk_focus_tab_step(gw, 0) != 1 ||
      moonui_native_focused_control(win) != w[1])
    bad(name, "第 2 跳没落到链的第 2 项");
  if (moonui_gtk_focus_tab_step(gw, 0) != 1 ||
      moonui_native_focused_control(win) != w[2])
    bad(name, "第 3 跳没落到链的第 3 项");
  if (moonui_gtk_focus_tab_step(gw, 0) != 1 ||
      moonui_native_focused_control(win) != w[0])
    bad(name, "链尾没有回绕到链首");
  if (moonui_gtk_focus_tab_step(gw, 1) != 1 ||
      moonui_native_focused_control(win) != w[2])
    bad(name, "Shift+Tab 没有反向回绕到链尾");
  /* 空串清空链：交回 GTK 默认 z 序（focus_tab_step 不再接管）。 */
  if (moonui_native_set_focus_chain(win, "", 0) != 0)
    bad(name, "空串清空链没返回 0");
  if (moonui_gtk_focus_tab_step(gw, 0) != 0)
    bad(name, "清链之后 Tab 仍被接管");
  /* 错误码：-1 窗口不真、-3 文本解析失败；窗口不真时 focused_control 报 0。 */
  if (moonui_native_set_focus_chain(0, ids, (int)strlen(ids)) != -1)
    bad(name, "空窗口句柄应报 -1");
  if (moonui_native_set_focus_chain(win, "1 x", 3) != -3)
    bad(name, "非法 ids 文本应报 -3");
  if (moonui_native_focused_control(0) != 0)
    bad(name, "空窗口句柄读焦点应报 0");
  moonui_native_window_destroy(win);
  finish(name, before);
}

/* focus_widget_in_window：按坐标命中 + 回读判定四档返回码。
 * 未上屏窗口的 gtk_widget_pick 恒 NULL（探针实测），所以命中走
 * control_set_bounds 落下的那份逻辑坐标账；真机排版后两者一致。 */
static void t_p65b_focus_widget(void) {
  const char *name = "P6-5b focus_widget_in_window：按坐标命中 + 回读四档返回码";
  int before = g_fail;
  moonui_ptr win, b, lab;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("focus-hit", 9, 320, 240);
  b = moonui_native_widget_new(1, "b", 1);
  lab = moonui_native_widget_new(0, "L", 1);
  if (win == 0 || b == 0 || lab == 0) {
    bad(name, "窗口或控件造不出来");
    return;
  }
  moonui_native_control_attach(win, b);
  moonui_native_control_attach(win, lab);
  moonui_native_control_set_bounds(b, 10, 10, 100, 30);
  moonui_native_control_set_bounds(lab, 10, 50, 100, 30);
  /* 命中 Button → 0，且焦点回读就是它。 */
  if (moonui_native_focus_widget_in_window("focus-hit", 9, 20, 20) != 0)
    bad(name, "命中可聚焦的 Button 没返回 0");
  if (moonui_native_focused_control(win) != b)
    bad(name, "命中后 focused_control 不是那只 Button");
  /* (ptr,len) 按长度截断：尾缀不该混进标题比对。 */
  if (moonui_native_focus_widget_in_window("focus-hitZZZ", 9, 20, 20) != 0)
    bad(name, "标题按 (ptr,len) 截断后没找到窗口");
  /* 命中 focusable=FALSE 的 Label：GTK 不接受焦点，回读判定 -4。 */
  if (moonui_native_focus_widget_in_window("focus-hit", 9, 20, 60) != -4)
    bad(name, "命中拿不了焦点的 Label 应报 -4");
  /* 空白 / 不存在的窗口 / 负坐标。 */
  if (moonui_native_focus_widget_in_window("focus-hit", 9, 300, 200) != -4)
    bad(name, "点在空白处应报 -4");
  if (moonui_native_focus_widget_in_window("no-such-window", 14, 20, 20) != -2)
    bad(name, "不存在的窗口应报 -2");
  if (moonui_native_focus_widget_in_window("focus-hit", 9, -1, 20) != -3)
    bad(name, "负坐标（窗口外）应报 -3");
  moonui_native_window_destroy(win);
  finish(name, before);
}
/* T359：浮层窗 + 焦点写口（**真 GTK4 对象层**，2026-11-24）。
 *
 * 证得了：`popup_window_new` 建出来的是 transient / 无装饰 / 非 modal 的
 * GtkWindow、失效 owner 如实返 0；`focus_control` 四档返回码与 `focused_control`
 * 的回读对得上，且写口会先把窗 present 出来（GTK 上未激活窗口的 grab_focus
 * 只记账不生效——这正是"让窗先够得着键盘"那段前置动作）。
 *
 * 证不了（如实记在 TODO 的 T359 ①）：浮层上屏后落在哪。GTK4 没有客户端窗口
 * 定位（gtk_window_move 4.0 起移除、Wayland 也不允许），位置由合成器贴
 * transient-parent 决定，本闸因此不钉坐标；真摆位要换 GtkPopover 那条通道。
 */
static void t_t359_popup(void) {
  const char *name = "T359 浮层窗与焦点写口：transient / 无装饰 / 四档回读（真 GTK4）";
  int before = g_fail;
  moonui_ptr host, pop, b1, b2, lab;
  GtkWindow *gw;
  char d[256];
  int i;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  host = moonui_native_window_new("t359-host", 9, 320, 240);
  b1 = moonui_native_widget_new(1, "one", 3);
  b2 = moonui_native_widget_new(1, "two", 3);
  lab = moonui_native_widget_new(0, "L", 1);
  if (host == 0 || b1 == 0 || b2 == 0 || lab == 0) {
    bad(name, "窗口或控件造不出来");
    return;
  }
  pop = moonui_native_popup_window_new(host, 180, 120);
  if (pop == 0) {
    bad(name, "popup_window_new 对活 owner 返 0");
    moonui_native_window_destroy(host);
    return;
  }
  gw = (GtkWindow *)(uintptr_t)pop;
  /* ① 对象层三条：真 GtkWindow、transient 指向 owner、无装饰且非 modal。 */
  if (!GTK_IS_WINDOW(gw)) {
    bad(name, "浮层句柄不是 GtkWindow");
  }
  if (gtk_window_get_transient_for(gw) != GTK_WINDOW((GtkWindow *)(uintptr_t)host)) {
    snprintf(d, sizeof(d), "transient_for=%p 期望=%p",
             (void *)gtk_window_get_transient_for(gw), (void *)(uintptr_t)host);
    bad(name, d);
  }
  if (gtk_window_get_decorated(gw)) {
    bad(name, "浮层带着装饰（decorated 应为 FALSE）");
  }
  if (gtk_window_get_modal(gw)) {
    bad(name, "浮层是 modal（会把 owner 锁死）");
  }
  /* ② 失效 owner 如实返 0（不造半只窗）。 */
  if (moonui_native_popup_window_new(0, 100, 100) != 0) {
    bad(name, "owner=NULL 时应返 0");
  }
  /* ③ 焦点写口：先上屏（GTK 上未激活窗的 grab_focus 只记账不生效，
   *    写口自己的前置动作就是 present——它与 native_window_show 同一条路）。 */
  moonui_native_control_attach(pop, b1);
  moonui_native_control_attach(pop, b2);
  moonui_native_control_attach(pop, lab);
  moonui_native_control_set_bounds(b1, 10, 10, 100, 30);
  moonui_native_control_set_bounds(b2, 10, 50, 100, 30);
  moonui_native_control_set_bounds(lab, 10, 90, 100, 30);
  if (moonui_native_focus_control(pop, b1) != 0) {
    snprintf(d, sizeof(d), "focus_control 到 b1 返 %d",
             moonui_native_focus_control(pop, b1));
    bad(name, d);
  }
  if (moonui_native_focused_control(pop) != b1) {
    snprintf(d, sizeof(d), "写口之后读口是 %p 期望 %p",
             (void *)(uintptr_t)moonui_native_focused_control(pop),
             (void *)(uintptr_t)b1);
    bad(name, d);
  }
  if (moonui_native_focus_control(pop, b2) != 0) {
    bad(name, "focus_control 换人到 b2 没返 0");
  }
  if (moonui_native_focused_control(pop) != b2) {
    snprintf(d, sizeof(d), "换人之后读口是 %p 期望 %p",
             (void *)(uintptr_t)moonui_native_focused_control(pop),
             (void *)(uintptr_t)b2);
    bad(name, d);
  }
  /* ④ 三档失败码：不在这只窗里 -2、句柄不合法 -1、控件自己不肯接 -3。 */
  if (moonui_native_focus_control(host, b1) != -2) {
    snprintf(d, sizeof(d), "控件在浮层里、窗口参数给宿主窗应返 -2，实际 %d",
             moonui_native_focus_control(host, b1));
    bad(name, d);
  }
  if (moonui_native_focus_control(pop, 0) != -1) {
    bad(name, "控件句柄为 0 应返 -1");
  }
  if (moonui_native_focus_control(pop, lab) != -3) {
    snprintf(d, sizeof(d), "Label 不肯接焦点应返 -3，实际 %d",
             moonui_native_focus_control(pop, lab));
    bad(name, d);
  }
  /* 拒绝之后读口不许换人：写口的回读判定顺带把这条路钉住。 */
  if (moonui_native_focused_control(pop) != b2) {
    snprintf(d, sizeof(d), "被拒之后读口变成 %p（应仍是 b2 %p）",
             (void *)(uintptr_t)moonui_native_focused_control(pop),
             (void *)(uintptr_t)b2);
    bad(name, d);
  }
  /* ⑤ 内容树上屏（T359 ② 收口）：show 之后浮层真映射、内容控件真 realize
   * 并分到尺寸——浮层走的是普通 Window 的内容树/重绘路径，这一条证的是
   * "不开第二棵树、复用现成机制"在 Linux 真窗上成立（此前只验了焦点写口
   * 会 present，没钉上屏与内容 realize）。 */
  moonui_native_window_show(pop);
  for (i = 0; i < 400; ++i) {
    if (gtk_widget_get_mapped(GTK_WIDGET(gw))) break;
    g_main_context_iteration(NULL, FALSE);
    g_usleep(5000);
  }
  if (!gtk_widget_get_mapped(GTK_WIDGET(gw))) {
    bad(name, "show 之后 2s 内浮层没映射");
  }
  /* 尺寸读回可能晚一拍：mapped 先于分配落地，再等几下（分配在下一帧）。 */
  for (i = 0; i < 20; ++i) {
    if (gtk_widget_get_width(GTK_WIDGET(gw)) > 0) break;
    g_main_context_iteration(NULL, FALSE);
    g_usleep(5000);
  }
  if (gtk_widget_get_width(GTK_WIDGET(gw)) <= 0 ||
      gtk_widget_get_height(GTK_WIDGET(gw)) <= 0) {
    bad(name, "浮层映射了但没有尺寸");
  }
  if (!gtk_widget_get_mapped(GTK_WIDGET((GtkWidget *)(uintptr_t)b1))) {
    bad(name, "浮层内容控件 b1 没 realize（内容树没走上屏路径）");
  }
  moonui_native_window_destroy(pop);
  moonui_native_window_destroy(host);
  finish(name, before);
}

/* P6-5c：七构造族（kinds 6..12）——**专属构造入口**（adapter.h 508-529），
 * 与 (kind,text) 通用工厂分开（那条会如实回 0，见 t_widget_new_kinds 的 absent 表）。
 * 这组真跑：造出来的真 GTK 类型、值/选项/选中/日期文本的往返、六条 on_* 的 kind
 * 护栏，以及 Slider 的 value-changed 派发与程序化改值不回声。 */
static void t_widget_p65c_controls(void) {
  const char *name = "P6-5c 七构造族：类型/值/选项/选中/日期文本/回调护栏（真 GTK4）";
  int before = g_fail;
  moonui_ptr sl, sp, pr, cb, ml, rd, dp;
  GtkWidget *w;
  char d[224];

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  sl = moonui_native_slider_new(0, 100);
  sp = moonui_native_spinbox_new(0, 100);
  pr = moonui_native_progress_new();
  cb = moonui_native_combobox_new();
  ml = moonui_native_multiline_new();
  rd = moonui_native_radio_new();
  dp = moonui_native_datepicker_new();
  if (sl == 0 || sp == 0 || pr == 0 || cb == 0 || ml == 0 || rd == 0 || dp == 0) {
    bad(name, "七构造族里有造不出来的");
    return;
  }

  /* ---- 构造出的真 GTK 类型（读 GTK 自己那份，不读实现存的 kind）---- */
  {
    struct { moonui_ptr h; const char *type; int kind; } T[] = {
      {sl, "GtkScale", 6},       {sp, "GtkSpinButton", 7},
      {pr, "GtkProgressBar", 8}, {cb, "GtkDropDown", 9},
      {ml, "GtkTextView", 10},   {rd, "GtkBox", 11},
      {dp, "GtkCalendar", 12},
    };
    int i;
    for (i = 0; i < 7; ++i) {
      w = (GtkWidget *)(uintptr_t)T[i].h;
      if (strcmp(G_OBJECT_TYPE_NAME(G_OBJECT(w)), T[i].type) != 0) {
        snprintf(d, sizeof(d), "kind %d 期望 %s，实际 %s", T[i].kind, T[i].type,
                 G_OBJECT_TYPE_NAME(G_OBJECT(w)));
        bad(name, d);
      }
    }
  }
  /* 范围非法的构造必须造不出（libui 同款约束）。 */
  if (moonui_native_slider_new(5, 5) != 0)
    bad(name, "slider_new(min>=max) 应返回 0");
  if (moonui_native_spinbox_new(9, 3) != 0)
    bad(name, "spinbox_new(min>=max) 应返回 0");

  /* ---- Slider：值往返 + 扩范围后仍可设值 ---- */
  w = (GtkWidget *)(uintptr_t)sl;
  moonui_native_widget_set_value(sl, 42);
  if (moonui_native_widget_value(sl) != 42)
    bad(name, "Slider set_value(42) 后 value() 不是 42");
  if (gtk_range_get_value(GTK_RANGE(w)) != 42.0)
    bad(name, "Slider 的 GTK range 值不是 42（没落到 GTK 上）");
  moonui_native_slider_set_range(sl, 0, 200);
  moonui_native_widget_set_value(sl, 150);
  if (moonui_native_widget_value(sl) != 150)
    bad(name, "Slider 扩范围后 set_value(150) 读回不对");

  /* ---- Spinbox：值往返 ---- */
  w = (GtkWidget *)(uintptr_t)sp;
  moonui_native_widget_set_value(sp, 7);
  if (moonui_native_widget_value(sp) != 7)
    bad(name, "Spinbox set_value(7) 后 value() 不是 7");
  if (gtk_spin_button_get_value_as_int(GTK_SPIN_BUTTON(w)) != 7)
    bad(name, "Spinbox 的 GTK 值不是 7");

  /* ---- Progress：0..100 落 fraction；-1 是不定哨兵（GTK 读不回，靠缓存）---- */
  w = (GtkWidget *)(uintptr_t)pr;
  moonui_native_widget_set_value(pr, 50);
  if (moonui_native_widget_value(pr) != 50)
    bad(name, "Progress set_value(50) 读回不是 50");
  {
    double f = gtk_progress_bar_get_fraction(GTK_PROGRESS_BAR(w));
    if (f < 0.49 || f > 0.51)
      bad(name, "Progress 50% 的 fraction 不在 0.5 附近");
  }
  moonui_native_widget_set_value(pr, -1);
  if (moonui_native_widget_value(pr) != -1)
    bad(name, "Progress set_value(-1) 的不定哨兵没缓存住");

  /* ---- ComboBox：append 三选项、选中往返、-1 无选中 ---- */
  moonui_native_widget_append_option(cb, "甲", 3);
  moonui_native_widget_append_option(cb, "乙", 3);
  moonui_native_widget_append_option(cb, "丙", 3);
  w = (GtkWidget *)(uintptr_t)cb;
  {
    GListModel *m = gtk_drop_down_get_model(GTK_DROP_DOWN(w));
    guint n = (m != NULL) ? g_list_model_get_n_items(m) : 0;
    if (n != 3u) {
      snprintf(d, sizeof(d), "ComboBox 应有 3 个选项，实际 %u", (unsigned)n);
      bad(name, d);
    }
  }
  /* 新建未 set_selected：ABI 是「没选中」→ -1。GtkDropDown 自己默认选 0，这条
   * 钉的正是 combo_has_sel 的跟踪，不是 GTK 的默认值。 */
  if (moonui_native_widget_selected(cb) != -1)
    bad(name, "新建 ComboBox 未选中时应报 -1（不能把 GTK 默认的 0 当选中）");
  moonui_native_widget_set_selected(cb, 2);
  if (moonui_native_widget_selected(cb) != 2)
    bad(name, "ComboBox set_selected(2) 后 selected() 不是 2");
  if (gtk_drop_down_get_selected(GTK_DROP_DOWN(w)) != 2u)
    bad(name, "ComboBox 的 GTK 选中项不是 2");
  moonui_native_widget_set_selected(cb, 0);
  if (moonui_native_widget_selected(cb) != 0)
    bad(name, "ComboBox set_selected(0) 后 selected() 不是 0");
  moonui_native_widget_set_selected(cb, -1);
  if (moonui_native_widget_selected(cb) != -1)
    bad(name, "ComboBox set_selected(-1) 后应报 -1（无选中）");

  /* ---- RadioButtons：append 三选项、选中互斥 ---- */
  moonui_native_widget_append_option(rd, "一", 3);
  moonui_native_widget_append_option(rd, "二", 3);
  moonui_native_widget_append_option(rd, "三", 3);
  if (moonui_native_widget_selected(rd) != -1)
    bad(name, "RadioButtons 未选中时应报 -1");
  moonui_native_widget_set_selected(rd, 1);
  if (moonui_native_widget_selected(rd) != 1)
    bad(name, "Radio set_selected(1) 后 selected() 不是 1");
  moonui_native_widget_set_selected(rd, 2);
  if (moonui_native_widget_selected(rd) != 2)
    bad(name, "Radio set_selected(2) 后 selected() 不是 2（互斥没生效？）");

  /* ---- MultilineEntry：多行文本往返（走 TEXT_VIEW 文案通道）---- */
  {
    const char *mt = "第一行\n第二行";
    GtkTextBuffer *buf;
    GtkTextIter a, b;
    char *got;
    moonui_native_widget_set_text(ml, mt, (int)strlen(mt));
    leaf_text_is(ml, mt, name, "多行文本往返");
    buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW((GtkWidget *)(uintptr_t)ml));
    gtk_text_buffer_get_bounds(buf, &a, &b);
    got = gtk_text_buffer_get_text(buf, &a, &b, FALSE);
    if (got == NULL || strcmp(got, mt) != 0)
      bad(name, "GtkTextView 的 buffer 文本不是多行原文");
    g_free(got);
  }

  /* ---- DatePicker：日期文本往返（时间靠 date_cache，日历只认日期）---- */
  {
    const char *dt = "2026-11-09 13:30:00";
    moonbit_bytes_t bb;
    char *got;
    if (moonui_native_datepicker_set_text(dp, dt, (int)strlen(dt)) != 0)
      bad(name, "datepicker_set_text 合法日期没返回 0");
    bb = moonui_native_datepicker_text(dp);
    got = dlg_bytes_dup(bb);
    if (got == NULL || strcmp(got, dt) != 0) {
      snprintf(d, sizeof(d), "日期文本往返丢了时间：实际 [%s]", got ? got : "(null)");
      bad(name, d);
    }
    free(got);
  }
  if (moonui_native_datepicker_set_text(dp, "not-a-date", 10) != -1)
    bad(name, "datepicker_set_text 非法格式应报 -1");
  if (moonui_native_datepicker_set_text(sl, "2026-11-09", 10) != -2)
    bad(name, "datepicker_set_text 用在非日期控件上应报 -2");

  /* ---- 六个 on_*：kind 护栏（对的 kind → 0，错的 kind → -1）---- */
  if (moonui_native_slider_on_changed(sl, leaf_cb_text, NULL) != 0)
    bad(name, "slider_on_changed 对 Slider 应返回 0");
  if (moonui_native_spinbox_on_changed(sp, leaf_cb_text, NULL) != 0)
    bad(name, "spinbox_on_changed 对 Spinbox 应返回 0");
  if (moonui_native_combobox_on_selected(cb, leaf_cb_text, NULL) != 0)
    bad(name, "combobox_on_selected 对 ComboBox 应返回 0");
  if (moonui_native_radio_on_selected(rd, leaf_cb_text, NULL) != 0)
    bad(name, "radio_on_selected 对 RadioButtons 应返回 0");
  if (moonui_native_multiline_on_changed(ml, leaf_cb_text, NULL) != 0)
    bad(name, "multiline_on_changed 对 MultilineEntry 应返回 0");
  if (moonui_native_datepicker_on_changed(dp, leaf_cb_text, NULL) != 0)
    bad(name, "datepicker_on_changed 对 DatePicker 应返回 0");
  if (moonui_native_slider_on_changed(sp, leaf_cb_text, NULL) != -1)
    bad(name, "slider_on_changed 套到 Spinbox 上应报 -1");
  if (moonui_native_datepicker_on_changed(sl, leaf_cb_text, NULL) != -1)
    bad(name, "datepicker_on_changed 套到 Slider 上应报 -1");
  if (moonui_native_multiline_on_changed(0, leaf_cb_text, NULL) != -1)
    bad(name, "multiline_on_changed 空句柄应报 -1");

  /* ---- Slider value-changed：真实信号派发 + 程序化改值不回声 ---- */
  g_leaf_texts = 0;
  w = (GtkWidget *)(uintptr_t)sl;
  moonui_native_widget_set_value(sl, 10); /* 程序化，inhibit 挡住：不回声 */
  if (g_leaf_texts != 0)
    bad(name, "程序化 set_value 回声成了 change");
  g_signal_emit_by_name(w, "value-changed");
  if (g_leaf_texts != 1)
    bad(name, "真实 value-changed 没派发到刚装的回调");

  moonui_native_widget_destroy(sl);
  moonui_native_widget_destroy(sp);
  moonui_native_widget_destroy(pr);
  moonui_native_widget_destroy(cb);
  moonui_native_widget_destroy(ml);
  moonui_native_widget_destroy(rd);
  moonui_native_widget_destroy(dp);
  finish(name, before);
}

/* T279：输入框家族 / Slider / Progress 的固定最小宽。
 *
 * 2026-11-15 Linux 真机探针量出来的缺口：空 GtkEntry 的 measure minimum 只有
 * 18px、GtkTextView 0×0；Core 的 Column 不给叶子铺交叉轴（fill_cross=false），
 * 照报就被压成一条竖缝。这里读的是 ABI 回读（GTK 真 measure 之上再垫固定宽）：
 * 宽必须 ≥ 120 逻辑点，高必须非 0（那一维仍来自 measure）。Label 是反例——
 * 固定宽只该落在这一族上，泛化到所有控件同样是 bug。
 *
 * 负控制：删掉 widgets_gtk.inc 的 `moonui_gtk_min_fixed_width` 分支，输入框
 * 那几条当场红（GtkEntry 18 < 120、GtkTextView 0）。 */
static void t_widget_min_width_family(void) {
  const char *name = "T279 输入框家族固定最小宽（真 GTK measure 之上）";
  int before = g_fail;
  struct { moonui_ptr h; int kind; const char *what; } T[7];
  moonui_ptr lab;
  int i, scale, mw, mh;
  int64_t mn;
  char d[224];

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  T[0].h = moonui_native_widget_new(2, "", 0);      T[0].kind = 2;  T[0].what = "TextInput";
  T[1].h = moonui_native_widget_new(4, "", 0);      T[1].kind = 4;  T[1].what = "PasswordInput";
  T[2].h = moonui_native_slider_new(0, 100);        T[2].kind = 6;  T[2].what = "Slider";
  T[3].h = moonui_native_spinbox_new(0, 100);       T[3].kind = 7;  T[3].what = "Spinbox";
  T[4].h = moonui_native_progress_new();            T[4].kind = 8;  T[4].what = "Progress";
  T[5].h = moonui_native_combobox_new();            T[5].kind = 9;  T[5].what = "ComboBox";
  T[6].h = moonui_native_multiline_new();           T[6].kind = 10; T[6].what = "MultilineEntry";
  lab = moonui_native_widget_new(0, "x", 1);

  for (i = 0; i < 7; ++i) {
    if (T[i].h == 0) {
      snprintf(d, sizeof(d), "kind %d（%s）造不出来", T[i].kind, T[i].what);
      bad(name, d);
      continue;
    }
    scale = moonui_native_widget_dpi(T[i].h) / 96;
    if (scale <= 0) scale = 1;
    mn = moonui_native_widget_minimum_size(T[i].h);
    mw = (int)((mn >> 32) & 0x7FFFFFFF);
    mh = (int)(mn & 0x7FFFFFFF);
    if (mw < 120 * scale) {
      snprintf(d, sizeof(d), "kind %d（%s）最小宽 %d，期望 ≥ %d（120 逻辑点）",
               T[i].kind, T[i].what, mw, 120 * scale);
      bad(name, d);
    }
    if (mh <= 0 && T[i].kind != 10) {
      /* GtkTextView 的纵向最小尺寸本来就是 0（它可被压扁），所以只对非多行
       * 控件要求 GTK measure 给出正高；T279 修的是宽这一维。 */
      snprintf(d, sizeof(d), "kind %d（%s）最小高 %d，期望取 GTK measure 的正值",
               T[i].kind, T[i].what, mh);
      bad(name, d);
    }
    moonui_native_widget_destroy(T[i].h);
  }

  /* 反例：Label 的宽来自文字度量，不该被固定宽盖掉。 */
  if (lab == 0) {
    bad(name, "Label 造不出来");
  } else {
    scale = moonui_native_widget_dpi(lab) / 96;
    if (scale <= 0) scale = 1;
    mn = moonui_native_widget_minimum_size(lab);
    mw = (int)((mn >> 32) & 0x7FFFFFFF);
    if (mw <= 0 || mw >= 120 * scale) {
      snprintf(d, sizeof(d), "Label 最小宽 %d 越界（应 > 0 且 < %d，固定宽被泛化了）",
               mw, 120 * scale);
      bad(name, d);
    }
    moonui_native_widget_destroy(lab);
  }
  finish(name, before);
}

/* P8：真窗判据（T235 收口的那一半）——**上屏之后**才成立的那几条。
 *
 * P6-5b 的焦点判据读的是**未上屏**窗口：能验「焦点按声明链移动」，验不了
 * 「上屏后 GTK 到底给了多大分配」「焦点在真窗上是否还读得到」「GTK 自己的
 * 遍历还走不走得通」。这一条把窗口 present 出去、泵到映射并画出第一帧，再量：
 *   ① mapped=1，窗口按 window_new 的请求拿到 320/scale × 240/scale **逻辑点**
 *      （T241 之后 ABI 请求是物理像素，GTK 分配按逻辑点算；1x 的 xvfb 仍是
 *       320×240，本机 2x 屏是 160×120，两者读回的客户区都该是 320×240）；
 *   ② 上屏前 widget_size 必须是 0、上屏后必须非 0（"还没有版面"与"版面出来了"
 *      两档，正是 adapter.h 那句「未排版时 GTK 量出 0，这不是错」的反面）；
 *   ③ 零内缩的 GtkLabel 报的尺寸**逐像素等于**请求值——这条钉住物理像素口径
 *      的往返（请求走 set_bounds 除 scale、读回走 widget_size 乘 scale）；
 *   ④ GTK 自己的 gtk_widget_child_focus 在真窗上把焦点从前一只挪到后一只、
 *      再挪回来，且 focused_control 每次读到的 owner 都对。
 *
 * **不用 gtk_test_widget_wait_for_draw**：它没有超时，窗口在这个环境里画不出来
 * 时会挂死整道闸——门禁卡死比少一条判据坏得多。这里换成有界泵（最多 2s）。
 *
 * 已知的、**不是**本适配器造成的偏差（4.24 / macOS 实测，纯 GTK 探针
 * /tmp/p8-probe4.c 不带适配器也能复现）：带主题内缩的控件（Button）上屏后
 * `gtk_widget_get_width` 报的是**内容盒**——请求 100×30 时它报 66×24，而
 * `gtk_widget_compute_bounds` 给的版面矩形是 100×34（34 = Adwaita 的
 * min-height）。所以 `widget_size` 对这类控件会小于版面矩形，与 mac / win 的
 * frame 口径不同；X11 上是否同样，要 CI 真跑一次才知道（TODO T235 P8 已记）。
 * 判据因此只钉「非 0」，不钉具体数值——那个数取决于主题内缩。
 */
static void t_p8_real_window(void) {
  const char *name = "P8 真窗：上屏/mapped/分配尺寸/widget_size 真值/GTK 自己的焦点遍历";
  int before = g_fail;
  moonui_ptr win, b1, b2, lab;
  GtkWidget *gw;
  char d[240];
  int scale, i;
  int64_t sz;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("p8-real", 7, 320, 240);
  b1 = moonui_native_widget_new(1, "a", 1);
  b2 = moonui_native_widget_new(1, "b", 1);
  lab = moonui_native_widget_new(0, "L", 1);
  if (win == 0 || b1 == 0 || b2 == 0 || lab == 0) {
    bad(name, "窗口或控件造不出来");
    return;
  }
  scale = moonui_native_window_dpi(win) / 96;
  if (scale < 1) scale = 1;
  moonui_native_control_attach(win, b1);
  moonui_native_control_attach(win, b2);
  moonui_native_control_attach(win, lab);
  /* 坐标与尺寸都是**物理像素**（ABI 口径），这里按实测 scale 换算成 20/60/100
   * 这些整数逻辑点，于是期望值也是整数。 */
  moonui_native_control_set_bounds(b1, 20 * scale, 20 * scale, 100 * scale, 30 * scale);
  moonui_native_control_set_bounds(b2, 20 * scale, 60 * scale, 100 * scale, 30 * scale);
  moonui_native_control_set_bounds(lab, 20 * scale, 100 * scale, 100 * scale, 30 * scale);
  gw = (GtkWidget *)(uintptr_t)win;

  /* ① 上屏前：GTK 自己确实没有版面（本机实测 `gtk_widget_get_width(lab)` = 0），
   * 但 ABI 的契约是"读控件尺寸"而不是"读 GTK 的分配"——未呈现时它退回
   * `set_bounds` 落下的那份账（`T362`：不退回的话 Core 的自绘面在 `show()`
   * 那一趟读回恒 0，`draw_custom` 的零尺寸守卫整帧跳过、画布永不建起，静止
   * 控件就永久空白）。所以期望值是刚设进去的 100×30 逻辑点 × scale。
   *
   * 这条判据原先钉的是 0（`T362` 之前的语义），是**过时的期望**而不是实现
   * 回退：2026-11-24 用真 GTK4 探针分别量了"GTK 的读数"与"ABI 的读数"才
   * 分清这两件事。负控制：把 `widgets_gtk.inc` 里那段 `has_bounds` 回退摘掉
   * → 这里读回 0x0，本条精确变红。 */
  sz = moonui_native_widget_size(lab);
  {
    long long want_w = 100LL * scale;
    long long want_h = 30LL * scale;
    long long got_w = (long long)(sz >> 32);
    long long got_h = (long long)(sz & 0xFFFFFFFFLL);
    if (got_w != want_w || got_h != want_h) {
      snprintf(d, sizeof(d),
               "未上屏时 widget_size 读回 %lldx%lld，期望 set_bounds 的账 "
               "%lldx%lld（T362 回退）",
               got_w, got_h, want_w, want_h);
      bad(name, d);
    }
  }

  moonui_native_window_show(win);
  for (i = 0; i < 400; ++i) {
    if (gtk_widget_get_mapped(gw) && gtk_widget_get_width(gw) > 0) break;
    g_main_context_iteration(NULL, FALSE);
    g_usleep(5000);
  }
  if (!gtk_widget_get_mapped(gw)) {
    bad(name, "present 之后 2s 内没映射（xvfb / 窗口管理器没起来？）");
    moonui_native_window_destroy(win);
    return;
  }
  /* ② T241：ABI 的请求是物理像素，GTK 的分配是逻辑点。window_new 按 display
   * scale 除过，所以 2x 屏上是 160x120 点，1x 的 xvfb 仍是 320x240。
   * (x + scale/2)/scale 是正数上的四舍五入，与实现里的 llround 同形。 */
  {
    int want_w = (320 + scale / 2) / scale;
    int want_h = (240 + scale / 2) / scale;
    if (gtk_widget_get_width(gw) != want_w ||
        gtk_widget_get_height(gw) != want_h) {
      snprintf(d, sizeof(d),
               "上屏后窗口分配 %dx%d 点，期望 %dx%d 点（scale=%d，物理请求 320x240）",
               gtk_widget_get_width(gw), gtk_widget_get_height(gw),
               want_w, want_h, scale);
      bad(name, d);
    }
  }
  /* 客户区尺寸走「上屏后读真实尺寸」那条分支，物理像素口径：客户区是窗口
   * 内容容器（overlay，窗口唯一 child）的尺寸——GTK4 的 window widget 把
   * CSD 标题栏也算在里头，content_size 报的是 overlay 那块（T297：以前报整窗
   * 320x240，实际客户区 320x201，Core 据此把 Scroll 视口量高 39px、滚不到底）。 */
  sz = moonui_native_window_content_size(win);
  {
    GtkWidget *child = gtk_window_get_child(GTK_WINDOW(gw));
    int cw = child ? gtk_widget_get_width(child) : 0;
    int ch = child ? gtk_widget_get_height(child) : 0;
    if ((sz >> 32) != cw * scale || (sz & 0xFFFFFFFFLL) != ch * scale) {
      snprintf(d, sizeof(d),
               "上屏后客户区 %lldx%lld，期望 %dx%d（overlay 物理像素）",
               (long long)(sz >> 32), (long long)(sz & 0xFFFFFFFFLL),
               cw * scale, ch * scale);
      bad(name, d);
    }
  }
  /* ③ Label 零内缩：尺寸必须逐像素等于请求值。 */
  sz = moonui_native_widget_size(lab);
  if ((sz >> 32) != 100 * scale || (sz & 0xFFFFFFFFLL) != 30 * scale) {
    snprintf(d, sizeof(d), "上屏后 Label %lldx%lld，期望 %dx%d（物理像素）",
             (long long)(sz >> 32), (long long)(sz & 0xFFFFFFFFLL),
             100 * scale, 30 * scale);
    bad(name, d);
  }
  /* Button 有主题内缩：只钉「不再是 0」。 */
  sz = moonui_native_widget_size(b1);
  if (sz == 0) bad(name, "Button 上屏后 widget_size 仍是 0（版面没落到控件上？）");
  if (g_fail == before) {
    printf("NOTE  P8 实测：scale=%d 窗口=%dx%d 点 Label=%lldx%lld Button=%lldx%lld（物理像素）\n",
           scale, gtk_widget_get_width(gw), gtk_widget_get_height(gw),
           (long long)(moonui_native_widget_size(lab) >> 32),
           (long long)(moonui_native_widget_size(lab) & 0xFFFFFFFFLL),
           (long long)(sz >> 32), (long long)(sz & 0xFFFFFFFFLL));
  }

  /* ④ 焦点：先按坐标摆到第一只 Button，再让 **GTK 自己**遍历（child_focus 就是
   * Tab 在 gtk_window 默认处理器里走的那条路），看 owner 读回对不对。 */
  if (moonui_native_focus_widget_in_window("p8-real", 7, 21 * scale, 21 * scale) != 0) {
    bad(name, "真窗上按坐标摆焦点没返回 0");
  } else if (moonui_native_focused_control(win) != b1) {
    bad(name, "真窗上摆完焦点，focused_control 不是第一只 Button");
  }
  if (!gtk_widget_child_focus(gw, GTK_DIR_TAB_FORWARD)) {
    bad(name, "GTK 自己的 child_focus 说没有下一个可聚焦控件");
  } else if (moonui_native_focused_control(win) != b2) {
    bad(name, "GTK 自己正向遍历之后焦点没落到第二只 Button");
  }
  if (!gtk_widget_child_focus(gw, GTK_DIR_TAB_BACKWARD)) {
    bad(name, "GTK 自己的 child_focus 反向说没有上一个可聚焦控件");
  } else if (moonui_native_focused_control(win) != b1) {
    bad(name, "GTK 自己反向遍历之后焦点没回到第一只 Button");
  }

  moonui_native_window_destroy(win);
  /* 销毁之后这一份窗口不再登记：焦点读 0（指针比对，不解引用已释放的槽）。 */
  if (moonui_native_focused_control(win) != 0) bad(name, "窗口销毁后还能读出焦点");
  finish(name, before);
}

/* =========================================================================
 * P6-6：窗口状态与尺寸下限（真 GTK4 对象层）
 *
 * 形态来自 2026-11-10 的 /tmp 探针（真 GTK 4.24.1 / GdkMacosDisplay）：
 * resizable、size_request、maximize+is_maximized、present+is_active 都真往返。
 * 但 unfullscreen 之后 is_fullscreen 恒 1（泵 1600 轮不回落），minimize /
 * unminimize 的 mapped / active 全不变，Quartz 侧还报 _gdk_macos_surface_*
 * 断言。所以本组**不碰** set_fullscreen / set_minimized 的状态生效：那两条
 * 只由 canvas-pixel-check.sh 的静态断言钉「函数体真的调了 GTK API」，状态
 * 红绿归 CI 的 4.6 / X11 + xvfb（xvfb 里要先起一个窗口管理器，否则 maximize
 * 请求没人兑现——见 ③ 的说明）。把本机恒 1 当绿正是本仓反复栽过的假绿。
 *
 * 所有断言读的都是 **GTK 原生对象**（gtk_window_get_resizable /
 * gtk_widget_get_size_request / gtk_window_is_maximized / gtk_window_is_active），
 * 不是我们自己那份账；ABI 的读回再与原生读数交叉核对。
 * ========================================================================= */

static void t_p66_state_roundtrip(void) {
  const char *name =
      "P6-6 窗口状态：resizable / min_size / maximized / state 真往返（读 GTK 原生对象）";
  int before = g_fail;
  moonui_ptr w;
  GtkWidget *gw;
  char d[256];
  int scale, i, mw = -1, mh = -1;
  int64_t sz;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  w = moonui_native_window_new("p66-state", 9, 320, 240);
  if (w == 0) {
    bad(name, "窗口造不出来");
    return;
  }
  gw = (GtkWidget *)(uintptr_t)w;
  scale = moonui_native_window_dpi(w) / 96;
  if (scale < 1) scale = 1;
  moonui_native_window_show(w);
  for (i = 0; i < 400; ++i) {
    if (gtk_widget_get_mapped(gw)) break;
    g_main_context_iteration(NULL, FALSE);
    g_usleep(5000);
  }
  if (!gtk_widget_get_mapped(gw)) {
    bad(name, "present 之后没映射（xvfb / 窗口管理器没起来？）");
    moonui_native_window_destroy(w);
    return;
  }

  /* ① resizable：读 GTK 对象，不是「setter 没报错」 */
  moonui_native_window_set_resizable(w, 0);
  if (gtk_window_get_resizable(GTK_WINDOW(gw)))
    bad(name, "set_resizable(0) 之后 GTK 仍说可缩放");
  moonui_native_window_set_resizable(w, 1);
  if (!gtk_window_get_resizable(GTK_WINDOW(gw)))
    bad(name, "set_resizable(1) 之后 GTK 仍说不可缩放");

  /* ② min_size：ABI 物理像素 → GTK 逻辑点 → 读回物理像素，两头都对才算数。
   * 清限制走契约的 0，GTK 侧必须回到 -1（探针实测 set(0,0) 会钳成 0x0）。 */
  moonui_native_window_set_min_size(w, 420 * scale, 260 * scale);
  gtk_widget_get_size_request(gw, &mw, &mh);
  if (mw != 420 || mh != 260) {
    snprintf(d, sizeof(d), "GTK size request 是 %dx%d 点，期望 420x260（scale=%d）",
             mw, mh, scale);
    bad(name, d);
  }
  sz = moonui_native_window_min_size(w);
  if ((sz >> 32) != 420 * scale || (sz & 0xFFFFFFFFLL) != 260 * scale) {
    snprintf(d, sizeof(d), "min_size 读回 %lldx%lld，期望 %dx%d（物理像素）",
             (long long)(sz >> 32), (long long)(sz & 0xFFFFFFFFLL),
             420 * scale, 260 * scale);
    bad(name, d);
  }
  moonui_native_window_set_min_size(w, 0, 0);
  gtk_widget_get_size_request(gw, &mw, &mh);
  if (mw != -1 || mh != -1) {
    snprintf(d, sizeof(d), "清限制后 GTK size request 是 %dx%d，期望 -1x-1", mw, mh);
    bad(name, d);
  }
  sz = moonui_native_window_min_size(w);
  if (sz != 0) bad(name, "清限制后 min_size 没回到打包的 (0,0)");

  /* ③ maximized → window_state 的 bit1（adapter.h:1931）。
   * bit0（minimized）在本机读不回，NOTE 里如实记，不拿它凑一条绿。
   *
   * 这一段的环境前提是「有一个窗口管理器」：X11 下 gtk_window_maximize 只是一次
   * 请求，真正置位 _NET_WM_STATE_MAXIMIZED_* 的是 WM。裸 xvfb 没有 WM，请求永远
   * 不兑现（2026-11-11 Linux CI 就是这么红的两条）。所以请求之后仍读不到最大化时
   * 这里不硬红，记 g_nowm 说明「这一段没验」，由 main 收尾在 CI 环境下升级成
   * FAIL——既不在本机裸 xvfb 上假红，也不让 CI 在 WM 没起来时假绿。 */
  moonui_native_window_set_maximized(w, 1);
  for (i = 0; i < 200; ++i) {
    if (gtk_window_is_maximized(GTK_WINDOW(gw))) break;
    g_main_context_iteration(NULL, FALSE);
    g_usleep(5000);
  }
  if (!gtk_window_is_maximized(GTK_WINDOW(gw))) {
    printf("NOTE  P6-6 最大化：请求之后 GTK 仍说没最大化——本机没有窗口管理器？这一段未验\n");
    g_nowm++;
  } else {
    if ((moonui_native_window_state(w) & 2) == 0)
      bad(name, "window_state 没读到 bit1（最大化）");
    moonui_native_window_set_maximized(w, 0);
    for (i = 0; i < 200; ++i) {
      if (!gtk_window_is_maximized(GTK_WINDOW(gw))) break;
      g_main_context_iteration(NULL, FALSE);
      g_usleep(5000);
    }
    if ((moonui_native_window_state(w) & 2) != 0)
      bad(name, "unmaximize 之后 window_state 的 bit1 没清");
  }
  if (g_fail == before) {
    printf("NOTE  P6-6 实测：scale=%d，bit0(minimized) 与 fullscreen 回落在本机读不回，归 CI 4.6/X11\n",
           scale);
  }
  moonui_native_window_destroy(w);
  finish(name, before);
}

/* 焦点 A/B 的「1/0」是**系统前台状态**，不是本片能保证的：T238 已经定性
 * 锁屏 / 前台 loginwindow 是唯一变量，应用不在前台时 gtk_window_is_active
 * 恒 0，硬断言 A=1 会让判据随桌面状态偶发红（2026-11-10 实测同一份代码
 * 一轮三条红、下一轮全绿）。所以这里只钉本片真正的契约：
 *   ① moonui_native_window_is_key 的读数与 GTK 原生 is_active **逐拍一致**
 *      （摘掉实现改成 return 0 / return 1 都会在某拍露馅）；
 *   ② 整组至少出现过一次 active=1，否则「ABI 恒 0」与「GTK 恒 0」也能
 *      一致，判据不可观测 → 如实 SKIP，不冒充绿；
 *   ③ 空句柄回 -1（不依赖前台，任何环境下都要验）。
 * A/B 的实际读数打进 NOTE，方便下次偶发时一眼看出是谁的状态。 */
static void t_p66_focus_key(void) {
  const char *name =
      "P6-6 焦点：window_is_key 与 GTK is_active 逐拍一致 + 空句柄回 -1";
  int before = g_fail;
  moonui_ptr a, b;
  GtkWidget *ga, *gb;
  char d[256];
  int ka, kb, ga_act, gb_act, saw_active = 0;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  /* ③ 与前台无关，先验。 */
  ka = moonui_native_window_is_key((moonui_ptr)0);
  if (ka != -1) {
    snprintf(d, sizeof(d), "空句柄回 %d，期望 -1", ka);
    bad(name, d);
  }

  a = moonui_native_window_new("p66-key-a", 9, 300, 180);
  b = moonui_native_window_new("p66-key-b", 9, 300, 180);
  if (a == 0 || b == 0) {
    bad(name, "两只窗口造不出来");
    return;
  }
  ga = (GtkWidget *)(uintptr_t)a;
  gb = (GtkWidget *)(uintptr_t)b;

  /* 未上屏的窗口在 GTK 里一定不是 active，ABI 必须跟着说 0。这一拍**不依赖
   * 应用是否在前台**，是焦点判据里唯一在无 WM / 后台也照样有牙齿的一步：
   * 恒返 1 的谎报在这里露馅。（恒返 0 的谎报读不出来——两窗都 0 时「一致」
   * 恒成立——那种谎报由静态断言⑥「函数体真调了 gtk_window_is_active」兜住，
   * 2026-11-10 的 c6 负控制实测就是⑥点名红的。） */
  ka = moonui_native_window_is_key(a);
  kb = moonui_native_window_is_key(b);
  if (ka != 0 || kb != 0) {
    snprintf(d, sizeof(d),
             "未上屏窗口 is_key(A)=%d is_key(B)=%d，期望都是 0（GTK 此时 active=%d/%d）",
             ka, kb, gtk_window_is_active(GTK_WINDOW(ga)),
             gtk_window_is_active(GTK_WINDOW(gb)));
    bad(name, d);
  }

#define P66_PUMP() do { int _j; for (_j = 0; _j < 200; ++_j) { \
    g_main_context_iteration(NULL, FALSE); g_usleep(5000); } } while (0)
#define P66_SNAP(tag) do { \
    ka = moonui_native_window_is_key(a); kb = moonui_native_window_is_key(b); \
    ga_act = gtk_window_is_active(GTK_WINDOW(ga)); \
    gb_act = gtk_window_is_active(GTK_WINDOW(gb)); \
    if (ka != (ga_act ? 1 : 0) || kb != (gb_act ? 1 : 0)) { \
      snprintf(d, sizeof(d), tag " 拍：is_key(A)=%d is_key(B)=%d 但 gtk_active(A)=%d gtk_active(B)=%d（逐拍不一致）", \
               ka, kb, ga_act, gb_act); \
      bad(name, d); \
    } \
    if (ga_act || gb_act) saw_active = 1; \
    printf("NOTE  P6-6 焦点 " tag "：is_key=%d/%d gtk_active=%d/%d mapped=%d/%d\n", \
           ka, kb, ga_act, gb_act, \
           gtk_widget_get_mapped(ga), gtk_widget_get_mapped(gb)); \
  } while (0)

  moonui_native_window_show(a); P66_PUMP(); P66_SNAP("present A");
  moonui_native_window_show(b); P66_PUMP(); P66_SNAP("present B");
  moonui_native_window_show(a); P66_PUMP(); P66_SNAP("present A again");
#undef P66_SNAP
#undef P66_PUMP

  moonui_native_window_destroy(a);
  moonui_native_window_destroy(b);
  if (!saw_active) {
    /* 应用不在前台（或 CI xvfb 没有 WM）：两窗 is_active 恒 0，一致性判据
     * 没有牙齿。按 T238 口径如实跳过，不加重试护栏、不把 SKIP 算成 PASS。 */
    skip(name, "应用不在前台，两窗 gtk_window_is_active 恒 0，焦点判据不可观测");
    return;
  }
  finish(name, before);
}

static void t_p66_request_close(void) {
  const char *name = "P6-6 关闭请求：命中回 0 / 找不到回 -2 / 参数错回 -1";
  int before = g_fail;
  moonui_ptr w;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  if (moonui_native_request_window_close("p66-none", 9) != -2)
    bad(name, "不存在的标题没回 -2");
  if (moonui_native_request_window_close(NULL, -1) != -1)
    bad(name, "负长度没回 -1");
  w = moonui_native_window_new("p66-close", 9, 300, 180);
  if (w == 0) {
    bad(name, "窗口造不出来");
    return;
  }
  if (moonui_native_request_window_close("p66-close", 9) != 0)
    bad(name, "命中标题没回 0");
  /* 没订阅 closing 时 close-request 返 FALSE，GTK 会自己销毁窗口；
   * 这里不能再 destroy 同一个句柄（重复销毁会崩）。 */
  finish(name, before);
}

/* =========================================================================
 * T235 P6-7：窗口几何口径（3 条真实现 + 12 条如实不接）
 *
 * 3 条 screen_* 的判据拿 **GDK 自己的 monitor 读数**对拍（不是读回我们
 * 缓存的账）：主屏 geometry × scale 对 screen_work_area；at_surface 那块屏
 * 对 window_screen_origin/size；另外钉「非 0 尺寸」——0 会让 Window::center
 * 把窗口堆到左上角，正是这组要防的回归。
 *
 * 12 条平台专属 ABI 只能钉兜底常量是否守约（GTK4 没有这些概念）：getter 与
 * 空操作 setter 一致、movable_probe 保留 -1、6 个 void 空操作不许破坏几何。
 * 「函数体到底有没有接」由 canvas-pixel-check.sh 的 P6-7 静态断言兜住。
 * ========================================================================= */

/* 主屏 monitor（列表首项）。transfer full：调用方负责 g_object_unref。 */
static GdkMonitor *p67_monitor0(void) {
  GdkDisplay *d = gdk_display_get_default();
  GListModel *mons;
  if (d == NULL) return NULL;
  mons = gdk_display_get_monitors(d);
  if (mons == NULL || g_list_model_get_n_items(mons) == 0) return NULL;
  return (GdkMonitor *)g_list_model_get_item(mons, 0);
}

static void t_p67_screen_geometry(void) {
  const char *name =
      "P6-7 屏幕几何：screen_work_area / window_screen_origin/size 与 GdkMonitor 读数一致且非 0";
  int before = g_fail;
  moonui_ptr w;
  GtkWidget *gw;
  GdkSurface *surf;
  GdkMonitor *m;
  GdkRectangle geo;
  int scale, i, full_ref = 0;
  int64_t sz, org;
  char d[256];

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  m = p67_monitor0();
  if (m == NULL) {
    skip(name, "GDK 没报出任何 monitor（无显示器）");
    return;
  }
  gdk_monitor_get_geometry(m, &geo);
  scale = gdk_monitor_get_scale_factor(m);
  g_object_unref(m);
  if (scale < 1) scale = 1;
  if (geo.width <= 0 || geo.height <= 0) {
    skip(name, "主屏 geometry 非正（无显示器）");
    return;
  }

  /* ① 主屏整屏尺寸：物理像素 = 逻辑点 × scale */
  sz = moonui_native_screen_work_area();
  if ((sz >> 32) != (int64_t)geo.width * scale ||
      (sz & 0xFFFFFFFFLL) != (int64_t)geo.height * scale) {
    snprintf(d, sizeof(d), "screen_work_area 是 %lldx%lld，期望 %dx%d（scale=%d）",
             (long long)(sz >> 32), (long long)(sz & 0xFFFFFFFFLL),
             geo.width * scale, geo.height * scale, scale);
    bad(name, d);
  }
  if ((sz >> 32) <= 0 || (sz & 0xFFFFFFFFLL) <= 0) {
    snprintf(d, sizeof(d), "screen_work_area 报 0 尺寸（%lldx%lld）",
             (long long)(sz >> 32), (long long)(sz & 0xFFFFFFFFLL));
    bad(name, d);
  }

  w = moonui_native_window_new("p67-geo", 9, 320, 240);
  if (w == 0) {
    bad(name, "窗口造不出来");
    finish(name, before);
    return;
  }
  gw = (GtkWidget *)(uintptr_t)w;
  moonui_native_window_show(w);
  for (i = 0; i < 400; ++i) {
    if (gtk_widget_get_mapped(gw)) break;
    g_main_context_iteration(NULL, FALSE);
    g_usleep(5000);
  }
  if (!gtk_widget_get_mapped(gw)) {
    bad(name, "present 之后没映射（xvfb / 窗口管理器没起来？）");
    moonui_native_window_destroy(w);
    finish(name, before);
    return;
  }

  /* ② 窗口所在那块屏：优先 at_surface（transfer none，不 unref）；GDK 没给
   * 出来时退回首屏（transfer full，要 unref）对拍并记 NOTE */
  surf = gtk_native_get_surface(GTK_NATIVE(gw));
  m = NULL;
  if (surf != NULL) {
    m = gdk_display_get_monitor_at_surface(gtk_widget_get_display(gw), surf);
  }
  if (m == NULL) {
    printf("NOTE  P6-7：GDK 未给出窗口所在 monitor，按首屏对拍 origin/size\n");
    m = p67_monitor0();
    full_ref = m != NULL;
  }
  if (m != NULL) {
    GdkRectangle wgeo;
    int wscale;
    gdk_monitor_get_geometry(m, &wgeo);
    wscale = gdk_monitor_get_scale_factor(m);
    if (wscale < 1) wscale = 1;
    org = moonui_native_window_screen_origin(w);
    if ((org >> 32) != (int64_t)wgeo.x * wscale ||
        (org & 0xFFFFFFFFLL) != (int64_t)wgeo.y * wscale) {
      snprintf(d, sizeof(d),
               "window_screen_origin 是 (%lld,%lld)，期望 (%d,%d)（scale=%d）",
               (long long)(org >> 32), (long long)(org & 0xFFFFFFFFLL),
               wgeo.x * wscale, wgeo.y * wscale, wscale);
      bad(name, d);
    }
    sz = moonui_native_window_screen_size(w);
    if ((sz >> 32) != (int64_t)wgeo.width * wscale ||
        (sz & 0xFFFFFFFFLL) != (int64_t)wgeo.height * wscale) {
      snprintf(d, sizeof(d),
               "window_screen_size 是 %lldx%lld，期望 %dx%d（scale=%d）",
               (long long)(sz >> 32), (long long)(sz & 0xFFFFFFFFLL),
               wgeo.width * wscale, wgeo.height * wscale, wscale);
      bad(name, d);
    }
    if ((sz >> 32) <= 0 || (sz & 0xFFFFFFFFLL) <= 0) {
      snprintf(d, sizeof(d), "window_screen_size 报 0 尺寸（%lldx%lld）",
               (long long)(sz >> 32), (long long)(sz & 0xFFFFFFFFLL));
      bad(name, d);
    }
    if (full_ref) g_object_unref(m); /* 只有首屏那一支是 transfer full */
  }

  /* ③ 空句柄走主屏兜底：不许回 0 尺寸，且与 work_area 同值 */
  org = moonui_native_window_screen_origin((moonui_ptr)0);
  sz = moonui_native_window_screen_size((moonui_ptr)0);
  if (org != 0 || sz != moonui_native_screen_work_area() || sz == 0) {
    snprintf(d, sizeof(d),
             "空句柄兜底不对：origin=%lld size=%lld work_area=%lld",
             (long long)org, (long long)sz,
             (long long)moonui_native_screen_work_area());
    bad(name, d);
  }

  moonui_native_window_destroy(w);
  if (g_fail == before) {
    printf("NOTE  P6-7 实测：scale=%d，主屏 geometry=%dx%d+%d+%d\n", scale,
           geo.width, geo.height, geo.x, geo.y);
  }
  finish(name, before);
}

static void t_p67_window_noop_contract(void) {
  const char *name =
      "P6-7 窗口口径：12 条平台专属 ABI 的兜底常量与空操作不破坏几何";
  int before = g_fail;
  moonui_ptr w;
  int64_t org0, sz0, org1, sz1;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  /* 空句柄的 -1 契约与前端状态无关，先验。 */
  if (moonui_native_window_movable_probe((moonui_ptr)0) != -1)
    bad(name, "movable_probe(空句柄) 没回 -1");

  w = moonui_native_window_new("p67-noop", 9, 240, 160);
  if (w == 0) {
    bad(name, "窗口造不出来");
    finish(name, before);
    return;
  }
  if (moonui_native_window_movable_probe(w) != 0)
    bad(name, "movable_probe(有效窗口) 没回 0");
  if (moonui_native_window_in_live_resize(w) != 0)
    bad(name, "in_live_resize 没恒 0");
  if (moonui_native_window_titlebar_style(w) != 0)
    bad(name, "titlebar_style 没恒 0");
  if (moonui_native_window_drag_band(w) != 0)
    bad(name, "drag_band 没恒 0");
  if (moonui_native_window_traffic_light_position(w) != 0)
    bad(name, "traffic_light_position 没恒 (0,0)");
  if (moonui_native_window_position(w) != 0)
    bad(name, "position 没恒 (0,0)（GTK4 无窗口位置读口）");

  /* 6 个 void 空操作 + set_position：全调一遍，几何读数不许变。 */
  org0 = moonui_native_window_screen_origin(w);
  sz0 = moonui_native_window_screen_size(w);
  if (org0 == 0 && sz0 == 0) bad(name, "几何读数全 0，后续不变判据不可观测");
  moonui_native_window_set_position(w, 120, 80);
  moonui_native_window_move_external(w, 40, 30);
  moonui_native_window_drag_step(w, 41, 31);
  moonui_native_window_set_titlebar_style(w, 7);
  moonui_native_window_set_drag_band(w, 24);
  moonui_native_window_set_traffic_light_position(w, 12, 16);
  org1 = moonui_native_window_screen_origin(w);
  sz1 = moonui_native_window_screen_size(w);
  if (org0 != org1 || sz0 != sz1)
    bad(name, "空操作之后 screen_origin/size 变了（不该动几何账）");
  if (moonui_native_window_titlebar_style(w) != 0)
    bad(name, "set_titlebar_style(7) 之后 getter 没保持 0（setter 是空操作）");

  moonui_native_window_destroy(w);
  finish(name, before);
}

/* T295：窗口圆角——GTK4 是真实现（给 window 节点下发 border-radius），
 * 不是空操作。验 set/get 往返 + 默认关 + 关掉回到默认。视觉（底角真透明）
 * 由 /tmp 探针 + 真机观感复验，这里钉 ABI 往返与 provider 挂上。 */
static void t_window_corner_radius_roundtrip(void) {
  const char *name = "T295：窗口圆角 set/get 往返（真 CSS provider 挂上）";
  int before = g_fail;
  moonui_ptr w;
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  /* 空句柄的 -1 契约与前端状态无关。 */
  if (moonui_native_window_corner_radius((moonui_ptr)0) != -1)
    bad(name, "corner_radius(空句柄) 没回 -1");
  w = moonui_native_window_new("t295-cr", 9, 240, 160);
  if (w == 0) {
    bad(name, "窗口造不出来");
    finish(name, before);
    return;
  }
  /* 默认关 = -1（MoonUI 不参与窗角，行为与系统一致）。 */
  if (moonui_native_window_corner_radius(w) != -1)
    bad(name, "默认不是 -1（关）");
  /* 设 12 逻辑像素（缩放 1 时物理也 12，千分比 12000），读回应一致。 */
  moonui_native_window_set_corner_radius(w, 12000);
  if (moonui_native_window_corner_radius(w) != 12000)
    bad(name, "set(12000) 之后 getter 没回 12000");
  /* 换一个半径再读回：provider 是 per-window 的，改半径不能叠旧 rule。 */
  moonui_native_window_set_corner_radius(w, 8000);
  if (moonui_native_window_corner_radius(w) != 8000)
    bad(name, "set(8000) 之后 getter 没回 8000");
  /* 关掉：回到 -1，窗口回到系统默认轮廓。 */
  moonui_native_window_set_corner_radius(w, -1);
  if (moonui_native_window_corner_radius(w) != -1)
    bad(name, "关掉之后 getter 没回 -1");
  moonui_native_window_destroy(w);
  finish(name, before);
}

/* P6-9：图像源两条——真 GdkTexture 解码 + GtkPicture 装上。
 * 这是全仓唯一能证明「4.6 的两个 GdkTexture 入口真把 PNG 解成纹理」的地方：
 * 假头闸（mock 第 18 组）只验账（返回码 / GError 释放 / 引用配平），解不出像素。
 * 像素尺寸写进判据，所以「纹理真的是这张图」不靠指针比对。 */
static void t_image_source(void) {
  const char *name = "图像源：set_path / set_data（真 GdkTexture 解码）";
  int before = g_fail;
  /* 一张 95 字节的合法 4×3 RGBA PNG（sips -g pixelWidth/Height 读得出 4×3）。 */
  static const unsigned char png43[] = {
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00,
      0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00,
      0x00, 0x03, 0x08, 0x06, 0x00, 0x00, 0x00, 0xB4, 0xF4, 0xAE, 0xC6,
      0x00, 0x00, 0x00, 0x26, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x15,
      0xC8, 0x31, 0x01, 0x00, 0x20, 0x00, 0xC3, 0xB0, 0xCA, 0x99, 0x9C,
      0xC9, 0xD9, 0x89, 0x73, 0x28, 0x47, 0x9E, 0x00, 0xE7, 0x46, 0xD5,
      0x04, 0x31, 0x54, 0x2D, 0x3F, 0x6A, 0xA8, 0x9A, 0x1E, 0x13, 0x41,
      0x16, 0xA5, 0xC3, 0x0F, 0xA4, 0x72, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  };
  char path[160];
  char badpath[160];
  FILE *f;
  moonui_ptr img, label;
  GtkWidget *w;
  GdkPaintable *p;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  img = moonui_native_widget_new(16, "", 0);
  label = moonui_native_widget_new(0, "x", 1);
  if (img == 0 || label == 0) {
    bad(name, "图像控件或对照控件造不出来");
    if (img != 0) moonui_native_widget_destroy(img);
    if (label != 0) moonui_native_widget_destroy(label);
    finish(name, before);
    return;
  }
  snprintf(path, sizeof(path), "/tmp/moonui-p69-%ld.png", (long)getpid());
  snprintf(badpath, sizeof(badpath), "/tmp/moonui-p69-%ld.txt", (long)getpid());
  f = fopen(path, "wb");
  if (f == NULL) {
    bad(name, "临时 PNG 写不出去（/tmp 不可写）");
  } else {
    size_t n = fwrite(png43, 1, sizeof(png43), f);
    fclose(f);
    if (n != sizeof(png43)) bad(name, "临时 PNG 没写完");
  }
  f = fopen(badpath, "wb");
  if (f != NULL) {
    fputs("not a png at all\n", f);
    fclose(f);
  }

  /* 文件源：真解码 → 纹理 4×3。 */
  if (moonui_native_image_set_path(img, path, (int)strlen(path)) != 0) {
    bad(name, "set_path(真 PNG) 没回 0");
  } else {
    w = (GtkWidget *)(uintptr_t)img;
    p = gtk_picture_get_paintable(GTK_PICTURE(w));
    if (p == NULL) {
      bad(name, "set_path 之后 paintable 是 NULL");
    } else if (!GDK_IS_TEXTURE(p)) {
      /* GdkTexture 是抽象基类，真身是 GdkMemoryTexture（或 GdkGLTexture），
       * 所以不能拿类型名跟 "GdkTexture" 比。 */
      char d[160];
      snprintf(d, sizeof(d), "set_path 装上的不是纹理，是 %s",
               G_OBJECT_TYPE_NAME(G_OBJECT(p)));
      bad(name, d);
    } else if (gdk_texture_get_width((GdkTexture *)p) != 4 ||
               gdk_texture_get_height((GdkTexture *)p) != 3) {
      char d[128];
      snprintf(d, sizeof(d), "纹理尺寸不是 4×3，实际 %d×%d",
               gdk_texture_get_width((GdkTexture *)p),
               gdk_texture_get_height((GdkTexture *)p));
      bad(name, d);
    }
  }
  /* 坏路径不动已装的那张图（整源替换只在成功时发生）。 */
  if (moonui_native_image_set_path(img, badpath, (int)strlen(badpath)) != -1)
    bad(name, "set_path(文本文件) 没回 -1");
  if (moonui_native_image_set_path(img, NULL, 0) != -1)
    bad(name, "set_path(NULL) 没回 -1");
  p = gtk_picture_get_paintable(GTK_PICTURE((GtkWidget *)(uintptr_t)img));
  if (p == NULL || gdk_texture_get_width((GdkTexture *)p) != 4)
    bad(name, "失败路径把已装好的图弄丢了");

  /* 数据源：同一份字节 → 0，纹理仍是 4×3（整源替换）。 */
  if (moonui_native_image_set_data(img, (const char *)png43,
                                   (int)sizeof(png43)) != 0) {
    bad(name, "set_data(真 PNG 字节) 没回 0");
  } else {
    p = gtk_picture_get_paintable(GTK_PICTURE((GtkWidget *)(uintptr_t)img));
    if (p == NULL || gdk_texture_get_width((GdkTexture *)p) != 4 ||
        gdk_texture_get_height((GdkTexture *)p) != 3)
      bad(name, "set_data 之后纹理不是 4×3");
  }
  if (moonui_native_image_set_data(img, "garbage!", 8) != -1)
    bad(name, "set_data(垃圾字节) 没回 -1");
  if (moonui_native_image_set_data(img, NULL, 4) != -1)
    bad(name, "set_data(NULL) 没回 -1");
  if (moonui_native_image_set_data(img, "x", 0) != -1)
    bad(name, "set_data(len 0) 没回 -1");

  /* kind 护栏：非图像控件 / 空句柄 → -2（不是 -1，也不是 0）。 */
  if (moonui_native_image_set_path(label, path, (int)strlen(path)) != -2)
    bad(name, "set_path(Label) 没回 -2");
  if (moonui_native_image_set_data(label, (const char *)png43, 8) != -2)
    bad(name, "set_data(Label) 没回 -2");
  if (moonui_native_image_set_path(0, path, (int)strlen(path)) != -2)
    bad(name, "set_path(0 句柄) 没回 -2");
  if (moonui_native_image_set_data(0, (const char *)png43, 8) != -2)
    bad(name, "set_data(0 句柄) 没回 -2");

  unlink(path);
  unlink(badpath);
  moonui_native_widget_destroy(img);
  moonui_native_widget_destroy(label);
  finish(name, before);
}

/* ---- T235 P6-15 / T252：图像探针读的是真 GtkPicture 的纹理尺寸 ----
 * mock 那侧（第 24 组）只证打包与三态分支；这里证"读口真的落在 GTK 装进去的
 * 那张 GdkTexture 上"。用与 P6-9 同一张 4×3 PNG，断言精确打包值。 */
static void t_image_probe(void) {
  const char *name = "image_probe 读真 GtkPicture 的纹理尺寸";
  int before = g_fail;
  static const unsigned char png43[] = {
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00,
      0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00,
      0x00, 0x03, 0x08, 0x06, 0x00, 0x00, 0x00, 0xB4, 0xF4, 0xAE, 0xC6,
      0x00, 0x00, 0x00, 0x26, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x15,
      0xC8, 0x31, 0x01, 0x00, 0x20, 0x00, 0xC3, 0xB0, 0xCA, 0x99, 0x9C,
      0xC9, 0xD9, 0x89, 0x73, 0x28, 0x47, 0x9E, 0x00, 0xE7, 0x46, 0xD5,
      0x04, 0x31, 0x54, 0x2D, 0x3F, 0x6A, 0xA8, 0x9A, 0x1E, 0x13, 0x41,
      0x16, 0xA5, 0xC3, 0x0F, 0xA4, 0x72, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  };
  moonui_ptr img, label;
  const long long want = 1 | (4LL << 8) | (3LL << 32);

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  img = moonui_native_widget_new(16, "", 0);
  label = moonui_native_widget_new(0, "x", 1);
  if (img == 0 || label == 0) {
    bad(name, "图像控件或对照控件造不出来");
    if (img != 0) moonui_native_widget_destroy(img);
    if (label != 0) moonui_native_widget_destroy(label);
    finish(name, before);
    return;
  }
  expect_ll(name, "还没装图", (long long)moonui_native_image_probe(img), 0);
  if (moonui_native_image_set_data(img, (const char *)png43,
                                   (int)sizeof(png43)) != 0) {
    bad(name, "set_data 装不进 4×3 PNG");
  } else {
    expect_ll(name, "4×3 纹理", (long long)moonui_native_image_probe(img), want);
  }
  expect_ll(name, "非图像控件", (long long)moonui_native_image_probe(label), -1);
  expect_ll(name, "空句柄", (long long)moonui_native_image_probe(0), -1);
  moonui_native_widget_destroy(img);
  moonui_native_widget_destroy(label);
  finish(name, before);
}

/* ---- P6-10：文件拖入（真 GdkFileList 驱动完整 "drop" 分发）----
 * 这里验的是假头构建验不到的那半：GtkDropTarget 的 "drop" 回调把 boxed
 * GdkFileList 里的 GFile 逐个取路径、按契约打包、再调进程级闭包。窗口用
 * moonui_native_window_new 真造（建窗即挂落点），但不进主循环、不上屏。 */
static int g_drop_events = 0;
static void drop_probe_closure(void *closure) {
  (void)closure;
  g_drop_events += 1;
}

static void t_file_drop(void) {
  const char *name = "文件拖入：GdkFileList → 快照 → 闭包";
  int before = g_fail;
  moonui_ptr win;
  GFile *files[2];
  GdkFileList *list;
  GdkFileList *empty;
  GValue v = G_VALUE_INIT;
  GValue v_null = G_VALUE_INIT;
  moonbit_bytes_t pack;
  const unsigned char *b;
  char p1[200];
  char p2[200];
  size_t n1, n2;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  win = moonui_native_window_new("moonui-p610", 4, 200, 120);
  if (win == 0) {
    bad(name, "窗口造不出来");
    moonui_native_terminate();
    return;
  }
  snprintf(p1, sizeof(p1), "/tmp/moonui-p610-%ld-a.txt", (long)getpid());
  snprintf(p2, sizeof(p2), "/tmp/moonui-p610-%ld-b.txt", (long)getpid());
  n1 = strlen(p1);
  n2 = strlen(p2);
  files[0] = g_file_new_for_path(p1);
  files[1] = g_file_new_for_path(p2);
  list = gdk_file_list_new_from_array(files, 2);
  g_value_init(&v, GDK_TYPE_FILE_LIST);
  g_value_set_boxed(&v, list);

  g_drop_events = 0;
  expect_rc(name, "on_file_drop", moonui_native_on_file_drop(drop_probe_closure, 0), 0);
  moonui_gtk_on_file_drop(NULL, &v, 0, 0, (gpointer)(uintptr_t)win);

  /* 快照：target 是接住拖入的那只窗口，闭包恰好响一声。 */
  if ((moonui_ptr)moonui_native_file_drop_target() != win)
    bad(name, "target 不是接住拖入的窗口");
  if (g_drop_events != 1) bad(name, "闭包没有恰好响一声");

  pack = moonui_native_file_drop_paths();
  b = (const unsigned char *)pack;
  /* 布局：i32 count, i32 len, 内容, i32 len, 内容。 */
  if (Moonbit_array_length(pack) != (int32_t)(4 + 4 + n1 + 4 + n2))
    bad(name, "paths 包长度与契约不符");
  if (b[0] != 2) bad(name, "count 字段不是 2");
  if (b[4] != (unsigned char)n1) bad(name, "第一条长度字段不对");
  if (memcmp(b + 8, p1, n1) != 0) bad(name, "第一条路径内容不对");
  if (memcmp(b + 8 + n1 + 4, p2, n2) != 0) bad(name, "第二条路径内容不对");

  /* 空文件列表：清空快照、不再产事件（拖的不是文件就不报）。
   * 注意 GTK 造不出真正的空 GdkFileList——new_from_array(NULL, 0) 与
   * new_from_list(NULL) 都回 NULL（4.24 实测），所以这一格实际走的是
   * "初始化过的 GValue 里放 NULL boxed"，与下面那格（未初始化）对照；
   * 实现里的 count <= 0 分支是防御，公开 API 到不了。 */
  empty = gdk_file_list_new_from_array(NULL, 0);
  g_value_set_boxed(&v, empty);
  moonui_gtk_on_file_drop(NULL, &v, 0, 0, (gpointer)(uintptr_t)win);
  if (moonui_native_file_drop_target() != 0) bad(name, "空列表没把 target 清 0");
  pack = moonui_native_file_drop_paths();
  if (Moonbit_array_length(pack) != 0) bad(name, "空列表读回不是空包");
  if (g_drop_events != 1) bad(name, "空列表不该再响闭包");

  /* boxed 值为 NULL（不是文件拖拽）：不崩、不产事件。 */
  g_value_init(&v_null, GDK_TYPE_FILE_LIST);
  moonui_gtk_on_file_drop(NULL, &v_null, 0, 0, (gpointer)(uintptr_t)win);
  if (moonui_native_file_drop_target() != 0) bad(name, "NULL boxed 弄脏了 target");
  if (g_drop_events != 1) bad(name, "NULL boxed 不该响闭包");

  /* 收窗要撤掉快照：先重新装上（target = 这只窗口），destroy 之后 target 归零，
   * 不再把已销毁的句柄交出去。 */
  g_value_set_boxed(&v, list);
  moonui_gtk_on_file_drop(NULL, &v, 0, 0, (gpointer)(uintptr_t)win);
  if ((moonui_ptr)moonui_native_file_drop_target() != win)
    bad(name, "收窗前没把 target 装回去");
  g_value_unset(&v_null);
  g_value_unset(&v);
  /* GdkFileList 是 **boxed**（GDK_TYPE_FILE_LIST 不是 GObject 子类），不能用
   * g_object_unref：那会打一条 `G_IS_OBJECT` 的 CRITICAL 且一个字节都不释放
   * （2026-11-11 在 mac / Linux 两份日志里各有两条，来源就是这里）。
   * empty 在上面那种造法下是 NULL，g_boxed_free 也吃不得 NULL。 */
  if (empty != NULL) g_boxed_free(GDK_TYPE_FILE_LIST, empty);
  g_boxed_free(GDK_TYPE_FILE_LIST, list);
  g_object_unref(files[0]);
  g_object_unref(files[1]);
  /* 摘掉回调再收窗：terminate 与收窗都不该对着已释放的闭包操作。 */
  moonui_native_on_file_drop(0, 0);
  moonui_native_window_destroy(win);
  if (moonui_native_file_drop_target() != 0) bad(name, "收窗后 target 没清 0");
  moonui_native_terminate();
  finish(name, before);
}

/* ---- P6-16 / T235 收口：拖入与拖拽落点两条探针读真账 ----
 * 补 T252 留下的最后两条留桩：
 *   ① file_drop_probe 的 bit1 读建窗时挂 GtkDropTarget 落下的 filedrop_attached
 *      账，bit0 读进程级监听闭包，bit2 恒 0（本平台没有替投路径）；
 *   ② drag_hit_probe 走真窗 gtk_widget_pick；未上屏时 pick 恒 NULL，按
 *      focus_gtk.inc 头注④退回 control_set_bounds 那份逻辑坐标账。
 * 窗口不上屏，所以两条在 mac 与 Linux 上都是同一份无头判据；真机 DnD 交接
 * 仍归 Linux 真窗口复验（本组只证"落点归属"这一层）。 */
static void t_drop_probes(void) {
  const char *name = "P6-16 拖入 / 拖拽落点探针读真账";
  int before = g_fail;
  moonui_ptr win, entry, pass, view, label;
  int scale;

  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  /* 进程级单槽先清空：上一组 t_file_drop 结束时已清，这里显式再清一次，
   * 让 bit0 的期望不依赖测试顺序。 */
  moonui_native_on_file_drop(0, 0);
  win = moonui_native_window_new("drop-probe", 10, 320, 240);
  if (win == 0) {
    bad(name, "窗口造不出来");
    moonui_native_terminate();
    return;
  }

  /* ① file_drop_probe：建窗即挂 file 落点（bit1=1），监听未装（bit0=0），
   *    没有替投（bit2=0）→ 2。 */
  expect_ll(name, "没装监听：2",
            (long long)moonui_native_file_drop_probe("drop-probe", 10), 2);
  expect_rc(name, "装监听", moonui_native_on_file_drop(drop_probe_closure, 0), 0);
  expect_ll(name, "装了监听：3",
            (long long)moonui_native_file_drop_probe("drop-probe", 10), 3);
  moonui_native_on_file_drop(0, 0);
  expect_ll(name, "摘掉监听回到 2",
            (long long)moonui_native_file_drop_probe("drop-probe", 10), 2);
  /* (ptr,len) 按长度截断：尾缀不该混进标题比对。 */
  expect_ll(name, "标题按长度截断",
            (long long)moonui_native_file_drop_probe("drop-probeZZZ", 10), 2);
  expect_ll(name, "不存在的窗口 -2",
            (long long)moonui_native_file_drop_probe("no-such-window", 14), -2);

  /* ② drag_hit_probe：编辑控件 1，非文本控件 / 空白 0，负坐标 -3，无窗 -2。 */
  entry = moonui_native_widget_new(2, "", 0);
  pass = moonui_native_widget_new(4, "", 0);
  view = moonui_native_multiline_new();
  label = moonui_native_widget_new(0, "L", 1);
  if (entry == 0 || pass == 0 || view == 0 || label == 0) {
    bad(name, "控件造不出来");
    moonui_native_window_destroy(win);
    moonui_native_terminate();
    finish(name, before);
    return;
  }
  moonui_native_control_attach(win, entry);
  moonui_native_control_attach(win, pass);
  moonui_native_control_attach(win, view);
  moonui_native_control_attach(win, label);
  /* 进参是物理像素，set_bounds 会除以缩放因子；探针再除回去。用 scale 的
   * 整数倍摆点，两种单位下命中关系一致（与 t_widget_bounds_origin 同法）。 */
  scale = moonui_native_widget_dpi(entry) / 96;
  if (scale <= 0) scale = 1;
  moonui_native_control_set_bounds(entry, 10 * scale, 10 * scale, 100 * scale,
                                   30 * scale);
  moonui_native_control_set_bounds(pass, 10 * scale, 50 * scale, 100 * scale,
                                   30 * scale);
  moonui_native_control_set_bounds(view, 10 * scale, 90 * scale, 100 * scale,
                                   30 * scale);
  moonui_native_control_set_bounds(label, 10 * scale, 130 * scale, 100 * scale,
                                   30 * scale);
  expect_ll(name, "Entry 落点 1",
            (long long)moonui_native_drag_hit_probe("drop-probe", 10, 20 * scale,
                                                    20 * scale), 1);
  expect_ll(name, "Password 落点 1",
            (long long)moonui_native_drag_hit_probe("drop-probe", 10, 20 * scale,
                                                    60 * scale), 1);
  expect_ll(name, "TextView 落点 1",
            (long long)moonui_native_drag_hit_probe("drop-probe", 10, 20 * scale,
                                                    100 * scale), 1);
  expect_ll(name, "Label 落点 0",
            (long long)moonui_native_drag_hit_probe("drop-probe", 10, 20 * scale,
                                                    140 * scale), 0);
  expect_ll(name, "空白落点 0",
            (long long)moonui_native_drag_hit_probe("drop-probe", 10, 300 * scale,
                                                    220 * scale), 0);
  expect_ll(name, "负坐标 -3",
            (long long)moonui_native_drag_hit_probe("drop-probe", 10, -1, 20), -3);
  expect_ll(name, "不存在的窗口 -2",
            (long long)moonui_native_drag_hit_probe("no-such-window", 14, 20, 20),
            -2);

  moonui_native_window_destroy(win);
  moonui_native_terminate();
  finish(name, before);
}

/* ---- P6-12：后台任务（真 pthread + 真 glib 默认主上下文）----
 * 这里验的是假头构建验不到的那半：落地真的排进 glib 的事件队列，由
 * g_main_context_iteration 取走——也就是 UI 线程每圈做的那一句。work 必须在
 * 另一条线程跑（否则"后台"是假的）；两支闭包各一份引用，各自执行点回收。 */
static int g_p612_work = 0;
static int g_p612_land = 0;
static int g_p612_work_on_main = -1;
static int g_p612_land_on_main = -1;
static pthread_t g_p612_main;
static void p612_work_cb(void *closure) {
  (void)closure;
  g_p612_work_on_main = pthread_equal(pthread_self(), g_p612_main) ? 1 : 0;
  g_p612_work++;
}
static void p612_land_cb(void *closure) {
  (void)closure;
  g_p612_land_on_main = pthread_equal(pthread_self(), g_p612_main) ? 1 : 0;
  g_p612_land++;
}

static void t_worker_run(void) {
  const char *name = "后台任务：worker 线程 + glib 主上下文落地";
  int before = g_fail;
  int i;

  g_worker_incref = 0;
  g_worker_decref = 0;
  g_p612_work = 0;
  g_p612_land = 0;
  g_p612_work_on_main = -1;
  g_p612_land_on_main = -1;
  g_p612_main = pthread_self();

  /* 四参数任一缺失：-1，且不拿引用、不起线程。 */
  if (moonui_native_worker_run(0, (void *)0x11, p612_land_cb, (void *)0x22) != -1 ||
      moonui_native_worker_run(p612_work_cb, 0, p612_land_cb, (void *)0x22) != -1 ||
      moonui_native_worker_run(p612_work_cb, (void *)0x11, 0, (void *)0x22) != -1 ||
      moonui_native_worker_run(p612_work_cb, (void *)0x11, p612_land_cb, 0) != -1) {
    bad(name, "四参数任一缺失没有回 -1");
    finish(name, before);
    return;
  }
  if (g_worker_incref != 0) bad(name, "缺参数也动了引用");

  expect_rc(name, "worker_run",
            moonui_native_worker_run(p612_work_cb, (void *)0x11, p612_land_cb,
                                     (void *)0x22),
            0);
  if (g_worker_incref != 2) bad(name, "起线程前没有拿住两份引用");
  /* 等 work 跑完并把落地排进默认主上下文。落地本身必须等下面那次泵。 */
  for (i = 0; i < 2000 && (g_p612_work == 0 || g_p612_land != 0); i++) {
    g_usleep(1000);
  }
  if (g_p612_work != 1) bad(name, "work 没跑或跑了不止一次");
  if (g_p612_work_on_main != 0) bad(name, "work 跑在主线程上（那就不是后台任务）");
  if (g_p612_land != 0) bad(name, "还没泵主循环，land 就先跑了");
  if (g_worker_decref != 1) bad(name, "work 返回后没有回收自己那份引用");
  /* 泵默认主上下文：真事件循环每圈做的同一句。 */
  for (i = 0; i < 2000 && g_p612_land == 0; i++) {
    g_main_context_iteration(NULL, FALSE);
    g_usleep(1000);
  }
  if (g_p612_land != 1) bad(name, "落地没跑或跑了不止一次");
  if (g_p612_land_on_main != 1) bad(name, "land 不在主线程（投递丢了线程归属）");
  if (g_worker_decref != 2) bad(name, "两份引用没有配平");
  finish(name, before);
}

/* ---- P6-14 / T251：输入法组合相位的旁听（真 GTK）----
 * 本组证的是接线与相位机：GtkEntry / GtkTextView 内部那份 GtkIMContext 用 4.0
 * 起公开的取口拿到（get_delegate → observe_controllers → key controller 的
 * get_im_context），再从外面 g_signal_emit_by_name 驱动 preedit 三相位。真输入法
 * （ibus / fcitx5）注入的组合串要 Linux 真机，那是 T251 的余项。 */

/* 复刻后端 attach 的取口，用来交叉验证"我们连的就是控件正在用的那份"。 */
static GtkIMContext *ime_ctx_of(GtkWidget *w) {
  GtkWidget *edit = w;
  GListModel *model;
  GtkIMContext *ctx = NULL;
  guint n, i;
  if (w == NULL) {
    return NULL;
  }
  if (GTK_IS_EDITABLE(w)) {
    GtkEditable *d = gtk_editable_get_delegate(GTK_EDITABLE(w));
    if (d != NULL) {
      edit = GTK_WIDGET(d);
    }
  }
  model = gtk_widget_observe_controllers(edit);
  if (model == NULL) {
    return NULL;
  }
  n = g_list_model_get_n_items(model);
  for (i = 0; i < n && ctx == NULL; ++i) {
    gpointer item = g_list_model_get_item(model, i);
    if (item != NULL) {
      if (GTK_IS_EVENT_CONTROLLER_KEY(item)) {
        ctx = gtk_event_controller_key_get_im_context(
            GTK_EVENT_CONTROLLER_KEY(item));
      }
      g_object_unref(item);
    }
  }
  g_object_unref(model);
  return ctx;
}

static void ime_count_cb(void *closure) { ++(*(int *)closure); }

static void t_ime_preedit(void) {
  const char *nm = "P6-14 输入法组合：GTK4 旁听 IM context 的 preedit 三相位";
  int before = g_fail;
  moonui_ptr h;
  GtkWidget *w;
  GtkIMContext *ctx;
  moonui_ptr mh;
  GtkIMContext *mctx;
  int calls = 0;
  moonbit_bytes_t text;

  if (moonui_native_init() != 0) {
    skip(nm, "gtk_init 失败（无显示器）");
    return;
  }

  h = moonui_native_widget_new(2, "", 0);
  if (h == 0) {
    bad(nm, "单行文本控件造不出来");
    finish(nm, before);
    return;
  }
  w = (GtkWidget *)(uintptr_t)h;
  ctx = ime_ctx_of(w);
  if (ctx == NULL) {
    bad(nm, "单行控件取不到内部 GtkIMContext（4.0 的旁听取口断了）");
    moonui_native_widget_destroy(h);
    finish(nm, before);
    return;
  }
  expect_rc(nm, "on_ime 装上计数闭包", moonui_native_on_ime(ime_count_cb, &calls), 0);

  /* 开始：相位 0、target 是这只控件、不带串。 */
  g_signal_emit_by_name(ctx, "preedit-start");
  expect_ll(nm, "start 通知 1 次", calls, 1);
  expect_ll(nm, "start 的 target 是这只控件", (long long)moonui_native_ime_target(),
            (long long)h);
  expect_ll(nm, "start 相位 0", moonui_native_ime_phase(), 0);
  text = moonui_native_ime_text();
  expect_ll(nm, "start 的不带串", text == NULL ? -1 : (long long)Moonbit_array_length(text), 0);

  /* 没有真输入法时 changed 读到空串：按结束处理（相位 2，不带串）。 */
  g_signal_emit_by_name(ctx, "preedit-changed");
  expect_ll(nm, "空串 changed 通知 1 次", calls, 2);
  expect_ll(nm, "空串 changed 相位 2", moonui_native_ime_phase(), 2);
  text = moonui_native_ime_text();
  expect_ll(nm, "结束时不带串", text == NULL ? -1 : (long long)Moonbit_array_length(text), 0);

  /* 开始 → 结束：各一次。 */
  g_signal_emit_by_name(ctx, "preedit-start");
  g_signal_emit_by_name(ctx, "preedit-end");
  expect_ll(nm, "start + end 各通知一次", calls, 4);
  expect_ll(nm, "end 后相位 2", moonui_native_ime_phase(), 2);

  /* 组合中销毁控件：快照跟着清掉，且销毁本身不再发通知。 */
  g_signal_emit_by_name(ctx, "preedit-start");
  moonui_native_widget_destroy(h);
  expect_ll(nm, "销毁不再通知", calls, 5);
  expect_ll(nm, "销毁后 target 归 0", (long long)moonui_native_ime_target(), 0);
  expect_ll(nm, "销毁后相位归 0", moonui_native_ime_phase(), 0);

  /* 多行：IM context 就在 GtkTextView 自己身上（delegate 为 NULL 那条分支）。 */
  mh = moonui_native_multiline_new();
  if (mh == 0) {
    bad(nm, "多行文本控件造不出来");
  } else {
    mctx = ime_ctx_of((GtkWidget *)(uintptr_t)mh);
    if (mctx == NULL) {
      bad(nm, "多行控件取不到自己的 GtkIMContext");
    } else {
      g_signal_emit_by_name(mctx, "preedit-start");
      expect_ll(nm, "多行 start 通知一次", calls, 6);
      expect_ll(nm, "多行 target 是它自己", (long long)moonui_native_ime_target(),
                (long long)mh);
      expect_ll(nm, "多行 start 相位 0", moonui_native_ime_phase(), 0);
      g_signal_emit_by_name(mctx, "preedit-end");
      expect_ll(nm, "多行 end 通知一次", calls, 7);
    }
    moonui_native_widget_destroy(mh);
  }

  moonui_native_on_ime(NULL, NULL);
  expect_ll(nm, "清账后 target 归 0", (long long)moonui_native_ime_target(), 0);
  finish(nm, before);
}

/* ---- T306：MPRIS 媒体键与「正在播放」（真 GDBus）----
 *
 * 两条判据：
 *   t_mpris_local  不碰总线也能跑的那半——未初始化 -2、没装回调 media_probe -1、
 *                  装后探针码经 g_idle_add 回流（0/1/2）、闭包引用配平。mac 上
 *                  没有 dbus-daemon 也照跑（dispatch 是本地 idle，不依赖总线）。
 *   t_mpris_dbus   真会话总线上的往返——占名、第二只连接发 PlayPause/Next/Previous
 *                  收到码、GetAll 读 Metadata/PlaybackStatus/Position、
 *                  PropertiesChanged 真发、Play 回 NOT_SUPPORTED、terminate 释名。
 *                  没有 session bus 时 SKIP（CI 自起私有 dbus-daemon，见 check 脚本）。
 *
 * 线程纪律的判据形态：GDBus 的方法 handler 与客户端异步回包都在主循环派发，所以
 * 这里用「异步 call + 泵主循环到回包」驱动两侧，不开第二线程（开线程反而要把
 * 回调计数跨线程同步，徒增竞态）。方法调用立即返回空元组，MoonBit 闭包经
 * g_idle_add 投一拍才调——发完方法再泵几下 idle 才读得到码（与 mac 半同一条）。 */
#define MPRIS_PATH "/org/mpris/MediaPlayer2"
#define MPRIS_IFACE "org.mpris.MediaPlayer2"
#define MPRIS_PLAYER "org.mpris.MediaPlayer2.Player"
#define MPRIS_BUSNAME "org.mpris.MediaPlayer2.lunamusic"

static int g_mpris_code = -1;
static int g_mpris_calls = 0;
static void on_mpris(void *closure, int code) {
  (void)closure;
  g_mpris_code = code;
  ++g_mpris_calls;
}

/* 把默认上下文的 ready source 泵干（最多 200 轮，非阻塞）。
 *
 * 原来是固定 10 次 `g_main_context_iteration(NULL, FALSE)`——**脆**：这 10 次
 * 可能全被前面各组剩下的 pending source 吃掉（GTK 的 eventfd、worker 的 idle、
 * 上一组没排完的 timeout），`moonui_native_media_probe` 投的那条 idle 一次都
 * 没轮到，判据就报「码没回流」。证据是同一份代码的轮次差：2026-11-24 的
 * run7 红这两条、run8/run9 全绿；2026-11-25 连跑两次又是红——不是实现回归，
 * 是"泵几次"这个魔法数字在不同前序状态下不够用。
 *
 * 现在以 `g_main_context_pending()` 为准：还有 ready 的 source 就继续泵，
 * 排空即停。idle source 本身算 pending，所以 dispatch 一投就能被捞到；上限
 * 200 轮只是防"每轮都有新事件"的死循环（非阻塞 iteration 不会挂住）。
 *
 * 负控制：把函数体改成空（一次都不泵）→ 本条判据的「码 0/1/2 回流」与
 * 「闭包真被调三次」全红，证明判据仍然看得见"根本没送到"，不是被这轮改动
 * 弄钝了。 */
static void mpris_settle(void) {
  int i;
  for (i = 0; i < 200; ++i) {
    if (!g_main_context_pending(NULL)) {
      break;
    }
    g_main_context_iteration(NULL, FALSE);
  }
}

typedef struct MprisCall {
  GVariant *ret;
  GError *err;
  gboolean done;
} MprisCall;

static void mpris_call_cb(GObject *src, GAsyncResult *res, gpointer u) {
  MprisCall *c = (MprisCall *)u;
  c->ret = g_dbus_connection_call_finish(G_DBUS_CONNECTION(src), res, &c->err);
  c->done = TRUE;
}

/* 异步发一条 D-Bus 方法调用，泵主循环到回包。返回结果变体（调用方 unref），
 * 出错时返回 NULL 并把 GError 写到 *err（调用方 free）。reply_type 为 NULL 时
 * 不校验回包类型。两侧（客户端回包 + 服务端 handler）都在主循环里推进。 */
static GVariant *mpris_call(GDBusConnection *conn, const char *bus,
                            const char *path, const char *iface,
                            const char *method, GVariant *params,
                            const char *reply_type, GError **err) {
  MprisCall c;
  c.ret = NULL;
  c.err = NULL;
  c.done = FALSE;
  g_dbus_connection_call(conn, bus, path, iface, method, params,
                         reply_type != NULL ? G_VARIANT_TYPE(reply_type) : NULL,
                         G_DBUS_CALL_FLAGS_NONE, -1, NULL, mpris_call_cb, &c);
  while (!c.done) {
    g_main_context_iteration(NULL, TRUE);
  }
  if (err != NULL) {
    *err = c.err;
  } else if (c.err != NULL) {
    g_error_free(c.err);
  }
  return c.ret;
}

/* NameHasOwner：泵到回包，返回 0/1（出错当 0）。 */
static int mpris_name_owned(GDBusConnection *conn, const char *bus) {
  GVariant *r = mpris_call(conn, "org.freedesktop.DBus", "/org/freedesktop/DBus",
                           "org.freedesktop.DBus", "NameHasOwner",
                           g_variant_new("(s)", bus), "(b)", NULL);
  gboolean owned = FALSE;
  if (r != NULL) {
    g_variant_get(r, "(b)", &owned);
    g_variant_unref(r);
  }
  return owned ? 1 : 0;
}

/* 从 a{sv} 里取一个字符串属性（取不到回 NULL，调用方 free）。 */
static char *mpris_dict_str(GVariant *dict, const char *key) {
  GVariant *v = g_variant_lookup_value(dict, key, G_VARIANT_TYPE_STRING);
  char *s = NULL;
  if (v != NULL) {
    s = g_strdup(g_variant_get_string(v, NULL));
    g_variant_unref(v);
  }
  return s;
}

static void t_mpris_local(void) {
  const char *name = "media_keys_set / media_probe：本地码回流 + 闭包引用配平（T306）";
  int before = g_fail;
  char cl1;
  char cl2;
  int inc0;
  int dec0;
  /* 先 terminate 造一个「未初始化」的干净起点（没初始化过时 terminate 是空操作），
   * 于是 -2 这两条能确定性钉住，不依赖前面各组把 inited 留成什么。 */
  moonui_native_terminate();
  expect_rc(name, "未初始化 media_keys_set",
            moonui_native_media_keys_set(on_mpris, &cl1), -2);
  expect_rc(name, "未初始化 now_playing_set",
            moonui_native_now_playing_set("t", 1, "a", 1, 0, 0, 1), -2);
  expect_rc(name, "没装回调 media_probe", moonui_native_media_probe(0), -1);
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  inc0 = g_worker_incref;
  dec0 = g_worker_decref;
  g_mpris_calls = 0;
  g_mpris_code = -1;
  expect_rc(name, "装媒体键回调", moonui_native_media_keys_set(on_mpris, &cl1), 0);
  expect_ll(name, "装时 incref 一次", g_worker_incref - inc0, 1);
  expect_ll(name, "首次装不退旧引用", g_worker_decref - dec0, 0);
  expect_rc(name, "换回调", moonui_native_media_keys_set(on_mpris, &cl2), 0);
  expect_ll(name, "换回调再 incref", g_worker_incref - inc0, 2);
  expect_ll(name, "换回调退旧引用", g_worker_decref - dec0, 1);
  /* 探针码经 idle 回流：0/1/2 三档都要真调到闭包（不是只返回 0）。 */
  expect_rc(name, "media_probe(0)", moonui_native_media_probe(0), 0);
  mpris_settle();
  expect_ll(name, "码 0 回流", g_mpris_code, 0);
  expect_rc(name, "media_probe(1)", moonui_native_media_probe(1), 0);
  mpris_settle();
  expect_ll(name, "码 1 回流", g_mpris_code, 1);
  expect_rc(name, "media_probe(2)", moonui_native_media_probe(2), 0);
  mpris_settle();
  expect_ll(name, "码 2 回流", g_mpris_code, 2);
  expect_ll(name, "闭包真被调三次", g_mpris_calls, 3);
  /* terminate 经收尾钩子退掉当前闭包（cl2），引用配平收口。 */
  moonui_native_terminate();
  expect_ll(name, "terminate 退当前闭包", g_worker_decref - dec0, 2);
  expect_ll(name, "terminate 不再 incref", g_worker_incref - inc0, 2);
  expect_rc(name, "撤后 media_probe 复归 -1", moonui_native_media_probe(0), -1);
  finish(name, before);
}

/* PropertiesChanged 旁听：记下次数与最近一次的 PlaybackStatus。 */
static int g_mpris_changed = 0;
static char g_mpris_changed_status[32];
static void on_mpris_props_changed(GDBusConnection *conn, const gchar *sender,
                                   const gchar *path, const gchar *iface,
                                   const gchar *signal, GVariant *params,
                                   gpointer u) {
  GVariant *dict = NULL;
  GVariant *sv;
  (void)conn; (void)sender; (void)path; (void)iface; (void)signal; (void)u;
  ++g_mpris_changed;
  g_variant_get(params, "(&s@a{sv}^as)", NULL, &dict, NULL);
  if (dict != NULL) {
    sv = g_variant_lookup_value(dict, "PlaybackStatus", G_VARIANT_TYPE_STRING);
    if (sv != NULL) {
      g_strlcpy(g_mpris_changed_status, g_variant_get_string(sv, NULL),
                sizeof(g_mpris_changed_status));
      g_variant_unref(sv);
    }
    g_variant_unref(dict);
  }
}

/* 读 Player 接口整份属性（GetAll），回 a{sv}（调用方 unref）；失败回 NULL。 */
static GVariant *mpris_player_all(GDBusConnection *conn) {
  GVariant *r = mpris_call(conn, MPRIS_BUSNAME, MPRIS_PATH,
                           "org.freedesktop.DBus.Properties", "GetAll",
                           g_variant_new("(s)", MPRIS_PLAYER), "(a{sv})", NULL);
  GVariant *dict = NULL;
  if (r != NULL) {
    g_variant_get(r, "(@a{sv})", &dict);
    g_variant_unref(r);
  }
  return dict;
}

static void t_mpris_dbus(void) {
  const char *name = "MPRIS 真总线往返：占名 / 三命令 / 元数据 / 信号 / 释名（T306）";
  int before = g_fail;
  GDBusConnection *conn;
  GError *err = NULL;
  GVariant *dict;
  GVariant *meta;
  GVariant *r;
  char *s;
  char mcl;
  guint sub;
  int owned;
  int i;
  int64_t len;
  conn = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
  if (conn == NULL) {
    if (err != NULL) {
      g_error_free(err);
    }
    g_nodbus++;
    skip(name, "无会话总线（dbus-daemon 未起；CI 自起私有总线）");
    return;
  }
  if (moonui_native_init() != 0) {
    g_object_unref(conn);
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  /* prgname 决定总线名后缀与 Identity；定成 lunamusic，总线名于是确定。 */
  g_set_prgname("lunamusic");
  g_mpris_changed = 0;
  g_mpris_changed_status[0] = '\0';
  g_mpris_calls = 0;
  g_mpris_code = -1;
  sub = g_dbus_connection_signal_subscribe(
      conn, MPRIS_BUSNAME, "org.freedesktop.DBus.Properties", "PropertiesChanged",
      MPRIS_PATH, NULL, G_DBUS_SIGNAL_FLAGS_NONE, on_mpris_props_changed, NULL, NULL);
  expect_rc(name, "装媒体键回调", moonui_native_media_keys_set(on_mpris, &mcl), 0);
  /* 占名是异步的：泵到 NameHasOwner 为真（每次 NameHasOwner 调用本身就泵主循环）。 */
  owned = 0;
  for (i = 0; i < 100 && !owned; ++i) {
    owned = mpris_name_owned(conn, MPRIS_BUSNAME);
  }
  expect_ll(name, "占住 org.mpris.MediaPlayer2.lunamusic", owned, 1);
  if (!owned) {
    /* 占不住后面全是空打，直接收口（已经记了一条 FAIL）。 */
    g_dbus_connection_signal_unsubscribe(conn, sub);
    moonui_native_terminate();
    g_object_unref(conn);
    finish(name, before);
    return;
  }
  /* 第二只连接（这里复用同一只 session 连接，经总线回路）发三命令，码要回流。 */
  r = mpris_call(conn, MPRIS_BUSNAME, MPRIS_PATH, MPRIS_PLAYER, "PlayPause",
                 NULL, NULL, &err);
  if (r != NULL) g_variant_unref(r);
  if (err != NULL) { bad(name, "PlayPause 回错误"); g_error_free(err); err = NULL; }
  mpris_settle();
  expect_ll(name, "PlayPause → 码 0", g_mpris_code, 0);
  r = mpris_call(conn, MPRIS_BUSNAME, MPRIS_PATH, MPRIS_PLAYER, "Next",
                 NULL, NULL, &err);
  if (r != NULL) g_variant_unref(r);
  if (err != NULL) { bad(name, "Next 回错误"); g_error_free(err); err = NULL; }
  mpris_settle();
  expect_ll(name, "Next → 码 1", g_mpris_code, 1);
  r = mpris_call(conn, MPRIS_BUSNAME, MPRIS_PATH, MPRIS_PLAYER, "Previous",
                 NULL, NULL, &err);
  if (r != NULL) g_variant_unref(r);
  if (err != NULL) { bad(name, "Previous 回错误"); g_error_free(err); err = NULL; }
  mpris_settle();
  expect_ll(name, "Previous → 码 2", g_mpris_code, 2);
  expect_ll(name, "三命令各调一次闭包", g_mpris_calls, 3);
  /* 负向：契约只有三命令，Play 不许拿 toggle 冒充，要回 NOT_SUPPORTED。 */
  r = mpris_call(conn, MPRIS_BUSNAME, MPRIS_PATH, MPRIS_PLAYER, "Play",
                 NULL, NULL, &err);
  if (r != NULL) g_variant_unref(r);
  if (err == NULL) {
    bad(name, "Play 应当回 NOT_SUPPORTED，却成功了");
  } else {
    if (!g_error_matches(err, G_DBUS_ERROR, G_DBUS_ERROR_NOT_SUPPORTED)) {
      bad(name, "Play 回的不是 NOT_SUPPORTED");
    }
    g_error_free(err);
    err = NULL;
  }
  /* 推一首「正在播放」：title/artist/时长/位置都要按 MPRIS 口径落到属性上。 */
  g_mpris_changed = 0;
  expect_rc(name, "now_playing_set 推曲",
            moonui_native_now_playing_set("Song", 4, "Artist", 6, 1500, 200000, 1), 0);
  mpris_settle();
  dict = mpris_player_all(conn);
  if (dict == NULL) {
    bad(name, "GetAll(Player) 读不回");
  } else {
    s = mpris_dict_str(dict, "PlaybackStatus");
    if (s == NULL || strcmp(s, "Playing") != 0) {
      bad(name, "PlaybackStatus 不是 Playing");
    }
    free(s);
    /* Position 以微秒计：1500ms → 1500000µs（负向对照：不是 1500）。 */
    {
      GVariant *pos = g_variant_lookup_value(dict, "Position", G_VARIANT_TYPE_INT64);
      if (pos == NULL) {
        bad(name, "Metadata 外没有 Position 属性");
      } else {
        expect_ll(name, "Position 是微秒", (long long)g_variant_get_int64(pos), 1500000);
        g_variant_unref(pos);
      }
    }
    meta = g_variant_lookup_value(dict, "Metadata", G_VARIANT_TYPE("a{sv}"));
    if (meta == NULL) {
      bad(name, "没有 Metadata 属性");
    } else {
      GVariant *v;
      s = mpris_dict_str(meta, "xesam:title");
      if (s == NULL || strcmp(s, "Song") != 0) {
        bad(name, "xesam:title 不是 Song");
      }
      free(s);
      /* artist 必须是 as（字符串数组），不是 s——桌面按数组读。 */
      v = g_variant_lookup_value(meta, "xesam:artist", G_VARIANT_TYPE("as"));
      if (v == NULL) {
        bad(name, "xesam:artist 不是 as 数组");
      } else {
        gsize n = 0;
        const gchar **arr = g_variant_get_strv(v, &n);
        if (n != 1 || strcmp(arr[0], "Artist") != 0) {
          bad(name, "xesam:artist 内容不是 [Artist]");
        }
        g_free(arr);
        g_variant_unref(v);
      }
      /* mpris:length 以微秒计：200000ms → 200000000µs。 */
      v = g_variant_lookup_value(meta, "mpris:length", G_VARIANT_TYPE_INT64);
      if (v == NULL) {
        bad(name, "没有 mpris:length");
      } else {
        len = g_variant_get_int64(v);
        expect_ll(name, "mpris:length 是微秒", (long long)len, 200000000);
        g_variant_unref(v);
      }
      /* trackid 必须是合法对象路径，第一首是 /org/mpris/MediaPlayer2/Track/1。 */
      v = g_variant_lookup_value(meta, "mpris:trackid", G_VARIANT_TYPE_OBJECT_PATH);
      if (v == NULL) {
        bad(name, "mpris:trackid 不是对象路径");
      } else {
        if (strcmp(g_variant_get_string(v, NULL),
                   "/org/mpris/MediaPlayer2/Track/1") != 0) {
          bad(name, "trackid 不是 /org/mpris/MediaPlayer2/Track/1");
        }
        g_variant_unref(v);
      }
      g_variant_unref(meta);
    }
    g_variant_unref(dict);
  }
  /* PropertiesChanged 真发了，且带的是 Playing。 */
  expect_ll(name, "PropertiesChanged 至少一次", g_mpris_changed >= 1, 1);
  if (strcmp(g_mpris_changed_status, "Playing") != 0) {
    bad(name, "PropertiesChanged 带的 PlaybackStatus 不是 Playing");
  }
  /* 暂停：PlaybackStatus → Paused，Rate → 0.0（桌面据此冻结进度条）。 */
  expect_rc(name, "now_playing_set 暂停",
            moonui_native_now_playing_set("Song", 4, "Artist", 6, 1500, 200000, 0), 0);
  mpris_settle();
  dict = mpris_player_all(conn);
  if (dict != NULL) {
    s = mpris_dict_str(dict, "PlaybackStatus");
    if (s == NULL || strcmp(s, "Paused") != 0) {
      bad(name, "暂停后 PlaybackStatus 不是 Paused");
    }
    free(s);
    g_variant_unref(dict);
  }
  /* 空 title：没推过曲目语义 → Stopped，Metadata 空（无 xesam:title）。 */
  expect_rc(name, "now_playing_set 空曲",
            moonui_native_now_playing_set("", 0, "", 0, 0, 0, 0), 0);
  mpris_settle();
  dict = mpris_player_all(conn);
  if (dict != NULL) {
    s = mpris_dict_str(dict, "PlaybackStatus");
    if (s == NULL || strcmp(s, "Stopped") != 0) {
      bad(name, "空曲后 PlaybackStatus 不是 Stopped");
    }
    free(s);
    meta = g_variant_lookup_value(dict, "Metadata", G_VARIANT_TYPE("a{sv}"));
    if (meta != NULL) {
      if (g_variant_n_children(meta) != 0) {
        bad(name, "空曲的 Metadata 应当是空 a{sv}");
      }
      g_variant_unref(meta);
    }
    g_variant_unref(dict);
  }
  /* Identity 读 prgname。 */
  r = mpris_call(conn, MPRIS_BUSNAME, MPRIS_PATH, "org.freedesktop.DBus.Properties",
                 "Get", g_variant_new("(ss)", MPRIS_IFACE, "Identity"), "(v)", NULL);
  if (r != NULL) {
    GVariant *inner = NULL;
    g_variant_get(r, "(v)", &inner);
    if (inner != NULL) {
      if (strcmp(g_variant_get_string(inner, NULL), "lunamusic") != 0) {
        bad(name, "Identity 不是 lunamusic");
      }
      g_variant_unref(inner);
    }
    g_variant_unref(r);
  }
  /* terminate 经收尾钩子释名：NameHasOwner 复归 false。 */
  moonui_native_terminate();
  owned = 1;
  for (i = 0; i < 100 && owned; ++i) {
    owned = mpris_name_owned(conn, MPRIS_BUSNAME);
  }
  expect_ll(name, "terminate 释放总线名", owned, 0);
  g_dbus_connection_signal_unsubscribe(conn, sub);
  g_object_unref(conn);
  finish(name, before);
}

/* ---- T308：全局热键（GlobalShortcuts portal）----
 *
 * 一条判据 t_hotkeys：未初始化 -2、没装回调 probe/probe_id -1、portal 缺席时
 * hotkeys_set 诚实返 -3（但闭包已装）、probe/probe_id 本地码经 g_idle_add 回流
 * （probe_id 走「注册号→命令码」映射表）、闭包引用配平、terminate 松闭包后探针复归 -1。
 *
 * 为什么不在这里真发 BindShortcuts：那一步会弹**用户授权对话框**，自动化判据不能
 * 在用户桌面上弹窗。所以先用只读的 NameHasOwner 探 portal 在不在：
 *   - portal 在场（真 GNOME 桌面）→ SKIP 整段武装，绝不触发对话框；真授权 + 真按
 *     快捷键的回流留 linux-real-check.sh 清单 E 项人工复验。
 *   - portal 缺席（CI 的 xvfb / 非 GNOME）→ hotkeys_set 走 -3 那条，闭包仍装得上，
 *     probe/probe_id 不依赖 portal，本地照常回流——这一段在 CI 里真跑、有牙齿。
 * 纯逻辑映射表（id_to_code / idx_of_shortcut / trigger / desc）由 mock 闸第 26 组钉。 */
static int g_hotkey_code = -1;
static int g_hotkey_calls = 0;
static void on_hotkey(void *closure, int code) {
  (void)closure;
  g_hotkey_code = code;
  ++g_hotkey_calls;
}

static void t_hotkeys(void) {
  const char *name = "hotkeys_set / probe / probe_id：portal 缺席 -3 + 本地码回流 + 闭包配平（T308）";
  int before = g_fail;
  char cl1;
  char cl2;
  int inc0;
  int dec0;
  int portal;
  GDBusConnection *conn;
  GError *err = NULL;
  GVariant *r;
  gboolean owned = FALSE;
  /* 干净起点：未初始化时 hotkeys_set -2、probe/probe_id 没装回调 -1。 */
  moonui_native_terminate();
  expect_rc(name, "未初始化 hotkeys_set", moonui_native_hotkeys_set(on_hotkey, &cl1), -2);
  expect_rc(name, "没装回调 hotkey_probe", moonui_native_hotkey_probe(0), -1);
  expect_rc(name, "没装回调 hotkey_probe_id", moonui_native_hotkey_probe_id(0), -1);
  if (moonui_native_init() != 0) {
    skip(name, "gtk_init 失败（无显示器）");
    return;
  }
  /* 只读探 portal 在不在（NameHasOwner，不发 CreateSession、不弹对话框）。 */
  portal = 0;
  conn = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
  if (conn != NULL) {
    r = mpris_call(conn, "org.freedesktop.DBus", "/org/freedesktop/DBus",
                   "org.freedesktop.DBus", "NameHasOwner",
                   g_variant_new("(s)", "org.freedesktop.portal.Desktop"), "(b)", NULL);
    if (r != NULL) {
      g_variant_get(r, "(b)", &owned);
      g_variant_unref(r);
    }
    portal = owned ? 1 : 0;
    g_object_unref(conn);
  } else if (err != NULL) {
    g_error_free(err);
  }
  /* T495：自定义一枚的同步边界。解析失败 / 空串撤键都不碰 portal，先钉住；
   * 有效 chord 在 portal 缺席时诚实返 -3，闭包装了又退（引用配平）。 */
  expect_rc(name, "hotkey_bind 无修饰键拒收",
            moonui_native_hotkey_bind(on_hotkey, &cl1, "shift+a", 7, 7), -1);
  expect_rc(name, "hotkey_bind 空串撤键",
            moonui_native_hotkey_bind(on_hotkey, &cl1, "", 0, 7), 0);
  if (!portal) {
    long inc_b = g_worker_incref;
    long dec_b = g_worker_decref;
    expect_rc(name, "portal 缺席 hotkey_bind 自定义",
              moonui_native_hotkey_bind(on_hotkey, &cl1, "ctrl+alt+a", 10, 7), -3);
    expect_ll(name, "bind 失败装闭包一次", g_worker_incref - inc_b, 1);
    expect_ll(name, "bind 失败退闭包配平", g_worker_decref - dec_b, 1);
    expect_rc(name, "bind 失败后 probe 仍 -1", moonui_native_hotkey_probe(0), -1);
  }
  if (portal) {
    /* portal 在场：武装会异步弹授权对话框，自动化判据不碰它（真机人工复验）。 */
    moonui_native_terminate();
    skip(name, "portal 在场，避免弹授权对话框（真授权流走 linux-real-check.sh E 项）");
    return;
  }
  /* portal 缺席：hotkeys_set 诚实返 -3，但闭包已装（probe 仍可验码回流）。 */
  inc0 = g_worker_incref;
  dec0 = g_worker_decref;
  g_hotkey_calls = 0;
  g_hotkey_code = -1;
  expect_rc(name, "portal 缺席 hotkeys_set", moonui_native_hotkeys_set(on_hotkey, &cl1), -3);
  expect_ll(name, "装时 incref 一次（-3 也装闭包）", g_worker_incref - inc0, 1);
  expect_ll(name, "首次装不退旧引用", g_worker_decref - dec0, 0);
  expect_rc(name, "换回调仍 -3", moonui_native_hotkeys_set(on_hotkey, &cl2), -3);
  expect_ll(name, "换回调再 incref", g_worker_incref - inc0, 2);
  expect_ll(name, "换回调退旧引用", g_worker_decref - dec0, 1);
  /* probe 直灌命令码：0/1/2 三档经 idle 真调到闭包。 */
  expect_rc(name, "hotkey_probe(0)", moonui_native_hotkey_probe(0), 0);
  mpris_settle();
  expect_ll(name, "probe 码 0 回流", g_hotkey_code, 0);
  expect_rc(name, "hotkey_probe(1)", moonui_native_hotkey_probe(1), 0);
  mpris_settle();
  expect_ll(name, "probe 码 1 回流", g_hotkey_code, 1);
  expect_rc(name, "hotkey_probe(2)", moonui_native_hotkey_probe(2), 0);
  mpris_settle();
  expect_ll(name, "probe 码 2 回流", g_hotkey_code, 2);
  /* probe_id 走映射表：0(Space)→0、1(Left)→2(prev)、2(Right)→1(next)，与 mac 同码。 */
  expect_rc(name, "hotkey_probe_id(0)", moonui_native_hotkey_probe_id(0), 0);
  mpris_settle();
  expect_ll(name, "probe_id 0→码 0", g_hotkey_code, 0);
  expect_rc(name, "hotkey_probe_id(1)", moonui_native_hotkey_probe_id(1), 0);
  mpris_settle();
  expect_ll(name, "probe_id 1→码 2（prev）", g_hotkey_code, 2);
  expect_rc(name, "hotkey_probe_id(2)", moonui_native_hotkey_probe_id(2), 0);
  mpris_settle();
  expect_ll(name, "probe_id 2→码 1（next）", g_hotkey_code, 1);
  expect_ll(name, "闭包真被调六次", g_hotkey_calls, 6);
  /* terminate 经收尾钩子松当前闭包（cl2），引用配平收口。 */
  moonui_native_terminate();
  expect_ll(name, "terminate 退当前闭包", g_worker_decref - dec0, 2);
  expect_ll(name, "terminate 不再 incref", g_worker_incref - inc0, 2);
  expect_rc(name, "撤后 hotkey_probe 复归 -1", moonui_native_hotkey_probe(0), -1);
  expect_rc(name, "撤后 hotkey_probe_id 复归 -1", moonui_native_hotkey_probe_id(0), -1);
  finish(name, before);
}

int main(void) {
  t_fill_rect_opaque();
  t_fill_rect_rounded();
  t_fill_rect_alpha();
  t_read_pixel_bounds();
  t_clip_rect();
  t_translate_save_restore();
  t_line();
  t_arc_full();
  t_arc_half_direction();
  t_arc_zero_sweep();
  t_fill_polygon();
  t_fill_linear();
  t_blur_region();
  t_shadow();
  t_measure_text();
  t_draw_text();
  t_draw_image();
  /* T430：正立贴图 + 导出 PNG（烧标注的地基） */
  t_draw_image_upright();
  t_export_png();
  /* T433：批量读像素 + 块平均（马赛克的地基） */
  t_read_region();
  t_error_paths();

  /* P6-1：控件挂载层（真 GTK4 结构，不需要显示器） */
  t_widget_new_kinds();
  t_widget_props();
  t_widget_attach_z();
  t_widget_raise_cost();
  t_widget_bounds_origin();
  t_canvas_on_widget_window();

  /* T241：窗口缩放口径（物理像素往返；2x 屏上真有牙齿） */
  t_window_new_scale_roundtrip();

  /* P6-2：剪贴板（真 GDK；会临时占用系统剪贴板，每条自己恢复） */
  t_clipboard_roundtrip();
  t_clipboard_overwrite();
  t_clipboard_bad_args();

  /* P6-4：菜单栏与上下文菜单（真 GTK4；不碰显示服务器） */
  t_menu_install_dump();
  t_menu_set_checked();
  t_menu_click();
  t_menu_uninstall();
  t_menu_context();

  /* P6-4b：系统外观读数 + CSS 样式下发（真 GTK4 对象层） */
  t_theme_system_dark();
  t_theme_panel_css();
  t_theme_provider_on_display();
  t_theme_kind_guard();

  /* P6-4c：无障碍语义 + 两条系统偏好 + 自绘面焦点 opt-in（真 GTK4 对象层） */
  t_a11y_semantics();
  t_a11y_text_edges();
  t_a11y_state_alive();
  t_a11y_preferences();
  t_a11y_focusable();
  t_a11y_role_realized();

  /* P6-5：控件叶子（十二种 kind + 文案 / 占位 / 勾选 / 回调 / 真控件外观） */
  t_leaf_text();
  t_leaf_placeholder();
  t_leaf_checked();
  t_leaf_callbacks();
  t_leaf_style();
  t_leaf_edit_style();

  /* P6-5b：MenuRow / Scroll / 自绘面点击 / 焦点链（真 GTK4 对象层） */
  t_p65b_menurow();
  t_p65b_scroll();
  t_p65b_custom_click();
  t_p65b_focus_chain();
  t_p65b_focus_widget();

  /* P6-5c：七构造族（kinds 6..12，专属构造入口；真 GTK4 对象层） */
  t_widget_p65c_controls();

  /* T359：浮层窗 + 焦点写口（真 GTK4 对象层；摆位归合成器，本闸不钉坐标） */
  t_t359_popup();

  /* T279：输入框家族 / Slider / Progress 的固定最小宽 */
  t_widget_min_width_family();

  /* P8：真窗判据（会真的把窗口 present 出来，桌面上闪一下） */
  t_p8_real_window();

  /* P6-6：窗口状态与尺寸下限（真 GTK4 对象层；fullscreen/minimized 的状态
   * 生效本机读不回，只由本闸的静态断言钉真 API 被调用，状态归 CI） */
  t_p66_state_roundtrip();
  t_p66_focus_key();
  t_p66_request_close();

  /* P6-7：窗口几何口径（3 条 GdkMonitor 真实现 + 12 条如实不接） */
  t_p67_screen_geometry();
  t_p67_window_noop_contract();

  /* T295：窗口圆角 set/get 往返（真 CSS provider 挂上） */
  t_window_corner_radius_roundtrip();

  /* P6-9：图像源两条（真 GdkTexture 解码 + GtkPicture 装上） */
  t_image_source();
  t_image_probe();
  t_file_drop();
  t_drop_probes();
  t_worker_run();

  /* P6-14 / T251：输入法组合相位的旁听（真 GTK 信号驱动） */
  t_ime_preedit();

  /* P6-3：对话框与文件面板（消息框真跑，会在桌面上闪一下；文件面板要 schema） */
  t_dialog_message();
  t_dialog_confirm_yes();
  t_dialog_confirm_no();
  t_dialog_bad_utf8();
  t_dialog_dismiss_bounds();
  t_file_dialog_cancel();
  t_file_dialog_save_folder();
  t_auto_answer_codes();

  /* T306：MPRIS 媒体键与「正在播放」（本地码回流 + 真会话总线往返） */
  t_mpris_local();
  t_mpris_dbus();

  /* T308：全局热键（portal 缺席 -3 + 本地码回流 + 闭包配平；portal 在场则 SKIP 避弹窗） */
  t_hotkeys();

  printf("\n[canvas-pixel] pass=%d fail=%d skip=%d\n", g_pass, g_fail, g_skip);
  if (g_fail > 0) {
    printf("[canvas-pixel] 有判据红——上面每行 FAIL 都点明了期望值与实际值\n");
    return 1;
  }
  /* SKIP ≠ PASS 的两档（T235 P7）：一般的跳过（本机缺字体栈 / 缺 pixbuf 解码器 /
   * 缺 schema）是已知的、可解释的，报个数就行；但"拿不到显示"这一档是**环境坏
   * 了**，不是"这台机器天生看不见"——它会让几十条判据一起消失而 fail 仍是 0。
   * Linux CI 上最常见的原因就是 xvfb 没装或 DISPLAY 没导出，所以这里必须红。 */
  if (g_nodisplay > 0) {
    printf("[canvas-pixel] FAIL：%d 条判据因为拿不到显示（gtk_init 失败）被跳过——SKIP ≠ PASS\n",
           g_nodisplay);
    printf("   Linux 上这条几乎总是 xvfb 没起作用：确认装了 xvfb，或用\n");
    printf("   `bash scripts/canvas-pixel-check.sh`（没有 DISPLAY 时会自己 exec xvfb-run -a）。\n");
    return 1;
  }
  /* 同一条规矩的第二档（P6-6 最大化）：本机裸跑（没有窗口管理器）只提示"这一段
   * 没验"；CI 里必须有 WM 兑现 maximize 请求，否则判红——否则 openbox 没起来时
   * 那条判据会静默消失，而 fail 仍是 0。 */
  if (g_nowm > 0) {
    printf("[canvas-pixel] 未验：最大化往返（没有窗口管理器，X11 不兑现 maximize 请求）\n");
    if (getenv("CI") != NULL) {
      printf("[canvas-pixel] FAIL：CI 环境必须带窗口管理器（canvas 步骤在 xvfb 里先起 openbox）\n");
      return 1;
    }
  }
  /* 第三档（T306 MPRIS）：本机没有 dbus-daemon 只提示「真总线那半没验」；CI 里
   * canvas 步骤自起一只私有 dbus-daemon，所以 CI 下这一档跳过判红——否则总线没起
   * 时占名 / 三命令 / 元数据 / 信号那几条会静默消失，而 fail 仍是 0。本地码回流
   * 那半（t_mpris_local）不依赖总线，照常跑。 */
  if (g_nodbus > 0) {
    printf("[canvas-pixel] 未验：MPRIS 真总线往返（没有会话总线，dbus-daemon 未起）\n");
    if (getenv("CI") != NULL) {
      printf("[canvas-pixel] FAIL：CI 环境必须带会话总线（canvas 步骤自起私有 dbus-daemon）\n");
      return 1;
    }
  }
  if (g_skip > 0) {
    printf("[canvas-pixel] 有判据被跳过（SKIP ≠ PASS）：%d 条，原因见上\n", g_skip);
  }
  return 0;
}
