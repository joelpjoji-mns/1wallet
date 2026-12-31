import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../auth/app_mode.dart';
import '../../auth/auth_controller.dart';
import '../../cloud_sync/cloud_sync_controller.dart';
import '../../data/ledger_providers.dart';
import '../../startup/startup_state.dart';
import '../../widgets/app_kit.dart';
import '../onboarding/onboarding_controller.dart';
import '../settings/offline_mode_section.dart';
import '../settings/sign_out_flow.dart';
import 'brand_widgets.dart';

final latestAutoBackupFileProvider = FutureProvider.autoDispose<File?>((
  ref,
) async {
  final startup = ref.watch(startupStateProvider);
  final auth = ref.watch(authControllerProvider);
  if (startup.isPending || auth.isLocalOnly && !auth.localOwnershipVerified) {
    return null;
  }
  final ledgerOwner = ref.read(ledgerProvider).userId.trim();
  if (auth.isLocalOnly &&
      ledgerOwner.isNotEmpty &&
      ledgerOwner != localOwnerId) {
    return null;
  }
  return ref.read(ledgerProvider.notifier).getLatestAutoBackupFile();
});

class LaunchScreen extends ConsumerStatefulWidget {
  const LaunchScreen({super.key});

  @override
  ConsumerState<LaunchScreen> createState() => _LaunchScreenState();
}

class _LaunchScreenState extends ConsumerState<LaunchScreen> {
  bool _signingOut = false;

  Future<void> _signOut() async {
    if (_signingOut) return;
    final auth = ref.read(authControllerProvider);
    // An offline wallet has no other copy, so leaving it must be confirmed
    // and erases it; a Google wallet stays safe in the cloud.
    if (auth.isLocalOnly) {
      await confirmOfflineSignOut(context, ref);
      return;
    }
    setState(() => _signingOut = true);
    final router = GoRouter.of(context);
    try {
      if (await confirmGoogleSignOut(context, ref)) router.go('/login');
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final startup = ref.watch(startupStateProvider);
    final auth = ref.watch(authControllerProvider);
    final onSignOut = (auth.user != null || auth.isLocalOnly) && !_signingOut
        ? _signOut
        : null;
    final autoBackupAsync = ref.watch(latestAutoBackupFileProvider);

    if (startup.isRecoverableError) {
      if (auth.isLocalOnly) {
        final ledgerOwner = ref.read(ledgerProvider).userId.trim();
        final foreignOwned =
            ledgerOwner.isNotEmpty && ledgerOwner != localOwnerId;
        return RecoveryState(
          title: startup.title ?? 'Offline wallet needs attention',
          body:
              startup.message ??
              'Something went wrong while opening your offline wallet.',
          actionLabel: 'Try again',
          onAction: () {
            ref
                .read(authControllerProvider.notifier)
                .retryLocalOwnershipCheck();
            ref.invalidate(ledgerProvider);
          },
          secondaryLabel: foreignOwned ? null : 'Import a backup file',
          onSecondaryAction: foreignOwned
              ? null
              : () => context.push('/data-backup'),
          tertiaryLabel: foreignOwned ? null : 'Reset local wallet',
          onTertiaryAction: foreignOwned
              ? null
              : () async {
                  final confirmed = await showAppConfirmDialog(
                    context,
                    title: 'Reset local wallet?',
                    message:
                        'This permanently erases your offline wallet on this '
                        'device. Export or keep a backup first if you need '
                        'your records.',
                    confirmLabel: 'Reset wallet',
                    destructive: true,
                    icon: Icons.warning_amber_rounded,
                  );
                  if (!confirmed || !mounted) return;
                  final currentOwner = ref.read(ledgerProvider).userId.trim();
                  if (currentOwner.isNotEmpty && currentOwner != localOwnerId) {
                    return;
                  }
                  await ref.read(ledgerProvider.notifier).clearLocalWallet();
                  await ref.read(ledgerProvider.notifier).claimForLocalOwner();
                  if (mounted) ref.invalidate(ledgerProvider);
                },
          onSignOut: onSignOut,
        );
      }

      final autoBackupFile = autoBackupAsync.valueOrNull;

      if (autoBackupFile != null) {
        return RecoveryState(
          title: startup.title ?? 'Unable to open wallet',
          body:
              startup.message ?? 'Something went wrong while starting 1wallet.',
          actionLabel: 'Review local backup restore',
          onAction: () => context.push('/data-backup'),
          secondaryLabel: 'Retry cloud sync',
          onSecondaryAction: () {
            ref.read(cloudSyncControllerProvider.notifier).retryBootstrap();
            ref.invalidate(ledgerProvider);
          },
          tertiaryLabel: 'Open wallet anyway',
          onTertiaryAction: () {
            final ownerId = ref.read(authControllerProvider).ownerId;
            if (ownerId != null) {
              ref
                  .read(onboardingControllerProvider.notifier)
                  .setCompleted(ownerId, true);
            }
            ref.read(cloudSyncControllerProvider.notifier).skipBootstrap();
          },
          onSignOut: onSignOut,
        );
      }

      return RecoveryState(
        title: startup.title ?? 'Unable to open wallet',
        body: startup.message ?? 'Something went wrong while starting 1wallet.',
        actionLabel: 'Try again',
        onAction: () {
          ref.read(authControllerProvider.notifier).retryLocalOwnershipCheck();
          ref.read(cloudSyncControllerProvider.notifier).retryBootstrap();
          ref.invalidate(ledgerProvider);
        },
        secondaryLabel: 'Import a backup file',
        onSecondaryAction: () => context.push('/data-backup'),
        tertiaryLabel: 'Reset local wallet',
        onTertiaryAction: () async {
          final confirmed = await showAppConfirmDialog(
            context,
            title: 'Reset local wallet?',
            message: 'This clears any unsynced wallet data stored on this device before reconnecting to your account. Export or keep a backup first if you need it.',
            confirmLabel: 'Reset local wallet',
            destructive: true,
          );
          if (!confirmed) return;
          ref.read(cloudSyncControllerProvider.notifier).retryBootstrap();
          await ref.read(ledgerProvider.notifier).clearLocalWallet();
          ref.invalidate(ledgerProvider);
        },
        onSignOut: onSignOut,
      );
    }

    return BrandedLoadingState(
      stage: startup.stage,
      message: startup.message ?? 'Wallet ready',
      progress: startup.progress,
    );
  }
}
