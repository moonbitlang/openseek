#include "moonbit.h"

#if defined(_WIN32)
/* Keep MoonBit's main entry point when linking the host as a GUI application. */
#pragma comment(linker, "/SUBSYSTEM:WINDOWS")
#pragma comment(linker, "/ENTRY:mainCRTStartup")
#endif

MOONBIT_FFI_EXPORT void moonbit365_link_host_subsystem(void) {}
