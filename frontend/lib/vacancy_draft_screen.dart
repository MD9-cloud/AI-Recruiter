import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'workspace_heading.dart';

typedef _KnowledgeEntry = ({int id, String title, String kind, String body});

const vacancyDocxMime =
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

class VacancyDraftScreen extends StatefulWidget {
  const VacancyDraftScreen({
    super.key,
    required this.apiBase,
    required this.token,
    required this.client,
    required this.downloadDocx,
    this.importDocx,
  });

  final String apiBase;
  final String token;
  final http.Client client;
  final void Function(String filename, Uint8List bytes) downloadDocx;
  final Future<({String title, String body})?> Function()? importDocx;

  @override
  State<VacancyDraftScreen> createState() => _VacancyDraftScreenState();
}

class _VacancyDraftScreenState extends State<VacancyDraftScreen> {
  final _form = GlobalKey<FormState>();
  final _draftSection = GlobalKey();
  final _role = TextEditingController();
  final _level = TextEditingController();
  final _extra = TextEditingController();
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _selectedEntryIds = <int>{};
  late Future<List<_KnowledgeEntry>> _knowledge;
  List<Map<String, int>> _sources = [];
  int? _savedJobId;
  bool _generating = false;
  bool _saving = false;
  bool _downloading = false;
  bool _importing = false;
  bool _hasDraft = false;
  bool _edited = false;
  bool _saved = false;
  String? _error;
  String? _draftError;

  bool get _busy => _generating || _saving || _downloading || _importing;

  @override
  void initState() {
    super.initState();
    _knowledge = _loadKnowledge();
  }

  @override
  void dispose() {
    _role.dispose();
    _level.dispose();
    _extra.dispose();
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Map<String, String> get _auth => {'Authorization': 'Bearer ${widget.token}'};
  Map<String, String> get _jsonHeaders => {
    ..._auth,
    'Content-Type': 'application/json',
  };

  Uri _url(String path) => Uri.parse('${widget.apiBase}/api/$path');

  dynamic _decode(http.Response response, String failure) {
    if (response.statusCode == 401) {
      throw const FormatException('Сеанс истёк. Войдите снова.');
    }
    dynamic data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw FormatException(failure);
    }
    if (response.statusCode != 200) {
      final detail = data is Map ? data['detail'] : null;
      throw FormatException(detail is String ? detail : failure);
    }
    return data;
  }

  Future<List<_KnowledgeEntry>> _loadKnowledge() async {
    final response = await widget.client
        .get(_url('knowledge'), headers: _auth)
        .timeout(const Duration(seconds: 15));
    const failure = 'Не удалось загрузить базу знаний.';
    final data = _decode(response, failure);
    if (data is! List) throw const FormatException(failure);
    final entries = <_KnowledgeEntry>[];
    for (final entry in data) {
      if (entry case {
        'id': final int id,
        'title': final String title,
        'kind': final String kind,
        'body': final String body,
      }) {
        entries.add((id: id, title: title, kind: kind, body: body));
      } else {
        throw const FormatException(failure);
      }
    }
    return entries;
  }

  Future<void> _generate() async {
    if (_busy || !_form.currentState!.validate()) return;
    final selectedIds = _selectedEntryIds.toList();
    if (selectedIds.isEmpty) {
      setState(() => _error = 'Выберите хотя бы одну запись из базы знаний.');
      return;
    }
    if (_edited) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Заменить отредактированный черновик?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Создать заново'),
            ),
          ],
        ),
      );
      if (!mounted || replace != true || _busy) return;
    }

    setState(() {
      _generating = true;
      _error = null;
      _draftError = null;
    });
    try {
      final response = await widget.client
          .post(
            _url('generate'),
            headers: _jsonHeaders,
            body: jsonEncode({
              'role': _role.text.trim(),
              'level': _level.text.trim(),
              'extra': _extra.text.trim(),
              'ids': selectedIds,
            }),
          )
          .timeout(const Duration(seconds: 135));
      final data = _decode(response, 'Не удалось создать черновик.');
      if (data
          case {
            'title': final String title,
            'body': final String body,
            'sources': final List sources,
          }
          when title.trim().isNotEmpty && body.trim().isNotEmpty) {
        final references = <Map<String, int>>[];
        for (final source in sources) {
          if (source case {'id': final int id, 'version': final int version}) {
            references.add({'id': id, 'version': version});
          } else {
            throw const FormatException(
              'Сервер вернул неполные данные об источниках.',
            );
          }
        }
        if (!mounted) return;
        setState(() {
          _title.text = title;
          _body.text = body;
          _hasDraft = true;
          _edited = false;
          _saved = false;
          _sources = references;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_draftSection.currentContext case final context?) {
            Scrollable.ensureVisible(
              context,
              duration: const Duration(milliseconds: 220),
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            );
          }
        });
      } else {
        throw const FormatException('Сервер вернул неполный черновик.');
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on TimeoutException {
      if (mounted)
        setState(() => _error = 'Сервер долго отвечает. Попробуйте ещё раз.');
    } on Exception {
      if (mounted) setState(() => _error = 'Не удалось связаться с сервером.');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _submitDraft({required bool download}) async {
    if (_busy || !_hasDraft) return;
    final title = _title.text.trim();
    final body = _body.text.trim();
    if (title.isEmpty || body.isEmpty) {
      setState(() => _draftError = 'Заполните заголовок и описание вакансии.');
      return;
    }

    setState(() {
      _saving = !download;
      _downloading = download;
      _draftError = null;
    });
    final draft = {'title': title, 'body': body};
    try {
      if (download) {
        await _download(draft);
      } else {
        await _save(draft);
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _draftError = error.message);
    } on TimeoutException {
      if (mounted) {
        setState(
          () => _draftError = 'Сервер не ответил вовремя. Попробуйте ещё раз.',
        );
      }
    } on Exception {
      if (mounted)
        setState(() => _draftError = 'Не удалось связаться с сервером.');
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _downloading = false;
        });
      }
    }
  }

  Future<void> _save(Map<String, String> draft) async {
    const failure = 'Не удалось сохранить вакансию.';
    final id = _savedJobId;
    List<dynamic> criteria = [];
    if (id != null) {
      final response = await widget.client
          .get(_url('jobs'), headers: _auth)
          .timeout(const Duration(seconds: 15));
      final jobs = _decode(response, failure);
      if (jobs is! List) throw const FormatException(failure);
      final job = jobs
          .whereType<Map>()
          .where((job) => job['id'] == id)
          .firstOrNull;
      if (job?['criteria'] case final List savedCriteria) {
        criteria = savedCriteria;
      } else {
        throw const FormatException('Сохранённая вакансия не найдена.');
      }
    }
    final payload = jsonEncode({
      ...draft,
      'criteria': criteria,
      'sources': _sources,
    });
    final response =
        await (id == null
                ? widget.client.post(
                    _url('jobs'),
                    headers: _jsonHeaders,
                    body: payload,
                  )
                : widget.client.put(
                    _url('jobs/$id'),
                    headers: _jsonHeaders,
                    body: payload,
                  ))
            .timeout(const Duration(seconds: 15));
    final data = _decode(response, failure);
    final savedId = id ?? (data is Map ? data['id'] : null);
    if (savedId is! int) throw const FormatException(failure);
    if (!mounted) return;
    setState(() {
      _savedJobId = savedId;
      _saved = true;
      _edited = false;
    });
  }

  Future<void> _download(Map<String, String> draft) async {
    const failure = 'Не удалось скачать DOCX.';
    final response = await widget.client
        .post(_url('docx'), headers: _jsonHeaders, body: jsonEncode(draft))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) _decode(response, failure);
    final mime = response.headers['content-type']?.split(';').first.trim();
    if (mime != vacancyDocxMime || response.bodyBytes.isEmpty) {
      throw const FormatException('Сервер не вернул документ Word.');
    }
    if (!mounted) return;
    final safeTitle = draft['title']!.replaceAll(
      RegExp(r'[<>:"/\\|?*\x00-\x1f]'),
      '_',
    );
    final filename = String.fromCharCodes(safeTitle.runes.take(100)).trim();
    widget.downloadDocx('Вакансия — $filename.docx', response.bodyBytes);
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() {
      _importing = true;
      _draftError = null;
    });
    try {
      final imported = await widget.importDocx!();
      if (!mounted || imported == null) return;
      setState(() {
        _title.text = imported.title;
        _body.text = imported.body;
        _hasDraft = true;
        _edited = true;
        _saved = false;
        _savedJobId = null;
        _sources = [];
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _draftError = error.message);
    } on Exception {
      if (mounted) setState(() => _draftError = 'Не удалось прочитать DOCX.');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _editDraft(String _) {
    if (_edited && !_saved && _draftError == null) return;
    setState(() {
      _edited = true;
      _saved = false;
      _draftError = null;
    });
  }

  void _clear() {
    setState(() {
      _form.currentState?.reset();
      _role.clear();
      _level.clear();
      _extra.clear();
      _title.clear();
      _body.clear();
      _selectedEntryIds.clear();
      _savedJobId = null;
      _sources = [];
      _hasDraft = false;
      _edited = false;
      _saved = false;
      _error = null;
      _draftError = null;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: PopScope(
      canPop: !_saving,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 860;
                final inputs = _inputs(context);
                final draft = _draft(context);
                return ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    const WorkspaceHeading(
                      title: 'Черновик вакансии',
                      subtitle: 'Выберите материалы, затем проверьте и сохраните текст вакансии.',
                    ),
                    const SizedBox(height: 24),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: inputs),
                          const SizedBox(width: 20),
                          Expanded(flex: 2, child: draft),
                        ],
                      )
                    else ...[
                      inputs,
                      const SizedBox(height: 16),
                      draft,
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );

  Widget _inputs(BuildContext context) => Card.outlined(
    margin: EdgeInsets.zero,
    color: Theme.of(context).colorScheme.surface,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _role,
              readOnly: _busy,
              maxLength: 200,
              decoration: const InputDecoration(
                labelText: 'Название вакансии',
                hintText: 'Например, Backend-разработчик',
                helperText: 'Так будет называться позиция в черновике.',
                helperMaxLines: 2,
                counterText: '',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Введите должность.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _level,
              readOnly: _busy,
              maxLength: 100,
              decoration: const InputDecoration(
                labelText: 'Уровень специалиста',
                helperText:
                    'Помогает подобрать сложность задач и требования к опыту.',
                helperMaxLines: 2,
                hintText: 'Например, стажёр, Junior, Middle или Senior',
                counterText: '',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Укажите уровень.'
                  : null,
            ),
            const SizedBox(height: 20),
            const WorkflowHeading(title: 'Материалы для черновика'),
            const SizedBox(height: 6),
            FutureBuilder(
              future: _knowledge,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.hasError) {
                  final error = snapshot.error;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        error is FormatException
                            ? error.message
                            : 'Не удалось загрузить базу знаний.',
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _knowledge = _loadKnowledge();
                        }),
                        child: const Text('Повторить загрузку'),
                      ),
                    ],
                  );
                }
                final entries = snapshot.data!;
                if (entries.isEmpty) {
                  return const Text('В базе знаний пока нет записей.');
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Отметьте материалы, которые ИИ должен учесть в вакансии. '
                      'Можно выбрать несколько записей.',
                    ),
                    const SizedBox(height: 8),
                    Text('Выбрано: ${_selectedEntryIds.length}'),
                    for (final kind
                        in entries.map((entry) => entry.kind).toSet())
                      ExpansionTile(
                        key: PageStorageKey(kind),
                        initiallyExpanded: true,
                        tilePadding: EdgeInsets.zero,
                        title: Text(kind),
                        children: [
                          for (final entry in entries.where(
                            (entry) => entry.kind == kind,
                          ))
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Checkbox(
                                semanticLabel: 'Выбрать ${entry.title}',
                                value: _selectedEntryIds.contains(entry.id),
                                onChanged: _busy
                                    ? null
                                    : (selected) => setState(() {
                                        if (selected == true) {
                                          _selectedEntryIds.add(entry.id);
                                        } else {
                                          _selectedEntryIds.remove(entry.id);
                                        }
                                        _error = null;
                                      }),
                              ),
                              title: Text(entry.title),
                              subtitle: Text(
                                entry.body,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: _busy
                                  ? null
                                  : () => setState(() {
                                      if (!_selectedEntryIds.remove(entry.id)) {
                                        _selectedEntryIds.add(entry.id);
                                      }
                                      _error = null;
                                    }),
                              trailing: IconButton(
                                tooltip: 'Читать материал полностью',
                                icon: const Icon(Icons.article_outlined),
                                onPressed: () => showDialog<void>(
                                  context: context,
                                  builder: (context) => AlertDialog(
                                    title: Text(entry.title),
                                    content: SingleChildScrollView(
                                      child: SelectableText(entry.body),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(context),
                                        child: const Text('Закрыть'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _extra,
                      readOnly: _busy,
                      maxLength: 4000,
                      minLines: 2,
                      maxLines: 5,
                      decoration: const InputDecoration(
                        labelText: 'Дополнительные условия',
                        hintText: 'График, формат работы, зарплата',
                        counterText: '',
                      ),
                    ),
                    if (_error case final error?) ...[
                      const SizedBox(height: 12),
                      Text(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _busy ? null : _generate,
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: Text(
                        _generating ? 'Создаём черновик…' : 'Создать черновик',
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );

  Widget _draft(BuildContext context) => Card.outlined(
    margin: EdgeInsets.zero,
    color: Theme.of(context).colorScheme.surface,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            key: _draftSection,
            children: [
              Expanded(
                child: Text(
                  'Текст вакансии',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _busy ? null : _clear,
                child: const Text('Очистить'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (widget.importDocx != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _import,
                icon: const Icon(Icons.upload_file_outlined),
                label: const Text('Загрузить DOCX'),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_generating || _importing) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 14),
          ],
          if (_hasDraft) ...[
            TextField(
              controller: _title,
              readOnly: _busy,
              maxLength: 200,
              onChanged: _editDraft,
              decoration: const InputDecoration(
                labelText: 'Заголовок вакансии',
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _body,
              readOnly: _busy,
              minLines: 12,
              maxLines: 24,
              maxLength: 30000,
              onChanged: _editDraft,
              decoration: const InputDecoration(
                labelText: 'Описание вакансии',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 8),
            if (_saved)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Вакансия сохранена. Теперь добавьте требования и задайте их важность.',
                ),
              ),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                if (_saved)
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => Navigator.pop(context, _savedJobId),
                    child: const Text('Настроить требования'),
                  ),
                FilledButton.icon(
                  onPressed: _busy || _saved
                      ? null
                      : () => _submitDraft(download: false),
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Сохраняем…' : 'Сохранить вакансию'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _submitDraft(download: true),
                  icon: const Icon(Icons.download_outlined),
                  label: Text(_downloading ? 'Готовим файл…' : 'Скачать DOCX'),
                ),
              ],
            ),
          ] else
            Text(
              'Здесь появится черновик, который можно отредактировать.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          if (_draftError case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
  );
}
