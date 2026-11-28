import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../connections/connections_page.dart';
import '../home/home_page.dart';
import '../logs/logs_page.dart';
import '../proxies/proxies_page.dart';
import '../settings/settings_page.dart';

class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  int _index = 0;

  static const _pages = [
    HomePage(),
    ProxiesPage(),
    ConnectionsPage(),
    LogsPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _index,
          children: _pages,
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.power_settings_new), label: '首页'),
          NavigationDestination(icon: Icon(Icons.swap_vert), label: '代理'),
          NavigationDestination(icon: Icon(Icons.swap_horiz), label: '连接'),
          NavigationDestination(icon: Icon(Icons.article_outlined), label: '日志'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: '设置'),
        ],
      ),
    );
  }
}
