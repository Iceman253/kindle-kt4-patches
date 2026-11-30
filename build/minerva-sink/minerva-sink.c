/* minerva-sink: stand-in for the firmware's minervad metrics daemon (fw 5.18.1.1.1).
 * Registers the same lipc property (com.lab126.minervad / emitMinervaMetrics) and drops every record.
 * Why: with minervad disabled, /usr/sbin/cmd's metric emit fails after each Wi-Fi reconnect and its error-logging
 * path dereferences NULL -> segfault, a log dump and a .txt "book" in documents. Nothing is stored or sent.
 * Built freestanding against the device's own libc and liblipc (build.sh). */
typedef void LIPC;
typedef void LIPCha;
typedef int (*HaGetter)(LIPC *, const char *, LIPCha *, void *);
extern LIPC *LipcOpen(const char *service);
extern int LipcRegisterHasharrayProperty(LIPC *, const char *, HaGetter getter, HaGetter setter, void *data);
extern int pause(void);
extern int LipcHasharrayGetHashCount(LIPCha *ha);
extern int LipcHasharrayKeys(LIPCha *ha, unsigned index, const char **keys, unsigned *count);
extern int LipcHasharrayGetString(LIPCha *ha, unsigned index, const char *key, char **out);
extern int LipcHasharrayGetInt(LIPCha *ha, unsigned index, const char *key, int *out);
extern int access(const char *, int);
typedef struct FILE FILE;
extern FILE *fopen(const char *, const char *);
extern int fprintf(FILE *, const char *, ...);
extern int fclose(FILE *);
extern long time(long *);
#define DEBUG "/var/local/kt4-patches/minerva/debug"
#define LOG "/var/local/kt4-patches/minerva/metrics.log"

/* While DEBUG exists, append each record (all keys, string/int values) to LOG - to see who sends what. */
static void record(LIPCha *ha) {
    if (access(DEBUG, 0) != 0) return;
    FILE *f = fopen(LOG, "a");
    if (!f) return;
    int n = LipcHasharrayGetHashCount(ha);
    fprintf(f, "%ld", time(0));
    for (int i = 0; i < n && i < 8; i++) {
        const char *keys[64]; unsigned c = 64;
        if (LipcHasharrayKeys(ha, i, keys, &c) != 0) continue;
        fprintf(f, " [%d]", i);
        for (unsigned k = 0; k < c && k < 64; k++) {
            char *sv = 0; int iv;
            if (LipcHasharrayGetString(ha, i, keys[k], &sv) == 0 && sv) fprintf(f, " %s=%s", keys[k], sv);
            else if (LipcHasharrayGetInt(ha, i, keys[k], &iv) == 0) fprintf(f, " %s=%d", keys[k], iv);
            else fprintf(f, " %s=?", keys[k]);
        }
    }
    fprintf(f, "\n");
    fclose(f);
}
extern void exit(int);
extern void syslog(int, const char *, ...);
extern void openlog(const char *, int, int);
extern int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(void), void (*)(void),
                             void (*)(void), void *);

static int drop(LIPC *l, const char *p, LIPCha *ha, void *d) { (void)l; (void)p; (void)d; if (ha) record(ha); return 0; }

int main(int argc, char **argv, char **envp) {
    (void)argc; (void)argv; (void)envp;
    openlog("minerva-sink", 0, 8 /* LOG_USER */);
    LIPC *l = LipcOpen("com.lab126.minervad");
    if (!l) { syslog(3, "LipcOpen com.lab126.minervad failed"); exit(1); }
    if (LipcRegisterHasharrayProperty(l, "emitMinervaMetrics", drop, 0, 0) != 0) {
        syslog(3, "registering emitMinervaMetrics failed"); exit(1);
    }
    syslog(6, "running: minerva metrics are dropped");
    for (;;) pause();
}

__asm__(
    ".text\n.global _start\n.type _start,%function\n_start:\n"
    "  mov fp, #0\n  mov lr, #0\n  pop {r1}\n  mov r2, sp\n"
    "  push {r2}\n  push {r0}\n  mov ip, #0\n  push {ip}\n"
    "  ldr r0, =main\n  mov r3, #0\n  bl __libc_start_main\n  bl abort\n.ltorg\n");
