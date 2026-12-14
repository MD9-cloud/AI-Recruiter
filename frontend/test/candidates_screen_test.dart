import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/candidates_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('Решение сохраняется в истории после повторного анализа', (
    tester,
  ) async {
    final oldCandidate = {
      'analysis_id': 'sample',
      'candidate_name': 'Неизвестный кандидат 1',
      'status': 'ready',
      'decision': 'Не рассмотрен',
      'note': '',
      'score_percent': 60,
    };
    final newCandidate = {
      ...oldCandidate,
      'analysis_id': 'revision',
      'score_percent': 85,
    };
    final client = MockClient((request) async {
      if (request.method == 'PUT') {
        expect(request.url.path, '/api/hr/jobs/1/candidates/sample/decision');
        expect(jsonDecode(request.body), {
          'decision': 'Отказать',
          'note': 'Причина',
        });
        return http.Response.bytes(utf8.encode(request.body), 200);
      }

      final data = switch (request.url.path) {
        '/api/hr/jobs/1/candidates' => [oldCandidate],
        '/api/hr/jobs/1/candidates/revision/history' => [
          newCandidate,
          {...oldCandidate, 'decision': 'Отказать', 'note': 'Причина'},
        ],
        _ => <String, dynamic>{},
      };
      return http.Response.bytes(
        utf8.encode(jsonEncode(data)),
        200,
        headers: {'Content-Type': 'application/json; charset=utf-8'},
      );
    });

    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: CandidatesScreen(
          apiBase: 'http://localhost',
          token: 'test-token',
          jobId: 1,
          jobTitle: 'Python',
          resultBuilder: (_) => const SizedBox.shrink(),
          reanalyze: (id) async {
            expect(id, 'sample');
            return {'candidate': newCandidate, 'result': <String, dynamic>{}};
          },
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Неизвестный кандидат 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отказать').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Причина');
    await tester.tap(find.text('Сохранить решение'));
    await tester.pumpAndSettle();
    expect(find.text('Решение сохранено'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('Готово · Отказать'), findsOneWidget);
    await tester.tap(find.text('Неизвестный кандидат 1'));
    await tester.pumpAndSettle();
    expect(find.text('Причина'), findsOneWidget);

    await tester.tap(find.text('Загрузить новое резюме'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      'Не рассмотрен',
    );
    expect(find.text('Причина'), findsNothing);
    await tester.tap(find.text('История анализов'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Анализ 1 · 60%'));
    await tester.pumpAndSettle();
    expect(find.text('Решение HR: Отказать'), findsOneWidget);
    expect(find.text('Причина'), findsOneWidget);
    await tester.tap(find.text('Закрыть'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('Готово · Не рассмотрен'), findsOneWidget);
    expect(find.text('85%'), findsOneWidget);
  });
}
