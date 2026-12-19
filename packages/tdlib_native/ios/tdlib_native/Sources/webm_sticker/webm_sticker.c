#include "webm_sticker.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <vpx/vp8dx.h>
#include <vpx/vpx_decoder.h>

#define EXPORT __attribute__((visibility("default"), used))

// Stickers are at most a few hundred kilobytes; anything far beyond is not one.
#define MAX_FILE_SIZE (16 * 1024 * 1024)
#define MAX_FRAMES 4096

// Matroska element ids used here.
enum {
  ID_SEGMENT = 0x18538067,
  ID_INFO = 0x1549A966,
  ID_TIMECODE_SCALE = 0x2AD7B1,
  ID_DURATION = 0x4489,
  ID_TRACKS = 0x1654AE6B,
  ID_TRACK_ENTRY = 0xAE,
  ID_TRACK_NUMBER = 0xD7,
  ID_TRACK_TYPE = 0x83,
  ID_CODEC_ID = 0x86,
  ID_DEFAULT_DURATION = 0x23E383,
  ID_CLUSTER = 0x1F43B675,
  ID_CLUSTER_TIMECODE = 0xE7,
  ID_SIMPLE_BLOCK = 0xA3,
  ID_BLOCK_GROUP = 0xA0,
  ID_BLOCK = 0xA1,
  ID_BLOCK_ADDITIONS = 0x75A1,
  ID_BLOCK_MORE = 0xA6,
  ID_BLOCK_ADD_ID = 0xEE,
  ID_BLOCK_ADDITIONAL = 0xA5,
};

typedef struct {
  size_t offset, length;             // colour data
  size_t alpha_offset, alpha_length; // transparency data; length 0 if there is none
  int64_t time_ns;
} Frame;

typedef struct {
  uint8_t *data;
  size_t size;

  Frame *frames;
  int frame_count;
  int frame_capacity;

  uint64_t timecode_scale; // nanoseconds per Matroska tick
  double duration_ticks;   // 0 if the file does not say
  uint64_t default_duration_ns;
  uint64_t video_track;

  vpx_codec_ctx_t color;
  vpx_codec_ctx_t alpha;
  int color_ready, alpha_ready;

  int next;
  int out_width, out_height; // 0 until the first frame told the real size
  int max_side;
} Decoder;

// ---- EBML ----

/// Reads an element id at `p`. Returns its length in bytes, or 0 if malformed.
static int read_id(const uint8_t *p, size_t available, uint32_t *id) {
  if (available == 0) return 0;
  int length = 1;
  for (uint8_t mask = 0x80; length <= 4 && !(p[0] & mask); mask >>= 1) length++;
  if (length > 4 || (size_t)length > available) return 0;
  uint32_t value = 0;
  for (int i = 0; i < length; i++) value = (value << 8) | p[i];
  *id = value;
  return length;
}

/// Reads a variable-length number (a size, or a track number) at `p`. `unknown` is
/// set when every value bit is 1, which marks an element of unknown size.
static int read_vint(const uint8_t *p, size_t available, uint64_t *value, int *unknown) {
  if (available == 0) return 0;
  int length = 1;
  uint8_t mask = 0x80;
  while (length <= 8 && !(p[0] & mask)) {
    mask >>= 1;
    length++;
  }
  if (length > 8 || (size_t)length > available) return 0;
  uint64_t v = p[0] & (mask - 1);
  int all_ones = v == (uint64_t)(mask - 1);
  for (int i = 1; i < length; i++) {
    v = (v << 8) | p[i];
    if (p[i] != 0xFF) all_ones = 0;
  }
  *value = v;
  if (unknown) *unknown = all_ones;
  return length;
}

static uint64_t read_uint(const uint8_t *p, size_t length) {
  uint64_t v = 0;
  for (size_t i = 0; i < length && i < 8; i++) v = (v << 8) | p[i];
  return v;
}

static double read_float(const uint8_t *p, size_t length) {
  if (length == 4) {
    uint32_t bits = (uint32_t)read_uint(p, 4);
    float f;
    memcpy(&f, &bits, 4);
    return f;
  }
  if (length == 8) {
    uint64_t bits = read_uint(p, 8);
    double d;
    memcpy(&d, &bits, 8);
    return d;
  }
  return 0;
}

/// One child element of a parent that spans [*pos, end). On success *pos moves past
/// the child and its id and body are returned.
static int next_element(const Decoder *d, size_t *pos, size_t end, uint32_t *id, size_t *body, size_t *body_end) {
  if (*pos >= end) return 0;
  int n = read_id(d->data + *pos, end - *pos, id);
  if (n == 0) return 0;
  size_t p = *pos + (size_t)n;
  uint64_t size;
  int unknown;
  n = read_vint(d->data + p, end - p, &size, &unknown);
  if (n == 0) return 0;
  p += (size_t)n;
  // An element of unknown size runs to the end of its parent.
  size_t e = unknown || size > end - p ? end : p + (size_t)size;
  *body = p;
  *body_end = e;
  *pos = e;
  return 1;
}

// ---- container ----

static void add_frame(Decoder *d, size_t block, size_t block_end, uint64_t cluster_time, size_t alpha, size_t alpha_end) {
  uint64_t track;
  int n = read_vint(d->data + block, block_end - block, &track, NULL);
  if (n == 0 || block_end - block < (size_t)n + 3) return;
  if (track != d->video_track) return;
  const uint8_t *p = d->data + block + n;
  int16_t relative = (int16_t)((p[0] << 8) | p[1]);
  uint8_t flags = p[2];
  if (flags & 0x06) return; // laced blocks hold several frames; stickers do not use them
  size_t payload = block + (size_t)n + 3;
  if (payload >= block_end || d->frame_count >= MAX_FRAMES) return;

  if (d->frame_count == d->frame_capacity) {
    int capacity = d->frame_capacity == 0 ? 64 : d->frame_capacity * 2;
    Frame *grown = realloc(d->frames, sizeof(Frame) * (size_t)capacity);
    if (!grown) return;
    d->frames = grown;
    d->frame_capacity = capacity;
  }
  Frame *f = &d->frames[d->frame_count++];
  f->offset = payload;
  f->length = block_end - payload;
  f->alpha_offset = alpha;
  f->alpha_length = alpha_end > alpha ? alpha_end - alpha : 0;
  f->time_ns = ((int64_t)cluster_time + relative) * (int64_t)d->timecode_scale;
}

static void parse_block_group(Decoder *d, size_t pos, size_t end, uint64_t cluster_time) {
  size_t block = 0, block_end = 0, alpha = 0, alpha_end = 0;
  uint32_t id;
  size_t body, body_end;
  while (next_element(d, &pos, end, &id, &body, &body_end)) {
    if (id == ID_BLOCK) {
      block = body;
      block_end = body_end;
    } else if (id == ID_BLOCK_ADDITIONS) {
      size_t p = body, more, more_end;
      uint32_t child;
      while (next_element(d, &p, body_end, &child, &more, &more_end)) {
        if (child != ID_BLOCK_MORE) continue;
        uint64_t add_id = 1; // the default, and the id that means "alpha"
        size_t extra = 0, extra_end = 0, q = more, v, v_end;
        uint32_t leaf;
        while (next_element(d, &q, more_end, &leaf, &v, &v_end)) {
          if (leaf == ID_BLOCK_ADD_ID) add_id = read_uint(d->data + v, v_end - v);
          if (leaf == ID_BLOCK_ADDITIONAL) {
            extra = v;
            extra_end = v_end;
          }
        }
        if (add_id == 1 && extra_end > extra) {
          alpha = extra;
          alpha_end = extra_end;
        }
      }
    }
  }
  if (block_end > block) add_frame(d, block, block_end, cluster_time, alpha, alpha_end);
}

static void parse_cluster(Decoder *d, size_t pos, size_t end) {
  uint64_t cluster_time = 0;
  uint32_t id;
  size_t body, body_end;
  while (next_element(d, &pos, end, &id, &body, &body_end)) {
    if (id == ID_CLUSTER_TIMECODE) {
      cluster_time = read_uint(d->data + body, body_end - body);
    } else if (id == ID_SIMPLE_BLOCK) {
      add_frame(d, body, body_end, cluster_time, 0, 0);
    } else if (id == ID_BLOCK_GROUP) {
      parse_block_group(d, body, body_end, cluster_time);
    }
  }
}

static void parse_tracks(Decoder *d, size_t pos, size_t end) {
  uint32_t id;
  size_t body, body_end;
  while (next_element(d, &pos, end, &id, &body, &body_end)) {
    if (id != ID_TRACK_ENTRY) continue;
    uint64_t number = 0, type = 0, default_duration = 0;
    int is_vp9 = 0;
    size_t p = body, v, v_end;
    uint32_t child;
    while (next_element(d, &p, body_end, &child, &v, &v_end)) {
      if (child == ID_TRACK_NUMBER) number = read_uint(d->data + v, v_end - v);
      if (child == ID_TRACK_TYPE) type = read_uint(d->data + v, v_end - v);
      if (child == ID_DEFAULT_DURATION) default_duration = read_uint(d->data + v, v_end - v);
      if (child == ID_CODEC_ID) is_vp9 = v_end - v == 5 && memcmp(d->data + v, "V_VP9", 5) == 0;
    }
    if (type == 1 && is_vp9 && d->video_track == 0) {
      d->video_track = number;
      d->default_duration_ns = default_duration;
    }
  }
}

static void parse_info(Decoder *d, size_t pos, size_t end) {
  uint32_t id;
  size_t body, body_end;
  while (next_element(d, &pos, end, &id, &body, &body_end)) {
    if (id == ID_TIMECODE_SCALE) d->timecode_scale = read_uint(d->data + body, body_end - body);
    if (id == ID_DURATION) d->duration_ticks = read_float(d->data + body, body_end - body);
  }
}

static void parse_file(Decoder *d) {
  size_t pos = 0;
  uint32_t id;
  size_t body, body_end;
  while (next_element(d, &pos, d->size, &id, &body, &body_end)) {
    if (id != ID_SEGMENT) continue;
    size_t p = body, v, v_end;
    uint32_t child;
    while (next_element(d, &p, body_end, &child, &v, &v_end)) {
      if (child == ID_INFO) parse_info(d, v, v_end);
      if (child == ID_TRACKS) parse_tracks(d, v, v_end);
      if (child == ID_CLUSTER) parse_cluster(d, v, v_end);
    }
  }
}

// ---- decoding ----

/// Feeds one compressed frame to `codec`. Returns the picture it produced, or NULL.
static vpx_image_t *decode(vpx_codec_ctx_t *codec, const uint8_t *data, size_t length) {
  if (vpx_codec_decode(codec, data, (unsigned int)length, NULL, 0)) return NULL;
  vpx_codec_iter_t iterator = NULL;
  vpx_image_t *image = NULL, *last = NULL;
  while ((image = vpx_codec_get_frame(codec, &iterator))) last = image;
  return last;
}

static inline uint8_t clamp8(int v) { return v < 0 ? 0 : v > 255 ? 255 : (uint8_t)v; }

/// Writes `image` (and `alpha`'s brightness as transparency, if given) to `out` as
/// premultiplied RGBA of out_width x out_height, picking the nearest source pixel.
static void to_rgba(const Decoder *d, const vpx_image_t *image, const vpx_image_t *alpha, uint8_t *out) {
  const int w = (int)image->d_w, h = (int)image->d_h;
  const int use_alpha = alpha && (int)alpha->d_w == w && (int)alpha->d_h == h;
  for (int oy = 0; oy < d->out_height; oy++) {
    const int sy = (int)((int64_t)oy * h / d->out_height);
    const uint8_t *yrow = image->planes[VPX_PLANE_Y] + (size_t)sy * (size_t)image->stride[VPX_PLANE_Y];
    const uint8_t *urow = image->planes[VPX_PLANE_U] + (size_t)(sy >> image->y_chroma_shift) * (size_t)image->stride[VPX_PLANE_U];
    const uint8_t *vrow = image->planes[VPX_PLANE_V] + (size_t)(sy >> image->y_chroma_shift) * (size_t)image->stride[VPX_PLANE_V];
    const uint8_t *arow = use_alpha ? alpha->planes[VPX_PLANE_Y] + (size_t)sy * (size_t)alpha->stride[VPX_PLANE_Y] : NULL;
    uint8_t *dst = out + (size_t)oy * (size_t)d->out_width * 4;
    for (int ox = 0; ox < d->out_width; ox++) {
      const int sx = (int)((int64_t)ox * w / d->out_width);
      // BT.601, limited range.
      const int c = 298 * (yrow[sx] - 16);
      const int u = urow[sx >> image->x_chroma_shift] - 128;
      const int v = vrow[sx >> image->x_chroma_shift] - 128;
      int r = clamp8((c + 409 * v + 128) >> 8);
      int g = clamp8((c - 100 * u - 208 * v + 128) >> 8);
      int b = clamp8((c + 516 * u + 128) >> 8);
      int a = 255;
      if (arow) {
        // Encoders store the alpha values as they are in the second stream's
        // brightness plane, without the 16..235 squeeze that colour gets.
        a = arow[sx];
        r = (r * a + 127) / 255;
        g = (g * a + 127) / 255;
        b = (b * a + 127) / 255;
      }
      dst[0] = (uint8_t)r;
      dst[1] = (uint8_t)g;
      dst[2] = (uint8_t)b;
      dst[3] = (uint8_t)a;
      dst += 4;
    }
  }
}

static void set_output_size(Decoder *d, int width, int height) {
  int longer = width > height ? width : height;
  if (d->max_side > 0 && longer > d->max_side) {
    d->out_width = (int)((int64_t)width * d->max_side / longer);
    d->out_height = (int)((int64_t)height * d->max_side / longer);
  } else {
    d->out_width = width;
    d->out_height = height;
  }
  if (d->out_width < 1) d->out_width = 1;
  if (d->out_height < 1) d->out_height = 1;
}

static int frame_duration_ms(const Decoder *d, int index) {
  int64_t ns;
  if (index + 1 < d->frame_count) {
    ns = d->frames[index + 1].time_ns - d->frames[index].time_ns;
  } else if (d->duration_ticks > 0) {
    ns = (int64_t)(d->duration_ticks * (double)d->timecode_scale) - d->frames[index].time_ns;
  } else {
    ns = (int64_t)d->default_duration_ns;
  }
  int64_t ms = ns / 1000000;
  if (ms < 10) ms = d->default_duration_ns > 0 ? (int64_t)(d->default_duration_ns / 1000000) : 33;
  if (ms < 10) ms = 10;
  if (ms > 1000) ms = 1000;
  return (int)ms;
}

EXPORT void ccws_close(void *handle) {
  Decoder *d = handle;
  if (!d) return;
  if (d->color_ready) vpx_codec_destroy(&d->color);
  if (d->alpha_ready) vpx_codec_destroy(&d->alpha);
  free(d->frames);
  free(d->data);
  free(d);
}

EXPORT void *ccws_open(const char *path, int32_t max_side) {
  FILE *file = fopen(path, "rb");
  if (!file) return NULL;
  Decoder *d = calloc(1, sizeof(Decoder));
  if (!d) {
    fclose(file);
    return NULL;
  }
  d->timecode_scale = 1000000;
  d->max_side = max_side;

  long size = -1;
  if (fseek(file, 0, SEEK_END) == 0) size = ftell(file);
  if (size > 0 && size <= MAX_FILE_SIZE && fseek(file, 0, SEEK_SET) == 0) {
    d->data = malloc((size_t)size);
    if (d->data && fread(d->data, 1, (size_t)size, file) == (size_t)size) d->size = (size_t)size;
  }
  fclose(file);
  if (d->size == 0) {
    ccws_close(d);
    return NULL;
  }

  parse_file(d);
  if (d->frame_count == 0) {
    ccws_close(d);
    return NULL;
  }

  vpx_codec_dec_cfg_t config = {0};
  config.threads = 1;
  if (vpx_codec_dec_init(&d->color, vpx_codec_vp9_dx(), &config, 0)) {
    ccws_close(d);
    return NULL;
  }
  d->color_ready = 1;
  int has_alpha = 0;
  for (int i = 0; i < d->frame_count && !has_alpha; i++) has_alpha = d->frames[i].alpha_length > 0;
  if (has_alpha && vpx_codec_dec_init(&d->alpha, vpx_codec_vp9_dx(), &config, 0) == 0) d->alpha_ready = 1;

  // The picture size is only known for sure once a frame is decoded. The first frame
  // is a key frame, so decoding it again when playback starts is harmless.
  vpx_image_t *first = decode(&d->color, d->data + d->frames[0].offset, d->frames[0].length);
  if (!first || first->bit_depth != 8) {
    ccws_close(d);
    return NULL;
  }
  set_output_size(d, (int)first->d_w, (int)first->d_h);
  return d;
}

EXPORT int32_t ccws_width(void *handle) { return handle ? ((Decoder *)handle)->out_width : 0; }
EXPORT int32_t ccws_height(void *handle) { return handle ? ((Decoder *)handle)->out_height : 0; }
EXPORT int32_t ccws_frame_count(void *handle) { return handle ? ((Decoder *)handle)->frame_count : 0; }

EXPORT int32_t ccws_next(void *handle, uint8_t *rgba) {
  Decoder *d = handle;
  if (!d || !rgba) return -1;
  // Some frames produce no picture (they only update the decoder); skip over those.
  for (int attempt = 0; attempt < d->frame_count; attempt++) {
    if (d->next >= d->frame_count) d->next = 0;
    const int index = d->next++;
    const Frame *f = &d->frames[index];
    vpx_image_t *image = decode(&d->color, d->data + f->offset, f->length);
    vpx_image_t *alpha = NULL;
    if (d->alpha_ready && f->alpha_length > 0) alpha = decode(&d->alpha, d->data + f->alpha_offset, f->alpha_length);
    if (!image) continue;
    if (image->bit_depth != 8) return -1;
    to_rgba(d, image, alpha, rgba);
    return frame_duration_ms(d, index);
  }
  return -1;
}
