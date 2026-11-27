import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'package:shared_preferences/shared_preferences.dart';

import 'wake_word_audio.dart';

/// Always-on wake word: a tiny streaming keyword spotter listens for
/// "SeeRuta" and then hands control to the SeeRuta Assistant.
///
/// mic (`record`, 16 kHz mono PCM16)
///   -> sherpa-onnx keyword spotter (zipformer transducer, 3M params, int8)
///   -> [onWake] once per detection
///
/// This is deliberately *not* whisper: decoding a window every couple of
/// seconds would keep a phone-class CPU busy and drain the battery. The KWS
/// model only runs its encoder on the newest audio chunk, one CPU thread, and
/// costs a few milliseconds per chunk. The model stays in native memory while
/// the feature is enabled, so re-arming after a command is quick; [disable]
/// releases it.
///
/// The model is the bilingual Chinese/English KWS export, because its English
/// keywords are phonemes from a pronunciation lexicon instead of BPE pieces.
/// That is what lets an invented word like "SeeRuta" be spelled out exactly:
/// `S IY1 R UW1 T AH0` = "see-roo-ta". See `assets/models/kws/README.md`.
///
/// The model files are copied out of assets into app storage on first use,
/// because sherpa-onnx takes file paths.
///
/// Lifecycle: while enabled the service listens in the foreground and
/// suspends itself when the app goes to the background. The Home page [hold]s
/// it while the Assistant owns the microphone (two `record` instances cannot
/// record at once) and [release]s it when the spoken answer is finished.
class WakeWordService with WidgetsBindingObserver {
  WakeWordService._();

  /// One instance for the whole app: the setting outlives any single page.
  static final WakeWordService instance = WakeWordService._();

  /// Preference key shared with the Settings page toggle.
  static const String prefKey = 'seeRutaWakeWordEnabled';

  /// Keyword phrase lives in `assets/models/kws/keywords.txt` as phonemes,
  /// not here, so it can be tuned without touching Dart.
  static const String _assetDir = 'assets/models/kws';

  static const int sampleRate = 16000;

  /// Bundled model files and the smallest size that still means a complete
  /// copy (guards against a half-written file from an interrupted copy).
  static const Map<String, int> _assets = {
    'encoder-epoch-13-avg-2-chunk-16-left-64.int8.onnx': 4 * 1024 * 1024,
    'decoder-epoch-13-avg-2-chunk-16-left-64.onnx': 600 * 1024,
    'joiner-epoch-13-avg-2-chunk-16-left-64.int8.onnx': 60 * 1024,
    'tokens.txt': 1024,
    'keywords.txt': 4,
  };

  /// Microphone format the spotter expects. `voiceRecognition` is Android's
  /// speech source: it avoids the AGC/noise-suppression pumping of `DEFAULT`
  /// that can swallow a quietly spoken wake word.
  static const RecordConfig _recordConfig = RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: sampleRate,
    numChannels: 1,
    androidConfig: AndroidRecordConfig(
      audioSource: AndroidAudioSource.voiceRecognition,
    ),
  );

  /// Retry delay after the platform closes the mic on its own (audio focus,
  /// route loss). Re-arming immediately would just fail again.
  static const Duration _restartDelay = Duration(seconds: 2);

  /// Give up re-arming after this many consecutive failures, so a device that
  /// refuses the mic cannot spin on it forever.
  static const int _maxRestarts = 3;

  /// How long a [hold] waits for an in-flight model load/mic open before it
  /// takes the microphone away. The start itself checks the generation after
  /// every await and closes what it opened, so this is only a safety valve.
  static const Duration _startCancelTimeout = Duration(seconds: 3);

  /// User intent, persisted. Kept separate from [state] because the intent
  /// survives a temporary suspend (background, Assistant recording).
  final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  /// What the microphone is doing right now, for the Settings page.
  final ValueNotifier<WakeWordState> state = ValueNotifier<WakeWordState>(
    WakeWordState.off,
  );

  /// Last error message if starting or model preparation failed.
  String? lastError;

  /// Called once per detection, after the mic has been released. The Home page
  /// buzzes the phone and opens the Assistant capture here.
  Future<void> Function()? onWake;

  final AudioRecorder _recorder = AudioRecorder();
  final Pcm16Framer _framer = Pcm16Framer();
  final InputLeveler _leveler = InputLeveler();

  sherpa.KeywordSpotter? _spotter;
  sherpa.OnlineStream? _stream;
  StreamSubscription<Uint8List>? _audioSub;
  Timer? _restartTimer;
  Future<bool>? _startFuture;

  bool _bindingsReady = false;
  bool _observing = false;
  bool _running = false;
  bool _wakeFired = false;
  bool _restarting = false;

  /// False while the app is in the background; no microphone then.
  bool _foreground = true;

  /// How many owners currently need the microphone (Assistant capture,
  /// Settings confirmation, ...). It suppresses lifecycle resumes and stream
  /// restarts; the spotter only re-arms when the last hold is released.
  int _holds = 0;

  bool get _micHeld => _holds > 0;

  int _restartCount = 0;

  /// Bumped on every teardown. A start that was in flight when the mic was
  /// taken away (Assistant tapped, feature disabled, app backgrounded) sees a
  /// changed value after its awaits and must not open the mic again.
  int _generation = 0;

  /// Whether the spotter currently owns the microphone.
  bool get isListening => _running;

  /// Reads the saved choice. [defaultEnabled] is used only when the user has
  /// never touched the wake toggle; Home passes true so enabling the
  /// Assistant also arms the wake word without a separate setup step.
  Future<bool> restore({bool defaultEnabled = false}) async {
    final prefs = await SharedPreferences.getInstance();
    enabled.value = prefs.getBool(prefKey) ?? defaultEnabled;
    if (enabled.value) {
      _attachObserver();
    } else {
      _detachObserverIfIdle();
    }
    return enabled.value;
  }

  /// Turns the feature on (persisted) and starts listening, asking for the
  /// microphone permission when it has not been granted yet.
  ///
  /// On failure the saved choice is rolled back, so a denied permission does
  /// not leave a toggle that claims to be on but can never work.
  Future<WakeWordState> enable() async {
    enabled.value = true;
    await _setPref(true);
    _attachObserver();
    // The Assistant has the microphone right now. Remember the choice and
    // let the outer hold's release start the spotter.
    if (_micHeld) return state.value;
    if (!await start(askPermission: true)) {
      enabled.value = false;
      await _setPref(false);
      _detachObserverIfIdle();
    }
    return state.value;
  }

  /// Stops listening for now without forgetting the saved choice. Used while
  /// the Assistant is switched off, so turning it back on restores the wake
  /// word the user had before.
  Future<void> pause() async {
    enabled.value = false;
    _holds = 0;
    _restartTimer?.cancel();
    _restartTimer = null;
    await suspend();
    _detachObserverIfIdle();
    state.value = WakeWordState.off;
  }

  /// Turns the feature off, releases the native spotter and forgets the
  /// choice.
  Future<void> disable() async {
    enabled.value = false;
    lastError = null;
    _holds = 0;
    await _setPref(false);
    _restartTimer?.cancel();
    _restartTimer = null;
    // Wait for an in-flight model load/open to finish (and cancel it) before
    // freeing the spotter, otherwise a late `_start` could resurrect a
    // detached native object.
    await suspend();
    _releaseSpotter();
    _detachObserverIfIdle();
    state.value = WakeWordState.off;
  }

  Future<void> _setPref(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, value);
    } catch (error) {
      debugPrint('WakeWordService preference write failed: $error');
    }
  }

  /// Starts listening. [askPermission] is false for resumes (background,
  /// after a command) so the OS prompt only ever appears on an explicit
  /// enable or on the first start of a saved choice.
  Future<bool> start({bool askPermission = true}) {
    if (_running) return Future<bool>.value(true);
    if (_micHeld || !enabled.value) return Future<bool>.value(false);

    // A start is already loading the model or opening the mic. Callers that
    // arrive in that window share it instead of opening a second recorder.
    final inFlight = _startFuture;
    if (inFlight != null) return inFlight;

    late final Future<bool> operation;
    operation = _start(askPermission: askPermission).whenComplete(() {
      if (identical(_startFuture, operation)) _startFuture = null;
    });
    _startFuture = operation;
    return operation;
  }

  Future<bool> _start({required bool askPermission}) async {
    final generation = ++_generation;
    _restartTimer?.cancel();
    _restartTimer = null;
    state.value = WakeWordState.starting;

    try {
      final permission = askPermission
          ? await Permission.microphone.request()
          : await Permission.microphone.status;
      if (!permission.isGranted) {
        state.value = WakeWordState.permissionDenied;
        return false;
      }
      if (!_canContinue(generation)) return false;

      if (!await _prepareSpotter()) return false;
      if (!_canContinue(generation)) return false;

      final stream = _spotter!.createStream();
      _stream = stream;
      _framer.reset();
      _leveler.reset();

      final audio = await _recorder.startStream(_recordConfig);
      if (!_canContinue(generation)) {
        // The mic was taken away while it was opening (Assistant tapped,
        // feature disabled, app backgrounded). Close it again.
        await _stop();
        return false;
      }

      _wakeFired = false;
      _restartCount = 0;
      _running = true;
      lastError = null;
      _audioSub = audio.listen(
        _onAudioChunk,
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('Wake word mic error: $error');
          _scheduleRestart();
        },
        onDone: () {
          // The platform can end the capture on its own (audio focus taken,
          // route lost, app in the background). Re-arm instead of going deaf.
          if (_running) _scheduleRestart();
        },
        cancelOnError: true,
      );
      state.value = WakeWordState.listening;
      return true;
    } catch (error, stackTrace) {
      lastError = error.toString();
      debugPrint('Wake word start failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      await _stop();
      state.value = WakeWordState.unavailable;
      return false;
    }
  }

  /// True when a start that began at [generation] may still proceed.
  bool _canContinue(int generation) {
    if (generation != _generation || _micHeld || !enabled.value) {
      if (state.value == WakeWordState.starting) {
        state.value = WakeWordState.off;
      }
      return false;
    }
    return true;
  }

  /// Stops the microphone but keeps the user's choice, so [release] can bring
  /// it back after the Assistant has finished recording. Also cancels a start
  /// that is still loading the model or opening the mic.
  Future<void> suspend() async {
    _generation++;
    final pending = _startFuture;
    if (pending != null) {
      try {
        await pending.timeout(_startCancelTimeout);
      } catch (_) {
        // The generation bump already told it to close whatever it opened.
      }
    }
    await _stop();
    if (state.value == WakeWordState.listening ||
        state.value == WakeWordState.starting) {
      state.value = WakeWordState.off;
    }
  }

  /// Takes the microphone away from the wake word and keeps it away, even if
  /// the app lifecycle resumes in the middle of an Assistant turn.
  Future<void> hold() async {
    _holds++;
    _restartTimer?.cancel();
    _restartTimer = null;
    await suspend();
  }

  /// Gives the microphone back after [hold], if the user still wants the wake
  /// word. Holds nest (Assistant capture + a Settings confirmation), so only
  /// the last release re-arms. Also re-arms after a detection that Home chose
  /// to ignore, so one stray detection cannot leave the spotter deaf.
  Future<void> release() async {
    if (_holds > 0) _holds--;
    if (_holds > 0) return;
    await resume();
  }

  /// Re-arms the wake word after a suspend, if the user still wants it and
  /// nothing else is using the mic.
  Future<void> resume() async {
    if (!_foreground ||
        !enabled.value ||
        _micHeld ||
        _running ||
        _restarting ||
        _startFuture != null) {
      return;
    }
    if (await Permission.microphone.status.isGranted) {
      await start(askPermission: false);
    }
  }

  void _scheduleRestart() {
    if (_micHeld || !enabled.value) return;
    // An error and onDone can both report the same failure; only one retry.
    if (_restartTimer != null || _restarting) return;
    _running = false;
    unawaited(_restartAfterFailure());
  }

  Future<void> _restartAfterFailure() async {
    _restarting = true;
    try {
      // Release the recorder before the retry, otherwise the next startStream
      // can race the stop that is still in flight.
      await _stop();
      if (_micHeld || !enabled.value) return;
      if (++_restartCount > _maxRestarts) {
        state.value = WakeWordState.unavailable;
        return;
      }
      state.value = WakeWordState.off;
      _restartTimer = Timer(_restartDelay, () => unawaited(resume()));
    } finally {
      _restarting = false;
    }
  }

  /// Feeds one PCM16 chunk to the streaming encoder and checks the decoder.
  void _onAudioChunk(Uint8List chunk) {
    final spotter = _spotter;
    final stream = _stream;
    if (!_running || _micHeld || spotter == null || stream == null) return;

    // Level first: a word spoken across the room arrives too quietly for the
    // spotter, which is why it used to miss even in a silent room.
    final samples = _leveler.add(_framer.add(chunk));
    if (samples.isEmpty) return;

    try {
      stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
      while (spotter.isReady(stream)) {
        spotter.decode(stream);
      }
      if (spotter.getResult(stream).keyword.isNotEmpty) _fireWake();
    } catch (error, stackTrace) {
      debugPrint('Wake word decode failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      _scheduleRestart();
    }
  }

  /// Releases the mic *before* handing control to the Assistant (its recorder
  /// needs exclusive use of the microphone), then calls [onWake].
  void _fireWake() {
    if (_wakeFired || _micHeld) return;
    _wakeFired = true;
    final callback = onWake;
    scheduleMicrotask(() async {
      await _stop();
      if (state.value != WakeWordState.unavailable) {
        state.value = WakeWordState.off;
      }
      if (callback == null) return;
      try {
        await callback();
      } catch (error, stackTrace) {
        debugPrint('Wake word handler failed: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    });
  }

  Future<void> _stop() async {
    _generation++;
    _running = false;
    final subscription = _audioSub;
    _audioSub = null;
    await subscription?.cancel();
    try {
      await _recorder.stop();
    } catch (error) {
      debugPrint('Wake word recorder stop failed: $error');
    }
    final stream = _stream;
    _stream = null;
    stream?.free();
    _framer.reset();
    _leveler.reset();
  }

  /// Copies the model out of assets and creates the native spotter. Idempotent.
  Future<bool> _prepareSpotter() async {
    if (_spotter != null) return true;
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/wake_word');
      if (!await dir.exists()) await dir.create(recursive: true);

      for (final entry in _assets.entries) {
        final file = File('${dir.path}/${entry.key}');
        if (await file.exists() && await file.length() >= entry.value) continue;
        final data = await rootBundle.load('$_assetDir/${entry.key}');
        await file.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }

      if (!_bindingsReady) {
        if (Platform.isAndroid) {
          try {
            DynamicLibrary.open('libonnxruntime.so');
          } catch (e) {
            debugPrint('libonnxruntime preload note: $e');
          }
        }
        sherpa.initBindings();
        _bindingsReady = true;
      }

      _spotter = sherpa.KeywordSpotter(
        sherpa.KeywordSpotterConfig(
          model: sherpa.OnlineModelConfig(
            transducer: sherpa.OnlineTransducerModelConfig(
              encoder:
                  '${dir.path}/encoder-epoch-13-avg-2-chunk-16-left-64.int8.onnx',
              decoder:
                  '${dir.path}/decoder-epoch-13-avg-2-chunk-16-left-64.onnx',
              joiner:
                  '${dir.path}/joiner-epoch-13-avg-2-chunk-16-left-64.int8.onnx',
            ),
            tokens: '${dir.path}/tokens.txt',
            // One thread is plenty for a 3.3M-parameter model and leaves the
            // other cores to the map.
            numThreads: 1,
            provider: 'cpu',
            debug: false,
          ),
          keywordsFile: '${dir.path}/keywords.txt',
          // Decoding breadth, not the keyword boost, is what keeps "SeeRuta"
          // alive in noise. With the default 4 paths the keyword hypothesis
          // gets pruned as soon as noise pulls the decoder elsewhere. Measured
          // on synthetic speech + noise (see assets/models/kws/README.md):
          // 8 paths takes 20 dB pink noise from 5/10 to 10/10 and 10 dB from
          // 4/10 to 7/10, while a keywordsScore boost or a lower threshold
          // either lost ground or woke on near-miss phrases like "see the root".
          maxActivePaths: 8,
        ),
      );
      return true;
    } catch (error, stackTrace) {
      lastError = error.toString();
      debugPrint('Wake word model failed to load: $error');
      debugPrintStack(stackTrace: stackTrace);
      state.value = WakeWordState.unavailable;
      return false;
    }
  }

  void _releaseSpotter() {
    final stream = _stream;
    _stream = null;
    stream?.free();
    _spotter?.free();
    _spotter = null;
  }

  // ---- App lifecycle --------------------------------------------------------

  void _attachObserver() {
    if (_observing) return;
    WidgetsBinding.instance.addObserver(this);
    _observing = true;
  }

  void _detachObserverIfIdle() {
    if (!_observing || enabled.value || _running) return;
    WidgetsBinding.instance.removeObserver(this);
    _observing = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _foreground = true;
        unawaited(resume());
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        // No microphone in the background: it is a privacy indicator and a
        // battery cost with nothing on screen to explain it.
        _foreground = false;
        unawaited(suspend());
      case AppLifecycleState.inactive:
        // Transient (notification shade, permission dialog): keep listening.
        break;
    }
  }

  /// Releases everything. Only for tests and app shutdown; the Home page keeps
  /// the singleton alive so the Assistant can release it after each command.
  Future<void> dispose() async {
    enabled.value = false;
    _holds = 0;
    _restartTimer?.cancel();
    _restartTimer = null;
    await suspend();
    _releaseSpotter();
    _detachObserverIfIdle();
    await _recorder.dispose();
    state.value = WakeWordState.off;
    state.dispose();
    enabled.dispose();
  }
}

/// What the wake word engine is doing.
enum WakeWordState {
  /// Not listening (disabled, paused for a command, or in the background).
  off,

  /// Loading the model and opening the mic.
  starting,

  /// Armed; waiting for "SeeRuta".
  listening,

  /// The microphone permission is missing or was denied.
  permissionDenied,

  /// The model or the recorder could not start.
  unavailable,
}
