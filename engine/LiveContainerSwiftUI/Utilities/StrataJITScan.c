#include "StrataJITScan.h"
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

// An app that makes code while it runs has to ask the debugger for permission with a breakpoint on iOS 26 and
// later, so the request is there to be found in its program. The two kinds in use:
//   universal:  mov x16, #0 or #1    brk #0xf00d
//   legacy:     brk #0x69            ret
int StrataScanJITWords(const uint32_t *w, uint64_t count) {
    int found = StrataJITProtocolNone;
    for (uint64_t i = 1; i < count; i++) {
        if (w[i] == 0xD43E01A0u && (w[i - 1] == 0xD2800010u || w[i - 1] == 0xD2800030u)) found |= StrataJITProtocolUniversal;
        else if (w[i] == 0xD65F03C0u && w[i - 1] == 0xD4200D20u) found |= StrataJITProtocolLegacy;
        if (found == (StrataJITProtocolUniversal | StrataJITProtocolLegacy)) break;
    }
    return found;
}

int StrataScanJITFile(const char *path) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return StrataJITProtocolNone;
    struct stat info;
    int found = StrataJITProtocolNone;
    if (fstat(fd, &info) == 0 && S_ISREG(info.st_mode) && info.st_size > 32) {
        void *map = mmap(NULL, (size_t)info.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
        if (map != MAP_FAILED) {
            uint32_t magic = *(const uint32_t *)map;
            // 64-bit Mach-O, or a universal file whose slices sit on 16 KB boundaries
            if (magic == 0xFEEDFACFu || magic == 0xBEBAFECAu || magic == 0xBFBAFECAu)
                found = StrataScanJITWords(map, (uint64_t)info.st_size / 4);
            munmap(map, (size_t)info.st_size);
        }
    }
    close(fd);
    return found;
}
