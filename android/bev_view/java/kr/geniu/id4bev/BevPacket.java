package kr.geniu.id4bev;

import java.util.zip.Inflater;
import java.util.zip.DataFormatException;

/** Bounded B1 decompression: reject truncated, oversized, and stalled input. */
final class BevPacket {
  static int inflate(Inflater inf, byte[] packet, int length, byte[] out) throws DataFormatException {
    inf.reset();
    inf.setInput(packet, 2, length - 2);
    int len = 0;
    while (!inf.finished()) {
      if (len == out.length) throw new DataFormatException("oversize");
      int n = inf.inflate(out, len, out.length - len);
      if (n == 0 && !inf.finished()) throw new DataFormatException("incomplete/stalled");
      len += n;
    }
    if (len == 0 || inf.getRemaining() != 0) throw new DataFormatException("empty/trailing");
    return len;
  }
}
