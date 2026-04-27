import 'dart:math' as math;
import 'package:flutter/material.dart';

class WaveText extends StatefulWidget {
  final String text;
  final TextStyle style;

  final double amplitude;  // px
  final double speed;      // wave speed
  final double phaseStep;  // per-char phase offset
  final TextAlign align;

  /// true: 계속 웨이브
  /// false: 등장할 때만 한 번 웨이브 → 마지막에 고정
  final bool loop;

  const WaveText({
    super.key,
    required this.text,
    required this.style,
    this.amplitude = 7,
    this.speed = 1.2,
    this.phaseStep = 0.55,
    this.align = TextAlign.center,
    this.loop = true,
  });

  @override
  State<WaveText> createState() => _WaveTextState();
}

class _WaveTextState extends State<WaveText> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

    if (widget.loop) {
      _c.repeat();
    } else {
      _c.forward(); // 한번만
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chars = widget.text.characters.toList();

    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        // loop=false면 마지막 프레임에서 멈추므로 value=1 근처가 됨
        final t = _c.value * math.pi * 2 * widget.speed;

        MainAxisAlignment mainAxisAlignment;
        switch (widget.align) {
          case TextAlign.left:
            mainAxisAlignment = MainAxisAlignment.start;
            break;
          case TextAlign.right:
            mainAxisAlignment = MainAxisAlignment.end;
            break;
          default:
            mainAxisAlignment = MainAxisAlignment.center;
        }

        return Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: mainAxisAlignment,
          children: List.generate(chars.length, (i) {
            final phase = i * widget.phaseStep;

            // ✅ loop=false면 웨이브가 끝난 뒤 0으로 고정
            final y = widget.loop ? math.sin(t + phase) * widget.amplitude : 0.0;

            return Transform.translate(
              offset: Offset(0, y),
              child: Text(chars[i], style: widget.style),
            );
          }),
        );
      },
    );
  }
}
