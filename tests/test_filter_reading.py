"""Portable synthetic filter rows."""

from dataclasses import replace
from io import BytesIO

import pytest
from PIL import Image, ImageDraw

from voice_station.server.filter_reading import filter_crop
from voice_station.types import Frame


def row(*, dark=False, selected=(1,), second=False, text=True, outline=False):
    bg, fg = ("black", "white") if dark else ("white", "black")
    image = Image.new("RGB", (580, 280), bg)
    draw = ImageDraw.Draw(image)
    for y in ([40, 160] if second else [40]):
        for i in range(3):
            x = 20 + i * 180
            if i in selected:
                draw.rounded_rectangle((x, y, x + 140, y + 49), 10, None if outline else fg, fg, width=2)
            if text or i not in selected:
                # Abstract glyphs avoid platform font or locale dependencies.
                ink = bg if i in selected and not outline else fg
                for k in range(6):
                    draw.rectangle((x + 25 + k * 12, y + 16, x + 31 + k * 12, y + 32), fill=ink)
    data = BytesIO()
    image.save(data, "JPEG", quality=90)
    return Frame(data.getvalue(), image.width, image.height, 5, seq=7, meta={"display": 1})


@pytest.mark.parametrize("dark", [True, False])
@pytest.mark.parametrize("index", range(3))
def test_unique_filled_label_retains_identity(dark, index):
    frame = row(dark=dark, selected=(index,))
    small = filter_crop(frame)
    with Image.open(BytesIO(small.jpeg)) as crop:
        assert crop.getpixel((16, 20)) > 230
        assert crop.getpixel((28, 20)) < 25
    assert (small.width, small.height) == (141, 50)
    assert small.seq == frame.seq and small.meta == frame.meta and small.t == frame.t
    assert len(small.jpeg) < len(frame.jpeg)


@pytest.mark.parametrize("options", [
    {"selected": ()}, {"selected": (0, 1)}, {"second": True}, {"text": False}, {"outline": True},
])
def test_unreliable_layouts_use_original_view(options):
    assert filter_crop(row(**options)) is None


def test_invalid_or_mismatched_images_do_not_produce_crops():
    frame = row()
    for bad in (replace(frame, jpeg=b"invalid"), replace(frame, width=680), replace(frame, height=8000)):
        assert filter_crop(bad) is None
