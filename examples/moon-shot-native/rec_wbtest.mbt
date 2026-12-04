/// `T464` 录屏的纯计算判据。都是白盒测试（不建窗）：裁剪的夹取纪律、
/// 计时文案、会话的节拍默认值。编码链（GIF）的判据在 `gif_wbtest.mbt`，
/// 这里只验"整屏 RGBA → 选区 RGBA"这一段。

///|
test "T464 rec: rgba_equal 逐字节判重" {
  let a = Bytes::from_array([1, 2, 3, 4])
  let b = Bytes::from_array([1, 2, 3, 4])
  let c = Bytes::from_array([1, 2, 3, 5])
  let d = Bytes::from_array([1, 2, 3])
  assert_true(rgba_equal(a, b))
  assert_false(rgba_equal(a, c))
  assert_false(rgba_equal(a, d))
  assert_true(rgba_equal(b"", b""))
}

///|
test "T464 rec: downscale_rgba2x 2×2 盒式平均与奇数边补齐" {
  // 4×4，每像素 (r,g,b,a)：用坐标编码，便于核对 2×2 平均。
  let src : Array[Byte] = []
  let mut y = 0
  while y < 4 {
    let mut x = 0
    while x < 4 {
      src.push((x * 40).to_byte())
      src.push((y * 40).to_byte())
      src.push(100)
      src.push(255)
      x = x + 1
    }
    y = y + 1
  }
  let got = downscale_rgba2x(Bytes::from_array(src), 4, 4)
  assert_eq(got.length(), 2 * 2 * 4)
  // 第一块是 (0,0)(1,0)(0,1)(1,1)：r = (0+40+0+40)/4 = 20，g 同理。
  assert_eq(got[0].to_int(), 20)
  assert_eq(got[1].to_int(), 20)
  assert_eq(got[2].to_int(), 100)
  assert_eq(got[3].to_int(), 255)
  // 奇数尺寸：3×3 → 2×2，边缘像素重复采样不越界。
  let odd : Array[Byte] = Array::make(3 * 3 * 4, 10)
  let small = downscale_rgba2x(Bytes::from_array(odd), 3, 3)
  assert_eq(small.length(), 2 * 2 * 4)
  assert_true(downscale_rgba2x(b"", 3, 3).length() == 0)
  assert_true(downscale_rgba2x(Bytes::from_array(odd), 0, 3).length() == 0)
}

///|
test "T464 rec: crop_rgba 基本裁剪与逐字节读数" {
  // 2×2 红绿蓝黄（每像素 4 字节）：
  let px : Array[Byte] = [
    255, 0, 0, 255, // (0,0) 红
     0, 255, 0, 255, // (1,0) 绿
     0, 0, 255, 255, // (0,1) 蓝
     255, 255, 0, 255, // (1,1) 黄
  ]
  let src = Bytes::from_array(px)
  // 裁右下 1×1：黄。
  let got = crop_rgba(src, 2, 2, 1, 1, 1, 1)
  assert_eq(got.length(), 4)
  let b255 : Byte = 255
  let b0 : Byte = 0
  assert_eq(got[0], b255)
  assert_eq(got[1], b255)
  assert_eq(got[2], b0)
  assert_eq(got[3], b255)
  // 裁左上 2×1：红 + 绿（一行两像素）。
  let top = crop_rgba(src, 2, 2, 0, 0, 2, 1)
  assert_eq(top.length(), 8)
  assert_eq(top[4], b0)
  assert_eq(top[5], b255)
}

///|
test "T464 rec: crop_rgba 夹取纪律与空结果" {
  let px : Array[Byte] = []
  let mut i = 0
  while i < 4 * 4 * 4 {
    px.push((i % 251).to_byte())
    i = i + 1
  }
  let src = Bytes::from_array(px)
  // 贴右下边越界：多出的格子被裁掉（(3,3) 起只剩 1×1），不越界读。
  let got = crop_rgba(src, 4, 4, 3, 3, 5, 5)
  assert_eq(got.length(), 4)
  // 完全越界 = 空包，调用方如实跳过。
  assert_true(crop_rgba(src, 4, 4, 4, 0, 2, 2).length() == 0)
  assert_true(crop_rgba(src, 4, 4, 0, 9, 2, 2).length() == 0)
  // 坏输入：零尺寸帧 / 零裁剪宽高。
  assert_true(crop_rgba(src, 0, 4, 0, 0, 2, 2).length() == 0)
  assert_true(crop_rgba(src, 4, 4, 0, 0, 0, 2).length() == 0)
  assert_true(crop_rgba(b"", 4, 4, 0, 0, 2, 2).length() == 0)
  // 负原点：越出图外的部分直接裁掉，两侧都夹进图内（录屏的选区先经
  // `region_px` 夹过才进来，这里只是兜底不越界读）。
  let neg = crop_rgba(src, 4, 4, -3, -3, 4, 4)
  assert_eq(neg.length(), 4)
}

///|
test "T464 rec: 计时文案与会话默认值" {
  assert_eq(rec_label(0), "0:00")
  assert_eq(rec_label(59_000), "0:59")
  assert_eq(rec_label(61_000), "1:01")
  assert_eq(rec_label(660_000), "11:00")
  // 时钟回拨按 0 计，不出负号。
  assert_eq(rec_label(-5), "0:00")
  // 会话：默认节拍 250ms，起止时间取调用方给的 now。
  let s = RecSession::new(1000)
  assert_eq(s.interval, REC_INTERVAL_MS)
  assert_eq(s.start_ms, 1000)
  assert_eq(s.last_ms, 1000)
  assert_eq(s.frames.length(), 0)
  // 帧间隔换算成 GIF 延时（百分之一秒）与无人值守那条同口径。
  assert_eq(s.interval / 10, 25)
}

///|
test "T484 rec: 解码即缩放（frame_rgba_scaled）尺寸与边界" {
  // 4×4 纯红：缩放后仍是同色，避免依赖具体平台的插值核。
  let rgba : Array[Byte] = []
  let mut i = 0
  while i < 4 * 4 {
    rgba.push(255)
    rgba.push(0)
    rgba.push(0)
    rgba.push(255)
    i = i + 1
  }
  let png = apng_rgba_png(4, 4, Bytes::from_array(rgba))
  let half = frame_rgba_scaled(png, 2, 0, 0, 2, 2)
  assert_eq(half.length(), 2 * 2 * 4)
  assert_eq(half[0], 255)
  assert_eq(half[1], 0)
  assert_eq(half[3], 255)
  // 裁右下角 1×1，尺寸正确。
  assert_eq(frame_rgba_scaled(png, 2, 1, 1, 1, 1).length(), 4)
  // 要的比缩放后的帧还大 → 空包（不越界读）。
  assert_eq(frame_rgba_scaled(png, 2, 0, 0, 3, 2).length(), 0)
  // 坏输入：空 PNG / 非正缩放比。
  assert_eq(frame_rgba_scaled(b"", 2, 0, 0, 1, 1).length(), 0)
  assert_eq(frame_rgba_scaled(png, 0, 0, 0, 1, 1).length(), 0)
}
