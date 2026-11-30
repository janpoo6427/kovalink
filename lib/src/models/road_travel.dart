/// Display-only distance for road markings when the Gateway omits odometer.
class RoadTravel {
  int? _timestamp;
  double _meters = 0;

  double update(
    int timestamp,
    double speed, {
    double? reported,
    bool reverse = false,
  }) {
    final previous = _timestamp;
    if (previous != null && timestamp <= previous) return _meters;
    _timestamp = timestamp;
    if (reported != null && reported.isFinite) {
      _meters = reported;
    } else if (previous != null && speed.isFinite && speed.abs() >= 0.05) {
      final elapsed = (timestamp - previous) / 1e9;
      if (elapsed > 0 && elapsed <= 0.25) {
        _meters += speed.abs() * elapsed * (reverse ? -1 : 1);
      }
    }
    return _meters;
  }

  void reset() {
    _timestamp = null;
    _meters = 0;
  }
}
