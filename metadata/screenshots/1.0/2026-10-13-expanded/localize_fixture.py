"""Translate fictional Promo data in this task's disposable simulator, never app data."""
from pathlib import Path
import json
import sqlite3
import subprocess

UDID = '571B5D50-38A6-4C59-B7E2-F2F9732D7F8B'
BUNDLE = 'dev.innei.musubicho'
TERMS = {
    'Kansai with friends': '友だちと関西旅行', 'Home': '暮らしの帳',
    '3 days in Kyoto, 3 of us, ramen & temples': '京都で3日間、3人でラーメンとお寺を楽しみたい',
    'Kiyomizu-dera': '清水寺', 'Ramen Kazan': 'らーめん火山', 'Fushimi Inari Taisha': '伏見稲荷大社',
    'Arashiyama Bamboo Grove': '嵐山の竹林', 'Tenryu-ji': '天龍寺', 'Kinkaku-ji': '金閣寺',
    "Philosopher's Path": '哲学の道', 'Ginkaku-ji': '銀閣寺', 'Higashiyama': '東山',
    'Kawaramachi': '河原町', 'Fushimi': '伏見', 'Arashiyama': '嵐山', 'Kita': '北区', 'Sakyo': '左京区',
    'Souvenir 25 USD': 'お土産25米ドル', 'Souvenir': 'お土産',
    'Menya Kuromame': '麺屋くろまめ', 'Shoyu Ramen': '醤油ラーメン', 'Gyoza': '餃子', 'Tonkotsu Ramen': '豚骨ラーメン',
    'Sannenzaka': '産寧坂', 'Matcha parfait': '抹茶パフェ', 'Uji Matcha House': '宇治抹茶茶房',
    'Kaiseki Hanaya': '懐石 花屋', 'Kamo River Inn': '鴨川の宿', 'Kamo River Inn · 3 nights': '鴨川の宿 · 3泊',
    'Gion evening walk': '祇園の夕暮れ散歩', 'Gion': '祇園', 'Pontocho dinner': '先斗町で夕食', 'Pontocho Alley': '先斗町',
    'Haruka to Kyoto': 'はるかで京都へ', 'Kansai Airport Station': '関西空港駅', 'Kyoto Station': '京都駅',
    'Narita Airport Terminal 1': '成田空港 第1ターミナル', 'Kansai International Airport': '関西国際空港',
}


def translate(value):
    if isinstance(value, str):
        if value in TERMS:
            return TERMS[value]
        try:
            parsed = json.loads(value)
        except (ValueError, TypeError):
            return value
        if isinstance(parsed, (dict, list)):
            return json.dumps(translate(parsed), ensure_ascii=False, separators=(',', ':'))
        return value
    if isinstance(value, list):
        return [translate(item) for item in value]
    if isinstance(value, dict):
        return {key: translate(item) for key, item in value.items()}
    return value


def localize():
    subprocess.run(['xcrun', 'simctl', 'terminate', UDID, BUNDLE], check=False, capture_output=True)
    container = Path(subprocess.check_output(['xcrun', 'simctl', 'get_app_container', UDID, BUNDLE, 'data'], text=True).strip())
    assert UDID in str(container)
    database = container / 'Library/Application Support/Sandbox/sandbox.sqlite'
    connection = sqlite3.connect(database)
    tables = [row[0] for row in connection.execute("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")]
    for table in tables:
        columns = [row[1] for row in connection.execute(f'PRAGMA table_info("{table}")')]
        targets = [column for column in columns if column in ['name', 'title', 'merchant', 'note', 'text', 'payload', 'draft', 'json', 'address']]
        for column in targets:
            for rowid, value in connection.execute(f'SELECT rowid, "{column}" FROM "{table}" WHERE "{column}" IS NOT NULL').fetchall():
                translated = translate(value)
                if translated != value:
                    connection.execute(f'UPDATE "{table}" SET "{column}"=? WHERE rowid=?', (translated, rowid))
    assert connection.execute("SELECT count(*) FROM ledger WHERE name='友だちと関西旅行'").fetchone()[0] == 1
    # The existing Debug detail shortcut selects the oldest fictional ledger.
    connection.execute("UPDATE ledger SET createdAt='2000-01-01 00:00:00' WHERE name='友だちと関西旅行'")
    connection.commit()
    connection.close()


if __name__ == '__main__':
    localize()
