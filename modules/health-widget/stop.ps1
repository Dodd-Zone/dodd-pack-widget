param(
  [string]$Workspace = $env:DODD_HOME,
  [switch]$All,
  [switch]$List
)

# Stops the Dodd health widget of one workspace: -Workspace, else DODD_HOME. Without either it
# stops nothing and says so; -All stops every widget on the machine. -List stops nothing: it
# names the processes that the same call without it would stop.
#
# A widget started with "-Workspace <absolute folder>" (as the dashboard starts it) is
# stopped only when that folder is this workspace. A widget started without -Workspace,
# or with a relative one, has a workspace that cannot be read back, so it is left
# running and counted. Only a running widget counts: not another program that mentions its
# file, and not one of its short runs (-Probe, -Render...), which end by themselves.

function Get-NormalPath([string]$Path) {
  # A quoted path ending in a backslash ("C:\ws\") reaches PowerShell as C:\ws" from cmd.
  $Path = "$Path".Trim().Trim('"').Trim()
  if (-not $Path) { return '' }
  # A bare drive (restart.cmd "C:\" hands over C:) means its root, not its current folder.
  if ($Path -match '^[A-Za-z]:$') { $Path += '\' }
  try { $Path = [System.IO.Path]::GetFullPath($Path) } catch { }
  return $Path.TrimEnd('\', '/').ToLowerInvariant()
}

# PowerShell started with -File and the widget's script, and none of the script's short runs.
function Test-Widget([string]$CommandLine) {
  $own = '(?i)^(?<before>.*?(?:powershell|pwsh)(?:\.exe)?"?(?:\s+-\w+(?:\s+(?!-)(?:"[^"]*"|[^\s"]+))?)*?)\s+-f(?:i|il|ile)?\s+(?:"(?:[^"]*[\\/])?dodd-health\.ps1"|(?:[^\s"]*[\\/])?dodd-health\.ps1)(?<after>\s.*)?$'
  if ($CommandLine -notmatch $own) { return $false }
  $before = $Matches['before']
  $after = "$($Matches['after'])" -replace '"[^"]*"', '""'
  # After -Command or -EncodedCommand the rest of the line is text, after another -File it belongs to that script.
  if ($before -match '(?i)\s-(?:c|co|com\w*|e|ec|en\w*|f|fi|fil|file)(?:\s|$)') { return $false }
  return $after -notmatch '(?i)\s-(?:Probe|Render|Capture|Bind|CheckPaste|CheckHold)\b'
}

function Get-WidgetWorkspace([string]$CommandLine) {
  $value = $null
  if ($CommandLine -match '(?i)\s-Workspace(?::|\s+)"([^"]*)"') { $value = $Matches[1] }
  elseif ($CommandLine -match '(?i)\s-Workspace(?::|\s+)([^\s"]+)') { $value = $Matches[1] }
  # Relative to the widget's own folder at launch, which is not known here.
  if ($null -eq $value -or -not [System.IO.Path]::IsPathRooted($value.Trim('"'))) { return $null }
  return $value
}

$target = Get-NormalPath $Workspace
if (-not $All -and -not $target) {
  $why = if ($PSBoundParameters.ContainsKey('Workspace')) { '-Workspace is empty' } else { 'no workspace given (-Workspace or DODD_HOME)' }
  Write-Error "stop.ps1: $why; nothing stopped (use -All to stop every widget)."
  exit 1
}

$widgets = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" |
  Where-Object { Test-Widget $_.CommandLine })

$stopped = 0
$unknown = 0
foreach ($p in $widgets) {
  $own = Get-WidgetWorkspace $p.CommandLine
  if (-not $All) {
    if ($null -eq $own) { $unknown++; continue }
    if ((Get-NormalPath $own) -ne $target) { continue }
  }
  if ($List) {
    "would stop process $($p.ProcessId), $(if ($null -eq $own) { 'started without an absolute -Workspace' } else { "workspace $own" })"
    $stopped++
    continue
  }
  try {
    Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop
    $stopped++
  } catch { }
}

$note = if ($unknown) { "; left $unknown widget(s) started without an absolute -Workspace" } else { '' }
$scope = if ($All) { 'all workspaces' } else { "workspace $Workspace" }
$did = if ($List) { 'nothing stopped, would stop' } else { 'stopped' }
"$did $stopped widget process(es) for $scope$note"
