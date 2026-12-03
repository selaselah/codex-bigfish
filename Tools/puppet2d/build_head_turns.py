"""Register the three painted head views. Offline dependencies: NumPy, SciPy, OpenCV, Pillow."""
import json
from pathlib import Path

import cv2
import numpy as np
from PIL import Image
from scipy.interpolate import RBFInterpolator

RIG = Path(__file__).resolve().parents[2] / 'Native/FishStatusGlass/Resources/Puppet2D/p25d'
DRAWINGS = Path(__file__).with_name('drawings')
# The two lossless source crops start at (100, 140) on the aligned 672 × 896 model sheet.
ORIGIN = np.array([100, 140])
GRID_X, GRID_Y, STEP, COLS, ROWS = 80, 120, 6, 87, 97

# Each row identifies one piece of ink on the original, left, and right drawing.
# Follow the same lock of hair across the skull. The bow and the curl retain their handedness.
GUIDES = np.array([
    # Crown, temples, outer and inner edges of the two front locks
    [(306,180),(311,182),(322,180)], [(275,216),(278,217),(348,215)],
    [(204,251),(210,249),(250,244)], [(167,300),(174,299),(214,298)],
    [(149,383),(155,385),(216,381)], [(145,413),(153,411),(216,414)],
    [(161,447),(170,446),(228,447)], [(196,465),(203,465),(263,464)],
    [(218,466),(223,466),(292,466)], [(201,492),(209,492),(252,494)],
    [(211,527),(216,527),(252,530)], [(238,516),(240,516),(280,520)],
    [(300,260),(304,259),(374,260)], [(370,251),(375,251),(417,251)],
    [(420,286),(428,287),(453,287)], [(441,337),(446,338),(483,338)],
    [(427,323),(431,324),(463,322)], [(465,325),(470,326),(503,325)],
    [(466,361),(471,362),(504,361)], [(430,364),(435,365),(466,364)],
    [(438,401),(447,402),(491,402)], [(435,440),(441,442),(485,444)],
    [(415,458),(421,459),(467,458)], [(386,469),(391,469),(436,468)],
    [(400,492),(406,492),(441,492)], [(397,527),(405,528),(443,527)],
    # Forehead openings, fringe tips and the hair framing the cheek
    [(238,337),(241,337),(332,329)], [(220,376),(227,376),(286,377)],
    [(327,319),(331,319),(422,334)], [(387,386),(390,391),(443,395)],
    [(276,397),(277,395),(351,396)], [(291,401),(294,401),(367,401)],
    [(309,399),(311,399),(393,398)], [(393,419),(396,420),(438,419)],
    [(219,431),(227,432),(290,430)], [(230,445),(236,445),(303,441)],
    [(359,443),(363,443),(427,447)], [(373,444),(377,444),(435,444)],
    # Painted jaw contour, from the screen-left cheek to the screen-right cheek
    [(229,452),(236,452),(293,452)], [(244,463),(251,463),(309,463)],
    [(267,470),(274,470),(334,470)], [(294,473),(304,473),(363,473)],
    [(319,470),(333,470),(384,470)], [(347,463),(358,463),(411,463)],
    [(370,451),(375,451),(431,451)],
    # Corners and center of the smile
    [(280,438),(276,439),(359,437)], [(290,443),(286,444),(370,443)],
    [(298,441),(296,441),(380,442)], [(307,435),(305,437),(390,438)],
    # Outside the head, ease displacement back to the shoulders and rear curtain
    [(115,183),(115,183),(115,183)], [(520,183),(520,183),(520,183)],
    [(120,301),(123,301),(126,301)], [(510,301),(513,301),(510,301)],
    [(116,479),(118,479),(118,479)], [(531,479),(533,479),(534,479)],
    [(126,566),(126,566),(126,566)], [(251,575),(251,575),(251,575)],
    [(378,575),(378,575),(378,575)], [(530,566),(530,566),(530,566)],
], dtype=np.float64)
# The iris bounding boxes are measured from the painted ovals. Using independent
# horizontal and vertical extents also keeps the catchlights attached to each iris.
IRISES = [
    [(232,386,265,429),(236,383,263,427),(302,378,342,420)],
    [(326,379,366,420),(322,378,362,422),(402,382,428,426)],
]
LIDS = np.array([
    [(211,397),(220,398),(279,390)], [(218,383),(227,377),(294,374)],
    [(238,377),(244,373),(317,367)], [(254,380),(256,378),(335,371)],
    [(266,392),(264,392),(350,386)], [(222,416),(228,416),(290,409)],
    [(316,387),(316,388),(398,392)], [(326,374),(326,373),(407,378)],
    [(347,368),(345,367),(419,373)], [(369,374),(369,375),(434,375)],
    [(387,387),(389,393),(444,398)], [(377,407),(379,412),(436,415)],
], dtype=float)


def material_map(side):
    src = list(GUIDES[:, 0]) + list(LIDS[:, 0])
    dst = list(GUIDES[:, side]) + list(LIDS[:, side])
    for group in IRISES:
        for u, v in [(0,.5), (1,.5), (.5,1), (.5,.18), (.38,.35)]:
            for points, box in [(src,group[0]), (dst,group[side])]:
                x0,y0,x1,y1 = box
                points.append((x0+(x1-x0)*u, y0+(y1-y0)*v))
    src, dst = np.array(src), np.array(dst)
    # Coordinates in source pixels; smoothing prevents tiny lash notches from
    # forcing the surrounding cheek or jaw through a sharp change of scale.
    field = RBFInterpolator(src, dst-src, kernel='thin_plate_spline', smoothing=24)
    def offsets(xy):
        xy = np.asarray(xy)
        flat = xy.reshape(-1,2)
        return np.concatenate([field(chunk) for chunk in np.array_split(flat,max(1,len(flat)//3000))]).reshape(xy.shape)
    return offsets


def smooth(a, b, x):
    t = np.clip((x-a)/(b-a), 0, 1)
    return t*t*(3-2*t)


def remap(image, coords):
    return cv2.remap(image,coords.astype(np.float32),None,cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)


def hair_matte(rgb):
    # The eyes share the hair's blue palette but are enclosed islands. Keep
    # the large connected hair areas, including the outline at their tips.
    r,g,b=rgb.astype(np.int16).transpose(2,0,1)
    blue=((b>r+12)&(b>g+5)).astype('uint8')
    count,labels,stats,_=cv2.connectedComponentsWithStats(blue,connectivity=8)
    hair=np.zeros(blue.shape,'uint8')
    for i in range(1,count):
        if stats[i,cv2.CC_STAT_AREA]>2200:
            hair[labels==i]=1
    return hair


def placed(layer, box):
    result = Image.new('RGBA',box[2:])
    image = Image.open(RIG/layer['file']).convert('RGBA')
    result.alpha_composite(image,(layer['ox']-box[0], layer['oy']-box[1]))
    return result


def blink_cels(box, coords, rest_hair):
    # On frames 6–8 of the existing turn clip the eyes close before the head
    # changes direction. Register the rigid skull, leaving the lid movement intact.
    video=cv2.VideoCapture(str(RIG.parent/'h3_mp4/turn_to_work.mp4'))
    frames=[]
    for _ in range(9):
        ok,image=video.read()
        if not ok: raise ValueError('missing blink footage')
        frames.append(cv2.cvtColor(cv2.resize(image,(672,896),interpolation=cv2.INTER_CUBIC),cv2.COLOR_BGR2RGB))
    video.release()
    mask=np.zeros((896,672),'uint8')
    mask[216:473,161:453]=255
    mask[360:435,200:398]=0
    sift=cv2.SIFT_create()
    k0,f0=sift.detectAndCompute(cv2.cvtColor(frames[0],cv2.COLOR_RGB2GRAY),mask)
    x,y=coords.transpose(2,0,1)
    eyes=np.zeros(x.shape,dtype=float)
    for cx,cy,rx,ry in [(242,402,44,35),(351,398,48,37)]:
        eyes=np.maximum(eyes,1-smooth(.89,1.15,np.hypot((x-cx)/rx,(y-cy)/ry)))
    # Cover the original open lids completely; the soft boundary is on skin.
    eyes*=smooth(1,4,cv2.distanceTransform(1-rest_hair,cv2.DIST_L2,5))
    cut=(196,355,403,442)
    region=np.s_[cut[1]-box[1]:cut[3]-box[1],cut[0]-box[0]:cut[2]-box[0]]
    result=[]
    for i in (6,7,8):
        keys,desc=sift.detectAndCompute(cv2.cvtColor(frames[i],cv2.COLOR_RGB2GRAY),mask)
        matches=[a for a,b in cv2.BFMatcher().knnMatch(f0,desc,k=2) if a.distance<.73*b.distance]
        p0=np.float32([k0[m.queryIdx].pt for m in matches])
        pi=np.float32([keys[m.trainIdx].pt for m in matches])
        transform,used=cv2.estimateAffinePartial2D(p0,pi,method=cv2.RANSAC,ransacReprojThreshold=2)
        if transform is None or used.sum()<10: raise ValueError('blink registration failed')
        mapped=coords@transform[:,:2].T+transform[:,2]
        rgb=remap(frames[i],mapped)
        rgba=np.dstack([rgb,np.rint(eyes*255).astype('uint8')])
        name=f'face_blink_{i-5}.png'
        Image.fromarray(rgba[region]).save(RIG/name,optimize=True)
        result.append(dict(file=name,ox=cut[0],oy=cut[1],w=cut[2]-cut[0],h=cut[3]-cut[1]))
    return result


def build():
    meta = json.loads((RIG/'p25d_meta.json').read_text())
    parts = json.loads((RIG/'v15_multiview_meta.json').read_text())
    box = (138, 168, 346, 314)
    y, x = np.mgrid[box[1]:box[1]+box[3],box[0]:box[0]+box[2]]
    coords = np.stack([x,y],axis=-1)
    base = placed(meta['headCore'],box)
    for layer in (parts['headband'],parts['bowR'],meta['bangs']):
        base.alpha_composite(placed(layer,box))
    base = np.array(base)
    master = np.array(placed(meta['fullBase'],box))
    # The master holds a single uninterrupted ink line across the headband and
    # fringe. Keep the isolated paint underneath the independently moving curl.
    ahoge = np.asarray(placed(meta['ahoge'],box))[:,:,3] / 255.
    use_master = (1-ahoge) * (master[:,:,3] > 245)
    base[:,:,:3] = np.rint(base[:,:,:3]*(1-use_master[:,:,None])+master[:,:,:3]*use_master[:,:,None])
    base[:,:,3] = np.minimum(base[:,:,3],master[:,:,3])
    def save_face(name, rgba):
        filename = 'face_turn_'+name+'.png'
        Image.fromarray(rgba).save(RIG/filename,optimize=True)
        return dict(file=filename,ox=box[0],oy=box[1],w=box[2],h=box[3])
    manifest = dict(version=2,restDegrees=-9,rest=save_face('rest',base),
                    grid=dict(x=GRID_X,y=GRID_Y,step=STEP,cols=COLS,rows=ROWS))
    # The material boundary runs through blue hair on the temples and above the
    # fringe. It never crosses an eye, the mouth, or an eyelid.
    face_polygon = np.array([(181,378),(198,332),(223,311),(253,310),(286,323),
                             (322,300),(350,306),(387,332),(409,370),(410,424),
                             (385,461),(344,477),(248,478),(202,455),(185,423)])
    mask = np.zeros(x.shape,'uint8')
    cv2.fillPoly(mask,[(face_polygon-box[:2]).astype('int32')],255)
    mask = cv2.GaussianBlur(mask,(0,0),5).astype(float)/255
    # Use the original crisp silhouette. Pixels under it can include rear hair,
    # collar, or neck in the flattened side model sheets.
    interior=cv2.distanceTransform((base[:,:,3]>246).astype('uint8'),cv2.DIST_L2,5)
    mask *= smooth(1,7,interior)
    rest_hair=hair_matte(base[:,:,:3])
    manifest['blink']=blink_cels(box,coords,rest_hair)
    gy,gx=np.mgrid[:ROWS,:COLS]
    grid=np.stack([GRID_X+gx*STEP,GRID_Y+gy*STEP],axis=-1)
    for index,name in enumerate(['left','right'],1):
        art=np.array(Image.open(DRAWINGS/(name+'.png')).convert('RGB'))
        field=material_map(index)
        mapped=coords+field(coords)
        sample=remap(art,mapped-ORIGIN)
        # Only subpixel ink registration is used here. This aligns corresponding
        # lid lines and highlights before a material mix; it cannot move the jaw.
        gray=lambda rgb:cv2.cvtColor(rgb,cv2.COLOR_RGB2GRAY)
        flow=cv2.calcOpticalFlowFarneback(gray(base[:,:,:3]),gray(sample),None,.5,3,17,5,7,1.4,0)
        length=np.linalg.norm(flow,axis=2)
        flow*=np.minimum(1,5.5/np.maximum(length,.01))[:,:,None]
        local=np.stack([x-box[0],y-box[1]],axis=2)
        sampling=remap(mapped.astype(np.float32),local+flow)-ORIGIN
        sample=cv2.remap(art,sampling.astype(np.float32),None,cv2.INTER_CUBIC,borderMode=cv2.BORDER_REPLICATE)
        rgba=base.copy()
        # The directional sheets draw the central fringe with different strand
        # topology. Keep its original ink on the moving mesh at every angle.
        # A strand that only exists on the other sheet must not dissolve in.
        protected=rest_hair | hair_matte(sample)
        clearance=cv2.distanceTransform(1-protected,cv2.DIST_L2,5)
        paint=(mask*smooth(1.2,6.0,clearance))[:,:,None]
        rgba[:,:,:3]=np.rint(base[:,:,:3]*(1-paint)+sample*paint).astype('uint8')
        entry=save_face(name,rgba)
        offsets=field(grid)
        # Register the drawings to the same neck rather than to the canvas edges.
        # Only the face and front locks receive the full camera translation.
        z=smooth(160,316,grid[:,:,1])*(1-smooth(489,575,grid[:,:,1]))
        offsets[:,:,0] += (-22 if index==1 else -10)*z
        filename='face_turn_'+name+'.grid'
        (RIG/filename).write_bytes(np.rint(offsets*64).astype('<i2').tobytes())
        manifest[name]=dict(degrees=-18 if index==1 else 18,face=entry,offsets=filename)
    # This is a sampling displacement weight. Fade to zero at the painted lid so
    # a glance shifts the iris under it without painting a second iris or lash.
    weights=np.zeros(x.shape,'float32')
    for group in IRISES:
        x0,y0,x1,y1=group[0]
        cx,cy=(x0+x1)/2,(y0+y1)/2
        radius=np.hypot((x-cx)/((x1-x0)/2+7),(y-cy)/((y1-y0)/2+6))
        weights=np.maximum(weights,1-smooth(.80,1.16,radius))
    r,g,b=base[:,:,:3].astype(float).transpose(2,0,1)
    lash=(r<135)&(g<102)&(b<r+8)
    distance=cv2.distanceTransform((~lash).astype('uint8'),cv2.DIST_L2,5)
    weights*=smooth(.7,4.8,distance)
    eyes=(198,360,395,437)
    alpha=np.rint(weights[eyes[1]-box[1]:eyes[3]-box[1],eyes[0]-box[0]:eyes[2]-box[0]]*255).astype('uint8')
    gaze=Image.new('RGBA',(alpha.shape[1],alpha.shape[0]),'white')
    gaze.putalpha(Image.fromarray(alpha))
    gaze.save(RIG/'face_gaze.png',optimize=True)
    manifest['gaze']=dict(file='face_gaze.png',ox=eyes[0],oy=eyes[1],w=alpha.shape[1],h=alpha.shape[0])
    (RIG/'face_turns.json').write_text(json.dumps(manifest,indent=2)+'\n')


if __name__=='__main__':
    build()
