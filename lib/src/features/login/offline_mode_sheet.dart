import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/tokens.dart';
import '../../offline_mode/offline_mode_controller.dart';
import '../../widgets/app_kit.dart';

/// Explains offline mode and requires an explicit acknowledgement before the
/// device switches to a wallet that lives only on this device.
Future<void> showOfflineModeSheet(BuildContext context) {
  return showAppSheet<void>(
    context: context,
    builder: (_) => const OfflineModeSheet(),
  );
}

class OfflineModeSheet extends ConsumerStatefulWidget {
  const OfflineModeSheet({super.key});

  static const acknowledgeKey = Key('offline-mode-acknowledge');
  static const confirmKey = Key('offline-mode-confirm');

  @override
  ConsumerState<OfflineModeSheet> createState() => _OfflineModeSheetState();
}

class _OfflineModeSheetState extends ConsumerState<OfflineModeSheet> {
  final ScrollController _scrollController = ScrollController();
  bool _acknowledged = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _revealError() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _continueOffline() async {
    if (!_acknowledged || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await ref
        .read(offlineModeControllerProvider.notifier)
        .enterOfflineMode();
    if (!mounted) return;
    switch (result) {
      case OfflineEntryResult.entered:
        Navigator.of(context).maybePop();
      case OfflineEntryResult.walletBelongsToAccount:
        setState(() {
          _busy = false;
          _error =
              'This device still holds a wallet linked to a Google account. '
              'Sign in with Google to open it. To use offline mode instead, '
              'sign in and then sign out first.';
        });
        _revealError();
      case OfflineEntryResult.failed:
        setState(() {
          _busy = false;
          _error = 'Could not switch to offline mode. Please try again.';
        });
        _revealError();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxHeight = constraints.hasBoundedHeight
              ? constraints.maxHeight
              : MediaQuery.sizeOf(context).height;
          final compact = maxHeight < 620;
          final outerPadding = compact ? AppSpacing.xs : AppSpacing.md;
          final innerHorizontal = (compact || largeText)
              ? AppSpacing.md
              : AppSpacing.xl;
          final innerVertical = (compact || largeText)
              ? AppSpacing.md
              : AppSpacing.xl;
          final pointGap = compact ? AppSpacing.xs : AppSpacing.sm;

          return Padding(
            padding: EdgeInsets.all(outerPadding),
            child: Material(
              color: isDark ? scheme.surfaceContainerHigh : scheme.surface,
              elevation: 12,
              shadowColor: Colors.black.withValues(alpha: isDark ? 0.5 : 0.15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.xl),
                side: BorderSide(
                  color: scheme.outlineVariant.withValues(
                    alpha: isDark ? 0.35 : 0.8,
                  ),
                  width: 1.0,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  innerHorizontal,
                  innerVertical,
                  innerHorizontal - AppSpacing.sm,
                  innerVertical,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.sm),
                      child: Row(
                        children: [
                          Icon(
                            Icons.phonelink_lock_outlined,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              'Use 1Wallet offline',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: compact ? AppSpacing.sm : AppSpacing.md),
                    Flexible(
                      child: Scrollbar(
                        controller: _scrollController,
                        thickness: 3,
                        radius: const Radius.circular(AppRadii.pill),
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          primary: false,
                          padding: const EdgeInsets.only(right: AppSpacing.sm),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _Point(
                                icon: Icons.smartphone_outlined,
                                bottomSpacing: pointGap,
                                text:
                                    'Your wallet is kept only in this app\'s private storage on '
                                    'this device. No Google account is needed.',
                              ),
                              _Point(
                                icon: Icons.cloud_off_outlined,
                                bottomSpacing: pointGap,
                                text:
                                    'Nothing is uploaded and there is no cloud backup or '
                                    'sync with your other devices.',
                              ),
                              _Point(
                                icon: Icons.save_alt_outlined,
                                bottomSpacing: pointGap,
                                text:
                                    'Automatic backups restore on this phone only. To '
                                    'protect your wallet, export a password-protected '
                                    'backup from Settings › Data backup and keep it '
                                    'somewhere safe.',
                              ),
                              _Point(
                                icon: Icons.cloud_upload_outlined,
                                bottomSpacing: pointGap,
                                text:
                                    'You can turn on Google backup & sync later from '
                                    'Settings without losing your data.',
                              ),
                              _Point(
                                icon: Icons.warning_amber_rounded,
                                bottomSpacing: pointGap,
                                color: scheme.error,
                                text:
                                    'If you uninstall the app, clear its data or lose this '
                                    'device without a password-protected export, your '
                                    'wallet cannot be recovered.',
                              ),
                              const SizedBox(height: AppSpacing.xxs),
                              AppPanel(
                                glass: false,
                                radius: AppRadii.md,
                                color: isDark
                                    ? scheme.surfaceContainerHighest.withValues(
                                        alpha: 0.5,
                                      )
                                    : scheme.surfaceContainerLow,
                                padding: EdgeInsets.zero,
                                child: CheckboxListTile(
                                  key: OfflineModeSheet.acknowledgeKey,
                                  value: _acknowledged,
                                  onChanged: _busy
                                      ? null
                                      : (value) => setState(
                                          () => _acknowledged = value ?? false,
                                        ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      AppRadii.md,
                                    ),
                                  ),
                                  tileColor: Colors.transparent,
                                  selectedTileColor: Colors.transparent,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.sm,
                                    vertical: AppSpacing.xxs,
                                  ),
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  title: const Text(
                                    'I understand my data stays only on this device',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                              if (_error != null) ...[
                                const SizedBox(height: AppSpacing.xs),
                                Semantics(
                                  liveRegion: true,
                                  child: AppPanel(
                                    glass: false,
                                    radius: AppRadii.md,
                                    color: scheme.errorContainer.withValues(
                                      alpha: 0.2,
                                    ),
                                    padding: const EdgeInsets.all(
                                      AppSpacing.sm,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.error_outline_rounded,
                                          color: scheme.error,
                                          size: 20,
                                        ),
                                        const SizedBox(width: AppSpacing.xs),
                                        Expanded(
                                          child: Text(
                                            _error!,
                                            style: TextStyle(
                                              color: scheme.error,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? AppSpacing.sm : AppSpacing.md),
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.sm),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton.icon(
                            key: OfflineModeSheet.confirmKey,
                            onPressed: _acknowledged && !_busy
                                ? _continueOffline
                                : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: scheme.primary,
                              foregroundColor: scheme.onPrimary,
                              iconColor: scheme.onPrimary,
                            ),
                            icon: _busy
                                ? const AppInlineSpinner(size: 18)
                                : const Icon(Icons.lock_outline_rounded),
                            label: const Text('Continue offline'),
                          ),
                          SizedBox(
                            height: compact ? AppSpacing.xxs : AppSpacing.xs,
                          ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).pop(),
                            child: const Text('Cancel'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({
    required this.icon,
    required this.text,
    this.color,
    this.bottomSpacing = AppSpacing.sm,
  });

  final IconData icon;
  final String text;
  final Color? color;
  final double bottomSpacing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final effectiveColor = color ?? scheme.primary;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomSpacing),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.xxs),
            decoration: BoxDecoration(
              color: effectiveColor.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 16, color: effectiveColor),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: color ?? scheme.onSurface.withValues(alpha: 0.8),
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
