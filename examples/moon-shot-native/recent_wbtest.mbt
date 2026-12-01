///|
/// 截图历史（`T457`）的判据：
/// 1. **往返**：写出去再读回来必须逐字段相同（含路径里的空格 / 中文 / 制表符）；
/// 2. **坏行宽容**：截断的最后一行、宽高不是数的行都跳过，其余照读；
/// 3. **插入去重与截断**：同路径只留最新一条，超上限从尾部裁；
/// 4. **面板布局**：条数少于可见行数时收缩，命中与布局同源。
test "moon-shot 截图历史：行格式往返与坏行宽容" {
  let e = RecentEntry::{
    stamp: "2026-12-01_10-22-33",
    w: 2560,
    h: 1440,
    path: "/Users/me/Desktop/MoonShot_2026-12-01_10-22-33.png",
  }
  assert_eq(e.to_line(), "2026-12-01_10-22-33\t2560\t1440\t" + e.path)
  let back = recent_parse(recent_to_text([e]))
  assert_eq(back.length(), 1)
  assert_eq(back[0].stamp, e.stamp)
  assert_eq(back[0].w, 2560)
  assert_eq(back[0].h, 1440)
  assert_eq(back[0].path, e.path)
  // 路径带空格与中文：第 4 段起拼回去，不许被切碎。
  let cn = RecentEntry::{
    stamp: "2026-12-01_11-00-00",
    w: 1024,
    h: 768,
    path: "/Users/me/桌面/我的 截图.png",
  }
  let back2 = recent_parse(recent_to_text([cn]))
  assert_eq(back2[0].path, cn.path)
  // 坏行：字段不足 / 宽高非数 / 空行 / 注释行 → 跳过，好行幸存。
  let messy = "# 注释\n\n坏行\n2026-12-01_12-00-00\tx\ty\t/p.png\n" +
    "2026-12-01_13-00-00\t800\t600\t/good.png\n"
  let got = recent_parse(messy)
  assert_eq(got.length(), 1)
  assert_eq(got[0].path, "/good.png")
}

///|
/// 插入：最新在最前、同路径去重、超上限从尾部裁。
test "moon-shot 截图历史：插入去重与截断" {
  let mk = fn(i : Int32) {
    RecentEntry::{
      stamp: "t" + i.to_string(),
      w: 100,
      h: 100,
      path: "/p" + i.to_string() + ".png",
    }
  }
  let a = recent_add([], mk(1), 3)
  assert_eq(a.length(), 1)
  assert_eq(a[0].path, "/p1.png")
  let b = recent_add(a, mk(2), 3)
  assert_eq(b[0].path, "/p2.png")
  assert_eq(b[1].path, "/p1.png")
  // 同路径再插：只留最新那份，不出现两条。
  let c = recent_add(b, mk(1), 3)
  assert_eq(c.length(), 2)
  assert_eq(c[0].path, "/p1.png")
  assert_eq(c[1].path, "/p2.png")
  // 超上限：第 4 条挤掉最老的。
  let d = recent_add(recent_add(c, mk(3), 3), mk(4), 3)
  assert_eq(d.length(), 3)
  assert_eq(d[0].path, "/p4.png")
  // [p4, p3] 之后最老的是 p1（c 里 p1 已被重新插到最前）。
  assert_eq(d[2].path, "/p1.png")
  // 上限为 0 时只保留新插入的这一条（不返回空）。
  let z = recent_add(b, mk(9), 0)
  assert_eq(z.length(), 1)
  assert_eq(z[0].path, "/p9.png")
}

///|
/// 面板：条数少于可见行数时按条数收缩、空列表 0 行、命中与布局同源；
/// 行标签带序号 / 时间 / 尺寸，路径只留文件名，过长截断带省略号。
test "moon-shot 截图历史：面板布局与行标签" {
  assert_eq(recent_layout(1000.0, 800.0, 0).length(), 0)
  assert_eq(recent_layout(1000.0, 800.0, 3).length(), 3)
  assert_eq(recent_layout(1000.0, 800.0, 50).length(), RECENT_ROWS_VISIBLE)
  // 命中：第 2 行的中心点落回 1，卡片外的点回 None。
  let cells = recent_layout(1000.0, 800.0, 3)
  let (cx, cy, cw, ch) = cells[1]
  assert_eq(recent_hit(1000.0, 800.0, 3, cx + cw / 2.0, cy + ch / 2.0), Some(1))
  assert_eq(recent_hit(1000.0, 800.0, 3, 1.0, 1.0), None)
  // 行标签。
  let e = RecentEntry::{
    stamp: "2026-12-01_10-22-33",
    w: 2560,
    h: 1440,
    path: "/a/b/MoonShot_x.png",
  }
  let label = recent_row_label(0, e, 80)
  assert_true(label.contains("#1"))
  assert_true(label.contains("2026-12-01_10-22-33"))
  assert_true(label.contains("2560×1440"))
  assert_true(label.contains("MoonShot_x.png"))
  assert_false(label.contains("/a/b/"))
  // 太窄时截断成省略号，且不超预算。
  let short = recent_row_label(0, e, 40)
  assert_true(short.length() <= 40)
  assert_true(short.contains("…"))
}
