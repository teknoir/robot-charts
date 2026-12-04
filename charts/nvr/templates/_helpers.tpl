{{/*
Live video helpers. Every template here prints its value without leading or trailing whitespace, so callers can use
include and compare the result (eq ... "true") or place it inline in the pipeline string.
*/}}

{{/* Name of the live relay: <Release.Name>-live. Context: root ($). */}}
{{- define "nvr.live.relayName" -}}
{{- printf "%s-live" .Release.Name -}}
{{- end -}}

{{/* Cluster-local host of the live relay: <Release.Name>-live.<namespace>.svc.cluster.local. Context: root ($). */}}
{{- define "nvr.live.relayHost" -}}
{{- printf "%s-live.%s.svc.cluster.local" .Release.Name .Release.Namespace -}}
{{- end -}}

{{/*
Whether one instance is live: true/false.
Context: dict "root" $ "instance" <instance>. The instance's live.enabled, when the key is present, wins over the
top-level live.enabled.
*/}}
{{- define "nvr.live.instanceEnabled" -}}
{{- $enabled := .root.Values.live.enabled -}}
{{- if .instance -}}
{{- if and (kindIs "map" .instance.live) (hasKey .instance.live "enabled") -}}
{{- $enabled = .instance.live.enabled -}}
{{- end -}}
{{- end -}}
{{- if $enabled -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{/*
Whether one instance is relay-only: true/false. A relay-only instance is an IP camera the relay pulls directly over
RTSP (its live is a map with a truthy live.source); it gets no NVR pod and no UDP port.
Context: dict "instance" <instance>.
*/}}
{{- define "nvr.live.isRelay" -}}
{{- $relay := false -}}
{{- if and .instance (kindIs "map" .instance.live) (hasKey .instance.live "source") -}}
{{- if .instance.live.source -}}
{{- $relay = true -}}
{{- end -}}
{{- end -}}
{{- if $relay -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{/*
UDP port of one instance: its live.port when set, else live.basePort + the instance's position in `instances`.
Context: dict "root" $ "instance" <instance> "index" <int>.
*/}}
{{- define "nvr.live.instancePort" -}}
{{- $port := 0 -}}
{{- if and .instance (kindIs "map" .instance.live) (hasKey .instance.live "port") -}}
{{- $port = int .instance.live.port -}}
{{- else -}}
{{- $port = int (add .root.Values.live.basePort (int .index)) -}}
{{- end -}}
{{- printf "%d" $port -}}
{{- end -}}

{{/*
Relay path (camera id in the platform) of one instance: its live.path when set and non-empty, else the id of the first
entry of its own camera.peripherals, else the instance name. The defaults' peripherals are not used: device-controller
derives the same path from the instance alone (plans/nvr-webrtc-cloud-design.md, "nvr-helm"). The path must be a
string matching ^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$ so the cloud can address <device>/<path>; quote a numeric id. The relay
reserves the path names "all" and "all_others" for its own readers, so neither is allowed. Context: dict "root" $ "inst"
<instance>.
*/}}
{{- define "nvr.live.instancePath" -}}
{{- $inst := .inst -}}
{{- $path := "" -}}
{{- $from := "live path" -}}
{{- $raw := "" -}}
{{- if and (kindIs "map" $inst.live) (hasKey $inst.live "path") -}}
{{- $raw = $inst.live.path -}}
{{- end -}}
{{- if and (not $raw) (kindIs "map" $inst.camera) -}}
{{- $ps := index $inst.camera "peripherals" -}}
{{- if and (kindIs "slice" $ps) (gt (len $ps) 0) -}}
{{- $first := index $ps 0 -}}
{{- if kindIs "map" $first -}}
{{- $raw = index $first "id" -}}
{{- $from = "first peripheral id" -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $raw -}}
{{- if not (kindIs "string" $raw) -}}
{{- fail (printf "nvr: instance %s: the %s must be a string (quote it): %v" $inst.name $from $raw) -}}
{{- end -}}
{{- $path = $raw -}}
{{- else -}}
{{- $path = toString (default "" $inst.name) -}}
{{- end -}}
{{- if not (regexMatch "^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$" $path) -}}
{{- fail (printf "nvr: instance %s: live path \"%s\" must match ^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$" $inst.name $path) -}}
{{- end -}}
{{- if or (eq $path "all") (eq $path "all_others") -}}
{{- fail (printf "nvr: instance %s: live path \"%s\" is reserved by the relay" $inst.name $path) -}}
{{- end -}}
{{- $path -}}
{{- end -}}

{{/* Whether any instance is live: true/false. Context: root ($). */}}
{{- define "nvr.live.anyEnabled" -}}
{{- $any := false -}}
{{- range $i, $inst := .Values.instances -}}
{{- if eq (include "nvr.live.instanceEnabled" (dict "root" $ "instance" $inst)) "true" -}}
{{- $any = true -}}
{{- end -}}
{{- end -}}
{{- if $any -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{/*
Fails the render when two live instances send to the same UDP port. Relay-only instances take no UDP port, so they are
skipped. Context: root ($). Prints nothing on success.
*/}}
{{- define "nvr.live.validatePorts" -}}
{{- $seen := dict -}}
{{- range $i, $inst := .Values.instances -}}
{{- if and (eq (include "nvr.live.instanceEnabled" (dict "root" $ "instance" $inst)) "true") (eq (include "nvr.live.isRelay" (dict "instance" $inst)) "false") -}}
{{- $port := include "nvr.live.instancePort" (dict "root" $ "instance" $inst "index" $i) -}}
{{- if hasKey $seen $port -}}
{{- fail (printf "nvr: live UDP port %s is used by instances %s and %s" $port (index $seen $port) $inst.name) -}}
{{- end -}}
{{- $_ := set $seen $port $inst.name -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Fails the render when two live instances share a relay path. Context: root ($). Prints nothing on success.
*/}}
{{- define "nvr.live.validatePaths" -}}
{{- $seen := dict -}}
{{- range $i, $inst := .Values.instances -}}
{{- if eq (include "nvr.live.instanceEnabled" (dict "root" $ "instance" $inst)) "true" -}}
{{- $path := include "nvr.live.instancePath" (dict "root" $ "inst" $inst) -}}
{{- if hasKey $seen $path -}}
{{- fail (printf "nvr: live path %s is used by instances %s and %s" $path (index $seen $path) $inst.name) -}}
{{- end -}}
{{- $_ := set $seen $path $inst.name -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Fails the render when a live relay-only instance has no usable live.source. mediamtx refuses a source it cannot parse
and echoes it, password included, into the pod log, so the source must BOTH match
  ^rtsps?://[^\x00-\x20\x7f#/?]+([/?][^\x00-\x20\x7f#]*)?$   (no spaces, control characters, '#' or '?', '/' in the host)
and contain no '%' that is not a valid percent-escape (two hex digits). The fail messages never include the source.
Context: root ($). Prints nothing on success.
*/}}
{{- define "nvr.live.validateSources" -}}
{{- range $i, $inst := .Values.instances -}}
{{- if and (eq (include "nvr.live.instanceEnabled" (dict "root" $ "instance" $inst)) "true") (eq (include "nvr.live.isRelay" (dict "instance" $inst)) "true") -}}
{{- $source := $inst.live.source -}}
{{- if not (kindIs "string" $source) -}}
{{- fail (printf "nvr: instance %s: live.source must be a string" $inst.name) -}}
{{- end -}}
{{- if or (not (regexMatch "^rtsps?://[^\\x00-\\x20\\x7f#/?]+([/?][^\\x00-\\x20\\x7f#]*)?$" $source)) (regexMatch "%([^0-9A-Fa-f]|[0-9A-Fa-f]([^0-9A-Fa-f]|$)|$)" $source) -}}
{{- fail (printf "nvr: instance %s: live.source must be an rtsp:// or rtsps:// URL" $inst.name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Whether the camera metrics sidecar renders: live.relay.cameraMetrics is a map with enabled true and there is at least
one live instance, relay-only or NVR. Any other cameraMetrics value (false, null) means off. Context: root ($).
*/}}
{{- define "nvr.live.cameraMetricsEnabled" -}}
{{- $cm := .Values.live.relay.cameraMetrics -}}
{{- $enabled := false -}}
{{- if and (kindIs "map" $cm) $cm.enabled -}}
{{- if eq (include "nvr.live.anyEnabled" .) "true" -}}
{{- $enabled = true -}}
{{- end -}}
{{- end -}}
{{- if $enabled -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{/*
Relay paths of the live (live.enabled) relay-only instances, separated by single spaces, in `instances` order; the same
set the relay serves and the camera-metrics sidecar reports. Context: root ($).
*/}}
{{- define "nvr.live.relayCameraPaths" -}}
{{- $paths := list -}}
{{- range $i, $inst := .Values.instances -}}
{{- if and (eq (include "nvr.live.instanceEnabled" (dict "root" $ "instance" $inst)) "true") (eq (include "nvr.live.isRelay" (dict "instance" $inst)) "true") -}}
{{- $paths = append $paths (include "nvr.live.instancePath" (dict "root" $ "inst" $inst)) -}}
{{- end -}}
{{- end -}}
{{- join " " $paths -}}
{{- end -}}

{{/*
Relay paths of every live (live.enabled) instance, relay-only and NVR, separated by single spaces, in `instances` order:
the paths the camera-metrics sidecar reports readers and bytes for. Context: root ($).
*/}}
{{- define "nvr.live.livePaths" -}}
{{- $paths := list -}}
{{- range $i, $inst := .Values.instances -}}
{{- if eq (include "nvr.live.instanceEnabled" (dict "root" $ "instance" $inst)) "true" -}}
{{- $paths = append $paths (include "nvr.live.instancePath" (dict "root" $ "inst" $inst)) -}}
{{- end -}}
{{- end -}}
{{- join " " $paths -}}
{{- end -}}

{{/*
The GStreamer branch that turns detections into live video, on one line.
Context: dict "root" $ "port" <int>. Copies the frames (so the boxes never reach the MQTT JPEGs or the recordings),
draws the boxes (nvdsosd, unless osd.enabled is false), scales, encodes H.264 and sends MPEG-TS over UDP to the relay.
*/}}
{{- define "nvr.live.branch" -}}
{{- $live := .root.Values.live -}}
{{- $platform := $live.platform | default "dgpu" -}}
{{- $platformProps := "" -}}
{{- if eq $platform "dgpu" -}}
{{- $platformProps = "tuning-info-id=3 preset-id=1" -}}
{{- else if eq $platform "jetson" -}}
{{- $platformProps = "preset-level=1 maxperf-enable=true" -}}
{{- else -}}
{{- fail (printf "live.platform must be dgpu or jetson, got %s" $platform) -}}
{{- end -}}
{{- $osd := "" -}}
{{- if $live.osd.enabled -}}
{{- $displayText := 0 -}}
{{- if $live.osd.displayText -}}
{{- $displayText = 1 -}}
{{- end -}}
{{- $osd = printf " ! nvdsosd name=liveosd process-mode=1 display-text=%d display-clock=0" (int $displayText) -}}
{{- end -}}
{{- $extra := "" -}}
{{- if $live.encoderExtraProperties -}}
{{- $extra = printf " %s" $live.encoderExtraProperties -}}
{{- end -}}
{{- $tee := $live.tee | default "src_0" -}}
{{- printf "%s. ! queue name=liveq leaky=downstream max-size-buffers=%d max-size-bytes=0 max-size-time=0 ! nvvideoconvert name=livecopy disable-passthrough=true ! video/x-raw(memory:NVMM),format=RGBA%s ! nvvideoconvert name=livescale ! video/x-raw(memory:NVMM),format=NV12,width=%d,height=%d ! nvv4l2h264enc name=liveenc profile=2 control-rate=1 bitrate=%d iframeinterval=%d idrinterval=%d insert-sps-pps=true %s%s ! h264parse config-interval=-1 ! mpegtsmux alignment=7 ! udpsink name=livesink host=%s port=%d sync=false async=false" $tee (int $live.queueBuffers) $osd (int $live.width) (int $live.height) (int $live.bitrate) (int $live.keyframeInterval) (int $live.keyframeInterval) $platformProps $extra (include "nvr.live.relayHost" .root) (int .port) -}}
{{- end -}}
