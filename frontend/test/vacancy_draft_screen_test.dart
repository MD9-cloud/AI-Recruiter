import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/vacancy_draft_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets(
    'Черновик использует выбранные записи и очищается вместе с полями',
    (tester) async {
      var generations = 0;
      var creations = 0;
      var updates = 0;
      final docx = [80, 75, 3, 4];
      String? downloaded;
      final sources = [
        {'id': 7, 'version': 1},
      ];
      final criteria = [
        {'text': 'Python', 'required': true, 'weight': 2},
      ];
      final client = MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer test-token');
        final Object data;
        final path = request.url.path;
        if (path == '/api/knowledge') {
          expect(request.method, 'GET');
          data = [
            {
              'id': 7,
              'title': 'Python',
              'kind': 'Навык',
              'body': 'Писать API.',
            },
            {
              'id': 8,
              'title': 'SQL',
              'kind': 'Навык',
              'body': 'Писать запросы.',
            },
          ];
        } else if (path == '/api/generate') {
          expect(request.method, 'POST');
          expect(jsonDecode(utf8.decode(request.bodyBytes)), {
            'role': 'Разработчик',
            'level': 'Junior',
            'extra': '',
            'ids': [8, 7],
          });
          generations++;
          data = {
            'title': 'Разработчик, Junior',
            'body': 'Обязанности\nПисать API.',
            'sources': sources,
          };
        } else if (path == '/api/docx') {
          expect(request.method, 'POST');
          expect(jsonDecode(utf8.decode(request.bodyBytes)), {
            'title': 'Разработчик / API',
            'body': 'Уточнённые обязанности.',
          });
          return http.Response.bytes(
            docx,
            200,
            headers: {'content-type': vacancyDocxMime},
          );
        } else if (path == '/api/jobs' && request.method == 'POST') {
          expect(jsonDecode(utf8.decode(request.bodyBytes)), {
            'title': 'Разработчик / API',
            'body': 'Уточнённые обязанности.',
            'criteria': [],
            'sources': sources,
          });
          creations++;
          data = {'id': 9};
        } else if (path == '/api/jobs' && request.method == 'GET') {
          data = [
            {'id': 9, 'criteria': criteria},
          ];
        } else {
          expect(path, '/api/jobs/9');
          expect(request.method, 'PUT');
          expect(jsonDecode(utf8.decode(request.bodyBytes)), {
            'title': 'Разработчик / API',
            'body': 'Ещё одна правка.',
            'criteria': criteria,
            'sources': sources,
          });
          updates++;
          data = <String, dynamic>{};
        }
        return http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
      });
      addTearDown(client.close);
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: VacancyDraftScreen(
            apiBase: 'http://localhost',
            token: 'test-token',
            client: client,
            importDocx: () async =>
                (title: 'Согласованная вакансия', body: 'Текст из Word.'),
            downloadDocx: (filename, bytes) {
              downloaded = filename;
              expect(bytes, docx);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), 'Разработчик');
      await tester.enterText(find.byType(TextFormField).at(1), 'Junior');
      final generate = find.text('Создать черновик');
      await tester.ensureVisible(generate);
      await tester.pumpAndSettle();
      await tester.tap(generate);
      await tester.pumpAndSettle();
      expect(
        find.text('Выберите хотя бы одну запись из базы знаний.'),
        findsOneWidget,
      );
      expect(generations, 0);

      await tester.ensureVisible(find.text('SQL'));
      await tester.tap(find.text('SQL'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Python'));
      await tester.tap(find.text('Python'));
      await tester.pumpAndSettle();
      expect(find.text('Выбрано: 2'), findsOneWidget);
      await tester.ensureVisible(generate);
      await tester.pumpAndSettle();
      await tester.tap(generate);
      await tester.pumpAndSettle();
      expect(generations, 1);
      expect(find.text('Разработчик, Junior'), findsOneWidget);
      final description = find.widgetWithText(TextField, 'Описание вакансии');
      await tester.enterText(description, 'Уточнённые обязанности.');
      expect(find.text('Уточнённые обязанности.'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Заголовок вакансии'),
        'Разработчик / API',
      );
      await tester.ensureVisible(find.text('SQL'));
      await tester.tap(find.text('SQL'));
      await tester.pumpAndSettle();

      final save = find.text('Сохранить вакансию');
      final download = find.text('Скачать DOCX');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(creations, 1);
      expect(find.textContaining('Вакансия сохранена.'), findsOneWidget);
      await tester.ensureVisible(download);
      await tester.tap(download);
      await tester.pumpAndSettle();
      expect(downloaded, 'Вакансия — Разработчик _ API.docx');

      await tester.enterText(description, 'Ещё одна правка.');
      await tester.pumpAndSettle();
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(creations, 1);
      expect(updates, 1);

      await tester.ensureVisible(find.text('Очистить'));
      await tester.tap(find.text('Очистить'));
      await tester.pumpAndSettle();
      expect(find.text('Ещё одна правка.'), findsNothing);
      expect(find.text('Разработчик'), findsNothing);
      expect(find.text('Выбрано: 0'), findsOneWidget);
      await tester.ensureVisible(find.text('Загрузить DOCX'));
      await tester.tap(find.text('Загрузить DOCX'));
      await tester.pumpAndSettle();
      expect(find.text('Согласованная вакансия'), findsOneWidget);
      expect(find.text('Текст из Word.'), findsOneWidget);
    },
  );
}
