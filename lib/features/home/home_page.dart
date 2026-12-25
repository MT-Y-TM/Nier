import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kyant_glass/kyant_glass.dart';

import '../../core/effective_node.dart';
import '../../core/models.dart';
import '../../providers.dart';
import '../../services/profile_store.dart';
import '../../services/runtime_actions.dart';
import '../../services/ui_motion_settings.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';
import '../profiles/import_sheet.dart';
import '../profiles/profiles_page.dart';
import '../profiles/subscription_quota_bar.dart';

/// 首页：连接开关、模式切换、实时流量与当前配置。
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  bool _bootstrapRequested = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrapDefaultProfile());
  }

  /// 首次启动时只恢复上次使用的配置；没有配置时等待用户导入。
  Future<void> _bootstrapDefaultProfile() async {
    if (_bootstrapRequested) return;
    _bootstrapRequested = true;
    final store = await ProfileStore.instance();
    final profiles = await store.list();
    if (profiles.isNotEmpty && ref.read(currentProfileIdProvider) == null) {
      await ref.read(currentProfileIdProvider.notifier).select(profiles.first.id);
    }
  }

  Future<Profile?> _currentProfile() async {
    final store = await ProfileStore.instance();
    final profiles = await store.list();
    final currentId = ref.read(currentProfileIdProvider);
    if (profiles.isEmpty) return null;
    return profiles.firstWhere(
      (p) => p.id == currentId,
      orElse: () => profiles.first,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(coreControllerProvider);
    final status = state.status;
    final profilesAsync = ref.watch(profilesProvider);
    final currentId = ref.watch(currentProfileIdProvider);
    final effective = ref.watch(effectiveNodeProvider);

    final profiles = profilesAsync.valueOrNull ?? const <Profile>[];
    Profile? current;
    if (profiles.isNotEmpty) {
      current = profiles.firstWhere(
        (p) => p.id == currentId,
        orElse: () => profiles.first,
      );
    }

    return ListView(
      padding: AppLayout.pagePadding(context, top: 12),
      children: [
        FancyReveal(
          key: const ValueKey('home-reveal-header'),
          index: 0,
          child: _Header(status: status),
        ),
        const SizedBox(height: 24),
        FancyReveal(
          key: const ValueKey('home-reveal-connect'),
          index: 1,
          child: _ConnectCard(
            status: status,
            busy: state.busy,
            onToggle: () async {
              final controller = ref.read(coreControllerProvider.notifier);
              if (status.state == CoreState.running || status.state == CoreState.starting) {
                await controller.disconnect();
              } else {
                final profile = await _currentProfile();
                if (profile == null) {
                  _showMessage('请先导入一个代理配置');
                  return;
                }
                await controller.connect(profile);
              }
            },
          ),
        ),
        if (state.message != null) ...[
          const SizedBox(height: 16),
          FancyReveal(
            key: const ValueKey('home-reveal-message'),
            index: 2,
            child: _MessageBanner(
              message: state.message!,
              onDismiss: () => ref.read(coreControllerProvider.notifier).clearMessage(),
            ),
          ),
        ],
        const SizedBox(height: 16),
        FancyReveal(
          key: const ValueKey('home-reveal-mode'),
          index: 3,
          child: _ModeSelector(
            mode: status.mode,
            enabled: status.state == CoreState.running,
            onChanged: (mode) => ref.read(coreControllerProvider.notifier).setMode(mode),
          ),
        ),
        const SizedBox(height: 24),
        FancyReveal(
          key: const ValueKey('home-reveal-traffic'),
          index: 4,
          child: _TrafficCard(traffic: state.traffic),
        ),
        const SizedBox(height: 16),
        FancyReveal(
          key: const ValueKey('home-reveal-profile'),
          index: 5,
          child: _ProfileCard(
            profile: current,
            effective: effective,
            mode: status.mode,
            running: status.state == CoreState.running,
            onImport: () => showImportSheet(context, ref),
            onSelect: (profile) async {
              await ref.read(currentProfileIdProvider.notifier).select(profile.id);
              await reloadCurrentProfileIfRunning(ref);
            },
            profiles: profiles,
            onPickNode: () => ref.read(shellTabProvider.notifier).state = 1,
            onOpenProfiles: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ProfilesPage()),
            ),
          ),
        ),
      ],
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(duration: const Duration(seconds: 3), content: Text(message)),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.status});

  final CoreStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nier', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(
              status.coreAvailable ? 'Mihomo Core ${status.coreVersion}' : '内核不可用',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
        const Spacer(),
      ],
    );
  }
}

class _ConnectCard extends ConsumerWidget {
  const _ConnectCard({required this.status, required this.busy, required this.onToggle});

  final CoreStatus status;
  final bool busy;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final fancy = ref.watch(fancyAnimationsProvider);
    final active = status.state == CoreState.running;
    final starting = status.state == CoreState.starting;
    final color = active ? scheme.primary : scheme.surfaceContainerHighest;

    return Card(
      color: Colors.transparent,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
        child: Column(
          children: [
            JellyTap(
              pressedScale: 0.92,
              child: GestureDetector(
                onTap: busy ? null : onToggle,
                child: _FancyConnectOrb(
                enabled: fancy,
                active: active || starting,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 132,
                  height: 132,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                    boxShadow: active
                        ? [
                            BoxShadow(
                              color: scheme.primary.withValues(alpha: 0.35),
                              blurRadius: 32,
                              spreadRadius: 4,
                            ),
                          ]
                        : null,
                  ),
                  child: Center(
                    child: busy || starting
                        ? const SizedBox(
                            width: 34,
                            height: 34,
                            child: CircularProgressIndicator(strokeWidth: 3),
                          )
                        : Icon(
                            Icons.power_settings_new,
                            size: 52,
                            color: active ? scheme.onPrimary : scheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            AnimatedSwitcher(
              duration: fancy
                  ? const Duration(milliseconds: 360)
                  : Duration.zero,
              transitionBuilder: (child, animation) {
                final curved = CurvedAnimation(
                  parent: animation,
                  curve: JellyMotion.spatialCurve,
                );
                return FadeTransition(
                  opacity: curved,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.12),
                      end: Offset.zero,
                    ).animate(curved),
                    child: child,
                  ),
                );
              },
              child: Text(
                _stateLabel(status.state),
                key: ValueKey(status.state),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            if (status.startTime != null && active) ...[
              const SizedBox(height: 4),
              Text(
                '已连接 ${_formatDuration(DateTime.now().difference(status.startTime!))}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (status.error != null) ...[
              const SizedBox(height: 8),
              Text(
                status.error!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _stateLabel(CoreState state) {
    switch (state) {
      case CoreState.stopped:
        return '未连接';
      case CoreState.starting:
        return '正在连接…';
      case CoreState.running:
        return '已连接';
      case CoreState.stopping:
        return '正在断开…';
      case CoreState.error:
        return '连接失败';
    }
  }

  static String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    if (hours > 0) return '${hours}h${minutes}m';
    if (minutes > 0) return '${minutes}m${seconds}s';
    return '${seconds}s';
  }
}

class _FancyConnectOrb extends StatefulWidget {
  const _FancyConnectOrb({
    required this.enabled,
    required this.active,
    required this.child,
  });

  final bool enabled;
  final bool active;
  final Widget child;

  @override
  State<_FancyConnectOrb> createState() => _FancyConnectOrbState();
}

class _FancyConnectOrbState extends State<_FancyConnectOrb>
    with TickerProviderStateMixin {
  late final AnimationController _breathe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  late final AnimationController _orbit = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 9),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _FancyConnectOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final shouldAnimate = widget.enabled && widget.active;
    if (shouldAnimate) {
      if (!_breathe.isAnimating) _breathe.repeat(reverse: true);
      if (!_orbit.isAnimating) _orbit.repeat();
    } else {
      _breathe.stop();
      _orbit.stop();
      _breathe.value = 0;
      _orbit.value = 0;
    }
  }

  @override
  void dispose() {
    _breathe.dispose();
    _orbit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || !widget.active) return widget.child;
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          AnimatedBuilder(
            animation: _breathe,
            builder: (context, _) {
              final t = Curves.easeInOut.transform(_breathe.value);
              return Transform.scale(
                scale: 1 + 0.1 * t,
                child: Container(
                  width: 168,
                  height: 168,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.primary.withValues(
                      alpha: 0.04 + 0.05 * (1 - t),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: scheme.primary.withValues(
                          alpha: 0.12 + 0.10 * (1 - t),
                        ),
                        blurRadius: 24 + 10 * t,
                        spreadRadius: 2 + 3 * t,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          RotationTransition(
            turns: _orbit,
            child: CustomPaint(
              size: const Size(176, 176),
              painter: _OrbitRingPainter(color: scheme.primary),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

class _OrbitRingPainter extends CustomPainter {
  const _OrbitRingPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 2;
    for (var i = 0; i < 4; i++) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        i * math.pi / 2 + 0.18,
        0.55,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OrbitRingPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _MessageBanner extends StatelessWidget {
  const _MessageBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: scheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
          IconButton(onPressed: onDismiss, icon: const Icon(Icons.close, size: 20)),
        ],
      ),
    );
  }
}

class _ModeSelector extends StatelessWidget {
  const _ModeSelector({required this.mode, required this.enabled, required this.onChanged});

  final ProxyMode mode;
  final bool enabled;
  final ValueChanged<ProxyMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final selectedIndex = ProxyMode.values.indexOf(mode).clamp(0, ProxyMode.values.length - 1);
    final tint = (dark ? const Color(0xFF172028) : Colors.white)
        .withValues(alpha: dark ? 0.42 : 0.62);

    return IgnorePointer(
      ignoring: !enabled,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.55,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 320.0;
            return Center(
              child: LiquidBottomTabs(
                width: width.clamp(220.0, 520.0),
                height: 46,
                fontSize: 13.5,
                selected: selectedIndex,
                tint: tint,
                accent: scheme.primary,
                foreground: scheme.onSurface,
                backdrop: KyantBackdropScope.maybeOf(context),
                tabs: [
                  for (final m in ProxyMode.values)
                    KyantTab(label: m.label),
                ],
                onChanged: (index) {
                  if (index >= 0 && index < ProxyMode.values.length) {
                    onChanged(ProxyMode.values[index]);
                  }
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TrafficCard extends StatelessWidget {
  const _TrafficCard({required this.traffic});

  final TrafficInfo traffic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 20),
        child: Row(
          children: [
            Expanded(
              child: _TrafficColumn(
                icon: Icons.arrow_upward,
                label: '上传',
                speed: traffic.upSpeed,
                total: traffic.upTotalText,
              ),
            ),
            Container(
              width: 1,
              height: 44,
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
            ),
            Expanded(
              child: _TrafficColumn(
                icon: Icons.arrow_downward,
                label: '下载',
                speed: traffic.downSpeed,
                total: traffic.downTotalText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrafficColumn extends StatelessWidget {
  const _TrafficColumn({
    required this.icon,
    required this.label,
    required this.speed,
    required this.total,
  });

  final IconData icon;
  final String label;
  final String speed;
  final String total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 4),
            Text(label, style: theme.textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 8),
        Text(speed, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(total, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.profile,
    required this.profiles,
    required this.effective,
    required this.mode,
    required this.running,
    required this.onImport,
    required this.onSelect,
    this.onPickNode,
    this.onOpenProfiles,
  });

  final Profile? profile;
  final List<Profile> profiles;
  final EffectiveNode? effective;
  final ProxyMode mode;
  final bool running;
  final VoidCallback onImport;
  final ValueChanged<Profile> onSelect;
  final VoidCallback? onPickNode;
  final VoidCallback? onOpenProfiles;

  String get _nodeLabel {
    switch (mode) {
      case ProxyMode.direct:
        return '代理模式';
      case ProxyMode.global:
        return '全局节点';
      case ProxyMode.rule:
        return '规则节点';
    }
  }

  String _nodeValue() {
    if (!running) return '未连接';
    if (mode == ProxyMode.direct) return '直连（不走节点）';
    if (effective == null) return '读取中…';
    return '${effective!.leaf}${effective!.delayText}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
        child: Column(
          children: [
            InkWell(
              onTap: onOpenProfiles,
              borderRadius: BorderRadius.circular(12),
              child: Row(
                children: [
                  Icon(Icons.folder_outlined, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('当前配置', style: theme.textTheme.bodySmall),
                        const SizedBox(height: 2),
                        Text(
                          profile?.name ?? '未选择配置',
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onImport,
                    icon: const Icon(Icons.add),
                    tooltip: '导入配置',
                  ),
                ],
              ),
            ),
            if (profile != null) ...[
              if (profile!.userInfo?.hasQuota == true) ...[
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: SubscriptionQuotaBar(userInfo: profile!.userInfo!),
                ),
              ],
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _InfoTile(
                      label: _nodeLabel,
                      value: _nodeValue(),
                      secondary: running && mode != ProxyMode.direct && effective != null
                          ? effective!.targetGroup
                          : null,
                    ),
                  ),
                  if (onPickNode != null && running && mode != ProxyMode.direct)
                    TextButton.icon(
                      onPressed: onPickNode,
                      icon: const Icon(Icons.swap_vert, size: 18),
                      label: const Text('选择节点'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({required this.label, required this.value, this.secondary});

  final String label;
  final String value;
  final String? secondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.bodySmall),
        const SizedBox(height: 2),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
          overflow: TextOverflow.ellipsis,
        ),
        if (secondary != null) ...[
          const SizedBox(height: 2),
          Text(
            secondary!,
            style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }
}
