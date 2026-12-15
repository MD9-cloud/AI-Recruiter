import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'workspace_heading.dart';

const _decisions = [
  'Не рассмотрен',
  'Пригласить',
  'Отказать',
  'Требует уточнения',
];
const _statuses = {'ready': 'Готово', 'outdated': 'Неактуально'};

class CandidatesScreen extends StatefulWidget {
  const CandidatesScreen({
    super.key,
    required this.apiBase,
    required this.token,
    required this.jobId,
    required this.jobTitle,
    required this.resultBuilder,
    this.reanalyze,
    this.client,
  });

  final String apiBase;
  final String token;
  final int jobId;
  final String jobTitle;
  final Widget Function(Map<String, dynamic>) resultBuilder;
  final Future<Map<String, dynamic>?> Function(String analysisId)? reanalyze;
  final http.Client? client;

  @override
  State<CandidatesScreen> createState() => _CandidatesScreenState();
}

class _CandidatesScreenState extends State<CandidatesScreen> {
  late final _client = widget.client ?? http.Client();
  late Future<List<Map<String, dynamic>>> _candidates;
  String _query = '';
  String? _decision;
  String? _status;
  bool _highestFirst = true;

  String get _path => 'hr/jobs/${widget.jobId}/candidates';

  @override
  void initState() {
    super.initState();
    _candidates = _load();
  }

  @override
  void dispose() {
    if (widget.client == null) _client.close();
    super.dispose();
  }

  Future<dynamic> _request(String path, {Map<String, dynamic>? update}) async {
    final url = Uri.parse('${widget.apiBase}/api/$path');
    final headers = {'Authorization': 'Bearer ${widget.token}'};
    final response =
        await (update == null
                ? _client.get(url, headers: headers)
                : _client.put(
                    url,
                    headers: {...headers, 'Content-Type': 'application/json'},
                    body: jsonEncode(update),
                  ))
            .timeout(const Duration(seconds: 15));
    final body = utf8.decode(response.bodyBytes);
    if (response.statusCode != 200) {
      Object? detail;
      try {
        final data = jsonDecode(body);
        if (data is Map) detail = data['detail'];
      } on FormatException {
        // A proxy can return an error page instead of JSON.
      }
      throw FormatException(
        detail is String ? detail : 'Ошибка сервера (${response.statusCode}).',
      );
    }
    return jsonDecode(body);
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final path = '$_path?refresh=${DateTime.now().microsecondsSinceEpoch}';
    return (await _request(path) as List).cast<Map<String, dynamic>>();
  }

  void _updateCandidate(String id, Map<String, dynamic> changes) {
    if (!mounted) return;
    setState(() {
      _candidates = _candidates.then(
        (rows) => [
          for (final row in rows)
            if (row['analysis_id'] == id) {...row, ...changes} else row,
        ],
      );
    });
  }

  Future<void> _open(Map<String, dynamic> candidate) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _CandidateDetails(
          candidate: candidate,
          loadResult: (id) async =>
              await _request('hr/analyses/$id') as Map<String, dynamic>,
          loadHistory: (id) async {
            final refresh = DateTime.now().microsecondsSinceEpoch;
            final data = await _request('$_path/$id/history?refresh=$refresh');
            return (data as List).cast<Map<String, dynamic>>();
          },
          reanalyze: widget.reanalyze == null
              ? null
              : (id) async {
                  final response = await widget.reanalyze!(id);
                  if (response != null) {
                    _updateCandidate(
                      id,
                      response['candidate'] as Map<String, dynamic>,
                    );
                  }
                  return response;
                },
          resultBuilder: widget.resultBuilder,
          save: (id, decision, note) async {
            final saved = await _request(
              '$_path/$id/decision',
              update: {'decision': decision, 'note': note},
            );
            if (saved is! Map ||
                saved['decision'] != decision ||
                saved['note'] != note) {
              throw const FormatException('Сервер не подтвердил сохранение.');
            }
            _updateCandidate(id, {'decision': decision, 'note': note});
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
              child: WorkspaceHeading(
                title: 'Результаты по кандидатам',
                subtitle: widget.jobTitle,
              ),
            ),
            Expanded(
              child: FutureBuilder(
                future: _candidates,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: TextButton(
                        onPressed: () => setState(() {
                          _candidates = _load();
                        }),
                        child: const Text(
                          'Не удалось загрузить список. Повторить',
                        ),
                      ),
                    );
                  }
                  final all = snapshot.data!;
                  final rows =
                      all
                          .where(
                            (row) =>
                                (_decision == null ||
                                    row['decision'] == _decision) &&
                                (_status == null || row['status'] == _status) &&
                                _candidateName(row)
                                    .toLowerCase()
                                    .contains(_query),
                          )
                          .toList()
                        ..sort((a, b) {
                          final order = (a['score_percent'] as num).compareTo(
                            b['score_percent'] as num,
                          );
                          return _highestFirst ? -order : order;
                        });
                  return ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      TextField(
                        decoration: const InputDecoration(
                          labelText: 'Поиск по имени кандидата',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (value) =>
                            setState(() => _query = value.trim().toLowerCase()),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 16,
                        children: [
                          DropdownButton<String>(
                            value: _status ?? '',
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text('Актуальность: все'),
                              ),
                              for (final entry in _statuses.entries)
                                DropdownMenuItem(
                                  value: entry.key,
                                  child: Text(entry.value),
                                ),
                            ],
                            onChanged: (value) => setState(
                              () => _status = value == '' ? null : value,
                            ),
                          ),
                          DropdownButton<String>(
                            value: _decision ?? '',
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text('Решение HR: все'),
                              ),
                              for (final item in _decisions)
                                DropdownMenuItem(
                                  value: item,
                                  child: Text(item),
                                ),
                            ],
                            onChanged: (value) => setState(
                              () => _decision = value == '' ? null : value,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () =>
                                setState(() => _highestFirst = !_highestFirst),
                            icon: Icon(
                              _highestFirst
                                  ? Icons.arrow_downward
                                  : Icons.arrow_upward,
                            ),
                            label: Text(
                              _highestFirst
                                  ? 'Сначала высокий процент'
                                  : 'Сначала низкий процент',
                            ),
                          ),
                        ],
                      ),
                      if (all.isNotEmpty)
                        Text('Показано: ${rows.length} из ${all.length}'),
                      if (rows.isEmpty)
                        Text(
                          all.isEmpty ? 'По этой вакансии пока нет анализов.' : 'По запросу и выбранным фильтрам кандидатов нет.',
                        ),
                      if (rows.isNotEmpty) const SizedBox(height: 12),
                      for (final row in rows) _candidateTile(context, row),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
  final _deleting = <String>{};

  Future<void> _deleteCandidate(Map<String, dynamic> row) async {
    final id = row['analysis_id'] as String;
    final confirmed = await confirmWorkspaceDeletion(
      context,
      title: 'Удалить кандидата «${_candidateName(row)}»?',
      detail:
          'Результаты анализа и решения HR по этому кандидату будут удалены.',
    );
    if (!mounted || !confirmed || _deleting.contains(id)) return;
    setState(() => _deleting.add(id));
    try {
      final response = await _client
          .delete(
            Uri.parse('${widget.apiBase}/api/$_path/$id'),
            headers: {'Authorization': 'Bearer ${widget.token}'},
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw const FormatException();
      if (mounted) setState(() => _candidates = _load());
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось удалить кандидата. Обновите список и повторите.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _deleting.remove(id));
    }
  }

  Widget _candidateTile(BuildContext context, Map<String, dynamic> row) {
    final score = row['score_percent'] as num;
    final (background, accent) = switch (score) {
      < 40 => (const Color(0xFFFFF1F2), const Color(0xFFAA3546)),
      < 70 => (const Color(0xFFFFF7E8), const Color(0xFF8A5500)),
      _ => (const Color(0xFFEAF7EF), const Color(0xFF146346)),
    };
    final percent = score % 1 == 0 ? score.toInt() : score;
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 10),
      color: background,
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        title: Text(_candidateName(row)),
        subtitle: Text(
          "${_statuses[row['status']]} · ${row['decision']}\n"
          "Не подтверждено обязательных: ${row['missing_required'] ?? 0}",
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$percent%',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(color: accent, fontWeight: FontWeight.w700),
            ),
            IconButton(
              tooltip: 'Удалить кандидата',
              onPressed: _deleting.contains(row['analysis_id'])
                  ? null
                  : () => _deleteCandidate(row),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        onTap: () => _open(row),
      ),
    );
  }
}

String _candidateName(Map<String, dynamic> row) {
  final name = row['candidate_name'] as String? ?? '';
  return name.isEmpty ? 'Кандидат без имени' : name;
}

class _CandidateDetails extends StatefulWidget {
  const _CandidateDetails({
    required this.candidate,
    required this.loadResult,
    required this.loadHistory,
    required this.resultBuilder,
    required this.save,
    this.reanalyze,
  });

  final Map<String, dynamic> candidate;
  final Future<Map<String, dynamic>> Function(String analysisId) loadResult;
  final Future<List<Map<String, dynamic>>> Function(String analysisId)
  loadHistory;
  final Future<Map<String, dynamic>?> Function(String analysisId)? reanalyze;
  final Widget Function(Map<String, dynamic>) resultBuilder;
  final Future<void> Function(String analysisId, String decision, String note)
  save;

  @override
  State<_CandidateDetails> createState() => _CandidateDetailsState();
}

class _CandidateDetailsState extends State<_CandidateDetails> {
  late Future<Map<String, dynamic>> _result;
  Future<List<Map<String, dynamic>>>? _history;
  late Map<String, dynamic> _candidate = widget.candidate;
  String get _analysisId => _candidate['analysis_id'] as String;
  late final _note = TextEditingController(
    text: widget.candidate['note'] as String,
  );
  late String _decision = widget.candidate['decision'] as String;
  bool _saving = false;
  bool _reanalyzing = false;
  bool get _busy => _saving || _reanalyzing;
  bool _saved = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _result = widget.loadResult(_analysisId);
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _saved = false;
      _error = null;
    });
    try {
      final note = _note.text.trim();
      await widget.save(_analysisId, _decision, note);
      if (mounted) {
        setState(() {
          _note.text = note;
          _candidate = {..._candidate, 'decision': _decision, 'note': note};
          _saved = true;
        });
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on TimeoutException {
      if (mounted) setState(() => _error = 'Сервер не ответил вовремя.');
    } on Exception {
      if (mounted) setState(() => _error = 'Не удалось сохранить решение.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _replaceResume() async {
    if (_decision != _candidate['decision'] ||
        _note.text.trim() != _candidate['note']) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Есть несохранённое решение'),
          content: const Text(
            'Чтобы добавить эти правки в историю, сначала сохраните решение.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Вернуться'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Продолжить без правок'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }

    setState(() {
      _reanalyzing = true;
      _error = null;
    });
    try {
      final response = await widget.reanalyze!(_analysisId);
      if (!mounted || response == null) return;
      setState(() {
        _candidate = response['candidate'] as Map<String, dynamic>;
        _result = Future.value(response['result'] as Map<String, dynamic>);
        _decision = _candidate['decision'] as String;
        _note.text = _candidate['note'] as String;
        _saved = false;
        if (_history != null) _history = widget.loadHistory(_analysisId);
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on TimeoutException {
      if (mounted) {
        setState(
          () => _error = 'Сервер не ответил вовремя. Проверьте карточку в списке кандидатов.',
        );
      }
    } on Exception {
      if (mounted) setState(() => _error = 'Не удалось повторить анализ.');
    } finally {
      if (mounted) setState(() => _reanalyzing = false);
    }
  }

  Widget _analysisHistory() {
    return ExpansionTile(
      title: const Text('История анализов'),
      onExpansionChanged: (expanded) {
        if (expanded && _history == null) {
          setState(() {
            _history = widget.loadHistory(_analysisId);
          });
        }
      },
      children: [
        if (_history != null)
          FutureBuilder(
            future: _history,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              if (snapshot.hasError) {
                return TextButton(
                  onPressed: () => setState(() {
                    _history = widget.loadHistory(_analysisId);
                  }),
                  child: const Text('Повторить загрузку истории'),
                );
              }
              final versions = snapshot.data!;
              if (versions.length < 2) {
                return const ListTile(
                  title: Text('Предыдущих анализов пока нет.'),
                );
              }
              return Column(
                children: [
                  for (final (index, item) in versions.indexed)
                    if (item['analysis_id'] != _analysisId)
                      ListTile(
                        title: Text(
                          'Анализ ${versions.length - index} · ${item['score_percent']}%',
                        ),
                        subtitle: Text(item['decision'] as String),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _busy ? null : () => _openArchivedAnalysis(item),
                      ),
                ],
              );
            },
          ),
      ],
    );
  }

  Future<void> _openArchivedAnalysis(Map<String, dynamic> item) async {
    final result = widget.loadResult(item['analysis_id'] as String);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Предыдущий анализ'),
        content: SizedBox(
          width: 580,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Решение HR: ${item['decision']}'),
                if (item['note'] case final String note when note.isNotEmpty)
                  SelectableText(note),
                FutureBuilder(
                  future: result,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Text(
                        'Не удалось открыть предыдущий анализ.',
                      );
                    }
                    if (!snapshot.hasData)
                      return const LinearProgressIndicator();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        widget.resultBuilder(snapshot.data!),
                        if (snapshot.data!['resume_text']
                            case final String text)
                          ExpansionTile(
                            title: const Text('Текст резюме'),
                            children: [SelectableText(text)],
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                child: WorkspaceHeading(title: _candidateName(_candidate)),
              ),
              Expanded(
                child: FutureBuilder(
                  future: _result,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return Center(
                        child: TextButton(
                          onPressed: () => setState(() {
                            _result = widget.loadResult(_analysisId);
                          }),
                          child: const Text(
                            'Не удалось открыть анализ. Повторить',
                          ),
                        ),
                      );
                    }
                    final result = snapshot.data!;
                    return ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        Text(_statuses[_candidate['status']]!),
                        if (widget.reanalyze != null) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _replaceResume,
                              icon: const Icon(Icons.upload_file_outlined),
                              label: Text(
                                _reanalyzing
                                    ? 'Анализируем новое резюме…'
                                    : 'Загрузить новое резюме',
                              ),
                            ),
                          ),
                          if (_reanalyzing) const LinearProgressIndicator(),
                          _analysisHistory(),
                        ],
                        DropdownButton<String>(
                          value: _decision,
                          items: [
                            for (final item in _decisions)
                              DropdownMenuItem(value: item, child: Text(item)),
                          ],
                          onChanged: _busy
                              ? null
                              : (value) => setState(() {
                                  _decision = value!;
                                  _saved = false;
                                  _error = null;
                                }),
                        ),
                        TextField(
                          controller: _note,
                          readOnly: _busy,
                          onChanged: (_) {
                            if (_saved || _error != null) {
                              setState(() {
                                _saved = false;
                                _error = null;
                              });
                            }
                          },
                          maxLength: 3000,
                          minLines: 2,
                          maxLines: 5,
                          decoration: const InputDecoration(
                            labelText: 'Комментарий HR',
                          ),
                        ),
                        if (_error case final error?) Text(error),
                        if (_saved) const Text('Решение сохранено'),
                        FilledButton(
                          onPressed: _busy ? null : _save,
                          child: const Text('Сохранить решение'),
                        ),
                        widget.resultBuilder(result),
                        for (final section in {
                          'matches': 'Совпадения',
                          'gaps': 'Пробелы',
                          'questions': 'Вопросы',
                        }.entries)
                          if (result[section.key] case final List items
                              when items.isNotEmpty)
                            ExpansionTile(
                              title: Text(section.value),
                              children: [
                                for (final item in items)
                                  ListTile(title: Text(item as String)),
                              ],
                            ),
                        if (result['summary'] case final String summary)
                          ListTile(
                            title: const Text('Вывод анализа'),
                            subtitle: Text(summary),
                          ),
                        if (result['resume_text'] case final String resume)
                          ExpansionTile(
                            title: const Text('Текст резюме'),
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(16),
                                child: SelectableText(resume),
                              ),
                            ],
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
