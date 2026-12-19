#ifndef CCGRAM_WEBM_STICKER_H
#define CCGRAM_WEBM_STICKER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Decodes Telegram video stickers: short WebM files holding VP9 video, usually with
/// a second VP9 stream per frame that carries transparency.
///
/// Opens the file at `path`. Frames come out no larger than `max_side` pixels on
/// their longer side (0 keeps the original size). Returns NULL if the file cannot
/// be read or is not VP9 WebM.
void *ccws_open(const char *path, int32_t max_side);

/// Size of the frames `ccws_next` writes, in pixels.
int32_t ccws_width(void *decoder);
int32_t ccws_height(void *decoder);

/// Number of frames in the file.
int32_t ccws_frame_count(void *decoder);

/// Decodes the next frame into `rgba`, which must hold width * height * 4 bytes:
/// RGBA, premultiplied by alpha. After the last frame it starts over from the first.
/// Returns how long the frame stays on screen in milliseconds, or -1 on failure.
int32_t ccws_next(void *decoder, uint8_t *rgba);

void ccws_close(void *decoder);

#ifdef __cplusplus
}
#endif

#endif
