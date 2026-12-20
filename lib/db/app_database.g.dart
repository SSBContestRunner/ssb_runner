// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $PrefixTableTable extends PrefixTable
    with TableInfo<$PrefixTableTable, PrefixTableData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PrefixTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _callMeta = const VerificationMeta('call');
  @override
  late final GeneratedColumn<String> call = GeneratedColumn<String>(
    'call',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dxccIdMeta = const VerificationMeta('dxccId');
  @override
  late final GeneratedColumn<int> dxccId = GeneratedColumn<int>(
    'dxcc_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _continentMeta = const VerificationMeta(
    'continent',
  );
  @override
  late final GeneratedColumn<String> continent = GeneratedColumn<String>(
    'continent',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _cqzMeta = const VerificationMeta('cqz');
  @override
  late final GeneratedColumn<int> cqz = GeneratedColumn<int>(
    'cqz',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _ituzMeta = const VerificationMeta('ituz');
  @override
  late final GeneratedColumn<int> ituz = GeneratedColumn<int>(
    'ituz',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    call,
    dxccId,
    continent,
    cqz,
    ituz,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'prefix_table';
  @override
  VerificationContext validateIntegrity(
    Insertable<PrefixTableData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('call')) {
      context.handle(
        _callMeta,
        call.isAcceptableOrUnknown(data['call']!, _callMeta),
      );
    } else if (isInserting) {
      context.missing(_callMeta);
    }
    if (data.containsKey('dxcc_id')) {
      context.handle(
        _dxccIdMeta,
        dxccId.isAcceptableOrUnknown(data['dxcc_id']!, _dxccIdMeta),
      );
    } else if (isInserting) {
      context.missing(_dxccIdMeta);
    }
    if (data.containsKey('continent')) {
      context.handle(
        _continentMeta,
        continent.isAcceptableOrUnknown(data['continent']!, _continentMeta),
      );
    } else if (isInserting) {
      context.missing(_continentMeta);
    }
    if (data.containsKey('cqz')) {
      context.handle(
        _cqzMeta,
        cqz.isAcceptableOrUnknown(data['cqz']!, _cqzMeta),
      );
    }
    if (data.containsKey('ituz')) {
      context.handle(
        _ituzMeta,
        ituz.isAcceptableOrUnknown(data['ituz']!, _ituzMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  PrefixTableData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PrefixTableData(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      call: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}call'],
      )!,
      dxccId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}dxcc_id'],
      )!,
      continent: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}continent'],
      )!,
      cqz: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cqz'],
      ),
      ituz: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ituz'],
      ),
    );
  }

  @override
  $PrefixTableTable createAlias(String alias) {
    return $PrefixTableTable(attachedDatabase, alias);
  }
}

class PrefixTableData extends DataClass implements Insertable<PrefixTableData> {
  final int id;
  final String call;
  final int dxccId;
  final String continent;

  /// CQ zone from the cty database; used to default the CQ WW / JIDX exchange.
  final int? cqz;

  /// ITU zone (reserved; the bundled cty asset has no ituz field yet).
  final int? ituz;
  const PrefixTableData({
    required this.id,
    required this.call,
    required this.dxccId,
    required this.continent,
    this.cqz,
    this.ituz,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['call'] = Variable<String>(call);
    map['dxcc_id'] = Variable<int>(dxccId);
    map['continent'] = Variable<String>(continent);
    if (!nullToAbsent || cqz != null) {
      map['cqz'] = Variable<int>(cqz);
    }
    if (!nullToAbsent || ituz != null) {
      map['ituz'] = Variable<int>(ituz);
    }
    return map;
  }

  PrefixTableCompanion toCompanion(bool nullToAbsent) {
    return PrefixTableCompanion(
      id: Value(id),
      call: Value(call),
      dxccId: Value(dxccId),
      continent: Value(continent),
      cqz: cqz == null && nullToAbsent ? const Value.absent() : Value(cqz),
      ituz: ituz == null && nullToAbsent ? const Value.absent() : Value(ituz),
    );
  }

  factory PrefixTableData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PrefixTableData(
      id: serializer.fromJson<int>(json['id']),
      call: serializer.fromJson<String>(json['call']),
      dxccId: serializer.fromJson<int>(json['dxccId']),
      continent: serializer.fromJson<String>(json['continent']),
      cqz: serializer.fromJson<int?>(json['cqz']),
      ituz: serializer.fromJson<int?>(json['ituz']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'call': serializer.toJson<String>(call),
      'dxccId': serializer.toJson<int>(dxccId),
      'continent': serializer.toJson<String>(continent),
      'cqz': serializer.toJson<int?>(cqz),
      'ituz': serializer.toJson<int?>(ituz),
    };
  }

  PrefixTableData copyWith({
    int? id,
    String? call,
    int? dxccId,
    String? continent,
    Value<int?> cqz = const Value.absent(),
    Value<int?> ituz = const Value.absent(),
  }) => PrefixTableData(
    id: id ?? this.id,
    call: call ?? this.call,
    dxccId: dxccId ?? this.dxccId,
    continent: continent ?? this.continent,
    cqz: cqz.present ? cqz.value : this.cqz,
    ituz: ituz.present ? ituz.value : this.ituz,
  );
  PrefixTableData copyWithCompanion(PrefixTableCompanion data) {
    return PrefixTableData(
      id: data.id.present ? data.id.value : this.id,
      call: data.call.present ? data.call.value : this.call,
      dxccId: data.dxccId.present ? data.dxccId.value : this.dxccId,
      continent: data.continent.present ? data.continent.value : this.continent,
      cqz: data.cqz.present ? data.cqz.value : this.cqz,
      ituz: data.ituz.present ? data.ituz.value : this.ituz,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PrefixTableData(')
          ..write('id: $id, ')
          ..write('call: $call, ')
          ..write('dxccId: $dxccId, ')
          ..write('continent: $continent, ')
          ..write('cqz: $cqz, ')
          ..write('ituz: $ituz')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, call, dxccId, continent, cqz, ituz);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PrefixTableData &&
          other.id == this.id &&
          other.call == this.call &&
          other.dxccId == this.dxccId &&
          other.continent == this.continent &&
          other.cqz == this.cqz &&
          other.ituz == this.ituz);
}

class PrefixTableCompanion extends UpdateCompanion<PrefixTableData> {
  final Value<int> id;
  final Value<String> call;
  final Value<int> dxccId;
  final Value<String> continent;
  final Value<int?> cqz;
  final Value<int?> ituz;
  const PrefixTableCompanion({
    this.id = const Value.absent(),
    this.call = const Value.absent(),
    this.dxccId = const Value.absent(),
    this.continent = const Value.absent(),
    this.cqz = const Value.absent(),
    this.ituz = const Value.absent(),
  });
  PrefixTableCompanion.insert({
    this.id = const Value.absent(),
    required String call,
    required int dxccId,
    required String continent,
    this.cqz = const Value.absent(),
    this.ituz = const Value.absent(),
  }) : call = Value(call),
       dxccId = Value(dxccId),
       continent = Value(continent);
  static Insertable<PrefixTableData> custom({
    Expression<int>? id,
    Expression<String>? call,
    Expression<int>? dxccId,
    Expression<String>? continent,
    Expression<int>? cqz,
    Expression<int>? ituz,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (call != null) 'call': call,
      if (dxccId != null) 'dxcc_id': dxccId,
      if (continent != null) 'continent': continent,
      if (cqz != null) 'cqz': cqz,
      if (ituz != null) 'ituz': ituz,
    });
  }

  PrefixTableCompanion copyWith({
    Value<int>? id,
    Value<String>? call,
    Value<int>? dxccId,
    Value<String>? continent,
    Value<int?>? cqz,
    Value<int?>? ituz,
  }) {
    return PrefixTableCompanion(
      id: id ?? this.id,
      call: call ?? this.call,
      dxccId: dxccId ?? this.dxccId,
      continent: continent ?? this.continent,
      cqz: cqz ?? this.cqz,
      ituz: ituz ?? this.ituz,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (call.present) {
      map['call'] = Variable<String>(call.value);
    }
    if (dxccId.present) {
      map['dxcc_id'] = Variable<int>(dxccId.value);
    }
    if (continent.present) {
      map['continent'] = Variable<String>(continent.value);
    }
    if (cqz.present) {
      map['cqz'] = Variable<int>(cqz.value);
    }
    if (ituz.present) {
      map['ituz'] = Variable<int>(ituz.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PrefixTableCompanion(')
          ..write('id: $id, ')
          ..write('call: $call, ')
          ..write('dxccId: $dxccId, ')
          ..write('continent: $continent, ')
          ..write('cqz: $cqz, ')
          ..write('ituz: $ituz')
          ..write(')'))
        .toString();
  }
}

class $QsoTableTable extends QsoTable
    with TableInfo<$QsoTableTable, QsoTableData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $QsoTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _utcInSecondsMeta = const VerificationMeta(
    'utcInSeconds',
  );
  @override
  late final GeneratedColumn<int> utcInSeconds = GeneratedColumn<int>(
    'utc_in_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _runIdMeta = const VerificationMeta('runId');
  @override
  late final GeneratedColumn<String> runId = GeneratedColumn<String>(
    'run_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stationCallsignMeta = const VerificationMeta(
    'stationCallsign',
  );
  @override
  late final GeneratedColumn<String> stationCallsign = GeneratedColumn<String>(
    'station_callsign',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _callsignMeta = const VerificationMeta(
    'callsign',
  );
  @override
  late final GeneratedColumn<String> callsign = GeneratedColumn<String>(
    'callsign',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _callsignCorrectMeta = const VerificationMeta(
    'callsignCorrect',
  );
  @override
  late final GeneratedColumn<String> callsignCorrect = GeneratedColumn<String>(
    'callsign_correct',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _exchangeMeta = const VerificationMeta(
    'exchange',
  );
  @override
  late final GeneratedColumn<String> exchange = GeneratedColumn<String>(
    'exchange',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _exchangeCorrectMeta = const VerificationMeta(
    'exchangeCorrect',
  );
  @override
  late final GeneratedColumn<String> exchangeCorrect = GeneratedColumn<String>(
    'exchange_correct',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _accentDirMeta = const VerificationMeta(
    'accentDir',
  );
  @override
  late final GeneratedColumn<String> accentDir = GeneratedColumn<String>(
    'accent_dir',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _phonicTypeMeta = const VerificationMeta(
    'phonicType',
  );
  @override
  late final GeneratedColumn<String> phonicType = GeneratedColumn<String>(
    'phonic_type',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _callPhonicDirsMeta = const VerificationMeta(
    'callPhonicDirs',
  );
  @override
  late final GeneratedColumn<String> callPhonicDirs = GeneratedColumn<String>(
    'call_phonic_dirs',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _exchangePhonicDirsMeta =
      const VerificationMeta('exchangePhonicDirs');
  @override
  late final GeneratedColumn<String> exchangePhonicDirs =
      GeneratedColumn<String>(
        'exchange_phonic_dirs',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _isMarkedMeta = const VerificationMeta(
    'isMarked',
  );
  @override
  late final GeneratedColumn<bool> isMarked = GeneratedColumn<bool>(
    'is_marked',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_marked" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _exchangeReadTextMeta = const VerificationMeta(
    'exchangeReadText',
  );
  @override
  late final GeneratedColumn<String> exchangeReadText = GeneratedColumn<String>(
    'exchange_read_text',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    utcInSeconds,
    runId,
    stationCallsign,
    callsign,
    callsignCorrect,
    exchange,
    exchangeCorrect,
    accentDir,
    phonicType,
    callPhonicDirs,
    exchangePhonicDirs,
    isMarked,
    exchangeReadText,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'qso_table';
  @override
  VerificationContext validateIntegrity(
    Insertable<QsoTableData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('utc_in_seconds')) {
      context.handle(
        _utcInSecondsMeta,
        utcInSeconds.isAcceptableOrUnknown(
          data['utc_in_seconds']!,
          _utcInSecondsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_utcInSecondsMeta);
    }
    if (data.containsKey('run_id')) {
      context.handle(
        _runIdMeta,
        runId.isAcceptableOrUnknown(data['run_id']!, _runIdMeta),
      );
    } else if (isInserting) {
      context.missing(_runIdMeta);
    }
    if (data.containsKey('station_callsign')) {
      context.handle(
        _stationCallsignMeta,
        stationCallsign.isAcceptableOrUnknown(
          data['station_callsign']!,
          _stationCallsignMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_stationCallsignMeta);
    }
    if (data.containsKey('callsign')) {
      context.handle(
        _callsignMeta,
        callsign.isAcceptableOrUnknown(data['callsign']!, _callsignMeta),
      );
    } else if (isInserting) {
      context.missing(_callsignMeta);
    }
    if (data.containsKey('callsign_correct')) {
      context.handle(
        _callsignCorrectMeta,
        callsignCorrect.isAcceptableOrUnknown(
          data['callsign_correct']!,
          _callsignCorrectMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_callsignCorrectMeta);
    }
    if (data.containsKey('exchange')) {
      context.handle(
        _exchangeMeta,
        exchange.isAcceptableOrUnknown(data['exchange']!, _exchangeMeta),
      );
    } else if (isInserting) {
      context.missing(_exchangeMeta);
    }
    if (data.containsKey('exchange_correct')) {
      context.handle(
        _exchangeCorrectMeta,
        exchangeCorrect.isAcceptableOrUnknown(
          data['exchange_correct']!,
          _exchangeCorrectMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_exchangeCorrectMeta);
    }
    if (data.containsKey('accent_dir')) {
      context.handle(
        _accentDirMeta,
        accentDir.isAcceptableOrUnknown(data['accent_dir']!, _accentDirMeta),
      );
    }
    if (data.containsKey('phonic_type')) {
      context.handle(
        _phonicTypeMeta,
        phonicType.isAcceptableOrUnknown(data['phonic_type']!, _phonicTypeMeta),
      );
    }
    if (data.containsKey('call_phonic_dirs')) {
      context.handle(
        _callPhonicDirsMeta,
        callPhonicDirs.isAcceptableOrUnknown(
          data['call_phonic_dirs']!,
          _callPhonicDirsMeta,
        ),
      );
    }
    if (data.containsKey('exchange_phonic_dirs')) {
      context.handle(
        _exchangePhonicDirsMeta,
        exchangePhonicDirs.isAcceptableOrUnknown(
          data['exchange_phonic_dirs']!,
          _exchangePhonicDirsMeta,
        ),
      );
    }
    if (data.containsKey('is_marked')) {
      context.handle(
        _isMarkedMeta,
        isMarked.isAcceptableOrUnknown(data['is_marked']!, _isMarkedMeta),
      );
    }
    if (data.containsKey('exchange_read_text')) {
      context.handle(
        _exchangeReadTextMeta,
        exchangeReadText.isAcceptableOrUnknown(
          data['exchange_read_text']!,
          _exchangeReadTextMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  QsoTableData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return QsoTableData(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      utcInSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}utc_in_seconds'],
      )!,
      runId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}run_id'],
      )!,
      stationCallsign: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}station_callsign'],
      )!,
      callsign: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}callsign'],
      )!,
      callsignCorrect: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}callsign_correct'],
      )!,
      exchange: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}exchange'],
      )!,
      exchangeCorrect: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}exchange_correct'],
      )!,
      accentDir: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}accent_dir'],
      ),
      phonicType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}phonic_type'],
      ),
      callPhonicDirs: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}call_phonic_dirs'],
      ),
      exchangePhonicDirs: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}exchange_phonic_dirs'],
      ),
      isMarked: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_marked'],
      )!,
      exchangeReadText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}exchange_read_text'],
      ),
    );
  }

  @override
  $QsoTableTable createAlias(String alias) {
    return $QsoTableTable(attachedDatabase, alias);
  }
}

class QsoTableData extends DataClass implements Insertable<QsoTableData> {
  final int id;
  final int utcInSeconds;
  final String runId;
  final String stationCallsign;
  final String callsign;
  final String callsignCorrect;
  final String exchange;
  final String exchangeCorrect;

  /// Accent directory the incoming station was heard in. Null on rows logged
  /// before v7, which makes the QSO voice replay unavailable.
  final String? accentDir;

  /// Phonic mode used when the QSO was played (standard / location / mixed).
  final String? phonicType;

  /// Resolved phonic directory per callsign character, so a mixed-mode replay
  /// reproduces the exact letters that were heard.
  final String? callPhonicDirs;

  /// Resolved phonic directory per exchange character.
  final String? exchangePhonicDirs;

  /// Whether the operator marked this QSO for listening review.
  final bool isMarked;

  /// The formatted exchange text that was actually spoken over the air.
  final String? exchangeReadText;
  const QsoTableData({
    required this.id,
    required this.utcInSeconds,
    required this.runId,
    required this.stationCallsign,
    required this.callsign,
    required this.callsignCorrect,
    required this.exchange,
    required this.exchangeCorrect,
    this.accentDir,
    this.phonicType,
    this.callPhonicDirs,
    this.exchangePhonicDirs,
    required this.isMarked,
    this.exchangeReadText,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['utc_in_seconds'] = Variable<int>(utcInSeconds);
    map['run_id'] = Variable<String>(runId);
    map['station_callsign'] = Variable<String>(stationCallsign);
    map['callsign'] = Variable<String>(callsign);
    map['callsign_correct'] = Variable<String>(callsignCorrect);
    map['exchange'] = Variable<String>(exchange);
    map['exchange_correct'] = Variable<String>(exchangeCorrect);
    if (!nullToAbsent || accentDir != null) {
      map['accent_dir'] = Variable<String>(accentDir);
    }
    if (!nullToAbsent || phonicType != null) {
      map['phonic_type'] = Variable<String>(phonicType);
    }
    if (!nullToAbsent || callPhonicDirs != null) {
      map['call_phonic_dirs'] = Variable<String>(callPhonicDirs);
    }
    if (!nullToAbsent || exchangePhonicDirs != null) {
      map['exchange_phonic_dirs'] = Variable<String>(exchangePhonicDirs);
    }
    map['is_marked'] = Variable<bool>(isMarked);
    if (!nullToAbsent || exchangeReadText != null) {
      map['exchange_read_text'] = Variable<String>(exchangeReadText);
    }
    return map;
  }

  QsoTableCompanion toCompanion(bool nullToAbsent) {
    return QsoTableCompanion(
      id: Value(id),
      utcInSeconds: Value(utcInSeconds),
      runId: Value(runId),
      stationCallsign: Value(stationCallsign),
      callsign: Value(callsign),
      callsignCorrect: Value(callsignCorrect),
      exchange: Value(exchange),
      exchangeCorrect: Value(exchangeCorrect),
      accentDir: accentDir == null && nullToAbsent
          ? const Value.absent()
          : Value(accentDir),
      phonicType: phonicType == null && nullToAbsent
          ? const Value.absent()
          : Value(phonicType),
      callPhonicDirs: callPhonicDirs == null && nullToAbsent
          ? const Value.absent()
          : Value(callPhonicDirs),
      exchangePhonicDirs: exchangePhonicDirs == null && nullToAbsent
          ? const Value.absent()
          : Value(exchangePhonicDirs),
      isMarked: Value(isMarked),
      exchangeReadText: exchangeReadText == null && nullToAbsent
          ? const Value.absent()
          : Value(exchangeReadText),
    );
  }

  factory QsoTableData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return QsoTableData(
      id: serializer.fromJson<int>(json['id']),
      utcInSeconds: serializer.fromJson<int>(json['utcInSeconds']),
      runId: serializer.fromJson<String>(json['runId']),
      stationCallsign: serializer.fromJson<String>(json['stationCallsign']),
      callsign: serializer.fromJson<String>(json['callsign']),
      callsignCorrect: serializer.fromJson<String>(json['callsignCorrect']),
      exchange: serializer.fromJson<String>(json['exchange']),
      exchangeCorrect: serializer.fromJson<String>(json['exchangeCorrect']),
      accentDir: serializer.fromJson<String?>(json['accentDir']),
      phonicType: serializer.fromJson<String?>(json['phonicType']),
      callPhonicDirs: serializer.fromJson<String?>(json['callPhonicDirs']),
      exchangePhonicDirs: serializer.fromJson<String?>(
        json['exchangePhonicDirs'],
      ),
      isMarked: serializer.fromJson<bool>(json['isMarked']),
      exchangeReadText: serializer.fromJson<String?>(json['exchangeReadText']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'utcInSeconds': serializer.toJson<int>(utcInSeconds),
      'runId': serializer.toJson<String>(runId),
      'stationCallsign': serializer.toJson<String>(stationCallsign),
      'callsign': serializer.toJson<String>(callsign),
      'callsignCorrect': serializer.toJson<String>(callsignCorrect),
      'exchange': serializer.toJson<String>(exchange),
      'exchangeCorrect': serializer.toJson<String>(exchangeCorrect),
      'accentDir': serializer.toJson<String?>(accentDir),
      'phonicType': serializer.toJson<String?>(phonicType),
      'callPhonicDirs': serializer.toJson<String?>(callPhonicDirs),
      'exchangePhonicDirs': serializer.toJson<String?>(exchangePhonicDirs),
      'isMarked': serializer.toJson<bool>(isMarked),
      'exchangeReadText': serializer.toJson<String?>(exchangeReadText),
    };
  }

  QsoTableData copyWith({
    int? id,
    int? utcInSeconds,
    String? runId,
    String? stationCallsign,
    String? callsign,
    String? callsignCorrect,
    String? exchange,
    String? exchangeCorrect,
    Value<String?> accentDir = const Value.absent(),
    Value<String?> phonicType = const Value.absent(),
    Value<String?> callPhonicDirs = const Value.absent(),
    Value<String?> exchangePhonicDirs = const Value.absent(),
    bool? isMarked,
    Value<String?> exchangeReadText = const Value.absent(),
  }) => QsoTableData(
    id: id ?? this.id,
    utcInSeconds: utcInSeconds ?? this.utcInSeconds,
    runId: runId ?? this.runId,
    stationCallsign: stationCallsign ?? this.stationCallsign,
    callsign: callsign ?? this.callsign,
    callsignCorrect: callsignCorrect ?? this.callsignCorrect,
    exchange: exchange ?? this.exchange,
    exchangeCorrect: exchangeCorrect ?? this.exchangeCorrect,
    accentDir: accentDir.present ? accentDir.value : this.accentDir,
    phonicType: phonicType.present ? phonicType.value : this.phonicType,
    callPhonicDirs: callPhonicDirs.present
        ? callPhonicDirs.value
        : this.callPhonicDirs,
    exchangePhonicDirs: exchangePhonicDirs.present
        ? exchangePhonicDirs.value
        : this.exchangePhonicDirs,
    isMarked: isMarked ?? this.isMarked,
    exchangeReadText: exchangeReadText.present
        ? exchangeReadText.value
        : this.exchangeReadText,
  );
  QsoTableData copyWithCompanion(QsoTableCompanion data) {
    return QsoTableData(
      id: data.id.present ? data.id.value : this.id,
      utcInSeconds: data.utcInSeconds.present
          ? data.utcInSeconds.value
          : this.utcInSeconds,
      runId: data.runId.present ? data.runId.value : this.runId,
      stationCallsign: data.stationCallsign.present
          ? data.stationCallsign.value
          : this.stationCallsign,
      callsign: data.callsign.present ? data.callsign.value : this.callsign,
      callsignCorrect: data.callsignCorrect.present
          ? data.callsignCorrect.value
          : this.callsignCorrect,
      exchange: data.exchange.present ? data.exchange.value : this.exchange,
      exchangeCorrect: data.exchangeCorrect.present
          ? data.exchangeCorrect.value
          : this.exchangeCorrect,
      accentDir: data.accentDir.present ? data.accentDir.value : this.accentDir,
      phonicType: data.phonicType.present
          ? data.phonicType.value
          : this.phonicType,
      callPhonicDirs: data.callPhonicDirs.present
          ? data.callPhonicDirs.value
          : this.callPhonicDirs,
      exchangePhonicDirs: data.exchangePhonicDirs.present
          ? data.exchangePhonicDirs.value
          : this.exchangePhonicDirs,
      isMarked: data.isMarked.present ? data.isMarked.value : this.isMarked,
      exchangeReadText: data.exchangeReadText.present
          ? data.exchangeReadText.value
          : this.exchangeReadText,
    );
  }

  @override
  String toString() {
    return (StringBuffer('QsoTableData(')
          ..write('id: $id, ')
          ..write('utcInSeconds: $utcInSeconds, ')
          ..write('runId: $runId, ')
          ..write('stationCallsign: $stationCallsign, ')
          ..write('callsign: $callsign, ')
          ..write('callsignCorrect: $callsignCorrect, ')
          ..write('exchange: $exchange, ')
          ..write('exchangeCorrect: $exchangeCorrect, ')
          ..write('accentDir: $accentDir, ')
          ..write('phonicType: $phonicType, ')
          ..write('callPhonicDirs: $callPhonicDirs, ')
          ..write('exchangePhonicDirs: $exchangePhonicDirs, ')
          ..write('isMarked: $isMarked, ')
          ..write('exchangeReadText: $exchangeReadText')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    utcInSeconds,
    runId,
    stationCallsign,
    callsign,
    callsignCorrect,
    exchange,
    exchangeCorrect,
    accentDir,
    phonicType,
    callPhonicDirs,
    exchangePhonicDirs,
    isMarked,
    exchangeReadText,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is QsoTableData &&
          other.id == this.id &&
          other.utcInSeconds == this.utcInSeconds &&
          other.runId == this.runId &&
          other.stationCallsign == this.stationCallsign &&
          other.callsign == this.callsign &&
          other.callsignCorrect == this.callsignCorrect &&
          other.exchange == this.exchange &&
          other.exchangeCorrect == this.exchangeCorrect &&
          other.accentDir == this.accentDir &&
          other.phonicType == this.phonicType &&
          other.callPhonicDirs == this.callPhonicDirs &&
          other.exchangePhonicDirs == this.exchangePhonicDirs &&
          other.isMarked == this.isMarked &&
          other.exchangeReadText == this.exchangeReadText);
}

class QsoTableCompanion extends UpdateCompanion<QsoTableData> {
  final Value<int> id;
  final Value<int> utcInSeconds;
  final Value<String> runId;
  final Value<String> stationCallsign;
  final Value<String> callsign;
  final Value<String> callsignCorrect;
  final Value<String> exchange;
  final Value<String> exchangeCorrect;
  final Value<String?> accentDir;
  final Value<String?> phonicType;
  final Value<String?> callPhonicDirs;
  final Value<String?> exchangePhonicDirs;
  final Value<bool> isMarked;
  final Value<String?> exchangeReadText;
  const QsoTableCompanion({
    this.id = const Value.absent(),
    this.utcInSeconds = const Value.absent(),
    this.runId = const Value.absent(),
    this.stationCallsign = const Value.absent(),
    this.callsign = const Value.absent(),
    this.callsignCorrect = const Value.absent(),
    this.exchange = const Value.absent(),
    this.exchangeCorrect = const Value.absent(),
    this.accentDir = const Value.absent(),
    this.phonicType = const Value.absent(),
    this.callPhonicDirs = const Value.absent(),
    this.exchangePhonicDirs = const Value.absent(),
    this.isMarked = const Value.absent(),
    this.exchangeReadText = const Value.absent(),
  });
  QsoTableCompanion.insert({
    this.id = const Value.absent(),
    required int utcInSeconds,
    required String runId,
    required String stationCallsign,
    required String callsign,
    required String callsignCorrect,
    required String exchange,
    required String exchangeCorrect,
    this.accentDir = const Value.absent(),
    this.phonicType = const Value.absent(),
    this.callPhonicDirs = const Value.absent(),
    this.exchangePhonicDirs = const Value.absent(),
    this.isMarked = const Value.absent(),
    this.exchangeReadText = const Value.absent(),
  }) : utcInSeconds = Value(utcInSeconds),
       runId = Value(runId),
       stationCallsign = Value(stationCallsign),
       callsign = Value(callsign),
       callsignCorrect = Value(callsignCorrect),
       exchange = Value(exchange),
       exchangeCorrect = Value(exchangeCorrect);
  static Insertable<QsoTableData> custom({
    Expression<int>? id,
    Expression<int>? utcInSeconds,
    Expression<String>? runId,
    Expression<String>? stationCallsign,
    Expression<String>? callsign,
    Expression<String>? callsignCorrect,
    Expression<String>? exchange,
    Expression<String>? exchangeCorrect,
    Expression<String>? accentDir,
    Expression<String>? phonicType,
    Expression<String>? callPhonicDirs,
    Expression<String>? exchangePhonicDirs,
    Expression<bool>? isMarked,
    Expression<String>? exchangeReadText,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (utcInSeconds != null) 'utc_in_seconds': utcInSeconds,
      if (runId != null) 'run_id': runId,
      if (stationCallsign != null) 'station_callsign': stationCallsign,
      if (callsign != null) 'callsign': callsign,
      if (callsignCorrect != null) 'callsign_correct': callsignCorrect,
      if (exchange != null) 'exchange': exchange,
      if (exchangeCorrect != null) 'exchange_correct': exchangeCorrect,
      if (accentDir != null) 'accent_dir': accentDir,
      if (phonicType != null) 'phonic_type': phonicType,
      if (callPhonicDirs != null) 'call_phonic_dirs': callPhonicDirs,
      if (exchangePhonicDirs != null)
        'exchange_phonic_dirs': exchangePhonicDirs,
      if (isMarked != null) 'is_marked': isMarked,
      if (exchangeReadText != null) 'exchange_read_text': exchangeReadText,
    });
  }

  QsoTableCompanion copyWith({
    Value<int>? id,
    Value<int>? utcInSeconds,
    Value<String>? runId,
    Value<String>? stationCallsign,
    Value<String>? callsign,
    Value<String>? callsignCorrect,
    Value<String>? exchange,
    Value<String>? exchangeCorrect,
    Value<String?>? accentDir,
    Value<String?>? phonicType,
    Value<String?>? callPhonicDirs,
    Value<String?>? exchangePhonicDirs,
    Value<bool>? isMarked,
    Value<String?>? exchangeReadText,
  }) {
    return QsoTableCompanion(
      id: id ?? this.id,
      utcInSeconds: utcInSeconds ?? this.utcInSeconds,
      runId: runId ?? this.runId,
      stationCallsign: stationCallsign ?? this.stationCallsign,
      callsign: callsign ?? this.callsign,
      callsignCorrect: callsignCorrect ?? this.callsignCorrect,
      exchange: exchange ?? this.exchange,
      exchangeCorrect: exchangeCorrect ?? this.exchangeCorrect,
      accentDir: accentDir ?? this.accentDir,
      phonicType: phonicType ?? this.phonicType,
      callPhonicDirs: callPhonicDirs ?? this.callPhonicDirs,
      exchangePhonicDirs: exchangePhonicDirs ?? this.exchangePhonicDirs,
      isMarked: isMarked ?? this.isMarked,
      exchangeReadText: exchangeReadText ?? this.exchangeReadText,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (utcInSeconds.present) {
      map['utc_in_seconds'] = Variable<int>(utcInSeconds.value);
    }
    if (runId.present) {
      map['run_id'] = Variable<String>(runId.value);
    }
    if (stationCallsign.present) {
      map['station_callsign'] = Variable<String>(stationCallsign.value);
    }
    if (callsign.present) {
      map['callsign'] = Variable<String>(callsign.value);
    }
    if (callsignCorrect.present) {
      map['callsign_correct'] = Variable<String>(callsignCorrect.value);
    }
    if (exchange.present) {
      map['exchange'] = Variable<String>(exchange.value);
    }
    if (exchangeCorrect.present) {
      map['exchange_correct'] = Variable<String>(exchangeCorrect.value);
    }
    if (accentDir.present) {
      map['accent_dir'] = Variable<String>(accentDir.value);
    }
    if (phonicType.present) {
      map['phonic_type'] = Variable<String>(phonicType.value);
    }
    if (callPhonicDirs.present) {
      map['call_phonic_dirs'] = Variable<String>(callPhonicDirs.value);
    }
    if (exchangePhonicDirs.present) {
      map['exchange_phonic_dirs'] = Variable<String>(exchangePhonicDirs.value);
    }
    if (isMarked.present) {
      map['is_marked'] = Variable<bool>(isMarked.value);
    }
    if (exchangeReadText.present) {
      map['exchange_read_text'] = Variable<String>(exchangeReadText.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('QsoTableCompanion(')
          ..write('id: $id, ')
          ..write('utcInSeconds: $utcInSeconds, ')
          ..write('runId: $runId, ')
          ..write('stationCallsign: $stationCallsign, ')
          ..write('callsign: $callsign, ')
          ..write('callsignCorrect: $callsignCorrect, ')
          ..write('exchange: $exchange, ')
          ..write('exchangeCorrect: $exchangeCorrect, ')
          ..write('accentDir: $accentDir, ')
          ..write('phonicType: $phonicType, ')
          ..write('callPhonicDirs: $callPhonicDirs, ')
          ..write('exchangePhonicDirs: $exchangePhonicDirs, ')
          ..write('isMarked: $isMarked, ')
          ..write('exchangeReadText: $exchangeReadText')
          ..write(')'))
        .toString();
  }
}

class $EventLogTableTable extends EventLogTable
    with TableInfo<$EventLogTableTable, EventLogTableData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $EventLogTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _runIdMeta = const VerificationMeta('runId');
  @override
  late final GeneratedColumn<String> runId = GeneratedColumn<String>(
    'run_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _elapsedMsMeta = const VerificationMeta(
    'elapsedMs',
  );
  @override
  late final GeneratedColumn<int> elapsedMs = GeneratedColumn<int>(
    'elapsed_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _eventTypeMeta = const VerificationMeta(
    'eventType',
  );
  @override
  late final GeneratedColumn<String> eventType = GeneratedColumn<String>(
    'event_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtUtcMeta = const VerificationMeta(
    'createdAtUtc',
  );
  @override
  late final GeneratedColumn<int> createdAtUtc = GeneratedColumn<int>(
    'created_at_utc',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    runId,
    elapsedMs,
    eventType,
    payload,
    createdAtUtc,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'event_log_table';
  @override
  VerificationContext validateIntegrity(
    Insertable<EventLogTableData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('run_id')) {
      context.handle(
        _runIdMeta,
        runId.isAcceptableOrUnknown(data['run_id']!, _runIdMeta),
      );
    } else if (isInserting) {
      context.missing(_runIdMeta);
    }
    if (data.containsKey('elapsed_ms')) {
      context.handle(
        _elapsedMsMeta,
        elapsedMs.isAcceptableOrUnknown(data['elapsed_ms']!, _elapsedMsMeta),
      );
    } else if (isInserting) {
      context.missing(_elapsedMsMeta);
    }
    if (data.containsKey('event_type')) {
      context.handle(
        _eventTypeMeta,
        eventType.isAcceptableOrUnknown(data['event_type']!, _eventTypeMeta),
      );
    } else if (isInserting) {
      context.missing(_eventTypeMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    if (data.containsKey('created_at_utc')) {
      context.handle(
        _createdAtUtcMeta,
        createdAtUtc.isAcceptableOrUnknown(
          data['created_at_utc']!,
          _createdAtUtcMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_createdAtUtcMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  EventLogTableData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EventLogTableData(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      runId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}run_id'],
      )!,
      elapsedMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}elapsed_ms'],
      )!,
      eventType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}event_type'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
      createdAtUtc: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at_utc'],
      )!,
    );
  }

  @override
  $EventLogTableTable createAlias(String alias) {
    return $EventLogTableTable(attachedDatabase, alias);
  }
}

class EventLogTableData extends DataClass
    implements Insertable<EventLogTableData> {
  final int id;
  final String runId;
  final int elapsedMs;

  /// answer / submit / nocopy / worked-before
  final String eventType;

  /// JSON: callsign / exchange / pileupCallsigns / mode
  final String payload;
  final int createdAtUtc;
  const EventLogTableData({
    required this.id,
    required this.runId,
    required this.elapsedMs,
    required this.eventType,
    required this.payload,
    required this.createdAtUtc,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['run_id'] = Variable<String>(runId);
    map['elapsed_ms'] = Variable<int>(elapsedMs);
    map['event_type'] = Variable<String>(eventType);
    map['payload'] = Variable<String>(payload);
    map['created_at_utc'] = Variable<int>(createdAtUtc);
    return map;
  }

  EventLogTableCompanion toCompanion(bool nullToAbsent) {
    return EventLogTableCompanion(
      id: Value(id),
      runId: Value(runId),
      elapsedMs: Value(elapsedMs),
      eventType: Value(eventType),
      payload: Value(payload),
      createdAtUtc: Value(createdAtUtc),
    );
  }

  factory EventLogTableData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EventLogTableData(
      id: serializer.fromJson<int>(json['id']),
      runId: serializer.fromJson<String>(json['runId']),
      elapsedMs: serializer.fromJson<int>(json['elapsedMs']),
      eventType: serializer.fromJson<String>(json['eventType']),
      payload: serializer.fromJson<String>(json['payload']),
      createdAtUtc: serializer.fromJson<int>(json['createdAtUtc']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'runId': serializer.toJson<String>(runId),
      'elapsedMs': serializer.toJson<int>(elapsedMs),
      'eventType': serializer.toJson<String>(eventType),
      'payload': serializer.toJson<String>(payload),
      'createdAtUtc': serializer.toJson<int>(createdAtUtc),
    };
  }

  EventLogTableData copyWith({
    int? id,
    String? runId,
    int? elapsedMs,
    String? eventType,
    String? payload,
    int? createdAtUtc,
  }) => EventLogTableData(
    id: id ?? this.id,
    runId: runId ?? this.runId,
    elapsedMs: elapsedMs ?? this.elapsedMs,
    eventType: eventType ?? this.eventType,
    payload: payload ?? this.payload,
    createdAtUtc: createdAtUtc ?? this.createdAtUtc,
  );
  EventLogTableData copyWithCompanion(EventLogTableCompanion data) {
    return EventLogTableData(
      id: data.id.present ? data.id.value : this.id,
      runId: data.runId.present ? data.runId.value : this.runId,
      elapsedMs: data.elapsedMs.present ? data.elapsedMs.value : this.elapsedMs,
      eventType: data.eventType.present ? data.eventType.value : this.eventType,
      payload: data.payload.present ? data.payload.value : this.payload,
      createdAtUtc: data.createdAtUtc.present
          ? data.createdAtUtc.value
          : this.createdAtUtc,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EventLogTableData(')
          ..write('id: $id, ')
          ..write('runId: $runId, ')
          ..write('elapsedMs: $elapsedMs, ')
          ..write('eventType: $eventType, ')
          ..write('payload: $payload, ')
          ..write('createdAtUtc: $createdAtUtc')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, runId, elapsedMs, eventType, payload, createdAtUtc);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EventLogTableData &&
          other.id == this.id &&
          other.runId == this.runId &&
          other.elapsedMs == this.elapsedMs &&
          other.eventType == this.eventType &&
          other.payload == this.payload &&
          other.createdAtUtc == this.createdAtUtc);
}

class EventLogTableCompanion extends UpdateCompanion<EventLogTableData> {
  final Value<int> id;
  final Value<String> runId;
  final Value<int> elapsedMs;
  final Value<String> eventType;
  final Value<String> payload;
  final Value<int> createdAtUtc;
  const EventLogTableCompanion({
    this.id = const Value.absent(),
    this.runId = const Value.absent(),
    this.elapsedMs = const Value.absent(),
    this.eventType = const Value.absent(),
    this.payload = const Value.absent(),
    this.createdAtUtc = const Value.absent(),
  });
  EventLogTableCompanion.insert({
    this.id = const Value.absent(),
    required String runId,
    required int elapsedMs,
    required String eventType,
    required String payload,
    required int createdAtUtc,
  }) : runId = Value(runId),
       elapsedMs = Value(elapsedMs),
       eventType = Value(eventType),
       payload = Value(payload),
       createdAtUtc = Value(createdAtUtc);
  static Insertable<EventLogTableData> custom({
    Expression<int>? id,
    Expression<String>? runId,
    Expression<int>? elapsedMs,
    Expression<String>? eventType,
    Expression<String>? payload,
    Expression<int>? createdAtUtc,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (runId != null) 'run_id': runId,
      if (elapsedMs != null) 'elapsed_ms': elapsedMs,
      if (eventType != null) 'event_type': eventType,
      if (payload != null) 'payload': payload,
      if (createdAtUtc != null) 'created_at_utc': createdAtUtc,
    });
  }

  EventLogTableCompanion copyWith({
    Value<int>? id,
    Value<String>? runId,
    Value<int>? elapsedMs,
    Value<String>? eventType,
    Value<String>? payload,
    Value<int>? createdAtUtc,
  }) {
    return EventLogTableCompanion(
      id: id ?? this.id,
      runId: runId ?? this.runId,
      elapsedMs: elapsedMs ?? this.elapsedMs,
      eventType: eventType ?? this.eventType,
      payload: payload ?? this.payload,
      createdAtUtc: createdAtUtc ?? this.createdAtUtc,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (runId.present) {
      map['run_id'] = Variable<String>(runId.value);
    }
    if (elapsedMs.present) {
      map['elapsed_ms'] = Variable<int>(elapsedMs.value);
    }
    if (eventType.present) {
      map['event_type'] = Variable<String>(eventType.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (createdAtUtc.present) {
      map['created_at_utc'] = Variable<int>(createdAtUtc.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EventLogTableCompanion(')
          ..write('id: $id, ')
          ..write('runId: $runId, ')
          ..write('elapsedMs: $elapsedMs, ')
          ..write('eventType: $eventType, ')
          ..write('payload: $payload, ')
          ..write('createdAtUtc: $createdAtUtc')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $PrefixTableTable prefixTable = $PrefixTableTable(this);
  late final $QsoTableTable qsoTable = $QsoTableTable(this);
  late final $EventLogTableTable eventLogTable = $EventLogTableTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    prefixTable,
    qsoTable,
    eventLogTable,
  ];
}

typedef $$PrefixTableTableCreateCompanionBuilder =
    PrefixTableCompanion Function({
      Value<int> id,
      required String call,
      required int dxccId,
      required String continent,
      Value<int?> cqz,
      Value<int?> ituz,
    });
typedef $$PrefixTableTableUpdateCompanionBuilder =
    PrefixTableCompanion Function({
      Value<int> id,
      Value<String> call,
      Value<int> dxccId,
      Value<String> continent,
      Value<int?> cqz,
      Value<int?> ituz,
    });

class $$PrefixTableTableFilterComposer
    extends Composer<_$AppDatabase, $PrefixTableTable> {
  $$PrefixTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get call => $composableBuilder(
    column: $table.call,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get dxccId => $composableBuilder(
    column: $table.dxccId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get continent => $composableBuilder(
    column: $table.continent,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get cqz => $composableBuilder(
    column: $table.cqz,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get ituz => $composableBuilder(
    column: $table.ituz,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PrefixTableTableOrderingComposer
    extends Composer<_$AppDatabase, $PrefixTableTable> {
  $$PrefixTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get call => $composableBuilder(
    column: $table.call,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get dxccId => $composableBuilder(
    column: $table.dxccId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get continent => $composableBuilder(
    column: $table.continent,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get cqz => $composableBuilder(
    column: $table.cqz,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get ituz => $composableBuilder(
    column: $table.ituz,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PrefixTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $PrefixTableTable> {
  $$PrefixTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get call =>
      $composableBuilder(column: $table.call, builder: (column) => column);

  GeneratedColumn<int> get dxccId =>
      $composableBuilder(column: $table.dxccId, builder: (column) => column);

  GeneratedColumn<String> get continent =>
      $composableBuilder(column: $table.continent, builder: (column) => column);

  GeneratedColumn<int> get cqz =>
      $composableBuilder(column: $table.cqz, builder: (column) => column);

  GeneratedColumn<int> get ituz =>
      $composableBuilder(column: $table.ituz, builder: (column) => column);
}

class $$PrefixTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PrefixTableTable,
          PrefixTableData,
          $$PrefixTableTableFilterComposer,
          $$PrefixTableTableOrderingComposer,
          $$PrefixTableTableAnnotationComposer,
          $$PrefixTableTableCreateCompanionBuilder,
          $$PrefixTableTableUpdateCompanionBuilder,
          (
            PrefixTableData,
            BaseReferences<_$AppDatabase, $PrefixTableTable, PrefixTableData>,
          ),
          PrefixTableData,
          PrefetchHooks Function()
        > {
  $$PrefixTableTableTableManager(_$AppDatabase db, $PrefixTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PrefixTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PrefixTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PrefixTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> call = const Value.absent(),
                Value<int> dxccId = const Value.absent(),
                Value<String> continent = const Value.absent(),
                Value<int?> cqz = const Value.absent(),
                Value<int?> ituz = const Value.absent(),
              }) => PrefixTableCompanion(
                id: id,
                call: call,
                dxccId: dxccId,
                continent: continent,
                cqz: cqz,
                ituz: ituz,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String call,
                required int dxccId,
                required String continent,
                Value<int?> cqz = const Value.absent(),
                Value<int?> ituz = const Value.absent(),
              }) => PrefixTableCompanion.insert(
                id: id,
                call: call,
                dxccId: dxccId,
                continent: continent,
                cqz: cqz,
                ituz: ituz,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PrefixTableTable, PrefixTableData>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $PrefixTableTable,
                    PrefixTableData
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PrefixTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PrefixTableTable,
      PrefixTableData,
      $$PrefixTableTableFilterComposer,
      $$PrefixTableTableOrderingComposer,
      $$PrefixTableTableAnnotationComposer,
      $$PrefixTableTableCreateCompanionBuilder,
      $$PrefixTableTableUpdateCompanionBuilder,
      (
        PrefixTableData,
        BaseReferences<_$AppDatabase, $PrefixTableTable, PrefixTableData>,
      ),
      PrefixTableData,
      PrefetchHooks Function()
    >;
typedef $$QsoTableTableCreateCompanionBuilder = QsoTableCompanion Function({
  Value<int> id,
  required int utcInSeconds,
  required String runId,
  required String stationCallsign,
  required String callsign,
  required String callsignCorrect,
  required String exchange,
  required String exchangeCorrect,
  Value<String?> accentDir,
  Value<String?> phonicType,
  Value<String?> callPhonicDirs,
  Value<String?> exchangePhonicDirs,
  Value<bool> isMarked,
  Value<String?> exchangeReadText,
});
typedef $$QsoTableTableUpdateCompanionBuilder = QsoTableCompanion Function({
  Value<int> id,
  Value<int> utcInSeconds,
  Value<String> runId,
  Value<String> stationCallsign,
  Value<String> callsign,
  Value<String> callsignCorrect,
  Value<String> exchange,
  Value<String> exchangeCorrect,
  Value<String?> accentDir,
  Value<String?> phonicType,
  Value<String?> callPhonicDirs,
  Value<String?> exchangePhonicDirs,
  Value<bool> isMarked,
  Value<String?> exchangeReadText,
});

class $$QsoTableTableFilterComposer
    extends Composer<_$AppDatabase, $QsoTableTable> {
  $$QsoTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get utcInSeconds => $composableBuilder(
    column: $table.utcInSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get stationCallsign => $composableBuilder(
    column: $table.stationCallsign,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get callsign => $composableBuilder(
    column: $table.callsign,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get callsignCorrect => $composableBuilder(
    column: $table.callsignCorrect,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get exchange => $composableBuilder(
    column: $table.exchange,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get exchangeCorrect => $composableBuilder(
    column: $table.exchangeCorrect,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get accentDir => $composableBuilder(
    column: $table.accentDir,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get phonicType => $composableBuilder(
    column: $table.phonicType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get callPhonicDirs => $composableBuilder(
    column: $table.callPhonicDirs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get exchangePhonicDirs => $composableBuilder(
    column: $table.exchangePhonicDirs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isMarked => $composableBuilder(
    column: $table.isMarked,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get exchangeReadText => $composableBuilder(
    column: $table.exchangeReadText,
    builder: (column) => ColumnFilters(column),
  );
}

class $$QsoTableTableOrderingComposer
    extends Composer<_$AppDatabase, $QsoTableTable> {
  $$QsoTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get utcInSeconds => $composableBuilder(
    column: $table.utcInSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get stationCallsign => $composableBuilder(
    column: $table.stationCallsign,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get callsign => $composableBuilder(
    column: $table.callsign,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get callsignCorrect => $composableBuilder(
    column: $table.callsignCorrect,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get exchange => $composableBuilder(
    column: $table.exchange,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get exchangeCorrect => $composableBuilder(
    column: $table.exchangeCorrect,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get accentDir => $composableBuilder(
    column: $table.accentDir,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get phonicType => $composableBuilder(
    column: $table.phonicType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get callPhonicDirs => $composableBuilder(
    column: $table.callPhonicDirs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get exchangePhonicDirs => $composableBuilder(
    column: $table.exchangePhonicDirs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isMarked => $composableBuilder(
    column: $table.isMarked,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get exchangeReadText => $composableBuilder(
    column: $table.exchangeReadText,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$QsoTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $QsoTableTable> {
  $$QsoTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get utcInSeconds => $composableBuilder(
    column: $table.utcInSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => column);

  GeneratedColumn<String> get stationCallsign => $composableBuilder(
    column: $table.stationCallsign,
    builder: (column) => column,
  );

  GeneratedColumn<String> get callsign =>
      $composableBuilder(column: $table.callsign, builder: (column) => column);

  GeneratedColumn<String> get callsignCorrect => $composableBuilder(
    column: $table.callsignCorrect,
    builder: (column) => column,
  );

  GeneratedColumn<String> get exchange =>
      $composableBuilder(column: $table.exchange, builder: (column) => column);

  GeneratedColumn<String> get exchangeCorrect => $composableBuilder(
    column: $table.exchangeCorrect,
    builder: (column) => column,
  );

  GeneratedColumn<String> get accentDir =>
      $composableBuilder(column: $table.accentDir, builder: (column) => column);

  GeneratedColumn<String> get phonicType => $composableBuilder(
    column: $table.phonicType,
    builder: (column) => column,
  );

  GeneratedColumn<String> get callPhonicDirs => $composableBuilder(
    column: $table.callPhonicDirs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get exchangePhonicDirs => $composableBuilder(
    column: $table.exchangePhonicDirs,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get isMarked =>
      $composableBuilder(column: $table.isMarked, builder: (column) => column);

  GeneratedColumn<String> get exchangeReadText => $composableBuilder(
    column: $table.exchangeReadText,
    builder: (column) => column,
  );
}

class $$QsoTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $QsoTableTable,
          QsoTableData,
          $$QsoTableTableFilterComposer,
          $$QsoTableTableOrderingComposer,
          $$QsoTableTableAnnotationComposer,
          $$QsoTableTableCreateCompanionBuilder,
          $$QsoTableTableUpdateCompanionBuilder,
          (
            QsoTableData,
            BaseReferences<_$AppDatabase, $QsoTableTable, QsoTableData>,
          ),
          QsoTableData,
          PrefetchHooks Function()
        > {
  $$QsoTableTableTableManager(_$AppDatabase db, $QsoTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$QsoTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$QsoTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$QsoTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> utcInSeconds = const Value.absent(),
                Value<String> runId = const Value.absent(),
                Value<String> stationCallsign = const Value.absent(),
                Value<String> callsign = const Value.absent(),
                Value<String> callsignCorrect = const Value.absent(),
                Value<String> exchange = const Value.absent(),
                Value<String> exchangeCorrect = const Value.absent(),
                Value<String?> accentDir = const Value.absent(),
                Value<String?> phonicType = const Value.absent(),
                Value<String?> callPhonicDirs = const Value.absent(),
                Value<String?> exchangePhonicDirs = const Value.absent(),
                Value<bool> isMarked = const Value.absent(),
                Value<String?> exchangeReadText = const Value.absent(),
              }) => QsoTableCompanion(
                id: id,
                utcInSeconds: utcInSeconds,
                runId: runId,
                stationCallsign: stationCallsign,
                callsign: callsign,
                callsignCorrect: callsignCorrect,
                exchange: exchange,
                exchangeCorrect: exchangeCorrect,
                accentDir: accentDir,
                phonicType: phonicType,
                callPhonicDirs: callPhonicDirs,
                exchangePhonicDirs: exchangePhonicDirs,
                isMarked: isMarked,
                exchangeReadText: exchangeReadText,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int utcInSeconds,
                required String runId,
                required String stationCallsign,
                required String callsign,
                required String callsignCorrect,
                required String exchange,
                required String exchangeCorrect,
                Value<String?> accentDir = const Value.absent(),
                Value<String?> phonicType = const Value.absent(),
                Value<String?> callPhonicDirs = const Value.absent(),
                Value<String?> exchangePhonicDirs = const Value.absent(),
                Value<bool> isMarked = const Value.absent(),
                Value<String?> exchangeReadText = const Value.absent(),
              }) => QsoTableCompanion.insert(
                id: id,
                utcInSeconds: utcInSeconds,
                runId: runId,
                stationCallsign: stationCallsign,
                callsign: callsign,
                callsignCorrect: callsignCorrect,
                exchange: exchange,
                exchangeCorrect: exchangeCorrect,
                accentDir: accentDir,
                phonicType: phonicType,
                callPhonicDirs: callPhonicDirs,
                exchangePhonicDirs: exchangePhonicDirs,
                isMarked: isMarked,
                exchangeReadText: exchangeReadText,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$QsoTableTable, QsoTableData>(table),
                  BaseReferences<_$AppDatabase, $QsoTableTable, QsoTableData>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$QsoTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $QsoTableTable,
      QsoTableData,
      $$QsoTableTableFilterComposer,
      $$QsoTableTableOrderingComposer,
      $$QsoTableTableAnnotationComposer,
      $$QsoTableTableCreateCompanionBuilder,
      $$QsoTableTableUpdateCompanionBuilder,
      (
        QsoTableData,
        BaseReferences<_$AppDatabase, $QsoTableTable, QsoTableData>,
      ),
      QsoTableData,
      PrefetchHooks Function()
    >;
typedef $$EventLogTableTableCreateCompanionBuilder =
    EventLogTableCompanion Function({
      Value<int> id,
      required String runId,
      required int elapsedMs,
      required String eventType,
      required String payload,
      required int createdAtUtc,
    });
typedef $$EventLogTableTableUpdateCompanionBuilder =
    EventLogTableCompanion Function({
      Value<int> id,
      Value<String> runId,
      Value<int> elapsedMs,
      Value<String> eventType,
      Value<String> payload,
      Value<int> createdAtUtc,
    });

class $$EventLogTableTableFilterComposer
    extends Composer<_$AppDatabase, $EventLogTableTable> {
  $$EventLogTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get elapsedMs => $composableBuilder(
    column: $table.elapsedMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get eventType => $composableBuilder(
    column: $table.eventType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAtUtc => $composableBuilder(
    column: $table.createdAtUtc,
    builder: (column) => ColumnFilters(column),
  );
}

class $$EventLogTableTableOrderingComposer
    extends Composer<_$AppDatabase, $EventLogTableTable> {
  $$EventLogTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get elapsedMs => $composableBuilder(
    column: $table.elapsedMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get eventType => $composableBuilder(
    column: $table.eventType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAtUtc => $composableBuilder(
    column: $table.createdAtUtc,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$EventLogTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $EventLogTableTable> {
  $$EventLogTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => column);

  GeneratedColumn<int> get elapsedMs =>
      $composableBuilder(column: $table.elapsedMs, builder: (column) => column);

  GeneratedColumn<String> get eventType =>
      $composableBuilder(column: $table.eventType, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<int> get createdAtUtc => $composableBuilder(
    column: $table.createdAtUtc,
    builder: (column) => column,
  );
}

class $$EventLogTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $EventLogTableTable,
          EventLogTableData,
          $$EventLogTableTableFilterComposer,
          $$EventLogTableTableOrderingComposer,
          $$EventLogTableTableAnnotationComposer,
          $$EventLogTableTableCreateCompanionBuilder,
          $$EventLogTableTableUpdateCompanionBuilder,
          (
            EventLogTableData,
            BaseReferences<
              _$AppDatabase,
              $EventLogTableTable,
              EventLogTableData
            >,
          ),
          EventLogTableData,
          PrefetchHooks Function()
        > {
  $$EventLogTableTableTableManager(_$AppDatabase db, $EventLogTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$EventLogTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$EventLogTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$EventLogTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> runId = const Value.absent(),
                Value<int> elapsedMs = const Value.absent(),
                Value<String> eventType = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> createdAtUtc = const Value.absent(),
              }) => EventLogTableCompanion(
                id: id,
                runId: runId,
                elapsedMs: elapsedMs,
                eventType: eventType,
                payload: payload,
                createdAtUtc: createdAtUtc,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String runId,
                required int elapsedMs,
                required String eventType,
                required String payload,
                required int createdAtUtc,
              }) => EventLogTableCompanion.insert(
                id: id,
                runId: runId,
                elapsedMs: elapsedMs,
                eventType: eventType,
                payload: payload,
                createdAtUtc: createdAtUtc,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$EventLogTableTable, EventLogTableData>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $EventLogTableTable,
                    EventLogTableData
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$EventLogTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $EventLogTableTable,
      EventLogTableData,
      $$EventLogTableTableFilterComposer,
      $$EventLogTableTableOrderingComposer,
      $$EventLogTableTableAnnotationComposer,
      $$EventLogTableTableCreateCompanionBuilder,
      $$EventLogTableTableUpdateCompanionBuilder,
      (
        EventLogTableData,
        BaseReferences<_$AppDatabase, $EventLogTableTable, EventLogTableData>,
      ),
      EventLogTableData,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$PrefixTableTableTableManager get prefixTable =>
      $$PrefixTableTableTableManager(_db, _db.prefixTable);
  $$QsoTableTableTableManager get qsoTable =>
      $$QsoTableTableTableManager(_db, _db.qsoTable);
  $$EventLogTableTableTableManager get eventLogTable =>
      $$EventLogTableTableTableManager(_db, _db.eventLogTable);
}

class $PracticeRunTableTable extends PracticeRunTable
    with TableInfo<$PracticeRunTableTable, PracticeRunTableData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PracticeRunTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _runIdMeta = const VerificationMeta('runId');
  @override
  late final GeneratedColumn<String> runId = GeneratedColumn<String>(
    'run_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startedAtUtcMeta = const VerificationMeta(
    'startedAtUtc',
  );
  @override
  late final GeneratedColumn<int> startedAtUtc = GeneratedColumn<int>(
    'started_at_utc',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _startedAtEstimatedMeta =
      const VerificationMeta('startedAtEstimated');
  @override
  late final GeneratedColumn<bool> startedAtEstimated = GeneratedColumn<bool>(
    'started_at_estimated',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("started_at_estimated" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _endedAtUtcMeta = const VerificationMeta(
    'endedAtUtc',
  );
  @override
  late final GeneratedColumn<int> endedAtUtc = GeneratedColumn<int>(
    'ended_at_utc',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _contestIdMeta = const VerificationMeta(
    'contestId',
  );
  @override
  late final GeneratedColumn<String> contestId = GeneratedColumn<String>(
    'contest_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _contestNameMeta = const VerificationMeta(
    'contestName',
  );
  @override
  late final GeneratedColumn<String> contestName = GeneratedColumn<String>(
    'contest_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _modeIdMeta = const VerificationMeta('modeId');
  @override
  late final GeneratedColumn<String> modeId = GeneratedColumn<String>(
    'mode_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _difficultyIdMeta = const VerificationMeta(
    'difficultyId',
  );
  @override
  late final GeneratedColumn<String> difficultyId = GeneratedColumn<String>(
    'difficulty_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _reviewJsonMeta = const VerificationMeta(
    'reviewJson',
  );
  @override
  late final GeneratedColumn<String> reviewJson = GeneratedColumn<String>(
    'review_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _summarySourceMeta = const VerificationMeta(
    'summarySource',
  );
  @override
  late final GeneratedColumn<String> summarySource = GeneratedColumn<String>(
    'summary_source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _effectiveQsoCountMeta = const VerificationMeta(
    'effectiveQsoCount',
  );
  @override
  late final GeneratedColumn<int> effectiveQsoCount = GeneratedColumn<int>(
    'effective_qso_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _correctQsoCountMeta = const VerificationMeta(
    'correctQsoCount',
  );
  @override
  late final GeneratedColumn<int> correctQsoCount = GeneratedColumn<int>(
    'correct_qso_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _totalRecordCountMeta = const VerificationMeta(
    'totalRecordCount',
  );
  @override
  late final GeneratedColumn<int> totalRecordCount = GeneratedColumn<int>(
    'total_record_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _errorRecordCountMeta = const VerificationMeta(
    'errorRecordCount',
  );
  @override
  late final GeneratedColumn<int> errorRecordCount = GeneratedColumn<int>(
    'error_record_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _markedRecordCountMeta = const VerificationMeta(
    'markedRecordCount',
  );
  @override
  late final GeneratedColumn<int> markedRecordCount = GeneratedColumn<int>(
    'marked_record_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    runId,
    startedAtUtc,
    startedAtEstimated,
    endedAtUtc,
    contestId,
    contestName,
    modeId,
    difficultyId,
    reviewJson,
    summarySource,
    effectiveQsoCount,
    correctQsoCount,
    totalRecordCount,
    errorRecordCount,
    markedRecordCount,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'practice_run_table';
  @override
  VerificationContext validateIntegrity(
    Insertable<PracticeRunTableData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('run_id')) {
      context.handle(
        _runIdMeta,
        runId.isAcceptableOrUnknown(data['run_id']!, _runIdMeta),
      );
    } else if (isInserting) {
      context.missing(_runIdMeta);
    }
    if (data.containsKey('started_at_utc')) {
      context.handle(
        _startedAtUtcMeta,
        startedAtUtc.isAcceptableOrUnknown(
          data['started_at_utc']!,
          _startedAtUtcMeta,
        ),
      );
    }
    if (data.containsKey('started_at_estimated')) {
      context.handle(
        _startedAtEstimatedMeta,
        startedAtEstimated.isAcceptableOrUnknown(
          data['started_at_estimated']!,
          _startedAtEstimatedMeta,
        ),
      );
    }
    if (data.containsKey('ended_at_utc')) {
      context.handle(
        _endedAtUtcMeta,
        endedAtUtc.isAcceptableOrUnknown(
          data['ended_at_utc']!,
          _endedAtUtcMeta,
        ),
      );
    }
    if (data.containsKey('contest_id')) {
      context.handle(
        _contestIdMeta,
        contestId.isAcceptableOrUnknown(data['contest_id']!, _contestIdMeta),
      );
    }
    if (data.containsKey('contest_name')) {
      context.handle(
        _contestNameMeta,
        contestName.isAcceptableOrUnknown(
          data['contest_name']!,
          _contestNameMeta,
        ),
      );
    }
    if (data.containsKey('mode_id')) {
      context.handle(
        _modeIdMeta,
        modeId.isAcceptableOrUnknown(data['mode_id']!, _modeIdMeta),
      );
    }
    if (data.containsKey('difficulty_id')) {
      context.handle(
        _difficultyIdMeta,
        difficultyId.isAcceptableOrUnknown(
          data['difficulty_id']!,
          _difficultyIdMeta,
        ),
      );
    }
    if (data.containsKey('review_json')) {
      context.handle(
        _reviewJsonMeta,
        reviewJson.isAcceptableOrUnknown(data['review_json']!, _reviewJsonMeta),
      );
    }
    if (data.containsKey('summary_source')) {
      context.handle(
        _summarySourceMeta,
        summarySource.isAcceptableOrUnknown(
          data['summary_source']!,
          _summarySourceMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_summarySourceMeta);
    }
    if (data.containsKey('effective_qso_count')) {
      context.handle(
        _effectiveQsoCountMeta,
        effectiveQsoCount.isAcceptableOrUnknown(
          data['effective_qso_count']!,
          _effectiveQsoCountMeta,
        ),
      );
    }
    if (data.containsKey('correct_qso_count')) {
      context.handle(
        _correctQsoCountMeta,
        correctQsoCount.isAcceptableOrUnknown(
          data['correct_qso_count']!,
          _correctQsoCountMeta,
        ),
      );
    }
    if (data.containsKey('total_record_count')) {
      context.handle(
        _totalRecordCountMeta,
        totalRecordCount.isAcceptableOrUnknown(
          data['total_record_count']!,
          _totalRecordCountMeta,
        ),
      );
    }
    if (data.containsKey('error_record_count')) {
      context.handle(
        _errorRecordCountMeta,
        errorRecordCount.isAcceptableOrUnknown(
          data['error_record_count']!,
          _errorRecordCountMeta,
        ),
      );
    }
    if (data.containsKey('marked_record_count')) {
      context.handle(
        _markedRecordCountMeta,
        markedRecordCount.isAcceptableOrUnknown(
          data['marked_record_count']!,
          _markedRecordCountMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {runId};
  @override
  PracticeRunTableData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PracticeRunTableData(
      runId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}run_id'],
      )!,
      startedAtUtc: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}started_at_utc'],
      ),
      startedAtEstimated: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}started_at_estimated'],
      )!,
      endedAtUtc: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ended_at_utc'],
      ),
      contestId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}contest_id'],
      ),
      contestName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}contest_name'],
      ),
      modeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mode_id'],
      ),
      difficultyId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}difficulty_id'],
      ),
      reviewJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}review_json'],
      ),
      summarySource: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summary_source'],
      )!,
      effectiveQsoCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}effective_qso_count'],
      )!,
      correctQsoCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}correct_qso_count'],
      )!,
      totalRecordCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}total_record_count'],
      )!,
      errorRecordCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}error_record_count'],
      )!,
      markedRecordCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}marked_record_count'],
      )!,
    );
  }

  @override
  $PracticeRunTableTable createAlias(String alias) {
    return $PracticeRunTableTable(attachedDatabase, alias);
  }
}

class PracticeRunTableData extends DataClass
    implements Insertable<PracticeRunTableData> {
  final String runId;

  /// Start time in milliseconds since the Unix epoch (UTC), when known.
  final int? startedAtUtc;

  /// True when [startedAtUtc] is derived from the run-start event write time
  /// rather than the run snapshot.
  final bool startedAtEstimated;
  final int? endedAtUtc;
  final String? contestId;
  final String? contestName;
  final String? modeId;
  final String? difficultyId;

  /// Encoded `TrainingRunReview` snapshot, or null for a partial recovery.
  final String? reviewJson;

  /// `review` / `header` / `qso` — where the catalogue row came from.
  final String summarySource;

  /// Effective QSO count (deduplicated, matching the review score line).
  final int effectiveQsoCount;

  /// Correct effective QSOs, matching the review score line.
  final int correctQsoCount;

  /// Every QSO row actually stored for the run, including duplicates.
  final int totalRecordCount;

  /// Actual QSO records with a callsign or exchange error.
  final int errorRecordCount;

  /// Actual QSO records currently marked for review.
  final int markedRecordCount;
  const PracticeRunTableData({
    required this.runId,
    this.startedAtUtc,
    required this.startedAtEstimated,
    this.endedAtUtc,
    this.contestId,
    this.contestName,
    this.modeId,
    this.difficultyId,
    this.reviewJson,
    required this.summarySource,
    required this.effectiveQsoCount,
    required this.correctQsoCount,
    required this.totalRecordCount,
    required this.errorRecordCount,
    required this.markedRecordCount,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['run_id'] = Variable<String>(runId);
    if (!nullToAbsent || startedAtUtc != null) {
      map['started_at_utc'] = Variable<int>(startedAtUtc);
    }
    map['started_at_estimated'] = Variable<bool>(startedAtEstimated);
    if (!nullToAbsent || endedAtUtc != null) {
      map['ended_at_utc'] = Variable<int>(endedAtUtc);
    }
    if (!nullToAbsent || contestId != null) {
      map['contest_id'] = Variable<String>(contestId);
    }
    if (!nullToAbsent || contestName != null) {
      map['contest_name'] = Variable<String>(contestName);
    }
    if (!nullToAbsent || modeId != null) {
      map['mode_id'] = Variable<String>(modeId);
    }
    if (!nullToAbsent || difficultyId != null) {
      map['difficulty_id'] = Variable<String>(difficultyId);
    }
    if (!nullToAbsent || reviewJson != null) {
      map['review_json'] = Variable<String>(reviewJson);
    }
    map['summary_source'] = Variable<String>(summarySource);
    map['effective_qso_count'] = Variable<int>(effectiveQsoCount);
    map['correct_qso_count'] = Variable<int>(correctQsoCount);
    map['total_record_count'] = Variable<int>(totalRecordCount);
    map['error_record_count'] = Variable<int>(errorRecordCount);
    map['marked_record_count'] = Variable<int>(markedRecordCount);
    return map;
  }

  PracticeRunTableCompanion toCompanion(bool nullToAbsent) {
    return PracticeRunTableCompanion(
      runId: Value(runId),
      startedAtUtc: startedAtUtc == null && nullToAbsent
          ? const Value.absent()
          : Value(startedAtUtc),
      startedAtEstimated: Value(startedAtEstimated),
      endedAtUtc: endedAtUtc == null && nullToAbsent
          ? const Value.absent()
          : Value(endedAtUtc),
      contestId: contestId == null && nullToAbsent
          ? const Value.absent()
          : Value(contestId),
      contestName: contestName == null && nullToAbsent
          ? const Value.absent()
          : Value(contestName),
      modeId: modeId == null && nullToAbsent
          ? const Value.absent()
          : Value(modeId),
      difficultyId: difficultyId == null && nullToAbsent
          ? const Value.absent()
          : Value(difficultyId),
      reviewJson: reviewJson == null && nullToAbsent
          ? const Value.absent()
          : Value(reviewJson),
      summarySource: Value(summarySource),
      effectiveQsoCount: Value(effectiveQsoCount),
      correctQsoCount: Value(correctQsoCount),
      totalRecordCount: Value(totalRecordCount),
      errorRecordCount: Value(errorRecordCount),
      markedRecordCount: Value(markedRecordCount),
    );
  }

  factory PracticeRunTableData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PracticeRunTableData(
      runId: serializer.fromJson<String>(json['runId']),
      startedAtUtc: serializer.fromJson<int?>(json['startedAtUtc']),
      startedAtEstimated: serializer.fromJson<bool>(json['startedAtEstimated']),
      endedAtUtc: serializer.fromJson<int?>(json['endedAtUtc']),
      contestId: serializer.fromJson<String?>(json['contestId']),
      contestName: serializer.fromJson<String?>(json['contestName']),
      modeId: serializer.fromJson<String?>(json['modeId']),
      difficultyId: serializer.fromJson<String?>(json['difficultyId']),
      reviewJson: serializer.fromJson<String?>(json['reviewJson']),
      summarySource: serializer.fromJson<String>(json['summarySource']),
      effectiveQsoCount: serializer.fromJson<int>(json['effectiveQsoCount']),
      correctQsoCount: serializer.fromJson<int>(json['correctQsoCount']),
      totalRecordCount: serializer.fromJson<int>(json['totalRecordCount']),
      errorRecordCount: serializer.fromJson<int>(json['errorRecordCount']),
      markedRecordCount: serializer.fromJson<int>(json['markedRecordCount']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'runId': serializer.toJson<String>(runId),
      'startedAtUtc': serializer.toJson<int?>(startedAtUtc),
      'startedAtEstimated': serializer.toJson<bool>(startedAtEstimated),
      'endedAtUtc': serializer.toJson<int?>(endedAtUtc),
      'contestId': serializer.toJson<String?>(contestId),
      'contestName': serializer.toJson<String?>(contestName),
      'modeId': serializer.toJson<String?>(modeId),
      'difficultyId': serializer.toJson<String?>(difficultyId),
      'reviewJson': serializer.toJson<String?>(reviewJson),
      'summarySource': serializer.toJson<String>(summarySource),
      'effectiveQsoCount': serializer.toJson<int>(effectiveQsoCount),
      'correctQsoCount': serializer.toJson<int>(correctQsoCount),
      'totalRecordCount': serializer.toJson<int>(totalRecordCount),
      'errorRecordCount': serializer.toJson<int>(errorRecordCount),
      'markedRecordCount': serializer.toJson<int>(markedRecordCount),
    };
  }

  PracticeRunTableData copyWith({
    String? runId,
    Value<int?> startedAtUtc = const Value.absent(),
    bool? startedAtEstimated,
    Value<int?> endedAtUtc = const Value.absent(),
    Value<String?> contestId = const Value.absent(),
    Value<String?> contestName = const Value.absent(),
    Value<String?> modeId = const Value.absent(),
    Value<String?> difficultyId = const Value.absent(),
    Value<String?> reviewJson = const Value.absent(),
    String? summarySource,
    int? effectiveQsoCount,
    int? correctQsoCount,
    int? totalRecordCount,
    int? errorRecordCount,
    int? markedRecordCount,
  }) => PracticeRunTableData(
    runId: runId ?? this.runId,
    startedAtUtc: startedAtUtc.present ? startedAtUtc.value : this.startedAtUtc,
    startedAtEstimated: startedAtEstimated ?? this.startedAtEstimated,
    endedAtUtc: endedAtUtc.present ? endedAtUtc.value : this.endedAtUtc,
    contestId: contestId.present ? contestId.value : this.contestId,
    contestName: contestName.present ? contestName.value : this.contestName,
    modeId: modeId.present ? modeId.value : this.modeId,
    difficultyId: difficultyId.present ? difficultyId.value : this.difficultyId,
    reviewJson: reviewJson.present ? reviewJson.value : this.reviewJson,
    summarySource: summarySource ?? this.summarySource,
    effectiveQsoCount: effectiveQsoCount ?? this.effectiveQsoCount,
    correctQsoCount: correctQsoCount ?? this.correctQsoCount,
    totalRecordCount: totalRecordCount ?? this.totalRecordCount,
    errorRecordCount: errorRecordCount ?? this.errorRecordCount,
    markedRecordCount: markedRecordCount ?? this.markedRecordCount,
  );
  PracticeRunTableData copyWithCompanion(PracticeRunTableCompanion data) {
    return PracticeRunTableData(
      runId: data.runId.present ? data.runId.value : this.runId,
      startedAtUtc: data.startedAtUtc.present
          ? data.startedAtUtc.value
          : this.startedAtUtc,
      startedAtEstimated: data.startedAtEstimated.present
          ? data.startedAtEstimated.value
          : this.startedAtEstimated,
      endedAtUtc: data.endedAtUtc.present
          ? data.endedAtUtc.value
          : this.endedAtUtc,
      contestId: data.contestId.present ? data.contestId.value : this.contestId,
      contestName: data.contestName.present
          ? data.contestName.value
          : this.contestName,
      modeId: data.modeId.present ? data.modeId.value : this.modeId,
      difficultyId: data.difficultyId.present
          ? data.difficultyId.value
          : this.difficultyId,
      reviewJson: data.reviewJson.present
          ? data.reviewJson.value
          : this.reviewJson,
      summarySource: data.summarySource.present
          ? data.summarySource.value
          : this.summarySource,
      effectiveQsoCount: data.effectiveQsoCount.present
          ? data.effectiveQsoCount.value
          : this.effectiveQsoCount,
      correctQsoCount: data.correctQsoCount.present
          ? data.correctQsoCount.value
          : this.correctQsoCount,
      totalRecordCount: data.totalRecordCount.present
          ? data.totalRecordCount.value
          : this.totalRecordCount,
      errorRecordCount: data.errorRecordCount.present
          ? data.errorRecordCount.value
          : this.errorRecordCount,
      markedRecordCount: data.markedRecordCount.present
          ? data.markedRecordCount.value
          : this.markedRecordCount,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PracticeRunTableData(')
          ..write('runId: $runId, ')
          ..write('startedAtUtc: $startedAtUtc, ')
          ..write('startedAtEstimated: $startedAtEstimated, ')
          ..write('endedAtUtc: $endedAtUtc, ')
          ..write('contestId: $contestId, ')
          ..write('contestName: $contestName, ')
          ..write('modeId: $modeId, ')
          ..write('difficultyId: $difficultyId, ')
          ..write('reviewJson: $reviewJson, ')
          ..write('summarySource: $summarySource, ')
          ..write('effectiveQsoCount: $effectiveQsoCount, ')
          ..write('correctQsoCount: $correctQsoCount, ')
          ..write('totalRecordCount: $totalRecordCount, ')
          ..write('errorRecordCount: $errorRecordCount, ')
          ..write('markedRecordCount: $markedRecordCount')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    runId,
    startedAtUtc,
    startedAtEstimated,
    endedAtUtc,
    contestId,
    contestName,
    modeId,
    difficultyId,
    reviewJson,
    summarySource,
    effectiveQsoCount,
    correctQsoCount,
    totalRecordCount,
    errorRecordCount,
    markedRecordCount,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PracticeRunTableData &&
          other.runId == this.runId &&
          other.startedAtUtc == this.startedAtUtc &&
          other.startedAtEstimated == this.startedAtEstimated &&
          other.endedAtUtc == this.endedAtUtc &&
          other.contestId == this.contestId &&
          other.contestName == this.contestName &&
          other.modeId == this.modeId &&
          other.difficultyId == this.difficultyId &&
          other.reviewJson == this.reviewJson &&
          other.summarySource == this.summarySource &&
          other.effectiveQsoCount == this.effectiveQsoCount &&
          other.correctQsoCount == this.correctQsoCount &&
          other.totalRecordCount == this.totalRecordCount &&
          other.errorRecordCount == this.errorRecordCount &&
          other.markedRecordCount == this.markedRecordCount);
}

class PracticeRunTableCompanion extends UpdateCompanion<PracticeRunTableData> {
  final Value<String> runId;
  final Value<int?> startedAtUtc;
  final Value<bool> startedAtEstimated;
  final Value<int?> endedAtUtc;
  final Value<String?> contestId;
  final Value<String?> contestName;
  final Value<String?> modeId;
  final Value<String?> difficultyId;
  final Value<String?> reviewJson;
  final Value<String> summarySource;
  final Value<int> effectiveQsoCount;
  final Value<int> correctQsoCount;
  final Value<int> totalRecordCount;
  final Value<int> errorRecordCount;
  final Value<int> markedRecordCount;
  final Value<int> rowid;
  const PracticeRunTableCompanion({
    this.runId = const Value.absent(),
    this.startedAtUtc = const Value.absent(),
    this.startedAtEstimated = const Value.absent(),
    this.endedAtUtc = const Value.absent(),
    this.contestId = const Value.absent(),
    this.contestName = const Value.absent(),
    this.modeId = const Value.absent(),
    this.difficultyId = const Value.absent(),
    this.reviewJson = const Value.absent(),
    this.summarySource = const Value.absent(),
    this.effectiveQsoCount = const Value.absent(),
    this.correctQsoCount = const Value.absent(),
    this.totalRecordCount = const Value.absent(),
    this.errorRecordCount = const Value.absent(),
    this.markedRecordCount = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PracticeRunTableCompanion.insert({
    required String runId,
    this.startedAtUtc = const Value.absent(),
    this.startedAtEstimated = const Value.absent(),
    this.endedAtUtc = const Value.absent(),
    this.contestId = const Value.absent(),
    this.contestName = const Value.absent(),
    this.modeId = const Value.absent(),
    this.difficultyId = const Value.absent(),
    this.reviewJson = const Value.absent(),
    required String summarySource,
    this.effectiveQsoCount = const Value.absent(),
    this.correctQsoCount = const Value.absent(),
    this.totalRecordCount = const Value.absent(),
    this.errorRecordCount = const Value.absent(),
    this.markedRecordCount = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : runId = Value(runId),
       summarySource = Value(summarySource);
  static Insertable<PracticeRunTableData> custom({
    Expression<String>? runId,
    Expression<int>? startedAtUtc,
    Expression<bool>? startedAtEstimated,
    Expression<int>? endedAtUtc,
    Expression<String>? contestId,
    Expression<String>? contestName,
    Expression<String>? modeId,
    Expression<String>? difficultyId,
    Expression<String>? reviewJson,
    Expression<String>? summarySource,
    Expression<int>? effectiveQsoCount,
    Expression<int>? correctQsoCount,
    Expression<int>? totalRecordCount,
    Expression<int>? errorRecordCount,
    Expression<int>? markedRecordCount,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (runId != null) 'run_id': runId,
      if (startedAtUtc != null) 'started_at_utc': startedAtUtc,
      if (startedAtEstimated != null)
        'started_at_estimated': startedAtEstimated,
      if (endedAtUtc != null) 'ended_at_utc': endedAtUtc,
      if (contestId != null) 'contest_id': contestId,
      if (contestName != null) 'contest_name': contestName,
      if (modeId != null) 'mode_id': modeId,
      if (difficultyId != null) 'difficulty_id': difficultyId,
      if (reviewJson != null) 'review_json': reviewJson,
      if (summarySource != null) 'summary_source': summarySource,
      if (effectiveQsoCount != null) 'effective_qso_count': effectiveQsoCount,
      if (correctQsoCount != null) 'correct_qso_count': correctQsoCount,
      if (totalRecordCount != null) 'total_record_count': totalRecordCount,
      if (errorRecordCount != null) 'error_record_count': errorRecordCount,
      if (markedRecordCount != null) 'marked_record_count': markedRecordCount,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PracticeRunTableCompanion copyWith({
    Value<String>? runId,
    Value<int?>? startedAtUtc,
    Value<bool>? startedAtEstimated,
    Value<int?>? endedAtUtc,
    Value<String?>? contestId,
    Value<String?>? contestName,
    Value<String?>? modeId,
    Value<String?>? difficultyId,
    Value<String?>? reviewJson,
    Value<String>? summarySource,
    Value<int>? effectiveQsoCount,
    Value<int>? correctQsoCount,
    Value<int>? totalRecordCount,
    Value<int>? errorRecordCount,
    Value<int>? markedRecordCount,
    Value<int>? rowid,
  }) {
    return PracticeRunTableCompanion(
      runId: runId ?? this.runId,
      startedAtUtc: startedAtUtc ?? this.startedAtUtc,
      startedAtEstimated: startedAtEstimated ?? this.startedAtEstimated,
      endedAtUtc: endedAtUtc ?? this.endedAtUtc,
      contestId: contestId ?? this.contestId,
      contestName: contestName ?? this.contestName,
      modeId: modeId ?? this.modeId,
      difficultyId: difficultyId ?? this.difficultyId,
      reviewJson: reviewJson ?? this.reviewJson,
      summarySource: summarySource ?? this.summarySource,
      effectiveQsoCount: effectiveQsoCount ?? this.effectiveQsoCount,
      correctQsoCount: correctQsoCount ?? this.correctQsoCount,
      totalRecordCount: totalRecordCount ?? this.totalRecordCount,
      errorRecordCount: errorRecordCount ?? this.errorRecordCount,
      markedRecordCount: markedRecordCount ?? this.markedRecordCount,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (runId.present) {
      map['run_id'] = Variable<String>(runId.value);
    }
    if (startedAtUtc.present) {
      map['started_at_utc'] = Variable<int>(startedAtUtc.value);
    }
    if (startedAtEstimated.present) {
      map['started_at_estimated'] = Variable<bool>(startedAtEstimated.value);
    }
    if (endedAtUtc.present) {
      map['ended_at_utc'] = Variable<int>(endedAtUtc.value);
    }
    if (contestId.present) {
      map['contest_id'] = Variable<String>(contestId.value);
    }
    if (contestName.present) {
      map['contest_name'] = Variable<String>(contestName.value);
    }
    if (modeId.present) {
      map['mode_id'] = Variable<String>(modeId.value);
    }
    if (difficultyId.present) {
      map['difficulty_id'] = Variable<String>(difficultyId.value);
    }
    if (reviewJson.present) {
      map['review_json'] = Variable<String>(reviewJson.value);
    }
    if (summarySource.present) {
      map['summary_source'] = Variable<String>(summarySource.value);
    }
    if (effectiveQsoCount.present) {
      map['effective_qso_count'] = Variable<int>(effectiveQsoCount.value);
    }
    if (correctQsoCount.present) {
      map['correct_qso_count'] = Variable<int>(correctQsoCount.value);
    }
    if (totalRecordCount.present) {
      map['total_record_count'] = Variable<int>(totalRecordCount.value);
    }
    if (errorRecordCount.present) {
      map['error_record_count'] = Variable<int>(errorRecordCount.value);
    }
    if (markedRecordCount.present) {
      map['marked_record_count'] = Variable<int>(markedRecordCount.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PracticeRunTableCompanion(')
          ..write('runId: $runId, ')
          ..write('startedAtUtc: $startedAtUtc, ')
          ..write('startedAtEstimated: $startedAtEstimated, ')
          ..write('endedAtUtc: $endedAtUtc, ')
          ..write('contestId: $contestId, ')
          ..write('contestName: $contestName, ')
          ..write('modeId: $modeId, ')
          ..write('difficultyId: $difficultyId, ')
          ..write('reviewJson: $reviewJson, ')
          ..write('summarySource: $summarySource, ')
          ..write('effectiveQsoCount: $effectiveQsoCount, ')
          ..write('correctQsoCount: $correctQsoCount, ')
          ..write('totalRecordCount: $totalRecordCount, ')
          ..write('errorRecordCount: $errorRecordCount, ')
          ..write('markedRecordCount: $markedRecordCount, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$PracticeRunSchema extends GeneratedDatabase {
  _$PracticeRunSchema(QueryExecutor e) : super(e);
  $PracticeRunSchemaManager get managers => $PracticeRunSchemaManager(this);
  late final $PracticeRunTableTable practiceRunTable = $PracticeRunTableTable(
    this,
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [practiceRunTable];
}

typedef $$PracticeRunTableTableCreateCompanionBuilder =
    PracticeRunTableCompanion Function({
      required String runId,
      Value<int?> startedAtUtc,
      Value<bool> startedAtEstimated,
      Value<int?> endedAtUtc,
      Value<String?> contestId,
      Value<String?> contestName,
      Value<String?> modeId,
      Value<String?> difficultyId,
      Value<String?> reviewJson,
      required String summarySource,
      Value<int> effectiveQsoCount,
      Value<int> correctQsoCount,
      Value<int> totalRecordCount,
      Value<int> errorRecordCount,
      Value<int> markedRecordCount,
      Value<int> rowid,
    });
typedef $$PracticeRunTableTableUpdateCompanionBuilder =
    PracticeRunTableCompanion Function({
      Value<String> runId,
      Value<int?> startedAtUtc,
      Value<bool> startedAtEstimated,
      Value<int?> endedAtUtc,
      Value<String?> contestId,
      Value<String?> contestName,
      Value<String?> modeId,
      Value<String?> difficultyId,
      Value<String?> reviewJson,
      Value<String> summarySource,
      Value<int> effectiveQsoCount,
      Value<int> correctQsoCount,
      Value<int> totalRecordCount,
      Value<int> errorRecordCount,
      Value<int> markedRecordCount,
      Value<int> rowid,
    });

class $$PracticeRunTableTableFilterComposer
    extends Composer<_$PracticeRunSchema, $PracticeRunTableTable> {
  $$PracticeRunTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startedAtUtc => $composableBuilder(
    column: $table.startedAtUtc,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get startedAtEstimated => $composableBuilder(
    column: $table.startedAtEstimated,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endedAtUtc => $composableBuilder(
    column: $table.endedAtUtc,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get contestId => $composableBuilder(
    column: $table.contestId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get contestName => $composableBuilder(
    column: $table.contestName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get modeId => $composableBuilder(
    column: $table.modeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get difficultyId => $composableBuilder(
    column: $table.difficultyId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reviewJson => $composableBuilder(
    column: $table.reviewJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get summarySource => $composableBuilder(
    column: $table.summarySource,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get effectiveQsoCount => $composableBuilder(
    column: $table.effectiveQsoCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get correctQsoCount => $composableBuilder(
    column: $table.correctQsoCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get totalRecordCount => $composableBuilder(
    column: $table.totalRecordCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get errorRecordCount => $composableBuilder(
    column: $table.errorRecordCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get markedRecordCount => $composableBuilder(
    column: $table.markedRecordCount,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PracticeRunTableTableOrderingComposer
    extends Composer<_$PracticeRunSchema, $PracticeRunTableTable> {
  $$PracticeRunTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startedAtUtc => $composableBuilder(
    column: $table.startedAtUtc,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get startedAtEstimated => $composableBuilder(
    column: $table.startedAtEstimated,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endedAtUtc => $composableBuilder(
    column: $table.endedAtUtc,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get contestId => $composableBuilder(
    column: $table.contestId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get contestName => $composableBuilder(
    column: $table.contestName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get modeId => $composableBuilder(
    column: $table.modeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get difficultyId => $composableBuilder(
    column: $table.difficultyId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reviewJson => $composableBuilder(
    column: $table.reviewJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summarySource => $composableBuilder(
    column: $table.summarySource,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get effectiveQsoCount => $composableBuilder(
    column: $table.effectiveQsoCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get correctQsoCount => $composableBuilder(
    column: $table.correctQsoCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get totalRecordCount => $composableBuilder(
    column: $table.totalRecordCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get errorRecordCount => $composableBuilder(
    column: $table.errorRecordCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get markedRecordCount => $composableBuilder(
    column: $table.markedRecordCount,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PracticeRunTableTableAnnotationComposer
    extends Composer<_$PracticeRunSchema, $PracticeRunTableTable> {
  $$PracticeRunTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => column);

  GeneratedColumn<int> get startedAtUtc => $composableBuilder(
    column: $table.startedAtUtc,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get startedAtEstimated => $composableBuilder(
    column: $table.startedAtEstimated,
    builder: (column) => column,
  );

  GeneratedColumn<int> get endedAtUtc => $composableBuilder(
    column: $table.endedAtUtc,
    builder: (column) => column,
  );

  GeneratedColumn<String> get contestId =>
      $composableBuilder(column: $table.contestId, builder: (column) => column);

  GeneratedColumn<String> get contestName => $composableBuilder(
    column: $table.contestName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get modeId =>
      $composableBuilder(column: $table.modeId, builder: (column) => column);

  GeneratedColumn<String> get difficultyId => $composableBuilder(
    column: $table.difficultyId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get reviewJson => $composableBuilder(
    column: $table.reviewJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get summarySource => $composableBuilder(
    column: $table.summarySource,
    builder: (column) => column,
  );

  GeneratedColumn<int> get effectiveQsoCount => $composableBuilder(
    column: $table.effectiveQsoCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get correctQsoCount => $composableBuilder(
    column: $table.correctQsoCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get totalRecordCount => $composableBuilder(
    column: $table.totalRecordCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get errorRecordCount => $composableBuilder(
    column: $table.errorRecordCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get markedRecordCount => $composableBuilder(
    column: $table.markedRecordCount,
    builder: (column) => column,
  );
}

class $$PracticeRunTableTableTableManager
    extends
        RootTableManager<
          _$PracticeRunSchema,
          $PracticeRunTableTable,
          PracticeRunTableData,
          $$PracticeRunTableTableFilterComposer,
          $$PracticeRunTableTableOrderingComposer,
          $$PracticeRunTableTableAnnotationComposer,
          $$PracticeRunTableTableCreateCompanionBuilder,
          $$PracticeRunTableTableUpdateCompanionBuilder,
          (
            PracticeRunTableData,
            BaseReferences<
              _$PracticeRunSchema,
              $PracticeRunTableTable,
              PracticeRunTableData
            >,
          ),
          PracticeRunTableData,
          PrefetchHooks Function()
        > {
  $$PracticeRunTableTableTableManager(
    _$PracticeRunSchema db,
    $PracticeRunTableTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PracticeRunTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PracticeRunTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PracticeRunTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> runId = const Value.absent(),
                Value<int?> startedAtUtc = const Value.absent(),
                Value<bool> startedAtEstimated = const Value.absent(),
                Value<int?> endedAtUtc = const Value.absent(),
                Value<String?> contestId = const Value.absent(),
                Value<String?> contestName = const Value.absent(),
                Value<String?> modeId = const Value.absent(),
                Value<String?> difficultyId = const Value.absent(),
                Value<String?> reviewJson = const Value.absent(),
                Value<String> summarySource = const Value.absent(),
                Value<int> effectiveQsoCount = const Value.absent(),
                Value<int> correctQsoCount = const Value.absent(),
                Value<int> totalRecordCount = const Value.absent(),
                Value<int> errorRecordCount = const Value.absent(),
                Value<int> markedRecordCount = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PracticeRunTableCompanion(
                runId: runId,
                startedAtUtc: startedAtUtc,
                startedAtEstimated: startedAtEstimated,
                endedAtUtc: endedAtUtc,
                contestId: contestId,
                contestName: contestName,
                modeId: modeId,
                difficultyId: difficultyId,
                reviewJson: reviewJson,
                summarySource: summarySource,
                effectiveQsoCount: effectiveQsoCount,
                correctQsoCount: correctQsoCount,
                totalRecordCount: totalRecordCount,
                errorRecordCount: errorRecordCount,
                markedRecordCount: markedRecordCount,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String runId,
                Value<int?> startedAtUtc = const Value.absent(),
                Value<bool> startedAtEstimated = const Value.absent(),
                Value<int?> endedAtUtc = const Value.absent(),
                Value<String?> contestId = const Value.absent(),
                Value<String?> contestName = const Value.absent(),
                Value<String?> modeId = const Value.absent(),
                Value<String?> difficultyId = const Value.absent(),
                Value<String?> reviewJson = const Value.absent(),
                required String summarySource,
                Value<int> effectiveQsoCount = const Value.absent(),
                Value<int> correctQsoCount = const Value.absent(),
                Value<int> totalRecordCount = const Value.absent(),
                Value<int> errorRecordCount = const Value.absent(),
                Value<int> markedRecordCount = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PracticeRunTableCompanion.insert(
                runId: runId,
                startedAtUtc: startedAtUtc,
                startedAtEstimated: startedAtEstimated,
                endedAtUtc: endedAtUtc,
                contestId: contestId,
                contestName: contestName,
                modeId: modeId,
                difficultyId: difficultyId,
                reviewJson: reviewJson,
                summarySource: summarySource,
                effectiveQsoCount: effectiveQsoCount,
                correctQsoCount: correctQsoCount,
                totalRecordCount: totalRecordCount,
                errorRecordCount: errorRecordCount,
                markedRecordCount: markedRecordCount,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PracticeRunTableTable, PracticeRunTableData>(
                    table,
                  ),
                  BaseReferences<
                    _$PracticeRunSchema,
                    $PracticeRunTableTable,
                    PracticeRunTableData
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PracticeRunTableTableProcessedTableManager =
    ProcessedTableManager<
      _$PracticeRunSchema,
      $PracticeRunTableTable,
      PracticeRunTableData,
      $$PracticeRunTableTableFilterComposer,
      $$PracticeRunTableTableOrderingComposer,
      $$PracticeRunTableTableAnnotationComposer,
      $$PracticeRunTableTableCreateCompanionBuilder,
      $$PracticeRunTableTableUpdateCompanionBuilder,
      (
        PracticeRunTableData,
        BaseReferences<
          _$PracticeRunSchema,
          $PracticeRunTableTable,
          PracticeRunTableData
        >,
      ),
      PracticeRunTableData,
      PrefetchHooks Function()
    >;

class $PracticeRunSchemaManager {
  final _$PracticeRunSchema _db;
  $PracticeRunSchemaManager(this._db);
  $$PracticeRunTableTableTableManager get practiceRunTable =>
      $$PracticeRunTableTableTableManager(_db, _db.practiceRunTable);
}
