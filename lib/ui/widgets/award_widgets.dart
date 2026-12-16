// Fork only (prototype). Award seal (two laurel branches around the award)
// and the gold award line, shared by the Home card, drawer and title page.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/models/aggregated_item.dart';
import '../../data/services/premios/premios_service.dart';

const kAwardGold = Color(0xFFE6C66E);
const kAwardGoldSoft = Color(0xFFD8C48F);

/// Rebuilds when awards arrive and hands the item's entry (or null) to [builder].
class AwardsListener extends StatelessWidget {
  final Widget Function(BuildContext, TitleAwards?) builder;
  final TitleAwards? Function() read;
  const AwardsListener({super.key, required this.read, required this.builder});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: PremiosService.instance,
    builder: (context, _) => builder(context, read()),
  );
}

class _LaurelPainter extends CustomPainter {
  final bool mirror;
  const _LaurelPainter(this.mirror);

  @override
  void paint(Canvas canvas, Size size) {
    // Geometry from the TV's SVG: viewBox 8..60 x 8..112, arc centre (60,60) r 40.
    canvas.save();
    if (mirror) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    canvas.scale(size.width / 52, size.height / 104);
    canvas.translate(-8, -8);
    final paint = Paint()..color = const Color(0xFFD9B45A);
    final stem = Paint()
      ..color = const Color(0xFFD9B45A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    const cx = 60.0, cy = 60.0, r = 40.0;
    canvas.drawArc(Rect.fromCircle(center: const Offset(cx, cy), radius: r),
        -255 * math.pi / 180, 150 * math.pi / 180, false, stem);
    final leaf = Path()
      ..moveTo(0, -10)
      ..cubicTo(4.2, -4, 4.2, 4, 0, 10)
      ..cubicTo(-4.2, 4, -4.2, -4, 0, -10)
      ..close();
    for (var i = 0; i < 7; i++) {
      final deg = 248 - i * 21.0;
      final a = deg * math.pi / 180;
      final x = cx + r * math.cos(a), y = cy - r * math.sin(a);
      final tang = -(deg - 90);
      for (final (side, off) in [(1.0, -38.0), (-1.0, 38.0)]) {
        final ox = x + side * 7 * math.cos(a), oy = y - side * 7 * math.sin(a);
        canvas.save();
        canvas.translate(ox, oy);
        canvas.rotate((tang + off) * math.pi / 180);
        canvas.drawPath(leaf, paint);
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LaurelPainter old) => old.mirror != mirror;
}

class AwardSeal extends StatelessWidget {
  final TitleAwards awards;
  final double scale;
  const AwardSeal({super.key, required this.awards, this.scale = 1});

  @override
  Widget build(BuildContext context) {
    final seal = awards.seal ?? AwardSealText('', awards.card, '');
    final s = scale;
    final shadow = [const Shadow(color: Colors.black54, blurRadius: 6)];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(size: Size(26 * s, 52 * s), painter: const _LaurelPainter(false)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 8 * s),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (seal.top.isNotEmpty)
                Text(seal.top, style: TextStyle(color: kAwardGoldSoft, fontSize: 10.5 * s, fontWeight: FontWeight.w700, letterSpacing: 2 * s, shadows: shadow)),
              Text(seal.main, style: TextStyle(color: kAwardGold, fontSize: 20 * s, fontWeight: FontWeight.w800, height: 1.1, shadows: shadow)),
              if (seal.sub.isNotEmpty)
                Text(seal.sub, style: TextStyle(color: kAwardGoldSoft, fontSize: 9.5 * s, fontWeight: FontWeight.w700, letterSpacing: 1.6 * s, shadows: shadow)),
            ],
          ),
        ),
        CustomPaint(size: Size(26 * s, 52 * s), painter: const _LaurelPainter(true)),
      ],
    );
  }
}

/// One gold line with a small trophy, e.g. "Vencedor de 5 Oscars".
class AwardLine extends StatelessWidget {
  final String text;
  final double fontSize;
  final FontWeight weight;
  const AwardLine(this.text, {super.key, this.fontSize = 13, this.weight = FontWeight.w600});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.emoji_events_rounded, size: fontSize * 1.15, color: kAwardGold),
      SizedBox(width: fontSize * 0.35),
      Flexible(
        child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: kAwardGold, fontSize: fontSize, fontWeight: weight)),
      ),
    ],
  );
}

/// Seal for the top of the title page; nothing when the title has no awards.
class TitleAwardSeal extends StatelessWidget {
  final AggregatedItem item;
  const TitleAwardSeal({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    PremiosService.instance.request([item]);
    return AwardsListener(
      read: () => PremiosService.instance.awardsFor(item),
      builder: (context, a) => a == null
          ? const SizedBox.shrink()
          : Padding(padding: const EdgeInsets.only(bottom: 10), child: AwardSeal(awards: a, scale: 1.15)),
    );
  }
}

/// "Prêmios" block on the title page: the summary line and one card per ceremony.
class TitleAwardsBlock extends StatefulWidget {
  final AggregatedItem item;
  const TitleAwardsBlock({super.key, required this.item});

  @override
  State<TitleAwardsBlock> createState() => _TitleAwardsBlockState();
}

class _TitleAwardsBlockState extends State<TitleAwardsBlock> {
  late Future<TitleAwards?> _future = PremiosService.instance.full(widget.item);

  @override
  void didUpdateWidget(covariant TitleAwardsBlock old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id) _future = PremiosService.instance.full(widget.item);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<TitleAwards?>(
    future: _future,
    builder: (context, snap) {
      final a = snap.data;
      if (a == null || a.groups.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AwardLine(a.line1, fontSize: 16, weight: FontWeight.w700),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final g in a.groups.take(6))
                  Container(
                    width: 300,
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: kAwardGold.withValues(alpha: 0.18)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Expanded(child: Text(g.ceremony, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800))),
                          if (g.year != null) Text('${g.year}', style: const TextStyle(color: Colors.white54, fontSize: 13)),
                        ]),
                        const SizedBox(height: 6),
                        for (final w in g.awards.where((x) => x.won).take(6))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1.5),
                            child: AwardLine(w.name, fontSize: 13.5),
                          ),
                        for (final n in g.awards.where((x) => !x.won).take(4))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1.5),
                            child: Row(children: [
                              const SizedBox(width: 3),
                              Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white54, width: 1.5))),
                              const SizedBox(width: 9),
                              Flexible(child: Text(n.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 13.5))),
                              const SizedBox(width: 6),
                              const Text('INDICAÇÃO', style: TextStyle(color: Colors.white38, fontSize: 10, letterSpacing: 1.2)),
                            ]),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
