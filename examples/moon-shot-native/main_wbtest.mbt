///|
/// `main.mbt` 里那些"能被一次语义改动打红"的纯判断。
///
/// 只放不依赖窗口 / 屏幕授权的：`main.mbt` 是个可执行包，真窗链路没法在
/// `moon test` 里跑，但门前那道签名检查不需要窗口。

///|
/// 换底图只认 PNG：签名不对就拒绝，别拿 IHDR 偏移去读任意文件。
///
/// 咬的是"只判长度 `>= 24`"那种写法：一段 24 字节的文本也能过，宽高读到
/// `774778414×774778414`（真跑见过），后面只会以"解码失败 → 烧入失败 →
/// 回落"收场，用户看到的却是"已换底图"。真跑判据：`MOON_SHOT_DEMO_OPEN`
/// 指向一个非 PNG 文件时打印拒绝，底图与 scale 都不动。
test "moon-shot：非 PNG 换不进来" {
  // 合法签名
  let png = b"\x89PNG\r\n\x1a\n" + Bytes::make(16, 0)
  assert_true(is_png(png))
  // 24 字节但签名不对（真跑里那份文本文件）。`@utf8.encode` 不含结尾 NUL，
  // 所以这里写满 24 个字符——`String::to_bytes` 带 NUL 的老写法会多 1 字节。
  let txt = @utf8.encode("not a png at all........")
  assert_true(txt.length() >= 24)
  assert_false(is_png(txt))
  // 只有签名、没到 24 字节：也算不合格（IHDR 读不到）
  assert_false(is_png(b"\x89PNG\r\n\x1a\n"))
}
