#!/usr/bin/env python3
"""Host checks of production peer/inflate code; not Android render proof."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
java = root / 'android/bev_view/java/kr/geniu/id4bev'
with tempfile.TemporaryDirectory(prefix='kova-bev-host-') as temp:
    p = Path(temp)
    test = p / 'NativeBevHostTest.java'
    test.write_text(r'''
package kr.geniu.id4bev;
import java.util.Arrays;
import java.util.zip.*;
public class NativeBevHostTest {
  static void check(boolean value) { if (!value) throw new AssertionError(); }
  public static void main(String[] args) throws Exception {
    check(PeerPolicy.accepts("100.90.80.70", "100.90.80.70"));
    for (String bad : new String[]{"", "example.com", "255.255.255.255", "224.1.1.1", "0.0.0.0", "192.168.1.255", "192.168.01.2", "::1", "192.168.1.300"})
      check(!PeerPolicy.valid(bad));
    check(!PeerPolicy.accepts("100.90.80.70", "100.90.80.71"));
    byte[] raw = "{\"ego\":{\"spd\":1}}".getBytes("UTF-8");
    Deflater zip = new Deflater(); zip.setInput(raw); zip.finish();
    byte[] packet = new byte[2048]; packet[0]='B'; packet[1]='1';
    int length = 2 + zip.deflate(packet,2,packet.length-2); zip.end();
    Inflater inf = new Inflater(); byte[] out = new byte[65536];
    int size = BevPacket.inflate(inf,packet,length,out);
    check(Arrays.equals(raw,Arrays.copyOf(out,size)));
    for (int n : new int[]{2,3,length-1,length+1}) {
      try { BevPacket.inflate(inf,packet,n,out); throw new AssertionError("accepted malformed"); }
      catch (DataFormatException expected) {}
    }
    try { BevPacket.inflate(inf,packet,length,new byte[2]); throw new AssertionError("accepted oversized"); }
    catch (DataFormatException expected) {}
    inf.end();
    System.out.println("PASS peer filter + valid/truncated/stalled/oversized/trailing B1 inflation");
  }
}
''')
    subprocess.run(['javac','-d',temp,str(java/'PeerPolicy.java'),str(java/'BevPacket.java'),str(test)],check=True)
    subprocess.run(['java','-cp',temp,'kr.geniu.id4bev.NativeBevHostTest'],check=True,timeout=10)
source=(java/'UdpSource.java').read_text()
plugin=(java/'KovaBevPlugin.java').read_text()
assert 'private volatile boolean on = false' in source
assert 'while (!on || expectedPeer.isEmpty())' in source
assert 'PeerPolicy.accepts(selected, p.getAddress().getHostAddress())' in source
assert 'if (!on || epoch != generation || !selected.equals(expectedPeer)) continue' in source
assert 'if (s != null) s.close()' in source
assert '255.255.255.255' not in source and 'getDhcpInfo' not in source
assert 'source.setOn(front && sink != null)' in plugin
assert 'source.setOn(false); source.setPeer("")' in plugin
assert 'KovaBevVision' not in (java/'KovaBevSource.java').read_text()
print('PASS lifecycle/selection source invariants (not Android execution)')

gateway=(java/'KovaBevSource.java').read_text()
assert 'udp.setOn(on)' not in gateway and 'udp.setOn(true)' not in gateway
assert 'udp.setOn(false); // Native gateway bridge is the only active source.' in gateway
assert 'age < 1500' in gateway
assert 'gatewayFrame = null; gatewayMs = -1; guide = null;' in gateway
assert 'if (!next.gatewayFrame)' in gateway
print('PASS gateway-only source freshness/clear/no-UDP invariants')

# Optional established org.json implementation for host execution of Android parser.
# Download once outside the repo: Maven org.json:json:20240303, set BEV_JSON_JAR.
import os
jar=Path(os.environ.get("BEV_JSON_JAR", str(Path.home()/"kova/toolchain/bev-host/json-20240303.jar")))
if not jar.is_file(): raise SystemExit("Set BEV_JSON_JAR to org.json:json:20240303 for native parser tests")
with tempfile.TemporaryDirectory(prefix="kova-bev-parser-") as temp:
    sources=[java/(n+".java") for n in ["Frame","World","Surround","Guide","GatewayNav"]]
    subprocess.run(["javac","-cp",str(jar),"-d",temp,*map(str,sources),str(root/"tool/bev/GatewayContractTest.java")],check=True)
    subprocess.run(["java","-cp",temp+os.pathsep+str(jar),"kr.geniu.id4bev.GatewayContractTest"],check=True,timeout=10)
