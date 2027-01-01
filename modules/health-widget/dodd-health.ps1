param(
  [string]$ApiUrl = '',
  [string]$OpenUrl = '',
  [string]$Workspace = '',
  [string]$CoreRoot = $env:DODD_CORE_ROOT,
  [string]$SettingsFile = '',
  [int]$EverySeconds = 60,
  [int]$SlowEverySeconds = 600,
  [string]$Node = '',
  [switch]$Probe,
  [switch]$Bind,
  [string]$Render = '',
  [string]$RenderState = '',
  [string]$Capture = '',
  [string]$CheckPaste = '',
  [switch]$CheckHold,
  [double]$RenderScale = 0
)

# The Dodd health widget: a small always-on-top Windows widget that says what needs the
# owner, in the dashboard's Carbon look (dark, flat, square tinted status tags). At rest it
# is a slim bar: the Dodd mark, the most urgent item by name (a failing job, a question, late
# tasks) and short counts of the rest. With the pointer on it, it opens into a card in place;
# one second after the pointer leaves, it closes again. The card lists "Needs you" (each row
# opens the dashboard page for it: the job, the late tasks, Review for questions and lessons,
# System > Versions for a release or a failed update), inbox and unread counts, and two
# buttons: Quick capture and Open dashboard. A click on the bar does nothing.
#
# The dashboard starts this installed pack when it boots, on
# Windows, unless DODD_WIDGET=0. By hand: start.cmd, restart.cmd, stop.ps1 in this folder.
#
# It reads: GET requests against the dashboard (ApiUrl), a few files under the workspace's
# .dodd folder and, while a recent update failure or a release-check result is on file,
# the read-only ops/scripts/update-status.mjs run with node (-Node, else node on PATH) for
# the installed versions. Its one write is Quick capture: POST /api/inbox, the dashboard's
# own capture, after checking that the dashboard still serves this workspace. It never
# triggers a job, answers a decision or starts an update. Drag it anywhere (bar or card);
# it remembers where and grows upward from the same bottom-left spot. Right-click: Refresh,
# mute failing jobs, Exit.
#
# -Probe prints one snapshot as text and exits, so the logic can be checked without the
# window (selftest.mjs does). -Render <folder> draws the bar and the card of one snapshot to
# PNG files at their real pixel size and exits (-RenderState checking draws the state before
# the first answer). -Capture <text> captures one note the way the card does and exits. -Bind
# does the same for the instance identity: it prints the workspace and dashboard address
# this widget binds to and stops this workspace's widgets bound to another address, then
# exits (see "One widget per workspace and address" below). -CheckHold prints what an open
# capture does to the card (holds it open, ends, or keeps the typed text), for the self-test.
#
# Jobs: enabled jobs run by the scheduler (managedBy jobs); failing = last run failed or
# running over 30 minutes; late jobs are counted apart; muted jobs are left out.
# Dashboard "updating" is a guess: the dashboard is down and an update log is under 5
# minutes old (the update status file is only written when an update ends).
# A release shows only while it is newer than the installed version: release-check.json
# is written once a day, so after an update its list is stale until the next check.
#
# ApiUrl is -ApiUrl, else DODD_DASHBOARD_URL (what the MCP server reads), else
# http://127.0.0.1:38472. The workspace is -Workspace, else DODD_HOME. Machine state (the
# saved position, the muted jobs) is kept in <workspace>\.dodd\widget.
#
# The page links use the workspace's own address, found in order:
#   1. -OpenUrl, if given
#   2. DASHBOARD_PUBLIC_URL, from the environment, else from the workspace's .env
#   3. the DODD_URL environment variable
#   4. the "set DODD_URL=..." line in the workspace's open.bat (with or without a
#      leading "if not defined DODD_URL"; REM lines are ignored)
#   5. -ApiUrl (the local port)
#
# This file stays ASCII: Windows PowerShell 5.1 reads a script without a BOM as ANSI, so
# every other character is written as [char]0x....

# Only a widget started with an explicit -ApiUrl (the dashboard's start) may replace another of its workspace.
$apiExplicit = [bool]($PSBoundParameters.ContainsKey('ApiUrl') -and $ApiUrl)
if (-not $ApiUrl) {
  $ApiUrl = if ($env:DODD_DASHBOARD_URL) { $env:DODD_DASHBOARD_URL.TrimEnd('/') } else { 'http://127.0.0.1:38472' }
}
if (-not $Workspace -and $env:DODD_HOME) { $Workspace = $env:DODD_HOME }
$StateDir = if ($Workspace) { Join-Path $Workspace '.dodd\widget' } else { Join-Path $env:LOCALAPPDATA 'dodd-widget' }
if (-not $SettingsFile) { $SettingsFile = Join-Path $StateDir 'settings.json' }
$LogFile = Join-Path $StateDir 'widget.log'
$maxRows = 6

# Characters the widget shows (see the ASCII note above).
$dot = [string][char]0x00B7
$sep = " $dot "
$times = [string][char]0x00D7
$ellipsis = [string][char]0x2026
$glyph = @{
  ok = [string][char]0x2713; bad = [string][char]0x2298; clock = [string][char]0x25F7; half = [string][char]0x25D0
  ring = [string][char]0x25CB; pause = [string][char]0x2016; up = [string][char]0x2191; ask = '?'; warn = [string][char]0x26A0
}

function Write-WidgetLog {
  param([string]$Message)
  try {
    $null = New-Item -ItemType Directory -Force -Path $StateDir
    if ((Test-Path -LiteralPath $LogFile) -and ((Get-Item -LiteralPath $LogFile).Length -gt 65536)) {
      $tail = Get-Content -LiteralPath $LogFile -Tail 100 -ErrorAction SilentlyContinue
      Set-Content -LiteralPath $LogFile -Value $tail -Encoding UTF8
    }
    Add-Content -LiteralPath $LogFile -Value ("{0} {1}" -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8
  } catch { }
}

# One key's value from the workspace's .env (only that line is read).
function Get-EnvFileValue {
  param([string]$Key)
  if (-not $Workspace) { return $null }
  $file = Join-Path $Workspace '.env'
  if (-not (Test-Path $file)) { return $null }
  foreach ($line in (Get-Content $file)) {
    if ($line -match "^\s*$Key\s*=\s*(.*?)\s*$") { return $Matches[1].Trim('"').Trim("'") }
  }
  return $null
}

function Resolve-OpenUrl {
  if ($OpenUrl) {
    return [pscustomobject]@{ Url = $OpenUrl.TrimEnd('/'); Source = '-OpenUrl' }
  }
  if ($env:DASHBOARD_PUBLIC_URL) {
    return [pscustomobject]@{ Url = $env:DASHBOARD_PUBLIC_URL.TrimEnd('/'); Source = 'DASHBOARD_PUBLIC_URL environment variable' }
  }
  $fromFile = Get-EnvFileValue 'DASHBOARD_PUBLIC_URL'
  if ($fromFile) {
    return [pscustomobject]@{ Url = $fromFile.TrimEnd('/'); Source = "DASHBOARD_PUBLIC_URL in the workspace .env" }
  }
  if ($env:DODD_URL) {
    return [pscustomobject]@{ Url = $env:DODD_URL.TrimEnd('/'); Source = 'DODD_URL environment variable' }
  }
  $bat = if ($Workspace) { Join-Path $Workspace 'open.bat' } else { '' }
  if ($bat -and (Test-Path $bat)) {
    foreach ($line in (Get-Content $bat)) {
      if ($line -match '^\s*(?:if\s+not\s+defined\s+DODD_URL\s+)?set\s+"?DODD_URL=([^"\s]+)') {
        return [pscustomobject]@{ Url = $Matches[1].TrimEnd('/'); Source = "open.bat in $Workspace" }
      }
    }
  }
  return [pscustomobject]@{ Url = $ApiUrl; Source = 'fallback: no DASHBOARD_PUBLIC_URL, DODD_URL or open.bat default' }
}

# One GET that nobody waits for: Start-Ask sends it, Step-Ask looks whether the answer is in ($true once it is
# read, failed or too late). The limit covers the whole answer, not only its beginning. Ok is $false without a
# usable answer; an empty list is one. The body is decoded as UTF-8 by hand, whatever the answer says it is.
function Start-Ask {
  param([string]$Url, [int]$TimeoutSec = 5)
  $ask = [pscustomobject]@{ Task = $null; Limit = $TimeoutSec + 2; Watch = [System.Diagnostics.Stopwatch]::StartNew(); Done = $false; Ok = $false; Value = $null }
  try { $ask.Task = (Get-Http $TimeoutSec).GetAsync($Url) } catch { $ask.Done = $true }
  return $ask
}

function Step-Ask {
  param($Ask)
  if ($Ask.Done) { return $true }
  # The client ends a request at its limit. One that it could not end is given up two seconds later.
  if (-not $Ask.Task.IsCompleted -and $Ask.Watch.Elapsed.TotalSeconds -lt $Ask.Limit) { return $false }
  if ($Ask.Task.Status -eq 'RanToCompletion') {
    $resp = $Ask.Task.Result
    try {
      if ($resp.IsSuccessStatusCode) {
        $Ask.Value = ConvertFrom-Json -InputObject ([System.Text.Encoding]::UTF8.GetString($resp.Content.ReadAsByteArrayAsync().Result))
        $Ask.Ok = $null -ne $Ask.Value
      }
    } catch { } finally { $resp.Dispose() }
  }
  $Ask.Task = $null
  $Ask.Done = $true
  return $true
}

# The same, waited for. Only for a start or a run without the window.
function Get-JsonAt {
  param([string]$Base, [string]$Path, [int]$TimeoutSec = 5)
  $ask = Start-Ask "$Base$Path" $TimeoutSec
  while (-not (Step-Ask $ask)) { Start-Sleep -Milliseconds 20 }
  return $ask.Value
}

function Get-Muted {
  $list = @()
  try {
    if (Test-Path $SettingsFile) {
      $s = Get-Content $SettingsFile -Raw | ConvertFrom-Json
      if ($s.muted) { $list = @($s.muted | ForEach-Object { [string]$_ }) }
    }
  } catch { }
  return $list
}

function Save-Muted {
  param([string[]]$Ids)
  $null = New-Item -ItemType Directory -Force -Path (Split-Path $SettingsFile)
  @{ muted = @($Ids) } | ConvertTo-Json | Set-Content -Path $SettingsFile -Encoding UTF8
}

function Get-JobHealth {
  param($Rows, [string[]]$Muted)
  $failing = @()
  $late = @()
  $mutedCount = 0
  $unread = 0
  $now = [DateTimeOffset]::UtcNow
  foreach ($row in $Rows) {
    $unread += [int]$row.unread
    $st = $row.state
    if (-not $st -or -not $st.enabled -or $st.managedBy -ne 'jobs') { continue }
    $status = if ($st.lastRun) { [string]$st.lastRun.status } else { '' }
    $streak = [int]$st.consecutiveFailures
    $kind = ''
    if ($status -eq 'failed') {
      $kind = 'failed'
    } elseif ($status -eq 'running' -and $st.lastRun.startedAt) {
      if (($now - [DateTimeOffset]::Parse([string]$st.lastRun.startedAt)).TotalMinutes -gt 30) { $kind = 'stuck' }
    }
    if (-not $kind -and $st.late) { $kind = 'late' }
    if (-not $kind) { continue }
    if ($Muted -contains [string]$row.id) { $mutedCount++; continue }
    $name = if ($row.name) { [string]$row.name } else { [string]$row.id }
    $item = [pscustomobject]@{ Id = [string]$row.id; Name = $name; Kind = $kind; Streak = $streak }
    if ($kind -eq 'late') { $late += $item } else { $failing += $item }
  }
  $failing = @($failing | Sort-Object @{ Expression = 'Streak'; Descending = $true }, Name)
  return [pscustomobject]@{ Failing = $failing; Late = $late; Muted = $mutedCount; Unread = $unread }
}

function Get-TaskCounts {
  param($Json)
  # Not in the user's calendar: in Thailand the year is 2569, and every task would be overdue.
  $today = (Get-Date).ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
  $overdue = 0
  $dueToday = 0
  foreach ($t in @($Json.tasks)) {
    if (-not $t.due) { continue }
    $d = [string]$t.due
    if ($d.Length -gt 10) { $d = $d.Substring(0, 10) }
    if ([string]::CompareOrdinal($d, $today) -lt 0) { $overdue++ }
    elseif ($d -eq $today) { $dueToday++ }
  }
  return [pscustomobject]@{ Overdue = $overdue; DueToday = $dueToday }
}

# The installed core's version from its package.json; $null when it cannot be read.
function Get-CoreVersion {
  if (-not $CoreRoot) { return $null }
  try { return [string]((Get-Content -LiteralPath (Join-Path $CoreRoot 'package.json') -Raw) | ConvertFrom-Json).version } catch { return $null }
}

# -1, 0 or 1 for two release versions (x.y.z, a leading v ignored). 0 when either cannot be
# read, so an unreadable version never claims a release.
function Compare-Version {
  param([string]$A, [string]$B)
  try { return ([version]($A -replace '^v', '')).CompareTo([version]($B -replace '^v', '')) } catch { return 0 }
}

# ops/scripts/update-status.mjs --json: the last update and CLI upgrade (and whether a later
# run superseded each, by the rule Dodd status uses, lib/update-receipts.mjs) and the
# installed version of the core and of each pack. It is asked again only when one of the
# files it depends on changes (or, after an answer it could not get, every
# -SlowEverySeconds). Anything that goes wrong (no node, a timeout, bad output) gives $null.
# Nobody waits for it: Start-InstallStatus starts node, Step-InstallStatus looks whether it is
# done and ends it after five seconds.
$script:installStatus = $null
function Start-InstallStatus {
  $files = @(
    (Join-Path $Workspace '.dodd\updates\status.json'),
    (Join-Path $Workspace '.dodd\updates\cli-status.json'),
    (Join-Path $Workspace '.dodd\cache\updates\release-check.json'),
    (Join-Path $Workspace 'dodd.config.yaml')
  )
  $key = ($files | ForEach-Object { if (Test-Path -LiteralPath $_) { (Get-Item -LiteralPath $_).LastWriteTimeUtc.Ticks } else { 0 } }) -join '|'
  $c = $script:installStatus
  if ($c -and $c.Key -eq $key -and ($c.Known -or ((Get-Date) - $c.At).TotalSeconds -lt $SlowEverySeconds)) { return $c }
  $job = [pscustomobject]@{ Key = $key; Value = $null; Known = $false; Late = $false; At = (Get-Date); Done = $false; Process = $null; Out = $null; Err = $null; Watch = [System.Diagnostics.Stopwatch]::StartNew() }
  $script:installStatus = $job
  try {
    if ($CoreRoot) {
      $exe = if ($Node) { $Node } else { (Get-Command node -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source }
      $statusScript = Join-Path $CoreRoot 'ops\scripts\update-status.mjs'
      $psi = New-Object System.Diagnostics.ProcessStartInfo
      $psi.FileName = $exe
      $psi.Arguments = '"{0}" --ws "{1}" --json' -f $statusScript, $Workspace.TrimEnd('\')
      $psi.UseShellExecute = $false
      $psi.CreateNoWindow = $true
      $psi.RedirectStandardOutput = $true
      $psi.RedirectStandardError = $true
      $job.Process = [System.Diagnostics.Process]::Start($psi)
      $job.Out = $job.Process.StandardOutput.ReadToEndAsync()
      $job.Err = $job.Process.StandardError.ReadToEndAsync()
    }
  } catch { }
  if (-not $job.Out -or -not $job.Err) { Close-InstallStatus $job }
  return $job
}

# $true once node has answered, failed or taken too long.
function Step-InstallStatus {
  param($Job)
  if (-not $Job -or $Job.Done) { return $true }
  $ended = $Job.Process.HasExited -and $Job.Out.IsCompleted -and $Job.Err.IsCompleted
  if (-not $ended -and $Job.Watch.Elapsed.TotalSeconds -lt 5) { return $false }
  if ($ended) {
    try {
      if ($Job.Process.ExitCode -eq 0) {
        $Job.Value = ConvertFrom-Json -InputObject $Job.Out.Result
        $Job.Known = $true
      }
    } catch { }
  } else { $Job.Late = $true }
  Close-InstallStatus $Job
  return $true
}

function Close-InstallStatus {
  param($Job)
  if ($Job.Process) {
    try { if (-not $Job.Process.HasExited) { $Job.Process.Kill() } } catch { }
    # A reader that still waits is left to the runtime: closing it here could wait for it.
    if ($Job.Out -and $Job.Out.IsCompleted) { $Job.Process.StandardOutput.Dispose() }
    if ($Job.Err -and $Job.Err.IsCompleted) { $Job.Process.StandardError.Dispose() }
    $Job.Process.Dispose()
  }
  $Job.Process = $null; $Job.Out = $null; $Job.Err = $null
  $Job.At = Get-Date
  $Job.Done = $true
}

# A repo's name as the owner reads it: the core, or a pack without its dodd-pack- prefix.
function Get-RepoLabel {
  param($Repo)
  if ($Repo.kind -eq 'core') { return 'Dodd core' }
  return (([string]$Repo.name) -replace '^dodd-pack-', '' -replace '^dodd-', '')
}

# The releases waiting for this install: a release-check entry counts only while its latest
# release is newer than the installed version (update-status.mjs names the core "core" and a
# pack by its folder name, as release-check does; the core's own package.json covers the core
# when node cannot be asked). A repo whose installed version is unknown keeps release-check's
# own verdict, marked unverified.
function Get-ReleasesWaiting {
  param($Check, $Status)
  $have = @{}
  if ($Status -and $Status.installed) {
    foreach ($r in @($Status.installed)) { if ($r.name -and $r.version) { $have[[string]$r.name] = [string]$r.version } }
  }
  if (-not $have.ContainsKey('core')) {
    $cv = Get-CoreVersion
    if ($cv) { $have['core'] = $cv }
  }
  $out = @()
  foreach ($r in @($Check.repos)) {
    if (-not $r.latest) { continue }
    $key = if ($r.kind -eq 'core') { 'core' } else { [string]$r.name }
    $latest = [string]$r.latest
    if ($have.ContainsKey($key)) {
      if ((Compare-Version $latest $have[$key]) -le 0) { continue }
      $from = $have[$key]
      $verified = $true
    } elseif (@($r.newer).Count -gt 0) {
      $from = [string]$r.current
      $verified = $false
    } else { continue }
    $out += [pscustomobject]@{ Name = [string]$r.name; Label = (Get-RepoLabel $r); From = $from; To = $latest; Verified = $verified }
  }
  return $out
}

# Files the dashboard's updater and release check leave under the workspace's .dodd. Start-UpdateInfo
# reads them and starts the question to node (Status) if they need it, Complete-UpdateInfo draws the
# conclusions once that is done.
function Start-UpdateInfo {
  $info = [pscustomobject]@{ Updating = $false; LastBad = ''; LastBadShort = ''; Releases = @(); ReleaseAgeDays = 0; Failure = $null; Check = $null; Status = $null }
  if (-not $Workspace) { return $info }
  $dir = Join-Path $Workspace '.dodd\updates'
  try {
    $log = Get-ChildItem $dir -Filter '*.log' -ErrorAction Stop | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($log -and ((Get-Date) - $log.LastWriteTime).TotalMinutes -lt 5) { $info.Updating = $true }
  } catch { }
  try {
    $st = Get-Content (Join-Path $dir 'status.json') -Raw -ErrorAction Stop | ConvertFrom-Json
    if (($st.state -eq 'failed' -or $st.state -eq 'rolled-back') -and ([DateTimeOffset]::UtcNow - [DateTimeOffset]::Parse([string]$st.at)).TotalHours -lt 24) { $info.Failure = [string]$st.state }
  } catch { }
  try { $info.Check = Get-Content (Join-Path $Workspace '.dodd\cache\updates\release-check.json') -Raw -ErrorAction Stop | ConvertFrom-Json } catch { }
  if ($info.Failure -or ($info.Check -and @($info.Check.repos | Where-Object { $_.latest }).Count -gt 0)) { $info.Status = Start-InstallStatus }
  return $info
}

function Complete-UpdateInfo {
  param($Info)
  $status = if ($Info.Status) { $Info.Status.Value } else { $null }
  if ($Info.Failure -and -not ($status -and $status.update -and $status.update.superseded -eq $true)) {
    $Info.LastBad = "Last update $($Info.Failure)"
    $Info.LastBadShort = if ($Info.Failure -eq 'failed') { 'update failed' } else { 'update rolled back' }
  }
  if ($Info.Check) {
    try {
      $Info.Releases = @(Get-ReleasesWaiting $Info.Check $status)
      $Info.ReleaseAgeDays = [int][Math]::Floor(([DateTimeOffset]::UtcNow - [DateTimeOffset]::Parse([string]$Info.Check.checkedAt)).TotalDays)
    } catch { }
  }
}

function Get-NormalPath([string]$Path) {
  $Path = "$Path".Trim().Trim('"').Trim()
  if (-not $Path) { return '' }
  if ($Path -match '^[A-Za-z]:$') { $Path += '\' }
  try { $Path = [System.IO.Path]::GetFullPath($Path) } catch { }
  return $Path.TrimEnd('\', '/').ToLowerInvariant()
}

function Get-CommandLineArgument([string]$CommandLine, [string]$Name) {
  if ($CommandLine -match "(?i)\s-$Name(?::|\s+)`"([^`"]*)`"") { return $Matches[1] }
  if ($CommandLine -match "(?i)\s-$Name(?::|\s+)([^\s`"]+)") { return $Matches[1] }
  return $null
}


# The folder with every link (junction, symlink) on its path resolved, so two names of one
# folder compare equal. A path that does not exist is returned as written.
function Get-RealPath([string]$Path) {
  $p = Get-NormalPath $Path
  if (-not $p) { return '' }
  $parts = $p -split '\\'
  $cur = $parts[0] + '\'
  for ($i = 1; $i -lt $parts.Count; $i++) {
    $next = Join-Path $cur $parts[$i]
    $item = Get-Item -LiteralPath $next -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType -and $item.Target) {
      $t = @($item.Target)[0]
      $next = if ([System.IO.Path]::IsPathRooted($t)) { $t } else { Join-Path $cur $t }
      $next = Get-NormalPath $next
    }
    $cur = $next
  }
  return (Get-NormalPath $cur)
}

# Does the dashboard at ApiUrl belong to this widget's workspace? Its /api/workspace-config names the
# dodd.config.yaml inside its workspace folder. 'n/a': no -Workspace to compare with. 'same' or 'other': the
# answer names a folder, and it is or is not this workspace. 'unconfirmed': no usable answer (an error, a
# timeout, no path), which fails closed like 'other' (nothing is shown) but is not claimed to be another workspace.
function Test-DashboardWorkspace {
  param($Config)
  if (-not $Workspace) { return 'n/a' }
  if (-not $Config -or -not $Config.path) { return 'unconfirmed' }
  if ((Get-RealPath (Split-Path -Parent ([string]$Config.path))) -eq (Get-RealPath $Workspace)) { return 'same' }
  return 'other'
}

# Task, inbox and lesson lists are bigger and change slowly: fetched every
# -SlowEverySeconds, not every tick.
$script:slow = $null
$script:slowAt = [DateTime]::MinValue

# One refresh, a round: Start-Round asks, Step-Round looks what has come in and never waits, so the window
# can call it from its clock. First the jobs and whose dashboard it is; the rest only from this workspace's
# own dashboard, all at once. Result is there when every answer is in or too late.
function Start-Round {
  param([switch]$ForceSlow)
  return [pscustomobject]@{
    Force = [bool]$ForceSlow; State = ''; Lists = $false; Result = $null; Update = (Start-UpdateInfo)
    Asks = @{ jobs = (Start-Ask "$ApiUrl/api/jobs"); config = (Start-Ask "$ApiUrl/api/workspace-config") }
  }
}

function Step-Round {
  param($Round)
  if ($Round.Result) { return $true }
  $asks = $Round.Asks
  $busy = [System.Diagnostics.Stopwatch]::StartNew()
  $waiting = -not (Step-InstallStatus $Round.Update.Status)
  foreach ($ask in @($asks.Values)) {
    if (-not (Step-Ask $ask)) { $waiting = $true }
    # Reading long answers takes time too: the rest at the next step.
    if ($busy.ElapsedMilliseconds -ge 50) { return $false }
  }
  if (-not $Round.State) {
    if (-not $asks.jobs.Done -or -not $asks.config.Done) { return $false }
    $Round.State = if (-not $asks.jobs.Ok) { 'down' } else {
      switch (Test-DashboardWorkspace $asks.config.Value) { 'other' { 'foreign' } 'unconfirmed' { 'unconfirmed' } default { 'up' } }
    }
    if ($Round.State -eq 'up') {
      $asks.pause = Start-Ask "$ApiUrl/api/jobs/pause"
      $asks.decisions = Start-Ask "$ApiUrl/api/decisions"
      if ($Round.Force -or -not $script:slow -or (((Get-Date) - $script:slowAt).TotalSeconds -ge $SlowEverySeconds)) {
        $Round.Lists = $true
        $script:slowAt = Get-Date
        $asks.tasks = Start-Ask "$ApiUrl/api/tasks?open=1" 15
        $asks.inbox = Start-Ask "$ApiUrl/api/inbox" 15
        $asks.lessons = Start-Ask "$ApiUrl/api/lessons" 15
      }
      return $false
    }
  }
  if ($waiting) { return $false }
  $Round.Result = Complete-Round $Round
  return $true
}

function Complete-Round {
  param($Round)
  $asks = $Round.Asks
  $snap = [ordered]@{
    Dashboard = $Round.State; Jobs = $null; Banners = @(); Decisions = $null
    Tasks = $null; Triage = $null; Releases = @(); ReleaseAgeDays = 0; Partial = @(); At = (Get-Date)
  }
  $update = $Round.Update
  Complete-UpdateInfo $update
  if ($Round.State -eq 'foreign' -or $Round.State -eq 'unconfirmed') { return [pscustomobject]$snap }
  if ($update.LastBad) { $snap.Banners += [pscustomobject]@{ Kind = 'update'; Text = $update.LastBad; Short = $update.LastBadShort; Tone = 'bad' } }
  if ($Round.State -eq 'down') {
    if ($update.Updating) { $snap.Dashboard = 'updating' }
    return [pscustomobject]$snap
  }
  $snap.Jobs = Get-JobHealth -Rows @($asks.jobs.Value) -Muted (Get-Muted)

  $pause = $asks.pause.Value
  if ($pause) {
    if ($pause.paused) { $snap.Banners += [pscustomobject]@{ Kind = 'paused'; Text = 'Scheduler paused'; Short = 'paused'; Tone = 'warn' } }
    elseif ($pause.schedulerRunning -eq $false) { $snap.Banners += [pscustomobject]@{ Kind = 'scheduler'; Text = 'Scheduler not running'; Short = 'scheduler off'; Tone = 'bad' } }
  } else { $snap.Partial += 'scheduler' }
  $cfg = $asks.config.Value
  if ($cfg -and $cfg.error) { $snap.Banners += [pscustomobject]@{ Kind = 'config'; Text = 'Config error: Claude jobs off'; Short = 'config error'; Tone = 'bad' } }
  $snap.Releases = @($update.Releases)
  $snap.ReleaseAgeDays = $update.ReleaseAgeDays
  if ($update.Status -and $update.Status.Late) { $snap.Partial += 'installed versions' }

  $dec = $asks.decisions.Value
  if ($dec) { $snap.Decisions = @(@($dec.decisions) | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Id = [string]$_.id; Question = [string]$_.question } }) }
  else { $snap.Partial += 'decisions' }

  if ($Round.Lists) {
    $script:slow = [pscustomobject]@{
      Tasks = $(if ($asks.tasks.Ok) { Get-TaskCounts $asks.tasks.Value })
      Inbox = $(if ($asks.inbox.Ok) { @($asks.inbox.Value.notes).Count })
      Lessons = $(if ($asks.lessons.Ok) { @($asks.lessons.Value.pending).Count })
    }
  }
  $snap.Tasks = $script:slow.Tasks
  if ($null -eq $script:slow.Tasks) { $snap.Partial += 'tasks' }
  if ($null -eq $script:slow.Inbox) { $snap.Partial += 'inbox' }
  if ($null -eq $script:slow.Lessons) { $snap.Partial += 'lessons' }
  $snap.Triage = [pscustomobject]@{ Inbox = $script:slow.Inbox; Lessons = $script:slow.Lessons; Unread = $snap.Jobs.Unread }
  return [pscustomobject]$snap
}

# A whole round, waited for: -Probe and -Render, which have no window to keep alive.
function Get-Snapshot {
  param([switch]$ForceSlow)
  $round = Start-Round -ForceSlow:$ForceSlow
  while (-not (Step-Round $round)) { Start-Sleep -Milliseconds 20 }
  return $round.Result
}

function New-Tag { param([string]$Word, [string]$Tone, [string]$Glyph) [pscustomobject]@{ Word = $Word; Tone = $Tone; Glyph = $Glyph } }

# One "Needs you" row. Group and Unit build the bar's short counts: a group with a Unit is
# counted ("2 failed", "3 questions"), one without shows its Short text. Weight is how many of
# the things the bar counts the row stands for (23 overdue tasks, 3 lessons, 1 failed job): the
# bar's total is their sum, so it is never smaller than a count beside it.
function New-Need {
  param([string]$Group, $Tag, [string]$Title, [string]$Detail, [string]$Path, [string]$Short = '', [string]$Unit = '', [string]$Units = '', [int]$Weight = 1)
  [pscustomobject]@{ Group = $Group; Tag = $Tag; Title = $Title; Detail = $Detail; Path = $Path; Short = $Short; Unit = $Unit; Units = $Units; Weight = $Weight }
}

function Get-Plural { param([int]$N, [string]$One, [string]$Many) if ($N -eq 1) { "$N $One" } else { "$N $Many" } }

# One snapshot to what the widget shows. The window, -Render and -Probe all use it.
#   Status   the dashboard's own tag (Up, Down, Updating, ...)
#   Pill     the bar: Tag, Title (the most urgent item), Rest (short counts of the others)
#   Needs    "Needs you" rows, most urgent first, each with the page it opens (or none)
#   More     rows left out of the card (it shows $maxRows)
#   Facts    small counts with a page each (inbox, unread reports, muted jobs)
#   Partial  the sources that could not be read: never shown as zero
#   Hints    lines of text for a dashboard that is not up
#   Actions  the card's buttons: capture, open, copy-start, retry
# Tones are names: ok, bad, warn, info, muted.
function Build-Model {
  param($S)
  $at = if ($S.At) { $S.At.ToString('HH:mm') } else { '' }
  $hostPort = $ApiUrl -replace '^https?://', ''
  $m = [ordered]@{
    State = [string]$S.Dashboard; Status = $null; Context = $hostPort; Pill = $null; Needs = @(); More = 0
    Facts = @(); Partial = @(); Hints = @(); Actions = @(); StartCommand = ''
  }

  if ($S.Dashboard -eq 'checking') {
    $m.Status = New-Tag 'Checking' 'muted' $glyph.ring
    $m.Pill = [pscustomobject]@{ Tag = $m.Status; Title = ''; Rest = @() }
    return [pscustomobject]$m
  }

  if ($S.Dashboard -ne 'up') {
    $m.Context = "$hostPort$($sep)checked $at"
    switch ($S.Dashboard) {
      'updating' {
        $m.Status = New-Tag 'Updating' 'info' $glyph.half
        $m.Hints += [pscustomobject]@{ Text = "An update is running. Checked again every $EverySeconds s."; Mono = $false }
        $pillText = 'back in a minute'
      }
      'foreign' {
        $m.Status = New-Tag 'Other workspace' 'bad' $glyph.bad
        $m.Hints += [pscustomobject]@{ Text = "$hostPort serves another workspace, so nothing from it is shown."; Mono = $false }
        $pillText = $hostPort
      }
      'unconfirmed' {
        $m.Status = New-Tag 'Unconfirmed' 'warn' $glyph.clock
        $m.Hints += [pscustomobject]@{ Text = "Could not confirm which workspace answers at $hostPort."; Mono = $false }
        $pillText = $hostPort
      }
      default {
        $m.Status = New-Tag 'Down' 'bad' $glyph.bad
        $m.Hints += [pscustomobject]@{ Text = "Not answering at $hostPort."; Mono = $false }
        $pillText = "not answering $hostPort"
        $bat = if ($Workspace) { Join-Path $Workspace 'start.bat' } else { '' }
        if ($bat -and (Test-Path -LiteralPath $bat)) {
          $m.StartCommand = "`"$bat`""
          $m.Hints += [pscustomobject]@{ Text = "Start it: $bat"; Mono = $true }
          $m.Actions += 'copy-start'
        } else {
          $m.Hints += [pscustomobject]@{ Text = 'Start it with start.bat in the workspace.'; Mono = $false }
        }
      }
    }
    $m.Actions += 'retry'
    foreach ($b in @($S.Banners)) { $m.Needs += New-Need $b.Kind (New-Tag 'Failed' $b.Tone $glyph.bad) $b.Text '' $null $b.Short }
    $m.Pill = [pscustomobject]@{ Tag = $m.Status; Title = $pillText; Rest = @() }
    return [pscustomobject]$m
  }

  $m.Status = New-Tag 'Up' 'ok' $glyph.ok
  $m.Context = "$hostPort$($sep)updated $at"
  $needs = @()
  foreach ($b in @($S.Banners | Where-Object { $_.Tone -eq 'bad' })) {
    $path = if ($b.Kind -eq 'update') { '/status' } else { '/system' }
    $word = switch ($b.Kind) { 'update' { 'Failed' } 'scheduler' { 'Off' } default { 'Error' } }
    $needs += New-Need $b.Kind (New-Tag $word 'bad' $glyph.bad) $b.Text '' $path $b.Short
  }
  $j = $S.Jobs
  foreach ($x in @($j.Failing)) {
    $path = '/system?job=' + [uri]::EscapeDataString($x.Id)
    if ($x.Kind -eq 'stuck') {
      $needs += New-Need 'job' (New-Tag 'Stuck' 'bad' $glyph.clock) $x.Name 'over 30m' $path '' 'failing job' 'failing jobs'
    } else {
      $detail = if ($x.Streak -gt 1) { "$($x.Streak) failed runs" } else { '' }
      $needs += New-Need 'job' (New-Tag 'Failed' 'bad' $glyph.bad) $x.Name $detail $path '' 'failing job' 'failing jobs'
    }
  }
  foreach ($q in @($S.Decisions | Where-Object { $_ })) {
    $title = if ($q.Question) { $q.Question } else { $q.Id }
    # The question gets the row's full width: its id is not shown here, the opened record has it.
    # /?question= opens the question itself: in Review since core 0.66, on the start page before.
    $needs += New-Need 'question' (New-Tag 'Question' 'warn' $glyph.ask) $title '' ('/?question=' + [uri]::EscapeDataString($q.Id)) '' 'question' 'questions'
  }
  if ($S.Tasks -and $S.Tasks.Overdue -gt 0) {
    $needs += New-Need 'overdue' (New-Tag 'Late' 'warn' $glyph.clock) (Get-Plural $S.Tasks.Overdue 'task overdue' 'tasks overdue') '' '/tasks?view=list&scope=overdue' "$($S.Tasks.Overdue) overdue" '' '' $S.Tasks.Overdue
  }
  foreach ($b in @($S.Banners | Where-Object { $_.Tone -ne 'bad' })) {
    $needs += New-Need $b.Kind (New-Tag 'Paused' 'warn' $glyph.pause) $b.Text '' '/system' $b.Short
  }
  foreach ($x in @($j.Late)) {
    $needs += New-Need 'late-job' (New-Tag 'Late' 'warn' $glyph.clock) $x.Name 'job' ('/system?job=' + [uri]::EscapeDataString($x.Id)) '' 'late job' 'late jobs'
  }
  foreach ($r in @($S.Releases)) {
    # Blue: a release is information, not a problem. An old check adds its age; it never
    # replaces the "unverified" mark.
    $parts = @()
    if (-not $r.Verified) { $parts += 'unverified' } elseif ($r.From) { $parts += "from $($r.From)" }
    if ($S.ReleaseAgeDays -gt 2) { $parts += "$($S.ReleaseAgeDays)d old" }
    $needs += New-Need 'release' (New-Tag 'Release' 'info' $glyph.up) "$($r.Label) $($r.To)" ($parts -join $sep) '/status' '' 'release' 'releases'
  }
  if ($S.Tasks -and $S.Tasks.DueToday -gt 0) {
    $needs += New-Need 'today' (New-Tag 'Today' 'warn' $glyph.clock) (Get-Plural $S.Tasks.DueToday 'task due today' 'tasks due today') '' '/tasks?view=list&scope=due-today' "$($S.Tasks.DueToday) today" '' '' $S.Tasks.DueToday
  }
  if ($S.Triage.Lessons) {
    $needs += New-Need 'review' (New-Tag 'Review' 'warn' $glyph.ring) (Get-Plural $S.Triage.Lessons 'lesson to review' 'lessons to review') '' '/library/lessons?tab=queue' "$($S.Triage.Lessons) to review" '' '' $S.Triage.Lessons
  }
  $m.Needs = @($needs | Select-Object -First $maxRows)
  $m.More = [Math]::Max(0, $needs.Count - $maxRows)

  # The bar: the first row by name, then one short count per other group, in row order.
  if ($needs.Count -eq 0 -and @($S.Partial).Count -gt 0) {
    # Nothing found, but not everything could be read: never "All clear".
    $m.Pill = [pscustomobject]@{ Tag = (New-Tag 'Partial' 'warn' $glyph.warn); Title = "could not read $(@($S.Partial) -join ', ')"; Rest = @(); RestItems = @(); Total = ''; Notice = '' }
  } elseif ($needs.Count -eq 0) {
    $m.Pill = [pscustomobject]@{ Tag = (New-Tag 'All clear' 'ok' $glyph.ok); Title = ''; Rest = @(); RestItems = @(); Total = ''; Notice = '' }
  } else {
    $lead = $needs[0]
    $title = $lead.Title
    # The failed-run count is drawn after the name and never cut: the name is shortened first.
    $suffix = if ($lead.Detail -and $lead.Detail.EndsWith('failed runs')) { $lead.Detail } else { '' }
    if ($suffix) { $title += "$sep$suffix" }
    $rest = @()
    $restItems = @()
    $groups = @()
    foreach ($n in $needs) { if ($groups -notcontains $n.Group) { $groups += $n.Group } }
    foreach ($g in $groups) {
      $inGroup = @($needs | Where-Object { $_.Group -eq $g })
      $count = [int](($inGroup | Measure-Object -Property Weight -Sum).Sum)
      if ($g -eq $lead.Group) { $count -= $lead.Weight }
      if ($count -le 0) { continue }
      $first = $inGroup[0]
      if ($first.Unit) {
        $rest += $(if ($g -eq $lead.Group) { "+$(Get-Plural $count $first.Unit $first.Units)" } else { Get-Plural $count $first.Unit $first.Units })
      } else { $rest += $first.Short }
      $restItems += $count
    }
    # The bar leads with the total, then the most urgent item. The total is the sum of the things
    # the bar counts (a failed job, 23 overdue tasks, 3 lessons...), so it is never smaller than
    # a count beside it; the card's own count is of rows. A source that could not be read is
    # always said, whatever leads: otherwise a missing count looks like zero.
    $sum = [int](($needs | Measure-Object -Property Weight -Sum).Sum)
    $total = if ($sum -gt $lead.Weight) { "$sum need you" } else { '' }
    $notice = if (@($S.Partial).Count -gt 0) { "could not read $(@($S.Partial) -join ', ')" } else { '' }
    $m.Pill = [pscustomobject]@{ Tag = $lead.Tag; Title = $title; Rest = $rest; RestItems = $restItems; Total = $total; Notice = $notice; Name = $lead.Title; Suffix = $suffix }
  }

  if ($S.Triage.Inbox) { $m.Facts += [pscustomobject]@{ Text = "Inbox $($S.Triage.Inbox)"; Path = '/inbox' } }
  if ($S.Triage.Unread) { $m.Facts += [pscustomobject]@{ Text = "Unread $($S.Triage.Unread)"; Path = '/library?view=reading' } }
  if ($j.Muted -gt 0) { $m.Facts += [pscustomobject]@{ Text = "Muted $($j.Muted)"; Path = '/system' } }
  $m.Partial = @($S.Partial)
  # Capture needs a workspace to check the dashboard against; without one, no capture.
  $m.Actions = if ($Workspace) { @('capture', 'open') } else { @('open') }
  return [pscustomobject]$m
}

# Quick capture: one inbox note through the dashboard's own POST /api/inbox, the same call the
# dashboard's Quick capture makes. It needs this widget's workspace and first checks that the
# dashboard at ApiUrl serves it, so a note never lands in another workspace's inbox. The two
# requests run on HttpClient tasks: Step-CaptureSend moves a send on without waiting, so the
# window polls it from its UI timer and never freezes; Send-Capture (the -Capture switch) waits.
Add-Type -AssemblyName System.Net.Http
[System.Net.ServicePointManager]::Expect100Continue = $false
# The questions of a round go out together, and a late one holds up no other.
[System.Net.ServicePointManager]::DefaultConnectionLimit = 16
# One client for each time limit, kept for as long as the widget runs.
$script:http = @{}
function Get-Http {
  param([int]$TimeoutSec = 10)
  if (-not $script:http[$TimeoutSec]) {
    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
    $script:http[$TimeoutSec] = $client
  }
  return $script:http[$TimeoutSec]
}

function New-CaptureResult { param([bool]$Ok, [string]$Id = '', [string]$Err = '') [pscustomobject]@{ Ok = $Ok; Id = $Id; Error = $Err } }

function Start-CaptureSend {
  param([string]$Text)
  $job = [pscustomobject]@{ Text = "$Text".Trim(); Stage = 'identity'; Task = $null; Result = $null }
  if (-not $job.Text) { $job.Result = New-CaptureResult $false '' 'Nothing to capture'; return $job }
  if (-not $Workspace) { $job.Result = New-CaptureResult $false '' 'This widget has no workspace to check the dashboard against'; return $job }
  try { $job.Task = (Get-Http).GetAsync("$ApiUrl/api/workspace-config") } catch { $job.Result = New-CaptureResult $false '' 'The dashboard did not answer' }
  return $job
}

# $true once the send has a Result.
function Step-CaptureSend {
  param($Job)
  if ($Job.Result) { return $true }
  if (-not $Job.Task.IsCompleted) { return $false }
  $resp = $null
  $text = ''
  if (-not $Job.Task.IsFaulted -and -not $Job.Task.IsCanceled) {
    $resp = $Job.Task.Result
    try { $text = $resp.Content.ReadAsStringAsync().Result } catch { }
  }
  if ($Job.Stage -eq 'identity') {
    $config = $null
    if ($resp -and $resp.IsSuccessStatusCode) { try { $config = $text | ConvertFrom-Json } catch { } }
    $identity = Test-DashboardWorkspace $config
    if ($identity -eq 'other') { $Job.Result = New-CaptureResult $false '' 'The dashboard is not this workspace'; return $true }
    if ($identity -ne 'same') { $Job.Result = New-CaptureResult $false '' 'The dashboard did not answer'; return $true }
    $json = @{ text = $Job.Text; source = 'widget' } | ConvertTo-Json -Compress
    $content = New-Object System.Net.Http.StringContent($json, [System.Text.Encoding]::UTF8, 'application/json')
    try { $Job.Task = (Get-Http).PostAsync("$ApiUrl/api/inbox", $content); $Job.Stage = 'post' }
    catch { $Job.Result = New-CaptureResult $false '' 'The dashboard did not answer' }
    return [bool]$Job.Result
  }
  if (-not $resp) { $Job.Result = New-CaptureResult $false '' 'The dashboard did not answer'; return $true }
  $answer = $null
  try { $answer = $text | ConvertFrom-Json } catch { }
  if ($resp.IsSuccessStatusCode) { $Job.Result = New-CaptureResult $true ([string]$answer.id) }
  elseif ($answer -and $answer.error) { $Job.Result = New-CaptureResult $false '' ([string]$answer.error) }
  else { $Job.Result = New-CaptureResult $false '' "HTTP $([int]$resp.StatusCode)" }
  return $true
}

function Send-Capture {
  param([string]$Text)
  $job = Start-CaptureSend $Text
  while (-not (Step-CaptureSend $job)) { Start-Sleep -Milliseconds 20 }
  return $job.Result
}

# The capture text box keeps line breaks: a pasted note arrives whole. Enter starts a new line,
# Ctrl+Enter saves, Esc cancels.
function Get-CaptureKeyAction {
  param([string]$KeyCode, [bool]$Control)
  if ($KeyCode -eq 'Return' -or $KeyCode -eq 'Enter') { if ($Control) { return 'submit' } }
  if ($KeyCode -eq 'Escape') { return 'cancel' }
  return $null
}

# What an open capture does to the card while the pointer is away. A send in flight holds the
# card open; so does the text box while it has keyboard focus and holds typed text (TextBox.Focused:
# the system clears it when the window stops being the active one, whether the user clicked
# elsewhere or switched windows). An empty box never holds it, focused or not: Quick capture opened
# and left untouched closes with the pointer like the rest of the card. The mode alone never holds
# it either: an error, or an edit nobody is typing in, would pin the card open for good.
function Get-CaptureHold {
  param([string]$Mode, [bool]$BoxFocused, [bool]$HasText)
  if ($Mode -eq 'saving') { return $true }
  if ($Mode -eq 'edit' -or $Mode -eq 'error') { return ($BoxFocused -and $HasText) }
  return $false
}

# What happens to a capture the card has closed on, with the box not focused: 'end' (nothing
# typed: the capture is over, as Esc does) or 'keep' (typed text that was not sent stays, with
# its error if there was one, and shows again when the card next opens), or 'none'.
function Get-CaptureRelease {
  param([string]$Mode, [bool]$HasText)
  if ($Mode -ne 'edit' -and $Mode -ne 'error') { return 'none' }
  if ($HasText) { return 'keep' }
  return 'end'
}

# -CheckHold: the two rules above for every mode, as text. For the self-test.
if ($CheckHold) {
  foreach ($mode in 'edit', 'saving', 'error', 'done') {
    foreach ($focused in $true, $false) {
      foreach ($text in $true, $false) {
        "hold $mode focused=$focused text=$text -> $(Get-CaptureHold $mode $focused $text)"
      }
    }
    foreach ($text in $true, $false) {
      "release $mode text=$text -> $(Get-CaptureRelease $mode $text)"
    }
  }
  exit 0
}

if ($Probe) {
  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
  $m = Build-Model (Get-Snapshot -ForceSlow)
  $tagText = { param($t) "$($t.Word) [$($t.Tone)]" }
  "status: $(& $tagText $m.Status)"
  "pill: $(@(@($m.Pill.Total | Where-Object { $_ }) + @(& $tagText $m.Pill.Tag) + @($m.Pill.Title | Where-Object { $_ }) + @($m.Pill.Notice | Where-Object { $_ }) + @($m.Pill.Rest)) -join ' | ')"
  foreach ($n in @($m.Needs)) {
    $go = if ($n.Path) { "opens $($n.Path)" } else { 'not clickable' }
    $detail = if ($n.Detail) { " ($($n.Detail))" } else { '' }
    "need $($n.Group): $(& $tagText $n.Tag) $($n.Title)$detail, $go"
  }
  if ($m.More -gt 0) { "more: Show $(Get-Plural $m.More 'remaining item' 'remaining items'), opens /" }
  foreach ($f in @($m.Facts)) { "fact: $($f.Text), opens $($f.Path)" }
  if (@($m.Partial).Count -gt 0) { "partial: $(@($m.Partial) -join ', ')" }
  foreach ($h in @($m.Hints)) { "hint: $($h.Text)" }
  "actions: $(@($m.Actions) -join ', ')"
  "context: $($m.Context)"
  $o = Resolve-OpenUrl
  "open=$($o.Url) (from $($o.Source))"
  exit 0
}

if ($Capture) {
  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
  $r = Send-Capture $Capture
  if ($r.Ok) { "captured $($r.Id)"; exit 0 }
  "not captured: $($r.Error)"
  exit 1
}

# One widget per workspace and address ("-Workspace" and "-ApiUrl", as the dashboard
# starts it on the port it listens on). A widget without a workspace keeps the
# machine-wide name. A widget started with an explicit -ApiUrl stops a widget of the same
# workspace bound to another explicit address (the dashboard moved to another port). One
# without an explicit address or workspace is left alone, because what it watches cannot be
# read back, and a start without -ApiUrl (start.cmd <workspace>) replaces nobody.
$boundWorkspace = Get-NormalPath $Workspace
$boundApi = $ApiUrl.Trim().TrimEnd('/').ToLowerInvariant()
$mutexName = 'Local\DoddHealthWidget'
if ($boundWorkspace) {
  $sha = [System.Security.Cryptography.SHA1]::Create()
  $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes("$boundWorkspace|$boundApi"))
  $mutexName += '-' + (($hash | ForEach-Object { $_.ToString('x2') }) -join '').Substring(0, 16)
}

function Stop-StaleWidgets {
  if (-not $boundWorkspace -or -not $apiExplicit) { return 0 }
  $stopped = 0
  $others = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" |
    Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*dodd-health.ps1*' })
  foreach ($p in $others) {
    $theirs = Get-CommandLineArgument $p.CommandLine 'Workspace'
    $theirApi = Get-CommandLineArgument $p.CommandLine 'ApiUrl'
    if (-not $theirs -or -not [System.IO.Path]::IsPathRooted($theirs.Trim('"'))) { continue }
    if ((Get-NormalPath $theirs) -ne $boundWorkspace) { continue }
    # A -Render or -Capture run exits by itself and holds no lock.
    if ($p.CommandLine -match '(?i)\s-(Render|Capture|Probe|Bind)\b') { continue }
    if ($theirApi) {
      if ($theirApi.Trim().TrimEnd('/').ToLowerInvariant() -eq $boundApi) { continue }
      # Another address of this workspace: stale only when that address no longer serves this workspace
      # (a second dashboard of the same workspace must keep its widget).
      $theirConfig = Get-JsonAt $theirApi.Trim().TrimEnd('/') '/api/workspace-config' 2
      if ((Test-DashboardWorkspace $theirConfig) -eq 'same') { continue }
    } else {
      # No -ApiUrl: the dashboard's start under a pack before this one passed -Workspace, -CoreRoot and -Node, and
      # holds the machine-wide lock, so a new start of the workspace would run beside it. A hand start
      # (start.cmd passes only -Workspace) is left alone.
      if (-not (Get-CommandLineArgument $p.CommandLine 'CoreRoot') -or -not (Get-CommandLineArgument $p.CommandLine 'Node')) { continue }
    }
    try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop; $stopped++ } catch { }
  }
  return $stopped
}

if ($Bind) {
  $replaced = Stop-StaleWidgets
  "bind: workspace=$boundWorkspace api=$boundApi mutex=$mutexName"
  "replaced $replaced stale widget(s)"
  exit 0
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class DoddWidgetWin32 {
  [DllImport("user32.dll", SetLastError = true)]
  public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, string lParam);
  [DllImport("user32.dll")]
  public static extern bool SetProcessDPIAware();
}
"@ -ErrorAction SilentlyContinue

# DPI: the window draws at the display's scale instead of being stretched by Windows, which
# blurred it at 125% and 150%. The process is made system DPI-aware before any window exists.
# Layouts stay in 96-dpi pixels and are drawn through a scale transform; the window, its region
# and the capture text box are sized in device pixels (ToDevice). -Render draws at -RenderScale
# (default 1, the 96-dpi size).
$uiScale = 1.0
if ($Render) {
  if ($RenderScale -gt 0) { $uiScale = $RenderScale }
} elseif (-not $CheckPaste) {
  try { [void][DoddWidgetWin32]::SetProcessDPIAware() } catch { }
  try {
    $dg = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    $uiScale = [double]$dg.DpiX / 96
    $dg.Dispose()
  } catch { $uiScale = 1.0 }
}
if ($uiScale -le 0) { $uiScale = 1.0 }
function ToDevice { param([double]$V) return [int][Math]::Round($V * $uiScale, [MidpointRounding]::AwayFromZero) }

# --- Look: Dodd Carbon v0.53 ----------------------------------------------------------------
# Flat and dark: tonal surfaces with 1px separator rules, 5px corners, 3px status tags with a
# tint fill and no border, a glyph and a word for every status. Emerald only for the one
# committing action (Capture), platinum for Quick capture.
function Get-Hex { param([string]$Hex) return [System.Drawing.ColorTranslator]::FromHtml($Hex) }
$col = @{
  canvas = Get-Hex '#05090A'; sidebar = Get-Hex '#0E1517'; surface = Get-Hex '#151C1E'; selected = Get-Hex '#222A2D'
  hover = Get-Hex '#293235'; separator = Get-Hex '#30393C'; text = Get-Hex '#E8EDEB'; text2 = Get-Hex '#BBC9C7'
  muted = Get-Hex '#919897'; emerald = Get-Hex '#42DDA0'; onEmerald = Get-Hex '#082118'; emeraldTint = Get-Hex '#0E2920'
  amber = Get-Hex '#F3B15D'; amberTint = Get-Hex '#2B2012'; coral = Get-Hex '#FF7887'; coralTint = Get-Hex '#2E1519'
  blue = Get-Hex '#80AFFF'; blueTint = Get-Hex '#132236'; platinum = Get-Hex '#DFEAE8'; onPlatinum = Get-Hex '#0E1517'
}
$tones = @{
  ok = @('emerald', 'emeraldTint'); bad = @('coral', 'coralTint'); warn = @('amber', 'amberTint')
  info = @('blue', 'blueTint'); muted = @('text2', 'selected')
}
$windowColor = $col.sidebar

# The Carbon faces when installed (Space Grotesk, Inter, JetBrains Mono), else the closest
# Windows faces (Bahnschrift, Segoe UI, Cascadia Mono or Consolas). No font is bundled.
$families = @{}
foreach ($f in (New-Object System.Drawing.Text.InstalledFontCollection).Families) { $families[$f.Name] = $true }
function New-PickedFont {
  param([string[]]$Names, [single]$Px)
  foreach ($n in $Names) {
    if ($families.ContainsKey($n)) { return New-Object System.Drawing.Font($n, $Px, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel) }
  }
  return New-Object System.Drawing.Font('Segoe UI', $Px, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
}
$fTitle = New-PickedFont @('Space Grotesk SemiBold', 'Bahnschrift SemiBold', 'Segoe UI Semibold') 14
$fBody = New-PickedFont @('Inter', 'Segoe UI') 13
$fLabel = New-PickedFont @('Inter Medium', 'Segoe UI Semibold') 13
$fMono = New-PickedFont @('JetBrains Mono', 'Cascadia Mono', 'Consolas') 12
$fSym = New-PickedFont @('Segoe UI Symbol', 'Segoe UI') 12
$captureFieldH = 64          # three lines of the 13px body face

$sf = [System.Drawing.StringFormat]::GenericTypographic.Clone()
$sf.FormatFlags = $sf.FormatFlags -bor [System.Drawing.StringFormatFlags]::MeasureTrailingSpaces -bor [System.Drawing.StringFormatFlags]::NoWrap
$mbmp = New-Object System.Drawing.Bitmap 1, 1
$mg = [System.Drawing.Graphics]::FromImage($mbmp)
$mg.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit

function Measure-Text {
  param([string]$T, $F)
  if (-not $T) { return 0 }
  return [single]$mg.MeasureString($T, $F, 10000, $sf).Width
}

# Pixels from the top of a text box to its baseline.
function Get-AscentPx {
  param($F)
  $fam = $F.FontFamily
  $style = $F.Style
  return [single]($fam.GetCellAscent($style) / $fam.GetEmHeight($style) * $F.Size)
}

# The top of a text box whose capitals sit centred on $Cy, whatever the font: faces differ in
# ascent, so centring each by its box height puts them at different heights on one line.
function Get-TextTop {
  param($F, [single]$Cy)
  return [single]($Cy + 0.36 * $F.Size - (Get-AscentPx $F))
}

# $T cut to $Max pixels with an ellipsis at the end (or, with -Middle, in the middle: paths).
function Format-Fit {
  param([string]$T, $F, [single]$Max, [switch]$Middle)
  if (-not $T -or (Measure-Text $T $F) -le $Max) { return $T }
  if ($Middle) {
    $keep = $T.Length
    while ($keep -gt 4) {
      $keep--
      $head = [int][Math]::Ceiling($keep / 2)
      $cand = $T.Substring(0, $head) + $ellipsis + $T.Substring($T.Length - ($keep - $head))
      if ((Measure-Text $cand $F) -le $Max) { return $cand }
    }
    return $ellipsis
  }
  for ($n = $T.Length - 1; $n -gt 0; $n--) {
    $cand = $T.Substring(0, $n).TrimEnd() + $ellipsis
    if ((Measure-Text $cand $F) -le $Max) { return $cand }
  }
  return $ellipsis
}

# $T broken at spaces into lines of at most $Max pixels. Past $MaxLines the last line ends in an
# ellipsis, so an explanation is cut only when it cannot fit, never at the first line.
function Format-Wrap {
  param([string]$T, $F, [single]$Max, [int]$MaxLines = 2)
  $lines = @()
  $cur = ''
  foreach ($word in @("$T" -split '\s+' | Where-Object { $_ })) {
    $cand = if ($cur) { "$cur $word" } else { $word }
    if ((Measure-Text $cand $F) -le $Max) { $cur = $cand; continue }
    if ($cur) { $lines += $cur }
    $cur = $word
  }
  if ($cur) { $lines += $cur }
  if ($lines.Count -gt $MaxLines) {
    $lines = @($lines[0..($MaxLines - 2)]) + (Format-Fit ($lines[($MaxLines - 1)..($lines.Count - 1)] -join ' ') $F $Max)
  }
  return @($lines | ForEach-Object { Format-Fit $_ $F $Max })
}

function New-RoundPath {
  param([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R)
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath
  if ($R -le 0) { $p.AddRectangle((New-Object System.Drawing.RectangleF($X, $Y, $W, $H))); return $p }
  $d = [Math]::Min($R * 2, [Math]::Min($W, $H))
  $p.AddArc($X, $Y, $d, $d, 180, 90)
  $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
  $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90)
  $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90)
  $p.CloseFigure()
  return $p
}

# --- Layout: the model to drawing steps and click targets -------------------------------
# Steps are hashtables: K is the kind (fill, stroke, text, hline, vline, hover, chev, mark,
# button); colours are keys of $col.
function Get-TagWidth {
  param($Tag)
  $gw = if ($Tag.Glyph) { (Measure-Text $Tag.Glyph $fSym) + 4 } else { 0 }
  return [single](6 + $gw + (Measure-Text $Tag.Word $fMono) + 6)
}

function Add-Tag {
  param($Ops, [single]$X, [single]$Cy, $Tag)
  $fg = $tones[$Tag.Tone][0]
  $w = Get-TagWidth $Tag
  [void]$Ops.Add(@{ K = 'fill'; X = $X; Y = $Cy - 10; W = $w; H = 20; R = 3; C = $tones[$Tag.Tone][1] })
  $x = $X + 6
  if ($Tag.Glyph) {
    [void]$Ops.Add(@{ K = 'text'; X = $x; Y = (Get-TextTop $fSym $Cy); T = $Tag.Glyph; F = $fSym; C = $fg })
    $x += (Measure-Text $Tag.Glyph $fSym) + 4
  }
  [void]$Ops.Add(@{ K = 'text'; X = $x; Y = (Get-TextTop $fMono $Cy); T = $Tag.Word; F = $fMono; C = $fg })
  return $w
}

function Add-Button {
  param($Ops, $Hits, [single]$X, [single]$Y, [single]$W, [string]$Label, [string]$Style, [string]$Action, [string]$Path = '')
  $id = "btn-$Action"
  [void]$Ops.Add(@{ K = 'button'; X = $X; Y = $Y; W = $W; H = 32; Label = $Label; Style = $Style; Id = $id })
  [void]$Hits.Add([pscustomobject]@{ Id = $id; Rect = (New-Object System.Drawing.RectangleF($X, $Y, $W, 32)); Action = $Action; Path = $Path })
}

function New-Layout {
  param($Model, [bool]$Expanded, [int]$Width = 0, $CaptureState = $null, [string]$Flash = '')
  $ops = New-Object System.Collections.ArrayList
  $hits = New-Object System.Collections.ArrayList
  $field = $null

  if (-not $Expanded) {
    # The bar: 32px, the mark and wordmark, a rule, then the lead item and the short counts.
    $h = 32
    $cy = 16
    $x = 12.0
    [void]$ops.Add(@{ K = 'mark'; X = $x; Y = $cy - 6 })
    $x += 18
    [void]$ops.Add(@{ K = 'text'; X = $x; Y = (Get-TextTop $fTitle $cy); T = 'Dodd'; F = $fTitle; C = 'text' })
    $x += (Measure-Text 'Dodd' $fTitle) + 10
    [void]$ops.Add(@{ K = 'vline'; X = $x; Y = $cy - 8; Y2 = $cy + 8 })
    $x += 10
    if ($Model.Pill.Total) {
      $tt = "$($Model.Pill.Total) $dot"
      [void]$ops.Add(@{ K = 'text'; X = $x; Y = (Get-TextTop $fBody $cy); T = $tt; F = $fBody; C = 'text' })
      $x += (Measure-Text $tt $fBody) + 8
    }
    $x += (Add-Tag $ops $x $cy $Model.Pill.Tag) + 8
    if ($Model.Pill.Title) {
      if ($Model.Pill.Suffix) {
        $tail = "$sep$($Model.Pill.Suffix)"
        $t = (Format-Fit $Model.Pill.Name $fBody ([Math]::Max(40, 190 - (Measure-Text $tail $fBody)))) + $tail
      } else {
        $t = Format-Fit $Model.Pill.Title $fBody 190
      }
      [void]$ops.Add(@{ K = 'text'; X = $x; Y = (Get-TextTop $fBody $cy); T = $t; F = $fBody; C = 'text' })
      $x += (Measure-Text $t $fBody) + 8
    }
    if ($Model.Pill.Notice) {
      # Always drawn in full, past the width limit if it must: it says a source is missing.
      $nt = "$dot $($Model.Pill.Notice)"
      [void]$ops.Add(@{ K = 'text'; X = $x; Y = (Get-TextTop $fMono $cy); T = $nt; F = $fMono; C = 'amber' })
      $x += (Measure-Text $nt $fMono) + 8
    }
    $rest = @($Model.Pill.Rest)
    $restItems = @($Model.Pill.RestItems)
    $limit = 440
    for ($i = 0; $i -lt $rest.Count; $i++) {
      $piece = "$dot $($rest[$i])"
      $left = 0
      for ($k = $i + 1; $k -lt $rest.Count; $k++) { $left += [int]$restItems[$k] }
      $pw = Measure-Text $piece $fMono
      $moreW = if ($i -lt $rest.Count - 1) { (Measure-Text "$dot +$left more items" $fMono) + 8 } else { 0 }
      if ($x + $pw + $moreW + 12 -gt $limit) {
        $n = $left + [int]$restItems[$i]
        $piece = "$dot +$(Get-Plural $n 'more item' 'more items')"
        [void]$ops.Add(@{ K = 'text'; X = $x; Y = (Get-TextTop $fMono $cy); T = $piece; F = $fMono; C = 'muted' })
        $x += (Measure-Text $piece $fMono) + 8
        break
      }
      [void]$ops.Add(@{ K = 'text'; X = $x; Y = (Get-TextTop $fMono $cy); T = $piece; F = $fMono; C = 'text2' })
      $x += $pw + 8
    }
    $natural = [int][Math]::Ceiling($x - 8 + 12)
    return [pscustomobject]@{ W = [Math]::Max($natural, $Width); Natural = $natural; H = $h; Radius = 5; Ops = $ops; Hits = $hits; Field = $null }
  }

  $w = [Math]::Max(340, $Width)
  $pad = 16
  $right = $w - $pad
  # Header: mark, title, the dashboard's status tag at the right, a mono context line.
  [void]$ops.Add(@{ K = 'mark'; X = $pad; Y = 16 })
  [void]$ops.Add(@{ K = 'text'; X = $pad + 20; Y = (Get-TextTop $fTitle 22); T = 'Dodd'; F = $fTitle; C = 'text' })
  $tw = Get-TagWidth $Model.Status
  [void](Add-Tag $ops ($right - $tw) 22 $Model.Status)
  $ctx = Format-Fit $Model.Context $fMono ($w - 2 * $pad) -Middle
  [void]$ops.Add(@{ K = 'text'; X = $pad; Y = (Get-TextTop $fMono 44); T = $ctx; F = $fMono; C = 'muted' })
  $y = 60.0
  [void]$ops.Add(@{ K = 'hline'; X = 0; X2 = $w; Y = $y })

  if ($Model.State -eq 'checking') {
    # Loading: three skeleton rows.
    $y += 16
    foreach ($frac in @(0.72, 0.56, 0.64)) {
      [void]$ops.Add(@{ K = 'fill'; X = $pad; Y = $y; W = 64; H = 14; R = 3; C = 'selected' })
      [void]$ops.Add(@{ K = 'fill'; X = $pad + 74; Y = $y; W = ($w - 2 * $pad - 74) * $frac; H = 14; R = 3; C = 'selected' })
      $y += 26
    }
    $y += 6
    return [pscustomobject]@{ W = $w; Natural = 340; H = [int][Math]::Ceiling($y); Radius = 5; Ops = $ops; Hits = $hits; Field = $null }
  }

  $up = ($Model.State -eq 'up')
  if (-not $up) {
    $y += 12
    foreach ($hint in @($Model.Hints)) {
      $f = if ($hint.Mono) { $fMono } else { $fBody }
      if ($hint.Mono) {
        # A path or command: cut in the middle, so both ends stay readable.
        $lines = @(Format-Fit $hint.Text $f ($w - 2 * $pad) -Middle)
      } else {
        # The explanation is the card's only content: let it wrap (up to three lines).
        $lines = @(Format-Wrap $hint.Text $f ($w - 2 * $pad) 3)
      }
      foreach ($line in $lines) {
        [void]$ops.Add(@{ K = 'text'; X = $pad; Y = (Get-TextTop $f ($y + 9)); T = $line; F = $f; C = $(if ($hint.Mono) { 'muted' } else { 'text2' }) })
        $y += 20
      }
      $y += 2
    }
    $y += 4
  } else {
    # Needs you: a section label with its count, then one row per item.
    $y += 8
    [void]$ops.Add(@{ K = 'text'; X = $pad; Y = (Get-TextTop $fLabel ($y + 12)); T = 'Needs you'; F = $fLabel; C = 'text2' })
    $count = @($Model.Needs).Count + $Model.More
    if ($count -gt 0) {
      $cx = $pad + (Measure-Text 'Needs you' $fLabel) + 8
      $countTag = New-Tag "$count" 'warn' ''
      [void](Add-Tag $ops $cx ($y + 12) $countTag)
    }
    $lt = 'Open Overview'
    $lw = Measure-Text $lt $fBody
    $rect = New-Object System.Drawing.RectangleF(($right - $lw - 14), $y, ($lw + 14), 24)
    [void]$ops.Add(@{ K = 'link'; X = $right - $lw - 12; Y = (Get-TextTop $fBody ($y + 12)); T = $lt; F = $fBody; Id = 'overview'; ChevX = $right - 3; ChevY = $y + 12 })
    [void]$hits.Add([pscustomobject]@{ Id = 'overview'; Rect = $rect; Action = 'open'; Path = '/' })
    $y += 28
  }

  $needs = @($Model.Needs)
  if ($needs.Count -gt 0) {
    $tagCol = 0
    foreach ($n in $needs) { $tagCol = [Math]::Max($tagCol, (Get-TagWidth $n.Tag)) }
    foreach ($n in $needs) {
      $clickable = [bool]$n.Path
      # The tag, the chevron and the detail sit on the first line; the title may take a second
      # line, so a long question is read whole instead of cut at its alternative.
      $tx = $pad + $tagCol + 10
      $end = $right
      if ($clickable) { $end -= 14 }
      $dt = ''
      if ($n.Detail) {
        $dt = Format-Fit $n.Detail $fMono 110
        $end -= (Measure-Text $dt $fMono) + 10
      }
      $titleLines = @(Format-Wrap $n.Title $fBody ($end - $tx) 2)
      $rowH = 36 + 18 * ($titleLines.Count - 1)
      $cy = $y + 18
      if ($clickable) {
        $id = "need$($hits.Count)"
        [void]$ops.Add(@{ K = 'hover'; Id = $id; X = 6; Y = $y + 2; W = $w - 12; H = $rowH - 4 })
        [void]$hits.Add([pscustomobject]@{ Id = $id; Rect = (New-Object System.Drawing.RectangleF(6, ($y + 2), ($w - 12), ($rowH - 4))); Action = 'open'; Path = $n.Path })
        [void]$ops.Add(@{ K = 'chev'; X = $right - 4; Y = $cy; Id = $id })
      }
      [void](Add-Tag $ops $pad $cy $n.Tag)
      if ($dt) {
        $dw = Measure-Text $dt $fMono
        [void]$ops.Add(@{ K = 'text'; X = $(if ($clickable) { $right - 14 } else { $right }) - $dw; Y = (Get-TextTop $fMono $cy); T = $dt; F = $fMono; C = 'muted' })
      }
      $ly = $cy
      foreach ($line in $titleLines) {
        [void]$ops.Add(@{ K = 'text'; X = $tx; Y = (Get-TextTop $fBody $ly); T = $line; F = $fBody; C = 'text' })
        $ly += 18
      }
      $y += $rowH
    }
  } elseif ($up -and @($Model.Partial).Count -eq 0) {
    [void]$ops.Add(@{ K = 'text'; X = $pad; Y = (Get-TextTop $fSym ($y + 16)); T = $glyph.ok; F = $fSym; C = 'emerald' })
    [void]$ops.Add(@{ K = 'text'; X = $pad + 18; Y = (Get-TextTop $fBody ($y + 16)); T = 'Nothing needs you right now.'; F = $fBody; C = 'text2' })
    $y += 34
  }
  if ($Model.More -gt 0) {
    # Says what it counts and where it goes: the rows left out, in Overview.
    $mt = "Show $(Get-Plural $Model.More 'remaining item' 'remaining items') in Overview"
    $mw = Measure-Text $mt $fMono
    [void]$ops.Add(@{ K = 'link'; X = $pad; Y = (Get-TextTop $fMono ($y + 12)); T = $mt; F = $fMono; Id = 'more'; ChevX = $pad + $mw + 8; ChevY = $y + 12 })
    [void]$hits.Add([pscustomobject]@{ Id = 'more'; Rect = (New-Object System.Drawing.RectangleF(($pad - 4), $y, ($mw + 20), 24)); Action = 'open'; Path = '/' })
    $y += 26
  }
  if (@($Model.Partial).Count -gt 0) {
    $pl = @(Format-Wrap "Could not read: $(@($Model.Partial) -join ', ')" $fMono ($w - 2 * $pad - 18) 2)
    [void]$ops.Add(@{ K = 'text'; X = $pad; Y = (Get-TextTop $fSym ($y + 12)); T = $glyph.warn; F = $fSym; C = 'amber' })
    $ly = $y + 12
    foreach ($line in $pl) {
      [void]$ops.Add(@{ K = 'text'; X = $pad + 18; Y = (Get-TextTop $fMono $ly); T = $line; F = $fMono; C = 'amber' })
      $ly += 16
    }
    $y += 14 + 12 * $pl.Count
  }

  # Facts: small mono counts, each a link.
  if (@($Model.Facts).Count -gt 0) {
    $y += 4
    [void]$ops.Add(@{ K = 'hline'; X = 0; X2 = $w; Y = $y })
    $x = $pad
    foreach ($f in @($Model.Facts)) {
      $fw = Measure-Text $f.Text $fMono
      $id = "fact$($hits.Count)"
      [void]$ops.Add(@{ K = 'link'; X = $x; Y = (Get-TextTop $fMono ($y + 18)); T = $f.Text; F = $fMono; Id = $id; ChevX = $x + $fw + 7; ChevY = $y + 18 })
      [void]$hits.Add([pscustomobject]@{ Id = $id; Rect = (New-Object System.Drawing.RectangleF(($x - 4), ($y + 6), ($fw + 20), 24)); Action = 'open'; Path = $f.Path })
      $x += $fw + 30
    }
    $y += 36
  }

  # Footer: the buttons, or the capture field.
  [void]$ops.Add(@{ K = 'hline'; X = 0; X2 = $w; Y = $y })
  $y += 12
  $inner = $w - 2 * $pad
  $half = ($inner - 8) / 2
  $mode = if ($CaptureState) { $CaptureState.Mode } else { '' }
  if ($up -and $mode) {
    if ($mode -eq 'done') {
      [void](Add-Tag $ops $pad ($y + 16) (New-Tag 'Captured' 'ok' $glyph.ok))
      $note = Format-Fit "to the inbox $dot $($CaptureState.Message)" $fMono ($inner - 100) -Middle
      [void]$ops.Add(@{ K = 'text'; X = $pad + 100; Y = (Get-TextTop $fMono ($y + 16)); T = $note; F = $fMono; C = 'muted' })
      $y += 32
    } else {
      # A label above the field (Carbon forms), then a three-line field the text box sits on.
      [void]$ops.Add(@{ K = 'text'; X = $pad; Y = (Get-TextTop $fLabel ($y + 8)); T = 'New inbox note'; F = $fLabel; C = 'text2' })
      $y += 22
      $field = New-Object System.Drawing.RectangleF($pad, $y, $inner, $captureFieldH)
      [void]$ops.Add(@{ K = 'fill'; X = $pad; Y = $y; W = $inner; H = $captureFieldH; R = 5; C = 'surface' })
      [void]$ops.Add(@{ K = 'stroke'; X = $pad; Y = $y; W = $inner; H = $captureFieldH; R = 5; C = $(if ($mode -eq 'error') { 'coral' } else { 'emerald' }) })
      if ($CaptureState.Preview) {
        # Drawn only while saving (the text box is hidden then) and in renders.
        $py = $y + 8
        foreach ($line in @(($CaptureState.Preview -split "`r?`n") | Select-Object -First 3)) {
          [void]$ops.Add(@{ K = 'text'; X = $pad + 10; Y = $py; T = (Format-Fit $line.Substring(0, [Math]::Min(200, $line.Length)) $fBody ($inner - 20)); F = $fBody; C = 'muted' })
          $py += 18
        }
      }
      $y += $captureFieldH + 8
      if ($mode -eq 'error') {
        $et = Format-Fit "Not saved: $($CaptureState.Message)" $fMono $inner
        [void]$ops.Add(@{ K = 'text'; X = $pad; Y = (Get-TextTop $fMono ($y + 6)); T = $et; F = $fMono; C = 'coral' })
        $y += 20
      }
      $saving = ($mode -eq 'saving')
      Add-Button $ops $hits $pad $y $half $(if ($saving) { 'Saving' + $ellipsis } else { 'Capture' }) 'emerald' 'capture-submit'
      Add-Button $ops $hits ($pad + $half + 8) $y $half 'Cancel' 'secondary' 'capture-cancel'
      $y += 32
      [void]$ops.Add(@{ K = 'text'; X = $pad; Y = (Get-TextTop $fMono ($y + 14)); T = "Ctrl+Enter saves $dot Esc cancels"; F = $fMono; C = 'muted' })
      $y += 22
    }
  } elseif ($up -and @($Model.Actions) -contains 'capture') {
    Add-Button $ops $hits $pad $y $half 'Quick capture' 'platinum' 'capture'
    Add-Button $ops $hits ($pad + $half + 8) $y $half 'Open dashboard' 'secondary' 'open' '/'
    $y += 32
  } elseif ($up) {
    # No workspace, so no capture: only the open action.
    Add-Button $ops $hits $pad $y $inner 'Open dashboard' 'secondary' 'open' '/'
    $y += 32
  } else {
    $acts = @($Model.Actions)
    $bw = if ($acts.Count -gt 1) { $half } else { $inner }
    $bx = $pad
    foreach ($a in $acts) {
      $label = switch ($a) { 'copy-start' { if ($Flash -eq 'copy-start') { 'Copied' } else { 'Copy start command' } } 'retry' { if ($Flash -eq 'retry') { 'Checking' + $ellipsis } else { 'Check again' } } default { $a } }
      Add-Button $ops $hits $bx $y $bw $label 'secondary' $a
      $bx += $bw + 8
    }
    $y += 32
  }
  $y += 12
  return [pscustomobject]@{ W = $w; Natural = 340; H = [int][Math]::Ceiling($y); Radius = 5; Ops = $ops; Hits = $hits; Field = $field }
}

function Get-Alpha {
  param([double]$Base, [double]$Alpha)
  return [int][Math]::Max(0, [Math]::Min(255, $Base * $Alpha))
}

function Get-Faded {
  param([string]$Key, [double]$Alpha)
  $c = $col[$Key]
  return [System.Drawing.Color]::FromArgb((Get-Alpha $c.A $Alpha), $c)
}

# Draws one layout's steps, faded by $alpha and moved down by $offsetY.
function Paint-Ops {
  param($g, $ops, [double]$alpha, [single]$offsetY, [string]$Hover = $null)
  if ($alpha -le 0.02) { return }
  $saved = $g.Save()
  $g.TranslateTransform(0, $offsetY)
  foreach ($op in $ops) {
    switch ($op.K) {
      'fill' {
        $b = New-Object System.Drawing.SolidBrush((Get-Faded $op.C $alpha))
        $p = New-RoundPath $op.X $op.Y $op.W $op.H $op.R
        $g.FillPath($b, $p)
        $p.Dispose(); $b.Dispose()
      }
      'stroke' {
        $pen = New-Object System.Drawing.Pen((Get-Faded $op.C $alpha), 1)
        $p = New-RoundPath ($op.X + 0.5) ($op.Y + 0.5) ($op.W - 1) ($op.H - 1) $op.R
        $g.DrawPath($pen, $p)
        $p.Dispose(); $pen.Dispose()
      }
      'hover' {
        if ($Hover -eq $op.Id) {
          $b = New-Object System.Drawing.SolidBrush((Get-Faded 'selected' $alpha))
          $p = New-RoundPath $op.X $op.Y $op.W $op.H 5
          $g.FillPath($b, $p)
          $p.Dispose(); $b.Dispose()
        }
      }
      'text' {
        $b = New-Object System.Drawing.SolidBrush((Get-Faded $op.C $alpha))
        $g.DrawString($op.T, $op.F, $b, [single]$op.X, [single]$op.Y, $sf)
        $b.Dispose()
      }
      'link' {
        $hot = ($Hover -eq $op.Id)
        $b = New-Object System.Drawing.SolidBrush((Get-Faded $(if ($hot) { 'text' } else { 'text2' }) $alpha))
        $g.DrawString($op.T, $op.F, $b, [single]$op.X, [single]$op.Y, $sf)
        $b.Dispose()
        Draw-Chevron $g ($op.ChevX + $(if ($hot) { 2 } else { 0 })) $op.ChevY $(if ($hot) { 'text' } else { 'muted' }) $alpha
      }
      'chev' {
        $hot = ($Hover -eq $op.Id)
        Draw-Chevron $g ($op.X + $(if ($hot) { 2 } else { 0 })) $op.Y $(if ($hot) { 'text' } else { 'muted' }) $alpha
      }
      'hline' {
        $pen = New-Object System.Drawing.Pen((Get-Faded 'separator' $alpha), 1)
        $g.DrawLine($pen, [single]$op.X, [single]($op.Y + 0.5), [single]$op.X2, [single]($op.Y + 0.5))
        $pen.Dispose()
      }
      'vline' {
        $pen = New-Object System.Drawing.Pen((Get-Faded 'separator' $alpha), 1)
        $g.DrawLine($pen, [single]($op.X + 0.5), [single]$op.Y, [single]($op.X + 0.5), [single]$op.Y2)
        $pen.Dispose()
      }
      'mark' {
        # The Dodd mark: a platinum ring with a short emerald bar (the macron) above it.
        $pen = New-Object System.Drawing.Pen((Get-Faded 'platinum' $alpha), 2)
        $g.DrawEllipse($pen, [single]($op.X + 1), [single]($op.Y + 3), [single]10, [single]10)
        $pen.Color = Get-Faded 'emerald' $alpha
        $g.DrawLine($pen, [single]($op.X + 3), [single]$op.Y, [single]($op.X + 9), [single]$op.Y)
        $pen.Dispose()
      }
      'button' {
        $hot = ($Hover -eq $op.Id)
        switch ($op.Style) {
          'platinum' { $bg = $(if ($hot) { 'text2' } else { 'platinum' }); $fg = 'onPlatinum'; $edge = $null }
          'emerald' { $bg = 'emerald'; $fg = 'onEmerald'; $edge = $null }
          default { $bg = $(if ($hot) { 'hover' } else { 'surface' }); $fg = 'text'; $edge = 'separator' }
        }
        $b = New-Object System.Drawing.SolidBrush((Get-Faded $bg $alpha))
        $p = New-RoundPath $op.X $op.Y $op.W $op.H 5
        $g.FillPath($b, $p)
        $p.Dispose(); $b.Dispose()
        if ($edge) {
          $pen = New-Object System.Drawing.Pen((Get-Faded $edge $alpha), 1)
          $p = New-RoundPath ($op.X + 0.5) ($op.Y + 0.5) ($op.W - 1) ($op.H - 1) 5
          $g.DrawPath($pen, $p)
          $p.Dispose(); $pen.Dispose()
        }
        $lw = Measure-Text $op.Label $fLabel
        $lb = New-Object System.Drawing.SolidBrush((Get-Faded $fg $alpha))
        $g.DrawString($op.Label, $fLabel, $lb, [single]($op.X + ($op.W - $lw) / 2), (Get-TextTop $fLabel ($op.Y + 16)), $sf)
        $lb.Dispose()
      }
    }
  }
  $g.Restore($saved)
}

function Draw-Chevron {
  param($g, [single]$X, [single]$Y, [string]$Color, [double]$Alpha)
  $pen = New-Object System.Drawing.Pen((Get-Faded $Color $Alpha), 1.5)
  $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
  $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
  $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
  $g.DrawLines($pen, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF($X, ($Y - 4))), (New-Object System.Drawing.PointF(($X + 4), $Y)), (New-Object System.Drawing.PointF($X, ($Y + 4)))))
  $pen.Dispose()
}

# One layout drawn once, at rest, on the window's colour.
function Render-Bitmap {
  param($layout, [switch]$Framed)
  $bmp = New-Object System.Drawing.Bitmap (ToDevice $layout.W), (ToDevice $layout.H)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.ScaleTransform([single]$uiScale, [single]$uiScale)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
  if ($Framed) {
    # As on screen: the rounded window on a transparent background, with its 1px border.
    $g.Clear([System.Drawing.Color]::Transparent)
    $b = New-Object System.Drawing.SolidBrush($windowColor)
    $g.FillPath($b, (New-RoundPath 0 0 $layout.W $layout.H $layout.Radius))
    $b.Dispose()
  } else {
    $g.Clear($windowColor)
  }
  Paint-Ops $g $layout.Ops 1.0 0
  if ($Framed) {
    $pen = New-Object System.Drawing.Pen($col.separator, 1)
    $g.DrawPath($pen, (New-RoundPath 0.5 0.5 ($layout.W - 1) ($layout.H - 1) $layout.Radius))
    $pen.Dispose()
  }
  $g.Dispose()
  return $bmp
}

# -Render <folder>: the bar and the card of one snapshot as PNG files at their pixel size for
# -RenderScale (1 = 96 dpi, 1.25 = a 125% display), then exit.
if ($Render) {
  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
  $null = New-Item -ItemType Directory -Force -Path $Render
  $s = if ($RenderState -eq 'checking') { [pscustomobject]@{ Dashboard = 'checking'; Banners = @(); At = $null } } else { Get-Snapshot -ForceSlow }
  $model = Build-Model $s
  $common = [Math]::Max((New-Layout $model $false).Natural, (New-Layout $model $true).Natural)
  $shots = @(@{ Name = 'pill.png'; Layout = (New-Layout $model $false $common) }, @{ Name = 'card.png'; Layout = (New-Layout $model $true $common) })
  if ($model.State -eq 'up') {
    $shots += @{ Name = 'card-capture.png'; Layout = (New-Layout $model $true $common ([pscustomobject]@{ Mode = 'edit'; Message = ''; Preview = '' })) }
    $shots += @{ Name = 'card-captured.png'; Layout = (New-Layout $model $true $common ([pscustomobject]@{ Mode = 'done'; Message = 'inbox/2026-12-14-call-the-bank.md'; Preview = '' })) }
  }
  foreach ($shot in $shots) {
    $bmp = Render-Bitmap $shot.Layout -Framed
    $bmp.Save((Join-Path $Render $shot.Name), [System.Drawing.Imaging.ImageFormat]::Png)
    "rendered $($shot.Name) $($bmp.Width)x$($bmp.Height) at scale $uiScale"
    # What the picture says, line by line, so the self-test can read it.
    foreach ($op in @($shot.Layout.Ops | Where-Object { $_.K -eq 'text' -or $_.K -eq 'link' })) { "text $($shot.Name): $($op.T)" }
    $bmp.Dispose()
  }
  exit 0
}

# The capture text box: borderless on the painted field, multi-line so a pasted note keeps its
# line breaks (a single-line edit control drops everything after the first one on paste).
function New-CaptureBox {
  $box = New-Object System.Windows.Forms.TextBox
  $box.Multiline = $true
  $box.AcceptsReturn = $true
  $box.WordWrap = $true
  $box.ScrollBars = 'None'
  $box.BorderStyle = 'None'
  $box.BackColor = $col.surface
  $box.ForeColor = $col.text
  # A control is not drawn through the scale transform: its font is sized in device pixels.
  $box.Font = New-Object System.Drawing.Font($fBody.FontFamily, [single]($fBody.Size * $uiScale), $fBody.Style, [System.Drawing.GraphicsUnit]::Pixel)
  # No limit here: the box would cut a longer paste without a word. The dashboard refuses a note
  # that is too long, says so, and the text stays in the box.
  $box.MaxLength = 0
  return $box
}

# -CheckPaste <file>: the capture box as the window builds it, given the file's text as a paste
# (EM_REPLACESEL, the edit control's own insert, so the system clipboard is never touched), and
# what Ctrl+Enter would send. For the self-test.
if ($CheckPaste) {
  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
  $f = New-Object System.Windows.Forms.Form
  $box = New-CaptureBox
  $f.Controls.Add($box)
  $null = $box.Handle
  $pasted = [System.IO.File]::ReadAllText($CheckPaste, [System.Text.Encoding]::UTF8)
  [void][DoddWidgetWin32]::SendMessage($box.Handle, 0x00C2, [IntPtr]1, $pasted)
  "multiline: $($box.Multiline) acceptsReturn: $($box.AcceptsReturn)"
  "sends: " + ($box.Text.Trim() -replace "`r", '\r' -replace "`n", '\n')
  "keys: enter=$(Get-CaptureKeyAction 'Return' $false) ctrl+enter=$(Get-CaptureKeyAction 'Return' $true) esc=$(Get-CaptureKeyAction 'Escape' $false)"
  $f.Dispose()
  exit 0
}

$null = Stop-StaleWidgets
$mutex = New-Object System.Threading.Mutex($false, $mutexName)
if (-not $mutex.WaitOne(0)) { exit 0 }

# --- The window ---------------------------------------------------------------------------
[System.Windows.Forms.Application]::EnableVisualStyles()
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Dodd health'
$form.FormBorderStyle = 'None'
$form.TopMost = $true
$form.ShowInTaskbar = $false
$form.StartPosition = 'Manual'
$form.BackColor = $windowColor
$form.KeyPreview = $true
$form.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'NonPublic,Instance').SetValue($form, $true, $null)

# The capture field: a borderless text box laid over the painted field while capture is open.
$tb = New-CaptureBox
$tb.Visible = $false
$script:captureJob = $null  # the send in flight (Start-CaptureSend), moved on by the UI timer
$form.Controls.Add($tb)

$script:model = Build-Model ([pscustomobject]@{ Dashboard = 'checking'; Banners = @(); At = $null })
$script:lp = $null          # layout of the bar
$script:lc = $null          # layout of the card
$script:cur = $null         # size and blend of the frame on screen now
$script:animT = 0.0         # 0 = bar, 1 = card; moves toward the target over $animMs
$script:lastTick = Get-Date
$animMs = 180
$closeDelayMs = 1000        # how long the card stays open after the pointer leaves
$script:bp = $null          # the bar's picture, for the animation
$script:bc = $null          # the card's picture
$script:expanded = $false   # the target: the pointer is on the widget
$script:anchorBottom = 0
$script:hoverId = $null
$script:drag = $null
$script:outsideSince = $null
$script:last = $null
# Quick capture: Mode edit, saving, error or done; Message; Until. Not named "capture": a script
# variable is case-insensitive, so $script:capture was the -Capture parameter, a [string]; the state
# object turned into text ("@{Mode=edit; ...}"), its Mode was always empty and the card never closed.
$script:quickCapture = $null
$script:flash = $null       # a button showing its result for a moment (Copied)
$posFile = Join-Path $StateDir 'position.json'

function Ensure-TopMost {
  try {
    if ($form -and $form.IsHandleCreated -and -not $form.IsDisposed) {
      $hwndTopMost = [IntPtr]::new(-1)
      # SWP_NOSIZE (0x1) | SWP_NOMOVE (0x2) | SWP_NOACTIVATE (0x10)
      [void][DoddWidgetWin32]::SetWindowPos($form.Handle, $hwndTopMost, 0, 0, 0, 0, 0x0013)
    }
  } catch { }
}

function Ensure-OnScreen {
  param([int]$W, [int]$H)
  if ($W -le 0 -or $H -le 0) { return }
  $pt = New-Object System.Drawing.Point(($form.Left + [int]($W / 2)), ($script:anchorBottom - [int]($H / 2)))
  $wa = $null
  foreach ($s in [System.Windows.Forms.Screen]::AllScreens) {
    if ($s.WorkingArea.Contains($pt)) { $wa = $s.WorkingArea; break }
  }
  if ($null -eq $wa) {
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Left = $wa.Left + (ToDevice 16)
    $script:anchorBottom = $wa.Bottom - (ToDevice 16)
    return
  }
  $maxX = [Math]::Max($wa.Left, $wa.Right - $W)
  $form.Left = [Math]::Max($wa.Left, [Math]::Min($maxX, $form.Left))
  $minBottom = $wa.Top + $H
  $script:anchorBottom = [Math]::Max($minBottom, [Math]::Min($wa.Bottom, $script:anchorBottom))
}

# The window between the bar and the card: size moves, the bar's content fades out as the
# card's fades in. Both stay bottom-aligned, so the window grows upward from the bar's spot.
function Apply-Frame {
  $t = $script:animT
  $e = $t * $t * (3 - 2 * $t)
  $lp = $script:lp
  $lc = $script:lc
  $w = [int][Math]::Round($lp.W + ($lc.W - $lp.W) * $e)
  $h = [int][Math]::Round($lp.H + ($lc.H - $lp.H) * $e)
  $script:cur = @{ W = $w; H = $h; R = 5; E = $e }
  $dw = ToDevice $w
  $dh = ToDevice $h
  if (-not $script:drag) { Ensure-OnScreen $dw $dh }
  # The region first: a frame with the new size and the old clip shows a square edge.
  $form.Region = New-Object System.Drawing.Region((New-RoundPath 0 0 $dw $dh (5 * $uiScale)))
  $form.SetBounds($form.Left, ($script:anchorBottom - $dh), $dw, $dh)
  Place-Field
  $form.Invalidate()
}

# The text box sits on the painted field only while the card is fully open in capture mode.
function Place-Field {
  $f = if ($script:lc) { $script:lc.Field } else { $null }
  $show = ($f -and $script:animT -ge 0.99 -and $script:quickCapture -and ($script:quickCapture.Mode -eq 'edit' -or $script:quickCapture.Mode -eq 'error'))
  if ($show) {
    $tb.SetBounds((ToDevice ($f.X + 10)), (ToDevice ($f.Y + 7)), (ToDevice ($f.Width - 20)), (ToDevice ($f.Height - 14)))
    if (-not $tb.Visible) { $tb.Visible = $true; [void]$tb.Focus() }
  } elseif ($tb.Visible) {
    $tb.Visible = $false
  }
}

function Apply-Layout {
  # Both shapes get the wider of the two natural widths, so only the height changes
  # between them: with unequal widths the text jumped sideways during the move.
  $flash = if ($script:flash -and (Get-Date) -lt $script:flash.Until) { $script:flash.Id } else { '' }
  $common = [Math]::Max((New-Layout $script:model $false).Natural, (New-Layout $script:model $true).Natural)
  $script:lp = New-Layout $script:model $false $common
  $script:lc = New-Layout $script:model $true $common $script:quickCapture $flash
  if ($script:bp) { $script:bp.Dispose() }
  if ($script:bc) { $script:bc.Dispose() }
  $script:bp = Render-Bitmap $script:lp
  $script:bc = Render-Bitmap $script:lc
  Apply-Frame
}

# A refresh in the background. Update-View starts it, the fast clock moves it on (Step-View), and what
# is on screen stays until it is complete. One at a time: asked for by hand while one is running, one more
# follows it.
$script:round = $null
$script:askAgain = $false
function Update-View {
  param([switch]$ForceSlow)
  if ($script:round) { if ($ForceSlow) { $script:askAgain = $true }; return }
  $script:round = Start-Round -ForceSlow:$ForceSlow
}

function Step-View {
  $round = $script:round
  try {
    if (-not (Step-Round $round)) { return }
  } catch {
    Stop-Round
    throw
  }
  $script:round = $null
  if ($script:flash -and $script:flash.Id -eq 'retry') { $script:flash = $null }
  Show-Snapshot $round.Result
  if ($script:askAgain) { $script:askAgain = $false; Update-View -ForceSlow }
}

function Stop-Round {
  if ($script:round -and $script:round.Update.Status) { Close-InstallStatus $script:round.Update.Status }
  # Its lists are lost with it: the next refresh asks for them again.
  if ($script:round -and $script:round.Lists) { $script:slowAt = [DateTime]::MinValue }
  $script:round = $null
}

function Show-Snapshot {
  param($S)
  $script:last = $S
  $script:model = Build-Model $S
  # A refresh that finds the dashboard not up hides the field (the card has no capture then) but
  # keeps capture open and the typed text in the box, so one slow answer loses nothing.
  Apply-Layout
}

function Save-Position {
  $null = New-Item -ItemType Directory -Force -Path $StateDir
  # Device pixels; "scale" marks them as such (a file without it is from before DPI awareness).
  @{ x = $form.Left; bottom = ($form.Top + $form.Height); scale = $uiScale } | ConvertTo-Json | Set-Content -Path $posFile -Encoding UTF8
  $script:anchorBottom = $form.Top + $form.Height
}

function Set-MutedFailing {
  if (-not $script:last -or -not $script:last.Jobs) { return }
  $ids = @(Get-Muted) + @($script:last.Jobs.Failing | ForEach-Object { $_.Id }) + @($script:last.Jobs.Late | ForEach-Object { $_.Id })
  Save-Muted ($ids | Select-Object -Unique)
  Update-View
}

function Start-Capture {
  # Text typed earlier and not sent (closed by a click elsewhere, or kept through a tick that
  # found the dashboard down) is still in the box.
  $script:quickCapture = [pscustomobject]@{ Mode = 'edit'; Message = ''; Preview = ''; Until = $null }
  Apply-Layout
  try { $form.Activate() } catch { }
  [void]$tb.Focus()
  $tb.SelectionStart = $tb.TextLength
}

function Stop-Capture {
  $script:quickCapture = $null
  $script:captureJob = $null
  $tb.Text = ''
  Apply-Layout
}

# The box lost keyboard focus (another window was clicked or switched to), or the card closed
# without it: an empty capture ends; typed text stays in the box, still in capture mode, so the
# field shows it again when the card next opens. A send in flight is left alone.
function Release-Capture {
  if (-not $script:quickCapture) { return }
  if ((Get-CaptureRelease $script:quickCapture.Mode ([bool]$tb.Text.Trim())) -eq 'end') { Stop-Capture }
}

# Starts the send; the UI timer moves it on (Step-Capture), so the window never waits for it.
function Submit-Capture {
  if (-not $script:quickCapture -or $script:quickCapture.Mode -eq 'saving') { return }
  $text = $tb.Text.Trim()
  if (-not $text) { [void]$tb.Focus(); return }
  $script:quickCapture = [pscustomobject]@{ Mode = 'saving'; Message = ''; Preview = $text; Until = $null }
  $script:captureJob = Start-CaptureSend $text
  Apply-Layout
}

function Step-Capture {
  $job = $script:captureJob
  if (-not $job -or -not (Step-CaptureSend $job)) { return }
  $script:captureJob = $null
  if (-not $script:quickCapture) { return }   # cancelled while it was sending
  $r = $job.Result
  if ($r.Ok) {
    $tb.Text = ''
    $script:quickCapture = [pscustomobject]@{ Mode = 'done'; Message = $r.Id; Preview = ''; Until = (Get-Date).AddSeconds(3) }
    $script:slowAt = [DateTime]::MinValue   # the inbox count, at the next tick
    Write-WidgetLog "captured $($r.Id)"
  } else {
    $script:quickCapture = [pscustomobject]@{ Mode = 'error'; Message = $r.Error; Preview = ''; Until = $null }
  }
  Apply-Layout
  if ($script:quickCapture.Mode -eq 'error') { [void]$tb.Focus() }
}

function Invoke-Hit {
  param($Hit)
  switch ($Hit.Action) {
    'open' { Start-Process ((Resolve-OpenUrl).Url + [string]$Hit.Path) }
    'capture' { Start-Capture }
    'capture-submit' { Submit-Capture }
    'capture-cancel' { Stop-Capture }
    'copy-start' {
      try { [System.Windows.Forms.Clipboard]::SetText($script:model.StartCommand) } catch { }
      $script:flash = @{ Id = 'copy-start'; Until = (Get-Date).AddSeconds(2) }
      Apply-Layout
    }
    'retry' {
      Update-View -ForceSlow
      $script:flash = @{ Id = 'retry'; Until = (Get-Date).AddSeconds(30) }
      Apply-Layout
    }
  }
}

function Get-HitAt {
  param([int]$X, [int]$Y)
  # Only once the card is fully open; its targets are laid out for the card's own size.
  if ($script:animT -lt 0.99 -or -not $script:lc) { return $null }
  foreach ($hit in $script:lc.Hits) {
    if ($hit.Rect.Contains([single]$X, [single]$Y)) { return $hit }
  }
  return $null
}

function Paint-Frame {
  param($g)
  $c = $script:cur
  if (-not $c -or -not $script:lp) { return }
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  # ClearType needs an opaque draw; while the two layouts blend, use plain anti-aliasing.
  $moving = ($c.E -gt 0.001 -and $c.E -lt 0.999)
  $g.TextRenderingHint = if ($moving) { [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit } else { [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit }
  # Staggered, not a plain cross-fade: the bar's content is gone by 29% of the way and the
  # card's starts at 28%, so the two never show together.
  $pillAlpha = [Math]::Max(0, 1 - $c.E * 3.5)
  $cardAlpha = [Math]::Max(0, ($c.E - 0.28) / 0.72)
  if ($moving) {
    # While it moves, blit the two layouts' pictures (drawn once per update) instead of
    # redrawing every tag and line each frame: that is what made it stutter.
    # The pictures are already at device size.
    Draw-Faded $g $script:bp $pillAlpha (ToDevice ($c.H - $script:lp.H))
    Draw-Faded $g $script:bc $cardAlpha (ToDevice ($c.H - $script:lc.H))
  } else {
    $state = $g.Save()
    $g.ScaleTransform([single]$uiScale, [single]$uiScale)
    Paint-Ops $g $script:lp.Ops $pillAlpha ($c.H - $script:lp.H) $script:hoverId
    Paint-Ops $g $script:lc.Ops $cardAlpha ($c.H - $script:lc.H) $script:hoverId
    $g.Restore($state)
  }
  # The border last, so a fading picture does not dim it: one device pixel per 96-dpi pixel.
  $penBorder = New-Object System.Drawing.Pen($col.separator, [single][Math]::Max(1, [Math]::Round($uiScale)))
  $g.DrawPath($penBorder, (New-RoundPath 0.5 0.5 ((ToDevice $c.W) - 1) ((ToDevice $c.H) - 1) (5 * $uiScale)))
  $penBorder.Dispose()
}

function Draw-Faded {
  param($g, $bmp, [double]$alpha, [int]$y)
  if ($alpha -le 0.02 -or -not $bmp) { return }
  $cm = New-Object System.Drawing.Imaging.ColorMatrix
  $cm.Matrix33 = [single][Math]::Min(1, $alpha)
  $ia = New-Object System.Drawing.Imaging.ImageAttributes
  $ia.SetColorMatrix($cm)
  $dest = New-Object System.Drawing.Rectangle(0, $y, $bmp.Width, $bmp.Height)
  $g.DrawImage($bmp, $dest, 0, 0, $bmp.Width, $bmp.Height, [System.Drawing.GraphicsUnit]::Pixel, $ia)
  $ia.Dispose()
}

$form.Add_Paint({
  param($s, $e)
  try { Paint-Frame $e.Graphics } catch { Write-WidgetLog "Paint-Frame error: $($_.Exception.Message)" }
})

# Where it starts: the saved spot if still on a screen, else bottom-left of the primary
# screen. An older position file holds the top edge (y) instead of the bottom.
$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$startX = $wa.Left + (ToDevice 16)
$script:anchorBottom = $wa.Bottom - (ToDevice 16)
if (Test-Path $posFile) {
  try {
    $p = Get-Content $posFile -Raw | ConvertFrom-Json
    $bottom = if ($p.bottom) { [int]$p.bottom } else { [int]$p.y + 80 }
    # A file from before DPI awareness holds the scaled-down coordinates Windows gave the window.
    $k = if ($p.scale) { 1.0 } else { $uiScale }
    $px = [int][Math]::Round([double]$p.x * $k)
    $bottom = [int][Math]::Round([double]$bottom * $k)
    $pt = New-Object System.Drawing.Point($px, ($bottom - 10))
    foreach ($s in [System.Windows.Forms.Screen]::AllScreens) {
      if ($s.WorkingArea.Contains($pt)) { $startX = $px; $script:anchorBottom = $bottom; break }
    }
  } catch { }
}
$form.Left = $startX
Apply-Layout

# Drag from anywhere (bar or card). A press that moved is not a click; a click on a row,
# link or button runs it, a click on the bar does nothing.
$form.Add_MouseDown({
  param($s, $e)
  if ($e.Button -eq 'Left') {
    $script:drag = @{ Start = [System.Windows.Forms.Cursor]::Position; Origin = $form.Location; Moved = $false }
  }
})
$form.Add_MouseMove({
  param($s, $e)
  if ($script:drag) {
    $c = [System.Windows.Forms.Cursor]::Position
    $dx = $c.X - $script:drag.Start.X
    $dy = $c.Y - $script:drag.Start.Y
    if ($script:drag.Moved -or [Math]::Abs($dx) -gt 3 -or [Math]::Abs($dy) -gt 3) {
      $script:drag.Moved = $true
      $form.Location = New-Object System.Drawing.Point(($script:drag.Origin.X + $dx), ($script:drag.Origin.Y + $dy))
      $script:anchorBottom = $form.Top + $form.Height
    }
    return
  }
  $hit = Get-HitAt ($e.X / $uiScale) ($e.Y / $uiScale)
  $id = if ($hit) { $hit.Id } else { $null }
  if ($id -ne $script:hoverId) {
    $script:hoverId = $id
    $form.Cursor = if ($hit) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default }
    $form.Invalidate()
  }
})
$form.Add_MouseUp({
  param($s, $e)
  if ($script:drag) {
    $moved = $script:drag.Moved
    $script:drag = $null
    if ($moved) { Save-Position }
    else {
      $hit = Get-HitAt ($e.X / $uiScale) ($e.Y / $uiScale)
      if ($hit) {
        try { Invoke-Hit $hit } catch { Write-WidgetLog "click error: $($_.Exception.Message)" }
      }
    }
  }
})

$tb.Add_KeyDown({
  param($s, $e)
  switch (Get-CaptureKeyAction $e.KeyCode.ToString() $e.Control) {
    'submit' { $e.SuppressKeyPress = $true; try { Submit-Capture } catch { Write-WidgetLog "capture error: $($_.Exception.Message)" } }
    'cancel' { $e.SuppressKeyPress = $true; Stop-Capture }
  }
})
# Clicking elsewhere (or switching windows) takes the keyboard focus from the box, which ends the
# hold on the card; an empty capture ends now, typed text stays for the next time the card opens.
$form.Add_Deactivate({
  try { Release-Capture } catch { Write-WidgetLog "deactivate error: $($_.Exception.Message)" }
})

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$refresh = $menu.Items.Add('Refresh now')
$refresh.Add_Click({ Update-View -ForceSlow })
$mute = $menu.Items.Add('Mute the failing jobs shown')
$mute.Add_Click({ Set-MutedFailing })
$unmute = $menu.Items.Add('Clear muted jobs')
$unmute.Add_Click({ Save-Muted @(); Update-View })
$exit = $menu.Items.Add('Exit')
$exit.Add_Click({ $form.Close() })
$form.ContextMenuStrip = $menu

# Data every -EverySeconds. A faster tick opens the card while the pointer is on the
# window, and closes it one second after the pointer leaves. A capture holds it open only
# while the text box has keyboard focus and typed text, or a send is in flight (Get-CaptureHold).
# The closed bar at rest needs the fast tick only ten times a second: almost all of the widget's
# processor time went into it. The pointer's arrival makes it fast at once, so the card opens as before.
$tickMs = 16
$restMs = 100
$script:resting = $false
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = [Math]::Max(5, $EverySeconds) * 1000
$timer.Add_Tick({
  try {
    Update-View
    Ensure-TopMost
  } catch {
    Write-WidgetLog "Update-View tick error: $($_.Exception.Message)"
  }
})

$uiTimer = New-Object System.Windows.Forms.Timer
$uiTimer.Interval = $tickMs
$uiTimer.Add_Tick({
  try {
    # Not Get-Date, and no call of a function for nothing: at rest they were half of the step.
    $now = [DateTime]::Now
    # After a rest the movement starts with one short step, not with the length of the pause.
    $dt = if ($script:resting) { $tickMs } else { ($now - $script:lastTick).TotalMilliseconds }
    $script:lastTick = $now

    if ($script:round) { Step-View }
    if ($script:captureJob) { Step-Capture }
    if ($script:quickCapture -and $script:quickCapture.Mode -eq 'done' -and $now -gt $script:quickCapture.Until) {
      $script:quickCapture = $null
      Apply-Layout
    }
    if ($script:flash -and $now -gt $script:flash.Until) {
      $script:flash = $null
      Apply-Layout
    }
    # Only a send in flight or a focused box with typed text holds the card open (see Get-CaptureHold).
    $hold = [bool]($script:quickCapture -and (Get-CaptureHold $script:quickCapture.Mode $tb.Focused ([bool]$tb.Text.Trim())))
    $inside = $form.Bounds.Contains([System.Windows.Forms.Cursor]::Position)
    if ($inside -or $script:drag -or $hold) {
      $script:outsideSince = $null
      if ($inside -or $hold) { $script:expanded = $true }
    } elseif ($script:expanded) {
      if ($null -eq $script:outsideSince) { $script:outsideSince = $now }
      elseif (($now - $script:outsideSince).TotalMilliseconds -ge $closeDelayMs) {
        $script:expanded = $false
        $script:outsideSince = $null
        $script:hoverId = $null
        $form.Cursor = [System.Windows.Forms.Cursors]::Default
      }
    }

    # Move toward the target over $animMs, whichever way.
    $target = if ($script:expanded) { 1.0 } else { 0.0 }
    if ($script:animT -ne $target) {
      $step = $dt / $animMs
      if ($target -gt $script:animT) { $script:animT = [Math]::Min($target, $script:animT + $step) }
      else { $script:animT = [Math]::Max($target, $script:animT - $step) }
      Apply-Frame
    }
    $script:resting = (-not $script:expanded -and -not $script:drag -and $script:animT -le 0)
    $interval = if ($script:resting) { $restMs } else { $tickMs }
    if ($uiTimer.Interval -ne $interval) { $uiTimer.Interval = $interval }
    # The card has closed with capture still open: end it if the box is empty (focused or not),
    # keep the typed text if not (the window never took focus, or lost it before the send ended).
    if ($script:quickCapture -and -not $script:expanded -and $script:animT -le 0 -and (-not $tb.Focused -or -not $tb.Text.Trim())) { Release-Capture }
  } catch {
    Write-WidgetLog "uiTimer tick error: $($_.Exception.Message)"
  }
})

$form.Add_MouseEnter({ $uiTimer.Interval = $tickMs })

$onDisplayChange = [System.EventHandler]{
  try {
    if ($script:cur) { Ensure-OnScreen (ToDevice $script:cur.W) (ToDevice $script:cur.H); Apply-Frame }
    Ensure-TopMost
  } catch {
    Write-WidgetLog "DisplaySettingsChanged error: $($_.Exception.Message)"
  }
}
$onPowerChange = [Microsoft.Win32.PowerModeChangedEventHandler]{
  param($s, $e)
  try {
    if ($e.Mode -eq [Microsoft.Win32.PowerModes]::Resume) {
      if ($script:cur) { Ensure-OnScreen (ToDevice $script:cur.W) (ToDevice $script:cur.H); Apply-Frame }
      Ensure-TopMost
      Update-View -ForceSlow
    }
  } catch {
    Write-WidgetLog "PowerModeChanged error: $($_.Exception.Message)"
  }
}
[Microsoft.Win32.SystemEvents]::add_DisplaySettingsChanged($onDisplayChange)
[Microsoft.Win32.SystemEvents]::add_PowerModeChanged($onPowerChange)

$form.Add_Shown({
  try {
    Update-View -ForceSlow
    Ensure-TopMost
  } catch {
    Write-WidgetLog "Initial Update-View error: $($_.Exception.Message)"
  }
  $timer.Start()
  $uiTimer.Start()
})

try {
  [void]$form.ShowDialog()
} finally {
  try { [Microsoft.Win32.SystemEvents]::remove_DisplaySettingsChanged($onDisplayChange) } catch { }
  try { [Microsoft.Win32.SystemEvents]::remove_PowerModeChanged($onPowerChange) } catch { }
  $timer.Stop()
  $uiTimer.Stop()
  # Closed during a refresh: node and the open requests end with the window.
  Stop-Round
  foreach ($client in $script:http.Values) { $client.Dispose() }
  $mutex.ReleaseMutex()
}
