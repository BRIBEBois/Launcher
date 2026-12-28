#include <stdint.h>
/// Which iOS 26+ JIT handshake a program contains. A native game contains neither.
enum { StrataJITProtocolNone = 0, StrataJITProtocolUniversal = 1, StrataJITProtocolLegacy = 2 };
#ifdef __cplusplus
extern "C" {
#endif
int StrataScanJITWords(const uint32_t *words, uint64_t count);
/// Scans one program or library file. Files that aren't Mach-O give None.
int StrataScanJITFile(const char *path);
#ifdef __cplusplus
}
#endif
