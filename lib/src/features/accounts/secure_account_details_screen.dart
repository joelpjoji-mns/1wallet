import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/sensitive_copy_notice.dart';
import '../../utils/secure_key_store.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/credit_card_view.dart';
import '../common/route_scaffold.dart';
import '../onboarding/feature_discovery_guide.dart';
import 'secure_details_access.dart';

class SecureAccountDetailsScreen extends ConsumerStatefulWidget {
  const SecureAccountDetailsScreen({super.key, required this.accountId});

  final String accountId;

  @override
  ConsumerState<SecureAccountDetailsScreen> createState() =>
      _SecureAccountDetailsScreenState();
}

class _SecureAccountDetailsScreenState
    extends ConsumerState<SecureAccountDetailsScreen> {
  // Card fields
  final _cardNumberController = TextEditingController();
  final _expiryController = TextEditingController();
  final _ccvController = TextEditingController();

  // Bank fields
  final _accountNumberController = TextEditingController();

  // Custom fields
  final List<MapEntry<String, TextEditingController>> _customFields = [];
  bool _decryptionFailed = false;
  bool _saving = false;
  bool _unlocked = false;
  bool _authenticating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _authenticateAndLoad();
    });
  }

  Future<void> _authenticateAndLoad() async {
    if (_authenticating) return;
    final ledger = ref.read(ledgerProvider);
    final account = accountById(ledger, widget.accountId);
    if (account == null) return;
    setState(() => _authenticating = true);
    try {
      final ok = await ref
          .read(secureDetailsUnlockProvider.notifier)
          .unlock(
            account,
            userId: ledger.userId,
            reason: 'Authenticate to view secure account details',
          );
      if (!mounted || !ok) return;
      // Show the form only once it is filled in: saving blank fields that are
      // still loading would drop the stored values.
      await _loadEncryptedDetails();
      if (mounted) setState(() => _unlocked = true);
    } catch (e) {
      debugPrint('Secure details authentication failed: ${e.runtimeType}');
    } finally {
      if (mounted) setState(() => _authenticating = false);
    }
  }

  Future<void> _loadEncryptedDetails() async {
    if (!mounted) return;
    final state = ref.read(ledgerProvider);
    final account = state.accounts.firstWhereOrNull(
      (a) => a.id == widget.accountId,
    );
    if (account == null) return;

    if (account.encryptedDetails != null) {
      try {
        final details = await decryptSecureDetails(
          account,
          userId: state.userId,
        );
        if (!mounted || ref.read(ledgerProvider).userId != state.userId) {
          return;
        }
        final decryptedEntries = details.values;
        final hasLegacy = decryptedEntries.keys.any(
          (key) =>
              SecureKeyStore.isLegacyFormat(account.encryptedDetails![key]!),
        );
        if (details.error case final error?) {
          _decryptionFailed = true;
          debugPrint('Secure details unavailable: ${error.runtimeType}');
        }

        decryptedEntries.forEach((k, decrypted) {
          if (k == 'number' || k == 'account_number') {
            if (account.type == 'card' || account.type == 'credit_card') {
              _cardNumberController.text = decrypted;
            } else {
              _accountNumberController.text = decrypted;
            }
          } else if (k == 'expiry') {
            _expiryController.text = decrypted;
          } else if (k == 'ccv') {
            _ccvController.text = decrypted;
          } else if (k == 'routing_number') {
            _customFields.add(
              MapEntry(
                'Routing Number',
                TextEditingController(text: decrypted),
              ),
            );
          } else if (k != 'name' && k != 'bank_name') {
            _customFields.add(
              MapEntry(k, TextEditingController(text: decrypted)),
            );
          }
        });

        // Silently migrate legacy-format values to the new secure format.
        if (hasLegacy && mounted && !_decryptionFailed) {
          unawaited(_saveSecureDetails(account, silent: true));
        }
      } catch (e) {
        debugPrint('Decryption error: ${e.runtimeType}');
      }
    }
  }

  @override
  void dispose() {
    // These controllers hold decrypted plaintext (card number, expiry, CVV,
    // and any custom secure fields) — dispose them promptly on teardown so
    // the sensitive text doesn't linger in undisposed ChangeNotifier state.
    _cardNumberController.dispose();
    _expiryController.dispose();
    _ccvController.dispose();
    _accountNumberController.dispose();
    for (final field in _customFields) {
      field.value.dispose();
    }
    super.dispose();
  }

  void _copyToClipboard(String text) {
    if (text.isEmpty) return;
    final sanitized = text.replaceAll(RegExp(r'\s+'), '');
    unawaited(copySensitiveWithNotice(context, sanitized));
  }

  Future<void> _addCustomField() async {
    final added = await showDialog<({String name, String value})>(
      context: context,
      builder: (_) => const _AddCustomFieldDialog(),
    );
    if (added == null || !mounted) return;
    final trimmedName = added.name.trim();
    if (trimmedName.isEmpty ||
        statementMetadataKeys.contains(trimmedName) ||
        const {
          'number',
          'account_number',
          'expiry',
          'ccv',
          'routing_number',
          'name',
          'bank_name',
        }.contains(trimmedName.toLowerCase()) ||
        _customFields.any(
          (field) => field.key.toLowerCase() == trimmedName.toLowerCase(),
        )) {
      return;
    }
    setState(() {
      _customFields.add(
        MapEntry(trimmedName, TextEditingController(text: added.value)),
      );
    });
  }

  Future<void> _saveSecureDetails(
    Account account, {
    bool silent = false,
  }) async {
    if (_saving || _decryptionFailed || !mounted) return;
    _saving = true;
    final owner = ref.read(ledgerProvider).userId;
    final cardNumber = _cardNumberController.text;
    final expiry = _expiryController.text;
    final ccv = _ccvController.text;
    final accountNumber = _accountNumberController.text;
    final fields = [
      for (final field in _customFields) MapEntry(field.key, field.value.text),
    ];
    final Map<String, String> newEncrypted = {
      for (final entry
          in (account.encryptedDetails ?? const <String, String>{}).entries)
        if (statementMetadataKeys.contains(entry.key)) entry.key: entry.value,
    };
    try {
      final isCard = account.type == 'card' || account.type == 'credit_card';
      String? newCardLast4 = account.cardLast4;
      String? newAccountLast4 = account.accountLast4;

      if (isCard) {
        if (cardNumber.isNotEmpty) {
          newEncrypted['number'] = await SecureKeyStore.encrypt(
            cardNumber,
            userId: owner,
            context: SecureKeyStore.fieldContext(account.id, 'number'),
          );
        }
        if (expiry.isNotEmpty) {
          newEncrypted['expiry'] = await SecureKeyStore.encrypt(
            expiry,
            userId: owner,
            context: SecureKeyStore.fieldContext(account.id, 'expiry'),
          );
        }
        if (ccv.isNotEmpty) {
          newEncrypted['ccv'] = await SecureKeyStore.encrypt(
            ccv,
            userId: owner,
            context: SecureKeyStore.fieldContext(account.id, 'ccv'),
          );
        }
        if (cardNumber.length >= 4) {
          newCardLast4 = cardNumber.substring(cardNumber.length - 4);
        }
      } else {
        if (accountNumber.isNotEmpty) {
          newEncrypted['account_number'] = await SecureKeyStore.encrypt(
            accountNumber,
            userId: owner,
            context: SecureKeyStore.fieldContext(account.id, 'account_number'),
          );
        }
        if (accountNumber.length >= 4) {
          newAccountLast4 = accountNumber.substring(accountNumber.length - 4);
        }
      }

      for (final field in fields) {
        if (field.value.isNotEmpty) {
          newEncrypted[field.key] = await SecureKeyStore.encrypt(
            field.value,
            userId: owner,
            context: SecureKeyStore.fieldContext(account.id, field.key),
          );
        }
      }

      if (!mounted || ref.read(ledgerProvider).userId != owner) {
        throw const StaleLedgerSessionException();
      }
      await ref
          .read(ledgerProvider.notifier)
          .upsertAccount(
            id: account.id,
            name: account.name,
            type: account.type,
            currency: account.currency,
            color: account.color,
            institution: account.institution,
            groupName: account.groupName,
            cardLast4: newCardLast4,
            accountLast4: newAccountLast4,
            includeInTotals: account.includeInTotals,
            includeInReports: account.includeInReports,
            includeInNetWorth: account.includeInNetWorth,
            showOnHome: account.showOnHome,
            isArchived: account.isArchived,
            encryptedDetails: newEncrypted.isNotEmpty ? newEncrypted : null,
          );
      if (!silent && mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      debugPrint('Secure details save failed: ${e.runtimeType}');
    } finally {
      _saving = false;
    }
  }

  Future<void> _archiveAccount(Account account) async {
    final confirm = await showAppConfirmDialog(
      context,
      title: 'Close account?',
      message: 'This account will be archived and hidden from most views, but its history will be kept.',
      confirmLabel: 'Close Account',
      destructive: true,
    );

    if (confirm && mounted) {
      await ref
          .read(ledgerProvider.notifier)
          .upsertAccount(
            id: account.id,
            name: account.name,
            type: account.type,
            currency: account.currency,
            openingBalanceMinor: account.openingBalance.amountMinor,
            color: account.color,
            institution: account.institution,
            groupName: account.groupName,
            cardLast4: account.cardLast4,
            accountLast4: account.accountLast4,
            loanDetails: account.loanDetails,
            encryptedDetails: account.encryptedDetails,
            creditLimit: account.creditLimit,
            includeInTotals: account.includeInTotals,
            includeInReports: account.includeInReports,
            includeInNetWorth: account.includeInNetWorth,
            showOnHome: account.showOnHome,
            isArchived: true,
          );
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  Widget _buildFieldWithCopy(
    TextEditingController controller,
    String label, [
    TextInputType? type,
    int? maxLength,
    List<TextInputFormatter>? formatters,
  ]) {
    final upper = label.toUpperCase();
    final obscure =
        upper.contains('CVV') || upper.contains('CCV') || upper.contains('PIN');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: TextFormField(
              controller: controller,
              decoration: InputDecoration(labelText: label),
              keyboardType: type ?? TextInputType.text,
              obscureText: obscure,
              maxLength: maxLength,
              inputFormatters: formatters,
              onChanged: (_) => setState(() {}),
            ),
          ),
          IconButton(
            tooltip: 'Copy $label',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () => _copyToClipboard(controller.text),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final unlock = ref.watch(secureDetailsUnlockProvider);
    final account = state.accounts.firstWhereOrNull(
      (a) => a.id == widget.accountId,
    );
    if (account == null) {
      return RouteScaffold(
        title: 'Secure Details',
        child: EmptyState(
          icon: Icons.no_accounts_outlined,
          title: 'Account not found',
          body: 'This account is no longer available in your wallet data.',
          actionLabel: 'Back',
          onAction: () {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
          },
        ),
      );
    }

    if (!_unlocked) {
      final alreadyUnlocked =
          unlock == (userId: state.userId, accountId: account.id);
      if (alreadyUnlocked) {
        return const RouteScaffold(
          discoveryFeature: 'account-details',
          title: 'Secure Details',
          child: Center(child: AppInlineSpinner()),
        );
      }
      return RouteScaffold(
        discoveryFeature: 'account-details',
        title: 'Secure Details',
        child: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'Authentication required',
          body:
              'Verify your identity to view or edit encrypted account details.',
          actionLabel: _authenticating ? 'Authenticating…' : 'Unlock',
          onAction: _authenticating ? null : _authenticateAndLoad,
        ),
      );
    }

    final isCard = account.type == 'card' || account.type == 'credit_card';

    return RouteScaffold(
      discoveryFeature: 'account-details',
      title: 'Secure Details',
      actions: [
        DiscoveryGuideAnchor(
          id: 'save',
          child: HeaderSaveAction(onPressed: () => _saveSecureDetails(account)),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isCard)
            CreditCardView(
              cardNumber: _cardNumberController.text,
              expiry: _expiryController.text,
              ccv: _ccvController.text,
              cardHolder: account.name,
              gradientStart:
                  account.color ?? Theme.of(context).colorScheme.primary,
              gradientEnd:
                  (account.color ?? Theme.of(context).colorScheme.primary)
                      .withValues(alpha: 0.59),
              isUnlocked: true,
              customFields: Map.fromEntries(
                _customFields
                    .where((e) => e.value.text.isNotEmpty)
                    .map((e) => MapEntry(e.key, e.value.text)),
              ),
            )
          else
            CreditCardView(
              type: 'bank',
              cardNumber: _accountNumberController.text,
              expiry: '',
              ccv: '',
              cardHolder: account.name,
              gradientStart:
                  account.color ?? Theme.of(context).colorScheme.primary,
              gradientEnd:
                  (account.color ?? Theme.of(context).colorScheme.primary)
                      .withValues(alpha: 0.59),
              isUnlocked: true,
              customFields: Map.fromEntries(
                _customFields
                    .where((e) => e.value.text.isNotEmpty)
                    .map((e) => MapEntry(e.key, e.value.text)),
              ),
            ),

          const SizedBox(height: AppSpacing.xxl),
          const DiscoveryGuideAnchor(
            id: 'credentials',
            child: Text(
              'Edit Details',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          if (isCard) ...[
            _buildFieldWithCopy(
              _cardNumberController,
              'Card Number',
              TextInputType.number,
              19,
            ),
            Row(
              children: [
                Expanded(
                  child: _buildFieldWithCopy(
                    _expiryController,
                    'Expiry (MM/YY)',
                    TextInputType.number,
                    5,
                    [_ExpiryDateFormatter()],
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: _buildFieldWithCopy(
                    _ccvController,
                    'CVV',
                    TextInputType.number,
                    4,
                  ),
                ),
              ],
            ),
          ] else ...[
            _buildFieldWithCopy(
              _accountNumberController,
              'Account Number',
              TextInputType.number,
            ),
          ],

          const SizedBox(height: AppSpacing.xl),

          if (_customFields.isNotEmpty) ...[
            const Divider(),
            const Text(
              'Custom Fields',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: AppSpacing.md),
            for (var i = 0; i < _customFields.length; i++)
              Row(
                children: [
                  Expanded(
                    child: _buildFieldWithCopy(
                      _customFields[i].value,
                      _customFields[i].key,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove ${_customFields[i].key}',
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                    color: Theme.of(context).colorScheme.error,
                    onPressed: () {
                      setState(() {
                        final removed = _customFields.removeAt(i);
                        removed.value.dispose();
                      });
                    },
                  ),
                ],
              ),
          ],

          const SizedBox(height: AppSpacing.md),
          OutlinedButton.icon(
            onPressed: _addCustomField,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add custom field'),
          ),

          const SizedBox(height: AppSpacing.xl),
          const Divider(),
          const SizedBox(height: AppSpacing.md),

          OutlinedButton.icon(
            onPressed: () => _archiveAccount(account),
            icon: const Icon(Icons.archive_outlined),
            label: const Text('Close Account'),
            style: AppButtonStyles.destructiveOutlined(context),
          ),

          const SizedBox(height: AppSpacing.xl),
          Text(
            'These details are encrypted and stored locally. The last 4 digits of your primary number will be mapped for SMS automation.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _ExpiryDateFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.length < oldValue.text.length) {
      if (oldValue.text.length == 3 &&
          oldValue.text.endsWith('/') &&
          newValue.text.length == 2) {
        return TextEditingValue(
          text: newValue.text.substring(0, 1),
          selection: const TextSelection.collapsed(offset: 1),
        );
      }
      return newValue;
    }

    String newText = newValue.text.replaceAll('/', '');

    if (newText.length > 4) {
      newText = newText.substring(0, 4);
    }

    if (newText.length >= 3) {
      newText = '${newText.substring(0, 2)}/${newText.substring(2)}';
    } else if (newText.length == 2 &&
        newValue.text.length > oldValue.text.length) {
      newText = '$newText/';
    }

    return TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newText.length),
    );
  }
}

extension _FirstWhereOrNull<T> on Iterable<T> {
  T? firstWhereOrNull(bool Function(T value) test) {
    for (final value in this) {
      if (test(value)) return value;
    }
    return null;
  }
}

class _AddCustomFieldDialog extends StatefulWidget {
  const _AddCustomFieldDialog();

  @override
  State<_AddCustomFieldDialog> createState() => _AddCustomFieldDialogState();
}

class _AddCustomFieldDialogState extends State<_AddCustomFieldDialog> {
  final _nameCtrl = TextEditingController();
  final _valueCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _valueCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Custom Field'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppGlassTextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(
              labelText: 'Field Name (e.g. PIN)',
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          AppGlassTextField(
            controller: _valueCtrl,
            decoration: const InputDecoration(labelText: 'Value'),
          ),
        ],
      ),
      actions: appDialogActions([
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            name: _nameCtrl.text,
            value: _valueCtrl.text,
          )),
          child: const Text('Add'),
        ),
      ]),
    );
  }
}
