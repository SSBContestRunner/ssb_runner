import 'dart:convert';

import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/architecture.dart';
import 'package:ssb_ci/src/static/complexity.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';

/// Top-level code quality snapshot shared across Markdown, JSON and HTML
/// outputs (docs/design/ci_code_quality_report_design.md §3.2-§3.3).
class QualityReport {
  new({
    required this.generatedAt,
    required this.results,
    required this.overview,
    required this.directories,
    required this.functions,
    required this.hotspots,
    required this.fanInTop10,
    required this.fanOutTop10,
    required this.debt,
  });

  final DateTime generatedAt;
  final List<StaticCheckResult> results;
  final DirectoryHealth overview;
  final List<DirectoryHealth> directories;
  final List<FunctionReportRow> functions;
  final List<FunctionReportRow> hotspots;
  final List<CouplingEntry> fanInTop10;
  final List<CouplingEntry> fanOutTop10;
  final TechDebtLedger debt;
}

/// Aggregated metrics for one top-level `lib/` directory (or overall `lib/`).
class DirectoryHealth {
  new({
    required this.module,
    required this.files,
    required this.sloc,
    required this.functions,
    required this.avgCyclomatic,
    required this.p95Cyclomatic,
    required this.maxCyclomatic,
    required this.avgCognitive,
    required this.maxCognitive,
    required this.maxNesting,
    required this.baselineHits,
  });

  final String module;
  final int files;
  final int sloc;
  final int functions;
  final double avgCyclomatic;
  final int p95Cyclomatic;
  final int maxCyclomatic;
  final double avgCognitive;
  final int maxCognitive;
  final int maxNesting;
  final int baselineHits;

  Map<String, Object?> toJson() => <String, Object?>{
    'module': module,
    'files': files,
    'sloc': sloc,
    'functions': functions,
    'avgCyclomatic': double.parse(avgCyclomatic.toStringAsFixed(2)),
    'p95Cyclomatic': p95Cyclomatic,
    'maxCyclomatic': maxCyclomatic,
    'avgCognitive': double.parse(avgCognitive.toStringAsFixed(2)),
    'maxCognitive': maxCognitive,
    'maxNesting': maxNesting,
    'baselineHits': baselineHits,
  };
}

/// Measured function row with module grouping and baseline status.
class FunctionReportRow {
  new({
    required this.file,
    required this.name,
    required this.line,
    required this.module,
    required this.cyclomatic,
    required this.cognitive,
    required this.nesting,
    required this.lines,
    required this.baselineStatus,
  });

  final String file;
  final String name;
  final int line;
  final String module;
  final int cyclomatic;
  final int cognitive;
  final int nesting;
  final int lines;
  final String baselineStatus;

  Map<String, Object?> toJson() => <String, Object?>{
    'file': file,
    'name': name,
    'line': line,
    'module': module,
    'cyclomatic': cyclomatic,
    'cognitive': cognitive,
    'nesting': nesting,
    'lines': lines,
    'baselineStatus': baselineStatus,
  };
}

/// File-level fan-in or fan-out entry restricted to production `lib/` edges.
class CouplingEntry {
  new({required this.file, required this.module, required this.count});

  final String file;
  final String module;
  final int count;

  Map<String, Object?> toJson() => <String, Object?>{
    'file': file,
    'module': module,
    'count': count,
  };
}

/// Status of one complexity baseline entry against the current AST metrics.
class BaselineLedgerEntry {
  new({
    required this.file,
    required this.name,
    required this.status,
    required this.recordedCyclomatic,
    required this.recordedNesting,
    required this.recordedLines,
    this.currentLine,
    this.currentCyclomatic,
    this.currentCognitive,
    this.currentNesting,
    this.currentLines,
  });

  final String file;
  final String name;
  final String status;
  final int recordedCyclomatic;
  final int recordedNesting;
  final int recordedLines;
  final int? currentLine;
  final int? currentCyclomatic;
  final int? currentCognitive;
  final int? currentNesting;
  final int? currentLines;

  Map<String, Object?> toJson() => <String, Object?>{
    'file': file,
    'name': name,
    'status': status,
    'recorded': <String, int>{
      'cyclomatic': recordedCyclomatic,
      'nesting': recordedNesting,
      'lines': recordedLines,
    },
    'current': currentCyclomatic == null
        ? null
        : <String, int?>{
            'line': currentLine,
            'cyclomatic': currentCyclomatic,
            'cognitive': currentCognitive,
            'nesting': currentNesting,
            'lines': currentLines,
          },
  };
}

/// Consolidated technical debt ledger across all static policy tracks.
class TechDebtLedger {
  new({
    required this.baselines,
    required this.architectureExceptions,
    required this.allowedCycles,
    required this.sensitiveIgnores,
  });

  final List<BaselineLedgerEntry> baselines;
  final List<ArchitectureException> architectureExceptions;
  final List<List<String>> allowedCycles;
  final List<String> sensitiveIgnores;

  List<BaselineLedgerEntry> get tightenableBaselines =>
      baselines.where((entry) => entry.status == 'tightenable').toList();

  List<BaselineLedgerEntry> get staleBaselines =>
      baselines.where((entry) => entry.status == 'stale').toList();

  Map<String, Object?> toJson() => <String, Object?>{
    'complexityBaselineCount': baselines.length,
    'tightenableBaselineCount': tightenableBaselines.length,
    'staleBaselineCount': staleBaselines.length,
    'baselines': [for (final entry in baselines) entry.toJson()],
    'architectureExceptions': [
      for (final exception in architectureExceptions)
        <String, String>{
          'file': exception.file,
          'rule': exception.rule,
          'reason': exception.reason,
        },
    ],
    'allowedCycles': allowedCycles,
    'sensitiveIgnores': sensitiveIgnores,
  };
}

/// Aggregates AST metrics, import graph coupling, and debt policies into a
/// [QualityReport].
QualityReport buildQualityReport({
  required RepoIndex index,
  required List<Glob> complexityScope,
  required List<FunctionMetrics> functions,
  required ComplexityPolicy complexityPolicy,
  required ArchitecturePolicy architecturePolicy,
  required List<List<String>> allowedCycles,
  required List<StaticCheckResult> results,
  DateTime? now,
}) {
  final timestamp = (now ?? DateTime.now()).toUtc();
  final measuredByKey = <String, FunctionMetrics>{
    for (final fn in functions) '${fn.file}|${fn.name}': fn,
  };

  final rows = <FunctionReportRow>[];
  for (final fn in functions) {
    final status = _baselineStatus(
      metrics: fn,
      limit: complexityPolicy.baseline['${fn.file}|${fn.name}'],
      policy: complexityPolicy,
    );
    rows.add(
      FunctionReportRow(
        file: fn.file,
        name: fn.name,
        line: fn.line,
        module: _moduleOf(fn.file),
        cyclomatic: fn.cyclomatic,
        cognitive: fn.cognitive,
        nesting: fn.nesting,
        lines: fn.lines,
        baselineStatus: status,
      ),
    );
  }

  rows.sort(_compareHotspots);
  final hotspots = rows.take(10).toList(growable: false);

  final moduleFiles = <String, List<SourceFile>>{};
  final moduleFunctions = <String, List<FunctionReportRow>>{};
  final scopedFiles = <SourceFile>[];

  for (final file in index.files.values) {
    if (!complexityScope.any((glob) => glob.matches(file.path))) {
      continue;
    }
    scopedFiles.add(file);
    final module = _moduleOf(file.path);
    moduleFiles.putIfAbsent(module, () => <SourceFile>[]).add(file);
  }

  for (final row in rows) {
    moduleFunctions
        .putIfAbsent(row.module, () => <FunctionReportRow>[])
        .add(row);
  }

  final moduleNames = <String>{
    ...moduleFiles.keys,
    ...moduleFunctions.keys,
  }.toList()..sort(_compareModules);

  final directories = <DirectoryHealth>[
    for (final module in moduleNames)
      _summarizeDirectory(
        module: module,
        files: moduleFiles[module] ?? const <SourceFile>[],
        functions: moduleFunctions[module] ?? const <FunctionReportRow>[],
      ),
  ];

  final overview = _summarizeDirectory(
    module: 'lib/ (all)',
    files: scopedFiles,
    functions: rows,
  );

  final coupling = _computeLibCoupling(index.internalGraph);
  final debt = _buildTechDebtLedger(
    measuredByKey: measuredByKey,
    complexityPolicy: complexityPolicy,
    architecturePolicy: architecturePolicy,
    allowedCycles: allowedCycles,
    results: results,
  );

  return QualityReport(
    generatedAt: timestamp,
    results: results,
    overview: overview,
    directories: directories,
    functions: rows,
    hotspots: hotspots,
    fanInTop10: coupling.fanInTop10,
    fanOutTop10: coupling.fanOutTop10,
    debt: debt,
  );
}

/// Renders the Markdown report for `quality/report/summary.md`, the sticky PR
/// comment and `$GITHUB_STEP_SUMMARY`.
String renderQualitySummaryMarkdown(QualityReport report) {
  final buffer = StringBuffer()
    ..writeln('<!-- ssb-runner-static-analysis-report -->')
    ..writeln('## Static checks')
    ..writeln()
    ..writeln('| Check | Result | Details |')
    ..writeln('| :--- | :--- | :--- |');

  for (final result in report.results) {
    final details = [
      for (final entry in result.counts.entries) '${entry.value} ${entry.key}',
      if (!result.passed) '${result.findings.length} violation(s)',
    ].join(', ');
    buffer.writeln(
      '| ${result.name} | ${result.passed ? 'pass' : '**fail**'} | $details |',
    );
  }

  for (final result in report.results) {
    if (result.passed && result.notes.isEmpty) {
      continue;
    }
    buffer
      ..writeln()
      ..writeln('### ${result.name}');
    for (final finding in result.findings) {
      buffer.writeln('- `$finding`');
    }
    for (final note in result.notes) {
      buffer.writeln('- $note');
    }
  }

  final overview = report.overview;
  buffer
    ..writeln()
    ..writeln('## Code quality report')
    ..writeln()
    ..writeln(
      'Measured **${overview.files} files** (${overview.sloc} SLOC, '
      '**${overview.functions} functions**) across '
      '${report.directories.length} modules: avg CC '
      '${overview.avgCyclomatic.toStringAsFixed(1)} (P95 '
      '${overview.p95Cyclomatic}, max ${overview.maxCyclomatic}), avg '
      'cognitive ${overview.avgCognitive.toStringAsFixed(1)} (max '
      '${overview.maxCognitive}), max nesting ${overview.maxNesting}, '
      '${overview.baselineHits} baseline function(s).',
    )
    ..writeln()
    ..writeln('### Directory health')
    ..writeln()
    ..writeln(
      '| Module | Files | SLOC | Functions | Avg CC | P95 CC | Max CC | '
      'Avg Cognitive | Max Cognitive | Max Nesting | Baselines |',
    )
    ..writeln(
      '| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | '
      '---: | ---: |',
    );

  for (final dir in report.directories) {
    buffer.writeln(_directoryMarkdownRow(dir, bold: false));
  }
  buffer
    ..writeln(_directoryMarkdownRow(overview, bold: true))
    ..writeln()
    ..writeln('### Top-10 hotspot functions')
    ..writeln()
    ..writeln(
      '| # | Function | Location | CC | Cognitive | Nesting | Lines | Status |',
    )
    ..writeln('| ---: | :--- | :--- | ---: | ---: | ---: | ---: | :--- |');
  for (var i = 0; i < report.hotspots.length; i++) {
    final row = report.hotspots[i];
    buffer.writeln(
      '| ${i + 1} | `${row.name}` | `${row.file}:${row.line}` | '
      '${row.cyclomatic} | ${row.cognitive} | ${row.nesting} | ${row.lines} | '
      '${_statusLabel(row.baselineStatus)} |',
    );
  }

  buffer
    ..writeln()
    ..writeln('### Dependency coupling hotspots')
    ..writeln()
    ..writeln('#### Top-10 Fan-in (most depended-on `lib/` files)')
    ..writeln()
    ..writeln('| # | File | Module | Fan-in |')
    ..writeln('| ---: | :--- | :--- | ---: |');
  for (var i = 0; i < report.fanInTop10.length; i++) {
    final entry = report.fanInTop10[i];
    buffer.writeln(
      '| ${i + 1} | `${entry.file}` | `${entry.module}` | ${entry.count} |',
    );
  }

  buffer
    ..writeln()
    ..writeln('#### Top-10 Fan-out (highest outgoing `lib/` imports)')
    ..writeln()
    ..writeln('| # | File | Module | Fan-out |')
    ..writeln('| ---: | :--- | :--- | ---: |');
  for (var i = 0; i < report.fanOutTop10.length; i++) {
    final entry = report.fanOutTop10[i];
    buffer.writeln(
      '| ${i + 1} | `${entry.file}` | `${entry.module}` | ${entry.count} |',
    );
  }

  final debt = report.debt;
  final tightenable = debt.tightenableBaselines;
  final stale = debt.staleBaselines;
  buffer
    ..writeln()
    ..writeln('### Technical debt ledger')
    ..writeln()
    ..writeln('| Debt category | Count | Actionable notes |')
    ..writeln('| :--- | ---: | :--- |')
    ..writeln(
      '| Complexity baselines | ${debt.baselines.length} | '
      '${tightenable.length} tightenable, ${stale.length} stale |',
    )
    ..writeln(
      '| Architecture exceptions | ${debt.architectureExceptions.length} | '
      'Tracked layering exemptions |',
    )
    ..writeln(
      '| Historical import cycles | ${debt.allowedCycles.length} | '
      'Frozen strongly connected components |',
    )
    ..writeln(
      '| Sensitive `// ignore` suppressions | '
      '${debt.sensitiveIgnores.length} | Documented suppressions |',
    );

  if (tightenable.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln(
        '#### Tightenable complexity baselines (under recorded ceiling)',
      )
      ..writeln();
    for (final entry in tightenable) {
      buffer.writeln(
        '- `${entry.file}:${entry.currentLine ?? 1}` `${entry.name}`: '
        'now CC ${entry.currentCyclomatic}, nesting ${entry.currentNesting}, '
        '${entry.currentLines} lines (recorded CC ${entry.recordedCyclomatic}, '
        'nesting ${entry.recordedNesting}, ${entry.recordedLines} lines)',
      );
    }
  }

  if (stale.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('#### Stale complexity baselines (ready to remove)')
      ..writeln();
    for (final entry in stale) {
      buffer.writeln(
        '- `${entry.file}` `${entry.name}`: function no longer exists',
      );
    }
  }

  if (debt.architectureExceptions.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('#### Architecture exceptions')
      ..writeln();
    for (final exception in debt.architectureExceptions) {
      buffer.writeln(
        '- `${exception.file}` (`${exception.rule}`): ${exception.reason}',
      );
    }
  }

  if (debt.allowedCycles.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('#### Historical import cycles')
      ..writeln();
    for (final cycle in debt.allowedCycles) {
      buffer.writeln('- ${cycle.map((f) => '`$f`').join(' <-> ')}');
    }
  }

  if (debt.sensitiveIgnores.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('#### Sensitive `// ignore` suppressions')
      ..writeln();
    for (final note in debt.sensitiveIgnores) {
      buffer.writeln('- $note');
    }
  }

  return buffer.toString();
}

/// Renders the machine-readable JSON snapshot for `quality/report/metrics.json`.
String renderQualityMetricsJson(QualityReport report) {
  final payload = <String, Object?>{
    // Version 2 adds the strict-gate dimensions: per-file metrics, public API
    // surface, hygiene and test-quality results, plus the debt ledgers
    // (docs/design/quality_gates_strict.md §7).
    'schemaVersion': 2,
    'generatedAt': report.generatedAt.toIso8601String(),
    'checks': [
      for (final result in report.results)
        <String, Object?>{
          'name': result.name,
          'passed': result.passed,
          'counts': result.counts,
          'findings': [
            for (final finding in result.findings)
              <String, Object?>{
                'check': finding.check,
                'file': finding.file,
                'line': finding.line,
                'message': finding.message,
              },
          ],
          'notes': result.notes,
        },
    ],
    'overview': report.overview.toJson(),
    'directories': [for (final dir in report.directories) dir.toJson()],
    'hotspots': [for (final row in report.hotspots) row.toJson()],
    'functions': [for (final row in report.functions) row.toJson()],
    'coupling': <String, Object?>{
      'fanInTop10': [for (final entry in report.fanInTop10) entry.toJson()],
      'fanOutTop10': [for (final entry in report.fanOutTop10) entry.toJson()],
    },
    'debt': report.debt.toJson(),
  };
  return const JsonEncoder.withIndent('  ').convert(payload);
}

/// Renders a self-contained, zero-external-request HTML dashboard for
/// `quality/report/index.html`.
String renderQualityDashboardHtml(QualityReport report) {
  final dataJson = jsonEncode(<String, Object?>{
    'generatedAt': report.generatedAt.toIso8601String(),
    'checks': [
      for (final result in report.results)
        <String, Object?>{
          'name': result.name,
          'passed': result.passed,
          'counts': result.counts,
          'violations': result.findings.length,
        },
    ],
    'overview': report.overview.toJson(),
    'directories': [for (final dir in report.directories) dir.toJson()],
    'functions': [for (final row in report.functions) row.toJson()],
    'fanInTop10': [for (final entry in report.fanInTop10) entry.toJson()],
    'fanOutTop10': [for (final entry in report.fanOutTop10) entry.toJson()],
    'debt': report.debt.toJson(),
  }).replaceAll('<', r'\u003c');

  return '''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>SSB Runner — Code Quality Report</title>
<style>
  :root {
    color-scheme: light dark;
    --bg: #f6f8fa;
    --surface: #ffffff;
    --surface-alt: #f0f3f7;
    --border: #d0d7de;
    --text: #1f2328;
    --muted: #59636e;
    --accent: #0059ba;
    --pass-bg: #dafbe1;
    --pass-fg: #116329;
    --warn-bg: #fff8c5;
    --warn-fg: #7d4e00;
    --fail-bg: #ffebe9;
    --fail-fg: #cf222e;
    --info-bg: #ddf4ff;
    --info-fg: #0969da;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #0d1117;
      --surface: #161b22;
      --surface-alt: #1f252e;
      --border: #30363d;
      --text: #e6edf3;
      --muted: #8b949e;
      --accent: #58a6ff;
      --pass-bg: #122d1b;
      --pass-fg: #56d364;
      --warn-bg: #2f2308;
      --warn-fg: #e3b341;
      --fail-bg: #361317;
      --fail-fg: #ff7b72;
      --info-bg: #102a43;
      --info-fg: #79c0ff;
    }
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    padding: 24px;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif;
    background: var(--bg);
    color: var(--text);
    line-height: 1.5;
  }
  .container { max-width: 1280px; margin: 0 auto; }
  header {
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    align-items: baseline;
    gap: 12px;
    margin-bottom: 20px;
  }
  h1 { margin: 0; font-size: 1.5rem; }
  h2 { margin: 28px 0 12px; font-size: 1.15rem; }
  h3 { margin: 16px 0 8px; font-size: 1rem; }
  .meta { color: var(--muted); font-size: 0.875rem; }
  .cards {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(180px, 1fr));
    gap: 12px;
    margin-bottom: 20px;
  }
  .card {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 8px;
    padding: 14px 16px;
  }
  .card-label { font-size: 0.78rem; color: var(--muted); text-transform: uppercase; letter-spacing: 0.03em; }
  .card-value { font-size: 1.5rem; font-weight: 600; margin-top: 4px; }
  .card-sub { font-size: 0.8rem; color: var(--muted); margin-top: 2px; }
  .panel {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 8px;
    padding: 16px;
    margin-bottom: 20px;
    overflow-x: auto;
  }
  .grid-2 {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(420px, 1fr));
    gap: 16px;
  }
  .controls {
    display: flex;
    flex-wrap: wrap;
    gap: 10px;
    margin-bottom: 12px;
    align-items: center;
  }
  .controls input, .controls select {
    padding: 6px 10px;
    border-radius: 6px;
    border: 1px solid var(--border);
    background: var(--surface-alt);
    color: var(--text);
    font-size: 0.875rem;
  }
  .controls input { min-width: 240px; flex: 1 1 240px; }
  .count-pill { font-size: 0.85rem; color: var(--muted); margin-left: auto; }
  table {
    width: 100%;
    border-collapse: collapse;
    font-size: 0.875rem;
  }
  th, td {
    padding: 8px 10px;
    border-bottom: 1px solid var(--border);
    text-align: left;
    vertical-align: top;
  }
  th.num, td.num { text-align: right; font-variant-numeric: tabular-nums; }
  th.sortable { cursor: pointer; user-select: none; white-space: nowrap; }
  th.sortable:hover { color: var(--accent); }
  tbody tr:hover { background: var(--surface-alt); }
  code {
    font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
    font-size: 0.82rem;
    word-break: break-word;
  }
  .badge {
    display: inline-block;
    padding: 2px 8px;
    border-radius: 999px;
    font-size: 0.75rem;
    font-weight: 600;
    white-space: nowrap;
  }
  .badge-pass { background: var(--pass-bg); color: var(--pass-fg); }
  .badge-warn { background: var(--warn-bg); color: var(--warn-fg); }
  .badge-fail { background: var(--fail-bg); color: var(--fail-fg); }
  .badge-info { background: var(--info-bg); color: var(--info-fg); }
  .badge-muted { background: var(--surface-alt); color: var(--muted); }
  .debt-list { margin: 8px 0 0; padding-left: 20px; }
  .debt-list li { margin-bottom: 6px; font-size: 0.875rem; }
  .pager {
    display: flex;
    gap: 8px;
    align-items: center;
    margin-top: 12px;
    font-size: 0.85rem;
  }
  .pager button {
    padding: 4px 10px;
    border: 1px solid var(--border);
    border-radius: 6px;
    background: var(--surface-alt);
    color: var(--text);
    cursor: pointer;
  }
  .pager button:disabled { opacity: 0.45; cursor: default; }
</style>
</head>
<body>
<div class="container">
  <header>
    <h1>SSB Runner — Code Quality Report</h1>
    <div class="meta" id="generated-at"></div>
  </header>

  <section class="cards" id="kpi-cards"></section>

  <h2>Static Analysis Gates</h2>
  <section class="panel">
    <table>
      <thead>
        <tr><th>Check</th><th>Status</th><th>Summary</th></tr>
      </thead>
      <tbody id="checks-body"></tbody>
    </table>
  </section>

  <h2>Directory Health (<code>lib/</code>)</h2>
  <section class="panel">
    <table>
      <thead>
        <tr>
          <th class="sortable" data-dir-sort="module">Module</th>
          <th class="num sortable" data-dir-sort="files">Files</th>
          <th class="num sortable" data-dir-sort="sloc">SLOC</th>
          <th class="num sortable" data-dir-sort="functions">Functions</th>
          <th class="num sortable" data-dir-sort="avgCyclomatic">Avg CC</th>
          <th class="num sortable" data-dir-sort="p95Cyclomatic">P95 CC</th>
          <th class="num sortable" data-dir-sort="maxCyclomatic">Max CC</th>
          <th class="num sortable" data-dir-sort="avgCognitive">Avg Cognitive</th>
          <th class="num sortable" data-dir-sort="maxCognitive">Max Cognitive</th>
          <th class="num sortable" data-dir-sort="maxNesting">Max Nesting</th>
          <th class="num sortable" data-dir-sort="baselineHits">Baselines</th>
        </tr>
      </thead>
      <tbody id="dir-body"></tbody>
    </table>
  </section>

  <h2>Function Complexity Explorer</h2>
  <section class="panel">
    <div class="controls">
      <input id="fn-search" type="search" placeholder="Filter by function or file path...">
      <select id="fn-module"><option value="">All modules</option></select>
      <select id="fn-status">
        <option value="">All statuses</option>
        <option value="baseline">All baseline entries</option>
        <option value="at_ceiling">At ceiling</option>
        <option value="tightenable">Tightenable</option>
        <option value="exceeded">Exceeded</option>
        <option value="over_limit">Over limit</option>
        <option value="none">Within limits</option>
      </select>
      <span class="count-pill" id="fn-count"></span>
    </div>
    <table>
      <thead>
        <tr>
          <th class="sortable" data-fn-sort="name">Function</th>
          <th class="sortable" data-fn-sort="file">Location</th>
          <th class="num sortable" data-fn-sort="cyclomatic">CC</th>
          <th class="num sortable" data-fn-sort="cognitive">Cognitive</th>
          <th class="num sortable" data-fn-sort="nesting">Nesting</th>
          <th class="num sortable" data-fn-sort="lines">SLOC</th>
          <th class="sortable" data-fn-sort="baselineStatus">Status</th>
        </tr>
      </thead>
      <tbody id="fn-body"></tbody>
    </table>
    <div class="pager">
      <button id="prev-page" type="button">Previous</button>
      <span id="page-info"></span>
      <button id="next-page" type="button">Next</button>
    </div>
  </section>

  <h2>Dependency Coupling Hotspots (<code>lib/</code>)</h2>
  <section class="grid-2">
    <div class="panel">
      <h3>Top-10 Fan-in (Most Imported)</h3>
      <table>
        <thead><tr><th>#</th><th>File</th><th class="num">Fan-in</th></tr></thead>
        <tbody id="fanin-body"></tbody>
      </table>
    </div>
    <div class="panel">
      <h3>Top-10 Fan-out (Most Imports)</h3>
      <table>
        <thead><tr><th>#</th><th>File</th><th class="num">Fan-out</th></tr></thead>
        <tbody id="fanout-body"></tbody>
      </table>
    </div>
  </section>

  <h2>Technical Debt Ledger</h2>
  <section class="panel" id="debt-panel"></section>
</div>

<script id="quality-data" type="application/json">$dataJson</script>
<script>
(function () {
  const data = JSON.parse(document.getElementById('quality-data').textContent);

  function esc(value) {
    return String(value)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function statusBadge(status) {
    switch (status) {
      case 'tightenable':
        return '<span class="badge badge-info">Tightenable</span>';
      case 'at_ceiling':
        return '<span class="badge badge-warn">Baseline</span>';
      case 'exceeded':
        return '<span class="badge badge-fail">Exceeded</span>';
      case 'over_limit':
        return '<span class="badge badge-fail">Over limit</span>';
      case 'stale':
        return '<span class="badge badge-fail">Stale</span>';
      default:
        return '<span class="badge badge-muted">OK</span>';
    }
  }

  document.getElementById('generated-at').textContent = 'Generated ' + data.generatedAt;

  const ov = data.overview;
  const tightCount = data.debt.tightenableBaselineCount;
  const staleCount = data.debt.staleBaselineCount;
  const kpis = [
    { label: 'Files / SLOC', value: ov.files + ' / ' + ov.sloc, sub: ov.functions + ' measured functions' },
    { label: 'Cyclomatic (Avg / P95 / Max)', value: ov.avgCyclomatic.toFixed(1) + ' / ' + ov.p95Cyclomatic + ' / ' + ov.maxCyclomatic, sub: 'Hard limit: 15 (new code)' },
    { label: 'Cognitive (Avg / Max)', value: ov.avgCognitive.toFixed(1) + ' / ' + ov.maxCognitive, sub: 'Max nesting: ' + ov.maxNesting },
    { label: 'Complexity Baselines', value: String(data.debt.complexityBaselineCount), sub: tightCount + ' tightenable, ' + staleCount + ' stale' },
    { label: 'Checks Passing', value: data.checks.filter((c) => c.passed).length + ' / ' + data.checks.length, sub: 'Static analysis gates' }
  ];
  document.getElementById('kpi-cards').innerHTML = kpis.map((k) =>
    '<div class="card"><div class="card-label">' + esc(k.label) + '</div>' +
    '<div class="card-value">' + esc(k.value) + '</div>' +
    '<div class="card-sub">' + esc(k.sub) + '</div></div>'
  ).join('');

  document.getElementById('checks-body').innerHTML = data.checks.map((c) => {
    const counts = Object.entries(c.counts).map(([k, v]) => v + ' ' + k).join(', ');
    const details = c.violations > 0 ? counts + ', ' + c.violations + ' violation(s)' : counts;
    const badge = c.passed
      ? '<span class="badge badge-pass">Pass</span>'
      : '<span class="badge badge-fail">Fail</span>';
    return '<tr><td>' + esc(c.name) + '</td><td>' + badge + '</td><td>' + esc(details) + '</td></tr>';
  }).join('');

  let dirSortKey = 'maxCognitive';
  let dirSortDesc = true;
  function renderDirs() {
    const sorted = [...data.directories].sort((a, b) => {
      const av = a[dirSortKey];
      const bv = b[dirSortKey];
      const cmp = typeof av === 'string' ? av.localeCompare(bv) : av - bv;
      return dirSortDesc ? -cmp : cmp;
    });
    const rows = sorted.map((d) =>
      '<tr><td><code>' + esc(d.module) + '</code></td>' +
      '<td class="num">' + d.files + '</td>' +
      '<td class="num">' + d.sloc + '</td>' +
      '<td class="num">' + d.functions + '</td>' +
      '<td class="num">' + d.avgCyclomatic.toFixed(1) + '</td>' +
      '<td class="num">' + d.p95Cyclomatic + '</td>' +
      '<td class="num">' + d.maxCyclomatic + '</td>' +
      '<td class="num">' + d.avgCognitive.toFixed(1) + '</td>' +
      '<td class="num">' + d.maxCognitive + '</td>' +
      '<td class="num">' + d.maxNesting + '</td>' +
      '<td class="num">' + d.baselineHits + '</td></tr>'
    );
    rows.push(
      '<tr style="font-weight:600;background:var(--surface-alt)"><td><code>' + esc(ov.module) + '</code></td>' +
      '<td class="num">' + ov.files + '</td>' +
      '<td class="num">' + ov.sloc + '</td>' +
      '<td class="num">' + ov.functions + '</td>' +
      '<td class="num">' + ov.avgCyclomatic.toFixed(1) + '</td>' +
      '<td class="num">' + ov.p95Cyclomatic + '</td>' +
      '<td class="num">' + ov.maxCyclomatic + '</td>' +
      '<td class="num">' + ov.avgCognitive.toFixed(1) + '</td>' +
      '<td class="num">' + ov.maxCognitive + '</td>' +
      '<td class="num">' + ov.maxNesting + '</td>' +
      '<td class="num">' + ov.baselineHits + '</td></tr>'
    );
    document.getElementById('dir-body').innerHTML = rows.join('');
  }
  document.querySelectorAll('[data-dir-sort]').forEach((th) => {
    th.addEventListener('click', () => {
      const key = th.getAttribute('data-dir-sort');
      if (dirSortKey === key) {
        dirSortDesc = !dirSortDesc;
      } else {
        dirSortKey = key;
        dirSortDesc = key !== 'module';
      }
      renderDirs();
    });
  });
  renderDirs();

  const moduleSelect = document.getElementById('fn-module');
  data.directories.forEach((d) => {
    const opt = document.createElement('option');
    opt.value = d.module;
    opt.textContent = d.module;
    moduleSelect.appendChild(opt);
  });

  let fnSortKey = 'cognitive';
  let fnSortDesc = true;
  let page = 0;
  const pageSize = 50;

  function filteredFunctions() {
    const q = document.getElementById('fn-search').value.trim().toLowerCase();
    const mod = moduleSelect.value;
    const status = document.getElementById('fn-status').value;
    return data.functions
      .filter((f) => {
        if (mod && f.module !== mod) return false;
        if (status === 'baseline') {
          if (f.baselineStatus !== 'at_ceiling' && f.baselineStatus !== 'tightenable' && f.baselineStatus !== 'exceeded') return false;
        } else if (status && f.baselineStatus !== status) {
          return false;
        }
        if (q && !f.name.toLowerCase().includes(q) && !f.file.toLowerCase().includes(q)) return false;
        return true;
      })
      .sort((a, b) => {
        const av = a[fnSortKey];
        const bv = b[fnSortKey];
        const cmp = typeof av === 'string' ? av.localeCompare(bv) : av - bv;
        if (cmp !== 0) return fnSortDesc ? -cmp : cmp;
        return (b.cognitive + b.cyclomatic) - (a.cognitive + a.cyclomatic);
      });
  }

  function renderFunctions() {
    const list = filteredFunctions();
    const totalPages = Math.max(1, Math.ceil(list.length / pageSize));
    if (page >= totalPages) page = totalPages - 1;
    const slice = list.slice(page * pageSize, (page + 1) * pageSize);

    document.getElementById('fn-count').textContent = list.length + ' of ' + data.functions.length + ' functions';
    document.getElementById('page-info').textContent = 'Page ' + (page + 1) + ' / ' + totalPages;
    document.getElementById('prev-page').disabled = page === 0;
    document.getElementById('next-page').disabled = page + 1 >= totalPages;

    document.getElementById('fn-body').innerHTML = slice.map((f) =>
      '<tr>' +
      '<td><code>' + esc(f.name) + '</code></td>' +
      '<td><code>' + esc(f.file) + ':' + f.line + '</code></td>' +
      '<td class="num">' + f.cyclomatic + '</td>' +
      '<td class="num">' + f.cognitive + '</td>' +
      '<td class="num">' + f.nesting + '</td>' +
      '<td class="num">' + f.lines + '</td>' +
      '<td>' + statusBadge(f.baselineStatus) + '</td>' +
      '</tr>'
    ).join('');
  }

  ['fn-search', 'fn-module', 'fn-status'].forEach((id) => {
    document.getElementById(id).addEventListener('input', () => { page = 0; renderFunctions(); });
    document.getElementById(id).addEventListener('change', () => { page = 0; renderFunctions(); });
  });
  document.getElementById('prev-page').addEventListener('click', () => { if (page > 0) { page--; renderFunctions(); } });
  document.getElementById('next-page').addEventListener('click', () => { page++; renderFunctions(); });
  document.querySelectorAll('[data-fn-sort]').forEach((th) => {
    th.addEventListener('click', () => {
      const key = th.getAttribute('data-fn-sort');
      if (fnSortKey === key) {
        fnSortDesc = !fnSortDesc;
      } else {
        fnSortKey = key;
        fnSortDesc = key !== 'name' && key !== 'file' && key !== 'baselineStatus';
      }
      page = 0;
      renderFunctions();
    });
  });
  renderFunctions();

  document.getElementById('fanin-body').innerHTML = data.fanInTop10.map((e, i) =>
    '<tr><td>' + (i + 1) + '</td><td><code>' + esc(e.file) + '</code></td><td class="num">' + e.count + '</td></tr>'
  ).join('');
  document.getElementById('fanout-body').innerHTML = data.fanOutTop10.map((e, i) =>
    '<tr><td>' + (i + 1) + '</td><td><code>' + esc(e.file) + '</code></td><td class="num">' + e.count + '</td></tr>'
  ).join('');

  const debt = data.debt;
  const tightenable = debt.baselines.filter((b) => b.status === 'tightenable');
  const stale = debt.baselines.filter((b) => b.status === 'stale');
  let debtHtml = '<p><strong>Baselines:</strong> ' + debt.baselines.length +
    ' &nbsp;|&nbsp; <strong>Architecture exceptions:</strong> ' + debt.architectureExceptions.length +
    ' &nbsp;|&nbsp; <strong>Historical cycles:</strong> ' + debt.allowedCycles.length +
    ' &nbsp;|&nbsp; <strong>Sensitive ignores:</strong> ' + debt.sensitiveIgnores.length + '</p>';

  if (tightenable.length > 0) {
    debtHtml += '<h3>Tightenable Baselines</h3><ul class="debt-list">' +
      tightenable.map((b) =>
        '<li><code>' + esc(b.file) + ':' + (b.current ? b.current.line : 1) + '</code> <code>' + esc(b.name) + '</code> — ' +
        'now CC ' + b.current.cyclomatic + ', nesting ' + b.current.nesting + ', ' + b.current.lines + ' lines ' +
        '(recorded CC ' + b.recorded.cyclomatic + ', nesting ' + b.recorded.nesting + ', ' + b.recorded.lines + ' lines)</li>'
      ).join('') + '</ul>';
  }
  if (stale.length > 0) {
    debtHtml += '<h3>Stale Baselines</h3><ul class="debt-list">' +
      stale.map((b) => '<li><code>' + esc(b.file) + '</code> <code>' + esc(b.name) + '</code></li>').join('') + '</ul>';
  }
  if (debt.architectureExceptions.length > 0) {
    debtHtml += '<h3>Architecture Exceptions</h3><ul class="debt-list">' +
      debt.architectureExceptions.map((e) =>
        '<li><code>' + esc(e.file) + '</code> (<code>' + esc(e.rule) + '</code>) — ' + esc(e.reason) + '</li>'
      ).join('') + '</ul>';
  }
  if (debt.allowedCycles.length > 0) {
    debtHtml += '<h3>Historical Import Cycles</h3><ul class="debt-list">' +
      debt.allowedCycles.map((c) => '<li>' + c.map((f) => '<code>' + esc(f) + '</code>').join(' &lt;-&gt; ') + '</li>').join('') + '</ul>';
  }
  if (debt.sensitiveIgnores.length > 0) {
    debtHtml += '<h3>Sensitive <code>// ignore</code> Suppressions</h3><ul class="debt-list">' +
      debt.sensitiveIgnores.map((n) => '<li>' + esc(n) + '</li>').join('') + '</ul>';
  }
  document.getElementById('debt-panel').innerHTML = debtHtml;
})();
</script>
</body>
</html>
''';
}

DirectoryHealth _summarizeDirectory({
  required String module,
  required List<SourceFile> files,
  required List<FunctionReportRow> functions,
}) {
  var sloc = 0;
  for (final file in files) {
    sloc += countEffectiveLines(file.content);
  }

  if (functions.isEmpty) {
    return DirectoryHealth(
      module: module,
      files: files.length,
      sloc: sloc,
      functions: 0,
      avgCyclomatic: 0,
      p95Cyclomatic: 0,
      maxCyclomatic: 0,
      avgCognitive: 0,
      maxCognitive: 0,
      maxNesting: 0,
      baselineHits: 0,
    );
  }

  final cyclomatics = <int>[for (final fn in functions) fn.cyclomatic]..sort();
  var sumCc = 0;
  var sumCog = 0;
  var maxCog = 0;
  var maxNest = 0;
  var baselineHits = 0;
  for (final fn in functions) {
    sumCc += fn.cyclomatic;
    sumCog += fn.cognitive;
    if (fn.cognitive > maxCog) {
      maxCog = fn.cognitive;
    }
    if (fn.nesting > maxNest) {
      maxNest = fn.nesting;
    }
    if (fn.baselineStatus == 'at_ceiling' ||
        fn.baselineStatus == 'tightenable' ||
        fn.baselineStatus == 'exceeded') {
      baselineHits++;
    }
  }

  final n = cyclomatics.length;
  final p95Index = ((0.95 * n).ceil() - 1).clamp(0, n - 1);

  return DirectoryHealth(
    module: module,
    files: files.length,
    sloc: sloc,
    functions: n,
    avgCyclomatic: sumCc / n,
    p95Cyclomatic: cyclomatics[p95Index],
    maxCyclomatic: cyclomatics.last,
    avgCognitive: sumCog / n,
    maxCognitive: maxCog,
    maxNesting: maxNest,
    baselineHits: baselineHits,
  );
}

({List<CouplingEntry> fanInTop10, List<CouplingEntry> fanOutTop10})
_computeLibCoupling(Map<String, Set<String>> graph) {
  final libFiles = graph.keys.where((path) => path.startsWith('lib/')).toList()
    ..sort();
  final fanIn = <String, int>{for (final path in libFiles) path: 0};
  final fanOut = <String, int>{};

  for (final file in libFiles) {
    final targets = (graph[file] ?? const <String>{})
        .where((target) => target.startsWith('lib/'))
        .toList();
    fanOut[file] = targets.length;
    for (final target in targets) {
      fanIn[target] = (fanIn[target] ?? 0) + 1;
    }
  }

  final fanInList = [
    for (final entry in fanIn.entries)
      if (entry.value > 0)
        CouplingEntry(
          file: entry.key,
          module: _moduleOf(entry.key),
          count: entry.value,
        ),
  ]..sort(_compareCoupling);

  final fanOutList = [
    for (final entry in fanOut.entries)
      if (entry.value > 0)
        CouplingEntry(
          file: entry.key,
          module: _moduleOf(entry.key),
          count: entry.value,
        ),
  ]..sort(_compareCoupling);

  return (
    fanInTop10: fanInList.take(10).toList(growable: false),
    fanOutTop10: fanOutList.take(10).toList(growable: false),
  );
}

TechDebtLedger _buildTechDebtLedger({
  required Map<String, FunctionMetrics> measuredByKey,
  required ComplexityPolicy complexityPolicy,
  required ArchitecturePolicy architecturePolicy,
  required List<List<String>> allowedCycles,
  required List<StaticCheckResult> results,
}) {
  final baselines = <BaselineLedgerEntry>[];
  final sortedKeys = complexityPolicy.baseline.keys.toList()..sort();
  for (final key in sortedKeys) {
    final limit = complexityPolicy.baseline[key]!;
    final current = measuredByKey[key];
    final status = current == null
        ? 'stale'
        : _baselineStatus(
            metrics: current,
            limit: limit,
            policy: complexityPolicy,
          );
    baselines.add(
      BaselineLedgerEntry(
        file: limit.file,
        name: limit.name,
        status: status,
        recordedCyclomatic: limit.cyclomatic,
        recordedNesting: limit.nesting,
        recordedLines: limit.lines,
        currentLine: current?.line,
        currentCyclomatic: current?.cyclomatic,
        currentCognitive: current?.cognitive,
        currentNesting: current?.nesting,
        currentLines: current?.lines,
      ),
    );
  }

  final sensitiveIgnores = <String>[];
  for (final result in results) {
    if (result.name == 'Ignore audit') {
      sensitiveIgnores.addAll(result.notes);
    }
  }

  return TechDebtLedger(
    baselines: baselines,
    architectureExceptions: architecturePolicy.allow,
    allowedCycles: allowedCycles,
    sensitiveIgnores: sensitiveIgnores,
  );
}

String _baselineStatus({
  required FunctionMetrics metrics,
  required FunctionLimit? limit,
  required ComplexityPolicy policy,
}) {
  if (limit == null) {
    return metrics.exceeds(policy) ? 'over_limit' : 'none';
  }
  if (metrics.cyclomatic > limit.cyclomatic ||
      metrics.nesting > limit.nesting ||
      metrics.lines > limit.lines) {
    return 'exceeded';
  }
  if (metrics.cyclomatic < limit.cyclomatic ||
      metrics.nesting < limit.nesting ||
      metrics.lines < limit.lines) {
    return 'tightenable';
  }
  return 'at_ceiling';
}

String _moduleOf(String path) {
  if (!path.startsWith('lib/')) {
    return path;
  }
  final rest = path.substring(4);
  final slash = rest.indexOf('/');
  if (slash == -1) {
    return 'lib/ (root)';
  }
  return 'lib/${rest.substring(0, slash)}/';
}

int _compareModules(String a, String b) {
  if (a == b) {
    return 0;
  }
  if (a == 'lib/ (root)') {
    return 1;
  }
  if (b == 'lib/ (root)') {
    return -1;
  }
  return a.compareTo(b);
}

int _compareHotspots(FunctionReportRow a, FunctionReportRow b) {
  final sumCmp = (b.cognitive + b.cyclomatic).compareTo(
    a.cognitive + a.cyclomatic,
  );
  if (sumCmp != 0) {
    return sumCmp;
  }
  final cogCmp = b.cognitive.compareTo(a.cognitive);
  if (cogCmp != 0) {
    return cogCmp;
  }
  final ccCmp = b.cyclomatic.compareTo(a.cyclomatic);
  if (ccCmp != 0) {
    return ccCmp;
  }
  final linesCmp = b.lines.compareTo(a.lines);
  if (linesCmp != 0) {
    return linesCmp;
  }
  final fileCmp = a.file.compareTo(b.file);
  if (fileCmp != 0) {
    return fileCmp;
  }
  return a.name.compareTo(b.name);
}

int _compareCoupling(CouplingEntry a, CouplingEntry b) {
  final countCmp = b.count.compareTo(a.count);
  if (countCmp != 0) {
    return countCmp;
  }
  return a.file.compareTo(b.file);
}

String _directoryMarkdownRow(DirectoryHealth dir, {required bool bold}) {
  String cell(String text) => bold ? '**$text**' : text;
  return '| ${cell('`${dir.module}`')} | ${cell('${dir.files}')} | '
      '${cell('${dir.sloc}')} | ${cell('${dir.functions}')} | '
      '${cell(dir.avgCyclomatic.toStringAsFixed(1))} | '
      '${cell('${dir.p95Cyclomatic}')} | ${cell('${dir.maxCyclomatic}')} | '
      '${cell(dir.avgCognitive.toStringAsFixed(1))} | '
      '${cell('${dir.maxCognitive}')} | ${cell('${dir.maxNesting}')} | '
      '${cell('${dir.baselineHits}')} |';
}

String _statusLabel(String status) => switch (status) {
  'tightenable' => 'tightenable',
  'at_ceiling' => 'baseline',
  'exceeded' => '**exceeded**',
  'over_limit' => '**over limit**',
  _ => 'ok',
};
