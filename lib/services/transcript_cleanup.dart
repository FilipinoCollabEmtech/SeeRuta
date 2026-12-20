







library;







String collapseRepeatedPhrases(
  String input, {
  int maxPhraseWords = 6,
  int minRepeats = 3,
}) {
  final words = input
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList(growable: false);
  if (words.length < minRepeats) return words.join(' ');

  var current = words;
  var changed = true;
  while (changed) {
    changed = false;
    for (var size = 1; size <= maxPhraseWords; size++) {
      if (size * minRepeats > current.length) break;
      for (var start = 0; start + size * minRepeats <= current.length;) {
        final phrase = current.sublist(start, start + size);
        var repeats = 1;
        while (start + (repeats + 1) * size <= current.length &&
            _samePhrase(current, start + repeats * size, phrase)) {
          repeats++;
        }
        if (repeats >= minRepeats) {
          current = [
            ...current.take(start + size),
            ...current.skip(start + repeats * size),
          ];
          changed = true;
        } else {
          start++;
        }
      }
    }
  }
  return current.join(' ');
}

bool _samePhrase(List<String> words, int start, List<String> phrase) {
  for (var i = 0; i < phrase.length; i++) {
    if (words[start + i].toLowerCase() != phrase[i].toLowerCase()) {
      return false;
    }
  }
  return true;
}
