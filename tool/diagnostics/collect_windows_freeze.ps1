# SSB Runner - Windows 假死取证脚本 / Windows freeze evidence collector
#
# Why this exists:
#   A session that starts, plays the noise bed and then freezes leaves nothing in
#   the log: INFO records are buffered for two seconds, so the last records before
#   the hang are lost with the blocked isolate. This script reproduces the freeze
#   and captures what survives it:
#
#     * a user-mode minidump of the still-living process (thread stacks of every
#       thread), which is the only way to see where the UI isolate is blocked;
#     * a plain thread snapshot (state / wait reason) that already narrows it down;
#     * cdb-symbolised stacks when the Windows SDK debuggers are installed;
#     * the application log directory, the native boot/exit timeline in
#       %TEMP%\ssb_runner_boot, the preference files and the audio endpoint list.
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
#
# The three checks mirror docs/design/windows_session_start_freeze_analysis.md §4:
#   A) audio disabled  (SSB_RUNNER_DISABLE_AUDIO=1) - is audio the only variable?
#   B) normal run                                  - reproduce and dump the hang
#   C) normal run on another output endpoint       - driver/endpoint specific?

[CmdletBinding()]
param(
  [string]$AppPath,
  [string]$OutputDir,
  [int]$HangTimeoutSeconds = 180,
  [switch]$NoZip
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

New-Item -ItemType Directory -Force -Path $script:DumpDir | Out-Null
try {
  # A transcript makes the tester's answers and the console output reproducible.
  Start-Transcript -Path (Join-Path $script:OutputDir 'session.txt') -Force | Out-Null
} catch {
  # Transcripts are unavailable in some hosts; the ZIP is still complete.
}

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
        $value = $value -replace ',\d+$', ''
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

function Get-SsbProcesses {
  @(Get-Process -Name 'ssb_runner' -ErrorAction SilentlyContinue)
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
      $lines.Add("pid=$($process.Id) started=$($process.StartTime.ToString('o')) responding=$responding cpu=$($process.TotalProcessorTime)")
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
  while ((Get-Date) -lt $deadline) {
    try {
      if ([Console]::KeyAvailable) {
        [void][Console]::ReadKey($true)
        return 'user'
      }
    } catch {
      # No console input available: fall back to the timeout only.
    }
    try {
      $process.Refresh()
      if ($process.HasExited) { return 'exited' }
      $responding = $process.Responding
    } catch {
      return 'exited'
    }
    if (-not $responding) { $notResponding++ } else { $notResponding = 0 }
    if ($notResponding -ge 3) { return 'hang' }
    Start-Sleep -Milliseconds 400
  }
  return 'timeout'
}

# Thread bookkeeping needs no debugger and already shows who is blocked.
function Save-ThreadSnapshot([System.Diagnostics.Process]$process) {
  try {
    $rows = $process.Threads | Select-Object Id, ThreadState, WaitReason, TotalProcessorTime
    Save-Text "dumps\threads-$($process.Id).txt" ($rows | Format-Table -AutoSize | Out-String -Width 200)
  } catch {
    Write-Warn2 "线程快照失败 / thread snapshot failed: $_"
  }
}

# MiniDumpNormal keeps every thread's stack and the module list, which is what a
# hang needs, in a few MB. procdump is used when present; otherwise the COM+
# snapshot service shipped with Windows does the same job through rundll32.
function Save-HangDump([System.Diagnostics.Process]$process) {
  Save-ThreadSnapshot $process
  $dumpPath = Join-Path $script:DumpDir "hang_$($process.Id).dmp"
  Write-Note "正在抓取转储，应用会短暂卡住 5-20 秒 / capturing dump, the app may stall briefly..."

  $procdump = Get-Command procdump -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1
  try {
    if ($procdump) {
      & $procdump.Source -accepteula -m $process.Id $dumpPath 2>&1 | Out-Null
    } else {
      $rundll = Join-Path $env:WINDIR 'System32\rundll32.exe'
      & $rundll 'C:\Windows\System32\comsvcs.dll,MiniDump' $process.Id $dumpPath mini 2>&1 | Out-Null
    }
  } catch {
    Write-Warn2 "转储失败 / dump failed: $_"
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

  if (-not (Test-Path $dumpPath)) {
    Write-Warn2 '没有生成转储：请以管理员身份重新运行本脚本再试 / no dump produced: retry as administrator'
    return $null
  }

  $sizeMb = [math]::Round((Get-Item $dumpPath).Length / 1MB, 1)
  Write-Note "转储 / dump: $dumpPath ($sizeMb MB)"

  # Symbolised stacks make the dump readable without a debugger at hand.
  $cdb = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Debuggers\x64\cdb.exe'
  if (-not (Test-Path $cdb)) {
    $cdb = Join-Path $env:ProgramFiles 'Windows Kits\10\Debuggers\x64\cdb.exe'
  }
  if (-not (Test-Path $cdb)) {
    Write-Note '未安装调试器，栈需在 WinDbg/VS 中打开转储查看 / no cdb: stacks must be read from the dump'
    return $dumpPath
  }
  $stacksPath = Join-Path $script:DumpDir "stacks_$($process.Id).txt"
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

# endregion helpers --------------------------------------------------------------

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

  # --- check A: audio disabled ---------------------------------------------------
  Write-Step '1/4  A 组：关闭音频再试一次 / audio disabled'
  Write-Note '目的：判断「卡死」是否只由音频引起。'
  Write-Note '接下来应用会自动启动（本条不影响你的设置文件）。'
  Write-Note ''
  Write-Note '请这样做：'
  Write-Note '  1) 等主界面出现（不要点设置）；'
  Write-Note '  2) 点「启动练习」；'
  Write-Note '  3) 观察 30 秒：计时器是否走动、界面是否响应点击。'
  Write-Note '  4) 然后再回到本窗口：若一切正常，直接按回车；若卡死，也按回车（脚本会立即抓转储）。'
  Read-Host '  准备好后按回车启动 / press Enter to launch' | Out-Null

  $process = Start-Ssb $exePath @{ 'SSB_RUNNER_DISABLE_AUDIO' = '1' }
  $resultA = Wait-UserOrHang $process $HangTimeoutSeconds

  if ($resultA -eq 'exited') {
    Write-Warn2 '应用已退出（不是卡死）/ the app exited'
    Add-Answer 'A_audio_disabled' "exited(code=$($process.ExitCode))"
  } else {
    $dumpA = $null
    if ($resultA -eq 'hang') {
      Write-Warn2 '检测到窗口无响应 / window stopped responding'
      Add-Answer 'A_audio_disabled' 'hang-detected'
      $dumpA = Save-HangDump $process
    } else {
      $responsive = Ask-YesNo '计时器在动、界面能响应点击？/ timer running and UI responsive?'
      if ($responsive) {
        Add-Answer 'A_audio_disabled' 'ok'
      } else {
        Add-Answer 'A_audio_disabled' 'frozen-but-window-responsive'
        $dumpA = Save-HangDump $process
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
    Add-Answer 'B_normal' "exited(code=$($process.ExitCode))"
  } else {
    if ($resultB -eq 'hang') {
      Write-Warn2 '检测到窗口无响应 / window stopped responding'
    }
    $frozen = Ask-YesNo '刚才界面是否卡死（不动、点了没反应）？/ did it freeze?'
    $seconds = [int](((Get-Date) - $launchedAt).TotalSeconds)
    if ($frozen) {
      Add-Answer 'B_normal' 'freeze-reproduced'
      Add-Answer 'B_seconds_after_launch' "$seconds"
      $dumpB = Save-HangDump $process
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
      Add-Answer 'C_internal_speaker' "exited(code=$($process.ExitCode))"
    } else {
      $frozen = Ask-YesNo '界面是否仍然卡死？/ did it still freeze?'
      if ($frozen) {
        Add-Answer 'C_internal_speaker' 'freeze-reproduced'
        $dumpC = Save-HangDump $process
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

  $summary = @(
    "SSB Runner 假死取证 / freeze evidence",
    "generated=$([DateTime]::Now.ToString('o'))",
    "exe=$exePath",
    "version=$($version.FileVersion)",
    '',
    '请把整个文件夹（或同名 zip）发回给支持人员。',
    'Please send the whole folder (or the zip next to it) back to support.',
    '',
    'answers:',
    ($script:Answers -join [Environment]::NewLine)
  ) -join [Environment]::NewLine
  Save-Text 'README.txt' $summary

  if (-not $NoZip) {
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
  Write-Host ''
  Write-Host "脚本出错 / script error: $_" -ForegroundColor Red
  Write-Host "已收集的内容仍在 / partial evidence: $script:OutputDir" -ForegroundColor Yellow
} finally {
  try { Stop-Transcript | Out-Null } catch { }
}
