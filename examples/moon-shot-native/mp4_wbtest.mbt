/// MP4 封装器的判据：结构取证。不引解码器——顶层 box 遍历、mdat 里逐字节
/// 对回帧载荷、stco 指向 mdat 载荷起点、stsz 样本数与逐帧大小。真解码
/// （ffprobe 数帧）走真机判据，见 `TODO.md` T464 条目。

///|
/// 大端 32 位读数（测试用）。
fn mp4_test_u32(b : Bytes, at : Int32) -> Int32 {
  b[at].to_int() * 0x1000000 +
  b[at + 1].to_int() * 0x10000 +
  b[at + 2].to_int() * 0x100 +
  b[at + 3].to_int()
}

///|
/// 在 [at, end) 里字节级找 fourcc（moov 里的 box 是多层嵌套，top-level
/// 步进走不进去；这些四字符码在缓冲区里各只出现一次，朴素扫描即可）。
fn mp4_test_find(b : Bytes, fcc : String, at : Int32, end : Int32) -> Int32 {
  let c0 = fcc[0].to_int()
  let c1 = fcc[1].to_int()
  let c2 = fcc[2].to_int()
  let c3 = fcc[3].to_int()
  let mut p = at
  while p + 4 <= end {
    if b[p].to_int() == c0 &&
      b[p + 1].to_int() == c1 &&
      b[p + 2].to_int() == c2 &&
      b[p + 3].to_int() == c3 {
      return p
    }
    p = p + 1
  }
  -1
}

///|
test "moon-shot MP4：顶层结构、mdat 载荷与样本表" {
  let f0 : Array[Byte] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
  let f1 : Array[Byte] = [11, 12, 13, 14]
  let frames : Array[Bytes] = [Bytes::from_array(f0), Bytes::from_array(f1)]
  let mp4 = mp4_encode_mjpeg(64, 32, frames, [250, 500])
  assert_true(mp4.length() > 0)
  let total = mp4.length()
  // 顶层三个 box：ftyp、mdat、moov，依次相接直到结尾。
  let s0 = mp4_test_u32(mp4, 0)
  let s1 = mp4_test_u32(mp4, s0)
  let s2 = mp4_test_u32(mp4, s0 + s1)
  assert_eq(s0 + s1 + s2, total)
  // ftyp 的 major brand 是 isom。
  assert_eq(mp4[8].to_int(), 'i'.to_int())
  assert_eq(mp4[9].to_int(), 's'.to_int())
  // mdat 载荷 = 两帧背靠背。find 返回的是 fourcc 位置（= box 头 +4），
  // 所以载荷起点 = mdat_at + 4。
  let b11 : Byte = 11
  let b14 : Byte = 14
  let mdat_at = mp4_test_find(mp4, "mdat", 0, total)
  assert_true(mdat_at >= 0)
  assert_eq(mp4[mdat_at + 4 + 10], b11)
  assert_eq(mp4[mdat_at + 4 + 10 + 3], b14)
  // moov：stco 的唯一条目要指向 mdat 载荷起点；stsz 数 2 帧。
  let moov_at = mp4_test_find(mp4, "moov", 0, total)
  assert_true(moov_at >= 0)
  let stco_at = mp4_test_find(mp4, "stco", moov_at, total)
  // stco：fourcc 后 4 字节 version/flags + 4 字节 entry_count → 首条目 +12。
  assert_eq(mp4_test_u32(mp4, stco_at + 12), mdat_at + 4)
  let stsz_at = mp4_test_find(mp4, "stsz", moov_at, total)
  // stsz：+4 version/flags，+8 sample_size（非等长为 0），+12 sample_count，
  // +16 起逐帧大小。
  assert_eq(mp4_test_u32(mp4, stsz_at + 12), 2) // sample_count
  assert_eq(mp4_test_u32(mp4, stsz_at + 16), 10) // 第一帧大小
  assert_eq(mp4_test_u32(mp4, stsz_at + 20), 4) // 第二帧大小
}

///|
test "moon-shot MP4：tkhd 启用标志、vmhd 尺寸、dinf/dref/url 嵌套" {
  // 真机回归（2026-12-03）：访达无缩略图、空格不能预览。ffmpeg 能解但
  // AVFoundation 报 "Cannot Open"（0 条视频轨）。三处修复的守卫：
  // ①tkhd flags=0（轨道禁用）→ 7；②vmhd 多写 2 字节（22 字节 box）→ 20；
  // ③dinf 里缺 dref 层、url 的 version/flags 写成独立字段。
  let f : Array[Byte] = [1, 2, 3]
  let mp4 = mp4_encode_mjpeg(8, 8, [Bytes::from_array(f)], [250])
  let total = mp4.length()
  let tkhd_at = mp4_test_find(mp4, "tkhd", 0, total)
  assert_true(tkhd_at >= 0)
  // fourcc 位置 = box 头 + 4；version/flags 在 fourcc 之后 4 字节。
  assert_eq(mp4_test_u32(mp4, tkhd_at + 4) & 0xFFFFFF, 7)
  let vmhd_at = mp4_test_find(mp4, "vmhd", 0, total)
  assert_true(vmhd_at >= 0)
  assert_eq(mp4_test_u32(mp4, vmhd_at - 4), 20) // box 总长（含 8 字节头）
  assert_eq(mp4_test_u32(mp4, vmhd_at + 4) & 0xFFFFFF, 1)
  let dinf_at = mp4_test_find(mp4, "dinf", 0, total)
  assert_true(dinf_at >= 0)
  assert_eq(mp4_test_u32(mp4, dinf_at - 4), 36) // 8 + dref(28)
  let dref_at = mp4_test_find(mp4, "dref", dinf_at, total)
  assert_true(dref_at > dinf_at)
  assert_eq(mp4_test_u32(mp4, dref_at - 4), 28) // 8 + 8 + url(12)
  let url_at = mp4_test_find(mp4, "url ", dref_at, total)
  assert_true(url_at > dref_at)
  assert_eq(mp4_test_u32(mp4, url_at - 4), 12)
  assert_eq(mp4_test_u32(mp4, url_at + 4), 1) // 自包含
}

///|
test "moon-shot MP4：变长帧时长按 RLE 写 stts" {
  // 帧去重后一帧可能代表多拍（静态画面），stts 必须写变长 delta，且相邻
  // 相同 delta 合并成一条记录。3 帧 [250,500,500] → 2 条记录 +
  // mdhd duration = 1250。
  let f : Array[Byte] = [1, 2, 3]
  let frames : Array[Bytes] = [
    Bytes::from_array(f),
    Bytes::from_array(f),
    Bytes::from_array(f),
  ]
  let mp4 = mp4_encode_mjpeg(8, 8, frames, [250, 500, 500])
  let total = mp4.length()
  let stts_at = mp4_test_find(mp4, "stts", 0, total)
  assert_true(stts_at >= 0)
  assert_eq(mp4_test_u32(mp4, stts_at + 8), 2) // entry_count
  // 第一条：count=1, delta=250；第二条：count=2, delta=500。
  assert_eq(mp4_test_u32(mp4, stts_at + 12), 1)
  assert_eq(mp4_test_u32(mp4, stts_at + 16), 250)
  assert_eq(mp4_test_u32(mp4, stts_at + 20), 2)
  assert_eq(mp4_test_u32(mp4, stts_at + 24), 500)
  let mdhd_at = mp4_test_find(mp4, "mdhd", 0, total)
  assert_eq(mp4_test_u32(mp4, mdhd_at + 20), 1250) // duration
}

///|
test "moon-shot MP4：坏输入返回空包" {
  let f : Array[Byte] = [1, 2, 3]
  assert_true(
    mp4_encode_mjpeg(0, 8, [Bytes::from_array(f)], [250]).length() == 0,
  )
  assert_true(
    mp4_encode_mjpeg(8, 0, [Bytes::from_array(f)], [250]).length() == 0,
  )
  assert_true(mp4_encode_mjpeg(8, 8, [], []).length() == 0)
  assert_true(mp4_encode_mjpeg(8, 8, [Bytes::from_array(f)], [0]).length() == 0)
  // 时长条数与帧数不一致也拒绝。
  assert_true(mp4_encode_mjpeg(8, 8, [Bytes::from_array(f)], []).length() == 0)
  assert_true(
    mp4_encode_mjpeg(8, 8, [Bytes::from_array(f)], [250, 250]).length() == 0,
  )
}

///|
test "moon-shot MP4：avc1 样本项、avcC 参数集与 stss 同步样本表" {
  // H.264 轨（`T464`）：样本项四字符码必须是 avc1（不是 jpeg），stsd 里
  // 挂 avcC（SPS/PPS），stss 列出关键帧的 1-based 样本号。
  let s0 : Array[Byte] = [0, 0, 0, 1, 0x67, 1, 2, 3]
  let s1 : Array[Byte] = [0, 0, 0, 1, 0x41, 4, 5]
  let s2 : Array[Byte] = [0, 0, 0, 1, 0x41, 6, 7]
  let samples : Array[Bytes] = [
    Bytes::from_array(s0),
    Bytes::from_array(s1),
    Bytes::from_array(s2),
  ]
  let avcc : Array[Byte] = [
    1, 0x64, 0, 0x1F, 0xFF, 0xE1, 0, 2, 0x67, 0x42, 1, 0, 2, 0x68, 0xCE,
  ]
  let mp4 = mp4_encode_h264(
    16,
    16,
    samples,
    [250, 250, 500],
    Bytes::from_array(avcc),
    [true, false, false],
  )
  assert_true(mp4.length() > 0)
  let total = mp4.length()
  // ftyp 的兼容品牌里有 avc1。
  assert_true(mp4_test_find(mp4, "avc1", 0, 64) >= 0)
  // stsd 样本项与 avcC 在且载荷对得上。
  let avcc_at = mp4_test_find(mp4, "avcC", 0, total)
  assert_true(avcc_at >= 0)
  assert_eq(mp4[avcc_at + 4].to_int(), 1) // configurationVersion
  assert_eq(mp4[avcc_at + 9].to_int(), 0xE1) // 一组 SPS
  // stss：一条记录，第 1 个样本同步。
  let stss_at = mp4_test_find(mp4, "stss", 0, total)
  assert_true(stss_at >= 0)
  assert_eq(mp4_test_u32(mp4, stss_at + 8), 1) // entry_count
  assert_eq(mp4_test_u32(mp4, stss_at + 12), 1) // sample_number
  // stsz 仍逐样本记长度，mdat 里样本背靠背。
  let stsz_at = mp4_test_find(mp4, "stsz", 0, total)
  assert_eq(mp4_test_u32(mp4, stsz_at + 12), 3)
  assert_eq(mp4_test_u32(mp4, stsz_at + 16), 8)
  // stts 变长：250×2 + 500×1。
  let stts_at = mp4_test_find(mp4, "stts", 0, total)
  assert_eq(mp4_test_u32(mp4, stts_at + 8), 2)
  assert_eq(mp4_test_u32(mp4, stts_at + 12), 2)
  assert_eq(mp4_test_u32(mp4, stts_at + 16), 250)
  assert_eq(mp4_test_u32(mp4, stts_at + 20), 1)
  assert_eq(mp4_test_u32(mp4, stts_at + 24), 500)
}

///|
test "moon-shot MP4：H.264 坏输入返回空包" {
  let s : Array[Byte] = [0, 0, 0, 1, 0x41]
  let samples : Array[Bytes] = [Bytes::from_array(s)]
  // 没有 avcC（编码器还没出参数集）。
  assert_true(
    mp4_encode_h264(16, 16, samples, [250], b"", [true]).length() == 0,
  )
  // 帧数与同步标记数不一致。
  assert_true(
    mp4_encode_h264(
      16,
      16,
      samples,
      [250],
      Bytes::from_array([1, 0x64, 0, 0x1F, 0xFF]),
      [],
    ).length() ==
    0,
  )
  // 无样本。
  assert_true(
    mp4_encode_h264(
      16,
      16,
      [],
      [],
      Bytes::from_array([1, 0x64, 0, 0x1F, 0xFF]),
      [],
    ).length() ==
    0,
  )
}
