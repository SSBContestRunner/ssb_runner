import 'package:ssb_runner/dxcc/dxcc_manager.dart';

/// DXCC entity ids that JIDX treats as "JA" (Japan, Ogasawara, Minami Torishima).
const Set<int> _japanDxccIds = {339, 192, 177};

bool isJapanDxcc(int dxccId) => _japanDxccIds.contains(dxccId);

/// Display text for one station-configured exchange field.
class StationExchangeText {
  const new(this.label, {this.helperText});

  /// UI label, e.g. `CQ Zone`.
  final String label;

  /// Optional one-line hint shown under the input.
  final String? helperText;
}

/// Value constraints and over-the-air width of one exchange field.
class StationExchangeValue {
  const new({this.numeric = true, this.min, this.max, this.audioDigits = 0});

  /// False for fields the operator types as letters (state/province).
  final bool numeric;
  final int? min;
  final int? max;

  /// Leading-zero width used when reading the value over the air.
  /// 0 = read as entered; 2 = CQ/ITU zone and JIDX prefecture; 3 = serial.
  final int audioDigits;
}

/// Callbacks that resolve a default and validate a non-numeric value.
class StationExchangeCallbacks {
  const new({this.derive, this.validator});

  /// Optional default derived from the station callsign + DXCC data.
  final String? Function(String stationCallsign, DxccManager dxccManager)?
  derive;

  /// Optional extra validation for non-numeric fields.
  final bool Function(String value)? validator;
}

/// One station-configured component of the operator's own (sent) exchange.
///
/// The constructor is grouped into cohesive value objects because the strict
/// quality gates cap every constructor at four parameters
/// (docs/design/quality_gates_strict.md §3).
class StationExchangeField {
  const new({
    required this.id,
    required this.text,
    this.value = const StationExchangeValue(),
    this.callbacks = const StationExchangeCallbacks(),
  });

  /// Stable persistence key, e.g. `cqZone` / `ituZone` / `power` / `prefecture`.
  final String id;
  final StationExchangeText text;
  final StationExchangeValue value;
  final StationExchangeCallbacks callbacks;

  String get label => text.label;
  String? get helperText => text.helperText;
  bool get numeric => value.numeric;
  int? get min => value.min;
  int? get max => value.max;
  int get audioDigits => value.audioDigits;
  String? Function(String stationCallsign, DxccManager dxccManager)?
  get derive => callbacks.derive;
  bool Function(String value)? get validator => callbacks.validator;
}

/// Declarative description of what the operator's station sends for a contest,
/// resolved for a specific station callsign (ARRL/JIDX switch on DXCC).
class MyExchangePlan {
  const new({
    required this.fields,
    required this.sendsSerial,
    this.serialDigits = 3,
  });

  final List<StationExchangeField> fields;

  /// True when the contest sends a running serial (only CQ WPX today).
  final bool sendsSerial;
  final int serialDigits;
}

/// Per-contest station exchange values, persisted explicitly by the operator.
/// Derived defaults are deliberately not persisted (see design 3.3).
class StationExchangeConfig {
  const new(this.values);
  factory fromJson(Map<String, Object?> json) {
    final raw = json['values'];
    final map = <String, String>{};
    if (raw is Map) {
      raw.forEach((key, value) {
        if (key is String && value is String) map[key] = value;
      });
    }
    return StationExchangeConfig(map);
  }

  static const empty = StationExchangeConfig({});

  final Map<String, String> values;

  String? operator [](String id) => values[id];

  StationExchangeConfig withValue(String id, String? value) {
    final updated = Map<String, String>.from(values);
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      updated.remove(id);
    } else {
      updated[id] = trimmed;
    }
    return StationExchangeConfig(updated);
  }

  Map<String, Object> toJson() => {'values': values};
}

/// Station-specific inputs every exchange helper resolves values from.
class StationExchangeContext {
  const new({
    required this.config,
    required this.stationCallsign,
    required this.dxccManager,
  });

  final StationExchangeConfig config;
  final String stationCallsign;
  final DxccManager dxccManager;

  /// Explicit configuration wins; otherwise fall back to the derived default.
  String? valueOf(StationExchangeField field) {
    final explicit = config[field.id]?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    return field.derive?.call(stationCallsign, dxccManager);
  }
}
