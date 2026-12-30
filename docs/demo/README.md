# Demo: Frigate with four emulated Dahua cameras

Local test of the production setup (`compose.yaml`, same `record` settings) against
[dahua-camera-emulator](https://github.com/mordanov/dahua-camera-emulator). The video is synthetic:
a test pattern, plus a red rectangle in `motion_demo` mode. No real footage is shown.

| Camera | Emulator mode | Segments kept in about 4 min |
|---|---|---|
| camera_1 | `motion_demo` | 14 |
| camera_2 | `static` | 3 (startup only) |
| camera_3 | `motion_demo` | 14 |
| camera_4 | `static` | 3 (startup only) |

Recording settings: continuous `0` days, motion `7` days, main stream (1920x1080, 15 fps) for `record`,
substream (640x360, 5 fps) for `detect`. Frigate 0.18.3, `detect.enabled: false`. Even so, motion
detection stays active and only moving cameras keep recordings.

## Screenshots

Live dashboard, four cameras:

![Live dashboard](01-live-dashboard.png)

Single camera view:

![Camera 1 live](02-camera-1-live.png)

Frames from a recording that Frigate kept for camera_1 (one frame every 2 seconds, left to right):
the rectangle crosses the scene, then the motion stops.

![Motion recording of camera_1](03-motion-recording-camera_1.png)

## Reproduce

```bash
# 1. Cameras (in the emulator repo; set IMAGE_MODE=motion_demo in compose/env/camera-01.env)
docker compose -f compose/local.yaml up -d --build

# 2. Frigate (in this repo; test/.env holds the emulator password, it is git-ignored)
docker compose --env-file test/.env -f compose.yaml -f test/compose.test.yaml up -d
```

## Not covered

- Object detection and Review alerts (disabled by design). The Review "Motion" tab did not load in this test.
- Real cameras, the IPsec tunnel and the production reverse proxy.
- The screenshots were taken with Frigate auth switched off on a loopback-only test instance. Auth is on in the committed test config.
