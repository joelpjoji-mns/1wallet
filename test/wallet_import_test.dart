import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/imports/ofx_parser.dart';
import 'package:one_wallet_flutter/src/imports/qif_parser.dart';
import 'package:one_wallet_flutter/src/imports/wallet_csv_export.dart';
import 'package:one_wallet_flutter/src/imports/wallet_csv_parser.dart';
import 'package:one_wallet_flutter/src/imports/wallet_import.dart';

Future<LedgerController> _controller() async {
  final controller = LedgerController(const LedgerRepository());
  addTearDown(controller.dispose);
  await controller.upsertAccount(
    id: 'acc-bank',
    name: 'Fictional Bank',
    type: 'bank',
    currency: 'USD',
    openingBalanceMinor: 100000,
  );
  return controller;
}

TransactionRecord _tx(
  String id,
  String type,
  int amountMinor,
  DateTime occurredAt, {
  String? notes,
  bool tax = false,
  String? batchId,
}) {
  final amount = Money(amountMinor: amountMinor, currency: 'USD');
  return TransactionRecord(
    id: id,
    type: type,
    status: 'cleared',
    source: batchId == null ? 'manual' : 'import',
    accountId: 'acc-bank',
    amount: amount,
    baseAmount: amount,
    occurredAt: occurredAt,
    notes: notes,
    isTaxDeductible: tax,
    importBatchId: batchId,
  );
}

const _ofx = '''OFXHEADER:100
DATA:OFXSGML
<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD
<BANKTRANLIST>
<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20260301120000<TRNAMT>-4.50<FITID>A1<NAME>Corner Cafe
<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20260301120000<TRNAMT>-4.50<FITID>A2<NAME>Corner Cafe
<STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20260302<TRNAMT>1200.00<FITID>A3<NAME>Example Payroll<MEMO>March
</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>''';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('CSV parsing', () {
    test('the date order is decided once for the whole file', () {
      final result = parseWalletCsv(
        'date,amount,type\n03/25/2026,1.00,expense\n04/05/2026,2.00,expense\n',
        fallbackCurrency: 'USD',
      );
      expect(result.rows[1].occurredAt, DateTime(2026, 4, 5));
      expect(result.dateOrder, ImportDateOrder.monthFirst);
    });

    test('unreadable and empty dates are reported, never set to today', () {
      final result = parseWalletCsv(
        'date,amount,type\nsoon,1.00,expense\n,2.00,expense\n'
        '2026-03-01,3.00,expense\n',
        fallbackCurrency: 'USD',
      );
      expect(result.rows, hasLength(1));
      expect(result.issues.map((issue) => issue.rowNumber), [2, 3]);
    });
  });

  group('import', () {
    test('identical rows in one file are both kept, and only once', () async {
      final controller = await _controller();
      final rows = parseWalletCsv(
        'date,amount,type,payee\n'
        '2026-03-01,4.50,expense,Corner Cafe\n'
        '2026-03-01,4.50,expense,Corner Cafe\n',
        fallbackCurrency: 'USD',
      ).rows;
      expect(await controller.importWalletCsvRows(rows), 2);
      final preview = LedgerController.previewWalletImport(
        controller.state,
        rows,
      );
      expect(preview.ready, isEmpty);
      expect(preview.duplicates, hasLength(2));
    });

    test('a note added after import does not make the row new', () async {
      final controller = await _controller();
      final rows = parseWalletCsv(
        'date,amount,type\n2026-03-01,4.50,expense\n',
        fallbackCurrency: 'USD',
      ).rows;
      await controller.importWalletCsvRows(rows);
      final withNote = parseWalletCsv(
        'date,amount,type,notes\n2026-03-01,4.50,expense,Latte\n',
        fallbackCurrency: 'USD',
      ).rows;
      expect(await controller.importWalletCsvRows(withNote), 0);
    });

    test('rows imported before fingerprints are still duplicates', () async {
      final controller = await _controller();
      await controller.importWalletCsvRows(
        parseWalletCsv(
          'date,amount,type\n2026-03-01,4.50,expense\n',
          fallbackCurrency: 'USD',
        ).rows,
      );
      final legacy = controller.state.copyWith(
        transactions: [
          _tx(
            'legacy',
            'expense',
            450,
            DateTime(2026, 3, 1, 9),
            notes: 'Imported CSV row 2',
            batchId: 'import-old',
          ),
        ],
      );
      final preview = LedgerController.previewWalletImport(
        legacy,
        parseWalletCsv(
          'date,amount,type\n2026-03-01,4.50,expense\n',
          fallbackCurrency: 'USD',
        ).rows,
      );
      expect(preview.duplicates, hasLength(1));
    });

    test('OFX rows are matched by FITID', () async {
      final parsed = parseOfx(_ofx, fallbackCurrency: 'EUR');
      expect(parsed.rows, hasLength(3));
      expect(parsed.rows.first.amount.currency, 'USD');
      expect(parsed.rows.first.amount.amountMinor, 450);
      expect(parsed.rows.last.type, 'income');
      final controller = await _controller();
      final first = await controller.importWalletRows(
        parsed.rows,
        fallbackAccountId: 'acc-bank',
        batchSource: WalletImportFormat.ofx.batchSource,
      );
      expect(first.importedCount, 3);
      final again = await controller.importWalletRows(
        parseOfx(_ofx, fallbackCurrency: 'EUR').rows,
        fallbackAccountId: 'acc-bank',
      );
      expect(again.importedCount, 0);
      expect(again.duplicateCount, 3);
    });

    test('QIF transfers are rejected with the row number', () async {
      final parsed = parseQif(
        '!Type:Bank\nD03/01/2026\nT-4.50\nPCorner Cafe\n^\n'
        'D03/02/2026\nT-100.00\nL[Savings]\n^\n',
        fallbackCurrency: 'USD',
      );
      expect(parsed.rows, hasLength(2));
      final controller = await _controller();
      final preview = LedgerController.previewWalletImport(
        controller.state,
        parsed.rows,
        parseIssues: parsed.issues,
      );
      expect(preview.ready, hasLength(1));
      expect(preview.rejected.single.rowNumber, parsed.rows.last.rowNumber);
    });

    test('file type comes from the name, then the content', () {
      expect(detectWalletImportFormat('x.txt', _ofx), WalletImportFormat.ofx);
      expect(detectWalletImportFormat('a.QIF', ''), WalletImportFormat.qif);
      expect(
        detectWalletImportFormat('a', '!Type:Bank\n'),
        WalletImportFormat.qif,
      );
      expect(detectWalletImportFormat('a.csv', 'date'), WalletImportFormat.csv);
    });
  });

  group('CSV export', () {
    test('amounts are decimal strings from minor units', () {
      expect(formatMinorAsDecimal(-123405, 'USD'), '-1234.05');
      expect(formatMinorAsDecimal(7, 'USD'), '0.07');
      expect(formatMinorAsDecimal(-1500, 'JPY'), '-1500');
      expect(formatMinorAsDecimal(1234, 'KWD'), '1.234');
    });

    test('filters by date and tax flag and escapes formulas', () async {
      final controller = await _controller();
      final state = controller.state.copyWith(
        transactions: [
          _tx(
            'tx-tax',
            'expense',
            2500,
            DateTime(2026, 3, 31, 23),
            notes: '=HYPERLINK("x")',
            tax: true,
          ),
          _tx('tx-plain', 'expense', 900, DateTime(2026, 3, 15)),
          _tx('tx-april', 'income', 100, DateTime(2026, 4, 1), tax: true),
        ],
      );
      final csv = buildWalletCsvExport(
        state,
        from: DateTime(2026, 3, 1),
        to: DateTime(2026, 3, 31),
        taxDeductibleOnly: true,
      );
      final lines = csv.trim().split('\r\n');
      expect(lines.first, walletCsvExportColumns.join(','));
      expect(lines, hasLength(2));
      expect(lines[1], startsWith('2026-03-31,expense,Fictional Bank,'));
      expect(lines[1], contains(',USD,-25.00,'));
      expect(lines[1], contains('"\'=HYPERLINK(""x"")"'));
      expect(lines[1], contains(',yes,'));
    });
  });
}
