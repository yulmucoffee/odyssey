"""Odyssey asset pipeline (S1 spike subset).

Bakes open-source imagery into compact GPU-ready blobs for OdysseyRender:

  sky_diffuse.cube   NASA SVS Deep Star Maps 2020 (starmap - hiptyc): Milky Way + unresolved
                     stars, equatorial J2000 cube map, RGB9E5, 1024^2 faces.
  stars.bin          HYG v4.1 stars to V<=9.5: position (ly) + linear sRGB flux at 1 ly (blackbody from B-V).
  moon_albedo.cube   NASA SVS CGI Moon Kit LROC colour, RGBA8 sRGB, 1024^2 faces.
  moon_slope.cube    NASA SVS CGI Moon Kit LOLA elevation -> east/north slopes, RG8 snorm.

Blob format (little endian):  magic 'ODYC' | u32 version=1 | u32 pixelFormat (MTLPixelFormat raw)
  | u32 faceSize | u32 bytesPerPixel | u32 flags(1=zlib raw deflate) | payload (6 faces, Metal order)

Cube face directions follow Metal / OpenGL conventions (u right, v down per face).
Sources and credits are written to ATTRIBUTION.md.
"""
from __future__ import annotations

import csv
import struct
import sys
import zlib
from pathlib import Path

import numpy as np
import OpenEXR
import tifffile

RAW = Path(__file__).parent / "raw"
OUT = Path(__file__).resolve().parents[2] / "Packages/OdysseyKit/Sources/OdysseyRender/Assets"

MTL_RGBA8_SRGB = 71
MTL_RG8_SNORM = 32
MTL_RGB9E5 = 93


# ---------------------------------------------------------------- cube geometry
def face_dirs(n: int) -> list[np.ndarray]:
    c = (np.arange(n) + 0.5) / n * 2 - 1
    u, v = np.meshgrid(c, c)  # v increases downward
    one = np.ones_like(u)
    faces = [
        np.stack([one, -v, -u], -1),   # +X
        np.stack([-one, -v, u], -1),   # -X
        np.stack([u, one, v], -1),     # +Y
        np.stack([u, -one, -v], -1),   # -Y
        np.stack([u, -v, one], -1),    # +Z
        np.stack([-u, -v, -one], -1),  # -Z
    ]
    return [f / np.linalg.norm(f, axis=-1, keepdims=True) for f in faces]


def sample_equirect(img: np.ndarray, lon: np.ndarray, lat: np.ndarray, lon0_at_center: bool,
                    lon_increases_left: bool) -> np.ndarray:
    """Bilinear sample of an equirect image. lon, lat in radians."""
    h, w = img.shape[:2]
    lon = np.mod(lon + (np.pi if lon0_at_center else 0.0), 2 * np.pi)  # 0..2pi from left edge
    x = lon / (2 * np.pi) * w
    if lon_increases_left:
        x = w - x
    y = (0.5 - lat / np.pi) * h
    x -= 0.5
    y -= 0.5
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    fx = (x - x0)[..., None]
    fy = (y - y0)[..., None]
    x0m, x1m = np.mod(x0, w), np.mod(x0 + 1, w)
    y0c, y1c = np.clip(y0, 0, h - 1), np.clip(y0 + 1, 0, h - 1)
    im = img if img.ndim == 3 else img[..., None]
    a = im[y0c, x0m] * (1 - fx) + im[y0c, x1m] * fx
    b = im[y1c, x0m] * (1 - fx) + im[y1c, x1m] * fx
    out = a * (1 - fy) + b * fy
    return out if img.ndim == 3 else out[..., 0]


def supersampled_faces(img, n, ss, **kw):
    """Area-ish filter: render faces at n*ss and box-downsample (equirect texel ~ face texel)."""
    faces = []
    for d in face_dirs(n * ss):
        lon = np.arctan2(d[..., 1], d[..., 0])
        lat = np.arcsin(np.clip(d[..., 2], -1, 1))
        f = sample_equirect(img, lon, lat, **kw)
        if ss > 1:
            f = f.reshape(n, ss, n, ss, *f.shape[2:]).mean(axis=(1, 3))
        faces.append(f.astype(np.float32))
    return faces


def write_blob(path: Path, fmt: int, n: int, bpp: int, payload: bytes):
    comp = zlib.compressobj(9, zlib.DEFLATED, -15)
    data = comp.compress(payload) + comp.flush()
    path.write_bytes(b"ODYC" + struct.pack("<5I", 1, fmt, n, bpp, 1) + data)
    print(f"  {path.name}: {len(data) / 1e6:.1f} MB (raw {len(payload) / 1e6:.1f} MB)")


# ---------------------------------------------------------------- encoders
def encode_rgb9e5(rgb: np.ndarray) -> np.ndarray:
    rgb = np.clip(rgb, 0, 65408.0).astype(np.float64)
    maxc = rgb.max(-1)
    exp_shared = np.maximum(-16, np.floor(np.log2(np.maximum(maxc, 1e-30)))) + 1 + 15
    exp_shared = np.clip(exp_shared, 0, 31)
    denom = np.power(2.0, exp_shared - 15 - 9)
    maxm = np.floor(maxc / denom + 0.5)
    bump = maxm == 512
    exp_shared = np.where(bump, exp_shared + 1, exp_shared)
    denom = np.where(bump, denom * 2, denom)
    m = np.clip(np.floor(rgb / denom[..., None] + 0.5), 0, 511).astype(np.uint32)
    return (m[..., 0] | (m[..., 1] << 9) | (m[..., 2] << 18) | (exp_shared.astype(np.uint32) << 27)).astype("<u4")


def read_exr_rgb(path: Path) -> np.ndarray:
    with OpenEXR.File(str(path)) as f:
        ch = f.channels()
        if "RGB" in ch:
            return np.asarray(ch["RGB"].pixels, dtype=np.float32)
        return np.stack([np.asarray(ch[c].pixels, dtype=np.float32) for c in "RGB"], -1)


# ---------------------------------------------------------------- sky
SKY_KW = dict(lon0_at_center=True, lon_increases_left=True)  # SVS star maps: RA 0h centre, RA grows leftwards


def bake_sky(n=1024):
    print("sky: Deep Star Maps 2020")
    full = read_exr_rgb(RAW / "starmap_2020_4k.exr")
    hip = read_exr_rgb(RAW / "hiptyc_2020_4k.exr")
    diffuse = np.maximum(full - hip, 0.0)
    faces = supersampled_faces(diffuse, n, 2, **SKY_KW)
    payload = b"".join(encode_rgb9e5(f).tobytes() for f in faces)
    write_blob(OUT / "sky_diffuse.cube", MTL_RGB9E5, n, 4, payload)
    # Debug-only full map (for alignment checks), not bundled.
    return float(np.median(diffuse)), float(np.percentile(diffuse, 99.5))


# ---------------------------------------------------------------- stars
def cie_xyz_fit(lam_nm):
    """Wyman, Sloan & Shirley 2013 multi-lobe fit to CIE 1931 2deg CMFs."""
    l = lam_nm
    def g(x, mu, s1, s2):
        return np.exp(-0.5 * ((x - mu) / np.where(x < mu, s1, s2)) ** 2)
    x = 1.056 * g(l, 599.8, 37.9, 31.0) + 0.362 * g(l, 442.0, 16.0, 26.7) - 0.065 * g(l, 501.1, 20.4, 26.2)
    y = 0.821 * g(l, 568.8, 46.9, 40.5) + 0.286 * g(l, 530.9, 16.3, 31.1)
    z = 1.217 * g(l, 437.0, 11.8, 36.0) + 0.681 * g(l, 459.0, 26.0, 13.8)
    return x, y, z


def blackbody_rgb(temps: np.ndarray) -> np.ndarray:
    lam = np.linspace(380, 780, 81)
    xb, yb, zb = cie_xyz_fit(lam)
    lm = lam[None, :] * 1e-9
    t = temps[:, None]
    planck = 1.0 / (lm ** 5 * (np.exp(1.4388e-2 / (lm * t)) - 1.0))
    X, Y, Z = (planck * xb).sum(1), (planck * yb).sum(1), (planck * zb).sum(1)
    m = np.array([[3.2406, -1.5372, -0.4986], [-0.9689, 1.8758, 0.0415], [0.0557, -0.2040, 1.0570]])
    rgb = np.stack([X, Y, Z], -1) @ m.T
    rgb = np.maximum(rgb, 0)
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722])
    return rgb / lum[:, None]


def bake_stars(vmax=9.5):
    """HYG stars: position in light years (J2000 equatorial, Sun at origin) + linear sRGB flux
    as seen from 1 ly (flux_at(d) = rgb / d^2). Stars without a distance sit at 1e7 ly."""
    print("stars: HYG v4.1")
    pos, mags, bvs = [], [], []
    with open(RAW / "hyg_v41.csv", newline="") as fh:
        for r in csv.DictReader(fh):
            if r["id"] == "0" or not r["mag"]:
                continue
            m = float(r["mag"])
            if m > vmax:
                continue
            ra = float(r["ra"]) * np.pi / 12
            dec = np.radians(float(r["dec"]))
            d_pc = float(r["dist"]) if r["dist"] else 0.0
            d_ly = d_pc * 3.26156 if 0 < d_pc < 99999 else 1e7
            u = (np.cos(dec) * np.cos(ra), np.cos(dec) * np.sin(ra), np.sin(dec))
            pos.append(tuple(c * d_ly for c in u))
            mags.append(m - 5 * np.log10(d_ly))   # apparent magnitude seen from 1 ly
            bvs.append(float(r["ci"]) if r["ci"] else 0.65)
    pos = np.array(pos, np.float64)
    m1 = np.array(mags)
    bv = np.clip(np.array(bvs), -0.4, 2.0)
    temp = 4600 * (1 / (0.92 * bv + 1.7) + 1 / (0.92 * bv + 0.62))
    flux = np.power(10.0, -0.4 * m1)
    rgb = blackbody_rgb(temp) * flux[:, None]
    rec = np.concatenate([pos, rgb], 1).astype("<f4")
    (OUT / "stars.bin").write_bytes(b"ODYS" + struct.pack("<2I", 2, len(rec)) + rec.tobytes())
    print(f"  stars.bin: {len(rec)} stars, {rec.nbytes / 1e6:.2f} MB")


# ---------------------------------------------------------------- moon
MOON_KW = dict(lon0_at_center=True, lon_increases_left=False)


def bake_moon(n=1024):
    print("moon: CGI Moon Kit")
    col = tifffile.imread(RAW / "lroc_color_16bit_srgb_4k.tif").astype(np.float32) / 65535.0
    col = col[..., :3]
    lin = np.where(col <= 0.04045, col / 12.92, ((col + 0.055) / 1.055) ** 2.4)
    faces = supersampled_faces(lin, n, 2, **MOON_KW)
    payload = bytearray()
    for f in faces:
        s = np.where(f <= 0.0031308, f * 12.92, 1.055 * np.power(np.maximum(f, 0), 1 / 2.4) - 0.055)
        rgba = np.concatenate([s, np.ones_like(s[..., :1])], -1)
        payload += np.clip(rgba * 255 + 0.5, 0, 255).astype(np.uint8).tobytes()
    write_blob(OUT / "moon_albedo.cube", MTL_RGBA8_SRGB, n, 4, bytes(payload))

    # LOLA elevation in km, 16 px/deg (5760x2880). Slopes in east/north directions.
    dem = tifffile.imread(RAW / "ldem_16.tif").astype(np.float32)
    h, w = dem.shape
    r_km = 1737.4
    px_km = 2 * np.pi * r_km / w
    lat = (0.5 - (np.arange(h) + 0.5) / h) * np.pi
    de = (np.roll(dem, -1, 1) - np.roll(dem, 1, 1)) / (2 * px_km * np.maximum(np.cos(lat), 0.02)[:, None])
    dn = np.zeros_like(dem)
    dn[1:-1] = (dem[:-2] - dem[2:]) / (2 * px_km)
    slope = np.stack([de, dn], -1)
    faces = supersampled_faces(slope, n, 2, **MOON_KW)
    payload = bytearray()
    for f in faces:
        # store atan(slope) / (pi/2) as snorm8: handles steep crater walls without clipping
        enc = np.arctan(f) / (np.pi / 2)
        payload += np.clip(np.round(enc * 127), -127, 127).astype(np.int8).tobytes()
    write_blob(OUT / "moon_slope.cube", MTL_RG8_SNORM, n, 2, bytes(payload))


ATTRIBUTION = """# Asset attribution (generated by tools/asset-pipeline/bake.py)

| Asset | Source | Credit / licence |
|---|---|---|
| sky_diffuse.cube | NASA SVS Deep Star Maps 2020, https://svs.gsfc.nasa.gov/4851 | NASA/Goddard Space Flight Center Scientific Visualization Studio. Gaia DR2: ESA/Gaia/DPAC. NASA media guidelines (no endorsement). |
| stars.bin | HYG Database v4.1, https://github.com/astronexus/HYG-Database | CC BY-SA 4.0, David Nash / astronexus. Hipparcos: ESA. |
| moon_albedo.cube, moon_slope.cube | NASA SVS CGI Moon Kit, https://svs.gsfc.nasa.gov/4720 (LRO LROC colour, LOLA elevation) | NASA's Scientific Visualization Studio. NASA media guidelines (no endorsement). |
"""

# ---------------------------------------------------------------- planets (equirect, lazily loaded in-app)
PLANETS = {
    # out name: (source, max width)
    "earth_day.jpg": ("8k_earth_daymap.jpg", 4096),
    "earth_night.jpg": ("8k_earth_nightmap.jpg", 4096),
    "earth_clouds.jpg": ("8k_earth_clouds.jpg", 4096),
    "mercury.jpg": ("8k_mercury.jpg", 4096),
    "venus.jpg": ("4k_venus_atmosphere.jpg", 4096),
    "mars.jpg": ("8k_mars.jpg", 4096),
    "jupiter.jpg": ("8k_jupiter.jpg", 4096),
    "saturn.jpg": ("8k_saturn.jpg", 4096),
    "uranus.jpg": ("2k_uranus.jpg", 2048),
    "neptune.jpg": ("2k_neptune.jpg", 2048),
}


def bake_planets():
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    out = OUT / "planets"
    out.mkdir(exist_ok=True)
    for name, (src, w) in PLANETS.items():
        im = Image.open(RAW / src).convert("RGB")
        if im.width > w:
            im = im.resize((w, w // 2), Image.LANCZOS)
        im.save(out / name, quality=92, optimize=True)
        print(f"  {name}: {im.size} {(out / name).stat().st_size / 1e6:.1f} MB")
    ring = Image.open(RAW / "8k_saturn_ring_alpha.png").convert("RGBA")
    ring = ring.resize((2048, 1), Image.LANCZOS) if ring.height == 1 else ring.resize((2048, ring.height), Image.LANCZOS)
    ring.save(out / "saturn_ring.png")
    print("  saturn_ring.png", ring.size, ring.mode)
    p = RAW / "pluto_nh_300m.tif"
    if p.exists():
        g = Image.open(p).convert("L").resize((2048, 1024), Image.LANCZOS)
        a = np.asarray(g, np.float32) / 255.0
        # New Horizons MVIC mean colour of Pluto (tan / pale orange); the mosaic itself is panchromatic.
        tint = np.array([1.0, 0.82, 0.66])
        rgb = np.clip(a[..., None] * tint * 255, 0, 255).astype(np.uint8)
        Image.fromarray(rgb).save(out / "pluto.jpg", quality=92)
        print("  pluto.jpg")


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    which = sys.argv[1:] or ["stars", "sky", "moon", "planets"]
    if "stars" in which:
        bake_stars()
    if "sky" in which:
        print("  diffuse median/p99.5:", bake_sky())
    if "moon" in which:
        bake_moon()
    if "planets" in which:
        bake_planets()
    (Path(__file__).parent / "ATTRIBUTION.md").write_text(ATTRIBUTION)
