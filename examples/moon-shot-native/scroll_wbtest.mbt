///|
/// 滚动长截图的判据（`T444`）：纯算法 + 一次真的像素级拼接。
///
/// 分三层：
/// 1. **签名**：一张已知图取的签名逐行对得上（`sig_build` 的采样列与灰度公式）；
/// 2. **匹配/计划**：重叠检测、纯色区拒绝、重复帧跳过、无重叠直接接、超上限截断；
/// 3. **真拼**：三帧自造 PNG 走完整 `stitch_png`，解回来逐行验颜色——
///    像素级，不依赖抓屏授权。

///|
test "moon-shot 滚动：签名按行取采样列、灰度公式对得上" {
  // 4×2 的 RGBA：第 0 行 红/蓝/蓝/绿，第 1 行 黑/白/白/灰。
  // 取 4 列时恰好逐列采样，能直接验列位置与灰度公式。
  let px : Array[Int32] = [
    0xFF0000, 0x0000FF, 0x0000FF, 0x00FF00, 0x000000, 0xFFFFFF, 0xFFFFFF, 0x808080,
  ]
  let raw : Array[Byte] = []
  for c in px {
    raw.push(((c >> 16) & 0xFF).to_byte())
    raw.push(((c >> 8) & 0xFF).to_byte())
    raw.push((c & 0xFF).to_byte())
    raw.push(0xFF)
  }
  let sig = sig_build(Bytes::from_array(raw), 4, 2, 4)
  assert_eq(sig_rows(sig, 4), 2)
  // 纯红 (255*3)/10 = 76；纯蓝 255*1/10 = 25；纯绿 255*6/10 = 153；
  // 0x80 灰 (128*10)/10 = 128。
  assert_eq(sig[0], 76)
  assert_eq(sig[1], 25)
  assert_eq(sig[2], 25)
  assert_eq(sig[3], 153)
  assert_eq(sig[4], 0)
  assert_eq(sig[5], 255)
  assert_eq(sig[6], 255)
  assert_eq(sig[7], 128)
}

///|
test "moon-shot 滚动：坏输入不炸——空包/尺寸不符/cols=0 都返回空签名" {
  assert_eq(sig_build(b"", 4, 2, 4).length(), 0)
  assert_eq(sig_build(Bytes::from_array([1, 2, 3]), 4, 2, 4).length(), 0)
  assert_eq(sig_build(b"", 0, 0, 4).length(), 0)
  // 字节数够但宽度为 0：w<=0 也是空。
  assert_eq(sig_build(b"1234", 0, 4, 4).length(), 0)
}

///|
test "moon-shot 滚动：重叠检测试出真值" {
  // 一维"无限长纸"的行签名：`(yy*37 + i*11) % 251`。
  //
  // 用**非周期**函数是关键。第一版写成 `% 3`，位移 12 恰好是周期的整数倍，
  // 两帧逐行完全相同，匹配器如实报"整帧重叠"——断言挂了，但那是判据自己的
  // 错。37 与 251 互质，任意 1..30 的位移都会让若干行对不上。
  let cols = 8
  let sig_of = fn(y0 : Int32, h : Int32) {
    let out : Array[Int32] = []
    let mut r = 0
    while r < h {
      let mut i = 0
      while i < cols {
        out.push(((y0 + r) * 37 + i * 11) % 251)
        i = i + 1
      }
      r = r + 1
    }
    out
  }
  // 两帧各 30 行，第二帧往下滚 12 行 → 重叠 18 行。
  let a = sig_of(0, 30)
  let b = sig_of(12, 30)
  assert_true(find_overlap(a, b, cols, 8, 29, 4) is Some(18))
  // 位移小、重叠大：滚 3 行 → 重叠 27。从大往小试，命中的必须是 27 而不是
  // 某个更小的"碰巧也对"的值。
  assert_true(find_overlap(a, sig_of(3, 30), cols, 8, 29, 4) is Some(27))
  // 完全相同（没滚动）：重叠 = 整帧高（上限给到 30 才试得到这一档；
  // `stitch_plan` 内部就是把上限抬到 `prev_h` 再问的）。
  assert_true(find_overlap(a, a, cols, 8, 30, 4) is Some(30))
  // 纯色区不能当锚点：整帧同色时无论对不对得上都必须拒绝。
  let flat = Array::make(30 * cols, 77)
  assert_eq(find_overlap(flat, flat, cols, 8, 29, 4), None)
  // 位移大到没有可信重叠（滚 25 行只剩 5 行 < min_ov=8）：如实说不知道。
  assert_eq(find_overlap(a, sig_of(25, 30), cols, 8, 29, 4), None)
}

///|
test "moon-shot 滚动：拼接计划——重叠接、重复跳、无重叠直接接" {
  let cols = 4
  let row = fn(k : Int32) {
    let r : Array[Int32] = []
    let mut i = 0
    while i < cols {
      r.push((k * 13 + i * 5) % 200)
      i = i + 1
    }
    r
  }
  let frame = fn(y0 : Int32, h : Int32) {
    let sig : Array[Int32] = []
    let mut y = 0
    while y < h {
      let r = row(y0 + y)
      for v in r {
        sig.push(v)
      }
      y = y + 1
    }
    sig
  }
  // ① 三帧、各 20 行、相邻重叠 5 行：落点 0 / 15 / 30，总高 50。
  let plan = stitch_plan(
    [frame(0, 20), frame(15, 20), frame(30, 20)],
    cols,
    3,
    19,
    2,
    1000,
  )
  assert_eq(plan.offsets.length(), 3)
  assert_eq(plan.offsets[0], 0)
  assert_eq(plan.offsets[1], 15)
  assert_eq(plan.offsets[2], 30)
  assert_eq(plan.total_h, 50)
  assert_eq(plan.matched, 2)
  assert_eq(plan.appended, 0)
  assert_eq(plan.dups, 0)
  // ② 第二帧与第一帧完全相同：跳过，不占落点。
  let dup = stitch_plan(
    [frame(0, 20), frame(0, 20), frame(15, 20)],
    cols,
    3,
    19,
    2,
    1000,
  )
  assert_eq(dup.offsets.length(), 2)
  assert_eq(dup.dups, 1)
  assert_eq(dup.offsets[1], 15)
  // ③ 两帧完全无关（无重叠）：直接接下去，接缝计数 +1。
  let disjoint = stitch_plan(
    [Array::make(20 * cols, 3), Array::make(20 * cols, 200)],
    cols,
    3,
    19,
    2,
    1000,
  )
  assert_eq(disjoint.offsets.length(), 2)
  assert_eq(disjoint.appended, 1)
  assert_eq(disjoint.offsets[1], 20)
  assert_eq(disjoint.total_h, 40)
  // ④ 超上限：第二帧放不下就整帧丢掉，`truncated` 置位，总高停在第一帧。
  let capped = stitch_plan([frame(0, 20), frame(15, 20)], cols, 3, 19, 2, 30)
  assert_eq(capped.offsets.length(), 1)
  assert_true(capped.truncated)
  assert_eq(capped.total_h, 20)
  // ⑤ 空输入。
  let empty : Array[Array[Int32]] = []
  assert_eq(stitch_plan(empty, cols, 3, 19, 2, 100).total_h, 0)
}

///|
test "moon-shot 滚动：真拼一张三帧长图，逐行像素对得上" {
  // 一张"无限长纸"的像素颜色 `(y, x)` 唯一决定，跨帧可匹配、相邻行明显不同。
  //
  // 两个坑都踩过，这里写清楚为什么是现在这个式子：
  // - **必须单通道灰度**：匹配器只看亮度 `(3r+6g+b)/10`，三条独立彩色通道
  //   很容易让两个不同颜色撞到同一个亮度，匹配在错误位移上"成功"。
  // - **必须二维**：第一版用"一行一个颜色"的线性色阶 `(10 + 11y) % 246`，
  //   它会在周期整数倍处与自身对齐——200 行的回环里 `find_overlap` 在位移 92
  //   处报了 92 行重叠（真值是 25），拼出来的长图少了 67 行。行内加一个 x 维
  //   是本质修复：`((y+1)*(x+7)*37) % 251` 里每行都是一个不同的向量，
  //   251 为质数，任意非零位移都至少有一列对不上。
  let w = 8
  let v_at = fn(y : Int32, x : Int32) -> Int32 { (y + 1) * (x + 7) * 37 % 251 }
  let color_at = fn(y : Int32, x : Int32) -> Int32 {
    let v = v_at(y, x)
    (v << 16) | (v << 8) | v
  }
  // 取纸的第 y0 起 20 行当一帧。
  let frame_png = fn(y0 : Int32) {
    let rows : Array[Array[Int32]] = []
    let mut y = 0
    while y < 20 {
      let mut x = 0
      let row : Array[Int32] = []
      while x < w {
        row.push(color_at(y0 + y, x))
        x = x + 1
      }
      rows.push(row)
      y = y + 1
    }
    png_rows(rows)
  }
  let f0 = frame_png(0)
  let f1 = frame_png(10)
  let f2 = frame_png(20)
  // 签名走真解码这条路（`sig_of_png`），与 `main.mbt` 的演示链同一个入口。
  let s0 = sig_of_png(f0, scroll_cols())
  let s1 = sig_of_png(f1, scroll_cols())
  let s2 = sig_of_png(f2, scroll_cols())
  assert_eq(sig_rows(s0, scroll_cols()), 20)
  let plan = stitch_plan(
    [s0, s1, s2],
    scroll_cols(),
    scroll_min_overlap(),
    19,
    scroll_tol(),
    scroll_max_height(),
  )
  // 滚动 10 行 → 重叠 10 行（>= min_overlap 8），落点 0 / 10 / 20，总高 40。
  assert_eq(plan.offsets.length(), 3)
  assert_eq(plan.offsets[0], 0)
  assert_eq(plan.offsets[1], 10)
  assert_eq(plan.offsets[2], 20)
  assert_eq(plan.matched, 2)
  assert_eq(plan.appended, 0)
  assert_eq(plan.total_h, 40)
  let out = stitch_png([f0, f1, f2], plan.offsets, plan.total_h)
  assert_true(out.length() > 0)
  assert_eq(png_w(out), 8)
  assert_eq(png_h(out), 40)
  // 拼出来的第 y 行**必须**就是纸的第 y 行。这条同时咬三件事：贴图原点、
  // 正立方向、重叠区只贴一次（多了或少了都会让某几行对不上）。
  let c = decode_into(out, 8, 40)
  let mut y = 0
  while y < 40 {
    assert_true(px_near(px(c, 3, y), color_at(y, 3), 3))
    y = y + 1
  }
  @native-common.canvas_destroy(c)
}

///|
test "moon-shot 滚动：坏帧（空 bytes）拼出来是空包，不炸也不出黑图" {
  let empty : Array[Bytes] = []
  assert_eq(stitch_png(empty, [0], 10).length(), 0)
  assert_eq(stitch_png([b""], [0], 10).length(), 0)
  // 有帧但计划是空的（全被丢）：同样空包。
  assert_eq(stitch_png([b""], [], 10).length(), 0)
  // sig_of_png 对非 PNG 返回空签名。
  assert_eq(sig_of_png(b"not a png at all, definitely not", 32).length(), 0)
}

///|
test "moon-shot 滚动：切真图再拼回来，与源图逐像素相同" {
  // 200 行、宽 16 的"长页"，像素 `((y+1)*(x+7)*37) % 251`（二维、非周期，
  // 任意非零位移都不会整帧对齐——见上一条测试的注释）。切成互相重叠的切片再
  // 拼回去，必须与源图逐像素一致——这是整条链（切片 → 签名 → 匹配 → 计划 →
  // 贴图 → 导出）的回环判据。
  let w = 16
  let h = 200
  let color_at = fn(y : Int32, x : Int32) -> Int32 {
    let v = (y + 1) * (x + 7) * 37 % 251
    (v << 16) | (v << 8) | v
  }
  let rows : Array[Array[Int32]] = []
  let mut y = 0
  while y < h {
    let mut x = 0
    let row : Array[Int32] = []
    while x < w {
      row.push(color_at(y, x))
      x = x + 1
    }
    rows.push(row)
    y = y + 1
  }
  let src = png_rows(rows)
  let (plan, out, diff) = scroll_selftest(src, 4, scroll_cols())
  // 切片高 100、重叠 25、步长 75：4 帧覆盖 0..324，但 200 行的图只容得下
  // 第 0 帧（0..99）与第 1 帧（75..174），第 2 帧 150+100 > 200 就停了。
  assert_eq(plan.offsets.length(), 2)
  assert_eq(plan.total_h, 175)
  assert_true(out.length() > 0)
  assert_eq(png_h(out), 175)
  // 关键断言：拼出来的前 175 行与源图前 175 行逐像素相同（0 处不匹配）。
  assert_eq(diff.mismatched, 0)
  assert_eq(diff.compared, w * 175)
}
