import { createHash } from 'node:crypto';
import { createWriteStream } from 'node:fs';
import fs from 'node:fs/promises';
import path from 'node:path';

import archiver from 'archiver';
import CleanCSS from 'clean-css';
import { minify as minifyHtml } from 'html-minifier-terser';
import luaminImport from 'luamin';
import { minify as minifyJs } from 'terser';

const ROOT = process.cwd();
const RELEASE_DIR = path.join(ROOT, 'release');
const STAGE_DIR = path.join(RELEASE_DIR, '_stage');
const SOURCE_ENTRIES = ['info.json', 'LICENSE', 'lua', 'scripts', 'ui'];

const luamin = luaminImport?.minify
  ? luaminImport
  : luaminImport?.default?.minify
    ? luaminImport.default
    : null;

if (!luamin || typeof luamin.minify !== 'function') {
  throw new Error('luamin is not available');
}

async function ensureCleanDir(dirPath) {
  await fs.rm(dirPath, { recursive: true, force: true });
  await fs.mkdir(dirPath, { recursive: true });
}

async function copyEntry(sourceRel, stageRel = sourceRel) {
  const sourceAbs = path.join(ROOT, sourceRel);
  const targetAbs = path.join(STAGE_DIR, stageRel);
  const stat = await fs.stat(sourceAbs);
  if (stat.isDirectory()) {
    await fs.mkdir(targetAbs, { recursive: true });
    const entries = await fs.readdir(sourceAbs, { withFileTypes: true });
    for (const entry of entries) {
      await copyEntry(path.join(sourceRel, entry.name), path.join(stageRel, entry.name));
    }
    return;
  }

  await fs.mkdir(path.dirname(targetAbs), { recursive: true });
  const ext = path.extname(sourceAbs).toLowerCase();
  if (['.lua', '.js', '.css', '.html', '.json'].includes(ext)) {
    const input = await fs.readFile(sourceAbs, 'utf8');
    const output = await transformTextFile(ext, input, sourceRel);
    await fs.writeFile(targetAbs, output, 'utf8');
  } else {
    await fs.copyFile(sourceAbs, targetAbs);
  }
}

function minifyStylesheet(input, sourceRel, contextLabel = sourceRel) {
  const result = new CleanCSS({ level: 1 }).minify(input);
  if (result.errors.length) {
    throw new Error(`clean-css failed for ${contextLabel}: ${result.errors.join('; ')}`);
  }
  return result.styles;
}

async function minifyHtmlPreservingInlineStyles(input, sourceRel) {
  const styleBlocksMinified = input.replace(/<style\b([^>]*)>([\s\S]*?)<\/style>/gi, (match, attrs, css) => {
    const minifiedCss = minifyStylesheet(css, sourceRel, `stylesheet block in ${sourceRel}`);
    return `<style${attrs}>${minifiedCss}</style>`;
  });

  return minifyHtml(styleBlocksMinified, {
    caseSensitive: true,
    collapseWhitespace: false,
    continueOnParseError: true,
    keepClosingSlash: true,
    minifyCSS: false,
    removeAttributeQuotes: false,
    removeComments: true,
  });
}

async function transformTextFile(ext, input, sourceRel) {
  switch (ext) {
    case '.lua':
      return luamin.minify(input);
    case '.js': {
      const result = await minifyJs(input, {
        compress: false,
        mangle: false,
        format: {
          comments: false,
          beautify: false,
          semicolons: true,
        },
      });
      if (!result.code) {
        throw new Error(`terser returned no output for ${sourceRel}`);
      }
      return result.code;
    }
    case '.css': {
      return minifyStylesheet(input, sourceRel);
    }
    case '.html':
      return minifyHtmlPreservingInlineStyles(input, sourceRel);
    case '.json':
      return JSON.stringify(JSON.parse(input));
    default:
      return input;
  }
}

async function zipDirectory(sourceDir, zipPath) {
  await fs.rm(zipPath, { force: true });
  await new Promise((resolve, reject) => {
    const output = createWriteStream(zipPath);
    const archive = archiver('zip', { zlib: { level: 9 } });

    output.on('close', resolve);
    output.on('error', reject);
    archive.on('error', reject);

    archive.pipe(output);
    archive.directory(sourceDir, false);
    archive.finalize();
  });
}

async function sha256(filePath) {
  const buffer = await fs.readFile(filePath);
  return createHash('sha256').update(buffer).digest('hex');
}

async function main() {
  const info = JSON.parse(await fs.readFile(path.join(ROOT, 'info.json'), 'utf8'));
  const version = info.version;
  const versionedName = `LaunchLab-v${version}.zip`;
  const latestName = 'LaunchLab.zip';
  const versionedZip = path.join(RELEASE_DIR, versionedName);
  const latestZip = path.join(RELEASE_DIR, latestName);
  const checksumsPath = path.join(RELEASE_DIR, 'SHA256SUMS.txt');

  await fs.mkdir(RELEASE_DIR, { recursive: true });
  await ensureCleanDir(STAGE_DIR);

  for (const entry of SOURCE_ENTRIES) {
    await copyEntry(entry);
  }

  await zipDirectory(STAGE_DIR, versionedZip);
  await fs.copyFile(versionedZip, latestZip);

  const versionedHash = await sha256(versionedZip);
  const latestHash = await sha256(latestZip);
  await fs.writeFile(
    checksumsPath,
    `${versionedHash}  ${path.basename(versionedZip)}\n${latestHash}  ${path.basename(latestZip)}\n`,
    'utf8'
  );

  console.log(`Built ${path.relative(ROOT, versionedZip)}`);
  console.log(`Built ${path.relative(ROOT, latestZip)}`);
  console.log(`Built ${path.relative(ROOT, checksumsPath)}`);
}

main().catch((error) => {
  console.error(error instanceof Error ? error.stack : error);
  process.exitCode = 1;
});
