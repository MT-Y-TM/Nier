import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_smooth_wheel_scroll/flutter_smooth_wheel_scroll.dart';

import '../../providers.dart';
import '../../services/health_check_controller.dart';
import '../../ui/fancy_motion.dart';
import '../../ui/responsive_layout.dart';
import '../connections/connections_page.dart';
import '../home/home_page.dart';
import '../logs/logs_page.dart';
import '../overrides/override_modules_page.dart';
import '../proxies/proxies_page.dart';
import '../settings/settings_page.dart';

class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  static const _pages = [
    HomePage(),
    ProxiesPage(),
    ConnectionsPage(),
    LogsPage(),
    OverrideModulesPage(),
    SettingsPage(),
  ];

  final Set<int> _builtPages = {0};
  final List<int> _tabVisits = [1, 0, 0, 0, 0, 0];
  int _lastActiveTab = 0;
  final PageController _mobilePageController = PageController();
  final List<SmoothScrollController?> _smoothScrollControllers = [
    for (var i = 0; i < 6; i++)
      Platform.isWindows
          ? SmoothScrollController(
              motion: const WheelMotion.spring(
                duration: Duration(milliseconds: 320),
                bounce: 0,
              ),
            )
          : null,
  ];
  final ValueNotifier<({int done, int total})> _healthProgress =
      ValueNotifier((done: 0, total: 0));
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _healthProgressBar;

  @override
  void dispose() {
    _healthProgressBar?.close();
    _healthProgressBar = null;
    _healthProgress.dispose();
    _mobilePageController.dispose();
    for (final controller in _smoothScrollControllers) {
      controller?.dispose();
    }
    super.dispose();
  }

  Widget _pageFor(int index) {
    final content = TabVisitScope(
      visitCount: _tabVisits[index],
      child: _pages[index],
    );
    final smooth = _smoothScrollControllers[index];
    if (smooth == null) return content;
    return PrimaryScrollController(
      controller: smooth,
      automaticallyInheritForPlatforms: const {TargetPlatform.windows},
      child: content,
    );
  }




  void _handleHealthCheckState(HealthCheckState? previous, HealthCheckState next) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final wasShowing = (previous?.running ?? false) &&
        (previous?.showProgress ?? false) &&
        (previous?.total ?? 0) > 0;
    final isShowing = next.running && next.showProgress && next.total > 0;

    if (isShowing) {
      _healthProgress.value = (done: next.done, total: next.total);
      if (!wasShowing) {
        _healthProgressBar?.close();
        messenger.hideCurrentSnackBar();
        final controller = messenger.showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 95),
            content: ValueListenableBuilder<({int done, int total})>(
              valueListenable: _healthProgress,
              builder: (_, value, _) => Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Text('正在检测节点：${value.done} / ${value.total}'),
                ],
              ),
            ),
          ),
        );
        _healthProgressBar = controller;
        controller.closed.then((_) {
          if (_healthProgressBar == controller) {
            _healthProgressBar = null;
          }
        });
      }
    } else if (wasShowing || _healthProgressBar != null) {
      _healthProgressBar?.close();
      _healthProgressBar = null;
    }

    if (next.completionSeq != (previous?.completionSeq ?? 0) &&
        next.completionMessage != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 3),
            content: Text(next.completionMessage!),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(shellTabProvider);
    if (index != _lastActiveTab) {
      _lastActiveTab = index;
      _tabVisits[index]++;
    }
    _builtPages.add(index);
    ref.listen<int>(shellTabProvider, (previous, next) {
      if (!Platform.isAndroid || !_mobilePageController.hasClients) return;
      final current = _mobilePageController.page?.round();
      if (current == next) return;
      _mobilePageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    });
    ref.listen<HealthCheckState>(
      healthCheckControllerProvider,
      _handleHealthCheckState,
    );

    final content = NierResponsiveBuilder(
      builder: (sizing) {
        final navigationBar = NavigationBar(
          selectedIndex: index,
          onDestinationSelected: (value) =>
              ref.read(shellTabProvider.notifier).state = value,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.power_settings_new), label: '首页'),
            NavigationDestination(icon: Icon(Icons.swap_vert), label: '代理'),
            NavigationDestination(icon: Icon(Icons.swap_horiz), label: '连接'),
            NavigationDestination(icon: Icon(Icons.article_outlined), label: '日志'),
            NavigationDestination(icon: Icon(Icons.tune), label: '覆写'),
            NavigationDestination(icon: Icon(Icons.settings_outlined), label: '设置'),
          ],
        );

        final pages = SafeArea(
          bottom: false,
          child: Platform.isAndroid
              ? PageView(
                  controller: _mobilePageController,
                  onPageChanged: (value) =>
                      ref.read(shellTabProvider.notifier).state = value,
                  children: [
                    for (var i = 0; i < _pages.length; i++)
                      _KeepAlivePage(child: _pageFor(i)),
                  ],
                )
              : Stack(
                  children: [
                    for (var i = 0; i < _pages.length; i++)
                      Positioned.fill(
                        child: JellyTabTransition(
                          active: index == i,
                          child: _builtPages.contains(i)
                              ? _pageFor(i)
                              : const SizedBox.shrink(),
                        ),
                      ),
                  ],
                ),
        );

        if (sizing.isMobile) {
          return Scaffold(
            body: pages,
            bottomNavigationBar: navigationBar,
          );
        }

        return Scaffold(
          body: Row(
            children: [
              NavigationRail(
                selectedIndex: index,
                extended: sizing.isDesktop,
                labelType: sizing.isDesktop
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.selected,
                onDestinationSelected: (value) =>
                    ref.read(shellTabProvider.notifier).state = value,
                leading: Icon(
                  Icons.power_settings_new,
                  color: Theme.of(context).colorScheme.primary,
                ),
                destinations: const [
                  NavigationRailDestination(
                    icon: Icon(Icons.power_settings_new),
                    label: Text('首页'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.swap_vert),
                    label: Text('代理'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.swap_horiz),
                    label: Text('连接'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.article_outlined),
                    label: Text('日志'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.tune),
                    label: Text('覆写'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.settings_outlined),
                    label: Text('设置'),
                  ),
                ],
              ),
              Expanded(child: pages),
            ],
          ),
        );
      },
    );
    return content;

  }
}

class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
