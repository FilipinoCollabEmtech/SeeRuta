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
  WakeWordService._() {
    state.addListener(_publishDebug);
    enabled.addListener(_publishDebug);
  }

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

  /// Android capture sources, in the order they are tried.
  ///
  /// `mic` is the plain path every phone implements and is tried first; the
  /// platform's input processing on it also lifts a quiet speaker, and the
  /// [InputLeveler] handles the rest. `unprocessed` is the raw microphone
  /// (API 24+), the cleanest input for the spotter when the room is quiet.
  /// `voiceRecognition` comes third: some phones apply aggressive suppression
  /// on it (or deliver nothing outside a recognition session), which is why
  /// it can go deaf even though it looks like the "right" source.
  /// `defaultSource` is the last resort.
  static const List<AndroidAudioSource> _androidSources = [
    AndroidAudioSource.mic,
    AndroidAudioSource.unprocessed,
    AndroidAudioSource.voiceRecognition,
    AndroidAudioSource.defaultSource,
  ];

  /// Microphone format the spotter expects. 16 kHz mono PCM16, the model's
  /// own rate, so sherpa does no resampling.
  static RecordConfig _configFor(AndroidAudioSource source) => RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: 1,
        androidConfig: AndroidRecordConfig(
          audioSource: source,
          // Stay on the phone's own microphone: a Bluetooth headset outside a
          // call can hand the app digital silence (SCO is narrowband and may
          // not even be up), which looks exactly like "the wake word is deaf".
          manageBluetooth: false,
        ),
      );

  /// Retry delay after the platform closes the mic on its own (audio focus,
  /// route loss). Re-arming immediately would just fail again.
  static const Duration _restartDelay = Duration(seconds: 2);

  /// Give up re-arming after this many consecutive failures, so a device that
  /// refuses the mic cannot spin on it forever.
  static const int _maxRestarts = 3;

  /// How long a capture source may deliver nothing at all before the next
  /// source is tried. Only digital silence counts, never a quiet room: a real
  /// microphone always shows a noise floor.
  static const Duration _silenceProbe = Duration(seconds: 4);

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

  /// Peak of the newest raw microphone chunk (0..1, before the leveler).
  /// Settings shows it so a dead capture source is visible instead of just
  /// "nothing happens when I say it".
  final ValueNotifier<double> inputPeak = ValueNotifier<double>(0);

  /// Everything Admin > Wake Word shows, in one snapshot.
  final ValueNotifier<WakeWordDebug> debug =
      ValueNotifier<WakeWordDebug>(const WakeWordDebug());

  /// Newest-first event log for the debug view; capped so it cannot grow.
  static const int _maxEvents = 40;
  final List<String> _events = <String>[];
  int _detections = 0;
  DateTime? _lastWake;

  /// Which Android capture source the recorder currently uses.
  String get captureSource => Platform.isAndroid
      ? _androidSources[_sourceIndex % _androidSources.length].name
      : 'default';

  /// Index into [_androidSources] that opened successfully last time.
  int _sourceIndex = 0;

  /// Sources that failed to open or delivered digital silence, so the chain
  /// does not keep retrying them until the user toggles the feature again.
  final Set<int> _deadSources = <int>{};

  /// Fires when a source has been open for [_silenceProbe] without a single
  /// non-zero sample; see [_watchForSilence].
  Timer? _silenceTimer;
  bool _signalSeen = false;
  double _peakHold = 0;
  int _peakTicks = 0;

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
    // The user is asking for a fresh start: retry every capture source.
    _deadSources.clear();
    _sourceIndex = 0;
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
    _deadSources.clear();
    _sourceIndex = 0;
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
    lastError = null;

    try {
      final permission = askPermission
          ? await Permission.microphone.request()
          : await Permission.microphone.status;
      if (!permission.isGranted) {
        state.value = WakeWordState.permissionDenied;
        _log('Microphone permission is missing');
        return false;
      }
      if (!_canContinue(generation)) return false;

      if (!await _prepareSpotter()) return false;
      if (!_canContinue(generation)) return false;

      final stream = _spotter!.createStream();
      _stream = stream;
      _framer.reset();
      _leveler.reset();

      final audio = await _openMic(generation);
      if (audio == null) {
        // No capture source could be opened; _openMic left the reason in
        // lastError. A start cancelled meanwhile is not a failure.
        await _stop();
        if (lastError != null && state.value == WakeWordState.starting) {
          state.value = WakeWordState.unavailable;
        }
        return false;
      }
      if (!_canContinue(generation)) {
        // The mic was taken away while it was opening (Assistant tapped,
        // feature disabled, app backgrounded). Close it again.
        await _stop();
        return false;
      }

      _wakeFired = false;
      _restartCount = 0;
      _running = true;
      _signalSeen = false;
      _peakHold = 0;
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
      _log('Listening on $captureSource');
      _watchForSilence(generation);
      return true;
    } catch (error, stackTrace) {
      lastError = error.toString();
      debugPrint('Wake word start failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      _log('Start failed: $error');
      await _stop();
      state.value = WakeWordState.unavailable;
      return false;
    }
  }

  /// Opens the recorder, walking the Android source chain until one starts.
  /// A source that throws is remembered and skipped until the user toggles
  /// the feature again, so a retry does not hit the same broken path first.
  Future<Stream<Uint8List>?> _openMic(int generation) async {
    final count = Platform.isAndroid ? _androidSources.length : 1;
    for (var attempt = 0; attempt < count; attempt++) {
      final index = (_sourceIndex + attempt) % count;
      if (_deadSources.contains(index)) continue;
      final source = Platform.isAndroid
          ? _androidSources[index]
          : AndroidAudioSource.defaultSource;
      try {
        final audio = await _recorder.startStream(_configFor(source));
        _sourceIndex = index;
        return audio;
      } catch (error) {
        debugPrint('Wake word: mic source "${source.name}" failed: $error');
        _log('"${source.name}" could not open: $error');
        _deadSources.add(index);
        // A failed open can leave the recorder half-claimed; stop it before
        // the next source tries to take the microphone.
        try {
          await _recorder.stop();
        } catch (_) {}
        if (generation != _generation) return null;
      }
    }
    lastError = 'No microphone source could be opened.';
    _log('No microphone source could be opened');
    return null;
  }

  /// A source can open and still deliver nothing (a processing path that only
  /// works inside a speech-recognition session, a muted route). Watch the
  /// first seconds for any non-zero sample and move down the chain if the
  /// stream is digital silence. A quiet room is not silence: real microphones
  /// always produce a noise floor, so this never fires just because nobody
  /// spoke.
  void _watchForSilence(int generation) {
    _silenceTimer?.cancel();
    _silenceTimer = Timer(_silenceProbe, () {
      if (!_running || _signalSeen || _micHeld || generation != _generation) {
        return;
      }
      _deadSources.add(_sourceIndex);
      final count = Platform.isAndroid ? _androidSources.length : 1;
      if (_deadSources.length >= count) {
        lastError = 'The microphone is not delivering any audio.';
        _log('No microphone source is delivering audio');
        state.value = WakeWordState.unavailable;
        unawaited(_stop());
        return;
      }
      final silent = captureSource;
      _log('"$silent" delivered no audio; trying the next source');
      debugPrint(
        'Wake word: "$silent" delivered no audio; trying the next source.',
      );
      unawaited(_restartWithNextSource());
    });
  }

  Future<void> _restartWithNextSource() async {
    if (_restarting) return;
    _restarting = true;
    try {
      await _stop();
    } finally {
      _restarting = false;
    }
    if (_micHeld || !enabled.value) return;
    await start(askPermission: false);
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
        _log('Giving up after $_maxRestarts retries');
        state.value = WakeWordState.unavailable;
        return;
      }
      _log('Microphone ended; retry $_restartCount/$_maxRestarts in '
          '${_restartDelay.inSeconds} s');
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

    final raw = _framer.add(chunk);
    if (raw.isEmpty) return;
    _reportPeak(raw);

    // Level next: a word spoken across the room arrives too quietly for the
    // spotter, which is why it used to miss even in a silent room.
    final samples = _leveler.add(raw);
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

  /// Tracks the raw input peak for Settings and flags the silence probe.
  /// Attack is instant, decay is slow, and the notifiers are only written a
  /// few times per second so neither page rebuilds per audio block.
  void _reportPeak(List<double> samples) {
    var peak = 0.0;
    for (final sample in samples) {
      final value = sample < 0 ? -sample : sample;
      if (value > peak) peak = value;
    }
    if (peak > 0) _signalSeen = true;
    if (peak > _peakHold) {
      _peakHold = peak;
    } else {
      _peakHold *= 0.9;
    }
    if (++_peakTicks % 5 == 0) {
      inputPeak.value = _peakHold;
      _publishDebug();
    }
  }

  /// Rebuilds the Admin debug snapshot from the live fields.
  void _publishDebug() {
    debug.value = WakeWordDebug(
      state: state.value,
      enabled: enabled.value,
      source: captureSource,
      inputPeak: _peakHold,
      gain: _leveler.gain,
      detections: _detections,
      lastWake: _lastWake,
      lastError: lastError,
      modelLoaded: _spotter != null,
      events: List<String>.unmodifiable(_events),
    );
  }

  /// Adds one timestamped line to the Admin > Wake Word log.
  void _log(String message) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    _events.insert(
      0,
      '${two(now.hour)}:${two(now.minute)}:${two(now.second)}  $message',
    );
    if (_events.length > _maxEvents) {
      _events.removeRange(_maxEvents, _events.length);
    }
    _publishDebug();
  }

  /// Empties the debug log and counters (Admin > Wake Word > Clear).
  void clearDebug() {
    _events.clear();
    _detections = 0;
    _lastWake = null;
    lastError = null;
    _publishDebug();
  }

  /// Releases the mic *before* handing control to the Assistant (its recorder
  /// needs exclusive use of the microphone), then calls [onWake].
  void _fireWake() {
    if (_wakeFired || _micHeld) return;
    _wakeFired = true;
    _detections++;
    _lastWake = DateTime.now();
    _log('Heard "SeeRuta" — passing the microphone to the Assistant');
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
    _silenceTimer?.cancel();
    _silenceTimer = null;
    _peakHold = 0;
    inputPeak.value = 0;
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
    _publishDebug();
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
        // The keyword list is tiny and is the file that gets tuned, so it is
        // rewritten on every start. Skipping it because an old copy existed
        // would keep the previous pronunciations on every installed phone.
        final alwaysCopy = entry.key == 'keywords.txt';
        if (!alwaysCopy &&
            await file.exists() &&
            await file.length() >= entry.value) {
          continue;
        }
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
    state.removeListener(_publishDebug);
    enabled.removeListener(_publishDebug);
    inputPeak.dispose();
    debug.dispose();
    state.dispose();
    enabled.dispose();
  }
}

/// One snapshot of the wake word engine, for Admin > Wake Word.
class WakeWordDebug {
  const WakeWordDebug({
    this.state = WakeWordState.off,
    this.enabled = false,
    this.source = 'mic',
    this.inputPeak = 0,
    this.gain = 1,
    this.detections = 0,
    this.lastWake,
    this.lastError,
    this.modelLoaded = false,
    this.events = const <String>[],
  });

  /// Live engine state (off, starting, listening, ...).
  final WakeWordState state;

  /// The user's saved choice, which survives a suspend for a command.
  final bool enabled;

  /// Capture source currently in use (`mic`, `unprocessed`, ...).
  final String source;

  /// Raw input peak, 0..1, before the leveler.
  final double inputPeak;

  /// Leveler gain currently applied (1 or more, up to 32).
  final double gain;

  /// Detections since the app started (or since Clear).
  final int detections;

  /// Time of the last detection, if any.
  final DateTime? lastWake;

  /// Reason the engine could not start or had to give up.
  final String? lastError;

  /// Whether the native spotter is loaded in memory.
  final bool modelLoaded;

  /// Newest first, each already stamped `HH:mm:ss  message`.
  final List<String> events;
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
