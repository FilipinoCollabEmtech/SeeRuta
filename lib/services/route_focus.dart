import 'package:flutter/foundation.dart';

import '../models/route.dart';







class RouteFocus {
  RouteFocus._();

  
  static final ValueNotifier<JeepneyRoute?> pending =
      ValueNotifier<JeepneyRoute?>(null);

  
  
  static final ValueNotifier<int?> tabRequest = ValueNotifier<int?>(null);

  
  static void show(JeepneyRoute route) {
    pending.value = route;
    tabRequest.value = 0;
  }

  
  static void openScanner() {
    tabRequest.value = 1;
  }
}
