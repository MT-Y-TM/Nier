import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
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

  final PageController _pageController = PageController();

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(shellTabProvider);
    ref.listen<int>(shellTabProvider, (previous, next) {
      if (!_pageController.hasClients) return;
      final current = _pageController.page?.round();
      if (current == next) return;
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: PageView(
          controller: _pageController,
          onPageChanged: (value) => ref.read(shellTabProvider.notifier).state = value,
          children: _pages,
        ),
      ),
      bottomNavigationBar: NavigationBar(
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
      ),
    );
  }
}
