/* Strict reader for the new share protocol and legacy v1/v2 envelopes. */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory(
      require('./protocol.generated.js'),
      require('./inflate.js')
    );
  } else {
    root.SSBShareProtocol = factory(root.SSBShareProtocol, root.SSBInflate);
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function (data, inflateMod) {
  'use strict';

  var LIMITS = {
    token: 1024, jsonBytes: 2048, containerDepth: 12, elementDepth: 4,
    elements: 32, stringBytes: 128, keyBytes: 32, reqPerOp: 8, reqTotal: 32,
    pasteBytes: 65536, pasteCandidates: 16, saveQr: 824, posterQr: 831,
    textLink: 1024
  };
  var OPS = ['view', 'forward', 'savePoster', 'd', 's', 'c'];
  var PRIORITY = ['data_error', 'legacy_missing', 'retired', 'upgrade_required', 'resource_unavailable', 'carrier_limit'];
  var TYPES = {};
  for (var i = 0; i < data.types.length; i++) TYPES[data.types[i].id] = data.types[i];
  var FIELDS = {};
  for (var fi = 0; fi < data.fields.length; fi++) {
    var f = data.fields[fi];
    if (f.owner !== 'root' && f.owner !== 'element') {
      FIELDS[f.owner + '.' + f.key] = f;
    }
  }
  function fieldOf(owner, key) { return FIELDS[owner + '.' + key] || null; }

  function utf8Bytes(str) {
    if (typeof TextEncoder !== 'undefined') return new TextEncoder().encode(str);
    return new Uint8Array(Buffer.from(str, 'utf8'));
  }
  function byteLen(str) { return utf8Bytes(str).length; }
  function hasOwn(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }

  function sha256(bytes) {
    var K = [
      0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
      0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
      0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
      0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
      0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
      0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
      0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
      0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
    ];
    var H = [0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
    var len = bytes.length;
    var withOne = new Uint8Array(((len + 9 + 63) >> 6) << 6);
    withOne.set(bytes); withOne[len] = 0x80;
    var bitLen = len * 8;
    var dv = new DataView(withOne.buffer);
    dv.setUint32(withOne.length - 4, bitLen >>> 0, false);
    dv.setUint32(withOne.length - 8, Math.floor(bitLen / 4294967296), false);
    var w = new Int32Array(64);
    function rotr(x, n) { return (x >>> n) | (x << (32 - n)); }
    for (var off = 0; off < withOne.length; off += 64) {
      for (var t = 0; t < 16; t++) w[t] = dv.getInt32(off + t * 4, false);
      for (t = 16; t < 64; t++) {
        var s0 = rotr(w[t-15],7) ^ rotr(w[t-15],18) ^ (w[t-15] >>> 3);
        var s1 = rotr(w[t-2],17) ^ rotr(w[t-2],19) ^ (w[t-2] >>> 10);
        w[t] = (w[t-16] + s0 + w[t-7] + s1) | 0;
      }
      var a=H[0],b=H[1],c=H[2],d=H[3],e=H[4],f=H[5],g=H[6],h=H[7];
      for (t = 0; t < 64; t++) {
        var S1 = rotr(e,6)^rotr(e,11)^rotr(e,25);
        var ch = (e & f) ^ ((~e) & g);
        var t1 = (h + S1 + ch + K[t] + w[t]) | 0;
        var S0 = rotr(a,2)^rotr(a,13)^rotr(a,22);
        var maj = (a & b) ^ (a & c) ^ (b & c);
        var t2 = (S0 + maj) | 0;
        h=g; g=f; f=e; e=(d+t1)|0; d=c; c=b; b=a; a=(t1+t2)|0;
      }
      H[0]=(H[0]+a)|0; H[1]=(H[1]+b)|0; H[2]=(H[2]+c)|0; H[3]=(H[3]+d)|0;
      H[4]=(H[4]+e)|0; H[5]=(H[5]+f)|0; H[6]=(H[6]+g)|0; H[7]=(H[7]+h)|0;
    }
    var out = '';
    for (var hi = 0; hi < 8; hi++) out += ('00000000' + (H[hi] >>> 0).toString(16)).slice(-8);
    return out;
  }

  function Fatal(reason) { this.reason = reason || 'envelope'; }
  function b64decode(token) {
    if (token.length > LIMITS.token) throw new Fatal('limit');
    if (!token || !/^[A-Za-z0-9_-]+$/.test(token) || token.length % 4 === 1) throw new Fatal('envelope');
    var pad = token + '='.repeat((4 - (token.length % 4)) % 4);
    var bytes;
    try {
      if (typeof Buffer !== 'undefined') bytes = new Uint8Array(Buffer.from(pad.replace(/-/g, '+').replace(/_/g, '/'), 'base64'));
      else {
        var bin = atob(pad.replace(/-/g, '+').replace(/_/g, '/'));
        bytes = new Uint8Array(bin.length);
        for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      }
    } catch (_) { throw new Fatal('envelope'); }
    var canon = (typeof Buffer !== 'undefined' ? Buffer.from(bytes).toString('base64') : btoa(String.fromCharCode.apply(null, bytes)))
      .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    if (canon !== token) throw new Fatal('envelope');
    return bytes;
  }
  function decodeEnvelope(token) {
    var bytes = b64decode(token);
    var inflated;
    try {
      inflated = inflateMod.inflateRawStrict
        ? inflateMod.inflateRawStrict(bytes, LIMITS.jsonBytes)
        : inflateMod.inflateRaw(bytes, LIMITS.jsonBytes);
    } catch (err) {
      throw new Fatal(String(err && err.message).indexOf('exceeds limit') >= 0 ? 'limit' : 'envelope');
    }
    if (inflated.length >= 3 && inflated[0] === 0xef && inflated[1] === 0xbb && inflated[2] === 0xbf) throw new Fatal('envelope');
    var text;
    try {
      text = new TextDecoder('utf-8', { fatal: true }).decode(inflated);
    } catch (_) { throw new Fatal('envelope'); }
    return { text: text, bytes: inflated.length };
  }

  function parseJson(src) {
    var pos = 0, issues = [];
    function fatal() { throw new Fatal('envelope'); }
    function ws() { while (pos < src.length && ' \t\r\n'.indexOf(src[pos]) >= 0) pos++; }
    function parseVal(depth, path) {
      ws();
      if (pos >= src.length) fatal();
      var ch = src[pos];
      if (ch === '{') return parseObj(depth, path);
      if (ch === '[') return parseArr(depth, path);
      if (ch === '"') return { kind: 'string', value: parseStr(path) };
      if (src.substr(pos, 4) === 'true') { pos += 4; return { kind: 'bool', value: true }; }
      if (src.substr(pos, 5) === 'false') { pos += 5; return { kind: 'bool', value: false }; }
      if (src.substr(pos, 4) === 'null') { pos += 4; return { kind: 'null', value: null }; }
      if (ch === '-' || (ch >= '0' && ch <= '9')) return parseNum(path);
      fatal();
    }
    function parseObj(depth, path) {
      if (depth > LIMITS.containerDepth) throw new Fatal('limit');
      pos++; var entries = [], seen = {}, closed = false; ws();
      if (src[pos] === '}') { pos++; return { kind: 'object', entries: entries }; }
      while (pos < src.length) {
        ws(); if (src[pos] !== '"') fatal();
        var key = parseStr(path);
        if (byteLen(key) > LIMITS.keyBytes) throw new Fatal('limit');
        ws(); if (src[pos] !== ':') fatal(); pos++; ws();
        var val = parseVal(depth + 1, path + '/' + key);
        if (hasOwn(seen, key)) issues.push({ path: path || '/', reason: 'duplicate' });
        seen[key] = true; entries.push([key, val]);
        ws();
        if (src[pos] === ',') { pos++; continue; }
        if (src[pos] === '}') { pos++; closed = true; break; }
        fatal();
      }
      if (!closed) fatal();
      return { kind: 'object', entries: entries };
    }
    function parseArr(depth, path) {
      if (depth > LIMITS.containerDepth) throw new Fatal('limit');
      pos++; var items = []; ws();
      if (src[pos] === ']') { pos++; return { kind: 'array', items: items }; }
      while (pos < src.length) {
        items.push(parseVal(depth + 1, path + '/' + (items.length)));
        ws();
        if (src[pos] === ',') { pos++; continue; }
        if (src[pos] === ']') { pos++; return { kind: 'array', items: items }; }
        fatal();
      }
      fatal();
    }
    function parseStr(path) {
      pos++; var out = '', closed = false;
      while (pos < src.length) {
        var ch = src[pos];
        if (ch === '"') { pos++; closed = true; break; }
        if (ch < ' ') fatal();
        if (ch === '\\') {
          pos++; if (pos >= src.length) fatal();
          var e = src[pos++], map = {'"':'"','\\':'\\','/':'/','b':'\b','f':'\f','n':'\n','r':'\r','t':'\t'};
          if (hasOwn(map, e)) { out += map[e]; continue; }
          if (e !== 'u') fatal();
          var u = parseInt(src.substr(pos, 4), 16);
          if (isNaN(u) || !/^[0-9a-fA-F]{4}$/.test(src.substr(pos, 4))) fatal();
          pos += 4;
          if (u >= 0xD800 && u <= 0xDBFF) {
            if (src.substr(pos, 2) === '\\u') {
              var low = parseInt(src.substr(pos + 2, 4), 16);
              if (low >= 0xDC00 && low <= 0xDFFF) {
                pos += 6; out += String.fromCharCode(u, low); continue;
              }
            }
            issues.push({ path: path || '/', reason: 'malformed' }); out += '\ufffd';
          } else if (u >= 0xDC00 && u <= 0xDFFF) {
            issues.push({ path: path || '/', reason: 'malformed' }); out += '\ufffd';
          } else out += String.fromCharCode(u);
          continue;
        }
        out += ch; pos++;
      }
      if (!closed) fatal();
      if (byteLen(out) > LIMITS.stringBytes) issues.push({ path: path || '/', reason: 'limit' });
      return out;
    }
    function parseNum(path) {
      var start = pos;
      if (src[pos] === '-') pos++;
      if (src[pos] === '0') pos++;
      else if (src[pos] >= '1' && src[pos] <= '9') while (src[pos] >= '0' && src[pos] <= '9') pos++;
      else fatal();
      if (src[pos] === '.') { pos++; var d0 = pos; while (src[pos] >= '0' && src[pos] <= '9') pos++; if (pos === d0) fatal(); }
      if (src[pos] === 'e' || src[pos] === 'E') { pos++; if (src[pos] === '+' || src[pos] === '-') pos++; var d1 = pos; while (src[pos] >= '0' && src[pos] <= '9') pos++; if (pos === d1) fatal(); }
      var raw = src.slice(start, pos);
      var canonical = /^(0|[1-9][0-9]*|-([1-9][0-9]*))$/.test(raw);
      var iv = null;
      if (canonical) { var n = Number(raw); if (Number.isSafeInteger(n)) iv = n; }
      if (!canonical || iv === null) issues.push({ path: path || '/', reason: 'malformed' });
      return { kind: 'number', raw: raw, int: iv };
    }
    var root = parseVal(1, '');
    ws(); if (pos !== src.length) fatal();
    if (root.kind !== 'object') fatal();
    return { root: root, issues: issues };
  }
  function objField(node, key) {
    if (!node || node.kind !== 'object') return null;
    var found = null;
    for (var i = 0; i < node.entries.length; i++) if (node.entries[i][0] === key) found = node.entries[i][1];
    return found;
  }
  function nodeRaw(node) {
    if (node.kind === 'object') { var o = {}; node.entries.forEach(function (e) { o[e[0]] = nodeRaw(e[1]); }); return o; }
    if (node.kind === 'array') return node.items.map(nodeRaw);
    if (node.kind === 'number') return node.int !== null ? node.int : node.raw;
    if (node.kind === 'string') return node.value;
    if (node.kind === 'bool') return node.value;
    return null;
  }

  function diag(path, reason, affected) {
    return { path: path, reason: reason, affectedOperations: affected.slice() };
  }
  function diagJson(d) {
    var o = { path: d.path, reason: d.reason, affectedOperations: d.affectedOperations.slice() };
    ['type','field','value','key','capability','element','max'].forEach(function (k) {
      if (hasOwn(d, k) && d[k] !== null && d[k] !== undefined) o[k] = d[k];
    });
    return o;
  }
  function addDiag(ctx, d, el) {
    ctx.diagnostics.push(d);
    if (el) el.diagnostics.push(d);
  }
  function opsFor(ctx, typeId, necessary) {
    var hasC = !!ctx.hasChallenge;
    if (typeId === 'r') {
      var list = [];
      if (!necessary) list.push('view');
      list.push('savePoster');
      if (hasC) list.push('c');
      return list;
    }
    if (typeId === 's') return ['s', 'c'];
    if (typeId === 'd') return ['d', 's', 'c'];
    if (typeId === 'c') return ['c'];
    if (typeId === 'o' || typeId === 'v' || typeId === 'p') return ['view'];
    return ['d', 's', 'c'];
  }
  function duplicateDataOps(typeId) {
    if (typeId === 'r') return ['savePoster', 'c'];
    if (typeId === 's') return ['s', 'c'];
    if (typeId === 'd') return ['d', 's', 'c'];
    if (typeId === 'c') return ['c'];
    if (typeId === 'o' || typeId === 'v' || typeId === 'p') return ['view'];
    return ['d', 's', 'c'];
  }
  function mkEnv() {
    var types = {}; data.types.forEach(function (t) { types[t.id] = true; });
    var res = { pool: { p1: true, pool1: true }, audio: { a1: true, voice1: true }, rules: { r1: true, rules1: true } };
    return { types: types, caps: {}, generators: { 2: true }, profiles: { practice: true }, resources: res,
      scopes: { p1:{contest:'CQ-WPX'}, pool1:{contest:'CQ-WPX'}, r1:{contest:'CQ-WPX'}, rules1:{contest:'CQ-WPX'},
        a1:{contest:'CQ-WPX',phonics:'standard'}, voice1:{contest:'CQ-WPX',phonics:'mixed'} } };
  }
  function rangeParts(spec) {
    if (!spec) return null;
    var parts = spec.split('..'); if (parts.length !== 2) return null;
    var min = parseInt(parts[0], 10); if (isNaN(min)) return null;
    var max = /^-?[0-9]+$/.test(parts[1]) ? parseInt(parts[1], 10) : null;
    return { min: min, max: max, maxKey: max === null ? parts[1] : null };
  }
  function readFields(ctx, el, dataNode) {
    var out = {};
    if (!dataNode || dataNode.kind !== 'object') { malformed(ctx, el, el.path, 'd', opsFor(ctx, el.typeId)); return out; }
    var type = TYPES[el.typeId];
    var known = {};
    ((type && type.fields) || []).forEach(function (k) { if (k.indexOf('.') < 0 && fieldOf(el.typeId, k)) known[k] = true; });
    var seen = {};
    dataNode.entries.forEach(function (entry) {
      var key = entry[0], node = entry[1], path = el.path + '/d/' + key;
      seen[key] = true;
      if (!known[key]) {
        if (key !== 'b' && el.typeId === 'd') { /* b handled by difficulty */ }
        var d = diag(path, 'unknown_value', opsFor(ctx, el.typeId, true));
        d.key = key; d.invalidates = false;
        addDiag(ctx, d, el); return;
      }
      if (ctx.lexerPaths[path]) return;
      readField(ctx, el, key, node, path, out);
    });
    Object.keys(known).forEach(function (key) {
      var spec = fieldOf(el.typeId, key);
      if (spec.presence === 'required' && !seen[key]) {
        var d = diag(el.path, 'missing', opsFor(ctx, el.typeId));
        d.field = key; d.invalidates = true;
        if (el.typeId === 'c' && key === 'gv') d.supportImpact = false;
        addDiag(ctx, d, el);
      }
    });
    ownerRules(ctx, el, dataNode, out);
    return out;
  }
  function readField(ctx, el, key, node, path, out) {
    var spec = fieldOf(el.typeId, key); if (!spec) return;
    if (spec.type === 'int') {
      if (node.kind !== 'number') { malformed(ctx, el, path, key, opsFor(ctx, el.typeId)); return; }
      if (node.int === null) return;
      var rp = rangeParts(spec.range);
      if (rp) {
        var max = rp.max, reported = null;
        if (max === null && rp.maxKey === 'q' && (el.typeId === 'r' || el.typeId === 'v')) { max = out.q; reported = max; if (typeof max !== 'number') max = null; }
        if (max !== null && (node.int < rp.min || node.int > max)) {
          var d = diag(path, 'range', opsFor(ctx, el.typeId)); d.value = node.int; if (reported !== null && reported !== undefined) d.max = reported; d.invalidates = true;
          addDiag(ctx, d, el); return;
        }
      }
      out[key] = node.int; return;
    }
    if (spec.type === 'string') { if (node.kind !== 'string') malformed(ctx, el, path, key, opsFor(ctx, el.typeId)); else out[key] = node.value; return; }
    if (spec.type === 'bool') { if (node.kind !== 'bool') malformed(ctx, el, path, key, opsFor(ctx, el.typeId)); else out[key] = node.value; return; }
    if (spec.type === 'object') { if (node.kind !== 'object') malformed(ctx, el, path, key, opsFor(ctx, el.typeId)); return; }
    malformed(ctx, el, path, key, opsFor(ctx, el.typeId));
  }
  function malformed(ctx, el, path, field, ops) {
    var d = diag(path, 'malformed', ops); if (field) d.field = field; d.invalidates = true; addDiag(ctx, d, el);
  }
  function unknownValue(ctx, el, key, value, ops) {
    delete el.data[key];
    var d = diag(el.path + '/d/' + key, 'unknown_value', ops); d.value = value; d.invalidates = false; addDiag(ctx, d, el);
  }
  function ownerRules(ctx, el, node, dataObj) {
    el.data = dataObj;
    var t = el.typeId;
    if (t === 'r') {
      if (typeof dataObj.av === 'string' && !/^[\x20-\x7e]{1,24}$/.test(dataObj.av)) { delete dataObj.av; malformed(ctx, el, el.path + '/d/av', 'av', ['view']); }
      if (typeof dataObj.er === 'string' && ['t','s','e','r'].indexOf(dataObj.er) < 0) delete dataObj.er;
      ['du','pc','ps'].forEach(function (k) { if (!hasOwn(dataObj, k)) dataObj[k] = 0; });
    } else if (t === 's') {
      checkEnum(ctx, el, 'c', data.domain.contests);
      checkEnum(ctx, el, 'm', data.domain.modes);
      checkEnum(ctx, el, 'a', data.domain.accents.map(function (x) { return x.id; }));
      checkEnum(ctx, el, 'ph', data.domain.phonics);
    } else if (t === 'c') {
      if (typeof dataObj.gv === 'number' && !ctx.env.generators[dataObj.gv]) unknownValue(ctx, el, 'gv', dataObj.gv, ['c']);
      if (typeof dataObj.pf === 'string' && !ctx.env.profiles[dataObj.pf]) unknownValue(ctx, el, 'pf', dataObj.pf, ['c']);
      ['pool','audio','rules'].forEach(function (key) {
        var id = dataObj[key]; if (typeof id !== 'string') return;
        if (ctx.env.resources[key][id]) return;
        delete dataObj[key];
        var registered = data.resources.some(function (r) { return r.id === id; });
        var d = diag(el.path + '/d/' + key, registered ? 'resource' : 'unknown_value', ['c']); d.value = id; d.invalidates = false; addDiag(ctx, d, el);
      });
    } else if (t === 'v' || t === 'o') {
      if (typeof dataObj.cs === 'string' && !/^[A-Z0-9/-]{1,16}$/.test(dataObj.cs)) { delete dataObj.cs; malformed(ctx, el, el.path + '/d/cs', 'cs', ['view']); }
      if (t === 'v' && typeof dataObj.av === 'string' && !/^[\x20-\x7e]{1,24}$/.test(dataObj.av)) { delete dataObj.av; malformed(ctx, el, el.path + '/d/av', 'av', ['view']); }
    } else if (t === 'p') {
      if (typeof dataObj.l === 'string' && ['zh-Hans','zh-Hant','en','ja'].indexOf(dataObj.l) < 0) delete dataObj.l;
      if (dataObj.th !== 'l' && dataObj.th !== 'd') delete dataObj.th;
      if (!objField(node, 'l') && !objField(node, 'th')) {
        var d = diag(el.path, 'missing', ['view']); d.field = 'l'; d.invalidates = true; addDiag(ctx, d, el);
      }
    } else if (t === 'd') {
      difficultyRules(ctx, el, node, dataObj);
    }
  }
  function checkEnum(ctx, el, key, allowed) {
    var v = el.data[key]; if (typeof v !== 'string') return;
    if (allowed.indexOf(v) < 0) unknownValue(ctx, el, key, v, opsFor(ctx, el.typeId));
  }
  function readTier(el, type) {
    for (var i = 0; i < el.children.length; i++) {
      if (el.children[i].typeId === type) return typeof el.children[i].data.l === 'number' ? el.children[i].data.l : 0;
    }
    return 0;
  }
  function computeFp(el) {
    var d = el.data, b = d.b; if (!b || typeof b !== 'object') return null;
    var lines = [
      'mode=' + d.m, 'schema=' + b.schema, 'mapping=' + b.map, 'dsp=' + b.dsp, 'random=' + b.rng,
      'speed=' + d.speed, 'snr=' + d.snr, 'hiss=' + (d.hiss === true ? 1 : 0), 'clip=' + (d.clip === true ? 1 : 0),
      'comp=' + d.comp, 'qsb=' + readTier(el,'qsb'), 'off=' + readTier(el,'off'), 'var=' + readTier(el,'var'),
      'hints=' + (d.hints === true ? 1 : 0), 'qrn=' + readTier(el,'qrn'), 'beat=' + readTier(el,'beat'), 'cw=' + readTier(el,'cw'),
      'rtty=' + readTier(el,'rtty'), 'speech=' + readTier(el,'speech')
    ];
    var adj = readTier(el, 'adj');
    lines.push('adj=' + (adj === 0 ? '0' : adj + ':' + readTier(el,'leak') + ':' + readTier(el,'spl')));
    if (d.m === 'pileup') {
      lines.push('stations=' + d.stations, 'overlap=' + d.overlap, 'letters=' + d.letters, 'floor=' + d.floor, 'timing=' + b.time,
        'vol=' + readTier(el,'vol'), 'spd=' + readTier(el,'spd'), 'tone=' + readTier(el,'tone'), 'freq=' + readTier(el,'freq'));
    }
    if (lines.some(function (l) { return /=null$|=undefined$|:$/.test(l); })) return null;
    return sha256(utf8Bytes(lines.join('\n')));
  }
  function difficultyRules(ctx, el, node, d) {
    var path = el.path;
    function miss(field) { var x = diag(path, 'missing', ['d','s','c']); x.field = field; x.invalidates = true; addDiag(ctx, x, el); }
    if (typeof d.id === 'string' && d.id !== 'custom' && ['beginner','standard','advanced'].indexOf(d.id) < 0) unknownValue(ctx, el, 'id', d.id, ['d','s','c']);
    if (typeof d.m === 'string' && data.domain.modes.indexOf(d.m) < 0) unknownValue(ctx, el, 'm', d.m, ['d','s','c']);
    if (typeof d.pv === 'number' && d.pv !== 1) unknownValue(ctx, el, 'pv', d.pv, ['d','s','c']);
    if (d.id === 'custom' && typeof d.src === 'string' && ['beginner','standard','advanced'].indexOf(d.src) < 0) unknownValue(ctx, el, 'src', d.src, ['d','s','c']);
    var bNode = objField(node, 'b');
    if (bNode && bNode.kind === 'object') {
      var parsed = {}, versions = data.behaviorProfiles.difficulty.versions, seenB = {};
      bNode.entries.forEach(function (entry) {
        var key = entry[0], val = entry[1], p = path + '/d/b/' + key; seenB[key] = true;
        if (['schema','map','dsp','rng','bed','time'].indexOf(key) < 0) { var x = diag(p,'unknown_value',['d','s','c']); x.key = key; x.invalidates = false; addDiag(ctx, x, el); return; }
        if (ctx.lexerPaths[p]) return;
        if (val.kind !== 'number') { malformed(ctx, el, p, key, ['d','s','c']); return; }
        if (val.int === null) return;
        if (key === 'rng') {
          var cust = versions.rngCustom || 2, off = versions.rngOfficial || 1;
          if (val.int !== cust && val.int !== off) { var y = diag(p,'unknown_value',['d','s','c']); y.value = val.int; y.invalidates = false; addDiag(ctx, y, el); return; }
          if (val.int !== (d.id === 'custom' ? cust : off)) { var z = diag(p,'conflict',['d','s','c']); z.field = 'rng'; z.invalidates = false; addDiag(ctx, z, el); return; }
          parsed[key] = val.int; return;
        }
        var exp = typeof versions[key] === 'number' ? versions[key] : 1;
        if (val.int !== exp) { var w = diag(p,'unknown_value',['d','s','c']); w.value = val.int; w.invalidates = false; addDiag(ctx, w, el); return; }
        parsed[key] = val.int;
      });
      ['schema','map','dsp','rng','bed','time'].forEach(function (key) {
        if (key === 'time' && d.m !== 'pileup') return;
        if (!seenB[key]) miss('b.' + key);
      });
      d.b = parsed;
    } else if (objField(node, 'b')) { d.b = null; }
    var customFields = ['src','fp','speed','snr','comp','hiss','clip','hints','stations','overlap','letters','floor'];
    var pileupFields = ['stations','overlap','letters','floor'];
    if (d.id === 'custom') {
      var req = customFields.slice(); if (d.m !== 'pileup') req = req.filter(function (k) { return pileupFields.indexOf(k) < 0; });
      req.forEach(function (key) { if (!objField(node, key)) miss(key); });
    } else {
      if (d.m !== 'pileup') pileupFields.forEach(function (key) { if (objField(node, key)) conflictField(ctx, el, key); });
      if (d.id) customFields.forEach(function (key) { if (objField(node, key)) conflictField(ctx, el, key); });
    }
    if (typeof d.letters === 'number' && [20,30,40].indexOf(d.letters) < 0) {
      var r = diag(path + '/d/letters', 'range', ['d','s','c']); r.field = 'letters'; r.value = d.letters; r.invalidates = true; addDiag(ctx, r, el); delete d.letters;
    }
    if (typeof d.fp === 'string' && !/^[0-9a-f]{64}$/.test(d.fp)) { delete d.fp; malformed(ctx, el, path + '/d/fp', 'fp', ['d','s','c']); }
  }
  function conflictField(ctx, el, key) {
    var d = { path: el.path + '/d/' + key, reason: 'conflict', affectedOperations: ['d','s','c'], field: key };
    delete el.data[key]; d.invalidates = false; addDiag(ctx, d, el);
  }
  function readReq(ctx, el, reqNode, counters) {
    if (!reqNode) return;
    if (reqNode.kind !== 'object' || !reqNode.entries.length) { malformed(ctx, el, el.path, 'req', opsFor(ctx, el.typeId)); return; }
    var allowed = el.typeId === 'r' || el.typeId === 'c' ? ['c'] : el.typeId === 's' ? ['s','c'] : ['o','v','p'].indexOf(el.typeId) >= 0 ? [] : ['d','s','c'];
    reqNode.entries.forEach(function (entry) {
      var op = entry[0], arr = entry[1], base = el.path + '/req/' + op;
      if (['d','s','c'].indexOf(op) < 0) {
        var u = diag(base, 'unknown_value', ['view']); u.key = op; u.invalidates = false; addDiag(ctx, u, el); return;
      }
      if (allowed.indexOf(op) < 0 || arr.kind !== 'array' || arr.items.length === 0) { malformed(ctx, el, base, op, [op]); return; }
      var seen = {};
      arr.items.forEach(function (item, idx) {
        var p = base + '/' + idx; counters.total++;
        if (counters.total > LIMITS.reqTotal) {
          if (!counters.reportedTotal) { counters.reportedTotal = true; var lt = diag('/', 'limit', [op]); lt.invalidates = true; addDiag(ctx, lt, el); }
          return;
        }
        if (idx >= LIMITS.reqPerOp) { if (idx === LIMITS.reqPerOp) { var lo = diag(p, 'limit', [op]); lo.invalidates = true; addDiag(ctx, lo, el); } return; }
        var val = item.kind === 'string' ? item.value : '';
        if (!/^[a-z][a-z0-9._-]{0,47}$/.test(val)) { malformed(ctx, el, p, 'capability', [op]); return; }
        if (seen[val]) { var dup = diag(p, 'duplicate', [op]); dup.value = val; dup.invalidates = true; addDiag(ctx, dup, el); return; }
        seen[val] = true; (el.requirements[op] = el.requirements[op] || []).push(val);
        if (!ctx.env.caps[val]) { var cap = diag(p, 'capability', [op]); cap.capability = val; cap.invalidates = false; cap.supportImpact = false; addDiag(ctx, cap, el); }
      });
    });
  }
  function addPublicDiag(ctx, owner, path, reason, ops, field) {
    var d = diag(path, reason, ops); if (field) d.field = field; d.invalidates = true; addDiag(ctx, d, owner);
  }
  function scanUnknownElement(ctx, node, path, depth, owner, ops) {
    ctx.total++;
    if (ctx.total > LIMITS.elements || depth > LIMITS.elementDepth) throw new Fatal('limit');
    if (!node || node.kind !== 'object') { addPublicDiag(ctx, owner, path, 'malformed', ops, null); return; }
    var tn = objField(node, 't'), tid = tn && tn.kind === 'string' ? tn.value : '';
    if (!/^[a-z][a-z0-9._-]{0,31}$/.test(tid)) addPublicDiag(ctx, owner, path, 'malformed', ops, 't');
    readUnknownPublic(ctx, node, path, depth, owner, ops);
  }
  function readUnknownPublic(ctx, node, path, depth, owner, ops) {
    var dNode = objField(node, 'd');
    if (!dNode) addPublicDiag(ctx, owner, path, 'missing', ops, 'd');
    else if (dNode.kind !== 'object') addPublicDiag(ctx, owner, path, 'malformed', ops, 'd');
    var reqNode = objField(node, 'req');
    if (reqNode && (reqNode.kind !== 'object' || !reqNode.entries.length)) addPublicDiag(ctx, owner, path, 'malformed', ops, 'req');
    var eNode = objField(node, 'e');
    if (!eNode) return;
    if (eNode.kind !== 'array' || !eNode.items.length) { addPublicDiag(ctx, owner, path, 'malformed', ops, 'e'); return; }
    eNode.items.forEach(function (item, idx) { scanUnknownElement(ctx, item, path + '/e/' + idx, depth + 1, owner, ops); });
  }
  function readElement(ctx, node, path, depth, parent) {
    ctx.total++;
    if (ctx.total > LIMITS.elements || depth > LIMITS.elementDepth) throw new Fatal('limit');
    var el = { typeId: '', path: path, data: {}, children: [], requirements: {}, known: true, depth: depth, diagnostics: [] };
    ctx.byPath[path] = el;
    if (!node || node.kind !== 'object') { malformed(ctx, el, path, null, ['view']); el.known = false; return el; }
    var tn = objField(node, 't');
    var tid = tn && tn.kind === 'string' ? tn.value : '';
    if (!/^[a-z][a-z0-9._-]{0,31}$/.test(tid)) { malformed(ctx, el, path, 't', ['view']); el.known = false; return el; }
    el.typeId = tid;
    var knownLocally = !!(TYPES[tid] && ctx.env.types[tid]);
    var commonOps = knownLocally ? opsFor(ctx, tid, true) : (parent ? ['d','s','c'] : ['view']);
    node.entries.forEach(function (entry) {
      if (['t','d','e','req','x'].indexOf(entry[0]) >= 0) return;
      var d = diag(path + '/' + entry[0], 'unknown_value', commonOps); d.key = entry[0]; d.invalidates = false; addDiag(ctx, d, el);
    });
    if (!knownLocally) {
      var u = diag(path, 'unknown_type', parent ? ['d','s','c'] : ['view']); u.type = tid; u.invalidates = false; addDiag(ctx, u, el);
      el.known = false; if (parent) ctx.hasUnknownEffect = true;
      readUnknownPublic(ctx, node, path, depth, el, parent ? ['d','s','c'] : ['view']);
      return el;
    }
    var dNode = objField(node, 'd');
    if (!dNode) { var m = diag(path, 'missing', opsFor(ctx, tid)); m.field = 'd'; m.invalidates = true; addDiag(ctx, m, el); }
    else if (dNode.kind !== 'object') malformed(ctx, el, path, 'd', opsFor(ctx, tid));
    else el.data = readFields(ctx, el, dNode);
    readReq(ctx, el, objField(node, 'req'), ctx.reqCounter);
    var allowed = TYPES[tid].allowedChildTypes || [], eNode = objField(node, 'e');
    if (!allowed.length) {
      if (eNode) {
        if (eNode.kind !== 'array' || !eNode.items.length) malformed(ctx, el, path, 'e', opsFor(ctx, tid));
        else { var x = diag(path, 'unknown_value', opsFor(ctx, tid, true)); x.key = 'e'; x.invalidates = false; addDiag(ctx, x, el); }
      }
      if (tid === 'd') verifyFp(ctx, el);
      return el;
    }
    if (!eNode) { if (tid === 'd') verifyFp(ctx, el); return el; }
    if (eNode.kind !== 'array' || !eNode.items.length) { malformed(ctx, el, path, 'e', opsFor(ctx, tid)); return el; }
    eNode.items.forEach(function (item, idx) { el.children.push(readElement(ctx, item, path + '/e/' + idx, depth + 1, el)); });
    checkEffects(ctx, el); verifyFp(ctx, el);
    return el;
  }
  function verifyFp(ctx, el) {
    if (el.data.id !== 'custom' || ctx.hasUnknownEffect) return;
    if (el.diagnostics.some(function (d) { return d.invalidates; })) return;
    if (typeof el.data.fp !== 'string') return;
    var computed = computeFp(el);
    if (!computed || computed === el.data.fp) return;
    var d = diag(el.path + '/d/fp', 'fingerprint', ['d','s','c']); d.invalidates = true; addDiag(ctx, d, el);
  }
  function checkEffects(ctx, el) {
    var counts = {}, types = {}, reportedMissingAdj = false;
    el.children.forEach(function (ch) { types[ch.typeId] = true; if (ch.known) counts[ch.typeId] = (counts[ch.typeId] || 0) + 1; });
    el.children.forEach(function (ch) {
      if (!ch.known) return;
      var spec = TYPES[ch.typeId];
      if (spec.appliesTo && spec.appliesTo.dId && el.data.id !== spec.appliesTo.dId) {
        var c1 = diag(ch.path, 'conflict', ['d','s','c']); c1.field = 'id'; c1.invalidates = false; addDiag(ctx, c1, ch);
      }
      if (spec.requiredMode && el.data.m !== spec.requiredMode) {
        var c2 = diag(ch.path, 'conflict', ['d','s','c']); c2.field = 'm'; c2.invalidates = false; addDiag(ctx, c2, ch);
      }
      if ((ch.typeId === 'leak' || ch.typeId === 'spl') && !types.adj && !reportedMissingAdj) {
        reportedMissingAdj = true;
        var m = diag(el.path, 'missing', ['d','s','c']); m.field = 'adj'; m.invalidates = true; addDiag(ctx, m, el);
      }
    });
    Object.keys(counts).forEach(function (t) {
      if (counts[t] < 2) return;
      el.children.forEach(function (ch) {
        if (ch.typeId !== t) return;
        var d = diag(ch.path, 'duplicate', ['d','s','c']); d.type = t; d.invalidates = true; addDiag(ctx, d, ch); el.diagnostics.push(d);
      });
    });
  }
  function issueScopeFor(ctx, el, issue) {
    if (issue.reason === 'duplicate') {
      if (issue.path === el.path + '/d' || issue.path === el.path) return duplicateDataOps(el.typeId);
      return opsFor(ctx, el.typeId, true);
    }
    var prefix = el.path + '/d/', spec = null;
    if (issue.path.indexOf(prefix) === 0) spec = fieldOf(el.typeId, issue.path.slice(prefix.length).replace(/\//g, '.'));
    if (issue.reason === 'limit') {
      if (spec && spec.type === 'string') return spec.affectedOperations.filter(function (o) { return o !== 'forward'; });
      return opsFor(ctx, el.typeId, true);
    }
    if (spec && spec.type === 'int') return el.typeId === 'r' ? opsFor(ctx, 'r', true) : ['o','v','p'].indexOf(el.typeId) >= 0 ? ['view'] : el.typeId === 's' ? ['s','c'] : el.typeId === 'c' ? ['c'] : ['d','s','c'];
    if (spec && (spec.type === 'string' || spec.type === 'bool')) return spec.affectedOperations.filter(function (o) { return o !== 'forward'; });
    return opsFor(ctx, el.typeId, true);
  }
  function applyIssues(ctx, issues) {
    function insideX(path) { return path.split('/').indexOf('x') >= 0; }
    issues.forEach(function (iss) {
      if (insideX(iss.path)) return;
      ctx.lexerPaths[iss.path] = true;
      var el = null, best = -1;
      Object.keys(ctx.byPath).forEach(function (p) {
        if ((iss.path === p || iss.path.indexOf(p + '/') === 0) && p.length > best) { best = p.length; el = ctx.byPath[p]; }
      });
      if (!el) { var g = diag(iss.path, iss.reason, OPS.slice()); g.invalidates = true; addDiag(ctx, g); return; }
      var d = diag(iss.path, iss.reason, issueScopeFor(ctx, el, iss)); d.invalidates = true; addDiag(ctx, d, el);
    });
  }
  function evaluate(ctx) {
    var ops = {}, types = {};
    OPS.forEach(function (o) { ops[o] = 'not_applicable'; });
    ctx.topLevel.forEach(function (e) { types[e.typeId] = true; });
    ops.view = 'available'; ops.forward = 'available';
    if (types.r) ops.savePoster = 'available';
    if (types.d || types.c) ops.d = 'available';
    if (types.s || types.c) ops.s = 'available';
    if (types.c) ops.c = 'available';
    ctx.diagnostics.forEach(function (d) {
      var res = ['unknown_type','unknown_value','capability','limit'].indexOf(d.reason) >= 0 ? 'upgrade_required'
        : d.reason === 'resource' ? 'resource_unavailable' : d.reason === 'carrier' ? 'carrier_limit'
        : d.reason === 'legacy_missing' ? 'legacy_missing' : d.reason === 'retired' ? 'retired' : 'data_error';
      d.affectedOperations.forEach(function (op) {
        if (op === 'view' || op === 'forward') return;
        var cur = ops[op];
        if (!cur || cur === 'not_applicable') return;
        if (cur === 'available' || (PRIORITY.indexOf(res) >= 0 && PRIORITY.indexOf(res) < PRIORITY.indexOf(cur))) ops[op] = res;
      });
    });
    var hasKnown = ctx.topLevel.some(function (e) { return e.known; });
    var support = (!hasKnown && ctx.topLevel.length) ? 'unknown' : ctx.diagnostics.some(function (d) { return d.reason === 'unknown_type' || d.reason === 'unknown_value'; }) ? 'partial' : 'full';
    var inval = ctx.diagnostics.filter(function (d) { return d.invalidates; });
    var validity = 'verified';
    if (inval.length) {
      var known = ctx.topLevel.filter(function (e) { return e.known; });
      validity = known.length && known.every(function (e) { return e.diagnostics.some(function (d) { return d.invalidates; }); }) ? 'invalid' : 'partially_invalid';
    } else if (ctx.hasUnknownEffect && ctx.topLevel.some(function (e) { return e.typeId === 'd' && e.data.id === 'custom'; })) {
      validity = 'unverifiable';
    }
    var summary = ctx.messageInvalid || validity === 'invalid' ? 'invalid' : support === 'unknown' ? 'unsupported' : ctx.diagnostics.some(function (d) { return d.supportImpact !== false; }) ? 'partially_supported' : 'supported';
    return { ops: ops, summary: summary, validity: validity, support: support };
  }
  function buildDisplay(ctx, token) {
    var out = {}, top = ctx.topLevel;
    function first(t) { for (var i = 0; i < top.length; i++) if (top[i].typeId === t && top[i].known) return top[i]; return null; }
    var r = first('r'), s = first('s'), d = first('d'), c = first('c'), o = first('o'), v = first('v'), p = first('p');
    var unknown = top.filter(function (e) { return !e.known; });
    if (unknown.length) {
      out.unknownTopLevelCount = unknown.length;
      out.hasChartPlaceholder = unknown.some(function (e) { return e.typeId === 'chart'; });
      if (out.hasChartPlaceholder) out.chartUnknownType = 'chart';
      out.unknownTopLevelType = unknown[0].typeId;
    }
    out.hasOperator = !!o; out.hasVersus = !!v; out.hasChallenge = !!c; out.hasResult = !!r; out.hasPoster = !!r;
    if (o && typeof o.data.cs === 'string') out.operatorCallsign = o.data.cs;
    if (r) {
      if (typeof r.data.sc === 'number') { out.targetScore = r.data.sc; out.nextChallengeTargetScore = r.data.sc; }
      if (typeof r.data.q === 'number') out.qso = r.data.q;
      if (typeof r.data.ok === 'number') out.correct = r.data.ok;
      if (typeof r.data.es === 'number') out.elapsedSeconds = r.data.es;
      if (typeof r.data.du === 'number') out.dupes = r.data.du;
      if (typeof r.data.pc === 'number') out.prefixCount = r.data.pc;
      if (typeof r.data.ps === 'number') out.prefixScore = r.data.ps;
      if (typeof r.data.q === 'number' && r.data.q > 0 && typeof r.data.ok === 'number') {
        out.accuracy = r.data.ok / r.data.q;
      }
      if (typeof r.data.es === 'number' && r.data.es > 0 && typeof r.data.q === 'number') {
        out.ratePerHour = (r.data.q * 3600) / r.data.es;
      }
    }
    if (s && s.data.m) out.mode = s.data.m;
    if (d) {
      if (d.data.id) out.difficultyId = d.data.id;
      if (d.data.m) out.mode = d.data.m;
      if (d.data.pv) out.presetVersion = d.data.pv;
      out.effectCount = d.children.length;
      out.knownEffectCount = d.children.filter(function (ch) { return ch.known; }).length;
      out.knownEffects = out.knownEffectCount;
      out.unknownEffects = d.children.filter(function (ch) { return !ch.known; }).map(function (ch) { return ch.typeId; });
      if (d.data.id === 'custom') {
        var okFp = typeof d.data.fp === 'string' && out.unknownEffects.length === 0 && !d.diagnostics.some(function (x) { return x.reason === 'fingerprint'; });
        out.fingerprintReported = okFp; out.fingerprintValid = okFp;
      }
    }
    if (c) { Object.keys(c.requirements).forEach(function (k) { if (!out.requiresCapability && c.requirements[k].length) out.requiresCapability = c.requirements[k][0]; }); }
    if (v) {
      if (typeof v.data.sc === 'number') out.versusScore = v.data.sc;
      var blocked = typeof v.data.ok !== 'number' || (typeof v.data.q === 'number' && v.data.ok > v.data.q);
      out.versusVisible = typeof v.data.sc === 'number' && !v.diagnostics.some(function (x) { return x.invalidates; }) && !blocked;
    }
    if (p) { if (p.data.l) out.language = p.data.l; if (p.data.th) out.theme = p.data.th; }
    if (token) out.carrier = { saveTokenMax: LIMITS.saveQr, tokenChars: token.length, saveTokenHeadroom: LIMITS.saveQr - token.length };
    return out;
  }
  function fatalResult(token, reason, inputKind) {
    var d = diag('/', reason, OPS.slice()); d.invalidates = true;
    var ops = {}; OPS.forEach(function (o) { ops[o] = 'not_applicable'; });
    return { format: 'unreadable', inputKind: inputKind || null, token: token || null, elements: [], legacy: null,
      diagnostics: [d], operations: ops, phase1: {}, summary: 'invalid', validity: 'invalid', support: 'unknown',
      canForward: false, display: {}, carrier: null, parse: { summary:'invalid', validity:'invalid', support:'unknown' } };
  }
  function readToken(token, options) {
    options = options || {};
    var env = options.env || mkEnv(), marker = options.markerVersion || null, inputKind = options.inputKind || null;
    if (typeof token !== 'string' || token.length > LIMITS.token) return fatalResult(token, 'limit', inputKind);
    var envl;
    try { envl = decodeEnvelope(token); } catch (err) { return fatalResult(token, err instanceof Fatal ? err.reason : 'envelope', inputKind); }
    var parsed;
    try { parsed = parseJson(envl.text); } catch (err) { return fatalResult(token, err instanceof Fatal ? err.reason : 'envelope', inputKind); }
    var root = parsed.root, rootHasE = !!objField(root, 'e'), vNode = objField(root, 'v');
    if (vNode && vNode.kind === 'number' && vNode.int === null) return fatalResult(token, 'envelope', inputKind);
    if (marker) {
      var expected = marker === 'v2' ? 2 : 1;
      var matches = marker === 'new' ? rootHasE && !vNode : !!vNode && vNode.kind === 'number' && vNode.int === expected && !rootHasE;
      if (!matches) return fatalResult(token, 'marker', inputKind);
    }
    if (rootHasE && vNode) return fatalResult(token, 'marker', inputKind);
    if (!rootHasE) {
      if (!vNode || vNode.kind !== 'number' || vNode.int === null) return fatalResult(token, 'envelope', inputKind);
      return legacyFromRaw(nodeRaw(root), { markerVersion: marker, behaviorId: options.behaviorId, token: token, inputKind: inputKind });
    }
    if (parsed.issues.some(function (x) { return x.path === '/' && x.reason === 'duplicate'; })) return fatalResult(token, 'envelope', inputKind);
    var eNode = objField(root, 'e');
    if (!eNode || eNode.kind !== 'array') return fatalResult(token, 'envelope', inputKind);
    var ctx = { env: env, diagnostics: [], topLevel: [], byPath: {}, total: 0, hasChallenge: false, hasUnknownEffect: false, messageInvalid: false, lexerPaths: {}, reqCounter: { total: 0, reportedTotal: false } };
    ctx.hasChallenge = eNode.items.some(function (item) {
      if (!item || item.kind !== 'object') return false;
      var t = objField(item, 't');
      return !!t && t.kind === 'string' && t.value === 'c';
    });
    try {
      eNode.items.forEach(function (item, idx) {
        var el = readElement(ctx, item, '/e/' + idx, 1, null);
        ctx.topLevel.push(el);
      });
    } catch (err) { return fatalResult(token, err instanceof Fatal ? err.reason : 'envelope', inputKind); }
    applyIssues(ctx, parsed.issues);
    root.entries.forEach(function (entry) {
      if (entry[0] === 'e') return;
      var d = diag('/' + entry[0], 'unknown_value', ['d','s','c']); d.key = entry[0]; d.invalidates = false; addDiag(ctx, d);
    });
    var types = {}; ctx.topLevel.forEach(function (e) { types[e.typeId] = true; });
    if (types.c && !types.s) { var m1 = diag('/e', 'missing', ['s','c']); m1.element = 's'; m1.invalidates = true; addDiag(ctx, m1); }
    if ((types.c || types.s) && !types.d) { var m2 = diag('/e', 'missing', ['d','s','c']); m2.element = 'd'; m2.invalidates = true; addDiag(ctx, m2); }
    var grouped = {};
    ctx.topLevel.forEach(function (e) { if (e.known) (grouped[e.typeId] = grouped[e.typeId] || []).push(e); });
    Object.keys(grouped).forEach(function (tid) {
      if (grouped[tid].length < 2) return;
      ctx.messageInvalid = true;
      grouped[tid].forEach(function (e) { var d = diag(e.path, 'duplicate', duplicateDataOps(tid)); d.type = tid; d.invalidates = true; addDiag(ctx, d, e); });
    });
    var sEl = null, dEl = null, cEl = null;
    ctx.topLevel.forEach(function (e) { if (e.known && e.typeId === 's') sEl = e; if (e.known && e.typeId === 'd') dEl = e; if (e.known && e.typeId === 'c') cEl = e; });
    if (sEl) {
      if (dEl && sEl.data.m != null && dEl.data.m != null && sEl.data.m !== dEl.data.m) {
        var cm = diag(sEl.path, 'conflict', ['d','s','c']); cm.field = 'm'; cm.invalidates = false; cm.supportImpact = false; addDiag(ctx, cm, sEl);
      }
      if (cEl) {
        ['pool','audio','rules'].some(function (cat) {
          var id = cEl.data[cat]; if (typeof id !== 'string') return false;
          var scope = ctx.env.scopes[id]; if (!scope) return false;
          if (typeof sEl.data.ph === 'string' && scope.phonics && scope.phonics !== sEl.data.ph) {
            var cp = diag(sEl.path, 'conflict', ['s','c']); cp.field = 'ph'; cp.invalidates = false; addDiag(ctx, cp, sEl); return true;
          }
          if (typeof sEl.data.c === 'string' && scope.contest && scope.contest !== sEl.data.c) {
            var cc = diag(sEl.path, 'conflict', ['s','c']); cc.field = 'c'; cc.invalidates = false; addDiag(ctx, cc, sEl); return true;
          }
          return false;
        });
      }
    }
    var ev = evaluate(ctx);
    var hasConfig = types.d || types.s || types.c, hasSOrC = types.s || types.c;
    var phase1 = {};
    if (hasConfig) {
      phase1.d = 'preview_only';
      phase1.s = hasSOrC ? 'preview_only' : 'not_applicable';
      if (hasSOrC) phase1.c = ev.ops.c;
      phase1.configApply = 'preview_only';
    }
    var display = buildDisplay(ctx, token);
    return { format: 'new', inputKind: inputKind, token: token, elements: ctx.topLevel, legacy: null,
      diagnostics: ctx.diagnostics, operations: ev.ops, phase1: phase1, summary: ev.summary, validity: ev.validity,
      support: ev.support, canForward: true, display: display, carrier: display.carrier || null,
      parse: { summary: ev.summary, validity: ev.validity, support: ev.support } };
  }
  function legacyMissing(raw) {
    return [ !hasOwn(raw, 'gv') ? 'gv' : null, !hasOwn(raw, 'pf') ? 'pf' : null, 'ph' ].filter(Boolean);
  }
  function legacyFromRaw(raw, options) {
    options = options || {};
    var version = typeof raw.v === 'number' ? raw.v : 0;
    var legacy = { version: version, format: version === 2 ? 'v2' : 'v1', conclusion: 'legacy_missing', readable: true, executable: false, missing: legacyMissing(raw), display: {}, raw: raw };
    var conflict = (hasOwn(raw, 'e') && hasOwn(raw, 'v')) || (options.markerVersion && options.markerVersion !== (version === 2 ? 'v2' : 'v1'));
    if (conflict) { legacy.conclusion = 'conflict'; legacy.readable = false; legacy.missing = ['ph']; }
    else if (hasOwn(raw, 'gv') && (!hasOwn(raw, 'pf') || raw.gv !== 1)) legacy.conclusion = 'malformed';
    else if (hasOwn(raw, 'gv') && options.behaviorId === 'practice/1') legacy.conclusion = 'retired';
    else legacy.conclusion = 'legacy_missing';
    var reason = legacy.conclusion === 'malformed' ? 'missing' : legacy.conclusion === 'conflict' ? 'marker' : legacy.conclusion;
    var d = diag('/', reason, ['d','s','c']); if (reason === 'missing') d.field = 'pf'; if (conflict) d.invalidates = true;
    var opState = legacy.conclusion === 'legacy_missing' ? 'legacy_missing' : legacy.conclusion === 'retired' ? 'retired' : 'data_error';
    var ops = { view: legacy.readable ? 'available' : 'data_error', forward: legacy.readable && !conflict ? 'available' : 'not_applicable',
      savePoster: legacy.readable ? 'available' : 'not_applicable', d: opState, s: opState, c: opState };
    var display = {};
    if (typeof raw.sc === 'number') { display.targetScore = raw.sc; display.nextChallengeTargetScore = raw.sc; }
    if (typeof raw.q === 'number') display.qso = raw.q;
    if (typeof raw.ok === 'number') display.correct = raw.ok;
    if (typeof raw.es === 'number') display.elapsedSeconds = raw.es;
    display.hasOperator = typeof raw.cs === 'string';
    if (display.hasOperator) display.operatorCallsign = raw.cs;
    display.hasResult = hasOwn(raw, 'sc') || hasOwn(raw, 'q');
    display.hasVersus = hasOwn(raw, 'vs');
    legacy.display = display;
    var summary = conflict ? 'invalid' : 'supported';
    return { format: 'legacy', inputKind: options.inputKind || null, token: options.token || null, elements: [], legacy: legacy,
      diagnostics: [d], operations: ops, phase1: {}, summary: summary, validity: conflict ? 'invalid' : 'verified', support: 'full',
      canForward: legacy.readable && !conflict, display: display, carrier: null, parse: { summary: summary, validity: conflict ? 'invalid' : 'verified', support: 'full' } };
  }
  function readUrl(url, options) {
    var hash = url.indexOf('#'), fragment = hash < 0 ? '' : url.slice(hash + 1), before = hash < 0 ? url : url.slice(0, hash), q = before.indexOf('?');
    var query = q < 0 ? '' : before.slice(q + 1), payloads = [];
    fragment.split('&').forEach(function (part) {
      var eq = part.indexOf('='); if (eq <= 0) return;
      var k = part.slice(0, eq), v = part.slice(eq + 1);
      var marker = (k === 's' || k === 'share') ? 'new' : (k === 'v1' || k === 'v2') ? k : null;
      if (marker) payloads.push({ token: v, marker: marker });
    });
    query.split('&').forEach(function (part) {
      var eq = part.indexOf('='); if (eq <= 0) return;
      if (part.slice(0, eq) !== 'challenge') return;
      var v = part.slice(eq + 1), colon = v.indexOf(':');
      payloads.push({ token: colon < 0 ? '' : v.slice(colon + 1), marker: colon < 0 ? '' : v.slice(0, colon) });
    });
    if (!payloads.length) return fatalResult(null, 'envelope', 'url');
    if (payloads.length > 1) return fatalResult(null, 'conflict', 'url');
    return readToken(payloads[0].token, { env: options && options.env, markerVersion: payloads[0].marker, inputKind: 'url' });
  }
  function textCandidates(text) {
    var found = [], re = /SSB-SHARE:([A-Za-z0-9_-]+)|SSB-CHALLENGE-v([12]):([A-Za-z0-9_-]+)/g, m;
    while ((m = re.exec(text))) {
      found.push(m[1] ? { pos: m.index, token: m[1], marker: 'new', url: false } : { pos: m.index, token: m[3], marker: 'v' + m[2], url: false });
    }
    var urlRe = /https?:\/\/[^\s]+/g;
    while ((m = urlRe.exec(text))) {
      var raw = m[0];
      if (raw.indexOf('#s=') >= 0 || raw.indexOf('#share=') >= 0 || raw.indexOf('#v1=') >= 0 || raw.indexOf('#v2=') >= 0 || raw.indexOf('?challenge=') >= 0) {
        found.push({ pos: m.index, token: raw, marker: '', url: true });
      }
    }
    found.sort(function (a, b) { return a.pos - b.pos; });
    var seen = {}, out = [];
    found.forEach(function (c) { var k = c.marker + ':' + c.token; if (!seen[k]) { seen[k] = true; out.push(c); } });
    return out;
  }
  function readText(text, options) {
    var trimmed = String(text).trim(), env = options && options.env;
    if (/^https?:\/\/\S+$/.test(trimmed)) return readUrl(trimmed, options);
    var cands = textCandidates(text);
    if (!cands.length) {
      if (/^[A-Za-z0-9_-]+$/.test(trimmed)) return readToken(trimmed, { env: env, inputKind: 'bare' });
      return fatalResult(null, 'envelope', 'text');
    }
    var firstFail = null;
    for (var i = 0; i < cands.length; i++) {
      var c = cands[i];
      var res = c.url ? readUrl(c.token, options) : readToken(c.token, { env: env, markerVersion: c.marker, inputKind: 'text' });
      if (res.format !== 'unreadable') return res;
      if (!firstFail) firstFail = res;
    }
    return firstFail;
  }
  function readPaste(text, options) {
    if (byteLen(String(text)) > LIMITS.pasteBytes) return fatalResult(null, 'limit', 'paste');
    var cands = textCandidates(text), count = cands.length || (/^[A-Za-z0-9_-]+$/.test(String(text).trim()) ? 1 : 0);
    if (count > LIMITS.pasteCandidates) { var r = fatalResult(null, 'limit', 'paste'); r.canForward = true; r.diagnostics[0].affectedOperations = []; return r; }
    return readText(text, options);
  }
  function checkCarrier(carrier, tokenChars) {
    var limit = carrier === 'saveQr' ? LIMITS.saveQr : carrier === 'posterQr' ? LIMITS.posterQr : carrier === 'textLink' ? LIMITS.textLink : 0;
    var fits = tokenChars <= limit, diagnostic = null;
    if (!fits) diagnostic = carrier === 'textLink' ? diag('/', 'limit', OPS.slice()) : diag('/', 'carrier', ['forward']);
    return { carrier: carrier, limit: limit, tokenChars: tokenChars, fits: fits, forwardable: carrier !== 'textLink' || fits, diagnostic: diagnostic };
  }

  data.LIMITS = LIMITS;
  data.diagJson = diagJson;
  data.readToken = readToken;
  data.readUrl = readUrl;
  data.readText = readText;
  data.readPaste = readPaste;
  data.readLegacy = legacyFromRaw;
  data.checkCarrier = checkCarrier;
  data.computeFingerprint = function (el) { return computeFp(el); };
  ['Operator','TrainingResult','TrainingConfig','Difficulty','Challenge','VersusResult','Presentation',
    'EffectQsb','EffectOff','EffectVar','EffectQrn','EffectBeat','EffectCw','EffectRtty','EffectSpeech',
    'EffectAdj','EffectLeak','EffectSpl','EffectVol','EffectSpd','EffectTone','EffectFreq'].forEach(function (name) {
    data['shareProtocolRead' + name] = function (ctx, el, dataNode) { return readFields(ctx, el, dataNode); };
  });
  return data;
});
