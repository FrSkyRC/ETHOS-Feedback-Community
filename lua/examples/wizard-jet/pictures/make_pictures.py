# Builds the pictures of the Jet wizard from coloured top views (RGBA PNG, transparent
# background, each surface filled with its colour of COLOURS):
# - <layout>.png: the tile of the Layout page (all surfaces coloured)
# - <layout>_base.png: the top view with all surfaces grey
# - <layout>_<surface>.png: one surface in its colour, cropped
# It prints the sizes and positions to copy in the PICTURES table of main.lua.
#
# python make_pictures.py <sources folder> <destination folder>
import sys
from PIL import Image

SRC, DST = sys.argv[1], sys.argv[2]

LAYOUTS = [("j10", "img03.png"), ("f22", "img04.png"), ("f18", "img05.png"), ("f35", "img06.png")]

COLOURS = {
  "ailerons": (255, 122, 26),
  "tailerons": (31, 111, 209),
  "rudders": (138, 63, 209),
  "canard": (24, 196, 232),
  "flaps": (242, 194, 0),
  "lef": (43, 179, 163),
  "tv": (232, 52, 58),
}

BASE_HEIGHT = 320
TILE_HEIGHT = 240

def classify(p):
  r, g, b, a = p
  if a == 0:
    return None
  if max(r, g, b) - min(r, g, b) < 60:  # grey: fuselage, outlines, anti-aliasing with grey
    return None
  best, dist = None, 1e9
  for name, c in COLOURS.items():
    d = (r - c[0]) ** 2 + (g - c[1]) ** 2 + (b - c[2]) ** 2
    if d < dist:
      best, dist = name, d
  return best

for layout, file in LAYOUTS:
  im = Image.open(f"{SRC}/{file}").convert("RGBA")
  im = im.crop(im.getbbox())
  w, h = im.size

  # the tile (all coloured)
  tile = im.resize((round(w * TILE_HEIGHT / h), TILE_HEIGHT), Image.LANCZOS)
  tile.save(f"{DST}/{layout}.png", optimize=True)

  # the surfaces layers (same size as the original)
  pixels = im.load()
  layers = {}
  base = im.copy()
  basePixels = base.load()
  fill = (238, 240, 242, 255)
  for y in range(h):
    for x in range(w):
      p = pixels[x, y]
      name = classify(p)
      if name:
        if name not in layers:
          # transparent pixels in the surface colour: no dark fringe once resized
          c = COLOURS[name]
          layers[name] = Image.new("RGBA", (w, h), (c[0], c[1], c[2], 0))
        layers[name].putpixel((x, y), p)
        basePixels[x, y] = fill

  scale = BASE_HEIGHT / h
  size = (round(w * scale), BASE_HEIGHT)
  base = base.resize(size, Image.LANCZOS)
  base.save(f"{DST}/{layout}_base.png", optimize=True)

  entries = []
  for name in COLOURS:
    if name not in layers:
      continue
    layer = layers[name].resize(size, Image.LANCZOS)
    box = layer.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
    if not box:
      continue
    layer.crop(box).save(f"{DST}/{layout}_{name}.png", optimize=True)
    entries.append(f"{name}={{{box[0]}, {box[1]}, {box[2] - box[0]}, {box[3] - box[1]}}}")
  print(f"{layout}: width={size[0]}, height={size[1]}, tileWidth={tile.size[0]}, tileHeight={tile.size[1]},")
  print(f"  surfaces={{{', '.join(entries)}}}")

