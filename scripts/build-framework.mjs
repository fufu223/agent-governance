import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// 独立仓库直接维护 framework/，打包前校验载荷，不再依赖上级业务仓库。
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const required = [
  'framework/core/VERSION',
  'framework/core/governance/agent.ps1',
  'framework/core/policy.defaults.yml',
  'framework/framework.yml',
  'framework/templates/githooks/pre-commit',
  'framework/templates/githooks/commit-msg',
  'framework/templates/gitmessage-cn',
  'templates/project/AGENTS.md',
  'templates/project/project.yml',
  'templates/project/entry.ps1'
];
for (const name of required) {
  if (!fs.existsSync(path.join(root, name))) throw new Error(`治理框架载荷缺失：${name}`);
}
const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
const version = fs.readFileSync(path.join(root, 'framework/core/VERSION'), 'utf8').trim();
const manifest = fs.readFileSync(path.join(root, 'framework/framework.yml'), 'utf8');
if (version !== pkg.version || !manifest.includes(`version: "${version}"`)) {
  throw new Error('package.json、framework/core/VERSION 和 framework/framework.yml 版本必须一致。');
}
const skills = fs.readdirSync(path.join(root, 'framework/skills'), { withFileTypes: true }).filter(item => item.isDirectory());
if (skills.length === 0) throw new Error('治理框架技能目录为空。');
for (const skill of skills) {
  if (!fs.existsSync(path.join(root, 'framework/skills', skill.name, 'SKILL.md'))) {
    throw new Error(`技能入口缺失：${skill.name}/SKILL.md`);
  }
}
process.stderr.write(`治理框架校验通过：${version}，${skills.length} 个技能。\n`);
