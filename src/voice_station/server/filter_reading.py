"""Find an isolated filled filter among plain text peers for spoken Guide only."""

from dataclasses import replace
from io import BytesIO

from PIL import Image, ImageChops, ImageOps


def _runs(projection, gap=0):
    start = end = None
    for i, present in enumerate(projection):
        if not present:
            continue
        if start is not None and i - end > gap:
            yield start, end
            start = None
        if start is None:
            start = i
        end = i + 1
    if start is not None:
        yield start, end


def _button(mask, top, bottom):
    height = bottom - top
    row = mask.crop((0, top, mask.width, bottom))
    spans = list(_runs(row.getprojection()[0], height // 5))
    if not 3 <= len(spans) <= 8:
        return None
    selected = None
    for left, right in spans:
        width = right - left
        cell = row.crop((left, 0, right, height))
        _, y, _, end = cell.getbbox()
        # Peers must look like centered text, with clear space above and below.
        if (height * 0.15 <= end - y <= height * 0.65 and y >= height * 0.1
                and end <= height * 0.9 and width >= height * 0.3):
            continue
        if selected or not 1.15 * height <= width <= min(8 * height, mask.width * 0.42):
            return None
        # Reject outlines, empty color swatches, and large text blocks.
        if cell.histogram()[255] < 0.68 * width * height:
            return None
        margin = max(2, height // 6)
        inner = cell.crop((margin, margin, width - margin, height - margin))
        text = ImageChops.invert(inner).getbbox()
        if not text or text[2] - text[0] < height * 0.25 or text[3] - text[1] < height * 0.14:
            return None
        selected = left, top, right, bottom
    return selected


def filter_crop(frame):
    """No coordinates leave this function. Decline busy or ambiguous layouts."""
    if min(frame.width, frame.height) < 1 or max(frame.width, frame.height) > 1600:
        return None
    try:
        with Image.open(BytesIO(frame.jpeg), formats=["JPEG"]) as image:
            if image.size != (frame.width, frame.height) or image.mode not in ("RGB", "L"):
                return None
            gray = image.convert("L")
            background = gray.getpixel((0, 0))
            mask = gray.point([255 if abs(v - background) >= 64 else 0 for v in range(256)])
            if mask.histogram()[0] < 0.75 * image.width * image.height:
                return None
            found = None
            for top, bottom in _runs(mask.getprojection()[1]):
                if not 20 <= bottom - top <= min(128, image.height // 3):
                    continue
                box = _button(mask, top, bottom)
                if box:
                    if found:
                        return None
                    found = box
            if not found:
                return None
            # Most of the button is fill. Use its polarity to normalize
            # light and dark themes without imposing a particular hue.
            crop = gray.crop(found)
            if sum(crop.histogram()[:128]) > crop.width * crop.height // 2:
                crop = ImageOps.invert(crop)
            crop = ImageOps.autocontrast(crop, cutoff=1)
            output = BytesIO()
            crop.save(output, "JPEG", quality=90)
            return replace(frame, jpeg=output.getvalue(), width=crop.width, height=crop.height)
    except (OSError, ValueError, Image.DecompressionBombError):
        return None
