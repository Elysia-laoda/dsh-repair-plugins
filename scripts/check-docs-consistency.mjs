#!/usr/bin/env node
/**
 * 文档禁令校验：清单文档里**不许出现**任何"不装的插件"的名字。
 *
 * 用户口径（2026-12-06，两次强调）：不装的插件直接不写，不要提及。
 * 所以规则是硬禁令 —— 出现即违规，不区分语境（没有"已移除"的豁免）。
 *
 * 用法：node scripts/check-docs-consistency.mjs
 * 退出码：0 = 通过；1 = 违规（逐条列出）
 *
 * 新清退一个插件就往 BANNED 里加一行；这是唯一真源。
 */
import fs from 'node:fs';
import path from 'node:path';

const ROOT = path.resolve(import.meta.dirname, '..');

// 已卸载 / 不装的插件与 MCP：文档里一个字都不该出现
const BANNED = [
  'dsh-univer-office',
  '@goodandready/dsh-live-canvas',
  'dsh-live-canvas',
  '@nanmicoder/dsh-agent-teams',
  'dsh-agent-teams',
  '@sunjuntao/dsh-prompt-library',
  'dsh-config-manager',
  'mcp-logisim-classic-lab',
  'dsh-win32',
  'dsh-memory-eternal',
  'dsh-vision-bridge',
];

// 文档里允许出现这些名字的地方：说明为什么"不装"的对比语境也算提及 → 一律不允许
const DOCS_DIR = path.join(ROOT, 'docs');

const problems = [];
let scanned = 0;

for (const name of fs.readdirSync(DOCS_DIR)) {
  if (!name.endsWith('.md')) continue;
  const file = path.join(DOCS_DIR, name);
  const lines = fs.readFileSync(file, 'utf8').split('\n');
  scanned += lines.length;

  lines.forEach((line, i) => {
    for (const banned of BANNED) {
      if (!line.includes(banned)) continue;
      problems.push(`${name}:${i + 1} 出现「${banned}」→ ${line.trim().slice(0, 110)}`);
    }
  });
}

if (problems.length) {
  console.error(`✗ 文档里仍提到 ${problems.length} 处不装的插件（扫了 ${scanned} 行）`);
  for (const p of problems) console.error('  - ' + p);
  console.error('\n处理：删掉该行/该表，或改写成不点名的通用表述。');
  process.exit(1);
}
console.log(`✓ 通过：${scanned} 行文档里没有出现任何不装的插件名（禁 ${BANNED.length} 个标识）`);