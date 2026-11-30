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
Relay path (camera id in the platform) of one instance: its live.path when set and non-empty, else the id of its first
peripheral, else the id of the first default peripheral, else the instance name. The path must match
^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$ so the cloud can address <device>/<path>.
Context: dict "root" $ "inst" <instance>.
*/}}
{{- define "nvr.live.instancePath" -}}
{{- $inst := .inst -}}
{{- $path := "" -}}
{{- if and $inst (kindIs "map" $inst.live) -}}
{{- if hasKey $inst.live "path" -}}
{{- $path = toString (default "" $inst.live.path) -}}
{{- end -}}
{{- end -}}
{{- if and (not $path) (kindIs "map" $inst) -}}
{{- if kindIs "map" $inst.camera -}}
{{- $path = include "nvr.live.firstPeripheralId" (index $inst.camera "peripherals") -}}
{{- end -}}
{{- end -}}
{{- if not $path -}}
{{- if kindIs "map" .root.Values.defaults -}}
{{- if kindIs "map" .root.Values.defaults.camera -}}
{{- $path = include "nvr.live.firstPeripheralId" (index .root.Values.defaults.camera "peripherals") -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if not $path -}}
{{- $path = toString (default "" $inst.name) -}}
{{- end -}}
{{- if not (regexMatch "^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$" $path) -}}
{{- fail (printf "nvr: instance %s: live path \"%s\" must match ^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$" $inst.name $path) -}}
{{- end -}}
{{- $path -}}
{{- end -}}

{{/*
Id of the first peripheral that has one: prints the id of the first entry of a peripheral list with a non-empty id,
nothing when the list is missing or has no id. Context: the peripheral list.
*/}}
{{- define "nvr.live.firstPeripheralId" -}}
{{- if kindIs "slice" . -}}
{{- $id := "" -}}
{{- range . -}}
{{- if and (not $id) (kindIs "map" .) -}}
{{- $id = toString (default "" (index . "id")) -}}
{{- end -}}
{{- end -}}
{{- $id -}}
{{- end -}}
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
Fails the render when two live instances send to the same UDP port. Context: root ($). Prints nothing on success.
*/}}
{{- define "nvr.live.validatePorts" -}}
{{- $seen := dict -}}
{{- range $i, $inst := .Values.instances -}}
{{- if eq (include "nvr.live.instanceEnabled" (dict "root" $ "instance" $inst)) "true" -}}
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
