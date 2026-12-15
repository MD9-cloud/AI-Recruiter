// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter

import 'dart:async';
import 'dart:convert';
import 'dart:html' as web;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'vacancy_draft_screen.dart';
import 'workspace_heading.dart';

class JobsScreen extends StatefulWidget {
  const JobsScreen({super.key, required this.apiBase, required this.token});

  final String apiBase;
  final String token;

  @override
  State<JobsScreen> createState() => _JobsScreenState();
}

class _JobsScreenState extends State<JobsScreen> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _client = http.Client();
  List<Map<String, dynamic>> _jobs = [];
  final _editor = GlobalKey();
  Map<String, dynamic>? _selected;
  List<Map<String, dynamic>> _criteria = [];
  bool _dirty = false;
  String? _error;
  bool _busy = false;

  Map<String, String> get _auth => {'Authorization': 'Bearer ${widget.token}'};
  Uri _url(String path) => Uri.parse('${widget.apiBase}/api/$path');

  @override
  void initState() {
    super.initState();
    _run(_reload);
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) setState(() => _error = 'Не удалось связаться с сервером.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  dynamic _decode(int status, String body) {
    final data = jsonDecode(body);
    if (status == 200) return data;
    if (status == 401) {
      throw const FormatException('Сеанс истёк. Войдите снова.');
    }
    final detail = data is Map ? data['detail'] : null;
    throw FormatException(
      detail is String ? detail : 'Проверьте введённые данные.',
    );
  }

  Future<void> _reload() async {
    final response = await _client
        .get(_url('jobs'), headers: _auth)
        .timeout(const Duration(seconds: 15));
    final jobs = (_decode(
      response.statusCode,
      utf8.decode(response.bodyBytes),
    ) as List).cast<Map<String, dynamic>>();
    if (mounted) setState(() => _jobs = jobs);
  }

  Future<void> _openDraft() async {
    final savedId = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => VacancyDraftScreen(
          apiBase: widget.apiBase,
          token: widget.token,
          client: _client,
          downloadDocx: _downloadDocx,
          importDocx: () => _pickVacancyFile('.docx'),
        ),
      ),
    );
    if (!mounted) return;
    await _run(() async {
      await _reload();
      if (!mounted || savedId == null) return;
      final job = _jobs.where((job) => job['id'] == savedId).firstOrNull;
      if (job != null) _select(job, showEditor: true);
    });
  }

  void _downloadDocx(String filename, Uint8List bytes) {
    final url = web.Url.createObjectUrlFromBlob(
      web.Blob([bytes], vacancyDocxMime),
    );
    final link = web.AnchorElement(href: url)
      ..download = filename
      ..style.display = 'none';
    web.document.body?.append(link);
    try {
      link.click();
    } finally {
      link.remove();
      Timer(const Duration(seconds: 5), () => web.Url.revokeObjectUrl(url));
    }
  }

  void _select(Map<String, dynamic>? job, {bool showEditor = false}) {
    setState(() {
      _selected = job;
      _dirty = false;
      _criteria = (job?['criteria'] as List? ?? [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      _title.text = (job?['title'] as String?) ?? '';
      _body.text = (job?['body'] as String?) ?? '';
      _error = null;
    });
    if (showEditor) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_editor.currentContext case final context?) {
          Scrollable.ensureVisible(
            context,
            duration: const Duration(milliseconds: 220),
          );
        }
      });
    }
  }

  Future<void> _save() => _run(() async {
    final title = _title.text.trim();
    final body = _body.text.trim();
    if (title.isEmpty || body.isEmpty) {
      throw const FormatException('Введите название и описание вакансии.');
    }
    final selected = _selected;
    final data = jsonEncode({
      'title': title,
      'body': body,
      'criteria': _criteria,
      'sources': selected?['sources'] ?? [],
    });
    final headers = {..._auth, 'Content-Type': 'application/json'};
    final response =
        await (selected == null
                ? _client.post(_url('jobs'), headers: headers, body: data)
                : _client.put(
                    _url("jobs/${selected['id']}"),
                    headers: headers,
                    body: data,
                  ))
            .timeout(const Duration(seconds: 15));
    final result = _decode(
      response.statusCode,
      utf8.decode(response.bodyBytes),
    );
    final id = selected?['id'] ?? result['id'];
    await _reload();
    if (mounted) _select(_jobs.firstWhere((job) => job['id'] == id));
  });

  Future<({String title, String body})?> _pickVacancyFile(
    String accepted,
  ) async {
    final picker = web.FileUploadInputElement()..accept = accepted;
    final picked = Future.any([
      picker.onChange.first,
      picker.on['cancel'].first,
    ]);
    picker.click();
    await picked;
    final files = picker.files;
    if (!mounted || files == null || files.isEmpty) return null;
    final file = files.single;
    if (file.size > 10 * 1024 * 1024) {
      throw const FormatException('Файл превышает 10 МБ.');
    }
    final form = web.FormData()..appendBlob('file', file, file.name);
    final request = web.HttpRequest()..open('POST', _url('extract').toString());
    request.setRequestHeader('Authorization', _auth['Authorization']!);
    final finished = Future.any([
      request.onLoad.first,
      request.onError.first.then(
        (_) => throw const FormatException('Сервер недоступен.'),
      ),
    ]);
    request.send(form);
    await finished.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        request.abort();
        throw const FormatException('Сервер не успел прочитать файл.');
      },
    );
    final result = _decode(request.status ?? 0, request.responseText ?? '');
    final title = file.name
        .replaceFirst(RegExp(r'\.[^.]+$'), '')
        .replaceFirst('Вакансия — ', '');
    return (
      title: String.fromCharCodes(title.runes.take(200)),
      body: result['body'] as String,
    );
  }

  Future<void> _upload() => _run(() async {
    final imported = await _pickVacancyFile('.pdf,.docx,.txt');
    if (!mounted || imported == null) return;
    setState(() {
      _body.text = imported.body;
      _dirty = true;
    });
  });

  Future<void> _deleteJob(Map<String, dynamic> job) async {
    final confirmed = await confirmWorkspaceDeletion(
      context,
      title: 'Удалить вакансию «${job['title']}»?',
      detail: 'Кандидаты и результаты анализа по этой вакансии будут удалены.',
    );
    if (!mounted || !confirmed || _busy) return;
    await _run(() async {
      final response = await _client
          .delete(_url("jobs/${job['id']}"), headers: _auth)
          .timeout(const Duration(seconds: 15));
      _decode(response.statusCode, utf8.decode(response.bodyBytes));
      if (!mounted) return;
      if (_selected?['id'] == job['id']) _select(null);
      await _reload();
    });
  }

  Future<void> _suggestCriteria() async {
    final body = _body.text.trim();
    if (body.isEmpty) {
      setState(() => _error = 'Введите описание вакансии.');
      return;
    }
    if (_criteria.isNotEmpty) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Заменить текущий список критериев?'),
          content: const Text(
            'Предложения ИИ заменят список в редакторе. Изменения вступят в силу после сохранения вакансии.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Предложить'),
            ),
          ],
        ),
      );
      if (!mounted || replace != true) return;
    }
    await _run(() async {
      final response = await _client
          .post(
            _url('hr/job-criteria'),
            headers: {..._auth, 'Content-Type': 'application/json'},
            body: jsonEncode({'body': body}),
          )
          .timeout(const Duration(seconds: 135));
      final suggestions = (_decode(
        response.statusCode,
        utf8.decode(response.bodyBytes),
      ) as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        _criteria = suggestions;
        _dirty = true;
      });
    });
  }

  Future<void> _editCriterion([int? index]) async {
    final row = index == null ? null : _criteria[index];
    var text = row?['text'] as String? ?? '';
    var required = row?['required'] as bool? ?? true;
    var weight = row?['weight'] as int? ?? 2;
    final edited = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Критерий вакансии'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: text,
                maxLength: 500,
                decoration: const InputDecoration(labelText: 'Требование'),
                onChanged: (value) => update(() => text = value),
              ),
              CheckboxListTile(
                title: const Text('Обязательное требование'),
                value: required,
                onChanged: (value) => update(() {
                  required = value ?? false;
                  if (row == null) weight = required ? 2 : 1;
                }),
              ),
              DropdownButton<int>(
                value: weight,
                items: [
                  for (var value = 1; value <= 5; value++)
                    DropdownMenuItem(
                      value: value,
                      child: Text('Важность: $value из 5'),
                    ),
                ],
                onChanged: (value) => update(() => weight = value!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, {
                      'text': text.trim(),
                      'required': required,
                      'weight': weight,
                    }),
              child: const Text('Готово'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || edited == null) return;
    setState(() {
      if (index == null) {
        _criteria.add(edited);
      } else {
        _criteria[index] = edited;
      }
      _dirty = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const WorkspaceHeading(title: 'Вакансии'),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _select(null, showEditor: true),
                    icon: const Icon(Icons.add),
                    label: const Text('Новая вакансия'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _openDraft,
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: const Text('Вакансия из базы знаний'),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (_busy) const LinearProgressIndicator(),
              Text(
                'Сохранённые вакансии',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (_jobs.isEmpty && !_busy) const Text('Вакансий пока нет.'),
              if (_jobs.isNotEmpty) const SizedBox(height: 12),
              for (final job in _jobs)
                Card.outlined(
                  margin: const EdgeInsets.only(bottom: 10),
                  color: Theme.of(context).colorScheme.surface,
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: Text(job['title'] as String),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (job['body'] as String? ?? '').replaceFirst(
                            RegExp(r'^Описание отдела\s*'),
                            '',
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          (job['criteria'] as List? ?? []).isEmpty
                              ? 'Требуется добавить требования'
                              : 'Готова к анализу',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    isThreeLine: true,
                    trailing: IconButton(
                      tooltip: 'Удалить вакансию',
                      onPressed: _busy ? null : () => _deleteJob(job),
                      icon: const Icon(Icons.delete_outline),
                    ),
                    selected: job['id'] == _selected?['id'],
                    selectedTileColor: Theme.of(context)
                        .colorScheme
                        .primaryContainer,
                    onTap: _busy ? null : () => _select(job, showEditor: true),
                  ),
                ),
              const Divider(height: 32),
              WorkflowHeading(
                key: _editor,
                title: _selected == null
                    ? 'Новая вакансия'
                    : 'Редактирование вакансии',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _title,
                onChanged: (_) => setState(() => _dirty = true),
                readOnly: _busy,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Название вакансии',
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _upload,
                  icon: const Icon(Icons.attach_file),
                  label: const Text('Импортировать описание из файла'),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _body,
                onChanged: (_) => setState(() => _dirty = true),
                readOnly: _busy,
                maxLength: 30000,
                minLines: 5,
                maxLines: 12,
                decoration: const InputDecoration(
                  labelText: 'Описание вакансии',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                'Требования к кандидату',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (_criteria.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _selected == null ? 'Сначала сохраните вакансию.' : 'Добавьте требования вручную или сгенерируйте их из описания.',
                  ),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed:
                        _busy || _selected == null || _criteria.length >= 50
                        ? null
                        : () => _editCriterion(),
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить требование вручную'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy || _selected == null
                        ? null
                        : _suggestCriteria,
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: const Text('Сгенерировать требования из описания'),
                  ),
                ],
              ),
              if (_criteria.isNotEmpty) const SizedBox(height: 8),
              for (final (index, criterion) in _criteria.indexed)
                ListTile(
                  title: Text(criterion['text'] as String),
                  subtitle: Text(
                    "${criterion['required'] == true ? 'Обязательный' : 'Желательный'}, вес ${criterion['weight']}",
                  ),
                  onTap: _busy ? null : () => _editCriterion(index),
                  trailing: IconButton(
                    tooltip: 'Удалить критерий',
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _criteria.removeAt(index);
                            _dirty = true;
                          }),
                    icon: const Icon(Icons.close),
                  ),
                ),
              const SizedBox(height: 24),
              if (_error case final error?) ...[
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 8),
              ] else if (_selected == null || _dirty || _criteria.isEmpty) ...[
                Text(
                  _criteria.isEmpty
                      ? 'Добавьте критерий, чтобы запустить анализ.'
                      : 'Сохраните вакансию, чтобы запустить анализ.',
                ),
                const SizedBox(height: 8),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (!_dirty && _selected != null && _criteria.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => Navigator.pop(context, _selected),
                      icon: const Icon(Icons.arrow_forward),
                      label: const Text('К анализу резюме'),
                    ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _save,
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Сохранить вакансию'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
