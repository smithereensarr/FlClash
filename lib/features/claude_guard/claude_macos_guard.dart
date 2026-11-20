import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/enum/enum.dart';

typedef MacOSProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);
typedef MacOSProcessKiller = bool Function(int pid, ProcessSignal signal);
typedef MacOSFileExists = Future<bool> Function(String path);
typedef MacOSResolveLink = Future<String?> Function(String path);
typedef MacOSReadFileMode = Future<int?> Function(String path);
typedef MacOSListSubdirs = Future<List<String>> Function(String directoryPath);

const _claudeAppRelativeExecutable = 'Contents/MacOS/Claude';
const _executeBitsMask = 0x49;
const _groupReadBit = 0x20;
const _otherReadBit = 0x04;
const _notificationDedupeWindow = Duration(seconds: 5);

const _forbiddenCliPathPrefixes = <String>[
  '/bin/',
  '/sbin/',
  '/usr/bin/',
  '/usr/sbin/',
  '/system/',
];

final _nativeClaudeVersionPattern = RegExp(
  r'/\.local/share/claude/versions/[^/\s]+$',
  caseSensitive: false,
);
final _homebrewClaudeCaskPattern = RegExp(
  r'/caskroom/claude-code/',
  caseSensitive: false,
);
final _claudeCodePackagePattern = RegExp(
  r'(?:@anthropic-ai/claude-code|claude-code/cli\.js)(?:\s|$|/)',
  caseSensitive: false,
);
const _jsRuntimes = <String>{'node', 'bun', 'deno'};

class ClaudeProcessEntry {
  final int pid;
  final String comm;
  final String args;

  const ClaudeProcessEntry({
    required this.pid,
    required this.comm,
    required this.args,
  });
}

class ClaudeProcessSnapshot {
  final List<int> desktopPids;
  final List<int> cliPids;

  const ClaudeProcessSnapshot({
    this.desktopPids = const [],
    this.cliPids = const [],
  });

  bool get hasDesktop => desktopPids.isNotEmpty;

  bool get hasCli => cliPids.isNotEmpty;

  bool get hasAny => hasDesktop || hasCli;

  List<int> get allPids => [...desktopPids, ...cliPids];
}

enum ClaudeLaunchStatus {
  launched,
  notProtected,
  appNotFound,
  unlockFailed,
  launchFailed,
  unsupported,
}

class ClaudeLaunchOutcome {
  final ClaudeLaunchStatus status;
  final String? detail;

  const ClaudeLaunchOutcome(this.status, {this.detail});

  bool get ok => status == ClaudeLaunchStatus.launched;
}

String _posixBasename(String rawPath) {
  final trimmed = rawPath.trim();
  if (trimmed.isEmpty) {
    return '';
  }
  final slash = trimmed.lastIndexOf('/');
  return slash < 0 ? trimmed : trimmed.substring(slash + 1);
}

Map<int, String> parseMacOsPsOutput(String output) {
  final result = <int, String>{};
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trimLeft();
    if (line.isEmpty) {
      continue;
    }
    final split = line.indexOf(RegExp(r'\s'));
    if (split <= 0) {
      continue;
    }
    final pid = int.tryParse(line.substring(0, split));
    if (pid == null) {
      continue;
    }
    result[pid] = line.substring(split).trim();
  }
  return result;
}

List<ClaudeProcessEntry> parseMacOsPsTable(
  String commOutput,
  String argsOutput,
) {
  final comms = parseMacOsPsOutput(commOutput);
  final args = parseMacOsPsOutput(argsOutput);
  final pids = <int>{...comms.keys, ...args.keys};
  return [
    for (final pid in pids)
      ClaudeProcessEntry(
        pid: pid,
        comm: comms[pid] ?? '',
        args: args[pid] ?? '',
      ),
  ];
}

bool isClaudeDesktopProcess(ClaudeProcessEntry entry) {
  final commLower = entry.comm.toLowerCase();
  if (commLower.contains('/claude.app/contents/')) {
    return true;
  }
  final argsLower = entry.args.toLowerCase();
  return argsLower.contains('/claude.app/contents/');
}

bool isClaudeCliProcess(ClaudeProcessEntry entry) {
  if (isClaudeDesktopProcess(entry)) {
    return false;
  }
  final commBase = _posixBasename(entry.comm).toLowerCase();
  if (commBase == 'claude') {
    return true;
  }
  if (_nativeClaudeVersionPattern.hasMatch(entry.comm) ||
      _homebrewClaudeCaskPattern.hasMatch(entry.comm)) {
    return true;
  }
  if (_jsRuntimes.contains(commBase) &&
      _claudeCodePackagePattern.hasMatch(entry.args)) {
    return true;
  }
  return false;
}

ClaudeProcessSnapshot matchClaudeProcesses(
  Iterable<ClaudeProcessEntry> entries, {
  required int currentPid,
}) {
  final desktop = <int>{};
  final cli = <int>{};
  for (final entry in entries) {
    if (entry.pid <= 1 || entry.pid == currentPid) {
      continue;
    }
    if (isClaudeDesktopProcess(entry)) {
      desktop.add(entry.pid);
    } else if (isClaudeCliProcess(entry)) {
      cli.add(entry.pid);
    }
  }
  return ClaudeProcessSnapshot(
    desktopPids: desktop.toList()..sort(),
    cliPids: cli.toList()..sort(),
  );
}

bool isSafeClaudeCliTargetPath(String resolvedPath) {
  final trimmed = resolvedPath.trim();
  if (!trimmed.startsWith('/')) {
    return false;
  }
  final lower = trimmed.toLowerCase();
  for (final prefix in _forbiddenCliPathPrefixes) {
    if (lower.startsWith(prefix)) {
      return false;
    }
  }
  return lower.contains('claude');
}

String claudeDesktopExecutablePath(String appBundlePath) {
  final normalized = appBundlePath.endsWith('/')
      ? appBundlePath.substring(0, appBundlePath.length - 1)
      : appBundlePath;
  return '$normalized/$_claudeAppRelativeExecutable';
}

abstract interface class ClaudeMacOSHost {
  bool get isSupported;

  Future<String?> findDesktopAppPath();

  Future<List<String>> findDesktopExecutablePaths();

  Future<List<String>> findCliExecutablePaths();

  Future<ClaudeProcessSnapshot> listClaudeProcesses();

  Future<bool> isExecutableLocked(String path);

  Future<bool> lockExecutable(String path);

  Future<bool> unlockExecutable(String path);

  Future<int> forceKillAllClaude({
    Duration pollInterval = const Duration(milliseconds: 100),
    int maxVerifyRounds = 5,
  });

  Future<({bool ok, String? error})> openDesktopApp(String appPath);

  Future<void> sendSystemNotification({
    required String title,
    required String body,
  });
}

class NoopClaudeMacOSHost implements ClaudeMacOSHost {
  const NoopClaudeMacOSHost();

  @override
  bool get isSupported => false;

  @override
  Future<String?> findDesktopAppPath() async => null;

  @override
  Future<List<String>> findDesktopExecutablePaths() async => const [];

  @override
  Future<List<String>> findCliExecutablePaths() async => const [];

  @override
  Future<ClaudeProcessSnapshot> listClaudeProcesses() async =>
      const ClaudeProcessSnapshot();

  @override
  Future<bool> isExecutableLocked(String path) async => false;

  @override
  Future<bool> lockExecutable(String path) async => false;

  @override
  Future<bool> unlockExecutable(String path) async => false;

  @override
  Future<int> forceKillAllClaude({
    Duration pollInterval = const Duration(milliseconds: 100),
    int maxVerifyRounds = 5,
  }) async => 0;

  @override
  Future<({bool ok, String? error})> openDesktopApp(String appPath) async =>
      (ok: false, error: 'unsupported');

  @override
  Future<void> sendSystemNotification({
    required String title,
    required String body,
  }) async {}
}

final class RealClaudeMacOSHost implements ClaudeMacOSHost {
  final MacOSProcessRunner _runProcess;
  final MacOSProcessKiller _killPid;
  final MacOSFileExists _fileExists;
  final MacOSResolveLink _resolveLink;
  final MacOSReadFileMode _readFileMode;
  final MacOSListSubdirs _listSubdirs;
  final Map<String, String> _environment;
  final int _currentPid;
  final DateTime Function() _now;
  final Set<String> _trackedCliPaths = <String>{};

  String? _lastNotificationKey;
  DateTime? _lastNotificationAt;

  RealClaudeMacOSHost({
    MacOSProcessRunner? runProcess,
    MacOSProcessKiller? killPid,
    MacOSFileExists? fileExists,
    MacOSResolveLink? resolveLink,
    MacOSReadFileMode? readFileMode,
    MacOSListSubdirs? listSubdirs,
    Map<String, String>? environment,
    int? currentPid,
    DateTime Function()? now,
  }) : _runProcess = runProcess ?? Process.run,
       _killPid = killPid ?? Process.killPid,
       _fileExists = fileExists ?? _defaultFileExists,
       _resolveLink = resolveLink ?? _defaultResolveLink,
       _readFileMode = readFileMode ?? _defaultReadFileMode,
       _listSubdirs = listSubdirs ?? _defaultListSubdirs,
       _environment = environment ?? Platform.environment,
       _currentPid = currentPid ?? pid,
       _now = now ?? DateTime.now;

  static Future<bool> _defaultFileExists(String path) async {
    try {
      return await File(path).exists();
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _defaultResolveLink(String path) async {
    try {
      return await File(path).resolveSymbolicLinks();
    } catch (_) {
      return null;
    }
  }

  static Future<int?> _defaultReadFileMode(String path) async {
    try {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file) {
        return null;
      }
      return stat.mode;
    } catch (_) {
      return null;
    }
  }

  static Future<List<String>> _defaultListSubdirs(String directoryPath) async {
    try {
      final dir = Directory(directoryPath);
      if (!await dir.exists()) {
        return const [];
      }
      final result = <String>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is Directory) {
          result.add(entity.path);
        }
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  @override
  bool get isSupported => true;

  List<String> get _desktopBundleCandidates {
    final home = _environment['HOME']?.trim() ?? '';
    return [
      '/Applications/Claude.app',
      if (home.isNotEmpty) '$home/Applications/Claude.app',
    ];
  }

  @override
  Future<String?> findDesktopAppPath() async {
    for (final bundle in _desktopBundleCandidates) {
      if (await _fileExists(claudeDesktopExecutablePath(bundle))) {
        return bundle;
      }
    }
    return null;
  }

  @override
  Future<List<String>> findDesktopExecutablePaths() async {
    final paths = <String>[];
    for (final bundle in _desktopBundleCandidates) {
      final executable = claudeDesktopExecutablePath(bundle);
      if (await _fileExists(executable)) {
        paths.add(executable);
      }
    }
    return paths;
  }

  @override
  Future<List<String>> findCliExecutablePaths() async {
    final home = _environment['HOME']?.trim() ?? '';
    final pathEnv = _environment['PATH'] ?? '';
    final candidates = <String>{
      ..._trackedCliPaths,
      if (home.isNotEmpty) '$home/.local/bin/claude',
      '/opt/homebrew/bin/claude',
      '/usr/local/bin/claude',
      if (home.isNotEmpty) '$home/.npm-global/bin/claude',
      if (home.isNotEmpty) '$home/.bun/bin/claude',
      if (home.isNotEmpty) '$home/.volta/bin/claude',
      for (final dir in pathEnv.split(':'))
        if (dir.trim().isNotEmpty) '${dir.trim()}/claude',
    };
    if (home.isNotEmpty) {
      final nvmDirs = await _listSubdirs('$home/.nvm/versions/node');
      for (final versionDir in nvmDirs) {
        candidates.add('$versionDir/bin/claude');
      }
    }
    final resolved = <String>{};
    for (final candidate in candidates) {
      if (!await _fileExists(candidate)) {
        continue;
      }
      final canonical = await _resolveLink(candidate) ?? candidate;
      if (isSafeClaudeCliTargetPath(canonical) &&
          await _fileExists(canonical)) {
        resolved.add(canonical);
      }
    }
    _trackedCliPaths.addAll(resolved);
    return resolved.toList()..sort();
  }

  @override
  Future<ClaudeProcessSnapshot> listClaudeProcesses() async {
    try {
      final results = await Future.wait([
        _runProcess('/bin/ps', const ['-axo', 'pid=,comm=']),
        _runProcess('/bin/ps', const ['-axo', 'pid=,args=']),
      ]);
      if (results[0].exitCode != 0 || results[1].exitCode != 0) {
        return const ClaudeProcessSnapshot();
      }
      final entries = parseMacOsPsTable(
        results[0].stdout.toString(),
        results[1].stdout.toString(),
      );
      for (final entry in entries) {
        if (entry.pid > 1 &&
            entry.pid != _currentPid &&
            isClaudeCliProcess(entry) &&
            isSafeClaudeCliTargetPath(entry.comm)) {
          _trackedCliPaths.add(entry.comm);
        }
      }
      return matchClaudeProcesses(entries, currentPid: _currentPid);
    } catch (error) {
      commonPrint.log(
        'Claude process scan failed: $error',
        logLevel: LogLevel.warning,
      );
      return const ClaudeProcessSnapshot();
    }
  }

  @override
  Future<bool> isExecutableLocked(String path) async {
    final mode = await _readFileMode(path);
    if (mode == null) {
      return false;
    }
    return (mode & _executeBitsMask) == 0;
  }

  @override
  Future<bool> lockExecutable(String path) async {
    try {
      final result = await _runProcess('/bin/chmod', ['a-x', path]);
      if (result.exitCode != 0) {
        commonPrint.log(
          'Failed to lock $path: ${result.stderr}',
          logLevel: LogLevel.warning,
        );
        return false;
      }
      return true;
    } catch (error) {
      commonPrint.log(
        'Failed to lock $path: $error',
        logLevel: LogLevel.warning,
      );
      return false;
    }
  }

  @override
  Future<bool> unlockExecutable(String path) async {
    try {
      final mode = await _readFileMode(path);
      final modeArg =
          mode != null &&
              (mode & _groupReadBit) != 0 &&
              (mode & _otherReadBit) != 0
          ? 'a+x'
          : 'u+x';
      final result = await _runProcess('/bin/chmod', [modeArg, path]);
      if (result.exitCode != 0) {
        commonPrint.log(
          'Failed to unlock $path: ${result.stderr}',
          logLevel: LogLevel.warning,
        );
        return false;
      }
      return true;
    } catch (error) {
      commonPrint.log(
        'Failed to unlock $path: $error',
        logLevel: LogLevel.warning,
      );
      return false;
    }
  }

  @override
  Future<int> forceKillAllClaude({
    Duration pollInterval = const Duration(milliseconds: 100),
    int maxVerifyRounds = 5,
  }) async {
    final killed = <int>{};
    for (var round = 0; round <= maxVerifyRounds; round++) {
      final snapshot = await listClaudeProcesses();
      final pids = snapshot.allPids;
      if (pids.isEmpty) {
        break;
      }
      for (final targetPid in pids) {
        try {
          if (_killPid(targetPid, ProcessSignal.sigkill)) {
            killed.add(targetPid);
          }
        } catch (_) {}
      }
      if (round < maxVerifyRounds) {
        await Future<void>.delayed(pollInterval);
      }
    }
    return killed.length;
  }

  @override
  Future<({bool ok, String? error})> openDesktopApp(String appPath) async {
    try {
      final result = await _runProcess('/usr/bin/open', ['-a', appPath]);
      if (result.exitCode != 0) {
        final detail = result.stderr.toString().trim();
        return (ok: false, error: detail.isEmpty ? null : detail);
      }
      return (ok: true, error: null);
    } catch (error) {
      return (ok: false, error: error.toString());
    }
  }

  @override
  Future<void> sendSystemNotification({
    required String title,
    required String body,
  }) async {
    final key = '$title\n$body';
    final now = _now();
    if (_lastNotificationKey == key &&
        _lastNotificationAt != null &&
        now.difference(_lastNotificationAt!) < _notificationDedupeWindow) {
      return;
    }
    _lastNotificationKey = key;
    _lastNotificationAt = now;
    try {
      await _runProcess('/usr/bin/osascript', [
        '-e',
        'on run argv',
        '-e',
        'display notification (item 2 of argv) with title (item 1 of argv) sound name "Basso"',
        '-e',
        'end run',
        '--',
        title,
        body,
      ]);
    } catch (error) {
      commonPrint.log(
        'macOS notification failed: $error',
        logLevel: LogLevel.warning,
      );
    }
  }
}
