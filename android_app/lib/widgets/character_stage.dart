import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';

class CharacterStage extends StatefulWidget {
  final String gender;
  final double voiceLevel;
  final File? phoneImage;
  final bool inspectMode;

  const CharacterStage({
    super.key,
    required this.gender,
    this.voiceLevel = 0.0,
    this.phoneImage,
    this.inspectMode = false,
  });

  @override
  State<CharacterStage> createState() => _CharacterStageState();
}

class _CharacterStageState extends State<CharacterStage> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final asset = widget.gender == 'boy'
        ? 'assets/images/boy_companion.jpg'
        : 'assets/images/girl_companion.jpg';

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value * 2 * math.pi;
        final breathY = math.sin(t * 2) * 3.0;
        final swayX = math.sin(t) * 2.5;
        final isSpeaking = widget.voiceLevel > 0.04;
        final scalePulse = 1.0 + (isSpeaking ? widget.voiceLevel * 0.015 : 0.0);

        return Stack(
          fit: StackFit.expand,
          children: [
            Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.25),
                  radius: 1.1,
                  colors: [Color(0xFF141C42), Color(0xFF030612)],
                ),
              ),
            ),
            Transform.translate(
              offset: Offset(swayX, breathY),
              child: Transform.scale(
                scale: scalePulse,
                child: Image.asset(
                  asset,
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: double.infinity,
                  errorBuilder: (_, __, ___) => const Center(
                    child: Icon(Icons.person, size: 96, color: Colors.white54),
                  ),
                ),
              ),
            ),
            if (widget.phoneImage != null)
              AnimatedAlign(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                alignment: widget.inspectMode ? Alignment.center : const Alignment(-0.7, 0.2),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 350),
                  width: widget.inspectMode ? 170 : 74,
                  height: widget.inspectMode ? 240 : 110,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A0F23),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF38BDF8), width: 2.5),
                    boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 20)],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Image.file(widget.phoneImage!, fit: BoxFit.cover),
                ),
              ),
          ],
        );
      },
    );
  }
}
