// ExerciseClassifier.swift
//
// Geometric exercise classifier. Decides WHICH exercise is being performed
// from body-pose keypoints, using joint angles + body orientation + which
// joint is moving.
//
// Two complementary signals are combined:
//   • joint ANGLES come from 3-D positions (Vision 3D body pose, metres) —
//     true anatomical angles that are viewpoint-independent;
//   • ORIENTATION / position checks come from the 2-D image projection.
// If 3-D isn't available on a frame, angles fall back to the 2-D projection.
//
// 2-D points are normalised with y pointing UP (Vision convention); `aspect`
// (= imageWidth/imageHeight) undoes the non-square squashing for 2-D angles.

import Foundation

enum Joint: String, CaseIterable {
    case nose, lSh, rSh, lEl, rEl, lWr, rWr, lHip, rHip, lKn, rKn, lAn, rAn
}

struct P { var x: Double; var y: Double; var c: Double }     // 2-D normalised, c = confidence
struct V3 { var x: Double; var y: Double; var z: Double }    // 3-D position, metres

enum Exercise: String, CaseIterable {
    case pushup        = "Push-up"
    case diamond       = "Diamond push-up"
    case plank         = "Plank"
    case situp         = "Sit-up"
    case squat         = "Squat"
    case squatHold     = "Squat hold"
    case lunge         = "Lunge"
    case jumpingJacks  = "Jumping jacks"
}

struct Classification {
    var label = "—"
    var confidence = 0.0
    var scores: [Exercise: Double] = [:]
    var orientation = "—"
    var fullBody = false
    var missing: [String] = []
    var elbow = 0.0, knee = 0.0, hip = 0.0, incline = 0.0
    var reps = 0
    var phase = "up"
    var hasPerson = false
    var pose3D = false          // were angles computed from 3-D this frame?
}

// MARK: - math helpers
private func clamp01(_ x: Double) -> Double { x < 0 ? 0 : (x > 1 ? 1 : x) }
private func ge(_ x: Double, _ t: Double, _ soft: Double = 10) -> Double { clamp01((x - (t - soft)) / (2 * soft)) }
private func le(_ x: Double, _ t: Double, _ soft: Double = 10) -> Double { clamp01(((t + soft) - x) / (2 * soft)) }
private func band(_ x: Double, _ lo: Double, _ hi: Double, _ soft: Double = 15) -> Double { min(ge(x, lo, soft), le(x, hi, soft)) }
private func sat(_ x: Double) -> Double { clamp01(x) }

/// 2-D angle (deg) at vertex `b` in the image plane (x scaled by aspect).
private func angle2D(_ a: P, _ b: P, _ c: P, _ aspect: Double) -> Double {
    let ax = (a.x - b.x) * aspect, ay = a.y - b.y
    let cx = (c.x - b.x) * aspect, cy = c.y - b.y
    let dot = ax * cx + ay * cy
    let n1 = (ax * ax + ay * ay).squareRoot(), n2 = (cx * cx + cy * cy).squareRoot()
    if n1 == 0 || n2 == 0 { return 0 }
    return acos(max(-1, min(1, dot / (n1 * n2)))) * 180 / .pi
}

/// 3-D angle (deg) at vertex `b` formed by a-b-c (dot product / arccos).
private func angle3D(_ a: V3, _ b: V3, _ c: V3) -> Double {
    let ax = a.x - b.x, ay = a.y - b.y, az = a.z - b.z
    let cx = c.x - b.x, cy = c.y - b.y, cz = c.z - b.z
    let dot = ax * cx + ay * cy + az * cz
    let n1 = (ax * ax + ay * ay + az * az).squareRoot()
    let n2 = (cx * cx + cy * cy + cz * cz).squareRoot()
    if n1 == 0 || n2 == 0 { return 0 }
    return acos(max(-1, min(1, dot / (n1 * n2)))) * 180 / .pi
}

// MARK: - features
private struct Features {
    var elbow = 180.0, knee = 180.0, hip = 180.0, kneeAsym = 0.0
    var torsoIncline = 0.0, verticalExtent = 0.0
    var spreadRatio = 1.0, wristGapRatio = 1.0
    var handsAboveSh = false
    var visible = false
    var missing: [String] = []
    var used3D = false
}

final class ExerciseClassifier {
    private let coreJoints: [Joint] = [.lSh, .rSh, .lHip, .rHip, .lKn, .rKn]
    private let names: [Joint: String] = [
        .lSh: "L shoulder", .rSh: "R shoulder", .lHip: "L hip", .rHip: "R hip",
        .lKn: "L knee", .rKn: "R knee", .lAn: "L ankle", .rAn: "R ankle",
    ]

    private var window: [(t: Double, elbow: Double, knee: Double, hip: Double, hands: Bool)] = []
    private let winSec = 1.3
    private var smoothed: [Exercise: Double] = Dictionary(uniqueKeysWithValues: Exercise.allCases.map { ($0, 0.0) })
    private var reps = 0
    private var phase = "up"
    private var lastLabel: String? = nil

    private func avg(_ a: Double?, _ b: Double?, _ def: Double) -> Double {
        switch (a, b) {
        case let (x?, y?): return (x + y) / 2
        case let (x?, nil): return x
        case let (nil, y?): return y
        default: return def
        }
    }

    private func features(_ p: [Joint: P], _ p3: [Joint: V3], _ aspect: Double) -> Features {
        var f = Features()
        for j in coreJoints where (p[j]?.c ?? 0) < 0.5 { f.missing.append(names[j] ?? j.rawValue) }
        f.visible = f.missing.isEmpty

        // --- joint angles: prefer 3-D, fall back to 2-D image plane ---
        func ang(_ a: Joint, _ b: Joint, _ c: Joint) -> Double? {
            if let A = p3[a], let B = p3[b], let C = p3[c] {
                f.used3D = true
                return angle3D(A, B, C)
            }
            if let A = p[a], let B = p[b], let C = p[c] {
                return angle2D(A, B, C, aspect)
            }
            return nil
        }
        f.elbow = avg(ang(.lSh, .lEl, .lWr), ang(.rSh, .rEl, .rWr), 180)
        let kneeL = ang(.lHip, .lKn, .lAn), kneeR = ang(.rHip, .rKn, .rAn)
        f.knee = avg(kneeL, kneeR, 180)
        f.kneeAsym = (kneeL != nil && kneeR != nil) ? abs(kneeL! - kneeR!) : 0
        f.hip = avg(ang(.lSh, .lHip, .lKn), ang(.rSh, .rHip, .rKn), 180)

        // --- orientation / position: 2-D image projection (convention-agnostic) ---
        func mid(_ a: Joint, _ b: Joint) -> (x: Double, y: Double)? {
            guard let A = p[a], let B = p[b] else { return nil }
            return ((A.x + B.x) / 2, (A.y + B.y) / 2)
        }
        if let sh = mid(.lSh, .rSh), let hip = mid(.lHip, .rHip) {
            let dx = (hip.x - sh.x) * aspect, dy = hip.y - sh.y
            f.torsoIncline = atan2(abs(dx), abs(dy) + 1e-6) * 180 / .pi
            if let an = mid(.lAn, .rAn) { f.verticalExtent = abs(sh.y - an.y) }
        }
        if let lSh = p[.lSh], let rSh = p[.rSh] {
            let shW = abs(lSh.x - rSh.x) + 1e-6
            if let lAn = p[.lAn], let rAn = p[.rAn] { f.spreadRatio = abs(lAn.x - rAn.x) / shW }
            if let lWr = p[.lWr], let rWr = p[.rWr] { f.wristGapRatio = abs(lWr.x - rWr.x) / shW }
        }
        // hands above shoulders: use 3-D y (known up) if present, else 2-D y (up)
        if let lWr3 = p3[.lWr], let rWr3 = p3[.rWr], let lSh3 = p3[.lSh], let rSh3 = p3[.rSh] {
            f.handsAboveSh = (lWr3.y > lSh3.y) && (rWr3.y > rSh3.y)
        } else if let lWr = p[.lWr], let rWr = p[.rWr], let lSh = p[.lSh], let rSh = p[.rSh] {
            f.handsAboveSh = (lWr.y > lSh.y) && (rWr.y > rSh.y)
        }
        return f
    }

    private func ranges() -> (er: Double, kr: Double, hr: Double, handsChanged: Bool) {
        guard window.count >= 3 else { return (0, 0, 0, false) }
        let es = window.map { $0.elbow }, ks = window.map { $0.knee }, hs = window.map { $0.hip }
        let ha = window.map { $0.hands }
        return (es.max()! - es.min()!, ks.max()! - ks.min()!, hs.max()! - hs.min()!,
                ha.contains(true) && ha.contains(false))
    }

    /// Run one frame. `now` is a monotonic time in seconds.
    func update(_ p: [Joint: P], _ p3: [Joint: V3], aspect: Double, now: Double) -> Classification {
        var out = Classification()
        out.hasPerson = !p.isEmpty
        let f = features(p, p3, aspect)
        out.elbow = f.elbow; out.knee = f.knee; out.hip = f.hip; out.incline = f.torsoIncline
        out.missing = f.missing; out.fullBody = f.visible; out.pose3D = f.used3D

        if !out.hasPerson { out.orientation = "—" }
        else if f.torsoIncline > 55 { out.orientation = "Horizontal (push-up / plank)" }
        else if f.torsoIncline < 38 && f.verticalExtent > 0.30 { out.orientation = "Upright (standing)" }
        else { out.orientation = "Reclined / partial" }

        window.append((now, f.elbow, f.knee, f.hip, f.handsAboveSh))
        while let first = window.first, now - first.t > winSec { window.removeFirst() }

        if !out.hasPerson {
            out.label = "No person detected"; lastLabel = nil; reps = 0; phase = "up"
            out.scores = smoothed; out.reps = reps; out.phase = phase
            return out
        }
        if !f.visible {
            out.label = "Step into frame"; out.confidence = 0
            for e in Exercise.allCases { smoothed[e]! *= 0.85 }
            out.scores = smoothed; out.reps = reps; out.phase = phase
            return out
        }

        let (er, kr, hr, handsChanged) = ranges()
        let moving = max(er, max(kr, hr))
        let staticness = sat(1.0 - moving / 25.0)

        let HORIZ = ge(f.torsoIncline, 55, 18)
        let UPRIGHT = le(f.torsoIncline, 38, 16) * ge(f.verticalExtent, 0.30, 0.12)
        let ELBOW_MOVE = sat(er / 45.0)
        let KNEE_MOVE = sat(kr / 40.0)
        let HIP_MOVE = sat(hr / 35.0)
        let KNEE_BENT = band(f.knee, 50, 140, 20)
        let KNEE_STRAIGHT = ge(f.knee, 150, 18)
        let HIP_STRAIGHT = ge(f.hip, 150, 18)
        let KNEE_SYM = le(f.kneeAsym, 28, 14)
        let KNEE_ASYM = ge(f.kneeAsym, 38, 16)
        let WRISTS_TOGETHER = le(f.wristGapRatio, 0.65, 0.25)
        let WRISTS_APART = ge(f.wristGapRatio, 0.70, 0.25)
        let LEGS_SPREAD = ge(f.spreadRatio, 1.25, 0.35)
        let RECLINED = ge(f.torsoIncline, 30, 22) * le(f.verticalExtent, 0.30, 0.14)

        let amax = max(er, max(kr, max(hr, 1e-6)))
        let elbowDom = er / amax, kneeDom = kr / amax, hipDom = hr / amax

        var s: [Exercise: Double] = [:]
        s[.pushup]    = HORIZ * ELBOW_MOVE * elbowDom * (0.5 + 0.5 * HIP_STRAIGHT) * WRISTS_APART
        s[.diamond]   = HORIZ * ELBOW_MOVE * elbowDom * WRISTS_TOGETHER
        s[.plank]     = HORIZ * staticness * HIP_STRAIGHT * (0.4 + 0.6 * KNEE_STRAIGHT)
        s[.situp]     = RECLINED * HIP_MOVE * hipDom * KNEE_BENT
        s[.squat]     = UPRIGHT * KNEE_MOVE * kneeDom * KNEE_SYM
        s[.lunge]     = UPRIGHT * KNEE_MOVE * kneeDom * KNEE_ASYM
        s[.squatHold] = UPRIGHT * staticness * KNEE_BENT * KNEE_SYM
        let jjArms = (handsChanged || f.handsAboveSh) ? 1.0 : 0.0
        s[.jumpingJacks] = UPRIGHT * jjArms * (0.4 + 0.6 * LEGS_SPREAD)

        let a = 0.35
        for e in Exercise.allCases { smoothed[e] = (1 - a) * smoothed[e]! + a * (s[e] ?? 0) }

        let best = Exercise.allCases.max { smoothed[$0]! < smoothed[$1]! }!
        let bestVal = smoothed[best]!
        if bestVal < 0.18 {
            out.label = "Detecting…"; out.confidence = bestVal
        } else {
            out.label = best.rawValue; out.confidence = bestVal
            countRep(best, f)
        }
        out.scores = smoothed; out.reps = reps; out.phase = phase
        return out
    }

    private func countRep(_ ex: Exercise, _ f: Features) {
        if ex.rawValue != lastLabel { lastLabel = ex.rawValue; reps = 0; phase = "up"; return }
        var a: Double? = nil, down = 0.0, up = 0.0
        switch ex {
        case .pushup, .diamond: a = f.elbow; down = 100; up = 150
        case .squat, .lunge:    a = f.knee;  down = 100; up = 150
        case .situp:            a = f.hip;   down = 95;  up = 130
        default: return
        }
        guard let ang = a else { return }
        if phase == "up" && ang < down { phase = "down" }
        else if phase == "down" && ang > up { phase = "up"; reps += 1 }
    }
}
