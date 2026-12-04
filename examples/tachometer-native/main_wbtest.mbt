///|
/// 仪表盘自检：指针角度、极坐标、静止 / 轰油两种状态，以及引擎声 PCM 的
/// WAV 头。都是纯计算，不需要真窗——这张表盘"转得对不对"和"声对不对"
/// 全靠这几条函数，绘制 / 音频命令只是把它们落到画布与声卡上。

///|
fn near(a : Double, b : Double) -> Bool {
  let d = a - b
  (if d < 0.0 { -d } else { d }) < 0.000001
}

///|
test "指针角度：0 / 半程 / 满量程落在 135° / 270° / 405°" {
  assert_true(near(rpm_angle(0.0), 135.0))
  assert_true(near(rpm_angle(4000.0), 270.0))
  assert_true(near(rpm_angle(8000.0), 405.0))
  // 越界夹住，指针不会转出表盘
  assert_true(near(rpm_angle(-100.0), 135.0))
  assert_true(near(rpm_angle(9999.0), 405.0))
}

///|
test "极坐标：y 向下、角度顺时针为正，270° 指正上方" {
  let (x1, y1) = polar(100.0, 100.0, 50.0, 270.0)
  assert_true(near(x1, 100.0))
  assert_true(near(y1, 50.0))
  let (x2, y2) = polar(100.0, 100.0, 50.0, 90.0)
  assert_true(near(x2, 100.0))
  assert_true(near(y2, 150.0))
  let (x3, y3) = polar(100.0, 100.0, 50.0, 0.0)
  assert_true(near(x3, 150.0))
  assert_true(near(y3, 100.0))
}

///|
test "默认静止：不给油门，表盘一直停在 0" {
  let g = Gauge::new()
  let mut i = 0
  while i < 300 {
    g.step(16.0)
    assert_true(near(g.rpm, 0.0))
    assert_true(near(g.needle, 0.0))
    assert_true(!g.revving())
    i = i + 1
  }
  assert_true(near(gauge_speed(g.needle), 0.0))
  assert_eq(gauge_gear(g.needle), 1)
}

///|
test "踩油门：转速与指针一起抬起来，松开回落到 0" {
  let g = Gauge::new()
  g.press()
  // 按住 1.6 秒：目标转速已过红线一半，指针（12/s 低通）也有明显滞后但已抬起
  let mut i = 0
  while i < 100 {
    g.step(16.0)
    i = i + 1
  }
  assert_true(g.revving())
  assert_true(g.rpm > 5000.0)
  assert_true(g.needle > 4000.0)
  // 长时间按住不会超过满量程（红线限位）
  let mut j = 0
  while j < 200 {
    g.step(16.0)
    assert_true(g.rpm <= rpm_max)
    j = j + 1
  }
  g.release()
  // 0.9 秒的点击尾量 + 回落，6.5 秒足够回到静止
  let mut k = 0
  while k < 400 {
    g.step(16.0)
    k = k + 1
  }
  assert_true(!g.revving())
  assert_true(near(g.rpm, 0.0))
  assert_true(g.needle < 50.0)
}

///|
test "引擎音高：怠速最低、红线最高，随转速单调" {
  assert_eq(rev_pitch_pm(0.0), pitch_lo)
  assert_eq(rev_pitch_pm(rpm_max), pitch_hi)
  let mid = rev_pitch_pm(4000.0)
  assert_true(mid > pitch_lo)
  assert_true(mid < pitch_hi)
  assert_true(rev_pitch_pm(6000.0) > mid)
  // 越界也夹在两端，不会把速率推到平台之外
  assert_eq(rev_pitch_pm(-500.0), pitch_lo)
  assert_eq(rev_pitch_pm(20000.0), pitch_hi)
}

///|
test "踏板命中：只有油门一只，框内 0 框外不中" {
  let p = pedal_layout(760.0, 560.0)
  assert_true(pedal_at(p, 660.0, 510.0))
  assert_true(!pedal_at(p, 500.0, 510.0))
  assert_true(!pedal_at(p, 660.0, 300.0))
}

///|
/// 读 WAV 头里的小端整数（测试专用，只覆盖本示例用到的两个宽度）。
fn read_le(wav : Bytes, offset : Int32, width : Int32) -> Int32 {
  let mut v = 0
  let mut i = 0
  while i < width {
    v = v | (wav.at(offset + i).to_int() << (8 * i))
    i = i + 1
  }
  v
}

///|
test "引擎声 PCM：WAV 头合法、长度对得上、采样率 22050 单声道 16bit" {
  let wav = engine_roar_wav()
  // 44 字节头 + 2 秒 × 22050 × 2 字节 = 44 + 88200
  assert_eq(wav.length(), 88244)
  assert_eq(read_le(wav, 0, 1), 0x52) // 'R'
  assert_eq(read_le(wav, 1, 1), 0x49) // 'I'
  assert_eq(read_le(wav, 2, 1), 0x46) // 'F'
  assert_eq(read_le(wav, 3, 1), 0x46) // 'F'
  assert_eq(read_le(wav, 4, 4), 44 + 88200 - 8) // RIFF 块长
  assert_eq(read_le(wav, 8, 1), 0x57) // 'W'
  assert_eq(read_le(wav, 20, 2), 1) // PCM
  assert_eq(read_le(wav, 22, 2), 1) // 单声道
  assert_eq(read_le(wav, 24, 4), 22050) // 采样率
  assert_eq(read_le(wav, 28, 4), 44100) // 字节率 = 采样率 × 2
  assert_eq(read_le(wav, 32, 2), 2) // 块对齐
  assert_eq(read_le(wav, 34, 2), 16) // 位深
  assert_eq(read_le(wav, 40, 4), 88200) // data 块长
}
