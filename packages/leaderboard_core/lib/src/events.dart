/// One served question event, relative to the ticket's `startedAt`.
class ServedEvent {
  const new({required this.ordinal, required this.atMs});

  factory fromJson(Map<String, Object?> json) =>
      ServedEvent(ordinal: json['ordinal']! as int, atMs: json['atMs']! as int);

  final int ordinal;
  final int atMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'ordinal': ordinal,
    'atMs': atMs,
  };
}

/// One typed answer event. Settlement reads [callsign] and [exchange] as the
/// raw client strings; timeline validation only inspects [ordinal] and [atMs].
class AnswerEvent {
  const new({
    required this.ordinal,
    required this.atMs,
    this.callsign = '',
    this.exchange = '',
  });

  factory fromJson(Map<String, Object?> json) => AnswerEvent(
    ordinal: json['ordinal']! as int,
    atMs: json['atMs']! as int,
    callsign: (json['callsign'] as String?) ?? '',
    exchange: (json['exchange'] as String?) ?? '',
  );

  final int ordinal;
  final int atMs;
  final String callsign;
  final String exchange;

  Map<String, Object?> toJson() => <String, Object?>{
    'ordinal': ordinal,
    'atMs': atMs,
    'callsign': callsign,
    'exchange': exchange,
  };
}
