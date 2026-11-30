#!/usr/bin/env node
// scripts/check-env.js — Linux 构建环境的主动体检（检测缺什么 + 给修复命令）。
//
// 为什么要有它：prebuild-link.js 只在**构建时**被动撞缺件，test-local.sh 只在
// **门禁时**才提示；没有一处能「主动跑一下就知道当前缺什么」。本脚本补上
// 「检测」这一层——包名与安装命令仍然只来自 linux-deps.js（`T396` 的单一来源），
// 本文件只负责探测当前缺没缺，两者拼成完整的 体检 → 报告 → 修复命令。
//
// 用法：
//   node scripts/check-env.js        检查基本构建必需项（node/cc/pkg-config/gtk4/cairo）
//   node scripts/check-env.js --all  再加闸用/可选项（gtk4-layer-shell/xvfb/xauth/xdotool/libXtst）
//
// 退出码：0 全部就绪 / 1 有缺失 / 2 非 Linux 宿主或参数错误（可当 CI 前置检查用）。
//
// 探测方式的单一来源在本文件（PROBES 表）；包名表在 linux-deps.js，改包名只改那张表。

"use strict"

const { spawnSync } = require("child_process")
const linuxDeps = require("./linux-deps.js")

/// 跑一个探测命令，返回 status === 0。命令不存在时 spawnSync 给 error、status 为
/// null，一律按「缺失」处理。
function ok(cmd, args, opts) {
  const r = spawnSync(cmd, args, Object.assign({ stdio: "ignore" }, opts))
  return r.status === 0
}

/// node 版本探测：构建链硬前置（`T234`）钉 Node.js 22。
function nodeProbe() {
  const v = process.versions.node || "0"
  const major = parseInt(v.split(".")[0], 10)
  return { ok: major >= 22, detail: "Node.js " + v }
}

/// libXtst 探测：与 gtk-ime-check.sh 同法——先试 `-lXtst`（有 libXtst.so 的
/// 发行版/CI），回落 `-l:libXtst.so.6`。stdin 喂空 main，不落临时文件。
function libXtstProbe() {
  const src = "int main(void){return 0;}\n"
  if (ok("cc", ["-x", "c", "-", "-lXtst", "-o", "/dev/null"], { input: src })) return true
  return ok("cc", ["-x", "c", "-", "-l:libXtst.so.6", "-o", "/dev/null"], { input: src })
}

/// 逻辑名 → 探测函数（返回 true = 已就绪）。node 不走这里（单独探测，带版本详情）。
/// 新增项时：填这里 + 对应 BASE/ADVANCED + linux-deps.js 的 PACKAGES/DESCRIPTIONS。
const PROBES = {
  cc: () => ok("cc", ["--version"]),
  "pkg-config": () => ok("pkg-config", ["--version"]),
  gtk4: () => ok("pkg-config", ["--exists", "gtk4"]),
  cairo: () => ok("pkg-config", ["--exists", "cairo"]),
  "gtk4-layer-shell": () => ok("pkg-config", ["--exists", "gtk4-layer-shell-0"]),
  xvfb: () => ok("Xvfb", ["-version"]),
  xauth: () => ok("xauth", ["-version"]),
  xdotool: () => ok("xdotool", ["version"]),
  libXtst: () => libXtstProbe(),
}

/// 默认检查：缺了基本构建必失败（`T234`/`T235`）。
const BASE = ["cc", "pkg-config", "gtk4", "cairo"]
/// `--all` 才检查：可选（gtk4-layer-shell，`T343`）与闸用项（xvfb/xauth/xdotool/libXtst）。
const ADVANCED = ["gtk4-layer-shell", "xvfb", "xauth", "xdotool", "libXtst"]

/// node 是唯一不在 linux-deps.js 表里的项（它不是发行版包），单独给名称；
/// 其余复用 linuxDeps.DESCRIPTIONS（单一来源）。
const NODE_NAME = "Node.js 22（prebuild-link.js 由它执行）"

function displayName(name) {
  if (name === "node") return NODE_NAME
  return linuxDeps.DESCRIPTIONS[name] || name
}

/// node 返回 {ok, detail}，其余返回 {ok, detail:""}。
function probe(name) {
  if (name === "node") return nodeProbe()
  return { ok: PROBES[name] ? PROBES[name]() : false, detail: "" }
}

function main() {
  // 宿主限制：本脚本只覆盖 Linux（linux-deps.js 只处理 Linux 发行版；mac/win 是
  // Xcode CLT / MSVC，不走 pkg-config）。非 Linux 给指向文档的指引，不猜。
  if (process.platform !== "linux") {
    process.stderr.write(
      "[check-env] 本脚本目前只覆盖 Linux 宿主（当前 " +
        process.platform +
        "）。macOS / Windows 的依赖与常见问题见 docs/build-and-environment.md §2。\n",
    )
    return 2
  }

  const args = process.argv.slice(2)
  const all = args.includes("--all")
  const unknown = args.filter((a) => a !== "--all")
  if (unknown.length > 0) {
    process.stderr.write("[check-env] 未知参数：" + unknown.join(" ") + "（只支持 --all）\n")
    return 2
  }

  const names = all ? ["node"].concat(BASE, ADVANCED) : ["node"].concat(BASE)
  const family = linuxDeps.distroFamily()
  const familyLabel = family === "unknown" ? "未知发行版" : linuxDeps.LABELS[family]

  process.stdout.write("[check-env] Linux 构建环境体检（" + familyLabel + "）\n")

  const missing = []
  let pass = 0
  for (const name of names) {
    const r = probe(name)
    const detail = r.detail ? "（" + r.detail + "）" : ""
    process.stdout.write(
      "  " + (r.ok ? "✓" : "✗") + " " + name.padEnd(18) + displayName(name) + detail + "\n",
    )
    if (r.ok) pass += 1
    else if (name !== "node") missing.push(name) // node 特例单独报，不进包清单
  }

  // node 特例：版本不足时给专门提示（它不是发行版包，linux-deps.js 给不了命令）。
  if (!nodeProbe().ok) {
    process.stdout.write(
      "\n  Node.js 版本不足（需 22）：prebuild-link.js 由 node 执行，缺了它 native 构建" +
        "会在链接期报一堆缺符号（T234）。请装 Node.js 22 或升级后重跑。\n",
    )
  }

  if (missing.length > 0) {
    process.stdout.write("\n" + linuxDeps.hint(missing) + linuxDeps.cleanHint())
    return 1
  }

  process.stdout.write("  全部就绪（" + pass + "/" + names.length + "）\n")
  return 0
}

if (require.main === module) process.exit(main())
