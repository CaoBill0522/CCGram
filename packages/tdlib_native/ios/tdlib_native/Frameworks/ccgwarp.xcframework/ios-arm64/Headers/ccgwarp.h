// The C face of the WARP tunnel library (native/warp, Go). Every function that
// returns a string returns JSON to be released with CCGWarpFree.
#ifndef CCGWARP_H
#define CCGWARP_H

#ifdef __cplusplus
extern "C" {
#endif

// Starts the tunnel manager and the local SOCKS5 port. config is JSON:
// {"dir": "<directory to keep the account in>"}. Answers {"port", "user", "pass"}
// or {"error"}.
char *CCGWarpStart(const char *config);
// The manager's state: {"state", "endpoint", "tried", "since", "error", ...}.
char *CCGWarpStatus(void);
// "rotate" for another endpoint, "wake" after returning from the background,
// "renew" for a new account.
void CCGWarpKick(const char *what);
void CCGWarpStop(void);
void CCGWarpFree(char *p);

#ifdef __cplusplus
}
#endif

#endif
