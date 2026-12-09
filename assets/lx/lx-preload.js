'use strict'

/**
 * GT Listen - LX 音源运行时（JavaScript 侧 preload）
 *
 * 与 LX-N（lx-x-music）的 user-api-preload.js 保持同一套脚本契约：
 *   globalThis.lx = { version, env, EVENT_NAMES, request, on, send, utils, currentScriptInfo }
 * 社区脚本原样拷进 GT 就能跑，靠的就是这里把 lx 的 API 面补齐。
 *
 * 与 LX-N 的差异（只有一处，但很关键）：
 *   LX-N 的 6 个原生函数（str2b64 / b642buf / str2md5 / aes_encrypt / rsa_encrypt / set_timeout）
 *   走 JNI 同步调用；flutter_js 的 Dart<->JS 通道是异步的（sendMessage 单向、不回流返回值），
 *   所以 md5 / AES / RSA / base64 全部在 JS 里实现（纯算法，无依赖），
 *   只把天生异步的两件事留给 Dart：HTTP 请求、以及脚本主动上报的事件（inited / updateAlert）。
 *
 * 时序（两端各一次握手，和 LX-N 一致）：
 *   Dart: evaluate(preload) -> evaluate(用户脚本) -> __lx_native__(KEY, 'request', json)
 *   JS  : lx.request(...)    -> sendMessage('lx_native', {action:'request' ...})
 *         Dart 拿到结果后 -> __lx_native__(KEY, 'response', json)
 *   JS  : lx.send('inited')  -> sendMessage('lx_native', {action:'init' ...})
 *         Dart 拿到脚本声明的音源/音质/动作，用来决定要不要把它挂进 SourceRouter。
 */

globalThis.lx_setup = function (key, id, name, description, version, author, homepage, rawScript) {
  delete globalThis.lx_setup

  var CHANNEL = 'lx_native'

  var checkLength = function (str, length) {
    if (length == null) length = 1048576
    if (typeof str == 'string' && str.length > length) throw new Error('Input too long')
    return str
  }

  var KEY_PREFIX = {
    publicKeyStart: '-----BEGIN PUBLIC KEY-----',
    publicKeyEnd: '-----END PUBLIC KEY-----',
    privateKeyStart: '-----BEGIN PRIVATE KEY-----',
    privateKeyEnd: '-----END PRIVATE KEY-----',
  }

  // ---------------------------------------------------------------------------
  // Dart 通道
  // ---------------------------------------------------------------------------
  var sendNative = function (action, data) {
    var payload = JSON.stringify({ action: action, data: data })
    checkLength(payload, 2097152)
    sendMessage(CHANNEL, payload)
  }

  // ---------------------------------------------------------------------------
  // 字节 <-> 字符串
  // ---------------------------------------------------------------------------
  var stringToBytes = function (input) {
    var out = []
    for (var i = 0; i < input.length; i++) {
      var c = input.charCodeAt(i)
      if (c >= 0xd800 && c <= 0xdbff && i + 1 < input.length) {
        var c2 = input.charCodeAt(i + 1)
        if (c2 >= 0xdc00 && c2 <= 0xdfff) {
          c = 0x10000 + ((c - 0xd800) << 10) + (c2 - 0xdc00)
          i++
        }
      }
      if (c < 0x80) out.push(c)
      else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 63))
      else if (c < 0x10000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63))
      else out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63))
    }
    return new Uint8Array(out)
  }

  var bytesToString = function (bytes) {
    var out = ''
    var i = 0
    while (i < bytes.length) {
      var b = bytes[i]
      if (b < 0x80) {
        out += String.fromCharCode(b)
        i += 1
      } else if (b < 0xe0) {
        out += String.fromCharCode(((b & 31) << 6) | (bytes[i + 1] & 63))
        i += 2
      } else if (b < 0xf0) {
        out += String.fromCharCode(((b & 15) << 12) | ((bytes[i + 1] & 63) << 6) | (bytes[i + 2] & 63))
        i += 3
      } else {
        var cp =
          ((b & 7) << 18) |
          ((bytes[i + 1] & 63) << 12) |
          ((bytes[i + 2] & 63) << 6) |
          (bytes[i + 3] & 63)
        cp -= 0x10000
        out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 1023))
        i += 4
      }
    }
    return out
  }

  // ---------------------------------------------------------------------------
  // base64
  // ---------------------------------------------------------------------------
  var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'

  var bytesToBase64 = function (bytes) {
    var out = ''
    for (var i = 0; i < bytes.length; i += 3) {
      var b0 = bytes[i]
      var b1 = i + 1 < bytes.length ? bytes[i + 1] : 0
      var b2 = i + 2 < bytes.length ? bytes[i + 2] : 0
      out += B64.charAt(b0 >> 2)
      out += B64.charAt(((b0 & 3) << 4) | (b1 >> 4))
      out += i + 1 < bytes.length ? B64.charAt(((b1 & 15) << 2) | (b2 >> 6)) : '='
      out += i + 2 < bytes.length ? B64.charAt(b2 & 63) : '='
    }
    return out
  }

  var base64ToBytes = function (str) {
    var out = []
    var buffer = 0
    var bits = 0
    for (var i = 0; i < str.length; i++) {
      var ch = str.charAt(i)
      if (ch === '=') break
      var v = B64.indexOf(ch)
      if (v < 0) continue
      buffer = ((buffer << 6) | v) & 0xffffff
      bits += 6
      if (bits >= 8) {
        bits -= 8
        out.push((buffer >> bits) & 0xff)
      }
    }
    return new Uint8Array(out)
  }

  // ---------------------------------------------------------------------------
  // md5（K 表按标准定义由 sin 生成，省得手抄 64 个常量出错）
  // ---------------------------------------------------------------------------
  var MD5_S = (function () {
    var groups = [
      [7, 12, 17, 22],
      [5, 9, 14, 20],
      [4, 11, 16, 23],
      [6, 10, 15, 21],
    ]
    var table = []
    for (var i = 0; i < 64; i++) table.push(groups[Math.floor(i / 16)][i % 4])
    return table
  })()

  var MD5_K = (function () {
    var table = []
    for (var i = 0; i < 64; i++) table.push(Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296) | 0)
    return table
  })()

  var rotl32 = function (x, n) {
    return ((x << n) | (x >>> (32 - n))) | 0
  }

  var md5Hex = function (bytes) {
    var length = bytes.length
    var padded = new Uint8Array((((length + 8) >>> 6) + 1) * 64)
    padded.set(bytes)
    padded[length] = 0x80
    var bitLen = length * 8
    var high = Math.floor(bitLen / 4294967296)
    var low = bitLen >>> 0
    var tail = padded.length
    padded[tail - 8] = low & 0xff
    padded[tail - 7] = (low >>> 8) & 0xff
    padded[tail - 6] = (low >>> 16) & 0xff
    padded[tail - 5] = (low >>> 24) & 0xff
    padded[tail - 4] = high & 0xff
    padded[tail - 3] = (high >>> 8) & 0xff
    padded[tail - 2] = (high >>> 16) & 0xff
    padded[tail - 1] = (high >>> 24) & 0xff

    var a0 = 0x67452301
    var b0 = 0xefcdab89
    var c0 = 0x98badcfe
    var d0 = 0x10325476

    for (var offset = 0; offset < padded.length; offset += 64) {
      var m = []
      for (var w = 0; w < 16; w++) {
        var p = offset + w * 4
        m.push(padded[p] | (padded[p + 1] << 8) | (padded[p + 2] << 16) | (padded[p + 3] << 24))
      }
      var a = a0
      var b = b0
      var c = c0
      var d = d0
      for (var i = 0; i < 64; i++) {
        var f
        var g
        if (i < 16) {
          f = (b & c) | (~b & d)
          g = i
        } else if (i < 32) {
          f = (d & b) | (~d & c)
          g = (5 * i + 1) % 16
        } else if (i < 48) {
          f = b ^ c ^ d
          g = (3 * i + 5) % 16
        } else {
          f = c ^ (b | ~d)
          g = (7 * i) % 16
        }
        var sum = (a + f + MD5_K[i] + m[g]) | 0
        var rotated = rotl32(sum, MD5_S[i])
        a = d
        d = c
        c = b
        b = (b + rotated) | 0
      }
      a0 = (a0 + a) | 0
      b0 = (b0 + b) | 0
      c0 = (c0 + c) | 0
      d0 = (d0 + d) | 0
    }

    var words = [a0, b0, c0, d0]
    var hex = ''
    for (var k = 0; k < 4; k++) {
      for (var j = 0; j < 4; j++) {
        var byte = (words[k] >>> (j * 8)) & 0xff
        hex += (byte < 16 ? '0' : '') + byte.toString(16)
      }
    }
    return hex
  }

  // ---------------------------------------------------------------------------
  // AES-128（CBC/PKCS7Padding、ECB/NoPadding：LX 只暴露这两种）
  // S-box 由 GF(2^8) 求逆 + 仿射变换生成，避免手抄常量表。
  // ---------------------------------------------------------------------------
  var xtime = function (a) {
    a <<= 1
    if (a & 0x100) a ^= 0x11b
    return a & 0xff
  }

  var gmul = function (a, b) {
    var product = 0
    for (var i = 0; i < 8; i++) {
      if (b & 1) product ^= a
      b >>= 1
      a = xtime(a)
    }
    return product & 0xff
  }

  var rotl8 = function (x, n) {
    return ((x << n) | (x >>> (8 - n))) & 0xff
  }

  var AES_SBOX = (function () {
    var sbox = new Uint8Array(256)
    for (var i = 0; i < 256; i++) {
      var inverse = 0
      if (i !== 0) {
        var result = 1
        var base = i
        var exp = 254
        while (exp > 0) {
          if (exp & 1) result = gmul(result, base)
          base = gmul(base, base)
          exp >>= 1
        }
        inverse = result
      }
      sbox[i] =
        (inverse ^ rotl8(inverse, 1) ^ rotl8(inverse, 2) ^ rotl8(inverse, 3) ^ rotl8(inverse, 4) ^ 0x63) &
        0xff
    }
    return sbox
  })()

  var shiftRows = function (s) {
    var copy = new Uint8Array(s)
    for (var r = 1; r < 4; r++) {
      for (var c = 0; c < 4; c++) s[r + 4 * c] = copy[r + 4 * ((c + r) & 3)]
    }
  }

  var mixColumn = function (s, o) {
    var a0 = s[o]
    var a1 = s[o + 1]
    var a2 = s[o + 2]
    var a3 = s[o + 3]
    var all = a0 ^ a1 ^ a2 ^ a3
    s[o] = a0 ^ all ^ xtime(a0 ^ a1)
    s[o + 1] = a1 ^ all ^ xtime(a1 ^ a2)
    s[o + 2] = a2 ^ all ^ xtime(a2 ^ a3)
    s[o + 3] = a3 ^ all ^ xtime(a3 ^ a0)
  }

  var expandKey = function (key) {
    var w = new Uint8Array(176)
    w.set(key)
    var rcon = 1
    for (var i = 16; i < 176; i += 4) {
      var t0 = w[i - 4]
      var t1 = w[i - 3]
      var t2 = w[i - 2]
      var t3 = w[i - 1]
      if (i % 16 === 0) {
        var head = t0
        t0 = AES_SBOX[t1] ^ rcon
        t1 = AES_SBOX[t2]
        t2 = AES_SBOX[t3]
        t3 = AES_SBOX[head]
        rcon = xtime(rcon)
      }
      w[i] = w[i - 16] ^ t0
      w[i + 1] = w[i - 15] ^ t1
      w[i + 2] = w[i - 14] ^ t2
      w[i + 3] = w[i - 13] ^ t3
    }
    return w
  }

  var encryptBlock = function (w, block) {
    var s = new Uint8Array(block)
    var round
    for (round = 0; round < 16; round++) s[round] ^= w[round]
    for (round = 1; round <= 10; round++) {
      for (var i = 0; i < 16; i++) s[i] = AES_SBOX[s[i]]
      shiftRows(s)
      if (round !== 10) {
        for (var c = 0; c < 4; c++) mixColumn(s, c * 4)
      }
      var base = round * 16
      for (var j = 0; j < 16; j++) s[j] ^= w[base + j]
    }
    return s
  }

  var aesCbcEncrypt = function (data, key, iv) {
    var pad = 16 - (data.length % 16)
    var padded = new Uint8Array(data.length + pad)
    padded.set(data)
    padded.fill(pad, data.length)
    var w = expandKey(key)
    var prev = new Uint8Array(iv)
    var out = new Uint8Array(padded.length)
    for (var i = 0; i < padded.length; i += 16) {
      var block = new Uint8Array(16)
      for (var j = 0; j < 16; j++) block[j] = padded[i + j] ^ prev[j]
      var encrypted = encryptBlock(w, block)
      out.set(encrypted, i)
      prev = encrypted
    }
    return out
  }

  var aesEcbEncrypt = function (data, key) {
    if (data.length % 16 !== 0) throw new Error('data length must be a multiple of 16')
    var w = expandKey(key)
    var out = new Uint8Array(data.length)
    for (var i = 0; i < data.length; i += 16) out.set(encryptBlock(w, data.subarray(i, i + 16)), i)
    return out
  }

  // ---------------------------------------------------------------------------
  // RSA/ECB/NoPadding（脚本自己填好 padding 再进来，和 LX 一致）
  // ---------------------------------------------------------------------------
  // QuickJS 的这份构建没开 bignum 扩展：`0n` 这种字面量会在解析阶段就
  // SyntaxError，整份 preload 都加载不起来。所以 RSA 用 16 位一组的 limb
  // 手算，不碰 BigInt。公钥指数几乎总是 65537（17 位、两个 1），模幂只做
  // 十几次模乘；就算遇到很大的指数，也只是慢，不会错。
  var LIMB_BASE = 65536

  var limbsTrim = function (a) {
    while (a.length > 1 && a[a.length - 1] === 0) a.pop()
    return a
  }

  var limbsCmp = function (a, b) {
    if (a.length !== b.length) return a.length > b.length ? 1 : -1
    for (var i = a.length - 1; i >= 0; i--) {
      if (a[i] !== b[i]) return a[i] > b[i] ? 1 : -1
    }
    return 0
  }

  var bytesToLimbs = function (bytes) {
    var limbs = []
    for (var i = bytes.length - 1; i >= 0; i -= 2) {
      var low = bytes[i]
      var high = i - 1 >= 0 ? bytes[i - 1] : 0
      limbs.push(high * 256 + low)
    }
    return limbsTrim(limbs.length ? limbs : [0])
  }

  var limbsToBytes = function (limbs, length) {
    var out = new Uint8Array(length)
    var pos = length - 1
    for (var i = 0; i < limbs.length && pos >= 0; i++) {
      var value = limbs[i]
      out[pos] = value & 0xff
      pos--
      if (pos < 0) break
      out[pos] = (value >> 8) & 0xff
      pos--
    }
    return out
  }

  var limbsSubInPlace = function (a, b) {
    var borrow = 0
    for (var i = 0; i < a.length; i++) {
      var diff = a[i] - (i < b.length ? b[i] : 0) - borrow
      if (diff < 0) {
        diff += LIMB_BASE
        borrow = 1
      } else borrow = 0
      a[i] = diff
    }
    return limbsTrim(a)
  }

  var limbsMulSmall = function (a, k) {
    var out = new Array(a.length + 1)
    var carry = 0
    for (var i = 0; i < a.length; i++) {
      var product = a[i] * k + carry
      var low = product % LIMB_BASE
      out[i] = low
      carry = (product - low) / LIMB_BASE
    }
    out[a.length] = carry
    return limbsTrim(out)
  }

  var limbsMul = function (a, b) {
    var out = new Array(a.length + b.length)
    for (var i = 0; i < out.length; i++) out[i] = 0
    for (var ia = 0; ia < a.length; ia++) {
      var carry = 0
      for (var ib = 0; ib < b.length; ib++) {
        var sum = out[ia + ib] + a[ia] * b[ib] + carry
        var low = sum % LIMB_BASE
        out[ia + ib] = low
        carry = (sum - low) / LIMB_BASE
      }
      var at = ia + b.length
      while (carry > 0 && at < out.length) {
        var rest = out[at] + carry
        var digit = rest % LIMB_BASE
        out[at] = digit
        carry = (rest - digit) / LIMB_BASE
        at++
      }
    }
    return limbsTrim(out)
  }

  // 长除法：逐 limb 把 a 挪进余数，再用二分找这一位的商（0..65535）。
  // 只要商的那一位，不需要真把商排出来，所以二分比试除更省事。
  var limbsMod = function (a, n) {
    if (n.length === 1 && n[0] === 0) throw new Error('modulus is zero')
    var rest = [0]
    for (var i = a.length - 1; i >= 0; i--) {
      var shifted = [a[i]]
      for (var s = 0; s < rest.length; s++) shifted.push(rest[s])
      rest = limbsTrim(shifted)
      if (limbsCmp(rest, n) >= 0) {
        var lo = 1
        var hi = LIMB_BASE - 1
        while (lo < hi) {
          var mid = Math.floor((lo + hi + 1) / 2)
          if (limbsCmp(limbsMulSmall(n, mid), rest) <= 0) lo = mid
          else hi = mid - 1
        }
        limbsSubInPlace(rest, limbsMulSmall(n, lo))
      }
    }
    return rest
  }

  var limbsModPow = function (base, exp, n) {
    var b = limbsMod(base, n)
    var result = [1]
    var started = false
    for (var i = exp.length - 1; i >= 0; i--) {
      for (var bit = 15; bit >= 0; bit--) {
        var set = (exp[i] >> bit) & 1
        if (!started) {
          if (set === 0) continue
          started = true
          result = b
          continue
        }
        result = limbsMod(limbsMul(result, result), n)
        if (set === 1) result = limbsMod(limbsMul(result, b), n)
      }
    }
    return started ? result : [1]
  }

  var readDer = function (bytes, offset) {
    var tag = bytes[offset]
    var index = offset + 1
    var length = bytes[index]
    index += 1
    if (length & 0x80) {
      var count = length & 0x7f
      length = 0
      for (var i = 0; i < count; i++) {
        length = (length << 8) | bytes[index]
        index += 1
      }
    }
    return { tag: tag, length: length, start: index, end: index + length }
  }

  var parseRsaPublicKey = function (der) {
    var outer = readDer(der, 0)
    if (outer.tag !== 0x30) throw new Error('Invalid RSA public key')
    var first = readDer(der, outer.start)
    var integersAt = first.start
    if (first.tag === 0x30) {
      // SubjectPublicKeyInfo：SEQUENCE { AlgorithmIdentifier, BIT STRING }
      var bitString = readDer(der, first.end)
      if (bitString.tag !== 0x03) throw new Error('Invalid RSA public key')
      integersAt = bitString.start + 1
      var derSeq = readDer(der, integersAt)
      if (derSeq.tag !== 0x30) throw new Error('Invalid RSA public key')
      integersAt = derSeq.start
    }
    var modulus = readDer(der, integersAt)
    var exponent = readDer(der, modulus.end)
    if (modulus.tag !== 0x02 || exponent.tag !== 0x02) throw new Error('Invalid RSA public key')
    var modulusBytes = der.subarray(modulus.start, modulus.end)
    // DER 的 INTEGER 是正数带符号编码，最高位为 1 时会多一个 0x00 前缀，
    // 模数长度要按去掉前导零后的字节数算，否则密文会多出一个字节。
    var skip = 0
    while (skip < modulusBytes.length - 1 && modulusBytes[skip] === 0) skip++
    return {
      n: bytesToLimbs(modulusBytes.subarray(skip)),
      e: bytesToLimbs(der.subarray(exponent.start, exponent.end)),
      size: modulusBytes.length - skip,
    }
  }

  var rsaEncryptNoPadding = function (data, pem) {
    var base64 = String(pem)
      .replace(KEY_PREFIX.publicKeyStart, '')
      .replace(KEY_PREFIX.publicKeyEnd, '')
      .replace(/[^A-Za-z0-9+/=]/g, '')
    var parsed = parseRsaPublicKey(base64ToBytes(base64))
    if (data.length > parsed.size) throw new Error('data too long for RSA key')
    // 短的明文按大端整数看，等价于 Android 那边补的前导零。
    var message = bytesToLimbs(data)
    if (limbsCmp(message, parsed.n) >= 0) throw new Error('message representative out of range')
    var encrypted = limbsModPow(message, parsed.e, parsed.n)
    return limbsToBytes(encrypted, parsed.size)
  }

  // ---------------------------------------------------------------------------
  // utils
  // ---------------------------------------------------------------------------
  var toBytes = function (data) {
    if (typeof data === 'string') return stringToBytes(data)
    if (data instanceof Uint8Array) return data
    if (Array.isArray(data)) return new Uint8Array(data)
    if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer, data.byteOffset, data.byteLength)
    throw new Error('data type error: ' + typeof data)
  }

  var utils = {
    crypto: {
      aesEncrypt: function (buffer, mode, key, iv) {
        var data = toBytes(buffer)
        var keyBytes = toBytes(key)
        if (keyBytes.length !== 16) throw new Error('aes-128 requires a 16-byte key')
        switch (mode) {
          case 'aes-128-cbc': {
            var ivBytes = toBytes(iv)
            if (ivBytes.length !== 16) throw new Error('aes-128-cbc requires a 16-byte iv')
            return aesCbcEncrypt(data, keyBytes, ivBytes)
          }
          case 'aes-128-ecb':
            return aesEcbEncrypt(data, keyBytes)
          default:
            throw new Error('AES mode is not supported: ' + mode)
        }
      },
      rsaEncrypt: function (buffer, key) {
        if (typeof key !== 'string') throw new Error('Invalid RSA key')
        return rsaEncryptNoPadding(toBytes(buffer), key)
      },
      randomBytes: function (size) {
        var bytes = new Uint8Array(size)
        for (var i = 0; i < size; i++) bytes[i] = Math.floor(Math.random() * 256)
        return bytes
      },
      md5: function (str) {
        if (typeof str !== 'string') throw new Error('param required a string')
        // LX 原生那版先把参数 encodeURIComponent 过去，Native 侧再 URLDecoder
        // 解回来 —— 一编一解等于没动，最后算的是原字符串的 UTF-8 摘要。
        // 这里直接算原串，中文才不会算出百分号编码的摘要。
        return md5Hex(stringToBytes(str))
      },
    },
    buffer: {
      from: function (input, encoding) {
        if (typeof input === 'string') {
          switch (encoding) {
            case 'base64':
              return base64ToBytes(input)
            case 'hex':
              return new Uint8Array((input.match(/.{1,2}/g) || []).map(function (byte) {
                return parseInt(byte, 16)
              }))
            default:
              return stringToBytes(input)
          }
        }
        if (Array.isArray(input)) return new Uint8Array(input)
        if (ArrayBuffer.isView(input)) return new Uint8Array(input.buffer, input.byteOffset, input.byteLength)
        throw new Error('Unsupported input type: ' + input + ' encoding: ' + encoding)
      },
      bufToString: function (buf, format) {
        if (!Array.isArray(buf) && !ArrayBuffer.isView(buf))
          throw new Error('Input is not a valid buffer: ' + buf + ' format: ' + format)
        var bytes = toBytes(buf)
        switch (format) {
          case 'hex':
            var hex = ''
            for (var i = 0; i < bytes.length; i++)
              hex += (bytes[i] < 16 ? '0' : '') + bytes[i].toString(16)
            return hex
          case 'base64':
            return bytesToBase64(bytes)
          default:
            return bytesToString(bytes)
        }
      },
    },
  }

  // ---------------------------------------------------------------------------
  // 定时器：引擎自带 setTimeout，这里保留 LX 的自增 id / clearTimeout 语义
  // ---------------------------------------------------------------------------
  var callbacks = new Map()
  var timeoutId = 0

  // 原生定时器必须在覆盖 globalThis.setTimeout 之前抓下来（本文件末尾会把它
  // 换成 _setTimeout）。以前这里直接调 globalThis.setTimeout，覆盖生效后就变成
  // 自己调自己 —— 任何脚本只要用一次 setTimeout 就 stack overflow（fish_music
  // 那条 640KB 的脚本一条链路都取不到，原因就在这）。
  var _nativeSetTimeout = globalThis.setTimeout

  var _setTimeout = function (callback, timeout) {
    var params = Array.prototype.slice.call(arguments, 2)
    if (typeof callback !== 'function') throw new Error('callback required a function')
    if (typeof timeout !== 'number' || timeout < 0) throw new Error('timeout required a number')
    if (timeoutId > 90000000000) throw new Error('max timeout')
    var id = timeoutId++
    callbacks.set(id, { callback: callback, params: params })
    _nativeSetTimeout.call(globalThis, function () {
      var target = callbacks.get(id)
      if (!target) return
      callbacks.delete(id)
      target.callback.apply(null, target.params)
    }, parseInt(timeout))
    return id
  }

  var _clearTimeout = function (id) {
    if (!callbacks.has(id)) return
    callbacks.delete(id)
  }

  // ---------------------------------------------------------------------------
  // HTTP：交给 Dart，回包再由 Dart 灌回来
  // ---------------------------------------------------------------------------
  var requestQueue = new Map()

  var sendNativeRequest = function (url, options, callback) {
    var requestKey = String(Math.random())
    var requestInfo = {
      aborted: false,
      abort: function () {
        sendNative('cancelRequest', requestKey)
      },
    }
    requestQueue.set(requestKey, { callback: callback, requestInfo: requestInfo })
    sendNative('request', { requestKey: requestKey, url: url, options: options })
    return requestInfo
  }

  // LX 契约：回包的 body 在 content-type 是 JSON 时是「已反序列化的对象」，
  // 只有不是 JSON 才是字符串。原样把字符串递过去，脚本里 `resp.body.code`
  // 取到的就是 undefined（ikun 这类直接读 body.code 的脚本会报 unknow error）。
  var normalizeNativeResponse = function (response) {
    if (!response || typeof response !== 'object') return response
    var text = response.body == null ? '' : String(response.body)
    var body = text
    var head = text.replace(/^﻿/, '').trim()
    if (head.length > 1) {
      var first = head.charAt(0)
      // 只认对象/数组：裸数字、裸字符串（"123"）仍是字符串，免得脚本拿到意外类型。
      if (first === '{' || first === '[') {
        try {
          body = JSON.parse(head)
        } catch (e) {
          body = text
        }
      }
    }
    return {
      statusCode: response.statusCode,
      statusMessage: response.statusMessage,
      headers: response.headers,
      body: body,
      raw: text,
    }
  }

  var handleNativeResponse = function (data) {
    var target = requestQueue.get(data.requestKey)
    if (!target) return
    requestQueue.delete(data.requestKey)
    target.requestInfo.aborted = true
    if (data.error == null) target.callback(null, normalizeNativeResponse(data.response))
    else target.callback(new Error(data.error), null)
  }

  // ---------------------------------------------------------------------------
  // 事件
  // ---------------------------------------------------------------------------
  var ALL_SOURCES = ['kw', 'kg', 'tx', 'wy', 'mg', 'bili', 'git', 'local']
  var SUPPORT_QUALITYS = {
    kw: ['128k', '320k', 'flac', 'flac24bit', 'hires', 'atmos', 'atmos_plus', 'master'],
    kg: ['128k', '320k', 'flac', 'flac24bit', 'hires', 'atmos', 'master'],
    tx: ['128k', '320k', 'flac', 'flac24bit', 'hires', 'atmos', 'atmos_plus', 'master'],
    wy: ['128k', '320k', 'flac', 'flac24bit', 'hires', 'atmos', 'master'],
    mg: ['128k', '320k', 'flac', 'flac24bit', 'hires', 'atmos', 'master'],
    bili: ['128k', '320k', 'flac', 'flac24bit', 'hires'],
    git: ['128k', '320k', 'flac'],
    local: [],
  }
  var SUPPORT_ACTIONS = {
    kw: ['musicUrl'],
    kg: ['musicUrl'],
    tx: ['musicUrl'],
    wy: ['musicUrl'],
    mg: ['musicUrl'],
    bili: ['musicUrl'],
    git: ['musicUrl'],
    local: ['musicUrl', 'lyric', 'pic'],
  }
  var EVENT_NAMES = {
    request: 'request',
    inited: 'inited',
    updateAlert: 'updateAlert',
  }
  var eventNames = [EVENT_NAMES.request, EVENT_NAMES.inited, EVENT_NAMES.updateAlert]
  var events = {}
  var isInitedApi = false
  var isShowedUpdateAlert = false

  // 部分社区脚本（anni-exclusive-v5 / kulao-svip-v3 等）用自家别名声明档位。
  // 宿主统一认识规范名，回传請求时再翻回脚本当初声明的 wire 字符串。
  // jyeffect 与 sky 都指 atmos，同时声明时优先 sky（更精确的全景声别名）。
  var QUALITY_ALIASES = {
    jymaster: { canonical: 'master', priority: 1 },
    sky: { canonical: 'atmos', priority: 2 },
    jyeffect: { canonical: 'atmos', priority: 1 },
    dolby: { canonical: 'atmos', priority: 1 },
    atmos_plus: { canonical: 'atmos', priority: 1 },
    viper_atmos: { canonical: 'atmos', priority: 1 },
    viper_tape: { canonical: 'master', priority: 1 },
    viper_clear: { canonical: 'master', priority: 0 },
    lossless: { canonical: 'flac', priority: 1 },
    exhigh: { canonical: '320k', priority: 1 },
    standard: { canonical: '128k', priority: 1 },
  }
  // wireQuality[source][canonical] = 脚本原始别名字符串。
  var wireQuality = {}

  var verifyLyricInfo = function (info) {
    if (!info || typeof info !== 'object') throw new Error('lyric info invalid')
    var check = function (value, max) {
      if (value == null) return undefined
      if (typeof value !== 'string') throw new Error('lyric field must be a string')
      var text = value.length > max ? value.slice(0, max) : value
      return text.replace(/&nbsp;/g, ' ')
    }
    return {
      lyric: check(info.lyric, 51200),
      tlyric: check(info.tlyric, 5120),
      rlyric: check(info.rlyric, 5120),
      lxlyric: check(info.lxlyric, 8192),
    }
  }

  var handleInit = function (info) {
    if (!info) {
      sendNative('init', { info: null, status: false, errorMessage: 'Missing required parameter init info' })
      return
    }
    var sourceInfo = { sources: {} }
    try {
      for (var i = 0; i < ALL_SOURCES.length; i++) {
        var source = ALL_SOURCES[i]
        var userSource = info.sources[source]
        if (!userSource || userSource.type !== 'music') continue
        var declared = (userSource.qualitys || []).slice()
        // 保留脚本显式声明的规范档位，一字不改。
        var qualitys = declared.filter(function (q) {
          return SUPPORT_QUALITYS[source].indexOf(q) >= 0
        })
        // 别名 → 规范档：仅当规范档在该平台白名单内、且脚本没显式声明时补上。
        var aliasFor = {}
        for (var j = 0; j < declared.length; j++) {
          var alias = declared[j]
          var rule = QUALITY_ALIASES[alias]
          if (!rule) continue
          var canonical = rule.canonical
          if (SUPPORT_QUALITYS[source].indexOf(canonical) < 0) continue
          if (declared.indexOf(canonical) >= 0) continue
          if (qualitys.indexOf(canonical) < 0) qualitys.push(canonical)
          var prev = aliasFor[canonical]
          if (!prev || rule.priority > prev.priority) {
            aliasFor[canonical] = { alias: alias, priority: rule.priority }
          }
        }
        if (Object.keys(aliasFor).length) {
          if (!wireQuality[source]) wireQuality[source] = {}
          for (var c in aliasFor) {
            if (Object.prototype.hasOwnProperty.call(aliasFor, c)) {
              wireQuality[source][c] = aliasFor[c].alias
            }
          }
        }
        var actions = (userSource.actions || []).filter(function (a) {
          return SUPPORT_ACTIONS[source].indexOf(a) >= 0
        })
        sourceInfo.sources[source] = { type: 'music', actions: actions, qualitys: qualitys }
      }
    } catch (error) {
      sendNative('init', { info: null, status: false, errorMessage: error.message })
      return
    }
    sendNative('init', { info: sourceInfo, status: true })
  }

  var handleShowUpdateAlert = function (data, resolve, reject) {
    if (!data || typeof data !== 'object') return reject(new Error('parameter format error.'))
    if (!data.log || typeof data.log !== 'string') return reject(new Error('log is required.'))
    var log = data.log.length > 1024 ? data.log.slice(0, 1024) + '...' : data.log
    sendNative('showUpdateAlert', { log: log, updateUrl: data.updateUrl, name: name })
    resolve()
  }

  var handleRequest = function (data) {
    if (!events.request) {
      sendNative('response', {
        requestKey: data.requestKey,
        status: false,
        errorMessage: 'Request event is not defined',
      })
      return
    }
    var respond = function (payload) {
      sendNative('response', payload)
    }
    // 宿主发给脚本的 info.type 是规范名；脚本当初用别名声明时，翻回它的原名。
    // 这样 getMusicUrl 里 switch(info.type) case 'jymaster' 的脚本才收得到。
    var requestInfo = data.info
    if (data.action === 'musicUrl' && requestInfo && requestInfo.type != null) {
      var alias = wireQuality[data.source] && wireQuality[data.source][requestInfo.type]
      if (alias) {
        requestInfo = Object.assign({}, requestInfo, { type: alias })
      }
    }
    try {
      Promise.resolve(
        events.request.call(globalThis.lx, {
          source: data.source,
          action: data.action,
          info: requestInfo,
        })
      )
        .then(function (response) {
          var result
          switch (data.action) {
            case 'musicUrl':
              if (typeof response !== 'string' || response.length > 2048 || !/^https?:/.test(response))
                throw new Error('failed')
              result = {
                source: data.source,
                action: data.action,
                data: { type: data.info && data.info.type, url: response },
              }
              break
            case 'lyric':
              result = { source: data.source, action: data.action, data: verifyLyricInfo(response) }
              break
            case 'pic':
              if (typeof response !== 'string' || response.length > 2048 || !/^https?:/.test(response))
                throw new Error('failed')
              result = { source: data.source, action: data.action, data: response }
              break
          }
          respond({ requestKey: data.requestKey, status: true, result: result })
        })
        .catch(function (error) {
          respond({ requestKey: data.requestKey, status: false, errorMessage: error.message })
        })
    } catch (error) {
      respond({ requestKey: data.requestKey, status: false, errorMessage: error.message })
    }
  }

  var jsCall = function (action, data) {
    switch (action) {
      case '__set_timeout__':
        return
      case 'request':
        handleRequest(data)
        return
      case 'response':
        handleNativeResponse(data)
        return
      case 'destroy':
        events = {}
        requestQueue.clear()
        callbacks.clear()
        return
    }
    return 'Unknown action: ' + action
  }

  Object.defineProperty(globalThis, '__lx_native__', {
    enumerable: false,
    configurable: false,
    writable: false,
    value: function (_key, action, data) {
      if (key !== _key) return 'Invalid key'
      return data == null ? jsCall(action) : jsCall(action, JSON.parse(data))
    },
  })

  globalThis.lx = {
    EVENT_NAMES: EVENT_NAMES,
    request: function (url, options, callback) {
      var opts = options || {}
      var requestOptions = {
        headers: opts.headers,
        binary: opts.binary === true,
        method: (opts.method || 'get').toLowerCase(),
        body: opts.body,
        form: opts.form,
        formData: opts.formData,
      }
      if (opts.timeout && typeof opts.timeout === 'number' && opts.timeout > 0)
        requestOptions.timeout = Math.min(opts.timeout, 60000)

      var request = sendNativeRequest(url, requestOptions, function (error, response) {
        if (error) {
          callback(error, null, null)
          return
        }
        callback(
          error,
          {
            statusCode: response.statusCode,
            statusMessage: response.statusMessage,
            headers: response.headers,
            body: response.body,
            raw: response.raw,
          },
          response.body
        )
      })

      return function () {
        if (!request.aborted) request.abort()
        request = null
      }
    },
    send: function (eventName, data) {
      return new Promise(function (resolve, reject) {
        if (eventNames.indexOf(eventName) < 0)
          return reject(new Error('The event is not supported: ' + eventName))
        switch (eventName) {
          case EVENT_NAMES.inited:
            if (isInitedApi) return reject(new Error('Script is inited'))
            isInitedApi = true
            handleInit(data)
            resolve()
            break
          case EVENT_NAMES.updateAlert:
            if (isShowedUpdateAlert) return reject(new Error('The update alert can only be called once.'))
            isShowedUpdateAlert = true
            handleShowUpdateAlert(data, resolve, reject)
            break
          default:
            reject(new Error('Unknown event name: ' + eventName))
        }
      })
    },
    on: function (eventName, handler) {
      if (eventNames.indexOf(eventName) < 0)
        return Promise.reject(new Error('The event is not supported: ' + eventName))
      if (eventName === EVENT_NAMES.request) events.request = handler
      return Promise.resolve()
    },
    utils: utils,
    currentScriptInfo: {
      name: name,
      description: description,
      version: version,
      author: author,
      homepage: homepage,
      rawScript: rawScript,
    },
    version: '2.0.0',
    env: 'mobile',
  }

  globalThis.setTimeout = _setTimeout
  globalThis.clearTimeout = _clearTimeout

  var freezeObject = function (obj) {
    if (!obj || typeof obj !== 'object') return
    Object.freeze(obj)
    var values = Object.keys(obj).map(function (k) {
      return obj[k]
    })
    for (var i = 0; i < values.length; i++) freezeObject(values[i])
  }
  freezeObject(globalThis.lx)

  // 沙箱加固，与 LX-N 一致：禁掉 eval / Function 构造器，挡住动态取源码。
  // 引擎版本换了以后这里可能抛（defineProperty 在个别引擎上会拒绝），
  // 加固失败不该把整个沙箱带崩，所以整块包在 try 里。
  try {
    var originalToString = Function.prototype.toString
    Function.prototype.toString = function () {
      var descriptor = Object.getOwnPropertyDescriptor(this, 'name')
      return descriptor && descriptor.configurable === false
        ? 'function ' + this.name + '() { [native code] }'
        : originalToString.apply(this)
    }
    globalThis.eval = function () {
      throw new Error('eval is not available')
    }
    var blockedFunction = new Proxy(Function.prototype.constructor, {
      apply: function () {
        throw new Error('Dynamic code execution is not allowed.')
      },
      construct: function () {
        throw new Error('Dynamic code execution is not allowed.')
      },
    })
    Object.defineProperty(Function.prototype, 'constructor', {
      value: blockedFunction,
      writable: false,
      configurable: false,
      enumerable: false,
    })
    globalThis.Function = blockedFunction
  } catch (error) {
    reportHardeningFailure(error)
  }

  function reportHardeningFailure(error) {
    try {
      sendMessage(CHANNEL, JSON.stringify({ action: 'log', data: 'hardening: ' + error.message }))
    } catch (ignored) {}
  }
}
