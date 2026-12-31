import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../main/main_shell.dart';
import '../onboarding/feature_discovery_guide.dart';

class DrawerConfig extends InheritedWidget {
  const DrawerConfig({required super.child, this.hasDrawer = false, super.key});

  final bool hasDrawer;

  static DrawerConfig? of(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<DrawerConfig>();
  }

  @override
  bool updateShouldNotify(DrawerConfig oldWidget) =>
      hasDrawer != oldWidget.hasDrawer;
}

class RouteScaffold extends StatelessWidget {
  const RouteScaffold({
    required this.title,
    this.child,
    this.scrollView,
    super.key,
    this.actions = const [],
    this.floatingActionButton,
    this.drawer,
    this.hasDrawer,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.fallbackRoute = '/',
    this.overlay,
    this.discoveryFeature,
  }) : assert(
         (child == null) != (scrollView == null),
         'Provide exactly one of child or scrollView.',
       );

  final String title;

  /// Content laid out inside the default padded [ListView]. Mutually
  /// exclusive with [scrollView].
  final Widget? child;

  /// A pre-built scrollable (e.g. a [CustomScrollView] with slivers) used
  /// directly as the scaffold body content in place of the default
  /// [ListView]-wrapped [child]. Use this when a screen needs lazy/sliver
  /// building (for example many live widget previews) instead of eagerly
  /// building everything inside a single [Column]. Mutually exclusive with
  /// [child]. The caller owns any internal padding/sliver headers — this
  /// widget only supplies the shared [SafeArea] + centered max-width wrapper.
  final Widget? scrollView;

  final List<Widget> actions;
  final Widget? floatingActionButton;
  final Widget? drawer;

  /// Shows the app drawer (menu action) instead of a back action. When null
  /// the nearest [DrawerConfig] decides; pass `false` to keep a back action
  /// on a route that sits under a drawer-enabled [DrawerConfig].
  final bool? hasDrawer;
  final String fallbackRoute;

  /// Replaces the automatic back/menu action, e.g. for screens with custom
  /// back handling. Use a [HeaderIconButton] so it matches other headers.
  final Widget? leading;

  /// When false no back action is added even if the route can pop (blocking
  /// flows such as account deletion).
  final bool automaticallyImplyLeading;
  final Widget? overlay;
  final String? discoveryFeature;

  @override
  Widget build(BuildContext context) {
    final configHasDrawer = DrawerConfig.of(context)?.hasDrawer ?? false;
    final shouldShowDrawer = hasDrawer ?? configHasDrawer;

    final effectiveDrawer =
        drawer ??
        (shouldShowDrawer
            ? AppMainDrawer(
                selectedIndex: -1,
                onTabSelected: (index) {
                  // We might already be popped if we use GoRouter, but pop just in case there's a drawer open
                  if (Scaffold.maybeOf(context)?.isDrawerOpen ?? false) {
                    Navigator.of(context).pop();
                  }
                  context.go(index == 0 ? '/' : '/?tab=$index');
                },
              )
            : null);

    final content =
        scrollView ??
        ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.xxl,
          ),
          children: [child!],
        );

    Widget body = SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: AppTopFadeMask(child: content),
        ),
      ),
    );

    final router = GoRouter.maybeOf(context);
    final currentPath = router?.routerDelegate.currentConfiguration.uri.path;
    final canFallback =
        automaticallyImplyLeading &&
        router != null &&
        currentPath != null &&
        currentPath.isNotEmpty &&
        currentPath != '/' &&
        currentPath != fallbackRoute;
    final canPop =
        automaticallyImplyLeading &&
        (Navigator.of(context).canPop() || (router?.canPop() ?? false));

    PreferredSizeWidget buildAppBar({bool isDesktop = false}) {
      final titleWidget = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
      );
      final leadingWidget =
          leading ??
          (canPop
              ? const AppBackAction()
              : effectiveDrawer != null
              ? (isDesktop
                    ? const SizedBox.shrink()
                    : Builder(
                        builder: (scaffoldContext) => AppMenuAction(
                          onPressed: Scaffold.of(scaffoldContext).openDrawer,
                        ),
                      ))
              : (canFallback
                    ? AppBackAction(onPressed: () => router.go(fallbackRoute))
                    : null));

      return GlassAppBar(
        // The package default (44) clamps 48dp header actions below the
        // minimum tap target.
        toolbarHeight: kMinInteractiveDimension,
        backgroundColor: Colors.transparent,
        surfaceStyle: GlassAppBarSurfaceStyle.transparent,
        automaticSurfaceVisibility: false,
        title: discoveryFeature == null
            ? titleWidget
            : DiscoveryGuideAnchor(id: 'screen', child: titleWidget),
        leading: leadingWidget,
        actions: actions,
        centerTitle: false,
      );
    }

    Widget mobileView = Scaffold(
      drawer: effectiveDrawer,
      drawerEnableOpenDragGesture: effectiveDrawer != null,
      appBar: buildAppBar(isDesktop: false),
      floatingActionButton: floatingActionButton,
      body: body,
    );

    Widget desktopView = Scaffold(
      appBar: buildAppBar(isDesktop: true),
      floatingActionButton: floatingActionButton,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (effectiveDrawer != null)
            drawer ??
                AppMainDrawer(
                  selectedIndex: -1,
                  isStatic: true,
                  onTabSelected: (index) {
                    context.go(index == 0 ? '/' : '/?tab=$index');
                  },
                ),
          Expanded(child: body),
        ],
      ),
    );

    final contentView = AppResponsiveLayout(
      mobile: mobileView,
      desktop: desktopView,
    );
    final result = overlay == null
        ? contentView
        : Stack(
            children: [
              contentView,
              Positioned.fill(child: overlay!),
            ],
          );
    return discoveryFeature == null
        ? result
        : FeatureDiscoverySurface(feature: discoveryFeature!, child: result);
  }
}
