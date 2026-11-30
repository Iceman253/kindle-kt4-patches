/* fbmode (kt4-patches, written by Claude): set the framebuffer's hardware inversion, as KOReader's Night mode does.
 *   fbmode dark | light     (prints nothing; exit code 1 on error)
 * Used by the direct-boot script to put the screen in KOReader's Night mode setting once, at the start of the boot,
 * so the boot progress bar doesn't flip when KOReader starts. Built freestanding against the device's libc. */
extern int open(const char *, int, ...);
extern int ioctl(int, unsigned long, ...);
extern void abort(void);
extern int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(void), void (*)(void),
                             void (*)(void), void *);
#define FBIOGET_VSCREENINFO 0x4600
#define FBIOPUT_VSCREENINFO 0x4601
#define GRAYSCALE_8BIT 1
#define GRAYSCALE_8BIT_INVERTED 2

int main(int argc, char **argv, char **envp) {
    unsigned int v[40];  /* struct fb_var_screeninfo (160 bytes); grayscale is the 8th field */
    (void)envp;
    if (argc != 2) return 2;
    int dark = argv[1][0] == 'd';
    int fd = open("/dev/fb0", 2 /* O_RDWR */);
    if (fd < 0 || ioctl(fd, FBIOGET_VSCREENINFO, v) != 0) return 1;
    if (v[6] != 8) return 0;  /* only at 8 bpp */
    unsigned int want = dark ? GRAYSCALE_8BIT_INVERTED : GRAYSCALE_8BIT;
    if (v[7] == want) return 0;
    v[7] = want;
    return ioctl(fd, FBIOPUT_VSCREENINFO, v) == 0 ? 0 : 1;
}

__asm__(
    ".text\n.global _start\n.type _start,%function\n_start:\n"
    "  mov fp, #0\n  mov lr, #0\n  pop {r1}\n  mov r2, sp\n"
    "  push {r2}\n  push {r0}\n  mov ip, #0\n  push {ip}\n"
    "  ldr r0, =main\n  mov r3, #0\n  bl __libc_start_main\n  bl abort\n.ltorg\n");
