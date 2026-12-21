/* GENERATED CODE - DO NOT MODIFY BY HAND.
 * Regenerate: dart run tool/share_protocol/bin/generate_share_protocol.dart
 * Source: protocol/share/registry.json + Dart domain tables
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory();
  } else {
    root.SSBShareProtocol = factory();
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';
  return {
  "behaviorProfiles": {
    "audio": {
      "phonicsAlgorithm": "ph1"
    },
    "difficulty": {
      "customRandomStreams": 2,
      "fingerprintAlgorithm": "difficulty-fp.1",
      "officialRandomStreams": 1,
      "versions": {
        "bed": 1,
        "dsp": 1,
        "map": 1,
        "rngCustom": 2,
        "rngOfficial": 1,
        "schema": 1,
        "time": 1
      }
    },
    "generation": {
      "practice2": {
        "callStream": "practice2.call",
        "exchangeBehavior": "per-contest exchange ID",
        "exchangeStream": "exchange",
        "fingerprintAlgorithm": "difficulty-fp.1",
        "generator": 2,
        "legacyGeneration": {
          "generator": 1,
          "profile": "practice"
        },
        "phonicAlgorithm": "ph1",
        "poolBehavior": "practice2.pool.1",
        "profile": "practice",
        "randomAlgorithm": "xorshift32-unbiased-modulo",
        "selectionStream": "practice2.region",
        "skipPolicy": "unified_requeue"
      }
    },
    "pool": {
      "behavior": "practice2.pool.1",
      "callersFormat": "<call>\\t<dxcc>\\t<continent>\\t<cq|->\\t<itu|->\\n",
      "exchangeByContest": {
        "ARRL-DX": "ARRL-DX.exchange.1",
        "CQ-WPX": "CQ-WPX.exchange.1",
        "CQ-WW-SSB": "CQ-WW-SSB.exchange.1",
        "IARU-HF": "IARU-HF.exchange.1",
        "JIDX-SSB": "JIDX-SSB.exchange.1"
      },
      "prefixLookup": "dxcc.prefix.2"
    },
    "rules": {
      "ARRL-DX": {
        "dedup": "qso-duplicates.1",
        "duration": "ARRL-DX.duration.1",
        "ending": "ARRL-DX.ending.1",
        "penalty": "ARRL-DX.penalty.1",
        "rules": "ARRL-DX.rules.1",
        "scoring": "ARRL-DX.scoring.1"
      },
      "CQ-WPX": {
        "dedup": "qso-duplicates.1",
        "duration": "CQ-WPX.duration.1",
        "ending": "CQ-WPX.ending.1",
        "penalty": "CQ-WPX.penalty.1",
        "rules": "CQ-WPX.rules.1",
        "scoring": "CQ-WPX.scoring.1"
      },
      "CQ-WW-SSB": {
        "dedup": "qso-duplicates.1",
        "duration": "CQ-WW-SSB.duration.1",
        "ending": "CQ-WW-SSB.ending.1",
        "penalty": "CQ-WW-SSB.penalty.1",
        "rules": "CQ-WW-SSB.rules.1",
        "scoring": "CQ-WW-SSB.scoring.1"
      },
      "IARU-HF": {
        "dedup": "qso-duplicates.1",
        "duration": "IARU-HF.duration.1",
        "ending": "IARU-HF.ending.1",
        "penalty": "IARU-HF.penalty.1",
        "rules": "IARU-HF.rules.1",
        "scoring": "IARU-HF.scoring.1"
      },
      "JIDX-SSB": {
        "dedup": "qso-duplicates.1",
        "duration": "JIDX-SSB.duration.1",
        "ending": "JIDX-SSB.ending.1",
        "penalty": "JIDX-SSB.penalty.1",
        "rules": "JIDX-SSB.rules.1",
        "scoring": "JIDX-SSB.scoring.1"
      }
    }
  },
  "capabilities": [],
  "domain": {
    "accents": [
      {
        "assetDir": null,
        "id": "auto"
      },
      {
        "assetDir": "US",
        "id": "us"
      },
      {
        "assetDir": "UK",
        "id": "uk"
      },
      {
        "assetDir": "JP",
        "id": "jp"
      },
      {
        "assetDir": "RU",
        "id": "ru"
      },
      {
        "assetDir": "IN",
        "id": "in"
      },
      {
        "assetDir": "CN",
        "id": "cn"
      }
    ],
    "contests": [
      "CQ-WPX",
      "CQ-WW-SSB",
      "ARRL-DX",
      "IARU-HF",
      "JIDX-SSB"
    ],
    "defaultAccentDir": "US",
    "difficulty": {
      "baselineVersion": 1,
      "customId": "custom",
      "defaultId": "standard",
      "officialIds": [
        "beginner",
        "standard",
        "advanced"
      ],
      "presets": [
        {
          "adj": 0,
          "beat": 0,
          "clip": true,
          "comp": 1,
          "cw": 0,
          "floor": 26,
          "freq": 0,
          "hints": true,
          "hiss": true,
          "id": "beginner",
          "leak": 0,
          "letters": 20,
          "off": 0,
          "overlap": 1,
          "qrn": 1,
          "qsb": 0,
          "rtty": 0,
          "snr": 20,
          "spd": 1,
          "speech": 0,
          "speed": 100,
          "spl": 0,
          "src": "beginner",
          "stations": 2,
          "tone": 1,
          "var": 0,
          "version": 1,
          "vol": 1
        },
        {
          "adj": 2,
          "beat": 2,
          "clip": true,
          "comp": 2,
          "cw": 2,
          "floor": 10,
          "freq": 2,
          "hints": false,
          "hiss": true,
          "id": "standard",
          "leak": 2,
          "letters": 30,
          "off": 2,
          "overlap": 2,
          "qrn": 2,
          "qsb": 2,
          "rtty": 0,
          "snr": 10,
          "spd": 2,
          "speech": 2,
          "speed": 108,
          "spl": 2,
          "src": "standard",
          "stations": 3,
          "tone": 2,
          "var": 2,
          "version": 1,
          "vol": 2
        },
        {
          "adj": 3,
          "beat": 3,
          "clip": true,
          "comp": 3,
          "cw": 3,
          "floor": 6,
          "freq": 2,
          "hints": false,
          "hiss": true,
          "id": "advanced",
          "leak": 3,
          "letters": 40,
          "off": 3,
          "overlap": 3,
          "qrn": 3,
          "qsb": 3,
          "rtty": 3,
          "snr": 3,
          "spd": 3,
          "speech": 3,
          "speed": 118,
          "spl": 3,
          "src": "advanced",
          "stations": 4,
          "tone": 3,
          "var": 3,
          "version": 1,
          "vol": 3
        }
      ]
    },
    "dxccAccents": {
      "106": "UK",
      "11": "IN",
      "114": "UK",
      "122": "UK",
      "126": "RU",
      "142": "IN",
      "143": "IN",
      "15": "RU",
      "152": "CN",
      "177": "JP",
      "192": "JP",
      "223": "UK",
      "265": "UK",
      "279": "UK",
      "293": "IN",
      "294": "UK",
      "299": "IN",
      "309": "IN",
      "312": "IN",
      "318": "CN",
      "321": "CN",
      "324": "IN",
      "327": "IN",
      "339": "JP",
      "345": "IN",
      "375": "IN",
      "381": "IN",
      "386": "CN",
      "387": "IN",
      "46": "IN",
      "511": "IN",
      "54": "RU"
    },
    "legacyContestAliases": {},
    "modes": [
      "run",
      "search-and-pounce",
      "pileup"
    ],
    "myAudioAccentDir": "Global",
    "phonics": [
      "standard",
      "location",
      "mixed"
    ],
    "voice": {
      "accentDirs": [
        "CN",
        "IN",
        "JP",
        "RU",
        "UK",
        "US"
      ],
      "alphabetByAccent": {
        "CN": [
          "D",
          "E",
          "G",
          "H",
          "K",
          "O",
          "P",
          "S",
          "T"
        ],
        "IN": [
          "D",
          "E",
          "G",
          "H",
          "K",
          "O",
          "P",
          "S",
          "T"
        ],
        "JP": [
          "D",
          "E",
          "G",
          "H",
          "K",
          "O",
          "P",
          "S",
          "T"
        ],
        "RU": [
          "A",
          "D",
          "E",
          "G",
          "K",
          "O",
          "P",
          "S",
          "T"
        ],
        "UK": [
          "D",
          "E",
          "G",
          "H",
          "K",
          "O",
          "P",
          "S",
          "T"
        ],
        "US": [
          "D",
          "E",
          "G",
          "H",
          "K",
          "O",
          "P",
          "S",
          "T"
        ]
      },
      "fileCountByAccent": {
        "CN": 99,
        "Global": 65,
        "IN": 99,
        "JP": 99,
        "RU": 98,
        "UK": 99,
        "US": 99
      },
      "sharedDir": "Global"
    }
  },
  "fields": [
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "e",
      "length": "non_empty",
      "notes": "New format root marker; root v is a conflict.",
      "owner": "root",
      "presence": "required",
      "presentWhen": null,
      "privacy": "payload",
      "range": null,
      "type": "array",
      "unit": null,
      "unknownValueHandling": "envelope"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": [
        1,
        2
      ],
      "forbiddenWhen": "root.e is present",
      "key": "v",
      "length": null,
      "notes": "Legacy-only root version; never sent by new messages.",
      "owner": "root",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "payload",
      "range": null,
      "type": "int",
      "unit": null,
      "unknownValueHandling": "marker"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "t",
      "length": "1..32 ASCII id",
      "notes": "Required type ID within the current level.",
      "owner": "element",
      "presence": "required",
      "presentWhen": null,
      "privacy": "payload",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "preserve_unknown"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "d",
      "length": null,
      "notes": "Type-specific data object.",
      "owner": "element",
      "presence": "required",
      "presentWhen": null,
      "privacy": "payload",
      "range": null,
      "type": "object",
      "unit": null,
      "unknownValueHandling": "preserve_unknown"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "e",
      "length": "non_empty",
      "notes": "Child elements; only custom difficulty carries known children.",
      "owner": "element",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "payload",
      "range": null,
      "type": "array",
      "unit": null,
      "unknownValueHandling": "preserve_unknown"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "req",
      "length": null,
      "notes": "Extra required capabilities by operation key d/s/c.",
      "owner": "element",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "payload",
      "range": null,
      "type": "object",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "x",
      "length": null,
      "notes": "Display-only metadata; never interpreted as message content.",
      "owner": "element",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "display",
      "range": null,
      "type": "object",
      "unit": null,
      "unknownValueHandling": "preserve_unknown"
    },
    {
      "affectedOperations": [
        "view",
        "forward"
      ],
      "default": null,
      "enum": "^[A-Z0-9/-]+$",
      "forbiddenWhen": null,
      "key": "cs",
      "length": "1..16",
      "notes": null,
      "owner": "o",
      "presence": "required",
      "presentWhen": null,
      "privacy": "identity",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "savePoster",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "sc",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "0..2147483647",
      "type": "int",
      "unit": "points",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "savePoster",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "q",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "1..2147483647",
      "type": "int",
      "unit": "qso",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "savePoster",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "ok",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "0..q",
      "type": "int",
      "unit": "qso",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "ce",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "0..q",
      "type": "int",
      "unit": "qso",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "ee",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "0..q",
      "type": "int",
      "unit": "qso",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "savePoster",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "es",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "1..2147483647",
      "type": "int",
      "unit": "seconds",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "ts",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "required",
      "presentWhen": null,
      "privacy": "display",
      "range": "0..253402300799",
      "type": "int",
      "unit": "unix_seconds",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward"
      ],
      "default": 0,
      "enum": null,
      "forbiddenWhen": null,
      "key": "du",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "stat",
      "range": "0..2147483647",
      "type": "int",
      "unit": "qso",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward"
      ],
      "default": 0,
      "enum": null,
      "forbiddenWhen": null,
      "key": "pc",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "stat",
      "range": "0..2147483647",
      "type": "int",
      "unit": "count",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward"
      ],
      "default": 0,
      "enum": null,
      "forbiddenWhen": null,
      "key": "ps",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "stat",
      "range": "0..2147483647",
      "type": "int",
      "unit": "seconds",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward"
      ],
      "default": null,
      "enum": [
        "t",
        "s",
        "e",
        "r"
      ],
      "forbiddenWhen": null,
      "key": "er",
      "length": null,
      "notes": null,
      "owner": "r",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "display",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "ignore_unknown_display"
    },
    {
      "affectedOperations": [
        "view",
        "forward"
      ],
      "default": null,
      "enum": "^[\\x20-\\x7e]{1,24}$",
      "forbiddenWhen": null,
      "key": "av",
      "length": "1..24 printable ASCII",
      "notes": null,
      "owner": "r",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "source",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": [
        "CQ-WPX",
        "CQ-WW-SSB",
        "ARRL-DX",
        "IARU-HF",
        "JIDX-SSB"
      ],
      "forbiddenWhen": null,
      "key": "c",
      "length": "1..32",
      "notes": null,
      "owner": "s",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": [
        "run",
        "search-and-pounce",
        "pileup"
      ],
      "forbiddenWhen": null,
      "key": "m",
      "length": "1..32",
      "notes": null,
      "owner": "s",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": [
        "auto",
        "us",
        "uk",
        "jp",
        "ru",
        "in",
        "cn"
      ],
      "forbiddenWhen": null,
      "key": "a",
      "length": "1..32",
      "notes": null,
      "owner": "s",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": [
        "standard",
        "location",
        "mixed"
      ],
      "forbiddenWhen": null,
      "key": "ph",
      "length": "1..32",
      "notes": "New message missing ph is missing; legacy formats stay readable.",
      "owner": "s",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "dm",
      "length": null,
      "notes": null,
      "owner": "s",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..180",
      "type": "int",
      "unit": "minutes",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": [
        "beginner",
        "standard",
        "advanced",
        "custom"
      ],
      "forbiddenWhen": null,
      "key": "id",
      "length": "1..32",
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": [
        "run",
        "search-and-pounce",
        "pileup"
      ],
      "forbiddenWhen": null,
      "key": "m",
      "length": "1..32",
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "pv",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..2147483647",
      "type": "int",
      "unit": "preset_version",
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "b",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "object",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": 1,
      "enum": null,
      "forbiddenWhen": null,
      "key": "b.schema",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..2147483647",
      "type": "int",
      "unit": "version",
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": 1,
      "enum": null,
      "forbiddenWhen": null,
      "key": "b.map",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..2147483647",
      "type": "int",
      "unit": "version",
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": 1,
      "enum": null,
      "forbiddenWhen": null,
      "key": "b.dsp",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..2147483647",
      "type": "int",
      "unit": "version",
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": "official=1 or custom=2",
      "forbiddenWhen": null,
      "key": "b.rng",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..2147483647",
      "type": "int",
      "unit": "version",
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": 1,
      "enum": null,
      "forbiddenWhen": null,
      "key": "b.bed",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..2147483647",
      "type": "int",
      "unit": "version",
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": 1,
      "enum": null,
      "forbiddenWhen": "d.m != 'pileup'",
      "key": "b.time",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "required",
      "presentWhen": "d.m == 'pileup'",
      "privacy": "semantic",
      "range": "1..2147483647",
      "type": "int",
      "unit": "version",
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": [
        "beginner",
        "standard",
        "advanced"
      ],
      "forbiddenWhen": "d.id != 'custom'",
      "key": "src",
      "length": "1..32",
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom'",
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": "^[0-9a-f]{64}$",
      "forbiddenWhen": "d.id != 'custom'",
      "key": "fp",
      "length": "64",
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom'",
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "fingerprint"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": "d.id != 'custom'",
      "key": "speed",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom'",
      "privacy": "semantic",
      "range": "80..130",
      "type": "int",
      "unit": "percent",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": "d.id != 'custom'",
      "key": "snr",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom'",
      "privacy": "semantic",
      "range": "0..30",
      "type": "int",
      "unit": "dB",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": "d.id != 'custom'",
      "key": "comp",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom'",
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": "d.id != 'custom'",
      "key": "hiss",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom'",
      "privacy": "semantic",
      "range": null,
      "type": "bool",
      "unit": null,
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": "d.id != 'custom'",
      "key": "clip",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom'",
      "privacy": "semantic",
      "range": null,
      "type": "bool",
      "unit": null,
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": "d.id != 'custom'",
      "key": "hints",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom'",
      "privacy": "semantic",
      "range": null,
      "type": "bool",
      "unit": null,
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": "d.id != 'custom' or d.m != 'pileup'",
      "key": "stations",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom' and d.m == 'pileup'",
      "privacy": "semantic",
      "range": "2..4",
      "type": "int",
      "unit": "stations",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": "d.id != 'custom' or d.m != 'pileup'",
      "key": "overlap",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom' and d.m == 'pileup'",
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": [
        20,
        30,
        40
      ],
      "forbiddenWhen": "d.id != 'custom' or d.m != 'pileup'",
      "key": "letters",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom' and d.m == 'pileup'",
      "privacy": "semantic",
      "range": null,
      "type": "int",
      "unit": "milliseconds",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": "d.id != 'custom' or d.m != 'pileup'",
      "key": "floor",
      "length": null,
      "notes": null,
      "owner": "d",
      "presence": "conditional",
      "presentWhen": "d.id == 'custom' and d.m == 'pileup'",
      "privacy": "semantic",
      "range": "6..30",
      "type": "int",
      "unit": "dB",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "qs",
      "length": null,
      "notes": null,
      "owner": "c",
      "presence": "required",
      "presentWhen": null,
      "privacy": "seed",
      "range": "0..2147483647",
      "type": "int",
      "unit": "seed",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "as",
      "length": null,
      "notes": null,
      "owner": "c",
      "presence": "required",
      "presentWhen": null,
      "privacy": "seed",
      "range": "0..2147483647",
      "type": "int",
      "unit": "seed",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": "registered generator IDs (baseline 2)",
      "forbiddenWhen": null,
      "key": "gv",
      "length": null,
      "notes": null,
      "owner": "c",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..2147483647",
      "type": "int",
      "unit": "generator_version",
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": [
        "practice"
      ],
      "forbiddenWhen": null,
      "key": "pf",
      "length": "1..32",
      "notes": null,
      "owner": "c",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": "registered pool IDs",
      "forbiddenWhen": null,
      "key": "pool",
      "length": "1..32",
      "notes": null,
      "owner": "c",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": "registered audio IDs",
      "forbiddenWhen": null,
      "key": "audio",
      "length": "1..32",
      "notes": null,
      "owner": "c",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "c"
      ],
      "default": null,
      "enum": "registered rules IDs",
      "forbiddenWhen": null,
      "key": "rules",
      "length": "1..32",
      "notes": null,
      "owner": "c",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "upgrade"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "sc",
      "length": null,
      "notes": null,
      "owner": "v",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "0..2147483647",
      "type": "int",
      "unit": "points",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "q",
      "length": null,
      "notes": null,
      "owner": "v",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "1..2147483647",
      "type": "int",
      "unit": "qso",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "ok",
      "length": null,
      "notes": null,
      "owner": "v",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "0..q",
      "type": "int",
      "unit": "qso",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "es",
      "length": null,
      "notes": null,
      "owner": "v",
      "presence": "required",
      "presentWhen": null,
      "privacy": "stat",
      "range": "1..2147483647",
      "type": "int",
      "unit": "seconds",
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": "^[A-Z0-9/-]+$",
      "forbiddenWhen": null,
      "key": "cs",
      "length": "1..16",
      "notes": null,
      "owner": "v",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "identity",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "av",
      "length": "0..24 printable ASCII",
      "notes": null,
      "owner": "v",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "source",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "invalid_field"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": [
        "zh-Hans",
        "zh-Hant",
        "en",
        "ja"
      ],
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": null,
      "owner": "p",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "display",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "use_local_default"
    },
    {
      "affectedOperations": [
        "view"
      ],
      "default": null,
      "enum": [
        "l",
        "d"
      ],
      "forbiddenWhen": null,
      "key": "th",
      "length": null,
      "notes": null,
      "owner": "p",
      "presence": "optional",
      "presentWhen": null,
      "privacy": "display",
      "range": null,
      "type": "string",
      "unit": null,
      "unknownValueHandling": "use_local_default"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "fading strength; 1 weak, 2 medium, 3 strong.",
      "owner": "qsb",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "carrier offset strength; 1 weak, 2 medium, 3 strong.",
      "owner": "off",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "signal variation strength; 1 weak, 2 medium, 3 strong.",
      "owner": "var",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "static noise strength; 1 weak, 2 medium, 3 strong.",
      "owner": "qrn",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "beat whistle strength; 1 weak, 2 medium, 3 strong.",
      "owner": "beat",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "cw interference strength; 1 weak, 2 medium, 3 strong.",
      "owner": "cw",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "rtty interference strength; 1 weak, 2 medium, 3 strong.",
      "owner": "rtty",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "offset speech strength; 1 weak, 2 medium, 3 strong.",
      "owner": "speech",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "adjacent station strength; 1 weak, 2 medium, 3 strong.",
      "owner": "adj",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "adjacent leak strength; 1 weak, 2 medium, 3 strong.",
      "owner": "leak",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "splatter strength; 1 weak, 2 medium, 3 strong.",
      "owner": "spl",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "pileup volume separation strength; 1 weak, 2 medium, 3 strong.",
      "owner": "vol",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "pileup speed separation strength; 1 weak, 2 medium, 3 strong.",
      "owner": "spd",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "pileup timbre separation strength; 1 weak, 2 medium, 3 strong.",
      "owner": "tone",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    },
    {
      "affectedOperations": [
        "view",
        "forward",
        "d",
        "s",
        "c"
      ],
      "default": null,
      "enum": null,
      "forbiddenWhen": null,
      "key": "l",
      "length": null,
      "notes": "pileup frequency separation strength; 1 weak, 2 medium, 3 strong.",
      "owner": "freq",
      "presence": "required",
      "presentWhen": null,
      "privacy": "semantic",
      "range": "1..3",
      "type": "int",
      "unit": "tier",
      "unknownValueHandling": "range_and_unknown_type"
    }
  ],
  "legacy": {
    "baselineCommit": "c3f9c09a330491a1a66c77d2bedf61db94e1cf59",
    "executionAllowlist": [],
    "formats": [
      {
        "defaultConclusion": "legacy_missing",
        "executable": false,
        "format": "v1",
        "fragmentKey": "v1",
        "missing": [
          "ph"
        ],
        "notes": "Older links may omit gv/pf; absence is legacy_missing, only one of gv/pf is malformed.",
        "readable": true,
        "reader": "legacy_v1_reader",
        "rootVersion": 1,
        "textMarker": "SSB-CHALLENGE-v1:",
        "webQueryPrefix": "v1:"
      },
      {
        "defaultConclusion": "legacy_missing",
        "executable": false,
        "format": "v2",
        "fragmentKey": "v2",
        "missing": [
          "ph"
        ],
        "notes": "Older links may omit gv/pf; absence is legacy_missing, only one of gv/pf is malformed.",
        "readable": true,
        "reader": "legacy_v2_reader",
        "rootVersion": 2,
        "textMarker": "SSB-CHALLENGE-v2:",
        "webQueryPrefix": "v2:"
      }
    ]
  },
  "operations": [
    {
      "applicableWhen": "always",
      "blockedBy": [
        "envelope",
        "marker",
        "limit"
      ],
      "id": "view",
      "inherits": [],
      "requiredInputs": [
        "readable_envelope"
      ]
    },
    {
      "applicableWhen": "readable_envelope",
      "blockedBy": [
        "envelope",
        "marker",
        "limit",
        "carrier_limit",
        "privacy_confirmation"
      ],
      "id": "forward",
      "inherits": [
        "view"
      ],
      "requiredInputs": [
        "readable_envelope",
        "original_token_preserved"
      ]
    },
    {
      "applicableWhen": "unique_r",
      "blockedBy": [
        "envelope",
        "marker",
        "limit",
        "missing_r",
        "core_field_invalid"
      ],
      "id": "savePoster",
      "inherits": [
        "view"
      ],
      "requiredInputs": [
        "readable_envelope",
        "unique_r",
        "r_core_sc_q_ok_es_valid"
      ]
    },
    {
      "applicableWhen": "has_d && !has_c",
      "blockedBy": [
        "d_invalid",
        "unknown_effect",
        "unknown_value",
        "fingerprint",
        "capability",
        "resource",
        "busy",
        "phase2_apply"
      ],
      "id": "d",
      "inherits": [
        "view"
      ],
      "requiredInputs": [
        "valid_d_subtree",
        "valid_mode",
        "resolvable_preset_or_behavior"
      ]
    },
    {
      "applicableWhen": "has_s && has_d && !has_c",
      "blockedBy": [
        "d_invalid",
        "s_invalid",
        "mode_conflict",
        "capability",
        "resource",
        "busy",
        "phase2_apply"
      ],
      "id": "s",
      "inherits": [
        "d"
      ],
      "requiredInputs": [
        "valid_d_subtree",
        "valid_s",
        "contest_mode_consistent"
      ]
    },
    {
      "applicableWhen": "has_c",
      "blockedBy": [
        "r_missing_or_invalid",
        "s_d_c_invalid",
        "conflict",
        "fingerprint",
        "capability",
        "legacy_missing",
        "retired",
        "resource",
        "busy"
      ],
      "id": "c",
      "inherits": [
        "s"
      ],
      "requiredInputs": [
        "unique_valid_r",
        "valid_d_subtree",
        "valid_s",
        "valid_c",
        "contest_mode_consistent",
        "reproduction_contract"
      ]
    }
  ],
  "protocol": {
    "displayAndPrivacy": {
      "diagnosticLogging": "never log token or callsign; only safe type names and paths",
      "identityFields": [
        "o.cs",
        "v.cs"
      ],
      "rebuild": "filter privacy before encoding; never leave hidden identity in poster QR",
      "transparentForwarding": "reuse original token byte-for-byte"
    },
    "encoding": {
      "base64": "base64url-no-padding",
      "bom": "reject",
      "charset": "UTF-8",
      "compression": "raw-deflate-single-stream",
      "json": "single-object",
      "recommendedLevel": 6,
      "whitespace": "none"
    },
    "format": {
      "elementKeys": [
        "t",
        "d",
        "e",
        "req",
        "x"
      ],
      "forbiddenRootVersionKey": "v",
      "historical": {
        "textMarkers": [
          "SSB-CHALLENGE-v1:",
          "SSB-CHALLENGE-v2:"
        ],
        "urlFragmentKeys": [
          "v1",
          "v2"
        ],
        "webQueryKey": "challenge",
        "webQueryPrefixes": [
          "v1:",
          "v2:"
        ]
      },
      "name": "new-share-envelope",
      "rootKey": "e",
      "saveViewParam": "m=save",
      "textMarker": "SSB-SHARE:",
      "urlFragmentKey": "s",
      "webFragmentKey": "share"
    },
    "identifierRules": {
      "businessIdPattern": "^[A-Za-z0-9._-]{1,32}$",
      "capabilityIdPattern": "^[a-z][a-z0-9._-]{0,47}$",
      "knownText": "no empty string, control characters or unpaired surrogates",
      "newKeyPattern": "^[a-z][a-z0-9._-]{0,31}$",
      "unknownExtensionValues": "pass-through without numeric rewriting"
    },
    "limits": {
      "carriers": {
        "legacySaveUrlOverheadBytes": 35,
        "legacyV1QrTokenMax": 830,
        "legacyV1ShareUrlPrefixBytes": 28,
        "legacyV2QrTokenMax": 823,
        "legacyV2ShareUrlPrefixBytes": 28,
        "newPosterQrTokenMax": 831,
        "newSaveQrTokenMax": 824,
        "newSaveUrlOverheadBytes": 34,
        "newSaveUrlSuffix": "&m=save",
        "newShareUrl": "https://s.ssbrunner.com/#s=",
        "newShareUrlPrefixBytes": 27,
        "officialOrigin": "https://s.ssbrunner.com",
        "qrMaxDataCodewords": 861,
        "qrMaxUrlBytes": 858,
        "qrMaxVersion": 20,
        "textLinkTokenMax": 1024
      },
      "elementDepth": 4,
      "jsonContainerDepth": 12,
      "jsonUtf8Bytes": 2048,
      "objectKeyBytes": 32,
      "pasteCandidates": 16,
      "pasteTextBytes": 65536,
      "reqPerElementPerOperation": 8,
      "reqTotal": 32,
      "stringValueBytes": 128,
      "tokenAsciiChars": 1024,
      "totalElements": 32
    },
    "operationRequirementRules": {
      "declarableOn": {
        "c": [
          "c"
        ],
        "d": [
          "d",
          "s",
          "c"
        ],
        "o": [],
        "p": [],
        "r": [
          "c"
        ],
        "s": [
          "s",
          "c"
        ],
        "v": []
      },
      "forbidden": [
        "empty capability array",
        "duplicate capability in one array",
        "declaration on an inapplicable operation",
        "unknown operation key interpreted as authorization"
      ],
      "inheritance": {
        "c": [
          "d",
          "s",
          "c"
        ],
        "d": [
          "d"
        ],
        "s": [
          "d",
          "s"
        ]
      },
      "operationKeys": [
        "d",
        "s",
        "c"
      ]
    },
    "reasonCodes": [
      "envelope",
      "limit",
      "marker",
      "malformed",
      "range",
      "duplicate",
      "missing",
      "conflict",
      "unknown_type",
      "unknown_value",
      "capability",
      "fingerprint",
      "legacy_missing",
      "retired",
      "busy",
      "resource",
      "carrier"
    ],
    "reproduction": {
      "fingerprintAlgorithm": "difficulty-fp.1",
      "generator": 2,
      "phonicAlgorithm": "ph1",
      "profile": "practice",
      "selection": "continent_round_robin",
      "skipPolicy": "requeue_after_new_draw",
      "sourceTier": "sender_version_never_proves_execution"
    },
    "resourceCategories": {
      "audio": "Incoming voice assets, accent resolution and phonic directory selection",
      "pool": "Ordered callsign pool, DXCC grouping, exchange behavior and prefix lookup",
      "rules": "Contest scoring, multipliers, penalty, dedup, duration and ending behavior"
    },
    "states": {
      "operationPrimaryOrder": [
        "data_error",
        "legacy_missing",
        "retired",
        "upgrade_required",
        "resource_unavailable",
        "carrier_limit"
      ],
      "operationResults": [
        "not_applicable",
        "available",
        "upgrade_required",
        "legacy_missing",
        "retired",
        "data_error",
        "resource_unavailable",
        "carrier_limit"
      ],
      "phase1ConfigConfig": "preview_only",
      "summary": [
        "supported",
        "partially_supported",
        "unsupported",
        "invalid"
      ],
      "support": [
        "full",
        "partial",
        "unknown"
      ],
      "validity": [
        "verified",
        "unverifiable",
        "partially_invalid",
        "invalid"
      ]
    },
    "valueRules": {
      "duplicateKey": "compare unescaped names; root duplicate rejects envelope, element duplicate invalidates that element",
      "intRangeN": "0..2147483647",
      "intRangeP": "1..2147483647",
      "knownIntegerLiteral": "decimal only; no fraction, exponent, negative zero, bool or string coercion",
      "optionalValue": "absence only; explicit null is invalid",
      "timestampRange": "0..253402300799"
    }
  },
  "registryVersion": 1,
  "resources": [
    {
      "category": "audio",
      "digest": "74e5818acda86334d601a66c26922bcf94bc7f41ac846a00ebb3e7624b0e0354",
      "id": "a1",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "CQ-WPX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "014df564718b98b7fb9fb0a0aae20eafb15873b5bcfe57c27fe747cc3158a5dd",
      "id": "a10",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "CQ-WPX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "b1ad61844ed88f8a81dcc3df21522bd1637da16cd6ee7c24969f289190ae1a1c",
      "id": "a100",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "JIDX-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "0c3c8ecbcb79d29abe91c6a19338255dba244d475d47b1304a929d4368e3bec0",
      "id": "a101",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "JIDX-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "416d625aee1c2fa495e8ec671f0c6ec67137f6d0d6897f21ddc0aa9bcbd2f211",
      "id": "a102",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "JIDX-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "833b59b59456e3ff07b5907ba87b8a101aededf1fb7c183099045366d16b99e6",
      "id": "a103",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "JIDX-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "df543ccd3b95f6e1d86df231ce712070caf4440699c8426579545781b35c3830",
      "id": "a104",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "JIDX-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "8d804bc79237612f8925e28fad7dc540e3153912bf57a7d3cc76d182570e411a",
      "id": "a105",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "JIDX-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "7b8a2b0c489534399b3ccf1713f85a4acf4819ac789863d68d7a7dac3f1d3221",
      "id": "a11",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "CQ-WPX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "39f5b85ecb0ab6e6147d22bb5ddfb36111e80eee93deac40f7bee81883e84341",
      "id": "a12",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "CQ-WPX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2a3a54ce592b81fbf269fa12876248ca822a0142e333d48453801007054089b9",
      "id": "a13",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "CQ-WPX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "7dc4eb818e47215844b8f81d09cdfdeaa649757d64e797cf9864a9b284377dfe",
      "id": "a14",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "CQ-WPX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "327964f015333bec175cd1d9da358da040d451bace0df053d9043143f8f2f56b",
      "id": "a15",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "CQ-WPX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "447959aa19f05b03c13d67bde193f1903c629ab03f558a175cdef00bac93eb68",
      "id": "a16",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "CQ-WPX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2ae2b58721e0e6b372f39c1d4686a5e5547afa0671979e8b5caa5380b9a7776f",
      "id": "a17",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "CQ-WPX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "f06a7f5c92ecf01bc0c086acda8acee923b1163d5faa0e1d59a0ec95e859b8de",
      "id": "a18",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "CQ-WPX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "5cd28d81f898cb8bd427ffe376d876e986c8a7970cc79afd7ab20aeef3e278cf",
      "id": "a19",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "CQ-WPX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2603509da188e33b4aedc4d552331fb61a5f321a84c22e703b3effb578f87f0e",
      "id": "a2",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "CQ-WPX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "579bed729281e1cacb58b511a591986dd4273f6a90291403eeaf23761a5f7edc",
      "id": "a20",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "CQ-WPX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "37f03b2462d8996ce0f6a23808de8ff697b7a448aaea95ddd2f2c73428281958",
      "id": "a21",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "CQ-WPX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "4c1ab0347f193b43b4318214f7b120833bff9ad6cd8a3f9e1e91a6429b5910ea",
      "id": "a22",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "CQ-WW-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "38f6b1e6746b079430d20c966c13512fb4655c7a4749c6781a722df7843f22be",
      "id": "a23",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "CQ-WW-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "460362a82cba48cad9eb8698326294cb1bf45fcd7a5212d9a8cef139280ce875",
      "id": "a24",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "CQ-WW-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "d7ea6fcb7edd5e86815f39331d18d8267c4419fa196505bcc841c50dc6eda848",
      "id": "a25",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "CQ-WW-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "bf8c1854e5231b2cd1314a61866ff6ad74dcde48209e33023fa16751187778cd",
      "id": "a26",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "CQ-WW-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "07e8160bbf47d5d2d00853361940d4d01a0aaf2a1a1537421a79119714090fa8",
      "id": "a27",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "CQ-WW-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "b825f7fd69c788c3dd949c6cd87f58a6daf3795207c78f4e1737781b6a11bbde",
      "id": "a28",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "CQ-WW-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "e0b6d9a99223006ac7c40169a699a20c42fc0d6c984ebc601ec40ae3994b375f",
      "id": "a29",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "CQ-WW-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "c1f1c16976993dec9128177b92af6c34080ecc6868842568a18aa83a5cca0bdc",
      "id": "a3",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "CQ-WPX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "65988c3c9c9e720cb667befe173e4425ffeacc11cb34645976ee378b61cff672",
      "id": "a30",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "CQ-WW-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2bd6d9e20b1e4217194481459371009e76fad3fc4ed059c9145e64c3734f6631",
      "id": "a31",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "CQ-WW-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "06d7e13ea9803beea3d75c95cb1dc9ecf76be5609937a1481bc04162a453cbca",
      "id": "a32",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "CQ-WW-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "78f99504bb9eb496cdb530d5b5a79e4ef4b94e474a6787d1214e14052f161349",
      "id": "a33",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "CQ-WW-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "04cfd1629ba954049c841dd205c039b110b813d899d2b856e0e70564b47c738f",
      "id": "a34",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "CQ-WW-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "78826af144d1bdc4ae1eb467f8a2d1905f6b8eab5449ecf003695a73b1673f58",
      "id": "a35",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "CQ-WW-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "d762ce6f4d75600517fd4fae831535c0fb93c71fa085a9150d970c2e3016d89a",
      "id": "a36",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "CQ-WW-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "554e60bf277454f316ba1564e461a94afa8b735d6ae57f59ed7e7530ae4ad17a",
      "id": "a37",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "CQ-WW-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2230d906579a532cb5ce028e0ed0887bc3670712805dd58e1d67a4ba717fca0d",
      "id": "a38",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "CQ-WW-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "5f3429059fa2898c9646bf5d4f6831989ba179f617a0d5b54ad772c288c9de6d",
      "id": "a39",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "CQ-WW-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "c4bb0f22af059541ff342ee17cf807ee5188b39d8ee9e025695f43c3784c758f",
      "id": "a4",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "CQ-WPX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "d1f1fd47d684f12c9c98c0474daf29aa7efbefba0a69b58eb1742a93208a16a4",
      "id": "a40",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "CQ-WW-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "059e5e5853f00ae77d2c9c89e07ed0f3a9018a720f567b4b96ee61069bc7f080",
      "id": "a41",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "CQ-WW-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "db8e1b43d0c79b17ebb2cf44a6e02e68f1c89610f3775867d19b841349cb126d",
      "id": "a42",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "CQ-WW-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "76dff4a00eae4e17e2c8e4fe4e5797722521e312dba51e54c5fedba37296d3f7",
      "id": "a43",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "ARRL-DX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "11e6969ced695e69cc4664e5dd1e8a411c1b03279108d0c4ee552c1c75e41461",
      "id": "a44",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "ARRL-DX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "3c962f957d15b6bf7a102be2510e66740d6c6862eaddcda612a5b552d4cb69a2",
      "id": "a45",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "ARRL-DX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "ac21c5d1d0f18b5fab038a95686f923442269ec11847ab6fdac5ba066feb60d2",
      "id": "a46",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "ARRL-DX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "9e21d01025cca52ab0e61434aea7902d03fd2d91c52657c694043d2f4a3e06ce",
      "id": "a47",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "ARRL-DX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "bdab05cf5910b0f5ceebf2751baf75bf1f13c12ecc48be3d849d57a0be94ee31",
      "id": "a48",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "ARRL-DX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "e08257177875aece8fab8e9021112202b03aece184e11a7ef916d7609f7a8ef8",
      "id": "a49",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "ARRL-DX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "a78c28b530b144ca9ec6f88df986b8b24c9962d7928e95b87667dc88badbf5c8",
      "id": "a5",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "CQ-WPX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "dcb696720cb9b11af64897719e9926e7068f51bd0a44866dad309bab95977fa4",
      "id": "a50",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "ARRL-DX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "b4849e41ab652fa48f221d83d9f5a938c01ddafe6cf82b527e58859764361f52",
      "id": "a51",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "ARRL-DX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "63033e66de73d8ea0b756cd12985fe6650ca429af9ccab396c832715b77546f5",
      "id": "a52",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "ARRL-DX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "0839287cf6ad0a4f3aec72cbb939af284cf16f932ddf254c40f4f520437072f4",
      "id": "a53",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "ARRL-DX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "c03705c58f46c92e4d37efa531a512ae0cff1a9ccb013fe5581fe68131082c4c",
      "id": "a54",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "ARRL-DX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "851adaab170de5f48fd97fc3215a090b1cc37ebdc3296faa9a0eda65e938a86c",
      "id": "a55",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "ARRL-DX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2bbf92c3a03a69f9d09e7d057dfe8d0255efa2b2406510bcce2b3b7b7f6e5352",
      "id": "a56",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "ARRL-DX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "0ea7c8fcb64028f74215cc81ba6c26f24e2eb074425b9e5030c61a1e1360b797",
      "id": "a57",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "ARRL-DX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "0d2b17166dde6ae035e698523e0dbda16481b80fa5ce936d71c13af2e83e15ef",
      "id": "a58",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "ARRL-DX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "7491877388335e2103e42702943e02a1701e8fbea9c781cf98a07bac7506e4b3",
      "id": "a59",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "ARRL-DX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "a51141114a660b977e8417388e80a3e0730c2602accbab97c9829d0afd8083e8",
      "id": "a6",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "CQ-WPX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "a53851951bde41904b531bdc96d020809a00cc65718ecd4bee2d94a82338902c",
      "id": "a60",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "ARRL-DX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "30b444e65cd7432ba3853447842ebc83ad9b1762ce240ed2b599952869380d61",
      "id": "a61",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "ARRL-DX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "911010dc2cd22284e8264622d40af0ef71e85d61ed0a62caa82f0f9cb4ecf25a",
      "id": "a62",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "ARRL-DX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2e142f940ea591800c455e074178880fcf50708e4f2d892fd7f0bdcb76fa8290",
      "id": "a63",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "ARRL-DX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "3683dfdda88e7ed736c14bbc092d148db07fde6a147c9741f615b086674f1889",
      "id": "a64",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "IARU-HF",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "72574bf1fec9975b58f3f47a2ba3a6de41cf38749a6642afeae7d184589c4b39",
      "id": "a65",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "IARU-HF",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2dedda666741efce7bc07306c2350b83c7210a5ad1c0fb26e28a3ada27ef18c1",
      "id": "a66",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "IARU-HF",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "21140d9d8582f3f06536a52877d683742a5a8a62677a5f86a548677de5c037f9",
      "id": "a67",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "IARU-HF",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "0b915907cd26fdd480d0a3dba3b10a8a142ee0b5a7cb81277356521a20b8b1e9",
      "id": "a68",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "IARU-HF",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "080ae06e2c65594fbd911164794a86a64bf40c78b785dcfd7a71b036d13cd6c1",
      "id": "a69",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "IARU-HF",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "503fe599a717d96f85ac021d4270069b48a6f48537cea28bab3d0784d0235bbb",
      "id": "a7",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "CQ-WPX",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "8d8b77558c7d66937fff15322b2bfd6eb77a069d0803adca2ef67bae444a1ce0",
      "id": "a70",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "IARU-HF",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "65f41d4d9f4fadb5c9a386769c9aadbd8d08fe9e271ed391fee8c4ab593c9ac3",
      "id": "a71",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "IARU-HF",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "cb880a24f468687921de0f131f7b3981d336d7593bb26d5b3b3a23f5d79e3f0a",
      "id": "a72",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "IARU-HF",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "06e9e178e19988f702182d228c8729aa67e2c426df0fe23f2bb0d98dbf97132e",
      "id": "a73",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "IARU-HF",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "c3323d1e09787fa5c39c889b02981f521b97a14bca4700fd8cdee0a873d0962e",
      "id": "a74",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "IARU-HF",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "455ade3bad2993a78284539f3624c19eee50159eb432eff211ea981983e6cdf9",
      "id": "a75",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "IARU-HF",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "fefde98cb49e3fa12336c1e65f187155a6646ad9cd26606361ba6954b2cb5998",
      "id": "a76",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "IARU-HF",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "af0454391dcf2ee52699538eb93383859875f2e110b8c6d483cf50828be3d1bc",
      "id": "a77",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "IARU-HF",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "8bdbf0d08af75c2a5f8282444f3fd4546438dc1259bd6b435c5f7b828f332e88",
      "id": "a78",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "IARU-HF",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "5eeb7e45e49af17400aa452e54c5f0565217c026b89421571b1520dfe8a538f7",
      "id": "a79",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "IARU-HF",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "0e4db1bf39069b1da83b36c047b3383c79e79d030ff9daafe3f2f6d7816b55c3",
      "id": "a8",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "CQ-WPX",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "bc86c9a34eec813bfaa07cff39e54562edc83385c54500952ebc594648a8973a",
      "id": "a80",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "IARU-HF",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "d331c527b0293e7b1b7ff1750f6bcd599b16179299114b1d53fb1fa721016b96",
      "id": "a81",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "in",
        "accent_dirs": "IN",
        "contest": "IARU-HF",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "9ad526690469514a7feb5bb3c2b51a27fd69cc4fcc3c105b4c8cadf905bb0f8f",
      "id": "a82",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "IARU-HF",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "d869a72daa1c79d3b9d93454bb9d860a0b8f5093af2bca31cb7d56582a3a6488",
      "id": "a83",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "IARU-HF",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "0b825c5fe09ef02aa500087e1048cad023808051f064587172da3c864fd1cb57",
      "id": "a84",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "cn",
        "accent_dirs": "CN",
        "contest": "IARU-HF",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "3f7680b17230293c3d6cc52dd7bfc9e61c8bab43c9c56b1fb5a7d38f8081dda8",
      "id": "a85",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "JIDX-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "331a95105523ae790d52cc93fef9a48922c375f29ac4b7ed8fae0750a13a6675",
      "id": "a86",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "JIDX-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "6ce556786a46618ddad81ede5c192b1a868bb02c31383c7cc3004ebdda34b0d9",
      "id": "a87",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "auto",
        "accent_dirs": "CN,IN,JP,RU,UK,US",
        "contest": "JIDX-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2cbf4d3464a8a5513eaf2d69a1cccbdb4ede4e13a9b28a30199eb122ea29f3bb",
      "id": "a88",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "JIDX-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "c0824d56b5652af98b4d55656860d715f0616c0fcfe85888e23da690d8406d5b",
      "id": "a89",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "JIDX-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "97942a764b445fce43a8d6d4482491855c56c7aece9bdc64ab4da3c9567e3355",
      "id": "a9",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "CQ-WPX",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "30a30d0919cf5e270a8f68f13a650592f9fb88c376092650d7b7caa228481c2a",
      "id": "a90",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "us",
        "accent_dirs": "US",
        "contest": "JIDX-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "8fc9df65c53b7080dc4a1b332a2c5548dde2b06f9ccd8638e924fc7443f88a49",
      "id": "a91",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "JIDX-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "2361299cafc21fd13f27b597b196714acf5ee6f63251db126ef25339a300719c",
      "id": "a92",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "JIDX-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "58db34ddd7b0a4574d5628df679c8739729d73dd1f22340470cc60a0f3d12800",
      "id": "a93",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "uk",
        "accent_dirs": "UK",
        "contest": "JIDX-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "ae28c690648a4e5b39ef9d6d2992bbdcd1b5863ba956b332e5fed8c2a889a355",
      "id": "a94",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "JIDX-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "30f368093e52205e92234311c12fbffb36c6dff3c9a990d04b0b053a403bb828",
      "id": "a95",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "JIDX-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "cc3b8e4e7aa9800b1bac9abb3e983de349b4a1ed67e83174fd6db5fab8e12e34",
      "id": "a96",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "jp",
        "accent_dirs": "JP",
        "contest": "JIDX-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "5ca07a57029900550d9a4c4579d6e57a6c31b62fb7e79dbaf7578334b99f2b1e",
      "id": "a97",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "JIDX-SSB",
        "phonics": "standard",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "440420d411377e95fffb6de1ae26846586705a2c5d8a4d776cccfcabf1461804",
      "id": "a98",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "JIDX-SSB",
        "phonics": "location",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "audio",
      "digest": "f04d91111d4c0f5a14f5f33b05d5eea0febf6f52824b173203cc7a76287820ec",
      "id": "a99",
      "implementation": {
        "phonicsAlgorithm": "ph1"
      },
      "scope": {
        "accent": "ru",
        "accent_dirs": "RU",
        "contest": "JIDX-SSB",
        "phonics": "mixed",
        "phonics_algorithm": "ph1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "pool",
      "digest": "a990aa480564347e6a7584b3bb1bcb76b49a67d99137a71dafa2de4a28bdc7a9",
      "id": "p1",
      "implementation": {
        "behavior": "practice2.pool.1",
        "exchange": "CQ-WPX.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "scope": {
        "behavior": "practice2.pool.1",
        "contest": "CQ-WPX",
        "exchange": "CQ-WPX.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "pool",
      "digest": "e329d889f6488af0efd4cdb071b00d16eeac3470dcbe913f174bb14ba3cfd8b4",
      "id": "p2",
      "implementation": {
        "behavior": "practice2.pool.1",
        "exchange": "CQ-WW-SSB.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "scope": {
        "behavior": "practice2.pool.1",
        "contest": "CQ-WW-SSB",
        "exchange": "CQ-WW-SSB.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "pool",
      "digest": "f28138b30b68a6899d81c47400ef6f8e570cee79f7a277b65988b5dad00021e2",
      "id": "p3",
      "implementation": {
        "behavior": "practice2.pool.1",
        "exchange": "ARRL-DX.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "scope": {
        "behavior": "practice2.pool.1",
        "contest": "ARRL-DX",
        "exchange": "ARRL-DX.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "pool",
      "digest": "017a323ac7125f9393b7309927c22cf0cb0a264de759971182f10aa7e2a59e6f",
      "id": "p4",
      "implementation": {
        "behavior": "practice2.pool.1",
        "exchange": "IARU-HF.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "scope": {
        "behavior": "practice2.pool.1",
        "contest": "IARU-HF",
        "exchange": "IARU-HF.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "pool",
      "digest": "241d2bbd4cd714279a69ac0e3a8031bc315bc3be748190cb37847c3576245f9d",
      "id": "p5",
      "implementation": {
        "behavior": "practice2.pool.1",
        "exchange": "JIDX-SSB.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "scope": {
        "behavior": "practice2.pool.1",
        "contest": "JIDX-SSB",
        "exchange": "JIDX-SSB.exchange.1",
        "prefix_lookup": "dxcc.prefix.2"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "rules",
      "digest": "99e3fad20941c9c7e449c16e7cf3cb24a6fa20f1c4e620ba8a735f1ccaa36730",
      "id": "r1",
      "implementation": {
        "dedup": "qso-duplicates.1",
        "duration": "CQ-WPX.duration.1",
        "ending": "CQ-WPX.ending.1",
        "penalty": "CQ-WPX.penalty.1",
        "rules": "CQ-WPX.rules.1",
        "scoring": "CQ-WPX.scoring.1"
      },
      "scope": {
        "contest": "CQ-WPX",
        "duration": "CQ-WPX.duration.1",
        "ending": "CQ-WPX.ending.1",
        "rules": "CQ-WPX.rules.1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "rules",
      "digest": "75131f67a03f9409f6530e0846fa43a9c833084cbef62c847476407940539b2f",
      "id": "r2",
      "implementation": {
        "dedup": "qso-duplicates.1",
        "duration": "CQ-WW-SSB.duration.1",
        "ending": "CQ-WW-SSB.ending.1",
        "penalty": "CQ-WW-SSB.penalty.1",
        "rules": "CQ-WW-SSB.rules.1",
        "scoring": "CQ-WW-SSB.scoring.1"
      },
      "scope": {
        "contest": "CQ-WW-SSB",
        "duration": "CQ-WW-SSB.duration.1",
        "ending": "CQ-WW-SSB.ending.1",
        "rules": "CQ-WW-SSB.rules.1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "rules",
      "digest": "d99e317a1c8f8c957e52f8f7cbad7ead2b73580e629b0f28f5ca0938317afa49",
      "id": "r3",
      "implementation": {
        "dedup": "qso-duplicates.1",
        "duration": "ARRL-DX.duration.1",
        "ending": "ARRL-DX.ending.1",
        "penalty": "ARRL-DX.penalty.1",
        "rules": "ARRL-DX.rules.1",
        "scoring": "ARRL-DX.scoring.1"
      },
      "scope": {
        "contest": "ARRL-DX",
        "duration": "ARRL-DX.duration.1",
        "ending": "ARRL-DX.ending.1",
        "rules": "ARRL-DX.rules.1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "rules",
      "digest": "6753a1e53c0eac17715029c8c04fc4058e4bb82a6e0280ebf4f54866cf0995a8",
      "id": "r4",
      "implementation": {
        "dedup": "qso-duplicates.1",
        "duration": "IARU-HF.duration.1",
        "ending": "IARU-HF.ending.1",
        "penalty": "IARU-HF.penalty.1",
        "rules": "IARU-HF.rules.1",
        "scoring": "IARU-HF.scoring.1"
      },
      "scope": {
        "contest": "IARU-HF",
        "duration": "IARU-HF.duration.1",
        "ending": "IARU-HF.ending.1",
        "rules": "IARU-HF.rules.1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    },
    {
      "category": "rules",
      "digest": "e9d3c3a001cd83b58ddfcb40f1b8b19c2102457207dc73b802d3d8e8522ca6e8",
      "id": "r5",
      "implementation": {
        "dedup": "qso-duplicates.1",
        "duration": "JIDX-SSB.duration.1",
        "ending": "JIDX-SSB.ending.1",
        "penalty": "JIDX-SSB.penalty.1",
        "rules": "JIDX-SSB.rules.1",
        "scoring": "JIDX-SSB.scoring.1"
      },
      "scope": {
        "contest": "JIDX-SSB",
        "duration": "JIDX-SSB.duration.1",
        "ending": "JIDX-SSB.ending.1",
        "rules": "JIDX-SSB.rules.1"
      },
      "status": {
        "executable": true,
        "readable": true
      }
    }
  ],
  "types": [
    {
      "allowedChildTypes": [],
      "cardinality": "0..1",
      "fields": [
        "cs"
      ],
      "handlers": {
        "dart": "ShareProtocolOperatorReader",
        "js": "shareProtocolReadOperator"
      },
      "id": "o",
      "maxPerParent": 1,
      "name": "Operator",
      "parentPath": "/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "cardinality": "0..1",
      "fields": [
        "sc",
        "q",
        "ok",
        "ce",
        "ee",
        "es",
        "ts",
        "du",
        "pc",
        "ps",
        "er",
        "av"
      ],
      "handlers": {
        "dart": "ShareProtocolTrainingResultReader",
        "js": "shareProtocolReadTrainingResult"
      },
      "id": "r",
      "maxPerParent": 1,
      "name": "TrainingResult",
      "parentPath": "/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "cardinality": "0..1",
      "fields": [
        "c",
        "m",
        "a",
        "ph",
        "dm"
      ],
      "handlers": {
        "dart": "ShareProtocolTrainingConfigReader",
        "js": "shareProtocolReadTrainingConfig"
      },
      "id": "s",
      "maxPerParent": 1,
      "name": "TrainingConfig",
      "parentPath": "/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [
        "qsb",
        "off",
        "var",
        "qrn",
        "beat",
        "cw",
        "rtty",
        "speech",
        "adj",
        "leak",
        "spl",
        "vol",
        "spd",
        "tone",
        "freq"
      ],
      "cardinality": "0..1",
      "fields": [
        "id",
        "m",
        "pv",
        "b",
        "b.schema",
        "b.map",
        "b.dsp",
        "b.rng",
        "b.bed",
        "b.time",
        "src",
        "fp",
        "speed",
        "snr",
        "comp",
        "hiss",
        "clip",
        "hints",
        "stations",
        "overlap",
        "letters",
        "floor"
      ],
      "handlers": {
        "dart": "ShareProtocolDifficultyReader",
        "js": "shareProtocolReadDifficulty"
      },
      "id": "d",
      "maxPerParent": 1,
      "name": "Difficulty",
      "parentPath": "/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "cardinality": "0..1",
      "fields": [
        "qs",
        "as",
        "gv",
        "pf",
        "pool",
        "audio",
        "rules"
      ],
      "handlers": {
        "dart": "ShareProtocolChallengeReader",
        "js": "shareProtocolReadChallenge"
      },
      "id": "c",
      "maxPerParent": 1,
      "name": "Challenge",
      "parentPath": "/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "cardinality": "0..1",
      "fields": [
        "sc",
        "q",
        "ok",
        "es",
        "cs",
        "av"
      ],
      "handlers": {
        "dart": "ShareProtocolVersusResultReader",
        "js": "shareProtocolReadVersusResult"
      },
      "id": "v",
      "maxPerParent": 1,
      "name": "VersusResult",
      "parentPath": "/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "cardinality": "0..1",
      "fields": [
        "l",
        "th"
      ],
      "handlers": {
        "dart": "ShareProtocolPresentationReader",
        "js": "shareProtocolReadPresentation"
      },
      "id": "p",
      "maxPerParent": 1,
      "name": "Presentation",
      "parentPath": "/e",
      "requireAtLeastOneField": [
        "l",
        "th"
      ],
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectQsbReader",
        "js": "shareProtocolReadEffectQsb"
      },
      "id": "qsb",
      "maxPerParent": 1,
      "name": "fading",
      "parentPath": "/e/*/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectOffReader",
        "js": "shareProtocolReadEffectOff"
      },
      "id": "off",
      "maxPerParent": 1,
      "name": "carrier_offset",
      "parentPath": "/e/*/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectVarReader",
        "js": "shareProtocolReadEffectVar"
      },
      "id": "var",
      "maxPerParent": 1,
      "name": "signal_variation",
      "parentPath": "/e/*/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectQrnReader",
        "js": "shareProtocolReadEffectQrn"
      },
      "id": "qrn",
      "maxPerParent": 1,
      "name": "static_noise",
      "parentPath": "/e/*/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectBeatReader",
        "js": "shareProtocolReadEffectBeat"
      },
      "id": "beat",
      "maxPerParent": 1,
      "name": "beat_whistle",
      "parentPath": "/e/*/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectCwReader",
        "js": "shareProtocolReadEffectCw"
      },
      "id": "cw",
      "maxPerParent": 1,
      "name": "cw_interference",
      "parentPath": "/e/*/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectRttyReader",
        "js": "shareProtocolReadEffectRtty"
      },
      "id": "rtty",
      "maxPerParent": 1,
      "name": "rtty_interference",
      "parentPath": "/e/*/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectSpeechReader",
        "js": "shareProtocolReadEffectSpeech"
      },
      "id": "speech",
      "maxPerParent": 1,
      "name": "offset_speech",
      "parentPath": "/e/*/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectAdjReader",
        "js": "shareProtocolReadEffectAdj"
      },
      "id": "adj",
      "maxPerParent": 1,
      "name": "adjacent_station",
      "parentPath": "/e/*/e",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectLeakReader",
        "js": "shareProtocolReadEffectLeak"
      },
      "id": "leak",
      "maxPerParent": 1,
      "name": "adjacent_leak",
      "parentPath": "/e/*/e",
      "requiresSibling": [
        "adj"
      ],
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectSplReader",
        "js": "shareProtocolReadEffectSpl"
      },
      "id": "spl",
      "maxPerParent": 1,
      "name": "splatter",
      "parentPath": "/e/*/e",
      "requiresSibling": [
        "adj"
      ],
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectVolReader",
        "js": "shareProtocolReadEffectVol"
      },
      "id": "vol",
      "maxPerParent": 1,
      "name": "pileup_volume_separation",
      "parentPath": "/e/*/e",
      "requiredMode": "pileup",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectSpdReader",
        "js": "shareProtocolReadEffectSpd"
      },
      "id": "spd",
      "maxPerParent": 1,
      "name": "pileup_speed_separation",
      "parentPath": "/e/*/e",
      "requiredMode": "pileup",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectToneReader",
        "js": "shareProtocolReadEffectTone"
      },
      "id": "tone",
      "maxPerParent": 1,
      "name": "pileup_timbre_separation",
      "parentPath": "/e/*/e",
      "requiredMode": "pileup",
      "status": "registered"
    },
    {
      "allowedChildTypes": [],
      "appliesTo": {
        "dId": "custom"
      },
      "cardinality": "0..1",
      "fields": [
        "l"
      ],
      "handlers": {
        "dart": "ShareProtocolEffectFreqReader",
        "js": "shareProtocolReadEffectFreq"
      },
      "id": "freq",
      "maxPerParent": 1,
      "name": "pileup_frequency_separation",
      "parentPath": "/e/*/e",
      "requiredMode": "pileup",
      "status": "registered"
    }
  ]
};
});
