// V5 3D-Projected Multi-Layer Rig, Stateful Multi-Chain Hair Physics (Port of FishHairFollow.cs),
// and Continuous 60fps Anime Facial BlendShape Renderer!
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    int width;
    int height;
    uint8_t *rgba; // Premultiplied RGBA8, top-down row order
} FishTex2D;

typedef struct {
    int width;
    int height;
    CGFloat scale; // 2.0 for Retina
    uint8_t *rgba; // Premultiplied RGBA8, top-down row order
} FishCanvas2D;

typedef struct {
    float x, y;   // Bottom-up scene points
    float u, v;   // Top-down texture UV [0..1]
} FishVert2D;

typedef struct {
    float x, y;   // Bottom-up projected scene points
    float u, v;   // Top-down texture UV [0..1]
    float invW;   // Perspective `1 / z_cam` weight for swimming-free 3D projective UV interpolation!
} FishVertProj3D;

typedef struct {
    CGPoint neckPivot;
    float skullCenterY;
    float yaw;   // Horizontal 3D turn (+ = turning right toward generator)
    float pitch; // Vertical 3D nod (+ = bowing/looking down, - = looking up)
    float roll;  // Playful Z head tilt
} FishHeadPose3D;

// Continuous 60fps Facial BlendShapes (Port of FishCompanion.cs VRM BlendShapes + Meme Expressions!)
typedef struct {
    float eyeClose;    // [0..1] Fcl_EYE_Close (smooth 0.19s blink, Bow 0.85, Doze 1.0)
    float eyeSmile;    // [0..1] Fcl_EYE_Joy (^ ^ happy arch in Wave 0.7..4.0s & Cheer!)
    float gazeX;       // [-1..1] Horizontal eye gaze
    float gazeY;       // [-1..1] Vertical eye gaze
    float pupilScale;  // [0.85..1.15] Subtle excitement dilation
    float browRaise;   // [-1..1] + = eager/happy raised, - = sleepy/low
    float browFurrow;  // [0..1]  1 = angry/focused \ / slant
    float mouthOpen;   // [0..1]  Continuous jaw opening
    float mouthSmile;  // [-1..1] + = happy smile curve, - = pout/frown
    float mouthO;      // [0..1]  Sleepy/focused small round 'o'
    float showFang;    // [0..1]  Cute tiny upper-right white fang!
} FishFaceBlend2D;

// Stateful Multi-Chain Hair Simulation (Direct C Port of FishHairFollow.cs & FishHairSideStrands.cs!)
enum { FISH_REAR_CHAINS = 3, FISH_REAR_NODES = 5, FISH_SIDE_CHAINS = 2, FISH_SIDE_NODES = 6 };
typedef struct {
    BOOL initialized;
    double prevTime;
    FishHeadPose3D prevHead;
    CGPoint rearPos[FISH_REAR_CHAINS][FISH_REAR_NODES];
    CGPoint rearVel[FISH_REAR_CHAINS][FISH_REAR_NODES];
    CGPoint rearOff[FISH_REAR_CHAINS][FISH_REAR_NODES]; // Head-local coherent displacement

    CGPoint sidePos[FISH_SIDE_CHAINS][FISH_SIDE_NODES];
    CGPoint sideVel[FISH_SIDE_CHAINS][FISH_SIDE_NODES];
    CGPoint sideOff[FISH_SIDE_CHAINS][FISH_SIDE_NODES];

    CGPoint bangTipPos, bangTipVel, bangTipOff;
    float ahogeAngle, ahogeVel;
    float earFinAngle, earFinVel;
} FishHairSim2D;

static inline FishTex2D *FishTexLoadPNG(NSString *path) {
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!src) return NULL;
    CGImageRef cg = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    if (!cg) return NULL;
    int w = (int)CGImageGetWidth(cg), h = (int)CGImageGetHeight(cg);
    uint8_t *buf = (uint8_t *)calloc((size_t)w * (size_t)h * 4, 1);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    CGImageRelease(cg);
    FishTex2D *tex = (FishTex2D *)malloc(sizeof(FishTex2D));
    tex->width = w; tex->height = h; tex->rgba = buf;
    return tex;
}

static inline void FishTexFree(FishTex2D *tex) {
    if (!tex) return;
    free(tex->rgba);
    free(tex);
}

static inline void FishSampleBilinear(const FishTex2D *tex, float u, float v, uint8_t outRGBA[4]) {
    float fx = u * (tex->width - 1);
    float fy = v * (tex->height - 1);
    if (fx < 0.0f) fx = 0.0f; else if (fx > (float)(tex->width - 1)) fx = (float)(tex->width - 1);
    if (fy < 0.0f) fy = 0.0f; else if (fy > (float)(tex->height - 1)) fy = (float)(tex->height - 1);
    int x0 = (int)fx, y0 = (int)fy;
    int x1 = x0 + 1 < tex->width ? x0 + 1 : x0;
    int y1 = y0 + 1 < tex->height ? y0 + 1 : y0;
    float tx = fx - x0, ty = fy - y0;
    float w00 = (1.0f - tx) * (1.0f - ty), w10 = tx * (1.0f - ty);
    float w01 = (1.0f - tx) * ty,          w11 = tx * ty;
    const uint8_t *p00 = &tex->rgba[(y0 * tex->width + x0) * 4];
    const uint8_t *p10 = &tex->rgba[(y0 * tex->width + x1) * 4];
    const uint8_t *p01 = &tex->rgba[(y1 * tex->width + x0) * 4];
    const uint8_t *p11 = &tex->rgba[(y1 * tex->width + x1) * 4];
    for (int c = 0; c < 4; c++) {
        outRGBA[c] = (uint8_t)(p00[c] * w00 + p10[c] * w10 + p01[c] * w01 + p11[c] * w11 + 0.5f);
    }
}

static inline void FishDrawTriangle(FishCanvas2D *canvas, const FishTex2D *tex,
                                    FishVert2D v0, FishVert2D v1, FishVert2D v2, float opacity) {
    if (!tex || opacity <= 0.004f) return;
    const float S = (float)canvas->scale;
    const float H = (float)canvas->height;
    float x0 = v0.x * S, y0 = H - v0.y * S;
    float x1 = v1.x * S, y1 = H - v1.y * S;
    float x2 = v2.x * S, y2 = H - v2.y * S;

    float area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
    if (fabsf(area) < 1e-4f) return;
    float invArea = 1.0f / area;

    int minX = (int)floorf(fminf(x0, fminf(x1, x2)));
    int maxX = (int)ceilf(fmaxf(x0, fmaxf(x1, x2)));
    int minY = (int)floorf(fminf(y0, fminf(y1, y2)));
    int maxY = (int)ceilf(fmaxf(y0, fmaxf(y1, y2)));
    if (minX < 0) minX = 0;
    if (minY < 0) minY = 0;
    if (maxX >= canvas->width) maxX = canvas->width - 1;
    if (maxY >= canvas->height) maxY = canvas->height - 1;
    if (minX > maxX || minY > maxY) return;

    int op256 = (int)(fminf(1.0f, opacity) * 256.0f + 0.5f);

    for (int py = minY; py <= maxY; py++) {
        float cy = py + 0.5f;
        uint8_t *row = &canvas->rgba[py * canvas->width * 4];
        for (int px = minX; px <= maxX; px++) {
            float cx = px + 0.5f;
            float w0 = ((x1 - cx) * (y2 - cy) - (x2 - cx) * (y1 - cy)) * invArea;
            float w1 = ((x2 - cx) * (y0 - cy) - (x0 - cx) * (y2 - cy)) * invArea;
            float w2 = 1.0f - w0 - w1;
            if (w0 < -1e-4f || w1 < -1e-4f || w2 < -1e-4f) continue;

            uint8_t src[4];
            FishSampleBilinear(tex, w0 * v0.u + w1 * v1.u + w2 * v2.u, w0 * v0.v + w1 * v1.v + w2 * v2.v, src);
            if (src[3] == 0) continue;
            uint32_t sa = (src[3] * op256) >> 8;
            if (sa == 0) continue;
            uint8_t *dst = &row[px * 4];
            if (sa == 255 && op256 == 256) {
                dst[0] = src[0]; dst[1] = src[1]; dst[2] = src[2]; dst[3] = 255;
            } else {
                uint32_t sr = (src[0] * op256) >> 8, sg = (src[1] * op256) >> 8, sb = (src[2] * op256) >> 8;
                uint32_t invA = 255 - sa;
                dst[0] = (uint8_t)fminf(255, sr + ((dst[0] * invA + 127) / 255));
                dst[1] = (uint8_t)fminf(255, sg + ((dst[1] * invA + 127) / 255));
                dst[2] = (uint8_t)fminf(255, sb + ((dst[2] * invA + 127) / 255));
                dst[3] = (uint8_t)fminf(255, sa + ((dst[3] * invA + 127) / 255));
            }
        }
    }
}

static inline void FishDrawMeshGrid(FishCanvas2D *canvas, const FishTex2D *tex,
                                    const FishVert2D *verts, int cols, int rows, float opacity) {
    if (!tex || opacity <= 0.004f) return;
    int stride = cols + 1;
    for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
            int i00 = r * stride + c, i10 = i00 + 1, i01 = (r + 1) * stride + c, i11 = i01 + 1;
            FishDrawTriangle(canvas, tex, verts[i00], verts[i10], verts[i11], opacity);
            FishDrawTriangle(canvas, tex, verts[i00], verts[i11], verts[i01], opacity);
        }
    }
}

// Perspective-correct (`1/w`) triangle rasterizer: eliminates affine UV swimming & diagonal kinks during 3D rotation!
static inline void FishDrawPerspectiveTriangle(FishCanvas2D *canvas, const FishTex2D *tex,
                                               FishVertProj3D v0, FishVertProj3D v1, FishVertProj3D v2, float opacity) {
    if (!tex || opacity <= 0.004f) return;
    const float S = (float)canvas->scale;
    const float H = (float)canvas->height;
    float x0 = v0.x * S, y0 = H - v0.y * S;
    float x1 = v1.x * S, y1 = H - v1.y * S;
    float x2 = v2.x * S, y2 = H - v2.y * S;

    float area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
    if (fabsf(area) < 1e-4f) return;
    float invArea = 1.0f / area;

    int minX = (int)floorf(fminf(x0, fminf(x1, x2)));
    int maxX = (int)ceilf(fmaxf(x0, fmaxf(x1, x2)));
    int minY = (int)floorf(fminf(y0, fminf(y1, y2)));
    int maxY = (int)ceilf(fmaxf(y0, fmaxf(y1, y2)));
    if (minX < 0) minX = 0;
    if (minY < 0) minY = 0;
    if (maxX >= canvas->width) maxX = canvas->width - 1;
    if (maxY >= canvas->height) maxY = canvas->height - 1;
    if (minX > maxX || minY > maxY) return;

    int op256 = (int)(fminf(1.0f, opacity) * 256.0f + 0.5f);
    float u0w = v0.u * v0.invW, v0w = v0.v * v0.invW;
    float u1w = v1.u * v1.invW, v1w = v1.v * v1.invW;
    float u2w = v2.u * v2.invW, v2w = v2.v * v2.invW;

    for (int py = minY; py <= maxY; py++) {
        float cy = py + 0.5f;
        uint8_t *row = &canvas->rgba[py * canvas->width * 4];
        for (int px = minX; px <= maxX; px++) {
            float cx = px + 0.5f;
            float w0 = ((x1 - cx) * (y2 - cy) - (x2 - cx) * (y1 - cy)) * invArea;
            float w1 = ((x2 - cx) * (y0 - cy) - (x0 - cx) * (y2 - cy)) * invArea;
            float w2 = 1.0f - w0 - w1;
            if (w0 < -1e-4f || w1 < -1e-4f || w2 < -1e-4f) continue;

            float iw = w0 * v0.invW + w1 * v1.invW + w2 * v2.invW;
            float recW = (iw > 1e-6f) ? (1.0f / iw) : 1.0f;
            float u = (w0 * u0w + w1 * u1w + w2 * u2w) * recW;
            float v = (w0 * v0w + w1 * v1w + w2 * v2w) * recW;

            uint8_t src[4];
            FishSampleBilinear(tex, u, v, src);
            if (src[3] == 0) continue;
            uint32_t sa = (src[3] * op256) >> 8;
            if (sa == 0) continue;
            uint8_t *dst = &row[px * 4];
            if (sa == 255 && op256 == 256) {
                dst[0] = src[0]; dst[1] = src[1]; dst[2] = src[2]; dst[3] = 255;
            } else {
                uint32_t sr = (src[0] * op256) >> 8, sg = (src[1] * op256) >> 8, sb = (src[2] * op256) >> 8;
                uint32_t invA = 255 - sa;
                dst[0] = (uint8_t)fminf(255, sr + ((dst[0] * invA + 127) / 255));
                dst[1] = (uint8_t)fminf(255, sg + ((dst[1] * invA + 127) / 255));
                dst[2] = (uint8_t)fminf(255, sb + ((dst[2] * invA + 127) / 255));
                dst[3] = (uint8_t)fminf(255, sa + ((dst[3] * invA + 127) / 255));
            }
        }
    }
}

// Symmetric 4-triangle centroid-split perspective mesh rasterizer (`100%` mirror-symmetric, zero diagonal shear!)
static inline void FishDrawPerspectiveMeshGrid(FishCanvas2D *canvas, const FishTex2D *tex,
                                               const FishVertProj3D *verts, int cols, int rows, float opacity) {
    if (!tex || opacity <= 0.004f) return;
    int stride = cols + 1;
    for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
            FishVertProj3D v00 = verts[r * stride + c];
            FishVertProj3D v10 = verts[r * stride + c + 1];
            FishVertProj3D v01 = verts[(r + 1) * stride + c];
            FishVertProj3D v11 = verts[(r + 1) * stride + c + 1];
            // Perspective-weighted quad center (`w_i = 1 / invW_i` so center lies on the true 3D bilinear midpoint!)
            float w00 = 1.0f / fmaxf(1e-4f, v00.invW), w10 = 1.0f / fmaxf(1e-4f, v10.invW);
            float w01 = 1.0f / fmaxf(1e-4f, v01.invW), w11 = 1.0f / fmaxf(1e-4f, v11.invW);
            float wSum = w00 + w10 + w01 + w11;
            FishVertProj3D vc;
            vc.invW = 4.0f / wSum;
            vc.x = (v00.x * w00 + v10.x * w10 + v01.x * w01 + v11.x * w11) / wSum;
            vc.y = (v00.y * w00 + v10.y * w10 + v01.y * w01 + v11.y * w11) / wSum;
            vc.u = 0.5f * (v00.u + v10.u);
            vc.v = 0.5f * (v00.v + v01.v);

            FishDrawPerspectiveTriangle(canvas, tex, v00, v10, vc,  opacity);
            FishDrawPerspectiveTriangle(canvas, tex, v10, v11, vc,  opacity);
            FishDrawPerspectiveTriangle(canvas, tex, v11, v01, vc,  opacity);
            FishDrawPerspectiveTriangle(canvas, tex, v01, v00, vc,  opacity);
        }
    }
}

// =================================================================================================
// V11 True Volumetric 3D Order-Independent Per-Pixel Depth A-Buffer (`Early-Z + K=6 Sorted OIT`)
//   - Waterproof 28.4 fixed-point Top-Left sub-pixel edge functions (0 cracks, 0 shared-edge double-blend!)
//   - True 3D perspective-correct `1/w` depth & UV interpolation + CCW 3D backface culling
//   - Anti-aliased cel outlines blend naturally in exact 3D depth order across all 360° angles!
// =================================================================================================
#define FISH_ABUF_LAYERS 6

typedef struct {
    float x, y;     // Bottom-up projected stage points
    float z;        // 3D depth (larger +z = closer to camera)
    float invW;     // `focal / (focal - z)`
    float u, v;     // Texture UV [0..1]
    float shade;    // Subtle 3D cel hemisphere shading [0.85..1.02]
} FishVert3DProj;

typedef struct {
    float z[FISH_ABUF_LAYERS];
    uint32_t rgba[FISH_ABUF_LAYERS]; // Premultiplied R | (G<<8) | (B<<16) | (A<<24)
    float opaqueZ;
    uint8_t count;
} FishAPixel3D;

typedef struct {
    int width, height;
    CGFloat scale;
    float focal;
    FishAPixel3D *pixels;
    int dirtyMinX, dirtyMinY, dirtyMaxX, dirtyMaxY;
} FishABuffer3D;

static inline void FishABufferInit(FishABuffer3D *ab, int width, int height, CGFloat scale, float focal) {
    if (ab->width != width || ab->height != height || !ab->pixels) {
        free(ab->pixels);
        ab->width = width;
        ab->height = height;
        ab->pixels = (FishAPixel3D *)calloc((size_t)width * height, sizeof(FishAPixel3D));
    }
    ab->scale = scale;
    ab->focal = focal;
    ab->dirtyMinX = width;
    ab->dirtyMinY = height;
    ab->dirtyMaxX = -1;
    ab->dirtyMaxY = -1;
    size_t n = (size_t)width * height;
    for (size_t i = 0; i < n; i++) {
        ab->pixels[i].opaqueZ = -1e9f;
        ab->pixels[i].count = 0;
    }
}

static inline void FishABufferClearDirty(FishABuffer3D *ab) {
    if (!ab->pixels || ab->dirtyMaxX < ab->dirtyMinX) return;
    int x0 = ab->dirtyMinX < 0 ? 0 : ab->dirtyMinX;
    int y0 = ab->dirtyMinY < 0 ? 0 : ab->dirtyMinY;
    int x1 = ab->dirtyMaxX >= ab->width  ? ab->width - 1  : ab->dirtyMaxX;
    int y1 = ab->dirtyMaxY >= ab->height ? ab->height - 1 : ab->dirtyMaxY;
    for (int y = y0; y <= y1; y++) {
        FishAPixel3D *row = ab->pixels + (size_t)y * ab->width;
        for (int x = x0; x <= x1; x++) {
            row[x].opaqueZ = -1e9f;
            row[x].count = 0;
        }
    }
    ab->dirtyMinX = ab->width;
    ab->dirtyMinY = ab->height;
    ab->dirtyMaxX = -1;
    ab->dirtyMaxY = -1;
}

static inline BOOL FishEdgeIsTopLeft(int64_t x0, int64_t y0, int64_t x1, int64_t y1) {
    int64_t dx = x1 - x0, dy = y1 - y0;
    return (dy < 0) || (dy == 0 && dx > 0);
}

static inline void FishABufferDrawTriangle3D(FishABuffer3D *ab, const FishTex2D *tex,
                                             FishVert3DProj v0, FishVert3DProj v1, FishVert3DProj v2,
                                             BOOL cullBackface, float zBias) {
    if (!ab || !ab->pixels || !tex) return;
    // Right-handed bottom-up stage area (`> 0` iff outward normal faces camera `+Z`!)
    float areaStage = (v1.x - v0.x) * (v2.y - v0.y) - (v2.x - v0.x) * (v1.y - v0.y);
    if (cullBackface) {
        if (areaStage <= 1e-5f) return;
    } else {
        if (fabsf(areaStage) <= 1e-5f) return;
        if (areaStage < 0.0f) { FishVert3DProj tmp = v1; v1 = v2; v2 = tmp; }
    }

    const float S = (float)ab->scale;
    const float H = (float)ab->height;
    // Note: top-down Y flips orientation (`CCW` stage -> `CW` top-down), so swap `(1 <-> 2)` in screen setup
    // to make top-down screen triangle strictly CCW (`positive top-down area`)!
    FishVert3DProj s0 = v0, s1 = v2, s2 = v1;
    float fx0 = s0.x * S, fy0 = H - s0.y * S;
    float fx1 = s1.x * S, fy1 = H - s1.y * S;
    float fx2 = s2.x * S, fy2 = H - s2.y * S;

    int64_t X0 = (int64_t)llrintf(fx0 * 16.0f), Y0 = (int64_t)llrintf(fy0 * 16.0f);
    int64_t X1 = (int64_t)llrintf(fx1 * 16.0f), Y1 = (int64_t)llrintf(fy1 * 16.0f);
    int64_t X2 = (int64_t)llrintf(fx2 * 16.0f), Y2 = (int64_t)llrintf(fy2 * 16.0f);

    int64_t areaFP = (X1 - X0) * (Y2 - Y0) - (X2 - X0) * (Y1 - Y0);
    if (areaFP <= 0) return;
    float invArea = 1.0f / (float)areaFP;

    int minX = (int)((MIN(X0, MIN(X1, X2)) + 7) >> 4);
    int maxX = (int)((MAX(X0, MAX(X1, X2)) + 8) >> 4);
    int minY = (int)((MIN(Y0, MIN(Y1, Y2)) + 7) >> 4);
    int maxY = (int)((MAX(Y0, MAX(Y1, Y2)) + 8) >> 4);
    if (minX < 0) minX = 0;
    if (minY < 0) minY = 0;
    if (maxX >= ab->width)  maxX = ab->width - 1;
    if (maxY >= ab->height) maxY = ab->height - 1;
    if (minX > maxX || minY > maxY) return;

    if (minX < ab->dirtyMinX) ab->dirtyMinX = minX;
    if (minY < ab->dirtyMinY) ab->dirtyMinY = minY;
    if (maxX > ab->dirtyMaxX) ab->dirtyMaxX = maxX;
    if (maxY > ab->dirtyMaxY) ab->dirtyMaxY = maxY;

    int64_t bias0 = FishEdgeIsTopLeft(X1, Y1, X2, Y2) ? 0 : -1;
    int64_t bias1 = FishEdgeIsTopLeft(X2, Y2, X0, Y0) ? 0 : -1;
    int64_t bias2 = FishEdgeIsTopLeft(X0, Y0, X1, Y1) ? 0 : -1;

    float u0w = s0.u * s0.invW, v0w = s0.v * s0.invW, sh0w = s0.shade * s0.invW;
    float u1w = s1.u * s1.invW, v1w = s1.v * s1.invW, sh1w = s1.shade * s1.invW;
    float u2w = s2.u * s2.invW, v2w = s2.v * s2.invW, sh2w = s2.shade * s2.invW;
    const float focal = ab->focal;

    for (int py = minY; py <= maxY; py++) {
        int64_t CY = ((int64_t)py << 4) + 8;
        FishAPixel3D *row = ab->pixels + (size_t)py * ab->width;
        for (int px = minX; px <= maxX; px++) {
            int64_t CX = ((int64_t)px << 4) + 8;
            int64_t e0 = (X1 - CX) * (Y2 - CY) - (X2 - CX) * (Y1 - CY);
            int64_t e1 = (X2 - CX) * (Y0 - CY) - (X0 - CX) * (Y2 - CY);
            int64_t e2 = areaFP - e0 - e1;
            if ((e0 + bias0) < 0 || (e1 + bias1) < 0 || (e2 + bias2) < 0) continue;

            float w0 = (float)e0 * invArea;
            float w1 = (float)e1 * invArea;
            float w2 = 1.0f - w0 - w1;

            float iw = w0 * s0.invW + w1 * s1.invW + w2 * s2.invW;
            float recW = (iw > 1e-6f) ? (1.0f / iw) : 1.0f;
            float zTrue = focal * (1.0f - recW) + zBias;

            FishAPixel3D *pix = &row[px];
            if (zTrue <= pix->opaqueZ) continue; // Hardware-style Early-Z Culling!

            float u  = (w0 * u0w  + w1 * u1w  + w2 * u2w)  * recW;
            float v  = (w0 * v0w  + w1 * v1w  + w2 * v2w)  * recW;
            uint8_t src[4];
            FishSampleBilinear(tex, u, v, src);
            uint8_t sa = src[3];
            if (sa == 0) continue;

            float sh = (w0 * sh0w + w1 * sh1w + w2 * sh2w) * recW;
            uint32_t sr = src[0], sg = src[1], sb = src[2];
            if (fabsf(sh - 1.0f) > 0.004f) {
                uint32_t mul = (uint32_t)(fmaxf(0.0f, sh) * 256.0f + 0.5f);
                sr = (sr * mul) >> 8; if (sr > sa) sr = sa;
                sg = (sg * mul) >> 8; if (sg > sa) sg = sa;
                sb = (sb * mul) >> 8; if (sb > sa) sb = sa;
            }
            uint32_t packed = sr | (sg << 8) | (sb << 16) | ((uint32_t)sa << 24);

            // Insert into per-pixel depth-sorted fragment list (`z[0]` = nearest to camera)
            int n = pix->count;
            int ins = n;
            for (int k = 0; k < n; k++) {
                if (zTrue > pix->z[k]) { ins = k; break; }
            }
            if (sa == 255) {
                // Opaque surface occludes everything strictly behind `ins`!
                pix->opaqueZ = zTrue;
                pix->z[ins] = zTrue;
                pix->rgba[ins] = packed;
                pix->count = (uint8_t)(ins + 1);
            } else if (ins < FISH_ABUF_LAYERS) {
                int newCount = n < FISH_ABUF_LAYERS ? (n + 1) : FISH_ABUF_LAYERS;
                for (int k = newCount - 1; k > ins; k--) {
                    pix->z[k] = pix->z[k - 1];
                    pix->rgba[k] = pix->rgba[k - 1];
                }
                pix->z[ins] = zTrue;
                pix->rgba[ins] = packed;
                pix->count = (uint8_t)newCount;
            }
        }
    }
}

static inline void FishABufferResolveToCanvas(const FishABuffer3D *ab, FishCanvas2D *canvas) {
    if (!ab || !ab->pixels || !canvas || ab->dirtyMaxX < ab->dirtyMinX) return;
    int x0 = ab->dirtyMinX < 0 ? 0 : ab->dirtyMinX;
    int y0 = ab->dirtyMinY < 0 ? 0 : ab->dirtyMinY;
    int x1 = ab->dirtyMaxX >= canvas->width  ? canvas->width - 1  : ab->dirtyMaxX;
    int y1 = ab->dirtyMaxY >= canvas->height ? canvas->height - 1 : ab->dirtyMaxY;

    for (int y = y0; y <= y1; y++) {
        const FishAPixel3D *srcRow = ab->pixels + (size_t)y * ab->width;
        uint8_t *dstRow = canvas->rgba + (size_t)y * canvas->width * 4;
        for (int x = x0; x <= x1; x++) {
            int n = srcRow[x].count;
            if (n == 0) continue;
            uint8_t *dp = dstRow + x * 4;
            if (n == 1 && dp[3] == 0) {
                uint32_t p = srcRow[x].rgba[0];
                dp[0] = (uint8_t)(p & 0xFF);
                dp[1] = (uint8_t)((p >> 8) & 0xFF);
                dp[2] = (uint8_t)((p >> 16) & 0xFF);
                dp[3] = (uint8_t)((p >> 24) & 0xFF);
                continue;
            }
            // Front-to-back premultiplied `under` accumulation over sorted 3D fragments (`0 = closest`),
            // then Porter-Duff `over` existing canvas background!
            uint32_t accR = 0, accG = 0, accB = 0, accA = 0;
            for (int k = 0; k < n; k++) {
                uint32_t p = srcRow[x].rgba[k];
                uint32_t sr = p & 0xFF, sg = (p >> 8) & 0xFF, sb = (p >> 16) & 0xFF, sa = (p >> 24) & 0xFF;
                uint32_t rem = 255 - accA;
                accR += (sr * rem + 127) / 255;
                accG += (sg * rem + 127) / 255;
                accB += (sb * rem + 127) / 255;
                accA += (sa * rem + 127) / 255;
                if (accA >= 255) { accA = 255; break; }
            }
            if (dp[3] == 0 || accA == 255) {
                dp[0] = (uint8_t)MIN(255U, accR);
                dp[1] = (uint8_t)MIN(255U, accG);
                dp[2] = (uint8_t)MIN(255U, accB);
                dp[3] = (uint8_t)MIN(255U, accA);
            } else {
                uint32_t invA = 255 - accA;
                dp[0] = (uint8_t)MIN(255U, accR + (dp[0] * invA + 127) / 255);
                dp[1] = (uint8_t)MIN(255U, accG + (dp[1] * invA + 127) / 255);
                dp[2] = (uint8_t)MIN(255U, accB + (dp[2] * invA + 127) / 255);
                dp[3] = (uint8_t)MIN(255U, accA + (dp[3] * invA + 127) / 255);
            }
        }
    }
}

static inline void FishDrawQuadSprite(FishCanvas2D *canvas, const FishTex2D *tex,
                                      CGPoint pos, CGSize size, CGPoint anchor,
                                      float rotRad, float opacity, BOOL flipX) {
    if (!tex || opacity <= 0.004f) return;
    float cs = cosf(rotRad), sn = sinf(rotRad);
    float x0 = (float)(-size.width * anchor.x), x1 = (float)(size.width * (1.0 - anchor.x));
    float y0 = (float)(-size.height * anchor.y), y1 = (float)(size.height * (1.0 - anchor.y));
    float uL = flipX ? 1.0f : 0.0f, uR = flipX ? 0.0f : 1.0f;
    FishVert2D grid[4] = {
        {(float)pos.x + x0 * cs - y1 * sn, (float)pos.y + x0 * sn + y1 * cs, uL, 0.0f},
        {(float)pos.x + x1 * cs - y1 * sn, (float)pos.y + x1 * sn + y1 * cs, uR, 0.0f},
        {(float)pos.x + x0 * cs - y0 * sn, (float)pos.y + x0 * sn + y0 * cs, uL, 1.0f},
        {(float)pos.x + x1 * cs - y0 * sn, (float)pos.y + x1 * sn + y0 * cs, uR, 1.0f},
    };
    FishDrawMeshGrid(canvas, tex, grid, 1, 1, opacity);
}

static inline void FishDrawBoneSegment(FishCanvas2D *canvas, const FishTex2D *tex,
                                       CGPoint jointA, CGPoint jointB,
                                       CGFloat width, CGFloat padStart, CGFloat padEnd,
                                       float opacity, BOOL flipX) {
    if (!tex || opacity <= 0.004f) return;
    float dx = (float)(jointB.x - jointA.x), dy = (float)(jointB.y - jointA.y);
    float len = hypotf(dx, dy);
    if (len < 1e-3f) { dx = 0.0f; dy = -1.0f; len = 1.0f; }
    float ux = dx / len, uy = dy / len;
    float nx = -uy, ny = ux;
    float hw = (float)(width * 0.5);
    float sx = (float)jointA.x - ux * (float)padStart, sy = (float)jointA.y - uy * (float)padStart;
    float ex = (float)jointB.x + ux * (float)padEnd,   ey = (float)jointB.y + uy * (float)padEnd;
    float uL = flipX ? 1.0f : 0.0f, uR = flipX ? 0.0f : 1.0f;
    FishVert2D grid[4] = {
        {sx - nx * hw, sy - ny * hw, uL, 0.0f},
        {sx + nx * hw, sy + ny * hw, uR, 0.0f},
        {ex - nx * hw, ey - ny * hw, uL, 1.0f},
        {ex + nx * hw, ey + ny * hw, uR, 1.0f},
    };
    FishDrawMeshGrid(canvas, tex, grid, 1, 1, opacity);
}

static inline CGPoint FishSolveTwoBoneIK(CGPoint root, CGPoint target,
                                         CGFloat len1, CGFloat len2,
                                         CGFloat bendDirSign, CGPoint *outEnd) {
    CGFloat dx = target.x - root.x, dy = target.y - root.y;
    CGFloat dist = hypot(dx, dy);
    CGFloat maxReach = (len1 + len2) * 0.992;
    CGFloat minReach = fabs(len1 - len2) + 1.2;
    if (dist < 1e-4) { dx = 1.0; dy = 0.0; dist = minReach; }
    CGFloat clampedDist = fmin(maxReach, fmax(minReach, dist));
    CGFloat ux = dx / dist, uy = dy / dist;
    CGPoint endPt = CGPointMake(root.x + ux * clampedDist, root.y + uy * clampedDist);
    if (outEnd) *outEnd = endPt;

    CGFloat cosA = (len1 * len1 + clampedDist * clampedDist - len2 * len2) / (2.0 * len1 * clampedDist);
    cosA = fmin(1.0, fmax(-1.0, cosA));
    CGFloat sinA = sqrt(fmax(0.0, 1.0 - cosA * cosA)) * bendDirSign;
    CGFloat ex = ux * cosA - uy * sinA, ey = ux * sinA + uy * cosA;
    return CGPointMake(root.x + ex * len1, root.y + ey * len1);
}

// True 3D HeadBone Projection (Yaw around Y, Pitch around X, Roll around Z)
static inline CGPoint FishProjectHead3D(FishHeadPose3D pose, float localX, float localY, float depthZ) {
    float cy = cosf(pose.yaw), sy = sinf(pose.yaw);
    float cp = cosf(pose.pitch), sp = sinf(pose.pitch);
    float cr = cosf(pose.roll), sr = sinf(pose.roll);

    float dy = localY - pose.skullCenterY;
    float x1 = localX * cy + depthZ * sy;
    float z1 = -localX * sy + depthZ * cy;
    float y2 = dy * cp - z1 * sp;
    float xp = x1;
    float yp = pose.skullCenterY + y2;

    float rx = xp * cr - yp * sr;
    float ry = xp * sr + yp * cr;
    return CGPointMake(pose.neckPivot.x + rx, pose.neckPivot.y + ry);
}

static inline CGPoint FishInverseHeadVector(FishHeadPose3D pose, CGPoint worldDelta) {
    float cr = cosf(-pose.roll), sr = sinf(-pose.roll);
    return CGPointMake(worldDelta.x * cr - worldDelta.y * sr, worldDelta.x * sr + worldDelta.y * cr);
}

static inline void FishDrawRigidHeadLayer3D(FishCanvas2D *canvas, const FishTex2D *tex,
                                            FishHeadPose3D pose,
                                            CGPoint localAnchorPos, CGSize size, CGPoint anchor,
                                            float depthZ, float localRotRad,
                                            float yawWidthCompress, float opacity, BOOL flipX) {
    if (!tex || opacity <= 0.004f) return;
    CGPoint worldPos = FishProjectHead3D(pose, (float)localAnchorPos.x, (float)localAnchorPos.y, depthZ);
    float wScale = 1.0f - yawWidthCompress * (1.0f - cosf(pose.yaw));
    CGSize projSize = CGSizeMake(size.width * wScale, size.height);
    FishDrawQuadSprite(canvas, tex, worldPos, projSize, anchor, pose.roll + localRotRad, opacity, flipX);
}

#pragma mark - Stateful Multi-Chain Hair Physics (Port of FishHairFollow.cs!)

static inline CGPoint FishConstrainSegmentDir(CGPoint candidateVec, CGPoint restVec, float maxSin, float minCos) {
    float rLen = hypotf((float)restVec.x, (float)restVec.y);
    float cLen = hypotf((float)candidateVec.x, (float)candidateVec.y);
    if (rLen < 1e-4f) return CGPointMake(0, -1);
    float rx = (float)restVec.x / rLen, ry = (float)restVec.y / rLen;
    if (cLen < 1e-4f) return CGPointMake(rx * rLen, ry * rLen);
    float cx = (float)candidateVec.x / cLen, cy = (float)candidateVec.y / cLen;
    float dot = rx * cx + ry * cy;
    if (dot >= minCos) return CGPointMake(cx * rLen, cy * rLen);
    // Clamp within cone (32 deg = cos 0.848, sin 0.530, exact FishHairFollow.ConstrainDirection!)
    float cross = rx * cy - ry * cx;
    float sign = cross >= 0.0f ? 1.0f : -1.0f;
    float nx = rx * minCos - ry * (maxSin * sign);
    float ny = rx * (maxSin * sign) + ry * minCos;
    return CGPointMake(nx * rLen, ny * rLen);
}

static inline CGPoint FishRearRestPoint(FishHeadPose3D h, int chain, int node) {
    float lx = (chain - 1) * 44.0f;
    float ly = 86.0f - node * 42.0f; // Spans crown (86) down to skirt hem (-82)!
    return FishProjectHead3D(h, lx, ly, -18.0f);
}

static inline CGPoint FishSideRestPoint(FishHeadPose3D h, int side, int node) {
    float lx = (side == 0 ? -43.0f : 43.0f);
    float ly = 62.0f - node * 16.5f;
    return FishProjectHead3D(h, lx, ly, 5.0f);
}

static inline FishHeadPose3D FishLerpHeadPose(FishHeadPose3D a, FishHeadPose3D b, float t) {
    FishHeadPose3D r;
    r.neckPivot = CGPointMake(a.neckPivot.x + (b.neckPivot.x - a.neckPivot.x) * t,
                              a.neckPivot.y + (b.neckPivot.y - a.neckPivot.y) * t);
    r.skullCenterY = a.skullCenterY;
    r.yaw = a.yaw + (b.yaw - a.yaw) * t;
    r.pitch = a.pitch + (b.pitch - a.pitch) * t;
    r.roll = a.roll + (b.roll - a.roll) * t;
    return r;
}

static inline void FishHairSimStep(FishHairSim2D *sim, double now, FishHeadPose3D head, float finTarget) {
    double elapsed = now - sim->prevTime;
    CGPoint rootJump = CGPointMake(head.neckPivot.x - sim->prevHead.neckPivot.x,
                                   head.neckPivot.y - sim->prevHead.neckPivot.y);
    BOOL reset = !sim->initialized || elapsed < 0.0 || elapsed > 0.20 || hypot(rootJump.x, rootJump.y) > 90.0;
    if (reset) {
        for (int c = 0; c < FISH_REAR_CHAINS; c++) {
            for (int n = 0; n < FISH_REAR_NODES; n++) {
                sim->rearPos[c][n] = FishRearRestPoint(head, c, n);
                sim->rearVel[c][n] = CGPointZero;
                sim->rearOff[c][n] = CGPointZero;
            }
        }
        for (int s = 0; s < FISH_SIDE_CHAINS; s++) {
            for (int n = 0; n < FISH_SIDE_NODES; n++) {
                sim->sidePos[s][n] = FishSideRestPoint(head, s, n);
                sim->sideVel[s][n] = CGPointZero;
                sim->sideOff[s][n] = CGPointZero;
            }
        }
        sim->bangTipPos = FishProjectHead3D(head, 0.0f, 34.0f, 9.0f);
        sim->bangTipVel = CGPointZero;
        sim->bangTipOff = CGPointZero;
        sim->ahogeAngle = 0.0f; sim->ahogeVel = 0.0f;
        sim->earFinAngle = finTarget; sim->earFinVel = 0.0f;
        sim->prevHead = head;
        sim->prevTime = now;
        sim->initialized = YES;
        return;
    }
    if (elapsed <= 1e-6) return;

    int steps = (int)ceil(elapsed / (1.0 / 120.0));
    if (steps < 1) steps = 1;
    if (steps > 24) steps = 24;
    float dt = (float)(elapsed / steps);

    for (int step = 1; step <= steps; step++) {
        float alpha = (float)step / (float)steps;
        FishHeadPose3D curH = FishLerpHeadPose(sim->prevHead, head, alpha);

        // 1. Rear 3x5 Chains (exact stiffness 70->22, drag 3.8->2.6, 32-deg cone + length lock!)
        for (int c = 0; c < FISH_REAR_CHAINS; c++) {
            sim->rearPos[c][0] = FishRearRestPoint(curH, c, 0);
            for (int i = 1; i < FISH_REAR_NODES; i++) {
                CGPoint target = FishRearRestPoint(curH, c, i);
                CGPoint parentTarget = FishRearRestPoint(curH, c, i - 1);
                CGPoint before = sim->rearPos[c][i];
                float u = (float)(i - 1) / (float)(FISH_REAR_NODES - 2);
                float stiffness = (70.0f * (1.0f - u) + 22.0f * u) * (1.0f + (c - 1) * 0.07f);
                float drag = expf(-(3.8f * (1.0f - u) + 2.6f * u) * dt);

                sim->rearVel[c][i].x = (sim->rearVel[c][i].x + (target.x - before.x) * stiffness * dt) * drag;
                sim->rearVel[c][i].y = (sim->rearVel[c][i].y + (target.y - before.y) * stiffness * dt) * drag;

                CGPoint cand = CGPointMake(before.x + sim->rearVel[c][i].x * dt,
                                           before.y + sim->rearVel[c][i].y * dt);
                CGPoint restDir = CGPointMake(target.x - parentTarget.x, target.y - parentTarget.y);
                CGPoint constrained = FishConstrainSegmentDir(CGPointMake(cand.x - sim->rearPos[c][i - 1].x,
                                                                          cand.y - sim->rearPos[c][i - 1].y),
                                                              restDir, 0.5299f, 0.8480f);
                CGPoint solved = CGPointMake(sim->rearPos[c][i - 1].x + constrained.x,
                                             sim->rearPos[c][i - 1].y + constrained.y);
                sim->rearPos[c][i] = solved;
                sim->rearVel[c][i] = CGPointMake((solved.x - before.x) / dt, (solved.y - before.y) / dt);
            }
        }

        // 2. Side-Lock 2x6 Chains (stiffness 65->20, drag 3.8->2.5 + cheek collision push-out!)
        CGPoint skullWorld = FishProjectHead3D(curH, 0.0f, 44.0f, 0.0f);
        for (int s = 0; s < FISH_SIDE_CHAINS; s++) {
            sim->sidePos[s][0] = FishSideRestPoint(curH, s, 0);
            for (int i = 1; i < FISH_SIDE_NODES; i++) {
                CGPoint target = FishSideRestPoint(curH, s, i);
                CGPoint parentTarget = FishSideRestPoint(curH, s, i - 1);
                CGPoint before = sim->sidePos[s][i];
                float u = (float)(i - 1) / (float)(FISH_SIDE_NODES - 2);
                float stiffness = 65.0f * (1.0f - u) + 20.0f * u;
                float drag = expf(-(3.8f * (1.0f - u) + 2.5f * u) * dt);

                sim->sideVel[s][i].x = (sim->sideVel[s][i].x + (target.x - before.x) * stiffness * dt) * drag;
                sim->sideVel[s][i].y = (sim->sideVel[s][i].y + (target.y - before.y) * stiffness * dt) * drag;

                CGPoint cand = CGPointMake(before.x + sim->sideVel[s][i].x * dt,
                                           before.y + sim->sideVel[s][i].y * dt);
                CGPoint restDir = CGPointMake(target.x - parentTarget.x, target.y - parentTarget.y);
                CGPoint constrained = FishConstrainSegmentDir(CGPointMake(cand.x - sim->sidePos[s][i - 1].x,
                                                                          cand.y - sim->sidePos[s][i - 1].y),
                                                              restDir, 0.50f, 0.866f);
                CGPoint solved = CGPointMake(sim->sidePos[s][i - 1].x + constrained.x,
                                             sim->sidePos[s][i - 1].y + constrained.y);
                // Keep side-locks outside inner cheek radius so they frame the face cleanly!
                if (i <= 2 && fabsf(curH.yaw) < 0.25f) {
                    float minCheekX = 36.0f;
                    float dxC = (float)(solved.x - skullWorld.x);
                    if (s == 0 && dxC > -minCheekX) solved.x = skullWorld.x - minCheekX;
                    if (s == 1 && dxC <  minCheekX) solved.x = skullWorld.x + minCheekX;
                }
                sim->sidePos[s][i] = solved;
                sim->sideVel[s][i] = CGPointMake((solved.x - before.x) / dt, (solved.y - before.y) / dt);
            }
        }

        // 3. Light underdamped Front Bangs Tip + Ahoge + Ear-Fins
        CGPoint bangGoal = FishProjectHead3D(curH, 0.0f, 34.0f, 9.0f);
        sim->bangTipVel.x = (sim->bangTipVel.x + (bangGoal.x - sim->bangTipPos.x) * 65.0f * dt) * expf(-4.2f * dt);
        sim->bangTipVel.y = (sim->bangTipVel.y + (bangGoal.y - sim->bangTipPos.y) * 65.0f * dt) * expf(-4.2f * dt);
        sim->bangTipPos.x += sim->bangTipVel.x * dt;
        sim->bangTipPos.y += sim->bangTipVel.y * dt;
    }

    // Coherent SynchronizeTransfer (exact FishHairFollow.cs lines 165-170: 88% shared + 12% local!)
    CGPoint rawOff[FISH_REAR_CHAINS][FISH_REAR_NODES];
    for (int c = 0; c < FISH_REAR_CHAINS; c++) {
        for (int i = 0; i < FISH_REAR_NODES; i++) {
            CGPoint restW = FishRearRestPoint(head, c, i);
            rawOff[c][i] = FishInverseHeadVector(head, CGPointMake(sim->rearPos[c][i].x - restW.x,
                                                                   sim->rearPos[c][i].y - restW.y));
        }
    }
    for (int i = 0; i < FISH_REAR_NODES; i++) {
        CGPoint coh = CGPointMake((rawOff[0][i].x + 2.0 * rawOff[1][i].x + rawOff[2][i].x) * 0.25,
                                  (rawOff[0][i].y + 2.0 * rawOff[1][i].y + rawOff[2][i].y) * 0.25);
        // Subtle ambient breathing micro-sway (~0.8 deg from FishMotion.cs line 317)
        coh.x += sin(now * 1.45 - i * 0.45) * (i * 0.65);
        for (int c = 0; c < FISH_REAR_CHAINS; c++) {
            sim->rearOff[c][i] = CGPointMake(coh.x * 0.86 + rawOff[c][i].x * 0.14,
                                             coh.y * 0.86 + rawOff[c][i].y * 0.14);
        }
    }

    for (int s = 0; s < FISH_SIDE_CHAINS; s++) {
        for (int i = 0; i < FISH_SIDE_NODES; i++) {
            CGPoint restW = FishSideRestPoint(head, s, i);
            CGPoint loc = FishInverseHeadVector(head, CGPointMake(sim->sidePos[s][i].x - restW.x,
                                                                  sim->sidePos[s][i].y - restW.y));
            loc.x += sin(now * 1.55 + s * 1.1 - i * 0.4) * (i * 0.35);
            sim->sideOff[s][i] = loc;
        }
    }

    CGPoint bangRest = FishProjectHead3D(head, 0.0f, 34.0f, 9.0f);
    sim->bangTipOff = FishInverseHeadVector(head, CGPointMake(sim->bangTipPos.x - bangRest.x,
                                                              sim->bangTipPos.y - bangRest.y));
    float bMag = hypotf((float)sim->bangTipOff.x, (float)sim->bangTipOff.y);
    if (bMag > 5.5f) {
        sim->bangTipOff.x *= 5.5f / bMag;
        sim->bangTipOff.y *= 5.5f / bMag;
    }

    float dtTotal = (float)elapsed;
    float headVelX = (float)((head.neckPivot.x - sim->prevHead.neckPivot.x) / elapsed);
    float headVelY = (float)((head.neckPivot.y - sim->prevHead.neckPivot.y) / elapsed);
    sim->ahogeVel += (-headVelX * 0.0055f - headVelY * 0.0038f + sinf((float)now * 2.9f) * 0.06f - 40.0f * sim->ahogeAngle - 4.4f * sim->ahogeVel) * dtTotal;
    sim->ahogeAngle = fmaxf(-0.42f, fminf(0.42f, sim->ahogeAngle + sim->ahogeVel * dtTotal));

    sim->earFinVel += (-headVelY * 0.0030f + (finTarget - sim->earFinAngle) * 34.0f - 5.4f * sim->earFinVel) * dtTotal;
    sim->earFinAngle = fmaxf(-0.30f, fminf(0.30f, sim->earFinAngle + sim->earFinVel * dtTotal));

    sim->prevHead = head;
    sim->prevTime = now;
}

// Draws Full-Length Back Hair Mesh driven by the 3x5 Stateful Hair Chains!
static inline void FishDrawSimulatedBackHair(FishCanvas2D *canvas, const FishTex2D *tex,
                                             FishHeadPose3D pose, const FishHairSim2D *sim,
                                             CGPoint localCrownPos, CGSize size, CGPoint anchor, float opacity) {
    if (!tex || opacity <= 0.004f) return;
    enum { COLS = 10, ROWS = 16 };
    FishVert2D verts[(ROWS + 1) * (COLS + 1)];

    CGPoint worldCrown = FishProjectHead3D(pose, (float)localCrownPos.x, (float)localCrownPos.y, -18.0f);
    float cr = cosf(pose.roll), sr = sinf(pose.roll);

    for (int r = 0; r <= ROWS; r++) {
        float v = (float)r / (float)ROWS;
        // Map v in [0.18..1.0] smoothly along the 5 simulation nodes!
        float chainCoord = v <= 0.18f ? 0.0f : ((v - 0.18f) / 0.82f) * (FISH_REAR_NODES - 1);
        int n0 = (int)floorf(chainCoord);
        if (n0 >= FISH_REAR_NODES - 1) n0 = FISH_REAR_NODES - 2;
        float nt = chainCoord - n0;
        float smoothNt = nt * nt * (3.0f - 2.0f * nt);

        float localY = (float)size.height * ((1.0f - v) - (float)anchor.y);
        // Relax upper roll gradually into gravity hang along lower shaft
        float hangW = v > 0.24f ? (v - 0.24f) / 0.76f : 0.0f;
        hangW *= hangW;
        float rowRoll = pose.roll * (1.0f - 0.72f * hangW);
        float rcr = cosf(rowRoll), rsr = sinf(rowRoll);

        for (int c = 0; c <= COLS; c++) {
            float u = (float)c / (float)COLS;
            float cFloat = u * 2.0f; // 0 = left chain, 1 = center chain, 2 = right chain
            int c0 = cFloat < 1.0f ? 0 : 1;
            float ct = cFloat - c0;
            if (c0 == 1 && ct > 1.0f) ct = 1.0f;

            CGPoint offA0 = sim->rearOff[c0][n0],     offA1 = sim->rearOff[c0][n0 + 1];
            CGPoint offB0 = sim->rearOff[c0 + 1][n0], offB1 = sim->rearOff[c0 + 1][n0 + 1];
            float oxA = (float)(offA0.x + (offA1.x - offA0.x) * smoothNt);
            float oyA = (float)(offA0.y + (offA1.y - offA0.y) * smoothNt);
            float oxB = (float)(offB0.x + (offB1.x - offB0.x) * smoothNt);
            float oyB = (float)(offB0.y + (offB1.y - offB0.y) * smoothNt);
            float ox = oxA + (oxB - oxA) * ct;
            float oy = oyA + (oyB - oyA) * ct;

            float localX = (float)size.width * (u - (float)anchor.x) + ox;
            float ly = localY + oy * 0.55f;

            FishVert2D *vt = &verts[r * (COLS + 1) + c];
            vt->x = (float)worldCrown.x + localX * rcr - ly * rsr;
            vt->y = (float)worldCrown.y + localX * rsr + ly * rcr;
            vt->u = u;
            vt->v = v;
        }
    }
    (void)cr; (void)sr;
    FishDrawMeshGrid(canvas, tex, verts, COLS, ROWS, opacity);
}

// Draws Independent Side-Lock Curl driven by the 6-Node Stateful Side Chain!
static inline void FishDrawSimulatedSideLock(FishCanvas2D *canvas, const FishTex2D *tex,
                                             FishHeadPose3D pose, const FishHairSim2D *sim, int sideIdx,
                                             CGPoint localTemplePos, CGSize size, CGPoint anchor,
                                             float depthZ, float opacity) {
    if (!tex || opacity <= 0.004f) return;
    enum { COLS = 4, ROWS = 10 };
    FishVert2D verts[(ROWS + 1) * (COLS + 1)];

    CGPoint rootWorld = FishProjectHead3D(pose, (float)localTemplePos.x, (float)localTemplePos.y, depthZ);
    for (int r = 0; r <= ROWS; r++) {
        float v = (float)r / (float)ROWS;
        float nodeF = v * (FISH_SIDE_NODES - 1);
        int n0 = (int)floorf(nodeF);
        if (n0 >= FISH_SIDE_NODES - 1) n0 = FISH_SIDE_NODES - 2;
        float nt = nodeF - n0;
        CGPoint o0 = sim->sideOff[sideIdx][n0], o1 = sim->sideOff[sideIdx][n0 + 1];
        float ox = (float)(o0.x + (o1.x - o0.x) * nt);
        float oy = (float)(o0.y + (o1.y - o0.y) * nt);

        float distDown = (float)size.height * (v - (float)anchor.y);
        float hangRoll = pose.roll * (1.0f - 0.65f * v);
        float cx = -sinf(hangRoll) * distDown + ox;
        float cy = -cosf(hangRoll) * distDown + oy * 0.45f;

        // Tangent normal for width
        float nextOx = (float)o1.x;
        float slopeAngle = hangRoll - atan2f(nextOx - (float)o0.x, (float)size.height / (FISH_SIDE_NODES - 1)) * 0.55f;
        float nx = cosf(slopeAngle), ny = -sinf(slopeAngle);

        for (int c = 0; c <= COLS; c++) {
            float u = (float)c / (float)COLS;
            float across = (u - (float)anchor.x) * (float)size.width;
            FishVert2D *vt = &verts[r * (COLS + 1) + c];
            vt->x = (float)rootWorld.x + cx + nx * across;
            vt->y = (float)rootWorld.y + cy + ny * across;
            vt->u = u;
            vt->v = v;
        }
    }
    FishDrawMeshGrid(canvas, tex, verts, COLS, ROWS, opacity);
}

// Draws Separate Front Hair Crown + Bangs with TRUE 3D Forward Pitch (Bow / Doze / Working Downstroke!):
// Upper crown stays solid (zero jelly!), while nodding forward (pitch > 0) rotates the crown dome
// forward so bangs sweep naturally down over the brow/eyes just like poses-comparison.png Column 3!
static inline void FishDrawFrontHairShell3D(FishCanvas2D *canvas, const FishTex2D *tex,
                                            FishHeadPose3D pose, CGPoint bangTipOff,
                                            CGPoint localCrownPos, CGSize size, CGPoint anchor,
                                            float depthZ, float opacity) {
    if (!tex || opacity <= 0.004f) return;
    enum { COLS = 8, ROWS = 8 };
    FishVert2D verts[(ROWS + 1) * (COLS + 1)];

    // Anchor crown top in 3D sphere coordinates so positive pitch keeps top crown high while sweeping bangs down!
    CGPoint worldOrigin = FishProjectHead3D(pose, (float)localCrownPos.x, (float)localCrownPos.y, depthZ);
    float cr = cosf(pose.roll), sr = sinf(pose.roll);
    float wScale = 1.0f - 0.06f * (1.0f - cosf(pose.yaw));
    float pitchStretch = 1.0f + 0.22f * sinf(fmaxf(0.0f, pose.pitch)); // Crown top rotates into view when bowing!

    for (int r = 0; r <= ROWS; r++) {
        float v = (float)r / (float)ROWS;
        float baseLy = (float)size.height * ((1.0f - v) - (float)anchor.y);
        // Expand downward from top crown (v=0) when bowing forward in 3D pitch!
        float topY = (float)size.height * (1.0f - (float)anchor.y);
        float ly = topY - (topY - baseLy) * pitchStretch;

        float tipW = v > 0.65f ? (v - 0.65f) / 0.35f : 0.0f;
        tipW *= tipW;

        for (int c = 0; c <= COLS; c++) {
            float u = (float)c / (float)COLS;
            float centerMask = fmaxf(0.0f, 1.0f - fabsf(u - 0.5f) * 1.5f);
            float lx = (float)size.width * (u - (float)anchor.x) * wScale + (float)bangTipOff.x * tipW * centerMask;
            float wy = ly + (float)bangTipOff.y * 0.35f * tipW * centerMask;

            FishVert2D *vt = &verts[r * (COLS + 1) + c];
            vt->x = (float)worldOrigin.x + lx * cr - wy * sr;
            vt->y = (float)worldOrigin.y + lx * sr + wy * cr;
            vt->u = u;
            vt->v = v;
        }
    }
    FishDrawMeshGrid(canvas, tex, verts, COLS, ROWS, opacity);
}

static inline void FishDrawTorsoSkirtMesh(FishCanvas2D *canvas, const FishTex2D *tex,
                                          CGPoint hipPivot, CGSize size, CGPoint anchor,
                                          float hipTilt, float chestBend, float chestPitchFwd, float bodyYawRad,
                                          float skirtFlare, float skirtRipplePhase,
                                          float surfaceDepthRatio, float opacity) {
    if (!tex || opacity <= 0.004f) return;
    enum { COLS = 10, ROWS = 10 };
    FishVert2D verts[(ROWS + 1) * (COLS + 1)];
    float yawCos = 1.0f - 0.16f * (1.0f - cosf(bodyYawRad));
    float yawShift = sinf(bodyYawRad) * (float)size.width * surfaceDepthRatio;
    // Forward chest bow/crank lean foreshortens upper torso vertically in 3D!
    float pitchCos = cosf(fminf(0.60f, fmaxf(0.0f, chestPitchFwd)));

    for (int r = 0; r <= ROWS; r++) {
        float v = (float)r / (float)ROWS;
        float up = 1.0f - v;
        float localY = (float)size.height * (up - (float)anchor.y) * (0.35f + 0.65f * pitchCos);

        float spineAngle = hipTilt + chestBend * (up * up);
        float cs = cosf(spineAngle), sn = sinf(spineAngle);

        float hemW = v > 0.45f ? (v - 0.45f) / 0.55f : 0.0f;
        hemW *= hemW;
        float widthScale = yawCos * (1.0f + (skirtFlare + 0.08f * sinf(fmaxf(0.0f, chestPitchFwd))) * hemW);

        for (int c = 0; c <= COLS; c++) {
            float u = (float)c / (float)COLS;
            float centeredU = u - 0.5f;
            float frontBulge = fmaxf(0.25f, 1.0f - 2.2f * centeredU * centeredU);
            float lx = (float)size.width * (u - (float)anchor.x) * widthScale + yawShift * frontBulge;
            float rippleY = sinf(u * 9.4f + skirtRipplePhase) * 1.6f * hemW * (0.35f + fabsf(skirtFlare) * 3.2f);
            float ly = localY + rippleY;

            FishVert2D *vt = &verts[r * (COLS + 1) + c];
            vt->x = (float)hipPivot.x + lx * cs - ly * sn;
            vt->y = (float)hipPivot.y + lx * sn + ly * cs;
            vt->u = u;
            vt->v = v;
        }
    }
    FishDrawMeshGrid(canvas, tex, verts, COLS, ROWS, opacity);
}

#pragma mark - Continuous 60fps Anime Facial BlendShape Renderer (Clipped Iris + Smooth Eyelid/Smile/Mouth!)

static inline void FishDrawAnimeFaceBlendShapes(FishCanvas2D *canvas,
                                                const FishTex2D *irisLeftTex,
                                                const FishTex2D *irisRightTex,
                                                FishHeadPose3D pose,
                                                CGPoint faceLocalPos,
                                                CGSize faceSize,
                                                FishFaceBlend2D blend) {
    // Wrap canvas->rgba directly in a CoreGraphics sRGB context (flipped so bottom-up scene points match!)
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(canvas->rgba, canvas->width, canvas->height, 8, canvas->width * 4,
                                             cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextScaleCTM(ctx, canvas->scale, canvas->scale);

    // Project front-of-face center at z = +6.5pt (so facial features shift in 3D Yaw & Pitch across v5_face_blank!)
    CGPoint faceFront = FishProjectHead3D(pose, (float)faceLocalPos.x, (float)faceLocalPos.y - 4.0f, 6.5f);
    float pitchForeshorten = cosf(fminf(0.55f, fabsf(pose.pitch) * 0.85f));

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, faceFront.x, faceFront.y);
    CGContextRotateCTM(ctx, pose.roll);

    // 1. LEFT & RIGHT PARAMETERIZED ANIME EYES
    float closeW = fminf(1.0f, fmaxf(0.0f, blend.eyeClose));
    float smileW = fminf(1.0f, fmaxf(0.0f, blend.eyeSmile));
    // Combined closure (exact FishCompanion.cs line 197: Close * (1 - Smile))
    float effClose = closeW * (1.0f - smileW);
    float totalShut = fminf(1.0f, smileW + effClose);

    for (int side = 0; side < 2; side++) {
        float sign = (side == 0) ? -1.0f : 1.0f; // -1 = viewer-left eye, +1 = viewer-right eye
        // Foreshorten the far eye when head turns in 3D Yaw!
        float farFactor = (pose.yaw * sign > 0.0f) ? (1.0f - 0.24f * sinf(fabsf(pose.yaw))) : (1.0f + 0.04f * sinf(fabsf(pose.yaw)));
        float ex = sign * 21.5f * cosf(pose.yaw * 0.48f);
        float ey = -4.2f * pitchForeshorten;
        float ew = 13.5f * farFactor;        // half-width of eye
        float eh = 13.6f * pitchForeshorten; // half-height of open eye

        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, ex, ey);

        if (totalShut < 0.88f) {
            float uPeak = eh * (1.0f - 1.50f * effClose - 0.22f * smileW);
            float lPeak = -eh * 0.88f * (1.0f - smileW) + (uPeak - 2.2f) * smileW;
            float cornerY = -eh * 0.14f * (1.0f - smileW) + eh * 0.05f * smileW - eh * 0.35f * effClose;

            CGMutablePathRef aperture = CGPathCreateMutable();
            CGPathMoveToPoint(aperture, NULL, -ew, cornerY);
            CGPathAddCurveToPoint(aperture, NULL, -ew * 0.55f, uPeak + eh * 0.22f, ew * 0.55f, uPeak + eh * 0.22f, ew, cornerY);
            CGPathAddCurveToPoint(aperture, NULL, ew * 0.55f, lPeak - eh * 0.12f * (1.0f - smileW), -ew * 0.55f, lPeak - eh * 0.12f * (1.0f - smileW), -ew, cornerY);
            CGPathCloseSubpath(aperture);

            // Clip sclera & iris cleanly inside the live eyelid aperture!
            CGContextSaveGState(ctx);
            CGContextAddPath(ctx, aperture);
            CGContextClip(ctx);

            CGContextSetRGBFillColor(ctx, 0.99, 0.995, 1.0, 1.0);
            CGContextFillRect(ctx, CGRectMake(-ew - 4, -eh - 4, ew * 2 + 8, eh * 2 + 8));
            CGContextSetRGBFillColor(ctx, 0.78, 0.83, 0.93, 0.50);
            CGContextFillRect(ctx, CGRectMake(-ew - 4, uPeak - 4.0f, ew * 2 + 8, 9.0f));

            // Crisp multi-layer cel anime iris (deep navy top -> royal blue mid -> glowing aqua crescent + upper-left catchlights!)
            float iw = 21.0f * farFactor * blend.pupilScale;
            float ih = 25.5f * pitchForeshorten * blend.pupilScale;
            float gx = blend.gazeX * 3.6f * farFactor;
            float gy = blend.gazeY * 2.0f - 0.6f;

            CGRect irisRect = CGRectMake(gx - iw * 0.5f, gy - ih * 0.5f, iw, ih);
            CGContextSaveGState(ctx);
            CGContextAddEllipseInRect(ctx, irisRect);
            CGContextClip(ctx);

            // Base royal cobalt iris fill
            CGContextSetRGBFillColor(ctx, 0.15, 0.30, 0.62, 1.0);
            CGContextFillRect(ctx, irisRect);
            // Deep navy upper dome
            CGContextSetRGBFillColor(ctx, 0.08, 0.14, 0.34, 1.0);
            CGContextFillEllipseInRect(ctx, CGRectMake(gx - iw * 0.60f, gy + ih * 0.02f, iw * 1.20f, ih * 0.65f));
            // Glowing sky-aqua lower crescent (matching CharacterArt.png!)
            CGContextSetRGBFillColor(ctx, 0.44, 0.84, 0.98, 1.0);
            CGContextFillEllipseInRect(ctx, CGRectMake(gx - iw * 0.44f, gy - ih * 0.48f, iw * 0.88f, ih * 0.56f));
            CGContextSetRGBFillColor(ctx, 0.72, 0.96, 1.0, 0.90);
            CGContextFillEllipseInRect(ctx, CGRectMake(gx - iw * 0.28f, gy - ih * 0.44f, iw * 0.56f, ih * 0.26f));
            // Center dark pupil oval
            CGContextSetRGBFillColor(ctx, 0.07, 0.12, 0.28, 0.95);
            CGContextFillEllipseInRect(ctx, CGRectMake(gx - iw * 0.20f, gy - ih * 0.14f, iw * 0.40f, ih * 0.42f));
            CGContextRestoreGState(ctx);

            // Crisp dark iris rim
            CGContextSetRGBStrokeColor(ctx, 0.08, 0.13, 0.28, 0.92);
            CGContextSetLineWidth(ctx, 1.3);
            CGContextStrokeEllipseInRect(ctx, irisRect);

            // Big sparkling upper-left white catchlight + secondary lower-right star dot!
            CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.98);
            CGContextFillEllipseInRect(ctx, CGRectMake(gx - iw * 0.30f, gy + ih * 0.10f, iw * 0.28f, ih * 0.23f));
            CGContextFillEllipseInRect(ctx, CGRectMake(gx + iw * 0.14f, gy - ih * 0.24f, iw * 0.13f, ih * 0.11f));

            CGContextRestoreGState(ctx);
            (void)irisLeftTex; (void)irisRightTex;

            // Crisp lower eye rim (fades into smile arch)
            CGContextSetRGBStrokeColor(ctx, 0.34, 0.21, 0.22, 0.65 * (1.0f - smileW));
            CGContextSetLineWidth(ctx, 1.35);
            CGContextSetLineCap(ctx, kCGLineCapRound);
            CGContextMoveToPoint(ctx, -ew * 0.62f, lPeak + 1.2f);
            CGContextAddQuadCurveToPoint(ctx, 0.0f, lPeak - 1.4f, ew * 0.62f, lPeak + 1.2f);
            CGContextStrokePath(ctx);

            // Bold glossy dark-espresso upper eyelash arch + cute outer wing!
            CGMutablePathRef lash = CGPathCreateMutable();
            float outerX = sign * ew;
            float innerX = -sign * ew;
            CGPathMoveToPoint(lash, NULL, innerX, cornerY - 0.5f);
            CGPathAddCurveToPoint(lash, NULL, innerX * 0.45f, uPeak + 3.2f, outerX * 0.55f, uPeak + 3.6f, outerX + sign * 2.4f, cornerY + 1.2f);
            // Outer wing flick + upper thickness return
            CGPathAddLineToPoint(lash, NULL, outerX + sign * 3.6f, cornerY + 3.4f);
            CGPathAddCurveToPoint(lash, NULL, outerX * 0.55f, uPeak + 6.4f, innerX * 0.45f, uPeak + 5.2f, innerX, cornerY + 1.4f);
            CGPathCloseSubpath(lash);

            CGContextAddPath(ctx, lash);
            CGContextSetRGBFillColor(ctx, 0.16, 0.09, 0.11, 1.0);
            CGContextFillPath(ctx);
            CGPathRelease(lash);
            CGPathRelease(aperture);

            // Delicate double-eyelid crease line above open eye
            if (totalShut < 0.45f) {
                CGContextSetRGBStrokeColor(ctx, 0.52, 0.35, 0.32, 0.55 * (1.0f - totalShut * 2.0f));
                CGContextSetLineWidth(ctx, 1.2);
                CGContextMoveToPoint(ctx, -ew * 0.45f, uPeak + 6.2f);
                CGContextAddQuadCurveToPoint(ctx, 0.0f, uPeak + 8.0f, ew * 0.45f, uPeak + 6.2f);
                CGContextStrokePath(ctx);
            }
        } else {
            // Fully closed or full ^ ^ happy squint arch!
            // smileW >= 0.5 -> upward happy ^ ^ arch; smileW < 0.5 -> downward peaceful sleeping/bowing curve!
            float archDir = smileW * 2.0f - 1.0f; // +1 = happy ^ ^, -1 = peaceful closed blink/doze
            float baseY = archDir > 0.0f ? (-1.5f) : (-3.0f);
            float ctrlY = baseY + archDir * 8.5f * pitchForeshorten;
            CGContextSetRGBStrokeColor(ctx, 0.16, 0.09, 0.11, 1.0);
            CGContextSetLineWidth(ctx, 3.4);
            CGContextSetLineCap(ctx, kCGLineCapRound);
            CGContextMoveToPoint(ctx, -ew * 0.95f, baseY - archDir * 1.2f);
            CGContextAddQuadCurveToPoint(ctx, 0.0f, ctrlY, ew * 0.95f, baseY - archDir * 1.2f);
            CGContextStrokePath(ctx);
            // Cute tiny outer lash flick on closed/squint eye
            CGContextSetLineWidth(ctx, 2.2);
            CGContextMoveToPoint(ctx, sign * ew * 0.88f, baseY - archDir * 0.8f);
            CGContextAddLineToPoint(ctx, sign * (ew * 1.12f), baseY + 1.5f);
            CGContextStrokePath(ctx);
        }

        // 2. PARAMETERIZED EYEBROWS (visible delicately under/between parted bangs!)
        {
            float by = eh + 8.5f * pitchForeshorten + blend.browRaise * 3.0f - blend.browFurrow * 2.8f;
            float innerY = by - blend.browFurrow * 5.2f + blend.browRaise * 1.0f;
            float outerY = by + blend.browFurrow * 2.8f - blend.browRaise * 1.2f;
            float midY = (innerY + outerY) * 0.5f + (1.0f - blend.browFurrow) * 2.4f;
            float innerX = -sign * ew * 0.58f;
            float outerX =  sign * ew * 0.72f;
            CGContextSetRGBStrokeColor(ctx, 0.17, 0.11, 0.14, 0.92);
            CGContextSetLineWidth(ctx, 2.1);
            CGContextSetLineCap(ctx, kCGLineCapRound);
            CGContextMoveToPoint(ctx, innerX, innerY);
            CGContextAddQuadCurveToPoint(ctx, (innerX + outerX) * 0.5f, midY, outerX, outerY);
            CGContextStrokePath(ctx);
        }

        CGContextRestoreGState(ctx);
    }

    // 3. CONTINUOUS PARAMETERIZED KAWAII MOUTH (Dainty Smile / Sleepy 'o' / Cute Cat-Arch :D + Fang!)
    {
        float my = -20.5f * pitchForeshorten;
        float mx = sinf(pose.yaw) * 2.0f;
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, mx, my);

        if (blend.mouthO > 0.45f && blend.mouthOpen < 0.35f) {
            float rX = 2.4f + blend.mouthO * 1.1f;
            float rY = (2.6f + blend.mouthO * 1.4f) * pitchForeshorten;
            CGRect oRect = CGRectMake(-rX, -rY, rX * 2.0f, rY * 2.0f);
            CGContextSetRGBFillColor(ctx, 0.88, 0.46, 0.48, 1.0);
            CGContextFillEllipseInRect(ctx, oRect);
            CGContextSetRGBStrokeColor(ctx, 0.24, 0.12, 0.13, 1.0);
            CGContextSetLineWidth(ctx, 1.55);
            CGContextStrokeEllipseInRect(ctx, oRect);
        } else if (blend.mouthOpen < 0.12f) {
            // Dainty cute curved chibi smile!
            float mw = 4.0f + fabsf(blend.mouthSmile) * 1.3f;
            float curve = fmaxf(0.30f, blend.mouthSmile) * 3.2f;
            CGContextSetRGBStrokeColor(ctx, 0.24, 0.12, 0.13, 0.94);
            CGContextSetLineWidth(ctx, 1.80);
            CGContextSetLineCap(ctx, kCGLineCapRound);
            CGContextMoveToPoint(ctx, -mw, curve * 0.45f);
            CGContextAddQuadCurveToPoint(ctx, 0.0f, -curve * 0.75f, mw, curve * 0.45f);
            CGContextStrokePath(ctx);
        } else {
            // Compact rounded kawaii open mouth (:D / >:O with cute upper cat-lip arch!)
            float openAmt = blend.mouthOpen;
            float mw = 5.0f + openAmt * 3.2f;
            float mh = (3.5f + openAmt * 8.8f) * pitchForeshorten;
            float smileLift = blend.mouthSmile * 1.6f;

            CGMutablePathRef mp = CGPathCreateMutable();
            CGPathMoveToPoint(mp, NULL, -mw, smileLift + 1.0f);
            // Cute cat-lip w-curve on upper lip!
            CGPathAddQuadCurveToPoint(mp, NULL, -mw * 0.45f, smileLift - 0.4f, 0.0f, smileLift + 1.2f);
            CGPathAddQuadCurveToPoint(mp, NULL,  mw * 0.45f, smileLift - 0.4f, mw,   smileLift + 1.0f);
            if (blend.mouthSmile >= -0.15f) {
                CGPathAddCurveToPoint(mp, NULL, mw * 0.92f, -mh, -mw * 0.92f, -mh, -mw, smileLift + 1.0f);
            } else {
                CGPathAddCurveToPoint(mp, NULL, mw * 1.08f, -mh, -mw * 1.08f, -mh, -mw, smileLift + 1.0f);
            }
            CGPathCloseSubpath(mp);

            CGContextSaveGState(ctx);
            CGContextAddPath(ctx, mp);
            CGContextClip(ctx);
            CGContextSetRGBFillColor(ctx, 0.72, 0.28, 0.32, 1.0);
            CGContextFillRect(ctx, CGRectMake(-mw - 4, -mh - 4, mw * 2 + 8, mh + 12));
            CGContextSetRGBFillColor(ctx, 0.96, 0.56, 0.58, 1.0);
            CGContextFillEllipseInRect(ctx, CGRectMake(-mw * 0.85f, -mh - 1.5f, mw * 1.7f, mh * 0.88f));

            if (blend.showFang > 0.25f && openAmt > 0.28f) {
                CGMutablePathRef fang = CGPathCreateMutable();
                float fx = mw * 0.46f, fy = smileLift + 0.5f;
                CGPathMoveToPoint(fang, NULL, fx - 1.9f, fy + 1.0f);
                CGPathAddLineToPoint(fang, NULL, fx + 0.3f, fy - 3.2f * blend.showFang);
                CGPathAddLineToPoint(fang, NULL, fx + 2.0f, fy + 0.8f);
                CGPathCloseSubpath(fang);
                CGContextAddPath(ctx, fang);
                CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
                CGContextSetRGBStrokeColor(ctx, 0.24, 0.12, 0.13, 0.9);
                CGContextSetLineWidth(ctx, 0.95);
                CGContextDrawPath(ctx, kCGPathFillStroke);
                CGPathRelease(fang);
            }
            CGContextRestoreGState(ctx);

            CGContextAddPath(ctx, mp);
            CGContextSetRGBStrokeColor(ctx, 0.24, 0.12, 0.13, 0.96);
            CGContextSetLineWidth(ctx, 1.70);
            CGContextSetLineJoin(ctx, kCGLineJoinRound);
            CGContextStrokePath(ctx);
            CGPathRelease(mp);
        }
        CGContextRestoreGState(ctx);
    }

    CGContextRestoreGState(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
}
