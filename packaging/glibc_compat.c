// Odin's prebuilt stb_image was compiled against a C23 glibc, which
// renames strtol to __isoc23_strtol (glibc 2.38). The AppImage is linked
// against an older glibc that lacks it; this gives it the plain strtol,
// which behaves the same for the decimal numbers stb_image reads.
#include <stdlib.h>

long __isoc23_strtol(const char *s, char **end, int base) {
	return strtol(s, end, base);
}
