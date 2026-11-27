// Renders key screens at phone and tablet sizes to PNGs for visual review:
//   flutter test test/screens_test.dart --update-goldens
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:scriptmark/marking/engine.dart';
import 'package:scriptmark/models.dart';
import 'package:scriptmark/screens/home.dart';
import 'package:scriptmark/screens/marked_copy.dart';
import 'package:scriptmark/screens/scheme_detail.dart';
import 'package:scriptmark/screens/script_review.dart';
import 'package:scriptmark/screens/scheme_editor.dart';
import 'package:scriptmark/store.dart';
import 'package:scriptmark/theme.dart';

Future<void> _fonts() async {
  for (final f in [('Caveat', 'Caveat-SemiBold.ttf'), ('Kalam', 'Kalam-Regular.ttf')]) {
    await (FontLoader(f.$1)..addFont(Future.value(ByteData.view(File('assets/fonts/${f.$2}').readAsBytesSync().buffer)))).load();
  }
  final jak = FontLoader('PlusJakartaSans');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    jak.addFont(Future.value(ByteData.view(File('assets/fonts/PlusJakartaSans-$w.ttf').readAsBytesSync().buffer)));
  }
  await jak.load();
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '/opt/dev/flutter';
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.view(
        File('$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer)));
  await icons.load();
}

AppStore _demo() {
  final s = AppStore();
  final bio = Scheme(title: 'Integrated Science — End of Term', subject: 'Science', className: 'SHS 2B', colorIndex: 0, questions: [
    Question(number: '1', type: QuestionType.mcq, answer: 'B'),
    Question(number: '2', type: QuestionType.mcq, answer: 'D'),
    Question(number: '3', type: QuestionType.trueFalse, answer: 'False'),
    Question(number: '4', type: QuestionType.numeric, answer: '9.8', tolerance: 0.1, marks: 2),
    Question(number: '5', type: QuestionType.keywords, marks: 3, keywords: [
      KeywordPoint(text: 'chlorophyll'),
      KeywordPoint(text: 'sunlight|light energy'),
      KeywordPoint(text: 'carbon dioxide|co2'),
    ]),
    Question(number: '6', type: QuestionType.manual, marks: 4, guidance: 'Explain the water cycle', ao: {'AO1': 1, 'AO3': 2, 'AO4': 1}),
  ]);
  final maths = Scheme(title: 'Core Maths Quiz 3', subject: 'Mathematics', className: 'SHS 1A', colorIndex: 1, questions: [
    for (var i = 1; i <= 10; i++) Question(number: '$i', type: QuestionType.mcq, answer: 'ABCD'[i % 4]),
  ]);
  final eng = Scheme(title: 'English Comprehension', subject: 'English', className: 'JHS 3', colorIndex: 4, questions: [
    Question(number: '1', type: QuestionType.exact, answer: 'Accra'),
  ]);
  s.schemes = [bio, maths, eng];
  final names = ['Ama Mensah', 'Kofi Boateng', 'Yaw Owusu', 'Abena Asante', 'Kwame Darko'];
  final answers = [
    ['B', 'D', 'F', '9.81', 'Plants use sunlight, chlorophyll and CO2', ''],
    ['B', 'A', 'False', '10', 'needs light energy and chlorophyl', ''],
    ['C', 'D', 'True', '9.8', 'water and sunlight', ''],
    ['B', 'D', 'F', '9.7', 'chlorophyll traps sunlight', ''],
    ['A', 'C', 'T', '8', 'food', ''],
  ];
  for (var i = 0; i < names.length; i++) {
    final sc = StudentScript(schemeId: bio.id, studentName: names[i], source: 'typed');
    for (var j = 0; j < bio.questions.length; j++) {
      sc.resultFor(bio.questions[j].id).studentAnswer = answers[i][j];
    }
    MarkingEngine.markScript(bio, sc);
    if (i < 3) {
      sc.resultFor(bio.questions[5].id)
        ..setAo('AO1', 1)
        ..setAo('AO3', 2.0 - i)
        ..setAo('AO4', i == 0 ? 1 : 0);
    }
    s.scripts.add(sc);
  }
  for (var i = 0; i < 3; i++) {
    final sc = StudentScript(schemeId: maths.id, studentName: names[i]);
    for (final q in maths.questions) {
      sc.resultFor(q.id).studentAnswer = i == 0 ? q.answer : 'A';
    }
    MarkingEngine.markScript(maths, sc);
    s.scripts.add(sc);
  }
  s.settings.teacherName = 'Mr. John';
  return s;
}

Widget _app(AppStore s, Widget home, {Brightness b = Brightness.light}) => ChangeNotifierProvider.value(
      value: s,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(b), home: home),
    );

void main() {
  setUpAll(_fonts);
  const phone = Size(412, 915);
  const tablet = Size(1280, 800);

  Future<void> shot(WidgetTester t, Widget w, Size size, String name) async {
    t.view.physicalSize = size * 2;
    t.view.devicePixelRatio = 2;
    await t.pumpWidget(w);
    await t.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
    t.view.reset();
  }

  testWidgets('home', (t) async {
    final s = _demo();
    await shot(t, _app(s, const HomeScreen()), phone, 'home_phone');
    await shot(t, _app(s, const HomeScreen()), tablet, 'home_tablet');
    await shot(t, _app(s, const HomeScreen(), b: Brightness.dark), phone, 'home_phone_dark');
  });
  testWidgets('scheme detail', (t) async {
    final s = _demo();
    await shot(t, _app(s, SchemeDetailScreen(schemeId: s.schemes[0].id)), phone, 'detail_phone');
    await shot(t, _app(s, SchemeDetailScreen(schemeId: s.schemes[0].id)), tablet, 'detail_tablet');
  });
  testWidgets('review', (t) async {
    final s = _demo();
    await shot(t, _app(s, ScriptReviewScreen(scriptId: s.scripts[1].id)), phone, 'review_phone');
  });
  testWidgets('editor', (t) async {
    final s = _demo();
    await shot(t, _app(s, SchemeEditorScreen(scheme: s.schemes[0])), phone, 'editor_phone');
    await shot(t, _app(s, SchemeEditorScreen(scheme: s.schemes[0])), tablet, 'editor_tablet');
  });
  testWidgets('marked copy', (t) async {
    final s = _demo();
    await shot(t, _app(s, MarkedCopyScreen(scriptId: s.scripts[1].id)), phone, 'marked_phone');
    await shot(t, _app(s, MarkedCopyScreen(scriptId: s.scripts[1].id)), tablet, 'marked_tablet');
  });
  testWidgets('empty home', (t) async {
    await shot(t, _app(AppStore(), const HomeScreen()), phone, 'home_empty');
  });
}
