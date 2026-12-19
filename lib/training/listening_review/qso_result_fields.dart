class QsoResultDisplay {
  const new({
    required this.call,
    required this.exchange,
    required this.utc,
    required this.corrections,
  });

  final QsoResultField call;
  final QsoResultField exchange;
  final String utc;
  final String corrections;

  String get rst => '59';
}

class QsoResultReplay {
  const new({
    required this.correctCall,
    required this.correctExchange,
    required this.audio,
    required this.flags,
  });

  final String correctCall;
  final String correctExchange;
  final QsoResultAudio audio;
  final QsoResultFlags flags;
}

class QsoResultAudio {
  const new({
    this.accentDir,
    this.phonicTypeId,
    this.callPhonicDirs,
    this.exchangePhonicDirs,
  });

  final String? accentDir;
  final String? phonicTypeId;
  final List<String>? callPhonicDirs;
  final List<String>? exchangePhonicDirs;
}

class QsoResultFlags {
  const new({
    required this.hasCorrection,
    required this.isPureDupe,
    required this.isLegacy,
    required this.canReplay,
  });

  final bool hasCorrection;
  final bool isPureDupe;
  final bool isLegacy;
  final bool canReplay;
}

class QsoResultField {
  const new({required this.data, required this.isCorrect});

  final String data;
  final bool isCorrect;
}
