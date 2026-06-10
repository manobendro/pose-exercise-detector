// ExerciseDetectorApp.swift
//
// SwiftUI front-end: live camera preview + skeleton overlay on the left, and an
// information dashboard (detected exercise, per-exercise scores, joint angles,
// orientation, in-frame status, reps, FPS) on the right.

import SwiftUI
import AppKit

private let ACCENT = Color(red: 0.23, green: 0.90, blue: 1.0)

@main
struct ExerciseDetectorApp: App {
    @StateObject private var engine = PoseEngine()
    var body: some Scene {
        WindowGroup("Exercise Detector") {
            ContentView()
                .environmentObject(engine)
                .frame(minWidth: 1180, minHeight: 680)
                .onAppear { engine.start() }
                .onDisappear { engine.stop() }
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @EnvironmentObject var engine: PoseEngine
    var body: some View {
        HStack(spacing: 0) {
            CameraView().frame(maxWidth: .infinity, maxHeight: .infinity)
            InfoPanel().frame(width: 380)
        }
        .background(Color(white: 0.07))
    }
}

// MARK: - camera + skeleton overlay
private let BONES: [(Joint, Joint)] = [
    (.lSh, .rSh), (.lSh, .lEl), (.lEl, .lWr), (.rSh, .rEl), (.rEl, .rWr),
    (.lSh, .lHip), (.rSh, .rHip), (.lHip, .rHip),
    (.lHip, .lKn), (.lKn, .lAn), (.rHip, .rKn), (.rKn, .rAn),
]
private let DOTS: [Joint] = [.nose, .lSh, .rSh, .lEl, .rEl, .lWr, .rWr,
                             .lHip, .rHip, .lKn, .rKn, .lAn, .rAn]

struct CameraView: View {
    @EnvironmentObject var engine: PoseEngine

    var body: some View {
        ZStack {
            Color.black
            switch engine.status {
            case .denied:
                message("Camera access denied",
                        "Enable it in System Settings ▸ Privacy & Security ▸ Camera,\nthen reopen the app.",
                        button: "Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                }
            case .noCamera:
                message("No camera found", "Connect a webcam and reopen the app.")
            case .starting:
                message("Starting camera…", "If macOS asks for permission, click Allow.")
            case .running:
                preview
            }
        }
    }

    private var preview: some View {
        ZStack {
            if let cg = engine.frame {
                Image(decorative: cg, scale: 1, orientation: .up).resizable()
            }
            Canvas { ctx, size in
                let inFrame = engine.result.fullBody
                let stroke = inFrame ? Color.green : Color.orange
                func pt(_ j: Joint) -> CGPoint? {
                    guard let p = engine.points[j] else { return nil }
                    return CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height)   // y up → down
                }
                for (a, b) in BONES {
                    if let pa = pt(a), let pb = pt(b) {
                        var path = Path(); path.move(to: pa); path.addLine(to: pb)
                        ctx.stroke(path, with: .color(stroke), lineWidth: 3)
                    }
                }
                for j in DOTS {
                    if let p = pt(j) {
                        let r = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
                        ctx.fill(Path(ellipseIn: r), with: .color(.white))
                    }
                }
            }
        }
        .aspectRatio(engine.frameAspect, contentMode: .fit)
        .scaleEffect(x: -1, y: 1)        // selfie mirror (overlay mirrors with it)
    }

    private func message(_ title: String, _ subtitle: String,
                         button: String? = nil, action: (() -> Void)? = nil) -> some View {
        VStack(spacing: 12) {
            Text(title).font(.title2).foregroundStyle(ACCENT)
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let button, let action {
                Button(button, action: action).padding(.top, 6)
            }
        }.padding()
    }
}

// MARK: - info panel
struct InfoPanel: View {
    @EnvironmentObject var engine: PoseEngine
    private var r: Classification { engine.result }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Group {
                    Text("EXERCISE DETECTOR").font(.headline).foregroundStyle(ACCENT)
                    Text("Native · AVFoundation + Vision 3D").font(.caption).foregroundStyle(.secondary)
                }
                Divider()

                Text("DETECTED").font(.caption).foregroundStyle(.secondary)
                Text(r.label).font(.system(size: 30, weight: .bold)).foregroundStyle(ACCENT)
                Bar(frac: r.confidence, color: ACCENT)
                Text(String(format: "confidence %.2f", r.confidence))
                    .font(.caption).foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline) {
                    Text("REPS \(r.reps)").font(.system(size: 22, weight: .bold))
                    Spacer()
                    Text("phase: \(r.phase)").font(.caption).foregroundStyle(.secondary)
                }

                Divider()
                Text("LIVE SCORES").font(.caption).foregroundStyle(.secondary)
                ForEach(Exercise.allCases, id: \.self) { e in
                    let v = r.scores[e] ?? 0
                    HStack(spacing: 8) {
                        Text(e.rawValue).font(.caption)
                            .foregroundStyle(e.rawValue == r.label ? .white : .secondary)
                            .frame(width: 120, alignment: .leading)
                        Bar(frac: v, color: e.rawValue == r.label ? ACCENT : Color(white: 0.45))
                        Text(String(format: "%.2f", v)).font(.caption2.monospaced())
                            .foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    }
                }

                Divider()
                Text("BODY").font(.caption).foregroundStyle(.secondary)
                Text(r.orientation).font(.callout)
                if r.hasPerson {
                    if r.fullBody {
                        Label("Full body in frame", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).font(.callout)
                    } else {
                        Label("Step back — not fully in frame", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).font(.callout)
                        if !r.missing.isEmpty {
                            Text("can't see: " + r.missing.prefix(4).joined(separator: ", "))
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                angleRow("elbow", r.elbow); angleRow("knee", r.knee)
                angleRow("hip", r.hip);     angleRow("torso incline", r.incline)

                Divider()
                HStack {
                    Text(String(format: "FPS %.0f", engine.fps)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Label(r.pose3D ? "3D angles" : "2D fallback",
                          systemImage: r.pose3D ? "cube.fill" : "square.dashed")
                        .font(.caption2)
                        .foregroundStyle(r.pose3D ? ACCENT : .secondary)
                }

                Spacer(minLength: 8)
                Text("Stand back so head-to-ankles is in frame.\nSide-on works best for push-ups / squats / lunges.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(18)
        }
        .background(Color(white: 0.10))
    }

    private func angleRow(_ name: String, _ value: Double) -> some View {
        HStack {
            Text(name).font(.caption.monospaced()).foregroundStyle(.secondary)
            Spacer()
            Text(String(format: "%3.0f°", value)).font(.caption.monospaced())
        }
    }
}

struct Bar: View {
    let frac: Double
    let color: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.25)).frame(height: 10)
                Capsule().fill(color)
                    .frame(width: max(0, min(1, frac)) * geo.size.width, height: 10)
            }
        }.frame(height: 10)
    }
}
