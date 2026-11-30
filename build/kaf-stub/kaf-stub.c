/* kaf-stub (kt4-patches, written by Claude): stands in for Amazon's Java framework (cvm) on the LIPC bus while KOReader runs
 * without it (direct boot). It answers only com.lab126.kaf frameworkStarted = 1, which powerd
 * checks before it accepts the power button or goes to sleep ("Splash screen is on").
 * Exits on SIGTERM/SIGINT so the real framework can take the name back. */
/* No system headers: built with clang against the Kindle's own libc (armhf glibc). */
typedef int sig_atomic_t;
struct sigaction_arm { void (*sa_handler)(int); unsigned long sa_mask[32]; int sa_flags; void (*sa_restorer)(void); };
extern int sigaction(int, const struct sigaction_arm *, struct sigaction_arm *);
extern int pause(void);
extern void exit(int) __attribute__((noreturn));
#define SIGINT 2
#define SIGTERM 15
#define NULL ((void *)0)

typedef void LIPC;
typedef int LIPCcode;
typedef LIPCcode (*LipcPropCallback)(LIPC *, const char *, void *, void *);
extern LIPC *LipcOpen(const char *service);
extern void LipcClose(LIPC *);
extern LIPCcode LipcRegisterIntProperty(LIPC *, const char *, LipcPropCallback, LipcPropCallback, void *);
extern int dprintf(int, const char *, ...);

static volatile sig_atomic_t stop;
static void on_sig(int s) { (void)s; stop = 1; }

static LIPCcode get_started(LIPC *l, const char *p, void *value, void *data) {
    (void)l; (void)p; (void)data;
    *(int *)value = 1;
    return 0;
}

static int run(void) {
    LIPC *l = LipcOpen("com.lab126.kaf");
    if (!l) { dprintf(2, "kaf-stub: cannot own com.lab126.kaf (framework running?)\n"); return 1; }
    if (LipcRegisterIntProperty(l, "frameworkStarted", get_started, NULL, NULL) != 0) {
        dprintf(2, "kaf-stub: register failed\n"); LipcClose(l); return 1;
    }
    struct sigaction_arm sa = {0};
    sa.sa_handler = on_sig;
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    while (!stop) pause();
    LipcClose(l);
    return 0;
}

void _start(void) { exit(run()); }
