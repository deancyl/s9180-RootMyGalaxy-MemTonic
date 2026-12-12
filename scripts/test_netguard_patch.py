"""Regression tests for RMG NetGuard patch_clash() awk state machine.

Verifies:
1. Preserves domestic DoH URLs (https://223.5.5.5/dns-query, tls://223.5.5.5) when restoring AGH 127.0.0.1:5591.
2. Replaces GFW-blocked foreign DoH/DoT URLs (dns.cloudflare.com, 1.1.1.1, tls://1.1.1.1, 8.8.4.4) cleanly.
3. Handles single-quoted rules ('GEOIP,CN,DIRECT', 'MATCH,...'), inline & multiline fake-ip-filter, and top-level key resets.
4. Fallback (223.5.5.5) -> Restore (127.0.0.1:5591) round-trip is idempotent and valid YAML.
"""
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

NETGUARD_SH = Path(__file__).resolve().parent.parent / "modules" / "rmg_netguard" / "scripts" / "netguard.sh"

FIXTURE_YAML = """dns:
  enable: true
  append-system-dns: true
  nameserver:
    - 114.114.114.114
    - 223.5.5.5
  fallback:
    - https://1.1.1.1/dns-query
  nameserver-policy:
    '*.bestvmr.com': 'https://223.5.5.5/dns-query'
    '*.dot-cn.example': 'tls://223.5.5.5'
    '+.google.com': 'https://dns.cloudflare.com/dns-query'
    '+.openai.com': 'tls://1.1.1.1'
    '+.github.com': 'https://8.8.4.4/dns-query'
  fake-ip-filter:
    - '*.lan'
    - '*.local'
rules:
  - 'DOMAIN-SUFFIX,kfc.com.cn,DIRECT'
  - 'GEOIP,CN,DIRECT,no-resolve'
  - 'MATCH,Proxy'
rule-providers:
  demo:
    type: http
"""


def find_awk():
    for cand in (
        shutil.which("awk"),
        r"C:\Program Files\Git\usr\bin\awk.exe",
        r"C:\Program Files (x86)\Git\usr\bin\awk.exe",
    ):
        if cand and Path(cand).exists():
            return cand
    return None


def extract_awk_program():
    text = NETGUARD_SH.read_text(encoding="utf-8")
    m = re.search(r"awk -v ns=\"\$target_ns\" -v marker=\"\$PATCH_MARKER\" -v sq=\"'\" '\n(.*?)\n  ' \"\$CFG\"", text, re.S)
    assert m, "Failed to extract awk program from netguard.sh"
    return m.group(1)


def run_awk(awk_bin, prog, yaml_text, target_ns):
    with tempfile.TemporaryDirectory() as td:
        p_prog = Path(td) / "patch.awk"
        p_in = Path(td) / "in.yaml"
        p_prog.write_text(prog, encoding="utf-8", newline="\n")
        p_in.write_text(yaml_text, encoding="utf-8", newline="\n")
        r = subprocess.run(
            [awk_bin, "-v", f"ns={target_ns}", "-v", "marker=rmg_netguard_v321", "-v", r"sq=\047", "-f", p_prog.as_posix()],
            input=yaml_text,
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        if r.returncode != 0:
            raise RuntimeError(f"awk failed (rc={r.returncode}): {r.stderr}")
        return r.stdout


def main():
    awk_bin = find_awk()
    assert awk_bin, "No local awk binary found (install Git for Windows or provide awk in PATH)"
    prog = extract_awk_program()

    # 1. Patch to AGH (127.0.0.1:5591)
    out_agh = run_awk(awk_bin, prog, FIXTURE_YAML, "127.0.0.1:5591")
    assert "https://127.0.0.1:5591/dns-query" not in out_agh, "BUG: corrupted https://223.5.5.5/dns-query!"
    assert "tls://127.0.0.1:5591" not in out_agh, "BUG: corrupted tls://223.5.5.5!"
    assert "'*.bestvmr.com': 'https://223.5.5.5/dns-query'" in out_agh, "Domestic DoH URL not preserved!"
    assert "'*.dot-cn.example': 'tls://223.5.5.5'" in out_agh, "Domestic DoT URL not preserved!"
    assert "dns.cloudflare.com" not in out_agh and "tls://1.1.1.1" not in out_agh and "8.8.4.4" not in out_agh
    assert "'+.samsungconnectivity.com'" in out_agh
    assert "IP-CIDR,0.0.0.0/32,REJECT" in out_agh
    assert "no-resolve" not in out_agh
    assert "append-system-dns: false" in out_agh

    # 2. Fallback to 223.5.5.5, then restore back to 127.0.0.1:5591 (must be idempotent!)
    out_fb = run_awk(awk_bin, prog, out_agh, "223.5.5.5")
    assert "127.0.0.1:5591" not in out_fb
    assert "'*.bestvmr.com': 'https://223.5.5.5/dns-query'" in out_fb
    out_restored = run_awk(awk_bin, prog, out_fb, "127.0.0.1:5591")
    assert "https://127.0.0.1:5591/dns-query" not in out_restored, "BUG: round-trip corrupted domestic DoH!"
    assert out_restored == out_agh, f"Round-trip not idempotent!\n--- A ---\n{out_agh}\n--- B ---\n{out_restored}"

    # 3. Validate YAML syntax if PyYAML available
    try:
        import yaml
        yaml.safe_load(out_agh)
        yaml.safe_load(out_fb)
        yaml.safe_load(out_restored)
        print("[PASS] PyYAML syntax check passed on all outputs")
    except ImportError:
        print("[INFO] PyYAML not installed; skipped YAML parse check")

    print("[PASS] All RMG NetGuard patch_clash() regression tests passed!")


if __name__ == "__main__":
    main()
