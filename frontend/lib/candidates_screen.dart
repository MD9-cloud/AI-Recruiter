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
    this.client,
  });

  final String apiBase;
  final String token;
  final int jobId;
  final String jobTitle;
  final Widget Function(Map<String, dynamic>) resultBuilder;
  final http.Client? client;

  @override
  State<CandidatesScreen> createState() => _CandidatesScreenState();
}

class _CandidatesScreenState extends State<CandidatesScreen> {
  late final _client = widget.client ?? http.Client();
  late Future<List<Map<String, dynamic>>> _candidates;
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

  Future<void> _open(Map<String, dynamic> candidate) async {
    final id = candidate['analysis_id'] as String;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _CandidateDetails(
          candidate: candidate,
          loadResult: () async =>
              await _request('hr/analyses/$id') as Map<String, dynamic>,
          resultBuilder: widget.resultBuilder,
          save: (decision, note) async {
            final saved = await _request(
              '$_path/$id/decision',
              update: {'decision': decision, 'note': note},
            );
            if (saved is! Map ||
                saved['decision'] != decision ||
                saved['note'] != note) {
              throw const FormatException('Сервер не подтвердил сохранение.');
            }
            if (!mounted) return;
            setState(() {
              _candidates = _candidates.then(
                (rows) => [
                  for (final row in rows)
                    if (row['analysis_id'] == id)
                      {...row, 'decision': decision, 'note': note}
                    else
                      row,
                ],
              );
            });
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
                title: 'Кандидаты',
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
                        onPressed: () => setState(() => _candidates = _load()),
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
                                (_status == null || row['status'] == _status),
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
                      Wrap(
                        spacing: 16,
                        children: [
                          DropdownButton<String>(
                            value: _status ?? '',
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text('Все статусы'),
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
                                child: Text('Все решения'),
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
                      if (rows.isEmpty)
                        Text(
                          all.isEmpty
                              ? 'По этой вакансии пока нет анализов.'
                              : 'По фильтрам ничего не найдено.',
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
        trailing: Text(
          '$percent%',
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: accent, fontWeight: FontWeight.w700),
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
    required this.resultBuilder,
    required this.save,
  });

  final Map<String, dynamic> candidate;
  final Future<Map<String, dynamic>> Function() loadResult;
  final Widget Function(Map<String, dynamic>) resultBuilder;
  final Future<void> Function(String decision, String note) save;

  @override
  State<_CandidateDetails> createState() => _CandidateDetailsState();
}

class _CandidateDetailsState extends State<_CandidateDetails> {
  late Future<Map<String, dynamic>> _result;
  late final _note = TextEditingController(
    text: widget.candidate['note'] as String,
  );
  late String _decision = widget.candidate['decision'] as String;
  bool _saving = false;
  bool _saved = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _result = widget.loadResult();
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
      await widget.save(_decision, note);
      if (mounted) {
        setState(() {
          _note.text = note;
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

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
              child: WorkspaceHeading(title: _candidateName(widget.candidate)),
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
                        onPressed: () =>
                            setState(() => _result = widget.loadResult()),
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
                      Text(_statuses[widget.candidate['status']]!),
                      DropdownButton<String>(
                        value: _decision,
                        items: [
                          for (final item in _decisions)
                            DropdownMenuItem(value: item, child: Text(item)),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => setState(() {
                                _decision = value!;
                                _saved = false;
                                _error = null;
                              }),
                      ),
                      TextField(
                        controller: _note,
                        readOnly: _saving,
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
                        onPressed: _saving ? null : _save,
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
  );
}
