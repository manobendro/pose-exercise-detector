# Pose Exercise Detector — native macOS (Swift)

A native macOS app that uses your webcam to detect **which exercise you're
doing** (push-up, diamond push-up, plank, sit-up, squat, squat-hold, lunge,
jumping jacks), with a live rep count, skeleton overlay and an info dashboard.

It's built entirely on Apple frameworks — no Python, no third-party
dependencies:

| Layer | Implementation |
|-------|----------------|
| Camera | **AVFoundation** (`AVCaptureSession`) |
| Pose estimation | **Vision** `VNDetectHumanBodyPose3DRequest` (3-D) + `VNDetectHumanBodyPoseRequest` (2-D) |
| Classifier | hand-written joint-angle heuristics + a smoothed state machine |
| UI | **SwiftUI** |

## Build & run

```bash
git clone https://github.com/<you>/pose-exercise-detector.git
cd pose-exercise-detector
./build.sh
open build/ExerciseDetector.app
```

`build.sh` compiles the Swift sources with `swiftc`, assembles a proper
`.app` bundle (with `NSCameraUsageDescription`), and ad-hoc code-signs it.
Requires Xcode (or the Command Line Tools) and macOS 14+.

On first launch macOS asks for **camera access** — click **Allow**. (If you
miss it: System Settings ▸ Privacy & Security ▸ Camera ▸ enable *Exercise
Detector*, then reopen.)

### Open in Xcode instead (optional)
Create a new Xcode **macOS App**, delete its template files, drag the three
files in `Sources/` into the project, set *Signing & Capabilities* to your
team, add the **Camera** usage string in the target's Info — then ⌘R.

## What you'll see
- **Left:** live webcam preview with a skeleton overlay (green = full body in
  frame, orange = step back).
- **Right dashboard:** detected exercise + confidence, **live score bars for
  all 8 exercises**, rep count + phase, body orientation, full-body-in-frame
  status (and which joints are missing), live joint angles, FPS, and a
  **3D / 2D** badge showing which angle source is active.

Stand back so your whole body (head to ankles) is visible; side-on works best
for push-ups / squats / lunges / sit-ups. It needs ~1 s of motion to lock on.

## How it works
For each frame, both Vision body-pose requests run in a single pass:

- **`VNDetectHumanBodyPose3DRequest`** → 3-D joint positions (metres). The
  elbow / knee / hip angles are computed in true 3-D, so they're
  **viewpoint-independent**.
- **`VNDetectHumanBodyPoseRequest`** (2-D) → the skeleton overlay, the
  full-body-in-frame gate (per-joint confidence), and the orientation /
  position heuristics (torso incline, leg spread, hands overhead).

The classifier turns those into a feature vector (joint angles, body
orientation, and which joint is oscillating over a short time window), scores
each exercise, smooths the scores over ~1 s for stability, and counts reps by
watching the governing joint angle cross down/up thresholds.

| Exercise | Signal |
|----------|--------|
| Push-up | body horizontal, **elbow** angle oscillates |
| Diamond push-up | same, wrists close together |
| Plank | body horizontal, straight & **static** |
| Sit-up | reclined, **hip** angle oscillates, knees bent |
| Squat | upright, both **knees** bend symmetrically |
| Squat hold | upright, knees bent & **static** |
| Lunge | upright, knees bend **asymmetrically** |
| Jumping jacks | upright, **arms overhead** + legs spread |

The dashboard shows a **3D angles / 2D fallback** badge: if the 3-D model
doesn't return a pose on a given frame, angle computation falls back to the
2-D image plane automatically, so it never stalls.

## Files
| file | role |
|------|------|
| `Sources/ExerciseClassifier.swift` | joint-angle math + classifier |
| `Sources/PoseEngine.swift` | AVFoundation capture + Vision pose + publishing |
| `Sources/ExerciseDetectorApp.swift` | SwiftUI app: preview, overlay, dashboard |
| `build.sh` | compile → bundle → sign |

## Notes
- 3-D body pose is monocular here (a webcam has no depth), so Vision *estimates*
  depth. It's robust for these full-body exercises but can wobble in unusual
  poses; the 2-D fallback covers gaps.
- It's a heuristic classifier covering 8 exercises — add more by adding angle
  rules in `ExerciseClassifier.swift`.

## License
MIT — see [LICENSE](LICENSE).
