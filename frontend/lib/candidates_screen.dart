import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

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
  });

  final String apiBase;
  final String token;
  final int jobId;
  final String jobTitle;
  final Widget Function(Map<String, dynamic>) resultBuilder;

  @override
  State<CandidatesScreen> createState() => _CandidatesScreenState();
}

class _CandidatesScreenState extends State<CandidatesScreen> {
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

  Future<dynamic> _request(String path, {Map<String, dynamic>? update}) async {
    final url = Uri.parse('${widget.apiBase}/api/$path');
    final headers = {'Authorization': 'Bearer ${widget.token}'};
    final response =
        await (update == null
                ? http.get(url, headers: headers)
                : http.put(
                    url,
                    headers: {...headers, 'Content-Type': 'application/json'},
                    body: jsonEncode(update),
                  ))
            .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw const FormatException('Не удалось выполнить запрос к серверу.');
    }
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<List<Map<String, dynamic>>> _load() async =>
      (await _request(_path) as List).cast<Map<String, dynamic>>();

  Future<void> _open(Map<String, dynamic> candidate) async {
    final id = candidate['analysis_id'] as String;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _CandidateDetails(
          candidate: candidate,
          loadResult: () async =>
              await _request('hr/analyses/$id') as Map<String, dynamic>,
          resultBuilder: widget.resultBuilder,
          save: (decision, note) async {
            await _request(
              '$_path/$id/decision',
              update: {'decision': decision, 'note': note},
            );
          },
        ),
      ),
    );
    if (mounted && changed == true) setState(() => _candidates = _load());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Кандидаты · ${widget.jobTitle}')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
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
                  child: const Text('Не удалось загрузить список. Повторить'),
                ),
              );
            }
            final all = snapshot.data!;
            final rows =
                all
                    .where(
                      (row) =>
                          (_decision == null || row['decision'] == _decision) &&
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
                      onChanged: (value) =>
                          setState(() => _status = value == '' ? null : value),
                    ),
                    DropdownButton<String>(
                      value: _decision ?? '',
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('Все решения'),
                        ),
                        for (final item in _decisions)
                          DropdownMenuItem(value: item, child: Text(item)),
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
                for (final row in rows)
                  ListTile(
                    title: Text(_candidateName(row)),
                    subtitle: Text(
                      "${_statuses[row['status']]} · ${row['decision']}\n"
                      "Не подтверждено обязательных: ${row['missing_required'] ?? 0}",
                    ),
                    trailing: Text("${row['score_percent']}%"),
                    onTap: () => _open(row),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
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
      _error = null;
    });
    try {
      await widget.save(_decision, _note.text.trim());
      if (mounted) Navigator.pop(context, true);
    } on Exception {
      if (mounted) setState(() => _error = 'Не удалось сохранить решение.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_candidateName(widget.candidate))),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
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
                  child: const Text('Не удалось открыть анализ. Повторить'),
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
                      : (value) => setState(() => _decision = value!),
                ),
                TextField(
                  controller: _note,
                  readOnly: _saving,
                  maxLength: 3000,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Комментарий HR',
                  ),
                ),
                if (_error case final error?) Text(error),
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
    ),
  );
}
