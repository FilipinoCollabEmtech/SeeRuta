import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';



class VoiceCaptureStats {
  const VoiceCaptureStats({
    this.seconds = 0,
    this.peak = 0,
    this.voicedSeconds = 0,
    this.chunks = 0,
    this.retried = false,
    this.tailSeconds = 0,
    this.decodeMs = 0,
    this.partial = '',
    this.error,
  });

  
  final double seconds;

  
  final double peak;

  
  final double voicedSeconds;

  
  final int chunks;

  
  
  
  final bool retried;

  
  
  final double tailSeconds;

  
  
  final int decodeMs;

  
  
  
  final String partial;

  
  final String? error;

  
  bool get hasAudio => chunks > 0 && seconds > 0;
}


class VoiceLogEntry {
  const VoiceLogEntry({
    required this.time,
    required this.text,
    this.stats = const VoiceCaptureStats(),
  });

  
  final DateTime time;

  
  
  final String text;

  final VoiceCaptureStats stats;

  bool get heard => text.isNotEmpty;

  Map<String, Object> toJson() => {
        't': time.millisecondsSinceEpoch,
        'x': text,
        's': stats.seconds,
        'p': stats.peak,
        'v': stats.voicedSeconds,
        'c': stats.chunks,
        'r': stats.retried,
        if (stats.tailSeconds > 0) 'g': stats.tailSeconds,
        if (stats.decodeMs > 0) 'd': stats.decodeMs,
        if (stats.partial.isNotEmpty) 'q': stats.partial,
        if (stats.error != null) 'e': stats.error!,
      };

  static VoiceLogEntry? fromJson(String raw) {
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final text = map['x'];
      final time = map['t'];
      if (text is! String || time is! int) return null;
      double number(String key) => switch (map[key]) {
            final num value => value.toDouble(),
            _ => 0,
          };
      return VoiceLogEntry(
        time: DateTime.fromMillisecondsSinceEpoch(time),
        text: text,
        stats: VoiceCaptureStats(
          seconds: number('s'),
          peak: number('p'),
          voicedSeconds: number('v'),
          chunks: switch (map['c']) {
            final int value => value,
            _ => 0,
          },
          retried: map['r'] == true,
          tailSeconds: number('g'),
          decodeMs: switch (map['d']) {
            final int value => value,
            _ => 0,
          },
          partial: map['q'] is String ? map['q'] as String : '',
          error: map['e'] is String ? map['e'] as String : null,
        ),
      );
    } catch (_) {
      return null; 
    }
  }
}









class VoiceLog {
  VoiceLog();

  
  static final VoiceLog instance = VoiceLog();

  static const _prefsKey = 'seeRutaVoiceLog';
  static const maxEntries = 100;

  
  final ValueNotifier<List<VoiceLogEntry>> entries =
      ValueNotifier<List<VoiceLogEntry>>(const []);

  Future<void>? _loadFuture;

  
  Future<void> ensureLoaded() => _loadFuture ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_prefsKey) ?? const [];
      final loaded = <VoiceLogEntry>[];
      for (final line in raw) {
        final entry = VoiceLogEntry.fromJson(line);
        if (entry != null) loaded.add(entry);
      }
      
      
      loaded.sort((a, b) => b.time.compareTo(a.time));
      entries.value = List.unmodifiable(loaded);
    } catch (error) {
      debugPrint('VoiceLog load failed: $error');
    }
  }

  
  
  
  Future<void> add({
    required String text,
    VoiceCaptureStats stats = const VoiceCaptureStats(),
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && !stats.hasAudio && stats.error == null) return;
    await ensureLoaded();
    final updated = <VoiceLogEntry>[
      VoiceLogEntry(
        time: DateTime.now(),
        text: trimmed,
        stats: stats,
      ),
      ...entries.value,
    ];
    if (updated.length > maxEntries) {
      updated.removeRange(maxEntries, updated.length);
    }
    entries.value = List.unmodifiable(updated);
    await _persist();
  }

  
  Future<void> clear() async {
    await ensureLoaded();
    entries.value = const [];
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _prefsKey,
        [for (final entry in entries.value) jsonEncode(entry.toJson())],
      );
    } catch (error) {
      debugPrint('VoiceLog persist failed: $error');
    }
  }
}
