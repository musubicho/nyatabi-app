from pathlib import Path
import importlib.util
import json
import sys
from PIL import Image

root = Path(__file__).parent
skill = Path('~/git/innei-repo/SKILL/skills/content/product-visuals/scripts/compose.py')
spec = importlib.util.spec_from_file_location('product_visuals', skill)
visuals = importlib.util.module_from_spec(spec)
spec.loader.exec_module(visuals)
bezel = Path.home() / '.cache/product-visuals/bezels/iphone-17-pro-silver-portrait.png'
for locale in ['en-US', 'zh-Hans', 'ja']:
    folder = root / 'frames' / locale
    folder.mkdir(parents=True, exist_ok=True)
    for capture in sorted((root / 'captures' / locale).glob('*.png')):
        if len(sys.argv) > 1 and f'{locale}/{capture.stem}' not in sys.argv[1:]:
            continue
        assert Image.open(capture).size == (1206, 2622), capture
        phone = visuals.scale_to_height(visuals.frame_device(bezel, capture, top=True), 1850)
        shadow, offset = visuals.contact_shadow(phone, blur=35, opacity=0.2, spread=0.86)
        phone.save(folder / capture.name)
        shadow.save(folder / (capture.stem + '-shadow.png'))
        (folder / (capture.stem + '.json')).write_text(json.dumps({'width': phone.width, 'height': phone.height, 'shadow': offset}))
        print(locale, capture.name)
