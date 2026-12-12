import 'dart:convert';

import 'package:flutter/services.dart';

class CallsignLoader {
  final List<String> callSigns = [];

  Future<void> loadCallsigns() async {
    final callsigns = await rootBundle.loadString(
      'assets/callsign/callsigns.txt',
    );

    LineSplitter.split(callsigns).forEach(callSigns.add);
  }
}
