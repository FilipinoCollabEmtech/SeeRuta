import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

enum LocationStatus {
  
  off,

  
  starting,

  
  active,

  
  serviceDisabled,

  
  denied,

  
  deniedForever,

  
  error,
}




class LocationService extends ChangeNotifier {
  
  static const Duration _slowFixDelay = Duration(seconds: 15);

  LocationStatus _status = LocationStatus.off;
  LatLng? _position;
  double? _accuracyMeters;
  double? _heading;
  bool _approximate = false;
  bool _searchingSlow = false;
  bool _hasCompass = false;

  StreamSubscription<Position>? _positionSub;
  StreamSubscription<CompassEvent>? _compassSub;
  Timer? _slowTimer;

  static const _fixTtl = Duration(seconds: 30);
  DateTime? _fixAt;

  LocationStatus get status => _status;

  
  LatLng? get position {
    final at = _fixAt;
    if (_position == null || at == null) return null;
    if (DateTime.now().difference(at) > _fixTtl) return null;
    return _position;
  }

  
  double? get accuracyMeters => _accuracyMeters;

  
  
  
  
  double? get heading => _heading;

  
  
  bool get approximate => _approximate;

  
  bool get searchingSlow => _searchingSlow;

  bool get isEnabled =>
      _status == LocationStatus.starting || _status == LocationStatus.active;

  
  
  
  LocationSettings _settings() {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return AndroidSettings(
          accuracy: LocationAccuracy.best,
          distanceFilter: 1,
          intervalDuration: const Duration(seconds: 1),
          forceLocationManager: true,
        );
      case TargetPlatform.iOS:
        return AppleSettings(
          accuracy: LocationAccuracy.best,
          activityType: ActivityType.otherNavigation,
          distanceFilter: 1,
          pauseLocationUpdatesAutomatically: false,
        );
      default:
        return const LocationSettings(
          accuracy: LocationAccuracy.best,
          distanceFilter: 1,
        );
    }
  }

  Future<void> enable() async {
    if (isEnabled) return;
    _setStatus(LocationStatus.starting);

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _setStatus(LocationStatus.serviceDisabled);
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      
      if (_status != LocationStatus.starting) return;

      if (permission == LocationPermission.deniedForever) {
        _setStatus(LocationStatus.deniedForever);
        return;
      }
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        _setStatus(LocationStatus.denied);
        return;
      }

      
      try {
        _approximate = await Geolocator.getLocationAccuracy() ==
            LocationAccuracyStatus.reduced;
      } catch (_) {
        _approximate = false;
      }

      
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null && _status == LocationStatus.starting) {
          _applyPosition(last);
        }
      } catch (_) {
        
      }

      if (_status != LocationStatus.starting) return;

      _positionSub = Geolocator.getPositionStream(
        locationSettings: _settings(),
      ).listen(
        _applyPosition,
        onError: (Object error) {
          debugPrint('Location stream error: $error');
          _stopStreams();
          _position = null;
          _accuracyMeters = null;
          _setStatus(LocationStatus.error);
        },
      );

      
      
      final compassEvents = FlutterCompass.events;
      if (compassEvents != null) {
        _hasCompass = true;
        _compassSub = compassEvents.listen(
          (event) {
            final value = event.heading;
            if (value != null) _applyHeading(value);
          },
          onError: (Object _) {},
        );
      }

      if (_position == null) {
        _slowTimer = Timer(_slowFixDelay, () {
          if (_position == null && _status == LocationStatus.active) {
            _searchingSlow = true;
            notifyListeners();
          }
        });
      }

      _setStatus(LocationStatus.active);
    } catch (error, stackTrace) {
      debugPrint('Failed to start location: $error');
      debugPrintStack(stackTrace: stackTrace);
      _setStatus(LocationStatus.error);
    }
  }

  /// Resumes tracking at app launch without asking anything: only when the
  /// device location switch is on and the permission was already granted in
  /// an earlier session. Returns whether the stream actually started.
  Future<bool> restore() async {
    if (isEnabled) return true;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return false;
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return false;
      }
    } catch (error) {
      debugPrint('Location restore check failed: $error');
      return false;
    }
    await enable();
    return isEnabled;
  }

  void disable() {
    _stopStreams();
    _position = null;
    _fixAt = null;
    _accuracyMeters = null;
    _heading = null;
    _approximate = false;
    _searchingSlow = false;
    _hasCompass = false;
    _setStatus(LocationStatus.off);
  }

  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  bool isValidFix(Position p) {
    if (p.isMocked) return false;
    if (DateTime.now().difference(p.timestamp) > _fixTtl) return false;
    return true;
  }

  void _applyPosition(Position p) {
    if (!isValidFix(p)) return;
    _position = LatLng(p.latitude, p.longitude);
    _accuracyMeters = p.hasAccuracy ? p.accuracy : null;
    _fixAt = DateTime.now();
    _searchingSlow = false;
    _slowTimer?.cancel();
    _slowTimer = null;

    
    if (!_hasCompass && p.hasHeading && p.speed > 1 && p.heading >= 0) {
      _applyHeading(p.heading);
    }
    notifyListeners();
  }

  void _applyHeading(double raw) {
    final wrapped = raw % 360; 
    final current = _heading;
    if (current == null) {
      _heading = wrapped;
      notifyListeners();
      return;
    }
    
    final delta = ((wrapped - (current % 360) + 540) % 360) - 180;
    if (delta.abs() < 2) return; 
    _heading = current + delta;
    notifyListeners();
  }

  void _stopStreams() {
    _positionSub?.cancel();
    _positionSub = null;
    _compassSub?.cancel();
    _compassSub = null;
    _slowTimer?.cancel();
    _slowTimer = null;
  }

  void _setStatus(LocationStatus value) {
    _status = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _stopStreams();
    super.dispose();
  }
}
