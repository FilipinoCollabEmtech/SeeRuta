import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show Distance, LatLng, LengthUnit;





const List<LatLng> kCebuOutline = [
  LatLng(11.2926, 123.6156),
  LatLng(11.3569, 123.6818),
  LatLng(11.3600, 123.8308),
  LatLng(11.3600, 124.0405),
  LatLng(11.3247, 124.1619),
  LatLng(11.2014, 124.1950),
  LatLng(10.9598, 124.1950),
  LatLng(10.6913, 124.1950),
  LatLng(10.4224, 124.1950),
  LatLng(10.2341, 124.1950),
  LatLng(10.1103, 124.1232),
  LatLng(10.0457, 123.9853),
  LatLng(10.0080, 123.8639),
  LatLng(9.9110, 123.7756),
  LatLng(9.7224, 123.7370),
  LatLng(9.5337, 123.6984),
  LatLng(9.4000, 123.6266),
  LatLng(9.4000, 123.5163),
  LatLng(9.4000, 123.3508),
  LatLng(9.4000, 123.2800),
  LatLng(9.4635, 123.2800),
  LatLng(9.6415, 123.2800),
  LatLng(9.8302, 123.2800),
  LatLng(10.0349, 123.2800),
  LatLng(10.2341, 123.3673),
  LatLng(10.4224, 123.4611),
  LatLng(10.6106, 123.5328),
  LatLng(10.7987, 123.5549),
  LatLng(10.9867, 123.5328),
  LatLng(11.1745, 123.5384),
  LatLng(11.2550, 123.5770),
];


const LatLng kCebuHome = LatLng(10.3157, 123.8854);


const Color kOutsideColor = Color(0xFFE6E8EB);


const double kEdgeBlur = 16;



Offset _toScreen(MapCamera camera, LatLng p) {
  final dynamic o = camera.getOffsetFromOrigin(p);
  if (o is Offset) return o;
  return Offset((o.x as num).toDouble(), (o.y as num).toDouble());
}




List<Offset> _outlineFromMapCenter(MapCamera camera) {
  final c = _toScreen(camera, camera.center);
  return [for (final p in kCebuOutline) _toScreen(camera, p) - c];
}




List<Offset> _placeOnScreen(List<Offset> fromCenter, Size size, double rad) {
  final c = size.center(Offset.zero);
  final cosA = math.cos(rad);
  final sinA = math.sin(rad);
  return [
    for (final r in fromCenter)
      Offset(
        c.dx + r.dx * cosA - r.dy * sinA,
        c.dy + r.dx * sinA + r.dy * cosA,
      ),
  ];
}


Rect _outlineScreenRect(MapCamera camera, Size size) {
  final pts = _placeOnScreen(
    _outlineFromMapCenter(camera),
    size,
    camera.rotationRad,
  );
  var minX = double.infinity, minY = double.infinity;
  var maxX = -double.infinity, maxY = -double.infinity;
  for (final p in pts) {
    minX = math.min(minX, p.dx);
    minY = math.min(minY, p.dy);
    maxX = math.max(maxX, p.dx);
    maxY = math.max(maxY, p.dy);
  }
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}



class CebuOutsideLayer extends StatelessWidget {
  const CebuOutsideLayer({super.key});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final points = _outlineFromMapCenter(camera);
    return IgnorePointer(
      child: SizedBox.expand(
        child: CustomPaint(
          painter: _OutsidePainter(points, camera.rotationRad),
        ),
      ),
    );
  }
}

class _OutsidePainter extends CustomPainter {
  _OutsidePainter(this.rawPoints, this.rotationRad);

  
  final List<Offset> rawPoints;

  
  final double rotationRad;

  
  Path _smoothPath(List<Offset> points) {
    final n = points.length;
    Offset mid(int a, int b) => (points[a % n] + points[b % n]) / 2;
    final start = mid(n - 1, 0);
    final path = Path()..moveTo(start.dx, start.dy);
    for (var i = 0; i < n; i++) {
      final c = points[i];
      final m = mid(i, i + 1);
      path.quadraticBezierTo(c.dx, c.dy, m.dx, m.dy);
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final viewport = Offset.zero & size;
    final fade = kEdgeBlur * 3;

    
    
    final points = _placeOnScreen(rawPoints, size, rotationRad);

    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (final p in points) {
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
      maxX = math.max(maxX, p.dx);
      maxY = math.max(maxY, p.dy);
    }
    final bounds = Rect.fromLTRB(minX, minY, maxX, maxY);

    final gray = Paint()..color = kOutsideColor;

    
    if (!bounds.inflate(fade).overlaps(viewport)) {
      canvas.drawRect(viewport, gray);
      return;
    }

    final path = _smoothPath(points);

    
    final probe = viewport.inflate(fade);
    var allInside = true;
    for (var i = 0; i <= 6 && allInside; i++) {
      for (var j = 0; j <= 6; j++) {
        final p = Offset(
          probe.left + probe.width * i / 6,
          probe.top + probe.height * j / 6,
        );
        if (!path.contains(p)) {
          allInside = false;
          break;
        }
      }
    }
    if (allInside) return;

    
    final layerRect = viewport.inflate(1);
    canvas.saveLayer(layerRect, Paint());
    canvas.drawRect(layerRect, gray);
    canvas.drawPath(
      path,
      Paint()
        ..blendMode = BlendMode.clear
        ..isAntiAlias = true
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, kEdgeBlur),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OutsidePainter old) =>
      old.rotationRad != rotationRad || !listEquals(old.rawPoints, rawPoints);
}



class CebuDirectionArrow extends StatelessWidget {
  const CebuDirectionArrow({
    super.key,
    required this.onTap,
    this.padding = const EdgeInsets.all(16),
  });

  final VoidCallback onTap;

  
  
  final EdgeInsets padding;

  static const double _w = 88;
  static const double _h = 70;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final scheme = Theme.of(context).colorScheme;

    return SizedBox.expand(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final viewport = Offset.zero & size;
          final rect = _outlineScreenRect(camera, size);

          if (rect.overlaps(viewport)) return const SizedBox.shrink();

          final c = viewport.center;
          final d = rect.center - c;

          final inner = Rect.fromLTRB(
            padding.left + _w / 2,
            padding.top + _h / 2,
            size.width - padding.right - _w / 2,
            size.height - padding.bottom - _h / 2,
          );
          if (inner.width <= 0 || inner.height <= 0) {
            return const SizedBox.shrink();
          }

          var t = double.infinity;
          if (d.dx > 0) t = math.min(t, (inner.right - c.dx) / d.dx);
          if (d.dx < 0) t = math.min(t, (inner.left - c.dx) / d.dx);
          if (d.dy > 0) t = math.min(t, (inner.bottom - c.dy) / d.dy);
          if (d.dy < 0) t = math.min(t, (inner.top - c.dy) / d.dy);
          final pos = c + d * t;

          final km = const Distance()
              .as(LengthUnit.Kilometer, camera.center, kCebuHome)
              .round();

          return Stack(
            children: [
              Positioned(
                left: pos.dx - _w / 2,
                top: pos.dy - _h / 2,
                width: _w,
                height: _h,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: scheme.surfaceContainerHigh,
                          boxShadow: const [
                            BoxShadow(
                              blurRadius: 4,
                              offset: Offset(0, 2),
                              color: Colors.black26,
                            ),
                          ],
                        ),
                        child: Transform.rotate(
                          angle: math.atan2(d.dy, d.dx) + math.pi / 2,
                          child: Icon(
                            Icons.keyboard_double_arrow_up,
                            color: scheme.primary,
                            size: 30,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Cebu · $km km',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                          shadows: const [
                            Shadow(blurRadius: 3, color: Colors.white),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
