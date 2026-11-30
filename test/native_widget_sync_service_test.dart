import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/services/native_widget_sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'unsupported platforms do not invoke the native widget bridge',
    () async {
      await expectLater(
        NativeWidgetSyncService.syncWidgets(
          emptyLedgerState(userId: 'test-user'),
        ),
        completes,
      );
    },
  );
}
