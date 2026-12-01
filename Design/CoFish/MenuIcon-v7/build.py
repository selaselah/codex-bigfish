#!/usr/bin/env python3
"""Build the four-part editable monochrome icon without clipping its ink."""
from pathlib import Path
import json
import subprocess
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parent
svg = ET.fromstring((root / 'Figma-Source.svg').read_text())
assert svg.attrib['viewBox'] == '0 0 1024 1024'
paths = svg.findall('.//{http://www.w3.org/2000/svg}path')
assert len(paths) == 4, 'Expected the four approved editable Figma parts'
shapes = []
for i, p in enumerate(paths):
    assert 'transform' not in p.attrib
    shape = {'name': ['Ahoge', 'Headband outline', 'Hair and bangs', 'Lower face outline'][i],
             'path': p.attrib['d'], 'ink': True}
    if i < 3:
        assert p.attrib['fill'] == 'black' and 'stroke' not in p.attrib
    else:
        assert p.attrib['stroke'] == 'black' and p.attrib['stroke-linecap'] == 'round'
        shape['strokeWidth'] = float(p.attrib['stroke-width'])
    shapes.append(shape)
out = root / 'MenuBar'
out.mkdir(exist_ok=True)
(out / 'Shapes.json').write_text(json.dumps(shapes, indent=2) + '\n')
subprocess.run(['swift', str(root / 'RenderTemplate.swift'), str(out)], check=True)
outer = ET.Element('svg', xmlns='http://www.w3.org/2000/svg', width='18', height='18', viewBox='-64 -64 1152 1152')
outer.append(svg)
ET.ElementTree(outer).write(root / 'CoFish-Menu.svg', encoding='unicode')
print('Generated full four-part vector PDF and system-template previews')
