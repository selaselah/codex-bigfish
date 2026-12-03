"""Build the nine-view CoFish face rig from its painted model sheet (OpenCV, SciPy, Pillow)."""
from pathlib import Path
import json
import cv2
import numpy as np
from PIL import Image
from scipy.interpolate import RBFInterpolator
from scipy.ndimage import distance_transform_edt, gaussian_filter1d

ROOT = Path(__file__).resolve().parents[2]
SHEET = ROOT / 'Design/CoFish/FaceStudy/Face-Atlas.png'
OUT = ROOT / 'Native/FishStatusGlass/Resources/Puppet2D/face_study'
SIZE, GRID, STRIP = 384, 33, 148
CLOSURE = (.25, .5, .75, 1.)


def components(mask):
    count, labels, stats, _ = cv2.connectedComponentsWithStats(mask.astype('uint8'))
    return labels, sorted(range(1, count), key=lambda i: -stats[i, 4]), stats


def cut_tile(sheet, row, col):
    h,w = sheet.shape[:2]
    cell = sheet[round(h*row/3):round(h*(row+1)/3),round(w*col/3):round(w*(col+1)/3)].copy()
    labels, ids, stats = components(cell[:,:,3]>80)
    x,y,w,h,_ = stats[ids[0]]
    near = cv2.dilate(np.uint8(labels==ids[0]),np.ones((7,7),'uint8'))
    cell[:,:,3] *= near
    x0,y0 = round(x+w/2)-SIZE//2,round(y+h/2)-SIZE//2
    tile = np.zeros((SIZE,SIZE,4),'uint8')
    ya,yb = max(y0,0),min(y0+SIZE,cell.shape[0])
    xa,xb = max(x0,0),min(x0+SIZE,cell.shape[1])
    tile[ya-y0:yb-y0,xa-x0:xb-x0] = cell[ya:yb,xa:xb]
    return tile


def bounds(mask):
    y,x = np.where(mask)
    return x.min(),y.min(),x.max(),y.max()


def row_curve(mask, x0, x1, quantile):
    columns = np.arange(x0,x1+1)
    hits = [(x,np.quantile(np.where(mask[:,x])[0],quantile)) for x in columns if mask[:,x].any()]
    xs, ys = np.array(hits).T
    return gaussian_filter1d(np.interp(columns,xs,ys),1.3)


def eye_data(tile):
    r,g,b=tile[:,:,:3].astype(int).transpose(2,0,1)
    opaque=tile[:,:,3]>180
    labels, indices, stats=components((b>r+16)&(b>g+1)&(g>48)&opaque)
    yy,xx=np.mgrid[:SIZE,:SIZE]
    result=[]
    eyes=sorted(indices[:2],key=lambda i:stats[i,0])
    for side,i in enumerate(eyes):
        iris=labels==i
        ix,iy,iw,ih,_=stats[i]
        cx,cy=ix+iw/2,iy+ih/2
        # The lash can meet the face silhouette in the far eye. Bound the
        # search to the eye and exclude the one-pixel outer cheek contour.
        skin_depth=cv2.distanceTransform(opaque.astype('uint8'),cv2.DIST_L2,5)
        reach=iw*.95
        roi=(xx>ix-reach)&(xx<ix+iw+reach)&(yy>iy-ih*.43)&(yy<iy+ih*.88)&(skin_depth>2.5)
        lash=(r<143)&(g<118)&(b<r+23)&roi
        ls, groups, st=components(lash)
        near=[j for j in groups if st[j,4]>15 and abs(st[j,0]+st[j,2]/2-cx)<iw*.83]
        group=max(near,key=lambda j:st[j,4])
        lash=(ls==group)
        lx,ly,rx,ry=bounds(lash)
        x0,x1=min(lx,ix)-3,max(rx,ix+iw-1)+3
        x0,x1=max(x0,1),min(x1,SIZE-2)
        # Sclera and iris determine the full lower opening even on a tilted eye.
        whites=(r>211)&(g>204)&(b>r-11)&(b>g-6)&(np.abs(xx-cx)<iw*1.0)&(yy>iy-4)&(yy<iy+ih+5)
        whole=iris|lash|whites
        xspan=np.arange(x0,x1+1)
        top=row_curve(lash,x0,x1,.06)
        bottom=np.maximum(row_curve(whole,x0,x1,.99),top+2)
        lid=np.minimum(row_curve(lash,x0,x1,.86),top+8)
        # A canthus is a stable point on the painted arch; both lash peaks and
        # iris shape need their own guides during a quarter turn.
        pts=[]
        for f in (.07,.25,.50,.75,.93):
            j=round(f*(len(xspan)-1)); pts.append((xspan[j],top[j]))
        for f in (.2,.5,.8):
            j=round(f*(len(xspan)-1));pts.append((xspan[j],bottom[j]))
        for u,v in [(0,.5),(1,.5),(.5,.03),(.5,.98)]:
            pts.append((ix+u*(iw-1),iy+v*(ih-1)))
        hole=(r>212)&(g>211)&(b>212)&(abs(xx-cx)<iw*.38)&(abs(yy-(iy+ih*.21))<ih*.22)
        if hole.any():
            hy,hx=np.where(hole);pts.append((np.median(hx),np.median(hy)))
        else: pts.append((cx,iy+.21*ih))
        brow_roi=(xx>ix-iw*.30)&(xx<ix+iw*1.18)&(yy>iy-105)&(yy<ly-18)&(skin_depth>6)
        brows=(r<132)&(g<131)&(b>r-12)&brow_roi
        if brows.sum()<18: raise ValueError('eyebrow missing')
        bx,by,ex,ey=bounds(brows)
        curve=row_curve(brows,bx,ex,.5)
        for f in (.1,.5,.9):
            j=round((ex-bx)*f);pts.append((bx+j,curve[j]))
        result.append((pts,(x0,x1,top,lid,bottom,ix,iy,iw,ih)))
    return result


def brow_strip(tile, eyes):
    """Recover just the two drawn strokes and their antialiasing from the face."""
    r,g,b=tile[:,:,:3].astype('int16').transpose(2,0,1)
    depth=cv2.distanceTransform(np.uint8(tile[:,:,3]>190),cv2.DIST_L2,5)
    y,x=np.ogrid[:SIZE,:SIZE]
    mask=np.zeros((SIZE,SIZE),'uint8')
    # Closing fills the thin strokes with the surrounding local skin tone.
    skin=cv2.morphologyEx(tile[:,:,1],cv2.MORPH_CLOSE,
                         cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(19,19))).astype(float)
    for points,eye in eyes:
        bx,by=points[-2]
        near=(abs(x-bx)<55)&(abs(y-by)<38)&(y<eye[2].min()-4)&(depth>3)
        labels,_,_=components(near&(r<166)&(g<159)&(b>r-16))
        label=labels[round(by),round(bx)]
        if not label: raise ValueError('missing painted brow at guide')
        stroke=np.uint8(labels==label)
        edge=cv2.dilate(stroke,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(7,7)))>0
        ink=np.percentile(g[stroke>0],12)
        amount=np.clip((skin-g-4)/np.maximum(1,skin-ink-4),0,1)
        mask=np.maximum(mask,np.uint8(np.rint(255*amount*edge*(depth>2))))
    top,height=SIZE//6,SIZE//3
    if mask[:top].any() or mask[top+height:].any(): raise ValueError('brow outside atlas strip')
    return Image.fromarray(mask[top:top+height])


def mouth_points(tile, eyes):
    r,g,b=tile[:,:,:3].astype(int).transpose(2,0,1)
    y,x=np.mgrid[:SIZE,:SIZE]
    cx=np.mean([e[1][5]+e[1][7]/2 for e in eyes])
    low=np.mean([e[1][6]+e[1][8] for e in eyes])
    mask=(y>low+10)&(y<low+78)&(abs(x-cx)<48)&(r<200)&(r>g+13)&(g>b-4)&(tile[:,:,3]>220)
    depth=cv2.distanceTransform(np.uint8(tile[:,:,3]>155),cv2.DIST_L2,5)
    mask &= depth>14
    mask=cv2.morphologyEx(mask.astype('uint8'),cv2.MORPH_CLOSE,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(5,3)))
    labels,groups,st=components(mask)
    cand=[i for i in groups if 16<=st[i,2]<=72 and st[i,3]<=23]
    if not cand: raise ValueError('mouth missing')
    mark=labels==max(cand,key=lambda j:st[j,2])
    x0,y0,x1,y1=bounds(mark);curve=row_curve(mark,x0,x1,.5)
    return [(x0,curve[0]),((x0+x1)/2,curve[len(curve)//2]),(x1,curve[-1])]


def guides(tile, eyes):
    silhouette=tile[:,:,3]>105
    cx=cy=(SIZE-1)/2
    ring=[]
    for theta in np.linspace(0,2*np.pi,36,endpoint=False):
        radii=np.arange(1,270,.5)
        xs=np.clip(np.rint(cx+np.cos(theta)*radii).astype(int),0,SIZE-1)
        ys=np.clip(np.rint(cy+np.sin(theta)*radii).astype(int),0,SIZE-1)
        radius=radii[silhouette[ys,xs]].max()+1
        ring.append((cx+radius*np.cos(theta),cy+radius*np.sin(theta)))
    anchors=[(0,0),(cx,0),(SIZE-1,0),(0,cy),(SIZE-1,cy),(0,SIZE-1),(cx,SIZE-1),(SIZE-1,SIZE-1)]
    return np.array(anchors+ring+eyes[0][0]+eyes[1][0]+mouth_points(tile,eyes),dtype=float)


def blink(tile, eyes, closure):
    output=tile.copy()
    yy,xx=np.mgrid[:SIZE,:SIZE]
    img=tile[:,:,:3].copy()
    r,g,b=img.astype(int).transpose(2,0,1)
    depth=cv2.distanceTransform(np.uint8(tile[:,:,3]>150),cv2.DIST_L2,5)
    # Extend the local skin tone beyond the face before inpainting the lashes
    # at the temples. The exterior is transparent in the published atlas.
    backing=img.copy()
    backing[depth<3]=[249,224,211]
    for side,(_,data) in enumerate(eyes):
        x0,x1,top,_,bottom,ix,iy,iw,ih=data
        roi=(xx>=x0-6)&(xx<=x1+6)&(yy>=top.min()-16)&(yy<=bottom.max()+7)&(depth>=2.8)
        pigmented=(r<185)|(b>=r-10)
        hits=np.column_stack(np.where(roi & pigmented)[::-1]).astype('int32')
        hole=np.zeros((SIZE,SIZE),'uint8')
        cv2.fillConvexPoly(hole,cv2.convexHull(hits),255)
        hole=cv2.dilate(hole,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(11,11)))
        skin=cv2.inpaint(backing,hole,7,cv2.INPAINT_TELEA)
        # Inpaint has no access to ink beyond the temple. Keep only the narrow
        # external cheek contour there, so the closed eye stays on the head.
        strength=np.minimum(1,cv2.GaussianBlur(hole,(0,0),1.15)/255.)*np.clip((depth-.8)/2,0,1)
        t=np.clip((xx-x0-4)/max(1,x1-x0-8),0,1)
        lo,hi=top[round(.06*(len(top)-1))],top[round(.94*(len(top)-1))]
        closed=(1-t)*lo+t*hi+ih*(.13+.27*np.sin(t*np.pi))
        # Keep a single piece of the original eye paint inside a shortening
        # aperture. The clean underlying cheek is present at all closure levels.
        mixed=skin.astype(float)
        if closure<1:
            inv_y=closed+(yy-closed)/(1-closure)
            coords=np.stack((xx,inv_y),axis=2).astype('float32')
            patch=cv2.remap(img,coords,None,cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)
            coverage=cv2.remap(hole,coords,None,cv2.INTER_LINEAR)/255.
            mixed=mixed*(1-coverage[:,:,None])+patch*coverage[:,:,None]
        lash=np.array([65.,48.,54.])
        taper=np.maximum(0,np.sin(t*np.pi))**.43
        line=np.clip((1.0+3.1*taper)*closure*.5+.5-abs(yy-closed),0,1)*taper
        if closure>=.75:
            outer=x0 if not side else x1
            tip=outer+(x1-x0)*(.17 if not side else -.17)
            u=np.clip((xx-outer)/(tip-outer),0,1)
            flick_y=closed-4*(1-u)
            flick=np.clip(1.1*u+.45-abs(yy-flick_y),0,1)*((xx-outer)*(xx-tip)<0)
            line=np.maximum(line,flick*closure)
        mixed=mixed*(1-line[:,:,None])+lash*line[:,:,None]
        output[:,:,:3]=np.rint(output[:,:,:3]*(1-strength[:,:,None])+mixed*strength[:,:,None]).clip(0,255).astype('uint8')
    return output


def jacobian(points):
    a,b,c,d=points[:-1,:-1],points[:-1,1:],points[1:,1:],points[1:,:-1]
    cross=lambda u,v:u[:,:,0]*v[:,:,1]-u[:,:,1]*v[:,:,0]
    return min(cross(b-a,c-a).min(),cross(c-a,d-a).min())


def refine_ink(neutral, target, coarse):
    # Register tiny lash tips and glints that lie between the facial guides.
    # Optical flow runs only on the build machine, in the shared neutral view.
    def luma(tile):
        alpha=tile[:,:,3].astype('float32')/255
        gray=cv2.cvtColor(tile[:,:,:3],cv2.COLOR_RGB2GRAY)
        return np.rint(gray*alpha+234*(1-alpha)).astype('uint8')
    coords=np.stack(np.meshgrid(np.arange(SIZE),np.arange(SIZE)),axis=-1).astype('float32')
    axis=np.linspace(0,SIZE-1,GRID,dtype='float32')
    knots=np.stack(np.meshgrid(axis,axis),axis=-1)
    # Interpolate the displacement rather than absolute coordinates at the rim.
    displacement=coarse.astype('float32')-knots
    dense=coords+cv2.remap(displacement,coords*((GRID-1)/(SIZE-1)),None,cv2.INTER_CUBIC,borderMode=cv2.BORDER_REPLICATE)
    a=luma(neutral)
    b=cv2.remap(luma(target),dense,None,cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)
    solver=cv2.DISOpticalFlow_create(cv2.DISOPTICAL_FLOW_PRESET_MEDIUM)
    solver.setFinestScale(0)
    solver.setPatchSize(12)
    solver.setPatchStride(4)
    flow=solver.calc(a,b,None)
    back=solver.calc(b,a,None)
    residual=flow+cv2.remap(back,coords+flow,None,cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)
    confidence=1/(1+(np.linalg.norm(residual,axis=2)/4)**2)
    limit=np.minimum(1,18/np.maximum(1,np.linalg.norm(flow,axis=2)))
    flow*=np.expand_dims(confidence*limit,2)
    flow=cv2.GaussianBlur(flow,(0,0),2.0)
    shifted=knots+cv2.remap(flow,knots,None,cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)
    refined=shifted+cv2.remap(displacement,shifted*((GRID-1)/(SIZE-1)),None,cv2.INTER_CUBIC,borderMode=cv2.BORDER_REPLICATE)
    correction=refined-coarse
    correction[[0,-1],:]=0;correction[:,[0,-1]]=0
    for weight in (1,.8,.6,.4,.2):
        proposal=coarse+correction*weight
        if jacobian(proposal)>3: return proposal
    return coarse


def clear_source_brows(paint):
    # Eyebrow ink in the flattened illustration crosses both hair openings
    # and extends onto the blue locks. Reconstruct each opening between two
    # clean scanlines, following BOTH boundaries. Work in associated RGBA.
    for top,bottom,x0,x1,upper,lower in [
        (138,155,23,66,(42.8,45.2),(35.5,47.5)),
        (123,148,104,176,(131.2,135.6),(129.4,152.4)),
    ]:
        xs=np.arange(x0,x1+1,dtype=float)
        above=np.array([x0,*upper,x1]); below=np.array([x0,*lower,x1])
        edge=np.clip(np.minimum(xs-x0,x1-xs)/5,0,1)[:,None]
        for y in range(top+1,bottom):
            t=(y-top)/(bottom-top)
            knots=(1-t)*above+t*below
            source_top=np.interp(xs,knots,above)
            source_bottom=np.interp(xs,knots,below)
            repaired=np.column_stack([
                (1-t)*np.interp(source_top,xs,paint[top,x0:x1+1,k])+
                t*np.interp(source_bottom,xs,paint[bottom,x0:x1+1,k]) for k in range(4)
            ])
            old=paint[y,x0:x1+1]
            old[:]=old*(1-edge)+repaired*edge


def clean_crown_ink(cutout):
    # The source also has two short, brow-shaped dark accents on the crown.
    # Keep the longer longitudinal strand lines and the original reflections.
    alpha=cutout[:,:,3]
    nearest=distance_transform_edt(alpha<245,return_distances=False,return_indices=True)
    extended=cutout[:,:,:3][nearest[0],nearest[1]]
    mask=np.zeros(alpha.shape,'uint8')
    arcs=[[(37,76),(44,66),(55,55),(63,48),(72,41),(81,37),(88,36),(94,38)],
          [(109,36),(118,33),(127,35),(137,40),(146,48),(154,56),(161,66),(167,78)]]
    for arc in arcs:
        cv2.polylines(mask,[np.array(arc,'int32')],False,255,14,cv2.LINE_AA)
    clean=cv2.inpaint(extended,(mask>0).astype('uint8'),7,cv2.INPAINT_NS)
    cutout[:,:,:3]=np.where(mask[:,:,None]>0,clean,cutout[:,:,:3])


def frontal_fringe(cutout):
    # The source is a three-quarter drawing. Bring its paired strands into
    # frontal correspondence before turning the entire surface in either direction.
    height,width=cutout.shape[:2]
    mid=(width-1)/2
    clean_crown_ink(cutout)
    paint=cutout.astype('float32')
    paint[:,:,:3]*=paint[:,:,3:]/255
    clear_source_brows(paint)
    source=[]; front=[]
    def pair(left,right):
        dx=(right[0]-left[0])/2
        y=(right[1]+left[1])/2
        front.extend([(mid-dx,y),(mid+dx,y)])
        source.extend([left,right])

    for y in (17,24,38,55,76,98,119,141,164,178):
        row=np.flatnonzero(paint[y,:,3]>150)
        pair((row[0],y),(row[-1],y))
    # Crown part, inner strand lines, two gap roots, the four gap edges,
    # both side tips and the small forks of the central lock.
    for a,b in [
        ((92,38),(111,35)),((76,35),(124,32)),((60,44),(140,41)),
        ((81,57),(124,75)),((63,72),(127,86)),((53,91),(130,100)),
        ((48,111),(131,110)),((44,132),(132,117)),
        ((39,147),(146,139)),((33,162),(164,163)),((27,178),(179,178)),
        ((45,147),(130,139)),((50,162),(126,161)),((58,178),(120,178)),
        ((20,191),(189,185)),((76,200),(116,202)),((81,192),(113,191)),
    ]: pair(a,b)
    source.extend([(119,11),(96,205)])
    front.extend([(mid,11),(mid,205)])
    for xy in [(-14,-14),(width+13,-14),(-14,height+13),(width+13,height+13)]:
        source.append(xy); front.append(xy)
    front=np.asarray(front,dtype=float)
    field=RBFInterpolator(front,np.asarray(source)-front,kernel='thin_plate_spline',smoothing=8)
    y,x=np.mgrid[:height,:width]
    coords=np.stack((x,y),axis=2).astype('float32')
    remap=coords+field(coords.reshape(-1,2)).reshape(coords.shape)
    paired=cv2.remap(paint,remap.astype('float32'),None,cv2.INTER_LINEAR)
    alpha=paired[:,:,3]/255
    # Average signed edges, preserving a single contour in each opening.
    # The two sides retain their own painted highlights and strand ink.
    mask=(alpha>=.5).astype('uint8')
    distance=cv2.distanceTransform(mask,cv2.DIST_L2,5)-cv2.distanceTransform(1-mask,cv2.DIST_L2,5)
    distance-=np.sign(distance)*.5
    distance+=np.where((alpha>0)&(alpha<1),alpha-mask,0)
    edge_alpha=np.clip(.54*distance+.46*distance[:,::-1]+.5,0,1)
    # At the very end of the central lock, pair the downward contours by
    # column. Averaging two offset, thin forks as areas can strand an ink dot.
    bottom=np.max(np.where(mask,y,-1),axis=0).astype(float)
    bottom=gaussian_filter1d(.54*bottom+.46*bottom[::-1],1.0)
    tip_weight=np.clip((y-.86*height)/7,0,1)*(abs(x-mid)<.21*width)
    tip_alpha=np.clip(bottom[None,:]+1-y,0,1)
    edge_alpha=edge_alpha*(1-tip_weight)+tip_alpha*tip_weight
    rgb=np.clip(paired[:,:,:3]/np.maximum(alpha[:,:,None],.001),0,255)
    nearest=distance_transform_edt(alpha<.45,return_distances=False,return_indices=True)
    rgb=rgb[nearest[0],nearest[1]]
    result=np.dstack((np.rint(rgb),np.rint(edge_alpha*255))).astype('uint8')
    result[result[:,:,3]==0,:3]=0
    return result


def nose_axis(tile,eyes,col):
    if col==1:
        # The straight-on views leave the nose uninked.
        return float(np.mean([data[5]+data[7]/2 for _,data in eyes]))
    mx,my=mouth_points(tile,eyes)[1]
    cx,cy=round(mx+(col-1)*22),round(my-27)
    gray=cv2.cvtColor(tile[:,:,:3],cv2.COLOR_RGB2GRAY).astype('float32')
    ink=(cv2.GaussianBlur(gray,(0,0),2.4)-gray)[cy-8:cy+9,cx-11:cx+12]
    labels,ids,stats=components(ink>6)
    candidates=[i for i in ids if 4<=stats[i,2]<=18 and stats[i,3]<=8]
    if not candidates: raise ValueError('missing painted nose at profile')
    yy,xx=np.where(labels==candidates[0])
    return float(cx-11+np.average(xx,weights=ink[yy,xx]))


def turn_tip_profile(hair):
    """Level, right, up and down hems in 1/32 texture pixels. Left mirrors right."""
    alpha=hair[:,:,3].astype(float)
    h,w=alpha.shape
    side=np.linspace(-1,1,w)
    radius=abs(side)
    temple=(radius>.66)&(radius<.90)
    columns=np.flatnonzero((radius<.40)|temple)
    last=np.max(np.where(alpha[:,columns]>=128,np.arange(h)[:,None],-1),axis=0)
    if np.any(last<1) or np.any(last>=h-1): raise ValueError('open central hair contour')
    a,b=alpha[last,columns],alpha[last+1,columns]
    front=last+(a-127.5)/(a-b)
    # The lower outline from frame 20 of turn_to_work, registered by both
    # eyes and mapped back onto the right-turn mesh. The apex is on the
    # bridge side of the lock; the shorter forks merge into its trailing edge.
    trace=np.array([
        (-.40,.742),(-.38,.781),(-.33,.836),(-.27,.872),(-.23,.890),(-.19,.907),
        (-.15,.924),(-.12,.939),(-.10,.954),(-.085,.966),(-.072,.978),
        (-.064,.996),(-.007,.988),(.034,.980),(.066,.970),(.096,.959),
        (.124,.946),(.151,.932),(.177,.917),(.204,.901),(.231,.884),
        (.259,.865),(.288,.846),(.317,.826),(.344,.805),(.368,.783),(.390,.740),
    ])
    # A single inward point also cleans up the two short temple hems.
    outer=np.array([(.66,.805),(.70,.838),(.735,.877),(.757,.895),(.777,.918),
                    (.793,.914),(.816,.906),(.841,.896),(.866,.882),(.89,.869),(.90,.86)])
    target=np.interp(side,trace[:,0],trace[:,1])
    target[temple]=np.interp(radius[temple],outer[:,0],outer[:,1])
    target=(h-1)*target[columns]
    seam=np.where(temple,np.minimum((radius-.66)/.035,(.90-radius)/.025),(.40-radius)/.045)
    t=np.clip(seam[columns],0,1)
    right=front+(target-front)*t*t*(3-2*t)
    # Half-widths along the center lock after registering its two openings
    # in cheer_in frame 8 and bow frame 24. For each half-width, record the
    # rise above the tip as a fraction of the opening-to-tip height. Pairing
    # both edges removes the in-plane roll and the footage's slight yaw.
    widths=[0,.02,.06,.10,.16,.20,.24,.28,.32,.36]
    up_rise=[0,.00,.01,.10,.16,.25,.33,.40,.46,.55]
    down_rise=[0,.05,.10,.15,.20,.29,.39,.46,.49,.58]
    center=radius[columns]
    blend=np.clip((.36-center)/.08,0,1)
    blend=.78*blend*blend*(3-2*blend)
    apex=front[center<.025].max()
    opening_to_tip=.37*(h-1)
    # The measurements describe the overall curl. Keep the small painted
    # forks along its edge as it rolls into and out of view.
    forks=front-gaussian_filter1d(front,3.5)
    profiles=[front,right]
    for rise in (up_rise,down_rise):
        hem=apex-opening_to_tip*np.interp(center,widths,rise)+forks
        hem+=apex-hem[center<.36].max()
        profiles.append(front+blend*(hem-front))
    keys=np.zeros((len(profiles),w),dtype='<i2')
    keys[:,columns]=np.rint(32*np.stack(profiles)).astype('<i2')
    return keys


def build_front_hair():
    # The stock bangs layer feathers its top and sides into an opaque head.
    # Recover the roots from that same full drawing for a transparent stage.
    art=OUT.parent/'p25d'
    meta=json.loads((art/'p25d_meta.json').read_text())

    def place(name):
        layer=meta[name]
        canvas=np.zeros((meta['canvasH'],meta['canvasW'],4),'uint8')
        pixels=np.array(Image.open(art/layer['file']).convert('RGBA'))
        x,y=layer['ox'],layer['oy']
        canvas[y:y+pixels.shape[0],x:x+pixels.shape[1]]=pixels
        return canvas

    image=place('fullBase')
    tips=place('bangs')[:,:,3]
    # Trace the two outer painted partings from temple to crown. Skin and
    # headband pixels inside this construction path are removed separately.
    curves=[[(205,394),(198,370),(198,343),(204,316)],
            [(204,316),(208,292),(218,269),(232,251)],
            [(232,251),(241,234),(256,219),(269,209)],
            [(269,209),(290,194),(316,194),(335,206)],
            [(335,206),(348,217),(357,240),(364,258)],
            [(364,258),(381,287),(393,346),(386,392)],
            [(386,392),(358,390),(342,410),(301,410)],
            [(301,410),(264,410),(226,402),(205,394)]]
    t=np.linspace(0,1,50)[:,None]
    points=[]
    for a,b,c,d in np.asarray(curves):
        points.extend((1-t)**3*a+3*(1-t)**2*t*b+3*(1-t)*t*t*c+t**3*d)
    mask=np.zeros_like(tips)
    cv2.fillPoly(mask,[np.rint(np.array(points)*16).astype('int32')],255,lineType=cv2.LINE_AA,shift=4)
    r,g,b=image[:,:,:3].astype(float).transpose(2,0,1)
    y=np.arange(image.shape[0])[:,None]
    blue=np.clip((b-r-9)/18,0,1)*np.clip((b-g-2)/9,0,1)
    lower=np.clip((y-318)/21,0,1)
    endzone=cv2.dilate(tips,np.ones((5,5),'uint8'))/255.
    matte=mask/255.*np.maximum(blue*(1-lower+lower*endzone),tips/255.*lower)
    upper=np.clip((y-228)/16,0,1)
    matte*=upper+(1-upper)*np.clip((153-r)/20,0,1)
    image[:,:,3]=np.rint(matte*image[:,:,3]).astype('uint8')
    crop=image[197:406,193:401].copy()
    crop[crop[:,:,3]==0,:3]=0
    hair=frontal_fringe(crop)
    Image.fromarray(hair).save(OUT/'front_hair.png',optimize=True)
    (OUT/'front_hair_tips.bin').write_bytes(turn_tip_profile(hair).tobytes())


def build():
    OUT.mkdir(parents=True,exist_ok=True)
    sheet=np.array(Image.open(SHEET).convert('RGBA'))
    tiles=[cut_tile(sheet,*divmod(j,3)) for j in range(9)]
    eyes=[eye_data(tile) for tile in tiles]
    points=[guides(tile,features) for tile,features in zip(tiles,eyes)]
    axis=np.linspace(0,SIZE-1,GRID)
    lattice=np.stack(np.meshgrid(axis,axis),axis=2)
    grids=[]
    for k,points_k in enumerate(points):
        # Small-scale ink moves with its patch. Only a smooth, invertible field
        # is allowed to steer the surrounding cheek and forehead.
        for smooth in (70,140,280,560,1120,2240,4480,8960,17920):
            fn=RBFInterpolator(points[4],points_k-points[4],smoothing=smooth,kernel='thin_plate_spline')
            grid=lattice+fn(lattice.reshape(-1,2)).reshape(lattice.shape)
            if jacobian(grid)>10: break
        else: raise ValueError('folded face grid')
        grids.append(refine_ink(tiles[4],tiles[k],grid) if k!=4 else grid)
    atlas=Image.new('RGBA',(SIZE*3,SIZE*3))
    blinks=Image.new('RGBA',(SIZE*3,STRIP*3*len(CLOSURE)))
    brow_alpha=Image.new('L',(SIZE,9*(SIZE//3)))
    strip_y=[]
    for k,(tile,features) in enumerate(zip(tiles,eyes)):
        r,c=divmod(k,3); atlas.paste(Image.fromarray(tile),(c*SIZE,r*SIZE))
        brow_alpha.paste(brow_strip(tile,features),(0,k*(SIZE//3)))
        y0=int(np.floor(min(e[1][2].min() for e in features)))-18
        if max(e[1][4].max() for e in features)+4>y0+STRIP:raise ValueError('short blink strip')
        strip_y.append(y0)
        for b,closure in enumerate(CLOSURE):
            cel=blink(tile,features,closure)[y0:y0+STRIP]
            blinks.paste(Image.fromarray(cel),(c*SIZE,(b*3+r)*STRIP))
    atlas.save(OUT/'faces.png',optimize=True);blinks.save(OUT/'lids.png',optimize=True)
    brow_paint=Image.new('LA',brow_alpha.size,(0,0))
    brow_paint.putalpha(brow_alpha)
    brow_paint.save(OUT/'brows.png',optimize=True)
    (OUT/'positions.bin').write_bytes(np.rint(np.array(grids)*32).astype('<i2').tobytes())
    brows=[[[round(float(v),2) for v in eye[0][-2]] for eye in pair] for pair in eyes]
    nose_x=[round(nose_axis(tile,features,k%3),2) for k,(tile,features) in enumerate(zip(tiles,eyes))]
    (OUT/'rig.json').write_text(json.dumps(dict(version=1,tile=SIZE,grid=GRID,strip=STRIP,stripY=strip_y,brows=brows,noseX=nose_x))+'\n')
    build_front_hair()


if __name__=='__main__':
    build()
