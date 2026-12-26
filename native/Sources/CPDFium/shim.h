#ifndef CPDFIUM_SHIM_H
#define CPDFIUM_SHIM_H

#include "../../ThirdParty/pdfium/include/fpdfview.h"
#include "../../ThirdParty/pdfium/include/fpdf_edit.h"
#include "../../ThirdParty/pdfium/include/fpdf_text.h"
#include "../../ThirdParty/pdfium/include/fpdf_save.h"
#include "../../ThirdParty/pdfium/include/fpdf_transformpage.h"

typedef struct CPDFIUMWriteContext {
  FPDF_FILEWRITE file_write;
  void* user_data;
} CPDFIUMWriteContext;

#endif
