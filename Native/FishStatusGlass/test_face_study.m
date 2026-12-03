// Render the installed atlas through the same native mesh and outline passes
// used by the desktop pet. An optional output directory receives review frames.
#import <AppKit/AppKit.h>
#import "FishFaceStudy.h"

static void Require(BOOL ok, NSString *message) {
    if (!ok) { fprintf(stderr,"FAIL %s\n",message.UTF8String); exit(1); }
}
static void Save(FishCanvas2D *c, NSString *path) {
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(c->rgba,c->width,c->height,8,c->width*4,space,
                                           kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGImageRef im=CGBitmapContextCreateImage(ctx);
    CGImageDestinationRef file=CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],CFSTR("public.png"),1,NULL);
    CGImageDestinationAddImage(file,im,NULL); Require(CGImageDestinationFinalize(file),@"save frame");
    CFRelease(file); CGImageRelease(im); CGContextRelease(ctx); CGColorSpaceRelease(space);
}
static CGPoint Draw(FishFaceStudy *rig,FishCanvas2D *c,float x,float y,float blink,NSString *path,int *bluePixels) {
    memset(c->rgba,0,c->width*c->height*4);
    FishStudyOutline(rig,c);
    FishStudyDraw(rig,c,x,y,0,blink);
    double cx=0,cy=0; int count=0;
    for(int j=0;j<c->height;j++) for(int i=0;i<c->width;i++) {
        const uint8_t *p=c->rgba+4*(j*c->width+i);
        Require(MAX(MAX(p[0],p[1]),p[2])<=p[3], @"premultiplied face pixel");
        if(p[3]>205 && p[2]>p[0]+20 && p[2]>p[1]+4 && p[1]>45) {
            cx+=i; cy+=j; count++;
        }
    }
    if (path) Save(c,path);
    if (bluePixels) *bluePixels=count;
    return CGPointMake(cx/MAX(count,1),cy/MAX(count,1));
}

static int HairLuma(const uint8_t *p) {
    return (54*p[0]+183*p[1]+19*p[2])>>8;
}

static void CheckFringe(FishFaceStudy *rig,FishCanvas2D *c,NSString *dir) {
    FishTex2D *hair=rig->bangs;
    int w=hair->width, h=hair->height;
    // The entire brow-height band must have three painted locks separated by
    // two clear openings. Even a single connected brow stroke bridges a gap.
    for (int y=.635*h;y<.82*h;y++) {
        int runs=0; BOOL inLock=NO;
        for (int x=0;x<w;x++) {
            int a=hair->rgba[4*(y*w+x)+3];
            if (a>128 && !inLock) { runs++; inLock=YES; }
            if (a<10) inLock=NO;
        }
        Require(runs==3,@"both forehead openings expose the independent face layer");
    }
    int crownMarks=0;
    for (int y=.135*h;y<.315*h;y++) for (int x=.265*w;x<.74*w;x++) {
        int i=4*(y*w+x), step=4*w*6;
        const uint8_t *p=hair->rgba+i;
        if (p[3]>245 && p[3-step]>245 && p[3+step]>245 &&
            HairLuma(p-step)+HairLuma(p+step)-2*HairLuma(p)>26) crownMarks++;
    }
    Require(crownMarks<20,@"no pair of brow-shaped strokes on the crown");

    const size_t bytes=c->width*c->height*4;
    uint8_t *left=malloc(bytes);
    for (int row=0;row<3;row++) for (int j=1;j<=4;j++) {
        float yaw=j*.25f, pitch=1-row;
        memset(c->rgba,0,bytes); FishStudyDrawBangs(rig,c,-yaw,pitch,0,NULL);
        memcpy(left,c->rgba,bytes);
        if (dir && row==1 && j==4) Save(c,[dir stringByAppendingPathComponent:@"hair-left.png"]);
        memset(c->rgba,0,bytes); FishStudyDrawBangs(rig,c,yaw,pitch,0,NULL);
        if (dir && row==1 && j==4) Save(c,[dir stringByAppendingPathComponent:@"hair-right.png"]);
        float axis=(1-yaw)*rig->noseX[3*row+1]+yaw*.5f*(rig->noseX[3*row]+rig->noseX[3*row+2]);
        float plane=rig->anchorX+.523f*(axis-(FishStudyTile-1)*.5f);
        double total=0, common=0, lowTotal=0, lowCommon=0;
        for (int y=0;y<c->height;y++) for (int x=0;x<c->width;x++) {
            float sx=2*plane-1-x;
            int a=floorf(sx);
            if (a<0 || a+1>=c->width) continue;
            const uint8_t *pair=left+4*(y*c->width+a);
            float flip=pair[3]+(pair[7]-pair[3])*(sx-a);
            float current=c->rgba[4*(y*c->width+x)+3];
            total+=fmaxf(current,flip); common+=fminf(current,flip);
            if (y>rig->anchorY-39) {
                lowTotal+=fmaxf(current,flip); lowCommon+=fminf(current,flip);
            }
        }
        Require(total>0 && common/total>.965,@"the complete fringe mirrors at matched left/right angles");
        Require(lowTotal>0 && lowCommon/lowTotal>.94,@"the openings and all three hanging locks mirror");
    }
    free(left);
    if (dir) {
        memset(c->rgba,0,bytes); FishStudyDrawBangs(rig,c,0,0,0,NULL);
        Save(c,[dir stringByAppendingPathComponent:@"hair-front.png"]);
    }
}

static float FringeBandCenter(FishCanvas2D *c, int top, int bottom) {
    double mass=0, moment=0;
    for (int y=top;y<=bottom;y++) for (int x=0;x<c->width;x++) {
        int a=c->rgba[4*(y*c->width+x)+3];
        mass+=a; moment+=(x+.5)*a;
    }
    Require(mass>100,@"the measured band contains hair pigment");
    return moment/mass;
}

static void CheckFringePitch(FishFaceStudy *rig, FishCanvas2D *c) {
    FishTex2D *hair=rig->bangs;
    Require(rig->hasPitchTips,@"both registered vertical hems load");
    for (int step=-4;step<=4;step++) {
        float pitch=step*.25f;
        const FishTex2D *paint=FishStudyTipMaterial(rig,0,pitch);
        const int16_t *key=rig->tipProfiles+(pitch>0 ? 2 : 3)*paint->width;
        for (int i=1;i<=3;i++) {
            int x=paint->width/2+i*paint->width/24;
            int y=paint->height-2;
            const uint8_t *pixel=paint->rgba+4*(y*paint->width+x);
            while (y>0 && pixel[3]<128) { y--; pixel-=4*paint->width; }
            float rest=rig->tipProfiles[x]/32.f;
            float edge=y+(pixel[3]-127.5f)/fmaxf(1,pixel[3]-pixel[4*paint->width+3]);
            float expected=rest+FishStudyEase(fabsf(pitch))*(key[x]/32.f-rest);
            Require(fabsf(edge-expected)<.85f,@"the painted edge follows its interpolated pitch contour");
        }
    }
    // Measure the actual painted hem against the eyes of the same uncovered
    // face. A fringe that simply follows the brows retreats from a bowed face.
    for (int side=-2;side<=2;side++) {
        float yaw=side*.5f, clearance[9];
        int minRoot=c->height,maxRoot=-1;
        for (int step=0;step<9;step++) {
            float pitch=(step-4)*.25f;
            rig->bangs=NULL;
            CGPoint eyes=Draw(rig,c,yaw,pitch,0,nil,NULL);
            rig->bangs=hair;
            memset(c->rgba,0,(size_t)c->width*c->height*4);
            FishStudyDrawBangs(rig,c,yaw,pitch,0,NULL);
            int root=c->height,tip=-1;
            for (int y=0;y<c->height;y++) for (int x=0;x<c->width;x++) {
                if (c->rgba[4*(y*c->width+x)+3]<128) continue;
                root=MIN(root,y); tip=MAX(tip,y);
            }
            Require(tip>root,@"the visible fringe spans the forehead");
            minRoot=MIN(minRoot,root); maxRoot=MAX(maxRoot,root);
            clearance[step]=eyes.y-tip;
            if (step) {
                float delta=clearance[step]-clearance[step-1];
                Require(delta>=-.25f && delta<7,@"the hem clears the eyes smoothly as the chin rises");
            }
        }
        Require(maxRoot-minRoot<=3,@"the crown stays tucked against the band throughout pitch");
        Require(clearance[4]-clearance[0]>3 && clearance[8]-clearance[4]>7,
                @"bowing brings the tips closer to the eyes and lifting opens the forehead");
    }
}

static void CheckInwardTips(FishFaceStudy *rig,FishCanvas2D *c) {
    FishTex2D *hair=rig->bangs;
    Require(rig->tipProfiles && rig->tipPaint.rgba,@"registered tip contours load");
    for (int sign=-1;sign<=1;sign+=2) {
        const FishTex2D *paint=FishStudyTipMaterial(rig,sign,0);
        for (int y=.94*hair->height;y<.98*hair->height;y++) {
            int runs=0; BOOL inside=NO;
            for (int x=.30*hair->width;x<.70*hair->width;x++) {
                BOOL ink=paint->rgba[4*(y*paint->width+x)+3]>125;
                if (ink && !inside) runs++;
                inside=ink;
            }
            Require(runs==1,@"the turned central lock tapers to a single continuous point");
        }
    }
    FishTex2D lock={hair->width,hair->height,calloc((size_t)hair->width*hair->height,4)};
    // Below the two openings the three locks can be measured independently.
    for (int strand=-1;strand<=1;strand++) {
        memset(lock.rgba,0,(size_t)lock.width*lock.height*4);
        for (int y=.735*lock.height;y<lock.height;y++) for (int x=0;x<lock.width;x++) {
            float u=(float)x/(lock.width-1);
            if ((u<.25f ? -1 : u>.75f ? 1 : 0)!=strand) continue;
            int i=4*(y*lock.width+x);
            memcpy(lock.rgba+i,hair->rgba+i,4);
        }
        rig->bangs=&lock;
        for (int row=0;row<3;row++) for (int half=-2;half<=2;half++) {
            memset(c->rgba,0,(size_t)c->width*c->height*4);
            FishStudyDrawBangs(rig,c,half*.5f,1-row,0,NULL);
            int bottom=-1;
            for (int y=0;y<c->height;y++) for (int x=0;x<c->width;x++)
                if (c->rgba[4*(y*c->width+x)+3]>96) bottom=y;
            Require(bottom>=19,@"the strand ends inside the canvas");
            float tip=FringeBandCenter(c,bottom-1,bottom);
            float neck=FringeBandCenter(c,bottom-7,bottom-5);
            float body=FringeBandCenter(c,bottom-17,bottom-14);
            if (strand) {
                Require(strand*(neck-tip)>1,@"each temple tip points back toward its own cheek");
            } else if (half) {
                int sign=half<0 ? -1 : 1;
                Require(sign*(neck-tip)>1 && sign*(body-tip)>2,@"the final tangent turns back toward the bridge");
                if (abs(half)==2) {
                    int k=3*row+1+sign, near=sign<0;
                    float a=rig->brow[k][near][0], b=rig->brow[k][1-near][0];
                    float sourceX=(tip-rig->anchorX)/.523f+(FishStudyTile-1)*.5f;
                    float fraction=(sourceX-a)/(b-a);
                    Require(fraction>.25f && fraction<.80f,@"the curled tip ends between the near and far eyes");
                }
            }
        }
    }
    rig->bangs=hair;
    free(lock.rgba);
}

static void CheckFringeProfile(FishFaceStudy *rig, FishCanvas2D *c) {
    FishTex2D *hair=rig->bangs;
    FishTex2D marks={hair->width,hair->height,calloc((size_t)hair->width*hair->height,4)};
    // Follow three points down the same painted lock in the actual raster.
    // Remove rigid travel and tilt by measuring the middle against the chord.
    const float heights[]={.15f,.45f,.90f};
    for (int sign=-1;sign<=1;sign+=2) {
        memset(marks.rgba,0,(size_t)marks.width*marks.height*4);
        int sx=lrintf((.5f+sign*.11f)*(marks.width-1));
        for (int j=0;j<3;j++) {
            int sy=lrintf(heights[j]*(marks.height-1));
            for (int y=sy-2;y<=sy+2;y++) for (int x=sx-2;x<=sx+2;x++) {
                int i=4*(y*marks.width+x);
                marks.rgba[i+j]=marks.rgba[i+3]=hair->rgba[i+3];
            }
        }
        rig->bangs=&marks;
        for (int pitch=-1;pitch<=1;pitch++) {
            double previous=0;
            for (int step=0;step<=4;step++) {
                memset(c->rgba,0,(size_t)c->width*c->height*4);
                FishStudyDrawBangs(rig,c,sign*step*.25f,pitch,0,NULL);
                double mass[3]={0},cx[3]={0},cy[3]={0};
                for (int y=0;y<c->height;y++) for (int x=0;x<c->width;x++) {
                    const uint8_t *p=c->rgba+4*(y*c->width+x);
                    for (int j=0;j<3;j++) {
                        mass[j]+=p[j]; cx[j]+=x*p[j]; cy[j]+=y*p[j];
                    }
                }
                for (int j=0;j<3;j++) {
                    Require(mass[j]>500,@"all three hair markers stay on the projected lock");
                    cx[j]/=mass[j]; cy[j]/=mass[j];
                }
                double length=cy[2]-cy[0], along=(cy[1]-cy[0])/length;
                double bow=sign*(cx[1]-(cx[0]+along*(cx[2]-cx[0])));
                if (!step) Require(fabs(bow)<1,@"straight-on projection preserves the frontal painting");
                else Require(bow>previous+.45 && bow<previous+4,@"the forehead arc develops smoothly through each quarter turn");
                if (step==4) Require(bow>.04*length && bow<.10*length,@"the lock bows out above the brow and returns at the tip");
                previous=bow;
            }
        }
    }
    rig->bangs=hair;
    free(marks.rgba);
}

static void CheckBrowTransmission(FishFaceStudy *rig, FishCanvas2D *c) {
    FishTex2D *atlas=rig->browAtlas;
    Require(atlas && atlas->rgba,@"independent eyebrow atlas loads");
    const float poses[][4]={
        {-1,1,0,0},{0,1,0,0},{1,1,0,0},{-1,0,0,0},{0,0,0,0},{1,0,0,0},
        {-1,-1,0,0},{0,-1,0,0},{1,-1,0,0},
        {-.47f,.52f,-.16f,.5f},{.51f,-.48f,.19f,1},{0,0,0,1}
    };
    const size_t bytes=c->width*c->height*4;
    int ox=floorf(rig->anchorX-FishStudyPatch*.5f),oy=floorf(rig->anchorY-FishStudyPatch*.5f);
    for (unsigned k=0;k<sizeof(poses)/sizeof(poses[0]);k++) { @autoreleasepool {
        const float *p=poses[k];
        rig->browAtlas=NULL;
        memset(c->rgba,0,bytes); FishStudyDraw(rig,c,p[0],p[1],p[2],p[3]);
        NSData *opaque=[NSData dataWithBytes:c->rgba length:bytes];
        rig->browAtlas=atlas;
        memset(c->rgba,0,bytes); FishStudyDraw(rig,c,p[0],p[1],p[2],p[3]);
        NSData *through=[NSData dataWithBytes:c->rgba length:bytes];
        memset(c->rgba,0,bytes); FishStudyDrawBangs(rig,c,p[0],p[1],p[2],NULL);
        int strong=0, darkInk=0, perBrow[2]={0,0};
        for (int y=0;y<c->height;y++) for (int x=0;x<c->width;x++) {
            int i=4*(y*c->width+x),ha=c->rgba[i+3];
            const uint8_t *before=(const uint8_t *)opaque.bytes+i,*after=(const uint8_t *)through.bytes+i;
            Require(before[3]==after[3],@"brow transmission preserves hair and face opacity");
            if (!ha) Require(!memcmp(before,after,4),@"exposed brows and open gaps retain their original pixels");
            int delta=HairLuma(before)-HairLuma(after);
            if (delta<9) continue;
            int fx=x-ox,fy=y-oy;
            Require(fx>=0 && fy>=0 && fx<FishStudyPatch && fy<FishStudyPatch,@"registered brow inside face");
            const uint16_t *ink=rig->mixed[fy*FishStudyPatch+fx].rgba;
            Require(ink[3]>240*256 && ink[1]<215*256,@"transmitted mark coincides with the antialiased painted stroke");
            darkInk+=ink[1]<195*256;
            if (k<9) {
                float sx=(x+.5f-rig->anchorX)/.523f+(FishStudyTile-1)*.5f;
                float sy=(y+.5f-rig->anchorY)/.523f+(FishStudyTile-1)*.5f;
                BOOL nearBrow=NO;
                for (int e=0;e<2;e++) {
                    if (fabsf(sx-rig->brow[k][e][0])<55 && fabsf(sy-rig->brow[k][e][1])<37) {
                        nearBrow=YES; perBrow[e]++;
                    }
                }
                Require(nearBrow,@"eyes, cheeks, and crown do not show through the hair");
            }
            strong++;
        }
        Require(strong>24 && darkInk>.85*strong,@"covered eyebrow strokes are legible through the hair in every pose");
        if (k<9) Require(perBrow[0]>5 && perBrow[1]>5,@"both painted brows show through at each authored angle");
    }}
}

static void DrawTimedFringe(FishFaceStudy *rig,FishCanvas2D *c,double time,float yaw,float pitch) {
    rig->lastTrack=time;
    memset(c->rgba,0,(size_t)c->width*c->height*4);
    FishStudyDrawBangs(rig,c,yaw,pitch,0,NULL);
}

static void CheckFringeInertia(FishFaceStudy *rig,FishCanvas2D *c) {
    const int center=25*21+10, temple=20*21+2, root=2*21+10, rates[]={24,30,60,120};
    const size_t bytes=(size_t)c->width*c->height*4;
    rig->hasAnchor=YES;
    for (int vertical=0;vertical<=1;vertical++) {
        rig->hairTracked=NO;
        DrawTimedFringe(rig,c,1,!vertical,vertical);
        NSData *held=[NSData dataWithBytes:c->rgba length:bytes];
        FishV15ProjVert2D end=rig->vertices[center],sideEnd=rig->vertices[temple],crown=rig->vertices[root];
        float reference[4]={0};
        for (int rate=0;rate<4;rate++) {
            int hz=rates[rate];
            rig->hairTracked=NO;
            float rebound=0;
            for (int i=0;i<=2*hz;i++) {
                double t=(double)i/hz;
                float turn=fmin(1,t*6);
                DrawTimedFringe(rig,c,3+t,vertical ? 0 : turn,vertical ? turn : 0);
                if (i<hz/6) continue;
                FishV15ProjVert2D tip=rig->vertices[center],side=rig->vertices[temple];
                float offset=vertical ? tip.y-end.y : tip.x-end.x;
                float templeOffset=vertical ? side.y-sideEnd.y : side.x-sideEnd.x;
                Require(crown.x==rig->vertices[root].x && crown.y==rig->vertices[root].y,
                        @"the attachment follows the head even while the fringe swings");
                if (i==hz/6) {
                    Require(offset<-5 && templeOffset<0 && offset<templeOffset-1,
                            @"the long center lock trails farther than the short temple lock");
                    NSData *first=[NSData dataWithBytes:c->rgba length:bytes];
                    DrawTimedFringe(rig,c,3+t,vertical ? 0 : turn,vertical ? turn : 0);
                    Require(!memcmp(first.bytes,c->rgba,bytes),@"redrawing one time sample preserves the swing");
                }
                rebound=fmaxf(rebound,offset);
                if (i%(hz/6)==0 && i<=4*(hz/6)) {
                    int sample=i/(hz/6)-1;
                    if (!rate) reference[sample]=offset;
                    else Require(fabsf(reference[sample]-offset)<.65f,@"the same turn agrees across frame rates");
                }
            }
            Require(rebound>2,@"the ends carry through the stopping pose and swing back");
            Require(!memcmp(held.bytes,c->rgba,bytes),@"a settled fringe returns to the exact authored pixels");
        }
    }
    // A changing skin measurement in an idle cel must not excite the hair.
    // The same translation of the head in an authored gesture should.
    for (int movingPlate=0;movingPlate<=1;movingPlate++) {
        rig->hairFollowsAnchor=movingPlate; rig->hairTracked=NO;
        DrawTimedFringe(rig,c,7,.4f,-.3f);
        float x=rig->vertices[center].x;
        rig->anchorX+=9;
        DrawTimedFringe(rig,c,7+1./60,.4f,-.3f);
        float shift=rig->vertices[center].x-x;
        Require(movingPlate ? shift<-4 : fabsf(shift)<.01f,@"only recorded action translation drives the ends");
        DrawTimedFringe(rig,c,8,.4f,-.3f);
        Require(rig->vertices[center].x==x,@"resuming after a gap starts at the current pose");
        rig->anchorX-=9;
    }
    rig->hairFollowsAnchor=rig->hairTracked=rig->hasAnchor=NO;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc<2) return 2;
    FishFaceStudy *rig=calloc(1,sizeof(*rig));
    FishCanvas2D c={312,312,1,calloc(312*312,4)};
    Require(!FishStudyLoad(rig,[@(argv[1]) stringByAppendingPathComponent:@"missing"],312,312),@"missing face pack falls back");
    Require(FishStudyLoad(rig,@(argv[1]),312,312),@"nine-view face pack loads");
    FishTex2D *bangs=rig->bangs;
    Require(bangs && bangs->rgba,@"original painted forehead hair loads");
    rig->bangs=NULL;
    for(int j=50;j<220;j++) for(int i=60;i<240;i++) {
        uint8_t *p=c.rgba+4*(j*312+i); p[0]=68;p[1]=131;p[2]=194;p[3]=255;
    }
    FishStudyOutline(rig,&c);
    int center=130*312+160;
    Require(c.rgba[center*4+3]==0 && rig->hit[center]==255,@"line-only interior keeps original hit target");
    Require(c.rgba[4*(50*312+90)+3]>0 && !c.rgba[3],@"ink silhouette on transparent background");
    rig->anchorX=rig->anchorY=156;
    CGPoint irises[9];
    NSString *dir=argc>2 ? @(argv[2]) : nil;
    for(int row=0;row<3;row++) for(int col=0;col<3;col++) {
        int k=row*3+col, opened=0, closed=0;
        NSString *file=dir?[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"pose-%d.png",k]]:nil;
        irises[k]=Draw(rig,&c,col-1,1-row,0,file,&opened);
        NSData *first=[NSData dataWithBytes:c.rgba length:312*312*4];
        Draw(rig,&c,col-1,1-row,1,nil,&closed);
        Require(opened>400 && closed<opened*.08,@"each posed eyelid closes over its own iris");
        Draw(rig,&c,col-1,1-row,0,nil,NULL);
        Require(!memcmp(first.bytes,c.rgba,first.length),@"a held pose reopens at identical registered pixels");
    }
    for(int i=0;i<3;i++) {
        Require(irises[i*3].x+7<irises[i*3+1].x && irises[i*3+1].x+7<irises[i*3+2].x,@"near/far eyes turn left and right at every pitch");
        Require(irises[i].y+7<irises[3+i].y && irises[3+i].y+7<irises[6+i].y,@"up and down alter facial proportions at every yaw");
    }
    const float thresholds[]={-.72f,-.28f,0,.28f,.72f};
    for(int axis=0;axis<2;axis++) for(int j=0;j<5;j++) {
        float t=thresholds[j]; float last=0; NSData *prev=nil;
        for(int sign=-1;sign<=1;sign+=2) {
            float val=t+sign*.001f;
            CGPoint ctr=Draw(rig,&c,axis?.32:val,axis?val:.32,0,nil,NULL);
            if (sign<0) { last=axis?ctr.y:ctr.x; prev=[NSData dataWithBytes:c.rgba length:312*312*4]; }
            else {
                Require(fabs(last-(axis?ctr.y:ctr.x))<1,@"no iris jump at a texture boundary");
                const uint8_t *a=prev.bytes;
                unsigned long delta=0;
                for (size_t k=0;k<prev.length;k++) delta+=abs(a[k]-c.rgba[k]);
                Require((double)delta/prev.length<.8,@"no ink pop crossing texture weights");
            }
        }
    }
    if (dir) for(int i=0;i<=8;i++) {
        float v=(i-4)*.25f;
        Draw(rig,&c,v,0,0,[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"yaw-%d.png",i]],NULL);
        Draw(rig,&c,0,v,0,[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"pitch-%d.png",i]],NULL);
        Draw(rig,&c,v,v,0,[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"diag-%d.png",i]],NULL);
    }
    // Compare to the same face with its fringe lifted. The chosen eyelid
    // and jaw stay identical behind this single foreground layer.
    CGPoint tips[9];
    for (int row=0;row<3;row++) for (int col=0;col<3;col++) {
        int k=row*3+col;
        rig->bangs=NULL;
        Draw(rig,&c,col-1,1-row,0,nil,NULL);
        NSData *face=[NSData dataWithBytes:c.rgba length:312*312*4];
        const uint8_t *raw=face.bytes;
        rig->bangs=bangs;
        Draw(rig,&c,col-1,1-row,0,nil,NULL);
        int count=0, bottom=-1, iris=0, visible=0;
        for (int y=0;y<312;y++) for (int x=0;x<312;x++) {
            int i=4*(312*y+x); const uint8_t *pixel=raw+i;
            BOOL changed=memcmp(pixel,c.rgba+i,4)!=0;
            if (pixel[3]>205 && pixel[2]>pixel[0]+20 && pixel[2]>pixel[1]+4 && pixel[1]>45) {
                iris++; visible+=!changed;
            }
            if (changed) { count++; bottom=y; }
            if (y>=222) Require(!changed,@"chin and lower cheeks retain the approved face");
        }
        Require(count>3500 && visible>.76*iris,@"fringe stays above the irises in every view");
        int n=0; float tx=0;
        for (int y=bottom-12;y<=bottom;y++) for (int x=0;x<312;x++) {
            int i=4*(312*y+x);
            if (memcmp(raw+i,c.rgba+i,4)) { tx+=x; n++; }
        }
        tips[k]=CGPointMake(tx/MAX(n,1),bottom);
    }
    Require(tips[3].x+8<tips[4].x && tips[4].x+8<tips[5].x,@"hair tips follow horizontal turns");
    Require(tips[1].y+7<tips[4].y && tips[4].y+7<tips[7].y,@"fringe rises and falls with the brow plane");
    CheckFringe(rig,&c,dir);
    CheckFringePitch(rig,&c);
    CheckInwardTips(rig,&c);
    CheckFringeProfile(rig,&c);
    CheckBrowTransmission(rig,&c);
    CheckFringeInertia(rig,&c);
    free(c.rgba); FishStudyFree(rig); free(rig);
    puts("PASS nine authored views, projected fringe, inertial follow-through at 24-120 Hz, blink and independent brow ink");
} }
