// A small wrapper around Google's libvpx and Xiph's libopus, so MANIAIC can write VP9 pictures and Opus sound without knowing their structures.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "opus.h"
#include "vpx/vp8cx.h"
#include "vpx/vpx_encoder.h"

#define OUT __attribute__((visibility("default")))

typedef struct {
  vpx_codec_ctx_t c;
  vpx_image_t *img;
  vpx_codec_iter_t iter;
  int w, h, open;
  uint8_t *fill;  // for see-through pictures: a colour for each 16 x 16 square
} Film;

// Goes up when anything below changes in a way the app has to know about.
OUT int mvp9_version(void) { return 1; }

OUT void mvp9_close(Film *f) {
  if (!f) return;
  if (f->open) vpx_codec_destroy(&f->c);
  if (f->img) vpx_img_free(f->img);
  free(f->fill);
  free(f);
}

// kbps 0 keeps an even quality instead, from 0 (best) to 63.
OUT Film *mvp9_open(int w, int h, int fps_num, int fps_den, int kbps, int quality, int speed, int threads) {
  if (w < 2 || h < 2 || w % 2 || h % 2 || fps_num < 1 || fps_den < 1) return NULL;
  Film *f = calloc(1, sizeof *f);
  if (!f) return NULL;
  f->w = w; f->h = h;
  f->img = vpx_img_alloc(NULL, VPX_IMG_FMT_I420, w, h, 32);
  f->fill = calloc((size_t)((w + 15) / 16) * 3, 1);
  vpx_codec_enc_cfg_t g;
  if (!f->img || !f->fill || vpx_codec_enc_config_default(vpx_codec_vp9_cx(), &g, 0)) { mvp9_close(f); return NULL; }
  f->img->cs = VPX_CS_BT_709; f->img->range = VPX_CR_STUDIO_RANGE;
  g.g_w = w; g.g_h = h;
  g.g_timebase.num = fps_den; g.g_timebase.den = fps_num;
  g.g_threads = threads;
  g.g_lag_in_frames = 25;
  g.rc_dropframe_thresh = 0; g.rc_resize_allowed = 0;
  g.kf_mode = VPX_KF_DISABLED;  // the app says where whole pictures go, so colour and transparency start together
  if (kbps > 0) { g.rc_end_usage = VPX_VBR; g.rc_target_bitrate = kbps; g.rc_min_quantizer = 0; g.rc_max_quantizer = 63; }
  else { g.rc_end_usage = VPX_Q; g.rc_target_bitrate = 0; g.rc_min_quantizer = 0; g.rc_max_quantizer = 63; }
  if (vpx_codec_enc_init(&f->c, vpx_codec_vp9_cx(), &g, 0)) { mvp9_close(f); return NULL; }
  f->open = 1;
  int tiles = 0;
  while (tiles < 3 && (w >> (tiles + 1)) >= 256) tiles++;
  int bad = 0;
  bad |= vpx_codec_control(&f->c, VP8E_SET_CPUUSED, speed);
  bad |= vpx_codec_control(&f->c, VP9E_SET_ROW_MT, 1);
  bad |= vpx_codec_control(&f->c, VP9E_SET_TILE_COLUMNS, tiles);
  bad |= vpx_codec_control(&f->c, VP8E_SET_ENABLEAUTOALTREF, 1);
  bad |= vpx_codec_control(&f->c, VP9E_SET_COLOR_SPACE, VPX_CS_BT_709);
  bad |= vpx_codec_control(&f->c, VP9E_SET_COLOR_RANGE, VPX_CR_STUDIO_RANGE);
  if (kbps <= 0) bad |= vpx_codec_control(&f->c, VP8E_SET_CQ_LEVEL, quality);
  if (bad) { mvp9_close(f); return NULL; }
  return f;
}

// An ordinary picture, the way macOS hands video over: brightness, then the two colour planes woven together.
OUT void mvp9_nv12(Film *f, const uint8_t *y, int ys, const uint8_t *uv, int uvs) {
  vpx_image_t *m = f->img;
  for (int r = 0; r < f->h; r++) memcpy(m->planes[0] + (size_t)r * m->stride[0], y + (size_t)r * ys, f->w);
  for (int r = 0; r < f->h / 2; r++) {
    const uint8_t *s = uv + (size_t)r * uvs;
    uint8_t *restrict u = m->planes[1] + (size_t)r * m->stride[1], *restrict v = m->planes[2] + (size_t)r * m->stride[2];
    for (int x = 0; x < f->w / 2; x++) { u[x] = s[2 * x]; v[x] = s[2 * x + 1]; }
  }
}

// A see-through picture: blue, green, red (full colour, not multiplied) and how solid each point is.
// Colour goes in one film and solidity in the other. Empty points have no colour of their own, and leaving them black would
// draw a dark line around everything, so they take the colour of what's near.
OUT void mvp9_bgra(Film *f, Film *a, const uint8_t *p, int stride) {
  vpx_image_t *m = f->img, *n = a->img;
  const int w = f->w, h = f->h;
  memset(n->planes[1], 128, (size_t)n->stride[1] * (h / 2));
  memset(n->planes[2], 128, (size_t)n->stride[2] * (h / 2));
  for (int top = 0; top < h; top += 16) {
    const int end = top + 16 < h ? top + 16 : h;
    for (int x0 = 0, k = 0; x0 < w; x0 += 16, k += 3) {
      const int x1 = x0 + 16 < w ? x0 + 16 : w;
      uint32_t b = 0, g = 0, r = 0, s = 0;
      for (int y = top; y < end; y++) {
        const uint8_t *q = p + (size_t)y * stride;
        for (int x = x0; x < x1; x++) { const uint32_t t = q[4 * x + 3]; b += q[4 * x] * t; g += q[4 * x + 1] * t; r += q[4 * x + 2] * t; s += t; }
      }
      f->fill[k] = s ? b / s : 0; f->fill[k + 1] = s ? g / s : 0; f->fill[k + 2] = s ? r / s : 0;
    }
    for (int y = top; y < end; y += 2) {
      uint8_t *u = m->planes[1] + (size_t)(y / 2) * m->stride[1], *v = m->planes[2] + (size_t)(y / 2) * m->stride[2];
      for (int x = 0; x < w; x += 2) {
        const uint8_t *z = f->fill + x / 16 * 3;
        int32_t cb = 0, cg = 0, cr = 0, s = 0;
        for (int j = 0; j < 2; j++) for (int i = 0; i < 2; i++) {
          const uint8_t *q = p + (size_t)(y + j) * stride + 4 * (x + i);
          const int t = q[3], faint = t < 4;
          const int32_t B = faint ? z[0] : q[0], G = faint ? z[1] : q[1], R = faint ? z[2] : q[2];
          m->planes[0][(size_t)(y + j) * m->stride[0] + x + i] = (uint8_t)((11966 * R + 40254 * G + 4064 * B + (16 << 16) + 32768) >> 16);
          n->planes[0][(size_t)(y + j) * n->stride[0] + x + i] = (uint8_t)t;
          if (!faint) { cb += B * t; cg += G * t; cr += R * t; s += t; }
        }
        const int32_t B = s ? (cb + s / 2) / s : z[0], G = s ? (cg + s / 2) / s : z[1], R = s ? (cr + s / 2) / s : z[2];
        u[x / 2] = (uint8_t)((-6596 * R - 22189 * G + 28784 * B + (128 << 16) + 32768) >> 16);
        v[x / 2] = (uint8_t)((28784 * R - 26145 * G - 2639 * B + (128 << 16) + 32768) >> 16);
      }
    }
  }
}

// Writes the picture put in last as frame n. Below 0 says that was the last one; call it until nothing more comes out.
OUT int mvp9_encode(Film *f, int64_t n, int whole) {
  f->iter = NULL;
  return vpx_codec_encode(&f->c, n < 0 ? NULL : f->img, n < 0 ? 0 : n, 1, whole ? VPX_EFLAG_FORCE_KF : 0, VPX_DL_GOOD_QUALITY);
}

// The next finished frame, or 0. The data stays until the next call to mvp9_encode.
OUT int mvp9_next(Film *f, const uint8_t **data, size_t *size, int64_t *n, int *whole) {
  const vpx_codec_cx_pkt_t *p;
  while ((p = vpx_codec_get_cx_data(&f->c, &f->iter))) {
    if (p->kind != VPX_CODEC_CX_FRAME_PKT) continue;
    *data = p->data.frame.buf; *size = p->data.frame.sz; *n = p->data.frame.pts; *whole = (p->data.frame.flags & VPX_FRAME_IS_KEY) != 0;
    return 1;
  }
  return 0;
}

// Sound: two channels at 48,000 a second. `lead` gets how many samples of silence come first.
OUT OpusEncoder *mopus_open(int bits, int *lead) {
  int e = 0; opus_int32 n = 0;
  OpusEncoder *o = opus_encoder_create(48000, 2, OPUS_APPLICATION_AUDIO, &e);
  if (!o || e) return NULL;
  if (opus_encoder_ctl(o, OPUS_SET_BITRATE(bits)) || opus_encoder_ctl(o, OPUS_SET_COMPLEXITY(10)) || opus_encoder_ctl(o, OPUS_GET_LOOKAHEAD(&n))) { opus_encoder_destroy(o); return NULL; }
  *lead = n;
  return o;
}
OUT void mopus_close(OpusEncoder *o) { if (o) opus_encoder_destroy(o); }
// 20 ms, which is 960 samples for each side, left and right in turn. Returns how many bytes it became, or less than 1 if it failed.
OUT int mopus_encode(OpusEncoder *o, const int16_t *pcm, uint8_t *out, int room) { return opus_encode(o, pcm, 960, out, room); }
