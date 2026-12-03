import "dart:math" as math;

/// Keep a newly required wider field while telemetry objects disappear/reappear.
/// Reset on viewport/layout/model changes, not on each telemetry frame. Widening
/// is immediate so smoothing never leaves a known vehicle behind an overlay.
class ViewportFit {
  Object? _layout;
  double? _fit;

  double update(Object layout, double target) {
    if (_layout != layout || _fit == null) {
      _layout = layout;
      _fit = target;
    } else {
      _fit = math.min(_fit!, target);
    }
    return _fit!;
  }

  void reset() {
    _layout = null;
    _fit = null;
  }
}
