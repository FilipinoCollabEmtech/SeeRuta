import 'package:flutter/foundation.dart';





enum OcrEngine {
  mlkit('ML Kit · text v2'),
  ppocr('PP-OCRv6 · small');

  const OcrEngine(this.label);

  
  final String label;
}

class OcrSettings {
  OcrSettings._();

  
  
  static final ValueNotifier<OcrEngine> engine =
      ValueNotifier<OcrEngine>(OcrEngine.mlkit);

  static bool get usePpocr => engine.value == OcrEngine.ppocr;
}
