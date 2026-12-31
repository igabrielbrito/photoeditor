"""Desenha as fotos de um cartão de mentira, para o teste de importação do CI
(scripts/importacao.sh e App/Sources/Support/ImportTest.swift).

Cada foto é um RAW de verdade (DNG: mosaico de Bayer em 14 bits, com prévia JPEG
e os dados de uma câmera). Tudo é desenhado aqui: nenhuma foto de ninguém entra
no repositório.

Uso: cartao_de_teste.py <pasta DCIM> <pasta das fotos de depois>
(precisa de numpy e Pillow)

O cartão tem 12 fotos RAW:
- uma sequência de 3 fotos iguais, só a do meio nítida;
- uma foto estourada e uma escura, sozinhas no momento delas;
- uma foto em pé e uma comum, com um JPEG ao lado;
- dois fotógrafos ao mesmo tempo, com o mesmo número de foto nas duas câmeras;
- um arquivo com defeito.
Depois entram mais 8, para o mesmo evento.
"""

import io
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

WIDTH, HEIGHT = 1800, 1200
BLACK, WHITE = 512, 15871


# Desenho

def stage(seed, size=(WIDTH, HEIGHT)):
    """Um palco com luzes, uma cortina e pessoas (de 0 a 1, como na tela)."""
    rng = np.random.default_rng(seed)
    width, height = size
    base = rng.uniform(0.15, 0.55, 3)
    rows = np.linspace(1, 0.25, height)[:, None, None]
    picture = np.ones((height, width, 3)) * base * rows
    # A cortina: listras finas, para ter o que focar no fundo.
    folds = 0.82 + 0.18 * np.sin(np.arange(width) * rng.uniform(0.25, 0.6))
    picture *= folds[None, :, None]
    image = Image.fromarray((np.clip(picture, 0, 1) * 255).astype(np.uint8))

    light = Image.new("RGB", size)
    draw = ImageDraw.Draw(light)
    for _ in range(4):
        x, tilt = rng.uniform(0, width), rng.uniform(-300, 300)
        color = tuple(int(c) for c in rng.uniform(40, 120, 3))
        draw.polygon([(x, 0), (x + tilt - 130, height), (x + tilt + 130, height)], fill=color)
    light = light.filter(ImageFilter.GaussianBlur(12))
    image = Image.fromarray(np.clip(np.asarray(image, int) + np.asarray(light, int), 0, 255).astype(np.uint8))

    draw = ImageDraw.Draw(image)
    count = 1 + int(rng.integers(0, 3))
    for index in range(count):
        person(draw, rng, x=width * (index + 1) / (count + 1), base=height, scale=height / 1200 * rng.uniform(0.9, 1.25))
    return image


def person(draw, rng, x, base, scale):
    skin = tuple(int(c * rng.uniform(0.85, 1.05)) for c in (214, 170, 140))
    hair = tuple(int(c) for c in rng.uniform(20, 70, 3))
    shirt = tuple(int(c) for c in rng.uniform(60, 220, 3))
    s = 170 * scale
    top = base - 5.2 * s
    # Corpo, com uma camisa listrada.
    draw.rounded_rectangle([x - 1.5 * s, top + 2.6 * s, x + 1.5 * s, base + s], radius=s * 0.6, fill=shirt)
    for line in np.arange(top + 2.7 * s, base, s * 0.16):
        draw.line([x - 1.4 * s, line, x + 1.4 * s, line], fill=tuple(int(c * 0.6) for c in shirt), width=max(2, int(s * 0.03)))
    draw.rectangle([x - 0.32 * s, top + 2.0 * s, x + 0.32 * s, top + 2.9 * s], fill=tuple(int(c * 0.88) for c in skin))
    # Cabeça.
    draw.ellipse([x - 0.95 * s, top - 0.25 * s, x + 0.95 * s, top + 1.9 * s], fill=hair)
    draw.ellipse([x - 0.78 * s, top + 0.1 * s, x + 0.78 * s, top + 2.35 * s], fill=skin)
    for side in (-1, 1):
        eye = x + side * 0.33 * s
        draw.ellipse([eye - 0.17 * s, top + 0.98 * s, eye + 0.17 * s, top + 1.16 * s], fill=(245, 245, 245))
        draw.ellipse([eye - 0.075 * s, top + 0.99 * s, eye + 0.075 * s, top + 1.15 * s], fill=(60, 40, 30))
        draw.ellipse([eye - 0.03 * s, top + 1.03 * s, eye + 0.03 * s, top + 1.1 * s], fill=(5, 5, 5))
        draw.arc([eye - 0.22 * s, top + 0.72 * s, eye + 0.22 * s, top + 1.0 * s], 200, 340, fill=hair, width=max(2, int(0.06 * s)))
    shade = tuple(int(c * 0.72) for c in skin)
    draw.line([x, top + 1.1 * s, x + 0.1 * s, top + 1.55 * s, x - 0.06 * s, top + 1.6 * s], fill=shade, width=max(2, int(0.04 * s)))
    draw.ellipse([x - 0.3 * s, top + 1.78 * s, x + 0.3 * s, top + 1.98 * s], fill=(176, 80, 80))
    draw.line([x - 0.28 * s, top + 1.88 * s, x + 0.28 * s, top + 1.88 * s], fill=(110, 40, 40), width=max(2, int(0.025 * s)))


# Arquivo

def entry(tag, kind, values):
    """Um campo do TIFF: (código, tipo, quantidade, dados)."""
    formats = {1: "B", 3: "H", 4: "I", 7: "B"}
    if kind == 2:
        data = values.encode("ascii") + b"\0"
        return tag, kind, len(data), data
    values = list(values) if isinstance(values, (list, tuple, bytes)) else [values]
    if kind in (5, 10):
        data = b"".join(struct.pack("<ii" if kind == 10 else "<II", round(v * 10000), 10000) for v in values)
    else:
        data = struct.pack(f"<{len(values)}{formats[kind]}", *values)
    return tag, kind, len(values), data


def directory(entries, start):
    """Os campos em ordem, com os dados compridos logo depois da lista."""
    entries = sorted(entries)
    table, extra = b"", b""
    room = start + 2 + 12 * len(entries) + 4
    for tag, kind, count, data in entries:
        if len(data) <= 4:
            field = data.ljust(4, b"\0")
        else:
            if len(extra) % 2:
                extra += b"\0"
            field = struct.pack("<I", room + len(extra))
            extra += data
        table += struct.pack("<HHI", tag, kind, count) + field
    block = struct.pack("<H", len(entries)) + table + struct.pack("<I", 0) + extra
    return block + b"\0" * (len(block) % 2)


def write_dng(path, image, camera, when, exposure=1.0, orientation=1, subsec="00"):
    shown = np.asarray(image, dtype=np.float64) / 255
    linear = np.where(shown <= 0.04045, shown / 12.92, ((shown + 0.055) / 1.055) ** 2.4) * exposure
    if orientation == 8:  # em pé: a câmera grava deitada
        linear = np.rot90(linear, k=-1)
    height, width = linear.shape[:2]

    # A prévia, como a que a câmera embute.
    clipped = np.clip(linear, 0, 1)
    display = np.where(clipped <= 0.0031308, clipped * 12.92, 1.055 * clipped ** (1 / 2.4) - 0.055)
    jpeg = io.BytesIO()
    Image.fromarray((display * 255 + 0.5).astype(np.uint8)).save(jpeg, "JPEG", quality=92, subsampling=2)
    jpeg = jpeg.getvalue()

    # O sensor: cada ponto só vê uma cor, com o balanço da luz e um pouco de ruído.
    neutral = camera["neutral"]
    sensor = linear * np.array(neutral)
    mosaic = np.empty((height, width))
    mosaic[0::2, 0::2] = sensor[0::2, 0::2, 0]
    mosaic[0::2, 1::2] = sensor[0::2, 1::2, 1]
    mosaic[1::2, 0::2] = sensor[1::2, 0::2, 1]
    mosaic[1::2, 1::2] = sensor[1::2, 1::2, 2]
    rng = np.random.default_rng(len(path.name) + int(subsec))
    mosaic += rng.normal(0, 0.004, mosaic.shape) * np.sqrt(np.clip(mosaic, 0, 1) + 0.02)
    raw = np.clip(mosaic * (WHITE - BLACK) + BLACK, 0, WHITE).astype("<u2").tobytes()

    exif = [
        entry(33434, 5, camera["shutter"]), entry(33437, 5, camera["aperture"]), entry(34855, 3, camera["iso"]),
        entry(36864, 7, b"0230"), entry(36867, 2, when), entry(36868, 2, when), entry(37521, 2, subsec), entry(37386, 5, camera["focal"]),
        entry(42032, 2, camera["owner"]), entry(42033, 2, camera["serial"]), entry(42036, 2, camera["lens"]),
    ]

    def main(preview_at, raw_at, exif_at):
        return [
            entry(254, 4, 1), entry(256, 4, width), entry(257, 4, height), entry(258, 3, (8, 8, 8)), entry(259, 3, 7), entry(262, 3, 6),
            entry(271, 2, "Canon"), entry(272, 2, camera["model"]), entry(273, 4, preview_at), entry(274, 3, orientation), entry(277, 3, 3),
            entry(278, 4, height), entry(279, 4, len(jpeg)), entry(284, 3, 1), entry(305, 2, "cartao_de_teste.py"), entry(306, 2, when),
            entry(330, 4, raw_at), entry(530, 3, (2, 2)), entry(34665, 4, exif_at),
            entry(50706, 1, (1, 4, 0, 0)), entry(50707, 1, (1, 1, 0, 0)), entry(50708, 2, camera["model"]),
            entry(50721, 10, (3.2406, -1.5372, -0.4986, -0.9689, 1.8758, 0.0415, 0.0557, -0.2040, 1.0570)),
            entry(50728, 5, neutral), entry(50730, 10, 0.0), entry(50778, 3, 21),
        ]

    def sensor_fields(data_at):
        return [
            entry(254, 4, 0), entry(256, 4, width), entry(257, 4, height), entry(258, 3, 16), entry(259, 3, 1), entry(262, 3, 32803),
            entry(273, 4, data_at), entry(277, 3, 1), entry(278, 4, height), entry(279, 4, len(raw)), entry(284, 3, 1),
            entry(33421, 3, (2, 2)), entry(33422, 1, (0, 1, 1, 2)), entry(50710, 1, (0, 1, 2)), entry(50711, 3, 1),
            entry(50713, 3, (1, 1)), entry(50714, 3, BLACK), entry(50717, 3, WHITE), entry(50718, 5, (1, 1)),
            entry(50719, 4, (0, 0)), entry(50720, 4, (width, height)), entry(50829, 4, (0, 0, height, width)),
        ]

    # Os tamanhos não mudam com os endereços: monta uma vez para medir e outra com os certos.
    main_size = len(directory(main(0, 0, 0), 8))
    exif_at = 8 + main_size
    raw_at = exif_at + len(directory(exif, exif_at))
    preview_at = raw_at + len(directory(sensor_fields(0), raw_at))
    data_at = preview_at + len(jpeg) + len(jpeg) % 2
    with open(path, "wb") as file:
        file.write(struct.pack("<2sHI", b"II", 42, 8))
        file.write(directory(main(preview_at, raw_at, exif_at), 8))
        file.write(directory(exif, exif_at))
        file.write(directory(sensor_fields(data_at), raw_at))
        file.write(jpeg + b"\0" * (len(jpeg) % 2))
        file.write(raw)


# O cartão

def camera(model, serial, neutral, **changes):
    values = {
        "model": model, "serial": serial, "owner": "", "neutral": neutral, "lens": "EF 50mm f/1.4", "focal": 50.0,
        "shutter": 1 / 200, "aperture": 2.8, "iso": 1600,
    }
    return values | changes


def main():
    root, later = Path(sys.argv[1]), Path(sys.argv[2])
    first, second = root / "100EOS5D", root / "101EOS6D"
    for folder in (first, second, later):
        folder.mkdir(parents=True, exist_ok=True)
    one = camera("Canon EOS 5D Mark III", "101010", (0.52, 1.0, 0.68))
    two = camera("Canon EOS 6D", "202020", (0.60, 1.0, 0.55), lens="EF 135mm f/2L", focal=135.0)

    def shot(folder, number, seed, time, body=one, blur=0.0, size=(WIDTH, HEIGHT), **options):
        image = stage(seed, size)
        if blur:
            image = image.filter(ImageFilter.GaussianBlur(blur))
        write_dng(folder / f"IMG_{number:04}.DNG", image, body, f"2026:12:20 {time}", **options)

    # Uma sequência: só a do meio está nítida.
    shot(first, 1, 11, "19:30:00", blur=3, subsec="00")
    shot(first, 2, 11, "19:30:00", subsec="30")
    shot(first, 3, 11, "19:30:00", blur=8, subsec="60")
    # Cada uma no seu momento.
    shot(first, 4, 22, "19:31:10")
    shot(first, 5, 33, "19:33:00", exposure=14.0)
    shot(first, 6, 44, "19:34:30", size=(HEIGHT, WIDTH), orientation=8)
    # Dois fotógrafos ao mesmo tempo, e o mesmo número nas duas câmeras.
    shot(first, 7, 55, "19:36:00", subsec="00")
    shot(second, 7, 66, "19:36:00", body=two, subsec="10")
    shot(first, 8, 55, "19:36:00", subsec="40", blur=5)
    shot(second, 8, 66, "19:36:00", body=two, subsec="50", blur=5)
    shot(first, 9, 77, "19:40:00", exposure=0.04)
    # Um arquivo com defeito e um JPEG ao lado do RAW.
    (first / "IMG_0010.DNG").write_bytes(np.random.default_rng(1).bytes(300_000))
    stage(22).save(first / "IMG_0004.JPG", quality=90)
    # A segunda metade do culto.
    for index in range(8):
        shot(later, 11 + index, 100 + index, f"20:{index:02}:00")


main()
