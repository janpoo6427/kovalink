package kr.geniu.id4bev;

import android.content.Context;

import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.util.zip.GZIPInputStream;

/** assets 의 .gz 파일 읽기. Gradle 로 묶으면(KovaLink 모듈) 빌드 도구가 .gz 를 풀어 확장자 없이 넣으므로 그쪽도 찾는다. */
final class Assets {
  private Assets() { }

  /** 앞에서부터 있는 것 하나. */
  static InputStream gz(Context c, String... names) throws IOException {
    for (int i = 0; ; i++) {
      try { return gz(c, names[i]); } catch (FileNotFoundException e) { if (i == names.length - 1) throw e; }
    }
  }

  static InputStream gz(Context c, String name) throws IOException {
    try {
      return new GZIPInputStream(c.getAssets().open(name), 1 << 16);
    } catch (FileNotFoundException e) {
      return c.getAssets().open(name.substring(0, name.length() - 3));
    }
  }
}
