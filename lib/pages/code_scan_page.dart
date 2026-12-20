import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show DeviceOrientation;


import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart'
    hide TextLine;
import 'package:permission_handler/permission_handler.dart';

import '../models/route.dart';
import '../services/camera_roi.dart';
import '../services/ppocr_ocr.dart';
import '../services/ocr_settings.dart';
import '../services/route_accumulator.dart';
import '../services/route_database.dart';
import '../services/route_focus.dart';
import '../services/route_matcher.dart';
import '../services/route_loader.dart';
import '../services/text_lines.dart';







class CodeScanPage extends StatefulWidget {
  const CodeScanPage({super.key});

  @override
  State<CodeScanPage> createState() => _CodeScanPageState();
}



class _Seen {
  const _Seen({
    required this.box,
    required this.text,
    required this.confidence,
  });

  final Rect box;
  final String text;
  final double? confidence;
}


class _Idea {
  const _Idea(this.route, this.score);

  final JeepneyRoute route;
  final int score;
}

class _CodeScanPageState extends State<CodeScanPage>
    with SingleTickerProviderStateMixin {
  CameraController? _camera;
  final TextRecognizer _recognizer = TextRecognizer();
  final PpOcrRecognizer _ppocr = PpOcrRecognizer();
  List<JeepneyRoute> _routes = const [];
  JeepneyRoute? _matched;
  List<_Idea> _ideas = const [];
  String? _recognizedText;
  List<_Seen> _seen = const [];

  
  
  
  RouteMatcher? _matcher;
  final RouteAccumulator _accum = RouteAccumulator();

  
  
  Accumulation _acc = const Accumulation();

  
  bool _announcing = false;

  
  String? _ppText;
  double? _ppConfidence;

  
  
  Size _frameSize = Size.zero;

  bool _scanning = false;
  bool _busy = false;
  String? _status;
  String? _ocrError;
  DateTime _lastScan = DateTime.fromMillisecondsSinceEpoch(0);
  List<Map<String, dynamic>> _fareRules = const [];

  
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();

  @override
  void initState() {
    super.initState();
    _loadRoutes();
    _initCamera();
    OcrSettings.engine.addListener(_onEngineChanged);
  }

  
  
  void _onEngineChanged() {
    if (!mounted) return;
    setState(() {
      _seen = const [];
      _ppText = null;
      _ppConfidence = null;
      _recognizedText = null;
      _ideas = const [];
      _matched = null;
      _accum.reset();
      _acc = const Accumulation();
      _announcing = false;
      _ocrError = null;
      _status = 'Engine: ${OcrSettings.engine.value.label}';
    });
  }

  Future<void> _loadRoutes() async {
    try {
      final routes = await RouteLoader.load();
      final fares = await RouteDatabase.loadFareRules();
      if (!mounted) return;
      setState(() {
        _routes = routes;
        _fareRules = fares;
      });
    } catch (e) {
      if (!mounted) return;
      if (mounted) setState(() => _status = 'Failed to load routes: $e');
    }

    
    
    try {
      final matcher = await RouteMatcher.load();
      if (!mounted) return;
      setState(() => _matcher = matcher);
    } catch (_) {
      
    }
  }

  Future<void> _initCamera() async {
    try {
      
      
      final status = await Permission.camera.request();
      if (!status.isGranted) {
        if (!mounted) return;
        if (mounted) setState(() => _status = 'Camera permission is needed to scan.');
        return;
      }
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) setState(() => _status = 'No camera available.');
        return;
      }
      
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      _camera = CameraController(
        back,
        ResolutionPreset.medium,
        enableAudio: false,
        
        
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await _camera!.initialize();
      if (!mounted) return;
      setState(() => _status = 'Point camera at a jeepney code.');
      _startScanning();
    } catch (e) {
      if (!mounted) return;
      if (mounted) setState(() => _status = 'Camera error: $e');
    }
  }

  void _startScanning() {
    if (_camera == null || !_camera!.value.isInitialized) return;
    _scanning = true;
    _camera!.startImageStream(_processFrame);
  }

  

  Future<void> _processFrame(CameraImage image) async {
    
    
    if (!_scanning || _busy) return;
    final now = DateTime.now();
    if (now.difference(_lastScan) < const Duration(milliseconds: 300)) return;
    _busy = true;
    _lastScan = now;

    try {
      if (OcrSettings.usePpocr) {
        await _runPpocr(image);
      } else {
        final inputImage = _inputImageFromCameraImage(image);
        if (inputImage == null) return;
        final result = await _recognizer.processImage(inputImage);
        if (!mounted) return;
        _ingest(result);
      }
    } catch (e) {
      
      
      if (!mounted) return;
      if (_ocrError != '$e') setState(() => _ocrError = '$e');
    } finally {
      _busy = false;
    }
  }

  
  
  
  
  Future<void> _runPpocr(CameraImage image) async {
    if (!_ppocr.isLoaded && _status != 'Loading PP-OCR model…') {
      setState(() => _status = 'Loading PP-OCR model…');
    }

    final roi = extractUprightRoi(image, rotationDegrees: _rotationDegrees());
    if (roi == null) {
      
      
      final planes = image.planes.length;
      final msg = 'PP-OCR: unsupported frame ($planes plane'
          '${planes == 1 ? '' : 's'}, format ${image.format.raw})';
      if (_status != msg) setState(() => _status = msg);
      return;
    }
    
    
    
    final lines = findTextLines(roi.rgb, roi.width, roi.height);
    final crops = lines.isEmpty
        ? <TextLine>[
            TextLine(x: 0, y: 0, width: roi.width, height: roi.height, ink: 0),
          ]
        : lines;

    final readings = <PpOcrReading>[];
    var modelFailed = false;
    for (final line in crops) {
      final whole = line.x == 0 &&
          line.y == 0 &&
          line.width == roi.width &&
          line.height == roi.height;
      final rgb = whole
          ? roi.rgb
          : cropRgb(roi.rgb, roi.width, line.x, line.y, line.width, line.height);
      final reading = await _ppocr.recognize(rgb, line.width, line.height);
      if (reading == null) {
        modelFailed = true;
        continue;
      }
      if (reading.text.trim().isEmpty) continue;
      readings.add(reading);
      if (readings.length >= 3) break;
    }
    if (!mounted) return;

    if (readings.isEmpty && modelFailed) {
      const msg = 'PP-OCR: model returned no text tensor';
      if (_status != msg) setState(() => _status = msg);
      return;
    }

    
    
    var ideas = const <_Idea>[];
    JeepneyRoute? matched;
    var acc = _accum.current;
    for (final r in readings) {
      final e = _evaluate(r.text);
      if (e.ideas.isNotEmpty) ideas = e.ideas;
      matched = e.matched;
      acc = e.acc;
    }

    final text = readings.map((r) => r.text).join(' · ');
    final confidence = readings.isEmpty
        ? null
        : readings.map((r) => r.confidence).reduce((a, b) => a + b) /
            readings.length;

    setState(() {
      _seen = const [];
      _ppText = text.isEmpty ? null : text;
      _ppConfidence = confidence;
      _recognizedText = text.isEmpty ? null : text;
      _acc = acc;
      _ideas = ideas;
      _matched = matched;
      _ocrError = null;
      _status = acc.code == null && ideas.isEmpty
          ? 'Nothing readable yet.'
          : _describe(ideas, matched, acc);
    });
    unawaited(_maybeAnnounce(matched, acc));
  }

  void _ingest(RecognizedText result) {
    final text = result.text;

    final seen = <_Seen>[
      for (final block in result.blocks)
        for (final line in block.lines)
          if (line.text.trim().isNotEmpty)
            _Seen(
              box: line.boundingBox,
              text: line.text.trim(),
              confidence: line.confidence,
            ),
    ];

    final (:ideas, :matched, :acc) = _evaluate(text);

    setState(() {
      _recognizedText = text;
      _seen = seen;
      _ppText = null;
      _ppConfidence = null;
      _acc = acc;
      _ideas = ideas;
      _matched = matched;
      _ocrError = null;
      _status = text.isEmpty && ideas.isEmpty
          ? 'Looking for a jeepney code…'
          : _describe(ideas, matched, acc);
    });
    unawaited(_maybeAnnounce(matched, acc));
  }

  
  
  
  
  
  
  
  
  
  
  ({List<_Idea> ideas, JeepneyRoute? matched, Accumulation acc}) _evaluate(
    String text,
  ) {
    final matcher = _matcher;
    if (matcher == null || matcher.isEmpty) {
      final ideas = _legacyIdeas(text);
      return (
        ideas: ideas,
        matched:
            ideas.isNotEmpty && ideas.first.score >= 80 ? ideas.first.route : null,
        acc: const Accumulation(),
      );
    }

    final ranked = matcher.rank(text);
    final acc = _accum.add(text, ranked);
    final byCode = {for (final r in _routes) r.code.toUpperCase(): r};
    final ideas = [
      for (final c in ranked)
        if (byCode[c.code] != null) _Idea(byCode[c.code]!, c.score.round()),
    ];
    if (ideas.isEmpty) return (ideas: ideas, matched: null, acc: acc);

    
    
    final leader = acc.code == null ? null : byCode[acc.code!];
    return (ideas: ideas, matched: leader, acc: acc);
  }

  
  String _describe(List<_Idea> ideas, JeepneyRoute? matched, Accumulation acc) {
    if (acc.code != null) {
      if (acc.ready && matched != null) {
        return 'Matched: ${matched.code} — ${matched.name}';
      }
      
      
      final why = acc.observations < 2 ? 'need another reading' : 'more evidence';
      final readings = acc.observations == 1 ? 'reading' : 'readings';
      return 'Holding ${acc.code} — $why (${acc.observations} $readings)';
    }
    if (ideas.isEmpty) {
      return acc.readings.isEmpty
          ? 'Nothing readable yet.'
          : 'Read ${acc.readings.length} so far, nothing matched.';
    }
    return 'Possible: ${ideas.take(3).map((i) => i.route.code).join(', ')}';
  }

  
  
  Future<void> _maybeAnnounce(JeepneyRoute? matched, Accumulation acc) async {
    if (_announcing || !acc.ready || matched == null) return;
    _announcing = true;

    _scanning = false;
    if (_camera?.value.isStreamingImages == true) {
      await _camera?.stopImageStream();
    }
    if (!mounted) return;

    final openMap = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ResultSheet(
        route: matched,
        reference: _matcher?.refFor(matched.code),
        acc: acc,
      ),
    );
    if (!mounted) return;

    if (openMap == true) {
      RouteFocus.show(matched);
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      return;
    }

    
    
    _accum.reset();
    _announcing = false;
    setState(() {
      _matched = null;
      _ideas = const [];
      _seen = const [];
      _acc = const Accumulation();
      _status = 'Scanning again…';
    });
    _startScanning();
  }

  
  
  List<_Idea> _legacyIdeas(String text) {
    final upper = text.toUpperCase();
    final tokens = upper
        .split(RegExp(r'[^A-Z0-9]+'))
        .where((t) => t.length >= 2)
        .toList();

    final ideas = <_Idea>[];
    for (final r in _routes) {
      final code = r.code.toUpperCase();
      if (code.length < 2) continue;
      var score = 0;
      for (final t in tokens) {
        if (t == code) {
          score = math.max(score, 100);
        } else if (t.contains(code)) {
          score = math.max(score, 80);
        } else if (code.length >= 3 && code.contains(t)) {
          score = math.max(score, 60);
        }
      }
      if (score == 0 && upper.contains(code)) score = 40;
      if (score > 0) ideas.add(_Idea(r, score));
    }

    ideas.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0
          ? byScore
          : b.route.code.length.compareTo(a.route.code.length);
    });
    return ideas.take(5).toList();
  }

  

  
  
  
  int _previewTurns() {
    switch (_camera?.value.deviceOrientation) {
      case DeviceOrientation.landscapeRight:
        return 1;
      case DeviceOrientation.portraitDown:
        return 2;
      case DeviceOrientation.landscapeLeft:
        return 3;
      case DeviceOrientation.portraitUp:
      case null:
        return 0;
    }
  }

  
  
  int _rotationDegrees() {
    final cam = _camera;
    if (cam == null) return 0;
    final sensor = cam.description.sensorOrientation;
    final display = _previewTurns() * 90;
    if (cam.description.lensDirection == CameraLensDirection.front) {
      return (sensor + display) % 360;
    }
    return (sensor - display + 360) % 360;
  }

  InputImage? _inputImageFromCameraImage(CameraImage image) {
    if (_camera == null) return null;
    final rotation =
        InputImageRotationValue.fromRawValue(_rotationDegrees());
    if (rotation == null) return null;

    Uint8List bytes;
    InputImageFormat format;

    if (image.planes.length == 3) {
      
      
      
      
      final nv21 = _yuv420ToNv21(image);
      if (nv21 == null) return null;
      bytes = nv21;
      format = InputImageFormat.nv21;
    } else if (image.planes.length == 1) {
      
      final f = InputImageFormatValue.fromRawValue(image.format.raw);
      if (f == null) return null;
      bytes = image.planes[0].bytes;
      format = f;
    } else {
      return null;
    }

    final rotated =
        _rotationDegrees() == 90 || _rotationDegrees() == 270;
    _frameSize = rotated
        ? Size(image.height.toDouble(), image.width.toDouble())
        : Size(image.width.toDouble(), image.height.toDouble());

    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes[0].bytesPerRow,
      ),
    );
  }

  
  
  Uint8List? _yuv420ToNv21(CameraImage image) {
    final planes = image.planes;
    if (planes.length != 3) return null;
    final y = planes[0], u = planes[1], v = planes[2];
    final width = image.width, height = image.height;
    final ySize = width * height;
    final out = Uint8List(ySize + ySize ~/ 2);

    if (y.bytesPerRow == width) {
      out.setRange(0, math.min(ySize, y.bytes.length), y.bytes);
    } else {
      for (var row = 0; row < height; row++) {
        final start = row * y.bytesPerRow;
        if (start + width > y.bytes.length) break;
        out.setRange(row * width, row * width + width, y.bytes, start);
      }
    }

    final uvWidth = width ~/ 2, uvHeight = height ~/ 2;
    final uPx = u.bytesPerPixel ?? 1, vPx = v.bytesPerPixel ?? 1;
    var offset = ySize;
    for (var row = 0; row < uvHeight; row++) {
      final uRow = row * u.bytesPerRow;
      final vRow = row * v.bytesPerRow;
      for (var col = 0; col < uvWidth; col++) {
        final ui = uRow + col * uPx;
        final vi = vRow + col * vPx;
        out[offset++] = vi < v.bytes.length ? v.bytes[vi] : 128;
        out[offset++] = ui < u.bytes.length ? u.bytes[ui] : 128;
      }
    }
    return out;
  }

  @override
  void dispose() {
    _scanning = false;
    OcrSettings.engine.removeListener(_onEngineChanged);
    if (_camera?.value.isStreamingImages == true) {
      _camera?.stopImageStream();
    }
    _camera?.dispose();
    _recognizer.close();
    _ppocr.dispose();
    _pulse.dispose();
    super.dispose();
  }

  

  
  
  Rect _previewRect(Size box) {
    final cam = _camera;
    if (cam == null) return Rect.zero;
    final ratio = cam.value.aspectRatio; 
    final turns = _previewTurns();
    final aspect = turns.isEven ? 1 / ratio : ratio; 
    var w = box.width;
    var h = w / aspect;
    if (h > box.height) {
      h = box.height;
      w = h * aspect;
    }
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }

  bool _isHit(_Seen s) {
    final m = _matched;
    return m != null && s.text.toUpperCase().contains(m.code.toUpperCase());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan jeepney code'),
      ),
      body: Column(
        children: [
          
          Expanded(flex: 3, child: _buildCamera(scheme)),
          
          Expanded(flex: 2, child: _buildResults(scheme)),
        ],
      ),
    );
  }

  Widget _buildCamera(ColorScheme scheme) {
    final cam = _camera;
    if (cam == null || !cam.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final box = Size(constraints.maxWidth, constraints.maxHeight);
        final preview = _previewRect(box);
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              rect: preview,
              child: CameraPreview(cam),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, _) => CustomPaint(
                    painter: _ScanPainter(
                      preview: preview,
                      frameSize: _frameSize,
                      turns: _previewTurns(),
                      seen: _seen,
                      matchedCode: _matched?.code.toUpperCase(),
                      hasMatch: _matched != null,
                      phase: _pulse.value,
                    ),
                  ),
                ),
              ),
            ),
            
            
            Positioned(
              top: 10,
              right: 10,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: OcrSettings.usePpocr
                        ? const Color(0xFF38BDF8)
                        : Colors.white24,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      OcrSettings.usePpocr ? Icons.memory : Icons.auto_awesome,
                      size: 12,
                      color: OcrSettings.usePpocr
                          ? const Color(0xFF38BDF8)
                          : Colors.white70,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      OcrSettings.engine.value.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: OcrSettings.usePpocr
                            ? const Color(0xFF38BDF8)
                            : Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _ocrError != null
                      ? 'OCR error: $_ocrError'
                      : (_status ?? 'Initializing camera…'),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    color: _ocrError != null
                        ? Colors.red.shade300
                        : _matched != null
                            ? const Color(0xFF4ADE80)
                            : Colors.white,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildResults(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _status ?? 'Initializing camera…',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: _matched != null ? Colors.green : scheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            if (_ppText != null) ...[
              Text(
                'PP-OCR reads:',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _chip(
                    _ppText!.isEmpty ? '(nothing)' : _ppText!,
                    color: _ppText!.isEmpty
                        ? Colors.blueGrey
                        : _matched != null
                            ? const Color(0xFF16A34A)
                            : Colors.amber,
                    suffix: _ppConfidence != null
                        ? '  ${(_ppConfidence! * 100).round()}%'
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            if (_seen.isNotEmpty) ...[
              Text(
                'What it sees:',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in _seen.take(8))
                    _chip(
                      s.text,
                      color: _isHit(s) ? const Color(0xFF16A34A) : Colors.amber,
                      suffix: s.confidence != null
                          ? '  ${(s.confidence! * 100).round()}%'
                          : null,
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            if (_acc.readings.isNotEmpty) ...[
              Text(
                'Heard so far (${_acc.readings.length}):',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final r in _acc.readings)
                    _chip(r, color: scheme.tertiary),
                ],
              ),
              const SizedBox(height: 10),
            ],
            if (_ideas.isNotEmpty) ...[
              Text(
                'Possible routes:',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final idea in _ideas.take(3))
                    _chip(
                      '${idea.route.code} · ${idea.route.name}',
                      color: idea.route == _matched
                          ? const Color(0xFF16A34A)
                          : scheme.primary,
                      suffix: '  ${idea.score}%',
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            if (_recognizedText != null) ...[
              Text(
                'Recognized text:',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _recognizedText!,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                  ),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_matched != null) _matchedCard(),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, {required Color color, String? suffix}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.7)),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$label${suffix ?? ''}',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _matchedCard() {
    return Card(
      color: Colors.green.shade50,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Matched route: ${_matched!.code}',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: Colors.green,
              ),
            ),
            const SizedBox(height: 4),
            Text(_matched!.name),
            if (_matched!.polyline.isNotEmpty)
              Text(
                '${_matched!.polyline.length} points recorded',
                style: const TextStyle(fontSize: 12),
              )
            else
              const Text(
                'No geometry recorded yet.',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.orange,
                ),
              ),
            const SizedBox(height: 8),
            if (_fareRules.isNotEmpty) ...[
              const Text(
                'Fare info:',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              ..._fareRules.map((f) => Text(
                    '  ${f['vehicle_type']}: '
                    'Base ₱${(f['base_fare'] as num).toStringAsFixed(2)} '
                    'for first ${(f['base_distance_km'] as num).toStringAsFixed(0)} km, '
                    'then ₱${(f['per_km_rate'] as num).toStringAsFixed(2)}/km',
                    style: const TextStyle(fontSize: 11),
                  )),
            ],
          ],
        ),
      ),
    );
  }
}




class _ResultSheet extends StatelessWidget {
  const _ResultSheet({
    required this.route,
    required this.reference,
    required this.acc,
  });

  final JeepneyRoute route;
  final RouteReference? reference;
  final Accumulation acc;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ref = reference;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              route.code,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              route.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, height: 1.3),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (ref != null && ref.from.isNotEmpty) ...[
            Row(
              children: [
                Icon(Icons.route, size: 16, color: scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${ref.from}  →  ${ref.to}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${ref.landmarks.length} landmarks along the route',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ] else
            Text(
              'No destination data on file for this code — matched from the '
              'code itself.',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          const SizedBox(height: 14),
          Text(
            acc.fromCode
                ? 'Read the code directly from the sign.'
                : 'Triangulated from ${acc.observations} separate readings.',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          if (acc.isCloseCall) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline,
                  size: 15,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${acc.runnerUpCode} serves this destination too — more '
                    'scanning will not separate them.',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Scan again'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.map_outlined, size: 18),
          label: const Text('Show on map'),
        ),
      ],
    );
  }
}

class _ScanPainter extends CustomPainter {
  _ScanPainter({
    required this.preview,
    required this.frameSize,
    required this.turns,
    required this.seen,
    required this.matchedCode,
    required this.hasMatch,
    required this.phase,
  });

  final Rect preview;
  final Size frameSize;
  final int turns;
  final List<_Seen> seen;
  final String? matchedCode;
  final bool hasMatch;

  
  final double phase;

  static const _hit = Color(0xFF4ADE80);
  static const _miss = Color(0xFFFACC15);

  @override
  void paint(Canvas canvas, Size size) {
    if (preview == Rect.zero) return;
    _drawReticle(canvas, phase);
    _drawSeen(canvas);
  }

  void _drawReticle(Canvas canvas, double t) {
    final rect = Rect.fromCenter(
      center: preview.center,
      width: preview.width * 0.8,
      height: preview.height * 0.5,
    );

    
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Color.lerp(
        Colors.white24,
        hasMatch ? _hit : Colors.white70,
        0.5 + 0.5 * math.sin(t * 2 * math.pi),
      )!;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(16)),
      glow,
    );

    
    const len = 26.0;
    final bracket = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = hasMatch ? _hit : Colors.white;
    final path = Path()
      ..moveTo(rect.left, rect.top + len)
      ..lineTo(rect.left, rect.top)
      ..lineTo(rect.left + len, rect.top)
      ..moveTo(rect.right - len, rect.top)
      ..lineTo(rect.right, rect.top)
      ..lineTo(rect.right, rect.top + len)
      ..moveTo(rect.right, rect.bottom - len)
      ..lineTo(rect.right, rect.bottom)
      ..lineTo(rect.right - len, rect.bottom)
      ..moveTo(rect.left + len, rect.bottom)
      ..lineTo(rect.left, rect.bottom)
      ..lineTo(rect.left, rect.bottom - len);
    canvas.drawPath(path, bracket);

    
    final sweepRect = Rect.fromLTRB(
      rect.left + 8,
      rect.top,
      rect.right - 8,
      rect.bottom,
    );
    final y = sweepRect.top + sweepRect.height * t;
    final sweep = Paint()
      ..strokeWidth = 2
      ..shader = LinearGradient(
        colors: [
          Colors.transparent,
          hasMatch ? _hit : Colors.cyanAccent,
          Colors.transparent,
        ],
      ).createShader(sweepRect);
    canvas.drawLine(
      Offset(sweepRect.left, y),
      Offset(sweepRect.right, y),
      sweep,
    );
  }

  void _drawSeen(Canvas canvas) {
    for (final s in seen) {
      final r = _map(s.box);
      if (r == null || r.width < 4 || r.height < 4) continue;
      final hit =
          matchedCode != null && s.text.toUpperCase().contains(matchedCode!);
      final color = hit ? _hit : _miss;

      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(6)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = hit ? 3 : 2
          ..color = color,
      );
      if (hit) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(r, const Radius.circular(6)),
          Paint()
            ..style = PaintingStyle.fill
            ..color = _hit.withValues(alpha: 0.15),
        );
      }

      var label = s.text.replaceAll(RegExp(r'\s+'), ' ');
      if (label.length > 24) label = '${label.substring(0, 23)}…';
      if (label.isEmpty) continue;

      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: hit ? Colors.white : Colors.black87,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 180);

      final lp = Offset(r.left, r.top - tp.height - 6);
      final bg = RRect.fromRectAndRadius(
        Rect.fromLTWH(lp.dx, lp.dy, tp.width + 12, tp.height + 6),
        const Radius.circular(4),
      );
      canvas.drawRRect(
        bg,
        Paint()..color = (hit ? _hit : Colors.white).withValues(alpha: 0.92),
      );
      tp.paint(canvas, Offset(lp.dx + 6, lp.dy + 3));
    }
  }

  
  
  Rect? _map(Rect box) {
    if (frameSize == Size.zero ||
        frameSize.width == 0 ||
        frameSize.height == 0) {
      return null;
    }
    final unrotated = Rect.fromLTWH(
      preview.left + (box.left / frameSize.width) * preview.width,
      preview.top + (box.top / frameSize.height) * preview.height,
      (box.width / frameSize.width) * preview.width,
      (box.height / frameSize.height) * preview.height,
    );
    if (turns == 0) return unrotated;

    final c = preview.center;
    final a = turns * math.pi / 2;
    final pts = <Offset>[
      Offset(unrotated.left, unrotated.top),
      Offset(unrotated.right, unrotated.top),
      Offset(unrotated.right, unrotated.bottom),
      Offset(unrotated.left, unrotated.bottom),
    ].map((p) {
      final dx = p.dx - c.dx, dy = p.dy - c.dy;
      return Offset(
        c.dx + dx * math.cos(a) - dy * math.sin(a),
        c.dy + dx * math.sin(a) + dy * math.cos(a),
      );
    }).toList();

    final xs = pts.map((p) => p.dx).toList();
    final ys = pts.map((p) => p.dy).toList();
    return Rect.fromLTRB(
      xs.reduce(math.min),
      ys.reduce(math.min),
      xs.reduce(math.max),
      ys.reduce(math.max),
    );
  }

  @override
  bool shouldRepaint(_ScanPainter old) =>
      old.preview != preview ||
      old.frameSize != frameSize ||
      old.turns != turns ||
      old.seen != seen ||
      old.matchedCode != matchedCode ||
      old.hasMatch != hasMatch ||
      old.phase != phase;
}
