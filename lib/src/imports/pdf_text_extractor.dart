import 'dart:typed_data';

import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Maximum PDF size accepted for in-memory text extraction (25 MiB).
const maximumPdfBytes = 25 * 1024 * 1024;

/// Extracts all text from a PDF file's bytes, page by page.
///
/// If [password] is provided, attempts to open the encrypted PDF with it.
/// Throws if the document exceeds [maximumPdfBytes], is password-protected
/// without a valid password, or is malformed.
List<String> extractTextFromPdf(Uint8List bytes, {String? password}) {
  if (bytes.length > maximumPdfBytes) {
    throw const FormatException('PDF file exceeds the 25 MB limit.');
  }
  final document = password != null && password.isNotEmpty
      ? PdfDocument(inputBytes: bytes, password: password)
      : PdfDocument(inputBytes: bytes);
  try {
    final pages = <String>[];
    for (var i = 0; i < document.pages.count; i++) {
      try {
        final text = PdfTextExtractor(document)
            .extractText(startPageIndex: i, endPageIndex: i);
        pages.add(text);
      } catch (_) {
        pages.add('');
      }
    }
    return pages;
  } finally {
    document.dispose();
  }
}

/// Extracts all text from a PDF as a single combined string.
String extractAllTextFromPdf(Uint8List bytes, {String? password}) {
  return extractTextFromPdf(bytes, password: password).join('\n');
}
