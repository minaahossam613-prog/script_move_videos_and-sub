# ---- path setup: the folder that holds the script or the exe ----
param(
    [switch]$Console,   # force the text mode (no window)
    [switch]$Gui,       # force the window, also when input or output is redirected
    [switch]$DryRun     # plan 3.7: show the plan and write DRY log lines, move nothing
)
# MyCommand.Path is empty inside a packaged .exe, so the exe folder is used there
$scriptPath = $MyInvocation.MyCommand.Path
# a relative start (".\move_videos.ps1") must still find the real folder
if ($scriptPath -and -not [IO.Path]::IsPathRooted($scriptPath)) {
    try { $scriptPath = [IO.Path]::GetFullPath($scriptPath) } catch { $scriptPath = $null }
}
if ($scriptPath -and (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
    $env:BATDIR  = Split-Path -Parent $scriptPath                       # folder the script or exe sits in
    $env:BATFILE = $scriptPath                                          # the script itself (never moved)
}
elseif ($env:BATDIR -and $env:BATFILE) {
    # started by the .bat, which already set both values
}
else {
    $env:BATDIR  = [AppDomain]::CurrentDomain.BaseDirectory                       # folder the exe sits in
    $env:BATFILE = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName  # the exe itself (never moved)
}
# -Console and -Gui work through the environment, because the .bat can not pass parameters
$env:MV_FORCE_CONSOLE = ''
$env:MV_FORCE_GUI = ''
if ($Console) { $env:MV_FORCE_CONSOLE = '1' }
if ($Gui) { $env:MV_FORCE_GUI = '1' }
if (-not $env:MV_DRYRUN) { $env:MV_DRYRUN = '' }
if ($DryRun) { $env:MV_DRYRUN = '1' }
# The console window is sized only when one exists. A window-only .exe has none,
# and starting cmd.exe there would open a console and hang.
if (-not ('Win32.Con' -as [type])) {
    Add-Type -Namespace Win32 -Name Con -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();'
}
try { if ([Win32.Con]::GetConsoleWindow() -ne [IntPtr]::Zero) { cmd /c "mode con cols=100 lines=45" | Out-Null } } catch {}
