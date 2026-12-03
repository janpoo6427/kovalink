import "dart:ui" show Tristate;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'support/fake_kova_gateway.dart';

void main() {
  for (final width in [320.0, 412.0]) {
    for (final scale in [1.0, 1.6, 2.0]) {
      testWidgets(
        'card header icons $width text $scale preserve labels and geometry',
        (tester) async {
          tester.view.physicalSize = Size(width, 915);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final fake = FakeKovaGateway();
          final kova = KovaParamsController(
            clientFactory: (endpoint, onError) => KovaParamsClient.tryCreate(
              endpoint,
              transport: fake,
              onError: onError,
            ),
            pollInterval: null,
          );
          final settings = SettingsController(store: MemorySettingsStore());
          await kova.connect('http://127.0.0.1:18082');
          final semantics = tester.ensureSemantics();
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: AnimatedBuilder(
                  animation: Listenable.merge([kova, settings]),
                  builder: (context, _) => ListView(
                    children: [
                      for (final key in ['e2e.level', 'steering.always_on'])
                        KovaSettingTile(
                          setting: kova.document!.setting(key)!,
                          document: kova.document!,
                          controller: kova,
                          settings: settings,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final key in ['e2e.level', 'steering.always_on']) {
            final star = find.byKey(ValueKey('kova-favorite-$key'));
            final more = find.byKey(ValueKey('kova-more-$key'));
            final title = find.text(
              kova.document!.setting(key)!.title.resolve(defaultLocale: 'ko'),
            );
            expect(tester.widget(star), isA<IconButton>());
            expect(tester.widget(more), isA<IconButton>());
            for (final button in [star, more]) {
              expect(tester.getSize(button), const Size(48, 48));
              expect(
                tester.getRect(title).overlaps(tester.getRect(button)),
                isFalse,
              );
            }
            expect(tester.getTopLeft(star).dy, tester.getTopLeft(more).dy);
            expect(
              tester.getRect(star).right,
              lessThanOrEqualTo(tester.getRect(more).left),
            );
            expect(
              tester
                  .getSemantics(
                    find
                        .ancestor(
                          of: star,
                          matching: find.byType(MergeSemantics),
                        )
                        .first,
                  )
                  .getSemanticsData()
                  .tooltip,
              contains('즐겨찾기 추가'),
            );
            expect(
              tester
                      .getSemantics(
                        find
                            .ancestor(
                              of: star,
                              matching: find.byType(MergeSemantics),
                            )
                            .first,
                      )
                      .getSemanticsData()
                      .flagsCollection
                      .isToggled !=
                  Tristate.none,
              isTrue,
            );
            expect(
              tester.getSemantics(more).getSemanticsData().tooltip,
              contains('상세 · 편집'),
            );
          }
          expect(find.byType(Switch), findsNothing);
          expect(
            find.byKey(const ValueKey('kova-value-steering.always_on')),
            findsOneWidget,
          );
          expect(find.text('즐겨찾기 추가'), findsNothing);
          expect(find.text('상세 · 편집'), findsNothing);
          final star = find.byKey(const ValueKey('kova-favorite-e2e.level'));
          await tester.tap(star);
          await tester.pumpAndSettle();
          expect(settings.value.favoriteSettingKeys, {'e2e.level'});
          expect(
            tester
                .getSemantics(
                  find
                      .ancestor(of: star, matching: find.byType(MergeSemantics))
                      .first,
                )
                .getSemanticsData()
                .tooltip,
            contains('즐겨찾기 해제'),
          );
          expect(
            tester
                    .getSemantics(
                      find
                          .ancestor(
                            of: star,
                            matching: find.byType(MergeSemantics),
                          )
                          .first,
                    )
                    .getSemanticsData()
                    .flagsCollection
                    .isToggled ==
                Tristate.isTrue,
            isTrue,
          );
          await tester.tap(find.byKey(const ValueKey('kova-more-e2e.level')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('kova-setting-e2e.level-detail')),
            findsOneWidget,
          );
          await tester.pageBack();
          await tester.pumpAndSettle();
          final editToggle = find.byKey(
            const ValueKey('kova-more-steering.always_on'),
          );
          await tester.ensureVisible(editToggle);
          await tester.tap(editToggle);
          await tester.pumpAndSettle();
          final toggle = find.byKey(
            const ValueKey('kova-toggle-steering.always_on'),
          );
          expect(tester.widget<Switch>(toggle).onChanged, isNotNull);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(find.text('주행에 영향을 주는 설정'), findsOneWidget);
          await tester.tap(find.text('취소'));
          await tester.pumpAndSettle();
          expect(fake.posts, isEmpty);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          semantics.dispose();
          kova.dispose();
          settings.dispose();
        },
      );
    }
  }
}
