// CoFish layered 2D puppet. Registered left, rest and right face drawings share
// a head mesh, with the live gaze, blink and secondary motion applied in that pose.

#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#import "FishSkinnedMesh2D.h"

typedef struct {
    FishTex2D *tex;
    int ox, oy, w, h;
} FishP25DLayer;

typedef enum {
    FishV15LayerWhaleTail = 0,
    FishV15LayerBackHair  = 1,
    FishV15LayerEarL      = 2,
    FishV15LayerEarR      = 3,
    FishV15LayerBodyCore  = 4,
    FishV15LayerArmL      = 5,
    FishV15LayerArmR      = 6,
    FishV15LayerHeadClean = 7,
    FishV15LayerHeadband  = 8,
    FishV15LayerBowR      = 9,
    FishV15LayerBangs     = 10,
    FishV15LayerSideLocks = 11,
    FishV15LayerAhoge     = 12,
    FishV15LayerCount     = 13
} FishV15LayerKind;

typedef struct {
    float x, y;   // Stage coords (`312 x 416` bottom-up pt)
    float u, v;   // Texture UV `[0..1]`
    float invW;   // Perspective `kFocal / (kFocal - Z)` weight
} FishV15ProjVert2D;

typedef struct {
    float x, y;
} FishTurnOffset;

typedef struct {
    float yaw;
    FishP25DLayer face;         // A complete painted head in common texture coordinates
} FishHeadTurnKey;

typedef struct {
    int side;
    float shape, tangent, ink;
} FishHeadTurnMix;

typedef struct {
    FishV15LayerKind kind;
    const FishP25DLayer *layer;
    int cols, rows;
    float sx0, sy0, sx1, sy1;
    float *restX, *restY, *restZ;
    float *restSx, *restSy;
    float *u, *v;
    float *wLocal, *wAux;
    FishTurnOffset *turnOffsets[2];
    FishTurnOffset *turnTangent;
} FishV15Mesh2D;

typedef struct {
    BOOL ready;
    BOOL hasLayeredParts;
    BOOL hasMultiView;
    int srcW, srcH;
    FishHeadTurnKey headTurns[2];
    FishP25DLayer restFace;
    float restYaw;

    FishP25DLayer fullBase;
    FishP25DLayer whaleTail;
    FishP25DLayer backHair;
    FishP25DLayer earL;
    FishP25DLayer earR;
    FishP25DLayer bodyCore;
    FishP25DLayer armL;
    FishP25DLayer armR;
    FishP25DLayer ahoge;
    FishP25DLayer headCore;
    FishP25DLayer headClean;
    FishP25DLayer headband;
    FishP25DLayer bowR;
    FishP25DLayer bangs;
    FishP25DLayer sideLocks;
    FishP25DLayer sockSclera;
    FishP25DLayer irisL;
    FishP25DLayer irisR;
    FishP25DLayer blinkBand;
    FishP25DLayer blinkViews[3];
    FishP25DLayer gazeWarp;
    FishTex2D gazeScratch;

    FishTex2D *liveHeadTex;
    FishP25DLayer liveHeadLayer;

    // 13 3D-guided 2D layer meshes
    FishV15Mesh2D layerMeshes[FishV15LayerCount];

    FishV15ProjVert2D *projScratch;
    int projScratchCap;
} FishP25DRigAssets;

typedef struct {
    BOOL initialized;
    float headYaw, headPitch, headRoll;
    float headYawVel, headPitchVel, headRollVel;
    float chestYaw, chestPitch, chestRoll;
    float pelvisYaw, pelvisPitch, hipSwayX, hipTilt, crouchY, jumpY;
    float jumpVel;
    float clipPoseYawBias, clipPosePitchBias, clipPoseRollBias;
    float artHoming;

    float rearWaveX, rearVelX, rearWaveZ, rearVelZ;
    float bangsSwayAng, bangsVelAng;
    float sideLockAng, sideLockVel, sideLockPitch, sideLockPitchVel;
    float ahogeAng, ahogeVel, ahogePitch, ahogePitchVel;
    float earAngL, earVelL, earAngR, earVelR;
    float armAngL, armVelL, armAngR, armVelR, armPitchL, armPitchR;
    float tailAng, tailVel, tailYaw, tailYawVel;
    float curlVelY;
    float skirtFlare, skirtFlareVel;
} FishP25DSimState;

static const float kFishP25DFocal = 540.0f;
static const float kFishP25DCamX  = 156.0f;
static const float kFishP25DCamY  = 212.0f;

static inline float FishP25DClamp(float v, float lo, float hi) { return fmaxf(lo, fminf(hi, v)); }
static inline float FishP25DLerp(float a, float b, float t) { return a + (b - a) * t; }
static inline float FishP25DSmoother01(float t) {
    t = fmaxf(0.0f, fminf(1.0f, t));
    return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f);
}
static inline float FishP25DSmoothStep(float e0, float e1, float x) {
    if (fabsf(e1 - e0) < 1e-5f) return x >= e1 ? 1.0f : 0.0f;
    float t = FishP25DClamp((x - e0) / (e1 - e0), 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}
static inline float FishP25DSmoothRange(float e0, float e1, float x) {
    if (fabsf(e1 - e0) < 1e-5f) return x >= e1 ? 1.0f : 0.0f;
    return FishP25DSmoother01((x - e0) / (e1 - e0));
}

static inline CGPoint FishP25DSrcToStagePt(float sx, float sy) {
    const float stageW = 312.0f, stageH = 416.0f, srcW = 672.0f, srcH = 896.0f;
    const float fit = fminf(stageW / srcW, stageH / srcH) * 0.88f;
    const float dw = srcW * fit, dh = srcH * fit;
    const float dx = (stageW - dw) * 0.5f, topMarginPt = (stageH - dh) * 0.5f + 6.4f;
    return CGPointMake(dx + sx * fit, stageH - (topMarginPt + sy * fit));
}
static inline CGPoint FishP25DStagePtToSrc(float px, float py) {
    const float stageW = 312.0f, stageH = 416.0f, srcW = 672.0f, srcH = 896.0f;
    const float fit = fminf(stageW / srcW, stageH / srcH) * 0.88f;
    const float dw = srcW * fit, dh = srcH * fit;
    const float dx = (stageW - dw) * 0.5f, topMarginPt = (stageH - dh) * 0.5f + 6.4f;
    return CGPointMake((px - dx) / fit, (stageH - py - topMarginPt) / fit);
}

static inline void FishP25DUnprojectRest3D(float screenX, float screenY, float z0,
                                           float *outX3D, float *outY3D) {
    float invS = (kFishP25DFocal - z0) / kFishP25DFocal;
    *outX3D = kFishP25DCamX + (screenX - kFishP25DCamX) * invS;
    *outY3D = kFishP25DCamY + (screenY - kFishP25DCamY) * invS;
}
static inline CGPoint FishP25DProject3DWithW(float X, float Y, float Z, float *outInvW) {
    float denom = fmaxf(180.0f, kFishP25DFocal - Z);
    float s = kFishP25DFocal / denom;
    if (outInvW) *outInvW = s;
    return CGPointMake(kFishP25DCamX + (X - kFishP25DCamX) * s,
                       kFishP25DCamY + (Y - kFishP25DCamY) * s);
}
static inline CGPoint FishP25DProject3D(float X, float Y, float Z) {
    return FishP25DProject3DWithW(X, Y, Z, NULL);
}

static inline void FishP25DRotate3D(float inX, float inY, float inZ,
                                    float px, float py, float pz,
                                    float yaw, float pitch, float roll,
                                    float *outX, float *outY, float *outZ) {
    float lx = inX - px, ly = inY - py, lz = inZ - pz;
    float cr = cosf(roll), sr = sinf(roll);
    float x1 = lx * cr - ly * sr, y1 = lx * sr + ly * cr, z1 = lz;
    float cp = cosf(pitch), sp = sinf(pitch);
    float x2 = x1, y2 = y1 * cp - z1 * sp, z2 = y1 * sp + z1 * cp;
    float cy = cosf(yaw), sy = sinf(yaw);
    float x3 = x2 * cy + z2 * sy, y3 = y2, z3 = -x2 * sy + z2 * cy;
    *outX = px + x3; *outY = py + y3; *outZ = pz + z3;
}

// Separates Pitch/Roll joint (`pzPitch = 0pt` ear-line) from Cranial Yaw Arc (`pzYaw = -28pt` occiput)
// so Pitch ±10° stays vertically centered while Yaw -18°..+22° naturally sweeps the face meridian!
static inline void FishV16RotateCranial3D(float inX, float inY, float inZ,
                                          float px, float py, float pzPitch, float pzYaw,
                                          float yaw, float pitch, float roll,
                                          float *outX, float *outY, float *outZ) {
    float x1, y1, z1;
    FishP25DRotate3D(inX, inY, inZ, px, py, pzPitch, 0.0f, pitch, roll, &x1, &y1, &z1);
    FishP25DRotate3D(x1,  y1,  z1,  px, py, pzYaw,   yaw,  0.0f,  0.0f, outX, outY, outZ);
}

#pragma mark - Waterproof 28.4 Sub-Pixel Top-Left 1/w Perspective 2D Mesh Rasterizer

static inline void FishV15DrawTriangle2D(FishCanvas2D *canvas, const FishTex2D *tex,
                                         FishV15ProjVert2D v0, FishV15ProjVert2D v1, FishV15ProjVert2D v2) {
    if (!tex || !tex->rgba) return;
    const float S = (float)canvas->scale;
    const float H = (float)canvas->height;
    float x0 = v0.x * S, y0 = H - v0.y * S;
    float x1 = v1.x * S, y1 = H - v1.y * S;
    float x2 = v2.x * S, y2 = H - v2.y * S;

    float area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
    if (fabsf(area) < 1e-3f) return;
    if (area < 0.0f) {
        FishV15ProjVert2D tv = v1; v1 = v2; v2 = tv;
        float tx = x1, ty = y1; x1 = x2; y1 = y2; x2 = tx; y2 = ty;
    }

    int64_t X0 = (int64_t)llroundf(x0 * 16.0f), Y0 = (int64_t)llroundf(y0 * 16.0f);
    int64_t X1 = (int64_t)llroundf(x1 * 16.0f), Y1 = (int64_t)llroundf(y1 * 16.0f);
    int64_t X2 = (int64_t)llroundf(x2 * 16.0f), Y2 = (int64_t)llroundf(y2 * 16.0f);

    int64_t area2 = (X1 - X0) * (Y2 - Y0) - (X2 - X0) * (Y1 - Y0);
    if (area2 <= 0) return;
    float invArea2 = 1.0f / (float)area2;

    int minX = MAX(0, (int)((MIN(X0, MIN(X1, X2)) + 7) >> 4));
    int maxX = MIN(canvas->width  - 1, (int)((MAX(X0, MAX(X1, X2)) + 8) >> 4));
    int minY = MAX(0, (int)((MIN(Y0, MIN(Y1, Y2)) + 7) >> 4));
    int maxY = MIN(canvas->height - 1, (int)((MAX(Y0, MAX(Y1, Y2)) + 8) >> 4));
    if (minX > maxX || minY > maxY) return;

    int64_t A12 = Y1 - Y2, B12 = X2 - X1;
    int64_t A20 = Y2 - Y0, B20 = X0 - X2;
    int64_t A01 = Y0 - Y1, B01 = X1 - X0;

    int64_t bias0 = ((A12 < 0) || (A12 == 0 && B12 < 0)) ? 0 : -1;
    int64_t bias1 = ((A20 < 0) || (A20 == 0 && B20 < 0)) ? 0 : -1;
    int64_t bias2 = ((A01 < 0) || (A01 == 0 && B01 < 0)) ? 0 : -1;

    float uw0 = v0.u * v0.invW, vw0 = v0.v * v0.invW, iw0 = v0.invW;
    float uw1 = v1.u * v1.invW, vw1 = v1.v * v1.invW, iw1 = v1.invW;
    float uw2 = v2.u * v2.invW, vw2 = v2.v * v2.invW, iw2 = v2.invW;

    int64_t startX = ((int64_t)minX << 4) + 8;
    int64_t startY = ((int64_t)minY << 4) + 8;
    int64_t rowE0 = A12 * (startX - X1) + B12 * (startY - Y1) + bias0;
    int64_t rowE1 = A20 * (startX - X2) + B20 * (startY - Y2) + bias1;
    int64_t rowE2 = A01 * (startX - X0) + B01 * (startY - Y0) + bias2;

    int64_t stepXE0 = A12 << 4, stepXE1 = A20 << 4, stepXE2 = A01 << 4;
    int64_t stepYE0 = B12 << 4, stepYE1 = B20 << 4, stepYE2 = B01 << 4;

    for (int py = minY; py <= maxY; py++) {
        int64_t e0 = rowE0, e1 = rowE1, e2 = rowE2;
        uint8_t *dstRow = canvas->rgba + (size_t)py * canvas->width * 4;
        for (int px = minX; px <= maxX; px++) {
            if ((e0 | e1 | e2) >= 0) {
                float b0 = (float)(e0 - bias0) * invArea2;
                float b1 = (float)(e1 - bias1) * invArea2;
                float b2 = 1.0f - b0 - b1;
                float invW = fmaxf(1e-6f, b0 * iw0 + b1 * iw1 + b2 * iw2);
                float u = (b0 * uw0 + b1 * uw1 + b2 * uw2) / invW;
                float v = (b0 * vw0 + b1 * vw1 + b2 * vw2) / invW;

                uint8_t src[4];
                FishSampleBilinear(tex, u, v, src);
                uint8_t sa = src[3];
                if (sa > 0) {
                    uint8_t *dp = dstRow + px * 4;
                    if (sa == 255) {
                        memcpy(dp, src, 4);
                    } else {
                        uint32_t invA = 255 - sa;
                        dp[0] = (uint8_t)MIN(255u, src[0] + ((dp[0] * invA + 127u) / 255u));
                        dp[1] = (uint8_t)MIN(255u, src[1] + ((dp[1] * invA + 127u) / 255u));
                        dp[2] = (uint8_t)MIN(255u, src[2] + ((dp[2] * invA + 127u) / 255u));
                        dp[3] = (uint8_t)MIN(255u, sa     + ((dp[3] * invA + 127u) / 255u));
                    }
                }
            }
            e0 += stepXE0; e1 += stepXE1; e2 += stepXE2;
        }
        rowE0 += stepYE0; rowE1 += stepYE1; rowE2 += stepYE2;
    }
}

static inline void FishV15DrawMeshGrid2D(FishCanvas2D *canvas, const FishTex2D *tex,
                                         const FishV15ProjVert2D *verts, int cols, int rows) {
    if (!tex || !verts) return;
    int stride = cols + 1;
    for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
            int i00 = r * stride + c, i10 = i00 + 1, i01 = (r + 1) * stride + c, i11 = i01 + 1;
            FishV15DrawTriangle2D(canvas, tex, verts[i00], verts[i10], verts[i11]);
            FishV15DrawTriangle2D(canvas, tex, verts[i00], verts[i11], verts[i01]);
        }
    }
}

#pragma mark - Shared Smooth Bounded-Slope 3D Proxy Surface (`True Cranial & Spinal Axis sx = 324`)

static inline float FishV15RaisedCosDome(float dx, float dy) {
    float r = sqrtf(dx * dx + dy * dy);
    if (r >= 1.0f) return 0.0f;
    float c = cosf(0.5f * (float)M_PI * r);
    return c * c;
}

static inline void FishV15EvalLayerProxy3D(FishV15LayerKind kind, float sx, float sy,
                                           float *outZ, float *outWLoc, float *outWAux) {
    // Smooth Bounded-Slope 3D Skull Dome centered on the TRUE measured skull & face axis (`sx=301.5, sy=352`):
    //   - Outer skull equator (`r = 1`) sits at `Z = -3.0pt` (right on `neckYawZ = -3.0pt` -> skull stays 100% centered on neck!)
    //   - Front face (`r = 0`) rises smoothly via C^2 Raised-Cosine to `Z = +19.5pt` (`|∇Z| <= 0.58`, zero rim cliff!)
    float zSkull = -3.0f + 22.5f * FishV15RaisedCosDome((sx - 301.5f) / 146.0f, (sy - 352.0f) / 152.0f);
    float z = 0.0f, wL = 0.0f, wA = 0.0f;

    switch (kind) {
        case FishV15LayerHeadClean: {
            float wNeck = FishP25DSmoothStep(446.0f, 472.0f, sy);
            z = FishP25DLerp(zSkull, 3.0f, wNeck);
            break;
        }
        case FishV15LayerHeadband: {
            z = zSkull + 1.5f;
            break;
        }
        case FishV15LayerBowR: {
            z = zSkull + 3.2f;
            break;
        }
        case FishV15LayerBangs: {
            float wTip = FishP25DSmoothRange(258.0f, 396.0f, sy);
            float arch = FishV15RaisedCosDome((sx - 297.5f) / 116.0f, 0.0f);
            z  = zSkull + 1.3f + (1.6f + 0.8f * arch) * wTip;
            wL = wTip;
            break;
        }
        case FishV15LayerSideLocks: {
            float wClav = FishP25DSmoothRange(436.0f, 538.0f, sy);
            z  = FishP25DLerp(zSkull + 2.0f, 11.5f, wClav);
            wL = FishP25DSmoothRange(365.0f, 524.0f, sy);
            break;
        }
        case FishV15LayerAhoge: {
            float zRoot = -3.0f + 22.5f * FishV15RaisedCosDome((290.5f - 301.5f) / 146.0f, (200.0f - 352.0f) / 152.0f);
            wL = FishP25DSmoother01(fmaxf((200.0f - sy) / 38.0f, fabsf(sx - 290.5f) / 62.0f));
            z  = zRoot + 1.4f + 1.5f * wL;
            break;
        }
        case FishV15LayerEarL: {
            // Root behind left cheek (`-8pt`) -> tip (`-23pt`): tucks behind hair on left turn, emerges fuller on right turn!
            wL = FishP25DSmoothRange(214.0f, 122.0f, sx);
            z  = FishP25DLerp(-8.0f, -23.0f, wL);
            break;
        }
        case FishV15LayerEarR: {
            // Root behind right temple (`-4pt`) -> tip (`-15pt`): extends on left turn, foreshortens naturally on right turn!
            wL = FishP25DSmoothRange(420.0f, 536.0f, sx);
            z  = FishP25DLerp(-4.0f, -15.5f, wL);
            break;
        }
        case FishV15LayerBodyCore: {
            // Centered on true bodice/apron/skirt centerline (`312` at collar -> `326` at skirt hem)
            float bodyCenterX = FishP25DLerp(312.0f, 326.0f, FishP25DSmoothStep(500.0f, 700.0f, sy));
            float bodyHalfW   = FishP25DLerp(88.0f, 154.0f, FishP25DSmoothStep(545.0f, 705.0f, sy));
            float bodyAmp     = FishP25DLerp(12.5f, 16.5f, FishP25DSmoothStep(555.0f, 695.0f, sy)) *
                                (1.0f - 0.35f * FishP25DSmoothStep(725.0f, 760.0f, sy));
            float rx = FishP25DClamp((sx - bodyCenterX) / bodyHalfW, -1.0f, 1.0f);
            float c  = cosf(0.5f * (float)M_PI * rx);
            z  = -2.5f + bodyAmp * (c * c);
            wL = FishP25DSmoothRange(718.0f, 822.0f, sy);
            wA = FishP25DSmoothRange(565.0f, 732.0f, sy);
            break;
        }
        case FishV15LayerArmL: {
            float wDown = FishP25DSmoothRange(496.0f, 610.0f, sy);
            float wOut  = FishP25DSmoothRange(242.0f, 168.0f, sx);
            wL = wDown * (0.35f + 0.65f * wOut);
            z  = FishP25DLerp(0.5f, 11.0f, wL);
            break;
        }
        case FishV15LayerArmR: {
            float wDown = FishP25DSmoothRange(498.0f, 620.0f, sy);
            float wOut  = FishP25DSmoothRange(356.0f, 468.0f, sx);
            wL = wDown * (0.35f + 0.65f * wOut);
            z  = FishP25DLerp(1.0f, 11.5f, wL);
            break;
        }
        case FishV15LayerBackHair: {
            float dome = FishV15RaisedCosDome((sx - 318.0f) / 215.0f, 0.0f);
            float lowerDrop = FishP25DSmoothRange(350.0f, 520.0f, sy);
            z  = -11.0f - (7.0f + 5.0f * lowerDrop) * dome;
            wL = FishP25DSmoothRange(345.0f, 510.0f, sy);
            wA = FishP25DSmoothRange(425.0f, 650.0f, sy);
            break;
        }
        case FishV15LayerWhaleTail: {
            wL = FishP25DSmoothRange(325.0f, 462.0f, sx);
            wA = FishP25DSmoothRange(455.0f, 560.0f, sx);
            z  = -16.5f - 8.0f * wL - 2.5f * wA;
            break;
        }
        default: break;
    }
    *outZ = z; *outWLoc = wL; *outWAux = wA;
}

static inline float FishV15EvalUnifiedProxyZ(float sx, float sy) {
    float wHead = 1.0f - FishP25DSmoothStep(446.0f, 476.0f, sy);
    float zHead = -3.0f + 22.5f * FishV15RaisedCosDome((sx - 301.5f) / 146.0f, (sy - 352.0f) / 152.0f);

    float bodyCenterX = FishP25DLerp(312.0f, 326.0f, FishP25DSmoothStep(500.0f, 700.0f, sy));
    float bodyHalfW   = FishP25DLerp(88.0f, 154.0f, FishP25DSmoothStep(545.0f, 705.0f, sy));
    float rx = (sx - bodyCenterX) / bodyHalfW;
    float zBody;
    if (fabsf(rx) <= 1.0f) {
        float c = cosf(0.5f * (float)M_PI * rx);
        float amp = FishP25DLerp(12.5f, 16.5f, FishP25DSmoothStep(555.0f, 695.0f, sy)) *
                    (1.0f - 0.35f * FishP25DSmoothStep(725.0f, 760.0f, sy));
        zBody = -2.5f + amp * (c * c);
    } else {
        zBody = FishP25DLerp(-2.5f, -18.0f, FishP25DSmoothStep(1.0f, 1.55f, fabsf(rx)));
    }
    return FishP25DLerp(zBody, zHead, wHead);
}

static inline void FishV15InitLayerMesh2D(FishV15Mesh2D *m, FishV15LayerKind kind,
                                          const FishP25DLayer *L, int cols, int rows) {
    memset(m, 0, sizeof(*m));
    if (!L || !L->tex) return;
    m->kind = kind;
    m->layer = L;
    m->cols = cols;
    m->rows = rows;

    const float pad = 4.0f;
    m->sx0 = (float)L->ox - pad; m->sy0 = (float)L->oy - pad;
    m->sx1 = (float)(L->ox + L->w) + pad; m->sy1 = (float)(L->oy + L->h) + pad;

    int nV = (cols + 1) * (rows + 1);
    m->restX  = (float *)malloc((size_t)nV * sizeof(float));
    m->restY  = (float *)malloc((size_t)nV * sizeof(float));
    m->restZ  = (float *)malloc((size_t)nV * sizeof(float));
    m->restSx = (float *)malloc((size_t)nV * sizeof(float));
    m->restSy = (float *)malloc((size_t)nV * sizeof(float));
    m->u      = (float *)malloc((size_t)nV * sizeof(float));
    m->v      = (float *)malloc((size_t)nV * sizeof(float));
    m->wLocal = (float *)malloc((size_t)nV * sizeof(float));
    m->wAux   = (float *)malloc((size_t)nV * sizeof(float));

    for (int r = 0; r <= rows; r++) {
        float sy = FishP25DLerp(m->sy0, m->sy1, (float)r / rows);
        for (int c = 0; c <= cols; c++) {
            int idx = r * (cols + 1) + c;
            float sx = FishP25DLerp(m->sx0, m->sx1, (float)c / cols);
            float z, wL, wA;
            FishV15EvalLayerProxy3D(kind, sx, sy, &z, &wL, &wA);
            CGPoint st = FishP25DSrcToStagePt(sx, sy);
            float X, Y;
            FishP25DUnprojectRest3D((float)st.x, (float)st.y, z, &X, &Y);

            m->restX[idx]  = X;  m->restY[idx]  = Y;  m->restZ[idx]  = z;
            m->restSx[idx] = sx; m->restSy[idx] = sy;
            m->u[idx]      = (sx - L->ox) / fmaxf(1.0f, (float)L->w);
            m->v[idx]      = (sy - L->oy) / fmaxf(1.0f, (float)L->h);
            m->wLocal[idx] = wL; m->wAux[idx]   = wA;
        }
    }
}

static inline void FishV15FreeMesh2D(FishV15Mesh2D *m) {
    free(m->restX); free(m->restY); free(m->restZ);
    free(m->restSx); free(m->restSy);
    free(m->u); free(m->v); free(m->wLocal); free(m->wAux);
    free(m->turnOffsets[0]); free(m->turnOffsets[1]); free(m->turnTangent);
    memset(m, 0, sizeof(*m));
}

typedef struct {
    float footRestX, footRestY;
    float hipRestX, hipRestY, hipYawZ;
    float chestRestX, chestRestY, chestYawZ;
    float neckRestX, neckRestY, neckPitchZ, neckYawZ;
    float skullRestX, skullRestY, skullRestZ;

    float ahogePivX, ahogePivY, ahogePivZ;
    float earLPivX, earLPivY, earLPivZ;
    float earRPivX, earRPivY, earRPivZ;
    float lockLPivX, lockLPivY, lockLPivZ;
    float lockRPivX, lockRPivY, lockRPivZ;
    float armLPivX, armLPivY, armLPivZ;
    float armRPivX, armRPivY, armRPivZ;
    float legLPivX, legLPivY, legLPivZ;
    float legRPivX, legRPivY, legRPivZ;
    float tailPivX, tailPivY, tailPivZ;
    float tailMidX, tailMidY, tailMidZ;

    float hipX, hipY, hipZ;
    float chestX, chestY, chestZ;
    float neckX, neckY, neckZ;

    double now;
    BOOL isDragging;
} FishV15PoseCtx;

static inline void FishV15MakeRefSimState(float yaw, FishP25DSimState *s) {
    memset(s, 0, sizeof(*s));
    s->initialized = YES;
    s->headYaw     = yaw;
    s->headRoll    = -yaw * 0.08f;
    s->chestYaw    = yaw * 0.58f;
    s->chestRoll   = s->headRoll * 0.34f;
    s->pelvisYaw   = yaw * 0.28f;
    s->hipSwayX    = yaw * 1.1f;
}

static inline void FishV15SolveSkeletonPose(FishV15PoseCtx *ctx, const FishP25DSimState *s);
static inline void FishV15TransformSpine(float ux, float uy, float uz, float sy,
                                         const FishV15PoseCtx *ctx, const FishP25DSimState *s,
                                         float *ox, float *oy, float *oz);
static inline void FishV15TransformHead(float ux, float uy, float uz,
                                        const FishV15PoseCtx *ctx, const FishP25DSimState *s,
                                        float *ox, float *oy, float *oz);

#pragma mark - Registered face drawings

static inline FishP25DLayer FishP25DLoadLayer(NSDictionary *info, NSString *dir) {
    FishP25DLayer l = {0};
    if (![info isKindOfClass:NSDictionary.class]) return l;
    NSString *f = info[@"file"];
    if (![f isKindOfClass:NSString.class] || !f.length) return l;
    l.tex = FishTexLoadPNG([dir stringByAppendingPathComponent:f]);
    l.ox = [info[@"ox"] intValue]; l.oy = [info[@"oy"] intValue];
    l.w  = [info[@"w"] intValue];  l.h  = [info[@"h"] intValue];
    if (l.tex && (l.w != l.tex->width || l.h != l.tex->height)) {
        FishTexFree(l.tex);
        return (FishP25DLayer){0};
    }
    return l;
}

static inline FishHeadTurnMix FishSelectHeadTurn(const FishP25DRigAssets *a, float yaw) {
    FishHeadTurnMix turn = {.side = yaw >= a->restYaw ? 1 : 0};
    if (!a->hasMultiView) return turn;
    float span = a->headTurns[turn.side].yaw - a->restYaw;
    float t = FishP25DClamp((yaw - a->restYaw) / span, 0, 1);
    turn.shape = t * t * (3 - 2 * t);
    turn.tangent = span * t * (1 - t) * (1 - t);
    turn.ink = FishP25DSmoothStep(.26f, .74f, t);
    return turn;
}

typedef struct {
    int x, y, step, cols, rows;
} FishTurnGrid;

static inline FishTurnOffset FishSampleTurnGrid(const int16_t *pairs, FishTurnGrid grid, float sx, float sy) {
    float x = FishP25DClamp((sx - grid.x) / grid.step, 0, grid.cols - 1);
    float y = FishP25DClamp((sy - grid.y) / grid.step, 0, grid.rows - 1);
    int c = MIN((int)x, grid.cols - 2), r = MIN((int)y, grid.rows - 2);
    const int16_t *top = pairs + 2 * (r * grid.cols + c);
    const int16_t *bottom = top + 2 * grid.cols;
    return (FishTurnOffset){
        FishP25DLerp(FishP25DLerp(top[0], top[2], x-c), FishP25DLerp(bottom[0], bottom[2], x-c), y-r) / 64.f,
        FishP25DLerp(FishP25DLerp(top[1], top[3], x-c), FishP25DLerp(bottom[1], bottom[3], x-c), y-r) / 64.f};
}

static inline float FishTurnSlope(float before, float after) {
    // Monotone Hermite tangent at the shared drawing. Corners that change
    // direction stop there; all others have the same velocity on either side.
    return before * after > 0 ? 2 * before * after / (before + after) : 0;
}

static inline void FishBindTurnMesh(FishV15Mesh2D *m, FishTurnGrid grid, NSData * __strong const fields[2],
                                    float leftSpan, float rightSpan) {
    int n = (m->cols + 1) * (m->rows + 1);
    if (!m->layer) return;
    for (int side = 0; side < 2; side++) {
        const int16_t *field = fields[side].bytes;
        m->turnOffsets[side] = calloc(n, sizeof(FishTurnOffset));
        for (int i = 0; i < n; i++) {
            float sx = m->restSx[i], sy = m->restSy[i];
            FishTurnOffset offset;
            switch (m->kind) {
                case FishV15LayerEarL: offset = (FishTurnOffset){side ? -8 : 5, side ? -18 : -4}; break;
                case FishV15LayerEarR: offset = (FishTurnOffset){-13, side ? 15 : 4}; break;
                case FishV15LayerBodyCore: {
                    float neck = (1 - FishP25DSmoothStep(467, 550, sy)) *
                        (1 - FishP25DSmoothStep(36, 92, fabsf(sx - 318)));
                    offset = (FishTurnOffset){(side ? 23 : -8) * neck, 0};
                    break;
                }
                case FishV15LayerAhoge: offset = FishSampleTurnGrid(field, grid, 290, 190); break;
                case FishV15LayerBackHair: {
                    float upper = 1 - FishP25DSmoothStep(310, 535, sy);
                    offset = (FishTurnOffset){(side ? 3 : -4) * upper, 0};
                    break;
                }
                default: offset = FishSampleTurnGrid(field, grid, sx, sy); break;
            }
            // Convert a drawing-space distance to the local object plane at this
            // vertex's depth. Nods, drags and secondary springs act on the result.
            float scale = (312.f / 672.f) * .88f * (kFishP25DFocal - m->restZ[i]) / kFishP25DFocal;
            m->turnOffsets[side][i] = (FishTurnOffset){offset.x * scale, -offset.y * scale};
        }
    }
    m->turnTangent = calloc(n, sizeof(FishTurnOffset));
    for (int i = 0; i < n; i++) {
        FishTurnOffset l = m->turnOffsets[0][i], r = m->turnOffsets[1][i];
        m->turnTangent[i] = (FishTurnOffset){FishTurnSlope(l.x / leftSpan, r.x / rightSpan),
                                            FishTurnSlope(l.y / leftSpan, r.y / rightSpan)};
    }
}

static inline FishP25DLayer FishLoadFacePatch(NSDictionary *entry, NSString *dir, FishP25DLayer head) {
    FishP25DLayer patch = FishP25DLoadLayer(entry, dir);
    if (patch.tex && (patch.ox < head.ox || patch.oy < head.oy ||
                      (long)patch.ox + patch.w > head.ox + head.w ||
                      (long)patch.oy + patch.h > head.oy + head.h)) {
        FishTexFree(patch.tex);
        return (FishP25DLayer){0};
    }
    return patch;
}

static inline void FishLoadHeadTurns(FishP25DRigAssets *a, NSString *dir, FishTurnGrid *gridOut, NSData * __strong fields[2]) {
    if (!a->headClean.tex || !a->hasLayeredParts) return;
    NSData *data = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"face_turns.json"]];
    NSDictionary *manifest = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![manifest isKindOfClass:NSDictionary.class]) return;
    if ([manifest[@"version"] intValue] != 2) return;
    NSDictionary *g = manifest[@"grid"];
    if (![g isKindOfClass:NSDictionary.class]) return;
    FishTurnGrid grid = {[g[@"x"] intValue], [g[@"y"] intValue], [g[@"step"] intValue],
                         [g[@"cols"] intValue], [g[@"rows"] intValue]};
    if (grid.step <= 0 || grid.cols < 2 || grid.rows < 2 || grid.cols > 512 || grid.rows > 512) return;

    a->restYaw = [manifest[@"restDegrees"] floatValue] * (float)(M_PI / 180);
    FishP25DLayer canvas = {.w = a->srcW, .h = a->srcH};
    a->restFace = FishLoadFacePatch(manifest[@"rest"], dir, canvas);
    if (!a->restFace.tex) return;
    for (int side = 0; side < 2; side++) {
        NSDictionary *view = manifest[side ? @"right" : @"left"];
        if (![view isKindOfClass:NSDictionary.class]) return;
        NSString *file = view[@"offsets"];
        if (![file isKindOfClass:NSString.class]) return;
        fields[side] = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:file]];
        float yaw = [view[@"degrees"] floatValue] * (float)(M_PI / 180);
        if (!((yaw - a->restYaw) * (side ? 1 : -1) > 0 && fabsf(yaw) < M_PI_2)) return;
        a->headTurns[side] = (FishHeadTurnKey){yaw, FishLoadFacePatch(view[@"face"], dir, a->restFace)};
        if (fields[side].length != (size_t)grid.cols * grid.rows * 2 * sizeof(int16_t)) return;
    }
    for (int i = 0; i < 2; i++) {
        FishP25DLayer face = a->headTurns[i].face;
        if (!face.tex || face.w != a->restFace.w || face.h != a->restFace.h) return;
    }
    a->gazeWarp = FishLoadFacePatch(manifest[@"gaze"], dir, a->restFace);
    if (!a->gazeWarp.tex || a->gazeWarp.w < 2 || a->gazeWarp.h < 2) return;
    a->gazeScratch = (FishTex2D){a->gazeWarp.w, a->gazeWarp.h, calloc(a->gazeWarp.w * a->gazeWarp.h, 4)};
    if (!a->gazeScratch.rgba) return;
    NSArray *blinks = manifest[@"blink"];
    if ([blinks isKindOfClass:NSArray.class] && blinks.count == 3) {
        for (int i = 0; i < 3; i++) a->blinkViews[i] = FishLoadFacePatch(blinks[i], dir, a->restFace);
    }
    a->hasMultiView = YES;
    *gridOut = grid;
    // The head drawing includes the roots of the locks. Leave their lower
    // lengths on springs and hide the rectangular cut at their original roots.
    if (a->sideLocks.tex) {
        for (int y = 0; y < a->sideLocks.h; y++) {
            float show = FishP25DSmoothStep(399, 443, a->sideLocks.oy + y);
            if (show >= 1) break;
            uint8_t *row = a->sideLocks.tex->rgba + y * a->sideLocks.w * 4;
            for (int x = 0; x < a->sideLocks.w * 4; x++) row[x] = (uint8_t)lrintf(row[x] * show);
        }
    }
}

static inline void FishP25DLoadAssets(FishP25DRigAssets *a, NSString *resDir) {
    memset(a, 0, sizeof(*a));
    NSString *dir = [resDir stringByAppendingPathComponent:@"p25d"];
    NSData *d = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"p25d_meta.json"]];
    if (!d) return;
    NSDictionary *m = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if (![m isKindOfClass:NSDictionary.class]) return;
    a->srcW = [m[@"canvasW"] intValue] ?: 672;
    a->srcH = [m[@"canvasH"] intValue] ?: 896;

    a->fullBase   = FishP25DLoadLayer(m[@"fullBase"],   dir);
    a->whaleTail  = FishP25DLoadLayer(m[@"whaleTail"],  dir);
    a->backHair   = FishP25DLoadLayer(m[@"backHair"],   dir);
    a->earL       = FishP25DLoadLayer(m[@"earL"],       dir);
    a->earR       = FishP25DLoadLayer(m[@"earR"],       dir);
    a->bodyCore   = FishP25DLoadLayer(m[@"bodyCore"],   dir);
    a->armL       = FishP25DLoadLayer(m[@"armL"],       dir);
    a->armR       = FishP25DLoadLayer(m[@"armR"],       dir);
    a->ahoge      = FishP25DLoadLayer(m[@"ahoge"],      dir);
    a->headCore   = FishP25DLoadLayer(m[@"headCore"],   dir);
    a->bangs      = FishP25DLoadLayer(m[@"bangs"],      dir);
    a->sideLocks  = FishP25DLoadLayer(m[@"sideLocks"],  dir);
    a->sockSclera = FishP25DLoadLayer(m[@"sockSclera"], dir);
    a->irisL      = FishP25DLoadLayer(m[@"irisL"],      dir);
    a->irisR      = FishP25DLoadLayer(m[@"irisR"],      dir);
    a->blinkBand  = FishP25DLoadLayer(m[@"blinkBand"],  dir);

    NSData *dv15 = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"v15_multiview_meta.json"]];
    if (dv15) {
        NSDictionary *mv = [NSJSONSerialization JSONObjectWithData:dv15 options:0 error:nil];
        if ([mv isKindOfClass:NSDictionary.class]) {
            FishP25DLayer earLFull = FishP25DLoadLayer(mv[@"earLFull"], dir);
            if (earLFull.tex) { FishTexFree(a->earL.tex); a->earL = earLFull; }
            a->headClean = FishP25DLoadLayer(mv[@"headClean"], dir);
            a->headband  = FishP25DLoadLayer(mv[@"headband"],  dir);
            a->bowR      = FishP25DLoadLayer(mv[@"bowR"],      dir);
        }
    }

    a->hasLayeredParts = ((a->headClean.tex || a->headCore.tex) && a->bodyCore.tex && a->backHair.tex);
    FishTurnGrid grid = {0};
    NSData *fields[2] = {};
    FishLoadHeadTurns(a, dir, &grid, fields);
    FishP25DLayer eyeHost = a->hasMultiView ? a->restFace :
        (a->headClean.tex ? a->headClean : (a->headCore.tex ? a->headCore : a->fullBase));
    if (eyeHost.tex) {
        a->liveHeadTex = (FishTex2D *)malloc(sizeof(FishTex2D));
        a->liveHeadTex->width  = eyeHost.w;
        a->liveHeadTex->height = eyeHost.h;
        size_t sz = (size_t)eyeHost.w * eyeHost.h * 4;
        a->liveHeadTex->rgba = (uint8_t *)malloc(sz);
        memcpy(a->liveHeadTex->rgba, eyeHost.tex->rgba, sz);
        a->liveHeadLayer = eyeHost;
        a->liveHeadLayer.tex = a->liveHeadTex;
        a->ready = YES;
    }
    if (a->hasLayeredParts) {
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerWhaleTail], FishV15LayerWhaleTail, &a->whaleTail,     20, 14);
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerBackHair],  FishV15LayerBackHair,  &a->backHair,      26, 30);
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerEarL],      FishV15LayerEarL,      &a->earL,          14, 12);
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerEarR],      FishV15LayerEarR,      &a->earR,          14, 12);
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerBodyCore],  FishV15LayerBodyCore,  &a->bodyCore,      26, 32);
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerArmL],      FishV15LayerArmL,      &a->armL,          12, 16);
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerArmR],      FishV15LayerArmR,      &a->armR,          14, 16);
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerHeadClean], FishV15LayerHeadClean, &a->liveHeadLayer,
                              a->hasMultiView ? 54 : 28, a->hasMultiView ? 48 : 28);
        if (!a->hasMultiView) {
            FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerHeadband],  FishV15LayerHeadband,  &a->headband,      24, 16);
            FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerBowR],      FishV15LayerBowR,      &a->bowR,          10, 10);
            FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerBangs],     FishV15LayerBangs,     &a->bangs,         24, 20);
        }
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerSideLocks], FishV15LayerSideLocks, &a->sideLocks,     22, 22);
        FishV15InitLayerMesh2D(&a->layerMeshes[FishV15LayerAhoge],     FishV15LayerAhoge,     &a->ahoge,         14, 10);
    }

    if (a->hasMultiView) {
        const FishV15LayerKind layers[] = {FishV15LayerHeadClean, FishV15LayerSideLocks, FishV15LayerBodyCore,
            FishV15LayerEarL, FishV15LayerEarR, FishV15LayerAhoge, FishV15LayerBackHair};
        for (size_t k = 0; k < sizeof(layers) / sizeof(layers[0]); k++)
            FishBindTurnMesh(&a->layerMeshes[layers[k]], grid, fields, a->headTurns[0].yaw - a->restYaw,
                             a->headTurns[1].yaw - a->restYaw);
    }
    int maxV = 0;
    for (int k = 0; k < FishV15LayerCount; k++) {
        int nv = (a->layerMeshes[k].cols + 1) * (a->layerMeshes[k].rows + 1);
        if (nv > maxV) maxV = nv;
    }
    a->projScratchCap = MAX(2048, maxV + 16);
    a->projScratch    = (FishV15ProjVert2D *)malloc((size_t)a->projScratchCap * sizeof(FishV15ProjVert2D));
}

static inline void FishP25DFreeAssets(FishP25DRigAssets *a) {
    for (int k = 0; k < FishV15LayerCount; k++) FishV15FreeMesh2D(&a->layerMeshes[k]);
    free(a->projScratch);
    FishTexFree(a->restFace.tex);
    FishTexFree(a->headTurns[0].face.tex);
    FishTexFree(a->headTurns[1].face.tex);
    FishTexFree(a->gazeWarp.tex);
    free(a->gazeScratch.rgba);
    FishTexFree(a->fullBase.tex);  FishTexFree(a->whaleTail.tex);
    FishTexFree(a->backHair.tex);  FishTexFree(a->earL.tex);
    FishTexFree(a->earR.tex);      FishTexFree(a->bodyCore.tex);
    FishTexFree(a->armL.tex);      FishTexFree(a->armR.tex);
    FishTexFree(a->ahoge.tex);     FishTexFree(a->headCore.tex);
    FishTexFree(a->headClean.tex);
    FishTexFree(a->headband.tex);  FishTexFree(a->bowR.tex);
    FishTexFree(a->bangs.tex);     FishTexFree(a->sideLocks.tex);
    FishTexFree(a->sockSclera.tex);FishTexFree(a->irisL.tex);
    FishTexFree(a->irisR.tex);     FishTexFree(a->blinkBand.tex);
    for (int i = 0; i < 3; i++) FishTexFree(a->blinkViews[i].tex);
    FishTexFree(a->liveHeadTex);
    memset(a, 0, sizeof(*a));
}

// The socket and lids use the same UVs as the registered ink at every angle.
static inline void FishCompositeIrises(FishTex2D *dstTex, FishP25DLayer base, FishP25DLayer sm,
                                      FishP25DLayer ir0, float gx0, FishP25DLayer ir1, float gx1, float gy) {
    if (sm.tex) {
        const FishP25DLayer irs[2] = {ir0, ir1};
        const float gxs[2] = {gx0, gx1};
        for (int ly = 0; ly < sm.h; ly++) {
            int sy = sm.oy + ly;
            int dy = sy - base.oy;
            if (dy < 0 || dy >= base.h) continue;
            for (int lx = 0; lx < sm.w; lx++) {
                int sx = sm.ox + lx;
                int dx = sx - base.ox;
                if (dx < 0 || dx >= base.w) continue;
                const uint8_t *mp = sm.tex->rgba + ((size_t)ly * sm.w + lx) * 4;
                if (mp[3] <= 3) continue;
                float maskA = mp[3] / 255.0f;
                float er = mp[0] / (255.0f * maskA), eg = mp[1] / (255.0f * maskA), eb = mp[2] / (255.0f * maskA);

                for (int e = 0; e < 2; e++) {
                    if (!irs[e].tex) continue;
                    float rx = ((float)sx - gxs[e]) - irs[e].ox, ry = ((float)sy - gy) - irs[e].oy;
                    if (rx >= 0.0f && rx <= (float)(irs[e].w - 1) && ry >= 0.0f && ry <= (float)(irs[e].h - 1)) {
                        uint8_t ip[4];
                        FishSampleBilinear(irs[e].tex, rx / (float)fmax(1, irs[e].w - 1), ry / (float)fmax(1, irs[e].h - 1), ip);
                        if (ip[3] > 0) {
                            float ia = ip[3] / 255.0f;
                            er = (ip[0] / 255.0f) + er * (1.0f - ia);
                            eg = (ip[1] / 255.0f) + eg * (1.0f - ia);
                            eb = (ip[2] / 255.0f) + eb * (1.0f - ia);
                        }
                    }
                }
                uint8_t *dp = dstTex->rgba + ((size_t)dy * base.w + dx) * 4;
                float invM = 1.0f - maskA;
                dp[0] = (uint8_t)lrintf(fminf(255.0f, er * maskA * 255.0f + dp[0] * invM));
                dp[1] = (uint8_t)lrintf(fminf(255.0f, eg * maskA * 255.0f + dp[1] * invM));
                dp[2] = (uint8_t)lrintf(fminf(255.0f, eb * maskA * 255.0f + dp[2] * invM));
            }
        }
    }

}

static inline void FishCompositeBlink(FishTex2D *dstTex, FishP25DLayer base, FishP25DLayer bp, float bWeight) {
    if (bWeight > 0.01f && bp.tex) {
        for (int ly = 0; ly < bp.h; ly++) {
            int dy = (bp.oy + ly) - base.oy;
            if (dy < 0 || dy >= base.h) continue;
            for (int lx = 0; lx < bp.w; lx++) {
                int dx = (bp.ox + lx) - base.ox;
                if (dx < 0 || dx >= base.w) continue;
                const uint8_t *sp = bp.tex->rgba + ((size_t)ly * bp.w + lx) * 4;
                if (!sp[3]) continue;
                float sa = (sp[3] / 255.0f) * bWeight, invA = 1.0f - sa;
                uint8_t *dp = dstTex->rgba + ((size_t)dy * base.w + dx) * 4;
                dp[0] = (uint8_t)lrintf(fminf(255.0f, sp[0] * bWeight + dp[0] * invA));
                dp[1] = (uint8_t)lrintf(fminf(255.0f, sp[1] * bWeight + dp[1] * invA));
                dp[2] = (uint8_t)lrintf(fminf(255.0f, sp[2] * bWeight + dp[2] * invA));
            }
        }
    }
}

static inline void FishShiftPaintedGaze(FishP25DRigAssets *a, float gx, float gy) {
    if (fabsf(gx) + fabsf(gy) < .015f) return;
    FishP25DLayer face = a->liveHeadLayer, eye = a->gazeWarp;
    FishTex2D *scratch = &a->gazeScratch;
    uint8_t *origin = face.tex->rgba + 4 * ((eye.oy - face.oy) * face.w + eye.ox - face.ox);
    for (int y = 0; y < eye.h; y++)
        memcpy(scratch->rgba + y * eye.w * 4, origin + y * face.w * 4, eye.w * 4);
    for (int y = 0; y < eye.h; y++) {
        for (int x = 0; x < eye.w; x++) {
            uint8_t coverage = eye.tex->rgba[(y * eye.w + x) * 4 + 3];
            if (!coverage) continue;
            float w = coverage / 255.f;
            FishSampleBilinear(scratch, (x - gx * w) / (eye.w - 1), (y - gy * w) / (eye.h - 1),
                               origin + (y * face.w + x) * 4);
        }
    }
}

static inline void FishComposeTurnedHead(FishP25DRigAssets *a, FishHeadTurnMix turn, CGPoint lookPtr,
                                         float headYaw, float blinkAmt, BOOL happyEyes) {
    FishP25DLayer base = a->headClean.tex ? a->headClean : a->headCore;
    FishTex2D *live = a->liveHeadTex;
    if (a->hasMultiView) base = a->restFace;
    size_t bytes = (size_t)base.w * base.h * 4;
    if (a->hasMultiView) {
        uint8_t *rest = a->restFace.tex->rgba;
        uint8_t *side = a->headTurns[turn.side].face.tex->rgba;
        unsigned w = (unsigned)lrintf(256.f * turn.ink);
        if (w == 0 || w == 256) memcpy(live->rgba, w ? side : rest, bytes);
        else for (size_t i = 0; i < bytes; i++)
            live->rgba[i] = (rest[i] * (256 - w) + side[i] * w + 128) >> 8;
        float relativeLook = FishP25DClamp(lookPtr.x - .72f * headYaw / .315f, -1, 1);
        FishShiftPaintedGaze(a, relativeLook * 3.1f, -(float)lookPtr.y * 2.1f);
    } else {
        memcpy(live->rgba, base.tex->rgba, bytes);
        FishCompositeIrises(live, base, a->sockSclera, a->irisL, lookPtr.x * 6.6f,
                            a->irisR, lookPtr.x * 6.6f, -lookPtr.y * 4.5f);
    }
    if (a->hasMultiView && !happyEyes && a->blinkViews[0].tex && a->blinkViews[1].tex && a->blinkViews[2].tex) {
        // Each cel contains one eyelid. The angular mesh moves the partial
        // and closed drawings with the eye sockets even during a reversal.
        if (blinkAmt > .24f) {
            int key = blinkAmt < .47f ? 0 : (blinkAmt < .78f ? 1 : 2);
            FishCompositeBlink(live, base, a->blinkViews[key], 1);
        }
    } else {
        float closed = happyEyes ? 1 : FishP25DClamp((blinkAmt - .30f) / .42f, 0, 1);
        FishCompositeBlink(live, base, a->blinkBand, closed);
    }
}

#pragma mark - 60fps 3D Physics & Cranial/Spinal Skeleton Projection

static inline void FishP25DStepPhysics(FishP25DSimState *s, double now, double dt,
                                       CGPoint lookPtr, BOOL isDragging, CGPoint dragVel,
                                       float homingWeight) {
    float hdt = (float)fmin(0.033, fmax(0.004, dt));
    if (!s->initialized) { memset(s, 0, sizeof(*s)); s->initialized = YES; }

    s->artHoming = homingWeight;
    float live = (1.0f - homingWeight) * (1.0f - homingWeight);
    float idleYaw   = 0.036f * sinf((float)(now * 1.15)) + 0.014f * sinf((float)(now * 2.30));
    float idlePitch = 0.024f * sinf((float)(now * 1.65 + 0.6));
    float idleRoll  = 0.020f * sinf((float)(now * 1.15 - 0.4));

    float targetYaw   = FishP25DClamp((float)lookPtr.x * 0.32f + idleYaw,    -0.315f, 0.315f) * live + s->clipPoseYawBias;
    float targetPitch = FishP25DClamp(-(float)lookPtr.y * 0.165f + idlePitch, -0.185f, 0.190f) * live + s->clipPosePitchBias;
    float targetRoll  = FishP25DClamp(-(float)lookPtr.x * 0.055f + idleRoll,  -0.075f, 0.075f) * live + s->clipPoseRollBias;

    if (isDragging) {
        targetYaw   = FishP25DClamp((float)dragVel.x * 0.00075f, -0.30f, 0.30f);
        targetPitch = -0.055f;
        targetRoll  = FishP25DClamp(-(float)dragVel.x * 0.00095f + 0.048f * sinf((float)(now * 5.0)), -0.11f, 0.11f);
    }

    float prevYaw = s->headYaw, prevPitch = s->headPitch, prevRoll = s->headRoll;
    float kHead = 49.0f, dHead = 14.0f;
    s->headYawVel   += ((targetYaw   - s->headYaw)   * kHead - s->headYawVel   * dHead) * hdt;
    s->headPitchVel += ((targetPitch - s->headPitch) * kHead - s->headPitchVel * dHead) * hdt;
    s->headRollVel  += ((targetRoll  - s->headRoll)  * kHead - s->headRollVel  * dHead) * hdt;
    s->headYaw   += s->headYawVel   * hdt;
    s->headPitch += s->headPitchVel * hdt;
    s->headRoll  += s->headRollVel  * hdt;

    float dYaw = (s->headYaw - prevYaw) / hdt, dPitch = (s->headPitch - prevPitch) / hdt, dRoll = (s->headRoll - prevRoll) / hdt;
    float breath = sinf((float)(now * 2.2)), sway = sinf((float)(now * 1.15));

    float bodyFollow = 1.0f - expf(-11.0f * hdt);
    s->chestYaw    += ((s->headYaw   * 0.58f + 0.018f * sway * live)   - s->chestYaw)    * bodyFollow;
    s->chestPitch  += ((s->headPitch * 0.48f + 0.014f * breath * live) - s->chestPitch)  * bodyFollow;
    s->chestRoll   += ((s->headRoll  * 0.34f - 0.010f * sway * live)   - s->chestRoll)   * bodyFollow;
    s->pelvisYaw   += ((s->headYaw   * 0.28f + 0.012f * sway * live)   - s->pelvisYaw)   * bodyFollow;
    s->pelvisPitch += ((s->headPitch * 0.22f + 0.007f * breath * live) - s->pelvisPitch) * bodyFollow;
    s->hipSwayX    += (((0.80f * sway + s->headYaw * 1.1f) * live)     - s->hipSwayX)    * bodyFollow;
    s->hipTilt     += (((-0.010f * sway) * live)                       - s->hipTilt)     * bodyFollow;
    s->crouchY     += (((-1.0f * (0.5f - 0.5f * cosf((float)(now * 2.20)))) * live) - s->crouchY) * bodyFollow;

    float prevJumpVel = s->jumpVel;
    s->jumpVel += (((isDragging ? 7.5f : 0.0f) - s->jumpY) * 85.0f - s->jumpVel * 12.0f) * hdt;
    s->jumpY   += s->jumpVel * hdt;
    if (!isDragging && s->jumpY < -2.6f) { s->jumpY = -2.6f; s->jumpVel *= -0.25f; }

    float jumpAccel = (s->jumpVel - prevJumpVel) / hdt;
    float flareGoal = FishP25DClamp(-s->jumpVel * 0.014f - jumpAccel * 0.0006f + fabsf(dYaw) * 0.12f, -0.20f, 0.55f) * live;
    s->skirtFlareVel += ((flareGoal - s->skirtFlare) * 58.0f - s->skirtFlareVel * 8.0f) * hdt;
    s->skirtFlare = FishP25DClamp(s->skirtFlare + s->skirtFlareVel * hdt, -0.20f, 0.55f);

    float windWave = sinf((float)(now * 1.85)) * 1.5f * live;
    s->rearVelX += (-dYaw * 15.0f - (float)dragVel.x * 0.038f + (windWave - s->rearWaveX) * 40.0f - s->rearVelX * 7.2f) * hdt;
    s->rearWaveX = FishP25DClamp(s->rearWaveX + s->rearVelX * hdt, -5.0f, 5.0f) * live;
    float billowGoal = (fabsf(dYaw) * 1.6f - dPitch * 2.8f + (isDragging ? 2.2f : 0.4f * sinf((float)(now * 2.1)))) * live;
    s->rearVelZ += ((billowGoal - s->rearWaveZ) * 36.0f - s->rearVelZ * 7.0f) * hdt;
    s->rearWaveZ = FishP25DClamp(s->rearWaveZ + s->rearVelZ * hdt, -3.5f, 4.5f) * live;

    float bangsGoal = (0.010f * sinf((float)(now * 1.85 + 0.5))) * live;
    s->bangsVelAng += (-dYaw * 0.12f - (float)dragVel.x * 0.00028f + (bangsGoal - s->bangsSwayAng) * 66.0f - s->bangsVelAng * 9.2f) * hdt;
    s->bangsSwayAng = FishP25DClamp(s->bangsSwayAng + s->bangsVelAng * hdt, -0.045f, 0.045f) * live;

    float lockGoal = (0.016f * sinf((float)(now * 1.85 + 0.9))) * live;
    s->sideLockVel += (-dYaw * 0.24f - dRoll * 0.36f - (float)dragVel.x * 0.00075f + (lockGoal - s->sideLockAng) * 56.0f - s->sideLockVel * 7.8f) * hdt;
    s->sideLockAng = FishP25DClamp(s->sideLockAng + s->sideLockVel * hdt, -0.075f, 0.075f) * live;
    s->sideLockPitchVel += (-dPitch * 0.28f - s->jumpVel * 0.002f - s->sideLockPitch * 52.0f - s->sideLockPitchVel * 7.8f) * hdt;
    s->sideLockPitch = FishP25DClamp(s->sideLockPitch + s->sideLockPitchVel * hdt, -0.070f, 0.080f) * live;

    float ahogeIdle = 0.040f * sinf((float)(now * 2.35)) * live;
    s->ahogeVel += (-dYaw * 0.45f - dRoll * 0.68f - (float)dragVel.x * 0.0012f + s->jumpVel * 0.007f +
                    (ahogeIdle - s->ahogeAng) * 74.0f - s->ahogeVel * 6.8f) * hdt;
    s->ahogeAng = FishP25DClamp(s->ahogeAng + s->ahogeVel * hdt, -0.22f, 0.22f) * live;
    s->ahogePitchVel += (-dPitch * 0.50f - s->ahogePitch * 68.0f - s->ahogePitchVel * 7.0f) * hdt;
    s->ahogePitch = FishP25DClamp(s->ahogePitch + s->ahogePitchVel * hdt, -0.15f, 0.15f) * live;

    BOOL cursorNear = (fabs(lookPtr.x) < 0.50 && fabs(lookPtr.y) < 0.58);
    float earPerkL = ((cursorNear ? 0.060f : 0.0f) + 0.032f * sinf((float)(now * 2.65)) - s->headYaw * 0.08f) * live;
    float earPerkR = ((cursorNear ? 0.060f : 0.0f) + 0.032f * sinf((float)(now * 2.65 + 0.45)) + s->headYaw * 0.08f) * live;
    s->earVelL += (-dPitch * 0.30f + s->jumpVel * 0.005f + (earPerkL - s->earAngL) * 66.0f - s->earVelL * 7.2f) * hdt;
    s->earVelR += (-dPitch * 0.30f + s->jumpVel * 0.005f + (earPerkR - s->earAngR) * 66.0f - s->earVelR * 7.2f) * hdt;
    s->earAngL = FishP25DClamp(s->earAngL + s->earVelL * hdt, -0.14f, 0.14f) * live;
    s->earAngR = FishP25DClamp(s->earAngR + s->earVelR * hdt, -0.14f, 0.14f) * live;

    float breathAbduct = 0.032f * (0.5f + 0.5f * sinf((float)(now * 2.20 - 0.3)));
    float dragFlap = isDragging ? (0.10f + 0.06f * sinf((float)(now * 6.5))) : 0.0f;
    float armGoalL = (breathAbduct + dragFlap + FishP25DClamp( s->headYaw * 0.18f, -0.05f, 0.07f)) * live;
    float armGoalR = (breathAbduct + dragFlap + FishP25DClamp(-s->headYaw * 0.18f, -0.05f, 0.07f)) * live;
    s->armVelL += (-s->jumpVel * 0.004f + (armGoalL - s->armAngL) * 56.0f - s->armVelL * 7.5f) * hdt;
    s->armVelR += (-s->jumpVel * 0.004f + (armGoalR - s->armAngR) * 56.0f - s->armVelR * 7.5f) * hdt;
    s->armAngL = FishP25DClamp(s->armAngL + s->armVelL * hdt, -0.14f, 0.20f) * live;
    s->armAngR = FishP25DClamp(s->armAngR + s->armVelR * hdt, -0.14f, 0.20f) * live;
    s->armPitchL = (-s->chestYaw * 0.22f + s->chestPitch * 0.18f) * live;
    s->armPitchR = ( s->chestYaw * 0.22f + s->chestPitch * 0.18f) * live;

    float tailFreq = cursorNear ? 4.4f : 2.1f;
    float tailAmp  = (cursorNear ? 0.11f : 0.070f) * live;
    s->tailVel += ((sinf((float)(now * tailFreq)) * tailAmp - s->tailAng) * 46.0f - s->tailVel * 6.5f) * hdt;
    s->tailAng += s->tailVel * hdt;
    s->tailYawVel += ((cosf((float)(now * tailFreq)) * tailAmp * 1.05f - s->tailYaw) * 42.0f - s->tailYawVel * 6.5f) * hdt;
    s->tailYaw += s->tailYawVel * hdt;
}

static inline void FishV15SolveSkeletonPose(FishV15PoseCtx *ctx, const FishP25DSimState *s) {
    CGPoint pFoot  = FishP25DSrcToStagePt(330.0f, 822.0f);
    CGPoint pHip   = FishP25DSrcToStagePt(322.0f, 655.0f);
    CGPoint pChest = FishP25DSrcToStagePt(313.0f, 555.0f);
    CGPoint pNeck  = FishP25DSrcToStagePt(308.0f, 462.0f);
    CGPoint pSkull = FishP25DSrcToStagePt(301.5f, 352.0f);

    ctx->footRestX  = (float)pFoot.x;  ctx->footRestY  = (float)pFoot.y;
    ctx->hipRestX   = (float)pHip.x;   ctx->hipRestY   = (float)pHip.y;
    ctx->chestRestX = (float)pChest.x; ctx->chestRestY = (float)pChest.y;

    // True in-axis cervical & spinal pivots (`Z = -3.0pt` right at the center of the skull & neck cylinder!):
    // Skull rotates IN PLACE on top of the neck — NEVER slides sideways off the neck!
    ctx->hipYawZ    = -2.5f;
    ctx->chestYawZ  = -2.5f;
    ctx->neckPitchZ = 0.0f;
    ctx->neckYawZ   = -3.0f;
    ctx->skullRestZ = -3.0f;
    FishP25DUnprojectRest3D((float)pNeck.x,  (float)pNeck.y,  ctx->neckPitchZ, &ctx->neckRestX,  &ctx->neckRestY);
    FishP25DUnprojectRest3D((float)pSkull.x, (float)pSkull.y, ctx->skullRestZ, &ctx->skullRestX, &ctx->skullRestY);

    CGPoint pAh = FishP25DSrcToStagePt(290.5f, 200.0f);
    ctx->ahogePivZ = 4.0f;
    FishP25DUnprojectRest3D((float)pAh.x, (float)pAh.y, ctx->ahogePivZ, &ctx->ahogePivX, &ctx->ahogePivY);

    CGPoint pEL = FishP25DSrcToStagePt(212.0f, 392.0f);
    ctx->earLPivZ = -6.0f;
    FishP25DUnprojectRest3D((float)pEL.x, (float)pEL.y, ctx->earLPivZ, &ctx->earLPivX, &ctx->earLPivY);

    CGPoint pER = FishP25DSrcToStagePt(420.0f, 386.0f);
    ctx->earRPivZ = -4.0f;
    FishP25DUnprojectRest3D((float)pER.x, (float)pER.y, ctx->earRPivZ, &ctx->earRPivX, &ctx->earRPivY);

    CGPoint pLL = FishP25DSrcToStagePt(212.0f, 372.0f);
    ctx->lockLPivZ = 4.0f;
    FishP25DUnprojectRest3D((float)pLL.x, (float)pLL.y, ctx->lockLPivZ, &ctx->lockLPivX, &ctx->lockLPivY);

    CGPoint pLR = FishP25DSrcToStagePt(396.0f, 372.0f);
    ctx->lockRPivZ = 6.0f;
    FishP25DUnprojectRest3D((float)pLR.x, (float)pLR.y, ctx->lockRPivZ, &ctx->lockRPivX, &ctx->lockRPivY);

    CGPoint pAL = FishP25DSrcToStagePt(240.0f, 502.0f);
    ctx->armLPivZ = -1.0f;
    FishP25DUnprojectRest3D((float)pAL.x, (float)pAL.y, ctx->armLPivZ, &ctx->armLPivX, &ctx->armLPivY);

    CGPoint pAR = FishP25DSrcToStagePt(360.0f, 504.0f);
    ctx->armRPivZ = 1.5f;
    FishP25DUnprojectRest3D((float)pAR.x, (float)pAR.y, ctx->armRPivZ, &ctx->armRPivX, &ctx->armRPivY);

    CGPoint pLgL = FishP25DSrcToStagePt(295.0f, 725.0f);
    ctx->legLPivZ = 2.0f;
    FishP25DUnprojectRest3D((float)pLgL.x, (float)pLgL.y, ctx->legLPivZ, &ctx->legLPivX, &ctx->legLPivY);

    CGPoint pLgR = FishP25DSrcToStagePt(366.0f, 725.0f);
    ctx->legRPivZ = 2.0f;
    FishP25DUnprojectRest3D((float)pLgR.x, (float)pLgR.y, ctx->legRPivZ, &ctx->legRPivX, &ctx->legRPivY);

    CGPoint pTl = FishP25DSrcToStagePt(325.0f, 640.0f);
    ctx->tailPivZ = -17.0f;
    FishP25DUnprojectRest3D((float)pTl.x, (float)pTl.y, ctx->tailPivZ, &ctx->tailPivX, &ctx->tailPivY);

    CGPoint pTm = FishP25DSrcToStagePt(458.0f, 725.0f);
    ctx->tailMidZ = -24.5f;
    FishP25DUnprojectRest3D((float)pTm.x, (float)pTm.y, ctx->tailMidZ, &ctx->tailMidX, &ctx->tailMidY);

    ctx->hipX = ctx->hipRestX + s->hipSwayX;
    ctx->hipY = ctx->hipRestY + s->crouchY + s->jumpY;
    ctx->hipZ = 0.0f;

    FishV16RotateCranial3D(ctx->hipX + (ctx->chestRestX - ctx->hipRestX),
                           ctx->hipY + (ctx->chestRestY - ctx->hipRestY), 0.0f,
                           ctx->hipX, ctx->hipY, 0.0f, ctx->hipYawZ,
                           s->pelvisYaw, s->pelvisPitch, s->hipTilt,
                           &ctx->chestX, &ctx->chestY, &ctx->chestZ);

    float n1x, n1y, n1z;
    FishV16RotateCranial3D(ctx->hipX + (ctx->neckRestX - ctx->hipRestX),
                           ctx->hipY + (ctx->neckRestY - ctx->hipRestY), ctx->neckPitchZ,
                           ctx->hipX, ctx->hipY, 0.0f, ctx->hipYawZ,
                           s->pelvisYaw, s->pelvisPitch, s->hipTilt, &n1x, &n1y, &n1z);
    FishV16RotateCranial3D(n1x, n1y, n1z,
                           ctx->chestX, ctx->chestY, ctx->chestZ, ctx->chestZ + ctx->chestYawZ,
                           s->chestYaw - s->pelvisYaw, s->chestPitch - s->pelvisPitch, s->chestRoll - s->hipTilt,
                           &ctx->neckX, &ctx->neckY, &ctx->neckZ);
}

static inline void FishV15TransformPelvis(float ux, float uy, float uz,
                                          const FishV15PoseCtx *ctx, const FishP25DSimState *s,
                                          float *ox, float *oy, float *oz) {
    FishV16RotateCranial3D(ux - ctx->hipRestX + ctx->hipX, uy - ctx->hipRestY + ctx->hipY, uz + ctx->hipZ,
                           ctx->hipX, ctx->hipY, 0.0f, ctx->hipYawZ,
                           s->pelvisYaw, s->pelvisPitch, s->hipTilt, ox, oy, oz);
}
static inline void FishV15TransformChest(float ux, float uy, float uz,
                                         const FishV15PoseCtx *ctx, const FishP25DSimState *s,
                                         float *ox, float *oy, float *oz) {
    float p1x, p1y, p1z;
    FishV15TransformPelvis(ux, uy, uz, ctx, s, &p1x, &p1y, &p1z);
    FishV16RotateCranial3D(p1x, p1y, p1z,
                           ctx->chestX, ctx->chestY, ctx->chestZ, ctx->chestZ + ctx->chestYawZ,
                           s->chestYaw - s->pelvisYaw, s->chestPitch - s->pelvisPitch, s->chestRoll - s->hipTilt, ox, oy, oz);
}
static inline void FishV15TransformHead(float ux, float uy, float uz,
                                        const FishV15PoseCtx *ctx, const FishP25DSimState *s,
                                        float *ox, float *oy, float *oz) {
    float p2x, p2y, p2z;
    FishV15TransformChest(ux, uy, uz, ctx, s, &p2x, &p2y, &p2z);
    FishV16RotateCranial3D(p2x, p2y, p2z,
                           ctx->neckX, ctx->neckY, ctx->neckZ, ctx->neckZ + ctx->neckYawZ,
                           s->headYaw - s->chestYaw, s->headPitch - s->chestPitch, s->headRoll - s->chestRoll, ox, oy, oz);
}
static inline void FishV15TransformSpine(float ux, float uy, float uz, float sy,
                                         const FishV15PoseCtx *ctx, const FishP25DSimState *s,
                                         float *ox, float *oy, float *oz) {
    float wAboveGround = ctx->isDragging ? 1.0f : (1.0f - FishP25DSmoothRange(720.0f, 822.0f, sy));
    float wChestUp     = 1.0f - FishP25DSmoothRange(555.0f, 655.0f, sy);
    float wHeadUp      = 1.0f - FishP25DSmoothRange(450.0f, 480.0f, sy);

    float yawP = s->pelvisYaw * wAboveGround, pitchP = s->pelvisPitch * wAboveGround, rollP = s->hipTilt * wAboveGround;
    float dYawC = (s->chestYaw - s->pelvisYaw) * wChestUp, dPitchC = (s->chestPitch - s->pelvisPitch) * wChestUp, dRollC = (s->chestRoll - s->hipTilt) * wChestUp;
    float dYawH = (s->headYaw - s->chestYaw) * wHeadUp, dPitchH = (s->headPitch - s->chestPitch) * wHeadUp, dRollH = (s->headRoll - s->chestRoll) * wHeadUp;

    float liftY = ctx->isDragging ? (s->crouchY + s->jumpY)
                                  : (s->crouchY * wAboveGround + fmaxf(0.0f, s->jumpY) + fminf(0.0f, s->jumpY) * wAboveGround);
    float swayX = s->hipSwayX * wAboveGround;

    float p1x, p1y, p1z;
    FishV16RotateCranial3D(ux + swayX, uy + liftY, uz,
                           ctx->hipRestX + swayX, ctx->hipRestY + liftY, 0.0f, ctx->hipYawZ,
                           yawP, pitchP, rollP, &p1x, &p1y, &p1z);
    if (wChestUp <= 1e-5f) { *ox = p1x; *oy = p1y; *oz = p1z; return; }

    float c1x, c1y, c1z, p2x, p2y, p2z;
    FishV16RotateCranial3D(ctx->chestRestX + swayX, ctx->chestRestY + liftY, 0.0f,
                           ctx->hipRestX + swayX, ctx->hipRestY + liftY, 0.0f, ctx->hipYawZ,
                           yawP, pitchP, rollP, &c1x, &c1y, &c1z);
    FishV16RotateCranial3D(p1x, p1y, p1z,
                           c1x, c1y, c1z, c1z + ctx->chestYawZ,
                           dYawC, dPitchC, dRollC, &p2x, &p2y, &p2z);
    if (wHeadUp <= 1e-5f) { *ox = p2x; *oy = p2y; *oz = p2z; return; }

    float n1x, n1y, n1z, n2x, n2y, n2z;
    FishV16RotateCranial3D(ctx->neckRestX + swayX, ctx->neckRestY + liftY, ctx->neckPitchZ,
                           ctx->hipRestX + swayX, ctx->hipRestY + liftY, 0.0f, ctx->hipYawZ,
                           yawP, pitchP, rollP, &n1x, &n1y, &n1z);
    FishV16RotateCranial3D(n1x, n1y, n1z,
                           c1x, c1y, c1z, c1z + ctx->chestYawZ,
                           dYawC, dPitchC, dRollC, &n2x, &n2y, &n2z);
    FishV16RotateCranial3D(p2x, p2y, p2z,
                           n2x, n2y, n2z, n2z + ctx->neckYawZ,
                           dYawH, dPitchH, dRollH, ox, oy, oz);
}

static inline void FishV15ProjectLayerMesh(const FishV15Mesh2D *m, const FishP25DSimState *s,
                                           const FishV15PoseCtx *ctx, FishHeadTurnMix turn,
                                           FishV15ProjVert2D *outVerts) {
    int nV = (m->cols + 1) * (m->rows + 1);
    const FishTurnOffset *offsets = m->turnOffsets[turn.side];
    for (int i = 0; i < nV; i++) {
        float lx = m->restX[i], ly = m->restY[i], lz = m->restZ[i];
        float sx = m->restSx[i], sy = m->restSy[i];
        float w = m->wLocal[i], wA = m->wAux[i];

        if (offsets) {
            lx += offsets[i].x * turn.shape + m->turnTangent[i].x * turn.tangent;
            ly += offsets[i].y * turn.shape + m->turnTangent[i].y * turn.tangent;
        }

        switch (m->kind) {
            case FishV15LayerBangs: {
                float swayW = w * FishP25DSmoothRange(285.0f, 395.0f, sy);
                FishP25DRotate3D(lx, ly, lz, ctx->skullRestX, ctx->skullRestY, ctx->skullRestZ,
                                 s->bangsSwayAng * swayW, 0.0f, -s->bangsSwayAng * 0.22f * swayW, &lx, &ly, &lz);
                break;
            }
            case FishV15LayerSideLocks: {
                BOOL isR = (sx >= 304.0f);
                float px = isR ? ctx->lockRPivX : ctx->lockLPivX;
                float py = isR ? ctx->lockRPivY : ctx->lockLPivY;
                float pz = isR ? ctx->lockRPivZ : ctx->lockLPivZ;
                FishP25DRotate3D(lx, ly, lz, px, py, pz,
                                 s->sideLockAng * 0.20f * w, s->sideLockPitch * w, s->sideLockAng * w, &lx, &ly, &lz);
                break;
            }
            case FishV15LayerAhoge: {
                FishP25DRotate3D(lx, ly, lz, ctx->ahogePivX, ctx->ahogePivY, ctx->ahogePivZ,
                                 0.0f, s->ahogePitch * w, s->ahogeAng * w, &lx, &ly, &lz);
                break;
            }
            case FishV15LayerEarL: {
                FishP25DRotate3D(lx, ly, lz, ctx->earLPivX, ctx->earLPivY, ctx->earLPivZ,
                                 -s->earAngL * 0.28f * w, s->earAngL * 0.18f * w, -s->earAngL * w, &lx, &ly, &lz);
                break;
            }
            case FishV15LayerEarR: {
                FishP25DRotate3D(lx, ly, lz, ctx->earRPivX, ctx->earRPivY, ctx->earRPivZ,
                                 -s->earAngR * 0.28f * w, s->earAngR * 0.18f * w,  s->earAngR * w, &lx, &ly, &lz);
                break;
            }
            case FishV15LayerArmL: {
                FishP25DRotate3D(lx, ly, lz, ctx->armLPivX, ctx->armLPivY, ctx->armLPivZ,
                                 0.0f, s->armPitchL * w, -s->armAngL * w, &lx, &ly, &lz);
                break;
            }
            case FishV15LayerArmR: {
                FishP25DRotate3D(lx, ly, lz, ctx->armRPivX, ctx->armRPivY, ctx->armRPivZ,
                                 0.0f, s->armPitchR * w,  s->armAngR * w, &lx, &ly, &lz);
                break;
            }
            case FishV15LayerBodyCore: {
                if (wA > 0.001f && fabsf(s->skirtFlare) > 1e-4f) {
                    float radScale = 1.0f + 0.07f * s->skirtFlare * wA;
                    lx = ctx->hipRestX + (lx - ctx->hipRestX) * radScale;
                }
                if (ctx->isDragging && w > 0.001f) {
                    BOOL isR = (sx >= 330.0f);
                    float px = isR ? ctx->legRPivX : ctx->legLPivX;
                    float py = isR ? ctx->legRPivY : ctx->legLPivY;
                    float pz = isR ? ctx->legRPivZ : ctx->legLPivZ;
                    float kickRoll = 0.08f * sinf((float)(ctx->now * 5.0 + (isR ? 2.2 : 0.0))) * w;
                    FishP25DRotate3D(lx, ly, lz, px, py, pz, 0.0f, 0.0f, kickRoll, &lx, &ly, &lz);
                }
                break;
            }
            case FishV15LayerWhaleTail: {
                FishP25DRotate3D(lx, ly, lz, ctx->tailPivX, ctx->tailPivY, ctx->tailPivZ,
                                 s->tailYaw * 0.50f * w, 0.0f, s->tailAng * 0.65f * w, &lx, &ly, &lz);
                if (wA > 0.001f) {
                    float mx, my, mz;
                    FishP25DRotate3D(ctx->tailMidX, ctx->tailMidY, ctx->tailMidZ,
                                     ctx->tailPivX, ctx->tailPivY, ctx->tailPivZ,
                                     s->tailYaw * 0.50f, 0.0f, s->tailAng * 0.65f, &mx, &my, &mz);
                    FishP25DRotate3D(lx, ly, lz, mx, my, mz,
                                     s->tailYaw * 0.45f * wA, 0.0f, s->tailAng * 0.55f * wA, &lx, &ly, &lz);
                }
                break;
            }
            default: break;
        }

        float wx = lx, wy = ly, wz = lz;
        switch (m->kind) {
            case FishV15LayerHeadClean: {
                if (offsets) FishV15TransformHead(lx, ly, lz, ctx, s, &wx, &wy, &wz);
                else FishV15TransformSpine(lx, ly, lz, sy, ctx, s, &wx, &wy, &wz);
                break;
            }
            case FishV15LayerHeadband:
            case FishV15LayerBowR:
            case FishV15LayerBangs:
            case FishV15LayerSideLocks:
            case FishV15LayerEarL:
            case FishV15LayerEarR:
            case FishV15LayerAhoge: {
                FishV15TransformHead(lx, ly, lz, ctx, s, &wx, &wy, &wz);
                break;
            }
            case FishV15LayerBackHair: {
                // Upper skull cap (`w=0`) follows head/neck (`effSy=445`), lower drape (`w=1`) follows chest/pelvis (`effSy=585`)!
                float effSy = 445.0f + 140.0f * w;
                FishV15TransformSpine(lx, ly, lz, effSy, ctx, s, &wx, &wy, &wz);
                float phase = (float)(ctx->now * 2.3 - (sy / 680.0f) * 3.0f + (sx - 325.0f) * 0.007f);
                wx += (s->rearWaveX + sinf(phase) * 1.0f) * wA;
                wz -= (fabsf(s->rearWaveZ) * 0.40f + cosf(phase) * 0.7f) * wA;
                break;
            }
            case FishV15LayerBodyCore: {
                FishV15TransformSpine(lx, ly, lz, sy, ctx, s, &wx, &wy, &wz);
                break;
            }
            case FishV15LayerArmL:
            case FishV15LayerArmR: {
                FishV15TransformChest(lx, ly, lz, ctx, s, &wx, &wy, &wz);
                break;
            }
            case FishV15LayerWhaleTail: {
                FishV15TransformPelvis(lx, ly, lz, ctx, s, &wx, &wy, &wz);
                break;
            }
            default: break;
        }

        float invW = 1.0f;
        CGPoint sp = FishP25DProject3DWithW(wx, wy, wz, &invW);
        float px = (float)sp.x, py = (float)sp.y;

        outVerts[i] = (FishV15ProjVert2D){px, py, m->u[i], m->v[i], invW};
    }
}

static inline void FishP25DRenderCharacter(FishCanvas2D *canvas, FishP25DRigAssets *a,
                                           const FishP25DSimState *s, double now,
                                           CGPoint lookPtr, float blinkAmt, BOOL happyEyes, BOOL isDragging) {
    if (!a->ready || !canvas || !a->hasLayeredParts) return;

    // The first video frame is the original three-quarter drawing. Home to
    // its actual view before handing off to an action clip.
    float artYaw = FishP25DLerp(s->headYaw, a->restYaw, s->artHoming);
    FishHeadTurnMix turn = FishSelectHeadTurn(a, artYaw);
    float home = a->hasMultiView ? s->artHoming : 0;
    CGPoint gaze = CGPointMake(lookPtr.x * (1 - home), lookPtr.y * (1 - home));
    FishComposeTurnedHead(a, turn, gaze, s->headYaw * (1 - home), blinkAmt * (1 - home), happyEyes && home < .5f);

    FishV15PoseCtx ctx = {0};
    ctx.now = now;
    ctx.isDragging = isDragging;
    FishV15SolveSkeletonPose(&ctx, s);

    FishP25DSimState headPose = *s;
    // The drawings already contain the horizontal turn. Apply the remaining
    // skeleton motion once, including pitch, roll and each accessory's spring.
    headPose.headYaw = 0;
    for (int k = 0; k < FishV15LayerCount; k++) {
        const FishV15Mesh2D *m = &a->layerMeshes[k];
        if (!m->layer || !m->layer->tex) continue;
        FishV15ProjectLayerMesh(m, (m->turnTangent && k != FishV15LayerBodyCore) ? &headPose : s, &ctx, turn, a->projScratch);
        if (home > 0) {
            // Springs can still carry roll or a hair offset when the video starts.
            // Converge to the model sheet before the first recorded cel appears.
            int count = (m->rows + 1) * (m->cols + 1);
            for (int i = 0; i < count; i++) {
                CGPoint rest = FishP25DSrcToStagePt(m->restSx[i], m->restSy[i]);
                FishV15ProjVert2D *v = &a->projScratch[i];
                v->x = FishP25DLerp(v->x, rest.x, home);
                v->y = FishP25DLerp(v->y, rest.y, home);
                v->invW = FishP25DLerp(v->invW, kFishP25DFocal / (kFishP25DFocal - m->restZ[i]), home);
            }
        }
        FishV15DrawMeshGrid2D(canvas, m->layer->tex, a->projScratch, m->cols, m->rows);
    }
}

static inline void FishP25DRenderReliefSequenceFrame(FishCanvas2D *canvas, const uint8_t *rgbaPremul,
                                                     int oxPx, int oyPx, int wPx, int hPx,
                                                     float yaw, float pitch, float roll, float liftPt) {
    (void)yaw; (void)pitch; (void)roll;
    if (!rgbaPremul || wPx <= 0 || hPx <= 0) return;
    int liftPx = (int)lrintf(-liftPt * (float)canvas->scale);
    for (int y = 0; y < hPx; y++) {
        int dy = oyPx + y + liftPx;
        if (dy < 0 || dy >= canvas->height) continue;
        const uint8_t *srcRow = rgbaPremul + (size_t)y * wPx * 4;
        uint8_t *dstRow = canvas->rgba + (size_t)dy * canvas->width * 4;
        for (int x = 0; x < wPx; x++) {
            int dx = oxPx + x;
            if (dx < 0 || dx >= canvas->width) continue;
            const uint8_t *sp = srcRow + x * 4;
            uint8_t sa = sp[3];
            if (!sa) continue;
            uint8_t *dp = dstRow + dx * 4;
            if (sa == 255) {
                memcpy(dp, sp, 4);
            } else {
                uint32_t invA = 255 - sa;
                dp[0] = (uint8_t)MIN(255u, sp[0] + ((dp[0] * invA + 127u) / 255u));
                dp[1] = (uint8_t)MIN(255u, sp[1] + ((dp[1] * invA + 127u) / 255u));
                dp[2] = (uint8_t)MIN(255u, sp[2] + ((dp[2] * invA + 127u) / 255u));
                dp[3] = (uint8_t)MIN(255u, sa    + ((dp[3] * invA + 127u) / 255u));
            }
        }
    }
}
