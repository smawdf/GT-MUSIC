'use strict';

/**
 * MF plugin preload (QuickJS / ES2020, no DOM/Node builtins).
 * Wire: sendMessage('mf_native', JSON.stringify({action, data}))
 */
globalThis.__mf_setup = function (key, userVarsJson, appVersion, os) {
  delete globalThis.__mf_setup;
  var CHANNEL = 'mf_native';
  var state = { key: key, userVars: {}, appVersion: appVersion, os: os, plugin: null, moduleExports: {} };
  try {
    var parsed = typeof userVarsJson === 'string' ? JSON.parse(userVarsJson || '{}') : (userVarsJson || {});
    for (var vk in parsed) if (Object.prototype.hasOwnProperty.call(parsed, vk)) state.userVars[vk] = String(parsed[vk]);
  } catch (e) { state.userVars = {}; }

  function sendNative(action, data) {
    try { sendMessage(CHANNEL, JSON.stringify({ action: action, data: data })); } catch (e) {}
  }

  // ---- UTF-8 / Base64 / hex -------------------------------------------------
  function stringToBytes(input) {
    var out = [], i = 0, c, c2;
    for (i = 0; i < input.length; i++) {
      c = input.charCodeAt(i);
      if (c >= 0xd800 && c <= 0xdbff && i + 1 < input.length) {
        c2 = input.charCodeAt(i + 1);
        if (c2 >= 0xdc00 && c2 <= 0xdfff) { c = 0x10000 + ((c - 0xd800) << 10) + (c2 - 0xdc00); i++; }
      }
      if (c < 0x80) out.push(c);
      else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 63));
      else if (c < 0x10000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
      else out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
    }
    return new Uint8Array(out);
  }
  function bytesToString(bytes) {
    var out = '', i = 0, b;
    while (i < bytes.length) {
      b = bytes[i];
      if (b < 0x80) { out += String.fromCharCode(b); i += 1; }
      else if (b < 0xe0) { out += String.fromCharCode(((b & 31) << 6) | (bytes[i + 1] & 63)); i += 2; }
      else if (b < 0xf0) { out += String.fromCharCode(((b & 15) << 12) | ((bytes[i + 1] & 63) << 6) | (bytes[i + 2] & 63)); i += 3; }
      else {
        var cp = ((b & 7) << 18) | ((bytes[i + 1] & 63) << 12) | ((bytes[i + 2] & 63) << 6) | (bytes[i + 3] & 63);
        cp -= 0x10000; out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 1023)); i += 4;
      }
    }
    return out;
  }
  var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function bytesToBase64(bytes) {
    var out = '', i, b0, b1, b2;
    for (i = 0; i < bytes.length; i += 3) {
      b0 = bytes[i]; b1 = i + 1 < bytes.length ? bytes[i + 1] : 0; b2 = i + 2 < bytes.length ? bytes[i + 2] : 0;
      out += B64.charAt(b0 >> 2) + B64.charAt(((b0 & 3) << 4) | (b1 >> 4));
      out += i + 1 < bytes.length ? B64.charAt(((b1 & 15) << 2) | (b2 >> 6)) : '=';
      out += i + 2 < bytes.length ? B64.charAt(b2 & 63) : '=';
    }
    return out;
  }
  function base64ToBytes(s) {
    var out = [], buf = 0, bits = 0, i, v, ch;
    s = String(s).replace(/[\r\n\s]/g, '');
    for (i = 0; i < s.length; i++) {
      ch = s.charAt(i); if (ch === '=') break;
      v = B64.indexOf(ch); if (v < 0) continue;
      buf = ((buf << 6) | v) & 0xffffff; bits += 6;
      if (bits >= 8) { bits -= 8; out.push((buf >> bits) & 0xff); }
    }
    return new Uint8Array(out);
  }
  function bytesToHex(bytes) {
    var out = '', i, b;
    for (i = 0; i < bytes.length; i++) { b = bytes[i]; out += (b < 16 ? '0' : '') + b.toString(16); }
    return out;
  }
  function hexToBytes(s) {
    s = String(s).replace(/\s/g, '');
    var out = [], i;
    for (i = 0; i + 1 < s.length; i += 2) out.push(parseInt(s.substr(i, 2), 16) & 0xff);
    return new Uint8Array(out);
  }
  function toBytes(data) {
    if (typeof data === 'string') return stringToBytes(data);
    if (data instanceof Uint8Array) return data;
    if (data instanceof ArrayBuffer) return new Uint8Array(data);
    if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
    if (Array.isArray(data)) return new Uint8Array(data);
    throw new Error('data type error: ' + typeof data);
  }

  // ---- MD5/SHA1/SHA256/HMAC ------------------------------------------------
  var MD5_S = (function(){var g=[[7,12,17,22],[5,9,14,20],[4,11,16,23],[6,10,15,21]],t=[];for(var i=0;i<64;i++)t.push(g[Math.floor(i/16)][i%4]);return t;})();
  var MD5_K = [];
  for (var mi = 0; mi < 64; mi++) MD5_K.push(Math.floor(Math.abs(Math.sin(mi + 1)) * 4294967296) | 0);
  function rotl32(x, n) { return ((x << n) | (x >>> (32 - n))) | 0; }
  function md5Bytes(bytes) {
    var len = bytes.length, padded = new Uint8Array((((len + 8) >>> 6) + 1) * 64), i, w, p;
    padded.set(bytes); padded[len] = 0x80;
    var bitLen = len * 8, high = Math.floor(bitLen / 4294967296), low = bitLen >>> 0, tail = padded.length;
    padded[tail-8]=low&255; padded[tail-7]=(low>>>8)&255; padded[tail-6]=(low>>>16)&255; padded[tail-5]=(low>>>24)&255;
    padded[tail-4]=high&255; padded[tail-3]=(high>>>8)&255; padded[tail-2]=(high>>>16)&255; padded[tail-1]=(high>>>24)&255;
    var a0=0x67452301,b0=0xefcdab89,c0=0x98badcfe,d0=0x10325476, off, m, a,b,c,d,f,g,sum,rot,j;
    for (off=0; off<padded.length; off+=64) {
      m = [];
      for (w=0; w<16; w++) { p=off+w*4; m.push(padded[p]|(padded[p+1]<<8)|(padded[p+2]<<16)|(padded[p+3]<<24)); }
      a=a0;b=b0;c=c0;d=d0;
      for (i=0;i<64;i++) {
        if (i<16) { f=(b&c)|(~b&d); g=i; }
        else if (i<32) { f=(d&b)|(~d&c); g=(5*i+1)%16; }
        else if (i<48) { f=b^c^d; g=(3*i+5)%16; }
        else { f=c^(b|~d); g=(7*i)%16; }
        sum=(a+f+MD5_K[i]+m[g])|0; rot=rotl32(sum,MD5_S[i]);
        a=d;d=c;c=b;b=(b+rot)|0;
      }
      a0=(a0+a)|0;b0=(b0+b)|0;c0=(c0+c)|0;d0=(d0+d)|0;
    }
    var words=[a0,b0,c0,d0], hex='';
    for (j=0;j<4;j++) for (i=0;i<4;i++) { var by=(words[j]>>>(i*8))&255; hex+=(by<16?'0':'')+by.toString(16); }
    return hex;
  }
  var SHA256_K = [0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
  function rotr32(x,n){return ((x>>>n)|(x<<(32-n)))|0;}
  function sha256Bytes(bytes) {
    var len=bytes.length, padded=new Uint8Array((((len+8)>>>6)+1)*64), i, p;
    padded.set(bytes); padded[len]=0x80;
    var bitLen=len*8, high=Math.floor(bitLen/4294967296), low=bitLen>>>0, tail=padded.length;
    padded[tail-8]=(high>>>24)&255;padded[tail-7]=(high>>>16)&255;padded[tail-6]=(high>>>8)&255;padded[tail-5]=high&255;
    padded[tail-4]=(low>>>24)&255;padded[tail-3]=(low>>>16)&255;padded[tail-2]=(low>>>8)&255;padded[tail-1]=low&255;
    var h=[0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
    var w=new Array(64), off, t, s0,s1,maj,chh,a,b,c,d,e,f,g,hh,t1,t2;
    for (off=0;off<padded.length;off+=64) {
      for (t=0;t<16;t++){p=off+t*4;w[t]=(padded[p]<<24)|(padded[p+1]<<16)|(padded[p+2]<<8)|padded[p+3];}
      for (t=16;t<64;t++){s0=rotr32(w[t-15],7)^rotr32(w[t-15],18)^(w[t-15]>>>3);s1=rotr32(w[t-2],17)^rotr32(w[t-2],19)^(w[t-2]>>>10);w[t]=(w[t-16]+s0+w[t-7]+s1)|0;}
      a=h[0];b=h[1];c=h[2];d=h[3];e=h[4];f=h[5];g=h[6];hh=h[7];
      for (t=0;t<64;t++){
        s1=rotr32(e,6)^rotr32(e,11)^rotr32(e,25);chh=(e&f)^(~e&g);
        t1=(hh+s1+chh+SHA256_K[t]+w[t])|0;s0=rotr32(a,2)^rotr32(a,13)^rotr32(a,22);maj=(a&b)^(a&c)^(b&c);t2=(s0+maj)|0;
        hh=g;g=f;f=e;e=(d+t1)|0;d=c;c=b;b=a;a=(t1+t2)|0;
      }
      h[0]=(h[0]+a)|0;h[1]=(h[1]+b)|0;h[2]=(h[2]+c)|0;h[3]=(h[3]+d)|0;h[4]=(h[4]+e)|0;h[5]=(h[5]+f)|0;h[6]=(h[6]+g)|0;h[7]=(h[7]+hh)|0;
    }
    var out='';
    for (i=0;i<8;i++) { var v=h[i]>>>0; out+=(v>>>24).toString(16).padStart(2,'0')+((v>>>16)&255).toString(16).padStart(2,'0')+((v>>>8)&255).toString(16).padStart(2,'0')+(v&255).toString(16).padStart(2,'0'); }
    return out;
  }
  function sha1Bytes(bytes) {
    var len=bytes.length, padded=new Uint8Array((((len+8)>>>6)+1)*64), i, p;
    padded.set(bytes); padded[len]=0x80;
    var bitLen=len*8, high=Math.floor(bitLen/4294967296), low=bitLen>>>0, tail=padded.length;
    padded[tail-8]=(high>>>24)&255;padded[tail-7]=(high>>>16)&255;padded[tail-6]=(high>>>8)&255;padded[tail-5]=high&255;
    padded[tail-4]=(low>>>24)&255;padded[tail-3]=(low>>>16)&255;padded[tail-2]=(low>>>8)&255;padded[tail-1]=low&255;
    var h=[0x67452301,0xefcdab89,0x98badcfe,0x10325476,0xc3d2e1f0], w=new Array(80), off, t, a,b,c,d,e,tmp;
    for (off=0;off<padded.length;off+=64) {
      for (t=0;t<16;t++){p=off+t*4;w[t]=(padded[p]<<24)|(padded[p+1]<<16)|(padded[p+2]<<8)|padded[p+3];}
      for (t=16;t<80;t++) w[t]=rotl32(w[t-3]^w[t-8]^w[t-14]^w[t-16],1);
      a=h[0];b=h[1];c=h[2];d=h[3];e=h[4];
      for (t=0;t<80;t++){
        if (t<20) tmp=((b&c)|(~b&d))+0x5a827999;
        else if (t<40) tmp=(b^c^d)+0x6ed9eba1;
        else if (t<60) tmp=((b&c)|(b&d)|(c&d))+0x8f1bbcdc;
        else tmp=(b^c^d)+0xca62c1d6;
        tmp=(rotl32(a,5)+tmp+e+w[t])|0;e=d;d=c;c=rotl32(b,30);b=a;a=tmp;
      }
      h[0]=(h[0]+a)|0;h[1]=(h[1]+b)|0;h[2]=(h[2]+c)|0;h[3]=(h[3]+d)|0;h[4]=(h[4]+e)|0;
    }
    var out='';
    for (i=0;i<5;i++){var v=h[i]>>>0;out+=(v>>>24).toString(16).padStart(2,'0')+((v>>>16)&255).toString(16).padStart(2,'0')+((v>>>8)&255).toString(16).padStart(2,'0')+(v&255).toString(16).padStart(2,'0');}
    return out;
  }
  function hmac(keyBytes, msgBytes, hashFn, blockSize) {
    if (keyBytes.length > blockSize) keyBytes = hexToBytes(hashFn(keyBytes));
    var padded = new Uint8Array(blockSize), i;
    padded.set(keyBytes);
    var inner = new Uint8Array(blockSize + msgBytes.length), ih, outer, i;
    for (i=0;i<blockSize;i++) inner[i]=padded[i]^0x36;
    inner.set(msgBytes, blockSize);
    ih = hexToBytes(hashFn(inner));
    outer = new Uint8Array(blockSize + ih.length);
    for (i=0;i<blockSize;i++) outer[i]=padded[i]^0x5c;
    outer.set(ih, blockSize);
    return hashFn(outer);
  }

  // ---- AES ECB/CBC ----------------------------------------------------------
  function xtime(a){a<<=1;if(a&0x100)a^=0x11b;return a&255;}
  function gmul(a,b){var p=0;for(var i=0;i<8;i++){if(b&1)p^=a;b>>=1;a=xtime(a);}return p&255;}
  function rotl8(x,n){return ((x<<n)|(x>>>(8-n)))&255;}
  var SBOX=(function(){var s=new Uint8Array(256),i,inv,r,base,exp;for(i=0;i<256;i++){inv=0;if(i!==0){r=1;base=i;exp=254;while(exp>0){if(exp&1)r=gmul(r,base);base=gmul(base,base);exp>>=1;}inv=r;}s[i]=(inv^rotl8(inv,1)^rotl8(inv,2)^rotl8(inv,3)^rotl8(inv,4)^0x63)&255;}return s;})();
  var INV_SBOX=(function(){var s=new Uint8Array(256),i;for(i=0;i<256;i++)s[SBOX[i]]=i;return s;})();
  function shiftRows(s){var c=new Uint8Array(s),r,j;for(r=1;r<4;r++)for(j=0;j<4;j++)s[r+4*j]=c[r+4*((j+r)&3)];}
  function invShiftRows(s){var c=new Uint8Array(s),r,j;for(r=1;r<4;r++)for(j=0;j<4;j++)s[r+4*((j+r)&3)]=c[r+4*j];}
  function mixColumn(s,o){var a0=s[o],a1=s[o+1],a2=s[o+2],a3=s[o+3],all=a0^a1^a2^a3;s[o]=a0^all^xtime(a0^a1);s[o+1]=a1^all^xtime(a1^a2);s[o+2]=a2^all^xtime(a2^a3);s[o+3]=a3^all^xtime(a3^a0);}
  function invMixColumn(s,o){var a0=s[o],a1=s[o+1],a2=s[o+2],a3=s[o+3];s[o]=gmul(a0,14)^gmul(a1,11)^gmul(a2,13)^gmul(a3,9);s[o+1]=gmul(a0,9)^gmul(a1,14)^gmul(a2,11)^gmul(a3,13);s[o+2]=gmul(a0,13)^gmul(a1,9)^gmul(a2,14)^gmul(a3,11);s[o+3]=gmul(a0,11)^gmul(a1,13)^gmul(a2,9)^gmul(a3,14);}
  function expandKey(key){
    var nk=key.length/4, rounds=nk+6, w=new Uint8Array(16*(rounds+1)), i, rcon=1, t0,t1,t2,t3,head,k;
    w.set(key);
    for(i=nk;i<4*(rounds+1);i++){
      t0=w[(i-1)*4];t1=w[(i-1)*4+1];t2=w[(i-1)*4+2];t3=w[(i-1)*4+3];
      if(i%nk===0){head=t0;t0=SBOX[t1]^rcon;t1=SBOX[t2];t2=SBOX[t3];t3=SBOX[head];rcon=xtime(rcon);}
      else if(nk>6&&i%nk===4){t0=SBOX[t0];t1=SBOX[t1];t2=SBOX[t2];t3=SBOX[t3];}
      for(k=0;k<4;k++) w[i*4+k]=w[(i-nk)*4+k]^[t0,t1,t2,t3][k];
    }
    return {w:w,rounds:rounds};
  }
  function encBlock(ctx,block){var s=new Uint8Array(block),round,j,i,c,base;for(i=0;i<16;i++)s[i]^=ctx.w[i];for(round=1;round<=ctx.rounds;round++){for(i=0;i<16;i++)s[i]=SBOX[s[i]];shiftRows(s);if(round!==ctx.rounds)for(c=0;c<4;c++)mixColumn(s,c*4);base=round*16;for(j=0;j<16;j++)s[j]^=ctx.w[base+j];}return s;}
  function decBlock(ctx,block){var s=new Uint8Array(block),round,j,i,c,base;base=ctx.rounds*16;for(i=0;i<16;i++)s[i]^=ctx.w[base+i];invShiftRows(s);for(i=0;i<16;i++)s[i]=INV_SBOX[s[i]];for(round=ctx.rounds-1;round>=1;round--){base=round*16;for(j=0;j<16;j++)s[j]^=ctx.w[base+j];for(c=0;c<4;c++)invMixColumn(s,c*4);invShiftRows(s);for(i=0;i<16;i++)s[i]=INV_SBOX[s[i]];}for(i=0;i<16;i++)s[i]^=ctx.w[i];return s;}
  function aesProcess(data,key,iv,mode,decrypt,unpad){
    if(key.length!==16&&key.length!==24&&key.length!==32)throw new Error('invalid AES key length');
    var ctx=expandKey(key),out,i,j,prev,cipher,block,tmp,pad;
    if(!decrypt&&unpad!=='NoPadding'){pad=16-(data.length%16);var padded=new Uint8Array(data.length+pad);padded.set(data);padded.fill(pad,data.length);data=padded;}
    if(data.length%16!==0)throw new Error('data length must be a multiple of 16');
    out=new Uint8Array(data.length);prev=new Uint8Array(iv||16);
    for(i=0;i<data.length;i+=16){
      block=new Uint8Array(16);
      if(!decrypt){
        for(j=0;j<16;j++)block[j]=data[i+j]^(mode==='CBC'?prev[j]:0);
        cipher=encBlock(ctx,block);out.set(cipher,i);
        if(mode==='CBC')prev=cipher;
      } else {
        cipher=new Uint8Array(16);
        for(j=0;j<16;j++)cipher[j]=data[i+j];
        tmp=decBlock(ctx,cipher);
        for(j=0;j<16;j++)block[j]=tmp[j]^(mode==='CBC'?prev[j]:0);
        out.set(block,i);
        if(mode==='CBC')prev=cipher;
      }
    }
    if(decrypt&&unpad!=='NoPadding'){
      pad=out[out.length-1];
      if(pad>0&&pad<=16){for(j=0;j<pad;j++)if(out[out.length-1-j]!==pad)break;if(j===pad)out=out.subarray(0,out.length-pad);}
    }
    return out;
  }

  // ---- WordArray / CryptoJS shim -------------------------------------------
  function WordArray(words, sigBytes) { this.words = words || []; this.sigBytes = sigBytes == null ? this.words.length * 4 : sigBytes; }
  WordArray.create = function (words, sigBytes) { return new WordArray(words ? words.slice() : [], sigBytes); };
  WordArray.random = function (nBytes) { var words=[],i;for(i=0;i<nBytes;i+=4)words.push((Math.random()*4294967296)>>>0);return new WordArray(words,nBytes); };
  WordArray.prototype.toString = function (enc) {
    var bytes=new Uint8Array(this.sigBytes),i,w;
    for(i=0;i<this.sigBytes;i++){w=this.words[i>>>2]||0;bytes[i]=(w>>>((3-(i&3))*8))&255;}
    var e=(enc&&enc._mfEnc)||'hex';
    if(e==='base64')return bytesToBase64(bytes);
    if(e==='utf8')return bytesToString(bytes);
    if(e==='latin1'){var s='';for(i=0;i<bytes.length;i++)s+=String.fromCharCode(bytes[i]);return s;}
    return bytesToHex(bytes);
  };
  function waFromBytes(bytes){var words=[],i;for(i=0;i<bytes.length;i++)words[i>>>2]=(words[i>>>2]||0)|((bytes[i]&255)<<((3-(i&3))*8));return new WordArray(words,bytes.length);}
  function encHelper(name){return {_mfEnc:name,stringify:function(wa){return wa.toString(this);},parse:function(s){if(name==='base64')return waFromBytes(base64ToBytes(s));if(name==='utf8')return waFromBytes(stringToBytes(s));if(name==='latin1'){var b=new Uint8Array(s.length),i;for(i=0;i<s.length;i++)b[i]=s.charCodeAt(i)&255;return waFromBytes(b);}return waFromBytes(hexToBytes(s));}};}
  function toWaKey(x){if(x instanceof WordArray)return x;return waFromBytes(stringToBytes(String(x)));}
  function toWaData(x){if(x instanceof WordArray){var b=new Uint8Array(x.sigBytes),i;for(i=0;i<x.sigBytes;i++)b[i]=(x.words[i>>>2]>>>((3-(i&3))*8))&255;return b;}return x;}
  function hashWa(name,data){var bytes=toBytes(toWaData(data)),hex=name==='md5'?md5Bytes(bytes):name==='sha1'?sha1Bytes(bytes):sha256Bytes(bytes);return waFromBytes(hexToBytes(hex));}
  var CryptoJS = {
    MD5:function(d){return hashWa('md5',d);},
    SHA1:function(d){return hashWa('sha1',d);},
    SHA256:function(d){return hashWa('sha256',d);},
    HmacMD5:function(d,k){return waFromBytes(hexToBytes(hmac(toBytes(toWaData(toWaKey(k))),toBytes(toWaData(d)),md5Bytes,64)));},
    HmacSHA256:function(d,k){return waFromBytes(hexToBytes(hmac(toBytes(toWaData(toWaKey(k))),toBytes(toWaData(d)),sha256Bytes,64)));},
    enc:{Utf8:encHelper('utf8'),Base64:encHelper('base64'),Hex:encHelper('hex'),Latin1:encHelper('latin1')},
    mode:{ECB:{_mfMode:'ECB'},CBC:{_mfMode:'CBC'}},
    pad:{Pkcs7:{_mfPad:'Pkcs7'},NoPadding:{_mfPad:'NoPadding'}},
    lib:{WordArray:WordArray},
    AES:{
      encrypt:function(msg,key,opts){
        opts=opts||{};
        var mode=opts.mode&&opts.mode._mfMode||'CBC';
        var padObj=opts.padding||opts.pad;
        var padName=padObj&&padObj._mfPad||'Pkcs7';
        var keyWa=toWaKey(key),keyBytes=new Uint8Array(keyWa.sigBytes),i;
        for(i=0;i<keyWa.sigBytes;i++)keyBytes[i]=(keyWa.words[i>>>2]>>> ((3-(i&3))*8))&255;
        var ivBytes=new Uint8Array(16);
        if(opts.iv){var ivWa=toWaKey(opts.iv);for(i=0;i<16;i++)ivBytes[i]=(ivWa.words[i>>>2]>>> ((3-(i&3))*8))&255;}
        var plain=toBytes(toWaData(msg)),enc=aesProcess(plain,keyBytes,ivBytes,mode,false,padName);
        var ctWa=waFromBytes(enc);
        return {
          ciphertext:ctWa,key:keyWa,iv:waFromBytes(ivBytes),mode:opts.mode,padding:padObj,pad:padObj,
          toString:function(fmt){
            if(fmt&&fmt._mfEnc)return ctWa.toString(fmt);
            if(fmt&&typeof fmt.stringify==='function')return fmt.stringify(this);
            return bytesToBase64(enc);
          }
        };
      },
      decrypt:function(cipherParams,key,opts){
        opts=opts||{};
        var mode=opts.mode&&opts.mode._mfMode||'CBC';
        var padObj=opts.padding||opts.pad;
        var padName=padObj&&padObj._mfPad||'Pkcs7';
        var ct=cipherParams&&cipherParams.ciphertext?cipherParams.ciphertext:cipherParams;
        if(ct instanceof WordArray){var b=new Uint8Array(ct.sigBytes),i;for(i=0;i<ct.sigBytes;i++)b[i]=(ct.words[i>>>2]>>> ((3-(i&3))*8))&255;ct=b;}
        else if(typeof ct==='string'){ct=base64ToBytes(ct);}
        else ct=toBytes(ct);
        var keyWa=toWaKey(key),kb=new Uint8Array(keyWa.sigBytes),j;
        for(j=0;j<keyWa.sigBytes;j++)kb[j]=(keyWa.words[j>>>2]>>> ((3-(j&3))*8))&255;
        var ivBytes=new Uint8Array(16);
        var ivWa=opts.iv||(cipherParams&&cipherParams.iv);
        if(ivWa){ivWa=toWaKey(ivWa);for(j=0;j<16;j++)ivBytes[j]=(ivWa.words[j>>>2]>>> ((3-(j&3))*8))&255;}
        return waFromBytes(aesProcess(ct,kb,ivBytes,mode,true,padName));
      }
    }
  };

  // ---- qs -------------------------------------------------------------------
  function encodeVal(v,enc){return (enc===false?String(v):encodeURIComponent(String(v)));}
  function qsStringify(obj,opts){
    opts=opts||{};
    var enc=opts.encode!==false, delim=opts.delimiter||'&', arrayFormat=opts.arrayFormat||'indices', out=[];
    function walk(prefix,val){
      if(val===undefined||val===null)return;
      if(Array.isArray(val)){
        for(var i=0;i<val.length;i++){
          var k=arrayFormat==='brackets'?prefix+'[]':arrayFormat==='repeat'?prefix:prefix+'['+i+']';
          walk(k,val[i]);
        }
      } else if(typeof val==='object'&&!(val instanceof WordArray)&&!(typeof URLSearchParams!=='undefined'&&val instanceof URLSearchParams)){
        for(var kk in val)if(Object.prototype.hasOwnProperty.call(val,kk))walk(prefix?prefix+'['+kk+']':kk,val[kk]);
      } else {
        out.push(encodeVal(prefix,enc)+'='+encodeVal(val,enc));
      }
    }
    for(var k in obj)if(Object.prototype.hasOwnProperty.call(obj,k))walk(k,obj[k]);
    return out.join(delim);
  }
  function qsParse(str,opts){
    opts=opts||{};
    var delim=opts.delimiter||'&', res={}, parts=String(str||'').split(delim),i,pair,idx,k,v;
    function decode(s){try{return decodeURIComponent(s.replace(/\+/g,' '));}catch(e){return s;}}
    function setPath(obj,path,val){
      var m=/^([^\[]+)((?:\[[^\]]*\])*)$/.exec(path),base=m[1],rest=m[2],cur=obj,mm,re;
      if(!rest){obj[base]=val;return;}
      if(!(base in obj))obj[base]={};cur=obj[base];
      re=/\[([^\]]*)\]/g;
      while((mm=re.exec(rest))){var key=mm[1]||String(Object.keys(cur).length);if(!(key in cur))cur[key]={} ;if(re.lastIndex===rest.length){cur[key]=val;}else cur=cur[key];}
    }
    for(i=0;i<parts.length;i++){
      pair=parts[i];if(!pair)continue;idx=pair.indexOf('=');
      k=decode(idx>=0?pair.substring(0,idx):pair);v=idx>=0?decode(pair.substring(idx+1)):'';
      setPath(res,k,v);
    }
    return res;
  }

  // ---- big-integer (pure JS limb math; QuickJS builds may omit BigInt) ------
  var BI_BASE = 32768; // 2^15 so base*base = 2^30 fits safely in 32-bit int
  function biTrim(d){while(d.length>1&&d[d.length-1]===0)d.pop();return d;}
  function biCmpAbs(a,b){if(a.length!==b.length)return a.length>b.length?1:-1;for(var i=a.length-1;i>=0;i--){if(a[i]!==b[i])return a[i]>b[i]?1:-1;}return 0;}
  function biAddAbs(a,b){var out=[],c=0,n=Math.max(a.length,b.length),i,s;for(i=0;i<n||c;i++){s=(i<a.length?a[i]:0)+(i<b.length?b[i]:0)+c;out.push(s%BI_BASE);c=Math.floor(s/BI_BASE);}return biTrim(out);}
  function biSubAbs(a,b){var out=[],br=0,i,d;for(i=0;i<a.length;i++){d=a[i]-(i<b.length?b[i]:0)-br;if(d<0){d+=BI_BASE;br=1;}else br=0;out.push(d);}return biTrim(out);}
  function biMulAbs(a,b){var out=new Array(a.length+b.length);var i,j,c,p;for(i=0;i<out.length;i++)out[i]=0;for(i=0;i<a.length;i++){c=0;for(j=0;j<b.length;j++){p=out[i+j]+a[i]*b[j]+c;out[i+j]=p%BI_BASE;c=Math.floor(p/BI_BASE);}out[i+b.length]+=c;}return biTrim(out);}
  function biMulSmall(a,m,add){var out=[],c=add||0,i,p;for(i=0;i<a.length;i++){p=a[i]*m+c;out.push(p%BI_BASE);c=Math.floor(p/BI_BASE);}while(c>0){out.push(c%BI_BASE);c=Math.floor(c/BI_BASE);}return biTrim(out.length?out:[0]);}
  function biDivSmall(a,d){var q=new Array(a.length),rem=0,i,cur;for(i=a.length-1;i>=0;i--){cur=rem*BI_BASE+a[i];q[i]=Math.floor(cur/d);rem=cur%d;}return {q:biTrim(q),r:rem};}
  function biDivModAbs(a,b){
    if(b.length===1&&b[0]===0)throw new Error('Division by zero');
    var cmp=biCmpAbs(a,b);
    if(cmp<0)return {q:[0],r:a.slice()};
    if(cmp===0)return {q:[1],r:[0]};
    if(b.length===1){var s=biDivSmall(a,b[0]);return {q:s.q,r:[s.r]};}
    var q=new Array(a.length),rem=[0],i,lo,hi,mid,prod;
    for(i=0;i<q.length;i++)q[i]=0;
    for(i=a.length-1;i>=0;i--){
      rem.unshift(a[i]);biTrim(rem);
      if(biCmpAbs(rem,b)<0){q[i]=0;continue;}
      lo=1;hi=BI_BASE-1;
      while(lo<hi){mid=(lo+hi+1)>>1;prod=biMulSmall(b,mid,0);if(biCmpAbs(prod,rem)<=0)lo=mid;else hi=mid-1;}
      q[i]=lo;
      rem=biSubAbs(rem,biMulSmall(b,lo,0));
    }
    return {q:biTrim(q),r:biTrim(rem)};
  }
  function biParse(v,radix){
    var neg=false,d=[0];
    if(v instanceof BigIntWrap)return {neg:v.neg,d:v.d.slice()};
    if(typeof v==='number'){
      if(!isFinite(v))throw new Error('Invalid number');
      var iv=v<0?-Math.floor(-v):Math.floor(v);
      if(iv<0){neg=true;iv=-iv;}
      if(iv===0)return {neg:false,d:[0]};
      d=[];while(iv>0){d.push(iv%BI_BASE);iv=Math.floor(iv/BI_BASE);}
      return {neg:neg,d:d};
    }
    var s=String(v==null?0:v).trim();
    if(s.charAt(0)==='-'){neg=true;s=s.substring(1);}else if(s.charAt(0)==='+'){s=s.substring(1);}
    var r=radix||10;
    if(!radix){
      if(/^0x/i.test(s)){r=16;s=s.substring(2);}
      else if(/^0b/i.test(s)){r=2;s=s.substring(2);}
      else if(/^0o/i.test(s)){r=8;s=s.substring(2);}
    } else if(r===16&&/^0x/i.test(s)){s=s.substring(2);}
    if(!s)return {neg:false,d:[0]};
    for(var i=0;i<s.length;i++){
      var dc=parseInt(s.charAt(i),r);
      if(isNaN(dc))throw new Error('Invalid digit: '+s.charAt(i));
      d=biMulSmall(d,r,dc);
    }
    if(d.length===1&&d[0]===0)neg=false;
    return {neg:neg,d:d};
  }
  function biMake(neg,d){var o=Object.create(BigIntWrap.prototype);biTrim(d);o.neg=(d.length===1&&d[0]===0)?false:!!neg;o.d=d;return o;}
  function BigIntWrap(v,radix){
    if(!(this instanceof BigIntWrap))return new BigIntWrap(v,radix);
    var p=biParse(v,radix);this.neg=p.neg;this.d=p.d;
  }
  BigIntWrap.prototype.isZero=function(){return this.d.length===1&&this.d[0]===0;};
  BigIntWrap.prototype.compare=function(o){
    var b=o instanceof BigIntWrap?o:new BigIntWrap(o);
    if(this.neg!==b.neg)return this.neg?-1:1;
    var c=biCmpAbs(this.d,b.d);return this.neg?-c:c;
  };
  BigIntWrap.prototype.equals=function(o){return this.compare(o)===0;};
  BigIntWrap.prototype.greater=function(o){return this.compare(o)>0;};
  BigIntWrap.prototype.lesser=function(o){return this.compare(o)<0;};
  BigIntWrap.prototype.add=function(o){
    var b=o instanceof BigIntWrap?o:new BigIntWrap(o);
    if(this.neg===b.neg)return biMake(this.neg,biAddAbs(this.d,b.d));
    var c=biCmpAbs(this.d,b.d);
    if(c===0)return biMake(false,[0]);
    return c>0?biMake(this.neg,biSubAbs(this.d,b.d)):biMake(b.neg,biSubAbs(b.d,this.d));
  };
  BigIntWrap.prototype.subtract=function(o){var b=o instanceof BigIntWrap?o:new BigIntWrap(o);return this.add(biMake(!b.neg,b.d.slice()));};
  BigIntWrap.prototype.multiply=function(o){var b=o instanceof BigIntWrap?o:new BigIntWrap(o);return biMake(this.neg!==b.neg,biMulAbs(this.d,b.d));};
  BigIntWrap.prototype.divide=function(o){var b=o instanceof BigIntWrap?o:new BigIntWrap(o);var dm=biDivModAbs(this.d,b.d);return biMake(this.neg!==b.neg,dm.q);};
  BigIntWrap.prototype.mod=function(o){var b=o instanceof BigIntWrap?o:new BigIntWrap(o);var dm=biDivModAbs(this.d,b.d);return biMake(this.neg,dm.r);};
  BigIntWrap.prototype.pow=function(o){
    var e=o instanceof BigIntWrap?o:new BigIntWrap(o);
    if(e.neg)throw new Error('negative exponent');
    var res=biMake(false,[1]),base=this,exp=e.d.slice();
    while(!(exp.length===1&&exp[0]===0)){
      if(exp[0]&1)res=res.multiply(base);
      base=base.multiply(base);
      exp=biDivSmall(exp,2).q;
    }
    return res;
  };
  BigIntWrap.prototype.modPow=function(e,m){
    var expObj=e instanceof BigIntWrap?e:new BigIntWrap(e);
    var modObj=m instanceof BigIntWrap?m:new BigIntWrap(m);
    if(expObj.neg)throw new Error('negative exponent');
    var n=modObj.d;if(n.length===1&&n[0]===0)throw new Error('mod by zero');
    var a=biDivModAbs(this.d,n).r;
    if(this.neg&&!(a.length===1&&a[0]===0))a=biSubAbs(n,a);
    var x=[1],exp=expObj.d.slice();
    if(n.length===1&&n[0]===1)return biMake(false,[0]);
    while(!(exp.length===1&&exp[0]===0)){
      if(exp[0]&1)x=biDivModAbs(biMulAbs(x,a),n).r;
      a=biDivModAbs(biMulAbs(a,a),n).r;
      exp=biDivSmall(exp,2).q;
    }
    return biMake(false,x);
  };
  BigIntWrap.prototype.toString=function(radix){
    var r=radix||10;if(r<2||r>36)throw new Error('Invalid radix');
    if(this.isZero())return '0';
    var digits='0123456789abcdefghijklmnopqrstuvwxyz',cur=this.d.slice(),chars=[];
    while(!(cur.length===1&&cur[0]===0)){var dm=biDivSmall(cur,r);chars.push(digits.charAt(dm.r));cur=dm.q;}
    return (this.neg?'-':'')+chars.reverse().join('');
  };
  BigIntWrap.prototype.valueOf=function(){return parseInt(this.toString(10),10);};
  BigIntWrap.zero=biMake(false,[0]);BigIntWrap.one=biMake(false,[1]);

  // ---- he -------------------------------------------------------------------
  var HTML_ENTITIES={amp:'&',lt:'<',gt:'>',quot:'"',apos:"'",nbsp:'\u00a0',copy:'\u00a9',reg:'\u00ae',trade:'\u2122',hellip:'\u2026',mdash:'\u2014',ndash:'\u2013',lsquo:'\u2018',rsquo:'\u2019',ldquo:'\u201c',rdquo:'\u201d',euro:'\u20ac',pound:'\u00a3',yen:'\u00a5',cent:'\u00a2',deg:'\u00b0',plusmn:'\u00b1',times:'\u00d7',divide:'\u00f7'};
  var REVERSE_ENTITIES={};for(var hek in HTML_ENTITIES)REVERSE_ENTITIES[HTML_ENTITIES[hek]]='&'+hek+';';
  var HE={decode:function(s){return String(s).replace(/&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/g,function(m,e){
    if(e.charAt(0)==='#'){var cp=e.charAt(1)==='x'||e.charAt(1)==='X'?parseInt(e.substring(2),16):parseInt(e.substring(1),10);return isNaN(cp)?m:String.fromCodePoint(cp);}
    return HTML_ENTITIES[e]!==undefined?HTML_ENTITIES[e]:m;});},encode:function(s){var out='',i,ch;for(i=0;i<s.length;i++){ch=s.charAt(i);out+=REVERSE_ENTITIES[ch]||ch;}return out;}};

  // ---- dayjs ----------------------------------------------------------------
  function pad2(n){return n<10?'0'+n:String(n);}
  function parseDate(input){
    if(input==null)return new Date();
    if(input instanceof Date)return new Date(input.getTime());
    if(typeof input==='number')return new Date(input);
    return new Date(String(input));
  }
  function Dayjs(input){this._d=parseDate(input);}
  Dayjs.prototype.format=function(fmt){var d=this._d,fmt=fmt||'YYYY-MM-DDTHH:mm:ss.SSSZ';
    return fmt.replace(/YYYY|MM|DD|HH|mm|ss|SSS|ZZ/g,function(m){switch(m){case'YYYY':return String(d.getFullYear());case'MM':return pad2(d.getMonth()+1);case'DD':return pad2(d.getDate());case'HH':return pad2(d.getHours());case'mm':return pad2(d.getMinutes());case'ss':return pad2(d.getSeconds());case'SSS':return String(d.getMilliseconds()).padStart(3,'0');case'ZZ':var o=-d.getTimezoneOffset(),s=o>=0?'+':'-';return s+pad2(Math.floor(Math.abs(o)/60))+':'+pad2(Math.abs(o)%60);}});
  };
  Dayjs.prototype.valueOf=function(){return this._d.getTime();};
  Dayjs.prototype.unix=function(){return Math.floor(this._d.getTime()/1000);};
  Dayjs.prototype.add=function(n,u){var d=new Date(this._d.getTime()),num=Number(n)||0;switch(u){case'year':d.setFullYear(d.getFullYear()+num);break;case'month':d.setMonth(d.getMonth()+num);break;case'week':d.setDate(d.getDate()+num*7);break;case'day':case'date':d.setDate(d.getDate()+num);break;case'hour':d.setHours(d.getHours()+num);break;case'minute':d.setMinutes(d.getMinutes()+num);break;case'second':d.setSeconds(d.getSeconds()+num);break;}return new Dayjs(d);};
  Dayjs.prototype.subtract=function(n,u){return this.add(-Number(n),u);};
  Dayjs.prototype.year=function(){return this._d.getFullYear();};
  Dayjs.prototype.month=function(){return this._d.getMonth();};
  Dayjs.prototype.date=function(){return this._d.getDate();};
  function dayjs(input){return new Dayjs(input);}

  // ---- cheerio: minimal HTML parser + selector ------------------------------
  var VOID_TAGS={area:1,base:1,br:1,col:1,embed:1,hr:1,img:1,input:1,link:1,meta:1,param:1,source:1,track:1,wbr:1};
  function HtmlNode(tag,attrs){this.tagName=String(tag||'').toLowerCase();this.attrs=attrs||{};this.children=[];this.parent=null;this.type='tag';this._text='';}
  Object.defineProperty(HtmlNode.prototype,'firstChild',{get:function(){return this.children.length?this.children[0]:null;}});
  Object.defineProperty(HtmlNode.prototype,'lastChild',{get:function(){return this.children.length?this.children[this.children.length-1]:null;}});
  Object.defineProperty(HtmlNode.prototype,'nextSibling',{get:function(){if(!this.parent)return null;var i=this.parent.children.indexOf(this);return i>=0&&i+1<this.parent.children.length?this.parent.children[i+1]:null;}});
  Object.defineProperty(HtmlNode.prototype,'previousSibling',{get:function(){if(!this.parent)return null;var i=this.parent.children.indexOf(this);return i>0?this.parent.children[i-1]:null;}});
  HtmlNode.prototype.attribs=function(){return this.attrs;};
  function parseAttrs(str){var attrs={},re=/([^\s=/>]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/g,m;while((m=re.exec(str)))attrs[m[1].toLowerCase()]=m[2]!=null?m[2]:m[3]!=null?m[3]:m[4];return attrs;}
  function decodeEntities(s){return HE.decode(s);}
  function parseHtml(html){
    var root=new HtmlNode('root'),stack=[root],i=0,s=String(html==null?'':html),n,c,tagMatch,node,textStart,text;
    while(i<s.length){
      if(s.charAt(i)==='<'){
        if(s.substr(i,4)==='<!--'){var e=s.indexOf('-->',i+4);i=e<0?s.length:e+3;continue;}
        tagMatch=/^<\s*(\/?)\s*([a-zA-Z][\w:-]*)\b([^>]*)>/.exec(s.substring(i));
        if(tagMatch){
          textStart=-1;
          var closing=tagMatch[1]==='/',tag=tagMatch[2].toLowerCase(),attrStr=tagMatch[3]||'';
          if(closing){for(n=stack.length-1;n>0;n--)if(stack[n].tagName===tag){stack.length=n;break;}}
          else{
            node=new HtmlNode(tag,parseAttrs(attrStr));
            stack[stack.length-1].children.push(node);node.parent=stack[stack.length-1];
            if(!VOID_TAGS[tag]&&!/\/\s*$/.test(attrStr))stack.push(node);
          }
          i+=tagMatch[0].length;continue;
        }
        if(/^<\s*!doctype/i.test(s.substring(i))){var de=s.indexOf('>',i);i=de<0?s.length:de+1;continue;}
      }
      textStart=i;
      while(i<s.length&&s.charAt(i)!=='<')i++;
      text=s.substring(textStart,i);
      if(text.trim()){
        var tn={type:'text',_text:decodeEntities(text),parent:stack[stack.length-1]};
        stack[stack.length-1].children.push(tn);
      }
      if(i>=s.length)break;
    }
    return root;
  }
  function nodeText(node){if(!node)return '';if(node.type==='text')return node._text;var out='',i;for(i=0;i<node.children.length;i++)out+=nodeText(node.children[i]);return out;}
  function nodeHtml(node){if(!node)return '';if(node.type==='text')return node._text;var out='<'+node.tagName,c=node.attrs,k;for(k in c)if(Object.prototype.hasOwnProperty.call(c,k))out+=' '+k+'="'+String(c[k]).replace(/&/g,'&amp;').replace(/"/g,'&quot;')+'"';out+='>';for(var i=0;i<node.children.length;i++)out+=nodeHtml(node.children[i]);if(!VOID_TAGS[node.tagName])out+='</'+node.tagName+'>';return out;}
  function matchSimple(node,sel){
    if(!node||node.type!=='tag')return false;
    sel=sel.trim();if(!sel)return false;
    if(sel==='*')return true;
    var pseudo='',pm=/:(first|last|eq\((\d+)\))$/.exec(sel);
    if(pm){pseudo=pm[1];sel=sel.substring(0,pm.index);}
    var ok=true, re=/^([a-zA-Z][\w:-]*)?(?:#([\w-]+))?(?:\.([\w-]+))?(?:\[([\w:-]+)(?:([~*^$]?=)"?([^"\]]*)"?)?\])?/.exec(sel),i,r;
    if(!re||re.index!==0)return false;
    if(re[1]&&node.tagName!==re[1].toLowerCase())ok=false;
    if(re[2]&&node.attrs.id!==re[2])ok=false;
    if(re[3]){r=new RegExp('(^|\\s)'+re[3].replace(/[.*+?^${}()|[\]\\]/g,'\\$&')+'(\\s|$)');if(!r.test(node.attrs['class']||''))ok=false;}
    if(re[4]){
      var av=node.attrs[re[4]];if(av==null)ok=false;
      else if(re[5]==='='&&av!==re[6])ok=false;
      else if(re[5]==='*='&&av.indexOf(re[6])<0)ok=false;
      else if(re[5]==='^='&&av.indexOf(re[6])!==0)ok=false;
      else if(re[5]==='$='&&av.lastIndexOf(re[6])!==av.length-re[6].length)ok=false;
    }
    if(!ok)return false;
    if(pseudo){
      var sibs=node.parent?node.parent.children.filter(function(x){return x.type==='tag';}):[node],idx=sibs.indexOf(node);
      if(pseudo==='first'&&idx!==0)return false;
      if(pseudo==='last'&&idx!==sibs.length-1)return false;
      if(pseudo.indexOf('eq(')===0){var eq=parseInt(pm[2],10);if(idx!==eq)return false;}
    }
    return true;
  }
  function collectNodes(roots){var out=[],i,j;for(i=0;i<roots.length;i++){out.push(roots[i]);for(j=0;j<roots[i].children.length;j++)if(roots[i].children[j].type==='tag')out.push.apply(out,collectNodes([roots[i].children[j]]));}return out;}
  function splitSelectors(sel){var out=[],depth=0,cur='',i,ch;for(i=0;i<sel.length;i++){ch=sel.charAt(i);if(ch==='[')depth++;else if(ch===']')depth--;if(ch===','&&depth===0){out.push(cur);cur='';}else cur+=ch;}out.push(cur);return out;}
  function querySelectorAll(roots,sel){
    var groups=splitSelectors(sel),result=[],i;
    for(i=0;i<groups.length;i++)result.push.apply(result,matchSelector(roots,groups[i]));
    var seen=[],out=[];
    for(i=0;i<result.length;i++)if(seen.indexOf(result[i])<0){seen.push(result[i]);out.push(result[i]);}
    return out;
  }
  function matchSelector(roots,sel){
    sel=sel.trim();if(!sel)return [];
    var parts=sel.split(/\s+>\s+|\s+/),cur=roots.slice(),i,j,k,found;
    for(i=0;i<parts.length;i++){
      found=[];
      for(j=0;j<cur.length;j++){
        if(parts[i]==='>')continue;
        var pool=[];
        if(i>0&&parts[i-1]==='>'){pool=cur[j].children.filter(function(x){return x.type==='tag';});}
        else pool=collectNodes([cur[j]]).filter(function(x){return x!==cur[j];});
        for(k=0;k<pool.length;k++)if(matchSimple(pool[k],parts[i]))found.push(pool[k]);
      }
      cur=found;if(!cur.length)break;
    }
    return cur;
  }
  function Cheerio(nodes,root){this.nodes=nodes||[];this.root=root||null;this.length=this.nodes.length;for(var i=0;i<this.nodes.length;i++)this[i]=this.nodes[i];}
  Cheerio.prototype.find=function(sel){var out=[],i;for(i=0;i<this.nodes.length;i++)out.push.apply(out,querySelectorAll([this.nodes[i]],sel));return new Cheerio(out,this.root);};
  Cheerio.prototype.children=function(sel){var out=[],i,c;for(i=0;i<this.nodes.length;i++){c=this.nodes[i].children.filter(function(x){return x.type==='tag';});if(sel!=null)c=c.filter(function(x){return matchSimple(x,sel);});out.push.apply(out,c);}return new Cheerio(out,this.root);};
  Cheerio.prototype.parent=function(){var out=[],i,p;for(i=0;i<this.nodes.length;i++){p=this.nodes[i].parent;if(p&&p.type==='tag'&&out.indexOf(p)<0)out.push(p);}return new Cheerio(out,this.root);};
  Cheerio.prototype.next=function(){var out=[],i,n;for(i=0;i<this.nodes.length;i++){n=this.nodes[i].nextSibling;if(n&&n.type==='tag')out.push(n);}return new Cheerio(out,this.root);};
  Cheerio.prototype.prev=function(){var out=[],i,n;for(i=0;i<this.nodes.length;i++){n=this.nodes[i].previousSibling;if(n&&n.type==='tag')out.push(n);}return new Cheerio(out,this.root);};
  Cheerio.prototype.eq=function(n){n=Number(n)||0;if(n<0)n+=this.nodes.length;return new Cheerio(n>=0&&n<this.nodes.length?[this.nodes[n]]:[],this.root);};
  Cheerio.prototype.first=function(){return this.eq(0);};
  Cheerio.prototype.last=function(){return this.eq(this.nodes.length-1);};
  Cheerio.prototype.each=function(fn){var i;for(i=0;i<this.nodes.length;i++)if(fn.call(this.nodes[i],i,this.nodes[i])===false)break;return this;};
  Cheerio.prototype.map=function(fn){var out=[],i,v;for(i=0;i<this.nodes.length;i++){v=fn.call(this.nodes[i],i,this.nodes[i]);if(v!=null)out.push(v);}return new Cheerio(out,this.root);};
  Cheerio.prototype.get=function(i){return i==null?this.nodes.slice():this.nodes[Number(i)<0?this.nodes.length+Number(i):Number(i)];};
  Cheerio.prototype.toArray=function(){return this.nodes.slice();};
  Cheerio.prototype.text=function(){var out='',i;for(i=0;i<this.nodes.length;i++)out+=nodeText(this.nodes[i]);return out;};
  Cheerio.prototype.html=function(){var out='',i;if(!this.nodes.length)return this.root?nodeHtml(this.root):'';for(i=0;i<this.nodes.length;i++)out+=nodeHtml(this.nodes[i]);return out;};
  Cheerio.prototype.attr=function(k,v){if(arguments.length>1){for(var i=0;i<this.nodes.length;i++)this.nodes[i].attrs[k]=v;return this;}return this.nodes.length?this.nodes[0].attrs[k]:undefined;};
  Cheerio.prototype.data=function(k){var v=this.attr('data-'+k);if(v==null)return undefined;try{return JSON.parse(v);}catch(e){return v;}};
  Cheerio.prototype.hasClass=function(c){var v=this.attr('class')||'';return new RegExp('(^|\\s)'+c.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')+'(\\s|$)').test(v);};
  function cheerioLoad(html){var root=parseHtml(html);
    function $(selector,context){
      if(selector instanceof Cheerio)return new Cheerio(selector.nodes.slice(),root);
      if(selector&&selector.type)return new Cheerio([selector],root);
      if(typeof selector!=='string')return new Cheerio([],root);
      var bases=context?(context instanceof Cheerio?context.nodes:context.nodes||[context]):[root];
      return new Cheerio(querySelectorAll(bases,selector),root);
    }
    $.html=function(){return nodeHtml(root);};
    $.root=function(){return new Cheerio([root],root);};
    return $;
  }

  // ---- axios ----------------------------------------------------------------
  var pendingHttp={},httpSeq=0;
  globalThis.__mf_http_response=function(k,reqId,ok,payloadJson){
    if(String(k)!==String(state.key))return;
    var entry=pendingHttp[String(reqId)];if(!entry)return;delete pendingHttp[String(reqId)];
    var payload;try{payload=typeof payloadJson==='string'?JSON.parse(payloadJson):payloadJson;}catch(e){payload={error:String(e)};}
    if(ok)entry.resolve(payload);else{var err=new Error(payload&&payload.error||'http error');err.isAxiosError=true;err.response=payload&&payload.response;err.config=entry.config;entry.reject(err);}
  };
  function AxiosError(message,config,response,code){this.message=message;this.name='AxiosError';this.isAxiosError=true;this.config=config;this.response=response;this.code=code;this.stack=new Error(message).stack;}
  AxiosError.prototype=Object.create(Error.prototype);AxiosError.prototype.constructor=AxiosError;
  function AxiosHeaders(obj){this._h={};var k;if(obj){for(k in obj)if(Object.prototype.hasOwnProperty.call(obj,k))this._h[k.toLowerCase()]=String(obj[k]);}}
  AxiosHeaders.prototype.set=function(k,v){this._h[String(k).toLowerCase()]=String(v);return this;};
  AxiosHeaders.prototype.get=function(k){return this._h[String(k).toLowerCase()];};
  AxiosHeaders.prototype.has=function(k){return Object.prototype.hasOwnProperty.call(this._h,String(k).toLowerCase());};
  AxiosHeaders.prototype.delete=function(k){delete this._h[String(k).toLowerCase()];return this;};
  AxiosHeaders.prototype.normalize=function(){return this;};
  AxiosHeaders.prototype.toJSON=function(){return Object.assign({},this._h);};
  function normalizeHeaders(){
    var out={},i,arg,k;
    for(i=0;i<arguments.length;i++){
      arg=arguments[i];if(!arg)continue;
      if(arg instanceof AxiosHeaders)arg=arg._h;
      if(Array.isArray(arg)){var j;for(j=0;j<arg.length;j++){if(Array.isArray(arg[j])&&arg[j].length===2)out[String(arg[j][0]).toLowerCase()]=String(arg[j][1]);}continue;}
      for(k in arg)if(Object.prototype.hasOwnProperty.call(arg,k)){
        if(arg[k]==null)continue;
        var v=Array.isArray(arg[k])?arg[k].map(String).join(', '):String(arg[k]);
        out[k.toLowerCase()]=v;
      }
    }
    return out;
  }
  var HEADER_GROUPS={common:1,get:1,post:1,'delete':1,put:1,patch:1,head:1,options:1};
  function flattenHeaderMap(obj){
    var out={},k;if(!obj)return out;
    if(obj instanceof AxiosHeaders)obj=obj._h;
    if(Array.isArray(obj)){for(var j=0;j<obj.length;j++){if(Array.isArray(obj[j])&&obj[j].length===2&&obj[j][1]!=null)out[String(obj[j][0])]=String(obj[j][1]);}return out;}
    for(k in obj)if(Object.prototype.hasOwnProperty.call(obj,k)){
      if(HEADER_GROUPS[k.toLowerCase()]&&obj[k]&&typeof obj[k]==='object'&&!Array.isArray(obj[k]))continue;
      if(obj[k]==null)continue;
      out[k]=Array.isArray(obj[k])?obj[k].map(String).join(', '):String(obj[k]);
    }
    return out;
  }
  function mergeHeaderMaps(){
    var out={},lowerMap={},i,m,k,lk;
    for(i=0;i<arguments.length;i++){
      m=flattenHeaderMap(arguments[i]);
      for(k in m)if(Object.prototype.hasOwnProperty.call(m,k)){
        lk=k.toLowerCase();
        if(lowerMap[lk]&&lowerMap[lk]!==k)delete out[lowerMap[lk]];
        lowerMap[lk]=k;out[k]=m[k];
      }
    }
    return out;
  }
  function hasHeaderCI(h,name){
    var target=name.toLowerCase(),k;
    for(k in h)if(Object.prototype.hasOwnProperty.call(h,k)&&k.toLowerCase()===target)return true;
    return false;
  }
  function mergeConfig(a,b){
    var out=Object.assign({},a||{},b||{});
    var ah=(a&&a.headers)||{},bh=(b&&b.headers)||{};
    var groups=['common','get','post','delete','put','patch','head','options'],nh={},gi,g;
    for(gi=0;gi<groups.length;gi++){g=groups[gi];nh[g]=mergeHeaderMaps(ah[g],bh[g]);}
    var flat=mergeHeaderMaps(ah,bh);
    for(var fk in flat)if(Object.prototype.hasOwnProperty.call(flat,fk))nh[fk]=flat[fk];
    out.headers=nh;
    return out;
  }
  function defaultConfig(){
    return {headers:{common:{},get:{},post:{},'delete':{},put:{},patch:{},head:{},options:{}},timeout:15000,maxRedirects:5,validateStatus:function(s){return s>=200&&s<300;}};
  }
  function joinUrl(base,url){
    if(!base)return url;
    if(/^https?:\/\//i.test(url))return url;
    return String(base).replace(/\/+$/,'')+'/'+String(url).replace(/^\/+/,'');
  }
  function serializeParams(params,opts){
    if(params==null)return '';
    if(typeof URLSearchParams!=='undefined'&&params instanceof URLSearchParams)return params.toString();
    if(opts&&typeof opts.paramsSerializer==='function')return opts.paramsSerializer(params);
    return qsStringify(params,{arrayFormat:(opts&&opts.arrayFormat)||'indices'});
  }
  function appendQuery(url,qs){if(!qs)return url;return url+(url.indexOf('?')>=0?(/[?&]$/.test(url)?'':'&'):'?')+qs;}
  function createAxios(instanceDefaults){
    var defaults=mergeConfig(defaultConfig(),instanceDefaults||{});
    var interceptors={request:{handlers:[],use:function(okf,errf){this.handlers.push({fulfilled:okf,rejected:errf});return this.handlers.length-1;},eject:function(id){if(this.handlers[id])this.handlers[id]=null;}},response:{handlers:[],use:function(okf,errf){this.handlers.push({fulfilled:okf,rejected:errf});return this.handlers.length-1;},eject:function(id){if(this.handlers[id])this.handlers[id]=null;}}};
    function request(cfg){
      cfg=cfg||{};
      if(typeof cfg==='string')cfg={url:cfg};
      var merged=mergeConfig(defaults,cfg);
      var initMethod=String(merged.method||'get').toLowerCase();
      merged.method=initMethod;
      merged.headers=mergeHeaderMaps(merged.headers.common,merged.headers[initMethod],merged.headers);
      var chain=interceptors.request.handlers.filter(Boolean).slice(),promise=Promise.resolve(merged);
      for(var i=0;i<chain.length;i++)promise=promise.then(chain[i].fulfilled,chain[i].rejected);
      var finalCfg=merged;
      return promise.then(function(c){
        c=c||merged;finalCfg=c;
        var method=String(c.method||'get').toLowerCase();
        var url=joinUrl(c.baseURL,c.url||'');
        var headers=mergeHeaderMaps(c.headers&&c.headers.common,c.headers&&c.headers[method],c.headers);
        var q=serializeParams(c.params,c.paramsSerializer?c:{arrayFormat:c.arrayFormat});
        url=appendQuery(url,q);
        var body=null,bodyBase64=null,data=c.data;
        if(data!=null){
          if(typeof data==='string'){body=data;}
          else if(data instanceof Uint8Array||data instanceof ArrayBuffer){bodyBase64=bytesToBase64(toBytes(data));}
          else if(typeof Buffer!=='undefined'&&Buffer.isBuffer&&Buffer.isBuffer(data)){bodyBase64=data.toString('base64');}
          else if(typeof URLSearchParams!=='undefined'&&data instanceof URLSearchParams){body=data.toString();if(!hasHeaderCI(headers,'content-type'))headers['Content-Type']='application/x-www-form-urlencoded;charset=utf-8';}
          else if(typeof data==='object'){body=JSON.stringify(data);if(!hasHeaderCI(headers,'content-type'))headers['Content-Type']='application/json;charset=utf-8';}
          else body=String(data);
        }
        var reqId=String(++httpSeq)+'_'+String(Math.random()).slice(2);
        var wire={reqId:reqId,url:url,method:method.toUpperCase(),headers:headers,body:body,bodyBase64:bodyBase64,timeoutMs:c.timeout,maxRedirects:c.maxRedirects,responseType:c.responseType||'json'};
        var result=new Promise(function(resolve,reject){pendingHttp[reqId]={resolve:resolve,reject:reject,config:c};sendNative('http',wire);});
        return result;
      }).then(function(payload){
        var response=payload&&payload.response?payload.response:payload||{};
        var status=response.status!=null?response.status:(response.statusCode!=null?response.statusCode:200);
        var rt=finalCfg.responseType||'json',respData;
        var raw=response.bodyBase64!=null?base64ToBytes(response.bodyBase64):bytesToString(toBytes(response.body==null?'':String(response.body)));
        if(rt==='text')respData=typeof raw==='string'?raw:bytesToString(raw);
        else if(rt==='arraybuffer')respData=raw instanceof Uint8Array?raw.buffer:new Uint8Array(raw).buffer;
        else {var text=typeof raw==='string'?raw:bytesToString(raw);try{respData=JSON.parse(text);}catch(e){respData=text;}}
        var resp={data:respData,status:status,statusText:response.statusText||'',headers:response.headers||{},config:finalCfg,request:null};
        var ok=finalCfg.validateStatus?finalCfg.validateStatus(status):status>=200&&status<300;
        var respChain=interceptors.response.handlers.filter(Boolean).slice(),rp=ok?Promise.resolve(resp):Promise.reject(new AxiosError('Request failed with status code '+status,finalCfg,resp,'ERR_BAD_RESPONSE'));
        for(var j=0;j<respChain.length;j++)rp=rp.then(respChain[j].fulfilled,respChain[j].rejected);
        return rp;
      });
    }
    function wrap(method){return function(u,cfg){if(typeof u==='string'&&cfg==null)cfg={};else if(u&&typeof u==='object'&&cfg==null){cfg=u;u=undefined;}return request(Object.assign({},cfg||{},{method:method,url:u}));};}
    function wrapData(method){return function(u,data,cfg){return request(Object.assign({},cfg||{},{method:method,url:u,data:data}));};}
    var api=request;
    api.request=request;api.get=wrap('get');api.head=wrap('head');api.delete=wrap('delete');api.options=wrap('options');
    api.post=wrapData('post');api.put=wrapData('put');api.patch=wrapData('patch');
    api.defaults=defaults;api.interceptors=interceptors;
    api.create=function(d){return createAxios(d);};
    api.isAxiosError=function(e){return !!(e&&e.isAxiosError===true);};
    api.AxiosHeaders=AxiosHeaders;
    api.AxiosError=AxiosError;
    return api;
  }
  var axios=createAxios(defaultConfig());

  // ---- AbortSignal / AbortController + globalThis.fetch ---------------------
  if(typeof globalThis.AbortSignal!=='function'){
    function AbortSig(){this.aborted=false;this.reason=undefined;this._listeners=[];}
    AbortSig.prototype.addEventListener=function(ev,fn){if(ev==='abort'&&typeof fn==='function')this._listeners.push(fn);};
    AbortSig.prototype.removeEventListener=function(ev,fn){var i=this._listeners.indexOf(fn);if(i>=0)this._listeners.splice(i,1);};
    AbortSig.prototype._trigger=function(reason){if(this.aborted)return;this.aborted=true;this.reason=reason||new Error('Aborted');for(var i=0;i<this._listeners.length;i++){try{this._listeners[i]();}catch(e){}}};
    AbortSig.timeout=function(ms){var s=new AbortSig();s._timeoutMs=Number(ms)||15000;return s;};
    AbortSig.abort=function(reason){var s=new AbortSig();s._trigger(reason);return s;};
    globalThis.AbortSignal=AbortSig;
  }
  if(typeof globalThis.AbortController!=='function'){
    globalThis.AbortController=function(){this.signal=new globalThis.AbortSignal();};
    globalThis.AbortController.prototype.abort=function(reason){this.signal._trigger(reason);};
  }
  if(typeof globalThis.fetch!=='function'){
    globalThis.fetch=function(input,init){
      init=init||{};
      var url=typeof input==='string'?input:(input&&input.url?String(input.url):String(input));
      var method=String(init.method||'GET').toUpperCase();
      var hdrs={};
      if(init.headers){
        if(typeof init.headers.forEach==='function'){init.headers.forEach(function(v,k){hdrs[String(k)]=String(v);});}
        else if(Array.isArray(init.headers)){for(var hi=0;hi<init.headers.length;hi++)if(init.headers[hi]&&init.headers[hi].length>=2)hdrs[String(init.headers[hi][0])]=String(init.headers[hi][1]);}
        else if(typeof init.headers==='object'){for(var hk in init.headers)if(Object.prototype.hasOwnProperty.call(init.headers,hk)&&init.headers[hk]!=null)hdrs[hk]=String(init.headers[hk]);}
      }
      var maxRedir=init.redirect==='manual'?0:5;
      var sigTimeout=init.signal&&init.signal._timeoutMs!=null?Number(init.signal._timeoutMs):null;
      var timeoutMs=init.timeout!=null?Number(init.timeout):(sigTimeout!=null?sigTimeout:15000);
      return axios.request({
        url:url,method:method,headers:hdrs,data:init.body,
        timeout:timeoutMs,maxRedirects:maxRedir,responseType:'text',
        validateStatus:function(){return true;}
      }).then(function(res){
        var rawText=typeof res.data==='string'?res.data:(res.data==null?'':JSON.stringify(res.data));
        var hmap={};
        if(res.headers){for(var rk in res.headers)if(Object.prototype.hasOwnProperty.call(res.headers,rk))hmap[rk.toLowerCase()]=Array.isArray(res.headers[rk])?res.headers[rk].join(', '):String(res.headers[rk]);}
        var headersObj={
          get:function(name){var v=hmap[String(name||'').toLowerCase()];return v===undefined?null:v;},
          has:function(name){return Object.prototype.hasOwnProperty.call(hmap,String(name||'').toLowerCase());},
          forEach:function(cb){for(var k in hmap)if(Object.prototype.hasOwnProperty.call(hmap,k))cb(hmap[k],k,headersObj);}
        };
        return {
          ok:res.status>=200&&res.status<300,
          status:res.status,
          statusText:res.statusText||'',
          url:url,
          headers:headersObj,
          text:function(){return Promise.resolve(rawText);},
          json:function(){return Promise.resolve().then(function(){return JSON.parse(rawText);});},
          arrayBuffer:function(){return Promise.resolve(stringToBytes(rawText).buffer);}
        };
      });
    };
  }

  // ---- timers ---------------------------------------------------------------
  var timers=new Map(),timerSeq=0;
  globalThis.__mf_timer_fire=function(k,timerId){
    if(String(k)!==String(state.key))return;
    var t=timers.get(String(timerId));if(!t)return;
    timers.delete(String(timerId));
    try{t.fn.apply(null,t.args);}catch(e){sendNative('log',String(e&&e.stack||e));}
  };
  if(typeof globalThis.setTimeout!=='function'||!globalThis.setTimeout._mf){
    var wrapped=function(fn,ms){var args=Array.prototype.slice.call(arguments,2),id=String(++timerSeq);timers.set(id,{fn:fn,args:args});sendNative('timerSet',{timerId:id,delayMs:Number(ms)||0});return id;};
    wrapped._mf=true;globalThis.setTimeout=wrapped;
    globalThis.clearTimeout=function(id){timers.delete(String(id));sendNative('timerClear',{timerId:String(id)});};
  }
  if(!globalThis.console)globalThis.console={log:function(){},info:function(){},warn:function(){},error:function(){},debug:function(){}};
  if(!globalThis.atob)globalThis.atob=function(s){return bytesToString(base64ToBytes(s));};
  if(!globalThis.btoa)globalThis.btoa=function(s){return bytesToBase64(stringToBytes(s));};
  if(!globalThis.TextEncoder)globalThis.TextEncoder=function(){this.encode=function(s){return stringToBytes(String(s==null?'':s));};};
  if(!globalThis.TextDecoder)globalThis.TextDecoder=function(){this.decode=function(b){return bytesToString(toBytes(b==null?new Uint8Array(0):b));};};
  if(!globalThis.URL||!globalThis.URLSearchParams){
    function USP(init){
      this._p=[];
      var self=this;
      if(init!=null){
        if(typeof init==='string'){var parts=init.replace(/^\?/,'').split('&'),i;for(i=0;i<parts.length;i++){if(!parts[i])continue;var eq=parts[i].indexOf('=');self._p.push([decodeURIComponent((eq>=0?parts[i].substring(0,eq):parts[i]).replace(/\+/g,' ')),decodeURIComponent((eq>=0?parts[i].substring(eq+1):'').replace(/\+/g,' '))]);}}
        else if(init instanceof USP)this._p=init._p.slice();
        else for(var k in init)if(Object.prototype.hasOwnProperty.call(init,k))this._p.push([String(k),String(init[k])]);
      }
    }
    USP.prototype.append=function(k,v){this._p.push([String(k),String(v)]);};
    USP.prototype.set=function(k,v){var replaced=false;this._p=this._p.filter(function(p){if(p[0]===String(k)){replaced=true;return false;}return true;});if(!replaced)this._p.push([String(k),String(v)]);else this._p.push([String(k),String(v)]);};
    USP.prototype.get=function(k){var p=this._p.find(function(x){return x[0]===String(k);});return p?p[1]:null;};
    USP.prototype.getAll=function(k){return this._p.filter(function(x){return x[0]===String(k);}).map(function(x){return x[1];});};
    USP.prototype.has=function(k){return this._p.some(function(x){return x[0]===String(k);});};
    USP.prototype.delete=function(k){this._p=this._p.filter(function(x){return x[0]!==String(k);});};
    USP.prototype.sort=function(){this._p.sort(function(a,b){return a[0]<b[0]?-1:a[0]>b[0]?1:0;});};
    USP.prototype.toString=function(){var parts=[],i;for(i=0;i<this._p.length;i++)parts.push(encodeURIComponent(this._p[i][0])+'='+encodeURIComponent(this._p[i][1]));return parts.join('&');};
    USP.prototype.forEach=function(fn,thisArg){var self=this;this._p.forEach(function(p){fn.call(thisArg,p[1],p[0],self);});};
    Object.defineProperty(USP.prototype,'size',{get:function(){return this._p.length;}});
    function URLShim(input,base){
      input=String(input==null?'':input);
      var m=/^([a-zA-Z][\w+.-]*:)?\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(input);
      if(!m&&base)m=/^([a-zA-Z][\w+.-]*:)?\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(joinUrl(String(base),input));
      if(!m)throw new TypeError('Invalid URL: '+input);
      var scheme=(m[1]||'http:').toLowerCase(),authHost=m[2],at=authHost.lastIndexOf('@'),hostPart=at>=0?authHost.substring(at+1):authHost;
      var colon=hostPart.lastIndexOf(':'),hasPort=colon>=0&&/^\d+$/.test(hostPart.substring(colon+1));
      this.protocol=scheme;this.hostname=hasPort?hostPart.substring(0,colon):hostPart;this.port=hasPort?hostPart.substring(colon+1):'';
      this.host=this.hostname+(this.port?':'+this.port:'');this.pathname=m[3]||'/';this.search=m[4]||'';this.hash=m[5]||'';
      this.searchParams=new USP(this.search);
      var self=this;
      Object.defineProperty(this,'origin',{get:function(){return self.protocol+'//'+self.host;},enumerable:false});
      Object.defineProperty(this,'href',{get:function(){return self.origin+self.pathname+(self.search&&self.search!=='?'?self.search:'')+self.hash;},set:function(v){var u=new URLShim(v);self.protocol=u.protocol;self.host=u.host;self.hostname=u.hostname;self.port=u.port;self.pathname=u.pathname;self.search=u.search;self.hash=u.hash;self.searchParams=u.searchParams;},enumerable:false});
    }
    URLShim.prototype.toString=function(){return this.href;};
    URLShim.prototype.toJSON=function(){return this.href;};
    globalThis.URLSearchParams=USP;globalThis.URL=URLShim;
  }
  if(!globalThis.Buffer){
    function Buf(view){var self=this;Object.setPrototypeOf(self,Buf.prototype);
      Object.defineProperty(self,'_u8',{value:view,writable:true,enumerable:false});
      Object.defineProperty(self,'length',{get:function(){return self._u8.length;},enumerable:false});    }
    Buf.from=function(input,enc){
      enc=enc||'utf8';
      if(typeof input==='string'){
        var e=String(enc).toLowerCase();
        return new Buf(e==='base64'?base64ToBytes(input):e==='hex'?hexToBytes(input):e==='latin1'||e==='binary'?(function(){var b=new Uint8Array(input.length),i;for(i=0;i<input.length;i++)b[i]=input.charCodeAt(i)&255;return b;})():stringToBytes(input));
      }
      if(input instanceof Buf)return new Buf(new Uint8Array(input._u8));
      return new Buf(toBytes(input));
    };
    Buf.alloc=function(n,fill){var b=new Uint8Array(Number(n)||0);if(fill!=null)b.fill(typeof fill==='number'?fill&255:bufFromAny(fill)[0]||0);return new Buf(b);};
    Buf.allocUnsafe=function(n){return Buf.alloc(n);};
    Buf.concat=function(list,total){var arrays=list.map(function(x){return x instanceof Buf?x._u8:toBytes(x);}),len=total==null?arrays.reduce(function(s,a){return s+a.length;},0):total,out=new Uint8Array(len),off=0;arrays.forEach(function(a){out.set(a.subarray(0,Math.min(a.length,len-off)),off);off+=a.length;});return new Buf(out);};
    Buf.isBuffer=function(x){return x instanceof Buf;};
    Buf.byteLength=function(x,enc){return Buf.from(x,enc).length;};
    function bufFromAny(x){return x instanceof Buf?x._u8:toBytes(x);}
    Buf.prototype.toString=function(enc){
      var e=String(enc||'utf8').toLowerCase(),b=this._u8;
      if(e==='base64')return bytesToBase64(b);
      if(e==='hex')return bytesToHex(b);
      if(e==='latin1'||e==='binary'){var s='',i;for(i=0;i<b.length;i++)s+=String.fromCharCode(b[i]);return s;}
      return bytesToString(b);
    };
    Buf.prototype.toJSON=function(){return {type:'Buffer',data:Array.prototype.slice.call(this._u8)};};
    Buf.prototype.slice=function(a,b){return new Buf(this._u8.slice(a,b));};
    Buf.prototype.subarray=function(a,b){return new Buf(this._u8.subarray(a,b));};
    Buf.prototype.values=function(){return this._u8.values();};
    Buf.prototype[Symbol.iterator]=function(){return this._u8[Symbol.iterator]();};
    globalThis.Buffer=Buf;
  }

  // ---- module loader --------------------------------------------------------
  function withDefault(mod){
    if(mod&&(typeof mod==='object'||typeof mod==='function')&&!mod.default){
      try{mod.default=mod;}catch(e){}
    }
    return mod;
  }
  var qsMod=withDefault({stringify:qsStringify,parse:qsParse,escape:function(s){return encodeURIComponent(String(s));},unescape:function(s){try{return decodeURIComponent(String(s));}catch(e){return String(s);}}});
  var cheerioMod=withDefault({load:cheerioLoad});
  withDefault(axios);withDefault(CryptoJS);withDefault(BigIntWrap);withDefault(HE);withDefault(dayjs);
  function requireModule(name){
    switch(name){
      case 'axios':return axios;
      case 'crypto-js':return CryptoJS;
      case 'qs':return qsMod;
      case 'big-integer':return BigIntWrap;
      case 'he':return HE;
      case 'dayjs':return dayjs;
      case 'cheerio':return cheerioMod;
      default:throw new Error('Unsupported module: '+name);
    }
  }

  // ---- safe JSON clone ------------------------------------------------------
  function safeJsonClone(value){
    var seen=[];
    function clone(v,depth){
      if(v===undefined||typeof v==='function'||typeof v==='symbol')return null;
      if(typeof v==='bigint')return v.toString();
      if(v==null||typeof v!=='object')return v;
      if(v instanceof Uint8Array||v instanceof ArrayBuffer||ArrayBuffer.isView(v))return bytesToBase64(toBytes(v));
      if(v instanceof WordArray)return v.toString(CryptoJS.enc.Base64);
      if(depth>20)return '[MaxDepth]';
      var idx=seen.indexOf(v);if(idx>=0)return '[Circular *'+(idx+1)+']';
      seen.push(v);
      var out;
      if(Array.isArray(v)){out=[];for(var i=0;i<v.length;i++)out.push(clone(v[i],depth+1));}
      else {out={};for(var k in v){if(Object.prototype.hasOwnProperty.call(v,k)){var val;try{val=v[k];}catch(e){continue;}out[k]=clone(val,depth+1);}}}
      seen.pop();return out;
    }
    return clone(value,0);
  }

  function formatErr(e){
    if(!e)return 'Unknown error';
    if(typeof e==='string')return e;
    var msg=(e.name?e.name+': ':'')+(e.message!=null?String(e.message):String(e));
    var st=e.stack?String(e.stack):'';
    if(st&&st.indexOf(msg)<0)return msg+'\n'+st;
    return st||msg;
  }

  globalThis.__mf_load=function(k,pluginCode){
    if(String(k)!==String(state.key))return JSON.stringify({ok:false,error:'Invalid key'});
    try{
      var module={exports:{}},exports=module.exports;
      var env={getUserVariables:function(){return Object.assign({},state.userVars);},appVersion:state.appVersion,os:state.os};
      var fn=new Function('require','module','exports','env',String(pluginCode));
      fn.call(module.exports,requireModule,module,exports,env);
      state.plugin=module.exports;state.moduleExports=module.exports;
      var p=state.plugin||{},uv=[];
      if(Array.isArray(p.userVariables)){
        for(var ui=0;ui<p.userVariables.length;ui++){
          var u=p.userVariables[ui];
          if(u&&typeof u==='object'&&u.key)uv.push({key:String(u.key),name:u.name!=null?String(u.name):String(u.key),hint:u.hint!=null?String(u.hint):''});
        }
      }
      var meta={
        platform:p.platform!=null?String(p.platform):'',version:p.version!=null?String(p.version):'',author:p.author!=null?String(p.author):'',
        srcUrl:p.srcUrl!=null?String(p.srcUrl):'',supportedSearchType:Array.isArray(p.supportedSearchType)?p.supportedSearchType.map(String):[],
        defaultSearchType:p.defaultSearchType!=null?String(p.defaultSearchType):'',supportedQualities:Array.isArray(p.supportedQualities)?p.supportedQualities.map(String):[],
        methods:Object.keys(p).filter(function(kk){return typeof p[kk]==='function';}),
        userVariables:uv
      };
      return JSON.stringify({ok:true,meta:meta});
    }catch(e){return JSON.stringify({ok:false,error:formatErr(e)});}
  };

  globalThis.__mf_invoke=function(k,callId,method,argsJson){
    if(String(k)!==String(state.key))return;
    if(!state.plugin)return;
    var args;
    if(Array.isArray(argsJson)){args=argsJson;}
    else if(typeof argsJson==='string'){try{args=JSON.parse(argsJson||'[]');if(!Array.isArray(args))args=[args];}catch(e){args=[];}}
    else{args=[];}
    Promise.resolve().then(function(){
      var f=state.plugin[method];
      if(typeof f!=='function')throw new Error('Unknown method: '+method);
      return f.apply(state.plugin,args);
    }).then(function(val){
      sendNative('callResult',{callId:callId,ok:true,result:safeJsonClone(val===undefined?null:val)});
    }).catch(function(err){
      sendNative('callResult',{callId:callId,ok:false,error:formatErr(err)});
    });
  };
};
