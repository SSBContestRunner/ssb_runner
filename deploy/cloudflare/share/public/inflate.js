/* Minimal RFC 1951 raw DEFLATE decompressor (BTYPE 0, 1, 2).
 * Zero external dependencies; enforces maxOutputBytes against zip bombs.
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory();
  } else {
    root.SSBInflate = factory();
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var CL_ORDER = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];
  var LEN_BASE = [
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59,
    67, 83, 99, 115, 131, 163, 195, 227, 258
  ];
  var LEN_EXTRA = [
    0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4,
    5, 5, 5, 5, 0
  ];
  var DIST_BASE = [
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513,
    769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
  ];
  var DIST_EXTRA = [
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10,
    11, 11, 12, 12, 13, 13
  ];

  function buildTree(lengths) {
    var maxBits = 0;
    for (var i = 0; i < lengths.length; i++) {
      if (lengths[i] > maxBits) maxBits = lengths[i];
    }
    if (maxBits === 0) {
      return { maxBits: 0, table: new Int32Array(0) };
    }
    var counts = new Int32Array(maxBits + 1);
    for (var j = 0; j < lengths.length; j++) {
      if (lengths[j] > 0) counts[lengths[j]]++;
    }
    var nextCode = new Int32Array(maxBits + 1);
    var code = 0;
    for (var bits = 1; bits <= maxBits; bits++) {
      code = (code + counts[bits - 1]) << 1;
      nextCode[bits] = code;
    }
    var tableSize = 1 << maxBits;
    var table = new Int32Array(tableSize);
    table.fill(-1);
    for (var sym = 0; sym < lengths.length; sym++) {
      var len = lengths[sym];
      if (len === 0) continue;
      var c = nextCode[len]++;
      var rev = 0;
      for (var b = 0; b < len; b++) {
        rev = (rev << 1) | ((c >>> b) & 1);
      }
      var step = 1 << len;
      var packed = (sym << 5) | len;
      for (var idx = rev; idx < tableSize; idx += step) {
        table[idx] = packed;
      }
    }
    return { maxBits: maxBits, table: table };
  }

  var FIXED_LIT_LENGTHS = new Uint8Array(288);
  for (var i = 0; i <= 143; i++) FIXED_LIT_LENGTHS[i] = 8;
  for (var i2 = 144; i2 <= 255; i2++) FIXED_LIT_LENGTHS[i2] = 9;
  for (var i3 = 256; i3 <= 279; i3++) FIXED_LIT_LENGTHS[i3] = 7;
  for (var i4 = 280; i4 <= 287; i4++) FIXED_LIT_LENGTHS[i4] = 8;
  var FIXED_LIT_TREE = buildTree(FIXED_LIT_LENGTHS);

  var FIXED_DIST_LENGTHS = new Uint8Array(32);
  FIXED_DIST_LENGTHS.fill(5);
  var FIXED_DIST_TREE = buildTree(FIXED_DIST_LENGTHS);

  function inflateInternal(input, maxOutputBytes, strict) {
    var limit = typeof maxOutputBytes === 'number' ? maxOutputBytes : 2048;
    var src = input instanceof Uint8Array ? input : new Uint8Array(input);
    var pos = 0;
    var bitBuf = 0;
    var bitCount = 0;
    var out = [];

    function ensureBits(n) {
      while (bitCount < n) {
        if (pos >= src.length) throw new Error('truncated deflate stream');
        bitBuf |= src[pos++] << bitCount;
        bitCount += 8;
      }
    }

    function readBits(n) {
      if (n === 0) return 0;
      ensureBits(n);
      var val = bitBuf & ((1 << n) - 1);
      bitBuf >>>= n;
      bitCount -= n;
      return val;
    }

    function readSym(tree) {
      if (tree.maxBits === 0) throw new Error('empty huffman tree');
      while (bitCount < tree.maxBits && pos < src.length) {
        bitBuf |= src[pos++] << bitCount;
        bitCount += 8;
      }
      var mask = (1 << tree.maxBits) - 1;
      var entry = tree.table[bitBuf & mask];
      if (entry < 0) throw new Error('invalid huffman code');
      var len = entry & 31;
      if (len > bitCount) throw new Error('truncated huffman code');
      bitBuf >>>= len;
      bitCount -= len;
      return entry >>> 5;
    }

    function pushByte(b) {
      if (out.length >= limit) throw new Error('inflated output exceeds limit');
      out.push(b);
    }

    var bfinal = 0;
    do {
      bfinal = readBits(1);
      var btype = readBits(2);
      if (btype === 3) throw new Error('invalid deflate block type');

      if (btype === 0) {
        bitBuf = 0;
        bitCount = 0;
        if (pos + 4 > src.length) throw new Error('truncated stored block');
        var len = src[pos] | (src[pos + 1] << 8);
        var nlen = src[pos + 2] | (src[pos + 3] << 8);
        pos += 4;
        if ((len ^ 0xffff) !== nlen) throw new Error('stored block length mismatch');
        if (pos + len > src.length) throw new Error('truncated stored block data');
        if (out.length + len > limit) throw new Error('inflated output exceeds limit');
        for (var k = 0; k < len; k++) out.push(src[pos++]);
        continue;
      }

      var litTree = FIXED_LIT_TREE;
      var distTree = FIXED_DIST_TREE;
      if (btype === 2) {
        var hlit = readBits(5) + 257;
        var hdist = readBits(5) + 1;
        var hclen = readBits(4) + 4;
        if (hlit > 286 || hdist > 30) throw new Error('invalid dynamic table sizes');
        var clLengths = new Uint8Array(19);
        for (var ci = 0; ci < hclen; ci++) {
          clLengths[CL_ORDER[ci]] = readBits(3);
        }
        var clTree = buildTree(clLengths);
        var total = hlit + hdist;
        var lengths = new Uint8Array(total);
        var idx = 0;
        while (idx < total) {
          var sym = readSym(clTree);
          if (sym < 16) {
            lengths[idx++] = sym;
          } else {
            var rep = 0;
            var fill = 0;
            if (sym === 16) {
              if (idx === 0) throw new Error('invalid repeat code');
              fill = lengths[idx - 1];
              rep = 3 + readBits(2);
            } else if (sym === 17) {
              rep = 3 + readBits(3);
            } else {
              rep = 11 + readBits(7);
            }
            if (idx + rep > total) throw new Error('code length overflow');
            for (var r = 0; r < rep; r++) lengths[idx++] = fill;
          }
        }
        litTree = buildTree(lengths.subarray(0, hlit));
        distTree = buildTree(lengths.subarray(hlit));
      }

      for (;;) {
        var s = readSym(litTree);
        if (s < 256) {
          pushByte(s);
        } else if (s === 256) {
          break;
        } else {
          var li = s - 257;
          if (li >= LEN_BASE.length) throw new Error('invalid length symbol');
          var copyLen = LEN_BASE[li] + readBits(LEN_EXTRA[li]);
          var di = readSym(distTree);
          if (di >= DIST_BASE.length) throw new Error('invalid distance symbol');
          var dist = DIST_BASE[di] + readBits(DIST_EXTRA[di]);
          if (dist > out.length) throw new Error('distance exceeds output');
          if (out.length + copyLen > limit) throw new Error('inflated output exceeds limit');
          for (var m = 0; m < copyLen; m++) {
            out.push(out[out.length - dist]);
          }
        }
      }
    } while (!bfinal);

    if (strict && pos !== src.length) throw new Error('trailing deflate bytes');
    return new Uint8Array(out);
  }

  function inflateRaw(input, maxOutputBytes) {
    return inflateInternal(input, maxOutputBytes, false);
  }

  function inflateRawStrict(input, maxOutputBytes) {
    return inflateInternal(input, maxOutputBytes, true);
  }

  return { inflateRaw: inflateRaw, inflateRawStrict: inflateRawStrict };
});
