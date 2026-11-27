import test from 'node:test';
import assert from 'node:assert/strict';
import { apply, mentionsAskTool, effectiveRunTimeout, DEFAULT_MIN_TIMEOUT_MS } from '../lib/index.js';

const MIN = 720_000;

function harness(config = {}) {
  const handlers = new Map();
  const ctx = {
    on(event, handler) { handlers.set(event, handler); },
    provide() {},
    logger: { warn() {}, info() {} },
  };
  apply(ctx, { audit: false, ...config });
  const next = async () => ({ kind: 'allow' });
  return {
    pre: (exec) => handlers.get('tools/pre-execute')(exec, next),
    result: (exec) => handlers.get('tools/result')(exec),
  };
}

const runCode = (code, extra = {}) => ({
  name: 'run_code',
  callId: 'run-1',
  rootCallId: 'run-1',
  arguments: { code, ...extra },
});

const nestedAsk = (rootCallId = 'run-1') => ({
  name: 'ask_user_question',
  callId: 'ask-1',
  rootCallId,
  parent: Symbol('parent'),
  arguments: { questions: [] },
});

const nativeAsk = () => ({
  name: 'ask_user_question',
  callId: 'ask-9',
  rootCallId: 'ask-9',
  arguments: { questions: [] },
});

const CALL = 'await tools.ask_user_question({ questions: [] })';

test('mentionsAskTool 只认调用形状', () => {
  assert.equal(mentionsAskTool(CALL), true);
  assert.equal(mentionsAskTool('ask_user_question({})'), true);
  assert.equal(mentionsAskTool('const n = "ask_user_question"; await tools[n]({})'), true);
  // 散文里的裸词不算：注释、文档、字符串都可能在讲这件事
  assert.equal(mentionsAskTool('// 这里讨论 ask_user_question 的等待预算'), false);
  assert.equal(mentionsAskTool('return "ask_user_question 需要 12 分钟"'), false);
  assert.equal(mentionsAskTool(undefined), false);
});

test('effectiveRunTimeout 缺省取 run_code 默认预算', () => {
  assert.equal(effectiveRunTimeout({}), 120_000);
  assert.equal(effectiveRunTimeout({ timeoutMs: 0 }), 120_000);
  assert.equal(effectiveRunTimeout({ timeoutMs: 720000 }), 720_000);
});

test('run_code 会提问但没写 timeoutMs → 拒绝', async () => {
  const h = harness();
  const decision = await h.pre(runCode(CALL));
  assert.equal(decision.kind, 'deny');
  assert.match(decision.reason, /720000/);
  assert.match(decision.reason, /ask-guard:off/);
  assert.equal(decision.info.code, 'ASK_GUARD_SHORT_BUDGET');
});

test('run_code 会提问但预算不足 12 分钟 → 拒绝', async () => {
  const h = harness();
  const decision = await h.pre(runCode(CALL, { timeoutMs: 600_000 }));
  assert.equal(decision.kind, 'deny');
});

test('run_code 会提问且恰好 12 分钟 → 放行', async () => {
  const h = harness();
  const decision = await h.pre(runCode(CALL, { timeoutMs: MIN }));
  assert.equal(decision.kind, 'allow');
});

test('run_code 不提问 → 默认预算也放行（但仍记录预算）', async () => {
  const h = harness();
  assert.equal((await h.pre(runCode('return 1'))).kind, 'allow');
  assert.equal((await h.pre(nestedAsk('run-1'))).kind, 'deny'); // 120000 < 720000
});

test('散文提到工具名不算调用，不拦', async () => {
  const h = harness();
  const decision = await h.pre(runCode('// ask_user_question 的等待预算 = 12 分钟\nreturn "doc"'));
  assert.equal(decision.kind, 'allow');
});

test('显式标记 ask-guard:off 时放行调用形状', async () => {
  const h = harness();
  const decision = await h.pre(runCode('// ask-guard:off 只是写入示例，不真的问\nif (false) { ' + CALL + ' }\nreturn 1'));
  assert.equal(decision.kind, 'allow');
});

test('嵌套提问：父级预算不足 → 拒绝；收尾后恢复', async () => {
  const h = harness();
  assert.equal((await h.pre(runCode('return 1', { timeoutMs: 300_000 }))).kind, 'allow');
  const denied = await h.pre(nestedAsk('run-1'));
  assert.equal(denied.kind, 'deny');
  assert.match(denied.reason, /300000/);

  h.result({ name: 'run_code', callId: 'run-1', rootCallId: 'run-1', arguments: {} });
  assert.equal((await h.pre(nestedAsk('run-1'))).kind, 'allow');
});

test('嵌套提问：父级预算够 → 放行', async () => {
  const h = harness();
  assert.equal((await h.pre(runCode('return 1', { timeoutMs: MIN }))).kind, 'allow');
  assert.equal((await h.pre(nestedAsk('run-1'))).kind, 'allow');
});

test('原生模式（没有 run_code 父级）的提问不拦', async () => {
  const h = harness();
  assert.equal((await h.pre(nativeAsk())).kind, 'allow');
});

test('run_code 的默认预算可配', async () => {
  const h = harness({ defaultRunTimeoutMs: 900_000 });
  assert.equal((await h.pre(runCode(CALL))).kind, 'allow');
});

test('advise 模式只记录不拦', async () => {
  const h = harness({ mode: 'advise' });
  assert.equal((await h.pre(runCode(CALL))).kind, 'allow');
});

test('阈值与常量一致', () => {
  assert.equal(DEFAULT_MIN_TIMEOUT_MS, MIN);
});
