#!/usr/bin/env node

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const packageRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const packageJson = JSON.parse(fs.readFileSync(path.join(packageRoot, 'package.json'), 'utf8'));
const packageName = packageJson.name;

function pathExists(targetPath) {
  return fs.existsSync(targetPath);
}

function ensureDirectory(directoryPath) {
  fs.mkdirSync(directoryPath, { recursive: true });
}

function writeIfMissing(targetPath, content) {
  if (pathExists(targetPath)) {
    return 'existing';
  }
  ensureDirectory(path.dirname(targetPath));
  fs.writeFileSync(targetPath, content, 'utf8');
  return 'created';
}

function copyIfMissing(sourcePath, targetPath) {
  if (pathExists(targetPath)) {
    return 'existing';
  }
  ensureDirectory(path.dirname(targetPath));
  fs.copyFileSync(sourcePath, targetPath);
  return 'created';
}

function renderTemplate(content, values) {
  let rendered = content;
  for (const [key, value] of Object.entries(values)) {
    rendered = rendered.replaceAll(`{{${key}}}`, value);
  }
  return rendered;
}

function parseArguments(rawArguments) {
  const positional = [];
  const options = {};
  for (let index = 0; index < rawArguments.length; index += 1) {
    const argument = rawArguments[index];
    if (!argument.startsWith('--')) {
      positional.push(argument);
      continue;
    }
    const separator = argument.indexOf('=');
    if (separator > 2) {
      options[argument.slice(2, separator)] = argument.slice(separator + 1);
      continue;
    }
    const key = argument.slice(2);
    const nextArgument = rawArguments[index + 1];
    if (nextArgument && !nextArgument.startsWith('--')) {
      options[key] = nextArgument;
      index += 1;
    }
    else {
      options[key] = true;
    }
  }
  return { positional, options };
}

function resolveTargetRoot(options) {
  return path.resolve(options.target || process.cwd());
}

function resolveFrameworkRoot() {
  const frameworkRoot = path.join(packageRoot, 'framework');
  if (pathExists(path.join(frameworkRoot, 'core', 'VERSION'))) {
    return frameworkRoot;
  }

  const buildScript = path.join(packageRoot, 'scripts', 'build-framework.mjs');
  const buildResult = spawnSync(process.execPath, [buildScript], { cwd: packageRoot, stdio: 'inherit' });
  if (buildResult.error || buildResult.status !== 0 || !pathExists(path.join(frameworkRoot, 'core', 'VERSION'))) {
    throw new Error('治理框架载荷不存在，请重新安装 npm 包或在包源码目录执行 npm run prepare。');
  }
  return frameworkRoot;
}

function readFrameworkVersion(frameworkRoot) {
  return fs.readFileSync(path.join(frameworkRoot, 'core', 'VERSION'), 'utf8').trim();
}

function canonicalPath(targetPath) {
  const resolvedPath = fs.realpathSync.native
    ? fs.realpathSync.native(targetPath)
    : fs.realpathSync(targetPath);
  return path.normalize(resolvedPath).toLowerCase();
}

function getRelativeFrameworkPath(targetRoot, frameworkRoot) {
  const relativePath = path.relative(targetRoot, frameworkRoot).replaceAll(path.sep, '/');
  if (relativePath && !relativePath.startsWith('../') && !path.isAbsolute(relativePath)) {
    return relativePath;
  }

  const packageSegments = packageName.split('/');
  const packageInNodeModules = path.join(targetRoot, 'node_modules', ...packageSegments, 'framework');
  if (pathExists(path.join(packageInNodeModules, 'core', 'VERSION'))) {
    return path.relative(targetRoot, packageInNodeModules).replaceAll(path.sep, '/');
  }

  throw new Error(`当前 CLI 不在目标项目的 node_modules 中。请先执行 npm install --save-dev ${packageName}，再运行 init。`);
}

function buildFrameworkManifest(frameworkPath, version) {
  return [
    '# 治理框架声明。框架由 npm 依赖提供，项目只提交声明和版本锁定。',
    'schema: 1',
    'framework:',
    '  id: agent-governance',
    `  version: "${version}"`,
    '  source:',
    '    type: path',
    `    path: "${frameworkPath}"`,
    '  core_path: core',
    '  skills_path: skills',
    '  templates_path: templates',
    '  lock_path: .agents/framework.lock.yml',
    ''
  ].join('\n');
}

function buildFrameworkLock(version) {
  return [
    '# 治理框架版本锁定文件；不记录本机绝对路径。',
    'schema: 1',
    'framework:',
    '  id: "agent-governance"',
    `  version: "${version}"`,
    `  core_version: "${version}"`,
    ''
  ].join('\n');
}

function updateFirstVersionLine(filePath, version) {
  if (!pathExists(filePath)) {
    return false;
  }
  const content = fs.readFileSync(filePath, 'utf8');
  const updated = content.replace(
    /^(\s+version:\s*)(?:"[^"\r\n]*"|'[^'\r\n]*'|[^\s#]+)(\s*)$/m,
    `$1"${version}"$2`
  );
  if (updated === content) {
    return false;
  }
  fs.writeFileSync(filePath, updated, 'utf8');
  return true;
}

function syncManagedProjectVersion(targetRoot) {
  const frameworkRoot = resolveFrameworkRoot();
  const version = readFrameworkVersion(frameworkRoot);
  const manifestPath = path.join(targetRoot, '.agents', 'framework.yml');
  if (!pathExists(manifestPath)) {
    throw new Error('治理框架清单不存在，请先运行 agent-governance init。');
  }
  const manifest = fs.readFileSync(manifestPath, 'utf8');
  const sourceMatch = manifest.match(/^\s+path:\s*["']?([^"'\r\n]+?)["']?\s*$/m);
  if (!sourceMatch) {
    throw new Error('治理框架清单缺少 framework.source.path。');
  }
  const configuredFrameworkRoot = path.resolve(targetRoot, sourceMatch[1]);
  if (canonicalPath(configuredFrameworkRoot) !== canonicalPath(frameworkRoot)) {
    process.stdout.write('当前项目使用的不是本 npm 包框架，保留项目已有版本声明。\n');
    return version;
  }

  const frameworkChanged = updateFirstVersionLine(manifestPath, version);
  const projectChanged = updateFirstVersionLine(
    path.join(targetRoot, '.agents', 'governance', 'project.yml'),
    version
  );
  if (frameworkChanged || projectChanged) {
    process.stdout.write(`已更新项目治理版本声明：${version}\n`);
  }
  else {
    process.stdout.write(`项目治理版本声明已是最新：${version}\n`);
  }
  return version;
}

function initializeProject(targetRoot, options) {
  if (!pathExists(targetRoot)) {
    throw new Error(`目标目录不存在：${targetRoot}`);
  }

  const frameworkRoot = resolveFrameworkRoot();
  const version = readFrameworkVersion(frameworkRoot);
  const frameworkPath = getRelativeFrameworkPath(targetRoot, frameworkRoot);
  const projectKey = String(options['project-key'] || path.basename(targetRoot)).toLowerCase().replace(/[^a-z0-9-_]+/g, '-');
  const projectName = String(options['project-name'] || path.basename(targetRoot));
  const projectTemplatePath = path.join(packageRoot, 'templates', 'project', 'project.yml');
  const entryTemplatePath = path.join(packageRoot, 'templates', 'project', 'entry.ps1');
  const agentsTemplatePath = path.join(packageRoot, 'templates', 'project', 'AGENTS.md');
  const frameworkTemplates = path.join(frameworkRoot, 'templates');

  const results = [];
  results.push(['.agents/framework.yml', writeIfMissing(
    path.join(targetRoot, '.agents', 'framework.yml'),
    buildFrameworkManifest(frameworkPath, version)
  )]);
  results.push(['.agents/framework.lock.yml', writeIfMissing(
    path.join(targetRoot, '.agents', 'framework.lock.yml'),
    buildFrameworkLock(version)
  )]);

  const projectTemplate = renderTemplate(fs.readFileSync(projectTemplatePath, 'utf8'), {
    FRAMEWORK_VERSION: version,
    PROJECT_KEY: projectKey,
    PROJECT_NAME: projectName
  });
  results.push(['.agents/governance/project.yml', writeIfMissing(
    path.join(targetRoot, '.agents', 'governance', 'project.yml'),
    projectTemplate
  )]);
  results.push(['.agents/governance/entry.ps1', copyIfMissing(
    entryTemplatePath,
    path.join(targetRoot, '.agents', 'governance', 'entry.ps1')
  )]);
  results.push(['AGENTS.md', copyIfMissing(path.join(agentsTemplatePath), path.join(targetRoot, 'AGENTS.md'))]);

  for (const relativeDirectory of [
    '.agents/governance/overrides',
    '.agents/custom/skills',
    '.agents/custom/checks'
  ]) {
    ensureDirectory(path.join(targetRoot, relativeDirectory));
  }

  const docsRoot = path.join(targetRoot, 'docs');
  if (!pathExists(docsRoot)) {
    results.push(['docs/.gitkeep', writeIfMissing(path.join(docsRoot, '.gitkeep'), '')]);
  }

  const gitignorePath = path.join(targetRoot, '.gitignore');
  const recommendedIgnoreEntries = [
    'node_modules/',
    '.agents/governance/project.local.yml',
    '.agents/framework.local.yml'
  ];
  let missingIgnoreEntries = [];
  if (!pathExists(gitignorePath)) {
    results.push(['.gitignore', writeIfMissing(gitignorePath, `${recommendedIgnoreEntries.join('\n')}\n`)]);
  }
  else {
    const gitignoreContent = fs.readFileSync(gitignorePath, 'utf8');
    missingIgnoreEntries = recommendedIgnoreEntries.filter((entry) => {
      const normalized = entry.replace(/\/$/, '');
      return !gitignoreContent.includes(normalized);
    });
  }

  const artifacts = [
    ['.githooks/pre-commit', 'githooks/pre-commit'],
    ['.githooks/commit-msg', 'githooks/commit-msg'],
    ['.gitmessage-cn', 'gitmessage-cn']
  ];
  for (const [targetRelativePath, templateRelativePath] of artifacts) {
    results.push([targetRelativePath, copyIfMissing(
      path.join(frameworkTemplates, templateRelativePath),
      path.join(targetRoot, targetRelativePath)
    )]);
  }

  for (const [relativePath, status] of results) {
    const label = status === 'created' ? '已创建' : '已存在并保留';
    process.stdout.write(`${label}：${relativePath}\n`);
  }
  if (missingIgnoreEntries.length > 0) {
    process.stdout.write(
      `[提示] 检测到现有 .gitignore 缺少以下条目，建议手动追加以避免误提交：\n  ${missingIgnoreEntries.join('\n  ')}\n`
    );
  }
  process.stdout.write(`治理框架版本：${version}\n`);
  return { frameworkRoot, version };
}

function findPowerShell() {
  const candidates = process.env.AGENT_POWERSHELL
    ? [process.env.AGENT_POWERSHELL]
    : process.platform === 'win32'
      ? ['pwsh', 'powershell.exe']
      : ['pwsh', 'powershell'];
  for (const candidate of candidates) {
    const probe = spawnSync(candidate, ['-NoProfile', '-Command', 'exit 0'], { stdio: 'ignore' });
    if (!probe.error && probe.status === 0) {
      return candidate;
    }
  }
  return null;
}

function invokeEntry(targetRoot, commandArguments) {
  const entryPath = path.join(targetRoot, '.agents', 'governance', 'entry.ps1');
  if (!pathExists(entryPath)) {
    throw new Error('项目治理入口不存在，请先运行 agent-governance init。');
  }
  const powershell = findPowerShell();
  if (!powershell) {
    throw new Error('未找到 pwsh 或 powershell.exe，无法调用治理入口。');
  }
  const result = spawnSync(
    powershell,
    ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', entryPath, ...commandArguments],
    { cwd: targetRoot, stdio: 'inherit' }
  );
  if (result.error) {
    throw result.error;
  }
  return result.status ?? 1;
}

function printHelp() {
  process.stdout.write([
    '用法：',
    '  agent-governance init [--target <目录>] [--project-key <key>]',
    '  agent-governance enable [--target <目录>]',
    '  agent-governance doctor [--target <目录>]',
    '  agent-governance framework status|sync [--target <目录>]',
    '  agent-governance sync [--target <目录>]',
    '',
    'init 和 enable 都是幂等的：只创建缺失文件，不覆盖已有项目文件。',
    ''
  ].join('\n'));
}

function main() {
  const { positional, options } = parseArguments(process.argv.slice(2));
  const command = positional[0] || 'help';
  const targetRoot = resolveTargetRoot(options);

  if (command === 'help' || command === '--help' || command === '-h') {
    printHelp();
    return 0;
  }
  if (command === 'version' || command === '--version') {
    process.stdout.write(`${packageJson.version}\n`);
    return 0;
  }
  if (command === 'init') {
    initializeProject(targetRoot, options);
    return 0;
  }
  if (command === 'enable') {
    initializeProject(targetRoot, options);
    return invokeEntry(targetRoot, ['enable']);
  }
  if (command === 'doctor') {
    return invokeEntry(targetRoot, ['doctor']);
  }
  if (command === 'sync') {
    syncManagedProjectVersion(targetRoot);
    return invokeEntry(targetRoot, ['framework', '-Action', 'sync']);
  }
  if (command === 'framework') {
    const action = positional[1] || options.action || 'status';
    if (action === 'sync') {
      syncManagedProjectVersion(targetRoot);
    }
    return invokeEntry(targetRoot, ['framework', '-Action', action]);
  }

  throw new Error(`未知命令：${command}`);
}

try {
  process.exitCode = main();
}
catch (error) {
  process.stderr.write(`治理命令失败：${error.message}\n`);
  process.exitCode = 1;
}
