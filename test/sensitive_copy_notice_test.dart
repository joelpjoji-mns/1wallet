import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/utils/secure_clipboard.dart';
import 'package:one_wallet_flutter/src/widgets/sensitive_copy_notice.dart';

const _nativeChannel = MethodChannel('com.joelpjoji.one.wallet/sms');

Future<void> _pumpCopyButton(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => copySensitiveWithNotice(context, '4111'),
            child: const Text('Copy'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  late TestDefaultBinaryMessenger messenger;

  setUp(() {
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(_nativeChannel, null);
    SecureClipboard.resetForTesting();
  });

  testWidgets('a plain fallback copy tells the user it was unprotected', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(_nativeChannel, (call) async {
      throw PlatformException(code: 'clipboard');
    });
    await _pumpCopyButton(tester);

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();

    expect(find.text('Copied without protection'), findsOneWidget);
    SecureClipboard.resetForTesting();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a protected copy does not interrupt the user', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(_nativeChannel, (call) async => true);
    await _pumpCopyButton(tester);

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();

    expect(find.text('Copied without protection'), findsNothing);
    SecureClipboard.resetForTesting();
    debugDefaultTargetPlatformOverride = null;
  });
}
