#include "moonbit.h"

#ifndef _WIN32
#include <sys/stat.h>

// async/fs exposes file descriptors but not fstat permissions or fchmod.
MOONBIT_FFI_EXPORT
int32_t openseek_pdf_copy_permissions(int32_t source, int32_t temp) {
  struct stat st;
  if (fstat(source, &st) != 0) return -1;
  return fchmod(temp, st.st_mode & 0777);
}
#endif
