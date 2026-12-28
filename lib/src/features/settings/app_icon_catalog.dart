import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const String kAppIconStorageKey = 'one_wallet.device.app_icon.v1';
const String kDefaultAppIconId = '107_fusion_flared_1w';
const _smsChannel = MethodChannel('com.joelpjoji.one.wallet/sms');

/// Overridden to `true` in Screen Studio so the web preview mirrors Android's
/// Settings → Appearance → App icon row while keeping real web/iOS/desktop clean.
final showAppIconPreviewProvider = Provider<bool>((ref) => false);

@immutable
class AppIconOption {
  const AppIconOption({
    required this.id,
    required this.label,
    required this.number,
  });

  final String id;
  final String label;
  final int number;

  String get assetPath => 'assets/app_icons/$id.png';
  String get androidAliasName => 'MainActivityAlias_$id';
  bool get isDefault => id == kDefaultAppIconId;
}

/// Complete catalog of all 43 1Wallet app icons archived in `docs/future-icons/`.
const List<AppIconOption> kAppIconOptions = [
  AppIconOption(id: '107_fusion_flared_1w', label: 'Flared 1W', number: 107),
  AppIconOption(id: '01_1w_navy_emerald', label: 'Navy Emerald', number: 1),
  AppIconOption(
    id: '04_1w_gradient_aurora',
    label: 'Gradient Aurora',
    number: 4,
  ),
  AppIconOption(id: '06_w_obsidian_fold', label: 'Obsidian Fold', number: 6),
  AppIconOption(
    id: '10_w_cobalt_isometric',
    label: 'Cobalt Isometric',
    number: 10,
  ),
  AppIconOption(id: '11_one_sliced_red', label: 'Sliced Red', number: 11),
  AppIconOption(id: '16_wallet_navy_one', label: 'Navy One', number: 16),
  AppIconOption(id: '17_wallet_glass_cards', label: 'Glass Cards', number: 17),
  AppIconOption(id: '19_wallet_pastel_mint', label: 'Pastel Mint', number: 19),
  AppIconOption(id: '26_flow_w_ink_serif', label: 'Ink Serif', number: 26),
  AppIconOption(id: '27_flow_w_cobalt_wave', label: 'Cobalt Wave', number: 27),
  AppIconOption(
    id: '29_flow_w_terracotta_arc',
    label: 'Terracotta Arc',
    number: 29,
  ),
  AppIconOption(
    id: '30_flow_w_monochrome_split',
    label: 'Mono Split',
    number: 30,
  ),
  AppIconOption(
    id: '31_ligature_1w_slate',
    label: 'Slate Ligature',
    number: 31,
  ),
  AppIconOption(
    id: '32_ligature_1w_emerald',
    label: 'Emerald Ligature',
    number: 32,
  ),
  AppIconOption(
    id: '35_ligature_1w_carbon_amber',
    label: 'Carbon Amber',
    number: 35,
  ),
  AppIconOption(id: '41_wallet_wave_pocket', label: 'Wave Pocket', number: 41),
  AppIconOption(
    id: '42_wallet_pebble_bifold',
    label: 'Pebble Bifold',
    number: 42,
  ),
  AppIconOption(
    id: '46_sculpt_flow_horizon',
    label: 'Flow Horizon',
    number: 46,
  ),
  AppIconOption(id: '49_sculpt_card_ribbon', label: 'Card Ribbon', number: 49),
  AppIconOption(id: '50_sculpt_monolith_w1', label: 'Monolith W1', number: 50),
  AppIconOption(id: '51_crop_w_diagonal', label: 'Diagonal Crop', number: 51),
  AppIconOption(id: '52_crop_1_corner', label: 'Corner 1', number: 52),
  AppIconOption(id: '57_iso_block_w', label: 'Iso Block W', number: 57),
  AppIconOption(id: '59_iso_card_vault', label: 'Card Vault', number: 59),
  AppIconOption(id: '60_iso_trifold_1w', label: 'Trifold 1W', number: 60),
  AppIconOption(id: '66_opt_split_bw', label: 'Split B&W', number: 66),
  AppIconOption(
    id: '70_opt_circular_badge_w',
    label: 'Circular Badge',
    number: 70,
  ),
  AppIconOption(id: '72_meta_paperclip_w', label: 'Paperclip W', number: 72),
  AppIconOption(
    id: '73_meta_zipper_wallet',
    label: 'Zipper Wallet',
    number: 73,
  ),
  AppIconOption(id: '75_meta_horizon_sun_w', label: 'Horizon Sun', number: 75),
  AppIconOption(
    id: '76_mix_continuous_sliced_1w',
    label: 'Continuous 1W',
    number: 76,
  ),
  AppIconOption(
    id: '77_mix_cobalt_ribbon_split',
    label: 'Cobalt Ribbon',
    number: 77,
  ),
  AppIconOption(
    id: '78_mix_obsidian_lime_flow',
    label: 'Obsidian Lime',
    number: 78,
  ),
  AppIconOption(
    id: '80_mix_terracotta_monolith',
    label: 'Terracotta Block',
    number: 80,
  ),
  AppIconOption(
    id: '84_mix_wallet_pebble_horizon',
    label: 'Pebble Horizon',
    number: 84,
  ),
  AppIconOption(id: '87_mix_iso_fan_wallet', label: 'Fan Wallet', number: 87),
  AppIconOption(id: '88_mix_iso_fold_corner', label: 'Fold Corner', number: 88),
  AppIconOption(
    id: '89_mix_diagonal_stack_flow',
    label: 'Diagonal Stack',
    number: 89,
  ),
  AppIconOption(
    id: '92_mix_mirror_1w_horizon',
    label: 'Mirror Horizon',
    number: 92,
  ),
  AppIconOption(id: '94_mix_seal_ribbon_1w', label: 'Seal Ribbon', number: 94),
  AppIconOption(
    id: '96_flagship_midnight_1w',
    label: 'Midnight 1W',
    number: 96,
  ),
  AppIconOption(
    id: '97_flagship_paper_swiss',
    label: 'Paper Swiss',
    number: 97,
  ),
];

AppIconOption findAppIconOption(String? id) {
  if (id == null || id.isEmpty) return kAppIconOptions.first;
  return kAppIconOptions.firstWhere(
    (option) => option.id == id,
    orElse: () => kAppIconOptions.first,
  );
}

Future<String?> getActiveAndroidAppIconId() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    return await _smsChannel.invokeMethod<String>('getAppIconId');
  } catch (_) {
    return null;
  }
}

Future<bool> setAndroidAppIconId(String iconId, {bool restart = false}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return true;
  try {
    final result = await _smsChannel.invokeMethod<bool>('setAppIcon', {
      'iconId': iconId,
      'restart': restart,
    });
    return result ?? false;
  } catch (_) {
    return false;
  }
}
