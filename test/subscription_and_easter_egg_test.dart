import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nier/features/easter_egg/easter_egg.dart';
import 'package:nier/features/profiles/subscription_quota_bar.dart';
import 'package:nier/models/subscription_userinfo.dart';
import 'package:nier/services/profile_store.dart';

void main() {
  group('SubscriptionUserInfo 解析与持久化', () {
    test('解析标准 subscription-userinfo 响应头', () {
      final info = SubscriptionUserInfo.parse(
        'upload=1073741824; download=2147483648; total=10737418240; expire=1798761600',
      );
      expect(info, isNotNull);
      expect(info!.upload, 1073741824);
      expect(info.download, 2147483648);
      expect(info.used, 3221225472);
      expect(info.remaining, 7516192768);
      expect(info.remainingRatio, closeTo(0.7, 0.001));
      expect(info.expireDateLabel, isNotNull);
    });

    test('空或无效响应头返回 null', () {
      expect(SubscriptionUserInfo.parse(null), isNull);
      expect(SubscriptionUserInfo.parse(''), isNull);
      expect(SubscriptionUserInfo.parse('foo=bar'), isNull);
    });

    test('Profile 元数据往返保留 userInfo', () {
      const info = SubscriptionUserInfo(
        upload: 100,
        download: 200,
        total: 1000,
        expire: 1798761600,
      );
      final profile = Profile(
        id: 'p1',
        name: '测试订阅',
        type: 'url',
        url: 'https://example.com/sub',
        dirPath: '/tmp/p1',
        updatedAt: DateTime(2026, 12, 1),
        userInfo: info,
      );
      final restored = Profile.fromMeta('/tmp/p1', profile.toMeta());
      expect(restored.userInfo?.total, 1000);
      expect(restored.userInfo?.remaining, 700);
    });

    testWidgets('SubscriptionQuotaBar 展示剩余流量与进度条', (tester) async {
      const info = SubscriptionUserInfo(
        upload: 1073741824,
        download: 1073741824,
        total: 10737418240,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: SubscriptionQuotaBar(userInfo: info),
            ),
          ),
        ),
      );
      expect(find.textContaining('剩余 8.0 GB'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });
  });

  group('可插拔彩蛋系统', () {
    tearDown(EasterEggRegistry.reset);

    testWidgets('连续点击 14 下触发巨大的「囧」与「啊啊啊啊啊！！！」弹窗', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: EasterEggSlot(
                slot: EasterEggRegistry.slotAboutLogo,
                child: SizedBox(
                  key: Key('logo'),
                  width: 68,
                  height: 68,
                ),
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 13; i++) {
        await tester.tap(find.byKey(const Key('logo')));
      }
      await tester.pump();
      expect(find.text('囧'), findsNothing);

      await tester.tap(find.byKey(const Key('logo')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      expect(find.text('囧'), findsOneWidget);
      expect(find.text('啊啊啊啊啊！！！'), findsOneWidget);
    });

    testWidgets('清空注册表后槽位不触发彩蛋', (tester) async {
      EasterEggRegistry.registerAll(const []);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: EasterEggSlot(
                slot: EasterEggRegistry.slotAboutLogo,
                child: SizedBox(key: Key('logo'), width: 68, height: 68),
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 15; i++) {
        await tester.tap(find.byKey(const Key('logo')));
      }
      await tester.pumpAndSettle();
      expect(find.text('囧'), findsNothing);
    });
  });
}
