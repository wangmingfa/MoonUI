/* 录屏 H.264 视频轨（`T477`，Linux / GTK4）。
 *
 * 由 adapter_native_gtk.c 原样 #include（与其余 *_gtk.inc 同一约定）。这一片
 * 只做一件事：把 MoonBit 送来的 RGBA 帧喂给 libavcodec 的 H.264 编码器，吐出
 * 与 macOS / Windows 同形状的 AVCC 样本（4 字节 NAL 长度前缀）+ SPS/PPS。
 *
 * 后端顺序：`h264_vaapi`（硬件 VAAPI）→ `libx264`（软件回退）→ 都没有就
 * 返回 0，MoonBit 落回 MJPEG。没有直接调 libva：VAAPI 编码要自己写 SPS/PPS、
 * 按驱动能力拼 packed header、再处理 low-power 与普通 entrypoint 的分叉，
 * 各家驱动行为还不一致；libavcodec 的 `h264_vaapi` 已经把这些收口好了，仍然
 * 是硬件 VAAPI，只是多一个 libavcodec/libavutil 的运行期依赖。
 *
 * 构建期用 pkg-config 探测 libavcodec + libavutil：探测到就定义
 * `MOONUI_HAVE_AVCODEC` 并链进来；没有就编成空桩（与 Windows / Linux 的
 * 优雅降级同一条口径，绝不把构建卡死）。
 *
 * 帧同步：编码器可能攒帧，`encode` 只返回当下就绪的样本，剩下的靠 `flush`
 * 在收尾时排空（共享 ABI 里那条 `moonui_native_vt_flush`）。
 * 本机没有 Linux 真机：这一份只有「macOS 上同源编过 + 本机 libx264 真跑」
 * 的取证，VAAPI 分支要等真 Linux 读数。
 */

#if !defined(MOONUI_HAVE_AVCODEC)

/* 没有 libavcodec：保持与另外两端一致的符号形状，让录屏落回 MJPEG。 */

moonui_ptr moonui_native_vt_create(int width, int height, int fps,
                                   int bitrate) {
  (void)width;
  (void)height;
  (void)fps;
  (void)bitrate;
  return 0;
}

moonbit_bytes_t moonui_native_vt_encode(moonui_ptr session, const char *rgba,
                                        int rgba_len, int pts_ms) {
  (void)session;
  (void)rgba;
  (void)rgba_len;
  (void)pts_ms;
  return moonbit_make_bytes(0, 0);
}

moonbit_bytes_t moonui_native_vt_flush(moonui_ptr session) {
  (void)session;
  return moonbit_make_bytes(0, 0);
}

int moonui_native_vt_last_key(moonui_ptr session) {
  (void)session;
  return 0;
}

moonbit_bytes_t moonui_native_vt_avcc(moonui_ptr session) {
  (void)session;
  return moonbit_make_bytes(0, 0);
}

void moonui_native_vt_destroy(moonui_ptr session) { (void)session; }

#else /* MOONUI_HAVE_AVCODEC */

#include <libavcodec/avcodec.h>
#include <libavutil/frame.h>
#include <libavutil/hwcontext.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libavutil/pixfmt.h>

#include <stdlib.h>
#include <string.h>

typedef struct {
  uint8_t *data;
  size_t len;
  int key;
} MoonuiVtGtkPacket;

typedef struct {
  AVCodecContext *ctx;
  AVBufferRef *hw_device;
  int width;
  int height;
  int fps;
  int hw;
  int drained;
  int last_key;
  AVFrame *sw_frame;
  AVFrame *hw_frame;
  AVPacket *pkt;
  MoonuiVtGtkPacket *queue;
  int queue_count;
  int queue_cap;
  uint8_t *sps;
  size_t sps_len;
  uint8_t *pps;
  size_t pps_len;
} MoonuiVtGtkSession;

void moonui_native_vt_destroy(moonui_ptr handle);

static int moonui_vt_gtk_push(MoonuiVtGtkSession *s, uint8_t *data, size_t len,
                              int key) {
  int cap;
  MoonuiVtGtkPacket *q;
  if (s->queue_count >= s->queue_cap) {
    cap = s->queue_cap > 0 ? s->queue_cap * 2 : 4;
    q = (MoonuiVtGtkPacket *)realloc(
        s->queue, (size_t)cap * sizeof(MoonuiVtGtkPacket));
    if (q == NULL) {
      free(data);
      return 0;
    }
    s->queue = q;
    s->queue_cap = cap;
  }
  s->queue[s->queue_count].data = data;
  s->queue[s->queue_count].len = len;
  s->queue[s->queue_count].key = key;
  s->queue_count++;
  return 1;
}

static moonbit_bytes_t moonui_vt_gtk_take(MoonuiVtGtkSession *s) {
  MoonuiVtGtkPacket p;
  moonbit_bytes_t out;
  int i;
  if (s == NULL || s->queue_count <= 0) {
    return moonbit_make_bytes(0, 0);
  }
  p = s->queue[0];
  for (i = 1; i < s->queue_count; i++) {
    s->queue[i - 1] = s->queue[i];
  }
  s->queue_count--;
  s->last_key = p.key;
  out = moonbit_make_bytes((int)p.len, 0);
  memcpy(out, p.data, p.len);
  free(p.data);
  return out;
}

static void moonui_vt_gtk_keep_param(MoonuiVtGtkSession *s, const uint8_t *nal,
                                     size_t len) {
  uint8_t type;
  if (len == 0) {
    return;
  }
  type = (uint8_t)(nal[0] & 0x1F);
  if (type == 7 && s->sps == NULL) {
    s->sps = (uint8_t *)malloc(len);
    if (s->sps != NULL) {
      memcpy(s->sps, nal, len);
      s->sps_len = len;
    }
  } else if (type == 8 && s->pps == NULL) {
    s->pps = (uint8_t *)malloc(len);
    if (s->pps != NULL) {
      memcpy(s->pps, nal, len);
      s->pps_len = len;
    }
  }
}

static size_t moonui_vt_gtk_find_start(const uint8_t *d, size_t len,
                                       size_t from, size_t *code) {
  size_t i;
  for (i = from; i + 3 <= len; i++) {
    if (d[i] == 0 && d[i + 1] == 0) {
      if (d[i + 2] == 1) {
        *code = 3;
        return i;
      }
      if (i + 4 <= len && d[i + 2] == 0 && d[i + 3] == 1) {
        *code = 4;
        return i;
      }
    }
  }
  return len;
}

/* 样本统一成 AVCC（4 字节 NAL 长度前缀），顺带抽 SPS/PPS 与关键帧标记。
 * 与 Windows 那份同一套规则（FFmpeg 的 H.264 编码器默认吐 Annex B）。 */
static int moonui_vt_gtk_ingest(MoonuiVtGtkSession *s, const uint8_t *data,
                                size_t len, int clean) {
  size_t first;
  size_t code = 0;
  size_t scan;
  size_t start;
  size_t next;
  size_t nal_len;
  size_t total;
  size_t o;
  uint8_t *out;
  int key = clean ? 1 : 0;
  if (len == 0) {
    return 0;
  }
  first = moonui_vt_gtk_find_start(data, len, 0, &code);
  if (first >= len) {
    /* 已是 AVCC（extradata / 某些 muxer 形态）。 */
    size_t p = 0;
    while (p + 4 <= len) {
      size_t n = ((size_t)data[p] << 24) | ((size_t)data[p + 1] << 16) |
                 ((size_t)data[p + 2] << 8) | (size_t)data[p + 3];
      if (n == 0 || p + 4 + n > len) {
        break;
      }
      moonui_vt_gtk_keep_param(s, data + p + 4, n);
      if ((data[p + 4] & 0x1F) == 5) {
        key = 1;
      }
      p += 4 + n;
    }
    out = (uint8_t *)malloc(len);
    if (out == NULL) {
      return 0;
    }
    memcpy(out, data, len);
    return moonui_vt_gtk_push(s, out, len, key);
  }
  /* Annex B：第一遍求 AVCC 总长（去掉 NAL 末尾的 trailing_zero_8bits）。 */
  total = 0;
  scan = first;
  while (scan < len) {
    start = scan + code;
    next = moonui_vt_gtk_find_start(data, len, start, &code);
    nal_len = (next < len ? next : len) - start;
    while (nal_len > 0 && data[start + nal_len - 1] == 0) {
      nal_len--;
    }
    if (nal_len > 0) {
      total += 4 + nal_len;
    }
    scan = next;
  }
  if (total == 0) {
    return 0;
  }
  out = (uint8_t *)malloc(total);
  if (out == NULL) {
    return 0;
  }
  o = 0;
  code = 0;
  scan = first;
  while (scan < len) {
    start = scan + code;
    next = moonui_vt_gtk_find_start(data, len, start, &code);
    nal_len = (next < len ? next : len) - start;
    while (nal_len > 0 && data[start + nal_len - 1] == 0) {
      nal_len--;
    }
    if (nal_len > 0) {
      moonui_vt_gtk_keep_param(s, data + start, nal_len);
      if ((data[start] & 0x1F) == 5) {
        key = 1;
      }
      out[o + 0] = (uint8_t)((nal_len >> 24) & 0xFF);
      out[o + 1] = (uint8_t)((nal_len >> 16) & 0xFF);
      out[o + 2] = (uint8_t)((nal_len >> 8) & 0xFF);
      out[o + 3] = (uint8_t)(nal_len & 0xFF);
      memcpy(out + o + 4, data + start, nal_len);
      o += 4 + nal_len;
    }
    scan = next;
  }
  return moonui_vt_gtk_push(s, out, o, key);
}

/* extradata 可能是 Annex B（x264 / vaapi 的默认形态），也可能是 avcC 载荷
 * （首字节 1）。两种都认，SPS/PPS 只留第一份。 */
static void moonui_vt_gtk_params(MoonuiVtGtkSession *s, const uint8_t *data,
                                 int size) {
  if (data == NULL || size <= 0) {
    return;
  }
  if (data[0] == 1 && size >= 7) {
    int pos = 5;
    int num_sps = data[pos++] & 0x1F;
    int k;
    for (k = 0; k < num_sps && pos + 2 <= size; k++) {
      int n = (data[pos] << 8) | data[pos + 1];
      pos += 2;
      if (n <= 0 || pos + n > size) {
        break;
      }
      moonui_vt_gtk_keep_param(s, data + pos, (size_t)n);
      pos += n;
    }
    if (pos < size) {
      int num_pps = data[pos++];
      for (k = 0; k < num_pps && pos + 2 <= size; k++) {
        int n = (data[pos] << 8) | data[pos + 1];
        pos += 2;
        if (n <= 0 || pos + n > size) {
          break;
        }
        moonui_vt_gtk_keep_param(s, data + pos, (size_t)n);
        pos += n;
      }
    }
    return;
  }
  /* Annex B */
  {
    size_t code = 0;
    size_t scan = moonui_vt_gtk_find_start(data, (size_t)size, 0, &code);
    while (scan < (size_t)size) {
      size_t start = scan + code;
      size_t next = moonui_vt_gtk_find_start(data, (size_t)size, start, &code);
      size_t n = (next < (size_t)size ? next : (size_t)size) - start;
      while (n > 0 && data[start + n - 1] == 0) {
        n--;
      }
      if (n > 0) {
        moonui_vt_gtk_keep_param(s, data + start, n);
      }
      scan = next;
    }
  }
}

/* RGBA → Y 平面 + 2×2 平均的 U/V（NV12 交错，或 YUV420P 三平面）。 */
static void moonui_vt_gtk_fill(AVFrame *f, const uint8_t *rgba, int w, int h,
                               int nv12) {
  int x;
  int y;
  for (y = 0; y < h; y++) {
    uint8_t *dy = f->data[0] + (size_t)y * f->linesize[0];
    const uint8_t *sy = rgba + (size_t)y * (size_t)w * 4;
    for (x = 0; x < w; x++) {
      int r = sy[x * 4 + 0];
      int g = sy[x * 4 + 1];
      int b = sy[x * 4 + 2];
      dy[x] = (uint8_t)(((66 * r + 129 * g + 25 * b + 128) >> 8) + 16);
    }
  }
  for (y = 0; y < h / 2; y++) {
    uint8_t *du = f->data[1] + (size_t)y * f->linesize[1];
    uint8_t *dv = nv12 ? NULL : f->data[2] + (size_t)y * f->linesize[2];
    for (x = 0; x < w / 2; x++) {
      int r = 0;
      int g = 0;
      int b = 0;
      int k;
      for (k = 0; k < 4; k++) {
        const uint8_t *p = rgba +
                           ((size_t)(y * 2 + (k >> 1)) * (size_t)w +
                            (size_t)(x * 2 + (k & 1))) *
                               4;
        r += p[0];
        g += p[1];
        b += p[2];
      }
      r >>= 2;
      g >>= 2;
      b >>= 2;
      if (nv12) {
        du[x * 2 + 0] =
            (uint8_t)(((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128);
        du[x * 2 + 1] =
            (uint8_t)(((112 * r - 94 * g - 18 * b + 128) >> 8) + 128);
      } else {
        du[x] = (uint8_t)(((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128);
        dv[x] = (uint8_t)(((112 * r - 94 * g - 18 * b + 128) >> 8) + 128);
      }
    }
  }
}

static int moonui_vt_gtk_open(MoonuiVtGtkSession *s, const char *name, int w,
                              int h, int fps, int bitrate) {
  const AVCodec *codec = avcodec_find_encoder_by_name(name);
  AVCodecContext *c;
  int hw;
  if (codec == NULL) {
    return 0;
  }
  hw = strcmp(name, "h264_vaapi") == 0;
  c = avcodec_alloc_context3(codec);
  if (c == NULL) {
    return 0;
  }
  c->width = w;
  c->height = h;
  c->time_base = (AVRational){1, 1000};
  c->framerate = (AVRational){fps, 1};
  c->bit_rate = bitrate;
  c->gop_size = fps * 5;
  c->max_b_frames = 0;
  c->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
  if (hw) {
    AVBufferRef *dev = NULL;
    AVBufferRef *frames = NULL;
    AVHWFramesContext *fc;
    if (av_hwdevice_ctx_create(&dev, AV_HWDEVICE_TYPE_VAAPI, NULL, NULL, 0) <
        0) {
      avcodec_free_context(&c);
      return 0;
    }
    frames = av_hwframe_ctx_alloc(dev);
    if (frames == NULL) {
      av_buffer_unref(&dev);
      avcodec_free_context(&c);
      return 0;
    }
    fc = (AVHWFramesContext *)frames->data;
    fc->format = AV_PIX_FMT_VAAPI;
    fc->sw_format = AV_PIX_FMT_NV12;
    fc->width = w;
    fc->height = h;
    fc->initial_pool_size = 4;
    if (av_hwframe_ctx_init(frames) < 0) {
      av_buffer_unref(&frames);
      av_buffer_unref(&dev);
      avcodec_free_context(&c);
      return 0;
    }
    c->hw_device_ctx = av_buffer_ref(dev);
    c->hw_frames_ctx = av_buffer_ref(frames);
    av_buffer_unref(&frames);
    c->pix_fmt = AV_PIX_FMT_VAAPI;
    s->hw_device = dev;
  } else {
    c->pix_fmt = AV_PIX_FMT_YUV420P;
    if (strcmp(name, "libx264") == 0) {
      av_opt_set(c->priv_data, "preset", "veryfast", 0);
      av_opt_set(c->priv_data, "tune", "zerolatency", 0);
    }
  }
  if (avcodec_open2(c, codec, NULL) < 0) {
    if (s->hw_device != NULL) {
      av_buffer_unref(&s->hw_device);
    }
    avcodec_free_context(&c);
    return 0;
  }
  s->ctx = c;
  s->hw = hw;
  s->width = w;
  s->height = h;
  s->fps = fps;
  moonui_vt_gtk_params(s, c->extradata, c->extradata_size);
  return 1;
}

moonui_ptr moonui_native_vt_create(int width, int height, int fps,
                                   int bitrate) {
  /* 顺序：硬件 VAAPI 优先；没有 VAAPI 的机器用 x264 也比 MJPEG 好；两个
   * 都找不到才返回 0，让 MoonBit 落回 MJPEG。 */
  static const char *names[] = {"h264_vaapi", "libx264", NULL};
  MoonuiVtGtkSession *s;
  int i;
  if (width < 2 || height < 2 || (width & 1) != 0 || (height & 1) != 0) {
    return 0;
  }
  if (fps <= 0) {
    fps = 30;
  }
  if (bitrate <= 0) {
    bitrate = width * height * 5 / 4;
    if (bitrate < 800000) {
      bitrate = 800000;
    }
  }
  s = (MoonuiVtGtkSession *)calloc(1, sizeof(MoonuiVtGtkSession));
  if (s == NULL) {
    return 0;
  }
  for (i = 0; names[i] != NULL; i++) {
    if (moonui_vt_gtk_open(s, names[i], width, height, fps, bitrate)) {
      s->sw_frame = av_frame_alloc();
      s->hw_frame = av_frame_alloc();
      s->pkt = av_packet_alloc();
      if (s->sw_frame == NULL || s->hw_frame == NULL || s->pkt == NULL) {
        moonui_native_vt_destroy((moonui_ptr)s);
        return 0;
      }
      return (moonui_ptr)s;
    }
  }
  free(s);
  return 0;
}

/* 把编码器当下能给的包全收进队列。 */
static void moonui_vt_gtk_receive(MoonuiVtGtkSession *s) {
  for (;;) {
    int ret = avcodec_receive_packet(s->ctx, s->pkt);
    if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) {
      break;
    }
    if (ret < 0) {
      break;
    }
    moonui_vt_gtk_ingest(s, s->pkt->data, (size_t)s->pkt->size,
                         (s->pkt->flags & AV_PKT_FLAG_KEY) ? 1 : 0);
    av_packet_unref(s->pkt);
  }
}

moonbit_bytes_t moonui_native_vt_encode(moonui_ptr handle, const char *rgba,
                                        int rgba_len, int pts_ms) {
  MoonuiVtGtkSession *s = (MoonuiVtGtkSession *)handle;
  AVFrame *sw;
  AVFrame *hwf;
  int ret;
  if (s == NULL || s->ctx == NULL || rgba == NULL ||
      rgba_len < s->width * s->height * 4) {
    return moonbit_make_bytes(0, 0);
  }
  sw = s->sw_frame;
  hwf = s->hw_frame;
  av_frame_unref(sw);
  sw->format = s->hw ? AV_PIX_FMT_NV12 : AV_PIX_FMT_YUV420P;
  sw->width = s->width;
  sw->height = s->height;
  if (av_frame_get_buffer(sw, 0) < 0) {
    return moonbit_make_bytes(0, 0);
  }
  moonui_vt_gtk_fill(sw, (const uint8_t *)rgba, s->width, s->height, s->hw);
  sw->pts = pts_ms;
  if (s->hw) {
    av_frame_unref(hwf);
    if (av_hwframe_get_buffer(s->ctx->hw_frames_ctx, hwf, 0) < 0 ||
        av_hwframe_transfer_data(hwf, sw, 0) < 0) {
      av_frame_unref(hwf);
      av_frame_unref(sw);
      return moonbit_make_bytes(0, 0);
    }
    hwf->pts = pts_ms;
    ret = avcodec_send_frame(s->ctx, hwf);
    if (ret == AVERROR(EAGAIN)) {
      moonui_vt_gtk_receive(s);
      ret = avcodec_send_frame(s->ctx, hwf);
    }
    av_frame_unref(hwf);
  } else {
    ret = avcodec_send_frame(s->ctx, sw);
    if (ret == AVERROR(EAGAIN)) {
      moonui_vt_gtk_receive(s);
      ret = avcodec_send_frame(s->ctx, sw);
    }
  }
  av_frame_unref(sw);
  if (ret < 0 && ret != AVERROR(EAGAIN)) {
    return moonbit_make_bytes(0, 0);
  }
  moonui_vt_gtk_receive(s);
  return moonui_vt_gtk_take(s);
}

moonbit_bytes_t moonui_native_vt_flush(moonui_ptr handle) {
  MoonuiVtGtkSession *s = (MoonuiVtGtkSession *)handle;
  if (s == NULL || s->ctx == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  if (!s->drained) {
    avcodec_send_frame(s->ctx, NULL);
    s->drained = 1;
  }
  moonui_vt_gtk_receive(s);
  return moonui_vt_gtk_take(s);
}

int moonui_native_vt_last_key(moonui_ptr handle) {
  MoonuiVtGtkSession *s = (MoonuiVtGtkSession *)handle;
  if (s == NULL) {
    return 0;
  }
  return s->last_key ? 1 : 0;
}

moonbit_bytes_t moonui_native_vt_avcc(moonui_ptr handle) {
  MoonuiVtGtkSession *s = (MoonuiVtGtkSession *)handle;
  size_t need;
  uint8_t *buf;
  uint8_t *p;
  moonbit_bytes_t out;
  if (s == NULL || s->sps == NULL || s->pps == NULL || s->sps_len < 4) {
    return moonbit_make_bytes(0, 0);
  }
  need = 5 + 1 + 2 + s->sps_len + 1 + 2 + s->pps_len;
  buf = (uint8_t *)malloc(need);
  if (buf == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  p = buf;
  *p++ = 1;
  *p++ = s->sps[1];
  *p++ = s->sps[2];
  *p++ = s->sps[3];
  *p++ = 0xFF;
  *p++ = 0xE1;
  *p++ = (uint8_t)((s->sps_len >> 8) & 0xFF);
  *p++ = (uint8_t)(s->sps_len & 0xFF);
  memcpy(p, s->sps, s->sps_len);
  p += s->sps_len;
  *p++ = 1;
  *p++ = (uint8_t)((s->pps_len >> 8) & 0xFF);
  *p++ = (uint8_t)(s->pps_len & 0xFF);
  memcpy(p, s->pps, s->pps_len);
  out = moonbit_make_bytes((int)need, 0);
  memcpy(out, buf, need);
  free(buf);
  return out;
}

void moonui_native_vt_destroy(moonui_ptr handle) {
  MoonuiVtGtkSession *s = (MoonuiVtGtkSession *)handle;
  int i;
  if (s == NULL) {
    return;
  }
  if (s->ctx != NULL) {
    avcodec_free_context(&s->ctx);
  }
  if (s->hw_device != NULL) {
    av_buffer_unref(&s->hw_device);
  }
  if (s->sw_frame != NULL) {
    av_frame_free(&s->sw_frame);
  }
  if (s->hw_frame != NULL) {
    av_frame_free(&s->hw_frame);
  }
  if (s->pkt != NULL) {
    av_packet_free(&s->pkt);
  }
  for (i = 0; i < s->queue_count; i++) {
    free(s->queue[i].data);
  }
  free(s->queue);
  free(s->sps);
  free(s->pps);
  free(s);
}

#endif /* MOONUI_HAVE_AVCODEC */
