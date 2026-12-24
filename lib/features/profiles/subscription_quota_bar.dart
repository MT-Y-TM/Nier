import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../models/subscription_userinfo.dart';

/// 订阅剩余流量数值与进度条（参考 Clash Party / Clash Verge）。
class SubscriptionQuotaBar extends StatelessWidget {
  const SubscriptionQuotaBar({super.key, required this.userInfo});

  final SubscriptionUserInfo userInfo;

  @override
  Widget build(BuildContext context) {
    if (!userInfo.hasQuota) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ratio = userInfo.remainingRatio;
    final barColor = ratio <= 0.1
        ? scheme.error
        : ratio <= 0.25
            ? Colors.amber
            : scheme.primary;
    final expireLabel = userInfo.expireDateLabel;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '剩余 ${TrafficInfo.formatBytes(userInfo.remaining)}',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: barColor,
              ),
            ),
            const Spacer(),
            if (expireLabel != null)
              Text(
                '到期 $expireLabel',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 5,
            color: barColor,
            backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
          ),
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Text(
              '已用 ${TrafficInfo.formatBytes(userInfo.used)}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            Text(
              '总计 ${TrafficInfo.formatBytes(userInfo.total)}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
