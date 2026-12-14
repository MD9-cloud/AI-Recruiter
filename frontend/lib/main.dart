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
    seedColor: const Color(0xFF087F75),
    primary: const Color(0xFF006B60),
    surface: Colors.white,
  );
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: colors,
        scaffoldBackgroundColor: const Color(0xFFF3F7F6),
        appBarTheme: AppBarTheme(
          backgroundColor: colors.surface,
          foregroundColor: colors.onSurface,
          surfaceTintColor: Colors.transparent,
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
      return _AdminScreen(token: _token!, onLogout: _busy ? null : _logout);
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFDCEFEA), Color(0xFFF6F8F7), Color(0xFFE2EEEC)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 432),
                child: Card(
                  margin: EdgeInsets.zero,
                  color: colors.surface,
                  elevation: 3,
                  shadowColor: const Color(0x24405E55),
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
                                color: const Color(0xFFDFF2ED),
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
      ),
    );
  }
}

class _AdminScreen extends StatefulWidget {
  const _AdminScreen({required this.token, required this.onLogout});

  final String token;
  final VoidCallback? onLogout;

  @override
  State<_AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<_AdminScreen> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  List<Map<String, dynamic>> _users = [];
  String _role = 'hr';
  String? _error;
  bool _busy = false;

  Map<String, String> get _headers => {
    'Authorization': 'Bearer ${widget.token}',
  };

  @override
  void initState() {
    super.initState();
    _updateUsers();
  }

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _updateUsers([Future<http.Response> Function()? action]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (action != null) {
        final response = await action().timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) {
          final data = jsonDecode(utf8.decode(response.bodyBytes));
          final detail = data is Map ? data['detail'] : null;
          throw FormatException(
            detail is String ? detail : 'Проверьте введённые данные.',
          );
        }
      }
      final response = await http
          .get(Uri.parse('$_apiBase/api/users'), headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200)
        throw const FormatException('Не удалось загрузить пользователей.');
      final users = (jsonDecode(utf8.decode(response.bodyBytes)) as List)
          .cast<Map<String, dynamic>>();
      if (mounted) setState(() => _users = users);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) setState(() => _error = 'Не удалось связаться с сервером.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _create() {
    final login = _login.text.trim();
    final password = _password.text;
    if (login.isEmpty || password.trim().length < 12) {
      setState(() => _error = 'Укажите логин и пароль длиной от 12 символов.');
      return;
    }
    _password.clear();
    _updateUsers(
      () => http.post(
        Uri.parse('$_apiBase/api/users'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode({'login': login, 'password': password, 'role': _role}),
      ),
    );
  }

  Future<void> _remove(Map<String, dynamic> user) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text("Удалить аккаунт ${user['login']}?"),
        content: const Text('Данные этого пользователя также будут удалены.'),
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
    if (!mounted || confirmed != true) return;
    await _updateUsers(
      () => http.delete(
        Uri.parse("$_apiBase/api/users/${user['id']}"),
        headers: _headers,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Управление пользователями',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(
                    onPressed: widget.onLogout,
                    child: const Text('Выйти'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _login,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Логин нового пользователя',
                  counterText: '',
                ),
              ),
              TextField(
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Пароль от 12 символов',
                ),
              ),
              DropdownButton<String>(
                value: _role,
                items: const [
                  DropdownMenuItem(value: 'hr', child: Text('HR')),
                  DropdownMenuItem(
                    value: 'admin',
                    child: Text('Администратор'),
                  ),
                ],
                onChanged: _busy
                    ? null
                    : (role) => setState(() => _role = role!),
              ),
              FilledButton(
                onPressed: _busy ? null : _create,
                child: const Text('Создать аккаунт'),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_error case final error?) Text(error),
              for (final user in _users)
                ListTile(
                  title: Text(user['login'] as String),
                  subtitle: Text(user['role'] == 'hr' ? 'HR' : 'Администратор'),
                  trailing: IconButton(
                    tooltip: 'Удалить аккаунт',
                    onPressed: _busy ? null : () => _remove(user),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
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
        body: jsonEncode({'resume_text': resume}),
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
        label: const Text('Вакансии'),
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
          label: const Text('Кандидаты'),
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
            const SizedBox(height: 16),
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
                  return const Text('Создайте вакансию в разделе «Вакансии».');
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
                child: const Text('Анализировать'),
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
    if (info is! Map || info['resume_external'] != true) return true;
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
      _ => const Color(0xFF006B60),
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
