import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_theme.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/road_scene.dart';
import '../../test/cluster_lane_change_test.dart' as fixture;
import 'shot_support.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('readable display status matrix $dark', (t) async {
      await loadReviewFonts();
      t.view.physicalSize = const Size(640, 520);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final key = GlobalKey();
      final scenes = <String, RoadScene>{
        'both available': fixture.scene(
          cluster: {
            ...fixture.state(),
            'leftAvailable': true,
            'rightAvailable': true,
          },
        ),
        'left starting / right available': fixture.scene(
          cluster: {
            ...fixture.state(left: true),
            'leftAvailable': true,
            'rightAvailable': true,
          },
        ),
        'left unavailable / right unknown': fixture.scene(
          cluster: {...fixture.state(), 'leftAvailable': false},
        ),
        'old four-field': fixture.scene(cluster: fixture.state()),
        'stale': RoadScene.unavailable,
      };
      await t.pumpWidget(
        MaterialApp(
          theme: dark
              ? ThemeData.dark().copyWith(
                  textTheme: ThemeData.dark().textTheme.apply(
                    fontFamily: "Roboto",
                  ),
                )
              : KovaTheme.light(),
          home: RepaintBoundary(
            key: key,
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    const Text('SYNTHETIC DISPLAY REVIEW · NOT LIVE'),
                    for (final entry in scenes.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            SizedBox(width: 250, child: Text(entry.key)),
                            SizedBox(
                              width: 300,
                              height: 44,
                              child: SignalPill(
                                scene: entry.value,
                                compact: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                    const Text('차선 상태는 로드뷰 차선 색으로 표시 · 방향지시등은 기존 동작 유지'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await saveBoundary(t, key, 'status-${dark ? 'dark' : 'light'}');
    });
  }
}
