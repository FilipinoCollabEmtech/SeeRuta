import 'dart:math' as math;

import 'package:latlong2/latlong.dart';










const kNameKeys = ['psgc_name', 'name', 'brgy', 'ADM4_EN'];



const kKeyKeys = ['ADM4_PCODE', 'psgc_code', 'code', 'psgc', 'ADM4_REF'];



const kCityKeys = ['ADM3_EN', 'city', 'municipality'];


String? firstString(dynamic props, List<String> keys) {
  if (props is! Map) return null;
  for (final key in keys) {
    final value = props[key];
    if (value == null) continue;
    final text = value.toString().trim();
    if (text.isEmpty || text == 'null' || text == 'NULL' || text == 'None') {
      continue;
    }
    return text;
  }
  return null;
}



LatLng? toLatLng(dynamic position) {
  if (position is! List || position.length < 2) return null;
  final lng = position[0];
  final lat = position[1];
  if (lng is! num || lat is! num) return null;
  return LatLng(lat.toDouble(), lng.toDouble());
}



List<LatLng> ringToLatLng(dynamic ring) {
  final points = <LatLng>[];
  if (ring is! List) return points;
  for (final position in ring) {
    final point = toLatLng(position);
    if (point != null) points.add(point);
  }
  return points;
}




double ringAreaSqM(List<LatLng> ring) {
  if (ring.length < 3) return 0;
  final meanLat =
      ring.fold<double>(0, (sum, p) => sum + p.latitude) / ring.length;
  final mPerDegLat = 111320.0;
  final mPerDegLng = 111320.0 * math.cos(meanLat * math.pi / 180);

  double area = 0;
  for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    final xi = ring[i].longitude * mPerDegLng;
    final yi = ring[i].latitude * mPerDegLat;
    final xj = ring[j].longitude * mPerDegLng;
    final yj = ring[j].latitude * mPerDegLat;
    area += xj * yi - xi * yj;
  }
  return (area / 2).abs();
}









List<List<LatLng>> outerRingsOf(String? type, dynamic coordinates) {
  if (coordinates is! List || coordinates.isEmpty) return const [];

  final List<dynamic> polygons;
  switch (type) {
    case 'Polygon':
      polygons = [coordinates];
    case 'MultiPolygon':
      polygons = coordinates;
    default:
      return const [];
  }

  final rings = <List<LatLng>>[];
  for (final polygon in polygons) {
    if (polygon is! List || polygon.isEmpty) continue;
    final ring = ringToLatLng(polygon.first);
    if (ring.length >= 3) rings.add(ring);
  }

  rings.sort((a, b) => ringAreaSqM(b).compareTo(ringAreaSqM(a)));
  return rings;
}





bool containsInAny(List<List<LatLng>> parts, LatLng point) {
  for (final part in parts) {
    if (ringContains(part, point)) return true;
  }
  return false;
}


bool ringContains(List<LatLng> ring, LatLng point) {
  final n = ring.length;
  if (n < 3) return false;

  bool inside = false;
  for (int i = 0, j = n - 1; i < n; j = i++) {
    final pi = ring[i];
    final pj = ring[j];
    if ((pi.longitude > point.longitude) != (pj.longitude > point.longitude)) {
      final slope = (pj.latitude - pi.latitude) / (pj.longitude - pi.longitude);
      final crossing =
          point.latitude < slope * (point.longitude - pi.longitude) + pi.latitude;
      if (crossing != inside) inside = !inside;
    }
  }
  return inside;
}
