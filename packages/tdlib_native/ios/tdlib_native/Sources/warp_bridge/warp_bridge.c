#include "warp_bridge.h"

// Nothing to compile: the functions live in the Go library this target links.
// The table keeps them in the app when the linker drops what looks unused.
__attribute__((used)) static const void *const ccgwarp_functions[] = {
    (const void *)CCGWarpStart, (const void *)CCGWarpStatus, (const void *)CCGWarpKick,
    (const void *)CCGWarpStop,  (const void *)CCGWarpFree,
};
