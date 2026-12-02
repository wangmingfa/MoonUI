#!/usr/bin/env node
/* 自绘原创 Moon Shot 图标（moonshot.png / moonshot.ico / moonshot_tray.png /
 * moonshot_tray.ico）——截图工具示例的图标。
 *
 * 设计：深靛夜色圆角徽标 + 框选四角（琥珀色边框与手柄）+ 月牙（奶油白）。
 * 「框选 + 月」把工具名说清楚；纯几何原创，无任何第三方品牌/产品外观，可由本
 * 脚本完整复现。托盘用同族的单色小图：徽标缩到菜单栏的 18pt 后只剩一块深色
 * 方块，四角框 + 月牙才是 18px 下仍然可读的形状（同色系、同一构图语言，不是
 * 另做一个标）。
 *
 * 重渲：node assets/logo/moonshot_draw.js [输出目录]
 * 零 npm 依赖，栅格化与 PNG/ICO 编码复用 scripts/png-image.js（整数椭圆、
 * 定点 LANCZOS，与 luna 同一条口径）。判据见 scripts/logo-check.js。
 */

'use strict';
const fs = require('fs');
const path = require('path');
const img = require('../../scripts/png-image.js');

const S = 1024;
const MARGIN = 24;
const RADIUS = 200;
const NIGHT_TOP = [26, 28, 58];
const NIGHT_BOT = [74, 58, 120];
const AMBER = [255, 190, 84];
const CREAM = [247, 243, 232];
const ICO_SIZES = [16, 32, 48, 64, 128, 256];

// 托盘小图：256 画布，四周留 28（18pt 下约 2px 边距）。
const T = 256;
const TRAY_AMBER = [255, 183, 74];
const TRAY_INSET = 28;
const TRAY_ARM = 92;
const TRAY_THICK = 24;
const TRAY_ICO_SIZES = [16, 20, 24, 32, 40, 48];

function lerp(a, b, t) {
  return [0, 1, 2].map((i) => img.pyRound(a[i] + (b[i] - a[i]) * t));
}

function blank(size) {
  return Buffer.alloc(size * size * 4); // RGBA 全 0 = 透明
}

/** 用 L 掩码把单色填进画布（255 处取 color）。 */
function paintMask(canvas, size, mask, color) {
  for (let i = 0; i < size * size; i++) {
    if (mask[i] === 0) continue;
    const o = i * 4;
    canvas[o] = color[0]; canvas[o + 1] = color[1]; canvas[o + 2] = color[2];
    canvas[o + 3] = 255;
  }
}

/** 圆角矩形描边：外框减内框（同一套整数栅格化，边缘不会对不齐）。 */
function roundedStroke(size, x0, y0, x1, y1, r, t) {
  const outer = img.roundedRect(size, x0, y0, x1, y1, r, 255);
  const inner = img.roundedRect(size, x0 + t, y0 + t, x1 - t, y1 - t,
    Math.max(0, r - t), 255);
  for (let i = 0; i < size * size; i++) {
    if (inner[i] !== 0) outer[i] = 0;
  }
  return outer;
}

/** 轴对齐矩形掩码（手柄、托盘的直角括号）。 */
function rectMask(size, x0, y0, x1, y1) {
  const m = new Uint8Array(size * size);
  const lo = Math.max(0, x0), hi = Math.min(size - 1, x1);
  for (let y = Math.max(0, y0); y <= Math.min(size - 1, y1); y++) {
    if (lo <= hi) m.fill(255, y * size + lo, y * size + hi + 1);
  }
  return m;
}

/** 月牙 = 大圆减偏移小圆。 */
function crescentMask(size, cx, cy, r, dx, dy, rd) {
  const full = img.ellipseSpans(cx - r, cy - r, cx + r, cy + r, size);
  const cut = img.ellipseSpans(cx + dx - rd, cy + dy - rd, cx + dx + rd,
    cy + dy + rd, size);
  const m = new Uint8Array(size * size);
  for (const [y, v] of full) {
    const c = cut.get(y);
    for (let x = v[0]; x <= v[1]; x++) {
      if (c && x >= c[0] && x <= c[1]) continue;
      m[y * size + x] = 255;
    }
  }
  return m;
}

function draw() {
  const canvas = blank(S);
  const grad = new Uint8Array(S * 3);
  for (let y = 0; y < S; y++) {
    const c = lerp(NIGHT_TOP, NIGHT_BOT, y / (S - 1));
    grad[y * 3] = c[0]; grad[y * 3 + 1] = c[1]; grad[y * 3 + 2] = c[2];
  }

  // 1) 夜色圆角方 + 竖向渐变
  const base = img.roundedRect(S, MARGIN, MARGIN, S - MARGIN, S - MARGIN,
    RADIUS, 255);
  for (let y = 0; y < S; y++) {
    for (let x = 0; x < S; x++) {
      const i = y * S + x;
      if (base[i] === 0) continue;
      const o = i * 4;
      canvas[o] = grad[y * 3]; canvas[o + 1] = grad[y * 3 + 1];
      canvas[o + 2] = grad[y * 3 + 2]; canvas[o + 3] = 255;
    }
  }

  // 2) 框选：琥珀描边 + 四角手柄（手柄压在框线交点上，读作"可拖"）
  paintMask(canvas, S, roundedStroke(S, 210, 210, 814, 814, 52, 30), AMBER);
  const handles = [[210, 210], [814, 210], [210, 814], [814, 814]];
  for (const [hx, hy] of handles) {
    paintMask(canvas, S, img.roundedRect(S, hx - 34, hy - 34, hx + 34, hy + 34,
      14, 255), AMBER);
  }

  // 3) 月牙：中心偏左上，给右下留一口气（不顶到框线）
  paintMask(canvas, S, crescentMask(S, 494, 500, 238, 96, -68, 214), CREAM);

  return { w: S, h: S, data: canvas };
}

function drawTray() {
  const canvas = blank(T);
  const inset = TRAY_INSET;
  const far = T - TRAY_INSET;
  const arm = TRAY_ARM;
  const th = TRAY_THICK;
  // 四角括号：每角两根直角短杆，18pt 下仍是四个清晰的角
  const bars = [
    [inset, inset, inset + arm, inset + th - 1],
    [inset, inset, inset + th - 1, inset + arm],
    [far - arm, inset, far, inset + th - 1],
    [far - th + 1, inset, far, inset + arm],
    [inset, far - th + 1, inset + arm, far],
    [inset, far - arm, inset + th - 1, far],
    [far - arm, far - th + 1, far, far],
    [far - th + 1, far - arm, far, far],
  ];
  for (const [x0, y0, x1, y1] of bars) {
    paintMask(canvas, T, rectMask(T, x0, y0, x1, y1), TRAY_AMBER);
  }
  // 月牙：框内居中，略偏左上，与徽标同一姿态
  paintMask(canvas, T, crescentMask(T, 122, 126, 62, 26, -18, 56), TRAY_AMBER);
  return { w: T, h: T, data: canvas };
}

function alphaBBox(im) {
  let x0 = im.w, y0 = im.h, x1 = -1, y1 = -1;
  for (let y = 0; y < im.h; y++) {
    for (let x = 0; x < im.w; x++) {
      if (im.data[(y * im.w + x) * 4 + 3] === 0) continue;
      if (x < x0) x0 = x; if (x > x1) x1 = x;
      if (y < y0) y0 = y; if (y > y1) y1 = y;
    }
  }
  return [x0, y0, x1 + 1, y1 + 1];
}

function main() {
  const outDir = process.argv[2] || __dirname;
  fs.mkdirSync(outDir, { recursive: true });
  const app = draw();
  const tray = drawTray();
  fs.writeFileSync(path.join(outDir, 'moonshot.png'),
    img.encodePNG(app.data, app.w, app.h));
  fs.writeFileSync(path.join(outDir, 'moonshot.ico'),
    img.icoFromImage(app, ICO_SIZES));
  fs.writeFileSync(path.join(outDir, 'moonshot_tray.png'),
    img.encodePNG(tray.data, tray.w, tray.h));
  fs.writeFileSync(path.join(outDir, 'moonshot_tray.ico'),
    img.icoFromImage(tray, TRAY_ICO_SIZES));
  const [x0, y0, x1, y1] = alphaBBox(app);
  process.stdout.write(
    `saved moonshot.png alpha-bbox (${x0}, ${y0}, ${x1}, ${y1})` +
    ` -> ${(100 * (x1 - x0) / S).toFixed(1)}%x${(100 * (y1 - y0) / S).toFixed(1)}%\n`);
  process.stdout.write('saved moonshot.ico / moonshot_tray.png / moonshot_tray.ico\n');
}

module.exports = { draw, drawTray, alphaBBox, ICO_SIZES, TRAY_ICO_SIZES };
if (require.main === module) main();
