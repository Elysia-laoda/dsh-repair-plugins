/**
 * e2e 驱动：在真 cordis 容器里用**真 waterfall** 派发 tools/pre-execute，
 * 验证闸门确实挂在宿主执行工具的同一路上（而不是只在单测里成立）。
 */
export const name = 'ag-e2e-driver';
export const inject = [];

function log(line) {
  process.stderr.write('[e2e] ' + line + '\n');
}

export function apply(ctx) {
  const holdMs = Number(process.env.AG_E2E_HOLD_MS || 8000);
  ctx.on('agent/pre-step', async (_payload, next) => {
    log('holding pre-step ' + holdMs + 'ms');
    await new Promise((resolve) => setTimeout(resolve, holdMs));
    return next();
  });

  ctx.inject(['askGuard'], (inner) => {
    const guard = inner.askGuard;
    log('askGuard service found');
    void (async () => {
      try {
        const status = guard.status();
        log((status.minTimeoutMs === 720000 ? 'PASS' : 'FAIL') + ' 预算下限=' + status.minTimeoutMs);

        const dispatch = (exec) => ctx.waterfall(ctx, 'tools/pre-execute', exec, async () => ({ kind: 'allow' }));

        const bad = await dispatch({ name: 'run_code', callId: 'e2e-bad', rootCallId: 'e2e-bad', arguments: { code: 'await tools.ask_user_question({ questions: [] })' } });
        log((bad && bad.kind === 'deny' ? 'PASS' : 'FAIL') + ' 缺 timeoutMs 的提问程序 -> ' + (bad && bad.kind) + ' / ' + String((bad && bad.reason) || '').slice(0, 40));

        const short = await dispatch({ name: 'run_code', callId: 'e2e-short', rootCallId: 'e2e-short', arguments: { code: 'return 1' } });
        log((short && short.kind === 'allow' ? 'PASS' : 'FAIL') + ' 普通短程序放行 -> ' + (short && short.kind));

        const nested = await dispatch({ name: 'ask_user_question', callId: 'e2e-ask-1', rootCallId: 'e2e-short', parent: Symbol('parent'), arguments: { questions: [] } });
        log((nested && nested.kind === 'deny' ? 'PASS' : 'FAIL') + ' 短 run_code 里的提问被拦 -> ' + (nested && nested.kind));

        const long = await dispatch({ name: 'run_code', callId: 'e2e-long', rootCallId: 'e2e-long', arguments: { code: 'return 1', timeoutMs: 720000 } });
        log((long && long.kind === 'allow' ? 'PASS' : 'FAIL') + ' 12 分钟预算放行 -> ' + (long && long.kind));

        const nestedOk = await dispatch({ name: 'ask_user_question', callId: 'e2e-ask-2', rootCallId: 'e2e-long', parent: Symbol('parent'), arguments: { questions: [] } });
        log((nestedOk && nestedOk.kind === 'allow' ? 'PASS' : 'FAIL') + ' 12 分钟预算里的提问放行 -> ' + (nestedOk && nestedOk.kind));

        const native = await dispatch({ name: 'ask_user_question', callId: 'e2e-ask-3', rootCallId: 'e2e-ask-3', arguments: { questions: [] } });
        log((native && native.kind === 'allow' ? 'PASS' : 'FAIL') + ' 原生模式提问放行 -> ' + (native && native.kind));

        const lines = guard.tail(10);
        log((lines.some((row) => row.verdict === 'deny' || row.verdict === 'warn') ? 'PASS' : 'FAIL') + ' 审计有拦截记录 rows=' + lines.length);
        log((lines.some((row) => row.verdict === 'allow') ? 'PASS' : 'FAIL') + ' 审计也有放行记录');
        log('DONE');
      } catch (error) {
        log('FAIL driver threw: ' + String((error && error.stack) || error));
      }
    })();
  });
}
