#!/usr/bin/env node
/**
 * Synchronizes shared i18n copy and contest names from Flutter SSOT sources:
 *   - lib/contest_type/contest_definition.dart (ContestRegistry.all)
 *   - lib/l10n/app_{zh_Hans,zh_Hant,en,ja}.arb (46 shared ARB keys)
 *
 * Generates deploy/cloudflare/share/public/i18n_shared.generated.js.
 *
 * Usage:
 *   node scripts/sync-share-i18n.mjs
 *   node scripts/sync-share-i18n.mjs --check
 */

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));
export const DEFAULT_REPO_ROOT = path.resolve(SCRIPT_DIR, '..', '..', '..');
export const OUTPUT_REL_PATH = path.join(
  'deploy',
  'cloudflare',
  'share',
  'public',
  'i18n_shared.generated.js',
);

export const LOCALE_ARB_FILES = {
  'zh-Hans': 'app_zh_Hans.arb',
  'zh-Hant': 'app_zh_Hant.arb',
  en: 'app_en.arb',
  ja: 'app_ja.arb',
};

// 27 static UI & poster labels.
export const SHARED_STATIC_KEYS = {
  themeLight: 'shareThemeLight',
  themeDark: 'shareThemeDark',
  copyReport: 'shareCopyText',
  copiedReport: 'shareTextCopied',
  copyTokenMobileBtn: 'shareCopyToken',
  copiedToken: 'shareTokenCopied',
  operator: 'sharePosterOperator',
  anonymousOp: 'sharePosterAnonymousOperator',
  anonymousTarget: 'challengeAnonymous',
  score: 'sharePosterScore',
  qsos: 'sharePosterQsos',
  rate: 'sharePosterRate',
  accuracy: 'sharePosterAccuracy',
  duration: 'sharePosterDuration',
  details: 'sharePosterDetails',
  callErr: 'sharePosterCallsignErrors',
  exchErr: 'sharePosterExchangeErrors',
  dup: 'sharePosterDuplicates',
  paused: 'sharePosterPaused',
  seed: 'sharePosterSeed',
  endedT: 'sharePosterEndedCompleted',
  endedS: 'sharePosterEndedEarly',
  endedE: 'sharePosterEndedPool',
  endedR: 'sharePosterEndedReplay',
  scanPrompt: 'sharePosterScanPrompt',
  scanBody: 'sharePosterScanBody',
  tie: 'challengeVsTie',
};

// 7 ARB placeholder templates.
export const SHARED_TEMPLATE_KEYS = {
  wonBy: 'challengeVsWin',
  behindBy: 'challengeVsBehind',
  reportHeader: 'shareTextHeader',
  reportVs: 'shareTextVs',
  reportMetrics: 'shareTextMetrics',
  reportDetails: 'shareTextDetails',
  reportChallenge: 'shareTextChallenge',
};

// 12 domain enum keys across 3 groups.
export const SHARED_ENUM_KEYS = {
  modes: {
    run: 'modeRun',
    'search-and-pounce': 'modeSearchAndPounce',
    pileup: 'modePileup',
  },
  diffs: {
    beginner: 'difficultyBeginner',
    standard: 'difficultyStandard',
    advanced: 'difficultyAdvanced',
  },
  accents: {
    auto: 'accentAuto',
    us: 'accentUs',
    uk: 'accentUk',
    jp: 'accentJapan',
    ru: 'accentRussia',
    in: 'accentIndiaSea',
  },
};

export function parseContestNames(dartSource) {
  const registryMatch = dartSource.match(
    /static\s+const\s+all\s*=\s*<ContestDefinition>\s*\[([\s\S]*?)\];/,
  );
  if (!registryMatch) {
    throw new Error('Could not locate ContestRegistry.all in Dart source');
  }

  const classNames = [
    ...registryMatch[1].matchAll(/([A-Za-z0-9_]+)\s*\(/g),
  ].map((m) => m[1]);
  if (classNames.length === 0) {
    throw new Error('ContestRegistry.all contains no ContestDefinition items');
  }

  const contestNames = {};
  for (const className of classNames) {
    const classRe = new RegExp(
      `class\\s+${className}\\s+extends\\s+[A-Za-z0-9_]+\\s*\\{([\\s\\S]*?)\\n\\}`,
    );
    const classMatch = dartSource.match(classRe);
    if (!classMatch) {
      throw new Error(`Could not find class definition for ${className}`);
    }
    const body = classMatch[1];
    const idMatch = body.match(/String\s+get\s+id\s*=>\s*'([^']+)';/);
    const nameMatch = body.match(/String\s+get\s+name\s*=>\s*'([^']+)';/);
    if (!idMatch || !nameMatch) {
      throw new Error(
        `Missing id or name getter on ContestDefinition ${className}`,
      );
    }
    contestNames[idMatch[1]] = nameMatch[1];
  }

  return contestNames;
}

function readRequiredArbValue(arb, arbFile, arbKey) {
  const val = arb[arbKey];
  if (typeof val !== 'string' || val.length === 0) {
    throw new Error(`Missing or invalid ARB key "${arbKey}" in ${arbFile}`);
  }
  return val;
}

export function buildSharedI18nData(repoRoot = DEFAULT_REPO_ROOT) {
  const contestDefPath = path.join(
    repoRoot,
    'lib',
    'contest_type',
    'contest_definition.dart',
  );
  const dartSource = fs.readFileSync(contestDefPath, 'utf8');
  const CONTEST_NAMES = parseContestNames(dartSource);

  const I18N = {};
  for (const [locale, arbFile] of Object.entries(LOCALE_ARB_FILES)) {
    const arbPath = path.join(repoRoot, 'lib', 'l10n', arbFile);
    const arb = JSON.parse(fs.readFileSync(arbPath, 'utf8'));
    const entry = {};

    for (const [shareKey, arbKey] of Object.entries(SHARED_STATIC_KEYS)) {
      entry[shareKey] = readRequiredArbValue(arb, arbFile, arbKey);
    }
    for (const [shareKey, arbKey] of Object.entries(SHARED_TEMPLATE_KEYS)) {
      entry[shareKey] = readRequiredArbValue(arb, arbFile, arbKey);
    }
    for (const [groupKey, mapping] of Object.entries(SHARED_ENUM_KEYS)) {
      entry[groupKey] = {};
      for (const [enumId, arbKey] of Object.entries(mapping)) {
        entry[groupKey][enumId] = readRequiredArbValue(arb, arbFile, arbKey);
      }
    }

    I18N[locale] = entry;
  }

  return { CONTEST_NAMES, I18N };
}

export function generateSharedI18nSource(repoRoot = DEFAULT_REPO_ROOT) {
  const data = buildSharedI18nData(repoRoot);
  const payloadJson = JSON.stringify(data, null, 2);
  return (
    '/* AUTO-GENERATED FILE — DO NOT EDIT BY HAND.\n' +
    ' * Source of truth: lib/contest_type/contest_definition.dart + lib/l10n/app_{zh_Hans,zh_Hant,en,ja}.arb\n' +
    ' * Regenerate via: cd deploy/cloudflare && npm run sync:share-i18n\n' +
    ' */\n' +
    '(function (root, factory) {\n' +
    "  if (typeof module === 'object' && module.exports) {\n" +
    '    module.exports = factory();\n' +
    '  } else {\n' +
    '    root.SSBShareSharedI18n = factory();\n' +
    '  }\n' +
    "})(typeof globalThis !== 'undefined' ? globalThis : this, function () {\n" +
    "  'use strict';\n" +
    `  return ${payloadJson.replace(/\n/g, '\n  ')};\n` +
    '});\n'
  );
}

function main() {
  const args = new Set(process.argv.slice(2));
  const checkOnly = args.has('--check');
  const outPath = path.join(DEFAULT_REPO_ROOT, OUTPUT_REL_PATH);
  const generated = generateSharedI18nSource(DEFAULT_REPO_ROOT);

  if (checkOnly) {
    if (!fs.existsSync(outPath)) {
      console.error(
        `Missing ${OUTPUT_REL_PATH}. Run: cd deploy/cloudflare && npm run sync:share-i18n`,
      );
      process.exit(1);
    }
    const existing = fs.readFileSync(outPath, 'utf8');
    if (existing !== generated) {
      console.error(
        `Out-of-sync ${OUTPUT_REL_PATH}. Run: cd deploy/cloudflare && npm run sync:share-i18n`,
      );
      process.exit(1);
    }
    console.log(
      `OK: ${OUTPUT_REL_PATH} is in sync with ARB & ContestRegistry.`,
    );
    return;
  }

  fs.writeFileSync(outPath, generated, 'utf8');
  console.log(`Generated ${OUTPUT_REL_PATH}`);
}

const isMain =
  process.argv[1] &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  main();
}
