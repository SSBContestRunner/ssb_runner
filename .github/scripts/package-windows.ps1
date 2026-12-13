# Builds the Windows portable zip and the single-file Inno Setup installer with
# fastforge, retrying transient failures but failing fast on deterministic
# compiler diagnostics.
#
# Why this is a script instead of an inline step: the retry policy and the
# short-circuit list are asserted by the packaging contract
# (tool/packaging/packaging_contract.dart) and were previously buried 34 lines
# deep in ci.yml, where no check could read them.
#
# The crash-reporting token is passed as a parameter so the workflow never
# interpolates a secret into a `run:` string.

[CmdletBinding()]
param(
  [string] $CrashIssueToken = ''
)

$attempts = 3
# Fastforge shells out to `flutter build windows`, whose Dart build hooks
# (flutter_soloud, sqlite3) download prebuilt native libraries from GitHub
# releases. A transient failure there aborts the build with no diagnostics --
# MSBuild swallows the hook output, leaving only "Building native assets
# failed" -- and this step failed on run 36989183503 then passed on an
# immediate rerun of the identical commit and runner image. Retry the whole
# step so one flake does not fail the release; the hook download cache under
# .dart_tool survives between attempts, so a retry does not re-download.
#
# A compiler diagnostic (error C####) is deterministic, and retrying it just
# burned ~12 minutes per run (run 43677974432, C3668), so that case fails on
# the first attempt instead.
for ($attempt = 1; $attempt -le $attempts; $attempt++) {
  Write-Host "== fastforge package attempt $attempt/$attempts =="
  $log = Join-Path $env:RUNNER_TEMP "fastforge-package-$attempt.log"
  $ok = $false
  try {
    dart pub global run fastforge:main package --platform=windows --targets=zip,exe --build-dart-define "CRASH_ISSUE_TOKEN=$CrashIssueToken" 2>&1 |
      Tee-Object -FilePath $log
    $ok = ($LASTEXITCODE -eq 0)
  } catch {
    Write-Host "attempt $attempt threw: $_"
  }
  if ($ok) { exit 0 }
  # Only a deterministic diagnostic short-circuits. The generic "Build process
  # failed." line also ends the transient native-assets failures above, so
  # matching it would switch off the retry this loop exists for.
  #
  # The ISCC diagnostics are here for the same reason as the MSVC one: retrying
  # a template error rebuilt the whole bundle twice more (~9m30s in run
  # 43702798064) to print the identical "Invalid section tag" at the same line.
  $diagnostics = @()
  if (Test-Path -LiteralPath $log) {
    $diagnostics = @(Select-String -LiteralPath $log -Pattern 'error C\d{4}:', 'Invalid section tag', 'Compile aborted')
  }
  if ($diagnostics.Count -gt 0) {
    Write-Host "::error::fastforge package failed with a compile error; not retrying ($log)"
    $diagnostics | Select-Object -First 20 | ForEach-Object { Write-Host $_.Line }
    exit 1
  }
  Write-Host "::warning::fastforge package failed on attempt $attempt/$attempts"
}
Write-Host "::error::fastforge package failed after $attempts attempts"
exit 1
