#!/usr/bin/env node
// ABI 覆盖率报表（`T402`）：平台 × 符号 × 状态，四态各自计数，配只降不升
// 的棘轮基线。重点是**中性桩**那一列——它 return 0，而 0 在 ABI 多数函数上
// 是「成功」，所以「没接这一侧」伪装成「接好了」。
//
// 为什么既有 `abi-symbols.sh` 不够：那只查一个方向——Core 的 extern 声明在
// adapter 里有没有定义，不查桩有没有说谎。`T398`（2026-11-26）正是从这一层
// 漏出去的：`adapter_native_gtk.c` 的 `canvas_ime_begin` 是中性桩，返回 0 被
// MoonBit 侧当成「代理接管成功」，随后 `ime_pump` 读到空 bytes，
// `decode_lossy` 解空指针 SIGSEGV——本机段错误，而既有门禁全绿。
//
// 状态从**真实函数体**读，不读意图表：
//   - real：体里有实质语句
//   - stub：体只有 `return 0;` / 空体 / `(void)x;` / 空 bytes——「谎报成功」
//     的那一列（0 在 ABI 多数函数上是「成功」，空 bytes 被 decode_lossy 解会
//     段错误，T398 的现场）
//   - absent：显式缺席——`return -1/-2/-3`、`(int64_t)` 哨兵等错误码，调用方
//     拿到的是**诚实失败**，与谎报成功是两回事；C 里没有定义也算 absent
//   - impl：Linux 手写 `.inc` 的实现（生成物里同签名桩只在 MOCK 分支，
//     真实现在 .inc 本体，故按 IMPL_FILES 记，不按桩体误判）
//
// 为什么不信 gen 脚本的 ABSENT 表：2026-11-30 实测——`canvas_ime_begin`
// 在 ABSENT 表里，但生成物里的体是 `return 0;`（T398 修复前的形态若复发，
// 只读意图表会把它记成「诚实缺席」而漏报）。本脚本把「意图表说 absent、
// 函数体却是中性」单独列为**告警**，不静默当真。
//
// 用法：
//   node scripts/abi-coverage.js                 打印矩阵 + 与基线比（涨了红）
//   node scripts/abi-coverage.js --update        当前数记成新基线（只降不升）
//   node scripts/abi-coverage.js --matrix        额外逐符号打印平台 × 状态
//
// 棘轮基线 `scripts/abi-coverage.baseline`：
//   `platform<TAB>status<TAB>count`，与 detlint.baseline 同一形状。
//   涨一格就红并要求 `--update`（提交说明里写清为什么长）；降一格也要求
//   `--update` 把基线跟着降——**棘轮不能自己爬回去**。

'use strict';
const fs = require('fs');
const path = require('path');

const REPO = path.resolve(__dirname, '..');
const BASELINE = path.join(REPO, 'scripts/abi-coverage.baseline');
const PLATFORMS = ['macos', 'windows', 'linux'];
const STATUSES = ['real', 'impl', 'absent', 'stub'];

const read = (rel) => fs.readFileSync(path.join(REPO, rel), 'utf8');
const existing = (rel) => {
  const p = path.join(REPO, rel);
  return fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : '';
};

// ---- 声明集：native-common 里所有 extern 的符号串 ----
const declFiles = fs
  .readdirSync(path.join(REPO, 'backends/native-common'))
  .filter((f) => f.endsWith('.mbt'));
const decls = new Set();
for (const f of declFiles) {
  const text = read(`backends/native-common/${f}`);
  for (const m of text.matchAll(/=\s*"moonui_[A-Za-z0-9_]+"/g)) {
    decls.add(m[0].match(/"(moonui_[A-Za-z0-9_]+)"/)[1]);
  }
}
if (decls.size < 100) {
  console.error(`✗ 只解析出 ${decls.size} 个声明——符号串写法变了，判据会在缩小后的范围上报绿（T402）`);
  process.exit(1);
}

// ---- Linux 的 impl 集：手写 .inc 里的非 static 定义 ----
const gen = read('scripts/gen-native-linux-gtk.js');
const linuxImpl = new Set();
for (const m of gen.matchAll(/"(backends\/native-linux\/[^"]+\.inc)"/g)) {
  const text = existing(m[1]);
  for (const d of text.matchAll(/^([A-Za-z_][A-Za-z0-9_ \t\*]*?)\b(moonui_[A-Za-z0-9_]+)\s*\(/gm)) {
    if (!d[1].split(/\s+/).includes('static')) linuxImpl.add(d[2]);
  }
}

// ---- 按真实函数体分类 ----
// 去注释后逐个签名抓配平的 `{ ... }`；只看非 static 定义。
function bodiesOf(rel) {
  const raw = existing(rel);
  const text = raw.replace(/\/\*[\s\S]*?\*\//g, ' ').replace(/\/\/[^\n]*/g, ' ');
  const out = new Map();
  const re = /^([A-Za-z_][A-Za-z0-9_ \t\*]*?)\b(moonui_[A-Za-z0-9_]+)\s*\([^;{}]*?\)\s*\{/gm;
  let m;
  while ((m = re.exec(text)) !== null) {
    if (m[1].split(/\s+/).includes('static')) continue;
    const name = m[2];
    let depth = 1;
    let i = re.lastIndex;
    while (i < text.length && depth > 0) {
      if (text[i] === '{') depth++;
      else if (text[i] === '}') depth--;
      i++;
    }
    const body = text.slice(re.lastIndex, i - 1).replace(/\s+/g, ' ').trim();
    out.set(name, body);
  }
  return out;
}

function kindOf(body) {
  // 中性桩：谎报「成功/没问题」。注意空 bytes 也算——`decode_lossy` 解空
  // 指针是 T398 的段错误现场，不是「诚实缺席」。
  if (/^return\s+0\s*;?$/.test(body) || body === '' ||
      /^\(void\)\s*[A-Za-z0-9_]+\s*;?$/.test(body) ||
      /^return\s+moonbit_make_bytes\(0,\s*0\)\s*;?$/.test(body)) return 'stub';
  // 显式缺席：错误码 / 哨兵。调用方拿到的是失败，不谎报。
  if (/^return\s+-\d+\s*;?$/.test(body) ||
      /^return\s+\(int64_t\)/.test(body) ||
      /^return\s+-2147483647\s*-/.test(body)) return 'absent';
  return 'real';
}

const bodies = {
  macos: bodiesOf('backends/native-macos/adapter_native.m'),
  windows: bodiesOf('backends/native-windows/adapter_native.c'),
  linux: bodiesOf('backends/native-linux/adapter_native_gtk.c'),
};

function statusOf(platform, name) {
  if (platform === 'linux' && linuxImpl.has(name)) return 'impl';
  const b = bodies[platform].get(name);
  return b === undefined ? 'absent' : kindOf(b);
}

const counts = {};
const matrix = [];
for (const p of PLATFORMS) counts[p] = { real: 0, impl: 0, absent: 0, stub: 0 };
for (const name of [...decls].sort()) {
  const statuses = {};
  for (const p of PLATFORMS) {
    const s = statusOf(p, name);
    statuses[p] = s;
    counts[p][s]++;
  }
  matrix.push({ name, statuses });
}

// ---- 意图表 vs 真实体：把「说 absent 却 return 0」单独报出来 ----
const linuxAbsentIntent = new Set(
  [...gen.matchAll(/ABSENT\.set\("(moonui_[A-Za-z0-9_]+)"/g)].map((m) => m[1]),
);
const liars = [...linuxAbsentIntent]
  .filter((n) => bodies.linux.has(n) && kindOf(bodies.linux.get(n)) === 'stub')
  .sort();

const update = process.argv.includes('--update');
const showMatrix = process.argv.includes('--matrix');

const base = new Map();
if (fs.existsSync(BASELINE)) {
  for (const line of fs.readFileSync(BASELINE, 'utf8').split('\n')) {
    const parts = line.split('\t');
    if (parts.length === 3 && PLATFORMS.includes(parts[0]) && STATUSES.includes(parts[1])) {
      base.set(`${parts[0]}\t${parts[1]}`, Number(parts[2]));
    }
  }
}

let failures = 0;
for (const p of PLATFORMS) {
  for (const s of STATUSES) {
    const key = `${p}\t${s}`;
    const now = counts[p][s];
    const was = base.get(key);
    const mark = was === undefined ? 'NEW' : now > was ? '↑' : now < was ? '↓' : '=';
    console.log(`${key}\t${now}\t${was === undefined ? '-' : was}\t${mark}`);
    if (!update && was !== undefined && now > was) {
      console.error(`✗ 棘轮：${key} 从 ${was} 涨到 ${now}。确认新桩是有意的，再用 --update 记基线。`);
      failures++;
    }
  }
}

console.log('\n=== 中性桩清单（return 0，长得像真值）===');
for (const p of PLATFORMS) {
  const stubs = matrix.filter((r) => r.statuses[p] === 'stub').map((r) => r.name);
  console.log(`${p}: ${stubs.length} 条`);
  for (const n of stubs) console.log(`  ${n}`);
}

console.log(`\n=== 意图表说 absent、函数体却是中性桩（${liars.length} 条）===`);
for (const n of liars) console.log(`  ${n}`);

if (showMatrix) {
  console.log('\n=== 平台 × 符号 × 状态 ===');
  for (const r of matrix) {
    console.log(`${r.name}\t${PLATFORMS.map((p) => `${p}=${r.statuses[p]}`).join('\t')}`);
  }
}

if (update) {
  const out = [
    '# ABI 覆盖率棘轮基线（scripts/abi-coverage.js --update 生成，别手改）。',
    '# 格式：platform<TAB>status<TAB>count；新增条目按当前值记，降低也要 --update。',
    ...PLATFORMS.flatMap((p) => STATUSES.map((s) => `${p}\t${s}\t${counts[p][s]}`)),
    '',
  ].join('\n');
  fs.writeFileSync(BASELINE, out);
  console.log(`\n已更新 ${path.relative(REPO, BASELINE)}`);
}

if (failures) {
  console.error(`✗ ABI 覆盖率棘轮失败：${failures} 列增长。`);
  process.exit(1);
}
console.log(`\nABI 覆盖率：${decls.size} 个符号 × ${PLATFORMS.length} 平台，四态计数见上。`);
