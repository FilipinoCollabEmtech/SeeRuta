import 'package:latlong2/latlong.dart';






class Landmark {
  final String name;
  final LatLng point;
  final String category;
  final String code;
  final String barangay;
  final String address;

  const Landmark({
    required this.name,
    required this.point,
    this.category = '',
    this.code = '',
    this.barangay = '',
    this.address = '',
  });

  @override
  String toString() => 'Landmark($name, ${point.latitude}, ${point.longitude})';
}
