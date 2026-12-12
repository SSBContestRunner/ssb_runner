/* SSB Runner static share & challenge landing page (design §3, §4, §7, §8).
 * Works in browsers and exports codec helpers for Node.js tests.
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory(require('./inflate.js'), require('./qr.js'));
  } else {
    root.SSBShareApp = factory(root.SSBInflate, root.SSBQr);
    if (typeof document !== 'undefined') {
      document.addEventListener('DOMContentLoaded', function () {
        root.SSBShareApp.mount(document.getElementById('app'));
      });
    }
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function (inflateMod, qrMod) {
  'use strict';

  var MAX_TOKEN_LENGTH = 1024;
  var MAX_JSON_BYTES = 2048;

  var CONTEST_NAMES = {
    'CQ-WPX': 'CQ WPX',
    'CQ-WW-SSB': 'CQ WW',
    'ARRL-DX': 'ARRL DX',
    'IARU-HF': 'IARU HF',
    'JIDX-SSB': 'JIDX SSB'
  };
  var VALID_MODES = { run: true, 'search-and-pounce': true, pileup: true };
  var VALID_DIFFICULTIES = { beginner: true, standard: true, advanced: true };
  var VALID_ACCENTS = { auto: true, us: true, uk: true, jp: true, ru: true, in: true };
  var VALID_END_REASONS = { t: true, s: true, e: true, r: true };
  var CALLSIGN_RE = /^[A-Z0-9/-]+$/;
  var TOKEN_RE = /^[A-Za-z0-9_-]+$/;

  var I18N = {
    'zh-Hans': {
      pageTitle: 'SSB Runner · 成绩单',
      saveBanner: '长按下方成绩单保存图片，即可发布到微信朋友圈',
      themeLight: '晴空浅色',
      themeDark: '夜航深色',
      copyReport: '复制文字战报',
      copiedReport: '已复制文字战报',
      challengeCardTitle: '接受这场同题挑战',
      challengeCardBodyDesktop: '使用完全一致的题目种子、口音、难度与时长，和好友来一场同台 PK。',
      challengeCardBodyMobile: '训练台需使用电脑物理键盘，复制口令后可在电脑端 SSB Runner 或桌面 Chrome 打开 app.ssbrunner.com 应战。',
      openWebBtn: '立即在浏览器开打',
      openNightlyLink: '或使用 Nightly 预览版打开',
      copyTokenDesktopBtn: '复制挑战口令（供桌面客户端使用）',
      copyTokenMobileBtn: '复制挑战口令',
      copiedToken: '挑战口令已复制',
      copyManualHint: '若未自动复制，请长按上方口令框全选复制。',
      downloadLink: '访问官网下载桌面版 · ssbrunner.com',
      invalidTitle: '成绩链接无效或已损坏',
      invalidBody: '请向好友索取完整的分享链接或挑战口令后重试。',
      backHome: '前往 SSB Runner 官网',
      operator: '操作员',
      anonymousOp: '匿名',
      anonymousTarget: '匿名挑战者',
      score: '总分',
      qsos: 'QSO',
      rate: '速率',
      accuracy: '准确率',
      duration: '时长',
      details: '复盘明细（完全透明）',
      callErr: '呼号错',
      exchErr: '交换错',
      dup: '重复',
      paused: '暂停',
      seed: '种子',
      endedT: '正常完赛',
      endedS: '提前结束',
      endedE: '呼号池用尽',
      endedR: '重放完成',
      scanPrompt: '扫码挑战同场题目',
      scanBody: '复现完全一致的呼号与波段条件',
      wonBy: function (p) { return '领先 +' + p + ' 分'; },
      tie: '平局',
      behindBy: function (p) { return '差距 -' + p + ' 分'; },
      modes: { run: '主叫', 'search-and-pounce': '扫频', pileup: 'Pileup' },
      diffs: { beginner: '入门', standard: '标准', advanced: '高阶' },
      accents: { auto: '自动', us: '北美', uk: '英国', jp: '日本', ru: '俄罗斯', in: '印度' },
      reportHeader: function (c, contest, mode, diff, acc) {
        return '[SSB Runner 成绩单] ' + c + ' · ' + contest + ' · ' + mode + ' · ' + diff + ' · ' + acc;
      },
      reportVs: function (name, res, sc) {
        return '[PK] 同题挑战 vs ' + name + '：' + res + '（对方 ' + sc + ' 分）';
      },
      reportMetrics: function (sc, q, rate, acc, dur) {
        return '总分 ' + sc + ' | ' + q + ' QSO | ' + rate + '/h | 准确率 ' + acc + '% | 时长 ' + dur;
      },
      reportDetails: function (ce, ee, du, pc, pd, seed) {
        return '明细：呼号错 ' + ce + ' · 交换错 ' + ee + ' · 重复 ' + du + ' · 暂停 ' + pc + ' 次 (' + pd + ') | 种子 #' + seed;
      },
      reportChallenge: function (url) { return '来挑战同一套题：' + url; }
    },
    'zh-Hant': {
      pageTitle: 'SSB Runner · 成績單',
      saveBanner: '長按下方成績單儲存圖片，即可發佈到微信朋友圈',
      themeLight: '晴空淺色',
      themeDark: '夜航深色',
      copyReport: '複製文字戰報',
      copiedReport: '已複製文字戰報',
      challengeCardTitle: '接受這場同題挑戰',
      challengeCardBodyDesktop: '使用完全一致的題目種子、口音、難度與時長，與好友進行同場 PK。',
      challengeCardBodyMobile: '訓練台需使用電腦實體鍵盤，複製口令後可在電腦端 SSB Runner 或桌面 Chrome 開啟 app.ssbrunner.com 應戰。',
      openWebBtn: '立即在瀏覽器開打',
      openNightlyLink: '或使用 Nightly 預覽版開啟',
      copyTokenDesktopBtn: '複製挑戰口令（供桌面用戶端使用）',
      copyTokenMobileBtn: '複製挑戰口令',
      copiedToken: '已複製挑戰口令',
      copyManualHint: '若未自動複製，請長按上方口令框全選複製。',
      downloadLink: '造訪官網下載桌面版 · ssbrunner.com',
      invalidTitle: '成績連結無效或已損壞',
      invalidBody: '請向好友索取完整的分享連結或挑戰口令後重試。',
      backHome: '前往 SSB Runner 官網',
      operator: '操作員',
      anonymousOp: '匿名',
      anonymousTarget: '匿名挑戰者',
      score: '總分',
      qsos: 'QSO',
      rate: '速率',
      accuracy: '準確率',
      duration: '時長',
      details: '復盤明細（完全透明）',
      callErr: '呼號錯',
      exchErr: '交換錯',
      dup: '重複',
      paused: '暫停',
      seed: '種子',
      endedT: '正常完賽',
      endedS: '提前結束',
      endedE: '呼號池用盡',
      endedR: '重放完成',
      scanPrompt: '掃碼挑戰同場題目',
      scanBody: '重現完全一致的呼號與波段條件',
      wonBy: function (p) { return '領先 +' + p + ' 分'; },
      tie: '平手',
      behindBy: function (p) { return '落後 -' + p + ' 分'; },
      modes: { run: '主叫', 'search-and-pounce': '掃頻', pileup: 'Pileup' },
      diffs: { beginner: '入門', standard: '標準', advanced: '高階' },
      accents: { auto: '自動', us: '北美', uk: '英國', jp: '日本', ru: '俄羅斯', in: '印度' },
      reportHeader: function (c, contest, mode, diff, acc) {
        return '[SSB Runner 成績單] ' + c + ' · ' + contest + ' · ' + mode + ' · ' + diff + ' · ' + acc;
      },
      reportVs: function (name, res, sc) {
        return '[PK] 同題挑戰 vs ' + name + '：' + res + '（對方 ' + sc + ' 分）';
      },
      reportMetrics: function (sc, q, rate, acc, dur) {
        return '總分 ' + sc + ' | ' + q + ' QSO | ' + rate + '/h | 準確率 ' + acc + '% | 時長 ' + dur;
      },
      reportDetails: function (ce, ee, du, pc, pd, seed) {
        return '明細：呼號錯 ' + ce + ' · 交換錯 ' + ee + ' · 重複 ' + du + ' · 暫停 ' + pc + ' 次 (' + pd + ') | 種子 #' + seed;
      },
      reportChallenge: function (url) { return '來挑戰同一套題：' + url; }
    },
    en: {
      pageTitle: 'SSB Runner · Session Result',
      saveBanner: 'Long-press the poster below to save the image and share it',
      themeLight: 'Clear sky',
      themeDark: 'Night radio',
      copyReport: 'Copy text report',
      copiedReport: 'Text report copied',
      challengeCardTitle: 'Accept this same-seed challenge',
      challengeCardBodyDesktop: 'Play the exact same callsign sequence, accent, difficulty and duration.',
      challengeCardBodyMobile: 'Training requires a desktop keyboard. Copy the token and open SSB Runner or desktop Chrome at app.ssbrunner.com.',
      openWebBtn: 'Play now in browser',
      openNightlyLink: 'Or open in Nightly preview',
      copyTokenDesktopBtn: 'Copy challenge token (for desktop app)',
      copyTokenMobileBtn: 'Copy challenge token',
      copiedToken: 'Challenge token copied',
      copyManualHint: 'If clipboard access is blocked, long-press the token box above to copy.',
      downloadLink: 'Visit ssbrunner.com for desktop downloads',
      invalidTitle: 'Result link is invalid or corrupted',
      invalidBody: 'Please ask your friend for a complete share link or challenge token.',
      backHome: 'Visit ssbrunner.com',
      operator: 'OPERATOR',
      anonymousOp: 'Anonymous',
      anonymousTarget: 'Anonymous challenger',
      score: 'SCORE',
      qsos: 'QSOs',
      rate: 'RATE',
      accuracy: 'ACCURACY',
      duration: 'DURATION',
      details: 'Full log review',
      callErr: 'Call errors',
      exchErr: 'Exchange errors',
      dup: 'Duplicates',
      paused: 'Paused',
      seed: 'SEED',
      endedT: 'Completed',
      endedS: 'Stopped early',
      endedE: 'Pool exhausted',
      endedR: 'Replay finished',
      scanPrompt: 'Scan to take the same challenge',
      scanBody: 'Same callsigns and band conditions',
      wonBy: function (p) { return 'Ahead by ' + p + ' pts'; },
      tie: 'Tie',
      behindBy: function (p) { return 'Behind by ' + p + ' pts'; },
      modes: { run: 'Run', 'search-and-pounce': 'Search & Pounce', pileup: 'Pileup' },
      diffs: { beginner: 'Beginner', standard: 'Standard', advanced: 'Advanced' },
      accents: { auto: 'Auto', us: 'North America', uk: 'UK', jp: 'Japan', ru: 'Russia', in: 'India' },
      reportHeader: function (c, contest, mode, diff, acc) {
        return '[SSB Runner result] ' + c + ' · ' + contest + ' · ' + mode + ' · ' + diff + ' · ' + acc;
      },
      reportVs: function (name, res, sc) {
        return '[PK] Same-seed challenge vs ' + name + ': ' + res + ' (opponent ' + sc + ' pts)';
      },
      reportMetrics: function (sc, q, rate, acc, dur) {
        return 'Score ' + sc + ' | ' + q + ' QSO | ' + rate + '/h | Accuracy ' + acc + '% | ' + dur;
      },
      reportDetails: function (ce, ee, du, pc, pd, seed) {
        return 'Details: call errors ' + ce + ' · exchange errors ' + ee + ' · duplicates ' + du + ' · pauses ' + pc + ' (' + pd + ') | seed #' + seed;
      },
      reportChallenge: function (url) { return 'Take the same challenge: ' + url; }
    },
    ja: {
      pageTitle: 'SSB Runner · リザルト',
      saveBanner: '下のスコアカードを長押しして画像を保存し、SNS で共有できます',
      themeLight: 'クリアスカイ',
      themeDark: 'ナイト無電室',
      copyReport: 'テキスト戦報をコピー',
      copiedReport: 'テキスト戦報をコピーしました',
      challengeCardTitle: '同じシードのチャレンジに挑戦',
      challengeCardBodyDesktop: '同じコールサイン列・アクセント・難易度・時間で対戦できます。',
      challengeCardBodyMobile: 'トレーニングには PC の物理キーボードが必要です。トークンをコピーして PC 版 SSB Runner または Chrome で app.ssbrunner.com を開いてください。',
      openWebBtn: 'ブラウザで今すぐ対戦',
      openNightlyLink: 'または Nightly プレビュー版で開く',
      copyTokenDesktopBtn: 'チャレンジトークンをコピー（デスクトップ版用）',
      copyTokenMobileBtn: 'チャレンジトークンをコピー',
      copiedToken: 'チャレンジトークンをコピーしました',
      copyManualHint: '自動コピーできない場合は上のトークン欄を長押ししてコピーしてください。',
      downloadLink: '公式サイト ssbrunner.com',
      invalidTitle: 'スコアリンクが無効または破損しています',
      invalidBody: '完全な共有リンクまたはチャレンジトークンを受け取って再度お試しください。',
      backHome: 'ssbrunner.com へ',
      operator: 'オペレーター',
      anonymousOp: '匿名',
      anonymousTarget: '匿名の挑戦者',
      score: 'スコア',
      qsos: 'QSO',
      rate: 'レート',
      accuracy: '正答率',
      duration: '時間',
      details: '詳細ログ',
      callErr: 'コール誤',
      exchErr: '交換誤',
      dup: '重複',
      paused: '一時停止',
      seed: 'シード',
      endedT: '完了',
      endedS: '途中終了',
      endedE: 'コールサイン枯渇',
      endedR: 'リプレイ完了',
      scanPrompt: 'スキャンして同条件で挑戦',
      scanBody: '同じコールサインとバンドコンディションを再現',
      wonBy: function (p) { return '+' + p + ' 点リード'; },
      tie: '同点',
      behindBy: function (p) { return '-' + p + ' 点差'; },
      modes: { run: 'Run', 'search-and-pounce': 'Search & Pounce', pileup: 'Pileup' },
      diffs: { beginner: '初級', standard: '標準', advanced: '上級' },
      accents: { auto: '自動', us: '北米', uk: '英国', jp: '日本', ru: 'ロシア', in: 'インド' },
      reportHeader: function (c, contest, mode, diff, acc) {
        return '[SSB Runner 戦績] ' + c + ' · ' + contest + ' · ' + mode + ' · ' + diff + ' · ' + acc;
      },
      reportVs: function (name, res, sc) {
        return '[PK] チャレンジ vs ' + name + '：' + res + '（相手 ' + sc + ' 点）';
      },
      reportMetrics: function (sc, q, rate, acc, dur) {
        return 'スコア ' + sc + ' | ' + q + ' QSO | ' + rate + '/h | 正答率 ' + acc + '% | ' + dur;
      },
      reportDetails: function (ce, ee, du, pc, pd, seed) {
        return '詳細：コール誤 ' + ce + ' · 交換誤 ' + ee + ' · 重複 ' + du + ' · 一時停止 ' + pc + ' 回 (' + pd + ') | シード #' + seed;
      },
      reportChallenge: function (url) { return '同じ問題に挑戦：' + url; }
    }
  };

  function decodeBase64Url(str) {
    var b64 = str.replace(/-/g, '+').replace(/_/g, '/');
    while (b64.length % 4 !== 0) b64 += '=';
    if (typeof atob === 'function') {
      var bin = atob(b64);
      var bytes = new Uint8Array(bin.length);
      for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      return bytes;
    }
    return new Uint8Array(Buffer.from(b64, 'base64'));
  }

  function decodeUtf8(bytes) {
    if (typeof TextDecoder !== 'undefined') {
      return new TextDecoder('utf-8', { fatal: true }).decode(bytes);
    }
    return Buffer.from(bytes).toString('utf8');
  }

  function isIntInRange(val, min, max) {
    return typeof val === 'number' &&
      Number.isInteger(val) &&
      val >= min &&
      (max == null || val <= max);
  }

  function optionalCleanString(obj, key, maxLen, pattern) {
    var val = obj[key];
    if (val === undefined || val === null) return null;
    if (typeof val !== 'string' || val.length > maxLen) {
      throw new Error('invalid ' + key);
    }
    if (pattern && !pattern.test(val)) {
      throw new Error('invalid ' + key + ' characters');
    }
    return val;
  }

  function validatePayload(obj) {
    if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
      throw new Error('payload must be an object');
    }
    if (obj.v !== 1) throw new Error('unsupported protocol version');
    if (typeof obj.c !== 'string' || !CONTEST_NAMES[obj.c]) throw new Error('invalid c');
    if (typeof obj.m !== 'string' || !VALID_MODES[obj.m]) throw new Error('invalid m');
    if (typeof obj.d !== 'string' || !VALID_DIFFICULTIES[obj.d]) throw new Error('invalid d');
    if (typeof obj.a !== 'string' || !VALID_ACCENTS[obj.a]) throw new Error('invalid a');
    if (!isIntInRange(obj.qs, 0, 0x7fffffff)) throw new Error('invalid qs');
    if (!isIntInRange(obj.as, 0, 0x7fffffff)) throw new Error('invalid as');
    if (!isIntInRange(obj.dm, 1, 180)) throw new Error('invalid dm');
    if (!isIntInRange(obj.sc, 0, null)) throw new Error('invalid sc');
    if (!isIntInRange(obj.q, 1, null)) throw new Error('invalid q');
    if (!isIntInRange(obj.ok, 0, obj.q)) throw new Error('invalid ok');
    if (!isIntInRange(obj.ce, 0, obj.q)) throw new Error('invalid ce');
    if (!isIntInRange(obj.ee, 0, obj.q)) throw new Error('invalid ee');
    var du = obj.du === undefined ? 0 : obj.du;
    var pc = obj.pc === undefined ? 0 : obj.pc;
    var ps = obj.ps === undefined ? 0 : obj.ps;
    if (!isIntInRange(du, 0, null)) throw new Error('invalid du');
    if (!isIntInRange(pc, 0, null)) throw new Error('invalid pc');
    if (!isIntInRange(ps, 0, null)) throw new Error('invalid ps');
    if (!isIntInRange(obj.es, 1, null)) throw new Error('invalid es');
    if (!isIntInRange(obj.ts, 0, null)) throw new Error('invalid ts');

    var cs = optionalCleanString(obj, 'cs', 16, CALLSIGN_RE);
    var av = optionalCleanString(obj, 'av', 24, null);
    var er = optionalCleanString(obj, 'er', 1, null);
    if (er !== null && !VALID_END_REASONS[er]) throw new Error('invalid er');
    var l = optionalCleanString(obj, 'l', 8, null);
    var th = optionalCleanString(obj, 'th', 1, null);
    if (th !== null && th !== 'l' && th !== 'd') throw new Error('invalid th');

    var vs = null;
    if (obj.vs !== undefined && obj.vs !== null) {
      if (typeof obj.vs !== 'object' || Array.isArray(obj.vs)) {
        throw new Error('invalid vs');
      }
      var vsCs = optionalCleanString(obj.vs, 'cs', 16, CALLSIGN_RE);
      var vsAv = optionalCleanString(obj.vs, 'av', 24, null);
      if (!isIntInRange(obj.vs.sc, 0, null)) throw new Error('invalid vs.sc');
      if (!isIntInRange(obj.vs.q, 0, null)) throw new Error('invalid vs.q');
      if (!isIntInRange(obj.vs.ok, 0, obj.vs.q)) throw new Error('invalid vs.ok');
      if (!isIntInRange(obj.vs.es, 0, null)) throw new Error('invalid vs.es');
      vs = {
        cs: vsCs,
        sc: obj.vs.sc,
        q: obj.vs.q,
        ok: obj.vs.ok,
        es: obj.vs.es,
        av: vsAv
      };
    }

    return {
      v: 1,
      c: obj.c,
      m: obj.m,
      d: obj.d,
      a: obj.a,
      qs: obj.qs,
      as: obj.as,
      dm: obj.dm,
      sc: obj.sc,
      q: obj.q,
      ok: obj.ok,
      ce: obj.ce,
      ee: obj.ee,
      du: du,
      es: obj.es,
      pc: pc,
      ps: ps,
      ts: obj.ts,
      cs: cs,
      av: av,
      er: er || 't',
      l: l,
      th: th,
      vs: vs
    };
  }

  function decodeShareToken(token) {
    if (typeof token !== 'string') throw new Error('token must be string');
    var normalized = token.trim();
    if (!normalized) throw new Error('empty token');
    if (normalized.length > MAX_TOKEN_LENGTH) throw new Error('token too long');
    if (!TOKEN_RE.test(normalized)) throw new Error('invalid token characters');
    var compressed = decodeBase64Url(normalized);
    var jsonBytes = inflateMod.inflateRaw(compressed, MAX_JSON_BYTES);
    var parsed = JSON.parse(decodeUtf8(jsonBytes));
    return validatePayload(parsed);
  }

  function parseShareFragment(hash) {
    var clean = String(hash || '').replace(/^[#?]+/, '');
    if (!clean) return { token: null, mode: 'challenge' };
    var params = new URLSearchParams(clean);
    var token = params.get('v1');
    var mode = params.get('m') === 'save' ? 'save' : 'challenge';
    return { token: token, mode: mode };
  }

  function resolveHosts() {
    return {
      shareOrigin: 'https://s.ssbrunner.com',
      webOrigin: 'https://app.ssbrunner.com',
      nightlyWebOrigin: 'https://nightly.ssbrunner.com'
    };
  }

  function formatNumber(n) {
    var neg = n < 0;
    var s = String(Math.abs(n));
    var out = '';
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 === 0) out += ',';
      out += s[i];
    }
    return neg ? '-' + out : out;
  }

  function formatDuration(sec) {
    var total = sec < 0 ? 0 : sec;
    var h = Math.floor(total / 3600);
    var m = Math.floor((total % 3600) / 60);
    var s = total % 60;
    function two(v) { return v < 10 ? '0' + v : String(v); }
    return h > 0 ? h + ':' + two(m) + ':' + two(s) : two(m) + ':' + two(s);
  }

  function formatUtc(tsSeconds) {
    var d = new Date(tsSeconds * 1000);
    function two(v) { return v < 10 ? '0' + v : String(v); }
    return d.getUTCFullYear() + '-' + two(d.getUTCMonth() + 1) + '-' +
      two(d.getUTCDate()) + ' ' + two(d.getUTCHours()) + ':' +
      two(d.getUTCMinutes()) + 'Z';
  }

  function normalizeLang(lang) {
    if (!lang) return null;
    if (I18N[lang]) return lang;
    var lower = String(lang).toLowerCase();
    if (lower.indexOf('ja') === 0) return 'ja';
    if (lower.indexOf('zh') === 0) {
      if (lower.indexOf('hant') !== -1 || lower.indexOf('tw') !== -1 ||
          lower.indexOf('hk') !== -1 || lower.indexOf('mo') !== -1) {
        return 'zh-Hant';
      }
      return 'zh-Hans';
    }
    if (lower.indexOf('en') === 0) return 'en';
    return null;
  }

  function isMobileBrowser() {
    if (typeof navigator === 'undefined') return false;
    var ua = navigator.userAgent || '';
    var mobileUa = /MicroMessenger|Android|iPhone|iPod|Mobile|HarmonyOS/i.test(ua);
    var narrowTouch = typeof window !== 'undefined' &&
      window.matchMedia &&
      window.matchMedia('(pointer: coarse)').matches &&
      Math.min(window.screen.width || 999, window.screen.height || 999) < 640;
    return mobileUa || narrowTouch;
  }

  function buildTextReport(payload, lang, shareUrl) {
    var t = I18N[lang] || I18N.en;
    var contest = CONTEST_NAMES[payload.c] || payload.c;
    var call = payload.cs || t.anonymousTarget;
    var rate = (payload.q * 3600 / payload.es).toFixed(1);
    var acc = (payload.ok * 100 / payload.q).toFixed(1);
    var lines = [
      t.reportHeader(
        call,
        contest,
        t.modes[payload.m] || payload.m,
        t.diffs[payload.d] || payload.d,
        t.accents[payload.a] || payload.a
      )
    ];
    if (payload.vs) {
      var delta = payload.sc - payload.vs.sc;
      var res = delta > 0 ? t.wonBy(delta) : delta < 0 ? t.behindBy(-delta) : t.tie;
      lines.push(
        t.reportVs(
          payload.vs.cs || t.anonymousTarget,
          res,
          formatNumber(payload.vs.sc)
        )
      );
    }
    lines.push(t.reportMetrics(formatNumber(payload.sc), payload.q, rate, acc, formatDuration(payload.es)));
    lines.push(t.reportDetails(payload.ce, payload.ee, payload.du, payload.pc, formatDuration(payload.ps), payload.qs));
    lines.push(t.reportChallenge(shareUrl));
    return lines.join('\n');
  }

  function roundRect(ctx, x, y, w, h, r) {
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.arcTo(x + w, y, x + w, y + h, r);
    ctx.arcTo(x + w, y + h, x, y + h, r);
    ctx.arcTo(x, y + h, x, y, r);
    ctx.arcTo(x, y, x + w, y, r);
    ctx.closePath();
  }

  function drawEllipsisText(ctx, text, x, y, maxWidth) {
    var s = String(text);
    if (ctx.measureText(s).width <= maxWidth) {
      ctx.fillText(s, x, y);
      return;
    }
    while (s.length > 1 && ctx.measureText(s + '…').width > maxWidth) {
      s = s.slice(0, -1);
    }
    ctx.fillText(s + '…', x, y);
  }

  function renderPosterDataUrl(payload, token, opts) {
    var lang = opts.lang;
    var dark = opts.theme === 'd';
    var shareUrl = opts.shareOrigin + '/#v1=' + token;
    var t = I18N[lang] || I18N.en;

    var canvas = document.createElement('canvas');
    canvas.width = 1080;
    canvas.height = 1440;
    var ctx = canvas.getContext('2d');
    ctx.scale(3, 3); // 360 x 480 logical coordinate space matching SharePosterPainter.

    var mono = 'ui-monospace, SFMono-Regular, Menlo, Consolas, monospace';
    var sans = '-apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", sans-serif';

    var cBgTop = dark ? '#070F1C' : '#F4F8FE';
    var cBgBot = dark ? '#111E32' : '#E6F0FC';
    var cSurface = dark ? 'rgba(22, 37, 60, 0.92)' : '#FFFFFF';
    var cText = dark ? '#E4ECF9' : '#182030';
    var cSec = dark ? '#B6C7DD' : '#4D5E73';
    var cAcc = dark ? '#A7CCFF' : '#0059BA';
    var cAccCool = dark ? '#6FD3ED' : '#0059BA';
    var cSuccess = dark ? '#6FDFAC' : '#177D4B';
    var cError = dark ? '#FFB4AB' : '#BA1A1A';
    var cHair = dark ? 'rgba(255, 255, 255, 0.2)' : 'rgba(16, 42, 58, 0.1)';

    var grad = ctx.createLinearGradient(0, 0, 0, 480);
    grad.addColorStop(0, cBgTop);
    grad.addColorStop(1, cBgBot);
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, 360, 480);

    ctx.fillStyle = cAcc;
    ctx.globalAlpha = 0.28;
    for (var ti = 0; ti < 54; ti++) {
      ctx.fillRect(21.33 + ti * 6, 0, 0.83, ti % 6 === 0 ? 4 : 2);
    }
    ctx.globalAlpha = 1;

    // Top bar.
    var markGrad = ctx.createLinearGradient(21.33, 17.33, 46.67, 42.67);
    markGrad.addColorStop(0, cAcc);
    markGrad.addColorStop(1, cAccCool);
    roundRect(ctx, 21.33, 17.33, 25.33, 25.33, 6.67);
    ctx.fillStyle = markGrad;
    ctx.fill();

    ctx.fillStyle = 'rgba(255, 255, 255, 0.94)';
    var barH = [6, 11.33, 8.67, 13.33];
    for (var bi = 0; bi < 4; bi++) {
      roundRect(ctx, 26 + bi * 4, 30 - barH[bi] / 2, 1.67, barH[bi], 0.83);
      ctx.fill();
    }

    ctx.textBaseline = 'top';
    ctx.textAlign = 'left';
    ctx.fillStyle = cText;
    ctx.font = '700 11.33px ' + mono;
    ctx.fillText('SSB RUNNER', 53.33, 17.5);

    ctx.fillStyle = cSec;
    ctx.font = '400 7.33px ' + sans;
    drawEllipsisText(ctx, t.operator + ': ' + (payload.cs || t.anonymousOp), 53.33, 33.5, 285);

    ctx.textAlign = 'right';
    ctx.font = '400 7.33px ' + mono;
    ctx.fillText(formatUtc(payload.ts), 338.67, 19.5);
    ctx.textAlign = 'left';

    ctx.fillStyle = cHair;
    ctx.fillRect(21.33, 57.33, 317.34, 0.33);

    var y = 72;
    if (payload.vs) {
      var delta = payload.sc - payload.vs.sc;
      var badgeColor = delta > 0 ? cSuccess : delta < 0 ? cSec : cAcc;
      roundRect(ctx, 21.33, y, 317.34, 21.33, 4.67);
      ctx.fillStyle = cSurface;
      ctx.fill();
      ctx.strokeStyle = badgeColor;
      ctx.lineWidth = 0.4;
      ctx.globalAlpha = 0.35;
      ctx.stroke();
      ctx.globalAlpha = 1;

      var vsText = 'VS ' + (payload.vs.cs || t.anonymousTarget) + ' · ' +
        (delta > 0 ? t.wonBy(delta) : delta < 0 ? t.behindBy(-delta) : t.tie);
      ctx.fillStyle = badgeColor;
      ctx.font = '600 8px ' + sans;
      drawEllipsisText(ctx, vsText, 29.33, y + 6.5, 300);
      y += 29.33;
    }

    // Chips.
    var chips = [
      CONTEST_NAMES[payload.c] || payload.c,
      t.modes[payload.m] || payload.m,
      t.diffs[payload.d] || payload.d,
      t.accents[payload.a] || payload.a
    ];
    var cx = 21.33;
    ctx.font = '400 6.67px ' + sans;
    for (var ci = 0; ci < chips.length; ci++) {
      var chipLabel = String(chips[ci]);
      var cw = Math.min(100, ctx.measureText(chipLabel).width) + 10;
      if (cx + cw > 338.67) break;
      roundRect(ctx, cx, y, cw, 14, 7);
      ctx.fillStyle = cSurface;
      ctx.fill();
      ctx.strokeStyle = cHair;
      ctx.lineWidth = 0.33;
      ctx.stroke();
      ctx.fillStyle = cSec;
      drawEllipsisText(ctx, chipLabel, cx + 5, y + 3.8, 90);
      cx += cw + 4;
    }
    y += 22.67;

    // Hero score.
    ctx.textAlign = 'center';
    ctx.fillStyle = cSec;
    ctx.font = '600 7.33px ' + sans;
    ctx.fillText(t.score, 180, y + 1);
    ctx.fillStyle = cAcc;
    ctx.font = '700 44px ' + mono;
    ctx.fillText(formatNumber(payload.sc), 180, y + 11);
    ctx.textAlign = 'left';
    y += 77.33;

    // 2x2 metric grid.
    var gap = 10.67;
    var cardW = (317.34 - gap) / 2;
    var cards = [
      [t.qsos, formatNumber(payload.q)],
      [t.rate, (payload.q * 3600 / payload.es).toFixed(1) + '/h'],
      [t.accuracy, (payload.ok * 100 / payload.q).toFixed(1) + '%'],
      [t.duration, formatDuration(payload.es)]
    ];
    for (var gi = 0; gi < cards.length; gi++) {
      var left = 21.33 + (gi % 2 === 0 ? 0 : cardW + gap);
      var top = y + (gi < 2 ? 0 : 49.33);
      roundRect(ctx, left, top, cardW, 40, 5.33);
      ctx.fillStyle = cSurface;
      ctx.fill();
      ctx.strokeStyle = cHair;
      ctx.lineWidth = 0.33;
      ctx.stroke();

      ctx.fillStyle = cSec;
      ctx.font = '400 6.33px ' + sans;
      drawEllipsisText(ctx, cards[gi][0], left + 7.33, top + 6.5, cardW - 14.67);
      ctx.fillStyle = cText;
      ctx.font = '700 15.33px ' + mono;
      drawEllipsisText(ctx, cards[gi][1], left + 7.33, top + 17.5, cardW - 14.67);
    }
    y += 97.33;

    // Transparent details.
    ctx.fillStyle = cHair;
    ctx.fillRect(21.33, y, 317.34, 0.33);
    ctx.fillStyle = cSec;
    ctx.font = '600 6.33px ' + sans;
    drawEllipsisText(ctx, t.details, 21.33, y + 6.5, 317.34);

    var hasErrors = payload.ce > 0 || payload.ee > 0;
    ctx.fillStyle = hasErrors ? cError : cText;
    ctx.font = '400 7.33px ' + sans;
    var errLine = t.callErr + ' ' + payload.ce + '   ·   ' +
      t.exchErr + ' ' + payload.ee + '   ·   ' +
      t.dup + ' ' + payload.du;
    drawEllipsisText(ctx, errLine, 21.33, y + 16.5, 317.34);

    var endLabel = payload.er === 's' ? t.endedS
      : payload.er === 'e' ? t.endedE
      : payload.er === 'r' ? t.endedR
      : t.endedT;
    var pauseLine = t.paused + ' ' + payload.pc +
      (payload.ps > 0 ? ' (' + formatDuration(payload.ps) + ')' : '') +
      '   ·   ' + endLabel;
    ctx.fillStyle = cText;
    drawEllipsisText(ctx, pauseLine, 21.33, y + 28, 317.34);

    ctx.fillStyle = cSec;
    ctx.font = '400 6.33px ' + mono;
    var seedLine = t.seed + ' #' + payload.qs + (payload.av ? '   ·   v' + payload.av : '');
    drawEllipsisText(ctx, seedLine, 21.33, y + 39.5, 317.34);

    // Footer + Challenge QR.
    var qrSize = 56;
    var qrLeft = 360 - 21.33 - qrSize;
    var qrTop = 480 - 21.33 - qrSize;
    ctx.fillStyle = cHair;
    ctx.fillRect(21.33, qrTop - 8.67, 317.34, 0.33);

    ctx.fillStyle = cText;
    ctx.font = '700 10px ' + sans;
    drawEllipsisText(ctx, t.scanPrompt, 21.33, qrTop + 2, qrLeft - 32);
    ctx.fillStyle = cSec;
    ctx.font = '400 7px ' + sans;
    drawEllipsisText(ctx, t.scanBody, 21.33, qrTop + 17, qrLeft - 32);
    ctx.fillStyle = cAcc;
    ctx.font = '600 8px ' + mono;
    ctx.fillText('ssbrunner.com', 21.33, qrTop + 40);

    var qr = qrMod.encodeQr(shareUrl);
    var quiet = 4;
    var modPx = qrSize / (qr.size + quiet * 2);
    roundRect(ctx, qrLeft, qrTop, qrSize, qrSize, 5.33);
    ctx.fillStyle = '#FFFFFF';
    ctx.fill();
    ctx.fillStyle = '#070F1C';
    for (var r = 0; r < qr.size; r++) {
      for (var c = 0; c < qr.size; c++) {
        if (qr.isDark(r, c)) {
          ctx.fillRect(
            qrLeft + (c + quiet) * modPx,
            qrTop + (r + quiet) * modPx,
            modPx + 0.04,
            modPx + 0.04
          );
        }
      }
    }

    return canvas.toDataURL('image/png');
  }

  function el(tag, attrs, text) {
    var node = document.createElement(tag);
    if (attrs) {
      for (var k in attrs) {
        if (Object.prototype.hasOwnProperty.call(attrs, k)) {
          node.setAttribute(k, attrs[k]);
        }
      }
    }
    if (text !== undefined && text !== null) {
      node.textContent = text;
    }
    return node;
  }

  function copyWithFallback(text, onSuccess, onFail) {
    function legacyCopy() {
      var ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      var ok = false;
      try {
        ok = document.execCommand && document.execCommand('copy');
      } catch (_) {
        ok = false;
      }
      document.body.removeChild(ta);
      return !!ok;
    }

    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(onSuccess, function () {
        if (legacyCopy()) onSuccess();
        else onFail();
      });
    } else if (legacyCopy()) {
      onSuccess();
    } else {
      onFail();
    }
  }

  function mount(rootEl) {
    if (!rootEl) return;
    var hosts = resolveHosts();
    var parsed = parseShareFragment(window.location.hash);
    var browserLang = normalizeLang(navigator.language || (navigator.languages && navigator.languages[0])) || 'zh-Hans';

    var payload = null;
    if (parsed.token) {
      try {
        payload = decodeShareToken(parsed.token);
      } catch (_) {
        payload = null;
      }
    }

    var state = {
      lang: (payload && normalizeLang(payload.l)) || browserLang,
      theme: (payload && (payload.th === 'l' || payload.th === 'd')) ? payload.th : 'l',
      feedback: ''
    };

    function render() {
      var t = I18N[state.lang] || I18N.en;
      document.documentElement.lang = state.lang;
      document.title = t.pageTitle;
      while (rootEl.firstChild) rootEl.removeChild(rootEl.firstChild);

      var topbar = el('header', { class: 'topbar' });
      var brand = el('a', { class: 'brand', href: 'https://ssbrunner.com', rel: 'noopener noreferrer' });
      brand.appendChild(el('img', { src: '/logo_mark.png', alt: 'SSB Runner' }));
      brand.appendChild(el('span', null, 'SSB Runner'));
      topbar.appendChild(brand);

      var langRow = el('div', { class: 'lang-row', role: 'group', 'aria-label': 'Language' });
      var langs = [
        ['zh-Hans', '简中'],
        ['zh-Hant', '繁中'],
        ['en', 'EN'],
        ['ja', '日本語']
      ];
      for (var li = 0; li < langs.length; li++) {
        (function (code, label) {
          var btn = el('button', {
            type: 'button',
            class: 'lang-btn',
            'aria-pressed': String(state.lang === code)
          }, label);
          btn.addEventListener('click', function () {
            state.lang = code;
            state.feedback = '';
            render();
          });
          langRow.appendChild(btn);
        })(langs[li][0], langs[li][1]);
      }
      topbar.appendChild(langRow);
      rootEl.appendChild(topbar);

      if (!payload) {
        var errCard = el('section', { class: 'card error-card' });
        errCard.appendChild(el('h2', null, t.invalidTitle));
        errCard.appendChild(el('p', null, t.invalidBody));
        var homeLink = el('a', {
          class: 'btn btn-primary',
          href: 'https://ssbrunner.com',
          rel: 'noopener noreferrer'
        }, t.backHome);
        errCard.appendChild(homeLink);
        rootEl.appendChild(errCard);
        return;
      }

      if (parsed.mode === 'save') {
        rootEl.appendChild(el('div', { class: 'save-banner' }, t.saveBanner));
      }

      var dataUrl = renderPosterDataUrl(payload, parsed.token, {
        lang: state.lang,
        theme: state.theme,
        shareOrigin: hosts.shareOrigin
      });
      var posterWrap = el('div', { class: 'poster-wrap' });
      var posterImg = el('img', {
        class: 'poster-img',
        src: dataUrl,
        alt: t.pageTitle
      });
      posterWrap.appendChild(posterImg);
      rootEl.appendChild(posterWrap);

      var controls = el('div', { class: 'controls' });
      var themeGroup = el('div', { class: 'theme-group', role: 'group' });
      var lightBtn = el('button', {
        type: 'button',
        class: 'theme-btn',
        'aria-pressed': String(state.theme === 'l')
      }, t.themeLight);
      lightBtn.addEventListener('click', function () {
        state.theme = 'l';
        render();
      });
      var darkBtn = el('button', {
        type: 'button',
        class: 'theme-btn',
        'aria-pressed': String(state.theme === 'd')
      }, t.themeDark);
      darkBtn.addEventListener('click', function () {
        state.theme = 'd';
        render();
      });
      themeGroup.appendChild(lightBtn);
      themeGroup.appendChild(darkBtn);
      controls.appendChild(themeGroup);

      var shareUrl = hosts.shareOrigin + '/#v1=' + parsed.token;
      var challengeToken = 'SSB-CHALLENGE-v1:' + parsed.token;
      var webUrl = hosts.webOrigin + '/?challenge=v1:' + parsed.token;
      var nightlyWebUrl = hosts.nightlyWebOrigin + '/?challenge=v1:' + parsed.token;

      var copyReportBtn = el('button', {
        type: 'button',
        class: 'btn btn-compact'
      }, t.copyReport);
      copyReportBtn.addEventListener('click', function () {
        var text = buildTextReport(payload, state.lang, shareUrl);
        copyWithFallback(
          text,
          function () { state.feedback = t.copiedReport; render(); },
          function () { state.feedback = t.copyManualHint; render(); }
        );
      });
      controls.appendChild(copyReportBtn);
      rootEl.appendChild(controls);

      if (parsed.mode === 'save') {
        if (state.feedback) {
          rootEl.appendChild(el('div', { class: 'feedback' }, state.feedback));
        }
        return;
      }

      var card = el('section', { class: 'card' });
      var mobile = isMobileBrowser();
      card.appendChild(el('h2', null, t.challengeCardTitle));
      card.appendChild(el('p', null, mobile ? t.challengeCardBodyMobile : t.challengeCardBodyDesktop));

      var actions = el('div', { class: 'actions' });
      if (!mobile) {
        actions.appendChild(el('a', {
          class: 'btn btn-primary',
          href: webUrl
        }, t.openWebBtn));
      }

      var tokenBtn = el('button', {
        type: 'button',
        class: mobile ? 'btn btn-primary' : 'btn'
      }, mobile ? t.copyTokenMobileBtn : t.copyTokenDesktopBtn);
      tokenBtn.addEventListener('click', function () {
        copyWithFallback(
          challengeToken,
          function () { state.feedback = t.copiedToken; render(); },
          function () { state.feedback = t.copyManualHint; render(); }
        );
      });
      actions.appendChild(tokenBtn);
      card.appendChild(actions);

      if (!mobile) {
        var nightlyRow = el('div', { class: 'link-row link-row-compact' });
        nightlyRow.appendChild(el('a', {
          class: 'link-muted',
          href: nightlyWebUrl
        }, t.openNightlyLink));
        card.appendChild(nightlyRow);
      }

      card.appendChild(el('div', { class: 'token-box' }, challengeToken));
      card.appendChild(el('div', { class: 'feedback' }, state.feedback));

      var linkRow = el('div', { class: 'link-row' });
      linkRow.appendChild(el('a', {
        class: 'link-muted',
        href: 'https://ssbrunner.com',
        rel: 'noopener noreferrer'
      }, t.downloadLink));
      card.appendChild(linkRow);
      rootEl.appendChild(card);
    }

    render();
    window.addEventListener('hashchange', function () {
      parsed = parseShareFragment(window.location.hash);
      payload = null;
      if (parsed.token) {
        try {
          payload = decodeShareToken(parsed.token);
        } catch (_) {
          payload = null;
        }
      }
      if (payload) {
        state.lang = normalizeLang(payload.l) || state.lang;
        state.theme = (payload.th === 'l' || payload.th === 'd') ? payload.th : state.theme;
      }
      state.feedback = '';
      render();
    });
  }

  return {
    MAX_TOKEN_LENGTH: MAX_TOKEN_LENGTH,
    MAX_JSON_BYTES: MAX_JSON_BYTES,
    decodeShareToken: decodeShareToken,
    parseShareFragment: parseShareFragment,
    resolveHosts: resolveHosts,
    buildTextReport: buildTextReport,
    mount: mount
  };
});
