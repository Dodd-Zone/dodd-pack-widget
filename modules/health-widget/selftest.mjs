#!/usr/bin/env node
// Self-test for the health widget's logic (dodd-health.ps1 -Probe): a stub
// dashboard on a free port, a scratch workspace, and the probe's text for each state.
// The window itself is not drawn. Windows only (PowerShell 5.1); elsewhere it skips.
//
//   node modules/health-widget/selftest.mjs [part 1-5]
import assert from 'node:assert/strict';
import { execFile, execFileSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { promisify } from 'node:util';

// Async on purpose: the stub dashboard runs in this process, so a blocking exec would
// stop it from answering the probe.
const run = promisify(execFile);

if (process.platform !== 'win32') {
  console.log('widget selftest: skipped (Windows only)');
  process.exit(0);
}

// Five parts side by side, each a process with its own stub dashboard and scratch workspace: almost
// all of the time goes into starting PowerShell.
const part = Number(process.argv[2] ?? 0);
if (!part) {
  const codes = await Promise.all([1, 2, 3, 4, 5].map((n) => new Promise((resolve) => {
    spawn(process.execPath, [fileURLToPath(import.meta.url), String(n)], { stdio: 'inherit', windowsHide: true }).on('close', resolve);
  })));
  const failed = codes.flatMap((code, i) => (code === 0 ? [] : [i + 1]));
  console.log(failed.length ? `widget selftest: part ${failed.join(', ')} failed` : 'widget selftest: ok');
  process.exit(failed.length ? 1 : 0);
}

// Everything started here gets its workspace and address from the test, never from this computer's own setup.
for (const k of ['DODD_HOME', 'DODD_DASHBOARD_URL']) delete process.env[k];

const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), 'dodd-health.ps1');
const ymd = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const today = new Date();
const yesterday = new Date(today.getTime() - 86_400_000);

const job = (id, name, state, unread = 0) => ({ id, name, unread, state });
const st = (o) => ({ enabled: true, managedBy: 'jobs', consecutiveFailures: 0, late: false, lastRun: { status: 'success' }, ...o });
const answers = {
  '/api/jobs': [
    job('ci-sync', 'CI Sync', st({ consecutiveFailures: 3, lastRun: { status: 'failed' } }), 2),
    job('lessons-intake', 'Lessons Intake', st({}), 1),
    job('off-job', 'Off Job', st({ enabled: false, lastRun: { status: 'failed' } })),
    job('other-sched', 'Other Scheduler Job', st({ managedBy: 'other', lastRun: { status: 'failed' } })),
  ],
  '/api/jobs/pause': { paused: false, schedulerRunning: true },
  '/api/workspace-config': { path: 'x', error: null },
  '/api/decisions': { decisions: [{ id: 'Q-1', question: 'Ship the widget redesign?' }, { id: 'Q-2', question: 'Archive the old frames?' }] },
  '/api/tasks?open=1': { tasks: [{ id: 'T-1', due: ymd(yesterday) }, { id: 'T-2', due: ymd(today) }, { id: 'T-3', due: null }] },
  '/api/inbox': { notes: [{ id: 'n1' }] },
  '/api/lessons': { pending: [{ id: 'l1' }, { id: 'l2' }, { id: 'l3' }] },
};
// A path whose answer is 500 fails; POST /api/inbox records the note and answers like the
// dashboard (201 and the note), or 400 with an error when the text is "reject me".
const posted = [];
const server = http.createServer((req, res) => {
  if (req.method === 'POST' && req.url === '/api/inbox') {
    let raw = '';
    req.setEncoding('utf8');
    req.on('data', (c) => { raw += c; });
    req.on('end', () => {
      const body = JSON.parse(raw);
      posted.push(body);
      const bad = body.text === 'reject me';
      res.writeHead(bad ? 400 : 201, { 'content-type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify(bad ? { error: 'text is required' } : { id: 'inbox/2026-12-14-captured.md', title: body.text }));
    });
    return;
  }
  const body = answers[req.url];
  const status = body === 500 ? 500 : body ? 200 : 404;
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(status === 200 ? body : { error: 'no' }));
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const api = `http://127.0.0.1:${server.address().port}`;

const scratch = fs.mkdtempSync(path.join(os.tmpdir(), 'dodd-widget-'));
const ws = path.join(scratch, 'ws');
fs.mkdirSync(path.join(ws, '.dodd'), { recursive: true });
// The dashboard names its workspace through the folder of its dodd.config.yaml.
answers['/api/workspace-config'] = { path: path.join(ws, 'dodd.config.yaml'), error: null };

const probe = async (extra = [], env = {}) => {
  // The environment is cleaned of the variables the probe reads, then set per case.
  const clean = { ...process.env };
  for (const k of ['DASHBOARD_PUBLIC_URL', 'DODD_URL', 'DODD_DASHBOARD_URL', 'DODD_HOME']) delete clean[k];
  const { stdout } = await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-Probe', '-Workspace', ws, ...extra], {
    encoding: 'utf8',
    env: { ...clean, ...env },
  });
  return stdout;
};
const coreRoot = process.env.DODD_CORE_ROOT;
const coreVersion = coreRoot ? JSON.parse(fs.readFileSync(path.join(coreRoot, 'package.json'), 'utf8')).version : null;
const esc = (s) => s.replace(/[\\^$.*+?()[\]{}|]/g, '\\$&');

// A second stub dashboard, and the folder of another workspace.
const otherWs = path.join(scratch, 'other-ws');
fs.mkdirSync(otherWs);
const serve = async (body) => {
  const srv = http.createServer((req, res) => {
    const reply = body[req.url];
    res.writeHead(reply ? 200 : 404, { 'content-type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify(reply ?? { error: 'no' }));
  });
  await new Promise((r) => srv.listen(0, '127.0.0.1', r));
  return srv;
};
const urlOf = (srv) => `http://127.0.0.1:${srv.address().port}`;

let out;
try {
  if (part === 1) {
    // 1. Healthy dashboard: the scheduler's own rules. One enabled scheduler job fails (streak 3);
    // a disabled one and one another scheduler manages are ignored.
    out = await probe(['-ApiUrl', api]);
    // The bar names the failing job; every row opens the page for it.
    assert.match(out, /status: Up \[ok\]/);
    assert.match(out, /pill: 8 need you \| Failed \[bad\] \| CI Sync \u00b7 3 failed runs \| 2 questions \| 1 overdue \| 1 today \| 3 to review\r?\n/);
    assert.match(out, /need job: Failed \[bad\] CI Sync \(3 failed runs\), opens \/system\?job=ci-sync\r?\n/);
    assert.doesNotMatch(out, /Off Job|Other Scheduler Job/);
    assert.match(out, /need question: Question \[warn\] Ship the widget redesign\?, opens \/\?question=Q-1\r?\n/);
    assert.match(out, /need question: Question \[warn\] Archive the old frames\?, opens \/\?question=Q-2\r?\n/);
    assert.match(out, /need overdue: Late \[warn\] 1 task overdue, opens \/tasks\?view=list&scope=overdue\r?\n/);
    assert.match(out, /need today: Today \[warn\] 1 task due today, opens \/tasks\?view=list&scope=due-today\r?\n/);
    assert.match(out, /need review: Review \[warn\] 3 lessons to review, opens \/library\/lessons\?tab=queue\r?\n/);
    assert.match(out, /fact: Inbox 1, opens \/inbox\r?\n/);
    assert.match(out, /fact: Unread 3, opens \/library\?view=reading/);
    assert.match(out, /actions: capture, open/);
    assert.doesNotMatch(out, /partial:|need release/);
    // Rows keep the order of urgency: failing jobs, questions, late tasks, due today, review.
    const order = [...out.matchAll(/^need (\S+):/gm)].map((m) => m[1]);
    assert.deepEqual(order, ['job', 'question', 'question', 'overdue', 'today', 'review']);
    console.log('widget selftest: healthy dashboard ok');

    // Due dates are counted in the common calendar, not in the one of the user's region.
    for (const culture of ['th-TH', 'ar-SA', 'fa-IR']) {
      const command = `[System.Threading.Thread]::CurrentThread.CurrentCulture = '${culture}'; & '${SCRIPT.replaceAll("'", "''")}' -Probe -Workspace '${ws.replaceAll("'", "''")}' -ApiUrl '${api}'`;
      const { stdout } = await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', command], { encoding: 'utf8' });
      assert.match(stdout, /need overdue: Late \[warn\] 1 task overdue/, culture);
      assert.match(stdout, /need today: Today \[warn\] 1 task due today/, culture);
    }

    // 2. Muting a job leaves it out and says so.
    const settings = path.join(scratch, 'settings.json');
    fs.writeFileSync(settings, JSON.stringify({ muted: ['ci-sync'] }));
    out = await probe(['-ApiUrl', api, '-SettingsFile', settings]);
    assert.doesNotMatch(out, /need job/);
    assert.match(out, /pill: 7 need you \| Question \[warn\] \| Ship the widget redesign\? \| \+1 question/);
    assert.match(out, /fact: Muted 1, opens \/system/);
    console.log('widget selftest: muted job ok');

    // 3. A dashboard that does not answer reads down, and only the Dashboard row is clickable.
    out = await probe(['-ApiUrl', 'http://127.0.0.1:9']);
    assert.match(out, /status: Down \[bad\]/);
    assert.match(out, /pill: Down \[bad\] \| not answering 127\.0\.0\.1:9/);
    assert.match(out, /hint: Not answering at 127\.0\.0\.1:9\./);
    assert.match(out, /hint: Start it with start\.bat in the workspace\./);
    assert.match(out, /actions: retry\r?\n/);
    assert.doesNotMatch(out, /need |fact: /);
    // With the workspace's start.bat: its path, and a button that copies the command.
    fs.writeFileSync(path.join(ws, 'start.bat'), '@echo off\r\n');
    out = await probe(['-ApiUrl', 'http://127.0.0.1:9']);
    assert.match(out, new RegExp(`hint: Start it: ${esc(path.join(ws, 'start.bat'))}`));
    assert.match(out, /actions: copy-start, retry/);
    fs.rmSync(path.join(ws, 'start.bat'));
    console.log('widget selftest: dashboard down ok');

    // 4. The address the links open: -OpenUrl, DASHBOARD_PUBLIC_URL (environment, then the
    // workspace .env), DODD_URL, the workspace open.bat, then the API address.
    const open = async (extra = [], env = {}) => (await probe(['-ApiUrl', api, ...extra], env)).match(/open=(\S+) \(from ([^)]*)\)/);
    assert.deepEqual((await open()).slice(1), [api, 'fallback: no DASHBOARD_PUBLIC_URL, DODD_URL or open.bat default']);
    fs.writeFileSync(path.join(ws, 'open.bat'), '@echo off\r\nREM set DODD_URL=http://localhost:1 to go without\r\nif not defined DODD_URL set "DODD_URL=https://dash.example.test/"\r\n');
    assert.deepEqual((await open()).slice(1), ['https://dash.example.test', `open.bat in ${ws}`]);
    assert.equal((await open([], { DODD_URL: 'https://env.example.test/' }))[1], 'https://env.example.test');
    fs.writeFileSync(path.join(ws, '.env'), 'OTHER=1\nDASHBOARD_PUBLIC_URL="https://public.example.test/"\n');
    assert.deepEqual((await open()).slice(1), ['https://public.example.test', 'DASHBOARD_PUBLIC_URL in the workspace .env']);
    assert.equal((await open([], { DASHBOARD_PUBLIC_URL: 'https://publicenv.example.test' }))[1], 'https://publicenv.example.test');
    assert.equal((await open(['-OpenUrl', 'https://explicit.example.test/']))[1], 'https://explicit.example.test');
    console.log('widget selftest: open address order ok');

    // 5. A failed update shows for 24 hours, unless a later CLI upgrade verified the
    // installed code (ops/scripts/update-status.mjs applies the rule Dodd status uses):
    // then it is history. A receipt for other code, or no node to ask, keeps it showing.
    const core = process.env.DODD_CORE_ROOT;
    assert.ok(core, 'Set DODD_CORE_ROOT to the installed checkout.');
    const updates = path.join(ws, '.dodd', 'updates');
    fs.mkdirSync(updates, { recursive: true });
    fs.writeFileSync(path.join(updates, 'status.json'), JSON.stringify({ state: 'failed', at: new Date(Date.now() - 3600_000).toISOString(), error: 'doctor exited 1' }));
    const failedNote = /need update: Failed \[bad\] Last update failed, opens \/status/;
    const withNode = (node = process.execPath) => probe(['-ApiUrl', api, '-Node', node]);
    assert.match(await withNode(), failedNote);
    const { installedRevision } = await import(pathToFileURL(path.join(core, 'ops/scripts/lib/update-receipts.mjs')).href);
    const installed = installedRevision(core);
    const receipt = (after) => {
      const at = new Date().toISOString();
      return { schema: 1, source: 'cli', state: 'up-to-date', startedAt: at, at, parentAttempt: null, before: [installed], after, log: path.join(updates, 'cli.log'), error: null };
    };
    fs.writeFileSync(path.join(updates, 'cli-status.json'), JSON.stringify(receipt([installed])));
    assert.doesNotMatch(await withNode(), failedNote);
    fs.writeFileSync(path.join(updates, 'cli-status.json'), JSON.stringify(receipt([{ ...installed, revision: 'another-revision' }])));
    assert.match(await withNode(), failedNote);
    fs.writeFileSync(path.join(updates, 'cli-status.json'), JSON.stringify(receipt([installed])));
    assert.match(await withNode(path.join(scratch, 'no-node.exe')), failedNote);
    console.log('widget selftest: superseded update ok');
  }

  if (part === 2) {
    // 6. stop.ps1 stops only its own workspace's widget. Which processes it chooses is tested with the real
    // script and made-up process rows: in a copy, the one call that reads the processes and the one that ends
    // them are swapped for stand-ins, so no real process can be reached.
    const stopScript = path.join(path.dirname(SCRIPT), 'stop.ps1');
    let choice = fs.readFileSync(stopScript, 'utf8');
    for (const [real, standIn] of [['Get-CimInstance', 'Read-MadeUpRows'], ['Stop-Process', 'Write-Ended']]) {
      assert.equal(choice.split(real).length, 2, `stop.ps1 calls ${real} once`);
      choice = choice.replace(real, standIn);
    }
    assert.doesNotMatch(choice, /taskkill|\.Kill\(|Terminate|Get-Process|Win32_Process\)/i, 'and has no other way to end one');
    const choiceScript = path.join(scratch, 'stop-choice.ps1');
    fs.writeFileSync(choiceScript, choice);
    const psText = (t) => `'${t.replaceAll("'", "''")}'`;
    const wsA = path.join(scratch, 'ws a');
    const wsB = path.join(scratch, 'wsB');
    const wsC = path.join(scratch, 'wsC');
    const file = 'C:\\packs\\my pack\\dodd-health.ps1';
    const exe = 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    const rows = {
      // 11: as the dashboard starts it. 12 and 13: other ways to write the same. 14 and 15: no workspace to read back.
      11: `"${exe}"  -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "${file}" -Workspace "${wsA}" -ApiUrl "http://127.0.0.1:41000" -CoreRoot "C:\\core" -Node "C:\\Program Files\\nodejs\\node.exe"`,
      12: `powershell -NoProfile -ExecutionPolicy Bypass -File C:\\packs\\dodd-health.ps1 -Workspace ${wsB}\\`,
      13: `"C:\\Program Files\\PowerShell\\7\\pwsh.exe" -f .\\dodd-health.ps1 -Workspace:"${wsC}"`,
      14: `powershell.exe -NoProfile -File "${file}" -Workspace .`,
      15: `powershell.exe -NoProfile -File "${file}"`,
      // A folder's name is not a switch.
      16: `powershell.exe -File "${file}" -Workspace "C:\\my -Render folder"`,
      // Never a widget: its short runs, and programs that only mention the file.
      21: `powershell.exe -NoProfile -File "${file}" -Probe -Workspace "${wsA}"`,
      22: `powershell.exe -NoProfile -File "${file}" -Render C:\\out -Workspace "${wsA}"`,
      23: `powershell.exe -NoProfile -File "${file}" -Workspace "${wsA}" -Capture "a note"`,
      24: `powershell.exe -NoProfile -File "${file}" -Bind -Workspace "${wsA}"`,
      25: `powershell.exe -NoProfile -Command "Get-Content '${file}' # -Workspace ${wsA}"`,
      26: `powershell.exe -NoProfile -Command Write-Output -File "${file}" -Workspace "${wsA}"`,
      27: `powershell.exe "find -File ${file} -Workspace ${wsA}"`,
      28: `powershell.exe -NoProfile -File C:\\tools\\measure.ps1 -Script "${file}" -Workspace "${wsA}"`,
      29: `powershell.exe -NoProfile -File "C:\\packs\\dodd-health.ps1.bak.ps1" -Workspace "${wsA}"`,
      30: `powershell.exe -NoProfile -File C:\\tools\\measure.ps1 -File "${file}" -Workspace "${wsA}"`,
    };
    const calls = {
      a: `-Workspace ${psText(wsA)}`,
      // What restart.cmd "C:\ws\" used to hand over: the escaped quote ends up in the value.
      b: `-Workspace ${psText(wsB + '"')}`,
      c: `-Workspace ${psText(wsC + '\\')}`,
      scratch: `-Workspace ${psText(scratch)}`,
      switchInName: "-Workspace 'C:\\my -Render folder'",
      home: ['', wsB],
      none: '',
      empty: "-Workspace ''",
      emptyHome: ["-Workspace ''", wsB],
      noneList: '-List',
      all: '-All',
      listA: `-List -Workspace ${psText(wsA)}`,
      listAll: '-List -All',
    };
    const command = [
      `function Read-MadeUpRows { ${Object.entries(rows).map(([id, line]) => `[pscustomobject]@{ ProcessId = ${id}; CommandLine = ${psText(line)} }`).join('; ')} }`,
      'function Write-Ended { [CmdletBinding()] param([int]$Id, [switch]$Force) "ended $Id" }',
      ...Object.entries(calls).flatMap(([name, call]) => {
        const [args, home] = [call].flat();
        return [`"== ${name}"`, `$env:DODD_HOME = ${psText(home ?? '')}; $global:LASTEXITCODE = 0`, `& ${psText(choiceScript)} ${args} 2>&1 | ForEach-Object { "$_" }`, '"code $LASTEXITCODE"'];
      }),
    ].join('\n');
    const chooser = path.join(scratch, 'choose.ps1');
    fs.writeFileSync(chooser, '\ufeff' + command);
    const said = Object.fromEntries((await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', chooser], { encoding: 'utf8' })).stdout
      .split(/^== /m).slice(1).map((t) => {
        const [name, ...lines] = t.trim().split(/\r?\n/);
        return [name, { ended: lines.flatMap((l) => l.match(/^ended (\d+)/)?.[1] ?? []).map(Number), listed: lines.flatMap((l) => l.match(/^would stop process (\d+)/)?.[1] ?? []).map(Number), code: Number(lines.at(-1).slice(5)), text: lines.join(' ') }];
      }));
    assert.deepEqual(Object.keys(said), Object.keys(calls), 'every call ran');
    for (const [name, ids] of Object.entries({ a: [11], b: [12], c: [13], scratch: [], switchInName: [16], home: [12] })) {
      assert.deepEqual([said[name].ended, said[name].code], [ids, 0], name);
      assert.match(said[name].text, new RegExp(`stopped ${ids.length} widget process\\(es\\) for workspace .*; left 2 widget\\(s\\) started without an absolute -Workspace`), name);
    }
    // Without a workspace nothing stops, and it says so and how. An explicit empty one does not fall back to DODD_HOME.
    for (const [name, why] of [['none', /no workspace given \(-Workspace or DODD_HOME\); nothing stopped \(use -All/], ['noneList', /no workspace given/], ['empty', /-Workspace is empty; nothing stopped \(use -All/], ['emptyHome', /-Workspace is empty/]]) {
      assert.deepEqual([said[name].ended, said[name].listed, said[name].code], [[], [], 1], `${name}: nothing stops`);
      assert.match(said[name].text, why, name);
    }
    assert.deepEqual(said.all.ended, [11, 12, 13, 14, 15, 16], '-All: every widget, and only widgets');
    assert.deepEqual([said.listA.listed, said.listA.ended], [[11], []], '-List names and ends nothing');
    assert.deepEqual([said.listAll.listed, said.listAll.ended], [[11, 12, 13, 14, 15, 16], []]);
    assert.match(said.listA.text, /nothing stopped, would stop 1 widget process/);
    console.log('widget selftest: the choice of what to stop ok');

    // The same with real processes, only listed: stand-in widgets (a sleeping dodd-health.ps1 in the scratch
    // folder), one of its short runs and a PowerShell that only mentions the name.
    const fakeDir = path.join(scratch, 'fake');
    fs.mkdirSync(fakeDir);
    const fake = path.join(fakeDir, 'dodd-health.ps1');
    fs.writeFileSync(fake, 'param([string]$Workspace = "", [string]$ApiUrl = "", [string]$CoreRoot = "", [string]$Node = "", [switch]$Probe)\r\nStart-Sleep -Seconds 120\r\n');
    const ps = (args, verbatim = false) => spawn('powershell.exe', args, { stdio: 'ignore', windowsHide: true, windowsVerbatimArguments: verbatim });
    const widgets = {
      // Quoted the way the dashboard's start.cjs quotes it (this path has a space).
      a: ps(['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', `"${fake}"`, '-Workspace', `"${wsA}"`], true),
      b: ps(['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', fake, '-Workspace', wsB]),
      none: ps(['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', fake]),
      probe: ps(['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', fake, '-Probe', '-Workspace', wsA]),
      mention: ps(['-NoProfile', '-Command', `Start-Sleep -Seconds 120 # ${fake} -Workspace ${wsA}`]),
    };
    const alive = (child) => { try { process.kill(child.pid, 0); return true; } catch { return false; } };
    const pause = () => new Promise((r) => setTimeout(r, 500));
    try {
      await new Promise((r) => setTimeout(r, 1500));
      const stop = async (args) => (await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', stopScript, ...args], { encoding: 'utf8' })).stdout;
      const listed = (text) => [...text.matchAll(/^would stop process (\d+)/gm)].map((m) => Number(m[1]));
      assert.deepEqual(listed(await stop(['-List', '-Workspace', wsA])), [widgets.a.pid], 'only the widget of workspace A');
      await pause();
      for (const [k, child] of Object.entries(widgets)) assert.equal(alive(child), true, `-List leaves ${k} running`);
      // Really stopped only on a build machine, where nobody's widget runs.
      if (process.env.CI) {
        assert.match(await stop(['-Workspace', wsA]), /stopped 1 widget process\(es\) for workspace /);
        await pause();
        assert.equal(alive(widgets.a), false, 'the workspace A widget is stopped');
        for (const k of ['b', 'none', 'probe', 'mention']) assert.equal(alive(widgets[k]), true, `${k} keeps running`);
      }
    } finally {
      await Promise.all(Object.values(widgets).map((child) => (child.exitCode !== null || child.signalCode !== null)
        ? null : new Promise((r) => { child.once('exit', r); child.kill(); })));
    }
    console.log(`widget selftest: workspace-scoped stop ok${process.env.CI ? '' : ' (listed only)'}`);

    // 7. restart.cmd hands stop.ps1 and start.cmd a clean workspace, and works without one.
    // A copy runs beside stubs that only record their arguments, so no widget starts or stops.
    const rdir = path.join(scratch, 'restart stub (x86)');
    fs.mkdirSync(rdir);
    fs.copyFileSync(path.join(path.dirname(SCRIPT), 'restart.cmd'), path.join(rdir, 'restart.cmd'));
    const log = path.join(scratch, 'restart.log');
    fs.writeFileSync(path.join(rdir, 'stop.ps1'), 'param([string]$Workspace = "<none>")\r\nAdd-Content -LiteralPath $env:STUB_LOG -Value "stop:$Workspace"\r\nexit [int]$env:STUB_STOP_CODE\r\n');
    fs.writeFileSync(path.join(rdir, 'start.cmd'), '@echo off\r\n>>"%STUB_LOG%" echo start:%~1\r\n');
    const restart = async (argText, env = {}) => {
      fs.rmSync(log, { force: true });
      await run('cmd.exe', ['/d', '/s', '/c', `""${path.join(rdir, 'restart.cmd')}"${argText}"`], { windowsVerbatimArguments: true, env: { ...process.env, STUB_LOG: log, STUB_STOP_CODE: '0', ...env } }).catch((e) => { if (e.code !== 1) throw e; });
      return fs.readFileSync(log, 'utf8').trim().split(/\r?\n/);
    };
    assert.deepEqual(await restart(''), ['stop:<none>', 'start:'], 'no argument: both run, without a workspace');
    assert.deepEqual(await restart('', { STUB_STOP_CODE: '1' }), ['stop:<none>'], 'a stop that had no workspace ends the restart');
    assert.deepEqual(await restart(' ""'), ['stop:<none>', 'start:'], 'an empty argument counts as none');
    assert.deepEqual(await restart(' "C:\\ws\\"'), ['stop:C:\\ws', 'start:C:\\ws'], 'a trailing backslash is dropped');
    assert.deepEqual(await restart(' "C:\\Program Files (x86)\\my ws"'), ['stop:C:\\Program Files (x86)\\my ws', 'start:C:\\Program Files (x86)\\my ws']);
    assert.deepEqual(await restart(' "C:\\"'), ['stop:C:', 'start:C:'], 'a drive root reaches stop.ps1 as C:, which it reads as C:\\');
    console.log('widget selftest: restart arguments ok');

    // start.cmd names the workspace on the command line, DODD_HOME too, so that stop.ps1 finds that widget again.
    // A copy runs beside a stand-in that only records its workspace and ends.
    const sdir = path.join(scratch, 'start stub (x86)');
    fs.mkdirSync(sdir);
    fs.copyFileSync(path.join(path.dirname(SCRIPT), 'start.cmd'), path.join(sdir, 'start.cmd'));
    fs.writeFileSync(path.join(sdir, 'dodd-health.ps1'), 'param([string]$Workspace = "<none>")\r\n[IO.File]::WriteAllText("$env:STUB_LOG.new", $Workspace)\r\nMove-Item -LiteralPath "$env:STUB_LOG.new" -Destination $env:STUB_LOG\r\n');
    const started = async (argText, home = '') => {
      const said = path.join(scratch, 'start.log');
      fs.rmSync(said, { force: true });
      await run('cmd.exe', ['/d', '/s', '/c', `""${path.join(sdir, 'start.cmd')}"${argText}"`], { windowsVerbatimArguments: true, env: { ...process.env, STUB_LOG: said, DODD_HOME: home } });
      for (let i = 0; i < 300 && !fs.existsSync(said); i++) await new Promise((r) => setTimeout(r, 100));
      return fs.readFileSync(said, 'utf8');
    };
    assert.equal(await started(''), '<none>', 'no workspace anywhere: the widget starts without one');
    assert.equal(await started('', 'C:\\Program Files (x86)\\my ws\\'), 'C:\\Program Files (x86)\\my ws', 'DODD_HOME is named on the command line');
    assert.equal(await started(' "C:\\ws\\"', 'C:\\other'), 'C:\\ws', 'a path goes before DODD_HOME');
    assert.equal(await started('', '"C:\\my ws & more\\"'), 'C:\\my ws & more', 'a DODD_HOME that was set with quotes');
    console.log('widget selftest: start arguments ok');

    // 8. The dashboard's start plan binds the widget to its exact workspace and port, or skips
    // with a reason; it is never started for a port it cannot be given.
    const require = createRequire(import.meta.url);
    const { widgetPlan } = require('./start.cjs');
    const base = { platform: 'win32', env: {}, coreRoot: 'C:\\core', workspace: ws, moduleRoot: path.dirname(SCRIPT), node: 'C:\\node.exe' };
    const cmdOf = (plan) => plan.args[plan.args.length - 1];
    assert.equal(widgetPlan({ ...base, platform: 'linux', port: 41000 }), null, 'Windows only');
    assert.equal(widgetPlan({ ...base, env: { DODD_WIDGET: '0' }, port: 41000 }), null, 'DODD_WIDGET=0 suppresses');
    const stock = cmdOf(widgetPlan({ ...base, port: 38472 }));
    assert.match(stock, new RegExp(`-Workspace "${ws.replace(/[\\^$.*+?()[\]{}|]/g, '\\$&')}" -ApiUrl "http://127\\.0\\.0\\.1:38472" -CoreRoot`));
    assert.doesNotMatch(stock, /-OpenUrl/, 'the default port keeps the configured links');
    // Windows' own PowerShell and cmd are named by their full paths, here and in the files for a start by hand.
    const system32 = path.join(process.env.SystemRoot, 'System32');
    assert.ok(stock.startsWith(`start "" "${path.join(system32, 'WindowsPowerShell', 'v1.0', 'powershell.exe')}" -NoProfile`), stock);
    assert.equal(widgetPlan({ ...base, port: 38472 }).command, path.join(system32, 'cmd.exe'));
    for (const name of ['start.cmd', 'restart.cmd']) {
      const text = fs.readFileSync(path.join(path.dirname(SCRIPT), name), 'utf8');
      assert.equal(text.match(/powershell/gi).length, 4, `${name}: two calls, each with folder and file`);
      assert.equal(text.split('"%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" -NoProfile').length, 3, `${name}: both by the full path`);
    }
    const custom = cmdOf(widgetPlan({ ...base, port: 41234 }));
    assert.match(custom, /-ApiUrl "http:\/\/127\.0\.0\.1:41234" -OpenUrl "http:\/\/127\.0\.0\.1:41234" -CoreRoot/);
    for (const bad of [0, 65536, 1.5, Number.NaN, '41234', undefined]) {
      assert.match(widgetPlan({ ...base, port: bad }).skip, /not a valid port/, `port ${String(bad)} is skipped`);
    }
    assert.match(widgetPlan({ ...base, workspace: 'relative\\ws', port: 41234 }).skip, /not an absolute path/);
    assert.match(widgetPlan({ ...base, workspace: undefined, port: 41234 }).skip, /not an absolute path/);
    assert.throws(() => widgetPlan({ ...base, workspace: 'C:\\a"b', port: 41234 }), /quotes, percent signs or newlines/);
    console.log('widget selftest: start plan binds the exact port ok');

    // 9. One widget per workspace and address. The identity names the single-instance lock, so
    // two workspaces, or one workspace on two ports, do not block each other; a widget of the
    // same workspace on another address is stale and is stopped, and nothing else is.
    const bind = async (args) => (await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-Bind', ...args], { encoding: 'utf8' })).stdout;
    const identity = async (workspace, apiUrl) => (await bind(['-Workspace', workspace, '-ApiUrl', apiUrl])).match(/bind: workspace=(.*) api=(.*) mutex=(\S+)/);
    const a1 = await identity(wsA, 'http://127.0.0.1:41001');
    // The binding names the folder by its full path, so compare with the real path of the parent: a
    // runner's temp folder can be an 8.3 short name (the folder itself does not exist).
    assert.equal(a1[1], path.join(fs.realpathSync.native(path.dirname(wsA)), path.basename(wsA)).toLowerCase());
    assert.equal(a1[2], 'http://127.0.0.1:41001');
    assert.match(a1[3], /^Local\\DoddHealthWidget-[0-9a-f]{16}$/);
    assert.equal((await identity(wsA + '\\', 'HTTP://127.0.0.1:41001/'))[3], a1[3], 'the same binding names the same lock');
    assert.notEqual((await identity(wsA, 'http://127.0.0.1:41002'))[3], a1[3], 'another port, another lock');
    assert.notEqual((await identity(wsB, 'http://127.0.0.1:41001'))[3], a1[3], 'another workspace, another lock');
    assert.match(await bind([]), /mutex=Local\\DoddHealthWidget\r?\n/, 'no workspace keeps the machine-wide lock');
    const bound = (workspace, apiUrl) => ps(['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', `"${fake}"`, '-Workspace', `"${workspace}"`, ...(apiUrl ? ['-ApiUrl', `"${apiUrl}"`] : [])], true);
    const stale = {
      old: bound(wsA, 'http://127.0.0.1:41001'),
      same: bound(wsA, 'http://127.0.0.1:41002'),
      unbound: bound(wsA, ''),
      other: bound(wsB, 'http://127.0.0.1:41001'),
      none: ps(['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', fake]),
    };
    try {
      await new Promise((r) => setTimeout(r, 1500));
      const out = await bind(['-Workspace', wsA, '-ApiUrl', 'http://127.0.0.1:41002']);
      assert.match(out, /replaced 1 stale widget\(s\)/);
      await pause();
      assert.equal(alive(stale.old), false, 'the widget on the old port is stopped');
      for (const k of ['same', 'unbound', 'other', 'none']) assert.equal(alive(stale[k]), true, `widget ${k} keeps running`);
      // A hand start (start.cmd <workspace>) passes no -ApiUrl: it replaces nobody, even though its default
      // address differs from the dashboard's widget of the same workspace (here the 'same' stand-in).
      const hand = await bind(['-Workspace', wsA]);
      assert.match(hand, /replaced 0 stale widget\(s\)/);
      await pause();
      for (const k of ['old', 'same', 'unbound', 'other', 'none']) {
        if (k === 'old') continue; // already stopped above
        assert.equal(alive(stale[k]), true, `widget ${k} survives a hand start without -ApiUrl`);
      }
    } finally {
      await Promise.all(Object.values(stale).map((child) => (child.exitCode !== null || child.signalCode !== null)
        ? null : new Promise((r) => { child.once('exit', r); child.kill(); })));
    }
    console.log('widget selftest: one widget per workspace and address ok');

    // 10. The widget shows only its own workspace's dashboard. A port that another workspace's dashboard
    // (or something else) now answers on shows "other workspace": no data, no links. A second name of the
    // same folder (a junction) is the same workspace.
    const foreignJobs = [job('b-only', 'B Only Job', st({ consecutiveFailures: 2, lastRun: { status: 'failed' } }), 1)];
    const foreign = await serve({ ...answers, '/api/jobs': foreignJobs, '/api/workspace-config': { path: path.join(otherWs, 'dodd.config.yaml'), error: null } });
    const unnamed = await serve({ ...answers, '/api/workspace-config': undefined });
    const failing = http.createServer((req, res) => { res.writeHead(req.url === '/api/workspace-config' ? 500 : 200, { 'content-type': 'application/json' }); res.end(JSON.stringify(req.url === '/api/workspace-config' ? { error: 'boom' } : (answers[req.url] ?? {}))); });
    await new Promise((r) => failing.listen(0, '127.0.0.1', r));
    const pathless = await serve({ ...answers, '/api/workspace-config': { error: null } });
    const link = path.join(scratch, 'ws-link');
    fs.symlinkSync(ws, link, 'junction');
    try {
      let out = await probe(['-ApiUrl', urlOf(foreign)]);
      assert.match(out, /status: Other workspace \[bad\]/);
      assert.match(out, /serves another workspace/);
      assert.match(out, /actions: retry\r?\n/);
      assert.doesNotMatch(out, /B Only Job|need |fact: |status: Up/);
      // No usable answer from /api/workspace-config (a 404, an error, no path) fails closed too, but is not
      // claimed to be another workspace: amber "workspace unconfirmed", no data, no links.
      for (const [label, srv] of [['404', unnamed], ['500', failing], ['no path', pathless]]) {
        out = await probe(['-ApiUrl', urlOf(srv)]);
        assert.match(out, /status: Unconfirmed \[warn\]/, `${label}: unconfirmed`);
        assert.match(out, /Could not confirm which workspace answers/, `${label}: says so`);
        assert.doesNotMatch(out, /serves another workspace|CI Sync|status: Up|need |fact: /, `${label}: no claim, no data and no links`);
      }
      out = await probe(['-ApiUrl', api]);
      assert.match(out, /status: Up \[ok\]/, 'the right workspace still reads');
      // The same folder under another name is the same workspace (config path real, -Workspace a junction, and back).
      const viaLink = async (workspace, apiUrl) => (await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-Probe', '-Workspace', workspace, '-ApiUrl', apiUrl], { encoding: 'utf8', env: { ...process.env, DODD_HOME: '' } })).stdout;
      assert.match(await viaLink(link, api), /status: Up \[ok\]/, 'a junction to the workspace is the same workspace');
      const viaLinkConfig = await serve({ ...answers, '/api/workspace-config': { path: path.join(link, 'dodd.config.yaml'), error: null } });
      try { assert.match(await viaLink(ws, urlOf(viaLinkConfig)), /status: Up \[ok\]/, 'a dashboard that names the workspace by a junction is the same workspace'); } finally { viaLinkConfig.close(); }
    } finally {
      fs.rmdirSync(link);
      for (const srv of [foreign, unnamed, failing, pathless]) { srv.closeAllConnections(); srv.close(); }
    }
    console.log('widget selftest: another workspace is not shown ok');

    // 11. Replacing a widget: only one whose address no longer serves this workspace, and the dashboard's start under
    // an older pack (no -ApiUrl, but -CoreRoot and -Node) which holds the machine-wide lock. A hand start is never replaced.
    const ownDashboard = await serve({ ...answers, '/api/workspace-config': { path: path.join(wsA, 'dodd.config.yaml'), error: null } });
    const target = 'http://127.0.0.1:41777';
    const second = bound(wsA, urlOf(ownDashboard));
    const oldPack = ps(['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', `"${fake}"`, '-Workspace', `"${wsA}"`, '-CoreRoot', '"C:\\core"', '-Node', '"C:\\node.exe"'], true);
    const handStart = bound(wsA, '');
    try {
      await new Promise((r) => setTimeout(r, 1500));
      let out = await bind(['-Workspace', wsA, '-ApiUrl', target]);
      assert.match(out, /replaced 1 stale widget\(s\)/, 'only the older-pack start is replaced while the other address still serves this workspace');
      await pause();
      assert.equal(alive(oldPack), false, 'the older pack\'s start is replaced');
      assert.equal(alive(second), true, 'a widget whose address still serves this workspace is kept');
      assert.equal(alive(handStart), true, 'a hand start is never replaced');
      ownDashboard.closeAllConnections();
      await new Promise((r) => ownDashboard.close(r));
      out = await bind(['-Workspace', wsA, '-ApiUrl', target]);
      assert.match(out, /replaced 1 stale widget\(s\)/, 'once that address no longer serves this workspace it is stale');
      await pause();
      assert.equal(alive(second), false);
      assert.equal(alive(handStart), true);
    } finally {
      await Promise.all([second, oldPack, handStart].map((child) => (child.exitCode !== null || child.signalCode !== null)
        ? null : new Promise((r) => { child.once('exit', r); child.kill(); })));
      if (ownDashboard.listening) { ownDashboard.closeAllConnections(); ownDashboard.close(); }
    }
    console.log('widget selftest: replacement checks the old address ok');
  }

  if (part === 1) {
    // 12. A release shows only while it is newer than what is installed. release-check.json is
    // written once a day, so after an update it still lists the releases just installed: those
    // are hidden. The installed versions come from the core's update-status.mjs (the core, and a
    // pack behind the workspace's moduleRoots); a repo it does not know keeps the cache's own
    // verdict, marked unverified; without node the core's own package.json still decides.
    // A quiet dashboard, so the release rows are not pushed past the card's six rows.
    const saved = { ...answers };
    Object.assign(answers, { '/api/decisions': { decisions: [] }, '/api/tasks?open=1': { tasks: [] }, '/api/lessons': { pending: [] }, '/api/jobs': [job('quiet', 'Quiet Job', st({}))] });
    const packDir = path.join(scratch, 'packs', 'dodd-pack-demo');
    fs.mkdirSync(path.join(packDir, 'modules'), { recursive: true });
    fs.writeFileSync(path.join(packDir, 'package.json'), JSON.stringify({ name: '@dodd/demo', version: '0.3.0' }));
    const pgit = (...a) => execFileSync('git', ['-C', packDir, ...a], { stdio: 'ignore' });
    pgit('init', '-q'); pgit('add', '.'); pgit('-c', 'user.name=selftest', '-c', 'user.email=selftest' + '@' + 'example.invalid', 'commit', '-qm', 'pack');
    fs.writeFileSync(path.join(ws, 'dodd.config.yaml'), `moduleRoots:\n  - ${JSON.stringify(path.join(packDir, 'modules'))}\n`);
    fs.rmSync(path.join(ws, '.dodd', 'updates'), { recursive: true, force: true });
    const checkFile = path.join(ws, '.dodd', 'cache', 'updates', 'release-check.json');
    fs.mkdirSync(path.dirname(checkFile), { recursive: true });
    const repo = (kind, name, current, latest, newer) => ({ kind, name, current, latest, newer, rejected: [], atTag: current, fetchError: null });
    const writeCheck = (repos, checkedAt = new Date().toISOString()) => fs.writeFileSync(checkFile, JSON.stringify({ checkedAt, repos }));
    const next = coreVersion.replace(/^(\d+)\.(\d+)\..*$/, (_, a, b) => `${a}.${Number(b) + 1}.0`);
    const withCore = (node = process.execPath) => probe(['-ApiUrl', api, '-CoreRoot', coreRoot, '-Node', node]);
    // Written before the last update: core 0.0.1 and demo 0.2.2 "waiting" while newer ones run.
    writeCheck([repo('core', 'dodd-core', '0.0.0', '0.0.1', ['0.0.1']), repo('pack', 'dodd-pack-demo', '0.2.0', '0.2.2', ['0.2.1', '0.2.2'])]);
    out = await withCore();
    assert.doesNotMatch(out, /need release/, 'releases already installed are not waiting');
    out = await withCore(path.join(scratch, 'no-node.exe'));
    assert.doesNotMatch(out, /need release: Release \[info\] Dodd core/, 'without node the core package.json still decides');
    writeCheck([
      repo('core', 'dodd-core', coreVersion, next, [next]),
      repo('pack', 'dodd-pack-demo', '0.3.0', '0.4.0', ['0.4.0']),
      repo('pack', 'dodd-pack-ghost', '0.9.0', '1.0.0', ['1.0.0']),
      repo('pack', 'dodd-acme', '0.3.0', '0.3.0', []),
    ]);
    out = await withCore();
    // Blue (info): a release is information, not a problem.
    assert.match(out, new RegExp(`need release: Release \\[info\\] Dodd core ${esc(next)} \\(from ${esc(coreVersion)}\\), opens /status\\r?\\n`));
    assert.match(out, /need release: Release \[info\] demo 0\.4\.0 \(from 0\.3\.0\), opens \/status\r?\n/);
    assert.match(out, /need release: Release \[info\] ghost 1\.0\.0 \(unverified\), opens \/status\r?\n/);
    assert.doesNotMatch(out, /acme/);
    // An old check adds its age and keeps the "unverified" mark.
    writeCheck([repo('pack', 'dodd-pack-demo', '0.3.0', '0.4.0', ['0.4.0']), repo('pack', 'dodd-pack-ghost', '0.9.0', '1.0.0', ['1.0.0'])], new Date(Date.now() - 5 * 86_400_000).toISOString());
    out = await withCore();
    assert.match(out, /need release: Release \[info\] demo 0\.4\.0 \(from 0\.3\.0 · 5d old\)/, 'an old check says how old');
    assert.match(out, /need release: Release \[info\] ghost 1\.0\.0 \(unverified · 5d old\)/, 'and still says unverified');
    fs.rmSync(checkFile);
    console.log('widget selftest: releases waiting against the installed versions ok');

    // 13. A source that cannot be read is named, never shown as zero or as nothing waiting.
    answers['/api/decisions'] = 500;
    answers['/api/tasks?open=1'] = 500;
    out = await probe(['-ApiUrl', api]);
    assert.match(out, /partial: decisions, tasks\r?\n/);
    assert.doesNotMatch(out, /need question|need overdue|need today|pill: All clear/);
    assert.match(out, /pill: Partial \[warn\] \| could not read decisions, tasks\r?\n/);
    answers['/api/decisions'] = { decisions: [] };
    answers['/api/tasks?open=1'] = { tasks: [] };
    out = await probe(['-ApiUrl', api]);
    assert.match(out, /pill: All clear \[ok\]\r?\n/);
    assert.doesNotMatch(out, /need |partial:/);
    // Many rows: the card shows six and counts the rest; the bar counts the other failing jobs.
    answers['/api/jobs'] = Array.from({ length: 8 }, (_, i) => job(`j${i}`, `Job ${i}`, st({ consecutiveFailures: 8 - i, lastRun: { status: 'failed' } })));
    out = await probe(['-ApiUrl', api]);
    assert.equal([...out.matchAll(/^need /gm)].length, 6);
    assert.match(out, /more: Show 2 remaining items, opens \/\r?\n/);
    assert.match(out, /pill: 8 need you \| Failed \[bad\] \| Job 0 \u00b7 8 failed runs \| \+7 failing jobs\r?\n/);
    // A source that failed is said in the bar even when something else leads: the counts it would
    // have added are missing, and a missing count looks like zero.
    answers['/api/tasks?open=1'] = 500;
    out = await probe(['-ApiUrl', api]);
    assert.match(out, /pill: 8 need you \| Failed \[bad\] \| Job 0 \u00b7 8 failed runs \| could not read tasks \| \+7 failing jobs\r?\n/);
    assert.match(out, /partial: tasks\r?\n/);
    // The total is the sum of the things the bar counts, so it is never smaller than a count beside it.
    answers['/api/jobs'] = [job('j0', 'Job 0', st({ consecutiveFailures: 2, lastRun: { status: 'failed' } }))];
    answers['/api/decisions'] = { decisions: [{ id: 'Q-1', question: 'First?' }, { id: 'Q-2', question: 'Second?' }] };
    answers['/api/lessons'] = { pending: [{ id: 'l1' }, { id: 'l2' }, { id: 'l3' }] };
    answers['/api/tasks?open=1'] = { tasks: Array.from({ length: 23 }, (_, i) => ({ id: 'T' + i, due: ymd(yesterday) })) };
    out = await probe(['-ApiUrl', api]);
    assert.match(out, /pill: 29 need you \| Failed \[bad\] \| Job 0 \u00b7 2 failed runs \| 2 questions \| 23 overdue \| 3 to review\r?\n/, 'one job, 2 questions, 23 tasks and 3 lessons are 29');
    for (const line of out.match(/^pill: .*$/m)[0].split(' | ')) {
      const n = Number(line.match(/^(\d+) (?:questions?|overdue|today|to review)/)?.[1] ?? 0);
      assert.ok(n <= 29, 'no count beside the total is larger than it');
    }
    Object.assign(answers, saved);
    console.log('widget selftest: partial reads, all clear and overflow ok');
  }

  if (part === 3) {
    // 14. Quick capture posts one note to this workspace's dashboard, and to no other.
    const capture = async (text, apiUrl = api) => {
      try {
        const r = await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-Capture', text, '-Workspace', ws, '-ApiUrl', apiUrl], { encoding: 'utf8' });
        return { code: 0, out: r.stdout };
      } catch (e) { return { code: e.code, out: e.stdout }; }
    };
    posted.length = 0;
    let cap = await capture('Call the bank about the card');
    assert.equal(cap.code, 0);
    assert.match(cap.out, /captured inbox\/2026-12-14-captured\.md/);
    assert.deepEqual(posted, [{ text: 'Call the bank about the card', source: 'widget' }]);
    cap = await capture('reject me');
    assert.equal(cap.code, 1);
    assert.match(cap.out, /not captured: text is required/);
    const elsewhere = await serve({ ...answers, '/api/workspace-config': { path: path.join(otherWs, 'dodd.config.yaml'), error: null } });
    try {
      posted.length = 0;
      cap = await capture('Not for that workspace', urlOf(elsewhere));
      assert.equal(cap.code, 1);
      assert.match(cap.out, /not captured: The dashboard is not this workspace/);
    } finally { elsewhere.close(); }
    cap = await capture('Nobody home', 'http://127.0.0.1:9');
    assert.equal(cap.code, 1);
    assert.match(cap.out, /not captured: The dashboard did not answer/, 'a dashboard that is down is not "another workspace"');
    // Without a workspace there is nothing to check the dashboard against: no capture, and no button.
    const bare = { ...process.env, DODD_HOME: '' };
    posted.length = 0;
    const noWs = await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-Capture', 'no workspace bound', '-ApiUrl', api], { encoding: 'utf8', env: bare }).then((r) => ({ code: 0, out: r.stdout }), (e) => ({ code: e.code, out: e.stdout }));
    assert.equal(noWs.code, 1);
    assert.match(noWs.out, /not captured: This widget has no workspace/);
    assert.deepEqual(posted, [], 'nothing was posted');
    const noWsProbe = (await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-Probe', '-ApiUrl', api], { encoding: 'utf8', env: bare })).stdout;
    assert.match(noWsProbe, /actions: open\r?\n/, 'no Quick capture button without a workspace');
    // A note with line breaks arrives whole.
    cap = await capture('First line\nsecond line');
    assert.equal(cap.code, 0);
    assert.deepEqual(posted, [{ text: 'First line\nsecond line', source: 'widget' }]);
    // The window's capture box keeps a pasted note's line breaks (the paste is synthetic, EM_REPLACESEL, so the
    // clipboard is never touched); Enter starts a new line, Ctrl+Enter saves, Esc cancels.
    const pasteFile = path.join(scratch, 'paste.txt');
    fs.writeFileSync(pasteFile, '  Call the bank\r\nabout the card — café\r\n');
    const paste = (await run('powershell.exe', ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-CheckPaste', pasteFile], { encoding: 'utf8' })).stdout;
    assert.match(paste, /multiline: True acceptsReturn: True/);
    assert.match(paste, /sends: Call the bank\\r\\nabout the card — café\r?\n/);
    assert.match(paste, /keys: enter= ctrl\+enter=submit esc=cancel/);
    // A long note is not cut without a word: the dashboard says so when it is too long.
    const long = 'word '.repeat(14_000) + 'end';
    fs.writeFileSync(pasteFile, long);
    const whole = (await run('powershell.exe', ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-CheckPaste', pasteFile], { encoding: 'utf8' })).stdout.match(/^sends: (.*?)\r?$/m)[1];
    assert.equal(whole.length, long.length, 'the box keeps a long note whole');
    console.log('widget selftest: quick capture ok');

    // The card is held open by an open capture only while the text box has keyboard focus or a send is in
    // flight; an error or an edit nobody is typing in never holds it, and a capture the card closed on ends
    // when empty and keeps typed text (and its error) otherwise.
    const hold = (await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-CheckHold'], { encoding: 'utf8' })).stdout.split(/\r?\n/).filter(Boolean);
    assert.deepEqual(hold.filter((l) => l.startsWith('hold ')), [
      'hold edit focused=True text=True -> True',
      'hold edit focused=True text=False -> False',
      'hold edit focused=False text=True -> False',
      'hold edit focused=False text=False -> False',
      'hold saving focused=True text=True -> True',
      'hold saving focused=True text=False -> True',
      'hold saving focused=False text=True -> True',
      'hold saving focused=False text=False -> True',
      'hold error focused=True text=True -> True',
      'hold error focused=True text=False -> False',
      'hold error focused=False text=True -> False',
      'hold error focused=False text=False -> False',
      'hold done focused=True text=True -> False',
      'hold done focused=True text=False -> False',
      'hold done focused=False text=True -> False',
      'hold done focused=False text=False -> False',
    ]);
    assert.deepEqual(hold.filter((l) => l.startsWith('release ')), [
      'release edit text=True -> keep',
      'release edit text=False -> end',
      'release saving text=True -> none',
      'release saving text=False -> none',
      'release error text=True -> keep',
      'release error text=False -> end',
      'release done text=True -> none',
      'release done text=False -> none',
    ]);
    // A script variable is case-insensitive and a script parameter is typed: a window state kept in
    // $script:<parameter name> would be turned into text (this made Quick capture's state a string whose
    // Mode was always empty, so the card never closed). No $script: variable may share a parameter's name.
    const source = fs.readFileSync(SCRIPT, 'utf8');
    const params = new Set([...source.slice(0, source.indexOf('\n)')).matchAll(/\$(\w+)\s*(?:=|,|$)/gm)].map((m) => m[1].toLowerCase()));
    assert.ok(params.has('capture') && params.has('apiurl'), 'the parameter block was read');
    const code = source.split(/\r?\n/).filter((l) => !l.trimStart().startsWith('#')).join('\n');
    const clashes = [...new Set([...code.matchAll(/\$script:(\w+)/gi)].map((m) => m[1].toLowerCase()))].filter((n) => params.has(n));
    assert.deepEqual(clashes, [], 'no $script: variable shares a parameter name');

    // The window's own code, with the window never shown (no focus taken, no pointer moved): the timer is
    // ticked by hand and the pointer is a flag. The text box has no focus here, so this covers the rules
    // for a card nobody is typing in: it closes a second after the pointer leaves, an empty capture ends,
    // typed text (and its error) stays, a send in flight holds the card, and Done closes by itself.
    const holdDir = path.join(scratch, 'hold');
    fs.mkdirSync(holdDir, { recursive: true });
    const driver = String.raw`
$tick = { [void]$uiTimer.GetType().GetMethod('OnTick', [System.Reflection.BindingFlags]'NonPublic,Instance').Invoke($uiTimer, @([EventArgs]::Empty)) }
function Run-For([int]$ms) { $end = (Get-Date).AddMilliseconds($ms); while ((Get-Date) -lt $end) { Start-Sleep -Milliseconds 30; & $tick } }
function Show-State([string]$label) {
  $mode = if ($null -ne $script:quickCapture) { [string]$script:quickCapture.Mode } else { 'none' }
  "state $label expanded=$($script:expanded) capture=$mode text=$($tb.Text)"
}
function Open-Card { $script:testInside = $true; Run-For 400 }
function Set-State([string]$Mode, [string]$Text) {
  $tb.Text = $Text
  $script:quickCapture = [pscustomobject]@{ Mode = $Mode; Message = 'm'; Preview = ''; Until = (Get-Date).AddSeconds(3) }
}
Open-Card
Start-Capture
Show-State started
$tb.Text = 'half a note'
$script:testInside = $false
Run-For 400
Show-State typed-just-left
Run-For 2200
Show-State typed-later
Open-Card
Show-State typed-reopened
Set-State edit ''
$script:testInside = $false
Run-For 2400
Show-State empty
Open-Card
Set-State error 'failed note'
$script:testInside = $false
Run-For 2400
Show-State error-with-text
Open-Card
Set-State error ''
$script:testInside = $false
Run-For 2400
Show-State error-empty
Open-Card
Set-State saving 'sending'
$script:testInside = $false
Run-For 2400
Show-State saving
Set-State error 'sending'
Run-For 2400
Show-State saving-failed
Open-Card
Set-State done ''
$script:testInside = $false
Run-For 2400
Show-State done
$form.Close()
`;
    const anchors = ['$inside = $form.Bounds.Contains([System.Windows.Forms.Cursor]::Position)', '[void]$form.ShowDialog()'];
    for (const a of anchors) assert.ok(source.includes(a), 'the window code still has: ' + a);
    fs.writeFileSync(path.join(holdDir, 'dodd-health.ps1'), source
      .replace(anchors[0], () => '$inside = [bool]$script:testInside')
      .replace(anchors[1], () => driver));
    const holdWs = path.join(scratch, 'hold-ws');
    fs.mkdirSync(path.join(holdWs, '.dodd'), { recursive: true });
    const states = Object.fromEntries((await run('powershell.exe', ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', path.join(holdDir, 'dodd-health.ps1'), '-Workspace', holdWs, '-ApiUrl', 'http://127.0.0.1:9'], { encoding: 'utf8', timeout: 120_000 })).stdout
      .split(/\r?\n/).map((l) => l.match(/^state (\S+) expanded=(\S+) capture=(\S+) text=(.*)$/)).filter(Boolean)
      .map((m) => [m[1], { open: m[2] === 'True', mode: m[3], text: m[4] }]));
    assert.deepEqual(states.started, { open: true, mode: 'edit', text: '' }, 'Quick capture starts: the state keeps its Mode');
    assert.deepEqual(states['typed-just-left'], { open: true, mode: 'edit', text: 'half a note' }, 'the card waits the close delay');
    assert.deepEqual(states['typed-later'], { open: false, mode: 'edit', text: 'half a note' }, 'no focus in the box: the card closes, the text stays');
    assert.deepEqual(states['typed-reopened'], { open: true, mode: 'edit', text: 'half a note' }, 'the text shows again when the card opens');
    assert.deepEqual(states.empty, { open: false, mode: 'none', text: '' }, 'an empty capture ends when the card closes');
    assert.deepEqual(states['error-with-text'], { open: false, mode: 'error', text: 'failed note' }, 'an error does not hold the card; the unsent text stays');
    assert.deepEqual(states['error-empty'], { open: false, mode: 'none', text: '' }, 'an error with nothing typed ends');
    assert.deepEqual(states.saving, { open: true, mode: 'saving', text: 'sending' }, 'a send in flight holds the card');
    assert.deepEqual(states['saving-failed'], { open: false, mode: 'error', text: 'sending' }, 'a failed send does not hold it');
    assert.equal(states.done.open, false, 'Done closes with the card');
    console.log('widget selftest: capture hold ok');
  }

  if (part === 4) {
    // 15. The window's drawing code runs for each state: -Render writes the bar and the card (and,
    // with the dashboard up, the card with capture open) as PNG files at their pixel size.
    const renderAt = async (apiUrl, extra = []) => {
      const dir = fs.mkdtempSync(path.join(scratch, 'render-'));
      const r = await run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-Render', dir, '-Workspace', ws, '-ApiUrl', apiUrl, ...extra], { encoding: 'utf8' });
      const files = fs.readdirSync(dir).sort();
      for (const f of files) assert.deepEqual([...fs.readFileSync(path.join(dir, f)).subarray(0, 8)], [137, 80, 78, 71, 13, 10, 26, 10], `${f} is a PNG`);
      return { dir, files, out: r.stdout };
    };
    let shot = await renderAt(api);
    assert.deepEqual(shot.files, ['card-capture.png', 'card-captured.png', 'card.png', 'pill.png']);
    assert.match(shot.out, /rendered pill\.png \d+x32/);
    shot = await renderAt('http://127.0.0.1:9');
    assert.deepEqual(shot.files, ['card.png', 'pill.png']);
    shot = await renderAt('http://127.0.0.1:9', ['-RenderState', 'checking']);
    assert.deepEqual(shot.files, ['card.png', 'pill.png']);
    // DPI: the same layout drawn at 125% and 150% is that many device pixels, not a stretched 96-dpi
    // picture; at 1 it is unchanged.
    const sizes = (out) => Object.fromEntries([...out.matchAll(/rendered (\S+) (\d+)x(\d+) at scale ([\d.]+)/g)].map((m) => [m[1], { w: Number(m[2]), h: Number(m[3]), s: Number(m[4]) }]));
    const at1 = sizes((await renderAt(api)).out);
    assert.equal(at1['pill.png'].s, 1);
    for (const scale of [1.25, 1.5]) {
      const big = sizes((await renderAt(api, ['-RenderScale', String(scale)])).out);
      for (const f of ['pill.png', 'card.png', 'card-capture.png']) {
        assert.equal(big[f].s, scale, `${f} at ${scale}`);
        assert.equal(big[f].w, Math.round(at1[f].w * scale), `${f} width at ${scale}`);
        assert.equal(big[f].h, Math.round(at1[f].h * scale), `${f} height at ${scale}`);
      }
    }
    // The logo in the bar and the card: a platinum ring with the green macron, never one colour.
    shot = await renderAt(api, ['-RenderScale', '2']);
    const colours = async (file, points) => {
      const read = points.map(([x, y]) => `$b.GetPixel(${x}, ${y}).ToArgb().ToString('X8').Substring(2)`).join('; ');
      const r = await run('powershell.exe', ['-NoProfile', '-Command', `Add-Type -AssemblyName System.Drawing; $b = New-Object System.Drawing.Bitmap '${path.join(shot.dir, file).replaceAll("'", "''")}'; ${read}; $b.Dispose()`], { encoding: 'utf8' });
      return r.stdout.trim().split(/\s+/);
    };
    for (const [file, macron, ring] of [['pill.png', [36, 20], [26, 36]], ['card.png', [44, 32], [34, 48]]]) {
      assert.deepEqual(await colours(file, [macron, ring]), ['42DDA0', 'DFEAE8'], `${file}: a green macron over a platinum ring`);
    }
    console.log('widget selftest: render ok');

    // 16. What the pictures say (-Render also lists their text): the bar leads with the total and
    // always says a source could not be read; the card says what its overflow link counts, keeps a
    // long question whole on two lines, and wraps the explanation of a foreign or unconfirmed dashboard.
    const textOf = (out, name) => [...out.matchAll(new RegExp(`^text ${esc(name)}: (.*)$`, 'gm'))].map((m) => m[1].replace(/\r$/, ''));
    const clarity = { ...answers };
    answers['/api/decisions'] = { decisions: [{ id: 'Q-9', question: 'Ship Orbit 2.8.1 on Friday or wait for the vendor patch?' }] };
    answers['/api/tasks?open=1'] = 500;
    answers['/api/jobs'] = Array.from({ length: 8 }, (_, i) => job(`j${i}`, `Job ${i}`, st({ consecutiveFailures: 8 - i, lastRun: { status: 'failed' } })));
    shot = await renderAt(api);
    const bar = textOf(shot.out, 'pill.png');
    assert.ok(bar.includes('12 need you \u00b7'), `the bar leads with the total: ${bar}`);
    assert.ok(bar.some((t) => /could not read tasks/.test(t)), `the bar says a source failed: ${bar}`);
    assert.ok(bar.includes('Job 0 \u00b7 8 failed runs'), `failed runs are spelled out: ${bar}`);
    assert.ok(bar.some((t) => /\+\d+ more items?$/.test(t)), `the bar's overflow says what it counts: ${bar}`);
    assert.ok(!bar.some((t) => /\u00d78|\+\d+ more$/.test(t)), 'no bare count');
    // A long job name is shortened before its failed-run count is: the count stays whole.
    answers['/api/jobs'] = [job('long', 'A scheduled job whose name is far too long for the bar', st({ consecutiveFailures: 3, lastRun: { status: 'failed' } }))];
    const longBar = textOf((await renderAt(api)).out, 'pill.png');
    assert.ok(longBar.some((t) => t.endsWith('\u00b7 3 failed runs') && t.includes('\u2026')), `the name is cut, the count is not: ${longBar}`);
    answers['/api/jobs'] = Array.from({ length: 8 }, (_, i) => job(`j${i}`, `Job ${i}`, st({ consecutiveFailures: 8 - i, lastRun: { status: 'failed' } })));
    const card = textOf(shot.out, 'card.png');
    assert.ok(card.includes('Show 4 remaining items in Overview'), `the overflow link says what it counts: ${card}`);
    assert.ok(card.includes('Open Overview') && !card.some((t) => /Today/.test(t)), `the start page has its name: ${card}`);
    assert.ok(card.some((t) => /Could not read: tasks/.test(t)), 'the card names the failed source');
    // The long question: two lines at the row's full width (a short list, so it is among the rows shown).
    answers['/api/jobs'] = [job('j0', 'Job 0', st({ consecutiveFailures: 3, lastRun: { status: 'failed' } }))];
    shot = await renderAt(api);
    const words = textOf(shot.out, 'card.png').join(' ');
    assert.match(words, /Ship Orbit 2\.8\.1 on Friday/);
    assert.match(words, /wait for the vendor patch\?/, 'the question keeps its alternative');
    assert.doesNotMatch(words, /Q-9/, 'the id is left to the opened record');
    assert.ok(!card.some((t) => t.endsWith('\u2026') && /Ship|vendor/.test(t)), 'the question is not cut');
    const foreignWs = path.join(scratch, 'other-ws');
    fs.mkdirSync(foreignWs, { recursive: true });
    answers['/api/workspace-config'] = { path: path.join(foreignWs, 'dodd.config.yaml'), error: null };
    shot = await renderAt(api);
    const foreignCard = textOf(shot.out, 'card.png');
    assert.ok(foreignCard.length >= 4 && foreignCard.some((t) => /serves another workspace|so nothing from it/.test(t)), `the explanation is wrapped, not one cut line: ${foreignCard}`);
    assert.ok(!foreignCard.some((t) => t.endsWith('\u2026')), 'and not cut');
    Object.assign(answers, clarity);
    console.log('widget selftest: clarity ok');
  }

  if (part === 5) {
    // 17. The window never waits for the dashboard or for node: a refresh runs in the background. The window's
    // own code again, never shown, its clocks ticked by hand, with a stand-in dashboard whose answers begin
    // late or stop halfway, and an update-status.mjs that does not end.
    const mode = {};
    const asked = [];
    let open = 0;
    const slowWs = path.join(scratch, 'slow-ws');
    const checkFile = path.join(slowWs, '.dodd', 'cache', 'updates', 'release-check.json');
    fs.mkdirSync(path.dirname(checkFile), { recursive: true });
    const slowCore = path.join(scratch, 'slow-core');
    fs.mkdirSync(path.join(slowCore, 'ops', 'scripts'), { recursive: true });
    fs.writeFileSync(path.join(slowCore, 'package.json'), '{"version":"1.0.0"}');
    const nodePids = path.join(scratch, 'node-pids.txt');
    fs.writeFileSync(path.join(slowCore, 'ops', 'scripts', 'update-status.mjs'), 'import fs from "node:fs";\nfs.appendFileSync(process.env.STUB_PIDS, process.pid + "\\n");\nsetTimeout(() => {}, 90_000);\n');
    const quiet = { ...answers, '/api/workspace-config': { path: path.join(slowWs, 'dodd.config.yaml'), error: null } };
    const slowServer = http.createServer((req, res) => {
      if (req.url.startsWith('/set/')) {
        for (const k of Object.keys(mode)) delete mode[k];
        const name = req.url.slice(5);
        if (name === 'slow' || name === 'closing') {
          Object.assign(mode, { '/api/decisions': 'late', '/api/jobs/pause': 'half' });
          // A new file, so node is asked again.
          fs.writeFileSync(checkFile, JSON.stringify({ checkedAt: new Date().toISOString(), case: name, repos: [{ kind: 'core', name: 'dodd-core', current: '1.0.0', latest: '1.0.0', newer: [] }] }));
        } else if (name === 'silent') mode['/api/jobs'] = 'late';
        else if (name === 'cut') mode['/api/jobs'] = 'half';
        else if (name === 'no-jobs') mode['/api/jobs'] = 'empty';
        else if (name === 'broken') mode['/api/jobs'] = 'broken';
        return res.end('ok');
      }
      asked.push(req.url);
      const how = mode[req.url];
      if (how === 'late' || how === 'half') {
        open++;
        req.socket.once('close', () => { open--; });
        if (how === 'late') return undefined;
        res.writeHead(200, { 'content-type': 'application/json' });
        return res.write('{"paused":');
      }
      res.writeHead(200, { 'content-type': 'application/json; charset=utf-8' });
      return res.end(JSON.stringify(how === 'empty' ? [] : how === 'broken' ? [job('odd', 'Odd', st({ lastRun: { status: 'running', startedAt: 'no date' } }))] : quiet[req.url]));
    });
    await new Promise((r) => slowServer.listen(0, '127.0.0.1', r));
    const driver = String.raw`
$hand = [System.Reflection.BindingFlags]'NonPublic,Instance'
$script:longest = 0
function Timed([scriptblock]$What) {
  $w = [System.Diagnostics.Stopwatch]::StartNew(); $null = & $What
  if ($w.ElapsedMilliseconds -gt $script:longest) { $script:longest = $w.ElapsedMilliseconds }
}
function Tick($Clock) { Timed { [void]$Clock.GetType().GetMethod('OnTick', $hand).Invoke($Clock, @([EventArgs]::Empty)) } }
function Run-For([int]$Ms) { $w = [System.Diagnostics.Stopwatch]::StartNew(); while ($w.ElapsedMilliseconds -lt $Ms) { Start-Sleep -Milliseconds 15; Tick $uiTimer } }
function Run-Round { $w = [System.Diagnostics.Stopwatch]::StartNew(); while ($script:round -and $w.Elapsed.TotalSeconds -lt 40) { Start-Sleep -Milliseconds 15; Tick $uiTimer }; return $w.ElapsedMilliseconds }
function Set-Mode([string]$Name) { $null = Invoke-WebRequest -Uri "$ApiUrl/set/$Name" -UseBasicParsing }
function Show-Case([string]$Label, [int]$Ms = 0) {
  "case $Label state=$($script:model.State) needs=$(@($script:model.Needs).Count) partial=$(@($script:model.Partial) -join '+') running=$([bool]$script:round) ms=$Ms longest=$($script:longest) open=$($script:expanded -and $script:animT -ge 1)"
  $script:longest = 0
}
Timed { [void]$form.GetType().GetMethod('OnShown', $hand).Invoke($form, @([EventArgs]::Empty)) }
$timer.Stop(); $uiTimer.Stop()
Show-Case shown
$ms = Run-Round
Show-Case first $ms
Set-Mode slow
Tick $timer
Run-For 1500
$script:testInside = $true
Run-For 400
Tick $timer
Tick $timer
Show-Case waiting
"interval $($uiTimer.Interval)"
$script:testInside = $false
$ms = Run-Round
Show-Case late $ms
Run-For 1500
"interval $($uiTimer.Interval)"
[void]$form.GetType().GetMethod('OnMouseEnter', $hand).Invoke($form, @([EventArgs]::Empty))
"interval $($uiTimer.Interval)"
Set-Mode ok
Tick $timer
Update-View -ForceSlow
Update-View -ForceSlow
$null = Run-Round
Show-Case again
Set-Mode silent
Tick $timer
$ms = Run-Round
Show-Case silent $ms
Set-Mode cut
Tick $timer
$ms = Run-Round
Show-Case cut $ms
Set-Mode no-jobs
foreach ($n in 1..20) { Tick $timer; $null = Run-Round }
Show-Case no-jobs
Set-Mode broken
Update-View -ForceSlow
$null = Run-Round
Show-Case broken
"lists asked again $(((Get-Date) - $script:slowAt).TotalSeconds -ge $SlowEverySeconds)"
Set-Mode ok
Invoke-Hit ([pscustomobject]@{ Action = 'retry' })
"flash [$($script:flash.Id)]"
$null = Run-Round
Show-Case recovered
"flash [$($script:flash.Id)]"
Start-Sleep -Milliseconds 400
$script:testInside = $true
Tick $uiTimer
"first step short $($script:animT -gt 0 -and $script:animT -lt 0.5)"
$script:testInside = $false
Run-For 1600
$script:drag = @{ Start = [System.Windows.Forms.Cursor]::Position; Origin = $form.Location; Moved = $false }
Tick $uiTimer
"interval $($uiTimer.Interval)"
$script:drag = $null
Set-Mode closing
Tick $timer
Run-For 1500
Show-Case closing
[Console]::Out.Flush()
$form.Close()
`;
    const windowAnchors = ['$inside = $form.Bounds.Contains([System.Windows.Forms.Cursor]::Position)', '[void]$form.ShowDialog()'];
    const source = fs.readFileSync(SCRIPT, 'utf8');
    for (const a of windowAnchors) assert.ok(source.includes(a), 'the window code still has: ' + a);
    const slowDir = path.join(scratch, 'slow');
    fs.mkdirSync(slowDir);
    fs.writeFileSync(path.join(slowDir, 'dodd-health.ps1'), source.replace(windowAnchors[0], () => '$inside = [bool]$script:testInside').replace(windowAnchors[1], () => driver));
    const slowUrl = urlOf(slowServer);
    let text = '';
    let closing = 0;
    const child = spawn('powershell.exe', ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', path.join(slowDir, 'dodd-health.ps1'), '-Workspace', slowWs, '-ApiUrl', slowUrl, '-CoreRoot', slowCore, '-Node', process.execPath], { windowsHide: true, stdio: ['ignore', 'pipe', 'inherit'], env: { ...process.env, STUB_PIDS: nodePids } });
    child.stdout.setEncoding('utf8');
    child.stdout.on('data', (d) => { text += d; if (!closing && text.includes('case closing')) closing = Date.now(); });
    const guard = setTimeout(() => child.kill(), 180_000);
    try {
      await new Promise((r) => child.once('close', r));
      const closed = Date.now() - closing;
      const cases = Object.fromEntries([...text.matchAll(/^case (\S+) state=(\S+) needs=(\d+) partial=(.*?) running=(\S+) ms=(\d+) longest=(\d+) open=(\S+)/gm)]
        .map((m) => [m[1], { state: m[2], needs: Number(m[3]), partial: m[4], running: m[5] === 'True', ms: Number(m[6]), longest: Number(m[7]), open: m[8] === 'True' }]));
      assert.ok(cases.closing, 'the window code ran to its end: ' + text);
      // Each limit is five seconds and more, so a step that waited would be far above this.
      for (const [name, c] of Object.entries(cases)) assert.ok(c.longest < 1500, `no step of the window waits (${name}: ${c.longest} ms)`);
      assert.equal(cases.shown.state, 'checking', 'the window is there before the first answer');
      assert.deepEqual([cases.first.state, cases.first.needs, cases.first.partial], ['up', 6, ''], 'then the numbers appear');
      assert.deepEqual([cases.waiting.state, cases.waiting.needs, cases.waiting.partial, cases.waiting.running], ['up', 6, '', true], 'the old picture stays while an answer is missing');
      assert.equal(cases.waiting.open, true, 'and the card opens as usual');
      assert.deepEqual([cases.late.state, cases.late.needs, cases.late.partial], ['up', 4, 'scheduler+installed versions+decisions'], 'late answers are named');
      for (const name of ['late', 'silent', 'cut']) assert.ok(cases[name].ms < 7000, `${name}: the refresh ends after the limit of its answers (${cases[name].ms} ms)`);
      assert.deepEqual([cases.again.state, cases.again.partial], ['up', 'installed versions'], 'the next refresh has the answers again; node is asked again later');
      assert.equal(cases.silent.state, 'down');
      assert.equal(cases.cut.state, 'down');
      assert.equal(cases['no-jobs'].state, 'up', 'a dashboard with no jobs is up');
      // An answer that the widget can't work with ends its refresh, not the next one.
      assert.deepEqual([cases.broken.running, cases.recovered.state, cases.recovered.needs], [false, 'up', 6], 'after an error the next refresh works');
      assert.match(text, /^lists asked again True/m, 'and asks for the lists again');
      assert.deepEqual([...text.matchAll(/^flash \[(.*)\]/gm)].map((m) => m[1]), ['retry', ''], '"Checking" until the answer is there');
      assert.match(text, /^first step short True/m, 'after a rest the card opens smoothly');
      // One each: first, slow (two more ticks start nothing), again and the one that was asked for twice, silent, cut, 20, broken, recovered, closing.
      assert.equal(asked.filter((u) => u === '/api/jobs').length, 29, 'one refresh at a time');
      // The clock rests while the bar is closed; the open card, the arriving pointer and a drag make it fast.
      assert.deepEqual([...text.matchAll(/^interval (\d+)/gm)].map((m) => Number(m[1])), [16, 100, 16, 16]);
      assert.ok(closed < 4000, `closing during a refresh does not wait for it (${closed} ms)`);
      await new Promise((r) => setTimeout(r, 500));
      assert.equal(open, 0, 'no request stays open');
      const pids = fs.readFileSync(nodePids, 'utf8').trim().split('\n').map(Number);
      assert.equal(pids.length, 2, 'node was asked once for each new file');
      for (const pid of pids) assert.throws(() => process.kill(pid, 0), 'the node that did not answer was ended');
      console.log(`widget selftest: refresh in the background ok (longest step ${Math.max(...Object.values(cases).map((c) => c.longest))} ms)`);
    } finally {
      clearTimeout(guard);
      slowServer.closeAllConnections();
      slowServer.close();
    }
  }
} finally {
  server.close();
  fs.rmSync(scratch, { recursive: true, force: true });
}
