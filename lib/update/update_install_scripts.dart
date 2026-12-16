import 'package:ssb_runner/update/update_asset.dart';

/// Command that launches a generated upgrade helper script.
List<String> upgradeHelperCommand(
  UpdatePlatform? platform,
  String scriptPath,
) => switch (platform) {
  UpdatePlatform.windows => ['cmd.exe', '/c', scriptPath],
  UpdatePlatform.linux => ['/bin/sh', scriptPath],
  UpdatePlatform.macos || null => const [],
};

/// Windows helper that waits for the app to exit, installs silently, and
/// starts the new build exactly once when the installer exits with code 0.
///
/// The `expectedProductVersion` field is the `version+build` string of the
/// build that handed off. The helper re-reads the target before installing so
/// a package installed by another process in the meantime cannot be
/// downgraded.
String buildWindowsUpgradeScript(
  ({
    int pid,
    String installerPath,
    String executablePath,
    String logPath,
    String? expectedProductVersion,
  })
  helper,
) {
  final installer = _cmdQuote(helper.installerPath);
  final executable = _cmdQuote(helper.executablePath);
  final log = _cmdQuote(helper.logPath);
  final expectedProductVersion = helper.expectedProductVersion;
  final versionGuard = expectedProductVersion == null
      ? ''
      : 'powershell -NoProfile -Command '
            r'"\$v=(Get-Item -LiteralPath '
            '${_powerShellLiteral(helper.executablePath)}).VersionInfo.ProductVersion; '
            r'if (\$v -ne '
            '${_powerShellLiteral(expectedProductVersion)}) { exit 5 }"\n'
            'if errorlevel 1 exit /b %errorlevel%\n';
  return '''
@echo off
setlocal EnableDelayedExpansion
set /a waited=0
:wait
tasklist /FI "PID eq ${helper.pid}" 2>nul | find "${helper.pid}" >nul
if not errorlevel 1 (
  timeout /t 1 /nobreak >nul
  set /a waited+=1
  if !waited! GEQ 120 exit /b 6
  goto wait
)
tasklist /FI "IMAGENAME eq ssb_runner.exe" 2>nul | find "ssb_runner.exe" >nul
if not errorlevel 1 exit /b 7
$versionGuard
start "" /WAIT $installer /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /NOCLOSEAPPLICATIONS /LOG=$log
if errorlevel 1 exit /b %errorlevel%
start "" $executable
exit /b 0
''';
}

String _cmdQuote(String value) => '"${value.replaceAll('"', '""')}"';

String _powerShellLiteral(String value) => "'${value.replaceAll("'", "''")}'";

/// Linux helper that waits for the old process, swaps the AppImage with a
/// backup, keeps the executable bit and relaunches the new build.
String buildAppImageUpgradeScript({
  required int pid,
  required String stagedPath,
  required String targetPath,
  required String backupPath,
}) {
  final staged = _shellQuote(stagedPath);
  final target = _shellQuote(targetPath);
  final backup = _shellQuote(backupPath);
  return '''
#!/bin/sh
while kill -0 $pid 2>/dev/null; do sleep 1; done
[ -f $staged ] || exit 2
mv -f $target $backup || exit 3
if ! mv -f $staged $target; then
  mv -f $backup $target
  exit 4
fi
chmod --reference=$backup $target 2>/dev/null || chmod +x $target || true
nohup $target >/dev/null 2>&1 &
exit 0
''';
}

String _shellQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";
