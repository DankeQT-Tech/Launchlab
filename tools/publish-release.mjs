import { execFileSync } from 'node:child_process';
import fs from 'node:fs/promises';
import path from 'node:path';

const ROOT = process.cwd();
const RELEASE_REPO = process.env.LAUNCHLAB_RELEASE_REPO || 'DankeQT-Tech/LaunchLab-release';

function run(cmd, args, options = {}) {
  return execFileSync(cmd, args, {
    cwd: ROOT,
    encoding: 'utf8',
    stdio: options.capture ? ['ignore', 'pipe', 'pipe'] : 'inherit',
  });
}

function repoExists(repo) {
  try {
    run('gh', ['repo', 'view', repo], { capture: true });
    return true;
  } catch {
    return false;
  }
}

function releaseExists(repo, tag) {
  try {
    run('gh', ['release', 'view', tag, '--repo', repo], { capture: true });
    return true;
  } catch {
    return false;
  }
}

function releaseAssetNames(repo, tag) {
  const output = run('gh', ['release', 'view', tag, '--repo', repo, '--json', 'assets'], { capture: true });
  const data = JSON.parse(output);
  return Array.isArray(data.assets) ? data.assets.map((asset) => asset.name).filter(Boolean) : [];
}

async function main() {
  const info = JSON.parse(await fs.readFile(path.join(ROOT, 'info.json'), 'utf8'));
  const version = info.version;
  const tag = `v${version}`;
  const title = `LaunchLab ${version}`;
  const latestZip = path.join(ROOT, 'release', 'LaunchLab.zip');
  const notes = '';

  run('node', ['tools/build-release.mjs']);

  if (!repoExists(RELEASE_REPO)) {
    run('gh', [
      'repo', 'create', RELEASE_REPO,
      '--public',
      '--add-readme',
    ]);
  }

  if (releaseExists(RELEASE_REPO, tag)) {
    run('gh', [
      'release', 'upload', tag,
      latestZip,
      '--repo', RELEASE_REPO,
      '--clobber',
    ]);
    run('gh', [
      'release', 'edit', tag,
      '--repo', RELEASE_REPO,
      '--title', title,
      '--notes', notes,
    ]);
    for (const assetName of releaseAssetNames(RELEASE_REPO, tag)) {
      if (assetName !== 'LaunchLab.zip') {
        run('gh', [
          'release', 'delete-asset', tag,
          assetName,
          '--repo', RELEASE_REPO,
          '--yes',
        ]);
      }
    }
  } else {
    run('gh', [
      'release', 'create', tag,
      latestZip,
      '--repo', RELEASE_REPO,
      '--title', title,
      '--notes', notes,
      '--latest',
    ]);
  }

  console.log(`Release page: https://github.com/${RELEASE_REPO}/releases/latest`);
  console.log(`Direct download: https://github.com/${RELEASE_REPO}/releases/latest/download/LaunchLab.zip`);
}

main().catch((error) => {
  console.error(error instanceof Error ? error.stack : error);
  process.exitCode = 1;
});
