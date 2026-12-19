// The WARP tunnel library's functions (native/warp/ccgwarp.h, built into
// Frameworks/ccgwarp.xcframework by tool/build_warp.sh), declared again here so
// that Swift can take their addresses. Keep the two files alike.
#ifndef WARP_BRIDGE_H
#define WARP_BRIDGE_H

char *CCGWarpStart(const char *config);
char *CCGWarpStatus(void);
void CCGWarpKick(const char *what);
void CCGWarpStop(void);
void CCGWarpFree(char *p);

#endif
