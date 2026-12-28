import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 0.2.4 彩蛋（Android & Windows）：将控件圆角调到 8 或 24 时触发。
///
/// 使用纯 Flutter [CustomPainter] 绘制黄色背心火柴人（不依赖图片资源），
/// 背景色 `#1EA1E5`，底部文字按精确时间轴在同一直线上跳动。
class MambaEasterEgg {
  MambaEasterEgg._();

  static const Color backgroundColor = Color(0xFF1EA1E5);
  static bool _showing = false;

  static bool shouldTriggerForRadius(int radius) => radius == 8 || radius == 24;

  static Future<void> show(BuildContext context) async {
    if (_showing || !context.mounted) return;
    _showing = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => const _MambaDialog(),
      );
    } finally {
      _showing = false;
    }
  }
}

class _WordCue {
  const _WordCue(this.text, this.startSec, this.endSec);

  final String text;
  final double startSec;
  final double endSec;
}

class _MambaDialog extends StatefulWidget {
  const _MambaDialog();

  @override
  State<_MambaDialog> createState() => _MambaDialogState();
}

class _MambaDialogState extends State<_MambaDialog>
    with SingleTickerProviderStateMixin {
  static const double _totalSec = 1.3;
  static const List<_WordCue> _cues = [
    _WordCue('MAN!', 0.0, 0.5),
    _WordCue('WHAT', 0.7, 0.8),
    _WordCue('CAN', 0.81, 0.9),
    _WordCue('I', 0.91, 1.0),
    _WordCue('SAY?', 1.01, 1.3),
  ];

  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: MambaEasterEgg.backgroundColor,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.topRight,
                child: IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  color: Colors.white,
                  icon: const Icon(Icons.close),
                ),
              ),
              const SizedBox(
                width: 220,
                height: 220,
                child: CustomPaint(painter: _YellowJerseyStickmanPainter()),
              ),
              const SizedBox(height: 18),
              AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final t = _controller.value * _totalSec;
                  return FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        for (var i = 0; i < _cues.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          _buildWord(_cues[i], t),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWord(_WordCue cue, double currentSec) {
    double bounce = 0;
    double scale = 1;
    if (currentSec >= cue.startSec && currentSec <= cue.endSec) {
      final span = cue.endSec - cue.startSec;
      final local = span <= 0 ? 0.0 : (currentSec - cue.startSec) / span;
      final arc = math.sin(local * math.pi);
      bounce = -20.0 * arc;
      scale = 1.0 + 0.16 * arc;
    }
    return Transform.translate(
      offset: Offset(0, bounce),
      child: Transform.scale(
        scale: scale,
        child: Text(
          cue.text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 28,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.8,
          ),
        ),
      ),
    );
  }
}

/// 复刻参考图：圆形棕色头部、白色圆领间隙、黄色 V 领篮球背心与白色镶边。
class _YellowJerseyStickmanPainter extends CustomPainter {
  const _YellowJerseyStickmanPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.5;

    final skinPaint = Paint()
      ..color = const Color(0xFFC89666)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final jerseyPaint = Paint()
      ..color = const Color(0xFFFFEF40)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final whitePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final whiteStroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.032
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    // 底部圆肩 / 身体白色背景轮廓，形成参考图中的干净白边层次。
    final shoulderTop = h * 0.66;
    final shoulderBottom = h * 0.99;

    // 左右手臂（圆弧肩部向下延伸）
    final bodyPath = Path()
      ..moveTo(w * 0.03, shoulderBottom)
      ..quadraticBezierTo(w * 0.03, h * 0.68, w * 0.30, shoulderTop)
      ..lineTo(w * 0.70, shoulderTop)
      ..quadraticBezierTo(w * 0.97, h * 0.68, w * 0.97, shoulderBottom)
      ..close();
    canvas.drawPath(bodyPath, skinPaint);

    // 黄色无袖篮球背心主体
    final jerseyPath = Path()
      ..moveTo(w * 0.17, shoulderBottom)
      ..lineTo(w * 0.18, h * 0.70)
      ..lineTo(w * 0.33, shoulderTop)
      ..lineTo(w * 0.67, shoulderTop)
      ..lineTo(w * 0.82, h * 0.70)
      ..lineTo(w * 0.83, shoulderBottom)
      ..close();
    canvas.drawPath(jerseyPath, jerseyPaint);

    // V 领内部颈部肤色三角形
    final neckPath = Path()
      ..moveTo(w * 0.33, shoulderTop)
      ..lineTo(cx, h * 0.86)
      ..lineTo(w * 0.67, shoulderTop)
      ..close();
    canvas.drawPath(neckPath, skinPaint);

    // V 领白色镶边
    final vTrim = Path()
      ..moveTo(w * 0.33, shoulderTop)
      ..lineTo(cx, h * 0.86)
      ..lineTo(w * 0.67, shoulderTop);
    canvas.drawPath(vTrim, whiteStroke);

    // 左右袖口白色镶边
    final leftArmTrim = Path()
      ..moveTo(w * 0.185, h * 0.70)
      ..lineTo(w * 0.175, shoulderBottom);
    final rightArmTrim = Path()
      ..moveTo(w * 0.815, h * 0.70)
      ..lineTo(w * 0.825, shoulderBottom);
    canvas.drawPath(leftArmTrim, whiteStroke);
    canvas.drawPath(rightArmTrim, whiteStroke);

    // 头部下方的白色弧形领口间距
    final headCenter = Offset(cx, h * 0.35);
    final headRadius = w * 0.295;
    canvas.drawCircle(headCenter, headRadius + w * 0.032, whitePaint);
    // 圆形头部
    canvas.drawCircle(headCenter, headRadius, skinPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
