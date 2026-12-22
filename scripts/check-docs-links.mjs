import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// 检查仓库内 Markdown 的图片、文档链接和标题锚点，避免首页与导航再次出现 404。
const root = path.resolve(process.argv[2] ?? path.join(path.dirname(fileURLToPath(import.meta.url)), '..'));
const markdownLink = /!?\[[^\]\n]*\]\(([^)\s]+)(?:\s+"[^"]*")?\)/g;
const githubBlob = /^https:\/\/github\.com\/fufu223\/agent-governance\/blob\/main\/([^#?]+)(?:#(.*))?$/;
const githubRaw = /^https:\/\/raw\.githubusercontent\.com\/fufu223\/agent-governance\/main\/([^#?]+)(?:#(.*))?$/;
const anchorsByFile = new Map();

function readMarkdownFiles() {
  const docsDir = path.join(root, 'docs');
  const docs = fs.readdirSync(docsDir, { withFileTypes: true })
    .filter(entry => entry.isFile() && entry.name.endsWith('.md'))
    .map(entry => path.join('docs', entry.name));
  return ['README.md', 'CONTRIBUTING.md', 'CHANGELOG.md', ...docs];
}

function githubSlug(text) {
  return text.trim()
    .replace(/<[^>]+>/g, '')
    .replace(/[`*_~]/g, '')
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\p{M}\s_-]/gu, '')
    .replace(/\s/g, '-');
}

function headingsFor(file) {
  if (anchorsByFile.has(file)) return anchorsByFile.get(file);
  const counts = new Map();
  const anchors = new Set();
  let inFence = false;
  for (const line of fs.readFileSync(file, 'utf8').split(/\r?\n/)) {
    if (/^\s*(```|~~~)/.test(line)) {
      inFence = !inFence;
      continue;
    }
    const heading = !inFence && /^#{1,6}\s+(.+?)\s*#*\s*$/.exec(line);
    if (!heading) continue;
    const base = githubSlug(heading[1]);
    const count = counts.get(base) ?? 0;
    counts.set(base, count + 1);
    anchors.add(count === 0 ? base : `${base}-${count}`);
  }
  anchorsByFile.set(file, anchors);
  return anchors;
}

const errors = [];
let filesChecked = 0;
let linksChecked = 0;

for (const relativeFile of readMarkdownFiles()) {
  const file = path.join(root, relativeFile);
  if (!fs.existsSync(file)) {
    errors.push(`缺少文档文件：${relativeFile}`);
    continue;
  }
  filesChecked += 1;
  let inFence = false;
  const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/);
  lines.forEach((line, index) => {
    if (/^\s*(```|~~~)/.test(line)) {
      inFence = !inFence;
      return;
    }
    if (inFence) return;
    for (const match of line.matchAll(markdownLink)) {
      const target = match[1];
      if (/^(mailto:|https?:\/\/(?!(?:github\.com\/fufu223\/agent-governance\/blob\/main\/|raw\.githubusercontent\.com\/fufu223\/agent-governance\/main\/)))/i.test(target)) continue;
      linksChecked += 1;
      const where = `${relativeFile}:${index + 1}`;
      let relativeTarget;
      let fragment = null;
      const remote = githubBlob.exec(target) ?? githubRaw.exec(target);
      if (remote) {
        relativeTarget = decodeURIComponent(remote[1]);
        fragment = remote[2] ? decodeURIComponent(remote[2]).toLowerCase() : null;
      } else {
        const hashIndex = target.indexOf('#');
        const pathPart = hashIndex >= 0 ? target.slice(0, hashIndex) : target;
        fragment = hashIndex >= 0 ? decodeURIComponent(target.slice(hashIndex + 1)).toLowerCase() : null;
        let localPath;
        try {
          localPath = decodeURIComponent(pathPart.split('?')[0]);
        } catch {
          errors.push(`${where} 链接编码无效：${target}`);
          continue;
        }
        relativeTarget = path.relative(root, path.resolve(path.dirname(file), localPath)).replaceAll('\\', '/');
      }
      const targetFile = path.resolve(root, relativeTarget);
      const insideRoot = targetFile === root || targetFile.startsWith(root + path.sep);
      if (!insideRoot || relativeTarget.startsWith('..') || !fs.existsSync(targetFile) || !fs.statSync(targetFile).isFile()) {
        errors.push(`${where} 找不到目标：${target}`);
        continue;
      }
      if (fragment && targetFile.toLowerCase().endsWith('.md') && !headingsFor(targetFile).has(fragment)) {
        errors.push(`${where} 找不到文档锚点：${target}`);
      }
    }
  });
}

if (errors.length > 0) {
  for (const error of errors) console.error(`文档链接校验失败：${error}`);
  process.exit(1);
}
process.stderr.write(`文档链接校验通过：${filesChecked} 个文档，${linksChecked} 个本地链接、图片和锚点。\n`);
