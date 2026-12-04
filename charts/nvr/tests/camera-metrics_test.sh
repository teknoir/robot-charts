#!/usr/bin/env bash
# Tests camera-metrics.sh, the script the nvr chart ships in the relay ConfigMap (templates/live_configmap.yaml).
#
# The script is extracted from the template (no helm needed) and run for one publish() iteration with fake `wget` and
# `mosquitto_pub` on PATH: the fake wget prints a /metrics fixture, the fake mosquitto_pub appends the -m payload to a
# file. The published document is then checked with python3 and json.loads.
#
# It runs the host's sh and awk (dash/bash with gawk or mawk), not the busybox of the sidecar image; the script sticks to
# POSIX sh and POSIX awk so both behave alike.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
chart="$(cd "$here/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

failures=0
fail() {
  echo "FAIL $*"
  failures=$((failures + 1))
}

# --- The script under test, extracted from the ConfigMap template (the block has no template actions inside) --------
python3 - "$chart/templates/live_configmap.yaml" "$tmp/camera-metrics.sh" <<'PY'
import sys

src, dst = sys.argv[1], sys.argv[2]
out, inside = [], False
with open(src, encoding="utf-8") as fh:
    for line in fh.read().splitlines():
        if not inside:
            if line.strip() == "camera-metrics.sh: |":
                inside = True
            continue
        if line == "":
            out.append("")
            continue
        if line.startswith("    "):
            out.append(line[4:])
            continue
        break
if not inside or not out:
    sys.exit(f"camera-metrics_test: no camera-metrics.sh block in {src}")
if out[0] != "#!/bin/sh":
    sys.exit(f"camera-metrics_test: camera-metrics.sh does not start with #!/bin/sh: {out[0]!r}")
with open(dst, "w", encoding="utf-8") as fh:
    fh.write("\n".join(out) + "\n")
PY

sh -n "$tmp/camera-metrics.sh" || fail "the extracted script does not parse"

# One iteration: the script with its publishing loop cut off, then a single publish() call.
sed '/^while :; do$/,$d' "$tmp/camera-metrics.sh" >"$tmp/one.sh"
if grep -q '^while :; do$' "$tmp/one.sh"; then
  fail "could not cut the publishing loop off the script"
fi
echo publish >>"$tmp/one.sh"

mkdir -p "$tmp/bin"
cat >"$tmp/bin/wget" <<'SH'
#!/bin/sh
cat "$WGET_FIXTURE"
exit "${WGET_EXIT:-0}"
SH
cat >"$tmp/bin/mosquitto_pub" <<'SH'
#!/bin/sh
payload=""
while [ $# -gt 0 ]; do
  if [ "$1" = "-m" ]; then
    shift
    payload="$1"
  fi
  shift
done
printf '%s\n' "$payload" >>"$PUB_FILE"
SH
chmod +x "$tmp/bin/wget" "$tmp/bin/mosquitto_pub"

cat >"$tmp/check.py" <<'PY'
import json
import re
import sys

METRIC_ID = re.compile(r"^[a-zA-Z_:][a-zA-Z0-9_:]*$")


def main(argv):
    failures = 0

    def bad(message):
        nonlocal failures
        failures += 1
        print(f"FAIL {message}")

    with open(argv[0], encoding="utf-8") as fh:
        lines = [line for line in fh.read().splitlines() if line]
    if len(lines) != 1:
        bad(f"expected one published document, found {len(lines)}")
        return 1
    try:
        doc = json.loads(lines[0])
    except ValueError as exc:
        bad(f"published document is not valid JSON: {exc}")
        return 1
    metrics = doc.get("spec", {}).get("metrics")
    if not isinstance(metrics, list):
        bad(f"spec.metrics is not a list: {metrics!r}")
        return 1

    got = {}
    for metric in metrics:
        metric_id = metric.get("metricId")
        camera = (metric.get("labels") or {}).get("camera")
        value = metric.get("value")
        if not isinstance(metric_id, str) or not METRIC_ID.match(metric_id):
            bad(f"metric id {metric_id!r} does not match {METRIC_ID.pattern}")
        if not isinstance(value, int) or isinstance(value, bool):
            bad(f"{metric_id} {camera}: value {value!r} is not an integer")
        if (metric_id, camera) in got:
            bad(f"{metric_id} {camera}: published twice")
        got[(metric_id, camera)] = value

    for check in argv[1:]:
        kind, _, rest = check.partition(":")
        if kind == "present":
            key, _, want = rest.rpartition("=")
            metric_id, _, camera = key.partition("/")
            if (metric_id, camera) not in got:
                bad(f"{metric_id} {camera}: expected {want}, not published")
            elif got[(metric_id, camera)] != int(want):
                bad(f"{metric_id} {camera}: expected {want}, got {got[(metric_id, camera)]}")
        elif kind == "absent":
            metric_id, _, camera = rest.partition("/")
            if (metric_id, camera) in got:
                bad(f"{metric_id} {camera}: expected absent, got {got[(metric_id, camera)]}")
        elif kind == "count":
            if len(metrics) != int(rest):
                bad(f"expected {rest} metrics, got {len(metrics)}")
        else:
            bad(f"unknown check {check!r}")

    if not failures:
        print("PASS " + " ".join(argv[1:]))
    return 1 if failures else 0


sys.exit(main(sys.argv[1:]))
PY

# One publish() iteration: fixture, wget exit code, CAMERA_PATHS, LIVE_PATHS.
published="$tmp/published"
run_publish() {
  rm -f "$published"
  if ! env PATH="$tmp/bin:$PATH" \
    WGET_FIXTURE="$1" WGET_EXIT="$2" PUB_FILE="$published" \
    RELAY_METRICS_URL="http://127.0.0.1:9998/metrics" \
    MQTT_HOST=mqtt.test MQTT_PORT=1883 MQTT_TOPIC=toe/state/nvr-live/cameras \
    CAMERA_PATHS="$3" LIVE_PATHS="$4" \
    timeout 20 sh "$tmp/one.sh" >"$tmp/out" 2>&1; then
    fail "publish iteration exited non-zero: $(tr '\n' ' ' <"$tmp/out")"
  fi
}

check() {
  python3 "$tmp/check.py" "$published" "$@" || failures=$((failures + 1))
}

# A relay-only camera with two reader types, an NVR camera with no readers line, a path the relay does not serve and a
# not-ready path whose readers line carries the reader count, and cam10 (not live) whose name has cam1 as a prefix and
# must not leak into cam1's figures.
cat >"$tmp/metrics.txt" <<'EOF'
paths{name="cam1",state="ready"} 1
paths_readers{name="cam1",readerType="rtspSession",state="ready"} 1
paths_readers{name="cam1",readerType="webRTCSession",state="ready"} 2
paths_inbound_bytes{name="cam1",state="ready"} 493466
paths_outbound_bytes{name="cam1",state="ready"} 1158309
paths{name="cam2",state="ready"} 1
paths{name="cam4",state="notReady"} 1
paths_readers{name="cam4",readerType="rtspSession",state="notReady"} 4
paths{name="cam10",state="ready"} 1
paths_readers{name="cam10",readerType="webRTCSession",state="ready"} 9
paths_inbound_bytes{name="cam10",state="ready"} 111
paths_outbound_bytes{name="cam10",state="ready"} 222
paths{name="cam5",state="notReady"} 1
EOF
: >"$tmp/empty.txt"

# 1. Readers sum over reader types; a paths-only camera reads 0; a missing bytes family is omitted, not 0; a path that
# is not ready reports camera_up 0.
run_publish "$tmp/metrics.txt" 0 "cam1 cam5" "cam1 cam2 cam3 cam4"
check \
  "present:camera_up/cam1=1" \
  "present:camera_up/cam5=0" \
  "present:camera_live_readers/cam1=3" \
  "present:camera_live_bytes_sent_total/cam1=1158309" \
  "present:camera_live_bytes_received_total/cam1=493466" \
  "present:camera_live_readers/cam2=0" \
  "absent:camera_live_bytes_sent_total/cam2" \
  "absent:camera_live_bytes_received_total/cam2" \
  "present:camera_live_readers/cam4=4" \
  "absent:camera_live_readers/cam10" \
  "absent:camera_live_readers/cam3" \
  "absent:camera_live_bytes_sent_total/cam3" \
  "absent:camera_up/cam2" \
  "absent:camera_up/cam3" \
  "absent:camera_up/cam4" \
  "count:7"

# 2. NVR-only cameras (not in CAMERA_PATHS) get live entries but no camera_up.
run_publish "$tmp/metrics.txt" 0 "" "cam1 cam2"
check \
  "absent:camera_up/cam1" \
  "absent:camera_up/cam2" \
  "present:camera_live_readers/cam1=3" \
  "present:camera_live_bytes_sent_total/cam1=1158309" \
  "present:camera_live_bytes_received_total/cam1=493466" \
  "count:4"

# 3. When /metrics cannot be read only the camera_up entries remain, all 0.
run_publish "$tmp/empty.txt" 1 "cam1 cam2" "cam1 cam2"
check \
  "present:camera_up/cam1=0" \
  "present:camera_up/cam2=0" \
  "absent:camera_live_readers/cam1" \
  "absent:camera_live_bytes_sent_total/cam1" \
  "absent:camera_live_bytes_received_total/cam1" \
  "count:2"

# 4. Both lists empty: an empty metrics array, still valid JSON.
run_publish "$tmp/metrics.txt" 0 "" ""
check "count:0"
if ! grep -qF '"metrics":[]' "$published"; then
  fail 'expected the payload to carry "metrics":[]'
fi

if ((failures)); then
  echo "camera-metrics_test: FAILED ($failures check(s))"
  exit 1
fi
echo "camera-metrics_test: ok"
