import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../security/app_lock.dart';
import 'play_store_update_service.dart';

/// Hands update prompts straight to Google Play. When [PlayStoreUpdateService]
/// asks for a prompt, Play's own half-screen dialog (with its Update button)
/// opens; Play then downloads and installs the update itself. There is no
/// custom 1Wallet update sheet.
///
/// Lives inside the app lock gate, so Play's dialog never opens over a locked
/// wallet; a prompt raised while locked waits until the gate is unlocked.
class PlayUpdatePromptHost extends ConsumerStatefulWidget {
  const PlayUpdatePromptHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<PlayUpdatePromptHost> createState() =>
      _PlayUpdatePromptHostState();
}

class _PlayUpdatePromptHostState extends ConsumerState<PlayUpdatePromptHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStart());
  }

  void _maybeStart() {
    if (!mounted) return;
    if (ref.read(appLockProvider).locked) return;
    final update = ref.read(playStoreUpdateProvider);
    if (!update.promptPending) return;
    final notifier = ref.read(playStoreUpdateProvider.notifier);
    notifier.consumePrompt();
    // A download that already finished installs on its own (auto-install).
    if (update.status == PlayStoreUpdateStatus.updateAvailable) {
      notifier.startUpdate();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AppLockState>(appLockProvider, (prev, next) {
      if ((prev?.locked ?? false) && !next.locked) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStart());
      }
    });
    ref.listen<PlayStoreUpdateState>(playStoreUpdateProvider, (prev, next) {
      if (next.promptPending && !(prev?.promptPending ?? false)) {
        _maybeStart();
      }
    });
    return widget.child;
  }
}
