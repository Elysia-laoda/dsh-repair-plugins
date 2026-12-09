/** dsh-cot-translation-fallback 的离线单测（不依赖宿主）。 */
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { apply, normalizeConfig, DEFAULTS } from '../lib/index.js'

const SPEC = Object.freeze({
  provider: 'deepseek-account',
  text: 'Hello, world.',
  sourceLanguage: 'auto',
  targetLanguage: 'zh-CN',
  sessionId: 'session-1',
})

/** 翻译错误的最小近似：宿主用 TranslationError.name + code 区分失败。 */
function translationError(code, message = 'failed') {
  const error = new Error(message)
  error.name = 'TranslationError'
  error.code = code
  return error
}

function tempAudit() {
  return join(mkdtempSync(join(tmpdir(), 'cot-fallback-')), 'audit.jsonl')
}

/** 最小 cordis 上下文替身：只管 inject 与 effect。 */
function harness({ translator, llm }) {
  const disposers = []
  let deps
  const ctx = {
    logger: { warn() {}, info() {} },
    inject(required, callback) {
      deps = required
      const child = {
        translator,
        llm,
        effect(fn) {
          const dispose = fn()
          if (typeof dispose === 'function') disposers.push(dispose)
        },
      }
      callback(child)
    },
  }
  return { ctx, deps: () => deps, dispose() { while (disposers.length > 0) disposers.pop()() } }
}

function makeTranslator(convert, extra = {}) {
  const calls = []
  const translator = {
    calls,
    async translate(spec, signal) {
      calls.push({ spec, signal })
      return await convert(spec, signal)
    },
    ...extra,
  }
  return translator
}

function makeLlm({ chunks, fail, capture } = {}) {
  const calls = []
  const defaultChunks = [
    { type: 'block-start', index: 0, blockType: 'text' },
    { type: 'text-delta', index: 0, text: '你好，世界。' },
    { type: 'block-end', index: 0, block: { type: 'text', text: '你好，世界。' } },
    { type: 'finish', reason: { kind: 'stop' } },
  ]
  return {
    calls,
    async prepareCall(call, signal) {
      calls.push({ call, signal })
      if (capture) capture.call = call
      return {
        config: { ...call },
        stream() {
          return (async function* () {
            if (fail) throw fail
            for (const chunk of chunks ?? defaultChunks) yield chunk
          })()
        },
      }
    },
  }
}

function makeStorage() {
  const map = new Map()
  return {
    map,
    async run(id, identity, signal, operation) {
      const key = JSON.stringify([id, identity])
      if (map.has(key)) return map.get(key)
      let seq = 0
      const log = {
        async request() { seq += 1; return seq },
        async result(_seq, text) { map.set(key, text) },
      }
      return await operation(log)
    },
  }
}

function baseConfig(overrides = {}) {
  return { auditFile: tempAudit(), retryPrimaryAfterMs: 0, ...overrides }
}

test('normalizeConfig applies defaults and rejects nonsense', () => {
  const config = normalizeConfig(baseConfig())
  assert.equal(config.provider, DEFAULTS.provider)
  assert.deepEqual(config.primary, ['deepseek-account'])
  assert.equal(config.enabled, true)
  assert.throws(() => normalizeConfig({ primary: [] }), /primary/)
  assert.throws(() => normalizeConfig({ provider: '' }), /provider/)
  assert.throws(() => normalizeConfig({ timeoutMs: -1 }), /timeoutMs/)
})

test('non-primary providers pass through untouched', async () => {
  const translator = makeTranslator(async () => '匿名译文')
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  const text = await translator.translate({ ...SPEC, provider: 'bing' }, undefined)
  assert.equal(text, '匿名译文')
  assert.equal(llm.calls.length, 0)
})

test('primary success keeps the original route', async () => {
  const translator = makeTranslator(async () => '主路由译文')
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  const text = await translator.translate(SPEC, undefined)
  assert.equal(text, '主路由译文')
  assert.equal(llm.calls.length, 0)
})

test('login-state failure falls back to the configured provider', async () => {
  const translator = makeTranslator(async () => { throw translationError('TRANSLATION_UNAVAILABLE') })
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  const text = await translator.translate(SPEC, undefined)
  assert.equal(text, '你好，世界。')
  assert.equal(llm.calls.length, 1)
  assert.equal(llm.calls[0].call.provider, 'ali')
  assert.equal(llm.calls[0].call.model, DEFAULTS.model)
  assert.equal(llm.calls[0].call.reasoningEffort, 'off')
  assert.equal(llm.calls[0].call.maxTokens, DEFAULTS.maxTokens)
})

test('fallback writes a durable result through translator storage', async () => {
  const storage = makeStorage()
  let primaryCalls = 0
  const translator = makeTranslator(async () => { primaryCalls += 1; throw translationError('TRANSLATION_UNAVAILABLE') }, { storage })
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  assert.equal(await translator.translate(SPEC, undefined), '你好，世界。')
  assert.equal(await translator.translate(SPEC, undefined), '你好，世界。')
  assert.equal(storage.map.size, 1)
  // 第二段命中回退缓存：主路由仍被重试（无冷却），但不会再调一次模型。
  assert.equal(primaryCalls, 2)
  assert.equal(llm.calls.length, 1)
})

test('input and storage failures are not rerouted', async () => {
  const translator = makeTranslator(async () => { throw translationError('TRANSLATION_TEXT_LIMIT') })
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  await assert.rejects(translator.translate(SPEC, undefined), { code: 'TRANSLATION_TEXT_LIMIT' })
  assert.equal(llm.calls.length, 0)
})

test('timeouts reroute only when configured', async () => {
  const translator = makeTranslator(async () => { throw translationError('TRANSLATION_TIMEOUT') })
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  await assert.rejects(translator.translate(SPEC, undefined), { code: 'TRANSLATION_TIMEOUT' })
  assert.equal(llm.calls.length, 0)

  const translator2 = makeTranslator(async () => { throw translationError('TRANSLATION_TIMEOUT') })
  const llm2 = makeLlm()
  const h2 = harness({ translator: translator2, llm: llm2 })
  apply(h2.ctx, baseConfig({ fallbackOnTimeout: true }))
  assert.equal(await translator2.translate(SPEC, undefined), '你好，世界。')
  assert.equal(llm2.calls.length, 1)
})

test('forced fallback never touches the primary route', async () => {
  let primaryCalls = 0
  const translator = makeTranslator(async () => { primaryCalls += 1; return '不该出现' })
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig({ forceFallback: true }))
  assert.equal(await translator.translate(SPEC, undefined), '你好，世界。')
  assert.equal(primaryCalls, 0)
  assert.equal(llm.calls.length, 1)
})

test('cooldown skips further primary attempts after one failure', async () => {
  let primaryCalls = 0
  const translator = makeTranslator(async () => { primaryCalls += 1; throw translationError('ACCOUNT_TOKEN_INVALID') })
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig({ retryPrimaryAfterMs: 60_000 }))
  await translator.translate(SPEC, undefined)
  await translator.translate({ ...SPEC, text: 'Second sentence.' }, undefined)
  assert.equal(primaryCalls, 1)
  assert.equal(llm.calls.length, 2)
})

test('non-stop finishes fail the fallback instead of returning partial text', async () => {
  const translator = makeTranslator(async () => { throw translationError('TRANSLATION_REQUEST_FAILED') })
  const llm = makeLlm({ chunks: [
    { type: 'text-delta', index: 0, text: '半句' },
    { type: 'finish', reason: { kind: 'max-tokens' } },
  ] })
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  await assert.rejects(translator.translate(SPEC, undefined), /did not finish normally/)
})

test('reasoning blocks are ignored and text is still returned', async () => {
  const translator = makeTranslator(async () => { throw translationError('TRANSLATION_UNAVAILABLE') })
  const llm = makeLlm({ chunks: [
    { type: 'block-start', index: 0, blockType: 'reasoning' },
    { type: 'reasoning-delta', index: 0, text: '思考中' },
    { type: 'block-end', index: 0, block: { type: 'reasoning', text: '思考中' } },
    { type: 'block-start', index: 1, blockType: 'text' },
    { type: 'text-delta', index: 1, text: '译文' },
    { type: 'block-end', index: 1, block: { type: 'text', text: '译文' } },
    { type: 'finish', reason: { kind: 'stop' } },
  ] })
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  assert.equal(await translator.translate(SPEC, undefined), '译文')
})

test('cancellation is preserved and never rerouted', async () => {
  const controller = new AbortController()
  controller.abort(new Error('caller cancelled'))
  const translator = makeTranslator(async (_spec, signal) => { signal?.throwIfAborted(); throw new Error('unreachable') })
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  await assert.rejects(translator.translate(SPEC, controller.signal), /caller cancelled/)
  assert.equal(llm.calls.length, 0)
})

test('a second activation does not double-wrap the same translator', async () => {
  let primaryCalls = 0
  const translator = makeTranslator(async () => { primaryCalls += 1; throw translationError('TRANSLATION_UNAVAILABLE') })
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig())
  apply(h.ctx, baseConfig())
  assert.equal(await translator.translate(SPEC, undefined), '你好，世界。')
  assert.equal(primaryCalls, 1)
  assert.equal(llm.calls.length, 1)
})

test('the audit trail records activation and fallback outcomes', async () => {
  const auditFile = tempAudit()
  const translator = makeTranslator(async () => { throw translationError('TRANSLATION_UNAVAILABLE') })
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig({ auditFile }))
  await translator.translate(SPEC, undefined)
  const lines = readFileSync(auditFile, 'utf8').trim().split('\n').map((line) => JSON.parse(line))
  const events = lines.map((line) => line.event)
  assert.ok(events.includes('ready'))
  assert.ok(events.includes('fallback'))
  assert.ok(events.includes('fallback-ok'))
  assert.ok(lines.every((line) => line.text === undefined), 'audit must never store source text')
})

test('diagnose mode runs one live translation and records it', async () => {
  const auditFile = tempAudit()
  const translator = makeTranslator(async () => 'diagnosed')
  const llm = makeLlm()
  const h = harness({ translator, llm })
  apply(h.ctx, baseConfig({
    auditFile,
    forceFallback: true,
    diagnose: { text: '诊断文本', sessionId: 'session-1', delayMs: 5 },
  }))
  for (let i = 0; i < 200 && !existsSync(auditFile); i += 1) await new Promise((resolve) => setTimeout(resolve, 20))
  await new Promise((resolve) => setTimeout(resolve, 120))
  const lines = readFileSync(auditFile, 'utf8').trim().split('\n').map((line) => JSON.parse(line))
  const diagnosis = lines.find((line) => line.event === 'diagnose')
  assert.ok(diagnosis, 'diagnose record expected')
  assert.equal(diagnosis.ok, true)
  assert.equal(diagnosis.preview, '你好，世界。')
})
