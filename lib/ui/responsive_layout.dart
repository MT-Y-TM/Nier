import 'package:material_ui/material_ui.dart';

/// 与 LocalSend 类似的窗口宽度断点：
/// - < 700：手机布局（底部导航）
/// - 700~800：平板/窄桌面（NavigationRail 收起）
/// - >= 800：宽屏桌面（NavigationRail 展开）
class NierSizingInformation {
  const NierSizingInformation(this.width);

  final double width;

  bool get isMobile => width < 700;
  bool get isTabletOrDesktop => width >= 700;
  bool get isDesktop => width >= 800;
}

class NierResponsiveBuilder extends StatelessWidget {
  const NierResponsiveBuilder({required this.builder, super.key});

  final Widget Function(NierSizingInformation sizing) builder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) =>
          builder(NierSizingInformation(constraints.maxWidth)),
    );
  }
}
