// V6 CoFish Native Companion Stage — MiniMax H3 Whole-Character FLF2V Sequence Player
// + Real-Time Socket-Clipped Idle Mouse Gaze & Blink + Native 3-3-2-1 Workstation Overlay!
//
// Eliminates all multi-layer 2D cutout seams by playing coherent chroma-keyed/despilled
// MiniMax H3 video sequences (LZ4-cached in RAM via Apple libcompression), while retaining:
// - 60fps real-time mouse gaze tracking & natural blinks on the resting idle illustration
// - Seamless idle <-> 35° two-hand generator cranking transitions (`turn_to_work` + `working_loop`)
// - Live 0..5 charging battery meter, electric arcs, sagging power cords, boiling 3-3-2-1
//   Codex task rice cookers, and FishRiceBurst lid-toss completion rice bowls!

#import <CommonCrypto/CommonDigest.h>
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/ImageIO.h>
#include <compression.h>
#import "FishSkinnedMesh2D.h"
#import "FishPseudo3DRig.h"
#import "FishFaceStudy.h"
#import "FishWorkStation2D.h"

typedef NS_ENUM(NSInteger, FishPuppetGesture) {
    FishPuppetGestureNone = 0,
    FishPuppetGestureWave = 1,
    FishPuppetGestureBow = 2,
    FishPuppetGestureDoze = 3,
    FishPuppetGestureStep = 4,
    FishPuppetGestureCheer = 5
};

// The action footage starts on the painted three-quarter resting pose.
static const CGFloat FishWorkHomeEnd = 0.17;
static const CGFloat FishWorkHandoffEnd = 0.22;

@interface FishPotActor : NSObject
@property(nonatomic) NSInteger slot;
@property(nonatomic) NSInteger style;
@property(nonatomic) BOOL isRiceBowl;
@property(nonatomic, copy) NSString *taskID;
@property(nonatomic, copy) NSString *chatID;
@property(nonatomic) CGPoint position;
@property(nonatomic) CGFloat zOrder;
@property(nonatomic) CGFloat cableSeed;
@property(nonatomic) double spawnTime;
@property(nonatomic) double popTime;
@property(nonatomic) BOOL animateBurst;
@property(nonatomic) BOOL dropping;
@property(nonatomic) CGPoint dropFrom;
@property(nonatomic) CGPoint dropTarget;
@property(nonatomic) double dropStart;
@property(nonatomic) double dropDuration;
@property(nonatomic) CGFloat dropAccel;
@end
@implementation FishPotActor
@end

// Tight-cropped LZ4-compressed premultiplied RGBA frame inside the 624x832 (2x Retina) stage
@interface FishH3CompressedFrame : NSObject
@property(nonatomic) int ox;
@property(nonatomic) int oy;
@property(nonatomic) int w;
@property(nonatomic) int h;
@property(nonatomic, strong) NSData *lz4Data;
@end
@implementation FishH3CompressedFrame
@end

@interface FishH3ClipSequence : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic) double fps;
@property(nonatomic, strong) NSArray<FishH3CompressedFrame *> *frames;
@property(nonatomic, strong) NSData *turnMotion;
@end
@implementation FishH3ClipSequence
@end

@interface FishPuppetView : NSView
@property(nonatomic, copy) NSString *stateName;
@property(nonatomic) FishPuppetGesture activeGesture;
@property(nonatomic) BOOL randomActions;
@property(nonatomic) BOOL isDragging;
@property(nonatomic) CGPoint normalizedPointer;
@property(nonatomic) NSInteger manualJobCount;
@property(nonatomic) BOOL hasCodexSnapshot;
@property(nonatomic, readonly) NSUInteger cookerCount;

- (instancetype)initWithFrame:(NSRect)frame resourceDirectory:(NSString *)resourceDir;
- (void)playGesture:(FishPuppetGesture)gesture atTime:(double)now;
- (void)triggerClickAtTime:(double)now;
- (void)syncActiveTasks:(NSArray<NSDictionary *> *)activeTasks
         completedTasks:(NSArray<NSDictionary *> *)completedTasks
                 atTime:(double)now;
- (void)completeManualCookers:(NSInteger)count atTime:(double)now;
- (void)setSimulatedDragVelocity:(CGPoint)vel;
- (void)stepSimulationAtTime:(double)now dt:(double)dt;
- (void)renderIntoContext:(CGContextRef)ctx bounds:(CGRect)bounds;
- (NSString *)hitCookerTaskIDAtPoint:(CGPoint)pt;
- (BOOL)hitsOpaqueElementAtPoint:(CGPoint)pt;
@end

static inline CGFloat FishClamp01(CGFloat v) { return v < 0 ? 0 : (v > 1 ? 1 : v); }
static inline CGFloat FishClampSym(CGFloat v, CGFloat m) { return v < -m ? -m : (v > m ? m : v); }
static inline CGFloat FishSmooth01(CGFloat t) { t = FishClamp01(t); return t * t * (3.0 - 2.0 * t); }

static const int kH3StageW = 624; // 312pt @ 2x
static const int kH3StageH = 832; // 416pt @ 2x
static const double kH3StageScale = 0.88;
static const double kH3StageOffX = 0.0;
static const double kH3StageOffY = 12.8;

typedef struct {
    char magic[4];
    uint8_t videoHash[CC_SHA256_DIGEST_LENGTH];
    uint16_t width, height, step, frames;
} FishH3MotionHeader;

static NSData *FishH3LoadTurnMotion(NSString *videoPath, NSUInteger frames) {
    NSString *path = [videoPath.stringByDeletingPathExtension stringByAppendingPathExtension:@"motion"];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length < sizeof(FishH3MotionHeader)) return nil;
    const FishH3MotionHeader *header = data.bytes;
    if (memcmp(header->magic, "CFM1", 4) || header->width != kH3StageW || header->height != kH3StageH ||
        header->step != 16 || header->frames != frames || frames < 2) return nil;
    size_t vertices = (1 + header->width / header->step) * (1 + header->height / header->step);
    if (data.length != sizeof(*header) + (frames - 1) * 2 * vertices * 2 * sizeof(int16_t)) return nil;
    NSData *source = [NSData dataWithContentsOfFile:videoPath];
    if (!source || source.length > UINT32_MAX) return nil;
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(source.bytes, (CC_LONG)source.length, digest);
    return memcmp(digest, header->videoHash, sizeof(digest)) == 0 ? data : nil;
}

static void FishH3DrawTurnCel(FishCanvas2D *canvas, FishH3CompressedFrame *frame, uint8_t *pixels,
                              NSData *motion, int interval, BOOL fromNext, float fraction, float lift) {
    const FishH3MotionHeader *header = motion.bytes;
    FishTurnGrid grid = {0, 0, header->step, 1 + header->width / header->step, 1 + header->height / header->step};
    const int16_t *flow = (const int16_t *)(header + 1) + (interval * 2 + fromNext) * grid.cols * grid.rows * 2;
    FishTex2D texture = {frame.w, frame.h, pixels};
    int cols = (frame.w + grid.step - 1) / grid.step, rows = (frame.h + grid.step - 1) / grid.step;
    FishV15ProjVert2D strip[2 * (cols + 1)];
    FishV15ProjVert2D *row = strip + cols + 1;
    for (int r = 0; r <= rows; r++) {
        int y = MIN(r * grid.step, (int)frame.h);
        for (int c = 0; c <= cols; c++) {
            int x = MIN(c * grid.step, (int)frame.w);
            float sx = frame.ox + x, sy = frame.oy + y;
            FishTurnOffset off = FishSampleTurnGrid(flow, grid, sx, sy);
            row[c] = (FishV15ProjVert2D){(sx + fraction * off.x) / canvas->scale,
                (canvas->height - sy - fraction * off.y) / canvas->scale + lift,
                (x - .5f) / MAX(1, frame.w - 1), (y - .5f) / MAX(1, frame.h - 1), 1};
        }
        if (r) FishV15DrawMeshGrid2D(canvas, &texture, strip, cols, 1);
        memcpy(strip, row, (cols + 1) * sizeof(*row));
    }
}

static inline float FishH3SrgbToLinear(float c) {
    return (c <= 0.04045f) ? (c / 12.92f) : powf((c + 0.055f) / 1.055f, 2.4f);
}
static inline float FishH3LinearToSrgb(float l) {
    l = fmaxf(0.0f, fminf(1.0f, l));
    return (l <= 0.0031308f) ? (l * 12.92f) : (1.055f * powf(l, 1.0f / 2.4f) - 0.055f);
}

// Studio-grade BFS Chroma-Key + Cobalt/Teal Edge Unmixing + Linear-Light Green Despill!
// Converts decoded straight-RGBA video frame to premultiplied RGBA in-place.
static void FishH3ChromaKeyAndDespill(uint8_t *rgba, int w, int h, BOOL softRightEntrance) {
    int patch = MIN(14, MIN(w, h) / 8);
    double sr = 0, sg = 0, sb = 0;
    int cnt = 0;
    int xs[2] = {2, MAX(2, w - patch - 2)};
    int ys[2] = {2, MAX(2, h - patch - 2)};
    for (int cy = 0; cy < 2; cy++) {
        for (int cx = 0; cx < 2; cx++) {
            for (int y = ys[cy]; y < ys[cy] + patch && y < h; y++) {
                for (int x = xs[cx]; x < xs[cx] + patch && x < w; x++) {
                    const uint8_t *p = rgba + ((size_t)y * w + x) * 4;
                    if ((int)p[1] > (int)p[0] + 45 && (int)p[1] > (int)p[2] + 45) {
                        sr += p[0]; sg += p[1]; sb += p[2]; cnt++;
                    }
                }
            }
        }
    }
    float bgR = cnt > 0 ? (float)(sr / cnt / 255.0) : 0.0f;
    float bgG = cnt > 0 ? (float)(sg / cnt / 255.0) : 1.0f;
    float bgB = cnt > 0 ? (float)(sb / cnt / 255.0) : 0.0f;

    size_t n = (size_t)w * (size_t)h;
    float *greenness = (float *)malloc(n * sizeof(float));
    uint8_t *bgMask = (uint8_t *)calloc(n, 1);

    for (size_t i = 0; i < n; i++) {
        float r = rgba[i*4+0]/255.0f, g = rgba[i*4+1]/255.0f, b = rgba[i*4+2]/255.0f;
        float tealExcess = g - (0.64f * b + 0.36f * r);
        float classicExcess = g - fmaxf(r, b);
        float distBg = sqrtf((r - bgR)*(r - bgR)*1.2f + (g - bgG)*(g - bgG)*0.7f + (b - bgB)*(b - bgB)*1.2f);
        float score = fmaxf(fmaxf(0.0f, classicExcess - 0.08f) / fmaxf(0.22f, bgG - fmaxf(bgR, bgB) - 0.08f),
                            fmaxf(0.0f, tealExcess - 0.14f) / 0.65f);
        greenness[i] = fmaxf(score * 0.90f, 1.0f - fminf(1.0f, distBg / 0.54f));
    }

    uint32_t *q = (uint32_t *)malloc(n * sizeof(uint32_t));
    size_t qh = 0, qt = 0;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t idx = (size_t)y * w + x;
            BOOL border = (x == 0 || x == w - 1 || y == 0 || y == h - 1);
            float r = rgba[idx*4+0]/255.0f, g = rgba[idx*4+1]/255.0f, b = rgba[idx*4+2]/255.0f;
            if ((border && greenness[idx] > 0.30f) || (g > 0.56f && (g - fmaxf(r, b)) > 0.34f)) {
                bgMask[idx] = 1; q[qt++] = (uint32_t)idx;
            }
        }
    }
    while (qh < qt) {
        uint32_t cur = q[qh++];
        int cx = (int)(cur % (uint32_t)w), cy = (int)(cur / (uint32_t)w);
        const int dx[4] = {-1, 1, 0, 0}, dy[4] = {0, 0, -1, 1};
        for (int k = 0; k < 4; k++) {
            int nx = cx + dx[k], ny = cy + dy[k];
            if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;
            size_t ni = (size_t)ny * w + nx;
            if (!bgMask[ni] && greenness[ni] > 0.40f) { bgMask[ni] = 1; q[qt++] = (uint32_t)ni; }
        }
    }
    free(q);

    uint8_t *nearBg = (uint8_t *)calloc(n, 1);
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t idx = (size_t)y * w + x;
            if (bgMask[idx]) { nearBg[idx] = 2; continue; }
            for (int dy = -4; dy <= 4 && !nearBg[idx]; dy++) {
                int ny = y + dy; if (ny < 0 || ny >= h) continue;
                for (int dx = -4; dx <= 4; dx++) {
                    int nx = x + dx; if (nx < 0 || nx >= w) continue;
                    if (bgMask[(size_t)ny * w + nx]) { nearBg[idx] = 1; break; }
                }
            }
        }
    }

    // Check if an entering object touches the right frame edge (used for turn_to_work smooth entrance)
    BOOL touchesRightEdge = NO;
    if (softRightEntrance) {
        int nonGreenRight = 0;
        for (int y = 0; y < h; y++) if (!bgMask[(size_t)y * w + (w - 1)]) nonGreenRight++;
        touchesRightEdge = (nonGreenRight > 8);
    }

    for (size_t i = 0; i < n; i++) {
        if (bgMask[i] && greenness[i] >= 0.70f) {
            rgba[i*4+0] = rgba[i*4+1] = rgba[i*4+2] = rgba[i*4+3] = 0;
            continue;
        }
        float r = rgba[i*4+0]/255.0f, g = rgba[i*4+1]/255.0f, b = rgba[i*4+2]/255.0f, a = 1.0f;
        if (nearBg[i]) {
            float gExc = fmaxf(g - fmaxf(r, b), (g - (0.64f * b + 0.36f * r)) * 0.85f);
            float bgExc = fmaxf(0.25f, bgG - fmaxf(bgR, bgB));
            float bgFrac = fmaxf(0.0f, fminf(1.0f, (gExc - 0.025f) / (bgExc * 0.88f)));
            a = bgMask[i] ? (fmaxf(0.0f, fminf(1.0f, (0.70f - greenness[i]) / 0.30f)) * (1.0f - bgFrac))
                          : (1.0f - bgFrac * 0.94f);
            if (a < 0.05f) { rgba[i*4+0]=rgba[i*4+1]=rgba[i*4+2]=rgba[i*4+3]=0; continue; }
            if (a < 0.99f) {
                float invA = 1.0f / fmaxf(0.14f, a);
                r = fmaxf(0.0f, fminf(1.0f, (r - (1.0f - a) * bgR) * invA));
                g = fmaxf(0.0f, fminf(1.0f, (g - (1.0f - a) * bgG) * invA));
                b = fmaxf(0.0f, fminf(1.0f, (b - (1.0f - a) * bgB) * invA));
            }
            float rl = FishH3SrgbToLinear(r), gl = FishH3SrgbToLinear(g), bl = FishH3SrgbToLinear(b);
            float cap = fmaxf(rl, bl * 0.82f + rl * 0.18f);
            if (gl > cap) {
                float sp = gl - cap; gl = cap;
                rl = fminf(1.0f, rl + sp * 0.15f); bl = fminf(1.0f, bl + sp * 0.30f);
            }
            r = FishH3LinearToSrgb(rl); g = FishH3LinearToSrgb(gl); b = FishH3LinearToSrgb(bl);
        }

        if (touchesRightEdge) {
            int x = (int)(i % (size_t)w);
            if (x > w - 24) {
                float edgeFade = fmaxf(0.0f, (float)(w - 1 - x) / 23.0f);
                a *= edgeFade;
            }
        }

        rgba[i*4+0] = (uint8_t)lrintf(r * a * 255.0f);
        rgba[i*4+1] = (uint8_t)lrintf(g * a * 255.0f);
        rgba[i*4+2] = (uint8_t)lrintf(b * a * 255.0f);
        rgba[i*4+3] = (uint8_t)lrintf(a * 255.0f);
    }

    // 1-pass isolated-speckle cleanup
    uint8_t *ac = (uint8_t *)malloc(n);
    for (size_t i = 0; i < n; i++) ac[i] = rgba[i*4+3];
    for (int y = 1; y < h - 1; y++) {
        for (int x = 1; x < w - 1; x++) {
            size_t idx = (size_t)y * w + x;
            if (!ac[idx]) continue;
            int nbr = 0;
            for (int dy = -1; dy <= 1; dy++)
                for (int dx = -1; dx <= 1; dx++)
                    if ((dx || dy) && ac[(size_t)(y+dy)*w + (x+dx)] > 24) nbr++;
            if (nbr <= 1) rgba[idx*4+0] = rgba[idx*4+1] = rgba[idx*4+2] = rgba[idx*4+3] = 0;
        }
    }
    free(ac); free(nearBg); free(bgMask); free(greenness);
}

static FishH3CompressedFrame *FishH3StageAndCompressFrame(uint8_t *srcPremul, int sw, int sh) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef sc = CGBitmapContextCreate(srcPremul, sw, sh, 8, sw * 4, cs,
                                            kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGImageRef sim = CGBitmapContextCreateImage(sc);

    uint8_t *stage = (uint8_t *)calloc((size_t)kH3StageW * kH3StageH * 4, 1);
    CGContextRef dc = CGBitmapContextCreate(stage, kH3StageW, kH3StageH, 8, kH3StageW * 4, cs,
                                            kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextSetInterpolationQuality(dc, kCGInterpolationHigh);
    double fit = fmin((double)kH3StageW / sw, (double)kH3StageH / sh) * kH3StageScale;
    double dw = sw * fit, dh = sh * fit;
    double dx = (kH3StageW - dw) * 0.5 + kH3StageOffX;
    double cgY = (kH3StageH - dh) * 0.5 - kH3StageOffY;
    CGContextDrawImage(dc, CGRectMake(dx, cgY, dw, dh), sim);
    CGContextRelease(dc); CGImageRelease(sim); CGContextRelease(sc); CGColorSpaceRelease(cs);

    int minX = kH3StageW, minY = kH3StageH, maxX = -1, maxY = -1;
    for (int y = 0; y < kH3StageH; y++) {
        for (int x = 0; x < kH3StageW; x++) {
            if (stage[((size_t)y * kH3StageW + x)*4 + 3] >= 6) {
                if (x < minX) minX = x; if (x > maxX) maxX = x;
                if (y < minY) minY = y; if (y > maxY) maxY = y;
            }
        }
    }
    if (maxX < minX || maxY < minY) { minX = minY = 0; maxX = maxY = 1; }
    else {
        minX = MAX(0, minX - 2); minY = MAX(0, minY - 2);
        maxX = MIN(kH3StageW - 1, maxX + 2); maxY = MIN(kH3StageH - 1, maxY + 2);
    }
    int cw = maxX - minX + 1, ch = maxY - minY + 1;
    size_t rawLen = (size_t)cw * (size_t)ch * 4;
    uint8_t *cropped = (uint8_t *)malloc(rawLen);
    for (int y = 0; y < ch; y++) {
        memcpy(cropped + (size_t)y * cw * 4,
               stage + ((size_t)(minY + y) * kH3StageW + minX) * 4,
               (size_t)cw * 4);
    }
    free(stage);

    size_t dstCap = rawLen + 1024;
    uint8_t *compBuf = (uint8_t *)malloc(dstCap);
    size_t compLen = compression_encode_buffer(compBuf, dstCap, cropped, rawLen, NULL, COMPRESSION_LZ4);
    free(cropped);

    FishH3CompressedFrame *f = [FishH3CompressedFrame new];
    f.ox = minX; f.oy = minY; f.w = cw; f.h = ch;
    f.lz4Data = [NSData dataWithBytes:compBuf length:compLen];
    free(compBuf);
    return f;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static NSArray<FishH3CompressedFrame *> *FishH3DecodeMP4Frames(NSString *mp4Path, BOOL softRightEntrance, double *outFPS) {
    if (![NSFileManager.defaultManager fileExistsAtPath:mp4Path]) return nil;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:mp4Path] options:nil];
    NSArray<AVAssetTrack *> *tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
    if (!tracks.count) return nil;
    AVAssetTrack *track = tracks.firstObject;
    if (outFPS) *outFPS = track.nominalFrameRate > 1.0 ? track.nominalFrameRate : 24.0;

    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:nil];
    if (!reader) return nil;
    AVAssetReaderTrackOutput *output = [[AVAssetReaderTrackOutput alloc] initWithTrack:track
        outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)}];
    output.alwaysCopiesSampleData = NO;
    [reader addOutput:output];
    if (![reader startReading]) return nil;

    NSMutableArray<FishH3CompressedFrame *> *result = [NSMutableArray new];
    CMSampleBufferRef sample = NULL;
    while ((sample = [output copyNextSampleBuffer]) != NULL) {
        CVImageBufferRef imgBuf = CMSampleBufferGetImageBuffer(sample);
        if (imgBuf) {
            CVPixelBufferLockBaseAddress(imgBuf, kCVPixelBufferLock_ReadOnly);
            int w = (int)CVPixelBufferGetWidth(imgBuf);
            int h = (int)CVPixelBufferGetHeight(imgBuf);
            size_t bpr = CVPixelBufferGetBytesPerRow(imgBuf);
            const uint8_t *base = (const uint8_t *)CVPixelBufferGetBaseAddress(imgBuf);
            uint8_t *rgba = (uint8_t *)malloc((size_t)w * (size_t)h * 4);
            for (int y = 0; y < h; y++) {
                const uint8_t *row = base + (size_t)y * bpr;
                uint8_t *dst = rgba + (size_t)y * w * 4;
                for (int x = 0; x < w; x++) {
                    dst[x*4+0] = row[x*4+2];
                    dst[x*4+1] = row[x*4+1];
                    dst[x*4+2] = row[x*4+0];
                    dst[x*4+3] = 255;
                }
            }
            CVPixelBufferUnlockBaseAddress(imgBuf, kCVPixelBufferLock_ReadOnly);
            FishH3ChromaKeyAndDespill(rgba, w, h, softRightEntrance);
            [result addObject:FishH3StageAndCompressFrame(rgba, w, h)];
            free(rgba);
        }
        CFRelease(sample);
    }
    return result;
}
#pragma clang diagnostic pop

typedef struct {
    FishTex2D *tex;
    int ox, oy, w, h;
} FishPlacedLayer2D;

@implementation FishPuppetView {
    NSString *_resourceDir;
    NSMutableDictionary<NSString *, NSValue *> *_texCache;
    NSMutableDictionary<NSString *, FishH3ClipSequence *> *_clipCache;
    NSMutableSet<NSString *> *_missingClips;
    NSLock *_clipLock;
    FishCanvas2D _canvas;
    uint8_t *_decompScratch;
    size_t _decompScratchCap;
    uint8_t *_decompScratchB;
    size_t _decompScratchBCap;

    // 8-Plane Same-Painting Live2D Pseudo-3D Mesh Rig (`Resources/Puppet2D/p25d/`)
    FishP25DRigAssets _p25dAssets;
    FishP25DSimState _p25dSim;
    FishFaceStudy _faceStudy;
    BOOL _hasPrevWinOrigin;
    NSPoint _prevWinOrigin;
    CGPoint _dragVelocity;
    BOOL _useSimulatedDragVel;
    double _happyPokeUntil;
    double _lastPokeTime;
    float _clipBlendWeight;
    uint8_t *_blendCanvasBuf;
    uint8_t *_turnBlendBuf;
    CGFloat _scrubYaw;
    CGFloat _scrubYawVel;

    // Fallback Resting Idle Gaze Rig (`Resources/Puppet2D/h3_idle/`)
    BOOL _idleRigReady;
    FishPlacedLayer2D _idleBase;
    FishPlacedLayer2D _idleSocketSclera;
    FishPlacedLayer2D _idleBlinkPatch;
    FishPlacedLayer2D _idleIrisL;
    FishPlacedLayer2D _idleIrisR;
    double _sockLCx, _sockLCy, _sockLRx, _sockLRy;
    double _sockRCx, _sockRCy, _sockRRx, _sockRRy;

    NSMutableArray<FishPotActor *> *_pots;
    NSMutableArray<FishPotActor *> *_bowls;
    NSInteger _styleCursor;
    int _styleDeck[5];
    NSInteger _lastStyle;
    int _powerUpgradeMask;

    double _simNow;
    double _gestureStart;
    double _gestureDuration;
    double _nextRandomAction;
    double _nextBlink;
    double _blinkStart;
    double _bounceStart;
    NSInteger _previousRandomPick;

    CGFloat _lookX, _lookY;
    CGFloat _workTurnProgress; // 0.0 = front idle, 0..1 = turn_to_work, 1.0 = working_loop
    double _workLoopPhaseTime;
    double _stateLoopStart;
    NSString *_activeLoopState;
}

- (void)dealloc {
    for (NSValue *val in _texCache.allValues) {
        FishTexFree((FishTex2D *)val.pointerValue);
    }
    FishTexFree(_idleBase.tex);
    FishTexFree(_idleSocketSclera.tex);
    FishTexFree(_idleBlinkPatch.tex);
    FishTexFree(_idleIrisL.tex);
    FishTexFree(_idleIrisR.tex);
    FishP25DFreeAssets(&_p25dAssets);
    FishStudyFree(&_faceStudy);
    if (_canvas.rgba) free(_canvas.rgba);
    if (_blendCanvasBuf) free(_blendCanvasBuf);
    if (_turnBlendBuf) free(_turnBlendBuf);
    if (_decompScratch) free(_decompScratch);
    if (_decompScratchB) free(_decompScratchB);
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (NSUInteger)cookerCount { return _pots.count; }

- (FishTex2D *)tex:(NSString *)name {
    NSValue *cached = _texCache[name];
    if (cached) return (FishTex2D *)cached.pointerValue;
    NSString *path = [_resourceDir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
    FishTex2D *t = FishTexLoadPNG(path);
    if (!t) return NULL;
    _texCache[name] = [NSValue valueWithPointer:t];
    return t;
}

- (FishPlacedLayer2D)loadPlacedLayer:(NSDictionary *)info fromDir:(NSString *)dir {
    FishPlacedLayer2D l = {0};
    if (![info isKindOfClass:NSDictionary.class]) return l;
    NSString *file = info[@"file"];
    if (!file.length) return l;
    l.tex = FishTexLoadPNG([dir stringByAppendingPathComponent:file]);
    l.ox = [info[@"ox"] intValue];
    l.oy = [info[@"oy"] intValue];
    l.w  = [info[@"w"] intValue];
    l.h  = [info[@"h"] intValue];
    return l;
}

- (void)loadIdleGazeRig {
    NSString *idleDir = [_resourceDir stringByAppendingPathComponent:@"h3_idle"];
    NSData *metaData = [NSData dataWithContentsOfFile:[idleDir stringByAppendingPathComponent:@"idle_meta.json"]];
    if (!metaData) return;
    NSDictionary *meta = [NSJSONSerialization JSONObjectWithData:metaData options:0 error:nil];
    if (![meta isKindOfClass:NSDictionary.class]) return;

    _idleBase = [self loadPlacedLayer:meta[@"base"] fromDir:idleDir];
    _idleSocketSclera = [self loadPlacedLayer:meta[@"socketSclera"] fromDir:idleDir];
    _idleBlinkPatch = [self loadPlacedLayer:meta[@"blinkPatch"] fromDir:idleDir];
    _idleIrisL = [self loadPlacedLayer:meta[@"irisL"] fromDir:idleDir];
    _idleIrisR = [self loadPlacedLayer:meta[@"irisR"] fromDir:idleDir];

    NSDictionary *sL = meta[@"socketL"], *sR = meta[@"socketR"];
    _sockLCx = [sL[@"cx"] doubleValue]; _sockLCy = [sL[@"cy"] doubleValue];
    _sockLRx = [sL[@"rx"] doubleValue]; _sockLRy = [sL[@"ry"] doubleValue];
    _sockRCx = [sR[@"cx"] doubleValue]; _sockRCy = [sR[@"cy"] doubleValue];
    _sockRRx = [sR[@"rx"] doubleValue]; _sockRRy = [sR[@"ry"] doubleValue];

    _idleRigReady = (_idleBase.tex != NULL && _idleSocketSclera.tex != NULL &&
                     _idleIrisL.tex != NULL && _idleIrisR.tex != NULL);
}

- (FishH3ClipSequence *)clipNamed:(NSString *)clipName {
    [_clipLock lock];
    FishH3ClipSequence *cached = _clipCache[clipName];
    BOOL knownMissing = [_missingClips containsObject:clipName];
    [_clipLock unlock];
    if (cached) return cached;
    if (knownMissing) return nil;

    NSString *mp4Dir = [_resourceDir stringByAppendingPathComponent:@"h3_mp4"];
    FishH3ClipSequence *seq = nil;

    if ([clipName isEqualToString:@"working_loop"]) {
        double fps = 24.0;
        NSArray<FishH3CompressedFrame *> *f1 = FishH3DecodeMP4Frames([mp4Dir stringByAppendingPathComponent:@"work_leg1.mp4"], NO, &fps);
        NSArray<FishH3CompressedFrame *> *f2 = FishH3DecodeMP4Frames([mp4Dir stringByAppendingPathComponent:@"work_leg2.mp4"], NO, NULL);
        if (f1.count > 2 && f2.count > 2) {
            NSMutableArray<FishH3CompressedFrame *> *comb = [NSMutableArray new];
            [comb addObjectsFromArray:[f1 subarrayWithRange:NSMakeRange(0, f1.count - 1)]];
            [comb addObjectsFromArray:[f2 subarrayWithRange:NSMakeRange(0, f2.count - 1)]];
            seq = [FishH3ClipSequence new];
            seq.name = clipName;
            seq.fps = 26.0;
            seq.frames = comb;
        }
    } else if ([clipName isEqualToString:@"cheer"]) {
        double fps = 24.0;
        NSArray<FishH3CompressedFrame *> *f1 = FishH3DecodeMP4Frames([mp4Dir stringByAppendingPathComponent:@"cheer_in.mp4"], NO, &fps);
        NSArray<FishH3CompressedFrame *> *f2 = FishH3DecodeMP4Frames([mp4Dir stringByAppendingPathComponent:@"cheer_out.mp4"], NO, NULL);
        if (f1.count > 2 && f2.count > 2) {
            NSMutableArray<FishH3CompressedFrame *> *comb = [NSMutableArray new];
            [comb addObjectsFromArray:[f1 subarrayWithRange:NSMakeRange(0, f1.count - 1)]];
            [comb addObjectsFromArray:f2];
            seq = [FishH3ClipSequence new];
            seq.name = clipName;
            seq.fps = fps;
            seq.frames = comb;
        }
    } else {
        double fps = 24.0;
        BOOL softRight = [clipName isEqualToString:@"turn_to_work"];
        NSArray<FishH3CompressedFrame *> *frames = FishH3DecodeMP4Frames(
            [mp4Dir stringByAppendingPathComponent:[clipName stringByAppendingString:@".mp4"]], softRight, &fps);
        if (frames.count > 0) {
            seq = [FishH3ClipSequence new];
            seq.name = clipName;
            seq.fps = fps;
            seq.frames = frames;
            if (softRight) seq.turnMotion = FishH3LoadTurnMotion([mp4Dir stringByAppendingPathComponent:@"turn_to_work.mp4"], frames.count);
        }
    }

    [_clipLock lock];
    if (seq) {
        _clipCache[clipName] = seq;
    } else if (clipName) {
        [_missingClips addObject:clipName];
    }
    [_clipLock unlock];
    return seq;
}

- (instancetype)initWithFrame:(NSRect)frame resourceDirectory:(NSString *)resourceDir {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    self.layer.opaque = NO;
    self.layer.backgroundColor = NSColor.clearColor.CGColor;

    _resourceDir = [resourceDir copy];
    _texCache = [NSMutableDictionary new];
    _clipCache = [NSMutableDictionary new];
    _missingClips = [NSMutableSet new];
    _clipLock = [NSLock new];
    _pots = [NSMutableArray new];
    _bowls = [NSMutableArray new];
    _stateName = @"idle";
    _randomActions = YES;
    _previousRandomPick = -1;
    _lastStyle = -1;
    _styleCursor = 5;
    _nextBlink = 2.6;
    _blinkStart = -10.0;
    _bounceStart = -10.0;
    _happyPokeUntil = -10.0;
    _lastPokeTime = -10.0;
    _nextRandomAction = 8.0;

    _canvas.scale = 2.0;
    _canvas.width = kH3StageW;
    _canvas.height = kH3StageH;
    _canvas.rgba = (uint8_t *)calloc((size_t)_canvas.width * (size_t)_canvas.height * 4, 1);

    [self loadIdleGazeRig];
    FishP25DLoadAssets(&_p25dAssets, _resourceDir);
    FishStudyLoad(&_faceStudy, _resourceDir, _canvas.width, _canvas.height);

    // Warm working & primary gesture clips in background so desktop transitions are 0ms hitch-free
    NSString *resCopy = [_resourceDir copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        (void)resCopy;
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (!strongSelf->_p25dAssets.hasMultiView) {
            for (NSString *pre in @[@"look_left", @"look_right", @"idle_breathe"]) [strongSelf clipNamed:pre];
        }
        for (NSString *pre in @[@"turn_to_work", @"working_loop", @"cheer", @"wave"]) {
            [strongSelf clipNamed:pre];
        }
    });

    return self;
}

#pragma mark - Gestures

- (NSString *)clipNameForGesture:(FishPuppetGesture)gesture {
    switch (gesture) {
        case FishPuppetGestureWave:  return @"wave";
        case FishPuppetGestureBow:   return @"bow";
        case FishPuppetGestureDoze:  return @"doze";
        case FishPuppetGestureStep:  return @"step";
        case FishPuppetGestureCheer: return @"cheer";
        default: return nil;
    }
}

- (void)playGesture:(FishPuppetGesture)gesture atTime:(double)now {
    if (gesture == FishPuppetGestureNone) {
        _activeGesture = FishPuppetGestureNone;
        _gestureDuration = 0;
        return;
    }
    NSString *cname = [self clipNameForGesture:gesture];
    FishH3ClipSequence *clip = cname ? [self clipNamed:cname] : nil;
    _activeGesture = gesture;
    _gestureStart = now;
    _gestureDuration = (clip && clip.fps > 1.0) ? ((double)clip.frames.count / clip.fps) : 2.5;
    _nextRandomAction = now + _gestureDuration + 9.0 + (arc4random_uniform(700) / 100.0);
}

- (void)triggerClickAtTime:(double)now {
    _bounceStart = now;
    _happyPokeUntil = now + 0.88;
    _p25dSim.jumpVel += 142.0f;
    _p25dSim.curlVelY -= 42.0f;
    _p25dSim.ahogeVel += 5.2f;
    _p25dSim.bangsVelAng += 0.42f;
    _p25dSim.sideLockVel += 2.6f;
    _p25dSim.earVelL += 3.8f;
    _p25dSim.earVelR += 3.8f;
    _p25dSim.armVelL += 2.8f;
    _p25dSim.armVelR += 2.8f;
    _p25dSim.skirtFlareVel += 0.72f;
    _p25dSim.tailVel += 3.4f;
    // Single poke triggers instant interactive 2.5D happy ^ ^ hop + hair/ear/skirt physics;
    // double-poke within 1.25s launches the full-body MiniMax H3 cheer jump!
    if ((now - _lastPokeTime) < 1.25) {
        [self playGesture:FishPuppetGestureCheer atTime:now];
    }
    _lastPokeTime = now;
}

- (void)setSimulatedDragVelocity:(CGPoint)vel {
    _useSimulatedDragVel = YES;
    _dragVelocity = vel;
}

#pragma mark - Pot & Rice Bowl 3-3-2-1 Pyramid Management

- (NSInteger)pickCookerStyle {
    if (_styleCursor >= 5) {
        for (int i = 0; i < 5; i++) _styleDeck[i] = i;
        for (int i = 4; i > 0; i--) {
            int j = arc4random_uniform(i + 1);
            int tmp = _styleDeck[i]; _styleDeck[i] = _styleDeck[j]; _styleDeck[j] = tmp;
        }
        if (_styleDeck[0] == _lastStyle) {
            int tmp = _styleDeck[0]; _styleDeck[0] = _styleDeck[1]; _styleDeck[1] = tmp;
        }
        _styleCursor = 0;
    }
    _lastStyle = _styleDeck[_styleCursor++];
    return _lastStyle;
}

+ (NSInteger)slotRow:(NSInteger)place {
    return place < 3 ? 0 : (place < 6 ? 1 : (place < 8 ? 2 : 3));
}

- (CGPoint)positionForSlot:(NSInteger)slot {
    NSInteger pile = slot / 9;
    NSInteger place = slot % 9;
    NSInteger row = [FishPuppetView slotRow:place];
    CGFloat col = place < 6 ? (place % 3 - 1.0) : (place < 8 ? (place - 6 - 0.5) : 0.0);
    CGFloat baseX = 110.0 + pile * 12.0;
    CGFloat baseY = 32.0 - pile * 5.0;
    return CGPointMake(baseX + col * 45.0, baseY + row * 34.0);
}

- (CGFloat)zForSlot:(NSInteger)slot {
    NSInteger pile = slot / 9;
    NSInteger row = [FishPuppetView slotRow:(slot % 9)];
    return 80.0 + pile * 15.0 + row * 2.0 + (slot % 3) * 0.2;
}

- (BOOL)isSlotUsed:(NSInteger)slot {
    for (FishPotActor *p in _pots) if (p.slot == slot) return YES;
    for (FishPotActor *b in _bowls) if (b.slot == slot) return YES;
    return NO;
}

- (NSInteger)nextFreeSlot {
    NSInteger s = 0;
    while ([self isSlotUsed:s]) s++;
    return s;
}

- (FishPotActor *)createActorIsBowl:(BOOL)isBowl slot:(NSInteger)slot style:(NSInteger)style time:(double)now animateBurst:(BOOL)animate {
    FishPotActor *actor = [FishPotActor new];
    actor.slot = slot;
    actor.style = style;
    actor.isRiceBowl = isBowl;
    actor.position = [self positionForSlot:slot];
    actor.zOrder = [self zForSlot:slot];
    actor.cableSeed = (slot + 1) * 1.73;
    actor.spawnTime = now;
    actor.popTime = (isBowl && animate) ? now : (now - 10.0);
    actor.animateBurst = animate;
    return actor;
}

- (void)settlePotSlotsAtTime:(double)now {
    NSMutableDictionary<NSNumber *, FishPotActor *> *map = [NSMutableDictionary new];
    NSMutableSet<NSNumber *> *heaps = [NSMutableSet new];
    for (FishPotActor *p in _pots) { map[@(p.slot)] = p; [heaps addObject:@(p.slot / 9)]; }
    for (FishPotActor *b in _bowls) { map[@(b.slot)] = b; [heaps addObject:@(b.slot / 9)]; }

    NSArray<NSNumber *> *sortedHeaps = [heaps.allObjects sortedArrayUsingSelector:@selector(compare:)];
    NSMutableDictionary<NSNumber *, NSNumber *> *delays = [NSMutableDictionary new];

    for (NSNumber *heapNum in sortedHeaps) {
        NSInteger heap = heapNum.integerValue;
        for (NSInteger place = 0; place < 8; place++) {
            NSInteger targetSlot = heap * 9 + place;
            if (map[@(targetSlot)]) continue;
            NSInteger row = [FishPuppetView slotRow:place];
            NSInteger bestRow = NSIntegerMax, bestSlot = -1;
            CGFloat bestDist = CGFLOAT_MAX;
            CGPoint targetPt = [self positionForSlot:targetSlot];

            for (NSNumber *candNum in map.allKeys) {
                NSInteger cand = candNum.integerValue;
                if (cand / 9 != heap) continue;
                NSInteger candRow = [FishPuppetView slotRow:(cand % 9)];
                if (candRow <= row) continue;
                CGFloat dist = fabs([self positionForSlot:cand].x - targetPt.x);
                if (candRow < bestRow || (candRow == bestRow && (dist < bestDist - 0.01 || (fabs(dist - bestDist) <= 0.01 && cand < bestSlot)))) {
                    bestSlot = cand; bestRow = candRow; bestDist = dist;
                }
            }
            if (bestSlot < 0) continue;
            FishPotActor *mover = map[@(bestSlot)];
            [map removeObjectForKey:@(bestSlot)];
            map[@(targetSlot)] = mover;
            mover.slot = targetSlot;
            mover.zOrder = [self zForSlot:targetSlot];

            double dly = [delays[@(targetSlot)] doubleValue];
            delays[@(bestSlot)] = @(dly + 0.055);

            CGPoint curPt = mover.position;
            CGFloat dy = MAX(4.0, curPt.y - targetPt.y);
            double dur = fmin(0.42, fmax(0.18, sqrt(2.0 * dy / 520.0)));
            mover.dropping = YES;
            mover.dropFrom = curPt;
            mover.dropTarget = targetPt;
            mover.dropStart = now + dly;
            mover.dropDuration = dur;
            mover.dropAccel = 2.0 * (targetPt.y - curPt.y) / (dur * dur);
        }
    }
}

- (void)syncActiveTasks:(NSArray<NSDictionary *> *)activeTasks
         completedTasks:(NSArray<NSDictionary *> *)completedTasks
                 atTime:(double)now {
    _hasCodexSnapshot = YES;

    NSMutableSet<NSString *> *wantedBowlIDs = [NSMutableSet new];
    for (NSDictionary *c in completedTasks) if (c[@"session_id"]) [wantedBowlIDs addObject:c[@"session_id"]];

    BOOL removedAny = NO;
    for (NSInteger i = (NSInteger)_bowls.count - 1; i >= 0; i--) {
        FishPotActor *b = _bowls[i];
        if (!b.taskID || ![wantedBowlIDs containsObject:b.taskID]) {
            NSDictionary *resumedActive = nil;
            for (NSDictionary *a in activeTasks) {
                if (b.chatID && [a[@"chat_id"] isEqualToString:b.chatID]) { resumedActive = a; break; }
            }
            NSInteger keptSlot = b.slot;
            [_bowls removeObjectAtIndex:i];
            if (resumedActive) {
                FishPotActor *rePot = [self createActorIsBowl:NO slot:keptSlot style:[self pickCookerStyle] time:now animateBurst:NO];
                rePot.taskID = resumedActive[@"session_id"];
                rePot.chatID = resumedActive[@"chat_id"];
                [_pots addObject:rePot];
            } else {
                removedAny = YES;
            }
        }
    }

    for (NSDictionary *c in completedTasks) {
        NSString *nid = c[@"session_id"];
        NSString *cid = c[@"chat_id"] ?: nid;
        BOOL exists = NO;
        for (FishPotActor *b in _bowls) if ([b.taskID isEqualToString:nid]) { exists = YES; break; }
        if (exists) continue;

        NSInteger matchPotIdx = NSNotFound;
        for (NSUInteger i = 0; i < _pots.count; i++) {
            if ([_pots[i].chatID isEqualToString:cid] || [_pots[i].taskID isEqualToString:cid]) { matchPotIdx = i; break; }
        }
        BOOL animate = (matchPotIdx != NSNotFound);
        NSInteger slot = animate ? _pots[matchPotIdx].slot : [self nextFreeSlot];
        NSInteger oldStyle = animate ? _pots[matchPotIdx].style : 0;
        if (animate) [_pots removeObjectAtIndex:matchPotIdx];

        FishPotActor *bowl = [self createActorIsBowl:YES slot:slot style:oldStyle time:now animateBurst:animate];
        bowl.taskID = nid;
        bowl.chatID = cid;
        [_bowls addObject:bowl];
    }

    NSMutableSet<NSString *> *wantedPotIDs = [NSMutableSet new];
    for (NSDictionary *a in activeTasks) if (a[@"session_id"]) [wantedPotIDs addObject:a[@"session_id"]];

    for (NSInteger i = (NSInteger)_pots.count - 1; i >= 0; i--) {
        FishPotActor *p = _pots[i];
        if (p.taskID && ![wantedPotIDs containsObject:p.taskID]) {
            [_pots removeObjectAtIndex:i];
            removedAny = YES;
        }
    }

    for (NSDictionary *a in activeTasks) {
        NSString *sid = a[@"session_id"];
        NSString *cid = a[@"chat_id"] ?: sid;
        BOOL exists = NO;
        for (FishPotActor *p in _pots) if ([p.taskID isEqualToString:sid]) { exists = YES; break; }
        if (exists) continue;
        FishPotActor *unassigned = nil;
        for (FishPotActor *p in _pots) if (!p.taskID.length) { unassigned = p; break; }
        if (unassigned) {
            unassigned.taskID = sid;
            unassigned.chatID = cid;
        } else {
            FishPotActor *pot = [self createActorIsBowl:NO slot:[self nextFreeSlot] style:[self pickCookerStyle] time:now animateBurst:NO];
            pot.taskID = sid;
            pot.chatID = cid;
            [_pots addObject:pot];
        }
    }

    if (_pots.count > 6) _powerUpgradeMask |= 1;
    if (_pots.count > 10) _powerUpgradeMask |= 2;
    if (removedAny) [self settlePotSlotsAtTime:now];
}

- (void)completeManualCookers:(NSInteger)count atTime:(double)now {
    NSInteger n = MIN(MAX(0, count), (NSInteger)_pots.count);
    for (NSInteger i = 0; i < n; i++) {
        FishPotActor *p = _pots.lastObject;
        FishPotActor *bowl = [self createActorIsBowl:YES slot:p.slot style:p.style time:now animateBurst:YES];
        bowl.taskID = p.taskID;
        bowl.chatID = p.chatID;
        [_pots removeLastObject];
        [_bowls addObject:bowl];
    }
}

- (void)syncManualJobCount:(NSInteger)jobs atTime:(double)now {
    if (_hasCodexSnapshot) return;
    BOOL removed = NO;
    while ((NSInteger)_pots.count > jobs) { [_pots removeLastObject]; removed = YES; }
    while ((NSInteger)_pots.count < jobs) {
        [_pots addObject:[self createActorIsBowl:NO slot:[self nextFreeSlot] style:[self pickCookerStyle] time:now animateBurst:NO]];
    }
    if (removed) [self settlePotSlotsAtTime:now];
}

#pragma mark - Simulation Step

- (void)stepSimulationAtTime:(double)now dt:(double)dt {
    _simNow = now;
    if (dt <= 0 || dt > 0.25) dt = 1.0 / 60.0;

    // Measure live window drag velocity so whipping the pet across screen swings hair, curls, ahoge & legs!
    if (!_useSimulatedDragVel) {
        if (self.window) {
            NSPoint curOrig = self.window.frame.origin;
            if (_hasPrevWinOrigin) {
                CGFloat vx = (curOrig.x - _prevWinOrigin.x) / dt;
                CGFloat vy = (curOrig.y - _prevWinOrigin.y) / dt;
                _dragVelocity = CGPointMake(_dragVelocity.x * 0.65 + vx * 0.35,
                                            _dragVelocity.y * 0.65 + vy * 0.35);
            }
            _prevWinOrigin = curOrig;
            _hasPrevWinOrigin = YES;
        } else {
            _dragVelocity = CGPointMake(_dragVelocity.x * 0.8, _dragVelocity.y * 0.8);
        }
    }

    if (!_hasCodexSnapshot) {
        NSInteger jobs = [_stateName isEqualToString:@"working"] ? MAX(1, _manualJobCount) : 0;
        [self syncManualJobCount:jobs atTime:now];
    }

    if (_isDragging) {
        _activeGesture = FishPuppetGestureNone;
        _nextRandomAction = now + 12.0;
    } else if (_activeGesture != FishPuppetGestureNone && (now - _gestureStart) >= _gestureDuration) {
        _activeGesture = FishPuppetGestureNone;
    }

    // Natural lively interval (9..15s) between full-body MiniMax H3 gestures so real AI-synthesized 3D motion plays regularly!
    if (_randomActions && _activeGesture == FishPuppetGestureNone &&
        [_stateName isEqualToString:@"idle"] && _workTurnProgress < 0.01 && now > _nextRandomAction) {
        NSInteger pick;
        do { pick = arc4random_uniform(4); } while (pick == _previousRandomPick);
        _previousRandomPick = pick;
        [self playGesture:(FishPuppetGesture)(pick + 1) atTime:now];
        _nextRandomAction = now + _gestureDuration + 9.0 + (arc4random_uniform(600) / 100.0);
    }

    if (now > _nextBlink) {
        _blinkStart = now;
        _nextBlink = now + 2.8 + (arc4random_uniform(320) / 100.0);
    }

    CGFloat follow = 1.0 - exp(-9.0 * dt);
    float gazeX = FishClampSym(_normalizedPointer.x,1), gazeY = FishClampSym(_normalizedPointer.y,1);
    if (_faceStudy.ready) {
        gazeX = FishStudyPointerAxis(gazeX,-.055f);
        gazeY = FishStudyPointerAxis(gazeY,.065f);
    }
    _lookX += (gazeX - _lookX) * follow;
    _lookY += (gazeY - _lookY) * follow;

    BOOL wantWorking = ([_stateName isEqualToString:@"working"] ||
                        (_hasCodexSnapshot && _pots.count > 0 &&
                         ![_stateName isEqualToString:@"complete"] &&
                         ![_stateName isEqualToString:@"waiting"])) &&
                       _activeGesture == FishPuppetGestureNone && !_isDragging;

    if (wantWorking) {
        if (_workTurnProgress <= 0.0001 && _workLoopPhaseTime == 0.0 && _pots.count > 0 && now < 2.5) {
            _workTurnProgress = 1.0;
        } else {
            _workTurnProgress = MIN(1.0, _workTurnProgress + dt / 1.35);
        }
        if (_workTurnProgress >= 0.999) {
            _workLoopPhaseTime += dt;
        }
    } else {
        _workTurnProgress = MAX(0.0, _workTurnProgress - dt / 1.15);
        if (_workTurnProgress <= 0.001) _workLoopPhaseTime = 0.0;
    }

    NSString *wantLoopState = nil;
    if (_workTurnProgress < 0.02 && _activeGesture == FishPuppetGestureNone && !_isDragging) {
        if ([_stateName isEqualToString:@"waiting"]) wantLoopState = @"waiting";
        else if ([_stateName isEqualToString:@"error"]) wantLoopState = @"error";
        else if ([_stateName isEqualToString:@"complete"]) wantLoopState = @"cheer";
    }
    if (wantLoopState && ![_activeLoopState isEqualToString:wantLoopState]) {
        _activeLoopState = [wantLoopState copy];
        _stateLoopStart = now;
    } else if (!wantLoopState && _activeLoopState != nil) {
        FishH3ClipSequence *ls = [self clipNamed:_activeLoopState];
        double dur = (ls && ls.fps > 1.0) ? ((double)ls.frames.count / ls.fps) : 2.0;
        double rem = fmod(now - _stateLoopStart, dur);
        if (rem < dt * 1.8 || (dur - rem) < dt * 1.8) {
            _activeLoopState = nil;
        }
    }

    // Home 3D rig smoothly back to exact 0-deg video rest pose as H3 video clip blends in/out,
    // eliminating double-image ghosting or single-layer warp during transitions!
    float targetClipW = 0.0f;
    float homingW = 0.0f;
    if (_workTurnProgress > 0.001) {
        homingW     = (float)FishSmooth01(_workTurnProgress / FishWorkHomeEnd);
        targetClipW = (float)FishSmooth01((_workTurnProgress - FishWorkHomeEnd) / (FishWorkHandoffEnd - FishWorkHomeEnd));
    } else if (_activeGesture != FishPuppetGestureNone && _gestureDuration > 0.2) {
        double gAge = now - _gestureStart;
        double gRem = _gestureDuration - gAge;
        homingW     = (float)(FishSmooth01(gAge / 0.12) * FishSmooth01(gRem / 0.20));
        targetClipW = (float)(FishSmooth01((gAge - 0.03) / 0.15) * FishSmooth01((gRem - 0.03) / 0.18));
    } else if (_activeLoopState != nil) {
        double lAge = now - _stateLoopStart;
        homingW     = (float)FishSmooth01(lAge / 0.12);
        targetClipW = (float)FishSmooth01((lAge - 0.03) / 0.15);
    }
    _clipBlendWeight = targetClipW;
    _p25dSim.clipPoseYawBias   = 0.0f;
    _p25dSim.clipPosePitchBias = 0.0f;
    _p25dSim.clipPoseRollBias  = 0.0f;

    CGPoint bodyLook = _faceStudy.ready ? CGPointMake(_lookX * .36, _lookY * .40) : CGPointMake(_lookX, _lookY);
    FishP25DStepPhysics(&_p25dSim, now, dt, bodyLook, _isDragging, _dragVelocity,
                        homingW);

    // Critically-damped 60Hz spring for ±30° MiniMax H3 video-scrubbed mouse turnaround (`look_left` / `look_right`)
    CGFloat targetScrub = 0.0;
    if (_isDragging) {
        targetScrub = FishClampSym(-_dragVelocity.x / 720.0 + _lookX * 0.35, 0.85);
    } else {
        targetScrub = FishClampSym(_normalizedPointer.x * 0.96 + 0.05 * sin(now * 0.85), 1.0) *
                      (1.0 - _clipBlendWeight * 0.65);
    }
    double remDt = dt;
    while (remDt > 1e-5) {
        double subDt = MIN(remDt, 1.0 / 60.0);
        CGFloat yawAcc = (targetScrub - _scrubYaw) * 38.0 - _scrubYawVel * 12.2;
        _scrubYawVel += yawAcc * subDt;
        _scrubYaw = FishClampSym(_scrubYaw + _scrubYawVel * subDt, 1.0);
        remDt -= subDt;
    }

    // Gravity drops on 3-3-2-1 pots & rice bowls
    NSArray<FishPotActor *> *allActors = [_pots arrayByAddingObjectsFromArray:_bowls];
    for (FishPotActor *actor in allActors) {
        if (!actor.dropping) continue;
        double age = now - actor.dropStart;
        if (age < 0) continue;
        const double settle = 0.16;
        if (age >= actor.dropDuration + settle) {
            actor.position = actor.dropTarget;
            actor.dropping = NO;
        } else if (age < actor.dropDuration) {
            CGFloat frac = FishSmooth01(age / actor.dropDuration);
            CGFloat x = actor.dropFrom.x + (actor.dropTarget.x - actor.dropFrom.x) * frac;
            CGFloat y = actor.dropFrom.y + 0.5 * actor.dropAccel * age * age;
            actor.position = CGPointMake(x, y);
        } else {
            CGFloat land = (age - actor.dropDuration) / settle;
            CGFloat bounce = 5.5 * sin(M_PI * land) * (1.0 - land);
            actor.position = CGPointMake(actor.dropTarget.x, actor.dropTarget.y + bounce);
        }
    }

    // Re-render canvas in stepSimulationAtTime so hitsOpaqueElementAtPoint always sees fresh alpha!
    [self composeStageCanvasAtTime:now];
    self.needsDisplay = YES;
}

#pragma mark - Canvas Composition (LZ4 Clip Blit + Socket-Clipped Idle Gaze + Workstation)

- (void)blitCompressedFrame:(FishH3CompressedFrame *)f yShiftPx:(int)yShiftPx {
    if (!f || !f.lz4Data.length || f.w <= 0 || f.h <= 0) return;
    size_t rawLen = (size_t)f.w * (size_t)f.h * 4;
    if (_decompScratchCap < rawLen) {
        _decompScratchCap = rawLen + 4096;
        _decompScratch = (uint8_t *)realloc(_decompScratch, _decompScratchCap);
    }
    size_t dec = compression_decode_buffer(_decompScratch, rawLen,
                                           (const uint8_t *)f.lz4Data.bytes, f.lz4Data.length,
                                           NULL, COMPRESSION_LZ4);
    if (dec != rawLen) return;

    for (int y = 0; y < f.h; y++) {
        int dy = f.oy + y + yShiftPx;
        if (dy < 0 || dy >= _canvas.height) continue;
        const uint8_t *srcRow = _decompScratch + (size_t)y * f.w * 4;
        uint8_t *dstRow = _canvas.rgba + (size_t)dy * _canvas.width * 4;
        for (int x = 0; x < f.w; x++) {
            int dx = f.ox + x;
            if (dx < 0 || dx >= _canvas.width) continue;
            const uint8_t *sp = srcRow + x * 4;
            uint8_t sa = sp[3];
            if (sa == 0) continue;
            uint8_t *dp = dstRow + dx * 4;
            if (sa == 255) {
                memcpy(dp, sp, 4);
            } else {
                uint32_t invA = 255 - sa;
                dp[0] = (uint8_t)MIN(255U, sp[0] + (dp[0] * invA + 127U) / 255U);
                dp[1] = (uint8_t)MIN(255U, sp[1] + (dp[1] * invA + 127U) / 255U);
                dp[2] = (uint8_t)MIN(255U, sp[2] + (dp[2] * invA + 127U) / 255U);
                dp[3] = (uint8_t)MIN(255U, sa    + (dp[3] * invA + 127U) / 255U);
            }
        }
    }
}

- (void)renderIdleWithLiveGazeAtTime:(double)now liftPx:(int)liftPx {
    if (!_idleRigReady) return;

    // 1. Blit untouched Premultiplied Idle Base Character
    for (int y = 0; y < _idleBase.h; y++) {
        int dy = _idleBase.oy + y + liftPx;
        if (dy < 0 || dy >= _canvas.height) continue;
        const uint8_t *srcRow = _idleBase.tex->rgba + (size_t)y * _idleBase.w * 4;
        int ox = _idleBase.ox;
        int copyW = MIN(_idleBase.w, _canvas.width - ox);
        if (ox >= 0 && copyW > 0) {
            memcpy(_canvas.rgba + ((size_t)dy * _canvas.width + ox) * 4, srcRow, (size_t)copyW * 4);
        }
    }

    // 2. Socket-masked Real-Time Mouse Gaze + Smooth 0.18s Blink!
    // Note: in top-down stage pixels, +_lookY (mouse up on screen) shifts irises UP (-Y in top-down)!
    int gazeDxPx = (int)lrint(_lookX * 6.5);
    int gazeDyPx = (int)lrint(-_lookY * 4.2);
    double blinkAge = now - _blinkStart;
    float blinkAmt = (blinkAge >= 0.0 && blinkAge < 0.18) ? sinf((float)(blinkAge / 0.18 * M_PI)) : 0.0f;

    const FishPlacedLayer2D sMask = _idleSocketSclera;
    for (int ly = 0; ly < sMask.h; ly++) {
        int sy = sMask.oy + ly;
        int dy = sy + liftPx;
        if (dy < 0 || dy >= _canvas.height) continue;
        for (int lx = 0; lx < sMask.w; lx++) {
            int sx = sMask.ox + lx;
            if (sx < 0 || sx >= _canvas.width) continue;
            const uint8_t *mp = sMask.tex->rgba + ((size_t)ly * sMask.w + lx) * 4;
            if (mp[3] <= 3) continue;
            float maskA = mp[3] / 255.0f;

            float er = mp[0] / (255.0f * maskA);
            float eg = mp[1] / (255.0f * maskA);
            float eb = mp[2] / (255.0f * maskA);

            // Sample shifted Left & Right Painted Irises strictly inside socket mask!
            int ix = sx - gazeDxPx;
            int iy = sy - gazeDyPx;
            const FishPlacedLayer2D irs[2] = {_idleIrisL, _idleIrisR};
            for (int e = 0; e < 2; e++) {
                int rx = ix - irs[e].ox, ry = iy - irs[e].oy;
                if (rx >= 0 && rx < irs[e].w && ry >= 0 && ry < irs[e].h) {
                    const uint8_t *ip = irs[e].tex->rgba + ((size_t)ry * irs[e].w + rx) * 4;
                    if (ip[3] > 0) {
                        float ia = ip[3] / 255.0f;
                        er = (ip[0] / 255.0f) + er * (1.0f - ia);
                        eg = (ip[1] / 255.0f) + eg * (1.0f - ia);
                        eb = (ip[2] / 255.0f) + eb * (1.0f - ia);
                    }
                }
            }

            uint8_t *dp = _canvas.rgba + ((size_t)dy * _canvas.width + sx) * 4;
            float invM = 1.0f - maskA;
            dp[0] = (uint8_t)lrintf(fminf(255.0f, er * maskA * 255.0f + dp[0] * invM));
            dp[1] = (uint8_t)lrintf(fminf(255.0f, eg * maskA * 255.0f + dp[1] * invM));
            dp[2] = (uint8_t)lrintf(fminf(255.0f, eb * maskA * 255.0f + dp[2] * invM));
        }
    }

    // 3. During natural blink peak, composite painted closed-eye blinkPatch (covers upper arched lash cleanly while preserving blue bangs!)
    if (blinkAmt > 0.35f && _idleBlinkPatch.tex != NULL) {
        float patchW = fminf(1.0f, (blinkAmt - 0.35f) / 0.40f);
        const FishPlacedLayer2D bp = _idleBlinkPatch;
        for (int ly = 0; ly < bp.h; ly++) {
            int dy = bp.oy + ly + liftPx;
            if (dy < 0 || dy >= _canvas.height) continue;
            for (int lx = 0; lx < bp.w; lx++) {
                int sx = bp.ox + lx;
                if (sx < 0 || sx >= _canvas.width) continue;
                const uint8_t *sp = bp.tex->rgba + ((size_t)ly * bp.w + lx) * 4;
                if (sp[3] == 0) continue;
                float sa = (sp[3] / 255.0f) * patchW;
                float invA = 1.0f - sa;
                uint8_t *dp = _canvas.rgba + ((size_t)dy * _canvas.width + sx) * 4;
                dp[0] = (uint8_t)lrintf(fminf(255.0f, sp[0] * patchW + dp[0] * invA));
                dp[1] = (uint8_t)lrintf(fminf(255.0f, sp[1] * patchW + dp[1] * invA));
                dp[2] = (uint8_t)lrintf(fminf(255.0f, sp[2] * patchW + dp[2] * invA));
            }
        }
    }
}

- (void)renderSequenceClip:(FishH3ClipSequence *)seq
                frameFloat:(double)fIdxF
                   looping:(BOOL)looping
                 reliefYaw:(float)rYaw
               reliefPitch:(float)rPitch
                reliefRoll:(float)rRoll
                    liftPt:(float)liftPt {
    if (!seq || seq.frames.count == 0) return;
    int count = (int)seq.frames.count;
    int i0 = MIN(count - 1, MAX(0, (int)floor(fIdxF)));
    int i1 = looping ? ((i0 + 1) % count) : MIN(count - 1, i0 + 1);
    float frac = (float)(fIdxF - floor(fIdxF));

    int interval = i0;
    BOOL registered = seq.turnMotion != nil && i0 != i1;
    BOOL fromNext = frac >= .5f;
    if (registered) {
        if (fromNext) { i0 = i1; frac = 1 - frac; }
    } else if (frac >= .96f) {
        i0 = i1;
        frac = 0;
    }
    FishH3CompressedFrame *f0 = seq.frames[i0];
    size_t raw0 = (size_t)f0.w * (size_t)f0.h * 4;
    if (_decompScratchCap < raw0) {
        _decompScratchCap = raw0 + 4096;
        _decompScratch = (uint8_t *)realloc(_decompScratch, _decompScratchCap);
    }
    if (compression_decode_buffer(_decompScratch, raw0, (const uint8_t *)f0.lz4Data.bytes, f0.lz4Data.length, NULL, COMPRESSION_LZ4) != raw0) {
        return;
    }

    if (registered) {
        // Follow a single recorded drawing up to the half-frame. Occlusions
        // such as a closing eyelid never acquire a second translucent outline.
        if (frac > .01f) FishH3DrawTurnCel(&_canvas, f0, _decompScratch, seq.turnMotion, interval, fromNext, frac, liftPt);
        else FishP25DRenderReliefSequenceFrame(&_canvas, _decompScratch, f0.ox, f0.oy, f0.w, f0.h, 0, 0, 0, liftPt);
        return;
    }

    // Smooth 60fps sub-frame temporal blend when adjacent frames share bounding size (or blend in common box)
    FishH3CompressedFrame *f1 = seq.frames[i1];
    if (i1 != i0 && frac > 0.04f) {
        int minOx = MIN(f0.ox, f1.ox), minOy = MIN(f0.oy, f1.oy);
        int maxRx = MAX(f0.ox + f0.w, f1.ox + f1.w), maxBy = MAX(f0.oy + f0.h, f1.oy + f1.h);
        int uw = maxRx - minOx, uh = maxBy - minOy;
        size_t raw1 = (size_t)f1.w * (size_t)f1.h * 4;
        size_t rawU = (size_t)uw * (size_t)uh * 4;
        if (_decompScratchBCap < raw1 + rawU) {
            _decompScratchBCap = raw1 + rawU + 8192;
            _decompScratchB = (uint8_t *)realloc(_decompScratchB, _decompScratchBCap);
        }
        uint8_t *dec1 = _decompScratchB;
        uint8_t *uni  = _decompScratchB + raw1;
        if (compression_decode_buffer(dec1, raw1, (const uint8_t *)f1.lz4Data.bytes, f1.lz4Data.length, NULL, COMPRESSION_LZ4) == raw1) {
            memset(uni, 0, rawU);
            int w0_256 = (int)lrintf((1.0f - frac) * 256.0f);
            int w1_256 = 256 - w0_256;
            for (int y = 0; y < f0.h; y++) {
                const uint8_t *s0 = _decompScratch + (size_t)y * f0.w * 4;
                uint8_t *du = uni + ((size_t)(f0.oy - minOy + y) * uw + (f0.ox - minOx)) * 4;
                for (int x = 0; x < f0.w * 4; x++) du[x] = (uint8_t)((s0[x] * w0_256) >> 8);
            }
            for (int y = 0; y < f1.h; y++) {
                const uint8_t *s1 = dec1 + (size_t)y * f1.w * 4;
                uint8_t *du = uni + ((size_t)(f1.oy - minOy + y) * uw + (f1.ox - minOx)) * 4;
                for (int x = 0; x < f1.w * 4; x++) du[x] = (uint8_t)MIN(255, du[x] + ((s1[x] * w1_256) >> 8));
            }
            FishP25DRenderReliefSequenceFrame(&_canvas, uni, minOx, minOy, uw, uh, rYaw, rPitch, rRoll, liftPt);
            return;
        }
    }

    FishP25DRenderReliefSequenceFrame(&_canvas, _decompScratch, f0.ox, f0.oy, f0.w, f0.h, rYaw, rPitch, rRoll, liftPt);
}

- (void)renderLayeredCharacterAtTime:(double)now {
    double blinkAge = now - _blinkStart;
    float blinkAmt = (blinkAge >= 0.0 && blinkAge < 0.19) ? sinf((float)(blinkAge / 0.19 * M_PI)) : 0.0f;
    FishP25DRenderCharacter(&_canvas, &_p25dAssets, &_p25dSim, now,
                            CGPointMake(_lookX, _lookY), blinkAmt, (now < _happyPokeUntil), _isDragging);
}

- (void)renderCenterRestingAtTime:(double)now liftPt:(float)liftPt {
    FishH3ClipSequence *breatheSeq = [self clipNamed:@"idle_breathe"];
    if (breatheSeq.frames.count > 1 && !(now < _happyPokeUntil)) {
        double fIdxF = fmod(MAX(0.0, now) * breatheSeq.fps, (double)breatheSeq.frames.count);
        [self renderSequenceClip:breatheSeq frameFloat:fIdxF looping:YES
                       reliefYaw:0 reliefPitch:0 reliefRoll:0 liftPt:liftPt];
        return;
    }
    if (_p25dAssets.ready) {
        [self renderLayeredCharacterAtTime:now];
    } else {
        int breathPx = _isDragging ? -16 : (int)lrint(sin(now * 1.9) * 2.0);
        [self renderIdleWithLiveGazeAtTime:now liftPx:breathPx];
    }
}

- (void)renderRestingCharacterAtTime:(double)now liftPt:(float)liftPt {
    if (_p25dAssets.hasMultiView) {
        [self renderLayeredCharacterAtTime:now];
        return;
    }
    FishH3ClipSequence *leftSeq = [self clipNamed:@"look_left"];
    FishH3ClipSequence *rightSeq = [self clipNamed:@"look_right"];
    if (leftSeq.frames.count > 1 && rightSeq.frames.count > 1) {
        float absYaw = (float)fabs(_scrubYaw);
        float vLift = liftPt + (float)(-_lookY * 1.4);
        float turnW = (float)FishSmooth01((absYaw - 0.025f) / 0.14f);
        if (now < _happyPokeUntil && absYaw < 0.28f) {
            turnW *= 0.25f;
        }
        FishH3ClipSequence *tSeq = (_scrubYaw < 0.0) ? leftSeq : rightSeq;
        double fIdxF = (double)absYaw * (double)(tSeq.frames.count - 1);

        if (turnW <= 0.004f) {
            [self renderCenterRestingAtTime:now liftPt:vLift];
            return;
        }
        if (turnW >= 0.996f) {
            [self renderSequenceClip:tSeq frameFloat:fIdxF looping:NO
                           reliefYaw:0 reliefPitch:0 reliefRoll:0 liftPt:vLift];
            return;
        }

        size_t nBytes = (size_t)_canvas.width * (size_t)_canvas.height * 4;
        if (!_turnBlendBuf) _turnBlendBuf = (uint8_t *)malloc(nBytes);
        [self renderCenterRestingAtTime:now liftPt:vLift];
        memcpy(_turnBlendBuf, _canvas.rgba, nBytes);
        memset(_canvas.rgba, 0, nBytes);
        [self renderSequenceClip:tSeq frameFloat:fIdxF looping:NO
                       reliefYaw:0 reliefPitch:0 reliefRoll:0 liftPt:vLift];
        int tw256 = (int)lrintf(turnW * 256.0f);
        int cw256 = 256 - tw256;
        for (size_t i = 0; i < nBytes; i++) {
            _canvas.rgba[i] = (uint8_t)MIN(255, ((_canvas.rgba[i] * tw256 + _turnBlendBuf[i] * cw256 + 128) >> 8));
        }
        return;
    }

    [self renderCenterRestingAtTime:now liftPt:liftPt];
}

- (void)presentFaceStudyAtTime:(double)now {
    FishStudyTrack(&_faceStudy, &_canvas, now);
    FishStudyOutline(&_faceStudy, &_canvas);
    float work = FishSmooth01(_workTurnProgress);
    // Leave the four cursor extremes reachable even during the cranking loop.
    float yaw = _lookX + .36f*work*(1-fabs(_lookX));
    float pitch = _lookY - .22f*work*(1-fabs(_lookY));
    float roll = 0, actionClose = 0;
    double age = now - _blinkStart;
    float blink = age >= 0 && age < .22 ? sinf(M_PI*age/.22) : 0;
    if (_activeGesture != FishPuppetGestureNone && _gestureDuration > 0) {
        float phase = FishClamp01((now - _gestureStart) / _gestureDuration);
        float arc = sinf(M_PI*phase); arc *= arc;
        switch (_activeGesture) {
            case FishPuppetGestureBow:
                pitch += (-1-pitch)*arc;
                roll = -.16f*arc;
                actionClose = FishStudyEase((arc-.22f)/.58f);
                break;
            case FishPuppetGestureDoze:
                pitch += (-.54f-pitch)*arc;
                roll = .10f*arc;
                actionClose = FishStudyEase(arc/.38f);
                break;
            case FishPuppetGestureWave:
            case FishPuppetGestureCheer:
                pitch += (.40f-pitch)*arc;
                roll = .08f*arc;
                break;
            default: break;
        }
    }
    // An interrupted action relinquishes its pose over the same few frames as
    // a normal exit. Pointer motion already has its own time-based follow.
    double dt = now - _faceStudy.lastPose;
    float f = dt>0 && dt<.25 ? -expm1f(-20.f*dt) : 1;
    _faceStudy.lastPose = now;
    _faceStudy.actionYaw += (yaw-_lookX-_faceStudy.actionYaw)*f;
    _faceStudy.actionPitch += (pitch-_lookY-_faceStudy.actionPitch)*f;
    _faceStudy.actionRoll += (roll-_faceStudy.actionRoll)*f;
    _faceStudy.actionClose += (actionClose-_faceStudy.actionClose)*f;
    FishStudyDraw(&_faceStudy, &_canvas, FishClampSym(_lookX+_faceStudy.actionYaw,1),
                  FishClampSym(_lookY+_faceStudy.actionPitch,1), _faceStudy.actionRoll,
                  MAX(blink,_faceStudy.actionClose));
}

- (void)composeStageCanvasAtTime:(double)now {
    memset(_canvas.rgba, 0, (size_t)_canvas.width * (size_t)_canvas.height * 4);

    float liftPt = _isDragging ? 8.0f : 0.0f;
    double bounceAge = now - _bounceStart;
    if (bounceAge >= 0.0 && bounceAge < 0.45) {
        liftPt -= (float)(sin(bounceAge / 0.45 * M_PI * 2.0) * exp(-bounceAge * 5.0) * 3.0);
    }

    // Subtle cursor-reactive 2.5D relief perspective even during full-body action clips
    // (kept 0 on working_loop so the generator's stationary sockets & screen stay pixel-locked!)
    float seqYaw   = (float)(_lookX * 0.16) * (float)(1.0 - _workTurnProgress);
    float seqPitch = (float)(-_lookY * 0.10) * (float)(1.0 - _workTurnProgress);
    float seqRoll  = (float)(-_lookX * 0.04) * (float)(1.0 - _workTurnProgress);

    double activeWorkCycleFrac = 0.0;
    BOOL drewSequenceFrame = NO;

    if (_workTurnProgress >= 0.999) {
        FishH3ClipSequence *wLoop = [self clipNamed:@"working_loop"];
        if (wLoop.frames.count > 0) {
            double fIdxF = fmod(_workLoopPhaseTime * wLoop.fps, (double)wLoop.frames.count);
            activeWorkCycleFrac = fIdxF / (double)wLoop.frames.count;
            [self renderSequenceClip:wLoop frameFloat:fIdxF looping:YES reliefYaw:0 reliefPitch:0 reliefRoll:0 liftPt:liftPt];
            drewSequenceFrame = YES;
        }
    } else if (_workTurnProgress > 0.001) {
        FishH3ClipSequence *turnSeq = [self clipNamed:@"turn_to_work"];
        if (turnSeq.frames.count > 0) {
            // Hold the matching first cel until the resting mesh has handed
            // off. The recorded turn already contains its own perspective.
            double phase = MAX(0.0, (_workTurnProgress - FishWorkHandoffEnd) / (1 - FishWorkHandoffEnd));
            double fIdxF = phase * (double)(turnSeq.frames.count - 1);
            [self renderSequenceClip:turnSeq frameFloat:fIdxF looping:NO reliefYaw:0 reliefPitch:0 reliefRoll:0 liftPt:liftPt];
            drewSequenceFrame = YES;
        }
    } else if (_activeGesture != FishPuppetGestureNone) {
        NSString *cname = [self clipNameForGesture:_activeGesture];
        FishH3ClipSequence *gSeq = cname ? [self clipNamed:cname] : nil;
        if (gSeq.frames.count > 0) {
            double fIdxF = MAX(0.0, (now - _gestureStart) * gSeq.fps);
            [self renderSequenceClip:gSeq frameFloat:fIdxF looping:NO reliefYaw:seqYaw reliefPitch:seqPitch reliefRoll:seqRoll liftPt:liftPt];
            drewSequenceFrame = YES;
        }
    } else if (_activeLoopState != nil) {
        FishH3ClipSequence *lSeq = [self clipNamed:_activeLoopState];
        if (lSeq.frames.count > 0) {
            double fIdxF = fmod(MAX(0.0, now - _stateLoopStart) * lSeq.fps, (double)lSeq.frames.count);
            [self renderSequenceClip:lSeq frameFloat:fIdxF looping:YES reliefYaw:seqYaw reliefPitch:seqPitch reliefRoll:seqRoll liftPt:liftPt];
            drewSequenceFrame = YES;
        }
    }

    if (!drewSequenceFrame) {
        [self renderRestingCharacterAtTime:now liftPt:liftPt];
    } else if (_clipBlendWeight < 0.99f) {
        // Silky 0.16s cross-dissolve between live resting/turnaround pose and MiniMax H3 action clip!
        size_t nBytes = (size_t)_canvas.width * (size_t)_canvas.height * 4;
        if (!_blendCanvasBuf) _blendCanvasBuf = (uint8_t *)malloc(nBytes);
        memcpy(_blendCanvasBuf, _canvas.rgba, nBytes);
        memset(_canvas.rgba, 0, nBytes);
        [self renderRestingCharacterAtTime:now liftPt:liftPt];
        int cw256 = (int)lrintf(_clipBlendWeight * 256.0f);
        int pw256 = 256 - cw256;
        for (size_t i = 0; i < nBytes; i++) {
            _canvas.rgba[i] = (uint8_t)MIN(255, ((_canvas.rgba[i] * pw256 + _blendCanvasBuf[i] * cw256 + 128) >> 8));
        }
    }

    // ==================== NATIVE WORKSTATION OVERLAY (BATTERY + SPARKS + CORDS + 3-3-2-1 COOKERS) ====================
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef canvasCtx = CGBitmapContextCreate(_canvas.rgba, _canvas.width, _canvas.height, 8, _canvas.width * 4,
                                                   cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextSetShouldAntialias(canvasCtx, true);
    // Map bottom-up 312x416 pt coordinates into top-down _canvas.rgba (note CGBitmapContext uses bottom-up Y!)
    CGContextScaleCTM(canvasCtx, _canvas.scale, _canvas.scale);

    if (_workTurnProgress > 0.72 && !_isDragging) {
        float equipAlpha = (float)FishSmooth01((_workTurnProgress - 0.72) / 0.24);

        // 1. Live 0..5 Charging Sky-Cyan Battery Cells inside the Generator Screen Bezel!
        CGContextSaveGState(canvasCtx);
        CGContextSetAlpha(canvasCtx, equipAlpha);
        CGRect bezelInner = CGRectMake(239.4, 142.0, 22.8, 12.8);
        CGPathRef bp = CGPathCreateWithRoundedRect(bezelInner, 2.0, 2.0, NULL);
        CGContextAddPath(canvasCtx, bp);
        CGContextSetRGBFillColor(canvasCtx, 0.08, 0.16, 0.22, 0.96);
        CGContextFillPath(canvasCtx);
        CGPathRelease(bp);

        int filledCells = (_workTurnProgress >= 0.999) ? MIN(5, (int)floor(activeWorkCycleFrac * 6.0)) : 3;
        for (int c = 0; c < 5; c++) {
            CGRect cellRect = CGRectMake(240.9 + c * 4.0, 143.5, 3.1, 9.8);
            if (c < filledCells) {
                CGContextSetRGBFillColor(canvasCtx, 0.22, 0.86, 0.99, 1.0);
            } else {
                CGContextSetRGBFillColor(canvasCtx, 0.05, 0.10, 0.14, 1.0);
            }
            CGContextFillRect(canvasCtx, cellRect);
        }

        // Subtle crackling electric sparks at generator hub when actively cranking!
        if (_workTurnProgress >= 0.99) {
            CGPoint hubPt = CGPointMake(210.2, 141.5);
            for (int a = 0; a < 3; a++) {
                double slot = floor(now / 0.22 + a * 0.37);
                if (FishElecHash((int)slot * 31 + a * 7) < 0.45f) continue;
                float ang = FishElecHash((int)slot * 17 + a) * (float)M_PI * 2.0f;
                CGPoint p1 = CGPointMake(hubPt.x + cosf(ang) * 4.0f, hubPt.y + sinf(ang) * 4.0f);
                CGPoint p2 = CGPointMake(hubPt.x + cosf(ang + 0.35f) * 10.5f, hubPt.y + sinf(ang + 0.35f) * 10.5f);
                CGContextSetRGBStrokeColor(canvasCtx, (a == 2 ? 1.0 : 0.35), (a == 2 ? 0.85 : 0.90), (a == 2 ? 0.28 : 1.0), 0.88);
                CGContextSetLineWidth(canvasCtx, 1.5);
                CGContextMoveToPoint(canvasCtx, p1.x, p1.y);
                CGContextAddLineToPoint(canvasCtx, p2.x, p2.y);
                CGContextStrokePath(canvasCtx);
            }
        }
        CGContextRestoreGState(canvasCtx);

        // 2. Sagging Power Cords + Traveling Cyan Sparks from Generator's Exact AC Sockets to Active Cookers!
        CGPoint outlet0 = CGPointMake(242.6, 77.2);
        CGPoint outlet1 = CGPointMake(261.4, 77.6);
        CGPoint stripPt = CGPointMake(188.0, 44.0);
        if (_pots.count >= 3 || _powerUpgradeMask != 0) {
            FishDrawPowerCord(canvasCtx, outlet0, CGPointMake(stripPt.x + 14.0, stripPt.y + 4.0), now, 0.7f, equipAlpha);
            FishDrawQuadSprite(&_canvas, [self tex:@"power_strip"], stripPt, CGSizeMake(44.0, 34.0), CGPointMake(0.5, 0.5), 0, equipAlpha, NO);
        }
        for (NSUInteger i = 0; i < _pots.count; i++) {
            FishPotActor *pot = _pots[i];
            CGPoint srcPt = (_pots.count >= 3) ? stripPt : (i % 2 == 0 ? outlet0 : outlet1);
            FishDrawPowerCord(canvasCtx, srcPt, CGPointMake(pot.position.x + 14.0, pot.position.y - 10.0), now, (float)pot.cableSeed, equipAlpha);
        }
    }

    // 3. Foreground 3-3-2-1 Boiling Cookers & FishRiceBurst Bowls!
    NSArray<FishPotActor *> *sortedActors = [[_pots arrayByAddingObjectsFromArray:_bowls] sortedArrayUsingComparator:^NSComparisonResult(FishPotActor *a, FishPotActor *b) {
        return a.zOrder < b.zOrder ? NSOrderedAscending : (a.zOrder > b.zOrder ? NSOrderedDescending : NSOrderedSame);
    }];
    for (FishPotActor *actor in sortedActors) {
        if (actor.isRiceBowl) {
            double age = now - actor.popTime;
            if (actor.animateBurst && age >= 0.0 && age < 0.28) {
                float p = sinf((float)(age / 0.28 * M_PI));
                NSString *texName = [NSString stringWithFormat:@"cooker_%ld", (long)(actor.style % 5)];
                FishDrawQuadSprite(&_canvas, [self tex:texName], actor.position,
                                   CGSizeMake(46.0 * (1.0 + 0.12 * p), 43.0 * (1.0 - 0.10 * p)),
                                   CGPointMake(0.5, 0.45), 0, 1.0f, NO);
            } else {
                CGFloat hopLift = 0.0, sx = 1.0, sy = 1.0, rot = 0.0;
                if (actor.animateBurst && age >= 0.28 && age < 1.28) {
                    CGFloat hop = FishClamp01((age - 0.28) / 0.78);
                    hopLift = 38.0 * 4.0 * hop * (1.0 - hop);
                    CGFloat land = FishClamp01((age - 1.06) / 0.22);
                    CGFloat sq = 1.0 - 0.16 * sin(land * M_PI);
                    sx = 1.0 / sq; sy = sq;
                    rot = -0.18 * sin(hop * M_PI);
                }
                FishDrawQuadSprite(&_canvas, [self tex:@"rice_bowl"],
                                   CGPointMake(actor.position.x, actor.position.y + hopLift),
                                   CGSizeMake(50.0 * sx, 42.0 * sy),
                                   CGPointMake(0.5, 0.42), (float)rot, 1.0f, NO);
            }
            if (actor.animateBurst && age >= 0.0 && age <= 1.25) {
                FishDrawRiceBurstOverlay(canvasCtx, actor.position, age);
            }
        } else {
            for (int s = 0; s < 3; s++) {
                double cycle = fmod(now * 0.62 + s * 0.33 + actor.cableSeed * 0.17, 1.0);
                CGFloat sc = 0.50 + cycle * 0.70;
                float pAlpha = (float)(sin(cycle * M_PI) * 0.75);
                CGPoint pPos = CGPointMake(actor.position.x + (s - 1) * 5.5 + sin(cycle * 5.5 + s) * 2.8,
                                           actor.position.y + 18.0 + cycle * 24.0);
                FishDrawQuadSprite(&_canvas, [self tex:(s % 2 == 0 ? @"steam_puff_0" : @"steam_puff_1")],
                                   pPos, CGSizeMake(17.0 * sc, 16.0 * sc), CGPointMake(0.5, 0.5), 0, pAlpha, NO);
            }
            CGFloat rock = sin(now * 22.0 + actor.cableSeed) * 0.032;
            CGFloat pressure = pow(fmax(0.0, sin(now * 9.0 + actor.cableSeed)), 4.0);
            CGFloat liftY = fabs(sin(now * 16.0 + actor.cableSeed)) * 0.8 + pressure * 2.4;
            NSString *texName = [NSString stringWithFormat:@"cooker_%ld", (long)(actor.style % 5)];
            FishDrawQuadSprite(&_canvas, [self tex:texName],
                               CGPointMake(actor.position.x, actor.position.y + liftY),
                               CGSizeMake(46.0 * (1.0 - pressure * 0.03), 43.0 * (1.0 + pressure * 0.05)),
                               CGPointMake(0.5, 0.45), (float)rock, 1.0f, NO);
        }
    }

    CGContextRelease(canvasCtx);
    CGColorSpaceRelease(cs);
    if (_faceStudy.ready) {
        // Recorded actions translate the whole head. In a resting illustration
        // the jaw tracker also moves when different skin pixels become visible.
        _faceStudy.hairFollowsAnchor=drewSequenceFrame;
        [self presentFaceStudyAtTime:now];
    }
}

#pragma mark - AppKit Drawing

- (void)drawRect:(NSRect)dirtyRect {
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    if (!ctx) return;
    [self renderIntoContext:ctx bounds:self.bounds];
}

- (void)renderIntoContext:(CGContextRef)ctx bounds:(CGRect)bounds {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bmp = CGBitmapContextCreate(_canvas.rgba, _canvas.width, _canvas.height, 8, _canvas.width * 4,
                                             cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGImageRef frameImg = CGBitmapContextCreateImage(bmp);

    CGContextSaveGState(ctx);
    if (!_isDragging && !_faceStudy.ready) {
        // Subtle soft ground contact shadow ellipse beneath her planted feet (y = 46pt)
        CGFloat charX = 156.0 - 26.0 * _workTurnProgress;
        CGFloat sw = 76.0 + 18.0 * _workTurnProgress, sh = 11.0;
        CGContextSetRGBFillColor(ctx, 0.08, 0.11, 0.20, 0.15);
        CGContextFillEllipseInRect(ctx, CGRectMake(charX - sw * 0.5, 42.5, sw, sh));
        if (_workTurnProgress > 0.75) {
            CGFloat gw = 54.0, gh = 9.0;
            CGContextSetRGBFillColor(ctx, 0.08, 0.11, 0.20, 0.13 * (_workTurnProgress - 0.75) / 0.25);
            CGContextFillEllipseInRect(ctx, CGRectMake(248.0 - gw * 0.5, 43.0, gw, gh));
        }
    }

    if (_isDragging) {
        // Playful subtle pendulum tilt around top head ribbon when dragged across the screen!
        CGContextTranslateCTM(ctx, bounds.size.width * 0.5, bounds.size.height * 0.72);
        CGContextRotateCTM(ctx, sin(_simNow * 4.6) * 0.045);
        CGContextTranslateCTM(ctx, -bounds.size.width * 0.5, -bounds.size.height * 0.72);
    }

    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, bounds.size.width, bounds.size.height), frameImg);
    CGImageRelease(frameImg);
    CGContextRelease(bmp);
    CGColorSpaceRelease(cs);

    if (_activeGesture == FishPuppetGestureDoze && _workTurnProgress < 0.2) {
        double el = _simNow - _gestureStart;
        if (el > 0.55 && el < 2.25) {
            CGFloat bR = 6.0 + 2.2 * sin(_simNow * 2.6);
            CGRect bRect = CGRectMake(166.0, 174.0, bR * 2.0, bR * 2.0);
            CGContextSetRGBFillColor(ctx, 0.84, 0.95, 1.0, 0.62);
            CGContextSetRGBStrokeColor(ctx, 0.32, 0.58, 0.90, 0.88);
            CGContextSetLineWidth(ctx, 1.4);
            if (_faceStudy.ready) CGContextSetRGBStrokeColor(ctx, .33, .37, .43, .52);
            else CGContextFillEllipseInRect(ctx, bRect);
            CGContextStrokeEllipseInRect(ctx, bRect);
        }
    }
    CGContextRestoreGState(ctx);
}

#pragma mark - Hit Testing

- (NSString *)hitCookerTaskIDAtPoint:(CGPoint)pt {
    NSArray<FishPotActor *> *all = [[_pots arrayByAddingObjectsFromArray:_bowls] sortedArrayUsingComparator:^NSComparisonResult(FishPotActor *a, FishPotActor *b) {
        return a.zOrder > b.zOrder ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (FishPotActor *actor in all) {
        CGFloat dx = pt.x - actor.position.x;
        CGFloat dy = pt.y - actor.position.y;
        if (fabs(dx) <= 23.0 && dy >= -20.0 && dy <= 22.0) {
            return actor.chatID.length ? actor.chatID : (actor.taskID ?: @"");
        }
    }
    return nil;
}

- (BOOL)hitsOpaqueElementAtPoint:(CGPoint)pt {
    if ([self hitCookerTaskIDAtPoint:pt] != nil) return YES;
    int px = (int)lrint(pt.x * _canvas.scale);
    int py = _canvas.height - 1 - (int)lrint(pt.y * _canvas.scale);
    if (px >= 0 && px < _canvas.width && py >= 0 && py < _canvas.height) {
        int i = py * _canvas.width + px;
        return _canvas.rgba[i*4+3] >= 20 || (_faceStudy.ready && _faceStudy.hit[i] >= 20);
    }
    return NO;
}

@end
