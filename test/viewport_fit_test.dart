import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/scene3d/viewport_fit.dart";

void main() {
  test("disappearing objects cannot pump the camera zoom", () {
    final fit = ViewportFit();
    expect(fit.update((640, 336), .7), .7);
    expect(fit.update((640, 336), .5), .5);
    for (final target in [.7, .6, .5, .7]) {
      expect(fit.update((640, 336), target), .5);
    }
    expect(fit.update((640, 336), .4), .4);
  });
  test("rotation and explicit mode reset restore a fresh fit", () {
    final fit = ViewportFit();
    fit.update((640, 336), .4);
    expect(fit.update((336, 640), .8), .8);
    fit.reset();
    expect(fit.update((336, 640), .9), .9);
  });
}
