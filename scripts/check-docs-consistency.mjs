#!/usr/bin/env node
/**
 * 文档一致性校验：已清退的插件不能在清单里被当成"已装/建议装"。
 *
 * 用法：node scripts/check-docs-consistency.mjs
 * 退出码：0 = 通过；1 = 有问题（逐条列出）。
 *
 * 判定比逐行更粗一档：**按块**决定是否豁免。
 *   - 一个表格若其前置说明（标题/引导行，向上找 6 行内）含退役标记，整块豁免
 *   - 「必装」「推荐扩展」小节里、无退役说明的表格行 → 违规 R1
 *   - 其它位置提到这些包，且整块无退役说明 → 违规 R2
 *   - 同一行命中多个别名（如 dsh-live-canvas 是 @goodandready/... 的子串）只报最长的那个
 */
import fs from 'node:fs';
import path from 'node:path';

const ROOT = path.resolve(import.meta.dirname, '..');
const DOCS = [
  path.join(ROOT, 'docs', 'dsh-new-machine-plugins.md'),
  path.join(ROOT, 'docs', 'dsh-plugin-recheck-list.md'),
];

// 2026-12-06 清退的插件与 MCP（长名在前，命中即止）
const RETIRED = [
  '@goodandready/dsh-live-canvas',
  '@nanmicoder/dsh-agent-teams',
  '@sunjuntao/dsh-prompt-library',
  'mcp-logisim-classic-lab',
  'dsh-univer-office',
  'dsh-config-manager',
];

const RETIRED_MARK = /已清退|清退|已移除|移除|已卸载|卸载|不装|存档|复现失败|不再需要|不再接|默认不接|未安装|剔除/;
const STRICT_SECTION = /^##\s*(1\.|2\.)\s/;

const problems = [];
let refs = 0;

for (const file of DOCS) {
  const rel = path.relative(ROOT, file);
  const lines = fs.readFileSync(file, 'utf8').split('\n');

  // 预先标记每一行：所在小节 + 是否处在一个"退役说明块"里
  const sectionAt = new Array(lines.length).fill('');
  const exempt = new Array(lines.length).fill(false);
  let section = '';
  let blockRetired = false;
  let inTable = false;

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const isBlank = line.trim() === '';
    const isHeading = /^#{2,4}\s/.test(line);
    const isTableRow = line.trim().startsWith('|');

    if (/^##\s/.test(line)) {
      section = line;
      blockRetired = RETIRED_MARK.test(line);
      inTable = false;
      sectionAt[i] = section;
      exempt[i] = true;
      continue;
    }

    if (isHeading) {
      blockRetired = RETIRED_MARK.test(line);
      inTable = false;
      sectionAt[i] = section;
      exempt[i] = true;
      continue;
    }

    if (!isTableRow && !isBlank) {
      // 表格外的说明文字：更新块状态
      if (RETIRED_MARK.test(line)) blockRetired = true;
      inTable = false;
    }

    if (isTableRow) inTable = true;

    sectionAt[i] = section;
    exempt[i] = blockRetired || !inTable;
  }

  const seenOnLine = new Set();
  lines.forEach((line, i) => {
    seenOnLine.clear();
    for (const name of RETIRED) {
      if (!line.includes(name)) continue;
      // 长名优先：若已命中更长的别名，跳过这条子串
      if ([...seenOnLine].some((s) => s.includes(name) && s !== name)) continue;
      seenOnLine.add(name);
      refs++;

      if (exempt[i]) continue;
      // 行内自带退役说明（如「已于 2026-12-06 移除」）也算合格
      if (RETIRED_MARK.test(line)) continue;

      const where = sectionAt[i] ? sectionAt[i].replace(/^##\s*/, '') : '(文首)';
      problems.push(
        `${rel}:${i + 1} 在「${where}」的安装语境里仍出现 ${name}（无退役说明） → ${line.trim().slice(0, 100)}`,
      );

      if (STRICT_SECTION.test(sectionAt[i]) && line.trim().startsWith('|')) {
        problems.push(`${rel}:${i + 1} ↑ 位于必装/推荐扩展表格，等于建议新机安装`);
      }
    }
  });
}

if (problems.length) {
  console.error(`✗ 文档一致性：${problems.length} 处问题（共检查 ${refs} 处引用）`);
  for (const p of problems) console.error('  - ' + p);
  process.exit(1);
}
console.log(`✓ 文档一致性通过（检查 ${refs} 处引用，${RETIRED.length} 个已清退标识）`);