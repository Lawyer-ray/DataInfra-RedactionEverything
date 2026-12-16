#ifndef CPDFIUM_SHIM_H
#define CPDFIUM_SHIM_H

#include "../../vendor/include/fpdfview.h"
#include "../../vendor/include/fpdf_edit.h"
#include "../../vendor/include/fpdf_text.h"
#include "../../vendor/include/fpdf_save.h"
#include "../../vendor/include/fpdf_transformpage.h"

// C-layout wrapper so the Swift WriteBlock callback can recover its sink from
// the FPDF_FILEWRITE* pointer. `file_write` is the first member (offset 0).
typedef struct CPDFIUMWriteContext {
  FPDF_FILEWRITE file_write;
  void* user_data;
} CPDFIUMWriteContext;

#endif  // CPDFIUM_SHIM_H
