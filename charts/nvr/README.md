# Teknoir AI NVR Helm Chart

This chart deploys Teknoir AI NVRs to a Kubernetes cluster.

> The implementation of the Helm chart is right now the bare minimum to get it to work.

## Usage in Teknoir platform
Use the HelmChart to deploy the Teknoir AI NVR to a Device.

```yaml
---
apiVersion: helm.cattle.io/v1
kind: HelmChart
metadata:
  name: nvr
  namespace: default
spec:
  repo: https://teknoir.github.io/robot-charts
  chart: nvr
  targetNamespace: default
  valuesContent: |-
    # Example for minimal configuration
    instances:
      - name: camera-default-name
    
    # Values possible for Teknoir AI NVRs can be overridden for each instance
    defaults:
      name: camera-default-name
      camera:
        type: camera
        uri: rtsp://host:port/path
        # GST pipeline variable substitution:
        # - uri: nvr.camera.uri
        # - camera_id: release full name | fullnameOverride
        pipeline: videotestsrc ! queue ! nvvideoconvert ! video/x-raw(memory:NVMM),width=1920,height=1080 ! tee name=t t. ! nvvideoconvert ! video/x-raw(memory:NVMM),width=[1,1920],height=[1,1080],pixel-aspect-ratio=1/1 ! nvvideoconvert ! queue ! nvjpegenc quality=55 ! appsink sync=0 name=mqttsink t. ! nvvideoconvert ! video/x-raw,format=RGB,width=[1,640],height=[1,360],pixel-aspect-ratio=1/1 ! nvvideoconvert ! motioncells threshold=0.0001 gridx=32 gridy=18 ! fakesink
      # The path to the models directory
      modelRepositoryPath: /opt/teknoir/models
      # The path to the video storage
      videoStoragePath: /opt/teknoir/video/segments
      # This sets the container image more information can be found here: https://kubernetes.io/docs/concepts/containers/images/
      image:
        repository: ghcr.io/teknoir/nvr
        # Overrides the image tag whose default is "ds8.0-gst1.26.8" for Nvidia Ada Lovelace and Blackwell GPU on AMD64.
        # ds7.1-gst1.24.12: Nvidia Ada Lovelace and Blackwell GPU on AMD64
        # ds7-gst1.24.7-l4t: Nvidia Orin(tegra) on ARM64
        tag: ds8.0-gst1.26.8
      # Set the log level for the nvr
      # - DEBUG
      # - INFO
      # - WARNING
      # - ERROR
      debugLevel: INFO
      mqtt:
        # Local MQTT broker
        broker: mqtt.kube-system
        port: 1883
        qos: 2
        keepAliveInterval: 10
        connectRetryInterval: 10
        # Topic prefix for generated topic <topicPrefix>/<camera_id: release full name | fullnameOverride>
        topicPrefix: camera/frames
        # Number of frames to queue before dropping
        queueLimit: 15
        # Send metrics collected through MQTT
        metrics: true
        metricsTopic: toe/state
        # Send events without inference calculated
        nonInferenceEvents: true
        # Send events without motion detected
        nonMotionEvents: true
      motion:
        # Number of frames to skip inference when no motion detected
        inactiveInterval: 900
        # Number of frames to skip inference when motion is detected
        activeInterval: 0
      healthz:
        fpsThreshold: 0.01
      resources:
        limits:
          cpu: 2000m
          memory: 2048Mi
        requests:
          cpu: 100m
          memory: 128Mi
      nvdsanalytics:
        enabled: false
        # Mount path for the nvdsanalytics config file: <mountPath>/config_nvdsanalytics.txt
        mountPath: /app/config
        config: |
          [property]
          enable=1
          config-width=1920
          config-height=1080
          osd-mode=2
          display-font-size=25
    
          [line-crossing-stream-0]
          enable=1
          line-crossing-Entry-0=59;591;153;557;200;688;106;426
          line-crossing-Exit-0=247;523;153;557;106;426;200;688
          line-crossing-Entry-1=1607;566;1508;550;1568;183;1448;917
          line-crossing-Exit-1=1410;534;1508;550;1448;917;1568;183
      # Deprecated in favor of ORG TREE
      location:
        country: "us"
        region: "texas"
        branch: "houston"
        facility: "office"
        site: "interior"
        zone: "test"
        group: "poc"
```

## Example values.yaml

```yaml
---
apiVersion: helm.cattle.io/v1
kind: HelmChart
metadata:
  name: nvr
  namespace: default
spec:
  repo: https://teknoir.github.io/robot-charts
  chart: nvr
  targetNamespace: default
  valuesContent: |-
    defaults:
      camera:
        pipeline: rtspsrc location={{.uri}} latency=1000 ! queue ! rtpjitterbuffer latency=250 ! queue ! rtph264depay ! queue ! nvv4l2decoder ! queue ! nvvideoconvert ! video/x-raw(memory:NVMM),width=1920,height=1080 ! m.sink_0 nvstreammux name=m batch-size=4 width=1920 height=1080 ! queue ! nvinferserver name=nvis config-file-path=/models/rtdetr_config.pbtxt unique-id=2 interval=15 ! queue ! nvinferserver config-file-path=/models/up_down_classifier_config.pbtxt unique-id=5 ! queue ! nvtracker tracker-width=640 tracker-height=384 gpu-id=0 ll-lib-file=/opt/nvidia/deepstream/deepstream/lib/libnvds_nvmultiobjecttracker.so ll-config-file=/models/config_tracker_NvDeepSORT.yml compute-hw=2 ! nvstreamdemux name=d d.src_0 ! queue ! tee name=t t. ! queue ! nvvideoconvert ! video/x-raw(memory:NVMM),width=1920,height=1080 ! nvv4l2h265enc copy-meta=true iframeinterval=15 bitrate=250000 ! queue ! h265parse ! queue ! splitmuxsink sink=nvdsfilesink muxer-properties=properties,streamable=true location=/app/videos/{{.camera_id}}_%05d.mp4 max-size-time=15000000000 max-files=5760 t. ! queue ! nvdsanalytics config-file=/app/config/config_nvdsanalytics.txt ! queue ! nvdsosd ! nvvideoconvert ! video/x-raw(memory:NVMM),width=[1,1920],height=[1,1080],pixel-aspect-ratio=1/1 ! nvvideoconvert ! queue ! nvjpegenc quality=45 ! appsink sync=0 name=mqttsink t. ! nvvideoconvert ! video/x-raw,format=RGB,width=[1,640],height=[1,360],pixel-aspect-ratio=1/1 ! nvvideoconvert ! motioncells threshold=0.00005 gridx=32 gridy=18 ! fakesink
    instances:
      - name: teknoir-nvr-2x3090-se-axis
        camera:
          uri: rtsp://teknoir:password@192.168.2.2/axis-media/media.amp?videocodec=h264&fps=15&resolution=1920x1080
        nvdsanalytics:
          enabled: true
          config: |
            [property]
            enable=1
            config-width=1920
            config-height=1080
            osd-mode=2
            display-font-size=25

            [line-crossing-stream-0]
            enable=1
            line-crossing-Entry-0=59;591;153;557;200;688;106;426
            line-crossing-Exit-0=247;523;153;557;106;426;200;688
            line-crossing-Entry-1=1607;566;1508;550;1568;183;1448;917
            line-crossing-Exit-1=1410;534;1508;550;1448;917;1568;183
      - name: teknoir-nvr-2x3090-se-anders-test
        camera:
          uri: rtsp://rtsp-video-file-streams:8554/vid5
        nvdsanalytics:
          enabled: true
          config: |
            [property]
            enable=1
            config-width=1920
            config-height=1080
            osd-mode=0
            display-font-size=25
```

## Live video with detections

The optional `live` feature adds a live view of each NVR instance, with the detection boxes drawn on it.

When it is enabled, the chart appends a branch to every live instance's pipeline. The branch copies the frames, so the
boxes never reach the MQTT JPEGs or the recordings, draws boxes and labels (`nvdsosd`), scales, encodes H.264 and sends
MPEG-TS over UDP to the relay `<release>-live`. The relay (mediamtx) serves every live instance as a path named after
its camera id (see "The relay path" below):

- RTSP: `rtsp://<release>-live.<namespace>:8554/<path>`
- WebRTC (WHEP): `http://<release>-live.<namespace>:8889/<path>/whep`, ICE over TCP on 8189
- LL-HLS: `http://<release>-live.<namespace>:8888/<path>/index.m3u8` (when `hls.enabled`)

UDP is fire-and-forget: a missing or stopped relay never blocks or fails the NVR pipeline.

```yaml
live:
  # Turn live video on for every instance (an instance can still opt out, see below).
  enabled: false
  onDemand:
    # Stream the live branch at full rate only while the relay has viewers (needs an NVR image with the live controller;
    # older images ignore these variables and stream at full rate).
    enabled: true
    # Frames per second while nobody watches (keeps the relay path ready so viewers are counted). Minimum 0.2.
    idleFPS: 1
    # Seconds without viewers before going back to idleFPS.
    idleAfterSec: 10
    # Seconds between reads of the relay metrics.
    pollSec: 1
  # Encoder family of the NVR image: dgpu (x86 NVIDIA GPU, DeepStream 8) or jetson (Jetson Orin, DeepStream 7.1).
  platform: dgpu
  # Name of the tee in the instance pipeline the branch hangs off. The Teknoir pipelines name it src_0.
  tee: src_0
  # Leaky queue: a slow encoder drops live frames instead of slowing the other branches.
  queueBuffers: 4
  osd:
    # Draw boxes and labels on the live video.
    enabled: true
    displayText: true
  width: 1280
  height: 720
  # Bits per second, constant bit rate.
  bitrate: 2500000
  # Key frame every N frames: a new viewer waits at most this long for the first picture.
  keyframeInterval: 15
  # Extra encoder properties appended after the chart's own, e.g. "qp-range=10,40:10,40:-1,-1".
  encoderExtraProperties: ""
  # Instance i (position in `instances`, from 0) sends to UDP port basePort + i, unless it sets live.port.
  basePort: 9000
  relay:
    image:
      repository: docker.io/bluenviron/mediamtx
      tag: "1.21.4@sha256:c730bccdbc8739f8f0c13cefe9bea8b61926f599b88fa4d0d229baa91846c7bc"
      pullPolicy: IfNotPresent
    # Empty: defaults.nodeSelector.
    nodeSelector: {}
    resources:
      requests:
        cpu: 100m
        memory: 64Mi
      limits:
        cpu: "1"
        memory: 512Mi
    rtsp:
      enabled: true
      port: 8554
    webrtc:
      enabled: true
      port: 8889
      # ICE over TCP on one port, so WebRTC also works through a single TCP port forward.
      iceTCPPort: 8189
      # Extra ICE host candidates. 127.0.0.1 makes WebRTC work through `tnctl port-forward <device> 8189:<service-id>`.
      additionalHosts:
        - 127.0.0.1
    hls:
      enabled: false
      port: 8888
    metricsPort: 9998
    # Sources allowed to read /metrics (readers per path, used by the NVR to stream at full rate only while someone
    # watches). Empty = any source in the cluster: the data is read-only.
    metricsAllowFrom: []
```

Each instance may override three of those keys:

```yaml
instances:
  - name: camera-a
    live:
      enabled: true   # when the key is present it wins over the top-level live.enabled
      port: 9100      # UDP port; defaults to live.basePort + the instance's position in `instances`
      path: camera-a  # relay path (camera id in the platform); see below
```

An instance is live when its effective `live.enabled` is true. The relay runs when at least one instance is live.

**The relay path:** the live relay path of an instance is the camera id the platform knows, so the cloud addresses the
stream as `<device>/<camera>`: it is the instance's `live.path` when set and non-empty, else the `id` of the instance's
first `camera.peripherals` entry, else the instance name. `defaults.camera.peripherals` is not used (device-controller
derives the same path from the instance alone). A numeric id fails the render: quote it. The result must match `^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$` or the render fails with `nvr: instance <instance>:
live path "<path>" must match ^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$`, and two live instances with the same path fail the
render with `nvr: live path <path> is used by instances <first> and <second>`. The same path is the mediamtx path, the
RTSP/WebRTC/HLS URL path and `LIVE_PATH`.

**dGPU or Jetson:** set `live.platform` to match the NVR image. `dgpu` (x86 NVIDIA GPU, DeepStream 8, `ds8.0-gst1.26.8`)
encodes with `tuning-info-id=3 preset-id=1`; `jetson` (Jetson Orin, DeepStream 7.1, image `ghcr.io/teknoir/nvr-l4t`) encodes with
`preset-level=1 maxperf-enable=true`. Any other value fails the render.

**The tee:** the appended branch starts with `<live.tee>.`, so the pipeline must have an element named `live.tee`
(`tee name=src_0`, as the Teknoir pipelines do). A live instance whose pipeline has no such element fails the render with
`nvr: instance <instance>: live is enabled but the pipeline has no element named <tee>; set live.tee or the instance's
live.enabled: false` — the default pipeline names its tee `t`, so it needs `live.tee: t` or a pipeline of its own.

**Placing the branch yourself:** the chart appends the branch to the end of the pipeline, hanging off `live.tee`. It
does not append it when the pipeline already has an element named `livesink` (a hand-written branch), and a pipeline can
place the branch itself with `{{ .live.branch }}` (`.live.branch` is empty for an instance that is not live, `.live.port`
and `.live.host` are also available). Two live instances with the same UDP port fail the render.

**On-demand rate:** with `live.onDemand.enabled` an NVR image with the live controller reads the relay metrics and
streams the live branch at `idleFPS` frames per second while nobody watches, at full rate while a viewer is connected.
The chart gives such an instance these environment variables (older images ignore them):

- `LIVE_METRICS_URL`: `http://<release>-live.<namespace>.svc.cluster.local:<metricsPort>/metrics`
- `LIVE_PATH`: the relay path (the camera id, see "The relay path")
- `LIVE_IDLE_FPS`, `LIVE_IDLE_AFTER_SEC`, `LIVE_POLL_SEC`: from `live.onDemand`

The relay allows `api` only from localhost and reads of `/metrics` from `live.relay.metricsAllowFrom` (`[]`, any source in
the cluster). With `live.relay.cameraMetrics` (the default) the `camera-metrics` sidecar also reports the live readers
and bytes of every live camera to the platform (see "Camera state" below).

**Watching from a laptop through the platform:** the relay only listens inside the device's cluster, so forward its
ports with `tnctl`:

```bash
tnctl port-forward <device> 8554:<rtsp-service-id>      # then: vlc rtsp://127.0.0.1:8554/<path>
tnctl port-forward <device> 8889:<webrtc-service-id>    # and, for WebRTC media:
tnctl port-forward <device> 8189:<ice-service-id>       # local port must be 8189; then open http://localhost:8889/<path>/
```

The tunnel services (`ztna.teknoir.org/services`) for `<release>-live.<namespace>` ports 8554/8889/8189 are registered by
a platform administrator today.

## Relay-only cameras (no NVR)

A **relay-only camera** is an IP camera the live relay pulls directly over RTSP, with no NVR (DeepStream) pod at all. It
lets a device without an NVIDIA GPU — a Raspberry Pi 4, arm64 — offer cameras with live video to the platform: an
instance is relay-only when its `live` is a map with a non-empty `source` (`rtsp://` or `rtsps://`). The relay
(`<release>-live`) then pulls that URL continuously over TCP (`rtspTransport: tcp`) and serves it as a path like any
other instance:

```yaml
live:
  enabled: true
instances:
  - name: axis-m1137
    live:
      source: "rtsp://user:pass@192.0.2.10/axis-media/media.amp?videocodec=h264&resolution=1920x1080&fps=15"
```

Rules:

- A relay-only instance renders **no NVR pod**: no Deployment, no env/analytics/dewarper ConfigMap, and no UDP port in
  the relay Service (nothing sends to it). Existing NVR instances are unaffected.
- The relay pulls each relay-only camera continuously (`sourceOnDemand: false`), and nothing on the device runs the
  pipeline: `live.platform` and `live.tee` are irrelevant when all live instances are relay-only — an unknown
  `live.platform` is not even evaluated.
- The relay path is the usual one: the instance's `live.path` when set, else the first `camera.peripherals` id, else the
  instance name (see "The relay path" above). Two live instances may not share a path, and neither `all` nor
  `all_others` is allowed (the relay reserves both names for its own readers).
- The source must be an `rtsp://` or `rtsps://` URL with no spaces, control characters or `#`, and `%` only as a valid
  percent-escape (`%` followed by two hex digits): percent-encode special characters in the user or password, e.g. `@`
  as `%40`. A live relay-only instance whose `source` is not a string or does not follow that rule fails the
  render (`nvr: instance <instance>: live.source must be a string` / `... must be an rtsp:// or rtsps:// URL`).
- An empty, null or missing `live.source` does not make a relay-only instance: the instance is then an ordinary NVR
  instance (a DeepStream pod with a pipeline).
- `live.enabled` (and its per-instance override) still decides whether an instance is live; a relay-only instance that
  is not live renders nothing at all.

**Camera state:** nothing on the device runs a pipeline for these cameras, so the chart adds a `camera-metrics`
sidecar (`live.relay.cameraMetrics`) that reads the relay `/metrics` every `intervalSec` and publishes to the local MQTT
broker, which is where the platform lists cameras from. It renders when `live.relay.cameraMetrics` is a map with
`enabled: true` (the default) and at least one instance is live, relay-only or NVR; it then reports `camera_up` for the
relay-only cameras and the live readers and bytes for every live camera. `intervalSec` (default `10`) must be a whole
number of seconds from 1 to 89: the platform drops a camera series 90 s after its last report, and the script falls
back to 10 s for any other value:

- topic `toe/state/<release>-live/cameras`, QoS 0
- payload, in `instances` order: one `camera_up` per relay-only path, then for every live path (relay-only and NVR) one
  `camera_live_readers`, `camera_live_bytes_sent_total` and `camera_live_bytes_received_total`:

```json
{"apiVersion":"teknoir.org/v1","kind":"Metrics","metadata":{"name":"RelayCameras"},"spec":{"metrics":[{"metricId":"camera_up","description":"","labels":{"camera":"<path>"},"value":1},{"metricId":"camera_live_readers","description":"","labels":{"camera":"<path>"},"value":2},{"metricId":"camera_live_bytes_sent_total","description":"","labels":{"camera":"<path>"},"value":1158309},{"metricId":"camera_live_bytes_received_total","description":"","labels":{"camera":"<path>"},"value":493466}]}}
```

- `camera_up` is `1` when the relay reports the path ready, else `0` (relay-only paths only, so an NVR camera the
  observatory pipeline already reports is not duplicated).
- `camera_live_readers` is the number of readers of the path, summed over every reader type; it is `0` when the relay
  serves the path but has no reader for it.
- `camera_live_bytes_sent_total` and `camera_live_bytes_received_total` are the relay's outbound and inbound byte
  counters for the path.
- A live path the relay does not serve gets no live entries, and a counter the relay does not report is left out
  rather than published as `0`. When the relay metrics cannot be read the payload holds only the `camera_up` entries,
  all `0`.

Set `live.relay.cameraMetrics.enabled: false` to turn the sidecar off (any `live.relay.cameraMetrics` value that is not
a map, such as `false` or `null`, also means off); when `live.relay.metricsAllowFrom` is non-empty the sidecar also adds
`127.0.0.1` to the allowed metrics readers.

**Credentials:** an RTSP URL often carries a user name and password. The source is rendered into the relay ConfigMap on
the device, so keep real credentials out of git: set `instances[].live.source` in the per-robot override. The pod's
`checksum/config` annotation is a sha256 over the relay config, so anyone who can read the Deployment could test
guesses of a weak camera password offline: use a strong camera password.

## Adding the repository

```bash
helm repo add robot-charts https://teknoir.github.io/robot-charts
```

## Installing the chart

```bash
helm install nvr robot-charts/nvr --devel -f values.yaml
```