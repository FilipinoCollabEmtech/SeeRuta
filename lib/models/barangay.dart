import 'dart:math';

import 'package:latlong2/latlong.dart';

import '../services/geojson.dart' show containsInAny;


class LatLngBounds {
  final LatLng southwest;
  final LatLng northeast;

  const LatLngBounds(this.southwest, this.northeast);

  bool intersects(LatLngBounds other) {
    return southwest.latitude <= other.northeast.latitude &&
        northeast.latitude >= other.southwest.latitude &&
        southwest.longitude <= other.northeast.longitude &&
        northeast.longitude >= other.southwest.longitude;
  }
}







class Barangay {
  
  final String name;

  
  final String code;

  
  
  final String city;

  
  final List<List<LatLng>> parts;

  final bool seen;
  final DateTime? seenAt;
  final String? note;

  LatLngBounds? _boundsCache;

  Barangay({
    required this.name,
    required this.code,
    required this.city,
    required this.parts,
    this.seen = false,
    this.seenAt,
    this.note,
  });

  
  
  List<LatLng> get polygon => parts.isEmpty ? const <LatLng>[] : parts.first;

  Barangay copyWith({
    String? name,
    String? code,
    String? city,
    List<List<LatLng>>? parts,
    bool? seen,
    DateTime? seenAt,
    String? note,
  }) {
    return Barangay(
      name: name ?? this.name,
      code: code ?? this.code,
      city: city ?? this.city,
      parts: parts ?? this.parts,
      seen: seen ?? this.seen,
      seenAt: seenAt ?? this.seenAt,
      note: note ?? this.note,
    );
  }

  
  
  
  bool contains(LatLng point) => containsInAny(parts, point);

  
  LatLng get centroid => _ringCentroid(polygon);

  
  
  LatLngBounds get bounds {
    final cached = _boundsCache;
    if (cached != null) return cached;
    double minLat = 90, maxLat = -90, minLng = 180, maxLng = -180;
    for (final part in parts) {
      for (final p in part) {
        minLat = minLat < p.latitude ? minLat : p.latitude;
        maxLat = maxLat > p.latitude ? maxLat : p.latitude;
        minLng = minLng < p.longitude ? minLng : p.longitude;
        maxLng = maxLng > p.longitude ? maxLng : p.longitude;
      }
    }
    final computed = LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng));
    _boundsCache = computed;
    return computed;
  }

  static LatLng _ringCentroid(List<LatLng> ring) {
    if (ring.isEmpty) return const LatLng(0, 0);
    double lat = 0, lng = 0;
    for (final p in ring) {
      lat += p.latitude;
      lng += p.longitude;
    }
    return LatLng(lat / ring.length, lng / ring.length);
  }
}


class RoutePlan {
  final List<LatLng> waypoints;

  RoutePlan({this.waypoints = const []});

  LatLngBounds? _boundsCache;

  RoutePlan copyWith({List<LatLng>? waypoints}) {
    return RoutePlan(waypoints: waypoints ?? this.waypoints);
  }

  
  
  bool passesThrough(Barangay barangay, {double sampleMeters = 50}) {
    if (waypoints.length < 2) return false;

    
    final routeBounds = _bounds();
    final bBounds = barangay.bounds;
    if (!routeBounds.intersects(bBounds)) return false;

    
    for (final wp in waypoints) {
      if (barangay.contains(wp)) return true;
    }

    
    for (var i = 0; i < waypoints.length - 1; i++) {
      final a = waypoints[i];
      final b = waypoints[i + 1];
      final dist = _haversineMeters(a, b);
      final steps = (dist / sampleMeters).ceil();
      if (steps < 1) continue;
      for (var s = 1; s <= steps; s++) {
        final t = s / steps;
        final lat = a.latitude + (b.latitude - a.latitude) * t;
        final lng = a.longitude + (b.longitude - a.longitude) * t;
        if (barangay.contains(LatLng(lat, lng))) return true;
      }
    }
    return false;
  }

  LatLngBounds _bounds() {
    final cached = _boundsCache;
    if (cached != null) return cached;
    double minLat = 90, maxLat = -90, minLng = 180, maxLng = -180;
    for (final p in waypoints) {
      minLat = minLat < p.latitude ? minLat : p.latitude;
      maxLat = maxLat > p.latitude ? maxLat : p.latitude;
      minLng = minLng < p.longitude ? minLng : p.longitude;
      maxLng = maxLng > p.longitude ? maxLng : p.longitude;
    }
    final computed = LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng));
    _boundsCache = computed;
    return computed;
  }

  static double _haversineMeters(LatLng a, LatLng b) {
    const R = 6371000.0;
    final dLat = _rad(b.latitude - a.latitude);
    final dLng = _rad(b.longitude - a.longitude);
    final lat1 = _rad(a.latitude);
    final lat2 = _rad(b.latitude);
    final h = _hav(dLat) + cos(lat1) * cos(lat2) * _hav(dLng);
    return 2 * R * asin(sqrt(h));
  }

  static double _rad(double d) => d * pi / 180;
  static double _hav(double d) {
    final s = sin(d / 2);
    return s * s;
  }
}
