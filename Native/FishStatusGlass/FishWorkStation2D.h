// V5 Native CoreGraphics Port of FishWorkStation.cs & FishRiceBurst.cs!
// - 3D-projected isometric generator on 4 stationary rubber feet + rocking upper housing!
// - Rotating side crank arm + free-bearing horizontal TWO-HAND cylindrical grip bar!
// - Contiguous 0..5 reset battery charge meter + centered yellow lightning badge!
// - 8 staggered branched crackling cyan/gold electric arcs + flying sparks!
// - Power strips + sagging catenary cords + traveling electric spark pulses!
// - Simmering wobbling cookers with pressure-bouncing lids + full FishRiceBurst lid-toss completion pop!
#pragma once
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include "FishSkinnedMesh2D.h"

typedef struct {
    CGPoint genCenter;
    float rockRad;
    CGPoint axleWorld;     // Side shaft hub on generator left wall
    CGPoint gripCenter;    // Center of rotating horizontal two-hand grip bar
    CGPoint handGripL;     // Left fist grasp target on horizontal bar
    CGPoint handGripR;     // Right fist grasp target on horizontal bar
    CGPoint outletWorld[2];
    int filledCells;       // 0..5 resetting each crank revolution!
} FishGenPose2D;

static inline float FishElecHash(int seed) {
    uint32_t x = (uint32_t)seed;
    x ^= x >> 16; x *= 0x7feb352dU;
    x ^= x >> 15; x *= 0x846ca68bU;
    x ^= x >> 16;
    return (float)(x & 0xffffffU) / 16777215.0f;
}

static inline float FishCrankAngleAt(double time) {
    double a = fmod(time * 4.4, M_PI * 2.0);
    return (float)(a < 0 ? a + M_PI * 2.0 : a);
}

static inline FishGenPose2D FishEvalGeneratorPose(double time, float workWeight) {
    FishGenPose2D p;
    float phase = FishCrankAngleAt(time);
    // Generator stands on right floor (x=242, y=100), with side crank bar positioned inside exact 2-hand bent-elbow reach!
    float slideIn = (1.0f - workWeight) * 16.0f;
    CGPoint pivot = CGPointMake(244.0f + slideIn, 48.0f);
    p.rockRad = (0.040f * sinf(phase) + 0.012f * cosf(phase)) * workWeight;
    float cs = cosf(p.rockRad), sn = sinf(p.rockRad);

    p.genCenter = CGPointMake(pivot.x - 52.0f * sn, pivot.y + 52.0f * cs);
    p.axleWorld = CGPointMake(p.genCenter.x - 36.0f * cs - 20.0f * sn,
                              p.genCenter.y - 36.0f * sn + 20.0f * cs);

    // 3D Isometric circular crank orbit (radius 11.5 x 16.5 pt -> locked 2-hand bent-elbow contact all 360 deg!)
    float ox = -11.5f * sinf(phase);
    float oy =  16.5f * cosf(phase);
    p.gripCenter = CGPointMake(p.axleWorld.x - 24.0f + ox, p.axleWorld.y - 4.0f + oy);
    p.handGripR = CGPointMake(p.gripCenter.x + 9.5f, p.gripCenter.y + 1.0f);
    p.handGripL = CGPointMake(p.gripCenter.x - 9.5f, p.gripCenter.y - 1.0f);

    p.outletWorld[0] = CGPointMake(p.genCenter.x - 4.0f * cs - (-29.0f) * sn, p.genCenter.y - 4.0f * sn + (-29.0f) * cs);
    p.outletWorld[1] = CGPointMake(p.genCenter.x + 15.0f * cs - (-29.0f) * sn, p.genCenter.y + 15.0f * sn + (-29.0f) * cs);

    // Contiguous 0..5 reset battery meter (exact FishWorkStation.cs line 408!)
    float charge = fmodf((float)(time * 4.4 / (M_PI * 2.0)), 1.0f);
    int filled = (int)floorf(charge * 6.0f);
    p.filledCells = filled < 0 ? 0 : (filled > 5 ? 5 : filled);
    return p;
}

// Draws Generator Housing, Stationary 4 Rubber Feet + Flexing Mounts, 0..5 Battery Meter,
// Lightning Badge, AC Sockets, and Branched Crackling Electricity (behind the near crank arm!)
static inline void FishDrawGeneratorBodyAndArcs(CGContextRef ctx, FishGenPose2D gp, double time, float alpha) {
    if (alpha <= 0.01f) return;
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, alpha);

    // 1. Stationary Floor Rubber Feet + Flexing Rubber Mounts (FishWorkStation.cs lines 280-287 & 397-402!)
    CGFloat fixedBaseX = gp.genCenter.x + 52.0 * sin(gp.rockRad);
    CGFloat fixedFloorY = 44.0;
    CGFloat footOffsetsX[4] = {-24.0, -6.0, 12.0, 26.0};
    CGFloat footOffsetsY[4] = {2.5, -2.5, 2.5, -2.5};
    float cs = cosf(gp.rockRad), sn = sinf(gp.rockRad);

    for (int i = 0; i < 4; i++) {
        CGPoint lower = CGPointMake(fixedBaseX + footOffsetsX[i], fixedFloorY + footOffsetsY[i]);
        CGPoint upperLocal = CGPointMake(footOffsetsX[i], -44.0);
        CGPoint upper = CGPointMake(gp.genCenter.x + upperLocal.x * cs - upperLocal.y * sn,
                                    gp.genCenter.y + upperLocal.x * sn + upperLocal.y * cs);
        // Flexing cylindrical mount
        CGContextSetRGBStrokeColor(ctx, 0.16, 0.19, 0.24, 1.0);
        CGContextSetLineWidth(ctx, 5.2);
        CGContextMoveToPoint(ctx, lower.x, lower.y + 3.0);
        CGContextAddLineToPoint(ctx, upper.x, upper.y);
        CGContextStrokePath(ctx);

        // Stationary dark rubber foot pad on floor!
        CGRect pad = CGRectMake(lower.x - 5.5, lower.y - 2.0, 11.0, 6.0);
        CGPathRef pp = CGPathCreateWithRoundedRect(pad, 2.2, 2.2, NULL);
        CGContextAddPath(ctx, pp);
        CGContextSetRGBFillColor(ctx, 0.13, 0.15, 0.20, 1.0);
        CGContextFillPath(ctx);
        CGPathRelease(pp);
    }

    // 2. Rocking Isometric Ivory Generator Housing (matches head-final.png & FishWorkStation.cs!)
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, gp.genCenter.x, gp.genCenter.y);
    CGContextRotateCTM(ctx, gp.rockRad);

    // Top rigid open-center carry handle!
    CGMutablePathRef handle = CGPathCreateMutable();
    CGPathMoveToPoint(handle, NULL, -14.0, 44.0);
    CGPathAddLineToPoint(handle, NULL, -14.0, 58.0);
    CGPathAddLineToPoint(handle, NULL,  18.0, 58.0);
    CGPathAddLineToPoint(handle, NULL,  18.0, 44.0);
    CGContextAddPath(ctx, handle);
    CGContextSetRGBStrokeColor(ctx, 0.18, 0.21, 0.27, 1.0);
    CGContextSetLineWidth(ctx, 6.5);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextStrokePath(ctx);
    CGPathRelease(handle);

    // Left shaded isometric side wall (-36..-16) + Front ivory face (-18..+34)
    CGMutablePathRef leftWall = CGPathCreateMutable();
    CGPathMoveToPoint(leftWall, NULL, -36.0, -40.0);
    CGPathAddLineToPoint(leftWall, NULL, -36.0,  42.0);
    CGPathAddLineToPoint(leftWall, NULL, -16.0,  46.0);
    CGPathAddLineToPoint(leftWall, NULL, -16.0, -44.0);
    CGPathCloseSubpath(leftWall);
    CGContextAddPath(ctx, leftWall);
    CGContextSetRGBFillColor(ctx, 0.85, 0.84, 0.79, 1.0);
    CGContextSetRGBStrokeColor(ctx, 0.16, 0.18, 0.24, 1.0);
    CGContextSetLineWidth(ctx, 2.2);
    CGContextDrawPath(ctx, kCGPathFillStroke);
    CGPathRelease(leftWall);

    // 4 dark cooling vents on left side wall
    CGContextSetRGBFillColor(ctx, 0.22, 0.25, 0.30, 0.85);
    for (int v = 0; v < 4; v++) {
        CGContextFillRect(ctx, CGRectMake(-31.0, 2.0 - v * 6.0, 10.0, 2.4));
    }

    // Main front ivory face
    CGRect frontRect = CGRectMake(-18.0, -44.0, 52.0, 90.0);
    CGPathRef frontPath = CGPathCreateWithRoundedRect(frontRect, 6.0, 6.0, NULL);
    CGContextAddPath(ctx, frontPath);
    CGContextSetRGBFillColor(ctx, 0.96, 0.95, 0.90, 1.0);
    CGContextSetRGBStrokeColor(ctx, 0.16, 0.18, 0.24, 1.0);
    CGContextSetLineWidth(ctx, 2.2);
    CGContextDrawPath(ctx, kCGPathFillStroke);
    CGPathRelease(frontPath);

    // 4 metallic corner screws
    CGContextSetRGBFillColor(ctx, 0.62, 0.66, 0.70, 1.0);
    double sx[2] = {-12.5, 27.5}, sy[2] = {-38.5, 39.5};
    for (int ix = 0; ix < 2; ix++)
        for (int iy = 0; iy < 2; iy++)
            CGContextFillEllipseInRect(ctx, CGRectMake(sx[ix] - 1.6, sy[iy] - 1.6, 3.2, 3.2));

    // Dark-green battery body + terminal nub + 5 contiguous bright-lime charge cells!
    CGRect batBody = CGRectMake(-10.5, 18.0, 35.0, 18.0);
    CGPathRef batPath = CGPathCreateWithRoundedRect(batBody, 3.5, 3.5, NULL);
    CGContextAddPath(ctx, batPath);
    CGContextSetRGBFillColor(ctx, 0.08, 0.22, 0.13, 1.0);
    CGContextSetRGBStrokeColor(ctx, 0.12, 0.16, 0.18, 1.0);
    CGContextSetLineWidth(ctx, 1.8);
    CGContextDrawPath(ctx, kCGPathFillStroke);
    CGPathRelease(batPath);
    CGContextFillRect(ctx, CGRectMake(24.5, 23.5, 3.2, 7.0)); // battery + terminal

    for (int cell = 0; cell < 5; cell++) {
        CGRect cr = CGRectMake(-7.5 + cell * 6.2, 21.0, 4.8, 12.0);
        if (cell < gp.filledCells) {
            CGContextSetRGBFillColor(ctx, 0.58, 0.96, 0.34, 1.0);
        } else {
            CGContextSetRGBFillColor(ctx, 0.04, 0.10, 0.06, 1.0);
        }
        CGContextFillRect(ctx, cr);
    }

    // Centered Yellow & Dark-Ink Round Power Lightning Badge!
    CGRect badgeRect = CGRectMake(-5.5, -13.5, 27.0, 27.0);
    CGContextSetRGBFillColor(ctx, 0.94, 0.82, 0.28, 1.0);
    CGContextSetRGBStrokeColor(ctx, 0.24, 0.19, 0.15, 1.0);
    CGContextSetLineWidth(ctx, 2.2);
    CGContextFillEllipseInRect(ctx, badgeRect);
    CGContextStrokeEllipseInRect(ctx, badgeRect);

    CGMutablePathRef bolt = CGPathCreateMutable();
    CGPathMoveToPoint(bolt, NULL, 10.5, 9.5);
    CGPathAddLineToPoint(bolt, NULL, 2.5, 0.5);
    CGPathAddLineToPoint(bolt, NULL, 8.2, 0.5);
    CGPathAddLineToPoint(bolt, NULL, 5.5, -9.5);
    CGPathAddLineToPoint(bolt, NULL, 13.8, -0.5);
    CGPathAddLineToPoint(bolt, NULL, 8.0, -0.5);
    CGPathCloseSubpath(bolt);
    CGContextAddPath(ctx, bolt);
    CGContextSetRGBFillColor(ctx, 0.24, 0.19, 0.15, 1.0);
    CGContextFillPath(ctx);
    CGPathRelease(bolt);

    // Two 3-Prong AC Outlets at bottom (-11..+5 and +9..+25, y=-37..-21)
    for (int sock = 0; sock < 2; sock++) {
        CGFloat ox = sock == 0 ? -11.5 : 8.5;
        CGRect sr = CGRectMake(ox, -37.5, 16.0, 15.0);
        CGPathRef sp = CGPathCreateWithRoundedRect(sr, 2.5, 2.5, NULL);
        CGContextAddPath(ctx, sp);
        CGContextSetRGBFillColor(ctx, 0.86, 0.87, 0.84, 1.0);
        CGContextSetRGBStrokeColor(ctx, 0.18, 0.20, 0.25, 1.0);
        CGContextSetLineWidth(ctx, 1.8);
        CGContextDrawPath(ctx, kCGPathFillStroke);
        CGPathRelease(sp);
        CGContextSetRGBFillColor(ctx, 0.12, 0.14, 0.18, 1.0);
        CGContextFillRect(ctx, CGRectMake(ox + 7.0, -27.5, 2.0, 3.6));
        CGContextFillRect(ctx, CGRectMake(ox + 3.8, -34.0, 2.0, 3.8));
        CGContextFillRect(ctx, CGRectMake(ox + 10.2, -34.0, 2.0, 3.8));
    }

    // Metallic Side Axle Hub at (-36, +22)
    CGContextSetRGBFillColor(ctx, 0.58, 0.63, 0.68, 1.0);
    CGContextSetRGBStrokeColor(ctx, 0.16, 0.18, 0.24, 1.0);
    CGContextSetLineWidth(ctx, 1.8);
    CGContextFillEllipseInRect(ctx, CGRectMake(-41.0, 17.0, 10.0, 10.0));
    CGContextStrokeEllipseInRect(ctx, CGRectMake(-41.0, 17.0, 10.0, 10.0));

    // 3. Staggered Branched Crackling Electric Arcs + Sparks (Direct Port of FishWorkStation.UpdateElectricity!)
    CGPoint arcStart[6] = {{-38, 36}, {36, 36}, {-38, -8}, {36, -8}, {-12, 49}, {10, 58}};
    CGPoint arcEnd[6]   = {{-38,  8}, {36,  8}, {-38,-36}, {36,-36}, { 24, 49}, {24, 48}};
    CGContextSetLineCap(ctx, kCGLineCapRound);
    for (int arc = 0; arc < 6; arc++) {
        float period = 0.36f + 0.17f * FishElecHash(arc + 173);
        float clock = (float)time + arc * 0.137f;
        int strike = (int)floorf(clock / period);
        float age = clock - strike * period;
        int seed = strike * 9176 + arc * 619 + 171;
        float dur = 0.075f + 0.045f * FishElecHash(seed + 1);
        float env = 0.0f;
        if (age >= 0 && age < dur) env = fminf(1.0f, age / 0.015f) * powf(1.0f - age / dur, 0.55f);
        float reAge = age - dur - 0.035f;
        if (reAge >= 0 && reAge < 0.045f) env += 0.60f * powf(1.0f - reAge / 0.045f, 0.55f);
        env = fminf(1.0f, env);
        if (env < 0.05f) continue;

        CGPoint sPt = arcStart[arc], ePt = arcEnd[arc];
        float dx = (float)(ePt.x - sPt.x), dy = (float)(ePt.y - sPt.y);
        float len = hypotf(dx, dy);
        float nx = -dy / len, ny = dx / len;
        CGPoint pts[7];
        for (int n = 0; n < 7; n++) {
            float t = (float)n / 6.0f;
            float zig = (FishElecHash(seed + n * 31 + 4) * 2.0f - 1.0f) * 4.2f * sinf(t * (float)M_PI);
            pts[n] = CGPointMake(sPt.x + dx * t + nx * zig, sPt.y + dy * t + ny * zig);
        }
        // Outer blue glow + bright cyan/gold core!
        CGContextSetRGBStrokeColor(ctx, 0.10, 0.45, 0.98, env * 0.55);
        CGContextSetLineWidth(ctx, 3.6);
        CGContextMoveToPoint(ctx, pts[0].x, pts[0].y);
        for (int n = 1; n < 7; n++) CGContextAddLineToPoint(ctx, pts[n].x, pts[n].y);
        CGContextStrokePath(ctx);

        if (arc >= 4) CGContextSetRGBStrokeColor(ctx, 1.0, 0.86, 0.24, env * 0.95);
        else          CGContextSetRGBStrokeColor(ctx, 0.42, 0.88, 1.0, env * 0.95);
        CGContextSetLineWidth(ctx, 1.5);
        CGContextMoveToPoint(ctx, pts[0].x, pts[0].y);
        for (int n = 1; n < 7; n++) CGContextAddLineToPoint(ctx, pts[n].x, pts[n].y);
        CGContextStrokePath(ctx);

        // Branch fork + flying spark!
        CGPoint forkOrig = pts[3];
        float outSign = (arc % 2 == 0) ? -1.0f : 1.0f;
        CGPoint forkEnd = CGPointMake(forkOrig.x + outSign * 6.5f, forkOrig.y + 4.5f);
        CGContextSetLineWidth(ctx, 1.1);
        CGContextMoveToPoint(ctx, forkOrig.x, forkOrig.y);
        CGContextAddLineToPoint(ctx, forkEnd.x, forkEnd.y);
        CGContextStrokePath(ctx);

        float spLife = fminf(1.0f, age / 0.16f);
        CGPoint spPt = CGPointMake(pts[2].x + outSign * (2.0f + 9.0f * spLife), pts[2].y + 4.0f * spLife - 5.0f * spLife * spLife);
        CGContextSetRGBFillColor(ctx, 1.0, 0.78, 0.25, (1.0f - spLife) * 0.9f);
        CGContextFillEllipseInRect(ctx, CGRectMake(spPt.x - 1.5, spPt.y - 1.5, 3.0, 3.0));
    }

    CGContextRestoreGState(ctx);
    CGContextRestoreGState(ctx);
}

// Draws the Rotating Metal Crank Arm + Horizontal Two-Hand Cylindrical Grip Bar!
static inline void FishDrawGeneratorCrankBar(CGContextRef ctx, FishGenPose2D gp, float alpha) {
    if (alpha <= 0.01f) return;
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, alpha);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    // 1. Offset Z-shaped metal crank arm from axleWorld -> right end of grip bar!
    CGPoint barRightEnd = CGPointMake(gp.gripCenter.x + 17.5f, gp.gripCenter.y + 2.0f);
    CGPoint barLeftEnd  = CGPointMake(gp.gripCenter.x - 17.5f, gp.gripCenter.y - 2.0f);
    CGPoint elbowCrank  = CGPointMake(gp.axleWorld.x - 6.0f, (gp.axleWorld.y + barRightEnd.y) * 0.5f);

    // Outline + metallic silver fill stroke for crank arm
    for (int pass = 0; pass < 2; pass++) {
        if (pass == 0) {
            CGContextSetRGBStrokeColor(ctx, 0.14, 0.17, 0.24, 1.0);
            CGContextSetLineWidth(ctx, 7.2);
        } else {
            CGContextSetRGBStrokeColor(ctx, 0.68, 0.72, 0.76, 1.0);
            CGContextSetLineWidth(ctx, 4.0);
        }
        CGContextMoveToPoint(ctx, gp.axleWorld.x, gp.axleWorld.y);
        CGContextAddLineToPoint(ctx, elbowCrank.x, elbowCrank.y);
        CGContextAddLineToPoint(ctx, barRightEnd.x, barRightEnd.y);
        CGContextStrokePath(ctx);
    }

    // 2. Wide Horizontal Dark-Charcoal Cylindrical Two-Hand Grip Bar (exact head-final.png & board-750.png!)
    for (int pass = 0; pass < 2; pass++) {
        if (pass == 0) {
            CGContextSetRGBStrokeColor(ctx, 0.09, 0.11, 0.16, 1.0);
            CGContextSetLineWidth(ctx, 8.6);
        } else {
            CGContextSetRGBStrokeColor(ctx, 0.24, 0.27, 0.34, 1.0);
            CGContextSetLineWidth(ctx, 5.4);
        }
        CGContextMoveToPoint(ctx, barLeftEnd.x, barLeftEnd.y);
        CGContextAddLineToPoint(ctx, barRightEnd.x, barRightEnd.y);
        CGContextStrokePath(ctx);
    }
    // Subtle specular highlight along top of horizontal grip bar
    CGContextSetRGBStrokeColor(ctx, 0.52, 0.56, 0.64, 0.55);
    CGContextSetLineWidth(ctx, 1.4);
    CGContextMoveToPoint(ctx, barLeftEnd.x + 2.0, barLeftEnd.y + 1.3);
    CGContextAddLineToPoint(ctx, barRightEnd.x - 2.0, barRightEnd.y + 1.3);
    CGContextStrokePath(ctx);

    CGContextRestoreGState(ctx);
}

// Draws Sagging Catenary Power Cord + Traveling Cyan Electric Spark Pulse (FishWorkStation.Cable!)
static inline void FishDrawPowerCord(CGContextRef ctx, CGPoint start, CGPoint end, double time, float seed, float alpha) {
    if (alpha <= 0.01f) return;
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, alpha);
    CGFloat sag = 10.0 + fmin(14.0, fabs(end.x - start.x) * 0.09);
    CGPoint ctrl = CGPointMake((start.x + end.x) * 0.5, fmin(start.y, end.y) - sag);

    // Plug block at generator outlet
    CGContextSetRGBFillColor(ctx, 0.16, 0.22, 0.36, 1.0);
    CGContextFillRect(ctx, CGRectMake(start.x - 3.5, start.y - 3.0, 7.0, 6.0));

    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetRGBStrokeColor(ctx, 0.14, 0.20, 0.32, 0.92);
    CGContextSetLineWidth(ctx, 2.4);
    CGContextMoveToPoint(ctx, start.x, start.y);
    CGContextAddQuadCurveToPoint(ctx, ctrl.x, ctrl.y, end.x, end.y);
    CGContextStrokePath(ctx);

    // Traveling electric pulse bead along cord (FishWorkStation.cs line 428!)
    float phase = fmodf((float)(time * 0.65 + seed * 0.23), 1.0f);
    if (phase < 0) phase += 1.0f;
    float u1 = 1.0f - phase;
    CGPoint spark = CGPointMake(u1 * u1 * start.x + 2.0f * u1 * phase * ctrl.x + phase * phase * end.x,
                                u1 * u1 * start.y + 2.0f * u1 * phase * ctrl.y + phase * phase * end.y);
    CGContextSetRGBFillColor(ctx, 0.35, 0.88, 1.0, 0.90);
    CGContextFillEllipseInRect(ctx, CGRectMake(spark.x - 2.4, spark.y - 2.4, 4.8, 4.8));
    CGContextRestoreGState(ctx);
}

// Draws FishRiceBurst Completion Choreography (pot pressure squash -> spinning lid launch -> poof & particles -> hopping rice bowl!)
static inline void FishDrawRiceBurstOverlay(CGContextRef ctx, CGPoint slotPos, double age) {
    if (age < 0.0 || age > 1.25) return;
    CGContextSaveGState(ctx);

    // 1. Launching Spinning Cooker Lid (0.08..0.88s, FishRiceBurst.cs lines 163-165!)
    if (age >= 0.06 && age < 0.88) {
        float toss = (float)fmin(1.0, (age - 0.06) / 0.78);
        float lx = (float)slotPos.x - 22.0f * toss;
        float ly = (float)slotPos.y + 18.0f + 62.0f * 4.0f * toss * (1.0f - toss) + 14.0f * toss;
        float fade = toss > 0.65f ? (1.0f - (toss - 0.65f) / 0.35f) : 1.0f;
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, lx, ly);
        CGContextRotateCTM(ctx, -3.8f * toss);
        CGContextScaleCTM(ctx, fade, fade);
        CGContextSetRGBFillColor(ctx, 0.86, 0.89, 0.94, fade);
        CGContextSetRGBStrokeColor(ctx, 0.16, 0.20, 0.30, fade);
        CGContextSetLineWidth(ctx, 1.8);
        CGContextFillEllipseInRect(ctx, CGRectMake(-16.0, -5.0, 32.0, 10.0));
        CGContextStrokeEllipseInRect(ctx, CGRectMake(-16.0, -5.0, 32.0, 10.0));
        CGContextSetRGBFillColor(ctx, 0.22, 0.26, 0.36, fade);
        CGContextFillEllipseInRect(ctx, CGRectMake(-4.5, 3.0, 9.0, 4.5));
        CGContextRestoreGState(ctx);
    }

    // 2. Cream Poof Cloud + 20 Outward Golden/Rice Burst Particles (0.14..0.80s, FishRiceBurst.cs lines 172-184!)
    if (age >= 0.14 && age < 0.82) {
        float b = (float)((age - 0.14) / 0.68);
        float pAlpha = sinf(b * (float)M_PI) * 0.88f;
        // Soft 6-lobe poof cloud
        CGContextSetRGBFillColor(ctx, 1.0, 0.98, 0.92, pAlpha * 0.68f);
        float cScale = 0.7f + b * 0.65f;
        for (int k = 0; k < 6; k++) {
            float a = k * (float)M_PI * 2.0f / 6.0f;
            CGFloat cx = slotPos.x + cosf(a) * 10.0f * cScale;
            CGFloat cy = slotPos.y + 8.0f + sinf(a) * 8.0f * cScale;
            CGContextFillEllipseInRect(ctx, CGRectMake(cx - 10.0 * cScale, cy - 9.0 * cScale, 20.0 * cScale, 18.0 * cScale));
        }
        // Flying golden stars & rice grains!
        for (int k = 0; k < 20; k++) {
            float a = FishElecHash(k * 43 + 19) * (float)M_PI * 2.0f;
            float vx = cosf(a) * (14.0f + FishElecHash(k * 17 + 3) * 18.0f);
            float vy = 26.0f + FishElecHash(k * 29 + 7) * 38.0f;
            CGFloat gx = slotPos.x + vx * b;
            CGFloat gy = slotPos.y + 12.0 + vy * b - 34.0 * b * b;
            if (k % 4 == 0) CGContextSetRGBFillColor(ctx, 1.0, 0.82, 0.28, pAlpha);
            else            CGContextSetRGBFillColor(ctx, 1.0, 0.99, 0.92, pAlpha);
            CGContextFillEllipseInRect(ctx, CGRectMake(gx - 2.6, gy - 1.8, 5.2, 3.6));
        }
    }

    CGContextRestoreGState(ctx);
}
