// Nine painted 2D face views share a registered mesh. All dimensions below are
// in top-down image pixels except the vertices passed to the stage rasterizer.
#pragma once
#import "FishPseudo3DRig.h"
#import <simd/simd.h>

enum { FishStudyTile = 384, FishStudyGrid = 33, FishStudyNodes = 33 * 33,
       FishStudyViews = 9, FishStudyStrip = 148, FishStudyPatch = 260,
       FishStudyBrowTop = FishStudyTile/6, FishStudyBrowHeight = FishStudyTile/3 };

typedef struct {
    uint16_t rgba[4], brow;
} FishStudySample;

typedef struct {
    simd_double2 target, offset, velocity;
} FishStudyFringeLock;

typedef struct {
    BOOL ready, hasAnchor;
    int stripY[FishStudyViews], closure[FishStudyViews];
    float brow[FishStudyViews][2][2];
    FishTex2D *open, *lids;
    FishTex2D *bangs, *browAtlas;
    FishTex2D tipPaint;
    int16_t *tipProfiles;
    BOOL hasPitchTips;
    uint16_t browCells[FishStudyViews][(FishStudyGrid-1)*(FishStudyGrid-1)];
    int browCellCount[FishStudyViews];
    float noseX[FishStudyViews];
    FishTex2D paints[FishStudyViews];
    int16_t positions[FishStudyViews][FishStudyNodes][2];
    FishV15ProjVert2D vertices[FishStudyNodes];
    FishCanvas2D patch;
    FishStudySample *mixed;
    uint8_t *hit, *luma, *fringe;
    float anchorX, anchorY;
    float actionYaw, actionPitch, actionRoll, actionClose;
    double lastTrack, lastPose, hairTime;
    BOOL hairTracked, hairFollowsAnchor;
    simd_double2 hairAnchor;
    FishStudyFringeLock locks[3];
} FishFaceStudy;

static void FishStudyFree(FishFaceStudy *rig) {
    FishTexFree(rig->open);
    FishTexFree(rig->lids);
    FishTexFree(rig->bangs);
    FishTexFree(rig->browAtlas);
    free(rig->tipPaint.rgba);
    free(rig->tipProfiles);
    for (int k = 0; k < FishStudyViews; k++) free(rig->paints[k].rgba);
    free(rig->patch.rgba);
    free(rig->mixed);
    free(rig->hit);
    free(rig->luma);
    free(rig->fringe);
    memset(rig, 0, sizeof(*rig));
}

// Cache only face mesh cells whose bilinear footprint touches a brow stroke.
// The material uses the same face UVs, including the far brow at a quarter turn.
static void FishStudyIndexBrows(FishFaceStudy *rig) {
    const int N=FishStudyTile, H=FishStudyBrowHeight, G=FishStudyGrid;
    for (int k=0;k<FishStudyViews;k++) {
        const uint8_t *alpha=rig->browAtlas->rgba+4*k*N*H+3;
        for (int r=0;r<G-1;r++) for (int c=0;c<G-1;c++) {
            int cell=r*G+c, indices[]={cell,cell+1,cell+G,cell+G+1};
            int xmin=N,xmax=-1,ymin=H,ymax=-1;
            for (int j=0;j<4;j++) {
                const int16_t *uv=rig->positions[k][indices[j]];
                int x=floorf(uv[0]/32.f), y=floorf(uv[1]/32.f)-FishStudyBrowTop;
                xmin=MIN(xmin,x); xmax=MAX(xmax,x+1);
                ymin=MIN(ymin,y); ymax=MAX(ymax,y+1);
            }
            BOOL ink=NO;
            for (int y=MAX(0,ymin);!ink && y<=MIN(H-1,ymax);y++)
                for (int x=MAX(0,xmin);x<=MIN(N-1,xmax);x++)
                    if (alpha[4*(y*N+x)]) { ink=YES; break; }
            if (ink) rig->browCells[k][rig->browCellCount[k]++]=cell;
        }
    }
}

static BOOL FishStudyLoad(FishFaceStudy *rig, NSString *resources, int width, int height) {
    NSString *dir = [resources stringByAppendingPathComponent:@"face_study"];
    NSData *data = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"rig.json"]];
    NSDictionary *meta = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![meta isKindOfClass:NSDictionary.class] || [meta[@"version"] intValue] != 1 ||
        [meta[@"tile"] intValue] != FishStudyTile || [meta[@"grid"] intValue] != FishStudyGrid ||
        [meta[@"strip"] intValue] != FishStudyStrip || ![meta[@"stripY"] isKindOfClass:NSArray.class] ||
        [meta[@"stripY"] count] != FishStudyViews) return NO;
    if (![meta[@"brows"] isKindOfClass:NSArray.class] || [meta[@"brows"] count]!=FishStudyViews) return NO;
    for (int k = 0; k < FishStudyViews; k++) {
        NSArray *pair=meta[@"brows"][k];
        if (![pair isKindOfClass:NSArray.class] || pair.count!=2) return NO;
        for (int e=0;e<2;e++) {
            if (![pair[e] isKindOfClass:NSArray.class] || [pair[e] count]!=2) return NO;
            for (int j=0;j<2;j++) rig->brow[k][e][j]=[pair[e][j] floatValue];
        }
        rig->stripY[k] = [meta[@"stripY"][k] intValue];
        if (rig->stripY[k] < 0 || rig->stripY[k] > FishStudyTile - FishStudyStrip) return NO;
    }
    NSArray *noses = meta[@"noseX"];
    NSData *grid = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"positions.bin"]];
    if (grid.length != sizeof(rig->positions)) return NO;
    memcpy(rig->positions, grid.bytes, grid.length);
    rig->open = FishTexLoadPNG([dir stringByAppendingPathComponent:@"faces.png"]);
    rig->lids = FishTexLoadPNG([dir stringByAppendingPathComponent:@"lids.png"]);
    if (!rig->open || !rig->lids || rig->open->width != 3*FishStudyTile ||
        rig->open->height != 3*FishStudyTile || rig->lids->width != 3*FishStudyTile ||
        rig->lids->height != 12*FishStudyStrip) goto fail;
    for (int k = 0; k < FishStudyViews; k++) {
        FishTex2D *p = &rig->paints[k];
        p->width = p->height = FishStudyTile;
        p->rgba = malloc((size_t)p->width*p->height*4);
        if (!p->rgba) goto fail;
        for (int y = 0; y < p->height; y++) {
            size_t src = (size_t)(k/3*p->height+y)*rig->open->width + k%3*p->width;
            memcpy(p->rgba + y*p->width*4, rig->open->rgba + src*4, p->width*4);
        }
    }
    rig->patch = (FishCanvas2D){FishStudyPatch, FishStudyPatch, 1, calloc(FishStudyPatch*FishStudyPatch,4)};
    rig->mixed = calloc(FishStudyPatch*FishStudyPatch, sizeof(*rig->mixed));
    rig->hit = calloc((size_t)width*height, 1);
    rig->luma = malloc((size_t)width*height);
    rig->fringe = malloc((size_t)width*height);
    if (!rig->patch.rgba || !rig->mixed || !rig->hit || !rig->luma || !rig->fringe) goto fail;
    rig->bangs = FishTexLoadPNG([dir stringByAppendingPathComponent:@"front_hair.png"]);
    if (rig->bangs) {
        int w=rig->bangs->width, h=rig->bangs->height;
        NSData *tips=[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"front_hair_tips.bin"]];
        size_t profileBytes=(size_t)w*sizeof(int16_t);
        rig->hasPitchTips=tips.length==4*profileBytes;
        if (rig->hasPitchTips || tips.length==2*profileBytes) {
            rig->tipProfiles=malloc(tips.length);
            rig->tipPaint=(FishTex2D){w,h,malloc((size_t)w*h*4)};
            if (!rig->tipProfiles || !rig->tipPaint.rgba) goto fail;
            memcpy(rig->tipProfiles,tips.bytes,tips.length);
        }
    }
    rig->browAtlas = FishTexLoadPNG([dir stringByAppendingPathComponent:@"brows.png"]);
    if (rig->browAtlas && rig->browAtlas->width==FishStudyTile &&
        rig->browAtlas->height==FishStudyViews*FishStudyBrowHeight) {
        FishStudyIndexBrows(rig);
    } else {
        FishTexFree(rig->browAtlas);
        rig->browAtlas=NULL;
    }
    BOOL calibrated = [noses isKindOfClass:NSArray.class] && noses.count == FishStudyViews;
    const int bridge = (5*(FishStudyGrid-1)/8)*FishStudyGrid + (FishStudyGrid-1)/2;
    for (int k=0;k<FishStudyViews;k++) {
        // Existing face packs still have the registered point between the eyes.
        float nose = rig->positions[k][bridge][0]/32.f + (k%3-1)*17.f;
        if (calibrated && [noses[k] isKindOfClass:NSNumber.class]) {
            float measured = [noses[k] floatValue];
            if (measured>0 && measured<FishStudyTile) nose=measured;
        }
        rig->noseX[k]=nose;
    }
    return rig->ready = YES;
fail:
    FishStudyFree(rig);
    return NO;
}

static void FishStudySetClosure(FishFaceStudy *rig, int k, int level) {
    if (rig->closure[k] == level) return;
    FishTex2D *src = level ? rig->lids : rig->open;
    int y0 = rig->stripY[k];
    int sy = level ? (3*(level-1)+k/3)*FishStudyStrip : (k/3)*FishStudyTile+y0;
    for (int y = 0; y < FishStudyStrip; y++) {
        size_t pos = (size_t)(sy+y)*src->width+k%3*FishStudyTile;
        memcpy(rig->paints[k].rgba + (y0+y)*FishStudyTile*4, src->rgba + pos*4, FishStudyTile*4);
    }
    rig->closure[k] = level;
}

static float FishStudyEase(float t) {
    t = fminf(1, fmaxf(0, t));
    return t*t*(3-2*t);
}

// The resting eyes sit slightly above and left of the center of the pet window.
static float FishStudyPointerAxis(float value, float center) {
    float delta=fminf(1,fmaxf(-1,value))-center;
    float span=delta<0 ? 1+center : 1-center;
    return copysignf(fmaxf(0,fabsf(delta)-.09f)/(span-.09f),delta);
}

// Locate the moving jaw in the existing cel. The leading connected skin patch
// wins over disconnected hands and props even as the recorded bow crosses the stage.
static void FishStudyTrack(FishFaceStudy *rig, const FishCanvas2D *c, double now) {
    enum { X0=90, Y0=183, Step=3, W=142, H=131 };
    uint8_t skin[W*H];
    uint16_t queue[W*H];
    for (int y=0; y<H; y++) for (int x=0; x<W; x++) {
        const uint8_t *p=c->rgba+4*((Y0+y*Step)*c->width+X0+x*Step);
        skin[y*W+x] = p[3]>210 && p[0]>185 && p[1]>130 && p[2]>110 &&
            p[0]>p[1]+8 && p[0]>p[2]+14 && p[1]+8>p[2];
    }
    int best=0;
    float targetX=rig->hasAnchor ? rig->anchorX : 295, targetY=rig->hasAnchor ? rig->anchorY : 367;
    for (int i=0; i<W*H; i++) {
        if (!skin[i]) continue;
        int used=1, xmin=W, xmax=0, hist[H]={0};
        queue[0]=i; skin[i]=0;
        for (int j=0; j<used; j++) {
            int n=queue[j], x=n%W, y=n/W;
            xmin=MIN(xmin,x); xmax=MAX(xmax,x); hist[y]++;
            int nb[4]={x?n-1:-1, x+1<W?n+1:-1, y?n-W:-1, y+1<H?n+W:-1};
            for (int a=0; a<4; a++) if (nb[a]>=0 && skin[nb[a]]) {
                skin[nb[a]]=0; queue[used++]=nb[a];
            }
        }
        if (used<=MAX(best,125) || xmax-xmin<21) continue;
        best=used;
        int bottom=H-1, count=0;
        for (;bottom>0;bottom--) { count+=hist[bottom]; if (count*100>=used) break; }
        targetX=X0+(xmin+xmax)*(.5f*Step);
        targetY=Y0+bottom*Step-86;
    }
    double dt=now-rig->lastTrack;
    float follow=(!rig->hasAnchor || dt<=0 || dt>.25) ? 1 : -expm1f((float)(-36*dt));
    rig->anchorX+=(targetX-rig->anchorX)*follow;
    rig->anchorY+=(targetY-rig->anchorY)*follow;
    rig->hasAnchor=YES; rig->lastTrack=now;
}

// Extract the inside edge of existing ink and alpha silhouettes. Flat fills
// have zero coverage. A separate, original-alpha hit map retains torso dragging.
static void FishStudyOutline(FishFaceStudy *rig, FishCanvas2D *c) {
    int w=c->width, h=c->height;
    for (int i=0; i<w*h; i++) {
        const uint8_t *p=c->rgba+4*i;
        int a=p[3];
        rig->hit[i]=a;
        rig->luma[i]=(50*p[0]+161*p[1]+45*p[2]+235*(255-a)+128)>>8;
        rig->fringe[i]=(a>100 && p[2]>p[0]+8 && p[2]>=p[1]) ? 255 : 0;
    }
    for (int y=2; y<h-2; y++) for (int x=2; x<w-2; x++) {
        int i=y*w+x;
        uint8_t *p=c->rgba+4*i;
        int a=rig->hit[i];
        if (!a) continue;
        const uint8_t *v=rig->luma+i, *alpha=rig->hit+i;
        int avg=(v[-2]+v[2]+v[-2*w]+v[2*w]+v[-w-1]+v[w+1]+v[-w+1]+v[w-1]+4)/8;
        int aa=(alpha[-2]+alpha[2]+alpha[-2*w]+alpha[2*w])/4;
        int line=MIN(178, MAX(0,MAX((avg-v[0]-3)*5,(a-aa)*2)));
        line=MIN(line,a);
        p[0]=(85*line+127)/255; p[1]=(94*line+127)/255; p[2]=(109*line+127)/255; p[3]=line;
    }
    for (int y=0; y<h; y++) {
        if (y<2 || y+2>=h) memset(c->rgba+4*y*w,0,4*w);
        else { memset(c->rgba+4*y*w,0,8); memset(c->rgba+4*((y+1)*w-2),0,8); }
    }
}

// Warp the painted ink to one interpolated hem, including at diagonal poses.
static FishTex2D *FishStudyTipMaterial(FishFaceStudy *rig, float yaw, float pitch) {
    FishTex2D *src=rig->bangs, *dst=&rig->tipPaint;
    if ((!yaw && (!pitch || !rig->hasPitchTips)) || !rig->tipProfiles ||
        !src || src->width!=dst->width || src->height!=dst->height) return src;
    int w=src->width,h=src->height;
    const int16_t *front=rig->tipProfiles, *right=front+w;
    float turn=FishStudyEase(fabsf(yaw));
    float tilt=(1-turn)*FishStudyEase(fabsf(pitch));
    const int16_t *vertical=rig->hasPitchTips && tilt>0 ? front+(pitch>0 ? 2 : 3)*w : NULL;
    memcpy(dst->rgba,src->rgba,(size_t)w*h*4);
    for (int x=0;x<w;x++) {
        if (!front[x]) continue;
        float rest=front[x]/32.f, end=right[yaw<0 ? w-1-x : x]/32.f;
        if (rest<8 || rest>=h || end<8 || end>=h) continue;
        float start=fminf(.82f*(h-1),fminf(rest,end)-6);
        float edge=rest+(end-rest)*turn;
        if (vertical) {
            float pitchEdge=vertical[x]/32.f;
            if (pitchEdge>=8 && pitchEdge<h) {
                edge+=(pitchEdge-rest)*tilt;
                float pitchStart=fminf(.82f*(h-1),fminf(rest,pitchEdge)-6);
                start+=(pitchStart-start)*tilt;
            }
        }
        float scale=(rest-start)/(edge-start);
        for (int y=(int)ceilf(start);y<h;y++) {
            float sy=start+(y-start)*scale;
            uint8_t *p=dst->rgba+4*(y*w+x);
            if (sy>=h-1) { memset(p,0,4); continue; }
            int row=(int)sy;
            const uint8_t *a=src->rgba+4*(row*w+x),*b=a+4*w;
            float f=sy-row;
            for (int ch=0;ch<4;ch++) p[ch]=lrintf(a[ch]+f*(b[ch]-a[ch]));
        }
    }
    return dst;
}

// Exact damped spring over a linearly moving target. Velocity is in canvas
// pixels per second and survives a stop or reversal of the posed head.
static void FishStudyStepLock(FishStudyFringeLock *lock, simd_double2 target, double dt,
                              double frequency, double damping) {
    simd_double2 drive=(target-lock->target)/dt;
    double decay=damping*frequency, oscillation=frequency*sqrt(1-damping*damping);
    double envelope=exp(-decay*dt), c=envelope*cos(oscillation*dt);
    double s=envelope*sin(oscillation*dt)/oscillation;
    // Air drag gives a small trailing deflection even through a steady turn.
    simd_double2 steady=-.85*(2*damping/frequency)*drive;
    simd_double2 displacement=lock->offset-steady, velocity=lock->velocity-drive;
    lock->offset=steady+(c+decay*s)*displacement+s*velocity;
    lock->velocity=drive+(c-decay*s)*velocity-frequency*frequency*s*displacement;
    lock->target=target;
    if (simd_length_squared(drive)<.0001 && simd_length_squared(lock->offset)<.0004 &&
        simd_length_squared(lock->velocity)<.04) {
        lock->offset=lock->velocity=(simd_double2){0,0};
    }
}

static void FishStudyApplyFringeInertia(FishFaceStudy *rig, int cols, int rows, int ox, int oy) {
    if (!rig->hasAnchor) { rig->hairTracked=NO; return; }
    double dt=rig->lastTrack-rig->hairTime;
    simd_double2 anchor={rig->anchorX,rig->anchorY}, travel=anchor-rig->hairAnchor;
    BOOL reset=!rig->hairTracked || dt<0 || dt>.25 || simd_length_squared(travel)>80*80;
    simd_double2 targets[3];
    // Sample the three painted ends on the *posed*, still undeformed grid.
    // Express them relative to the face, independently of the integer patch origin.
    for (int k=0;k<3;k++) {
        int col=(1+4*k)*cols/10, row=k==1 ? rows-1 : rows-6;
        FishV15ProjVert2D tip=rig->vertices[row*(cols+1)+col];
        targets[k]=(simd_double2){ox+tip.x,oy+FishStudyPatch-tip.y}-anchor;
        if (simd_length_squared(targets[k]-rig->locks[k].target)>80*80) reset=YES;
    }
    rig->hairTime=rig->lastTrack;
    rig->hairAnchor=anchor;
    rig->hairTracked=YES;
    if (reset) {
        for (int k=0;k<3;k++) rig->locks[k]=(FishStudyFringeLock){.target=targets[k]};
        return;
    }
    simd_float2 shifts[3];
    BOOL moving=NO;
    for (int k=0;k<3;k++) {
        BOOL center=k==1;
        FishStudyFringeLock *lock=&rig->locks[k];
        // In turn_to_work the eyes hold from frame 22; the central forelock
        // swings back over the next eight frames. Shorter temple locks settle first.
        if (dt>0) {
            if (rig->hairFollowsAnchor) lock->target-=travel;
            FishStudyStepLock(lock,targets[k],dt,center ? 10.5 : 14.,center ? .49 : .56);
        }
        simd_float2 shift={(float)lock->offset.x,(float)(lock->offset.y*.68)};
        simd_float2 limit=center ? (simd_float2){19,11} : (simd_float2){14,8};
        shift/=sqrtf(1+simd_length_squared(shift/limit));
        // A strand that swings sideways also lifts slightly along its arc.
        shift.y-=shift.x*shift.x/(center ? 270.f : 200.f);
        shifts[k]=shift;
        moving|=simd_length_squared(shift)>0;
    }
    if (!moving) return;
    for (int i=0;i<(rows+1)*(cols+1);i++) {
        FishV15ProjVert2D *p=rig->vertices+i;
        float side=2*p->u-1, temple=FishStudyEase((fabsf(side)-.36f)/.34f);
        float root=.16f+.20f*side*side, end=.986f-.086f*temple;
        float along=fminf(1,fmaxf(0,(p->v-root)/(end-root)));
        float bend=FishStudyEase(along*along);
        simd_float2 swing=shifts[1]+temple*(shifts[side<0 ? 0 : 2]-shifts[1]);
        p->x+=bend*swing.x;
        p->y-=bend*swing.y;
    }
}

// Opposite yaw uses the same surface and reflected terminal contour keys.
static void FishStudyDrawBangs(FishFaceStudy *rig, FishCanvas2D *canvas,
                               float yaw, float pitch, float roll, const FishStudySample *face) {
    if (!rig->bangs) return;
    // Keep the original forehead mesh and subdivide its bottom four strips.
    // The turn in the last few pixels of a painted tip needs its own vertices.
    const int cols = 20, rows = 26;
    const float scale = .523f, cs = cosf(roll)*scale, sn = sinf(roll)*scale;
    float amount=fminf(1,fabsf(yaw)), tilt=fminf(1,fabsf(pitch));
    int pitchRow=pitch>0 ? 0 : 2;
    float nose[3], span[3], levelBrow[3], browPitch[3], slope[3];
    for (int col=0;col<3;col++) {
        int level=3+col, angled=3*pitchRow+col;
        const float (*a)[2]=rig->brow[level], (*b)[2]=rig->brow[angled];
        nose[col]=(1-tilt)*rig->noseX[level]+tilt*rig->noseX[angled];
        span[col]=(1-tilt)*(a[1][0]-a[0][0])+tilt*(b[1][0]-b[0][0]);
        levelBrow[col]=.5f*(a[0][1]+a[1][1]);
        browPitch[col]=tilt*(.5f*(b[0][1]+b[1][1])-levelBrow[col]);
        slope[col]=((1-tilt)*(a[1][1]-a[0][1])+tilt*(b[1][1]-b[0][1]))/fmaxf(1,span[col]);
    }
    float midNose=(nose[0]+nose[2])*.5f;
    float center=(1-amount)*nose[1]+amount*midNose-(FishStudyTile-1)*.5f;
    // The nose positions set the lateral travel of the body of the fringe.
    float travel=(nose[2]-nose[0])*.5f+.075f*span[1];
    float endCos=fmaxf(.72f,fminf(.98f,(span[0]+span[2])/(2*fmaxf(1,span[1]))));
    float cosYaw=sqrtf(1-amount*amount*(1-endCos*endCos));
    float browTravel=(1-amount)*browPitch[1]+amount*.5f*(browPitch[0]+browPitch[2]);
    float levelShift=(1-amount)*levelBrow[1]+amount*.5f*(levelBrow[0]+levelBrow[2])-levelBrow[1];
    // The up/down face paintings represent a 17-degree pitch from level.
    float angle=pitch*(17.f*(float)M_PI/180.f), pitchSin=sinf(angle), pitchCos=cosf(angle);
    float turnSlope=yaw*.5f*(slope[2]-slope[0]);
    int ox=(int)floorf(rig->anchorX-FishStudyPatch*.5f);
    int faceTop=(int)floorf(rig->anchorY-FishStudyPatch*.5f);
    int oy=faceTop-45;
    for (int r=0;r<=rows;r++) {
        float v=(r<=10 ? r : 10.f+(r-10)*.25f)/14.f;
        float follow=.42f+.58f*FishStudyEase(v);
        // The upper lock bows forward above the brow.
        float arch=FishStudyEase((v-.11f)/.29f)*FishStudyEase((.81f-v)/.39f);
        float tip=fminf(1,fmaxf(0,(v-.765f)/.221f));
        float templeTip=fminf(1,fmaxf(0,(v-.72f)/.205f));
        for (int col=0;col<=cols;col++) {
            float u=(float)col/cols, side=2*u-1;
            // The temple locks end higher up the material. Their tips turn
            // back toward the cheek on both sides, including in the front view.
            float temple=FishStudyEase((fabsf(side)-.40f)/.25f);
            float restX=side*(159.f-.21f*span[1]*temple*templeTip*templeTip);
            // Project the whole curved strip. Central strands sit furthest
            // forward, so the near side spreads out and the far side closes.
            float depth=travel*follow*(1-.52f*side*side);
            float centralLock=1-FishStudyEase((fabsf(side)-.44f)/.52f);
            float leadingEdge=.30f+.70f*FishStudyEase(.5f+yaw*side);
            depth+=.105f*span[1]*arch*centralLock*leadingEdge;
            // In the painted turn the central tip ends between the eyes. Its
            // tangent points back into the face as the lower edge narrows.
            depth-=.17f*span[1]*(1-temple)*tip*tip*tip;
            float x=center+restX*cosYaw+yaw*depth;
            float y=-272.f+v*289.f+levelShift*follow*.96f+restX*turnSlope*follow*.86f;
            // The cap is attached under the arched band. Project the face's
            // brow travel and the fringe's extra depth once each. The center
            // stands farther off the forehead than the two temple locks.
            float band=.055f+.20f*side*side;
            float height=fmaxf(0,v-band), along=height/(1-band);
            float arc=along*(2-along);
            float curl=.13f*(1-temple)*tip*tip*tip+.065f*temple*templeTip*templeTip;
            float relief=span[1]*(.74f*arc*(1-.63f*side*side)-curl);
            // The bowed view exposes a broader slice of the round upper cap.
            // Keep both attachments and the hanging ends registered.
            x-=pitchSin*.24f*restX*cosYaw*(4*along*(1-along));
            y+=browTravel*arc*(1-.18f*side*side)
               +(pitchCos-1)*289.f*height-pitchSin*cosYaw*relief;
            rig->vertices[r*(cols+1)+col]=(FishV15ProjVert2D){
                rig->anchorX-ox+cs*x-sn*y,
                FishStudyPatch-(rig->anchorY-oy+sn*x+cs*y),u,v,1};
        }
    }
    FishStudyApplyFringeInertia(rig,cols,rows,ox,oy);
    memset(rig->patch.rgba,0,FishStudyPatch*FishStudyPatch*4);
    FishV15DrawMeshGrid2D(&rig->patch,FishStudyTipMaterial(rig,yaw,pitch),rig->vertices,cols,rows);
    // The recorded headband occludes the roots in moving footage, too.
    for (int y=MAX(1,-oy+1); y<MIN(FishStudyPatch,canvas->height-oy-1); y++) {
        float root=rig->hasAnchor ? FishStudyEase((rig->anchorY-oy-y-72)/21.f) : 0;
        int faceY=y+oy-faceTop;
        const FishStudySample *faceRow=face && faceY>=0 ? face+faceY*FishStudyPatch : NULL;
        for (int x=MAX(1,-ox+1); x<MIN(FishStudyPatch,canvas->width-ox-1); x++) {
            const uint8_t *src=rig->patch.rgba+4*(y*FishStudyPatch+x);
            if (!src[3]) continue;
            int i=(oy+y)*canvas->width+ox+x;
            float coverage=1;
            if (root>0) {
                int ink=0;
                for (int dy=-1;dy<=1;dy++) for (int dx=-1;dx<=1;dx++) {
                    int neighbor=i+dy*canvas->width+dx;
                    ink+=(rig->fringe[neighbor] && rig->luma[neighbor]<170);
                }
                coverage-=root*(1-ink/9.f);
            }
            int a=lrintf(src[3]*coverage);
            uint8_t *dst=canvas->rgba+4*i;
            // Transmit the facial brow stroke through the colored hair. Only
            // the hair's RGB contribution changes, even at a translucent edge.
            float tint=faceRow ? 1.f-.48f*faceRow[x].brow/(256.f*255.f) : 1.f;
            for (int ch=0;ch<3;ch++) dst[ch]=lrintf(src[ch]*tint*coverage)+(dst[ch]*(255-a)+127)/255;
            dst[3]=a+(dst[3]*(255-a)+127)/255;
        }
    }
}

static inline int FishStudyMaterialWeight(int key, int wx, int wy) {
    int both=(wx*wy+128)>>8;
    int row=(key&2) ? wy : 256-wy;
    int right=(key&2) ? both : wx-both;
    return (key&1) ? right : row-right;
}

static void FishStudyRegisterBrows(FishFaceStudy *rig, int k, int key,
                                   const int *wx, const int *wy) {
    const int P=FishStudyPatch, G=FishStudyGrid, N=FishStudyTile, H=FishStudyBrowHeight;
    FishTex2D strip={N,H,rig->browAtlas->rgba+4*k*N*H};
    memset(rig->patch.rgba,0,P*P*4);
    int top=P,bottom=0;
    for (int i=0;i<rig->browCellCount[k];i++) {
        int cell=rig->browCells[k][i], indices[]={cell,cell+1,cell+G,cell+G+1};
        FishV15ProjVert2D v[4];
        for (int j=0;j<4;j++) {
            v[j]=rig->vertices[indices[j]];
            v[j].v=(rig->positions[k][indices[j]][1]/32.f-FishStudyBrowTop)/(H-1);
            float y=P-v[j].y;
            top=MIN(top,(int)floorf(y)); bottom=MAX(bottom,(int)ceilf(y));
        }
        FishV15DrawTriangle2D(&rig->patch,&strip,v[0],v[1],v[3]);
        FishV15DrawTriangle2D(&rig->patch,&strip,v[0],v[3],v[2]);
    }
    for (int y=MAX(0,top);y<MIN(P,bottom);y++) for (int x=0;x<P;x++) {
        int i=y*P+x, alpha=rig->patch.rgba[4*i+3];
        if (alpha) rig->mixed[i].brow+=alpha*FishStudyMaterialWeight(key,wx[x],wy[y]);
    }
}

static void FishStudyDraw(FishFaceStudy *rig, FishCanvas2D *c, float yaw, float pitch,
                          float roll, float blink) {
    const int N=FishStudyTile, P=FishStudyPatch;
    int col=yaw<0 ? 0 : 2, row=pitch>0 ? 0 : 2;
    int keys[4]={4,3+col,3*row+1,3*row+col};
    float x=fminf(1,fabsf(yaw)), y=fminf(1,fabsf(pitch));
    float geo[4]={(1-x)*(1-y),x*(1-y),(1-x)*y,x*y};
    // Feather the two registered materials across the turning cheek. At the
    // midpoint each outer eye retains one painting while the bridge blends.
    int wx[FishStudyPatch], wy[FishStudyPatch];
    for (int i=0;i<P;i++) {
        float horizontal=fminf(1,fmaxf(0,.5f+(i-P*.5f)*(yaw<0 ? -1 : 1)/156.f));
        float vertical=fminf(1,fmaxf(0,.5f+(i-P*.5f)*(pitch>0 ? -1 : 1)/148.f));
        wx[i]=lrintf(256*FishStudyEase((x-(.255f+.28f*horizontal))/.21f));
        wy[i]=lrintf(256*FishStudyEase((y-(.28f+.14f*vertical))/.30f));
    }
    const float scale=.523f, cs=cosf(roll)*scale, sn=sinf(roll)*scale;
    int ox=(int)floorf(rig->anchorX-P/2), oy=(int)floorf(rig->anchorY-P/2);
    float cx=rig->anchorX-ox, cy=rig->anchorY-oy;
    float bx[2]={0}, by[2]={0};
    for (int e=0;e<2;e++) {
        float dx=0,dy=0;
        for (int j=0;j<4;j++) {
            dx+=geo[j]*rig->brow[keys[j]][e][0]; dy+=geo[j]*rig->brow[keys[j]][e][1];
        }
        dx-=(N-1)*.5f; dy-=(N-1)*.5f;
        bx[e]=cx+cs*dx-sn*dy; by[e]=cy+sn*dx+cs*dy;
    }
    for (int i=0;i<FishStudyNodes;i++) {
        float dx=0,dy=0;
        for (int j=0;j<4;j++) {
            const int16_t *pt=rig->positions[keys[j]][i];
            dx+=geo[j]*pt[0]; dy+=geo[j]*pt[1];
        }
        dx=dx/32.f-(N-1)*.5f; dy=dy/32.f-(N-1)*.5f;
        rig->vertices[i].x=cx+cs*dx-sn*dy;
        rig->vertices[i].y=P-(cy+sn*dx+cs*dy);
        rig->vertices[i].invW=1;
    }
    const size_t channels=(size_t)P*P*4;
    int level=(int)lrintf(fminf(1,fmaxf(0,blink))*4);
    memset(rig->mixed,0,(size_t)P*P*sizeof(*rig->mixed));
    for (int j=0;j<4;j++) {
        if (((j&1) ? MAX(wx[0],wx[P-1])==0 : MIN(wx[0],wx[P-1])==256) ||
            ((j&2) ? MAX(wy[0],wy[P-1])==0 : MIN(wy[0],wy[P-1])==256)) continue;
        int k=keys[j];
        FishStudySetClosure(rig,k,level);
        memset(rig->patch.rgba,0,channels);
        for (int i=0;i<FishStudyNodes;i++) {
            rig->vertices[i].u=rig->positions[k][i][0]/(32.f*(N-1));
            rig->vertices[i].v=rig->positions[k][i][1]/(32.f*(N-1));
        }
        FishV15DrawMeshGrid2D(&rig->patch,&rig->paints[k],rig->vertices,FishStudyGrid-1,FishStudyGrid-1);
        for (int py=0;py<P;py++) for (int px=0;px<P;px++) {
            int w=FishStudyMaterialWeight(j,wx[px],wy[py]);
            size_t i=py*P+px;
            for (int ch=0;ch<4;ch++) rig->mixed[i].rgba[ch]+=w*rig->patch.rgba[4*i+ch];
        }
        if (rig->bangs && rig->browAtlas) FishStudyRegisterBrows(rig,k,j,wx,wy);
    }
    for (int y=MAX(0,-oy);y<MIN(P,c->height-oy);y++) for (int x=MAX(0,-ox);x<MIN(P,c->width-ox);x++) {
        const uint16_t *m=rig->mixed[y*P+x].rgba;
        if (!m[3]) continue;
        int i=(oy+y)*c->width+ox+x, a=(m[3]+128)>>8;
        uint8_t *p=c->rgba+i*4;
        // Retain only the fringe's original ink over the forehead. Its lower
        // edge fades before the new eyes; no source eye paint enters the face.
        float brow=by[0]+(by[1]-by[0])*fminf(1.2f,fmaxf(-.2f,(x-bx[0])/fmaxf(1,bx[1]-bx[0])));
        // A soft forehead mask follows the painted brows through pitch and roll.
        float temple=fmaxf(0,fmaxf(bx[0]-x,x-bx[1]));
        float fromBrow=y-brow-fminf(18,.38f*temple);
        float visible=FishStudyEase((fromBrow+29)/27.f);
        if (visible<=0) continue;
        int faceA=(int)lrintf(a*visible);
        int fringe=(!rig->bangs && rig->fringe[i]) ? (int)lrintf(p[3]*.50f*FishStudyEase((cy+13-y)/19.f)*visible) : 0;
        for (int ch=0;ch<4;ch++) {
            int color=(int)lrintf(((m[ch]+128)>>8)*visible)+(p[ch]*(255-faceA)+127)/255;
            int ink=(int[]){85,94,109,255}[ch];
            p[ch]=(color*(255-fringe)+ink*fringe+127)/255;
        }
        rig->hit[i]=MAX(rig->hit[i],faceA);
    }
    FishStudyDrawBangs(rig,c,yaw,pitch,roll,rig->browAtlas ? rig->mixed : NULL);
}
