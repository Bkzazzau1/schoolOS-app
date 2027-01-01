import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/core/notifications/notifications_controller.dart';
import 'package:schoolos_app/features/duties/data/my_duties_repository.dart';
import 'package:schoolos_app/features/duties/presentation/my_duties_page.dart';
import 'package:schoolos_app/features/notifications/presentation/notifications_page.dart';
import 'package:schoolos_app/features/papers/data/papers_api.dart';
import 'package:schoolos_app/features/papers/domain/paper_cbt.dart';
import 'package:schoolos_app/features/papers/domain/paper_document.dart';
import 'package:schoolos_app/features/papers/domain/paper_markup.dart';
import 'package:schoolos_app/features/papers/domain/paper_models.dart';
import 'package:schoolos_app/features/papers/presentation/paper_page.dart';
import 'package:schoolos_app/features/papers/presentation/question_editor_page.dart';
import 'package:schoolos_app/features/papers/presentation/question_papers_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show PrintDatabase, member;

final _pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 paper'));

Map<String, Object?> _section(List<Map<String, Object?>> questions, {String title = 'Section A'}) => {
  'id': 'sa',
  'title': title,
  'instructions': '',
  'answer': {'mode': 'all'},
  'questions': questions,
};

final _fractions = <String, Object?>{
  'id': 'q1',
  'type': 'choice',
  'text': r'What is \(\frac{1}{2} + \frac{1}{4}\)?',
  'options': [r'\(\frac{3}{4}\)', '1', r'\(\frac{2}{6}\)', '2'],
  'answer': 0,
  'guide': 'Common denominator 4.',
  'marks': 1,
};

Map<String, Object?> _may(Map<String, Object?> on) => {
  'edit': false,
  'submit': false,
  'withdraw': false,
  'approve': false,
  'return': false,
  'reopen': false,
  'discard': false,
  'pdf': true,
  ...on,
};

/// A paper as the server sends it, with [over] on top.
Map<String, Object?> paperJson([Map<String, Object?> over = const {}]) => {
  'id': 'p-1',
  'state': 'draft',
  'kind': 'test',
  'kindLabel': 'Test',
  'title': '',
  'shownTitle': 'First Term Test',
  'classSubjectId': 'cs-1',
  'class': {'id': 'c-1', 'name': 'JSS 1A', 'section': 'Secondary'},
  'subject': {'id': 'sub-1', 'name': 'Mathematics'},
  'term': {'id': 't-1', 'name': 'First Term', 'session': '2026/2027'},
  'mine': true,
  'author': 'Bala Teacher',
  'totalMarks': 1,
  'questionCount': 1,
  'examDate': null,
  'version': 3,
  'returnReason': '',
  'submittedAt': null,
  'reviewedAt': null,
  'updatedAt': '2027-01-01T10:00:00+01:00',
  'minutes': 60,
  'instructions': 'Answer **all** the questions.',
  'largeType': false,
  'content': {
    'sections': [
      _section([_fractions]),
    ],
  },
  'problems': <String>[],
  'reviewedBy': '',
  'may': _may({'edit': true, 'submit': true, 'discard': true}),
  'topics': [
    {'id': 'top-1', 'termId': 't-1', 'title': 'Fractions', 'sequence': 1},
  ],
  'history': [
    {'action': 'created', 'at': '2027-01-01T10:00:00+01:00', 'by': 'Bala Teacher', 'reason': '', 'detail': {}},
  ],
  ...over,
};

Map<String, Object?> _choices({bool canSet = true, bool canReview = false}) => {
  'classSubjects': [
    if (canSet)
      {
        'id': 'cs-1',
        'class': {'id': 'c-1', 'name': 'JSS 1A', 'section': 'Secondary'},
        'subject': {'id': 'sub-1', 'name': 'Mathematics'},
        'session': {'id': 'ses-1', 'name': '2026/2027'},
        'terms': [
          {'id': 't-0', 'name': 'First Term', 'status': 'closed'},
          {'id': 't-1', 'name': 'Second Term', 'status': 'active'},
        ],
        'topics': [
          {'id': 'top-1', 'termId': 't-1', 'title': 'Fractions', 'sequence': 1},
        ],
      },
  ],
  'kinds': [
    {'value': 'test', 'label': 'Test'},
    {'value': 'exam', 'label': 'Examination'},
    {'value': 'assignment', 'label': 'Assignment'},
  ],
  'canSet': canSet,
  'canReview': canReview,
};

Map<String, Object?> _body(http.Request request) =>
    request.body.isEmpty ? const {} : Map<String, Object?>.from(jsonDecode(request.body) as Map);

Future<void> _size(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

class _FakeCbt implements PaperCbtBridge {
  final sent = <CbtQuestionText>[];

  @override
  Future<List<CbtTestQuestions>> tests() async => const [
    CbtTestQuestions(
      title: 'Week 3 quiz',
      label: 'JSS 1A · Mathematics · Draft',
      questions: [
        CbtQuestionText(
          prompt: 'What is 7 × 8?',
          options: ['54', '56', '58'],
          correctIndex: 1,
          explanation: 'Times table.',
        ),
      ],
    ),
  ];

  @override
  Future<String> send({
    required String classSubjectId,
    required String termId,
    required String title,
    required List<CbtQuestionText> questions,
  }) async {
    sent.addAll(questions);
    return '${questions.length} sent.';
  }
}

void main() {
  final teacher = member(SchoolRole.teacher);
  final owner = member(SchoolRole.proprietor);

  group('how a question is written (the same cases as the server)', () {
    test('bold, italic, underline, maths and blanks', () {
      final pieces = textPieces(r'Find **x** when \(x^2 = 9\) and *y* is __y__: ____');
      bool has(PieceKind kind, String value, {bool b = false, bool i = false, bool u = false}) =>
          pieces.any((p) => p.kind == kind && p.value == value && p.bold == b && p.italic == i && p.underline == u);
      expect(has(PieceKind.text, 'x', b: true), isTrue);
      expect(has(PieceKind.maths, 'x^2 = 9'), isTrue);
      expect(has(PieceKind.text, 'y', i: true), isTrue);
      expect(has(PieceKind.text, 'y', u: true), isTrue);
      expect((pieces.last.kind, pieces.last.blank), (PieceKind.blank, 1));
    });

    test('a lone or spaced marker is printed as it is', () {
      expect(plainText('2 * 3 * 4'), '2 * 3 * 4');
      expect(plainText('**not closed'), '**not closed');
      expect(plainText(r'a \*b\* c'), 'a *b* c');
      expect(plainText('snake_case'), 'snake_case');
      expect(isPlainText('What is 2 * 3?'), isTrue);
    });

    test('a style does not run over a new line', () {
      expect(textPieces('**one\ntwo**').any((p) => p.bold), isFalse);
    });

    test('blanks are numbered', () => expect(blankCount('The ___ sat on the _____.'), 2));

    test('only maths SkulGen can print', () {
      expect(checkText(r'\(\frac{1}{2} + \sqrt[3]{8}\)'), '');
      expect(checkText(r'\(\input{secret}\)'), contains('not one of the maths'));
      expect(checkText(r'\(\frac{1}{2\)'), contains('not closed'));
      expect(checkText(r'\(\begin{tabular}x\end{tabular}\)'), contains('layout'));
      expect(checkText(r'Half is \(\frac{1}{2}'), contains(r'no \)'));
      expect(checkText(r'\(\begin{pmatrix}1 & 2 \\ 3 & 4\end{pmatrix}\)'), '');
    });
  });

  testWidgets('every maths command the server allows is drawn on the phone too', (tester) async {
    const takesOne = {
      'vec',
      'overline',
      'underline',
      'hat',
      'bar',
      'dot',
      'ddot',
      'overrightarrow',
      'tilde',
      'text',
      'mathrm',
      'mathbf',
      'mathit',
      'sqrt',
    };
    const takesTwo = {'frac', 'dfrac', 'tfrac', 'binom'};
    final failed = <String>[];
    final samples = [
      for (final name in mathsCommands.difference({'begin', 'end', 'left', 'right'}).toList()..sort())
        (
          name,
          '\\$name${takesOne.contains(name)
              ? '{x}'
              : takesTwo.contains(name)
              ? '{1}{2}'
              : ' x'}',
        ),
      ('left-right', r'\left( \frac{1}{2} \right)'),
      for (final env in ['pmatrix', 'bmatrix', 'vmatrix', 'matrix', 'cases'])
        (env, '\\begin{$env}1 & 2 \\\\ 3 & 4\\end{$env}'),
      ('chemistry', r'\mathrm{H_2SO_4} \rightleftharpoons \mathrm{2H^+ + SO_4^{2-}}'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              for (final (name, tex) in samples)
                Math.tex(
                  tex,
                  onErrorFallback: (error) {
                    failed.add('$name: ${error.message}');
                    return const SizedBox();
                  },
                ),
            ],
          ),
        ),
      ),
    );
    expect(failed, isEmpty);
    expect(tester.takeException(), isNull);
  });

  group('the paper on the phone', () {
    test('reads what the server sends and sends it back the same', () {
      final paper = PaperDetail.fromJson(paperJson());
      expect(
        (paper.summary.className, paper.summary.classId, paper.version, paper.may.edit),
        ('JSS 1A', 'c-1', 3, true),
      );
      final question = paper.document.sections.single.questions.single;
      expect((question.type, question.choiceAnswer, question.options.length), (QuestionType.choice, 0, 4));
      expect(paper.document.toJson(), {
        'sections': [
          _section([_fractions]),
        ],
      });
    });

    test('"answer any" counts the best-marked questions, in halves', () {
      final doc = PaperDocument([
        PaperSection(
          anyCount: 2,
          questions: [
            PaperQuestion(type: QuestionType.short, marks: 2),
            PaperQuestion(type: QuestionType.theory, parts: [PaperPart(marks: 2.5), PaperPart(marks: 3)]),
            PaperQuestion(type: QuestionType.short, marks: 4),
          ],
        ),
      ]);
      expect(doc.totalMarks, 9.5);
      expect(marksText(9.5), '9½');
      expect(marksText(0.5), '½');
    });

    test('only complete objective questions with no table or picture go to CBT', () {
      final ready = PaperQuestion.fromJson(_fractions);
      expect(cbtRefusal(ready), isNull);
      expect(cbtQuestionFromPaper(ready).correctIndex, 0);
      final tf = PaperQuestion(type: QuestionType.trueFalse, text: 'The sun is a star.', trueFalseAnswer: true);
      expect(cbtQuestionFromPaper(tf).options, ['True', 'False']);
      expect(cbtQuestionFromPaper(tf).correctIndex, 0);
      expect(cbtRefusal(PaperQuestion(type: QuestionType.theory, text: 'Explain.')), contains('only multiple choice'));
      expect(
        cbtRefusal(PaperQuestion.fromJson(_fractions)..picture = const QuestionPicture('a-1', 'small')),
        contains('pictures'),
      );
      expect(cbtRefusal(PaperQuestion.fromJson(_fractions)..choiceAnswer = null), contains('answer'));
    });

    test('a 503 that says why reaches the screen in its own words', () async {
      final server = FakeServer(
        (request) async => jsonResponse({
          'code': 'maths_unavailable',
          'message': 'This server cannot print maths yet. SkulGen has been told.',
        }, 503),
      );
      final api = PapersApi(api: apiFor(server));
      Object? error;
      try {
        await api.pdf(teacher, 'p-1', 'paper');
      } catch (e) {
        error = e;
      }
      expect(paperError(error!).message, 'This server cannot print maths yet. SkulGen has been told.');
      expect(server.requests.single.url.queryParameters, {'membership': teacher.id, 'part': 'paper'});
    });
  });

  group('the list of papers', () {
    testWidgets('without a server it says so', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: QuestionPapersPage(membership: teacher, api: null)),
        ),
      );
      expect(find.byKey(const ValueKey('papers-no-server')), findsOneWidget);
    });

    testWidgets('a teacher starts a paper for a subject they teach, and it opens', (tester) async {
      final server = FakeServer((request) async {
        final path = request.url.path;
        if (path.endsWith('/papers/choices/')) return jsonResponse(_choices());
        if (path.endsWith('/papers/') && request.method == 'GET') return jsonResponse({'papers': []});
        if (path.endsWith('/papers/') && request.method == 'POST') {
          return jsonResponse(
            paperJson({'content': _body(request)['content'], 'questionCount': 0, 'totalMarks': null}),
            201,
          );
        }
        return jsonResponse(
          paperJson({
            'content': {
              'sections': [_section([])],
            },
          }),
        );
      });
      await _size(tester, const Size(360, 780));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: QuestionPapersPage(
              membership: teacher,
              api: PapersApi(api: apiFor(server)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('papers-empty-mine')), findsOneWidget);
      // Only "My papers": a teacher who does not review has no tabs.
      expect(find.byType(TabBar), findsNothing);
      await tester.tap(find.byKey(const ValueKey('paper-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-paper-create')));
      await tester.pumpAndSettle();
      final sent = _body(server.requests.singleWhere((r) => r.method == 'POST'));
      expect((sent['classSubjectId'], sent['termId'], sent['kind'], sent['minutes']), ('cs-1', 't-1', 'test', 60));
      expect('${sent['requestId']}', isNotEmpty);
      final section = ((sent['content'] as Map)['sections'] as List).single as Map;
      expect(section['title'], 'Section A');
      expect(section['questions'], isEmpty);
      expect(find.byKey(const ValueKey('paper-add-section')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the owner reviews: waiting and approved papers, and no "New paper"', (tester) async {
      final server = FakeServer((request) async {
        if (request.url.path.endsWith('/papers/choices/')) {
          return jsonResponse(_choices(canSet: false, canReview: true));
        }
        final view = request.url.queryParameters['view'];
        return jsonResponse({
          'papers': [
            if (view == 'review') paperJson({'mine': false, 'state': 'review'}),
          ],
        });
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: QuestionPapersPage(
              membership: owner,
              api: PapersApi(api: apiFor(server)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('papers-tab-review')), findsOneWidget);
      expect(find.byKey(const ValueKey('papers-tab-approved')), findsOneWidget);
      expect(find.byKey(const ValueKey('papers-tab-mine')), findsNothing);
      expect(find.byKey(const ValueKey('paper-new')), findsNothing);
      expect(find.textContaining('Bala Teacher'), findsOneWidget);
    });
  });

  group('one paper', () {
    late List<Map<String, Object?>> answers;
    late FakeServer server;
    final printed = <String>[];

    Future<void> open(
      WidgetTester tester,
      Map<String, Object?> first, {
      SchoolMembership? who,
      PaperCbtBridge? cbt,
      Size size = const Size(900, 2400),
      bool under = false,
    }) async {
      await _size(tester, size);
      answers = [first];
      printed.clear();
      server = FakeServer((request) async {
        final path = request.url.path;
        if (path.endsWith('/pdf/') || path.endsWith('/answer-sheet/')) {
          return http.Response.bytes(_pdf, 200, headers: {'content-type': 'application/pdf'});
        }
        if (path.endsWith('/save/')) {
          final body = _body(request);
          return jsonResponse(paperJson({'content': body['content'] ?? first['content'], 'version': 4}));
        }
        final answer = answers.length > 1 ? answers.removeAt(0) : answers.first;
        final status = answer['_status'] as int? ?? 200;
        return jsonResponse(Map.of(answer)..remove('_status'), status);
      });
      final page = PaperPage(
        membership: who ?? teacher,
        api: PapersApi(api: apiFor(server)),
        paperId: 'p-1',
        printer: (pdf, name) async => printed.add(name),
        cbt: cbt,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: under
              ? Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
                      child: const Text('open'),
                    ),
                  ),
                )
              : page,
        ),
      );
      if (under) await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    http.Request posted(String action) =>
        server.requests.lastWhere((r) => r.method == 'POST' && r.url.path.endsWith('/$action/'));

    testWidgets('shows the question as it prints, with its answer marked', (tester) async {
      await open(tester, paperJson());
      expect(find.byType(Math), findsWidgets);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.textContaining('Common denominator 4.'), findsOneWidget);
      expect(find.textContaining('1 question · 1 marks'), findsOneWidget);
    });

    testWidgets('a teacher adds a multiple-choice question and saves the paper', (tester) async {
      await open(
        tester,
        paperJson({
          'content': {
            'sections': [_section([])],
          },
          'questionCount': 0,
        }),
      );
      await tester.tap(find.byKey(const ValueKey('section-add-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-choice')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('question-text')), 'Which is a prime number?');
      for (final (i, v) in ['4', '6', '7', '9'].indexed) {
        await tester.enterText(find.byKey(ValueKey('option-$i')), v);
      }
      await tester.tap(find.byKey(const ValueKey('option-right-2')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('question-done')));
      await tester.pumpAndSettle();
      expect(find.text('Not saved'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('paper-save')));
      await tester.pumpAndSettle();
      final body = _body(posted('save'));
      expect(body['version'], 3);
      final question = (((body['content'] as Map)['sections'] as List).single as Map)['questions'] as List;
      expect(question.single, containsPair('options', ['4', '6', '7', '9']));
      expect(question.single, containsPair('answer', 2));
      expect(question.single, containsPair('marks', 1));
      expect(find.text('Not saved'), findsNothing);
    });

    testWidgets('what the server says is missing is listed when sending for review', (tester) async {
      await open(tester, paperJson());
      answers = [
        {
          '_status': 422,
          'code': 'not_ready',
          'message': 'The paper is not finished.',
          'problems': ['Section A, question 1: choose the right option.'],
        },
      ];
      await tester.tap(find.byKey(const ValueKey('paper-submit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-yes')));
      await tester.pumpAndSettle();
      expect(_body(posted('submit')), {'version': 3});
      expect(find.byKey(const ValueKey('paper-problems')), findsOneWidget);
      expect(find.textContaining('choose the right option'), findsOneWidget);
      expect(find.text('The paper is not finished.'), findsOneWidget);
    });

    testWidgets('a reviewer approves the version they read', (tester) async {
      await open(
        tester,
        paperJson({
          'mine': false,
          'state': 'review',
          'may': _may({'approve': true, 'return': true}),
        }),
        who: owner,
      );
      expect(find.byKey(const ValueKey('paper-add-section')), findsNothing);
      expect(find.byKey(const ValueKey('paper-details-edit')), findsNothing);
      answers = [
        paperJson({
          'mine': false,
          'state': 'approved',
          'version': 4,
          'reviewedBy': 'Ada Owner',
          'may': _may({'reopen': true}),
        }),
      ];
      await tester.tap(find.byKey(const ValueKey('paper-approve')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-yes')));
      await tester.pumpAndSettle();
      expect(_body(posted('approve')), {'version': 3});
      expect(find.text('Approved by Ada Owner'), findsOneWidget);
      expect(find.byKey(const ValueKey('paper-reopen')), findsOneWidget);
    });

    Map<String, Object?> objective(String id, int count, {String title = ''}) => {
      ..._section([
        for (var n = 0; n < count; n++) {..._fractions, 'id': '$id$n'},
      ], title: title),
      'id': id,
    };
    Map<String, Object?> approvedPaper() => paperJson({
      'state': 'approved',
      'may': _may({'reopen': true}),
      'content': {
        'sections': [
          objective('a', 3),
          {
            ..._section([
              {
                'id': 't1',
                'type': 'theory',
                'text': 'Explain.',
                'parts': [
                  {'id': 'pp', 'text': 'Why?', 'marks': 2},
                ],
              },
            ]),
            'id': 'b',
          },
          objective('c', 2, title: 'Section C: More objectives'),
        ],
      },
    });

    testWidgets("an approved paper's objective answer sheet: which section, blank or named", (tester) async {
      await open(tester, approvedPaper(), who: owner);
      await tester.ensureVisible(find.byKey(const ValueKey('paper-answer-sheet')));
      await tester.tap(find.byKey(const ValueKey('paper-answer-sheet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('answer-sheet-section')));
      await tester.pumpAndSettle();
      expect(find.text('Section B · 1 questions'), findsNothing, reason: 'a theory section has no objective sheet');
      await tester.tap(find.text('Section C: More objectives · 2 questions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('answer-sheet-named')));
      await tester.tap(find.byKey(const ValueKey('answer-sheet-get')));
      await tester.pumpAndSettle();
      final asked = server.requests.last.url;
      expect(asked.path, endsWith('/papers/p-1/answer-sheet/'));
      expect((asked.queryParameters['kind'], asked.queryParameters['section']), ('named', '2'));
      expect(printed.last, 'First Term Test - answer sheet');
    });

    testWidgets('the teacher prints the blank answer sheet; the class list is the school\'s to print', (tester) async {
      await open(tester, approvedPaper(), who: teacher);
      await tester.ensureVisible(find.byKey(const ValueKey('paper-answer-sheet')));
      await tester.tap(find.byKey(const ValueKey('paper-answer-sheet')));
      await tester.pumpAndSettle();
      expect(tester.widget<RadioListTile<String>>(find.byKey(const ValueKey('answer-sheet-named'))).enabled, isFalse);
      await tester.tap(find.byKey(const ValueKey('answer-sheet-get')));
      await tester.pumpAndSettle();
      expect(
        (server.requests.last.url.queryParameters['kind'], server.requests.last.url.queryParameters['section']),
        ('blank', '0'),
      );
    });

    testWidgets('a paper with no objective section has no answer sheet', (tester) async {
      await open(
        tester,
        paperJson({
          'state': 'approved',
          'may': _may({}),
          'content': {
            'sections': [
              {
                ..._section([
                  {
                    'id': 't1',
                    'type': 'theory',
                    'text': 'Explain.',
                    'parts': [
                      {'id': 'pp', 'text': 'Why?', 'marks': 2},
                    ],
                  },
                ]),
              },
            ],
          },
        }),
      );
      expect(find.byKey(const ValueKey('paper-answer-sheet')), findsNothing);
    });

    testWidgets('a draft has no answer sheet yet', (tester) async {
      await open(tester, paperJson());
      expect(find.byKey(const ValueKey('paper-answer-sheet')), findsNothing);
    });

    testWidgets('sending it back needs a reason, then the paper closes', (tester) async {
      await open(
        tester,
        paperJson({
          'mine': false,
          'state': 'review',
          'may': _may({'approve': true, 'return': true}),
        }),
        who: owner,
        under: true,
      );
      answers = [
        {'id': 'p-1', 'state': 'draft', 'version': 4},
      ];
      await tester.tap(find.byKey(const ValueKey('paper-return')));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('reason-send'))).onPressed, isNull);
      await tester.enterText(find.byKey(const ValueKey('reason')), 'Question 1 has two right answers.');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('reason-send')));
      await tester.pumpAndSettle();
      expect(_body(posted('return')), {'version': 3, 'reason': 'Question 1 has two right answers.'});
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('the paper and its marking scheme print', (tester) async {
      await open(tester, paperJson());
      await tester.tap(find.byKey(const ValueKey('paper-pdf-scheme')));
      await tester.pumpAndSettle();
      expect(printed, ['First Term Test - marking scheme']);
      final asked = server.requests.lastWhere((r) => r.url.path.endsWith('/pdf/'));
      expect(asked.url.queryParameters['part'], 'scheme');
    });

    testWidgets('questions come from the question bank as copies', (tester) async {
      await open(
        tester,
        paperJson({
          'content': {
            'sections': [_section([])],
          },
        }),
      );
      answers = [
        {
          'questions': [
            {
              'id': 'b-1',
              'type': 'choice',
              'marks': 1,
              'subject': {'id': 'sub-1', 'name': 'Mathematics'},
              'class': {'id': 'c-1', 'name': 'JSS 1A'},
              'topic': {'id': 'top-9', 'title': 'Another class'},
              'mine': false,
              'question': {..._fractions, 'topicId': 'top-9'},
            },
          ],
        },
      ];
      await tester.tap(find.byKey(const ValueKey('section-add-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-bank')));
      await tester.pumpAndSettle();
      final search = server.requests.lastWhere((r) => r.url.path.endsWith('/papers/bank/'));
      expect(search.url.queryParameters, containsPair('subjectId', 'sub-1'));
      expect(search.url.queryParameters, containsPair('classId', 'c-1'));
      await tester.tap(find.byKey(const ValueKey('bank-b-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('bank-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('paper-save')));
      await tester.pumpAndSettle();
      final saved =
          ((((_body(posted('save'))['content'] as Map)['sections'] as List).single as Map)['questions'] as List).single
              as Map;
      expect(saved['id'], isNot('q1'));
      expect(saved['text'], _fractions['text']);
      // A topic of another class subject is not this paper's, so it is dropped.
      expect(saved.containsKey('topicId'), isFalse);
    });

    testWidgets('objective questions go to CBT, and CBT questions come in', (tester) async {
      final cbt = _FakeCbt();
      await open(
        tester,
        paperJson({
          'content': {
            'sections': [
              _section([
                _fractions,
                {
                  'id': 'q2',
                  'type': 'theory',
                  'text': 'Explain.',
                  'guide': '',
                  'answer': '',
                  'space': {'kind': 'lines', 'lines': 4},
                  'marks': 5,
                  'parts': [],
                },
              ]),
            ],
          },
        }),
        cbt: cbt,
      );
      await tester.tap(find.byKey(const ValueKey('paper-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('paper-send-cbt')));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 other question stays on the paper only'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-yes')));
      await tester.pumpAndSettle();
      expect(cbt.sent.single.prompt, _fractions['text']);
      await tester.tap(find.byKey(const ValueKey('section-add-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-cbt')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Week 3 quiz'));
      await tester.pumpAndSettle();
      expect(find.text('What is 7 × 8?'), findsOneWidget);
      expect(find.text('Not saved'), findsOneWidget);
    });

    testWidgets('fits a 360px phone', (tester) async {
      await open(
        tester,
        paperJson({
          'may': _may({'edit': true, 'submit': true, 'discard': true}),
          'content': {
            'sections': [
              _section([
                _fractions,
                {
                  'id': 'q2',
                  'type': 'matching',
                  'text': 'Match each shape to its sides.',
                  'left': ['Triangle', 'Square'],
                  'right': ['4', '3', '6'],
                  'answer': [1, 0],
                  'guide': '',
                  'marks': 2,
                },
                {
                  'id': 'q3',
                  'type': 'theory',
                  'text': r'A cone has radius \(r = 7\,\mathrm{cm}\).',
                  'guide': '',
                  'parts': [
                    {
                      'id': 'pa',
                      'text': 'Find its volume.',
                      'answer': r'\(\frac{1}{3}\pi r^2 h\)',
                      'guide': '',
                      'space': {'kind': 'lines', 'lines': 4},
                      'marks': 3,
                      'parts': [],
                    },
                    {
                      'id': 'pb',
                      'text': 'Draw it.',
                      'answer': '',
                      'guide': '',
                      'space': {'kind': 'graph', 'cm': 8},
                      'marks': 2,
                      'parts': [],
                    },
                  ],
                },
              ], title: 'Section A: Objective and theory'),
            ],
          },
        }),
        size: const Size(360, 2400),
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('paper-submit')), findsOneWidget);
    });
  });

  group('writing one question', () {
    late PaperQuestion? kept;

    Future<void> edit(WidgetTester tester, PaperQuestion question, {Size size = const Size(900, 2400)}) async {
      await _size(tester, size);
      kept = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => kept = await Navigator.of(context).push<PaperQuestion>(
                  MaterialPageRoute(builder: (_) => QuestionEditorPage(question: question, number: 1)),
                ),
                child: const Text('write'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('write'));
      await tester.pumpAndSettle();
    }

    Future<void> done(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('question-done')));
      await tester.pumpAndSettle();
    }

    testWidgets('maths goes in from the maths keys, between \\( and \\)', (tester) async {
      await edit(tester, PaperQuestion.blank(QuestionType.short));
      await tester.enterText(find.byKey(const ValueKey('question-text')), 'Simplify ');
      await tester.tap(find.byKey(const ValueKey('Question-maths')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey(r'maths-key-\frac{|}{}')));
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('maths-tex'))).controller!.text, r'\frac{}{}');
      await tester.enterText(find.byKey(const ValueKey('maths-tex')), r'\frac{3}{4} + \sqrt{16}');
      await tester.pump();
      expect(
        find.descendant(of: find.byKey(const ValueKey('maths-preview')), matching: find.byType(Math)),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('maths-insert')));
      await tester.pumpAndSettle();
      await done(tester);
      expect(kept!.text, r'Simplify \(\frac{3}{4} + \sqrt{16}\)');
    });

    testWidgets('maths SkulGen cannot print is refused before it goes in', (tester) async {
      await edit(tester, PaperQuestion.blank(QuestionType.short));
      await tester.tap(find.byKey(const ValueKey('Question-maths')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('maths-tex')), r'\input{secret}');
      await tester.pump();
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('maths-insert'))).onPressed, isNull);
    });

    testWidgets('each blank of a fill-in question gets its answer', (tester) async {
      await edit(tester, PaperQuestion.blank(QuestionType.fill));
      expect(find.byKey(const ValueKey('fill-answer-0')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('Question-blank')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fill-answer-1')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('fill-answer-0')), 'seven');
      await tester.enterText(find.byKey(const ValueKey('fill-answer-1')), 'eight');
      await done(tester);
      expect(kept!.fillAnswers, ['seven', 'eight']);
    });

    testWidgets('a theory question has parts (a), (b), and (b) has (i)', (tester) async {
      await edit(tester, PaperQuestion.blank(QuestionType.theory));
      await tester.enterText(find.byKey(const ValueKey('question-text')), 'A cone has radius 7 cm and height 24 cm.');
      await tester.enterText(find.byKey(const ValueKey('part-text-1-0')), 'Find its slant height.');
      await tester.tap(find.byKey(const ValueKey('part-add-1-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('part-text-1-1')), 'Find:');
      await tester.tap(find.byKey(const ValueKey('part-add-2-0')).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('part-text-2-0')), 'its volume.');
      await done(tester);
      final q = kept!;
      expect(q.parts.map((p) => p.text), ['Find its slant height.', 'Find:']);
      expect(q.parts[1].parts.single.text, 'its volume.');
      expect(q.totalMarks, 3);
      expect(q.toJson()['parts'], hasLength(2));
    });

    testWidgets('matching: taking an item out keeps the others as written', (tester) async {
      await edit(tester, PaperQuestion.blank(QuestionType.matching));
      await tester.tap(find.byKey(const ValueKey('left-add')));
      await tester.pumpAndSettle();
      for (final (i, v) in ['Lagos', 'Kano', 'Abuja'].indexed) {
        await tester.enterText(find.byKey(ValueKey('left-$i')), v);
      }
      await tester.tap(
        find.descendant(of: find.byKey(const ValueKey('left-row-0-3-2')), matching: find.byIcon(Icons.close)),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: find.byKey(const ValueKey('left-0')), matching: find.byType(EditableText)),
            )
            .controller
            .text,
        'Kano',
      );
      await done(tester);
      expect(kept!.left, ['Kano', 'Abuja']);
    });

    for (final type in QuestionType.values) {
      testWidgets('${type.label} fits a 360px phone', (tester) async {
        await edit(tester, PaperQuestion.blank(type), size: const Size(360, 2400));
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets("a paper's notification opens the paper", (tester) async {
    final server = FakeServer((request) async {
      final path = request.url.path;
      if (path.endsWith('/notifications/')) {
        return jsonResponse({
          'unread': 1,
          'notifications': [
            {
              'id': 7,
              'kind': 'question_paper_returned',
              'title': 'A paper came back',
              'message': 'Look at question 1.',
              'createdAt': '2027-01-01T10:00:00Z',
              'read': false,
              'data': {'paperId': 'p-1'},
            },
          ],
        });
      }
      if (path.contains('/notifications/')) return jsonResponse({'ok': true});
      return jsonResponse(paperJson({'returnReason': 'Question 1 has two right answers.'}));
    });
    final api = apiFor(server);
    final notifications = NotificationsController(api: api, store: MemorySyncStore());
    await tester.runAsync(() => notifications.refresh(teacher));
    await tester.pumpWidget(
      MaterialApp(
        home: PapersScope(
          api: PapersApi(api: api),
          child: NotificationsPage(notifications: notifications, membership: teacher),
        ),
      ),
    );
    await tester.tap(find.text('A paper came back'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('paper-returned')), findsOneWidget);
    expect(find.textContaining('two right answers'), findsOneWidget);
  });

  group('reviewers find papers in My Duties', () {
    Future<void> duties(WidgetTester tester, SchoolMembership who, PrintDatabase database) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MyDutiesPage(
              membership: who,
              repository: MyDutiesRepository(database: database, membership: who),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Map<String, Object?> job(SchoolMembership who, {String role = 'teacher', List<String> duties = const []}) => {
      'status': 'active',
      'membershipId': who.id,
      'role': role,
      'duties': duties,
    };

    testWidgets('the principal', (tester) async {
      await duties(tester, member(SchoolRole.principal), PrintDatabase());
      expect(find.byKey(const Key('papers-review-tile')), findsOneWidget);
    });

    testWidgets('a section head, and whoever was given papers.approve', (tester) async {
      final head = member(SchoolRole.teacher, id: 'm-head');
      await duties(tester, head, PrintDatabase()..put('owner_job_assignment', 'j-1', job(head, role: 'sectionHead')));
      expect(find.byKey(const Key('papers-review-tile')), findsOneWidget);
      final given = member(SchoolRole.staff, id: 'm-given');
      await duties(
        tester,
        given,
        PrintDatabase()..put('owner_job_assignment', 'j-2', job(given, duties: ['papers.approve'])),
      );
      expect(find.byKey(const Key('papers-review-tile')), findsOneWidget);
    });

    testWidgets('not a teacher with no such job', (tester) async {
      await duties(
        tester,
        teacher,
        PrintDatabase()..put('owner_job_assignment', 'j-3', job(teacher, duties: ['academics.teaching'])),
      );
      expect(find.byKey(const Key('papers-review-tile')), findsNothing);
    });
  });
}
