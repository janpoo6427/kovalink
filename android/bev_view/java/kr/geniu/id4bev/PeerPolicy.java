package kr.geniu.id4bev;

/** Literal IPv4 selection only. Address filtering is NOT UDP authentication. */
final class PeerPolicy {
  static boolean valid(String host) {
    if (host == null) return false;
    String[] parts = host.split("\\.", -1);
    if (parts.length != 4) return false;
    try {
      for (String p : parts) {
        int n = Integer.parseInt(p);
        if (n < 0 || n > 255 || !Integer.toString(n).equals(p)) return false;
      }
      int first = Integer.parseInt(parts[0]);
      return first > 0 && first < 224 && !host.endsWith(".255");
    } catch (NumberFormatException e) { return false; }
  }
  static boolean accepts(String expected, String actual) {
    return valid(expected) && expected.equals(actual);
  }
}
