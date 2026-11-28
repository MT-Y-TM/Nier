import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/proxy_selection_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('代理组选择可以持久化并按配置读取', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await ProxySelectionStore.instance();

    await store.save('profile-a', '飞鸟云', '台湾01家宽');
    await store.save('profile-a', '自动选择', 'DIRECT');
    await store.save('profile-b', '飞鸟云', '新加坡01');

    expect(store.forProfile('profile-a'), {
      '飞鸟云': '台湾01家宽',
      '自动选择': 'DIRECT',
    });
    expect(store.forProfile('profile-b'), {'飞鸟云': '新加坡01'});
    expect(store.forProfile('missing'), isEmpty);

    // 重复写入同一选择不应出错
    await store.save('profile-a', '飞鸟云', '台湾01家宽');
    expect(store.forProfile('profile-a')['飞鸟云'], '台湾01家宽');
  });
}
