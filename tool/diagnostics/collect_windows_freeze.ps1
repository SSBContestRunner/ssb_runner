# SSB Runner - Windows 假死取证脚本 / Windows freeze evidence collector
#
# Why this exists:
#   A session that starts, plays the noise bed and then freezes leaves nothing in
#   the log: INFO records are buffered for two seconds, so the last records before
#   the hang are lost with the blocked isolate. This script reproduces the freeze
#   and captures what survives it:
#
#     * a user-mode minidump of the still-living process (thread stacks of every
#       thread), which is the only way to see where an isolate is blocked;
#     * a per-thread table that already answers "who is hot, and in which module":
#       CPU delta over a two second window, wait state, entry-point module, the
#       module of the thread's current instruction pointer, and the thread name;
#       the window-owning thread (the one Windows calls unresponsive) is marked;
#     * the application log copied at the exact moment of the freeze, before the
#       process is closed, with the byte size and wall clock to line it up;
#     * cdb-symbolised stacks when the Windows SDK debuggers are installed;
#     * the loaded modules with their file versions (the flutter_soloud version
#       decides which native paths are even present);
#     * the native boot/exit timeline in %TEMP%\ssb_runner_boot, the preference
#       files and the audio endpoint list.
#
#   Everything lands in one folder on the Desktop and is zipped for sending back.
#   Nothing is installed, nothing needs administrator rights, no registry key is
#   modified.
#
# Usage:
#   Double-click collect_windows_freeze.cmd (recommended), or:
#     powershell -NoProfile -ExecutionPolicy Bypass -File collect_windows_freeze.ps1
#   Optional switches:
#     -AppPath <path to ssb_runner.exe>   -OutputDir <folder>
#     -HangTimeoutSeconds <n>             -NoZip
#     -CheckOnly                          environment check only, launches nothing
#
# The three checks mirror docs/design/windows_session_start_freeze_analysis.md §4:
#   A) audio disabled  (SSB_RUNNER_DISABLE_AUDIO=1) - is audio the only variable?
#   B) normal run                                  - reproduce and dump the hang
#   C) normal run on another output endpoint       - driver/endpoint specific?
#
# Reading the output later, without a debugger:
#   freeze-B.txt names the one thread that burned CPU and whether its entry point
#   or its current instruction pointer is in flutter_windows.dll / app.so (a Dart
#   isolate) or in flutter_soloud_plugin.dll / ntdll / a driver (native). That is
#   the distinction the previous round could not make from the thread table alone.

[CmdletBinding()]
param(
  [string]$AppPath,
  [string]$OutputDir,
  [int]$HangTimeoutSeconds = 180,
  [switch]$NoZip,
  [switch]$CheckOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
if (-not $OutputDir) {
  $desktop = [Environment]::GetFolderPath('Desktop')
  if (-not $desktop) { $desktop = $env:USERPROFILE }
  $OutputDir = Join-Path $desktop "SSB-Runner-诊断-$script:Stamp"
}
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
$script:OutputDir = (Resolve-Path $OutputDir).Path
$script:DumpDir = Join-Path $script:OutputDir 'dumps'
$script:LogDir = Join-Path $env:APPDATA 'com.ssbrunner\ssb_runner\log'
$script:DataDir = Join-Path $env:APPDATA 'com.ssbrunner\ssb_runner'
$script:TraceDir = Join-Path $env:TEMP 'ssb_runner_boot'
$script:Answers = New-Object 'System.Collections.Generic.List[string]'
# CPU is sampled twice this far apart: the delta is the only number that says
# which thread is burning CPU right now, a cumulative total does not.
$script:CpuSampleSeconds = 2

New-Item -ItemType Directory -Force -Path $script:DumpDir | Out-Null
try {
  # A transcript makes the tester's answers and the console output reproducible.
  Start-Transcript -Path (Join-Path $script:OutputDir 'session.txt') -Force | Out-Null
} catch {
  # Transcripts are unavailable in some hosts; the ZIP is still complete.
}

# region native helpers ----------------------------------------------------------

# Everything here is read-only except SuspendThread/ResumeThread, which are used
# only to read a thread's instruction pointer at the freeze and are released
# immediately. No debugger, no driver, no elevation.
$script:NativeReady = $false
try {
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class SsbNative
{
    public const uint THREAD_SUSPEND_RESUME = 0x0002;
    public const uint THREAD_GET_CONTEXT = 0x0008;
    public const uint THREAD_QUERY_INFORMATION = 0x0040;
    public const uint THREAD_QUERY_LIMITED_INFORMATION = 0x0800;

    // ThreadQuerySetWin32StartAddress: the real 64-bit entry point, which the
    // WMI Win32_Thread.StartAddress truncates to 32 bits and is therefore useless
    // for mapping a thread onto a module.
    public const int ThreadQuerySetWin32StartAddress = 9;

    // amd64 CONTEXT: our struct is only a byte buffer, but the register block is
    // fixed. RIP sits at 0xF8 and the whole structure is 1232 bytes, so the call
    // is given a buffer that is at least that large.
    public const int ContextAmd64Control = 0x00100001;
    public const int ContextSize = 1232;
    public const int ContextRipOffset = 0xF8;

    public const int MiniDumpWithThreadInfo = 0x00001000;

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern IntPtr OpenThread(uint access, bool inheritHandle, uint threadId);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern uint SuspendThread(IntPtr thread);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern uint ResumeThread(IntPtr thread);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CloseHandle(IntPtr handle);

    // Returns an HRESULT (0 == S_OK), not a bool.
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern int GetThreadDescription(IntPtr thread, out IntPtr description);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern IntPtr LocalFree(IntPtr memory);

    [DllImport("ntdll.dll")]
    public static extern int NtQueryInformationThread(IntPtr thread, int infoClass,
        out IntPtr info, int infoLength, out int returnLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool GetThreadContext(IntPtr thread, IntPtr context);

    [DllImport("user32.dll")]
    public static extern bool IsHungAppWindow(IntPtr window);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);

    [DllImport("dbghelp.dll", SetLastError = true)]
    public static extern bool MiniDumpWriteDump(IntPtr process, int processId, IntPtr file,
        int dumpType, IntPtr exceptionParam, IntPtr userStreamParam, IntPtr callbackParam);
}
'@ -ErrorAction Stop
  if ('SsbNative' -as [type]) { $script:NativeReady = $true }
} catch {
  # A locked-down host can refuse the in-memory compile. The dump, the log copy
  # and the plain thread table still work, so only the extra columns are lost.
  Write-Host "  native helpers unavailable: $($_.Exception.Message)" -ForegroundColor Yellow
}

# endregion native helpers -------------------------------------------------------

# region helpers -----------------------------------------------------------------

function Write-Step([string]$text) {
  Write-Host ''
  Write-Host ('=' * 74) -ForegroundColor DarkGray
  Write-Host " $text" -ForegroundColor Cyan
  Write-Host ('=' * 74) -ForegroundColor DarkGray
}

function Write-Note([string]$text) { Write-Host "  $text" -ForegroundColor Gray }
function Write-Warn2([string]$text) { Write-Host "  $text" -ForegroundColor Yellow }

function Save-Text([string]$name, [string]$text) {
  Set-Content -Path (Join-Path $script:OutputDir $name) -Value $text -Encoding UTF8
}

# Records one answer both in the console and in answers.txt, so the person
# reading the ZIP does not need to guess what the tester saw.
function Add-Answer([string]$key, [string]$value) {
  $script:Answers.Add("$key=$value") | Out-Null
  Save-Text 'answers.txt' ($script:Answers -join [Environment]::NewLine)
  Write-Note "已记录 / recorded: $key=$value"
}

function Ask-YesNo([string]$question) {
  while ($true) {
    $answer = Read-Host "  $question [Y/N]"
    switch ($answer.Trim().ToUpperInvariant()) {
      'Y' { return $true }
      'N' { return $false }
      '' { continue }
      default { Write-Warn2 '请输入 Y 或 N / please answer Y or N' }
    }
  }
}

# The installer is per-user, so the default location is under LOCALAPPDATA. The
# registry fallbacks cover a custom install folder and the alpha06 folder name.
function Find-AppPath {
  $candidates = New-Object 'System.Collections.Generic.List[string]'
  $candidates.Add((Join-Path $env:LOCALAPPDATA 'Programs\SSB_Runner\ssb_runner.exe'))
  $candidates.Add((Join-Path $env:LOCALAPPDATA 'Programs\SSB Runner\ssb_runner.exe'))
  foreach ($root in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall',
                      'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall',
                      'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')) {
    if (-not (Test-Path $root)) { continue }
    foreach ($key in Get-ChildItem $root -ErrorAction SilentlyContinue) {
      foreach ($valueName in @('Inno Setup: App Path', 'InstallLocation', 'DisplayIcon')) {
        $value = try { $key.GetValue($valueName) } catch { $null }
        if (-not $value) { continue }
        # DisplayIcon is often quoted and suffixed with an icon index: "C:\...\app.exe",0
        $value = ($value -replace ',\d+$', '').Trim().Trim('"')
        if (-not $value) { continue }
        if ($value -like '*.exe') { $candidates.Add($value) }
        else { $candidates.Add((Join-Path $value 'ssb_runner.exe')) }
      }
    }
  }
  foreach ($candidate in $candidates) {
    if ($candidate -and (Test-Path $candidate)) { return (Resolve-Path $candidate).Path }
  }
  return $null
}

# The leading comma stops PowerShell from unrolling the array on return, so the
# caller always receives an object[] (0, 1 or n items) and .Count is safe under
# Set-StrictMode. Without it an empty result becomes $null and a single result
# becomes a bare Process, and $null.Count is a terminating error.
function Get-SsbProcesses {
  return ,@(Get-Process -Name 'ssb_runner' -ErrorAction SilentlyContinue)
}

# procdump is the only dumper that can grab a hung process without a dialog;
# the comsvcs MiniDump entry shipped with Windows is the fallback.
function Get-Procdump {
  Get-Command procdump -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1
}

# cdb ships with the Windows SDK debuggers; when present it prints symbolised
# stacks without opening a debugger by hand.
function Find-Cdb {
  $roots = @(
    [Environment]::GetEnvironmentVariable('ProgramFiles(x86)'),
    [Environment]::GetEnvironmentVariable('ProgramFiles')
  ) | Where-Object { $_ }
  foreach ($root in $roots) {
    $cdb = Join-Path $root 'Windows Kits\10\Debuggers\x64\cdb.exe'
    if (Test-Path $cdb) { return $cdb }
  }
  return $null
}

# One process at a time: a leftover frozen instance keeps the audio device and the
# database busy and is itself a suspect for the slow startup seen in the report.
function Stop-SsbProcesses([int]$WaitSeconds = 20) {
  $running = Get-SsbProcesses
  if ($running.Count -eq 0) { return }
  foreach ($process in $running) {
    try { [void]$process.CloseMainWindow() } catch { }
  }
  $deadline = (Get-Date).AddSeconds($WaitSeconds)
  while ((Get-Date) -lt $deadline) {
    if ((Get-SsbProcesses).Count -eq 0) { return }
    Start-Sleep -Milliseconds 500
  }
  foreach ($process in Get-SsbProcesses) {
    try { $process.Kill() } catch { }
  }
  Start-Sleep -Seconds 1
}

# endregion helpers --------------------------------------------------------------

# region thread diagnostics ------------------------------------------------------

# Module ranges of the live process, so an address can be named. Built once per
# snapshot: the module list of a frozen process does not change.
function Get-ModuleMap([System.Diagnostics.Process]$Process) {
  $map = New-Object 'System.Collections.Generic.List[object]'
  try {
    foreach ($module in $Process.Modules) {
      # IntPtr has no implicit PowerShell cast: take the numeric value explicitly.
      $base = [uint64]$module.BaseAddress.ToInt64()
      $size = [uint64]$module.ModuleMemorySize
      if ($size -eq 0) { continue }
      $map.Add([pscustomobject]@{
          Base = $base
          End  = [uint64]($base + $size)
          Name = [string]$module.ModuleName
          Path = [string]$module.FileName
        }) | Out-Null
    }
  } catch {
    Write-Warn2 "模块枚举失败 / module enumeration failed: $_"
  }
  return ,$map.ToArray()
}

function Format-Address([object[]]$modules, [uint64]$address) {
  if ($address -eq 0) { return '-' }
  foreach ($module in $modules) {
    # Explicit uint64 arithmetic: PowerShell widens large addresses otherwise and
    # the X format specifier then fails on the resulting decimal value.
    if ($address -ge [uint64]$module.Base -and $address -lt [uint64]$module.End) {
      $offset = [uint64]($address - [uint64]$module.Base)
      return ('{0}+0x{1:X}' -f $module.Name, $offset)
    }
  }
  return ('0x{0:X}' -f $address)
}

# The thread Windows itself blames when it says "not responding": the one that
# created and pumps the main window. Naming it turns a table of ids into an answer.
function Get-WindowThreadId([System.Diagnostics.Process]$Process) {
  if (-not $script:NativeReady) { return 0 }
  try {
    $Process.Refresh()
    $window = $Process.MainWindowHandle
    if ($window -eq [IntPtr]::Zero) { return 0 }
    $owner = [uint32]0
    [void][SsbNative]::GetWindowThreadProcessId($window, [ref]$owner)
    return [int]$owner
  } catch {
    return 0
  }
}

function Get-ThreadDetail([int]$ThreadId, [switch]$IncludeContext) {
  $detail = [pscustomobject]@{
    Entry = [uint64]0
    Tip   = [uint64]0
    Name  = ''
  }
  if (-not $script:NativeReady) { return $detail }
  $handle = [IntPtr]::Zero
  try {
    $access = [uint32]([SsbNative]::THREAD_QUERY_LIMITED_INFORMATION -bor [SsbNative]::THREAD_QUERY_INFORMATION)
    if ($IncludeContext) {
      $access = $access -bor [uint32]([SsbNative]::THREAD_SUSPEND_RESUME -bor [SsbNative]::THREAD_GET_CONTEXT)
    }
    $handle = [SsbNative]::OpenThread($access, $false, [uint32]$ThreadId)
    if ($handle -eq [IntPtr]::Zero) { return $detail }

    $start = [IntPtr]::Zero
    $returned = 0
    $status = [SsbNative]::NtQueryInformationThread(
      $handle, [SsbNative]::ThreadQuerySetWin32StartAddress, [ref]$start, 8, [ref]$returned)
    if ($status -eq 0) { $detail.Entry = [uint64]$start.ToInt64() }

    $description = [IntPtr]::Zero
    if ([SsbNative]::GetThreadDescription($handle, [ref]$description) -eq 0 -and
        $description -ne [IntPtr]::Zero) {
      $detail.Name = [System.Runtime.InteropServices.Marshal]::PtrToStringUni($description)
      [void][SsbNative]::LocalFree($description)
    }

    # The CONTEXT layout below is the amd64 one; a 32-bit host would read garbage.
    if ($IncludeContext -and [Environment]::Is64BitProcess) {
      $buffer = [System.Runtime.InteropServices.Marshal]::AllocHGlobal([SsbNative]::ContextSize)
      try {
        [System.Runtime.InteropServices.Marshal]::WriteInt32($buffer, 0x30, [SsbNative]::ContextAmd64Control)
        $suspended = [SsbNative]::SuspendThread($handle)
        $got = [SsbNative]::GetThreadContext($handle, $buffer)
        # 0xFFFFFFFF means the suspend failed, so there is nothing to resume.
        if ($suspended -ne [uint32]::MaxValue) { [void][SsbNative]::ResumeThread($handle) }
        if ($got) {
          $detail.Tip = [uint64][System.Runtime.InteropServices.Marshal]::ReadInt64(
            $buffer, [SsbNative]::ContextRipOffset)
        }
      } finally {
        [System.Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)
      }
    }
  } catch {
    # A protected or exiting thread: leave the detail blank, keep the row.
  } finally {
    if ($handle -ne [IntPtr]::Zero) { [void][SsbNative]::CloseHandle($handle) }
  }
  return $detail
}

# One row per thread: state, CPU burned, CPU burned during the sample window,
# entry-point module, current-module and role. This is the evidence that decides
# whether the hot thread is a Dart isolate or a native audio path.
function Get-ThreadRows([System.Diagnostics.Process]$Process, [switch]$IncludeContext) {
  $rows = New-Object 'System.Collections.Generic.List[object]'
  $modules = Get-ModuleMap $Process
  $windowThread = Get-WindowThreadId $Process

  $before = @{}
  try {
    foreach ($thread in $Process.Threads) {
      $before[$thread.Id] = try { $thread.TotalProcessorTime.TotalSeconds } catch { $null }
    }
  } catch {
    Write-Warn2 "线程枚举失败 / thread enumeration failed: $_"
    return ,$rows.ToArray()
  }
  Start-Sleep -Seconds $script:CpuSampleSeconds

  try {
    foreach ($thread in $Process.Threads) {
      $total = try { $thread.TotalProcessorTime.TotalSeconds } catch { $null }
      $delta = $null
      if ($null -ne $total -and $before.ContainsKey($thread.Id) -and $null -ne $before[$thread.Id]) {
        $delta = [math]::Round($total - [double]$before[$thread.Id], 3)
      }
      $state = try { [string]$thread.ThreadState } catch { 'unknown' }
      $wait = try { [string]$thread.WaitReason } catch { '' }

      $detail = [pscustomobject]@{ Entry = [uint64]0; Tip = [uint64]0; Name = '' }
      try { $detail = Get-ThreadDetail $thread.Id -IncludeContext:$IncludeContext } catch { }

      $role = ''
      if ($windowThread -ne 0 -and $thread.Id -eq $windowThread) { $role = 'UI/platform (main window)' }

      # Hashtable literals take values, not statements or commands: resolve the
      # cells first so all of them are plain values.
      $cpuTotalText = if ($null -eq $total) { '-' } else { [math]::Round($total, 3) }
      $cpuDeltaText = if ($null -eq $delta) { '-' } else { $delta }
      $tipText = Format-Address $modules $detail.Tip
      $entryText = Format-Address $modules $detail.Entry

      $rows.Add([pscustomobject]@{
          Tid       = $thread.Id
          State     = $state
          Wait      = $wait
          CpuTotal  = $cpuTotalText
          CpuDelta  = $cpuDeltaText
          Tip       = $tipText
          Entry     = $entryText
          Name      = $detail.Name
          Role      = $role
        }) | Out-Null
    }
  } catch {
    Write-Warn2 "线程快照读取中断 / thread snapshot interrupted: $_"
  }
  return ,$rows.ToArray()
}

function Save-ThreadTable([object[]]$Rows, [string]$Phase) {
  $path = Join-Path $script:DumpDir "threads-$Phase.txt"
  try {
    $text = ($Rows | Format-Table -AutoSize -Wrap | Out-String -Width 400)
    Set-Content -Path $path -Value $text -Encoding UTF8
    $Rows | Export-Csv -Path ([System.IO.Path]::ChangeExtension($path, '.csv')) `
      -NoTypeInformation -Encoding UTF8
    Write-Note "线程表 / thread table -> dumps\threads-$Phase.txt"
  } catch {
    Write-Warn2 "线程表写入失败 / thread table write failed: $_"
  }
}

# Loaded modules with versions: flutter_soloud's native behaviour is version
# specific, and the DLL name is what a stack frame will show.
function Save-Modules([System.Diagnostics.Process]$Process) {
  $lines = New-Object 'System.Collections.Generic.List[string]'
  $lines.Add("pid=$($Process.Id) captured=$([DateTime]::Now.ToString('o'))")
  try {
    foreach ($module in $Process.Modules) {
      $version = ''
      try { $version = (Get-Item $module.FileName -ErrorAction Stop).VersionInfo.FileVersion } catch { }
      $lines.Add(('{0} base=0x{1:X} size=0x{2:X} version={3} path={4}' -f
          $module.ModuleName, $module.BaseAddress.ToInt64(), $module.ModuleMemorySize,
          $version, $module.FileName))
    }
  } catch {
    $lines.Add("module enumeration failed: $_")
  }
  Save-Text 'modules.txt' ($lines -join [Environment]::NewLine)
}

# Copies the log directory while the process is still frozen. After the kill the
# buffered tail is gone for good, so this has to happen before Stop-SsbProcesses.
function Copy-LogsAtFreeze([string]$Phase) {
  $target = Join-Path $script:OutputDir "logs-at-freeze\$Phase"
  New-Item -ItemType Directory -Force -Path $target | Out-Null
  if (Test-Path $script:LogDir) {
    Copy-Item -Path (Join-Path $script:LogDir '*') -Destination $target -Force -ErrorAction SilentlyContinue
  }
  if (Test-Path $script:TraceDir) {
    Copy-Item -Path (Join-Path $script:TraceDir '*') -Destination $target -Force -ErrorAction SilentlyContinue
  }
  $latest = Join-Path $script:LogDir 'latest.log'
  $latestInfo = 'missing'
  if (Test-Path $latest) {
    $info = Get-Item $latest
    $latestInfo = "bytes=$($info.Length) modified=$($info.LastWriteTime.ToString('o'))"
  }
  Add-Content -Path (Join-Path $target 'freeze-note.txt') -Encoding UTF8 -Value @(
    "phase=$Phase",
    "utc=$([DateTime]::UtcNow.ToString('o'))",
    "local=$([DateTime]::Now.ToString('o'))",
    "latest.log $latestInfo"
  )
  Write-Note "冻结瞬间的日志 / log at freeze -> logs-at-freeze\$Phase\"
}

# The one file a human should read first: state of the window, and which thread
# is burning CPU and where that thread is executing.
function Save-FreezeSummary([System.Diagnostics.Process]$Process, [string]$Phase, [object[]]$Rows) {
  $responding = try { "$($Process.Responding)" } catch { 'unknown' }
  $hung = 'unknown'
  $windowThread = 0
  if ($script:NativeReady) {
    try {
      $window = $Process.MainWindowHandle
      if ($window -ne [IntPtr]::Zero) { $hung = "$([SsbNative]::IsHungAppWindow($window))" }
      $windowThread = Get-WindowThreadId $Process
    } catch { }
  }

  $hot = $null
  foreach ($row in $Rows) {
    if ($row.CpuDelta -is [double] -or $row.CpuDelta -is [int]) {
      if ($null -eq $hot -or [double]$row.CpuDelta -gt [double]$hot.CpuDelta) { $hot = $row }
    }
  }
  if ($null -eq $hot) {
    foreach ($row in $Rows) {
      if ($row.CpuTotal -is [double] -or $row.CpuTotal -is [int]) {
        if ($null -eq $hot -or [double]$row.CpuTotal -gt [double]$hot.CpuTotal) { $hot = $row }
      }
    }
  }

  $lines = New-Object 'System.Collections.Generic.List[string]'
  $lines.Add("phase=$Phase")
  $lines.Add("utc=$([DateTime]::UtcNow.ToString('o'))")
  $lines.Add("local=$([DateTime]::Now.ToString('o'))")
  $lines.Add("pid=$($Process.Id)")
  # Elapsed time and process CPU line the freeze up with latest.log and the
  # Task Manager numbers the tester reports.
  $elapsed = try { [int]((Get-Date) - $Process.StartTime).TotalSeconds } catch { -1 }
  $processCpu = try { [math]::Round($Process.TotalProcessorTime.TotalSeconds, 3) } catch { -1 }
  $lines.Add("elapsedSeconds=$elapsed processCpuSeconds=$processCpu")
  $lines.Add("responding=$responding isHungAppWindow=$hung")
  $lines.Add("mainWindowThread=$windowThread")
  $lines.Add("threadCount=$($Rows.Count)")
  $lines.Add("cpuSampleSeconds=$script:CpuSampleSeconds")
  if ($null -ne $hot) {
    $lines.Add("hotThread tid=$($hot.Tid) cpuTotal=$($hot.CpuTotal) cpuDelta=$($hot.CpuDelta) state=$($hot.State) wait=$($hot.Wait) entry=$($hot.Entry) tip=$($hot.Tip) name=$($hot.Name) role=$($hot.Role)")
  } else {
    $lines.Add('hotThread unknown')
  }
  $lines.Add('')
  $lines.Add('reading: tip=where the thread is executing now; entry=where it started.')
  $lines.Add('flutter_windows.dll / app.so => Dart isolate; flutter_soloud_plugin.dll / ntdll => native.')
  Save-Text "freeze-$Phase.txt" ($lines -join [Environment]::NewLine)
  Write-Note "结论摘要 / freeze summary -> freeze-$Phase.txt"
}

# endregion thread diagnostics ---------------------------------------------------

# region dump ---------------------------------------------------------------------

# MiniDumpWriteDump is tried first: unlike comsvcs it needs no elevation prompt
# and MiniDumpWithThreadInfo keeps thread names and TEBs, which a plain mini dump
# drops. procdump and comsvcs stay as fallbacks for locked-down hosts.
function Invoke-MiniDump([System.Diagnostics.Process]$Process, [string]$DumpPath) {
  if (-not $script:NativeReady) { return $false }
  $stream = $null
  try {
    $stream = [System.IO.File]::Create($DumpPath)
    $ok = [SsbNative]::MiniDumpWriteDump(
      $Process.Handle, $Process.Id, $stream.SafeFileHandle.DangerousGetHandle(),
      [SsbNative]::MiniDumpWithThreadInfo, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
    if (-not $ok) {
      $code = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
      Write-Warn2 "MiniDumpWriteDump 失败 / failed (win32=$code), trying another dumper"
    }
    return $ok
  } catch {
    Write-Warn2 "MiniDumpWriteDump 异常 / failed: $_"
    return $false
  } finally {
    if ($null -ne $stream) { $stream.Dispose() }
    if (-not (Test-Path $DumpPath) -or (Get-Item $DumpPath).Length -eq 0) {
      if (Test-Path $DumpPath) { Remove-Item $DumpPath -Force -ErrorAction SilentlyContinue }
    }
  }
}

# A dump is only usable when it starts with the MDMP signature and is not a stub.
function Test-DumpFile([string]$Path) {
  if (-not (Test-Path $Path)) { return $false }
  try {
    $length = (Get-Item $Path).Length
    if ($length -lt 64KB) { return $false }
    $stream = [System.IO.File]::OpenRead($Path)
    try {
      $header = New-Object byte[] 4
      [void]$stream.Read($header, 0, 4)
      return ("$([char]$header[0])$([char]$header[1])$([char]$header[2])$([char]$header[3])" -eq 'MDMP')
    } finally {
      $stream.Dispose()
    }
  } catch {
    return $false
  }
}

function Save-HangDump([System.Diagnostics.Process]$Process, [string]$Phase) {
  $dumpPath = Join-Path $script:DumpDir "hang_$($Process.Id)_$Phase.dmp"
  Write-Note "正在抓取转储，应用会短暂卡住 5-20 秒 / capturing dump, the app may stall briefly..."

  if (-not (Invoke-MiniDump $Process $dumpPath)) {
    $procdump = Get-Procdump
    try {
      if ($procdump) {
        & $procdump.Source -accepteula -m $Process.Id $dumpPath 2>&1 | Out-Null
      } else {
        $rundll = Join-Path $env:WINDIR 'System32\rundll32.exe'
        $comsvcs = Join-Path $env:WINDIR 'System32\comsvcs.dll'
        & $rundll "$comsvcs,MiniDump" $Process.Id $dumpPath mini 2>&1 | Out-Null
      }
    } catch {
      Write-Warn2 "转储失败 / dump failed: $_"
    }
  }

  # rundll32 returns before the file is complete; wait until the size settles.
  $deadline = (Get-Date).AddSeconds(60)
  $lastSize = -1
  while ((Get-Date) -lt $deadline) {
    if (Test-Path $dumpPath) {
      $size = (Get-Item $dumpPath).Length
      if ($size -gt 0 -and $size -eq $lastSize) { break }
      $lastSize = $size
    }
    Start-Sleep -Seconds 1
  }

  if (-not (Test-DumpFile $dumpPath)) {
    Write-Warn2 '没有生成有效转储 / no valid dump produced'
    Write-Warn2 '请以管理员身份重新运行脚本再试 / retry the script as administrator'
    return $null
  }

  $sizeMb = [math]::Round((Get-Item $dumpPath).Length / 1MB, 1)
  Write-Note "转储 / dump: $dumpPath ($sizeMb MB)"

  # Symbolised stacks make the dump readable without a debugger at hand.
  $cdb = Find-Cdb
  if (-not $cdb) {
    Write-Note '未安装调试器：转储仍可分析，请务必随包发回 / no cdb here: still send the dump back'
    return $dumpPath
  }
  $stacksPath = Join-Path $script:DumpDir "stacks_$($Process.Id)_$Phase.txt"
  try {
    & $cdb -z $dumpPath `
      -y "srv*$env:TEMP\ssb-symbols*https://msdl.microsoft.com/download/symbols" `
      -c '~*kn;q' 2>&1 | Set-Content -Path $stacksPath -Encoding UTF8
    Write-Note "线程栈 / stacks: $stacksPath"
  } catch {
    Write-Warn2 "栈回溯失败 / stack walk failed: $_"
  }
  return $dumpPath
}

# One call per group: copy the log first (it is the only thing that decays), then
# the thread table with a CPU delta, then the summary, then optionally the dump.
# The instruction-pointer read is done every time, not only when dumping: the
# tester's answer only arrives seconds later, and by then the hot thread may have
# moved on.
function Capture-FreezeEvidence([System.Diagnostics.Process]$Process, [string]$Phase, [switch]$TakeDump) {
  Copy-LogsAtFreeze $Phase
  $rows = Get-ThreadRows $Process -IncludeContext
  if (-not $rows) {
    Write-Warn2 "没有读到线程（应用可能已退出）/ no threads read (process may have exited)"
    return $null
  }
  Save-ThreadTable $rows $Phase
  Save-Modules $Process
  Save-FreezeSummary $Process $Phase $rows
  if ($TakeDump) { return (Save-HangDump $Process $Phase) }
  return $null
}

# endregion dump ------------------------------------------------------------------

# region system info -------------------------------------------------------------

function Save-SystemInfo {
  $lines = New-Object 'System.Collections.Generic.List[string]'
  $lines.Add("generated=$([DateTime]::UtcNow.ToString('o'))")
  $lines.Add("user=$env:USERNAME host=$env:COMPUTERNAME")
  $os = Get-CimInstance Win32_OperatingSystem
  $lines.Add("os=$($os.Caption) $($os.Version) build=$($os.BuildNumber)")
  $lines.Add("arch=$env:PROCESSOR_ARCHITECTURE processors=$env:NUMBER_OF_PROCESSORS")
  $lines.Add("memoryGB=$([math]::Round($os.TotalVisibleMemorySize / 1MB, 1)) freeGB=$([math]::Round($os.FreePhysicalMemory / 1MB, 1))")
  $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
  $lines.Add("cpu=$($cpu.Name.Trim())")
  $gpu = Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name) [$($_.DriverVersion)]" }
  foreach ($entry in $gpu) { $lines.Add("gpu=$entry") }

  $lines.Add('')
  $lines.Add('--- audio devices (Win32_SoundDevice) ---')
  foreach ($device in Get-CimInstance Win32_SoundDevice -ErrorAction SilentlyContinue) {
    $lines.Add("$($device.Name) status=$($device.Status) statusInfo=$($device.StatusInfo)")
  }
  $lines.Add('')
  $lines.Add('--- audio endpoints (PnP) ---')
  try {
    foreach ($endpoint in Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction Stop) {
      $lines.Add("$($endpoint.FriendlyName) status=$($endpoint.Status)")
    }
  } catch {
    $lines.Add("unavailable: $_")
  }
  $lines.Add('')
  $lines.Add('--- other audio class devices ---')
  try {
    foreach ($endpoint in Get-PnpDevice -Class Media -PresentOnly -ErrorAction Stop) {
      $lines.Add("$($endpoint.FriendlyName) status=$($endpoint.Status) errorCode=$($endpoint.ConfigManagerErrorCode)")
    }
  } catch {
    $lines.Add("unavailable: $_")
  }

  $lines.Add('')
  $lines.Add('--- ssb_runner instances at snapshot time ---')
  $running = Get-SsbProcesses
  if ($running.Count -eq 0) { $lines.Add('none') }
  else {
    foreach ($process in $running) {
      $responding = try { "$($process.Responding)" } catch { 'unknown' }
      # A hung or already-exited process can refuse both of these.
      $started = try { $process.StartTime.ToString('o') } catch { 'unknown' }
      $cpuTime = try { "$($process.TotalProcessorTime)" } catch { 'unknown' }
      $lines.Add("pid=$($process.Id) started=$started responding=$responding cpu=$cpuTime")
    }
  }

  Save-Text 'system-info.txt' ($lines -join [Environment]::NewLine)
  Write-Note "系统信息 / system info -> system-info.txt"
}

# Starts the app with temporary process-scoped environment variables. The app reads
# them through Platform.environment, so they must exist at spawn time.
function Start-Ssb([string]$exePath, [hashtable]$environment) {
  $saved = @{}
  foreach ($key in $environment.Keys) {
    $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
    [Environment]::SetEnvironmentVariable($key, $environment[$key], 'Process')
  }
  try {
    $exe = Get-Item $exePath
    return Start-Process -FilePath $exe.FullName -WorkingDirectory $exe.DirectoryName -PassThru
  } finally {
    foreach ($key in $saved.Keys) {
      [Environment]::SetEnvironmentVariable($key, $saved[$key], 'Process')
    }
  }
}

# Waits for either the tester pressing a key (the reliable signal, because a blocked
# Dart isolate with a responsive window thread never trips `Responding`) or three
# consecutive non-responding polls.
function Wait-UserOrHang([System.Diagnostics.Process]$process, [int]$timeoutSeconds) {
  $deadline = (Get-Date).AddSeconds($timeoutSeconds)
  $notResponding = 0
  $consoleUsable = $true
  while ((Get-Date) -lt $deadline) {
    if ($consoleUsable) {
      try {
        if ([Console]::KeyAvailable) {
          [void][Console]::ReadKey($true)
          return 'user'
        }
      } catch {
        # Non-interactive host: fall back to hang detection and the timeout.
        $consoleUsable = $false
        Write-Warn2 '读不到键盘输入，无法检测回车；将等待窗口无响应或超时 / console input unavailable: waiting for a hang or the timeout'
      }
    }
    try {
      $process.Refresh()
      if ($process.HasExited) { return 'exited' }
      $responding = $process.Responding
      # Responding probes the main window; IsHungAppWindow is the same verdict the
      # shell uses and catches a window that exists but stopped pumping.
      if ($responding -and $script:NativeReady) {
        try {
          $window = $process.MainWindowHandle
          if ($window -ne [IntPtr]::Zero -and [SsbNative]::IsHungAppWindow($window)) {
            $responding = $false
          }
        } catch { }
      }
    } catch {
      return 'exited'
    }
    if (-not $responding) { $notResponding++ } else { $notResponding = 0 }
    if ($notResponding -ge 3) { return 'hang' }
    Start-Sleep -Milliseconds 400
  }
  return 'timeout'
}

# Windows Error Reporting events of the test window: a fault would name the module
# even when the app log says nothing.
function Save-FaultEvents([datetime]$since) {
  try {
    $events = @(Get-WinEvent -FilterHashtable @{
        LogName = 'Application'; Id = 1000, 1001; StartTime = $since
      } -ErrorAction Stop)
  } catch {
    return
  }
  if ($events.Count -eq 0) { return }
  $lines = foreach ($event in $events) {
    "=== $($event.TimeCreated.ToString('o')) id=$($event.Id) ==="
    $event.Message
    ''
  }
  Save-Text 'fault-events.txt' ($lines -join [Environment]::NewLine)
  Write-Note '发现崩溃事件 / WER event found: fault-events.txt'
}

function Copy-LogsAndTraces {
  if (Test-Path $script:LogDir) {
    $target = Join-Path $script:OutputDir 'logs'
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    Copy-Item -Path (Join-Path $script:LogDir '*') -Destination $target -Force -ErrorAction SilentlyContinue
    Write-Note "应用日志 / app logs -> logs\"
  } else {
    Write-Warn2 "没有找到应用日志目录 / no app log directory: $script:LogDir"
  }

  if (Test-Path $script:TraceDir) {
    $target = Join-Path $script:OutputDir 'boot-traces'
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    Copy-Item -Path (Join-Path $script:TraceDir '*') -Destination $target -Force -ErrorAction SilentlyContinue
    Write-Note '原生启动/退出时间线 / native boot+exit traces -> boot-traces\'
  }

  # Only the small preference files: the database is user data and is not needed.
  if (Test-Path $script:DataDir) {
    $target = Join-Path $script:OutputDir 'prefs'
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    foreach ($file in Get-ChildItem -Path $script:DataDir -File -ErrorAction SilentlyContinue) {
      if ($file.Length -gt 1MB) { continue }
      Copy-Item -Path $file.FullName -Destination $target -Force -ErrorAction SilentlyContinue
    }
    Write-Note '设置文件 / preference files -> prefs\'
  }
}

# endregion system info ----------------------------------------------------------

try {
  Write-Step 'SSB Runner 假死取证 / freeze evidence collector'
  Write-Note "输出目录 / output: $script:OutputDir"
  Write-Note '整个过程约 5-10 分钟，共 3 次启动，请按屏幕提示操作。'
  Write-Note '脚本不会安装软件、不改注册表；抓转储时应用会卡住十几秒，属正常现象。'

  Write-Step '0/4  环境检查 / environment check'
  Save-SystemInfo
  $existing = Get-SsbProcesses
  if ($existing.Count -gt 0) {
    Write-Warn2 "检测到 $($existing.Count) 个正在运行的 ssb_runner（可能是上次卡死后残留的实例）"
    Write-Warn2 '残留实例会占用音频设备，并让本次启动变慢，建议先关闭。'
    if (Ask-YesNo '现在关闭所有 ssb_runner 实例？/ close them now?') {
      Stop-SsbProcesses
      Add-Answer 'leftover_instances' 'closed'
    } else {
      Add-Answer 'leftover_instances' 'kept'
    }
  } else {
    Add-Answer 'leftover_instances' 'none'
  }

  $exePath = if ($AppPath) { (Resolve-Path $AppPath).Path } else { Find-AppPath }
  if (-not $exePath) {
    throw '找不到 ssb_runner.exe。请用 -AppPath 指定安装路径后重试。'
  }
  $version = (Get-Item $exePath).VersionInfo
  Write-Note "程序 / exe: $exePath"
  Write-Note "版本 / version: $($version.FileVersion) $($version.ProductVersion)"
  Add-Answer 'exe' $exePath
  Add-Answer 'version' "$($version.FileVersion)"

  # Report the capture capabilities up front: finding out only after a freeze
  # that no dumper is available wastes the whole reproduction.
  $dumpTool = if ($script:NativeReady) { 'dbghelp (built-in)' } elseif (Get-Procdump) { 'procdump' } else { 'comsvcs (rundll32)' }
  $cdbExe = Find-Cdb
  Write-Note "转储工具 / dump tool: $dumpTool"
  Write-Note "线程模块定位 / thread module mapping: $(if ($script:NativeReady) { 'on' } else { 'off' })"
  if ($cdbExe) {
    Write-Note "栈回溯 / cdb: $cdbExe"
    Add-Answer 'stack_walk' 'cdb'
  } else {
    Write-Note '未安装 cdb：栈需在 WinDbg 中打开转储查看 / no cdb: stacks come from the dump'
    Add-Answer 'stack_walk' 'none'
  }
  Add-Answer 'dump_tool' $dumpTool

  if ($CheckOnly) {
    Write-Step '自检完成 / self check done'
    Write-Note '环境检查通过，未启动应用。去掉 -CheckOnly 即可开始完整取证。'
    Write-Note 'Environment check passed; nothing was launched. Drop -CheckOnly to collect evidence.'
    Write-Note "结果目录 / folder: $script:OutputDir"
    return
  }

  # --- check A: audio disabled ---------------------------------------------------
  Write-Step '1/4  A 组：关闭音频再试一次 / audio disabled'
  Write-Note '目的：判断「卡死」是否只由音频引起。'
  Write-Note '接下来应用会自动启动（本条不影响你的设置文件）。'
  Write-Note ''
  Write-Note '请这样做：'
  Write-Note '  1) 等主界面出现（不要点设置）；'
  Write-Note '  2) 点「启动练习」；'
  Write-Note '  3) 观察 30 秒：计时器是否走动、界面是否响应点击。'
  Write-Note '  4) 然后再回到本窗口：若一切正常，直接按回车；若卡死，也按回车。'
  Read-Host '  准备好后按回车启动 / press Enter to launch' | Out-Null

  $process = Start-Ssb $exePath @{ 'SSB_RUNNER_DISABLE_AUDIO' = '1' }
  $resultA = Wait-UserOrHang $process $HangTimeoutSeconds

  if ($resultA -eq 'exited') {
    Write-Warn2 '应用已退出（不是卡死）/ the app exited'
    $exitCode = try { "$($process.ExitCode)" } catch { 'unknown' }
    Add-Answer 'A_audio_disabled' "exited(code=$exitCode)"
  } else {
    # Snapshot straight away: the evidence decays the moment the tester answers.
    $dumpA = Capture-FreezeEvidence $process 'A' -TakeDump:($resultA -eq 'hang')
    if ($resultA -eq 'hang') {
      Write-Warn2 '检测到窗口无响应 / window stopped responding'
      Add-Answer 'A_audio_disabled' 'hang-detected'
    } else {
      $responsive = Ask-YesNo '计时器在动、界面能响应点击？/ timer running and UI responsive?'
      if ($responsive) {
        Add-Answer 'A_audio_disabled' 'ok'
      } else {
        Add-Answer 'A_audio_disabled' 'frozen-but-window-responsive'
        $dumpA = Save-HangDump $process 'A'
      }
    }
    if ($dumpA) { Add-Answer 'A_dump' (Split-Path $dumpA -Leaf) }
    Save-FaultEvents (Get-Date).AddMinutes(-10)
    Stop-SsbProcesses
    Copy-LogsAndTraces
  }

  # --- check B: normal run -------------------------------------------------------
  Write-Step '2/4  B 组：正常模式复现 / normal run (reproduce the freeze)'
  Write-Note '现在用正常模式启动。请重复一次出问题的操作：'
  Write-Note '  1) 等主界面出现；'
  Write-Note '  2) 点「启动练习」；'
  Write-Note '  3) 一听到沙沙底噪、界面不动、Windows 提示「未响应」，立刻回到本窗口按回车。'
  Write-Note '     若 60 秒内一切正常，也按回车。'
  Read-Host '  准备好后按回车启动 / press Enter to launch' | Out-Null

  $process = Start-Ssb $exePath @{}
  $launchedAt = Get-Date
  $resultB = Wait-UserOrHang $process $HangTimeoutSeconds

  if ($resultB -eq 'exited') {
    Write-Warn2 '应用已退出（不是卡死）/ the app exited'
    $exitCode = try { "$($process.ExitCode)" } catch { 'unknown' }
    Add-Answer 'B_normal' "exited(code=$exitCode)"
  } else {
    if ($resultB -eq 'hang') {
      Write-Warn2 '检测到窗口无响应 / window stopped responding'
    }
    $dumpB = Capture-FreezeEvidence $process 'B' -TakeDump:($resultB -eq 'hang')
    $frozen = Ask-YesNo '刚才界面是否卡死（不动、点了没反应）？/ did it freeze?'
    $seconds = [int](((Get-Date) - $launchedAt).TotalSeconds)
    if ($frozen) {
      Add-Answer 'B_normal' 'freeze-reproduced'
      Add-Answer 'B_seconds_after_launch' "$seconds"
      if (-not $dumpB) { $dumpB = Save-HangDump $process 'B' }
      if ($dumpB) { Add-Answer 'B_dump' (Split-Path $dumpB -Leaf) }
      Write-Note ''
      Write-Note '请先不要关闭应用：如果你愿意，可以再点几下窗口，观察是否有任何变化，然后回来按回车继续。'
      Read-Host '  按回车继续 / press Enter to continue' | Out-Null
    } else {
      Add-Answer 'B_normal' 'no-freeze'
    }
    Save-FaultEvents $launchedAt
    Stop-SsbProcesses
    Copy-LogsAndTraces
  }

  # --- check C: another output endpoint ------------------------------------------
  Write-Step '3/4  C 组：换一个输出设备再试 / another output endpoint'
  Write-Note '目的：判断是否与蓝牙/HDMI/虚拟声卡这类端点有关。'
  Write-Note '请先做一件事（任选其一）：'
  Write-Note '  · 把 Windows 默认输出设备改成「扬声器 / 内置扬声器」；或'
  Write-Note '  · 直接拔掉蓝牙耳机 / HDMI 线。'
  Write-Note '当前系统里的音频端点已记录在 system-info.txt，可稍后对照。'
  if (Ask-YesNo '已经切换到内置扬声器（或已拔掉外接设备）？/ switched to internal speakers?') {
    Read-Host '  准备好后按回车启动 / press Enter to launch' | Out-Null
    $process = Start-Ssb $exePath @{}
    $launchedAt = Get-Date
    $resultC = Wait-UserOrHang $process $HangTimeoutSeconds
    if ($resultC -eq 'exited') {
      $exitCode = try { "$($process.ExitCode)" } catch { 'unknown' }
      Add-Answer 'C_internal_speaker' "exited(code=$exitCode)"
    } else {
      $dumpC = Capture-FreezeEvidence $process 'C' -TakeDump:($resultC -eq 'hang')
      $frozen = Ask-YesNo '界面是否仍然卡死？/ did it still freeze?'
      if ($frozen) {
        Add-Answer 'C_internal_speaker' 'freeze-reproduced'
        if (-not $dumpC) { $dumpC = Save-HangDump $process 'C' }
        if ($dumpC) { Add-Answer 'C_dump' (Split-Path $dumpC -Leaf) }
      } else {
        Add-Answer 'C_internal_speaker' 'no-freeze'
      }
      Stop-SsbProcesses
      Copy-LogsAndTraces
    }
    Save-FaultEvents $launchedAt
  } else {
    Add-Answer 'C_internal_speaker' 'skipped'
  }

  # --- packaging ----------------------------------------------------------------
  Write-Step '4/4  打包 / packaging'
  Stop-SsbProcesses
  Copy-LogsAndTraces
  Save-SystemInfo

  $dumps = @(Get-ChildItem -Path $script:DumpDir -Filter '*.dmp' -ErrorAction SilentlyContinue)
  if ($dumps.Count -gt 0) {
    Write-Warn2 "转储 / dumps ($($dumps.Count)): $(($dumps | ForEach-Object { $_.Name }) -join ', ')"
    Write-Warn2 '请把 dumps 文件夹一起发回：没有转储就只能停在推测 / send dumps\ back: without it the cause stays a guess'
  } else {
    Write-Warn2 '本次没有生成转储 / no dump was captured'
  }
  $dumpLines = if ($dumps.Count -eq 0) { '（没有转储 / no dumps captured）' } else {
    ($dumps | ForEach-Object { "$($_.Name) $([math]::Round($_.Length / 1MB, 1)) MB" }) -join [Environment]::NewLine
  }

  $summary = @(
    "SSB Runner 假死取证 / freeze evidence",
    "generated=$([DateTime]::Now.ToString('o'))",
    "exe=$exePath",
    "version=$($version.FileVersion)",
    '',
    '请把整个文件夹（或同名 zip）发回给支持人员。',
    'Please send the whole folder (or the zip next to it) back to support.',
    '如果压缩包太大，至少发回 dumps 文件夹、freeze-*.txt 和 logs-at-freeze 文件夹。',
    'If the archive is too large, at least send back dumps\, freeze-*.txt and logs-at-freeze\.',
    '',
    '先看这些文件 / read these first:',
    '  freeze-A.txt / freeze-B.txt / freeze-C.txt   哪个线程在烧 CPU、它的代码在哪个模块',
    '  dumps\threads-*.txt                          每个线程的状态、CPU 增量、入口模块、当前指令模块',
    '  dumps\hang_*.dmp                             线程栈（用 WinDbg 打开，~*kn）',
    '  logs-at-freeze\<组>\latest.log                卡死瞬间的日志（之后不会再有写入）',
    '  modules.txt                                  flutter_soloud 等原生库的版本',
    '',
    'dumps:',
    $dumpLines,
    '',
    'answers:',
    ($script:Answers -join [Environment]::NewLine)
  ) -join [Environment]::NewLine
  Save-Text 'README.txt' $summary

  if (-not $NoZip) {
    # The transcript still holds session.txt open; release it first so the
    # archive contains the complete console log.
    try { Stop-Transcript | Out-Null } catch { }
    $zipPath = "$($script:OutputDir).zip"
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    try {
      Compress-Archive -Path (Join-Path $script:OutputDir '*') -DestinationPath $zipPath -CompressionLevel Optimal
      Write-Note "压缩包 / zip: $zipPath"
    } catch {
      Write-Warn2 "打包失败（可手工压缩文件夹）/ zip failed: $_"
    }
  }

  Write-Step '完成 / done'
  Write-Note "结果目录 / folder: $script:OutputDir"
  Write-Note '请把上面的文件夹或 zip 发回。/ Please send that folder or zip back.'
  Write-Host ''
} catch {
  # The transcript carries no line numbers, so print where it broke: a report
  # with only the message is otherwise impossible to attribute.
  $detail = @(
    '',
    "脚本出错 / script error: $($_.Exception.Message)",
    "位置 / at: $($_.InvocationInfo.PositionMessage)",
    "调用栈 / stack: $($_.ScriptStackTrace)",
    "已收集的内容仍在 / partial evidence: $($script:OutputDir)"
  ) -join [Environment]::NewLine
  Write-Host $detail -ForegroundColor Red
} finally {
  try { Stop-Transcript | Out-Null } catch { }
}
