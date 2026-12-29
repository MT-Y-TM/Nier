import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_smooth_wheel_scroll/flutter_smooth_wheel_scroll.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers.dart';
import '../../services/health_check_controller.dart';
import '../../services/mcp_service.dart';
import '../../services/ui_motion_settings.dart';
import '../../services/windows_integration.dart';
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
  static const _sidebarWidthKey = 'nier.ui.sidebarWidth';
  static const _sidebarExpandedWidthKey = 'nier.ui.sidebarExpandedWidth';
  static const double _sidebarCollapsedWidth = 72;
  static const double _sidebarDefaultWidth = 200;
  static const double _sidebarMaxWidth = 280;
  double _sidebarWidth = _sidebarDefaultWidth;
  double _lastExpandedSidebarWidth = _sidebarDefaultWidth;
  bool _draggingSidebar = false;
  bool _closePromptRegistered = false;
  bool _programmaticPageChange = false;
  late final PageController _mobilePageController;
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
  void initState() {
    super.initState();
    final initialTab = ref.read(shellTabProvider);
    _mobilePageController = PageController(initialPage: initialTab);
    _lastActiveTab = initialTab;
    _builtPages.add(initialTab);
    _loadSidebarWidth();
  }

  Future<void> _loadSidebarWidth() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getDouble(_sidebarWidthKey);
      final savedExpanded = prefs.getDouble(_sidebarExpandedWidthKey);
      if (!mounted) return;
      setState(() {
        if (savedExpanded != null &&
            savedExpanded > _sidebarCollapsedWidth + 8) {
          _lastExpandedSidebarWidth = savedExpanded.clamp(
            _sidebarCollapsedWidth + 12,
            _sidebarMaxWidth,
          );
        }
        if (saved != null) {
          _sidebarWidth = saved.clamp(_sidebarCollapsedWidth, _sidebarMaxWidth);
        }
      });
    } catch (_) {}
  }

  Future<void> _saveSidebarWidth({
    required double currentWidth,
    double? expandedWidth,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_sidebarWidthKey, currentWidth);
      if (expandedWidth != null) {
        await prefs.setDouble(_sidebarExpandedWidthKey, expandedWidth);
      }
    } catch (_) {}
  }

  void _toggleSidebar() {
    final isCollapsed = _sidebarWidth <= _sidebarCollapsedWidth + 8;
    if (isCollapsed) {
      setState(() => _sidebarWidth = _lastExpandedSidebarWidth);
      _saveSidebarWidth(currentWidth: _sidebarWidth);
    } else {
      // 折叠时保留 _lastExpandedSidebarWidth，下次展开精确恢复用户上次拖拽的宽度。
      setState(() => _sidebarWidth = _sidebarCollapsedWidth);
      _saveSidebarWidth(currentWidth: _sidebarWidth);
    }
  }

  void _registerClosePrompt() {
    if (_closePromptRegistered || !Platform.isWindows) return;
    _closePromptRegistered = true;
    final controller = ref.read(windowsIntegrationProvider.notifier);
    controller.onAskCloseBehavior = () async {
      if (!mounted) return null;
      var remember = false;
      return showJellyDialog<CloseWindowDecision>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('本次关闭窗口想要如何做？'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('选择「关闭窗口」会隐藏到系统托盘、释放界面内存并保持代理运行。'),
                const SizedBox(height: 12),
                CheckboxListTile(
                  value: remember,
                  onChanged: (value) =>
                      setDialogState(() => remember = value ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('记住并以后不再询问'),
                ),
              ],
            ),
            actions: [
              TextButton(
                style: TextButton.styleFrom(
                  fixedSize: const Size(96, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(null),
                child: const Text('取消'),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  fixedSize: const Size(96, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(
                  CloseWindowDecision(hideToTray: false, remember: remember),
                ),
                child: const Text('停止程序'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  fixedSize: const Size(96, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(
                  CloseWindowDecision(hideToTray: true, remember: remember),
                ),
                child: const Text('关闭窗口'),
              ),
            ],
          ),
        ),
      );
    };
  }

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
      // Android 底部标签使用横向滑动的 PageView：切页时相邻页面已实时滑入视野，
      // 固定 visitCount 避免滑到位后触发 FancyReveal 重置透明度导致“先闪一下再重播”。
      visitCount: Platform.isAndroid ? 1 : _tabVisits[index],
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
    ref.watch(mcpServiceProvider);
    _registerClosePrompt();
    if (index != _lastActiveTab) {
      _lastActiveTab = index;
      _tabVisits[index]++;
    }
    _builtPages.add(index);
    ref.listen<int>(shellTabProvider, (previous, next) {
      if (!Platform.isAndroid || !_mobilePageController.hasClients) return;
      final current = _mobilePageController.page?.round();
      if (current == next) return;
      _programmaticPageChange = true;
      _mobilePageController
          .animateToPage(
            next,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() => _programmaticPageChange = false);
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
              ? PageView.builder(
                  controller: _mobilePageController,
                  itemCount: _pages.length,
                  physics: const ClampingScrollPhysics(),
                  onPageChanged: (value) {
                    if (_programmaticPageChange) return;
                    if (ref.read(shellTabProvider) != value) {
                      ref.read(shellTabProvider.notifier).state = value;
                    }
                  },
                  itemBuilder: (context, i) {
                    final pageChild = _KeepAlivePage(child: _pageFor(i));
                    return AnimatedBuilder(
                      animation: _mobilePageController,
                      child: pageChild,
                      builder: (context, child) {
                        double pageOffset = 0;
                        if (_mobilePageController.hasClients &&
                            _mobilePageController.position.haveDimensions) {
                          final currentPage = _mobilePageController.page ??
                              _mobilePageController.initialPage.toDouble();
                          pageOffset = (currentPage - i).clamp(-1.0, 1.0);
                        }
                        final dist = pageOffset.abs();
                        // 轻柔的缩放 + 透明度景深过渡，避免滑动时闪烁或生硬跳切。
                        final scale = 1.0 - (dist * 0.035);
                        final opacity = 1.0 - (dist * 0.18);
                        return Opacity(
                          opacity: opacity.clamp(0.0, 1.0),
                          child: Transform.scale(
                            scale: scale,
                            child: child,
                          ),
                        );
                      },
                    );
                  },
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

        final isExpanded = _sidebarWidth >= 140;
        final useCardGrid = _sidebarWidth >= 180 &&
            MediaQuery.sizeOf(context).height >= 560;
        final fancy = ref.watch(fancyAnimationsProvider);
        return Scaffold(
          body: Row(
            children: [
              AnimatedContainer(
                duration: (!fancy || _draggingSidebar)
                    ? Duration.zero
                    : JellyMotion.expandDuration,
                curve: JellyMotion.spatialCurve,
                width: _sidebarWidth,
                clipBehavior: Clip.hardEdge,
                decoration: const BoxDecoration(),
                child: AnimatedSwitcher(
                  duration: (!fancy || _draggingSidebar)
                      ? Duration.zero
                      : JellyMotion.expandDuration,
                  switchInCurve: JellyMotion.spatialCurve,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeOutCubic,
                    ),
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.94, end: 1.0)
                          .animate(animation),
                      child: child,
                    ),
                  ),
                  child: useCardGrid
                      ? _SidebarCardPanel(
                          key: const ValueKey('sidebar-cards'),
                          selectedIndex: index,
                          onSelect: (value) =>
                              ref.read(shellTabProvider.notifier).state = value,
                          onToggleCollapse: _toggleSidebar,
                        )
                      : NavigationRail(
                          key: const ValueKey('sidebar-rail'),
                          selectedIndex: index,
                          extended: isExpanded,
                          minWidth: _sidebarCollapsedWidth,
                          minExtendedWidth: 140,
                          labelType: isExpanded
                              ? NavigationRailLabelType.none
                              : NavigationRailLabelType.selected,
                          onDestinationSelected: (value) =>
                              ref.read(shellTabProvider.notifier).state = value,
                          leading: Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 8),
                            child: Tooltip(
                              message: isExpanded ? '收起侧边栏' : '展开侧边栏',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: _toggleSidebar,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.asset(
                                    'assests/app_logo.png',
                                    width: 32,
                                    height: 32,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                            ),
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
                ),
              ),
              MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: (_) {
                    if (!_draggingSidebar) {
                      setState(() => _draggingSidebar = true);
                    }
                  },
                  onHorizontalDragUpdate: (details) {
                    setState(() {
                      _sidebarWidth = (_sidebarWidth + details.delta.dx)
                          .clamp(_sidebarCollapsedWidth, _sidebarMaxWidth);
                    });
                  },
                  onHorizontalDragEnd: (_) {
                    setState(() => _draggingSidebar = false);
                    if (_sidebarWidth <= _sidebarCollapsedWidth + 8) {
                      // 用户主动拖到最窄时，下次展开恢复默认宽度。
                      _lastExpandedSidebarWidth = _sidebarDefaultWidth;
                    } else {
                      _lastExpandedSidebarWidth = _sidebarWidth;
                    }
                    _saveSidebarWidth(
                      currentWidth: _sidebarWidth,
                      expandedWidth: _lastExpandedSidebarWidth,
                    );
                  },
                  child: const SizedBox(
                    width: 6,
                    height: double.infinity,
                  ),
                ),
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

class _SidebarCardPanel extends StatelessWidget {
  const _SidebarCardPanel({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required this.onToggleCollapse,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onToggleCollapse;

  static const _items = [
    (icon: Icons.power_settings_new, label: '首页'),
    (icon: Icons.swap_vert, label: '代理'),
    (icon: Icons.swap_horiz, label: '连接'),
    (icon: Icons.article_outlined, label: '日志'),
    (icon: Icons.tune, label: '覆写'),
    (icon: Icons.settings_outlined, label: '设置'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: theme.navigationRailTheme.backgroundColor ??
          scheme.surface.withValues(alpha: 0.92),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Tooltip(
                    message: '收起侧边栏',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: onToggleCollapse,
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.asset(
                                'assests/app_logo.png',
                                width: 28,
                                height: 28,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Nier',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: GridView.builder(
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 1.08,
                  ),
                  itemCount: _items.length,
                  itemBuilder: (context, i) {
                    final selected = i == selectedIndex;
                    final bg = selected
                        ? scheme.primary
                        : scheme.surfaceContainerHighest.withValues(alpha: 0.55);
                    final fg = selected ? scheme.onPrimary : scheme.onSurface;
                    return JellyTap(
                      pressedScale: 0.94,
                      child: Material(
                        color: bg,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => onSelect(i),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Icon(_items[i].icon, size: 22, color: fg),
                                Text(
                                  _items[i].label,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: fg,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
