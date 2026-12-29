const { spawn } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const DEFAULT_PORT = 38472;
// Windows' own cmd and PowerShell, by their full paths.
const SYSTEM32 = path.win32.join(process.env.SystemRoot || "C:\\Windows", "System32");
const CMD = path.win32.join(SYSTEM32, "cmd.exe");
const POWERSHELL = path.win32.join(SYSTEM32, "WindowsPowerShell", "v1.0", "powershell.exe");

// The plan to start the widget, null when it is off (not Windows, DODD_WIDGET=0), or
// { skip } when it cannot bind to this exact workspace and port. The widget watches the
// dashboard at -ApiUrl and opens its pages at -OpenUrl, both on the port the dashboard
// listens on; a port the widget cannot be given is skipped, never guessed.
function widgetPlan({ platform, env, coreRoot, workspace, moduleRoot, node, port }) {
  if (platform !== "win32" || env.DODD_WIDGET === "0") return null;
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    return { skip: `the dashboard port ${String(port)} is not a valid port` };
  }
  if (typeof workspace !== "string" || !path.win32.isAbsolute(workspace)) {
    return { skip: "the workspace is not an absolute path, so the widget cannot be bound to it" };
  }
  const script = path.join(moduleRoot, "dodd-health.ps1");
  if (!fs.existsSync(script)) throw new Error("The installed widget script is missing.");
  const quote = value => {
    if (/["%\r\n]/.test(value)) throw new Error("The widget cannot start from a path containing quotes, percent signs or newlines.");
    return `"${value}"`;
  };
  const url = `http://127.0.0.1:${port}`;
  // The default port keeps the links the workspace configures (public URL, open.bat).
  const open = port === DEFAULT_PORT ? "" : ` -OpenUrl ${quote(url)}`;
  const command = `start "" ${quote(POWERSHELL)} -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File ${quote(script)} -Workspace ${quote(workspace)} -ApiUrl ${quote(url)}${open} -CoreRoot ${quote(coreRoot)} -Node ${quote(node)}`;
  return { command: CMD, args: ["/d", "/v:off", "/c", command] };
}

exports.widgetPlan = widgetPlan;
exports.startDashboard = function startDashboard(options) {
  const plan = widgetPlan(options);
  if (!plan) return;
  if (plan.skip) {
    console.error(`[dodd] health widget not started: ${plan.skip}.`);
    return;
  }
  // The separate console lets the widget outlive the dashboard.
  const child = spawn(plan.command, plan.args, {
    detached: true, windowsVerbatimArguments: true, stdio: "ignore",
    windowsHide: true, env: options.env,
  });
  child.on("error", error => console.error("[dodd] health widget failed to start:", error.message));
  child.unref();
};
