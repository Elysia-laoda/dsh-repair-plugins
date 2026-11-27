/**
 * dsh-ask-guard — DSH 侧的**提问闸门**。
 *
 * 由来：ask_user_question 本身没有超时参数；在 PTC（run_code）模式下运行时，它能等
 * 多久完全由外层 run_code 的 timeoutMs 决定，而未写 timeoutMs 时拿到的是默认值
 * 120000 ms（2 分钟）。于是"提问要等满 12 分钟"这条硬要求永远落空：用户还没看到
 * 问题，提问就已经被 run_code 的超时取消了。
 *
 * 做法与防删库哨兵（dsh-command-guard）同一套：
 *
 *   run_code 调用（tools/pre-execute）
 *        ├─ 程序里会调用 ask_user_question 且 timeoutMs < 12 分钟 → deny（附改法）
 *        └─ 否则记录 rootCallId → timeoutMs，放行
 *   ask_user_question 调用
 *        ├─ 找到父级 run_code 的预算且 < 12 分钟 → deny（防动态拼名绕过）
 *        └─ 没找到（原生模式，阻塞提问自己会一直等）→ 放行
 *
 * 三条纪律与 command-guard 一致：
 *   - **失败开放**：闸门自己出错一律放行并记 warning，绝不把 agent 卡死；
 *   - **只读不改写**：不猜语义、不改写调用；要调力度改 minTimeoutMs；
 *   - **每次都审计**：allow 也留一行 —— 那是"闸门到底有没有生效"的唯一证据。
 *
 * @module dsh-ask-guard
 */
import { appendFileSync, mkdirSync, readFileSync, renameSync, statSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';

/** 插件身份（cordis.yml 行里显示的名字）。 */
export const name = 'ask-guard';

/** 不声明必需服务：拿不到宿主事件也照样装载。 */
export const inject = [];

/** 提问工具名。 */
export const ASK_TOOL = 'ask_user_question';

/** 12 分钟：提问必须至少能等到这么久。 */
export const DEFAULT_MIN_TIMEOUT_MS = 12 * 60 * 1000;

/** run_code 未写 timeoutMs 时它实际拿到的预算（ptc-runtime 默认值）。 */
export const DEFAULT_RUN_TIMEOUT_MS = 2 * 60 * 1000;

/** 程序里写这个标记表示"这段文本只是提到提问工具，不会真的问"。 */
export const ESCAPE_MARK = 'ask-guard:off';

const MAX_TRACKED_RUNS = 512;
const MAX_AUDIT_BYTES = 4 * 1024 * 1024;
const MAX_EXCERPT = 300;

/**
 * 程序文本里是否出现**调用形状**的提问工具名。
 *
 * 只认三种形状，避免把"文档里提到的名字"当成"要提问"：
 *   - 点号成员：`tools.ask_user_question`（含换成别的接收者）；
 *   - 直接调用：`ask_user_question(`；
 *   - 引号字面量：`"ask_user_question"` / `'ask_user_question'`（`tools[name]` 动态取用）。
 * 彻底拼出来的名字（`['ask','user'].join('_')`）由第二道闸按父级预算兜底。
 */
export function mentionsAskTool(code) {
  if (typeof code !== 'string' || code.length === 0) return false;
  return /(?:\.[ \t]*ask_user_question\b)|(?:ask_user_question[ \t]*\()|(?:["'`]ask_user_question["'`])/.test(code);
}

/** 是否带了显式的"只是提及"标记。 */
export function hasEscapeMark(code) {
  return typeof code === 'string' && code.includes(ESCAPE_MARK);
}

/** 一次 run_code 实际生效的等待预算（与 ptc-runtime 的 clamp 前语义一致）。 */
export function effectiveRunTimeout(args, defaultRunTimeoutMs = DEFAULT_RUN_TIMEOUT_MS) {
  const requested = Number(args?.timeoutMs);
  return Number.isFinite(requested) && requested > 0 ? Math.floor(requested) : defaultRunTimeoutMs;
}

/** 毫秒数的人话形式。 */
export function formatBudget(ms) {
  const minutes = ms / 60_000;
  return String(ms) + ' ms' + (Number.isInteger(minutes) ? '（' + minutes + ' 分钟）' : '');
}

function positiveInt(value, fallback) {
  const parsed = Number(value);
  return Number.isFinite(parsed) && parsed > 0 ? Math.floor(parsed) : fallback;
}

/**
 * 装载闸门。
 * @param ctx - Cordis 上下文（宿主半）。
 * @param config - minTimeoutMs / defaultRunTimeoutMs / codeTools / mode / auditFile / audit。
 */
export function apply(ctx, config = {}) {
  const home = typeof config.dshHome === 'string' && config.dshHome.length > 0
    ? config.dshHome
    : (process.env.DSH_HOME && process.env.DSH_HOME.trim().length > 0 ? process.env.DSH_HOME.trim() : join(homedir(), '.dsh'));
  const minTimeoutMs = positiveInt(config.minTimeoutMs, DEFAULT_MIN_TIMEOUT_MS);
  const defaultRunTimeoutMs = positiveInt(config.defaultRunTimeoutMs, DEFAULT_RUN_TIMEOUT_MS);
  const codeTools = new Set(
    Array.isArray(config.codeTools) && config.codeTools.length > 0
      ? config.codeTools.map((entry) => String(entry))
      : ['run_code'],
  );
  const askTool = typeof config.askTool === 'string' && config.askTool.length > 0 ? config.askTool : ASK_TOOL;
  const mode = config.mode === 'advise' ? 'advise' : 'enforce';
  const auditPath = resolve(
    typeof config.auditFile === 'string' && config.auditFile.length > 0
      ? config.auditFile
      : join(home, 'logs', 'ask-guard.jsonl'),
  );

  const stats = { seen: 0, allow: 0, warn: 0, block: 0, escapes: 0, lastAt: 0 };
  /** rootCallId → { timeoutMs, at }，标记"这次运行里提问能等多久"。 */
  const runs = new Map();

  const warn = (where, error) => {
    try { ctx.logger?.warn?.('ask-guard: ' + where + ' failed: ' + String(error)); } catch { /* logger 不可用也不能抛 */ }
  };

  let auditReady = false;
  function ensureAuditDir() {
    if (auditReady) return true;
    try { mkdirSync(dirname(auditPath), { recursive: true }); auditReady = true; } catch { /* 写不进去就跳过审计 */ }
    return auditReady;
  }

  function rotateIfNeeded() {
    try {
      if (statSync(auditPath).size <= MAX_AUDIT_BYTES) return;
      try { renameSync(auditPath, auditPath + '.1'); } catch { /* 改名失败就继续往原文件写 */ }
    } catch { /* 文件还不存在 */ }
  }

  function audit(record) {
    if (config.audit === false) return;
    try {
      if (!ensureAuditDir()) return;
      rotateIfNeeded();
      appendFileSync(auditPath, JSON.stringify({ at: new Date().toISOString(), ...record }) + '\n', 'utf8');
    } catch (error) {
      warn('audit write', error);
    }
  }

  function rememberRun(key, timeoutMs) {
    if (key === undefined) return;
    runs.set(key, { timeoutMs, at: Date.now() });
    while (runs.size > MAX_TRACKED_RUNS) {
      const oldest = runs.keys().next();
      if (oldest.done) break;
      runs.delete(oldest.value);
    }
  }

  function denyRunCode(timeoutMs) {
    return {
      kind: 'deny',
      reason: 'ask-guard：这段程序会调用 ask_user_question，但本次 run_code 的等待预算只有 '
        + formatBudget(timeoutMs) + '，不足 12 分钟（' + formatBudget(minTimeoutMs) + '）。'
        + '提问会在用户作答之前被 run_code 的超时掐断。'
        + '请把这次调用改成 run_code({ code: ..., timeoutMs: ' + minTimeoutMs + ' }) 再重试，其余内容不用改。'
        + '（如果这段程序只是写入/引用上述文本、并不真的提问，在程序里加一行 // ' + ESCAPE_MARK + ' 即可放行。）',
      info: { name: 'ask-guard', code: 'ASK_GUARD_SHORT_BUDGET' },
    };
  }

  function denyNestedAsk(timeoutMs) {
    return {
      kind: 'deny',
      reason: 'ask-guard：这次 ask_user_question 跑在一次 timeoutMs = '
        + formatBudget(timeoutMs) + ' 的 run_code 里，撑不到 12 分钟就会被掐断。'
        + '把外层 run_code 的 timeoutMs 设为 ' + minTimeoutMs + '（12 分钟）后重试。',
      info: { name: 'ask-guard', code: 'ASK_GUARD_SHORT_BUDGET' },
    };
  }

  async function preExecute(exec, next) {
    try {
      const tool = String(exec?.name ?? '');
      const rootKey = exec?.rootCallId ?? exec?.callId;

      if (codeTools.has(tool)) {
        stats.seen += 1;
        stats.lastAt = Date.now();
        const args = exec?.arguments ?? {};
        const source = typeof args.code === 'string' ? args.code : (typeof args.script === 'string' ? args.script : '');
        const timeoutMs = effectiveRunTimeout(args, defaultRunTimeoutMs);
        const mentions = mentionsAskTool(source);

        if (mentions && timeoutMs < minTimeoutMs) {
          if (hasEscapeMark(source)) {
            stats.allow += 1;
            stats.escapes += 1;
            audit({ tool, verdict: 'allow', rule: 'escape', timeoutMs, minTimeoutMs });
            return next();
          }
          stats.block += 1;
          audit({ tool, verdict: mode === 'advise' ? 'warn' : 'deny', rule: 'run-code-budget', timeoutMs, minTimeoutMs, excerpt: source.slice(0, MAX_EXCERPT) });
          return mode === 'enforce' ? denyRunCode(timeoutMs) : next();
        }

        rememberRun(rootKey, timeoutMs);
        stats.allow += 1;
        audit({ tool, verdict: 'allow', rule: mentions ? 'budget-ok' : 'no-ask', timeoutMs, minTimeoutMs });
        return next();
      }

      if (tool === askTool) {
        stats.seen += 1;
        stats.lastAt = Date.now();
        const record = runs.get(rootKey);
        if (record !== undefined && record.timeoutMs < minTimeoutMs) {
          stats.block += 1;
          audit({ tool, verdict: mode === 'advise' ? 'warn' : 'deny', rule: 'nested-budget', timeoutMs: record.timeoutMs, minTimeoutMs });
          return mode === 'enforce' ? denyNestedAsk(record.timeoutMs) : next();
        }
        stats.allow += 1;
        audit({ tool, verdict: 'allow', rule: record === undefined ? 'native' : 'nested-ok', timeoutMs: record?.timeoutMs ?? null, minTimeoutMs });
        return next();
      }

      return next();
    } catch (error) {
      warn('pre-execute', error);
      return next();
    }
  }

  function onResult(exec) {
    try {
      const tool = String(exec?.name ?? '');
      if (!codeTools.has(tool)) return;
      // 只有顶层 code 调用结束才回收；嵌套调用带着 parent token，不能按 rootCallId 误删。
      if (exec?.parent !== undefined) return;
      runs.delete(exec?.callId ?? exec?.rootCallId);
    } catch { /* ignore */ }
  }

  ctx.on('tools/pre-execute', preExecute);
  ctx.on('tools/result', onResult);

  const service = {
    /** 闸门当前状态（排查"到底装没装上"）。 */
    status: () => ({
      active: true,
      mode,
      minTimeoutMs,
      defaultRunTimeoutMs,
      askTool,
      codeTools: [...codeTools],
      auditPath,
      trackedRuns: runs.size,
      stats: { ...stats },
    }),
    /** 纯判定入口：给测试、"先问一句会怎样"用；不执行、不审计。 */
    evaluate: ({ tool, arguments: args, parentTimeoutMs } = {}) => {
      const toolName = String(tool ?? '');
      if (codeTools.has(toolName)) {
        const source = typeof args?.code === 'string' ? args.code : (typeof args?.script === 'string' ? args.script : '');
        const timeoutMs = effectiveRunTimeout(args, defaultRunTimeoutMs);
        if (mentionsAskTool(source) && timeoutMs < minTimeoutMs && !hasEscapeMark(source)) {
          return { verdict: 'deny', rule: 'run-code-budget', timeoutMs };
        }
        return { verdict: 'allow', rule: 'ok', timeoutMs };
      }
      if (toolName === askTool) {
        if (parentTimeoutMs !== undefined && parentTimeoutMs < minTimeoutMs) {
          return { verdict: 'deny', rule: 'nested-budget', timeoutMs: parentTimeoutMs };
        }
        return { verdict: 'allow', rule: 'ok', timeoutMs: parentTimeoutMs ?? null };
      }
      return { verdict: 'allow', rule: 'other', timeoutMs: null };
    },
    /** 读审计尾部（排查"闸门到底生效没有"）。 */
    tail: (lines = 20) => {
      try {
        const text = readFileSync(auditPath, 'utf8').trimEnd();
        const all = text.length === 0 ? [] : text.split('\n');
        return all.slice(-Math.max(1, lines)).map((line) => { try { return JSON.parse(line); } catch { return { raw: line }; } });
      } catch { return []; }
    },
    auditPath: () => auditPath,
  };

  try { ctx.provide('askGuard', service); } catch (error) { warn('provide', error); }

  // 加载说明：写一行 info，方便在日志里确认闸门活着。
  try { ctx.logger?.info?.('ask-guard: 已接管 tools/pre-execute（提问预算下限 ' + minTimeoutMs + ' ms，审计 ' + auditPath + '）'); } catch { /* ignore */ }
}

/** 便于测试直接引用。 */
export const META = { MAX_TRACKED_RUNS, MAX_AUDIT_BYTES, MAX_EXCERPT };
