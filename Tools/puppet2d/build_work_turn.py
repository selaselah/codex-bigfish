"""Measure bidirectional motion between original turn_to_work cels. Requires NumPy and OpenCV."""
import hashlib
import struct
from pathlib import Path

import cv2
import numpy as np

ASSETS = Path(__file__).resolve().parents[2] / 'Native/FishStatusGlass/Resources/Puppet2D/h3_mp4'
WIDTH, HEIGHT, STEP = 624, 832, 16


def on_stage(frame):
    h, w = frame.shape[:2]
    scale = .88 * min(WIDTH / w, HEIGHT / h)
    affine = np.float32([[scale,0,(WIDTH-w*scale)/2], [0,scale,(HEIGHT-h*scale)/2+12.8]])
    b,g,r = frame.astype(float).transpose(2,0,1)
    alpha = np.clip(1-(g-np.maximum(r,b)-7)/70,0,1)
    gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)*alpha + 128*(1-alpha)
    return cv2.warpAffine(gray.astype('uint8'),affine,(WIDTH,HEIGHT),borderValue=128)


def field(engine, first, second):
    flow = engine.calc(first,second,None)
    # Occluded regions have no one-to-one correspondence. Smooth an abrupt flow
    # boundary until the halfway warp has positive area throughout the grid.
    flow = cv2.copyMakeBorder(flow,0,1,0,1,cv2.BORDER_REPLICATE)
    grid = cv2.GaussianBlur(flow,(0,0),3)[::STEP,::STEP].copy()
    nodes = np.stack(np.meshgrid(np.arange(grid.shape[1])*STEP,np.arange(grid.shape[0])*STEP),axis=-1)
    for _ in range(16):
        mid = nodes + .5*grid
        a,b,c,d = mid[:-1,:-1],mid[:-1,1:],mid[1:,1:],mid[1:,:-1]
        cross = lambda u,v: u[:,:,0]*v[:,:,1]-u[:,:,1]*v[:,:,0]
        bad = np.minimum(cross(b-a,c-a),cross(c-a,d-a)) < .22*STEP*STEP
        if not bad.any():
            return np.rint(grid*64).astype('<i2')
        vertices = np.zeros(grid.shape[:2],bool)
        for oy,ox in ((0,0),(0,1),(1,0),(1,1)):
            vertices[oy:oy+bad.shape[0],ox:ox+bad.shape[1]] |= bad
        grid[vertices] = cv2.GaussianBlur(grid,(5,5),1)[vertices]
    raise ValueError('non-invertible motion field')


def build():
    video = ASSETS/'turn_to_work.mp4'
    reader = cv2.VideoCapture(str(video))
    frames = []
    while True:
        ok, frame = reader.read()
        if not ok: break
        frames.append(on_stage(frame))
    reader.release()
    if len(frames)<2: raise ValueError('turn footage is missing')
    header = struct.pack('<4s32s4H',b'CFM1',hashlib.sha256(video.read_bytes()).digest(),
                         WIDTH,HEIGHT,STEP,len(frames))
    engine = cv2.DISOpticalFlow_create(cv2.DISOPTICAL_FLOW_PRESET_MEDIUM)
    engine.setFinestScale(1)
    chunks = [header]
    for a,b in zip(frames,frames[1:]):
        chunks.extend((field(engine,a,b).tobytes(),field(engine,b,a).tobytes()))
    (ASSETS/'turn_to_work.motion').write_bytes(b''.join(chunks))


if __name__=='__main__':
    build()
