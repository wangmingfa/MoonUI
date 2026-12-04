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
test "T464 rec: rev_frames 翻成时间正序（偶数/奇数/空）" {
  let a = Bytes::from_array([1])
  let b = Bytes::from_array([2])
  let c = Bytes::from_array([3])
  let ev : Array[Bytes] = [a, b, c, c]
  rev_frames(ev)
  assert_true(rgba_equal(ev[0], c))
  assert_true(rgba_equal(ev[1], c))
  assert_true(rgba_equal(ev[2], b))
  assert_true(rgba_equal(ev[3], a))
  let od : Array[Bytes] = [a, b, c]
  rev_frames(od)
  assert_true(rgba_equal(od[0], c))
  assert_true(rgba_equal(od[1], b))
  assert_true(rgba_equal(od[2], a))
  let empty : Array[Bytes] = []
  rev_frames(empty)
  assert_eq(empty.length(), 0)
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
test "T464 rec: 录制浮条落点——贴选区外侧，放不下就贴顶居中" {
  let (w, h) = rec_hud_size()
  assert_eq(w, 176.0)
  assert_eq(h, 34.0)
  // 没选区：顶部居中。
  let (x0, y0) = rec_hud_pos(None, 800.0, 600.0)
  assert_eq(x0, (800.0 - w) / 2.0)
  assert_eq(y0, 8.0)
  // 选区在中间、下方放得下：贴选区右下角。
  let r = Rect::new(100.0, 100.0, 500.0, 300.0)
  let (x1, y1) = rec_hud_pos(Some(r), 800.0, 600.0)
  assert_eq(x1, 100.0)
  assert_eq(y1, 308.0)
  // 选区贴底：改放上方。
  let rb = Rect::new(100.0, 400.0, 500.0, 592.0)
  let (x2, y2) = rec_hud_pos(Some(rb), 800.0, 600.0)
  assert_eq(x2, 100.0)
  assert_eq(y2, 400.0 - 8.0 - h)
  // 选区铺满屏：贴顶居中（mac 上另有窗口排除，不会被拍进成片）。
  let rf = Rect::new(0.0, 0.0, 800.0, 600.0)
  let (x3, y3) = rec_hud_pos(Some(rf), 800.0, 600.0)
  assert_eq(x3, (800.0 - w) / 2.0)
  assert_eq(y3, 8.0)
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
  // `T464`：默认按 1:1 抓帧，Retina 起录时由调用方改成 2。
  assert_eq(s.ds, 1)
}

///|
/// `T464`：平台直解 PNG 的矩形口径——裁的是 (x,y) 起的 w×h，行序仍是
/// 图的自上而下（不是上下颠倒）。Windows/Linux 缺席时返回空包，这里只验
/// 契约不判失败（调用方会回落画布路径）。
test "T464 png 直解按矩形裁且行序朝下" {
  let w = 4
  let h = 4
  let c = @native-common.canvas_create() catch { _ => fail("canvas_create") }
  @native-common.canvas_begin_frame(c, w, h) catch {
    _ => fail("begin")
  }
  let mut y = 0
  while y < h {
    let mut x = 0
    while x < w {
      let rgb = ((y * 16 + x) * 0x010101 : Int32)
      @native-common.canvas_fill_rect(c, x, y, 1, 1, rgb~) catch {
        _ => ()
      }
      x = x + 1
    }
    y = y + 1
  }
  @native-common.canvas_end_frame(c) catch {
    _ => fail("end")
  }
  let png = @native-common.canvas_export_png(c, 0, 0, w, h)
  let _ = @native-common.canvas_destroy(c) catch { _ => () }
  let crop = @native-common.native_png_rgba_crop(png, 1, 1, 2, 2)
  if crop.length() == 0 {
    return
  }
  assert_eq(crop.length(), 16)
  // 左上 = 图 (1,1)：0x11；右下 = 图 (2,2)：0x22。
  assert_eq(crop[0].to_int(), 0x11)
  assert_eq(crop[1].to_int(), 0x11)
  assert_eq(crop[2].to_int(), 0x11)
  assert_eq(crop[12].to_int(), 0x22)
  assert_eq(crop[13].to_int(), 0x22)
  assert_eq(crop[14].to_int(), 0x22)
  // alpha 不透明。
  assert_eq(crop[3].to_int(), 0xFF)
  assert_eq(crop[15].to_int(), 0xFF)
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
