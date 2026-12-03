// Run against the source or installed Puppet2D directory. Add --legacy for a
// fixture with a missing/corrupt view pack and the original layered puppet.
#import "FishPseudo3DRig.h"

static void Require(BOOL ok, const char *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}

static void Render(FishCanvas2D *canvas, FishP25DRigAssets *rig, float degrees, CGPoint gaze, float blink) {
    FishP25DSimState pose;
    FishV15MakeRefSimState(degrees * (float)(M_PI / 180), &pose);
    memset(canvas->rgba, 0, (size_t)canvas->width * canvas->height * 4);
    FishP25DRenderCharacter(canvas, rig, &pose, 0, gaze, blink, NO, NO);
}

// Flood just the colored iris from its center. A second rim or a stretched
// oval can pass mesh-area and frame-difference checks but fails these bounds.
static CGSize PaintedIris(FishCanvas2D *canvas, int cx, int cy) {
    enum { W=70, H=70 };
    bool mask[W*H];
    int stack[W*H], used=0;
    for (int i=0; i<W*H; i++) {
        const uint8_t *p = canvas->rgba + 4*((cy + i/W - H/2)*canvas->width + cx + i%W - W/2);
        mask[i] = p[3]>200 && p[2]>p[0]+16 && p[2]>p[1]+1 && p[1]>48;
    }
    int center=(H/2)*W+W/2;
    Require(mask[center], "iris center left the expected location");
    stack[used++]=center;
    mask[center]=false;
    int x0=W, x1=0, y0=H, y1=0;
    const int steps[]={-W, W, -1, 1};
    while (used) {
        int i=stack[--used], x=i%W, y=i/W;
        Require(x>0 && y>0 && x<W-1 && y<H-1,"iris joins the hair or escapes its socket");
        x0=MIN(x0,x); x1=MAX(x1,x); y0=MIN(y0,y); y1=MAX(y1,y);
        for (int n=0;n<4;n++) {
            int next=i+steps[n];
            if (mask[next]) { mask[next]=false; stack[used++]=next; }
        }
    }
    return CGSizeMake(x1-x0+1,y1-y0+1);
}

static void CheckIrisSizes(FishCanvas2D *canvas, FishP25DRigAssets *rig) {
    const int centers[][4]={{219,395,296,390},{261,394,341,390},{295,388,372,394}};
    // The side drawings measure 28/41 and 41/27 source pixels at the iris
    // equators. At the native 0.817 display scale these are 23/34 and 34/22.
    const int widths[][2]={{23,34},{30,30},{34,22}};
    for (int k=0;k<3;k++) {
        Render(canvas,rig,(k-1)*18,CGPointMake(k-1,0),0);
        for (int e=0;e<2;e++) {
            CGSize extent=PaintedIris(canvas,centers[k][2*e],centers[k][2*e+1]);
            Require(fabs(extent.width-widths[k][e])<=2 && extent.height>=31 && extent.height<=39,
                    "painted eye proportions differ from the view drawing");
            printf("%+d degrees, iris %d: %.0f x %.0f px\n",(k-1)*18,e,extent.width,extent.height);
        }
    }
}

static float Area(FishV15ProjVert2D a, FishV15ProjVert2D b, FishV15ProjVert2D c) {
    return (b.x-a.x)*(c.y-a.y)-(c.x-a.x)*(b.y-a.y);
}

static void CheckMeshes(FishP25DRigAssets *rig) {
    for (int k=0;k<FishV15LayerCount;k++) {
        FishV15Mesh2D *m=&rig->layerMeshes[k];
        if (!m->turnTangent) continue;
        for (int step=-72;step<=72;step++) for (int pitch=-10;pitch<=10;pitch+=10) {
            float yaw=step*.25f*(float)(M_PI/180);
            FishP25DSimState pose; FishV15MakeRefSimState(yaw,&pose);
            pose.headPitch=pitch*(float)(M_PI/180);
            FishV15PoseCtx ctx={0};
            FishV15SolveSkeletonPose(&ctx,&pose);
            if (k!=FishV15LayerBodyCore) pose.headYaw=0;
            FishV15ProjVert2D *v=rig->projScratch;
            FishV15ProjectLayerMesh(m,&pose,&ctx,FishSelectHeadTurn(rig,yaw),v);
            for (int r=0;r<m->rows;r++) for (int c=0;c<m->cols;c++) {
                int a=r*(m->cols+1)+c,b=a+1,d=a+m->cols+1,e=d+1;
                Require(Area(v[a],v[b],v[e])<0 && Area(v[a],v[e],v[d])<0,"folded registered mesh");
            }
        }
    }
}

static void CheckTransitions(FishP25DRigAssets *rig, FishCanvas2D *canvas) {
    size_t bytes=(size_t)canvas->width*canvas->height*4;
    uint8_t *reference=malloc(bytes);
    for (int side=0;side<2;side++) {
        float end=rig->headTurns[side].yaw, span=end-rig->restYaw;
        float boundaries[]={rig->restYaw,rig->restYaw+span*.26f,rig->restYaw+span*.74f,end};
        for (int k=0;k<4;k++) {
            float angle=boundaries[k]*(float)(180/M_PI);
            Render(canvas,rig,angle-.025f,CGPointZero,0); memcpy(reference,canvas->rgba,bytes);
            Render(canvas,rig,angle+.025f,CGPointZero,0);
            unsigned sum=0;
            for (int y=345;y<448;y++) for (int x=185;x<418;x++)
                for (int c=0;c<3;c++) {
                    int i=4*(y*canvas->width+x)+c;
                    sum+=abs(reference[i]-canvas->rgba[i]);
                }
            Require((double)sum/(103*233*3)<1,"frame jump across a shape or material boundary");
        }
        float deg=end*(float)(180/M_PI);
        Render(canvas,rig,deg,CGPointZero,0); memcpy(reference,canvas->rgba,bytes);
        Render(canvas,rig,deg,CGPointMake(.8,-.4),0); Require(memcmp(reference,canvas->rgba,bytes),"side gaze");
        Render(canvas,rig,deg,CGPointZero,1); Require(memcmp(reference,canvas->rgba,bytes),"side blink");
        Render(canvas,rig,-deg,CGPointZero,0); Render(canvas,rig,deg,CGPointZero,0);
        Require(!memcmp(reference,canvas->rgba,bytes),"wrong texture after a direction reversal");
        // With no gaze offset the complete side painting must reach the live mesh.
        FishComposeTurnedHead(rig,FishSelectHeadTurn(rig,end),CGPointMake(.72f*end/.315f,0),end,0,NO);
        Require(!memcmp(rig->liveHeadTex->rgba,rig->headTurns[side].face.tex->rgba,
                        (size_t)rig->restFace.w*rig->restFace.h*4),"side painting missing at its key");
    }
    free(reference);
}

int main(int argc,char **argv) {
    @autoreleasepool {
        if (argc<2 || argc>3) return 2;
        FishP25DRigAssets rig; FishP25DLoadAssets(&rig,@(argv[1]));
        FishCanvas2D canvas={624,832,2,calloc(624*832,4)};
        Require(rig.ready,"rig failed to load");
        if (argc==3 && strcmp(argv[2],"--legacy")==0) {
            Require(!rig.hasMultiView,"incomplete pack must fall back atomically");
            Render(&canvas,&rig,12,CGPointMake(.5,0),.5);
            Require(canvas.rgba[(480*624+300)*4+3]>100,"fallback character missing");
        } else {
            Require(rig.hasMultiView,"directional pack failed to load");
            CheckIrisSizes(&canvas,&rig); CheckTransitions(&rig,&canvas); CheckMeshes(&rig);
        }
        free(canvas.rgba); FishP25DFreeAssets(&rig);
        puts("PASS: head turn");
    }
}
