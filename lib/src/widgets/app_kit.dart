import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart' as g1455;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../data/ledger_models.dart';
import '../data/ledger_providers.dart';
import '../design/tokens.dart';
import '../theme/app_theme.dart';
import 'privacy_text.dart';

/// A horizontal drag gesture recognizer that only claims gestures moving to the right
/// (dx > 0) beyond touch slop. Rejects gestures moving to the left so that
/// parent horizontal navigators (such as PageView) can handle leftward gestures seamlessly.
class RightSwipeGestureRecognizer extends HorizontalDragGestureRecognizer {
  RightSwipeGestureRecognizer({super.debugOwner, super.supportedDevices});

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final slop = computeHitSlop(pointerDeviceKind, gestureSettings);
    // If moving right (dx > 0) beyond touch slop: declare win in gesture arena
    if (globalDistanceMoved > slop) {
      return true;
    }
    // If moving left (dx < 0), immediately reject so parent PageView wins without delay
    if (globalDistanceMoved < -0.5) {
      resolve(GestureDisposition.rejected);
    }
    return false;
  }
}

/// Wraps widgets to detect a rightward swipe gesture to trigger drawer opening,
/// while letting leftward swipes pass through to parent PageView and vertical
/// scrolls pass through to scrollable lists.
class RightSwipeToOpenDrawer extends StatefulWidget {
  const RightSwipeToOpenDrawer({
    required this.child,
    required this.onOpenDrawer,
    this.enabled = true,
    super.key,
  });

  final Widget child;
  final VoidCallback onOpenDrawer;
  final bool enabled;

  @override
  State<RightSwipeToOpenDrawer> createState() => _RightSwipeToOpenDrawerState();
}

class _RightSwipeToOpenDrawerState extends State<RightSwipeToOpenDrawer> {
  double _dragDistance = 0.0;
  bool _triggered = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        RightSwipeGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<RightSwipeGestureRecognizer>(
              () => RightSwipeGestureRecognizer(),
              (RightSwipeGestureRecognizer instance) {
                instance
                  ..onStart = (_) {
                    _dragDistance = 0.0;
                    _triggered = false;
                  }
                  ..onUpdate = (details) {
                    _dragDistance += details.delta.dx;
                    if (!_triggered && _dragDistance > 38.0) {
                      _triggered = true;
                      widget.onOpenDrawer();
                    }
                  }
                  ..onEnd = (details) {
                    if (!_triggered) {
                      final velocity = details.primaryVelocity ?? 0.0;
                      if (velocity > 100.0 || _dragDistance > 24.0) {
                        _triggered = true;
                        widget.onOpenDrawer();
                      }
                    }
                  };
              },
            ),
      },
      child: widget.child,
    );
  }
}

/// A consistent, accessible top-right action for single-screen form saves.
class HeaderSaveAction extends StatefulWidget {
  const HeaderSaveAction({
    required this.onPressed,
    super.key,
    this.isSaving = false,
  });

  final Future<void> Function() onPressed;
  final bool isSaving;

  @override
  State<HeaderSaveAction> createState() => _HeaderSaveActionState();
}

@immutable
class GlassDropdownOption<T> {
  const GlassDropdownOption(this.value, this.label, {this.icon});
  final T value;
  final String label;
  final IconData? icon;
}

/// Compact glass dropdown used for short, non-searchable option lists.
class GlassDropdownPill<T> extends ConsumerWidget {
  const GlassDropdownPill({
    required this.value,
    required this.options,
    required this.onChanged,
    this.icon,
    this.semanticLabel,
    this.maxLabelWidth = 148,
    this.compact = false,
    this.displayLabel,
    this.onPrevious,
    this.onNext,
    this.active = false,
    this.scale = 1,
    this.compactHeight = 48,
    super.key,
  }) : assert(scale > 0 && scale <= 1);

  final T value;
  final List<GlassDropdownOption<T>> options;
  final ValueChanged<T> onChanged;
  final IconData? icon;
  final String? semanticLabel;
  final double maxLabelWidth;
  final bool compact;
  final double scale;

  /// Minimum height of the [compact] trigger.
  final double compactHeight;
  final String? displayLabel;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  /// Highlights the pill in the accent colour, e.g. when it holds a
  /// non-default filter value.
  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pillColor = active
        ? scheme.primary.withValues(alpha: isDark ? 0.22 : 0.15)
        : isDark
        ? scheme.surfaceContainerHigh.withValues(alpha: 0.6)
        : scheme.surfaceContainerHigh.withValues(alpha: 0.85);
    final pillBorder = Border.all(
      color: active
          ? scheme.primary.withValues(alpha: isDark ? 0.35 : 0.25)
          : scheme.outlineVariant.withValues(alpha: 0.4),
      width: 0.5,
    );
    final pillForeground = active ? scheme.primary : scheme.onSurface;
    final matching = options.where((option) => option.value == value);
    final selected = matching.isEmpty ? null : matching.first;
    final label =
        selected?.label ?? (options.isEmpty ? '' : options.first.label);

    // Read dropdown optics from user preferences and build LiquidGlassSettings
    final prefs = ref.watch(ledgerProvider.select((s) => s.preferences));
    final optics = prefs.opticsFor(GlassComponentTarget.dropdownMenu);
    final glassColor = isDark
        ? Color.fromRGBO(30, 30, 30, optics.backgroundOpacity.clamp(0.0, 0.95))
        : Color.fromRGBO(
            255,
            255,
            255,
            optics.backgroundOpacity.clamp(0.0, 0.95),
          );
    final settings = LiquidGlassSettings(
      blur: optics.blur,
      glassColor: glassColor,
      thickness:
          8 +
          GlassOpticRanges.refractionLevel.clamp(optics.refractionLevel) * 6,
      refractiveIndex:
          1.0 +
          GlassOpticRanges.refractionLevel.clamp(optics.refractionLevel) * 0.25,
      lightIntensity: optics.specularOpacity.clamp(0.0, 1.0),
    );

    return GlassMenu(
      menuWidth: 220,
      quality: GlassQuality.standard,
      settings: settings,
      items: [
        for (final option in options)
          GlassMenuItem(
            title: option.label,
            isSelected: option.value == value,
            titleStyle: TextStyle(
              color: option.value == value ? scheme.primary : scheme.onSurface,
              fontSize: 14,
              fontWeight: option.value == value
                  ? FontWeight.w700
                  : FontWeight.w500,
              fontFamily: 'Inter',
            ),
            iconColor: option.value == value
                ? scheme.primary
                : scheme.onSurface,
            icon: Icon(
              option.icon ??
                  (option.value == value
                      ? Icons.check_rounded
                      : Icons.circle_outlined),
              size: 18,
              color: option.value == value
                  ? scheme.primary
                  : scheme.onSurfaceVariant,
            ),
            onTap: () => onChanged(option.value),
          ),
      ],
      triggerBuilder: (context, toggleMenu) {
        if (compact) {
          final content = Tooltip(
            message: semanticLabel ?? label,
            excludeFromSemantics: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                onTap: toggleMenu,
                // Short pills keep their painted height inside a 48dp hit area.
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    vertical: compactHeight < 48 ? (48 - compactHeight) / 2 : 0,
                  ),
                  child: Ink(
                    decoration: BoxDecoration(
                      color: pillColor,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      border: pillBorder,
                    ),
                    child: Container(
                      // The 0.5px border on each side completes the height.
                      constraints: BoxConstraints(minHeight: compactHeight - 1),
                      alignment: Alignment.center,
                      padding: EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: compactHeight < 48
                            ? AppSpacing.xxs
                            : AppSpacing.xs,
                      ),
                      child:
                          icon != null &&
                              MediaQuery.textScalerOf(context).scale(12) > 18
                          ? Icon(
                              icon,
                              size: 24,
                              color: pillForeground,
                              semanticLabel: semanticLabel ?? label,
                            )
                          : Text(
                              displayLabel ?? label,
                              semanticsLabel: semanticLabel ?? label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    color: pillForeground,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          );
          return onPrevious != null || onNext != null
              ? _GlassDropdownPillSwipeHandler(
                  onPrevious: onPrevious,
                  onNext: onNext,
                  child: content,
                )
              : content;
        }
        final content = DecoratedBox(
          decoration: BoxDecoration(
            color: pillColor,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: pillBorder,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onPrevious != null)
                  Tooltip(
                    message: 'Previous period',
                    child: InkWell(
                      borderRadius: const BorderRadius.horizontal(
                        left: Radius.circular(AppRadii.pill),
                      ),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        onPrevious!();
                      },
                      child: Padding(
                        padding: EdgeInsets.only(
                          left: 6 * scale,
                          top: AppSpacing.xs * scale,
                          bottom: AppSpacing.xs * scale,
                        ),
                        child: Icon(
                          Icons.chevron_left_rounded,
                          size: 16 * scale,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                InkWell(
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  onTap: toggleMenu,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      onPrevious != null ? 0 : AppSpacing.sm * scale,
                      AppSpacing.xs * scale,
                      onNext != null ? 0 : AppSpacing.sm * scale,
                      AppSpacing.xs * scale,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, size: 16 * scale, color: scheme.primary),
                          SizedBox(width: AppSpacing.xxs * scale),
                        ],
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxLabelWidth),
                          child: Text(
                            displayLabel ?? label,
                            semanticsLabel: displayLabel != null ? label : null,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.apply(
                                  fontSizeFactor: scale,
                                  letterSpacingFactor: scale,
                                )
                                .copyWith(
                                  color: pillForeground,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ),
                        SizedBox(width: AppSpacing.xxxs * scale),
                        Icon(
                          Icons.expand_more_rounded,
                          size: 16 * scale,
                          color: pillForeground,
                        ),
                      ],
                    ),
                  ),
                ),
                if (onNext != null)
                  Tooltip(
                    message: 'Next period',
                    child: InkWell(
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(AppRadii.pill),
                      ),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        onNext!();
                      },
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: 6 * scale,
                          top: AppSpacing.xs * scale,
                          bottom: AppSpacing.xs * scale,
                        ),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 16 * scale,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );

        if (onPrevious != null || onNext != null) {
          return _GlassDropdownPillSwipeHandler(
            onPrevious: onPrevious,
            onNext: onNext,
            child: content,
          );
        }

        return content;
      },
    );
  }
}

class _GlassDropdownPillSwipeHandler extends StatefulWidget {
  const _GlassDropdownPillSwipeHandler({
    required this.child,
    this.onPrevious,
    this.onNext,
  });

  final Widget child;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  State<_GlassDropdownPillSwipeHandler> createState() =>
      _GlassDropdownPillSwipeHandlerState();
}

class _GlassDropdownPillSwipeHandlerState
    extends State<_GlassDropdownPillSwipeHandler> {
  double _dragDistance = 0.0;
  bool _triggered = false;

  void _triggerPrev() {
    if (_triggered || widget.onPrevious == null) return;
    _triggered = true;
    HapticFeedback.lightImpact();
    widget.onPrevious!();
  }

  void _triggerNext() {
    if (_triggered || widget.onNext == null) return;
    _triggered = true;
    HapticFeedback.lightImpact();
    widget.onNext!();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        _dragDistance = 0.0;
        _triggered = false;
      },
      onHorizontalDragUpdate: (details) {
        _dragDistance += details.delta.dx;
        // Dragging right (positive dx): moves to previous timeframe
        if (_dragDistance > 24) {
          _triggerPrev();
        } else if (_dragDistance < -24) {
          _triggerNext();
        }
      },
      onHorizontalDragEnd: (details) {
        if (!_triggered) {
          final velocity = details.primaryVelocity ?? 0;
          if (velocity > 80) {
            _triggerPrev();
          } else if (velocity < -80) {
            _triggerNext();
          }
        }
        _dragDistance = 0.0;
        _triggered = false;
      },
      onHorizontalDragCancel: () {
        _dragDistance = 0.0;
        _triggered = false;
      },
      child: widget.child,
    );
  }
}

class _HeaderSaveActionState extends State<HeaderSaveAction> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) => HeaderIconButton(
    icon: Icons.check_rounded,
    loading: widget.isSaving || _busy,
    onPressed: widget.isSaving || _busy
        ? null
        : () async {
            setState(() => _busy = true);
            try {
              await widget.onPressed();
            } finally {
              if (mounted) setState(() => _busy = false);
            }
          },
    semanticLabel: widget.isSaving || _busy ? 'Saving' : 'Save',
  );
}

class AppResponsiveLayout extends StatelessWidget {
  const AppResponsiveLayout({
    required this.mobile,
    required this.desktop,
    this.desktopBreakpoint = 800,
    super.key,
  });

  final Widget mobile;
  final Widget desktop;
  final double desktopBreakpoint;

  static bool isDesktop(BuildContext context, {double breakpoint = 800}) {
    return MediaQuery.sizeOf(context).width >= breakpoint;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= desktopBreakpoint) {
          return desktop;
        }
        return mobile;
      },
    );
  }
}

/// Dissolves the top of scrollable content with mathematical smootherstep easing
/// using an alpha mask. Prevents hard cutoffs, bands, and step jumps.
class AppTopFadeMask extends StatelessWidget {
  const AppTopFadeMask({
    required this.child,
    this.fadeHeight = 20.0,
    this.enabled = true,
    super.key,
  });

  final Widget child;
  final double fadeHeight;
  final bool enabled;

  @override
  Widget build(BuildContext context) => child;
}

class AppScreen extends StatelessWidget {
  const AppScreen({
    required this.title,
    required this.child,
    super.key,
    this.onMenuPressed,
    this.menuIndicator = false,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.md,
      AppSpacing.sm,
      AppSpacing.md,
      AppSpacing.md,
    ),
    this.scrollable = true,
    this.floatingActionButton,
    this.maxWidth = 800,
  });

  final String title;
  final Widget child;
  final VoidCallback? onMenuPressed;
  final bool menuIndicator;
  final List<Widget> actions;
  final EdgeInsetsGeometry padding;
  final bool scrollable;
  final Widget? floatingActionButton;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final isDesktop = AppResponsiveLayout.isDesktop(context);

    // Adjust bottom clearance to account for bottom navigation bar on mobile
    final contentPadding = scrollable && !isDesktop
        ? padding.add(
            EdgeInsets.only(
              bottom:
                  AppSizes.bottomBarClearance +
                  MediaQuery.paddingOf(context).bottom +
                  AppSizes.bottomBarGap,
            ),
          )
        : padding;

    Widget body = scrollable
        ? AppTopFadeMask(
            child: ListView(padding: contentPadding, children: [child]),
          )
        : Padding(padding: contentPadding, child: child);

    // Apply width constraint but preserve tight vertical constraints
    body = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(
          width: double.infinity,
          height: double.infinity,
          child: body,
        ),
      ),
    );

    // A transparent Material gives text and ink a Material ancestor even
    // when the page is used outside the MainShell scaffold (e.g. the
    // stand-alone /accounts route); without it Text falls back to the
    // framework's debug style.
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: AppHeader(
                      title: title,
                      onMenuPressed: isDesktop ? null : onMenuPressed, // Hide menu button on desktop since drawer is persistent
                      menuIndicator: menuIndicator,
                      actions: actions,
                    ),
                  ),
                ),
                Expanded(child: body),
              ],
            ),
          ),
          if (floatingActionButton != null)
            Positioned(
              right: isDesktop ? AppSpacing.xl : AppSpacing.lg,
              bottom: isDesktop
                  ? AppSpacing.xl
                  : AppSizes.bottomBar +
                        AppSizes.bottomBarOuterVerticalPadding +
                        MediaQuery.paddingOf(context).bottom +
                        AppSizes.bottomBarGap,
              child: floatingActionButton!,
            ),
        ],
      ),
    );
  }
}

class IslandFloatingActionButton extends StatelessWidget {
  const IslandFloatingActionButton({
    required this.icon,
    required this.onPressed,
    super.key,
    this.tooltip,
    this.finish,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;
  final g1455.GlassFinish? finish;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final primaryAccent = scheme.primary;
    final brightPrimary = isDark
        ? (ThemeData.estimateBrightnessForColor(primaryAccent) ==
                  Brightness.dark
              ? Color.lerp(primaryAccent, Colors.white, 0.15)!
              : primaryAccent)
        : primaryAccent;

    final baseFinish =
        finish ??
        g1455.GlassFinish.regular(
          appearance: isDark ? Brightness.dark : Brightness.light,
        );
    final tintAlpha = baseFinish.tint.a;
    final effectiveFinish = baseFinish.copyWith(
      tint: brightPrimary.withAlphaFactor(tintAlpha.clamp(0.0, 0.85)),
    );

    final custom =
        Theme.of(context).extension<AppThemeCustomization>() ??
        const AppThemeCustomization();
    final fabBorderWidth = custom.fabOutlineThickness;
    final hasFabBorder = fabBorderWidth > 0 && custom.fabOutlineOpacity > 0;
    final fabBorderColor = (isDark ? brightPrimary : scheme.primary).withValues(
      alpha: (custom.fabOutlineOpacity * (isDark ? 0.40 : 0.80)).clamp(
        0.0,
        1.0,
      ),
    );

    Widget button = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: hasFabBorder
            ? Border.all(color: fabBorderColor, width: fabBorderWidth)
            : null,
      ),
      child: g1455.GlassSurface(
        borderRadius: BorderRadius.circular(32),
        finish: effectiveFinish,
        labelled: false,
        child: SizedBox(
          width: AppSizes.islandActionSize,
          height: AppSizes.islandActionSize,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  brightPrimary.withAlphaFactor(isDark ? 0.50 : 0.42),
                  Color.lerp(
                    brightPrimary,
                    isDark ? Colors.black : Colors.black87,
                    0.28,
                  )!.withAlphaFactor(isDark ? 0.38 : 0.32),
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: brightPrimary.withAlphaFactor(isDark ? 0.25 : 0.18),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: GlassButton(
              icon: Icon(
                icon,
                color:
                    ThemeData.estimateBrightnessForColor(brightPrimary) ==
                        Brightness.dark
                    ? Colors.white
                    : Colors.black87,
                size: 34,
              ),
              label: tooltip ?? 'Action',
              onTap: onPressed,
              width: 64,
              height: 64,
              iconSize: 34,
              iconColor: scheme.primary,
              glowColor: Colors.transparent,
              glowRadius: 0.0,
              glowOpacity: 0.0,
              useOwnLayer: false,
              style: GlassButtonStyle.transparent,
              quality: GlassQuality.minimal,
              shape: const LiquidOval(),
            ),
          ),
        ),
      ),
    );

    final tooltipMessage = tooltip;
    if (tooltipMessage != null && tooltipMessage.isNotEmpty) {
      button = Tooltip(
        message: tooltipMessage,
        excludeFromSemantics: true,
        child: button,
      );
    }
    return button;
  }
}

class AppHeader extends StatelessWidget {
  const AppHeader({
    required this.title,
    super.key,
    this.onMenuPressed,
    this.menuIndicator = false,
    this.actions = const [],
  });

  final String title;
  final VoidCallback? onMenuPressed;
  final bool menuIndicator;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    final header = GlassAppBar(
      // The package default (44) clamps 48dp header actions below the
      // minimum tap target.
      toolbarHeight: kMinInteractiveDimension,
      centerTitle: false,
      backgroundColor: Colors.transparent,
      surfaceStyle: GlassAppBarSurfaceStyle.transparent,
      automaticSurfaceVisibility: false,
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.w800),
      ),
      leading: onMenuPressed != null
          ? AppMenuAction(
              onPressed: onMenuPressed!,
              showIndicator: menuIndicator,
            )
          : canPop
          ? const AppBackAction()
          : null,
      actions: actions,
    );

    return GlassIsolationScope(
      defaultQuality: GlassQuality.standard,
      child: onMenuPressed != null
          ? RightSwipeToOpenDrawer(onOpenDrawer: onMenuPressed!, child: header)
          : header,
    );
  }
}

/// Combines a base accessibility label with a pending-badge count so screen
/// readers announce e.g. "Open menu, 3 pending" instead of leaving the badge
/// number as a disconnected, context-less text node.
String? _headerButtonSemanticLabel(
  String? label,
  int? badge, {
  bool showIndicator = false,
}) {
  final count = badge ?? 0;
  if (label == null) return null;
  if (count <= 0) {
    if (showIndicator) return '$label, update available';
    return label;
  }
  return '$label, $count pending';
}

class GlassHeaderButton extends StatelessWidget {
  const GlassHeaderButton({
    required this.icon,
    required this.onPressed,
    this.badge,
    this.showIndicator = false,
    this.semanticLabel,
    super.key,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final int? badge;
  final bool showIndicator;

  /// Accessibility label announced by screen readers (e.g. "Open menu").
  /// Without this, `GlassIconButton` exposes an empty label and the button
  /// is announced with no description of its action.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => HeaderIconButton(
    icon: icon,
    onPressed: onPressed,
    badge: badge,
    showIndicator: showIndicator,
    semanticLabel: semanticLabel,
  );
}

class AppMenuAction extends StatelessWidget {
  const AppMenuAction({
    required this.onPressed,
    this.badge,
    this.showIndicator = false,
    super.key,
  });

  final VoidCallback onPressed;
  final int? badge;
  final bool showIndicator;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final buttonRadius = BorderRadius.circular(12);

    Widget menuButton = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        borderRadius: buttonRadius,
        color: isDark
            ? scheme.surfaceContainerHigh.withValues(alpha: 0.5)
            : scheme.surfaceContainerHigh.withValues(alpha: 0.7),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.25),
          width: 0.5,
        ),
      ),
      child: Semantics(
        button: true,
        label: 'Menu',
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: buttonRadius,
            onTap: onPressed,
            child: Center(
              child: Icon(
                Icons.menu_rounded,
                size: 22,
                color: scheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
    menuButton = SizedBox(
      width: 48,
      height: 48,
      child: Center(child: menuButton),
    );

    // If caller explicitly passed a non-zero badge, show it; otherwise do not show
    // duplicate review/notification count badge since it is already displayed on the right.
    if ((badge ?? 0) > 0) {
      final b = badge!;
      menuButton = Badge(
        label: Text(
          b > 9 ? '9+' : '$b',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: scheme.onError,
          ),
        ),
        backgroundColor: scheme.error,
        offset: const Offset(2, -2),
        child: menuButton,
      );
    } else if (showIndicator) {
      menuButton = Badge(
        smallSize: 8,
        backgroundColor: Theme.of(context).colorScheme.primary,
        offset: const Offset(1, -1),
        child: menuButton,
      );
    }

    return Semantics(
      container: true,
      label: _headerButtonSemanticLabel(
        'Open menu',
        badge,
        showIndicator: showIndicator,
      ),
      button: true,
      onTap: onPressed,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
        child: menuButton,
      ),
    );
  }
}

class HeaderIconButton extends StatelessWidget {
  const HeaderIconButton({
    required this.icon,
    required this.onPressed,
    super.key,
    this.badge,
    this.showIndicator = false,
    this.semanticLabel,
    this.tooltip,
    this.loading = false,
    this.destructive = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final int? badge;
  final bool showIndicator;
  final bool loading;

  /// Tints the icon with the error colour (e.g. delete-selection actions).
  final bool destructive;

  /// Accessibility label announced by screen readers. Without this,
  /// `GlassIconButton` exposes an empty label and the button is announced
  /// with no description of its action.
  final String? semanticLabel;

  /// Optional long-press/hover tooltip (usually the same as
  /// [semanticLabel]).
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final message = tooltip;
    if (message != null && message.isNotEmpty) {
      return Tooltip(
        message: message,
        excludeFromSemantics: semanticLabel?.isNotEmpty ?? false,
        child: _buildButton(context),
      );
    }
    return _buildButton(context);
  }

  Widget _buildButton(BuildContext context) {
    final badgeCount = badge ?? 0;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    final buttonRadius = BorderRadius.circular(12);

    Widget iconButton = SizedBox(
      width: 48,
      height: 48,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: buttonRadius,
          onTap: onPressed,
          child: Center(
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                borderRadius: buttonRadius,
                color: isDark
                    ? scheme.surfaceContainerHigh.withValues(alpha: 0.5)
                    : scheme.surfaceContainerHigh.withValues(alpha: 0.7),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.25),
                  width: 0.5,
                ),
              ),
              child: Center(
                child: loading
                    ? const AppInlineSpinner()
                    : Icon(
                        icon,
                        size: 22,
                        color: destructive ? scheme.error : scheme.onSurface,
                      ),
              ),
            ),
          ),
        ),
      ),
    );

    if (badgeCount > 0) {
      iconButton = Badge(
        label: Text(
          badgeCount > 9 ? '9+' : '$badgeCount',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: scheme.onError,
          ),
        ),
        backgroundColor: scheme.error,
        offset: const Offset(2, -2),
        child: iconButton,
      );
    } else if (showIndicator) {
      iconButton = Badge(
        smallSize: 8,
        backgroundColor: scheme.error,
        offset: const Offset(1, -1),
        child: iconButton,
      );
    }

    return Semantics(
      label: _headerButtonSemanticLabel(
        semanticLabel,
        badgeCount,
        showIndicator: showIndicator,
      ),
      button: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
        child: iconButton,
      ),
    );
  }
}

/// A transition builder that smoothly slides upward (`Offset(0, 0.06) -> Offset.zero`)
/// while materializing using `g1455.GlassSurface(materialize: ..., presence: ...)`
/// and fading in.
Widget buildGlassMaterializeTransition(
  Widget child,
  Animation<double> animation, {
  BorderRadius borderRadius = const BorderRadius.all(Radius.circular(16)),
  g1455.GlassFinish? finish,
}) {
  if (animation.isCompleted) {
    return child;
  }
  final curved = CurvedAnimation(
    parent: animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  final slide = Tween<Offset>(
    begin: const Offset(0, 0.06),
    end: Offset.zero,
  ).animate(curved);

  return AnimatedBuilder(
    animation: curved,
    builder: (context, _) {
      final value = curved.value.clamp(0.0, 1.0);
      if (curved.isCompleted || value >= 1.0) {
        return child;
      }
      return SlideTransition(
        position: slide,
        child: Opacity(
          opacity: value,
          child: g1455.GlassSurface(
            materialize: value,
            presence: value,
            borderRadius: borderRadius,
            finish: finish,
            child: child,
          ),
        ),
      );
    },
  );
}

/// Animated switcher that applies the going-up and glass materialize transition
/// when children change.
class GlassMaterializeSwitcher extends StatelessWidget {
  const GlassMaterializeSwitcher({
    required this.child,
    super.key,
    this.duration = const Duration(milliseconds: 320),
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.finish,
  });

  final Widget child;
  final Duration duration;
  final BorderRadius borderRadius;
  final g1455.GlassFinish? finish;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return child;
    }
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) {
        return Stack(
          alignment: Alignment.topCenter,
          children: <Widget>[...previousChildren, ?currentChild],
        );
      },
      transitionBuilder: (child, animation) => buildGlassMaterializeTransition(
        child,
        animation,
        borderRadius: borderRadius,
        finish: finish,
      ),
      child: child,
    );
  }
}

/// Shared cross-platform action control for widget actions, cards, and chrome.
class AppActionButton extends StatelessWidget {
  const AppActionButton({
    required this.label,
    required this.onPressed,
    super.key,
    this.icon,
    this.enabled = true,
    this.prominent = false,
    this.compact = false,
    this.dense = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool enabled;
  final bool prominent;
  final bool compact;

  /// Header-chip height: 25% shorter than the standard 48px button.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isInteractive = enabled && onPressed != null;

    final bg = prominent
        ? scheme.primary.withValues(alpha: isDark ? 0.30 : 0.20)
        : (isDark
              ? scheme.primary.withValues(alpha: 0.16)
              : scheme.primary.withValues(alpha: 0.10));
    final fg = scheme.primary;
    final border = Border.all(
      color: scheme.primary.withValues(
        alpha: prominent ? (isDark ? 0.55 : 0.45) : (isDark ? 0.25 : 0.20),
      ),
      width: 0.5,
    );

    final borderRadius = BorderRadius.circular(AppRadii.pill);

    return Semantics(
      button: true,
      enabled: isInteractive,
      child: Container(
        constraints: BoxConstraints(minWidth: 48, minHeight: dense ? 36 : 48),
        decoration: BoxDecoration(
          color: isInteractive ? bg : bg.withValues(alpha: 0.38),
          borderRadius: borderRadius,
          border: border,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: borderRadius,
            onTap: isInteractive ? onPressed : null,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal:
                    compact || MediaQuery.textScalerOf(context).scale(14) > 20
                    ? AppSpacing.sm
                    : AppSpacing.lg,
                vertical: dense ? 4 : (compact ? 6 : 10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(
                      icon,
                      size: compact ? 15 : 18,
                      color: isInteractive ? fg : fg.withValues(alpha: 0.38),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (compact
                                  ? Theme.of(context).textTheme.labelMedium
                                  : Theme.of(context).textTheme.labelLarge)
                              ?.copyWith(
                                color: isInteractive
                                    ? fg
                                    : fg.withValues(alpha: 0.38),
                                fontWeight: FontWeight.w700,
                              ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    required this.title,
    required this.child,
    super.key,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.compact = false,
    this.glass = true,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;
  final Widget child;

  /// Uses the package's refractive glass surface when true. Set false when
  /// this section is already placed on another glass surface.
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasAction = actionLabel != null && onAction != null;
    // At large text a trailing action would squeeze the title into mid-word
    // breaks, so it moves beneath the heading instead.
    final stackAction =
        hasAction && MediaQuery.textScalerOf(context).scale(14) > 20;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w900),
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xxxs),
            child: Text(
              subtitle!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
      ],
    );
    final action = hasAction
        ? AppActionButton(
            label: actionLabel!,
            onPressed: onAction,
            compact: true,
          )
        : null;

    final content = Material(
      color: Colors.transparent,
      child: Padding(
        padding: EdgeInsets.all(compact ? AppSpacing.sm : AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (stackAction) ...[
              heading,
              const SizedBox(height: AppSpacing.xs),
              action!,
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: heading),
                  ?action,
                ],
              ),
            if (child is! SizedBox ||
                ((child as SizedBox).height != null &&
                    (child as SizedBox).height! > 0) ||
                ((child as SizedBox).width != null &&
                    (child as SizedBox).width! > 0)) ...[
              SizedBox(height: compact ? AppSpacing.sm : AppSpacing.md),
              child,
            ],
          ],
        ),
      ),
    );

    final isAmoled = AppSurfaces.isAmoled(context);
    if (glass && !isAmoled) {
      return GlassContainer.card(
        margin: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        shape: const LiquidRoundedSuperellipse(borderRadius: AppRadii.md),
        quality: GlassQuality.standard,
        child: content,
      );
    }

    return DecoratedBox(decoration: AppSurfaces.panel(context), child: content);
  }
}

class MetricTile extends StatelessWidget {
  const MetricTile({
    required this.label,
    required this.value,
    required this.icon,
    super.key,
    this.tone = MetricTone.standard,
    this.compact = false,
    this.onTap,
    this.glass = false,
    this.valueMaxLines = 1,
  });

  final String label;
  final String value;
  final IconData icon;
  final MetricTone tone;
  final bool compact;
  final VoidCallback? onTap;
  final int? valueMaxLines;

  /// Opts this tile into a refractive `GlassCard` surface instead of the
  /// default opaque background.
  ///
  /// `MetricTile` is almost always used two-to-four at a time inside a
  /// `SectionCard`'s summary row — defaulting to glass here meant nesting
  /// one refractive `GlassCard` inside another, which the package
  /// explicitly calls an anti-pattern (double-refraction, wasted fill-rate).
  /// Defaults to `false`; only flip it on for a standalone tile that isn't
  /// nested in another glass surface.
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = tone.resolve(scheme);

    final content = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.md),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? AppSpacing.sm : AppSpacing.md,
            vertical: compact ? AppSpacing.xs : AppSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (compact)
                Row(
                  children: [
                    Icon(icon, size: 16, color: color),
                    const SizedBox(width: AppSpacing.xxs),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                )
              else ...[
                IconBubble(icon: icon, color: color, compact: true),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: AppSpacing.xxxs),
              if (valueMaxLines == 1)
                // Single-line values (amounts, counts) shrink to fit rather
                // than hiding digits behind an ellipsis.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    value,
                    semanticsLabel: maskedAmountSemanticsLabel(value),
                    maxLines: 1,
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w900),
                  ),
                )
              else
                Text(
                  value,
                  semanticsLabel: maskedAmountSemanticsLabel(value),
                  maxLines: valueMaxLines,
                  overflow: valueMaxLines == null
                      ? null
                      : TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w900),
                ),
            ],
          ),
        ),
      ),
    );

    final isAmoled = AppSurfaces.isAmoled(context);
    if (glass && !isAmoled) {
      return GlassContainer.card(
        margin: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        shape: const LiquidRoundedSuperellipse(borderRadius: AppRadii.md),
        quality: GlassQuality.standard,
        clipBehavior: Clip.antiAlias,
        child: content,
      );
    }

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: AppSurfaces.panel(context),

      child: content,
    );
  }
}

enum MetricTone { standard, positive, danger, warning }

/// Lays out summary [MetricTile]s side by side with equal heights, and stacks
/// them full-width at large text sizes so labels and amounts stay readable.
class AppMetricRow extends StatelessWidget {
  const AppMetricRow({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(14) > 20) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.sm),
            children[i],
          ],
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(width: AppSpacing.sm),
            Expanded(child: children[i]),
          ],
        ],
      ),
    );
  }
}

/// The single tone -> colour mapping used by every status surface.
extension MetricToneColors on MetricTone {
  /// [standard] is what the neutral tone resolves to (primary by default;
  /// pass `scheme.onSurface` for plain text values).
  Color resolve(ColorScheme scheme, {Color? standard}) => switch (this) {
    MetricTone.positive => scheme.positive,
    MetricTone.danger => scheme.error,
    MetricTone.warning => scheme.warning,
    MetricTone.standard => standard ?? scheme.primary,
  };
}

class IconBubble extends StatelessWidget {
  const IconBubble({
    required this.icon,
    super.key,
    this.color,
    this.compact = false,
  });

  final IconData icon;
  final Color? color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final iconColor = color ?? scheme.primary;
    final size = compact ? 26.0 : 34.0;
    final tintAlpha = Theme.of(context).brightness == Brightness.dark
        ? 0.22
        : 0.12;
    final background = AppContrast.tint(iconColor, scheme.surface, tintAlpha);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: iconColor.withAlphaFactor(tintAlpha),
        borderRadius: BorderRadius.circular(
          compact ? AppRadii.sm : AppRadii.md,
        ),
      ),
      child: Icon(
        icon,
        color: AppContrast.glyphOn(iconColor, background),
        size: compact ? 16 : 20,
      ),
    );
  }
}

class PremiumSearchInput extends StatefulWidget {
  const PremiumSearchInput({
    required this.hintText,
    required this.onChanged,
    super.key,
    this.value = '',
    this.height = 48,
  });

  final String hintText;
  final String value;
  final ValueChanged<String> onChanged;
  final double height;

  @override
  State<PremiumSearchInput> createState() => _PremiumSearchInputState();
}

class _PremiumSearchInputState extends State<PremiumSearchInput> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
  }

  @override
  void didUpdateWidget(PremiumSearchInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value && _controller.text != widget.value) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final iconColor = isDark
        ? Colors.white.withValues(alpha: 0.90)
        : scheme.primary;
    final searchBar = GlassSearchBar(
      controller: _controller,
      focusNode: _focusNode,
      placeholder: widget.hintText,
      onChanged: widget.onChanged,
      height: widget.height,
      placeholderStyle: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontFamily: theme.textTheme.bodyLarge?.fontFamily,
        fontSize: theme.textTheme.bodyMedium?.fontSize,
      ),
      textStyle: TextStyle(
        color: scheme.onSurface,
        fontFamily: theme.textTheme.bodyLarge?.fontFamily,
        fontSize: theme.textTheme.bodyMedium?.fontSize,
        fontWeight: FontWeight.w500,
      ),
      searchIconColor: iconColor,
      clearIconColor: scheme.onSurfaceVariant.withValues(alpha: 0.85),
      quality: GlassQuality.standard,
      useOwnLayer: true,
    );
    // The package only hit-tests the text line; let the whole field focus it.
    return TextFieldTapRegion(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onTap: _focusNode.requestFocus,
        child: searchBar,
      ),
    );
  }
}

/// Material-compatible input API backed by the package's glass text field.
/// This lets existing form flows migrate without changing validation or
/// controllers while keeping input surfaces consistent across routes.
class AppGlassTextField extends StatefulWidget {
  const AppGlassTextField({
    super.key,
    this.controller,
    this.initialValue,
    this.focusNode,
    this.decoration = const InputDecoration(),
    this.keyboardType,
    this.textInputAction,
    this.inputFormatters,
    this.minLines,
    this.maxLines = 1,
    this.maxLength,
    this.obscureText = false,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.textAlign = TextAlign.start,
    this.style,
  });

  final TextEditingController? controller;
  final String? initialValue;
  final FocusNode? focusNode;
  final InputDecoration decoration;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final List<TextInputFormatter>? inputFormatters;
  final int? minLines;
  final int maxLines;
  final int? maxLength;
  final bool obscureText;
  final bool enabled;
  final bool readOnly;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextAlign textAlign;
  final TextStyle? style;

  @override
  State<AppGlassTextField> createState() => _AppGlassTextFieldState();
}

class _AppGlassTextFieldState extends State<AppGlassTextField> {
  TextEditingController? _internalController;
  TextEditingController get _effectiveController =>
      widget.controller ??
      (_internalController ??= TextEditingController(
        text: widget.initialValue,
      ));

  @override
  void didUpdateWidget(AppGlassTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == null && oldWidget.controller != null) {
      _internalController = TextEditingController.fromValue(
        oldWidget.controller!.value,
      );
    } else if (widget.controller != null && oldWidget.controller == null) {
      _internalController?.dispose();
      _internalController = null;
    }
  }

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final decorationEnabled = widget.decoration.enabled;
    final effectiveEnabled = widget.enabled && decorationEnabled;
    Widget? suffix = widget.decoration.suffixIcon;
    if (suffix == null && widget.decoration.suffixText != null) {
      suffix = Padding(
        padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
        child: Center(
          widthFactor: 1,
          child: Text(widget.decoration.suffixText!),
        ),
      );
    }

    final isMultiline = (widget.maxLines > 1);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final field = GlassTextField(
      controller: _effectiveController,
      focusNode: widget.focusNode,
      placeholder: widget.decoration.hintText ?? widget.decoration.labelText,
      prefixIcon: widget.decoration.prefixIcon,
      suffixIcon: suffix,
      keyboardType:
          widget.keyboardType ?? (isMultiline ? TextInputType.multiline : null),
      textInputAction:
          widget.textInputAction ??
          (isMultiline ? TextInputAction.newline : null),
      inputFormatters: widget.inputFormatters,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      maxLength: widget.maxLength,
      obscureText: widget.obscureText,
      enabled: effectiveEnabled,
      readOnly: widget.readOnly,
      autofocus: widget.autofocus,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      shape: const LiquidRoundedRectangle(borderRadius: AppRadii.md),
      padding: isMultiline
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
          : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      iconAlignment: isMultiline
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      placeholderStyle: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontFamily: theme.textTheme.bodyLarge?.fontFamily,
        fontSize: theme.textTheme.bodyMedium?.fontSize,
      ),
      textStyle: TextStyle(
        color: scheme.onSurface,
        fontFamily: theme.textTheme.bodyLarge?.fontFamily,
        fontSize: theme.textTheme.bodyMedium?.fontSize,
      ).merge(widget.style),
      quality: GlassQuality.standard,
      useOwnLayer: true,
    );

    if (widget.decoration.errorText != null ||
        widget.decoration.helperText != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          field,
          if (widget.decoration.errorText != null) ...[
            const SizedBox(height: AppSpacing.xxs),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                widget.decoration.errorText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ] else if (widget.decoration.helperText != null) ...[
            const SizedBox(height: AppSpacing.xxs),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                widget.decoration.helperText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.70),
                ),
              ),
            ),
          ],
        ],
      );
    }

    return field;
  }
}

/// Dedicated multi-line liquid glass text area for notes, remarks, descriptions, and capture payloads.
class AppGlassTextArea extends StatelessWidget {
  const AppGlassTextArea({
    super.key,
    this.controller,
    this.focusNode,
    this.placeholder,
    this.labelText,
    this.prefixIcon,
    this.minLines = 3,
    this.maxLines = 6,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.style,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? placeholder;
  final String? labelText;
  final Widget? prefixIcon;
  final int minLines;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;
  final bool readOnly;
  final bool autofocus;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return AppGlassTextField(
      controller: controller,
      focusNode: focusNode,
      decoration: InputDecoration(
        hintText: placeholder,
        labelText: labelText,
        prefixIcon: prefixIcon,
      ),
      minLines: minLines,
      maxLines: maxLines,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      enabled: enabled,
      readOnly: readOnly,
      autofocus: autofocus,
      style: style,
    );
  }
}

/// Liquid glass segmented control that seamlessly synchronizes with a [TabController]
/// during real-time page swipe gestures, moving the liquid glass indicator in continuous
/// frame-by-frame alignment with the finger.
class GlassTabSegmentedControl extends StatelessWidget {
  const GlassTabSegmentedControl({
    super.key,
    required this.segments,
    this.controller,
    this.height = 40,
    this.useOwnLayer = true,
  });

  final List<GlassSegment> segments;
  final TabController? controller;
  final double height;
  final bool useOwnLayer;

  @override
  Widget build(BuildContext context) {
    final tabController = controller ?? DefaultTabController.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final backgroundColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);
    final indicatorColor = isDark
        ? Colors.white.withValues(alpha: 0.20)
        : Colors.white.withValues(alpha: 0.95);

    final animation =
        tabController.animation ??
        AlwaysStoppedAnimation<double>(tabController.index.toDouble());

    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final total = segments.length;
        final animValue = animation.value.clamp(0.0, (total - 1).toDouble());
        final alignmentX = total > 1
            ? -1.0 + (animValue / (total - 1)) * 2.0
            : 0.0;
        final isMoving = (animValue - animValue.round()).abs() > 0.01;
        final thickness = isMoving ? 1.0 : 0.0;

        Widget control = SizedBox(
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: GlassDefaults.safeBorderRadius(
                GlassDefaults.capsuleRadius,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedGlassIndicator(
                    velocity: 0,
                    itemCount: total,
                    alignment: AlignmentDirectional(alignmentX, 0),
                    thickness: thickness,
                    quality: GlassQuality.standard,
                    indicatorColor: indicatorColor,
                    isBackgroundIndicator: false,
                    borderRadius: GlassDefaults.capsuleRadius,
                    paintBackground: true,
                    paintGlass: true,
                    pinchStrength: 0.4,
                    expansion: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  Row(
                    children: [
                      for (int i = 0; i < total; i++)
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: (animValue - i).abs() < 0.5,
                            enabled: segments[i].enabled,
                            label: segments[i].label,
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: GlassDefaults.safeBorderRadius(
                                  GlassDefaults.capsuleRadius,
                                ),
                                onTap: segments[i].enabled
                                    ? () => tabController.animateTo(i)
                                    : null,
                                child: Center(
                                  child: _buildSegmentItem(
                                    context,
                                    segments[i],
                                    i,
                                    animValue,
                                    scheme,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );

        if (useOwnLayer) {
          control = AdaptiveLiquidGlassLayer(
            settings: const LiquidGlassSettings(
              thickness: GlassDefaults.thickness,
              blur: GlassDefaults.blur,
              chromaticAberration: GlassDefaults.chromaticAberration,
              lightIntensity: GlassDefaults.lightIntensity,
              refractiveIndex: GlassDefaults.refractiveIndex,
              lightAngle: GlassDefaults.lightAngle,
            ),
            quality: GlassQuality.standard,
            child: control,
          );
        }

        return control;
      },
    );
  }

  Widget _buildSegmentItem(
    BuildContext context,
    GlassSegment segment,
    int index,
    double animValue,
    ColorScheme scheme,
  ) {
    final distance = (animValue - index).abs().clamp(0.0, 1.0);
    final activeFactor = 1.0 - distance;
    final activeColor = scheme.onSurface;
    final inactiveColor = scheme.onSurfaceVariant;
    final currentColor = Color.lerp(inactiveColor, activeColor, activeFactor)!;
    final isSelected = activeFactor > 0.5;

    if (segment.icon != null && segment.label != null) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          IconTheme(
            data: IconThemeData(color: currentColor, size: 16),
            child: segment.icon!,
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            segment.label!,
            style: TextStyle(
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              fontSize: 13,
              color: currentColor,
            ),
          ),
        ],
      );
    } else if (segment.icon != null) {
      return IconTheme(
        data: IconThemeData(color: currentColor, size: 18),
        child: segment.icon!,
      );
    } else {
      return Text(
        segment.label ?? '',
        style: TextStyle(
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          fontSize: 13,
          color: currentColor,
        ),
      );
    }
  }
}

class PremiumRow extends StatelessWidget {
  const PremiumRow({
    required this.icon,
    required this.title,
    required this.onTap,
    super.key,
    this.iconWidget,
    this.subtitle,
    this.meta,
    this.metaSubtitle,
    this.iconColor,
    this.selected = false,
    this.trailing,
    this.endTrailing,
    this.showDisclosure = true,
    this.compact = false,
    this.onLongPress,
    this.glass = false,
  });

  final IconData icon;
  final Widget? iconWidget;
  final String title;
  final String? subtitle;
  final String? meta;
  final String? metaSubtitle;
  final Color? iconColor;
  final bool selected;
  final Widget? trailing;

  /// Optional widget rendered inline on the trailing (right) edge next to the
  /// disclosure icon, instead of stacked beneath the subtitle.
  final Widget? endTrailing;

  /// Whether to render the default chevron/check disclosure icon on the right.
  final bool showDisclosure;

  /// Uses tighter vertical padding and smaller leading badge for dense lists.
  final bool compact;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Opts this row into a refractive `GlassCard` surface instead of the
  /// default opaque background.
  ///
  /// `PremiumRow` is the app's general-purpose row for scrolling
  /// lists/pickers (accounts, categories, currencies, transactions, ...),
  /// often rendering dozens of instances at once. Per the
  /// `liquid_glass_widgets` package guidance, liquid glass is reserved for
  /// navigation/control chrome — dense list rows and scrolling content
  /// should stay opaque, so this defaults to `false`. Only flip it on for a
  /// genuinely standalone/highlighted row rendered a handful of times, not
  /// for list items rendered in bulk.
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final badgeSize = compact ? 36.0 : 40.0;
    final leading = Container(
      width: badgeSize,
      height: badgeSize,
      decoration: BoxDecoration(
        color: iconColor ?? scheme.surfaceContainerHighest,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child:
          iconWidget ??
          Icon(
            icon,
            color: iconColor == null
                ? scheme.onSurface
                : AppContrast.onSolid(iconColor!),
            size: compact ? 18 : 20,
          ),
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style:
              (compact
                      ? Theme.of(context).textTheme.titleSmall
                      : Theme.of(context).textTheme.titleMedium)
                  ?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                    height: compact ? 1.15 : null,
                  ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: AppSpacing.xxxs),
          Text(
            subtitle!,
            semanticsLabel: maskedAmountSemanticsLabel(subtitle),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: compact ? 1.25 : null,
            ),
          ),
        ],
        if (meta != null || metaSubtitle != null) ...[
          SizedBox(height: compact ? AppSpacing.xxs : AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxxs,
            children: [
              if (meta != null)
                Text(
                  meta!,
                  semanticsLabel: maskedAmountSemanticsLabel(meta),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: selected ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                    height: compact ? 1.15 : null,
                  ),
                ),
              if (metaSubtitle != null)
                Text(
                  metaSubtitle!,
                  semanticsLabel: maskedAmountSemanticsLabel(metaSubtitle),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant.withAlphaFactor(0.8),
                    height: compact ? 1.15 : null,
                  ),
                ),
            ],
          ),
        ],
        if (trailing != null) ...[
          const SizedBox(height: AppSpacing.xs),
          trailing!,
        ],
      ],
    );
    final disclosureIcon = selected
        ? Icon(Icons.check_circle_rounded, color: scheme.primary)
        : Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant);
    final Widget? disclosure = switch ((endTrailing, showDisclosure)) {
      (final Widget end, true) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          end,
          const SizedBox(width: AppSpacing.xxs),
          disclosureIcon,
        ],
      ),
      (final Widget end, false) => end,
      (null, true) => disclosureIcon,
      (null, false) => null,
    };
    final stack = MediaQuery.textScalerOf(context).scale(14) > 20;

    final content = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.md),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? AppSpacing.sm + 2 : AppSpacing.md,
            vertical: compact ? AppSpacing.xs + 2 : AppSpacing.md,
          ),
          child: stack
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        leading,
                        if (disclosure != null) ...[const Spacer(), disclosure],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    details,
                  ],
                )
              : Row(
                  children: [
                    leading,
                    SizedBox(width: compact ? AppSpacing.sm : AppSpacing.md),
                    Expanded(child: details),
                    if (disclosure != null) ...[
                      SizedBox(width: compact ? AppSpacing.xxs : AppSpacing.xs),
                      disclosure,
                    ],
                  ],
                ),
        ),
      ),
    );

    final row = Semantics(
      container: true,
      button: onTap != null,
      enabled: onTap != null,
      selected: selected,
      child: content,
    );

    final isAmoled = AppSurfaces.isAmoled(context);
    if (glass && !isAmoled) {
      return GlassContainer.card(
        margin: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        shape: const LiquidRoundedSuperellipse(borderRadius: AppRadii.md),
        // GlassQuality.standard is the package's own recommended tier for
        // scrollable list rows (lightweight shader, 5-10x faster than
        // BackdropFilter, "works correctly during scrolling"). Reserve
        // `premium` for static, non-scrolling hero surfaces instead.
        quality: GlassQuality.standard,
        clipBehavior: Clip.antiAlias,
        child: row,
      );
    }

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: AppSurfaces.panel(context),
      child: row,
    );
  }
}

class InfoRow extends StatelessWidget {
  const InfoRow({
    required this.label,
    required this.value,
    super.key,
    this.icon,
    this.tone = MetricTone.standard,
  });

  final String label;
  final String value;
  final IconData? icon;
  final MetricTone tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = tone.resolve(scheme, standard: scheme.onSurface);
    final labelText = Text(
      label,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: scheme.onSurfaceVariant),
    );
    final valueStyle = Theme.of(context).textTheme.titleSmall
        ?.copyWith(fontWeight: FontWeight.w800, color: color);
    final stack = MediaQuery.textScalerOf(context).scale(14) > 20;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: AppSpacing.xs),
          ],
          if (stack)
            // Large text: value drops beneath its label instead of forcing
            // both into narrow columns that break words mid-way.
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  labelText,
                  Text(
                    value,
                    semanticsLabel: maskedAmountSemanticsLabel(value),
                    style: valueStyle,
                  ),
                ],
              ),
            )
          else
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: labelText),
                    const SizedBox(width: AppSpacing.sm),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * 0.6,
                      ),
                      child: Text(
                        value,
                        semanticsLabel: maskedAmountSemanticsLabel(value),
                        textAlign: TextAlign.end,
                        style: valueStyle,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class AppCheckboxListTile extends StatelessWidget {
  const AppCheckboxListTile({
    required this.title,
    required this.value,
    required this.onChanged,
    super.key,
    this.subtitle,
    this.contentPadding,
  });

  final Widget title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return MergeSemantics(
      child: InkWell(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Padding(
          padding:
              contentPadding ??
              const EdgeInsets.symmetric(
                vertical: AppSpacing.xs,
                horizontal: AppSpacing.xs,
              ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DefaultTextStyle(
                      style: theme.textTheme.titleMedium!.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                      child: title,
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: AppSpacing.xxxs),
                      DefaultTextStyle(
                        style: theme.textTheme.bodySmall!.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                        child: subtitle!,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              ExcludeFocus(
                child: Checkbox(
                  value: value,
                  onChanged: onChanged == null
                      ? null
                      : (checked) => onChanged!(checked ?? false),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AppSwitchListTile extends StatelessWidget {
  const AppSwitchListTile({
    required this.title,
    required this.value,
    required this.onChanged,
    super.key,
    this.subtitle,
    this.icon,
    this.secondary,
    this.contentPadding,
  });

  final Widget title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final IconData? icon;
  final Widget? secondary;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    // MergeSemantics combines the title/subtitle text and the Switch's
    // "toggled" state into a single semantics node, matching the platform's
    // own SwitchListTile behavior. Without it, screen readers (TalkBack /
    // VoiceOver) expose the title, subtitle, and switch as separate,
    // disconnected stops instead of one coherent on/off control.
    return MergeSemantics(
      child: InkWell(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Padding(
          padding:
              contentPadding ??
              const EdgeInsets.symmetric(
                vertical: AppSpacing.sm,
                horizontal: AppSpacing.xs,
              ),
          child: Row(
            children: [
              if (secondary != null) ...[
                secondary!,
                const SizedBox(width: AppSpacing.sm),
              ],
              if (icon != null) ...[
                IconBubble(icon: icon!, compact: true),
                const SizedBox(width: AppSpacing.md),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DefaultTextStyle(
                      style: Theme.of(context).textTheme.titleMedium!.copyWith(
                        fontWeight: FontWeight.w700,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      child: title,
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: AppSpacing.xxxs),
                      DefaultTextStyle(
                        style: Theme.of(context).textTheme.bodySmall!.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        child: subtitle!,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              // ExcludeFocus keeps the switch from claiming its own
              // independent keyboard-focus stop. Without it, the switch's
              // own focusability blocks MergeSemantics from absorbing its
              // toggled/enabled flags into the single merged node below,
              // leaving screen readers without the on/off state — matching
              // the workaround Flutter's own SwitchListTile applies.
              //
              // Use the shared Liquid Glass switch on every platform.
              ExcludeFocus(
                child: IgnorePointer(
                  ignoring: !enabled,
                  child: Opacity(
                    opacity: enabled ? 1 : 0.38,
                    child: GlassSwitch(
                      value: value,
                      onChanged: onChanged ?? (_) {},
                      activeColor: Theme.of(context).colorScheme.primary,
                      useOwnLayer: true,
                      quality: GlassQuality.standard,
                      semanticLabel: '',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.icon,
    required this.title,
    required this.body,
    super.key,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.tone = MetricTone.standard,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? actionIcon;

  /// [MetricTone.danger] renders the canonical error state (error-tinted
  /// icon bubble). Every other tone keeps the primary-tinted empty state.
  final MetricTone tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final iconColor = tone == MetricTone.danger ? scheme.error : scheme.primary;
    final lowerAction = actionLabel?.toLowerCase() ?? '';
    final defaultActionIcon =
        lowerAction.contains('clear') || lowerAction.contains('reset')
        ? Icons.filter_alt_off_rounded
        : (lowerAction.contains('back') || lowerAction.contains('home')
              ? Icons.arrow_back_rounded
              : Icons.add_rounded);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: MediaQuery.textScalerOf(context).scale(14) > 20
                ? AppSpacing.xs
                : AppSpacing.xl,
            vertical: AppSpacing.xl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              IconBubble(icon: icon, color: iconColor),
              const SizedBox(height: AppSpacing.md),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                body,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: AppSpacing.md),
                AppActionButton(
                  label: actionLabel!,
                  onPressed: onAction,
                  icon: actionIcon ?? defaultActionIcon,
                  prominent: true,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class Gap extends StatelessWidget {
  const Gap(this.size, {super.key});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(height: size, width: size);
}

class AppBackAction extends StatelessWidget {
  const AppBackAction({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return GlassHeaderButton(
      icon: Icons.arrow_back_rounded,
      onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
      semanticLabel: 'Back',
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
// Canonical helpers. Feature screens use these instead of building their own
// confirmation dialogs, sheets, loading states, destructive button styles and
// grouped settings rows. See lib/src/widgets/AGENTS.md.
// ─────────────────────────────────────────────────────────────────────────

/// Canonical button styles for destructive actions at each button level.
/// Use with the Material button that matches the action's hierarchy:
/// `FilledButton` (primary), `OutlinedButton` (secondary), `TextButton`
/// (tertiary).
/// Canonical opaque surface: the surface of `SectionCard(glass: false)`, the
/// opaque `PremiumRow`/`MetricTile` and every untitled panel. Use it instead
/// of re-stating colour/radius/border values.
abstract final class AppSurfaces {
  static AppThemeCustomization _customization(BuildContext context) =>
      Theme.of(context).extension<AppThemeCustomization>() ??
      const AppThemeCustomization();

  static Color panelBorderColor(BuildContext context) {
    final custom = _customization(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final alpha = custom.outlineOpacity.clamp(0.0, 1.0);
    // Light mode uses alpha-scaled black ink so default outlines remain subtly
    // visible (instead of #E2E8F0 @ 15% over #FFFFFF ≈ 1.03:1).
    return isDark
        ? Colors.white.withValues(alpha: alpha)
        : Colors.black.withValues(alpha: (alpha * 0.45).clamp(0.0, 1.0));
  }

  static double panelBorderWidth(BuildContext context) =>
      _customization(context).outlineThickness;

  static BoxDecoration panel(
    BuildContext context, {
    double radius = AppRadii.md,
    Color? color,
  }) {
    final width = panelBorderWidth(context);
    final effectiveColor =
        color ?? Theme.of(context).colorScheme.surfaceContainerLow;
    return BoxDecoration(
      color: effectiveColor,
      borderRadius: BorderRadius.circular(radius),
      border: width > 0
          ? Border.all(color: panelBorderColor(context), width: width)
          : null,
    );
  }

  static ShapeBorder panelShape(
    BuildContext context, {
    double radius = AppRadii.md,
  }) {
    final width = panelBorderWidth(context);
    return RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: width > 0
          ? BorderSide(color: panelBorderColor(context), width: width)
          : BorderSide.none,
    );
  }

  /// True on the pure-black AMOLED theme, where refractive glass has nothing
  /// to refract and panels fall back to the opaque surface.
  static bool isAmoled(BuildContext context) =>
      Theme.of(context).scaffoldBackgroundColor == AppColors.amoledBackground;
}

/// Canonical untitled panel. Opaque by default (dense/scrolling content and
/// anything placed on another glass surface). With [glass] it renders the
/// canonical `GlassCard` instead — except on AMOLED, where it stays opaque.
/// When [onTap]/[onLongPress] are set the ink ripple is clipped to the shape.
class AppPanel extends StatelessWidget {
  const AppPanel({
    required this.child,
    super.key,
    this.padding = const EdgeInsets.all(AppSpacing.md),
    this.onTap,
    this.onLongPress,
    this.color,
    this.radius = AppRadii.md,
    this.glass = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Overrides the opaque fill (e.g. a status tint). Ignored for glass.
  final Color? color;
  final double radius;
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final interactive = onTap != null || onLongPress != null;
    Widget content = Padding(padding: padding, child: child);
    final isAmoled = AppSurfaces.isAmoled(context);
    if (glass && !isAmoled) {
      if (interactive) {
        content = Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(radius),
            child: content,
          ),
        );
      }
      return GlassContainer.card(
        margin: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        shape: LiquidRoundedSuperellipse(borderRadius: radius),
        quality: GlassQuality.standard,
        clipBehavior: Clip.antiAlias,
        child: content,
      );
    }
    return Material(
      color:
          color ??
          (isDark
              ? Theme.of(context).colorScheme.surfaceContainerLow
              : Colors.white),
      shape: AppSurfaces.panelShape(context, radius: radius),
      elevation: isDark ? 0 : 0.5,
      shadowColor: Colors.black.withValues(alpha: 0.04),
      clipBehavior: Clip.antiAlias,
      child: interactive
          ? InkWell(onTap: onTap, onLongPress: onLongPress, child: content)
          : content,
    );
  }
}

/// Compact detail-card header (planned payments, loans):
/// line 1 the [title]; line 2 the [subtitle] with the [amount] on its right;
/// line 3 the uppercase [meta] status. The amount only scales down (never
/// truncates); at large text it moves below the subtitle.
class AppDetailHeader extends StatelessWidget {
  const AppDetailHeader({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.amount,
    super.key,
    this.meta,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final Widget amount;
  final String? meta;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final stack = MediaQuery.textScalerOf(context).scale(14) > 20;
    final fittedAmount = FittedBox(
      key: const ValueKey('detail-header-amount'),
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: amount,
    );
    final subtitleText = Text(
      subtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: textTheme.bodyMedium?.copyWith(
        color: muted,
        fontWeight: FontWeight.w600,
      ),
    );
    return Row(
      children: [
        leading,
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (stack) ...[
                  subtitleText,
                  fittedAmount,
                ] else
                  Row(
                    children: [
                      Expanded(child: subtitleText),
                      const SizedBox(width: AppSpacing.sm),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth * 0.6,
                        ),
                        child: fittedAmount,
                      ),
                    ],
                  ),
                if (meta != null)
                  Text(
                    meta!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: muted,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Determinate progress bar whose track stays visible on light, dark and
/// glass surfaces (the glass default track is near-white, so 0% progress
/// rendered as blank space on light panels).
class AppProgressBar extends StatelessWidget {
  const AppProgressBar({required this.value, super.key, this.semanticLabel});

  final double value;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GlassProgressIndicator.linear(
      value: value.clamp(0.0, 1.0),
      color: scheme.primary,
      backgroundColor: scheme.onSurface.withValues(alpha: 0.12),
      semanticLabel: semanticLabel,
    );
  }
}

abstract final class AppButtonStyles {
  /// Full-width primary call to action (onboarding, setup, form submit).
  /// Works with any Material button; keeps the theme's stadium shape.
  static const ButtonStyle cta = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size.fromHeight(AppSizes.ctaHeight)),
  );

  /// Dense inline action, e.g. inside a profile card or a list row.
  ///
  /// Looks like [VisualDensity.compact] (M3 buttons default to 64x40, so
  /// 56x32) but keeps standard density, because compact density also shrinks
  /// the padded tap target to 40dp. The hit area stays 48dp.
  static ButtonStyle compact(BuildContext context) => ButtonStyle(
    visualDensity: VisualDensity.standard,
    minimumSize: const WidgetStatePropertyAll(Size(56, 32)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: AppSpacing.sm),
    ),
    textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.labelMedium),
  );

  /// Dense icon button that looks like [VisualDensity.compact] (32dp minimum,
  /// no vertical padding) but keeps the standard 48dp tap target.
  static const ButtonStyle compactIcon = ButtonStyle(
    visualDensity: VisualDensity.standard,
    minimumSize: WidgetStatePropertyAll(Size.square(32)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: AppSpacing.xs),
    ),
  );

  static ButtonStyle destructiveFilled(BuildContext context) =>
      _destructiveGlass(context, prominent: true);

  static ButtonStyle destructiveOutlined(BuildContext context) =>
      _destructiveGlass(context);

  static ButtonStyle destructiveText(BuildContext context) =>
      _destructiveGlass(context);

  static ButtonStyle _destructiveGlass(
    BuildContext context, {
    bool prominent = false,
  }) => accentGlass(
    context,
    Theme.of(context).colorScheme.error,
    prominent: prominent,
  );

  /// Glass pill tinted with [accent], for actions that carry their own colour.
  static ButtonStyle accentGlass(
    BuildContext context,
    Color accent, {
    bool prominent = false,
  }) {
    final theme = Theme.of(context);
    return AppTheme.accentGlassButtonStyle(
      accent: accent,
      brightness: theme.brightness,
      disabledColor: theme.colorScheme.onSurface.withValues(alpha: 0.38),
      prominent: prominent,
    );
  }
}

/// Arranges related actions in equal columns, stacking them when text is large.
class AppActionGroup extends StatelessWidget {
  const AppActionGroup({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    // Labels may shrink slightly to keep pairs side by side, but not when the
    // user has asked for large text.
    final allowShrink = MediaQuery.textScalerOf(context).scale(14) <= 18;
    return _ActionGrid(
      gap: AppSpacing.sm,
      maxShrink: allowShrink ? 0.2 : 0,
      children: [for (final child in children) _ScaleDownToFit(child: child)],
    );
  }
}

/// Lays [child] out normally when it fits; otherwise lays it out at its natural
/// one-line width and paints it uniformly scaled down to the available width.
class _ScaleDownToFit extends SingleChildRenderObjectWidget {
  const _ScaleDownToFit({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderScaleDownToFit();
}

class _RenderScaleDownToFit extends RenderProxyBox {
  double _scale = 1;

  double _scaleFor(BoxConstraints constraints) {
    final child = this.child;
    if (child == null || !constraints.hasBoundedWidth) return 1;
    final natural = child.getMaxIntrinsicWidth(double.infinity);
    if (natural <= constraints.maxWidth || natural <= 0) return 1;
    return constraints.maxWidth / natural;
  }

  BoxConstraints _childConstraints(BoxConstraints constraints, double scale) {
    if (scale == 1) return constraints;
    final natural = constraints.maxWidth / scale;
    return BoxConstraints(
      minWidth: natural,
      maxWidth: natural,
      minHeight: constraints.minHeight / scale,
      maxHeight: constraints.maxHeight / scale,
    );
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    final scale = _scaleFor(constraints);
    final childSize = child.getDryLayout(_childConstraints(constraints, scale));
    return constraints.constrain(childSize * scale);
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    _scale = _scaleFor(constraints);
    child.layout(_childConstraints(constraints, _scale), parentUsesSize: true);
    size = constraints.constrain(child.size * _scale);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    if (_scale == 1) {
      super.paint(context, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      Matrix4.diagonal3Values(_scale, _scale, 1),
      super.paint,
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_scale == 1) return super.hitTestChildren(result, position: position);
    return result.addWithPaintTransform(
      transform: Matrix4.diagonal3Values(_scale, _scale, 1),
      position: position,
      hitTest: (result, transformed) =>
          super.hitTestChildren(result, position: transformed),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(Matrix4.diagonal3Values(_scale, _scale, 1));
  }
}

/// Lays actions out two per row when every action's natural (one-line) width
/// fits half the row, allowing up to [maxShrink] scale-down; otherwise each
/// action gets the full width so labels never wrap. Paired actions share the
/// row's height. With an odd count, the last action spans the full row.
class _ActionGrid extends MultiChildRenderObjectWidget {
  const _ActionGrid({
    required this.gap,
    required this.maxShrink,
    required super.children,
  });

  final double gap;
  final double maxShrink;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderActionGrid(gap, maxShrink);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderActionGrid renderObject,
  ) {
    renderObject
      ..gap = gap
      ..maxShrink = maxShrink;
  }
}

class _ActionGridParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderActionGrid extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ActionGridParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ActionGridParentData> {
  _RenderActionGrid(this._gap, this._maxShrink);

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  double _maxShrink;
  set maxShrink(double value) {
    if (value == _maxShrink) return;
    _maxShrink = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ActionGridParentData) {
      child.parentData = _ActionGridParentData();
    }
  }

  List<RenderBox> get _children {
    final result = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      result.add(child);
      child = childAfter(child);
    }
    return result;
  }

  bool _twoColumns(double width) {
    final children = _children;
    if (children.length < 2 || !width.isFinite) return false;
    final column = (width - _gap) / 2;
    final limit = column / (1 - _maxShrink);
    return children.every(
      (child) => child.getMaxIntrinsicWidth(double.infinity) <= limit,
    );
  }

  List<List<RenderBox>> _rows(bool twoColumns) {
    final children = _children;
    if (!twoColumns) {
      return [
        for (final child in children) [child],
      ];
    }
    final rows = <List<RenderBox>>[];
    for (var i = 0; i < children.length; i += 2) {
      final isLastOdd = children.length.isOdd && i == children.length - 1;
      rows.add(isLastOdd ? [children[i]] : [children[i], children[i + 1]]);
    }
    return rows;
  }

  Size _layout(BoxConstraints constraints, {required bool dry}) {
    final width = constraints.maxWidth.isFinite
        ? constraints.maxWidth
        : _children.fold<double>(
            0,
            (max, child) =>
                math.max(max, child.getMaxIntrinsicWidth(double.infinity)),
          );
    final rows = _rows(_twoColumns(width));
    final column = (width - _gap) / 2;
    var y = 0.0;
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final slot = row.length == 2 ? column : width;
      var height = 0.0;
      for (final child in row) {
        final loose = BoxConstraints.tightFor(width: slot);
        height = math.max(
          height,
          dry ? child.getDryLayout(loose).height : _measure(child, loose),
        );
      }
      if (!dry) {
        for (var c = 0; c < row.length; c++) {
          final child = row[c];
          child.layout(
            BoxConstraints.tightFor(width: slot, height: height),
            parentUsesSize: true,
          );
          (child.parentData! as _ActionGridParentData).offset = Offset(
            c * (column + _gap),
            y,
          );
        }
      }
      y += height;
      if (r < rows.length - 1) y += _gap;
    }
    return constraints.constrain(Size(width, y));
  }

  double _measure(RenderBox child, BoxConstraints constraints) {
    child.layout(constraints, parentUsesSize: true);
    return child.size.height;
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _layout(constraints, dry: true);

  @override
  void performLayout() {
    size = _layout(constraints, dry: false);
  }

  @override
  double computeMinIntrinsicWidth(double height) => _children.fold<double>(
    0,
    (max, child) => math.max(max, child.getMinIntrinsicWidth(height)),
  );

  @override
  double computeMaxIntrinsicWidth(double height) => _children.fold<double>(
    0,
    (max, child) => math.max(max, child.getMaxIntrinsicWidth(height)),
  );

  @override
  double computeMinIntrinsicHeight(double width) =>
      _layout(BoxConstraints(maxWidth: width), dry: true).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}

/// Standard button content: an optional [icon] and a [label] that always stays
/// on one line. When the button is too narrow for both, the icon is dropped
/// before the label would ever wrap.
///
/// Its minimum intrinsic width is the label's one-line width, which
/// [AppButtonRow] uses to decide how many buttons fit per row.
class AppButtonLabel extends MultiChildRenderObjectWidget {
  AppButtonLabel({
    required String label,
    IconData? icon,
    String? semanticsLabel,
    double iconSize = 18,
    super.key,
  }) : super(
         children: [
           Text(
             label,
             maxLines: 1,
             softWrap: false,
             overflow: TextOverflow.ellipsis,
             textAlign: TextAlign.center,
             semanticsLabel: semanticsLabel,
           ),
           if (icon != null)
             ExcludeSemantics(child: Icon(icon, size: iconSize)),
         ],
       );

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderButtonLabel();
}

class _ButtonLabelParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderButtonLabel extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ButtonLabelParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ButtonLabelParentData> {
  static const double _gap = AppSpacing.xxs;
  bool _showIcon = true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ButtonLabelParentData) {
      child.parentData = _ButtonLabelParentData();
    }
  }

  RenderBox get _label => firstChild!;
  RenderBox? get _icon => childAfter(firstChild!);

  double _labelWidth() => _label.getMaxIntrinsicWidth(double.infinity);
  double _fullWidth() {
    final icon = _icon;
    if (icon == null) return _labelWidth();
    return icon.getMaxIntrinsicWidth(double.infinity) + _gap + _labelWidth();
  }

  @override
  double computeMinIntrinsicWidth(double height) => _labelWidth();

  @override
  double computeMaxIntrinsicWidth(double height) => _fullWidth();

  @override
  double computeMinIntrinsicHeight(double width) => math.max(
    _label.getMinIntrinsicHeight(double.infinity),
    _icon?.getMinIntrinsicHeight(double.infinity) ?? 0,
  );

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  Size _layout(BoxConstraints constraints, {required bool dry}) {
    final icon = _icon;
    final showIcon = icon != null && _fullWidth() <= constraints.maxWidth;
    final iconSize = showIcon
        ? (dry
              ? icon.getDryLayout(const BoxConstraints())
              : (icon..layout(const BoxConstraints(), parentUsesSize: true))
                    .size)
        : Size.zero;
    final labelMax = math.max(
      0.0,
      constraints.maxWidth - (showIcon ? iconSize.width + _gap : 0),
    );
    final labelConstraints = BoxConstraints(maxWidth: labelMax);
    final labelSize = dry
        ? _label.getDryLayout(labelConstraints)
        : (_label..layout(labelConstraints, parentUsesSize: true)).size;
    final height = math.max(labelSize.height, iconSize.height);
    if (!dry) {
      _showIcon = showIcon;
      if (icon != null && !showIcon) {
        icon.layout(BoxConstraints.tight(Size.zero));
      }
      var x = 0.0;
      if (showIcon) {
        (icon.parentData! as _ButtonLabelParentData).offset = Offset(
          0,
          (height - iconSize.height) / 2,
        );
        x = iconSize.width + _gap;
      }
      (_label.parentData! as _ButtonLabelParentData).offset = Offset(
        x,
        (height - labelSize.height) / 2,
      );
    }
    final width = labelSize.width + (showIcon ? iconSize.width + _gap : 0);
    return constraints.constrain(Size(width, height));
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _layout(constraints, dry: true);

  @override
  void performLayout() => size = _layout(constraints, dry: false);

  @override
  void paint(PaintingContext context, Offset offset) {
    context.paintChild(
      _label,
      (_label.parentData! as _ButtonLabelParentData).offset + offset,
    );
    final icon = _icon;
    if (icon != null && _showIcon) {
      context.paintChild(
        icon,
        (icon.parentData! as _ButtonLabelParentData).offset + offset,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// Standard row of equal-width action buttons. Every button shares one row
/// when each label fits on one line (see [AppButtonLabel]); otherwise the
/// buttons flow into balanced rows (4 -> 2 x 2 -> 1 per row). Labels are
/// never scaled down or wrapped. Buttons in a row share its height.
class AppButtonRow extends MultiChildRenderObjectWidget {
  const AppButtonRow({
    required super.children,
    this.gap = AppSpacing.xs,
    super.key,
  });

  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderButtonRow(gap);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderButtonRow).gap = gap;
  }
}

class _ButtonRowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderButtonRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ButtonRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ButtonRowParentData> {
  _RenderButtonRow(this._gap);

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ButtonRowParentData) {
      child.parentData = _ButtonRowParentData();
    }
  }

  List<RenderBox> get _children {
    final result = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      result.add(child);
      child = childAfter(child);
    }
    return result;
  }

  double _cell(double width, int perRow) =>
      (width - _gap * (perRow - 1)) / perRow;

  int _perRow(double width) {
    final children = _children;
    var perRow = children.length;
    while (perRow > 1) {
      final cell = _cell(width, perRow);
      if (children.every(
        (child) => child.getMinIntrinsicWidth(double.infinity) <= cell + 0.01,
      )) {
        return perRow;
      }
      perRow = perRow > 2 ? (perRow / 2).ceil() : perRow - 1;
    }
    return 1;
  }

  Size _layout(BoxConstraints constraints, {required bool dry}) {
    final children = _children;
    if (children.isEmpty) return constraints.smallest;
    final width = constraints.maxWidth.isFinite
        ? constraints.maxWidth
        : computeMaxIntrinsicWidth(double.infinity);
    final perRow = _perRow(width);
    var y = 0.0;
    for (var start = 0; start < children.length; start += perRow) {
      final row = children.sublist(
        start,
        math.min(start + perRow, children.length),
      );
      final cell = _cell(width, row.length);
      var height = 0.0;
      for (final child in row) {
        final loose = BoxConstraints.tightFor(width: cell);
        height = math.max(
          height,
          dry
              ? child.getDryLayout(loose).height
              : (child..layout(loose, parentUsesSize: true)).size.height,
        );
      }
      if (!dry) {
        for (var c = 0; c < row.length; c++) {
          row[c].layout(
            BoxConstraints.tightFor(width: cell, height: height),
            parentUsesSize: true,
          );
          (row[c].parentData! as _ButtonRowParentData).offset = Offset(
            c * (cell + _gap),
            y,
          );
        }
      }
      y += height;
      if (start + perRow < children.length) y += _gap;
    }
    return constraints.constrain(Size(width, y));
  }

  @override
  double computeMinIntrinsicWidth(double height) => _children.fold<double>(
    0,
    (max, child) => math.max(max, child.getMinIntrinsicWidth(double.infinity)),
  );

  @override
  double computeMaxIntrinsicWidth(double height) {
    final children = _children;
    return children.fold<double>(
          0,
          (sum, child) => sum + child.getMaxIntrinsicWidth(double.infinity),
        ) +
        _gap * math.max(0, children.length - 1);
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _layout(BoxConstraints(maxWidth: width), dry: true).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _layout(constraints, dry: true);

  @override
  void performLayout() => size = _layout(constraints, dry: false);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// Header layout with a [leading] title and [trailing] controls (pills,
/// chips). The controls sit at the right edge of the title row when they fit;
/// otherwise they move to the next line, still right-aligned, so they never
/// overflow or drift to the left. Wrap several controls in a
/// `Wrap(alignment: WrapAlignment.end)`.
class AppTrailingHeader extends MultiChildRenderObjectWidget {
  AppTrailingHeader({
    required Widget leading,
    required Widget trailing,
    this.gap = AppSpacing.xs,
    super.key,
  }) : super(children: [leading, trailing]);

  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTrailingHeader(gap);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderTrailingHeader).gap = gap;
  }
}

class _TrailingHeaderParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderTrailingHeader extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _TrailingHeaderParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _TrailingHeaderParentData> {
  _RenderTrailingHeader(this._gap);

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _TrailingHeaderParentData) {
      child.parentData = _TrailingHeaderParentData();
    }
  }

  RenderBox get _leading => firstChild!;
  RenderBox get _trailing => lastChild!;

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _leading.getMinIntrinsicWidth(height),
    _trailing.getMinIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _leading.getMaxIntrinsicWidth(height) +
      _gap +
      _trailing.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _measure(BoxConstraints(maxWidth: width), dry: true).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _measure(constraints, dry: true);

  @override
  void performLayout() {
    size = _measure(constraints, dry: false);
  }

  Size _measure(BoxConstraints constraints, {required bool dry}) {
    final maxWidth = constraints.maxWidth;
    final leadingSize = dry
        ? _leading.getDryLayout(BoxConstraints(maxWidth: maxWidth))
        : (_leading..layout(
                BoxConstraints(maxWidth: maxWidth),
                parentUsesSize: true,
              ))
              .size;
    final roomBeside = maxWidth - leadingSize.width - _gap;
    final inline =
        roomBeside > 0 &&
        _trailing.getMaxIntrinsicWidth(double.infinity) <= roomBeside;
    final trailingConstraints = BoxConstraints(
      maxWidth: inline ? roomBeside : maxWidth,
    );
    final trailingSize = dry
        ? _trailing.getDryLayout(trailingConstraints)
        : (_trailing..layout(trailingConstraints, parentUsesSize: true)).size;
    final width = maxWidth.isFinite
        ? maxWidth
        : leadingSize.width +
              (inline ? _gap + trailingSize.width : 0) +
              (inline
                  ? 0
                  : math.max(0, trailingSize.width - leadingSize.width));
    final height = inline
        ? math.max(leadingSize.height, trailingSize.height)
        : leadingSize.height + _gap + trailingSize.height;
    if (!dry) {
      (_leading.parentData! as _TrailingHeaderParentData).offset = Offset(
        0,
        inline ? (height - leadingSize.height) / 2 : 0,
      );
      (_trailing.parentData! as _TrailingHeaderParentData).offset = Offset(
        width - trailingSize.width,
        inline ? (height - trailingSize.height) / 2 : leadingSize.height + _gap,
      );
    }
    return constraints.constrain(Size(width, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// Wraps dialog [actions] so they always stay side by side on one line,
/// scaling down on narrow screens instead of stacking vertically (the default
/// [AlertDialog] overflow behaviour).
List<Widget> appDialogActions(List<Widget> actions) {
  if (actions.length < 2) return actions;
  return [AppDialogActionRow(children: actions)];
}

/// A single-line, right-aligned row of dialog actions that scales down
/// rather than wrapping.
class AppDialogActionRow extends StatelessWidget {
  const AppDialogActionRow({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerEnd,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(width: AppSpacing.sm),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Canonical confirmation dialog: title, message, a `TextButton` cancel and a
/// `FilledButton` confirm (error-coloured when [destructive]).
class AppConfirmDialog extends StatelessWidget {
  const AppConfirmDialog({
    required this.title,
    super.key,
    this.message,
    this.content,
    this.confirmLabel = 'Confirm',
    this.cancelLabel = 'Cancel',
    this.showCancel = true,
    this.destructive = false,
    this.icon,
    this.confirmKey,
    this.cancelKey,
  }) : assert(
         message == null || content == null,
         'Provide either message or content, not both.',
       );

  final String title;
  final String? message;
  final Widget? content;
  final String confirmLabel;
  final String cancelLabel;
  final bool showCancel;
  final bool destructive;
  final IconData? icon;
  final Key? confirmKey;
  final Key? cancelKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      icon: icon == null
          ? null
          : Icon(icon, color: destructive ? scheme.error : scheme.primary),
      title: Text(title),
      content: content ?? (message == null ? null : Text(message!)),
      actions: appDialogActions([
        if (showCancel)
          TextButton(
            key: cancelKey,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(cancelLabel),
          ),
        FilledButton(
          key: confirmKey,
          style: destructive
              ? AppButtonStyles.destructiveFilled(context)
              : null,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ]),
    );
  }
}

/// Shows an [AppConfirmDialog] and resolves to `true` only when confirmed.
Future<bool> showAppConfirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  Widget? content,
  String confirmLabel = 'Confirm',
  String cancelLabel = 'Cancel',
  bool showCancel = true,
  bool destructive = false,
  IconData? icon,
  bool barrierDismissible = true,
  Key? confirmKey,
  Key? cancelKey,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (_) => AppConfirmDialog(
      title: title,
      message: message,
      content: content,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      showCancel: showCancel,
      destructive: destructive,
      icon: icon,
      confirmKey: confirmKey,
      cancelKey: cancelKey,
    ),
  );
  return confirmed ?? false;
}

/// Canonical modal bottom sheet presentation. The sheet content owns its
/// surface ([AppSheetSurface] for draggable sheets, or a card/panel for
/// compact sheets), so the route itself is transparent.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = 640,
  bool isDismissible = true,
  bool enableDrag = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    builder: builder,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: BoxConstraints(maxWidth: maxWidth),
  );
}

/// Drag handle shown at the top of every draggable sheet.
class AppSheetHandle extends StatelessWidget {
  const AppSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.only(
          top: AppSpacing.sm,
          bottom: AppSpacing.xxs,
        ),
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.onSurfaceVariant
              .withValues(alpha: 0.24),
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
      ),
    );
  }
}

/// Top-rounded liquid glass surface for draggable/full-height bottom sheets.
class AppSheetSurface extends StatelessWidget {
  const AppSheetSurface({
    required this.child,
    super.key,
    this.showHandle = true,
    this.glass = true,
  });

  final Widget child;
  final bool showHandle;
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final isAmoled = AppSurfaces.isAmoled(context);
    final content = Column(
      children: [
        if (showHandle) const AppSheetHandle(),
        Expanded(child: child),
      ],
    );

    if (glass && !isAmoled) {
      return GlassContainer.card(
        margin: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        shape: const LiquidRoundedSuperellipse(borderRadius: AppRadii.lg),
        quality: GlassQuality.standard,
        child: content,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadii.lg),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: content,
    );
  }
}

/// Canonical small inline spinner for buttons, rows and header actions.
class AppInlineSpinner extends StatelessWidget {
  const AppInlineSpinner({super.key, this.size = 18, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? Theme.of(context).colorScheme.primary;
    return SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(
        strokeWidth: 2.5,
        strokeCap: StrokeCap.round,
        color: effectiveColor,
        backgroundColor: effectiveColor.withValues(alpha: 0.2),
      ),
    );
  }
}

/// Canonical loading state for a page or section that has no content yet.
class AppLoadingState extends StatelessWidget {
  const AppLoadingState({super.key, this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            if (message != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Canonical grouped settings list (iOS-style inset group). Use with
/// [AppGroupedTile] rows separated by `GlassDivider`.
///
/// Wraps `GlassGroupedSection` so the header uses the app type scale (the
/// package default replaces the inherited text style and drops the app font).
class AppGroupedSection extends StatelessWidget {
  const AppGroupedSection({
    required this.children,
    super.key,
    this.header,
    this.destructive = false,
    this.margin = EdgeInsets.zero,
  });

  final String? header;
  final List<Widget> children;

  /// Tints the header with the error colour (danger zones).
  final bool destructive;

  /// Outer margin. Defaults to none so grouped lists share the content width
  /// of the cards around them (the page supplies the gutters).
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final borderWidth = AppSurfaces.panelBorderWidth(context);
    final borderColor = AppSurfaces.panelBorderColor(context);
    final isAmoled = AppSurfaces.isAmoled(context);

    Widget sectionCard;
    if (!isAmoled) {
      sectionCard = GlassGroupedSection(
        margin: EdgeInsets.zero,
        shape: const LiquidRoundedSuperellipse(borderRadius: AppRadii.md),
        children: [
          // Work around liquid_glass_widgets 1.33.0 duplicating child LocalKeys
          // onto InheritedGlassSectionRow.
          for (final child in children)
            if (child is! GlassDivider && child.key is LocalKey)
              KeyedSubtree(child: child)
            else
              child,
        ],
      );

      if (borderWidth > 0) {
        sectionCard = DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: borderColor, width: borderWidth),
          ),
          child: sectionCard,
        );
      }
    } else {
      sectionCard = DecoratedBox(
        decoration: AppSurfaces.panel(context),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      );
    }

    Widget content = sectionCard;
    if (header != null) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: AppSpacing.md,
              end: AppSpacing.md,
              bottom: AppSpacing.xs,
            ),
            child: Text(
              header!,
              style: theme.textTheme.labelLarge?.copyWith(
                color: destructive ? scheme.error : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          sectionCard,
        ],
      );
    }

    if (margin != EdgeInsets.zero) {
      content = Padding(padding: margin, child: content);
    }

    return content;
  }
}

/// Canonical row inside an [AppGroupedSection]. Wraps `GlassListTile` with
/// the app type scale and colour roles.
///
/// Use [AppGroupedTile.toggle] for on/off settings: it merges the row and its
/// switch into one accessible control and toggles on row tap, matching
/// [AppSwitchListTile].
class AppGroupedTile extends StatelessWidget {
  const AppGroupedTile({
    required this.title,
    super.key,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.destructive = false,
    this.showChevron = false,
  }) : value = null,
       onChanged = null;

  const AppGroupedTile.toggle({
    required this.title,
    required bool this.value,
    required this.onChanged,
    super.key,
    this.subtitle,
    this.leading,
    this.destructive = false,
  }) : trailing = null,
       onTap = null,
       showChevron = false;

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;

  /// Adds the canonical disclosure chevron as trailing widget.
  final bool showChevron;

  final bool? value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isToggle = value != null;
    final toggleEnabled = onChanged != null;

    Widget? effectiveTrailing = trailing;
    if (isToggle) {
      effectiveTrailing = ExcludeFocus(
        child: IgnorePointer(
          ignoring: !toggleEnabled,
          child: Opacity(
            opacity: toggleEnabled ? 1 : 0.38,
            child: GlassSwitch(
              value: value!,
              onChanged: onChanged ?? (_) {},
              activeColor: scheme.primary,
              useOwnLayer: true,
              quality: GlassQuality.standard,
              semanticLabel: '',
            ),
          ),
        ),
      );
    } else if (showChevron) {
      effectiveTrailing = Icon(
        Icons.chevron_right_rounded,
        size: 20,
        color: destructive ? scheme.error : scheme.onSurfaceVariant,
      );
    }

    final tile = GlassListTile(
      leading: leading == null ? null : Center(child: leading),
      leadingIconColor: destructive ? scheme.error : scheme.primary,
      title: title,
      subtitle: subtitle,
      trailing: effectiveTrailing,
      onTap: isToggle
          ? (toggleEnabled ? () => onChanged!(!value!) : null)
          : onTap,
      titleStyle: theme.textTheme.titleMedium?.copyWith(
        color: destructive ? scheme.error : scheme.onSurface,
        fontWeight: FontWeight.w700,
      ),
      subtitleStyle: theme.textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    );

    return isToggle ? MergeSemantics(child: tile) : tile;
  }
}
