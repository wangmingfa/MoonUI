/// MP4 封装器（`T464` 录屏 mp4 输出）：把一串 JPEG 帧装进 MP4 容器
/// （Motion JPEG：视频轨样本项用 `jpeg` 四字符码）。
///
/// 为什么是 MJPEG 而不是 H.264：H.264 编码器超出纯 MoonBit 的量级（与
/// WebP/VP8 同一条边界），而基线 JPEG 是现成的（`jpeg.mbt`）。MJPEG 体积
/// 比 H.264 大、帧间不压缩，但远小于 GIF 且不丢色彩。兼容性口径：
/// ffmpeg / ffprobe / VLC 可解；macOS 的 AVFoundation（访达缩略图、空格
/// 预览、QuickTime）也能打开并解码——前提是容器字段按规范写全（`tkhd`
/// 的启用标志、`vmhd` 的 12 字节载荷、`dinf → dref → url` 三层嵌套，
/// 缺一项 Apple 侧就整条 trak 拒绝，2026-12-03 真机回归）。
///
/// 结构：`ftyp + mdat + moov`。样本表一条 stsc（"一个 chunk 装全部样本"）、
/// 一条 stco（指向 mdat 载荷起点）；stts 由每帧实际时长 RLE 生成——录屏侧
/// 会把与上一帧逐字节相同的画面并进上一帧的时长（静态画面不重复编码），
/// 所以这里不能写死"每帧 interval"。全部大端。

///|
/// 大端 32 位。
fn mp4_u32(out : Array[Byte], v : Int32) -> Unit {
  out.push(((v >> 24) & 0xFF).to_byte())
  out.push(((v >> 16) & 0xFF).to_byte())
  out.push(((v >> 8) & 0xFF).to_byte())
  out.push((v & 0xFF).to_byte())
}

///|
/// 大端 16 位。
fn mp4_u16(out : Array[Byte], v : Int32) -> Unit {
  out.push(((v >> 8) & 0xFF).to_byte())
  out.push((v & 0xFF).to_byte())
}

///|
/// 四字符码。
fn mp4_fourcc(out : Array[Byte], s : String) -> Unit {
  let mut i = 0
  while i < s.length() {
    out.push(s[i].to_int().to_byte())
    i = i + 1
  }
}

///|
/// 完整 box：大端长度（含 8 字节头）+ fourcc + 载荷。
fn mp4_box(fcc : String, payload : Array[Byte]) -> Array[Byte] {
  let out : Array[Byte] = []
  let n = payload.length() + 8
  mp4_u32(out, n)
  mp4_fourcc(out, fcc)
  for b in payload {
    out.push(b)
  }
  out
}

///|
/// 亮度/对比度恒等的单位矩阵（mp4 定点 16.16）。
fn mp4_matrix(out : Array[Byte]) -> Unit {
  mp4_u32(out, 0x00010000)
  mp4_u32(out, 0)
  mp4_u32(out, 0)
  mp4_u32(out, 0)
  mp4_u32(out, 0x00010000)
  mp4_u32(out, 0)
  mp4_u32(out, 0)
  mp4_u32(out, 0)
  mp4_u32(out, 0x40000000)
}

///|
/// JPEG 帧序列 → MP4（MJPEG 单视频轨）。`interval_ms` 是节拍间隔（毫秒），
/// 时间刻度 1000（每帧 delta = interval_ms）。坏输入返回空包。
pub fn mp4_encode_mjpeg(
  w : Int32,
  h : Int32,
  frames : Array[Bytes],
  durations : Array[Int32],
) -> Bytes {
  let n = frames.length()
  if w <= 0 || h <= 0 || n == 0 || durations.length() != n {
    return b""
  }
  let mut dur = 0
  for d in durations {
    if d <= 0 {
      return b""
    }
    dur = dur + d
  }
  let out : Array[Byte] = []
  // ---- ftyp：major isom，兼容 isom/iso2/jpeg/mp41。 ----
  let ftyp : Array[Byte] = []
  mp4_fourcc(ftyp, "isom")
  mp4_u32(ftyp, 0x200)
  mp4_fourcc(ftyp, "isom")
  mp4_fourcc(ftyp, "iso2")
  mp4_fourcc(ftyp, "jpeg")
  mp4_fourcc(ftyp, "mp41")
  let ftyp_box = mp4_box("ftyp", ftyp)
  for b in ftyp_box {
    out.push(b)
  }
  // ---- mdat：帧依次排入。stco 指的载荷起点 = 头之后。 ----
  let mdat_payload_at = out.length() + 8
  let mdat_head : Array[Byte] = []
  mp4_u32(mdat_head, 0) // 长度占位（下面补真值）
  mp4_fourcc(mdat_head, "mdat")
  for b in mdat_head {
    out.push(b)
  }
  for f in frames {
    for b in f {
      out.push(b)
    }
  }
  // ---- stbl：样本表。 ----
  let stsd : Array[Byte] = []
  mp4_u32(stsd, 0) // version/flags
  mp4_u32(stsd, 1) // entry_count
  // VisualSampleEntry（'jpeg'）：78 字节固定头。
  mp4_u32(stsd, 78 + 8)
  mp4_fourcc(stsd, "jpeg")
  let mut r = 0
  while r < 6 {
    stsd.push(0)
    r = r + 1
  }
  mp4_u16(stsd, 1) // data_reference_index
  mp4_u16(stsd, 0) // pre_defined
  mp4_u16(stsd, 0) // reserved
  r = 0
  while r < 12 {
    stsd.push(0)
    r = r + 1
  }
  mp4_u16(stsd, w)
  mp4_u16(stsd, h)
  mp4_u32(stsd, 0x00480000) // hres 72dpi
  mp4_u32(stsd, 0x00480000) // vres
  mp4_u32(stsd, 0) // reserved
  mp4_u16(stsd, 1) // frame_count
  r = 0
  while r < 32 {
    stsd.push(0) // compressorname（空）
    r = r + 1
  }
  mp4_u16(stsd, 0x18) // depth 24
  mp4_u16(stsd, 0xFFFF) // pre_defined -1
  let stts : Array[Byte] = []
  mp4_u32(stts, 0)
  // 时长 RLE：相邻相同 delta 合并成一条记录。录屏按帧去重后，一帧可能代表
  // 好几拍（静态画面），必须用变长 duration 才能既省体积又不改变播放时长。
  let mut run_n = 0
  let mut k = 0
  while k < n {
    let d = durations[k]
    run_n = run_n + 1
    k = k + 1
    while k < n && durations[k] == d {
      k = k + 1
    }
  }
  mp4_u32(stts, run_n) // entry_count
  k = 0
  while k < n {
    let d = durations[k]
    let mut cnt = 1
    k = k + 1
    while k < n && durations[k] == d {
      cnt = cnt + 1
      k = k + 1
    }
    mp4_u32(stts, cnt) // sample_count
    mp4_u32(stts, d) // sample_delta
  }
  let stsc : Array[Byte] = []
  mp4_u32(stsc, 0)
  mp4_u32(stsc, 1) // entry_count
  mp4_u32(stsc, 1) // first_chunk
  mp4_u32(stsc, n) // samples_per_chunk
  mp4_u32(stsc, 1) // sample_description_index
  let stsz : Array[Byte] = []
  mp4_u32(stsz, 0)
  mp4_u32(stsz, 0) // sample_size = 0（非等长）
  mp4_u32(stsz, n) // sample_count
  for f in frames {
    mp4_u32(stsz, f.length())
  }
  let stco : Array[Byte] = []
  mp4_u32(stco, 0)
  mp4_u32(stco, 1) // entry_count
  mp4_u32(stco, mdat_payload_at)
  let stbl : Array[Byte] = []
  for b in mp4_box("stsd", stsd) {
    stbl.push(b)
  }
  for b in mp4_box("stts", stts) {
    stbl.push(b)
  }
  for b in mp4_box("stsc", stsc) {
    stbl.push(b)
  }
  for b in mp4_box("stsz", stsz) {
    stbl.push(b)
  }
  for b in mp4_box("stco", stco) {
    stbl.push(b)
  }
  // ---- minf：vmhd + dinf + stbl。 ----
  // vmhd 固定 12 字节载荷（version/flags + graphicsmode + opcolor×3）。
  // 多写两字节会让整个 trak 被 AVFoundation 拒绝（真机访达无缩略图 /
  // 空格无法预览的根源之一，2026-12-03）。
  let vmhd : Array[Byte] = []
  mp4_u32(vmhd, 1) // version 0 + flags 1（vmhd 规范要求 flags=1）
  mp4_u16(vmhd, 0) // graphicsmode
  mp4_u16(vmhd, 0) // opcolor[0]
  mp4_u16(vmhd, 0) // opcolor[1]
  mp4_u16(vmhd, 0) // opcolor[2]
  // dinf → dref → url 三层嵌套：url 的 version/flags 单字段写 1（自包含，
  // 无 location 串）。缺 dref 层或把 flags 写成独立字段都会被 Apple 拒绝。
  let dref : Array[Byte] = []
  mp4_u32(dref, 0) // version/flags
  mp4_u32(dref, 1) // entry_count
  let url : Array[Byte] = []
  mp4_u32(url, 1) // version 0 + flags 1（自包含）
  for b in mp4_box("url ", url) {
    dref.push(b)
  }
  let dinf = mp4_box("dinf", mp4_box("dref", dref))
  let minf : Array[Byte] = []
  for b in mp4_box("vmhd", vmhd) {
    minf.push(b)
  }
  for b in dinf {
    minf.push(b)
  }
  for b in mp4_box("stbl", stbl) {
    minf.push(b)
  }
  // ---- mdia。 ----
  let mdhd : Array[Byte] = []
  mp4_u32(mdhd, 0)
  mp4_u32(mdhd, 0) // creation
  mp4_u32(mdhd, 0) // modification
  mp4_u32(mdhd, 1000) // timescale（毫秒）
  mp4_u32(mdhd, dur)
  mp4_u16(mdhd, 0x55C4) // language "und"
  mp4_u16(mdhd, 0) // pre_defined
  let hdlr : Array[Byte] = []
  mp4_u32(hdlr, 0)
  mp4_u32(hdlr, 0) // pre_defined
  mp4_fourcc(hdlr, "vide")
  r = 0
  while r < 12 {
    hdlr.push(0)
    r = r + 1
  }
  mp4_fourcc(hdlr, "MoonShot")
  hdlr.push(0)
  let mdia : Array[Byte] = []
  for b in mp4_box("mdhd", mdhd) {
    mdia.push(b)
  }
  for b in mp4_box("hdlr", hdlr) {
    mdia.push(b)
  }
  for b in mp4_box("minf", minf) {
    mdia.push(b)
  }
  // ---- trak：tkhd + mdia。 ----
  let tkhd : Array[Byte] = []
  // version 0 + flags 7：track_enabled | in_movie | in_preview。flags=0 会让
  // 轨道处于"禁用"态，AVFoundation 打不开整个 trak（访达无缩略图 / 空格
  // 不预览的直接根源，2026-12-03）。
  mp4_u32(tkhd, 0x000007)
  mp4_u32(tkhd, 0) // creation
  mp4_u32(tkhd, 0) // modification
  mp4_u32(tkhd, 1) // track_id
  mp4_u32(tkhd, 0) // reserved
  mp4_u32(tkhd, dur) // duration
  mp4_u32(tkhd, 0) // reserved
  mp4_u32(tkhd, 0)
  mp4_u16(tkhd, 0) // layer
  mp4_u16(tkhd, 0) // alternate_group
  mp4_u16(tkhd, 0) // volume（视频轨 0）
  mp4_u16(tkhd, 0) // reserved
  mp4_matrix(tkhd)
  // 宽高 16.16 定点。
  mp4_u32(tkhd, w * 0x10000)
  mp4_u32(tkhd, h * 0x10000)
  let trak : Array[Byte] = []
  for b in mp4_box("tkhd", tkhd) {
    trak.push(b)
  }
  for b in mp4_box("mdia", mdia) {
    trak.push(b)
  }
  // ---- moov。 ----
  let mvhd : Array[Byte] = []
  mp4_u32(mvhd, 0)
  mp4_u32(mvhd, 0) // creation
  mp4_u32(mvhd, 0) // modification
  mp4_u32(mvhd, 1000) // timescale
  mp4_u32(mvhd, dur) // duration
  mp4_u32(mvhd, 0x00010000) // rate 1.0
  mp4_u16(mvhd, 0x0100) // volume 1.0
  mp4_u16(mvhd, 0) // reserved
  mp4_u32(mvhd, 0) // reserved
  mp4_u32(mvhd, 0)
  mp4_matrix(mvhd)
  r = 0
  while r < 24 {
    mvhd.push(0) // pre_defined
    r = r + 1
  }
  mp4_u32(mvhd, 2) // next_track_id
  let moov : Array[Byte] = []
  for b in mp4_box("mvhd", mvhd) {
    moov.push(b)
  }
  for b in mp4_box("trak", trak) {
    moov.push(b)
  }
  for b in mp4_box("moov", moov) {
    out.push(b)
  }
  // ---- mdat 长度回填（占位时置 0；mdat 只装帧，moov 在它之后）。 ----
  let mut mdat_len = 8
  for f in frames {
    mdat_len = mdat_len + f.length()
  }
  let at = ftyp_box.length()
  out[at] = ((mdat_len >> 24) & 0xFF).to_byte()
  out[at + 1] = ((mdat_len >> 16) & 0xFF).to_byte()
  out[at + 2] = ((mdat_len >> 8) & 0xFF).to_byte()
  out[at + 3] = (mdat_len & 0xFF).to_byte()
  Bytes::from_array(out)
}
