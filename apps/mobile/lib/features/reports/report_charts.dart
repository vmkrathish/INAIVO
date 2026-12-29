import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import '../../design/tokens.g.dart';

const chartSoft = Color(0xFF9CC459); // the lighter green of the app's top bar, beside the forest green

/// A line graph: one value per label. Tap a point to read it. Scrolls sideways when the labels would crowd.
class LineGraph extends StatefulWidget {
  final List<String> labels; final List<double> values; final String Function(double) format; final bool slanted;
  const LineGraph({super.key, required this.labels, required this.values, required this.format, this.slanted = false});
  @override State<LineGraph> createState() => _LineGraphState();
}

class _LineGraphState extends State<LineGraph> {
  int? _at;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final count = widget.values.length, width = math.max(box.maxWidth, count * 46.0 + (widget.slanted ? 100 : 48)), height = widget.slanted ? 290.0 : 230.0;
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: GestureDetector(
            onTapDown: (d) {
              if (count == 0) return;
              final at = count == 1 ? 0 : ((d.localPosition.dx - (widget.slanted ? 80 : 44)) / ((width - (widget.slanted ? 96 : 60)) / (count - 1))).round().clamp(0, count - 1);
              setState(() => _at = at);
            },
            child: Semantics(label: 'Line graph. ${[for (var i = 0; i < count; i++) '${widget.labels[i]}: ${widget.format(widget.values[i])}'].join(', ')}',
              child: CustomPaint(size: Size(width, height), painter: _LinePainter(widget.labels, widget.values, widget.format, _at != null && _at! < count ? _at : null, widget.slanted, MediaQuery.textScalerOf(context), DefaultTextStyle.of(context).style.fontFamily))),
          )),
        );
      });
}

class _LinePainter extends CustomPainter {
  final List<String> labels; final List<double> values; final String Function(double) format; final int? at; final bool slanted; final TextScaler scaler; final String? family;
  _LinePainter(this.labels, this.values, this.format, this.at, this.slanted, this.scaler, this.family);

  TextPainter _text(String t, {Color color = InaivoColors.inkMuted, double size = 10, FontWeight weight = FontWeight.w500, double max = 200}) =>
      TextPainter(text: TextSpan(text: t, style: TextStyle(fontFamily: family, color: color, fontSize: size, fontWeight: weight)), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1, ellipsis: '…')..layout(maxWidth: max);

  static String _short(double v) => v >= 100000 ? '${(v / 100000).toStringAsFixed(1)}L' : v >= 1000 ? '${(v / 1000).toStringAsFixed(1)}k' : v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

  @override
  void paint(Canvas canvas, Size size) {
    final left = slanted ? 80.0 : 44.0;
    const right = 16.0, top = 24.0;
    final bottom = size.height - (slanted ? 90 : 24);
    final peak = values.isEmpty ? 0.0 : values.reduce(math.max), scale = peak <= 0 ? 1.0 : peak;
    final grid = Paint()..color = InaivoColors.line..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = bottom - (bottom - top) * i / 4;
      canvas.drawLine(Offset(left, y), Offset(size.width - right, y), grid);
      final t = _text(_short(scale * i / 4));
      t.paint(canvas, Offset(left - t.width - 6, y - t.height / 2));
    }
    if (values.isEmpty) return;
    final step = values.length == 1 ? 0.0 : (size.width - left - right) / (values.length - 1);
    final points = [for (var i = 0; i < values.length; i++) Offset(values.length == 1 ? (size.width + left - right) / 2 : left + step * i, bottom - (bottom - top) * values[i] / scale)];
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) { line.lineTo(p.dx, p.dy); }
    final area = Path.from(line)..lineTo(points.last.dx, bottom)..lineTo(points.first.dx, bottom)..close();
    canvas.drawPath(area, Paint()..color = InaivoColors.forest.withValues(alpha: .10));
    canvas.drawPath(line, Paint()..color = InaivoColors.forest..strokeWidth = 2.5..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round);
    for (var i = 0; i < points.length; i++) {
      final on = i == at;
      canvas.drawCircle(points[i], on ? 6 : 4, Paint()..color = Colors.white);
      canvas.drawCircle(points[i], on ? 4.5 : 2.8, Paint()..color = InaivoColors.forest);
      final label = _text(labels[i], max: slanted ? 104 : 44);
      if (slanted) {
        canvas.save();
        canvas.translate(points[i].dx, bottom + 8);
        canvas.rotate(-math.pi / 4);
        label.paint(canvas, Offset(-label.width, 0));
        canvas.restore();
      } else {
        label.paint(canvas, Offset((points[i].dx - label.width / 2).clamp(0.0, size.width - label.width), bottom + 7));
      }
    }
    // the value of the tapped point, else of the highest one
    final show = at ?? values.indexOf(peak);
    if (peak > 0 || at != null) {
      final v = _text(format(values[show]), color: Colors.white, size: 11, weight: FontWeight.w700);
      final x = (points[show].dx - v.width / 2 - 6).clamp(0.0, size.width - v.width - 12), y = math.max(0.0, points[show].dy - v.height - 12);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, v.width + 12, v.height + 4), const Radius.circular(6)), Paint()..color = InaivoColors.forest);
      v.paint(canvas, Offset(x + 6, y + 2));
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => true;
}

/// One product as a bar: the name, the figure, and a bar made of one or two parts drawn against the largest value in the list.
class BarRow extends StatelessWidget {
  final String name, value; final String? note; final double first, second, max; final VoidCallback? onTap; final bool picked;
  const BarRow({super.key, required this.name, required this.value, required this.first, this.second = 0, required this.max, this.note, this.onTap, this.picked = false});
  @override
  Widget build(BuildContext context) => InkWell(onTap: onTap, borderRadius: BorderRadius.circular(8), child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        decoration: BoxDecoration(color: picked ? InaivoColors.forestTint : null, borderRadius: BorderRadius.circular(8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
            const SizedBox(width: 10),
            Flexible(child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
          ]),
          const SizedBox(height: 4),
          ClipRRect(borderRadius: BorderRadius.circular(99), child: SizedBox(height: 9, child: LayoutBuilder(builder: (c, box) {
            final k = max <= 0 ? 0.0 : box.maxWidth / max;
            return ColoredBox(color: InaivoColors.sunk, child: Row(children: [
              SizedBox(width: math.max(0, first) * k, height: 9, child: const ColoredBox(color: InaivoColors.forest)),
              SizedBox(width: math.max(0, second) * k, height: 9, child: const ColoredBox(color: chartSoft)),
            ]));
          }))),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(note!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5))),
        ]),
      ));
}

/// A headline figure.
class ReportStat extends StatelessWidget {
  final String label, value; final IconData icon;
  const ReportStat(this.label, this.value, this.icon, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: InaivoColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, size: 16, color: InaivoColors.forest), const SizedBox(width: 6), Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)))]),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: InaivoColors.ink))),
        ]),
      );
}

/// Tiles two to a row on a phone, four on a wide screen.
class ReportStats extends StatelessWidget {
  final List<ReportStat> tiles;
  const ReportStats(this.tiles, {super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (c, box) {
        final per = box.maxWidth >= 640 ? 4 : 2, w = (box.maxWidth - 8 * (per - 1)) / per;
        return Wrap(spacing: 8, runSpacing: 8, children: [for (final t in tiles) SizedBox(width: w, child: t)]);
      });
}

/// A row of small choice buttons that scrolls sideways.
class FilterChips extends StatelessWidget {
  final List<(String, bool, VoidCallback)> items;
  const FilterChips(this.items, {super.key});
  @override
  Widget build(BuildContext context) => SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
        for (final (label, on, tap) in items) Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(label), selected: on, showCheckmark: false, selectedColor: InaivoColors.forest,
          labelStyle: TextStyle(color: on ? Colors.white : InaivoColors.ink, fontWeight: FontWeight.w600), onSelected: (_) => tap())),
      ]));
}
