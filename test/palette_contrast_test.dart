import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/design/tokens.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

void main() {
  for (final (label, theme) in [
    ('Light', AppTheme.light()),
    ('AMOLED', AppTheme.amoled()),
  ]) {
    testWidgets(
      '$label palette glyphs reach 3:1 in IconBubble and PremiumRow',
      (tester) async {
        final failures = <String>[];
        for (final hue in AppColors.accountPalette) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Column(
                  children: [
                    IconBubble(icon: Icons.category_outlined, color: hue),
                    PremiumRow(
                      icon: Icons.account_balance_wallet_outlined,
                      title: 'Account',
                      iconColor: hue,
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ),
          );
          final surface = theme.colorScheme.surface;
          final bubble = find.byType(IconBubble);
          final bubbleFill =
              (tester
                          .widget<Container>(
                            find
                                .descendant(
                                  of: bubble,
                                  matching: find.byType(Container),
                                )
                                .first,
                          )
                          .decoration!
                      as BoxDecoration)
                  .color!;
          final bubbleGlyph = tester
              .widget<Icon>(
                find.descendant(of: bubble, matching: find.byType(Icon)),
              )
              .color!;
          final bubbleRatio = AppContrast.ratio(
            bubbleGlyph,
            Color.alphaBlend(bubbleFill, surface),
          );
          if (bubbleRatio < 3) {
            failures.add('IconBubble $hue: ${bubbleRatio.toStringAsFixed(2)}');
          }
          final rowGlyph = tester
              .widget<Icon>(find.byIcon(Icons.account_balance_wallet_outlined))
              .color!;
          final rowRatio = AppContrast.ratio(rowGlyph, hue);
          if (rowRatio < 3) {
            failures.add('PremiumRow $hue: ${rowRatio.toStringAsFixed(2)}');
          }
        }
        expect(failures, isEmpty);
      },
    );
  }
}
