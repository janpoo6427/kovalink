import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/widgets/format_bytes.dart';

void main() {
  test('decimal file sizes and rounded unit boundaries', () {
    const cases = <int, String>{
      0: '0 B',
      999: '999 B',
      1000: '1 KB',
      1500: '1.5 KB',
      999949: '999.9 KB',
      999950: '1 MB',
      1000000: '1 MB',
      1500000: '1.5 MB',
      1000000000: '1 GB',
      2500000000: '2.5 GB',
      1000000000000: '1 TB',
    };
    for (final item in cases.entries) {
      expect(formatBytes(item.key), item.value);
    }
  });
  test('unknown sizes are not shown as zero', () {
    for (final value in [null, -1, '1000', double.nan]) {
      expect(formatBytes(value), '크기 미확인');
    }
    expect(formatBytes(null, unknown: '전체 크기 미확인'), '전체 크기 미확인');
  });
}
