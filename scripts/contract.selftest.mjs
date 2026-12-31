#!/usr/bin/env node
// The pack's manifest against the core's pack host: it parses as dodd.pack/1, the gate
// reports the pack active on Windows inside host.core and holds it elsewhere, the startup
// part is a declared contribution, and the core's update runs the stop script only for the
// pack's own workspace while the pack loads. DODD_CORE_ROOT names the core checkout.
// The gate takes the platform as an input, so these checks run on every platform. The core's stop
// hook asks the gate about the real platform, which holds this pack off Windows, so the stop
// check runs on Windows only.
//
//   DODD_CORE_ROOT=<core> node scripts/contract.selftest.mjs

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath, pathToFileURL } from "node:url";

const PACK = fileURLToPath(new URL("..", import.meta.url));
const CORE = process.env.DODD_CORE_ROOT?.trim();
if (!CORE) throw new Error("Set DODD_CORE_ROOT to a Dodd core checkout.");
const fromCore = (...rel) => import(pathToFileURL(path.join(CORE, ...rel)).href);
// The pack has no dependencies of its own: YAML comes from the core.
const YAML = createRequire(path.join(CORE, "packages", "core-lib", "package.json"))("yaml");
const { parsePackManifest } = await fromCore("packages", "core-lib", "src", "pack-host.mjs");
const { gatePacks } = await fromCore("packages", "core-lib", "src", "pack-gate.mjs");
const { mapModuleParts } = await fromCore("packages", "core-lib", "src", "pack-contributions.mjs");
const { stopDashboardExtensions } = await fromCore("ops", "scripts", "lib", "dashboard-extension-stop.mjs");

let pass = 0;
let total = 0;
function check(name, cond, detail = "") {
  total++;
  if (cond) pass++;
  console.log(`${cond ? "OK  " : "FAIL"} ${name}${detail && !cond ? `  (${String(detail).slice(0, 400)})` : ""}`);
}

const manifestText = fs.readFileSync(path.join(PACK, "dodd.pack.yaml"), "utf8");
const parsed = parsePackManifest(manifestText);
check("dodd.pack.yaml is a valid dodd.pack/1 manifest", parsed.ok, JSON.stringify(parsed.errors));
const m = parsed.manifest ?? {};
const pkg = JSON.parse(fs.readFileSync(path.join(PACK, "package.json"), "utf8"));
check("id is widget", m.id === "widget", m.id);
check("manifest version equals package.json version", m.version === pkg.version, `${m.version} vs ${pkg.version}`);
check("uses pack API 1 and names no artifact", m.packApi === 1 && m.artifact === undefined);
check("runs on Windows only", JSON.stringify(m.platforms) === JSON.stringify(["win32"]), JSON.stringify(m.platforms));
check("requires no capabilities", m.requires?.capabilities?.length === 0);
for (const c of m.contributions ?? []) check(`contribution ${c.id}: entry ${c.entry} exists`, fs.existsSync(path.join(PACK, c.entry)));
for (const c of m.contributions ?? []) for (const f of c.files ?? []) check(`contribution ${c.id}: listed file ${f} exists`, fs.existsSync(path.join(PACK, f)));
const types = (m.contributions ?? []).map((c) => `${c.type}:${c.id}`).sort().join(",");
check("declares exactly the health-widget startup", types === "startup:health-widget", types);
const raw = YAML.parse(manifestText);
check("lists the core update-status script it calls", raw["x-core-internals"]?.scripts?.includes("ops/scripts/update-status.mjs") && fs.existsSync(path.join(CORE, "ops/scripts/update-status.mjs")), JSON.stringify(raw["x-core-internals"]));

// Every file the widget runs beside start.cjs is listed, so the installed identity covers it.
const moduleDir = path.join(PACK, "modules", "health-widget");
const listed = new Set((m.contributions?.[0]?.files ?? []).map((f) => path.basename(f)));
const runnable = fs.readdirSync(moduleDir).filter((f) => /\.(ps1|cmd|yaml)$/.test(f));
check("every .ps1, .cmd and module manifest file in the module is listed", runnable.every((f) => listed.has(f)), runnable.filter((f) => !listed.has(f)).join(", "));

const coreVersion = JSON.parse(fs.readFileSync(path.join(CORE, "package.json"), "utf8")).version;
const ws = fs.mkdtempSync(path.join(os.tmpdir(), "widget-pack-contract-"));
try {
  const moduleRoot = path.join(PACK, "modules");
  const packGate = (version, platform) => gatePacks({
    workspaceRoot: ws, coreRoot: CORE, coreVersion: version, platform, modules: [{ name: "health-widget", root: moduleRoot }],
  });
  for (const [version, supported] of [
    ["0.53.0", false],
    ["0.59.99", false],
    ["0.60.0", true],
    ["0.60.99", true],
    ["0.61.0", true],
    ["0.61.99", true],
    ["0.62.0", true],
    ["0.62.99", true],
    ["0.63.0", true],
    ["0.63.99", true],
    ["0.64.0", true],
    ["0.64.99", true],
    ["0.65.0", true],
    ["0.65.99", true],
    ["0.66.0", true],
    ["0.66.99", true],
    ["0.67.0", true],
    ["0.67.99", true],
    ["0.68.0", false],
  ]) {
    const candidate = packGate(version, "win32").decisions?.[0]?.folder;
    const compatible = candidate?.state === "active" && !candidate.held;
    const incompatible = candidate?.state === "incompatible" && candidate.held
      && candidate.reasons.some(({ code }) => code === "core-out-of-range");
    check(`core ${version} on Windows ${supported ? "activates" : "holds"} the pack`, supported ? compatible : incompatible, JSON.stringify(candidate?.reasons));
  }
  for (const platform of ["linux", "darwin"]) {
    const candidate = packGate(coreVersion, platform).decisions?.[0]?.folder;
    check(`core ${coreVersion} on ${platform} holds the pack as platform-unsupported`,
      candidate?.held === true && candidate.reasons.some(({ code }) => code === "platform-unsupported"), JSON.stringify(candidate?.reasons));
  }

  const gate = packGate(coreVersion, "win32");
  const folder = gate.decisions?.[0]?.folder;
  check(`core ${coreVersion} gate reports the pack active on Windows`, folder?.kind === "contract" && folder.state === "active" && !folder.held, `${folder?.kind} ${folder?.state} ${JSON.stringify(folder?.reasons)} ${JSON.stringify(gate.errors)}`);
  check("the gate reports no errors", (gate.errors ?? []).length === 0, JSON.stringify(gate.errors));
  check("the health-widget contribution is active", folder?.contributions?.get("health-widget")?.state === "active", JSON.stringify([...(folder?.contributions ?? [])]));

  const manifestFile = path.join(moduleDir, "dodd.module.yaml");
  const moduleManifest = YAML.parse(fs.readFileSync(manifestFile, "utf8"));
  const mapping = mapModuleParts({ folder, moduleDir, manifestFile, manifest: moduleManifest });
  check("module health-widget: mapped by the contract", mapping.mapped === true);
  check("module health-widget: its startup loads", mapping.startup === true, JSON.stringify(mapping));
  check("module health-widget: no undeclared parts", mapping.problems.length === 0, mapping.problems.map((p) => p.message).join(" | "));
  check("the module names stop.ps1 as its stop entry and the pack lists it", moduleManifest?.dashboardStartup?.stopEntry === "stop.ps1" && listed.has("stop.ps1"));

  // The core's update stops the widget of one workspace (Windows only: off Windows the gate
  // holds the pack, so the update runs no stop script, which is the right outcome there): its stop script runs once, with that
  // workspace, while the pack is active. The runner is a recorder; the script itself is covered
  // by the module's self-test.
  const workspace = path.join(ws, "workspace");
  fs.mkdirSync(workspace, { recursive: true });
  fs.writeFileSync(path.join(workspace, "dodd.config.yaml"), `moduleRoots:\n  - ${JSON.stringify(moduleRoot)}\n`);
  const stop = (core) => {
    const ran = [];
    const lines = [];
    stopDashboardExtensions(workspace, YAML, (line) => lines.push(line), {
      core, platform: "win32", run: (entry, forWorkspace) => ran.push({ entry: path.basename(entry), workspace: forWorkspace }),
    });
    return { ran, lines };
  };
  const stopped = stop(CORE);
  if (process.platform === "win32") {
    check("an update runs stop.ps1 once, for this workspace only",
      stopped.ran.length === 1 && stopped.ran[0].entry === "stop.ps1" && stopped.ran[0].workspace === path.resolve(workspace), JSON.stringify(stopped));
    check("an update's report says the widget was stopped", stopped.lines.some((l) => /Stopped dashboard extension health-widget/.test(l)), JSON.stringify(stopped.lines));
  } else {
    check("off Windows an update runs no stop script (the gate holds the pack)", stopped.ran.length === 0, JSON.stringify(stopped));
  }
} finally {
  fs.rmSync(ws, { recursive: true, force: true });
}

console.log(`\n${pass}/${total} passed`);
process.exit(pass === total ? 0 : 1);
