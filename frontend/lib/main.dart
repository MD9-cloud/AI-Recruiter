// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:html' as web;
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'candidates_screen.dart';
import 'jobs_screen.dart';
import 'workspace_heading.dart';

const _apiBase = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://caretaker.tailc28aa2.ts.net',
);

const _statusLabels = {
  'confirmed': 'Подтверждено',
  'partial': 'Частично подтверждено',
  'unconfirmed': 'Не подтверждено',
};

void main() {
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xFF37634F),
    primary: const Color(0xFF285944),
    secondary: const Color(0xFF795539),
    tertiary: const Color(0xFF984E3C),
    surface: const Color(0xFFFFFBF4),
    surfaceContainerLow: const Color(0xFFF9F2E6),
    surfaceContainerHighest: const Color(0xFFEDE7DA),
    outlineVariant: const Color(0xFFD8CCBA),
  );
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: colors,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF3EEE4),
        cardTheme: CardThemeData(
          color: colors.surface,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: colors.outlineVariant),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: colors.surface,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      home: const _SignIn(),
    ),
  );
}

class _SignIn extends StatefulWidget {
  const _SignIn();

  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  String? _token;
  String? _role;
  String? _error;
  bool _busy = false;
  bool _showPassword = false;

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _login.text.trim().isEmpty || _password.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse('$_apiBase/api/login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'login': _login.text.trim(),
              'password': _password.text,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      if (response.statusCode == 401) {
        setState(() => _error = 'Проверьте логин и пароль.');
        return;
      }
      if (response.statusCode != 200) throw const FormatException();
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map ||
          data['token'] is! String ||
          !['hr', 'admin'].contains(data['role'])) {
        throw const FormatException();
      }
      setState(() {
        _token = data['token'] as String;
        _role = data['role'] as String;
        _password.clear();
      });
    } on Exception {
      if (mounted)
        setState(
          () => _error = 'Не удалось войти. Проверьте подключение к серверу.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy || _token == null) return;
    setState(() => _busy = true);
    try {
      final response = await http
          .post(
            Uri.parse('$_apiBase/api/logout'),
            headers: {'Authorization': 'Bearer $_token'},
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200 && response.statusCode != 401) {
        throw const FormatException();
      }
      if (mounted)
        setState(() {
          _token = null;
          _role = null;
          _error = null;
        });
    } on Exception {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось завершить сеанс. Повторите выход.'),
          ),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_role == 'hr')
      return RecruiterScreen(token: _token!, onLogout: _logout);
    if (_role == 'admin') {
      return _AdminScreen(
        token: _token!,
        login: _login.text.trim(),
        onLogout: _busy ? null : _logout,
      );
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 432),
              child: Card(
                margin: EdgeInsets.zero,
                color: colors.surface,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: AutofillGroup(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Icon(
                                Icons.badge_outlined,
                                color: colors.primary,
                                size: 26,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          'ИИ-Рекрутер',
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Вход в рабочий кабинет',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 24),
                        TextField(
                          controller: _login,
                          autofillHints: const [AutofillHints.username],
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Логин',
                            prefixIcon: Icon(Icons.person_outline),
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _password,
                          autofillHints: const [AutofillHints.password],
                          obscureText: !_showPassword,
                          decoration: InputDecoration(
                            labelText: 'Пароль',
                            prefixIcon: const Icon(Icons.lock_outline),
                            suffixIcon: IconButton(
                              tooltip: _showPassword
                                  ? 'Скрыть пароль'
                                  : 'Показать пароль',
                              onPressed: () => setState(
                                () => _showPassword = !_showPassword,
                              ),
                              icon: Icon(
                                _showPassword
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                            ),
                          ),
                          onSubmitted: (_) => _submit(),
                        ),
                        if (_error case final error?) ...[
                          const SizedBox(height: 12),
                          Text(error, style: TextStyle(color: colors.error)),
                        ],
                        const SizedBox(height: 24),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _busy ? null : _submit,
                          child: Text(_busy ? 'Вход…' : 'Войти'),
                        ),
                        if (_busy) ...[
                          const SizedBox(height: 12),
                          const LinearProgressIndicator(),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AdminScreen extends StatefulWidget {
  const _AdminScreen({
    required this.token,
    required this.login,
    required this.onLogout,
  });

  final String token;
  final String login;
  final VoidCallback? onLogout;

  @override
  State<_AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<_AdminScreen> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _search = TextEditingController();
  List<Map<String, dynamic>> _records = [];
  String _role = 'hr';
  String? _error;
  bool _busy = false;
  bool _showPassword = false;
  bool _knowledge = false;

  String get _resource => _knowledge ? 'knowledge' : 'users';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? data,
  }) async {
    final request = http.Request(method, Uri.parse('$_apiBase/api/$path'))
      ..headers['Authorization'] = 'Bearer ${widget.token}';
    if (data != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(data);
    }
    final client = http.Client();
    try {
      final response = await (() async {
        return http.Response.fromStream(await client.send(request));
      })().timeout(const Duration(seconds: 15));
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (response.statusCode != 200) {
        final detail = body is Map ? body['detail'] : null;
        throw FormatException(
          detail is String ? detail : 'Проверьте введённые данные.',
        );
      }
      return body;
    } finally {
      client.close();
    }
  }

  Future<void> _refresh({
    Future<void> Function()? action,
    String? success,
  }) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      if (action != null) {
        await action();
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(success!)));
      }
      final data = (await _request('GET', _resource) as List)
          .cast<Map<String, dynamic>>();
      if (mounted) setState(() => _records = data);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted)
        setState(
          () => _error = 'Не удалось получить ответ сервера. Повторите.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _createUser() {
    final login = _login.text.trim();
    final password = _password.text;
    if (login.isEmpty || password.isEmpty) {
      setState(() => _error = 'Введите логин и пароль.');
      return;
    }
    _refresh(
      success: 'Пользователь добавлен',
      action: () async {
        await _request(
          'POST',
          'users',
          data: {'login': login, 'password': password, 'role': _role},
        );
        if (!mounted) return;
        _login.clear();
        _password.clear();
        setState(() {
          _showPassword = false;
          _role = 'hr';
        });
      },
    );
  }

  Future<void> _remove(Map<String, dynamic> record) async {
    final knowledge = _knowledge;
    final path = '$_resource/${record['id']}';
    final name = record[knowledge ? 'title' : 'login'];
    final confirmed = await confirmWorkspaceDeletion(
      context,
      title: 'Удалить «$name»?',
      detail: knowledge
          ? 'Эта запись исчезнет из списка материалов для новых черновиков.'
          : 'Учётная запись и связанные с ней рабочие данные будут удалены.',
    );
    if (!mounted || !confirmed) return;
    await _refresh(
      success: knowledge ? 'Запись удалена' : 'Пользователь удалён',
      action: () async {
        await _request('DELETE', path);
      },
    );
  }

  Future<void> _editKnowledge([Map<String, dynamic>? record]) async {
    final key = GlobalKey<FormState>();
    var title = record?['title'] as String? ?? '';
    var body = record?['body'] as String? ?? '';
    const kinds = ['Описание отдела', 'Обязанности', 'Условия работы'];
    final previousKind = record?['kind'];
    var kind = kinds.contains(previousKind)
        ? previousKind as String
        : kinds.first;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          record == null ? 'Добавить материал' : 'Редактировать материал',
        ),
        content: SizedBox(
          width: 460,
          child: Form(
            key: key,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: kind,
                    decoration: const InputDecoration(
                      labelText: 'Тип материала',
                    ),
                    items: [
                      for (final item in kinds)
                        DropdownMenuItem(value: item, child: Text(item)),
                    ],
                    onChanged: (value) => kind = value ?? kind,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: title,
                    maxLength: 200,
                    decoration: const InputDecoration(labelText: 'Название'),
                    onChanged: (value) => title = value.trim(),
                    validator: (value) =>
                        title.trim().isEmpty ? 'Введите название.' : null,
                  ),
                  const SizedBox(height: 4),
                  TextFormField(
                    initialValue: body,
                    minLines: 3,
                    maxLines: 7,
                    maxLength: 10000,
                    decoration: const InputDecoration(
                      labelText: 'Текст материала',
                      helperText:
                          'Требования к кандидату добавляются в вакансии.',
                      helperMaxLines: 2,
                    ),
                    onChanged: (value) => body = value.trim(),
                    validator: (value) =>
                        body.trim().isEmpty ? 'Введите описание.' : null,
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (key.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    await _refresh(
      success: 'Материал сохранён',
      action: () async {
        final path = record == null ? 'knowledge' : 'knowledge/${record['id']}';
        await _request(
          record == null ? 'POST' : 'PUT',
          path,
          data: {'title': title, 'kind': kind, 'body': body},
        );
      },
    );
  }

  Widget _userForm() => WorkspacePanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const WorkflowHeading(title: 'Новый пользователь'),
        const SizedBox(height: 16),
        TextField(
          controller: _login,
          enabled: !_busy,
          maxLength: 100,
          decoration: const InputDecoration(
            labelText: 'Логин',
            counterText: '',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          enabled: !_busy,
          obscureText: !_showPassword,
          maxLength: 256,
          onSubmitted: (_) => _createUser(),
          decoration: InputDecoration(
            labelText: 'Пароль',
            counterText: '',
            suffixIcon: IconButton(
              tooltip: _showPassword ? 'Скрыть пароль' : 'Показать пароль',
              icon: Icon(
                _showPassword ? Icons.visibility_off : Icons.visibility,
              ),
              onPressed: () => setState(() => _showPassword = !_showPassword),
            ),
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          key: ValueKey(_role),
          initialValue: _role,
          decoration: const InputDecoration(labelText: 'Роль'),
          items: const [
            DropdownMenuItem(value: 'hr', child: Text('Рекрутер')),
            DropdownMenuItem(value: 'admin', child: Text('Администратор')),
          ],
          onChanged: _busy ? null : (role) => setState(() => _role = role!),
        ),
        const SizedBox(height: 8),
        Text(
          _role == 'hr'
              ? 'Вакансии, резюме и решения по кандидатам.'
              : 'Управление пользователями и материалами базы знаний.',
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _createUser,
          icon: const Icon(Icons.person_add_alt_outlined),
          label: const Text('Добавить пользователя'),
        ),
      ],
    ),
  );

  Widget _directory() {
    final query = _search.text.trim().toLowerCase();
    final rows = _records
        .where(
          (r) => '${r[_knowledge ? 'title' : 'login']} ${r['kind'] ?? ''}'
              .toLowerCase()
              .contains(query),
        )
        .toList();
    return WorkspacePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WorkflowHeading(
            title: _knowledge ? 'Материалы для черновиков' : 'Пользователи',
            detail: 'Показано ${rows.length} из ${_records.length}',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: _knowledge
                  ? 'Поиск по названию или типу'
                  : 'Поиск по логину',
              prefixIcon: const Icon(Icons.search),
            ),
          ),
          if (_knowledge) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _busy ? null : () => _editKnowledge(),
                icon: const Icon(Icons.add),
                label: const Text('Добавить материал'),
              ),
            ),
          ],
          if (_busy) const LinearProgressIndicator(),
          if (rows.isEmpty && !_busy)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                query.isEmpty
                    ? 'Список пока пуст.'
                    : 'По этому запросу ничего не найдено.',
              ),
            ),
          for (final record in rows)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(record[_knowledge ? 'title' : 'login'] as String),
              subtitle: Text(
                _knowledge
                    ? '${record['kind']} · ${record['body']}'
                    : record['login'] == widget.login
                    ? 'Администратор · вы'
                    : record['role'] == 'hr'
                    ? 'Рекрутер'
                    : 'Администратор',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              leading: Icon(
                _knowledge
                    ? Icons.article_outlined
                    : record['role'] == 'hr'
                    ? Icons.person_outline
                    : Icons.admin_panel_settings_outlined,
              ),
              onTap: _knowledge && !_busy ? () => _editKnowledge(record) : null,
              trailing: PopupMenuButton<String>(
                tooltip: 'Действия',
                enabled:
                    !_busy && (_knowledge || record['login'] != widget.login),
                onSelected: (action) {
                  if (action == 'edit') {
                    _editKnowledge(record);
                  } else {
                    _remove(record);
                  }
                },
                itemBuilder: (_) => [
                  if (_knowledge)
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text('Редактировать'),
                    ),
                  const PopupMenuItem(value: 'delete', child: Text('Удалить')),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              WorkspacePanel(
                child: Row(
                  children: [
                    const Expanded(
                      child: WorkflowHeading(
                        title: 'Кабинет администратора',
                        detail: 'Учётные записи и база знаний',
                      ),
                    ),
                    IconButton(
                      tooltip: 'Обновить список',
                      onPressed: _busy ? null : () => _refresh(),
                      icon: const Icon(Icons.refresh),
                    ),
                    TextButton(
                      onPressed: widget.onLogout,
                      child: const Text('Выйти'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Пользователи')),
                    ButtonSegment(value: true, label: Text('База знаний')),
                  ],
                  selected: {_knowledge},
                  onSelectionChanged: _busy
                      ? null
                      : (value) {
                          setState(() {
                            _knowledge = value.single;
                            _records = [];
                            _search.clear();
                          });
                          _refresh();
                        },
                ),
              ),
              if (_error case final error?) ...[
                const SizedBox(height: 12),
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  if (_knowledge) return _directory();
                  if (constraints.maxWidth >= 740) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 350, child: _userForm()),
                        const SizedBox(width: 16),
                        Expanded(child: _directory()),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      _userForm(),
                      const SizedBox(height: 16),
                      _directory(),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class RecruiterScreen extends StatefulWidget {
  const RecruiterScreen({super.key, required this.token, this.onLogout});

  final String token;
  final VoidCallback? onLogout;

  @override
  State<RecruiterScreen> createState() => _RecruiterScreenState();
}

class _RecruiterScreenState extends State<RecruiterScreen> {
  Map<String, dynamic>? _selectedJob;
  final _resume = TextEditingController();
  web.File? _previewFile;
  List<web.File> _selectedResumeFiles = const [];
  final _resumeDrafts = <web.File, String>{};
  final _batchResults = <web.File, ({String label, String? analysisId})>{};
  Map<String, dynamic>? _serverBatch;
  Timer? _batchPoll;
  int _batchWatch = 0;
  String? _batchSubmissionId;
  String? _batchStatusError;
  late Future<List<Map<String, dynamic>>> _jobs;
  final _id = TextEditingController();
  final _client = http.Client();
  Map<String, String> get _auth => {'Authorization': 'Bearer ${widget.token}'};

  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _result;

  Future<List<Map<String, dynamic>>>? _history;

  @override
  void initState() {
    super.initState();
    _history = _loadHistory();
    _jobs = _loadJobs();
  }

  Future<List<Map<String, dynamic>>> _loadJobs() async {
    final response = await _client
        .get(Uri.parse('$_apiBase/api/jobs'), headers: _auth)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw const FormatException('Не удалось загрузить вакансии.');
    }
    return (jsonDecode(utf8.decode(response.bodyBytes)) as List)
        .cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> _loadHistory() async {
    final url = Uri.parse('$_apiBase/api/hr/analyses');
    final response = await _client
        .get(url, headers: _auth)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw const FormatException('History unavailable');
    }
    final body = jsonDecode(utf8.decode(response.bodyBytes)) as List;
    return body.cast<Map<String, dynamic>>();
  }

  @override
  void dispose() {
    _batchPoll?.cancel();
    _client.close();
    _resume.dispose();
    _id.dispose();
    super.dispose();
  }

  Future<http.Response> _createAnalysis(Object? jobId, String resume) => _client
      .post(
        Uri.parse('$_apiBase/api/hr/jobs/$jobId/analyses'),
        headers: {..._auth, 'Content-Type': 'application/json'},
        body: jsonEncode({'resume_text': resume, 'consent': true}),
      )
      .timeout(const Duration(seconds: 140));

  Map<String, dynamic> _readAnalysis(http.Response response, int status) {
    final body = utf8.decode(response.bodyBytes);
    if (response.statusCode != status) {
      Object? detail;
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) detail = decoded['detail'];
      } on FormatException {
        // An error response may have a non-JSON body.
      }
      throw FormatException(
        'Ошибка сервера (${response.statusCode}): '
        '${detail ?? 'подробности отсутствуют'}',
      );
    }

    final data = jsonDecode(body);
    if (data is! Map<String, dynamic> ||
        data['score_percent'] is! num ||
        data['analysis_id'] is! String ||
        data['criteria_results'] is! List) {
      throw const FormatException(
        'Сервер вернул результат в неожиданном формате.',
      );
    }
    return data;
  }

  Future<void> _request({required bool create}) async {
    final job = _selectedJob;
    final resume = _resume.text.trim();
    final id = _id.text.trim();

    if (create && (job == null || resume.isEmpty)) {
      setState(() => _error = 'Выбери вакансию и введи текст резюме.');
      return;
    }
    if (!create && id.isEmpty) {
      setState(() => _error = 'Введи ID анализа.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final endpoint = Uri.parse('$_apiBase/api/hr/analyses');
      final http.Response response;
      if (create) {
        if (!await _confirmResumeProcessing() || !mounted) return;
        response = await _createAnalysis(job!['id'], resume);
      } else {
        final url = endpoint.replace(
          pathSegments: [...endpoint.pathSegments, id],
        );
        response = await _client
            .get(url, headers: _auth)
            .timeout(const Duration(seconds: 45));
      }

      final data = _readAnalysis(response, create ? 201 : 200);

      if (!mounted) return;
      setState(() {
        _result = data;
        if (create) {
          _history = _loadHistory();
          if (_previewFile case final file?) {
            final name = data['candidate_name'] ?? 'Кандидат без имени';
            _batchResults[file] = (
              label: 'Готово · $name · ${data['score_percent']}%',
              analysisId: data['analysis_id'] as String,
            );
          }
        }
        _id.text = data['analysis_id'] as String;
      });
      unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => _OpenedAnalysisScreen(result: data),
          ),
        ),
      );
    } on TimeoutException {
      if (mounted) setState(() => _error = 'Сервер не ответил вовремя.');
    } on http.ClientException {
      if (mounted) {
        setState(
          () => _error = 'Не удалось связаться с сервером. Проверь Tailscale и ошибки в консоли Firefox (F12).',
        );
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final multipleResumes = _selectedResumeFiles.isNotEmpty;
    final batchComplete =
        multipleResumes &&
        _selectedResumeFiles.every(
          (file) => _batchResults[file]?.analysisId != null,
        );
    final selectedJob = _selectedJob;
    final canAnalyze =
        !_loading &&
        selectedJob != null &&
        (selectedJob['criteria'] as List).isNotEmpty;
    final wide = MediaQuery.sizeOf(context).width >= 820;
    final actions = <Widget>[
      if (!wide)
        Builder(
          builder: (context) => TextButton.icon(
            onPressed: () => Scaffold.of(context).openDrawer(),
            icon: const Icon(Icons.history),
            label: const Text('История'),
          ),
        ),
      OutlinedButton.icon(
        icon: const Icon(Icons.work_outline),
        onPressed: _loading
            ? null
            : () async {
                final job = await Navigator.of(context).push(
                  MaterialPageRoute<Map<String, dynamic>>(
                    builder: (_) =>
                        JobsScreen(apiBase: _apiBase, token: widget.token),
                  ),
                );
                if (!mounted) return;
                final refreshedJobs = _loadJobs();
                final previousJob = _selectedJob;
                setState(() {
                  _jobs = refreshedJobs;
                  if (job != null) {
                    _selectedJob = job;
                    _batchResults.clear();
                    _result = null;
                    _error = null;
                  }
                });
                if (job != null) {
                  if (job['id'] != previousJob?['id']) _watchLatestBatch();
                  return;
                }
                if (previousJob == null) return;
                try {
                  final jobs = await refreshedJobs;
                  if (!mounted || !identical(_selectedJob, previousJob)) {
                    return;
                  }
                  final updated = jobs
                      .where((item) => item['id'] == previousJob['id'])
                      .firstOrNull;
                  setState(() {
                    _selectedJob = updated;
                    if (updated?['version'] != previousJob['version']) {
                      _batchResults.clear();
                      _result = null;
                    }
                  });
                  if (updated == null) _watchLatestBatch();
                } on Exception {
                  // The vacancy list already shows a retry action.
                }
              },
        label: const Text('Управлять вакансиями'),
      ),
      if (_selectedJob case final job?)
        OutlinedButton.icon(
          icon: const Icon(Icons.people_outline),
          onPressed: _loading
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CandidatesScreen(
                      apiBase: _apiBase,
                      token: widget.token,
                      jobId: job['id'] as int,
                      jobTitle: job['title'] as String,
                      resultBuilder: (result) =>
                          _AnalysisResult(result: result),
                      reanalyze: (id) =>
                          _reanalyzeCandidate(job['id'] as int, id),
                    ),
                  ),
                ),
          label: const Text('Кандидаты по вакансии'),
        ),
    ];
    final form = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Анализ резюме',
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                if (widget.onLogout != null)
                  TextButton(
                    onPressed: widget.onLogout,
                    child: const Text('Выйти'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: actions),
            const SizedBox(height: 24),
            const WorkflowHeading(title: '1. Выберите вакансию'),
            const SizedBox(height: 8),
            FutureBuilder(
              future: _jobs,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: () => setState(() => _jobs = _loadJobs()),
                    child: const Text('Повторить загрузку вакансий'),
                  );
                }
                final jobs = snapshot.data!;
                if (jobs.isEmpty) {
                  return const Text(
                    'Создайте вакансию и сохраните её критерии в разделе «Управлять вакансиями».',
                  );
                }
                final selectedId = _selectedJob?['id'];
                return DropdownButton<int>(
                  isExpanded: true,
                  hint: const Text('Выберите вакансию'),
                  value: jobs.any((job) => job['id'] == selectedId)
                      ? selectedId as int?
                      : null,
                  items: [
                    for (final job in jobs)
                      DropdownMenuItem(
                        value: job['id'] as int,
                        child: Text(
                          job['title'] as String,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _loading
                      ? null
                      : (id) {
                          setState(() {
                            _selectedJob = jobs.firstWhere(
                              (job) => job['id'] == id,
                            );
                            _batchResults.clear();
                            _error = null;
                            _result = null;
                          });
                          _watchLatestBatch();
                        },
                );
              },
            ),
            const SizedBox(height: 16),
            const WorkflowHeading(
              title: '2. Добавьте резюме',
              detail: 'Загрузите до 20 файлов PDF, DOCX или TXT либо вставьте текст одного резюме.',
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _loading ? null : _uploadResume,
                icon: const Icon(Icons.attach_file),
                label: Text(
                  multipleResumes || _previewFile != null
                      ? 'Добавить PDF, DOCX или TXT'
                      : 'Загрузить PDF, DOCX или TXT',
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (multipleResumes) ...[
              for (final (index, file) in _selectedResumeFiles.indexed)
                Card.outlined(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    leading: const Icon(Icons.description_outlined),
                    title: Text(file.name),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_batchResults[file]?.label ?? 'Ожидает запуска'),
                        if (_batchResults[file]?.analysisId case final id?) ...[
                          SelectableText('ID: $id'),
                          TextButton(
                            onPressed: _loading
                                ? null
                                : () {
                                    _id.text = id;
                                    _request(create: false);
                                  },
                            child: const Text('Открыть анализ'),
                          ),
                        ],
                      ],
                    ),
                    trailing: IconButton(
                      tooltip: 'Убрать ${file.name} из списка',
                      onPressed: _loading
                          ? null
                          : () => setState(() {
                              _selectedResumeFiles.removeAt(index);
                              _resumeDrafts.remove(file);
                              _batchResults.remove(file);
                              _batchSubmissionId = null;
                              _error = null;
                            }),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                ),
              FilledButton(
                onPressed:
                    _loading || batchComplete || _isBatchActive(_serverBatch)
                    ? null
                    : () => _analyzeBatch(),
                child: Text(
                  batchComplete
                      ? 'Все резюме проанализированы'
                      : 'Анализировать все',
                ),
              ),
            ] else if (_serverBatch == null || _previewFile != null) ...[
              TextField(
                controller: _resume,
                readOnly: _loading,
                onChanged: (text) {
                  if (_previewFile case final file?) {
                    if (text.trim().isEmpty) {
                      setState(() {
                        _previewFile = null;
                        _batchResults.remove(file);
                      });
                    } else {
                      _batchResults.remove(file);
                    }
                  }
                },
                minLines: 4,
                maxLines: 8,
                decoration: const InputDecoration(
                  labelText: 'Текст резюме',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              if (_selectedJob case final job?)
                Text(
                  (job['criteria'] as List).isEmpty
                      ? 'Добавьте и сохраните критерии в разделе «Вакансии».'
                      : "Критериев для анализа: ${(job['criteria'] as List).length}",
                ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: canAnalyze ? () => _request(create: true) : null,
                child: const Text('Запустить анализ'),
              ),
            ],
            if ((_serverBatch != null &&
                    (!multipleResumes || _isBatchActive(_serverBatch))) ||
                _batchStatusError != null) ...[
              const SizedBox(height: 16),
              _batchPanel(),
            ],
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _resume,
              builder: (context, resume, _) {
                if (!multipleResumes &&
                    _serverBatch == null &&
                    _previewFile == null &&
                    resume.text.isEmpty &&
                    result == null) {
                  return const SizedBox.shrink();
                }
                return Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _loading ? null : _clearCurrentAnalysis,
                    child: const Text('Очистить текущий анализ'),
                  ),
                );
              },
            ),
            const SizedBox(height: 24),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Открыть анализ по ID'),
              children: [
                TextField(
                  controller: _id,
                  readOnly: _loading,
                  decoration: const InputDecoration(
                    labelText: 'ID анализа',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _loading ? null : () => _request(create: false),
                  child: const Text('Открыть сохранённый анализ'),
                ),
              ],
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
    return Scaffold(
      drawer: wide ? null : Drawer(child: _historyPanel(closeOnSelect: true)),
      body: Row(
        children: [
          if (wide) SizedBox(width: 284, child: _historyPanel()),
          if (wide) const VerticalDivider(width: 1),
          Expanded(child: form),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _batchItems(Map<String, dynamic>? batch) =>
      (batch?['items'] as List? ?? const []).cast<Map<String, dynamic>>();

  bool _isBatchActive(Map<String, dynamic>? batch) => _batchItems(batch)
      .any((item) => item['status'] == 'queued' || item['status'] == 'running');

  void _stopBatchWatch() {
    _batchWatch++;
    _batchPoll?.cancel();
  }

  void _watchLatestBatch() {
    _stopBatchWatch();
    setState(() {
      _serverBatch = null;
      _batchStatusError = null;
      _batchSubmissionId = null;
    });
    unawaited(_refreshBatch());
  }

  void _showBatch(Map<String, dynamic>? batch) {
    final previous = _batchItems(_serverBatch)
        .map((item) => item['analysis_id'])
        .whereType<String>()
        .toSet();
    final completed = _batchItems(batch)
        .map((item) => item['analysis_id'])
        .whereType<String>()
        .toList();
    setState(() {
      _serverBatch = batch;
      _batchStatusError = null;
      if (completed.any((id) => !previous.contains(id))) {
        _history = _loadHistory();
        if (_id.text.trim().isEmpty || previous.contains(_id.text.trim())) {
          _id.text = completed.last;
        }
      }
    });
    _batchPoll?.cancel();
    if (_isBatchActive(batch)) {
      _batchPoll = Timer(const Duration(seconds: 2), _refreshBatch);
    }
  }

  Future<void> _refreshBatch() async {
    final jobId = _selectedJob?['id'];
    if (jobId == null) return;
    final watch = ++_batchWatch;
    final id = _serverBatch?['id'];
    final path = id == null ? 'batch' : 'batches/$id';
    try {
      final response = await _client
          .get(
            Uri.parse('$_apiBase/api/hr/jobs/$jobId/$path').replace(
              queryParameters: {
                'refresh': DateTime.now().microsecondsSinceEpoch.toString(),
              },
            ),
            headers: _auth,
          )
          .timeout(const Duration(seconds: 10));
      if (!mounted || watch != _batchWatch) return;
      if (response.statusCode != 200) {
        throw const FormatException('Не удалось получить состояние очереди.');
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      _showBatch(data as Map<String, dynamic>?);
    } on Exception {
      if (!mounted || watch != _batchWatch) return;
      setState(() {
        _batchStatusError = 'Не удалось обновить статусы очереди.';
      });
      if (_isBatchActive(_serverBatch)) {
        _batchPoll = Timer(const Duration(seconds: 5), _refreshBatch);
      }
    }
  }

  Future<bool> _confirmResumeProcessing() async {
    final response = await _client
        .get(Uri.parse('$_apiBase/api/info'))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw const FormatException('Не удалось проверить режим анализа.');
    }
    final info = jsonDecode(utf8.decode(response.bodyBytes));
    if (info is! Map || info['resume_external'] is! bool) {
      throw const FormatException('Не удалось проверить режим анализа.');
    }
    if (info['resume_external'] == false) return true;
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Передача текста резюме'),
            content: const Text(
              'Для анализа сервер отправит текст резюме внешнему ИИ.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Отмена'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Продолжить'),
              ),
            ],
          ),
        ) ??
        false;
  }

  String _newBatchId() {
    final random = Random.secure();
    final hex = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<void> _analyzeBatch({bool retry = false}) async {
    final job = _selectedJob;
    if (job == null || (!retry && (job['criteria'] as List).isEmpty)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              job == null
                  ? 'Выберите вакансию вверху страницы.'
                  : 'Добавьте и сохраните критерии в разделе «Вакансии».',
            ),
          ),
        );
      return;
    }
    final files = _selectedResumeFiles
        .where((file) => _batchResults[file]?.analysisId == null)
        .toList();
    final batchId = retry
        ? _serverBatch!['id'] as String
        : _batchSubmissionId ??= _newBatchId();
    _stopBatchWatch();
    setState(() {
      _loading = true;
      _error = null;
    });
    var submitted = false;
    try {
      if (!await _confirmResumeProcessing() || !mounted) return;
      final form = web.FormData()..append('consent', 'true');
      if (!retry) {
        final drafts = <String, String>{};
        for (final (index, file) in files.indexed) {
          form.appendBlob('files', file, file.name);
          if (_resumeDrafts[file] case final text?) {
            drafts[index.toString()] = text;
          }
        }
        form.append('drafts', jsonEncode(drafts));
      }
      final data = await _postResumeForm(
        "hr/jobs/${job['id']}/batches/$batchId${retry ? '/retry' : ''}",
        form,
        const Duration(minutes: 3),
      );
      if (!mounted) return;
      if (data is! Map<String, dynamic> || data['items'] is! List) {
        throw const FormatException(
          'Сервер не подтвердил постановку в очередь.',
        );
      }
      _showBatch(data);
      submitted = true;
      if (!retry) {
        setState(() {
          _selectedResumeFiles = const [];
          _resumeDrafts.clear();
          _batchResults.clear();
          _batchSubmissionId = null;
          _result = null;
          if (_batchItems(data).every((item) => item['analysis_id'] == null)) {
            _id.clear();
          }
        });
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on TimeoutException {
      if (mounted) {
        setState(
          () => _error = 'Сервер не ответил вовремя. Можно повторить отправку.',
        );
      }
    } on http.ClientException {
      if (mounted) setState(() => _error = 'Не удалось связаться с сервером.');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        if (!submitted && _isBatchActive(_serverBatch)) {
          _batchPoll = Timer(const Duration(seconds: 2), _refreshBatch);
        }
      }
    }
  }

  Widget _batchPanel() {
    final items = _batchItems(_serverBatch);
    final done = items.where((item) => item['analysis_id'] != null).length;
    final removed = items
        .where(
          (item) => item['status'] == 'done' && item['analysis_id'] == null,
        )
        .length;
    final failed = items
        .where(
          (item) => item['status'] == 'invalid' || item['status'] == 'error',
        )
        .length;
    final summary = [
      'Готово $done из ${items.length}',
      if (failed > 0) 'Ошибок: $failed',
      if (removed > 0) 'Удалено из истории: $removed',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (items.isNotEmpty) ...[
          Text(summary, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_isBatchActive(_serverBatch)) ...[
            LinearProgressIndicator(
              value: (done + failed + removed) / items.length,
            ),
            const SizedBox(height: 12),
          ],
          for (final item in items)
            Card.outlined(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                leading: const Icon(Icons.description_outlined),
                title: Text(item['filename'] as String),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(switch (item['status']) {
                      'queued' => 'В очереди',
                      'running' => 'Обрабатывается',
                      'done' when item['analysis_id'] == null =>
                        'Результат удалён из истории',
                      'done' =>
                        'Готово · ${item['candidate_name']} · ${item['score_percent']}%',
                      _ =>
                        'Ошибка: ${item['error'] ?? 'Не удалось обработать резюме.'}',
                    }),
                    if (item['analysis_id'] case final String id) ...[
                      SelectableText('ID: $id'),
                      TextButton(
                        onPressed: _loading
                            ? null
                            : () {
                                _id.text = id;
                                _request(create: false);
                              },
                        child: const Text('Открыть анализ'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (items.any((item) => item['status'] == 'error'))
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: _loading || _isBatchActive(_serverBatch)
                    ? null
                    : () => _analyzeBatch(retry: true),
                child: const Text('Повторить анализ с ошибками'),
              ),
            ),
        ],
        if (_batchStatusError case final error?)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(error),
              TextButton(
                onPressed: _loading ? null : _refreshBatch,
                child: const Text('Обновить'),
              ),
            ],
          ),
      ],
    );
  }

  Future<List<web.File>> _pickResumes({required bool multiple}) async {
    final picker = web.FileUploadInputElement()
      ..accept = '.pdf,.docx,.txt'
      ..multiple = multiple;
    final picked = Future.any([
      picker.onChange.first,
      picker.on['cancel'].first,
    ]);
    picker.click();
    await picked;
    return picker.files ?? const [];
  }

  Future<Map<String, dynamic>?> _reanalyzeCandidate(
    int jobId,
    String analysisId,
  ) async {
    final files = await _pickResumes(multiple: false);
    if (!mounted || files.isEmpty) return null;
    final file = files.single;
    if (file.size > 10 * 1024 * 1024) {
      throw const FormatException('Файл превышает 10 МБ.');
    }
    if (!await _confirmResumeProcessing() || !mounted) return null;
    final form = web.FormData()
      ..appendBlob('resume', file, file.name)
      ..append('consent', 'true');
    final data = await _postResumeForm(
      'hr/jobs/$jobId/candidates/$analysisId/reanalyze',
      form,
      const Duration(minutes: 3),
    );
    if (data is! Map<String, dynamic> ||
        data['candidate'] is! Map<String, dynamic> ||
        data['result'] is! Map<String, dynamic>) {
      throw const FormatException('Не удалось получить новый результат.');
    }
    if (mounted) {
      setState(() {
        _history = _loadHistory();
      });
    }
    return data;
  }

  Future<void> _uploadResume() async {
    final files = await _pickResumes(multiple: true);
    if (!mounted || _loading || files.isEmpty) return;

    final preview = _previewFile;
    final total =
        _selectedResumeFiles.length + (preview == null ? 0 : 1) + files.length;
    if (total > 20) {
      setState(() => _error = 'Выберите до 20 резюме за раз.');
      return;
    }
    if (total > 1) {
      setState(() {
        _batchSubmissionId = null;
        if (preview != null) {
          _resumeDrafts[preview] = _resume.text.trim();
          _previewFile = null;
          _resume.clear();
        }
        _selectedResumeFiles = [
          ..._selectedResumeFiles,
          if (preview != null) preview,
          ...files,
        ];
        _error = null;
        _result = null;
      });
      return;
    }

    final file = files.single;
    setState(() {
      _selectedResumeFiles = const [];
      _batchResults.clear();
      _loading = true;
      _error = null;
    });
    try {
      final resume = await _extractResume(file);
      if (!mounted) return;
      setState(() {
        _resume.text = resume;
        _previewFile = file;
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<String> _extractResume(web.File file) async {
    if (file.size > 10 * 1024 * 1024) {
      throw const FormatException('Файл превышает 10 МБ.');
    }
    final form = web.FormData()..appendBlob('file', file, file.name);
    try {
      final data = await _postResumeForm(
        'hr/analyses/resume-text',
        form,
        const Duration(seconds: 30),
      );
      if (data is Map && data['text'] is String) return data['text'] as String;
      throw const FormatException('Не удалось прочитать файл.');
    } on TimeoutException {
      throw const FormatException('Сервер не успел прочитать файл.');
    }
  }

  Future<dynamic> _postResumeForm(
    String path,
    web.FormData form,
    Duration timeout,
  ) async {
    final request = web.HttpRequest()
      ..open('POST', '$_apiBase/api/$path')
      ..setRequestHeader('Authorization', 'Bearer ${widget.token}');
    final finished = Future.any([
      request.onLoad.first,
      request.onError.first.then(
        (_) => throw const FormatException('Сервер недоступен.'),
      ),
    ]);
    request.send(form);
    await finished.timeout(
      timeout,
      onTimeout: () {
        request.abort();
        throw TimeoutException('Сервер не ответил вовремя.', timeout);
      },
    );
    final dynamic data;
    try {
      data = jsonDecode(request.responseText ?? '');
    } on FormatException {
      throw FormatException(
        'Сервер вернул неожиданный ответ (${request.status}).',
      );
    }
    if (request.status != 200) {
      final detail = data is Map ? data['detail'] : null;
      throw FormatException(
        detail is String ? detail : 'Ошибка сервера (${request.status}).',
      );
    }
    return data;
  }

  void _clearCurrentAnalysis() {
    _stopBatchWatch();
    setState(() {
      _previewFile = null;
      _selectedResumeFiles = const [];
      _resumeDrafts.clear();
      _batchResults.clear();
      _serverBatch = null;
      _batchSubmissionId = null;
      _batchStatusError = null;
      _resume.clear();
      _id.clear();
      _result = null;
      _error = null;
    });
  }

  Future<void> _clearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Очистить историю?'),
        content: const Text(
          'Все сохранённые анализы будут удалены, и их ID перестанут открываться.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _loading) return;
    setState(() => _loading = true);
    try {
      final response = await _client
          .delete(Uri.parse('$_apiBase/api/hr/analyses'), headers: _auth)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 204) throw const FormatException();
      if (!mounted) return;
      setState(() {
        _result = null;
        _error = null;
        _id.clear();
        _history = _loadHistory();
      });
      if (_serverBatch != null) unawaited(_refreshBatch());
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось очистить историю.')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _historyPanel({bool closeOnSelect = false}) {
    return Builder(
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return ColoredBox(
          color: colors.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'История анализов',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Очистить историю',
                      onPressed: _loading ? null : _clearHistory,
                      icon: const Icon(Icons.delete_outline),
                    ),
                    IconButton(
                      tooltip: 'Обновить историю',
                      onPressed: () =>
                          setState(() => _history = _loadHistory()),
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: FutureBuilder(
                  future: _history,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Align(
                        alignment: Alignment.topCenter,
                        child: LinearProgressIndicator(),
                      );
                    }
                    if (snapshot.hasError) {
                      return TextButton(
                        onPressed: () =>
                            setState(() => _history = _loadHistory()),
                        child: const Text('Повторить загрузку истории'),
                      );
                    }
                    final entries = snapshot.data!;
                    if (entries.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(20),
                        child: Text('Сохранённых анализов пока нет.'),
                      );
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        final id = entry['analysis_id'] as String;
                        final score = entry['score_percent'] as num;
                        final name = (entry['candidate_name'] as String?) ?? '';
                        return ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          leading: const Icon(Icons.history, size: 20),
                          selected: _result?['analysis_id'] == id,
                          selectedTileColor: colors.secondaryContainer,
                          title: Text(
                            name.isEmpty ? 'Без имени' : name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            'Совпадение ${score % 1 == 0 ? score.toInt() : score}%',
                          ),
                          enabled: !_loading,
                          onTap: () {
                            if (closeOnSelect) Navigator.pop(context);
                            _id.text = id;
                            _request(create: false);
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OpenedAnalysisScreen extends StatelessWidget {
  const _OpenedAnalysisScreen({required this.result});

  final Map<String, dynamic> result;

  @override
  Widget build(BuildContext context) {
    final name = (result['candidate_name'] as String?)?.trim();
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                WorkspaceHeading(
                  title: 'Результат анализа',
                  subtitle: name == null || name.isEmpty ? null : name,
                ),
                _AnalysisResult(result: result),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AnalysisResult extends StatelessWidget {
  const _AnalysisResult({required this.result});

  final Map<String, dynamic> result;

  @override
  Widget build(BuildContext context) {
    final score = (result['score_percent'] as num).toDouble();
    final criteria = result['criteria'];
    final titles = <Object?, Object?>{
      if (criteria is List)
        for (final criterion in criteria.whereType<Map>())
          criterion['id']: criterion['text'],
    };

    final rows = (result['criteria_results'] as List).whereType<Map>();
    final missing = result['unconfirmed_required'];
    final scoreLabel = switch (score) {
      < 40 => 'Низкое подтверждённое соответствие',
      < 70 => 'Среднее подтверждённое соответствие',
      _ => 'Высокое подтверждённое соответствие',
    };
    final scoreColor = switch (score) {
      < 40 => const Color(0xFFAA3546),
      < 70 => const Color(0xFF8A5500),
      _ => const Color(0xFF285944),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(
          '${score % 1 == 0 ? score.toStringAsFixed(0) : score.toString()}%',
          style: Theme.of(context).textTheme.headlineMedium
              ?.copyWith(color: scoreColor, fontWeight: FontWeight.w700),
        ),
        Text(scoreLabel),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: (score / 100).clamp(0.0, 1.0).toDouble(),
          color: scoreColor,
          backgroundColor: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
        ),
        const SizedBox(height: 16),
        for (final row in rows)
          Card(
            child: ListTile(
              title: Text(
                '${titles[row['criterion_id']] ?? row['criterion_id']}',
              ),
              subtitle: Text(
                [
                  _statusLabels[row['status']] ?? '${row['status']}',
                  if (row['reason'] case final String reason) reason,
                  if (row['quote'] case final String quote) '«$quote»',
                ].join('\n'),
              ),
            ),
          ),
        if (missing is List && missing.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Неподтверждённые обязательные критерии',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final criterion in missing)
            Text(
              '• ${criterion is Map ? criterion['text'] ?? criterion['id'] : titles[criterion] ?? criterion}',
            ),
        ],
      ],
    );
  }
}
