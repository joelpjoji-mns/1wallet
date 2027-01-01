# `lib/src/imports/` — CSV Parsing & Picked Files

## 🎯 Role & Overview
Provides structured parsing for CSV transaction exports and a cross-platform wrapper for user-picked text files. The old PDF statement pipeline (`statement_parser.dart`, `pdf_text_extractor.dart`, `syncfusion_flutter_pdf`) had no live caller and was removed (HYG-1); do not reintroduce it without a screen that uses it.

---

## 📜 Key Files

| File | Responsibilities |
| :--- | :--- |
| `wallet_csv_parser.dart` | Flexible CSV parser allowing dynamic column mapping (date, amount, note, category, account) for exported files from other wallet apps or bank portals. |
| `picked_text_file.dart` | Cross-platform abstract representation of user-picked files for mobile and web. |
| `wallet_import.dart` | Dispatches CSV, OFX/QFX and QIF statements into previewable rows. |
| `ofx_parser.dart`, `qif_parser.dart` | Pure statement parsers with validation and explicit error rows. |
| `wallet_csv_export.dart` | Date-filtered or tax-deductible CSV output; spreadsheet formula text is escaped. |

---

## 🛡️ Critical Invariants & Architecture

1. **Robust Currency Parsing**:
   - Handles localized numbers (`$1,234.50`, `1.234,50 €`, `Rs. 5,000.00`) into integer minor units.
2. **No Unchecked Ingestion**:
   - Parsers return a `ParsedWalletCsvResult` containing structured rows and error lists; they do not write directly to `LedgerState`.
3. **Preview and Idempotency**:
   - Preview invalid and duplicate counts before committing. Empty notes must not defeat duplicate detection. Infer date order for the file, not independently for every ambiguous row, and require an explicit choice when still ambiguous.

---

## 🔍 LLM / Developer Checklist

- [ ] Check `test/wallet_csv_parser_test.dart` and `test/picked_text_file_test.dart`.
- [ ] Check `test/wallet_import_test.dart` and `test/import_export_screen_test.dart` for statement format or preview changes.
