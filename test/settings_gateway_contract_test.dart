import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'support/fake_kova_gateway.dart';

Map<String, dynamic> item(
  String key,
  int order, {
  String group = 'g',
  String? parent,
  String visibility = 'shown',
}) => {
  'key': key,
  'groupId': group,
  'order': order,
  'title': {'ko': key},
  'type': 'enum',
  'options': [0, 1, 2],
  'optionTitles': {
    '0': {'ko': '끄기'},
    '1': {'ko': '수동'},
    '2': {'ko': '자동'},
  },
  'value': 2,
  'defaultValue': 2,
  'access': 'readWrite',
  'availability': 'available',
  'risk': 'display',
  'applyPolicy': 'immediate',
  'visibility': visibility,
  'parent': parent,
};
Map<String, dynamic> catalog(List<Map<String, dynamic>> items) => {
  'schemaVersion': 1,
  'revision': 0,
  'groups': [
    {'id': 'g', 'order': 0, 'title': '그룹'},
    {'id': 'h', 'order': 1, 'title': '다른 그룹'},
  ],
  'conditions': [
    {
      'id': 'condition',
      'title': {'ko': '조건'},
      'guide': {'ko': '서버 안내'},
    },
  ],
  'settings': items,
};
KovaParamsController controller(FakeKovaGateway fake) => KovaParamsController(
  pollInterval: null,
  clientFactory: (endpoint, onError) =>
      KovaParamsClient.tryCreate(endpoint, transport: fake, onError: onError),
);
void main() {
  testWidgets(
    'stale pending and future runtime cannot show active status row',
    (t) async {
      final raw = item('runtime', 0)
        ..['runtimeStates'] = [
          {'title': '서버 기능', 'state': 'active'},
        ];
      final fake = FakeKovaGateway(catalog: catalog([raw]));
      final c = controller(fake);
      addTearDown(c.dispose);
      await c.connect('http://127.0.0.1:18082');
      Future<void> pump() async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: KovaSettingTile(
                  setting: c.document!.setting('runtime')!,
                  document: c.document!,
                  controller: c,
                  detail: true,
                ),
              ),
            ),
          ),
        );
        await t.pump(const Duration(seconds: 1));
      }

      await pump();
      expect(find.text('서버 기능 · 활성'), findsOneWidget);
      c.lastReadAt = DateTime.now().subtract(const Duration(seconds: 7));
      await pump();
      expect(find.text('서버 기능 · 활성'), findsNothing);
      c.lastReadAt = DateTime.now().add(const Duration(seconds: 20));
      await pump();
      expect(find.text('서버 기능 · 활성'), findsNothing);
      c.lastReadAt = DateTime.now();
      c.pending['runtime'] = 1;
      await pump();
      expect(find.text('서버 기능 · 활성'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'choice sheet surviving hidden detail disposal causes no error or POST',
    (t) async {
      final raw = item('choice', 0);
      final fake = FakeKovaGateway(catalog: catalog([raw]));
      final c = controller(fake);
      addTearDown(c.dispose);
      await c.connect('http://127.0.0.1:18082');
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: KovaSettingTile(
                setting: c.document!.setting('choice')!,
                document: c.document!,
                controller: c,
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const ValueKey('kova-more-choice')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('kova-choice-choice')));
      await t.tap(find.byKey(const ValueKey('kova-choice-choice')));
      await t.pumpAndSettle();
      raw['visibility'] = 'conditionHidden';
      await c.refresh();
      await t.pump();
      await t.tap(find.byKey(const ValueKey('kova-option-choice-1')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(fake.posts, isEmpty);
      expect(fake.valueOf('choice'), 2);
      await t.pumpWidget(const SizedBox());
    },
  );

  test('titleless hiddenBy evidence preserves setting equals and state', () {
    final raw = item('evidence', 0)
      ..['hiddenBy'] = [
        {'setting': 'parent', 'equals': 2, 'state': 'unmet'},
      ];
    final setting = KovaParamSetting.parse(raw);
    expect(setting.hiddenBy.single, {
      'setting': 'parent',
      'equals': 2,
      'state': 'unmet',
    });
  });

  test(
    'parent ordering crosses groups and bundle boundaries without losing rows',
    () {
      final json = catalog([
        item('child', 0, group: 'h', parent: 'parent'),
        item('other', 1),
        item('parent', 5),
        item('grandchild', -1, parent: 'child'),
      ]);
      json['bundles'] = [
        {'id': 'bundle', 'groupId': 'g', 'order': 3, 'title': '묶음'},
      ];
      (json['settings'] as List)[2]['bundleId'] = 'bundle';
      final d = KovaParamsDocument.fromJson(json);
      expect(d.groups.single.entries.map((e) => e.id), [
        'other',
        'parent',
        'child',
        'grandchild',
      ]);
      expect(d.groups.single.settings.map((s) => s.key), [
        'other',
        'parent',
        'child',
        'grandchild',
      ]);
      expect(d.conditions.single['id'], 'condition');
    },
  );
  test(
    'cycles, missing and hidden parents preserve every shown row exactly once',
    () {
      final d = KovaParamsDocument.fromJson(
        catalog([
          item('a', 0, parent: 'b'),
          item('b', 1, parent: 'a'),
          item('c', 2, parent: 'missing'),
          item('d', 3, parent: 'hidden'),
          item('hidden', 4, visibility: 'conditionHidden'),
        ]),
      );
      expect(d.groups.single.entries.map((e) => e.id), ['a', 'b', 'c', 'd']);
      expect(d.settings['hidden']!.value, 2);
    },
  );
  test(
    'hidden option keeps saved value and labels while forbidding new selection',
    () {
      final raw = item('choice', 0)
        ..['hiddenOptions'] = [
          {
            'value': 2,
            'visibility': 'unsupported',
            'guide': {'ko': 'BSM 필요'},
          },
        ];
      final s = KovaParamSetting.parse(raw);
      expect(s.value, 2);
      expect(s.describe(2), '자동');
      expect(s.control, KovaParamControl.choice);
      expect(s.selectableOptions.map((o) => o.value), [0, 1]);
      expect(s.check(2), isNull);
      expect(s.checkSelection(2), isNotNull);
      expect(s.checkSelection(1), isNull);
      final typed = KovaParamSetting.parse(
        item('typed', 0)
          ..['hiddenOptions'] = [
            {'value': '2'},
          ],
      );
      expect(typed.selectableOptions.map((o) => o.value), [0, 1, 2]);
    },
  );
  test(
    'binary enum with one hidden option cannot bypass filtering through a toggle',
    () {
      final s = KovaParamSetting.parse(
        item('binary', 0)..addAll({
          'options': [0, 1],
          'control': 'switch',
          'value': 1,
          'hiddenOptions': [
            {'value': 1},
          ],
        }),
      );
      expect(s.control, KovaParamControl.choice);
      expect(s.value, 1);
    },
  );
  test(
    'refresh-time visibility and hiddenOptions changes prevent POST',
    () async {
      for (final hideSetting in [true, false]) {
        final raw = item('choice', 0);
        final fake = FakeKovaGateway(catalog: catalog([raw]));
        final c = controller(fake);
        await c.connect('http://127.0.0.1:18082');
        if (hideSetting) {
          raw['visibility'] = 'conditionHidden';
        } else {
          raw['hiddenOptions'] = [
            {'value': 1},
          ];
        }
        await c.setValue('choice', 1);
        expect(fake.posts, isEmpty);
        expect(fake.valueOf('choice'), 2);
        c.dispose();
      }
    },
  );
  testWidgets(
    'choice sheet hides automatic but shows its saved label and gateway guide',
    (t) async {
      final raw = item('choice', 0)
        ..['hiddenOptions'] = [
          {
            'value': 2,
            'visibility': 'unsupported',
            'guide': {'ko': 'BSM 필요'},
          },
        ];
      final fake = FakeKovaGateway(catalog: catalog([raw]));
      final c = controller(fake);
      addTearDown(c.dispose);
      await c.connect('http://127.0.0.1:18082');
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: KovaSettingTile(
                setting: c.document!.setting('choice')!,
                document: c.document!,
                controller: c,
                detail: true,
              ),
            ),
          ),
        ),
      );
      expect(find.text('BSM 필요'), findsOneWidget);
      final choice = find.byKey(const ValueKey('kova-choice-choice'));
      await t.ensureVisible(choice);
      await t.tap(choice);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('kova-option-choice-2')), findsNothing);
      expect(
        find.byKey(const ValueKey('kova-option-choice-1')),
        findsOneWidget,
      );
      expect(fake.posts, isEmpty);
      expect(fake.valueOf('choice'), 2);
      await t.pumpWidget(const SizedBox());
    },
  );
}
