"""Capture existing Promo scenes on this task's disposable simulator only."""
from pathlib import Path
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import time
from PIL import Image

ROOT = Path(__file__).parent
UDID = '571B5D50-38A6-4C59-B7E2-F2F9732D7F8B'
BUNDLE = 'dev.innei.musubicho'
MEDIA = Path('~/git/innei-repo/nyatabi-promo/assets/generated')


def sim(*args, check=True):
    # Reopened fictional chat history uses a configured, non-networked fixture provider.
    environment = dict(os.environ, SIMCTL_CHILD_AGENT_API_KEY='promo-fixture-placeholder',
                       SIMCTL_CHILD_AGENT_PROVIDER='openai', SIMCTL_CHILD_AGENT_BASE_URL='http://127.0.0.1:8768/v1')
    return subprocess.run(['xcrun', 'simctl', *args], check=check, capture_output=True, text=True, env=environment).stdout.strip()


def shot(folder, name):
    path = folder / (name + '.png')
    sim('io', UDID, 'screenshot', str(path))
    assert Image.open(path).size == (1206, 2622), path


def capture(locale, scene, names):
    language = 'en' if locale == 'en-US' else locale
    world = 'bangkok' if locale == 'zh-Hans' else 'kansai'
    region = {'en-US': 'en_US', 'zh-Hans': 'zh_CN', 'ja': 'ja_JP'}[locale]
    folder = ROOT / 'captures' / locale
    folder.mkdir(parents=True, exist_ok=True)
    sim('terminate', UDID, BUNDLE, check=False)
    container = Path(sim('get_app_container', UDID, BUNDLE, 'data'))
    assert UDID in str(container)
    target = container / 'Documents/promo'
    target.mkdir(parents=True, exist_ok=True)
    for name in ['flight-confirmation.png', 'ramen-receipt.jpg', 'electricity-bill.png']:
        source = {'flight-confirmation.png': 'flight-confirmation-zh.png', 'ramen-receipt.jpg': 'bangkok-receipt.jpg', 'electricity-bill.png': 'electricity-bill-zh.png'}.get(name, name) if world == 'bangkok' else name
        shutil.copy2(MEDIA / source, target / (source if world == 'bangkok' else name))
    sim('launch', UDID, BUNDLE, '-debug-fresh', '-onboarded', 'YES', '-footprint.introShown', 'YES',
        '-account-signed-out', '-developer.sandbox', 'YES', '-developer.enabled', '<false/>',
        '-AppleLanguages', f'({language})', '-AppleLocale', region, '-promo-world', world, '-promo', scene)
    started = time.monotonic()
    for delay, name in names:
        time.sleep(max(0, delay - (time.monotonic() - started)))
        shot(folder, name)
    # Let the existing director finish, then preserve its outcome as capture provenance.
    time.sleep(max(0, 17 - (time.monotonic() - started)))
    timeline = json.loads((container / 'Documents/promo-timeline.json').read_text())
    assert timeline['scene'] == scene, timeline['scene']
    errors = [event['label'] for event in timeline['events'] if event['label'].startswith('error:')]
    (folder / (scene + '-timeline.json')).write_text(json.dumps(timeline, indent=2) + '\n')
    assert not errors, errors
    if locale == 'ja':
        from localize_fixture import localize
        localize()
        shortcut = 'open-detail' if scene == 'ep2-snap' else 'open-ledger:友だちと関西旅行'
        sim('launch', UDID, BUNDLE, '-onboarded', 'YES', '-account-signed-out', '-developer.sandbox', 'YES', '-developer.enabled', '<false/>', '-AppleLanguages', '(ja)', '-AppleLocale', 'ja_JP', '-debug-open', shortcut)
        time.sleep(4)
        for _, name in names:
            shot(folder, name)
    if scene == 'full-currency':
        sim('terminate', UDID, BUNDLE, check=False)
        connection = sqlite3.connect(container / 'Library/Application Support/Sandbox/sandbox.sqlite')
        # The fictional trip is the only JPY/THB ledger; use it for the existing detail shortcut.
        currency = 'THB' if locale == 'zh-Hans' else 'JPY'
        connection.execute("UPDATE ledger SET createdAt='2000-01-01 00:00:00' WHERE defaultCurrency=?", (currency,))
        connection.commit()
        connection.close()
        sim('launch', UDID, BUNDLE, '-onboarded', 'YES', '-account-signed-out', '-developer.sandbox', 'YES',
            '-developer.enabled', '<false/>', '-AppleLanguages', f'({language})', '-AppleLocale', region, '-debug-open', 'open-detail')
        time.sleep(4)
        shot(folder, '07-currency')
    print(locale, scene, ', '.join(name for _, name in names), flush=True)


if __name__ == '__main__':
    locale = sys.argv[1]
    sim('status_bar', UDID, 'override', '--time', '9:41', '--dataNetwork', 'wifi', '--wifiBars', '3', '--cellularBars', '4', '--batteryState', 'discharging', '--batteryLevel', '100')
    scenes = [('ep1-plan', [(15, '02-ai-plan')]), ('ep2-snap', [(15, '04-receipt')]),
              ('ep3-settle', [(15, '06-settle')]), ('full-currency', [(15, '07-currency')])]
    if locale == 'en-US':
        scenes += [('ep3-overview', [(4.7, '01-trip'), (15, '05-spending')]),
                   ('ep1-map', [(15, '03-map')]), ('ep4-sync', [(15, '08-daily')])]
    for scene, names in scenes:
        if len(sys.argv) < 3 or scene in sys.argv[2:]:
            capture(locale, scene, names)
