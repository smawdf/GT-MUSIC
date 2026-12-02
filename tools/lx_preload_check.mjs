// LX preload 自检：把 assets/lx/lx-preload.js 塞进 node 的 vm，
// 用 node:crypto 当参照，验证 md5 / base64 / AES / RSA 与「脚本契约」两条链路。
// 用法：node tools/lx_preload_check.mjs
import { readFileSync } from 'node:fs'
import { createHash, randomBytes, generateKeyPairSync, publicEncrypt, constants, createCipheriv } from 'node:crypto'
import vm from 'node:vm'

const source = readFileSync(new URL('../assets/lx/lx-preload.js', import.meta.url), 'utf8')
const KEY = 'gt-listen-test-key'

/** 建一个沙箱：sendMessage 收到的消息都推进 inbox。 */
function makeSandbox() {
  const inbox = []
  const ctx = vm.createContext({
    console: { log() {}, warn() {}, error() {} },
    setTimeout,
    clearTimeout,
    sendMessage: (channel, payload) => inbox.push({ channel, message: JSON.parse(payload) }),
    Promise,
    Map,
    Math,
    JSON,
    Object,
    Array,
    ArrayBuffer,
    Uint8Array,
    BigInt,
  })
  vm.runInContext(source, ctx, { filename: 'lx-preload.js' })
  vm.runInContext(
    'lx_setup(' +
      [KEY, 'script-id', '测试源', '自检用', '1.0.0', 'gt', 'https://example.com', 'raw'].map((v) => JSON.stringify(v)).join(',') +
      ')',
    ctx
  )
  const evalIn = (code) => vm.runInContext(code, ctx)
  return { inbox, evalIn, ctx }
}

const tick = () => new Promise((resolve) => setImmediate(resolve))

let failed = 0
function check(name, actual, expected) {
  const ok = actual === expected
  if (!ok) failed++
  console.log((ok ? 'ok   ' : 'FAIL ') + name + (ok ? '' : '\n  actual  : ' + actual + '\n  expected: ' + expected))
}

// ---- md5 ----
{
  const { evalIn } = makeSandbox()
  check('md5(abc)', evalIn("lx.utils.crypto.md5('abc')"), createHash('md5').update('abc').digest('hex'))
  const text = '晴天-周杰伦 128k'
  check(
    'md5(中文) 与 LX 同口径（先 encodeURIComponent）',
    evalIn('lx.utils.crypto.md5(' + JSON.stringify(text) + ')'),
    createHash('md5').update(encodeURIComponent(text)).digest('hex')
  )
  check(
    'md5(空串)',
    evalIn("lx.utils.crypto.md5('')"),
    createHash('md5').update('').digest('hex')
  )
  const long = 'x'.repeat(1000)
  check(
    'md5(1000 字节)',
    evalIn('lx.utils.crypto.md5(' + JSON.stringify(long) + ')'),
    createHash('md5').update(encodeURIComponent(long)).digest('hex')
  )
}

// ---- base64 / buffer ----
{
  const { evalIn } = makeSandbox()
  const samples = ['', 'f', 'fo', 'foo', '你好世界', 'a\u{1F600}b']
  for (const sample of samples) {
    check(
      'base64(' + JSON.stringify(sample) + ')',
      evalIn("lx.utils.buffer.bufToString(lx.utils.buffer.from(" + JSON.stringify(sample) + ", 'utf8'), 'base64')"),
      Buffer.from(sample, 'utf8').toString('base64')
    )
  }
  check(
    'base64 解码回原串',
    evalIn("lx.utils.buffer.bufToString(lx.utils.buffer.from('5L2g5aW9', 'base64'), 'utf8')"),
    '你好'
  )
  check(
    'hex 往返',
    evalIn("lx.utils.buffer.bufToString(lx.utils.buffer.from('deadbeef', 'hex'), 'base64')"),
    Buffer.from('deadbeef', 'hex').toString('base64')
  )
}

// ---- AES ----
{
  const { evalIn } = makeSandbox()
  const key = randomBytes(16)
  const iv = randomBytes(16)
  const message = 'musicId=1234&quality=flac'
  const expected = (() => {
    const cipher = createCipheriv('aes-128-cbc', key, iv)
    return Buffer.concat([cipher.update(message, 'utf8'), cipher.final()]).toString('hex')
  })()
  const actual = evalIn(
    "lx.utils.buffer.bufToString(lx.utils.crypto.aesEncrypt(lx.utils.buffer.from(" +
      JSON.stringify(message) +
      ", 'utf8'), 'aes-128-cbc', lx.utils.buffer.from('" +
      key.toString('base64') +
      "', 'base64'), lx.utils.buffer.from('" +
      iv.toString('base64') +
      "', 'base64')), 'hex')"
  )
  check('aes-128-cbc + PKCS7', actual, expected)

  // 空串也要走一整块 padding
  const emptyExpected = (() => {
    const cipher = createCipheriv('aes-128-cbc', key, iv)
    return Buffer.concat([cipher.update(''), cipher.final()]).toString('hex')
  })()
  const emptyActual = evalIn(
    "lx.utils.buffer.bufToString(lx.utils.crypto.aesEncrypt(lx.utils.buffer.from('', 'utf8'), 'aes-128-cbc', lx.utils.buffer.from('" +
      key.toString('base64') +
      "', 'base64'), lx.utils.buffer.from('" +
      iv.toString('base64') +
      "', 'base64')), 'hex')"
  )
  check('aes-128-cbc 空明文', emptyActual, emptyExpected)

  const block = randomBytes(16)
  const ecbExpected = (() => {
    const cipher = createCipheriv('aes-128-ecb', key, null)
    cipher.setAutoPadding(false)
    return Buffer.concat([cipher.update(block), cipher.final()]).toString('hex')
  })()
  const ecbActual = evalIn(
    "lx.utils.buffer.bufToString(lx.utils.crypto.aesEncrypt(lx.utils.buffer.from('" +
      block.toString('base64') +
      "', 'base64'), 'aes-128-ecb', lx.utils.buffer.from('" +
      key.toString('base64') +
      "', 'base64'), ''), 'hex')"
  )
  check('aes-128-ecb + NoPadding', ecbActual, ecbExpected)
}

// ---- RSA ----
{
  const { evalIn } = makeSandbox()
  const { publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 })
  const pem = publicKey.export({ type: 'spki', format: 'pem' })
  const size = 256
  const input = Buffer.concat([Buffer.from([0x00, 0x01]), Buffer.alloc(size - 34, 0xff), Buffer.from([0x00]), randomBytes(31)])
  const expected = publicEncrypt({ key: pem, padding: constants.RSA_NO_PADDING }, input).toString('hex')
  const actual = evalIn(
    "lx.utils.buffer.bufToString(lx.utils.crypto.rsaEncrypt(lx.utils.buffer.from('" +
      input.toString('base64') +
      "', 'base64'), " +
      JSON.stringify(pem) +
      "), 'hex')"
  )
  check('rsa-2048 NoPadding', actual, expected)
}

// ---- 脚本契约：request -> 脚本 -> response ----
{
  const sandbox = makeSandbox()
  const { evalIn, inbox } = sandbox
  evalIn(
    [
      "lx.on('request', ({ source, action, info }) => {",
      "  if (source !== 'wy' || action !== 'musicUrl') throw new Error('bad dispatch')",
      '  return new Promise((resolve, reject) => {',
      '    lx.request(',
      "      'https://example.com/api?q=' + encodeURIComponent(lx.utils.crypto.md5(info.musicId)),",
      '      { timeout: 5000, headers: { a: 1 } },',
      '      (err, resp) => {',
      '        if (err) return reject(err)',
      '        resolve(JSON.parse(resp.body).url)',
      '      }',
      '    )',
      '  })',
      '})',
    ].join('\n')
  )

  evalIn(
    "__lx_native__('" +
      KEY +
      "', 'request', JSON.stringify(" +
      JSON.stringify({
        requestKey: 'r1',
        source: 'wy',
        action: 'musicUrl',
        info: { type: 'flac', musicId: '186016' },
      }) +
      '))'
  )
  const outgoing = inbox.find((m) => m.message.action === 'request')
  const expectedUrl =
    'https://example.com/api?q=' + createHash('md5').update(encodeURIComponent('186016')).digest('hex')
  check('脚本发出的 HTTP 请求带着 md5 签名', outgoing?.message.data.url, expectedUrl)
  check('请求头透传', JSON.stringify(outgoing?.message.data.options.headers), JSON.stringify({ a: 1 }))
  check('method 归一化成小写 get', outgoing?.message.data.options.method, 'get')

  // Dart 侧回包
  evalIn(
    "__lx_native__('" +
      KEY +
      "', 'response', JSON.stringify(" +
      JSON.stringify({
        requestKey: outgoing.message.data.requestKey,
        error: null,
        response: { statusCode: 200, statusMessage: 'OK', headers: {}, body: '{"url":"https://cdn.test/a.flac"}' },
      }) +
      '))'
  )
  await tick()
  await tick()
  const answer = inbox.filter((m) => m.message.action === 'response').pop()
  check('脚本返回值被规范化成 musicUrl 结果', answer?.message.data.result?.data?.url, 'https://cdn.test/a.flac')
  check('结果带 type', answer?.message.data.result?.data?.type, 'flac')
  check('结果 status', answer?.message.data.status, true)
}

// ---- 脚本契约：失败路径与 inited ----
{
  const sandbox = makeSandbox()
  const { evalIn, inbox } = sandbox
  evalIn("lx.on('request', () => { throw new Error('脚本炸了') })")
  evalIn(
    "__lx_native__('" +
      KEY +
      "', 'request', JSON.stringify(" +
      JSON.stringify({ requestKey: 'r2', source: 'wy', action: 'musicUrl', info: { type: '128k' } }) +
      '))'
  )
  await tick()
  const answer = inbox.filter((m) => m.message.action === 'response').pop()
  check('脚本抛错要回报 errorMessage', answer?.message.data.errorMessage, '脚本炸了')
  check('脚本抛错 status=false', answer?.message.data.status, false)

  evalIn(
    "lx.send('inited', { sources: { wy: { type: 'music', actions: ['musicUrl', 'lyric'], qualitys: ['128k', 'flac', 'master', 'vip'] } } })"
  )
  await tick()
  const init = inbox.find((m) => m.message.action === 'init')
  check('inited 过滤掉平台不支持的音质档', JSON.stringify(init?.message.data.info.sources.wy.qualitys), JSON.stringify(['128k', 'flac', 'master']))
  check('inited 过滤掉平台不支持的 action', JSON.stringify(init?.message.data.info.sources.wy.actions), JSON.stringify(['musicUrl']))
}

// ---- 沙箱加固 ----
{
  const { evalIn } = makeSandbox()
  check('eval 被封禁', evalIn('(function(){ try { eval("1") } catch (e) { return e.message } })()'), 'eval is not available')
  check('lx 被冻结', evalIn('Object.isFrozen(lx)'), true)
  check('lx.version 与 LX 一致', evalIn('lx.version'), '2.0.0')
}

console.log(failed === 0 ? '\n全部通过' : '\n失败 ' + failed + ' 项')
process.exit(failed === 0 ? 0 : 1)
