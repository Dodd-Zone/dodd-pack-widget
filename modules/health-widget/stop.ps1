param(
  [string]$Workspace = $env:DODD_HOME,
  [switch]$All
)

# Stops the Dodd health widget of one workspace: -Workspace, else DODD_HOME.
# A widget started with "-Workspace <absolute folder>" (as the dashboard starts it) is
# stopped only when that folder is this workspace. A widget started without -Workspace,
# or with a relative one, has a workspace that cannot be read back, so it is left
# running and counted. -All, or neither -Workspace nor DODD_HOME, stops every widget on
# the machine. An explicit but empty -Workspace stops nothing.
# A core that passes -Workspace (Dodd core 0.50.1 and later) scopes the stop an
# update runs; an older core passes nothing, so the update's DODD_HOME decides.

function Get-NormalPath([string]$Path) {
  # A quoted path ending in a backslash ("C:\ws\") reaches PowerShell as C:\ws" from cmd.
  $Path = "$Path".Trim().Trim('"').Trim()
  if (-not $Path) { return '' }
  # A bare drive (restart.cmd "C:\" hands over C:) means its root, not its current folder.
  if ($Path -match '^[A-Za-z]:$') { $Path += '\' }
  try { $Path = [System.IO.Path]::GetFullPath($Path) } catch { }
  return $Path.TrimEnd('\', '/').ToLowerInvariant()
}

function Get-WidgetWorkspace([string]$CommandLine) {
  $value = $null
  if ($CommandLine -match '(?i)\s-Workspace(?::|\s+)"([^"]*)"') { $value = $Matches[1] }
  elseif ($CommandLine -match '(?i)\s-Workspace(?::|\s+)([^\s"]+)') { $value = $Matches[1] }
  # Relative to the widget's own folder at launch, which is not known here.
  if ($null -eq $value -or -not [System.IO.Path]::IsPathRooted($value.Trim('"'))) { return $null }
  return $value
}

if (-not $All -and $PSBoundParameters.ContainsKey('Workspace') -and -not (Get-NormalPath $Workspace)) {
  Write-Error 'stop.ps1: -Workspace is empty; nothing stopped (use -All to stop every widget).'
  exit 1
}

$widgets = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" |
  Where-Object { $_.CommandLine -like '*dodd-health.ps1*' })

$target = Get-NormalPath $Workspace
$stopped = 0
$unknown = 0
foreach ($p in $widgets) {
  if (-not $All -and $target) {
    $own = Get-WidgetWorkspace $p.CommandLine
    if ($null -eq $own) { $unknown++; continue }
    if ((Get-NormalPath $own) -ne $target) { continue }
  }
  try {
    Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop
    $stopped++
  } catch { }
}

$note = if ($unknown) { "; left $unknown widget(s) started without an absolute -Workspace" } else { '' }
$scope = if ($All -or -not $target) { 'all workspaces' } else { "workspace $Workspace" }
"stopped $stopped widget process(es) for $scope$note"
