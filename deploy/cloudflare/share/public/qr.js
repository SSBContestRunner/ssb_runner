/* Minimal ISO/IEC 18004 QR Code matrix generator (ECC Level L, Byte mode, V1-V20).
 * Zero external dependencies; shared by the landing page poster canvas renderer.
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory();
  } else {
    root.SSBQr = factory();
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  // [ecPerBlock, g1Blocks, g1Data, g2Blocks, g2Data] for ECC Level L, V1..V20.
  var ECC_L = [
    null,
    [7, 1, 19, 0, 0],
    [10, 1, 34, 0, 0],
    [15, 1, 55, 0, 0],
    [20, 1, 80, 0, 0],
    [26, 1, 108, 0, 0],
    [18, 2, 68, 0, 0],
    [20, 2, 78, 0, 0],
    [24, 2, 97, 0, 0],
    [30, 2, 116, 0, 0],
    [18, 2, 68, 2, 69],
    [20, 4, 81, 0, 0],
    [24, 2, 92, 2, 93],
    [26, 4, 107, 0, 0],
    [30, 3, 115, 1, 116],
    [22, 5, 87, 1, 88],
    [24, 5, 98, 1, 99],
    [28, 1, 107, 5, 108],
    [30, 5, 120, 1, 121],
    [28, 3, 113, 4, 114],
    [28, 3, 107, 5, 108]
  ];

  var ALIGN_POS = [
    null,
    [],
    [6, 18],
    [6, 22],
    [6, 26],
    [6, 30],
    [6, 34],
    [6, 22, 38],
    [6, 24, 42],
    [6, 26, 46],
    [6, 28, 50],
    [6, 30, 54],
    [6, 32, 58],
    [6, 34, 62],
    [6, 26, 46, 66],
    [6, 26, 48, 70],
    [6, 26, 50, 74],
    [6, 30, 54, 78],
    [6, 30, 56, 82],
    [6, 30, 58, 86],
    [6, 34, 62, 90]
  ];

  // GF(256) with primitive polynomial 0x11D.
  var GF_EXP = new Uint8Array(512);
  var GF_LOG = new Uint8Array(256);
  (function initGf() {
    var x = 1;
    for (var i = 0; i < 255; i++) {
      GF_EXP[i] = x;
      GF_LOG[x] = i;
      x <<= 1;
      if (x & 0x100) x ^= 0x11d;
    }
    for (var j = 255; j < 512; j++) {
      GF_EXP[j] = GF_EXP[j - 255];
    }
  })();

  function gfMul(a, b) {
    if (a === 0 || b === 0) return 0;
    return GF_EXP[GF_LOG[a] + GF_LOG[b]];
  }

  function rsGenerator(degree) {
    var poly = new Uint8Array(degree + 1);
    poly[0] = 1;
    for (var i = 0; i < degree; i++) {
      var next = new Uint8Array(degree + 1);
      var factor = GF_EXP[i];
      for (var j = 0; j <= i; j++) {
        next[j] ^= poly[j];
        next[j + 1] ^= gfMul(poly[j], factor);
      }
      poly = next;
    }
    return poly;
  }

  function rsRemainder(data, ecLen) {
    var gen = rsGenerator(ecLen);
    var res = new Uint8Array(ecLen);
    for (var i = 0; i < data.length; i++) {
      var factor = data[i] ^ res[0];
      for (var k = 0; k < ecLen - 1; k++) {
        res[k] = res[k + 1];
      }
      res[ecLen - 1] = 0;
      for (var j = 0; j < ecLen; j++) {
        res[j] ^= gfMul(gen[j + 1], factor);
      }
    }
    return res;
  }

  function utf8Bytes(str) {
    if (typeof TextEncoder !== 'undefined') {
      return new TextEncoder().encode(str);
    }
    var out = [];
    for (var i = 0; i < str.length; i++) {
      var code = str.charCodeAt(i);
      if (code < 0x80) out.push(code);
      else if (code < 0x800) out.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
      else out.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    }
    return new Uint8Array(out);
  }

  function pickVersion(byteLen) {
    for (var v = 1; v <= 20; v++) {
      var info = ECC_L[v];
      var dataBytes = info[1] * info[2] + info[3] * info[4];
      var headerBits = 4 + (v <= 9 ? 8 : 16);
      var capacity = Math.floor((dataBytes * 8 - headerBits) / 8);
      if (byteLen <= capacity) return v;
    }
    throw new Error('QR payload exceeds V20 capacity');
  }

  function encodeData(bytes, version) {
    var info = ECC_L[version];
    var totalData = info[1] * info[2] + info[3] * info[4];
    var bits = [];
    function pushBits(val, len) {
      for (var i = len - 1; i >= 0; i--) bits.push((val >>> i) & 1);
    }
    pushBits(4, 4); // Byte mode.
    pushBits(bytes.length, version <= 9 ? 8 : 16);
    for (var i = 0; i < bytes.length; i++) pushBits(bytes[i], 8);
    var maxBits = totalData * 8;
    var term = Math.min(4, maxBits - bits.length);
    for (var t = 0; t < term; t++) bits.push(0);
    while (bits.length % 8 !== 0) bits.push(0);

    var codewords = new Uint8Array(totalData);
    for (var b = 0; b < bits.length; b += 8) {
      var val = 0;
      for (var k = 0; k < 8; k++) val = (val << 1) | bits[b + k];
      codewords[b >> 3] = val;
    }
    var pad = [0xec, 0x11];
    var pos = bits.length >> 3;
    var pi = 0;
    while (pos < totalData) {
      codewords[pos++] = pad[pi++ & 1];
    }

    // Split into blocks and compute RS error correction codewords.
    var ecLen = info[0];
    var blocks = [];
    var ecBlocks = [];
    var offset = 0;
    for (var g1 = 0; g1 < info[1]; g1++) {
      var blk1 = codewords.subarray(offset, offset + info[2]);
      blocks.push(blk1);
      ecBlocks.push(rsRemainder(blk1, ecLen));
      offset += info[2];
    }
    for (var g2 = 0; g2 < info[3]; g2++) {
      var blk2 = codewords.subarray(offset, offset + info[4]);
      blocks.push(blk2);
      ecBlocks.push(rsRemainder(blk2, ecLen));
      offset += info[4];
    }

    var interleaved = [];
    var maxDataLen = Math.max(info[2], info[4]);
    for (var di = 0; di < maxDataLen; di++) {
      for (var bi = 0; bi < blocks.length; bi++) {
        if (di < blocks[bi].length) interleaved.push(blocks[bi][di]);
      }
    }
    for (var ei = 0; ei < ecLen; ei++) {
      for (var ebi = 0; ebi < ecBlocks.length; ebi++) {
        interleaved.push(ecBlocks[ebi][ei]);
      }
    }
    return new Uint8Array(interleaved);
  }

  function makeGrid(size) {
    var modules = new Uint8Array(size * size);
    var isFunc = new Uint8Array(size * size);
    return { size: size, modules: modules, isFunc: isFunc };
  }

  function setFunc(grid, r, c, dark) {
    var idx = r * grid.size + c;
    grid.modules[idx] = dark ? 1 : 0;
    grid.isFunc[idx] = 1;
  }

  function drawFinder(grid, top, left) {
    for (var dr = -1; dr <= 7; dr++) {
      for (var dc = -1; dc <= 7; dc++) {
        var r = top + dr;
        var c = left + dc;
        if (r < 0 || r >= grid.size || c < 0 || c >= grid.size) continue;
        var inBox = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
        var border = dr === 0 || dr === 6 || dc === 0 || dc === 6;
        var center = dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4;
        setFunc(grid, r, c, inBox && (border || center));
      }
    }
  }

  function drawAlignment(grid, centerR, centerC) {
    for (var dr = -2; dr <= 2; dr++) {
      for (var dc = -2; dc <= 2; dc++) {
        var dark = Math.max(Math.abs(dr), Math.abs(dc)) !== 1;
        setFunc(grid, centerR + dr, centerC + dc, dark);
      }
    }
  }

  function drawFunctions(grid, version) {
    var s = grid.size;
    drawFinder(grid, 0, 0);
    drawFinder(grid, 0, s - 7);
    drawFinder(grid, s - 7, 0);

    for (var i = 8; i < s - 8; i++) {
      setFunc(grid, 6, i, (i & 1) === 0);
      setFunc(grid, i, 6, (i & 1) === 0);
    }

    var align = ALIGN_POS[version];
    for (var ar = 0; ar < align.length; ar++) {
      for (var ac = 0; ac < align.length; ac++) {
        var r = align[ar];
        var c = align[ac];
        if ((r === 6 && c === 6) || (r === 6 && c === s - 7) || (r === s - 7 && c === 6)) {
          continue;
        }
        drawAlignment(grid, r, c);
      }
    }

    // Reserve format info + dark module.
    for (var k = 0; k < 9; k++) {
      if (k !== 6) {
        setFunc(grid, 8, k, false);
        setFunc(grid, k, 8, false);
      }
    }
    for (var m = 0; m < 8; m++) {
      setFunc(grid, 8, s - 1 - m, false);
      setFunc(grid, s - 1 - m, 8, false);
    }
    setFunc(grid, s - 8, 8, true);

    if (version >= 7) {
      var rem = version;
      for (var vi = 0; vi < 12; vi++) {
        rem = (rem << 1) ^ ((rem >>> 11) * 0x1f25);
      }
      var bits = (version << 12) | rem;
      for (var j = 0; j < 18; j++) {
        var bit = ((bits >>> j) & 1) === 1;
        var a = s - 11 + (j % 3);
        var b = Math.floor(j / 3);
        setFunc(grid, a, b, bit);
        setFunc(grid, b, a, bit);
      }
    }
  }

  function placeCodewords(grid, codewords) {
    var s = grid.size;
    var bitIdx = 0;
    var totalBits = codewords.length * 8;
    var dir = -1;
    for (var right = s - 1; right >= 1; right -= 2) {
      if (right === 6) right = 5;
      for (var step = 0; step < s; step++) {
        var r = dir === -1 ? s - 1 - step : step;
        for (var dx = 0; dx < 2; dx++) {
          var c = right - dx;
          if (grid.isFunc[r * s + c]) continue;
          var dark = false;
          if (bitIdx < totalBits) {
            dark = ((codewords[bitIdx >> 3] >>> (7 - (bitIdx & 7))) & 1) === 1;
            bitIdx++;
          }
          grid.modules[r * s + c] = dark ? 1 : 0;
        }
      }
      dir = -dir;
    }
  }

  function maskBit(mask, r, c) {
    switch (mask) {
      case 0: return ((r + c) & 1) === 0;
      case 1: return (r & 1) === 0;
      case 2: return c % 3 === 0;
      case 3: return (r + c) % 3 === 0;
      case 4: return ((Math.floor(r / 2) + Math.floor(c / 3)) & 1) === 0;
      case 5: return ((r * c) & 1) + ((r * c) % 3) === 0;
      case 6: return ((((r * c) & 1) + ((r * c) % 3)) & 1) === 0;
      case 7: return ((((r + c) & 1) + ((r * c) % 3)) & 1) === 0;
      default: return false;
    }
  }

  function drawFormatInfo(grid, mask) {
    // ECC L format data = (01 << 3) | mask.
    var data = (1 << 3) | mask;
    var rem = data;
    for (var i = 0; i < 10; i++) {
      rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
    }
    var bits = ((data << 10) | rem) ^ 0x5412;
    var s = grid.size;
    for (var j = 0; j < 15; j++) {
      var bit = ((bits >>> j) & 1) === 1;
      // Copy 1: top-left around finder (0..7 horizontal, 8..14 vertical).
      if (j < 6) grid.modules[8 * s + j] = bit ? 1 : 0;
      else if (j < 8) grid.modules[8 * s + j + 1] = bit ? 1 : 0;
      else if (j === 8) grid.modules[7 * s + 8] = bit ? 1 : 0;
      else grid.modules[(14 - j) * s + 8] = bit ? 1 : 0;

      // Copy 2: bottom-left vertical (0..6) and top-right horizontal (7..14).
      if (j < 7) grid.modules[(s - 1 - j) * s + 8] = bit ? 1 : 0;
      else grid.modules[8 * s + (s - 15 + j)] = bit ? 1 : 0;
    }
  }

  function penaltyScore(grid) {
    var s = grid.size;
    var m = grid.modules;
    var score = 0;
    var darkCount = 0;

    for (var r = 0; r < s; r++) {
      var runColor = m[r * s];
      var runLen = 1;
      for (var c = 1; c < s; c++) {
        var cur = m[r * s + c];
        if (cur === runColor) {
          runLen++;
        } else {
          if (runLen >= 5) score += 3 + (runLen - 5);
          runColor = cur;
          runLen = 1;
        }
      }
      if (runLen >= 5) score += 3 + (runLen - 5);

      for (var c2 = 0; c2 <= s - 11; c2++) {
        var b = r * s + c2;
        if ((m[b] === 1 && m[b + 1] === 0 && m[b + 2] === 1 && m[b + 3] === 1 && m[b + 4] === 1 && m[b + 5] === 0 && m[b + 6] === 1 && m[b + 7] === 0 && m[b + 8] === 0 && m[b + 9] === 0 && m[b + 10] === 0) ||
            (m[b] === 0 && m[b + 1] === 0 && m[b + 2] === 0 && m[b + 3] === 0 && m[b + 4] === 1 && m[b + 5] === 0 && m[b + 6] === 1 && m[b + 7] === 1 && m[b + 8] === 1 && m[b + 9] === 0 && m[b + 10] === 1)) {
          score += 40;
        }
      }
    }

    for (var col = 0; col < s; col++) {
      var cRunColor = m[col];
      var cRunLen = 1;
      for (var row = 1; row < s; row++) {
        var cCur = m[row * s + col];
        if (cCur === cRunColor) {
          cRunLen++;
        } else {
          if (cRunLen >= 5) score += 3 + (cRunLen - 5);
          cRunColor = cCur;
          cRunLen = 1;
        }
      }
      if (cRunLen >= 5) score += 3 + (cRunLen - 5);

      for (var r2 = 0; r2 <= s - 11; r2++) {
        var idx = r2 * s + col;
        if ((m[idx] === 1 && m[idx + s] === 0 && m[idx + 2 * s] === 1 && m[idx + 3 * s] === 1 && m[idx + 4 * s] === 1 && m[idx + 5 * s] === 0 && m[idx + 6 * s] === 1 && m[idx + 7 * s] === 0 && m[idx + 8 * s] === 0 && m[idx + 9 * s] === 0 && m[idx + 10 * s] === 0) ||
            (m[idx] === 0 && m[idx + s] === 0 && m[idx + 2 * s] === 0 && m[idx + 3 * s] === 0 && m[idx + 4 * s] === 1 && m[idx + 5 * s] === 0 && m[idx + 6 * s] === 1 && m[idx + 7 * s] === 1 && m[idx + 8 * s] === 1 && m[idx + 9 * s] === 0 && m[idx + 10 * s] === 1)) {
          score += 40;
        }
      }
    }

    for (var rr = 0; rr < s - 1; rr++) {
      for (var cc = 0; cc < s - 1; cc++) {
        var p = rr * s + cc;
        var v = m[p];
        if (v === m[p + 1] && v === m[p + s] && v === m[p + s + 1]) {
          score += 3;
        }
      }
    }

    for (var i = 0; i < m.length; i++) darkCount += m[i];
    var pct = (darkCount * 100) / m.length;
    score += Math.floor(Math.abs(pct - 50) / 5) * 10;
    return score;
  }

  function encodeQr(text) {
    var bytes = utf8Bytes(String(text));
    var version = pickVersion(bytes.length);
    var size = version * 4 + 17;
    var codewords = encodeData(bytes, version);

    var bestMask = 0;
    var bestScore = Infinity;
    var bestModules = null;

    for (var mask = 0; mask < 8; mask++) {
      var grid = makeGrid(size);
      drawFunctions(grid, version);
      placeCodewords(grid, codewords);
      for (var r = 0; r < size; r++) {
        for (var c = 0; c < size; c++) {
          var idx = r * size + c;
          if (!grid.isFunc[idx] && maskBit(mask, r, c)) {
            grid.modules[idx] ^= 1;
          }
        }
      }
      drawFormatInfo(grid, mask);
      var score = penaltyScore(grid);
      if (score < bestScore) {
        bestScore = score;
        bestMask = mask;
        bestModules = grid.modules;
      }
    }

    return {
      version: version,
      size: size,
      mask: bestMask,
      isDark: function (row, col) {
        return bestModules[row * size + col] === 1;
      }
    };
  }

  return { encodeQr: encodeQr };
});
