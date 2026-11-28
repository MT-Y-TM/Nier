import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../connections/connections_page.dart';
import '../home/home_page.dart';
import '../logs/logs_page.dart';
import '../overrides/override_modules_page.dart';
import '../proxies/proxies_page.dart';
import '../settings/settings_page.dart';

class MainShell extends ConsumerWidget {
  const MainShell({super.key});

  static const _pages = [
    HomePage(),
    ProxiesPage(),
    ConnectionsPage(),
    LogsPage(),
    OverrideModulesPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = ref.watch(shellTabProvider);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: index,
          children: _pages,
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (value) => ref.read(shellTabProvider.notifier).state = value,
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
