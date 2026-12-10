from PIL import Image, ImageDraw
S = 4096
img = Image.new("RGB", (S, S))
# Diagonal gradient: deep indigo (top left) to teal (bottom right)
top, bottom = (28, 32, 74), (0, 150, 150)
small = Image.new("L", (256, 256))
small.putdata([min(255, (x + y) // 2) for y in range(256) for x in range(256)])
grad = small.resize((S, S), Image.BILINEAR)
img = Image.composite(Image.new("RGB", (S, S), bottom), Image.new("RGB", (S, S), top), grad)
d = ImageDraw.Draw(img)
W = (255, 255, 255)
cx, cy = S / 2, S / 2
u = S / 1024  # design units on a 1024 grid
def rr(x0, y0, x1, y1, r): d.rounded_rectangle([cx + x0*u, cy + y0*u, cx + x1*u, cy + y1*u], radius=r*u, fill=W)
rr(-300, -26, 300, 26, 20)                    # bar
for s in (-1, 1):
    rr(*sorted((s*170, s*230)), ) if False else None
    x_in, x_out = (170, 238) if s > 0 else (-238, -170)
    rr(x_in, -190, x_out, 190, 30)            # big plate
    x_in2, x_out2 = (256, 310) if s > 0 else (-310, -256)
    rr(x_in2, -130, x_out2, 130, 26)          # small plate
    x_c0, x_c1 = (322, 352) if s > 0 else (-352, -322)
    rr(x_c0, -36, x_c1, 36, 14)               # end cap
img.resize((1024, 1024), Image.LANCZOS).save("/tmp/icon/AppIcon-1024.png")
# Preview with iOS-style rounded mask, for the PR
prev = img.resize((512, 512), Image.LANCZOS).convert("RGBA")
mask = Image.new("L", (512, 512), 0); ImageDraw.Draw(mask).rounded_rectangle([0, 0, 511, 511], radius=115, fill=255)
out = Image.new("RGBA", (512, 512), (0, 0, 0, 0)); out.paste(prev, mask=mask); out.save("/tmp/icon/preview.png")
