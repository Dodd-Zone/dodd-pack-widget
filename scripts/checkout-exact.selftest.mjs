// A fresh checkout of this repo must be byte-identical to the committed tree, on every OS and for
// every line-ending setting a user may have. The core installs a pack release by comparing the
// folder's bytes with the tag's blobs (core ops/scripts/lib/pack-provenance.mjs, step 6 "tree-dirty"),
// so a `.gitattributes` rule that converts line endings on checkout (`eol=crlf`, `text=auto` with a
// native CRLF) makes the release refuse to install.
//
// For each variant the test clones HEAD into a temp folder and requires:
//   1. `git status --porcelain` is empty;
//   2. every blob of HEAD hashes, without filters, to the file on disk (the core's check);
//   3. the folder holds no file that is not in HEAD.
// Variants: the OS default (the user's global config is ignored, the system one is not), and
// core.autocrlf = true, false and input.
//
// Run: node scripts/checkout-exact.selftest.mjs     (needs git; a shallow CI checkout is fine)

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'checkout-exact-'));
const emptyConfig = path.join(tmp, 'empty.gitconfig');
fs.writeFileSync(emptyConfig, '');

const env = { ...process.env, GIT_CONFIG_GLOBAL: emptyConfig, GIT_TERMINAL_PROMPT: '0' };
function git(cwd, args, input) {
  return execFileSync('git', args, { cwd, env, input, encoding: 'utf8', windowsHide: true, maxBuffer: 1 << 28, stdio: ['pipe', 'pipe', 'pipe'] });
}
const zlist = (s) => s.split('\0').filter(Boolean);

const variants = [
  { name: 'OS default', config: [] },
  { name: 'core.autocrlf=true', config: ['-c', 'core.autocrlf=true'] },
  { name: 'core.autocrlf=false', config: ['-c', 'core.autocrlf=false'] },
  { name: 'core.autocrlf=input', config: ['-c', 'core.autocrlf=input'] },
];

let failed = 0;
function check(ok, label, detail) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok || !detail ? '' : `: ${detail}`}`);
  if (!ok) failed += 1;
}

try {
  const head = git(root, ['rev-parse', 'HEAD']).trim();
  for (const [i, v] of variants.entries()) {
    const dir = path.join(tmp, `clone${i}`);
    fs.mkdirSync(dir);
    // Fetch HEAD into a new repository, so a shallow source works. The checkout runs with the variant's config.
    git(dir, ['init', '--quiet']);
    git(dir, ['fetch', '--quiet', '--no-tags', '--depth', '1', root, `${head}:refs/heads/probe`]);
    git(dir, [...v.config, 'checkout', '--quiet', '--detach', 'refs/heads/probe']);

    const status = git(dir, ['status', '--porcelain']).trim();
    check(status === '', `${v.name}: git status is clean`, status.split('\n').slice(0, 5).join('; '));

    const tree = zlist(git(dir, ['ls-tree', '-r', '-z', 'HEAD'])).map((l) => {
      const [meta, p] = l.split('\t');
      const [mode, type, oid] = meta.split(' ');
      return { mode, type, oid, path: p };
    }).filter((x) => x.type === 'blob' && x.mode !== '120000');
    const hashes = git(dir, ['hash-object', '--no-filters', '--stdin-paths'], tree.map((x) => x.path).join('\n') + '\n').split(/\r?\n/).filter(Boolean);
    const changed = tree.filter((x, n) => hashes[n] !== x.oid).map((x) => x.path);
    check(changed.length === 0, `${v.name}: every file matches its blob (${tree.length} files)`, changed.slice(0, 5).join(', '));

    const inTree = new Set(tree.map((x) => x.path));
    const extra = zlist(git(dir, ['ls-files', '-z', '--others', '--directory', '--no-empty-directory'])).filter((p) => !inTree.has(p));
    check(extra.length === 0, `${v.name}: no extra files`, extra.slice(0, 5).join(', '));
  }
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}

if (failed) {
  console.error(`checkout-exact selftest: ${failed} check(s) failed`);
  process.exit(1);
}
console.log('checkout-exact selftest: all checks passed');
