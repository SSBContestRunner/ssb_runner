/* SSB Runner static share & challenge landing page (design §3, §4, §7, §8).
 * Works in browsers and exports codec helpers for Node.js tests.
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory(
      require('./inflate.js'),
      require('./qr.js'),
      require('./i18n_shared.generated.js'),
      null
    );
  } else {
    root.SSBShareApp = factory(
      root.SSBInflate,
      root.SSBQr,
      root.SSBShareSharedI18n,
      root.SSBShareProtocol
    );
    if (typeof document !== 'undefined') {
      document.addEventListener('DOMContentLoaded', function () {
        root.SSBShareApp.mount(document.getElementById('app'));
      });
    }
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function (inflateMod, qrMod, sharedI18nMod, protocolMod) {
  'use strict';

  var MAX_TOKEN_LENGTH = 1024;
  var MAX_JSON_BYTES = 2048;

  var CONTEST_NAMES = sharedI18nMod.CONTEST_NAMES;
  var VALID_MODES = { run: true, 'search-and-pounce': true, pileup: true };
  var VALID_DIFFICULTIES = { beginner: true, standard: true, advanced: true };
  var VALID_ACCENTS = { auto: true, us: true, uk: true, jp: true, ru: true, in: true, cn: true };
  var VALID_END_REASONS = { t: true, s: true, e: true, r: true };
  var CALLSIGN_RE = /^[A-Z0-9/-]+$/;
  var TOKEN_RE = /^[A-Za-z0-9_-]+$/;

  var PAGE_I18N = {
    'zh-Hans': {
      pageTitle: 'SSB Runner · 成绩单',
      posterLoading: '正在生成成绩单…',
      saveBanner: '长按下方成绩单保存图片，即可发布到微信朋友圈',
      challengeCardTitle: '接受这场同题挑战',
      challengeCardBodyDesktop: '使用完全一致的题目种子、口音、难度与时长，和好友来一场同台 PK。',
      challengeCardBodyMobile: '训练台需使用电脑物理键盘，复制口令后可在电脑端 SSB Runner 或桌面 Chrome 打开 app.ssbrunner.com 应战。',
      openWebBtn: '立即在浏览器开打',
      openNightlyLink: '或使用 Nightly 测试版打开',
      copyTokenDesktopBtn: '复制挑战口令（供桌面客户端使用）',
      copyManualHint: '若未自动复制，请长按上方口令框全选复制。',
      downloadLink: '访问官网下载桌面版 · ssbrunner.com',
      invalidTitle: '成绩链接无效或已损坏',
      invalidBody: '请向好友索取完整的分享链接或挑战口令后重试。',
      backHome: '前往 SSB Runner 官网'
    },
    'zh-Hant': {
      pageTitle: 'SSB Runner · 成績單',
      posterLoading: '正在產生成績單…',
      saveBanner: '長按下方成績單儲存圖片，即可發布到微信朋友圈',
      challengeCardTitle: '接受這場同題挑戰',
      challengeCardBodyDesktop: '使用完全一致的題目種子、口音、難度與時長，與好友進行同場 PK。',
      challengeCardBodyMobile: '訓練台需使用電腦實體鍵盤，複製口令後可在電腦端 SSB Runner 或桌面 Chrome 開啟 app.ssbrunner.com 應戰。',
      openWebBtn: '立即在瀏覽器開打',
      openNightlyLink: '或使用 Nightly 測試版開啟',
      copyTokenDesktopBtn: '複製挑戰口令（供桌面用戶端使用）',
      copyManualHint: '若未自動複製，請長按上方口令框全選複製。',
      downloadLink: '造訪官網下載桌面版 · ssbrunner.com',
      invalidTitle: '成績連結無效或已損壞',
      invalidBody: '請向好友索取完整的分享連結或挑戰口令後重試。',
      backHome: '前往 SSB Runner 官網'
    },
    en: {
      pageTitle: 'SSB Runner · Session Result',
      posterLoading: 'Generating poster…',
      saveBanner: 'Long-press the poster below to save the image and share it',
      challengeCardTitle: 'Accept this same-seed challenge',
      challengeCardBodyDesktop: 'Play the exact same callsign sequence, accent, difficulty and duration.',
      challengeCardBodyMobile: 'Training requires a desktop keyboard. Copy the token and open SSB Runner or desktop Chrome at app.ssbrunner.com.',
      openWebBtn: 'Play now in browser',
      openNightlyLink: 'Or open in Nightly preview',
      copyTokenDesktopBtn: 'Copy challenge token (for desktop app)',
      copyManualHint: 'If clipboard access is blocked, long-press the token box above to copy.',
      downloadLink: 'Visit ssbrunner.com for desktop downloads',
      invalidTitle: 'Result link is invalid or corrupted',
      invalidBody: 'Please ask your friend for a complete share link or challenge token.',
      backHome: 'Visit ssbrunner.com'
    },
    ja: {
      pageTitle: 'SSB Runner · 成績',
      posterLoading: '成績表を生成中…',
      saveBanner: '下の成績表を長押しして画像を保存し、SNS で共有できます',
      challengeCardTitle: '同シードチャレンジに挑戦',
      challengeCardBodyDesktop: '同じコールサイン列・アクセント・難易度・時間で対戦できます。',
      challengeCardBodyMobile: 'トレーニングには PC の物理キーボードが必要です。トークンをコピーして PC 版 SSB Runner または Chrome で app.ssbrunner.com を開いてください。',
      openWebBtn: 'ブラウザで今すぐ対戦',
      openNightlyLink: 'または Nightly 版で開く',
      copyTokenDesktopBtn: 'チャレンジトークンをコピー（デスクトップ版用）',
      copyManualHint: '自動コピーできない場合は上のトークン欄を長押ししてコピーしてください。',
      downloadLink: '公式サイト ssbrunner.com',
      invalidTitle: 'スコアリンクが無効または破損しています',
      invalidBody: '完全な共有リンクまたはチャレンジトークンを受け取って再度お試しください。',
      backHome: 'ssbrunner.com へ'
    }
  };

  function mergeI18n(shared, page) {
    var out = {};
    var locales = ['zh-Hans', 'zh-Hant', 'en', 'ja'];
    for (var i = 0; i < locales.length; i++) {
      var loc = locales[i];
      var merged = {};
      var srcShared = shared[loc] || {};
      var srcPage = page[loc] || {};
      for (var sk in srcShared) {
        if (Object.prototype.hasOwnProperty.call(srcShared, sk)) {
          merged[sk] = srcShared[sk];
        }
      }
      for (var pk in srcPage) {
        if (Object.prototype.hasOwnProperty.call(srcPage, pk)) {
          merged[pk] = srcPage[pk];
        }
      }
      out[loc] = merged;
    }
    return out;
  }

  var I18N = mergeI18n(sharedI18nMod.I18N, PAGE_I18N);

  function formatTemplate(tpl, vars) {
    return String(tpl).replace(/\{([A-Za-z0-9_]+)\}/g, function (match, key) {
      return Object.prototype.hasOwnProperty.call(vars, key) ? String(vars[key]) : match;
    });
  }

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

  var V2_EFFECT_KEYS = [
    'qsb', 'off', 'var', 'qrn', 'beat', 'cw', 'rtty', 'speech', 'adj',
    'leak', 'spl', 'vol', 'spd', 'tone', 'freq'
  ];
  var V2_LETTER_GAPS = [20, 30, 40];

  function validateEffect(raw, key) {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
      throw new Error('invalid difficulty.' + key);
    }
    if (typeof raw.on !== 'boolean' || !isIntInRange(raw.lvl, 1, 3)) {
      throw new Error('invalid difficulty.' + key);
    }
    return { on: raw.on, lvl: raw.lvl };
  }

  function validateDifficultyConfig(raw) {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
      throw new Error('invalid difficulty');
    }
    if (raw.v !== 1) throw new Error('invalid difficulty.v');
    if (typeof raw.src !== 'string' || !VALID_DIFFICULTIES[raw.src]) {
      throw new Error('invalid difficulty.src');
    }
    if (!isIntInRange(raw.speed, 80, 130)) throw new Error('invalid difficulty.speed');
    if (!isIntInRange(raw.snr, 0, 30)) throw new Error('invalid difficulty.snr');
    if (typeof raw.hiss !== 'boolean' || typeof raw.clip !== 'boolean' ||
        typeof raw.hints !== 'boolean') {
      throw new Error('invalid difficulty flags');
    }
    if (!isIntInRange(raw.comp, 1, 3)) throw new Error('invalid difficulty.comp');
    if (!isIntInRange(raw.stations, 2, 4)) throw new Error('invalid difficulty.stations');
    if (!isIntInRange(raw.overlap, 1, 3)) throw new Error('invalid difficulty.overlap');
    if (!V2_LETTER_GAPS.includes(raw.letters)) throw new Error('invalid difficulty.letters');
    if (!isIntInRange(raw.floor, 6, 30)) throw new Error('invalid difficulty.floor');
    var out = {
      v: 1,
      src: raw.src,
      speed: raw.speed,
      snr: raw.snr,
      hiss: raw.hiss,
      clip: raw.clip,
      comp: raw.comp
    };
    for (var i = 0; i < V2_EFFECT_KEYS.length; i++) {
      var key = V2_EFFECT_KEYS[i];
      if (key === 'hints') continue;
      out[key] = validateEffect(raw[key], key);
    }
    out.hints = raw.hints;
    out.stations = raw.stations;
    out.overlap = raw.overlap;
    out.letters = raw.letters;
    out.floor = raw.floor;
    return out;
  }

  function validateV2Extras(obj) {
    var df = validateDifficultyConfig(obj.df);
    if (typeof obj.fp !== 'string' || !/^[0-9a-f]{64}$/.test(obj.fp)) {
      throw new Error('invalid fp');
    }
    if (!isIntInRange(obj.mv, 1, 1)) throw new Error('invalid mv');
    if (!isIntInRange(obj.tv, 1, 1)) throw new Error('invalid tv');
    var snapshot = { fp: obj.fp, c: obj.df };
    var tmin = obj.tmin;
    var tmax = obj.tmax;
    var tid = obj.tid;
    if (tmin !== undefined || tmax !== undefined) {
      if (!isIntInRange(tmin, 0, 0x7fffffff) || !isIntInRange(tmax, 0, 0x7fffffff) ||
          tmin > tmax) {
        throw new Error('invalid overlap timing');
      }
    }
    if (tid !== undefined) {
      if (!isIntInRange(tid, 1, 3)) throw new Error('invalid tid');
    }
    return { snapshot: snapshot, difficulty: df, overlapTiming: tmin === undefined ? null : {
      minMs: tmin,
      maxMs: tmax,
      tier: tid === undefined ? null : tid
    } };
  }

  function validatePayload(obj) {
    if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
      throw new Error('payload must be an object');
    }
    if (obj.v !== 1 && obj.v !== 2) throw new Error('unsupported protocol version');
    var version = obj.v;
    if (typeof obj.c !== 'string' || !CONTEST_NAMES[obj.c]) throw new Error('invalid c');
    if (typeof obj.m !== 'string' || !VALID_MODES[obj.m]) throw new Error('invalid m');
    var validDifficulty = version === 2
      ? (obj.d === 'custom' || VALID_DIFFICULTIES[obj.d])
      : VALID_DIFFICULTIES[obj.d];
    if (typeof obj.d !== 'string' || !validDifficulty) throw new Error('invalid d');
    var extra = version === 2 ? validateV2Extras(obj) : null;
    if (version === 2 && obj.d === 'custom' && !obj.df) throw new Error('invalid d');
    if (version === 2 && obj.d !== 'custom' && obj.df.src !== obj.d) {
      throw new Error('difficulty source mismatch');
    }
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

    var out = {
      v: version,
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
    if (extra) {
      out.df = extra.difficulty;
      out.fp = extra.snapshot.fp;
      out.mv = obj.mv;
      out.tv = obj.tv;
      if (extra.overlapTiming) {
        out.tmin = extra.overlapTiming.minMs;
        out.tmax = extra.overlapTiming.maxMs;
        if (extra.overlapTiming.tier !== null) out.tid = extra.overlapTiming.tier;
      }
    }
    return out;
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
    var token = params.get('s') || params.get('share') || params.get('v2') || params.get('v1');
    var mode = params.get('m') === 'save' ? 'save' : 'challenge';
    return { token: token, mode: mode };
  }

  function isNewShareFragment(hash) {
    var clean = String(hash || '').replace(/^[#?]+/, '');
    if (!clean) return false;
    var params = new URLSearchParams(clean);
    return !!(params.get('s') || params.get('share'));
  }

  function readShareUrl(url, protocol) {
    if (!protocol || typeof protocol.readUrl !== 'function') return null;
    try { return protocol.readUrl(url); } catch (_) { return null; }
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

  function difficultyLabel(payload, t) {
    if (payload.d === 'custom') {
      var source = payload.df && payload.df.src ? t.diffs[payload.df.src] : null;
      if (t.customFrom && source) return formatTemplate(t.customFrom, { source: source });
      return t.diffs.custom || payload.d;
    }
    return t.diffs[payload.d] || payload.d;
  }

  function buildTextReport(payload, lang, shareUrl) {
    var t = I18N[lang] || I18N.en;
    var contest = CONTEST_NAMES[payload.c] || payload.c;
    var call = payload.cs || t.anonymousTarget;
    var rate = (payload.q * 3600 / payload.es).toFixed(1);
    var acc = (payload.ok * 100 / payload.q).toFixed(1);
    var lines = [
      formatTemplate(t.reportHeader, {
        callsign: call,
        contest: contest,
        mode: t.modes[payload.m] || payload.m,
        difficulty: difficultyLabel(payload, t),
        accent: t.accents[payload.a] || payload.a
      })
    ];
    if (payload.vs) {
      var delta = payload.sc - payload.vs.sc;
      var res = delta > 0
        ? formatTemplate(t.wonBy, { points: delta })
        : delta < 0
        ? formatTemplate(t.behindBy, { points: -delta })
        : t.tie;
      lines.push(
        formatTemplate(t.reportVs, {
          name: payload.vs.cs || t.anonymousTarget,
          result: res,
          score: formatNumber(payload.vs.sc)
        })
      );
    }
    lines.push(
      formatTemplate(t.reportMetrics, {
        score: formatNumber(payload.sc),
        qso: payload.q,
        rate: rate,
        accuracy: acc,
        duration: formatDuration(payload.es)
      })
    );
    lines.push(
      formatTemplate(t.reportDetails, {
        callErrors: payload.ce,
        exchangeErrors: payload.ee,
        duplicates: payload.du,
        pauseCount: payload.pc,
        paused: formatDuration(payload.ps),
        seed: payload.qs
      })
    );
    lines.push(formatTemplate(t.reportChallenge, { url: shareUrl }));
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

  var POSTER_LOGO_URL = '/logo_mark.png';

  // The bundled mark is a transparent black silhouette. Repaint it with the
  // poster's accent text colour so it keeps the same contrast on both skins.
  function tintPosterLogo(image, color) {
    var width = image.naturalWidth || image.width || 512;
    var height = image.naturalHeight || image.height || 512;
    var canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    var ctx = canvas.getContext('2d');
    ctx.drawImage(image, 0, 0, width, height);
    ctx.globalCompositeOperation = 'source-in';
    ctx.fillStyle = color;
    ctx.fillRect(0, 0, width, height);
    return canvas;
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

  function trackedTextWidth(ctx, chars, letterSpacing) {
    var total = 0;
    for (var i = 0; i < chars.length; i++) {
      total += ctx.measureText(chars[i]).width;
      if (i > 0) total += letterSpacing;
    }
    return total;
  }

  function drawTrackedText(ctx, text, x, y, letterSpacing, maxWidth, align) {
    var chars = Array.from(String(text));
    if (chars.length === 0) return;
    var width = trackedTextWidth(ctx, chars, letterSpacing);
    if (width > maxWidth) {
      while (chars.length > 1) {
        chars.pop();
        var candidate = chars.concat(['…']);
        width = trackedTextWidth(ctx, candidate, letterSpacing);
        if (width <= maxWidth) {
          chars = candidate;
          break;
        }
      }
      if (chars.length === 1 && chars[0] !== '…') {
        width = trackedTextWidth(ctx, chars, letterSpacing);
      }
    }
    var startX = x;
    if (align === 'center') startX = x - width / 2;
    else if (align === 'right') startX = x - width;

    var prevAlign = ctx.textAlign;
    ctx.textAlign = 'left';
    var curX = startX;
    for (var i = 0; i < chars.length; i++) {
      ctx.fillText(chars[i], curX, y);
      curX += ctx.measureText(chars[i]).width + letterSpacing;
    }
    ctx.textAlign = prevAlign;
  }

  var CJK_BREAK_RE = /[\u3000-\u303F\u3040-\u309F\u30A0-\u30FF\u4E00-\u9FFF\uFF00-\uFFEF]/;

  function tokenizeForWrap(text) {
    var chars = Array.from(String(text));
    var tokens = [];
    var buf = '';
    var bufKind = '';

    function flush() {
      if (buf) {
        tokens.push(buf);
        buf = '';
        bufKind = '';
      }
    }

    for (var i = 0; i < chars.length; i++) {
      var ch = chars[i];
      if (/\s/.test(ch)) {
        if (bufKind !== 'ws') flush();
        buf += ch;
        bufKind = 'ws';
      } else if (CJK_BREAK_RE.test(ch)) {
        flush();
        tokens.push(ch);
      } else {
        if (bufKind !== 'word') flush();
        buf += ch;
        bufKind = 'word';
      }
    }
    flush();
    return tokens;
  }

  function drawWrappedText(ctx, text, x, y, maxWidth, lineHeight, maxLines) {
    var tokens = tokenizeForWrap(text);
    var lines = [];
    var current = '';
    var overflowed = false;

    for (var i = 0; i < tokens.length; i++) {
      var tok = tokens[i];
      var isWs = /^\s+$/.test(tok);
      if (current === '' && isWs) continue;
      var candidate = current + tok;
      if (ctx.measureText(candidate).width <= maxWidth) {
        current = candidate;
        continue;
      }
      if (lines.length + 1 >= maxLines) {
        current = candidate + tokens.slice(i + 1).join('');
        overflowed = true;
        break;
      }
      if (current !== '') {
        lines.push(current.replace(/\s+$/, ''));
        current = isWs ? '' : tok;
      } else {
        var chars = Array.from(tok);
        var part = '';
        for (var j = 0; j < chars.length; j++) {
          if (part !== '' && ctx.measureText(part + chars[j]).width > maxWidth) {
            if (lines.length + 1 >= maxLines) {
              current = part + chars.slice(j).join('') + tokens.slice(i + 1).join('');
              overflowed = true;
              break;
            }
            lines.push(part);
            part = chars[j];
          } else {
            part += chars[j];
          }
        }
        if (overflowed) break;
        current = part;
      }
    }

    if (current !== '') {
      var finalLine = current.replace(/\s+$/, '');
      if (overflowed || ctx.measureText(finalLine).width > maxWidth) {
        var trimmed = finalLine;
        while (trimmed.length > 1 && ctx.measureText(trimmed + '…').width > maxWidth) {
          trimmed = trimmed.slice(0, -1);
        }
        finalLine = trimmed + '…';
      }
      lines.push(finalLine);
    }

    for (var li = 0; li < lines.length && li < maxLines; li++) {
      ctx.fillText(lines[li], x, y + li * lineHeight);
    }
  }

  function posterFontStacks(lang) {
    var mono = '"SSB Iosevka", ui-monospace, SFMono-Regular, Menlo, Consolas, monospace';
    if (lang === 'en') {
      return { mono: mono, body: mono };
    }
    var noto = '"SSB Noto ' + lang + '"';
    return {
      mono: mono,
      body: '"SSB Iosevka", ' + noto + ', -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", sans-serif'
    };
  }

  function collectPosterSampleChars(t) {
    var seen = {};
    var out = '';
    function addStr(s) {
      var str = String(s || '');
      for (var i = 0; i < str.length; i++) {
        var ch = str.charAt(i);
        if (str.charCodeAt(i) > 0x7f && !seen[ch]) {
          seen[ch] = true;
          out += ch;
        }
      }
    }
    var keys = [
      'operator', 'anonymousOp', 'anonymousTarget', 'score', 'qsos', 'rate',
      'accuracy', 'duration', 'details', 'callErr', 'exchErr', 'dup', 'paused',
      'seed', 'endedT', 'endedS', 'endedE', 'endedR', 'scanPrompt', 'scanBody',
      'wonBy', 'tie', 'behindBy', 'customFrom'
    ];
    for (var i = 0; i < keys.length; i++) addStr(t[keys[i]]);
    var groups = [t.modes, t.diffs, t.accents];
    for (var g = 0; g < groups.length; g++) {
      var obj = groups[g] || {};
      for (var k in obj) {
        if (Object.prototype.hasOwnProperty.call(obj, k)) addStr(obj[k]);
      }
    }
    return out;
  }

  function loadPosterFonts(lang, t, monoReady) {
    if (typeof document === 'undefined' || !document.fonts || !document.fonts.load) {
      return Promise.resolve();
    }
    var tasks = monoReady ? [] : [
      document.fonts.load('400 14px "SSB Iosevka"', 'SSB RUNNER0123456789'),
      document.fonts.load('700 44px "SSB Iosevka"', '0123456789,.-')
    ];
    if (lang !== 'en') {
      var sample = collectPosterSampleChars(t) || '成绩';
      var notoFamily = '"SSB Noto ' + lang + '"';
      tasks.push(document.fonts.load('400 10px ' + notoFamily, sample));
      tasks.push(document.fonts.load('700 10px ' + notoFamily, sample));
    }
    return Promise.all(tasks);
  }

  function baselineY(topY, fontSize) {
    // Flutter TextPainter with height: 1.25 places the alphabetic baseline at
    // ~1.000 * fontSize from the line box top for both Iosevka and Noto Sans SC.
    return topY + fontSize;
  }

  function renderPosterDataUrl(payload, token, opts) {
    var lang = opts.lang;
    var dark = opts.theme === 'd';
    var shareUrl = opts.shareOrigin + '/#v' + payload.v + '=' + token;
    var t = I18N[lang] || I18N.en;

    var canvas = document.createElement('canvas');
    canvas.width = 1080;
    canvas.height = 1440;
    var ctx = canvas.getContext('2d');
    ctx.scale(3, 3); // 360 x 480 logical coordinate space matching SharePosterPainter.

    var stacks = posterFontStacks(lang);
    var mono = stacks.mono;
    var body = stacks.body;

    var cBgTop = dark ? '#070F1C' : '#F4F8FE';
    var cBgBot = dark ? '#111E32' : '#E6F0FC';
    var cSurface = dark ? 'rgba(22, 37, 60, 0.92)' : '#FFFFFF';
    var cChipSurface = dark ? 'rgba(22, 37, 60, 0.82)' : '#FFFFFF';
    var cCardSurface = dark ? 'rgba(22, 37, 60, 0.9)' : '#FFFFFF';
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

    if (opts.logo) {
      ctx.save();
      roundRect(ctx, 21.33, 17.33, 25.33, 25.33, 6.67);
      ctx.clip();
      ctx.drawImage(opts.logo, 21.33, 17.33, 25.33, 25.33);
      ctx.restore();
    }

    ctx.textBaseline = 'alphabetic';
    ctx.textAlign = 'left';
    ctx.fillStyle = cText;
    ctx.font = '700 11.33px ' + mono;
    drawTrackedText(ctx, 'SSB RUNNER', 53.33, baselineY(17.33, 11.33), 0.4, 140, 'left');

    ctx.fillStyle = cSec;
    ctx.font = '400 7.33px ' + body;
    drawEllipsisText(
      ctx,
      t.operator + ': ' + (payload.cs || t.anonymousOp),
      53.33,
      baselineY(33.33, 7.33),
      285.34
    );

    ctx.textAlign = 'right';
    ctx.font = '400 7.33px ' + mono;
    ctx.fillText(formatUtc(payload.ts), 338.67, baselineY(19.5, 7.33));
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
        (delta > 0
          ? formatTemplate(t.wonBy, { points: delta })
          : delta < 0
          ? formatTemplate(t.behindBy, { points: -delta })
          : t.tie);
      ctx.fillStyle = badgeColor;
      ctx.font = '600 8px ' + body;
      drawEllipsisText(ctx, vsText, 29.33, baselineY(y + 5.33, 8), 301.33);
      y += 29.33;
    }

    // Chips.
    var chips = [
      CONTEST_NAMES[payload.c] || payload.c,
      t.modes[payload.m] || payload.m,
      difficultyLabel(payload, t),
      t.accents[payload.a] || payload.a
    ];
    var cx = 21.33;
    ctx.font = '400 6.67px ' + body;
    for (var ci = 0; ci < chips.length; ci++) {
      var chipLabel = String(chips[ci]);
      var cw = Math.min(100, ctx.measureText(chipLabel).width) + 10;
      if (cx + cw > 338.67) break;
      roundRect(ctx, cx, y, cw, 14, 7);
      ctx.fillStyle = cChipSurface;
      ctx.fill();
      ctx.strokeStyle = cHair;
      ctx.lineWidth = 0.33;
      ctx.stroke();
      ctx.fillStyle = cSec;
      drawEllipsisText(ctx, chipLabel, cx + 5, baselineY(y + 2.8, 6.67), 93.33);
      cx += cw + 4;
    }
    y += 22.67;

    // Hero score.
    ctx.textAlign = 'center';
    ctx.fillStyle = cSec;
    ctx.font = '600 7.33px ' + body;
    drawTrackedText(ctx, t.score, 180, baselineY(y, 7.33), 1.0, 317.34, 'center');
    ctx.fillStyle = cAcc;
    ctx.font = '700 44px ' + mono;
    ctx.fillText(formatNumber(payload.sc), 180, baselineY(y + 10, 44));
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
      ctx.fillStyle = cCardSurface;
      ctx.fill();
      ctx.strokeStyle = cHair;
      ctx.lineWidth = 0.33;
      ctx.stroke();

      ctx.fillStyle = cSec;
      ctx.font = '400 6.33px ' + body;
      drawEllipsisText(ctx, cards[gi][0], left + 7.33, baselineY(top + 6, 6.33), cardW - 14.67);
      ctx.fillStyle = cText;
      ctx.font = '700 15.33px ' + mono;
      drawEllipsisText(ctx, cards[gi][1], left + 7.33, baselineY(top + 16, 15.33), cardW - 14.67);
    }
    y += 97.33;

    // Transparent details.
    ctx.fillStyle = cHair;
    ctx.fillRect(21.33, y, 317.34, 0.33);
    ctx.fillStyle = cSec;
    ctx.font = '600 6.33px ' + body;
    drawTrackedText(ctx, t.details, 21.33, baselineY(y + 6, 6.33), 0.47, 317.34, 'left');

    var hasErrors = payload.ce > 0 || payload.ee > 0;
    ctx.fillStyle = hasErrors ? cError : cText;
    ctx.font = '400 7.33px ' + body;
    var errLine = t.callErr + ' ' + payload.ce + '   ·   ' +
      t.exchErr + ' ' + payload.ee + '   ·   ' +
      t.dup + ' ' + payload.du;
    drawEllipsisText(ctx, errLine, 21.33, baselineY(y + 16, 7.33), 317.34);

    var endLabel = payload.er === 's' ? t.endedS
      : payload.er === 'e' ? t.endedE
      : payload.er === 'r' ? t.endedR
      : t.endedT;
    var pauseLine = t.paused + ' ' + payload.pc +
      (payload.ps > 0 ? ' (' + formatDuration(payload.ps) + ')' : '') +
      '   ·   ' + endLabel;
    ctx.fillStyle = cText;
    drawEllipsisText(ctx, pauseLine, 21.33, baselineY(y + 27.33, 7.33), 317.34);

    ctx.fillStyle = cSec;
    ctx.font = '400 6.33px ' + body;
    var seedLine = t.seed + ' #' + payload.qs + (payload.av ? '   ·   v' + payload.av : '');
    drawEllipsisText(ctx, seedLine, 21.33, baselineY(y + 38.67, 6.33), 317.34);

    // Footer + Challenge QR.
    var qrSize = 56;
    var qrLeft = 360 - 21.33 - qrSize;
    var qrTop = 480 - 21.33 - qrSize;
    ctx.fillStyle = cHair;
    ctx.fillRect(21.33, qrTop - 8.67, 317.34, 0.33);

    ctx.fillStyle = cText;
    ctx.font = '700 10px ' + body;
    drawEllipsisText(ctx, t.scanPrompt, 21.33, baselineY(qrTop + 1, 10), qrLeft - 32);
    ctx.fillStyle = cSec;
    ctx.font = '400 7px ' + body;
    drawWrappedText(ctx, t.scanBody, 21.33, baselineY(qrTop + 16, 7), qrLeft - 32, 7 * 1.25, 2);
    ctx.fillStyle = cAcc;
    ctx.font = '600 8px ' + mono;
    ctx.fillText('ssbrunner.com', 21.33, baselineY(qrTop + 40, 8));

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
    var parsed;
    var payload;
    var state = {
      lang: normalizeLang(navigator.language || (navigator.languages && navigator.languages[0])) || 'zh-Hans',
      theme: 'l',
      feedback: ''
    };
    var hasFontApi = document.fonts && typeof document.fonts.load === 'function';
    var fontState = { iosevka: false, cjk: {} };
    var logoState = { status: 'loading', image: null, tints: {} };
    var posterCache = {};
    var renderGeneration = 0;
    var view;

    function isFontReadyForLang(lang) {
      return !hasFontApi || (fontState.iosevka && (lang === 'en' || fontState.cjk[lang]));
    }

    function loadPosterLogo() {
      var image = new Image();
      image.onload = function () {
        logoState.status = 'ready';
        logoState.image = image;
        if (view && payload) updatePoster();
      };
      image.onerror = function () {
        logoState.status = 'failed';
        if (view && payload) updatePoster();
      };
      image.src = POSTER_LOGO_URL;
    }

    function posterLogoForTheme(theme) {
      if (logoState.status !== 'ready') return null;
      var color = theme === 'd' ? '#00315E' : '#FFFFFF';
      if (!logoState.tints[color]) {
        logoState.tints[color] = tintPosterLogo(logoState.image, color);
      }
      return logoState.tints[color];
    }

    function updatePoster() {
      var gen = ++renderGeneration;
      var lang = state.lang;
      var theme = state.theme;
      var key = lang + ':' + theme;
      var t = I18N[lang];
      var img = view.img;
      var loading = view.loading;
      var stage = view.stage;
      stage.setAttribute('data-poster-theme', theme);

      function show(url) {
        img.src = url;
        img.alt = t.pageTitle;
        img.hidden = false;
        loading.hidden = true;
        stage.setAttribute('aria-busy', 'false');
      }

      if (posterCache[key]) {
        show(posterCache[key]);
        return;
      }
      loading.className = 'poster-loading ' + (img.hidden ? 'is-initial' : 'is-overlay');
      view.loadingText.textContent = t.posterLoading;
      stage.setAttribute('aria-busy', 'true');
      loading.hidden = false;

      // A late fallback decode must never overwrite the final image.
      var finalShown = false;
      function draw(ready) {
        if (gen !== renderGeneration) return;
        var url = renderPosterDataUrl(payload, parsed.token, {
          lang: lang,
          theme: theme,
          shareOrigin: hosts.shareOrigin,
          logo: posterLogoForTheme(theme)
        });
        var probe = new Image();
        function commit() {
          if (gen !== renderGeneration || finalShown) return;
          if (ready) {
            posterCache[key] = url;
            finalShown = true;
          }
          show(url);
        }
        function failed() {
          if (gen !== renderGeneration || finalShown) return;
          loading.hidden = true;
          stage.setAttribute('aria-busy', 'false');
        }
        if (probe.decode) {
          probe.src = url;
          probe.decode().then(commit, function () {
            if (gen !== renderGeneration || finalShown) return;
            // Some WebViews reject decode() while the image is still loading.
            if (probe.naturalWidth) commit();
            else if (probe.complete) failed();
            else {
              probe.onload = commit;
              probe.onerror = failed;
            }
          });
        } else {
          probe.onload = commit;
          probe.onerror = failed;
          probe.src = url;
        }
      }

      if (isFontReadyForLang(lang) && logoState.status !== 'loading') {
        // Allow the overlay to paint before synchronous PNG encoding.
        if (window.requestAnimationFrame) {
          window.requestAnimationFrame(function () {
            if (gen === renderGeneration) window.requestAnimationFrame(function () { draw(true); });
          });
        } else {
          setTimeout(function () { draw(true); }, 0);
        }
        return;
      }

      var timedOut = false;
      var timer = setTimeout(function () {
        if (gen !== renderGeneration) return;
        timedOut = true;
        draw(false);
      }, 2500);
      loadPosterFonts(lang, t, fontState.iosevka).then(function () {
        clearTimeout(timer);
        fontState.iosevka = true;
        if (lang !== 'en') fontState.cjk[lang] = true;
        if (logoState.status !== 'loading') draw(true);
      }, function () {
        clearTimeout(timer);
        if (!timedOut) draw(false);
      });
    }

    function buildView() {
      while (rootEl.firstChild) rootEl.removeChild(rootEl.firstChild);
      var nodes = { labels: [], languages: {} };
      function label(tag, attrs, key) {
        var node = el(tag, attrs);
        nodes.labels.push({ node: node, key: key });
        return node;
      }

      var topbar = el('header', { class: 'topbar' });
      var brand = el('a', { class: 'brand', href: 'https://ssbrunner.com', rel: 'noopener noreferrer' });
      brand.appendChild(el('img', { src: '/logo_mark.png', alt: 'SSB Runner' }));
      brand.appendChild(el('span', null, 'SSB Runner'));
      topbar.appendChild(brand);
      var row = el('div', { class: 'lang-row', role: 'group', 'aria-label': 'Language' });
      var names = { 'zh-Hans': '简中', 'zh-Hant': '繁中', en: 'EN', ja: '日本語' };
      Object.keys(names).forEach(function (code) {
        var btn = el('button', { type: 'button', class: 'lang-btn' }, names[code]);
        btn.addEventListener('click', function () {
          if (state.lang === code) return;
          state.lang = code;
          state.feedback = '';
          refresh();
        });
        nodes.languages[code] = btn;
        row.appendChild(btn);
      });
      topbar.appendChild(row);
      rootEl.appendChild(topbar);

      if (!payload) {
        var error = el('section', { class: 'card error-card' });
        error.appendChild(label('h2', null, 'invalidTitle'));
        error.appendChild(label('p', null, 'invalidBody'));
        error.appendChild(label('a', {
          class: 'btn btn-primary', href: 'https://ssbrunner.com', rel: 'noopener noreferrer'
        }, 'backHome'));
        rootEl.appendChild(error);
        return nodes;
      }

      nodes.banner = label('div', { class: 'save-banner' }, 'saveBanner');
      rootEl.appendChild(nodes.banner);
      var wrap = el('div', { class: 'poster-wrap' });
      nodes.stage = el('div', { class: 'poster-stage' });
      nodes.img = el('img', { class: 'poster-img', alt: '', hidden: '' });
      nodes.loading = el('div', { class: 'poster-loading', role: 'status', 'aria-live': 'polite' });
      nodes.loading.appendChild(el('span', { class: 'poster-spinner', 'aria-hidden': 'true' }));
      nodes.loadingText = el('span', { class: 'poster-loading-text' });
      nodes.loading.appendChild(nodes.loadingText);
      nodes.stage.appendChild(nodes.img);
      nodes.stage.appendChild(nodes.loading);
      wrap.appendChild(nodes.stage);
      rootEl.appendChild(wrap);

      var controls = el('div', { class: 'controls' });
      var group = el('div', { class: 'theme-group', role: 'group' });
      function themeButton(theme, key) {
        var btn = label('button', { type: 'button', class: 'theme-btn' }, key);
        btn.addEventListener('click', function () {
          if (state.theme === theme) return;
          state.theme = theme;
          refresh();
        });
        group.appendChild(btn);
        return btn;
      }
      nodes.light = themeButton('l', 'themeLight');
      nodes.dark = themeButton('d', 'themeDark');
      controls.appendChild(group);

      function copy(text, successKey) {
        var token = parsed.token;
        function feedback(key) {
          if (token !== parsed.token) return;
          state.feedback = I18N[state.lang][key];
          nodes.feedback.textContent = state.feedback;
        }
        copyWithFallback(text, function () { feedback(successKey); }, function () { feedback('copyManualHint'); });
      }
      var report = label('button', { type: 'button', class: 'btn btn-compact' }, 'copyReport');
      report.addEventListener('click', function () {
        copy(buildTextReport(payload, state.lang, hosts.shareOrigin + '/#v' + payload.v + '=' + parsed.token), 'copiedReport');
      });
      controls.appendChild(report);
      rootEl.appendChild(controls);

      var mobile = isMobileBrowser();
      var card = el('section', { class: 'card' });
      nodes.card = card;
      card.appendChild(label('h2', null, 'challengeCardTitle'));
      card.appendChild(label('p', null, mobile ? 'challengeCardBodyMobile' : 'challengeCardBodyDesktop'));
      var actions = el('div', { class: 'actions' });
      if (!mobile) {
        nodes.web = label('a', { class: 'btn btn-primary' }, 'openWebBtn');
        actions.appendChild(nodes.web);
      }
      var tokenButton = label('button', {
        type: 'button', class: mobile ? 'btn btn-primary' : 'btn'
      }, mobile ? 'copyTokenMobileBtn' : 'copyTokenDesktopBtn');
      tokenButton.addEventListener('click', function () {
        copy(nodes.token.textContent, 'copiedToken');
      });
      actions.appendChild(tokenButton);
      card.appendChild(actions);
      if (!mobile) {
        var nightly = el('div', { class: 'link-row link-row-compact' });
        nodes.nightly = label('a', { class: 'link-muted' }, 'openNightlyLink');
        nightly.appendChild(nodes.nightly);
        card.appendChild(nightly);
      }
      nodes.token = el('div', { class: 'token-box' });
      card.appendChild(nodes.token);
      nodes.feedback = el('div', { class: 'feedback' });
      nodes.links = el('div', { class: 'link-row' });
      nodes.links.appendChild(label('a', {
        class: 'link-muted', href: 'https://ssbrunner.com', rel: 'noopener noreferrer'
      }, 'downloadLink'));
      card.appendChild(nodes.links);
      rootEl.appendChild(card);
      return nodes;
    }

    function refresh() {
      var t = I18N[state.lang];
      document.documentElement.lang = state.lang;
      document.title = t.pageTitle;
      view.labels.forEach(function (item) { item.node.textContent = t[item.key]; });
      Object.keys(view.languages).forEach(function (code) {
        view.languages[code].setAttribute('aria-pressed', String(state.lang === code));
      });
      if (!payload) return;
      view.light.setAttribute('aria-pressed', String(state.theme === 'l'));
      view.dark.setAttribute('aria-pressed', String(state.theme === 'd'));
      view.feedback.textContent = state.feedback;
      updatePoster();
    }

    var previewPanel = null;

    function removeReadonlyPreview() {
      if (previewPanel && previewPanel.parentNode) previewPanel.parentNode.removeChild(previewPanel);
      previewPanel = null;
    }

    function renderReadonlyPreview(result) {
      removeReadonlyPreview();
      var panel = document.createElement('section');
      panel.id = 'readonly-preview';
      panel.className = 'readonly-preview';
      panel.setAttribute('data-format', result.format || 'unreadable');
      panel.setAttribute('data-can-forward', String(!!result.canForward));
      var title = document.createElement('h1');
      title.textContent = 'SSB Runner · 只读预览';
      panel.appendChild(title);
      var status = document.createElement('p');
      status.className = 'readonly-status';
      status.textContent = 'summary: ' + (result.summary || 'invalid') + ' · validity: ' + (result.validity || 'invalid') + ' · support: ' + (result.support || 'unknown');
      panel.appendChild(status);
      var forward = document.createElement('p');
      forward.className = 'readonly-forwardable';
      forward.textContent = result.canForward ? 'forwardable: true' : 'forwardable: false';
      panel.appendChild(forward);
      if (result.display && Object.keys(result.display).length) {
        var pre = document.createElement('pre');
        pre.className = 'readonly-display';
        pre.textContent = JSON.stringify(result.display, null, 2);
        panel.appendChild(pre);
      }
      if (result.diagnostics && result.diagnostics.length) {
        var list = document.createElement('ul');
        list.className = 'readonly-diagnostics';
        result.diagnostics.forEach(function (d) {
          var li = document.createElement('li');
          li.textContent = (d.path || '/') + ' · ' + d.reason + ' · ' + (d.affectedOperations || []).join(',');
          list.appendChild(li);
        });
        panel.appendChild(list);
      }
      if (result.token) {
        var tok = document.createElement('p');
        tok.className = 'readonly-token';
        tok.textContent = result.token;
        panel.appendChild(tok);
      }
      rootEl.appendChild(panel);
      previewPanel = panel;
    }

    function readFragment() {
      var newFragment = isNewShareFragment(window.location.hash);
      if (newFragment) {
        removeReadonlyPreview();
        var result = readShareUrl(window.location.href, protocolMod);
        renderReadonlyPreview(result || {
          format: 'unreadable', summary: 'invalid', validity: 'invalid', support: 'unknown',
          canForward: false, diagnostics: [{ path: '/', reason: 'envelope', affectedOperations: [] }]
        });
        return;
      }
      removeReadonlyPreview();
      var wasValid = !!payload;
      var previousToken = parsed && parsed.token;
      parsed = parseShareFragment(window.location.hash);
      payload = null;
      if (parsed.token) {
        try {
          payload = decodeShareToken(parsed.token);
        } catch (_) {
          payload = null;
        }
      }
      if (previousToken !== parsed.token) {
        renderGeneration++;
        posterCache = {};
        if (wasValid) {
          view.img.hidden = true;
          view.img.removeAttribute('src');
        }
      }
      if (!view || wasValid !== !!payload) view = buildView();
      if (payload) {
        state.lang = normalizeLang(payload.l) || state.lang;
        if (payload.th === 'l' || payload.th === 'd') state.theme = payload.th;
        var save = parsed.mode === 'save';
        view.banner.hidden = !save;
        view.card.hidden = save;
        if (save) rootEl.appendChild(view.feedback);
        else view.card.insertBefore(view.feedback, view.links);
        view.token.textContent = 'SSB-CHALLENGE-v' + payload.v + ':' + parsed.token;
        if (view.web) {
          view.web.href = hosts.webOrigin + '/?challenge=v' + payload.v + ':' + parsed.token;
          view.nightly.href = hosts.nightlyWebOrigin + '/?challenge=v' + payload.v + ':' + parsed.token;
        }
      }
      state.feedback = '';
      refresh();
    }

    loadPosterLogo();
    readFragment();
    window.addEventListener('hashchange', readFragment);
  }

  return {
    MAX_TOKEN_LENGTH: MAX_TOKEN_LENGTH,
    MAX_JSON_BYTES: MAX_JSON_BYTES,
    CONTEST_NAMES: CONTEST_NAMES,
    I18N: I18N,
    formatTemplate: formatTemplate,
    posterFontStacks: posterFontStacks,
    drawTrackedText: drawTrackedText,
    drawWrappedText: drawWrappedText,
    decodeShareToken: decodeShareToken,
    parseShareFragment: parseShareFragment,
    isNewShareFragment: isNewShareFragment,
    readShareUrl: readShareUrl,
    resolveHosts: resolveHosts,
    buildTextReport: buildTextReport,
    mount: mount
  };
});
