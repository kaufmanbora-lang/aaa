#!/usr/bin/env python3
"""Keep docs/photos in step with the in-game photos of GTADB landmarks (CC BY 4.0, gtadb.org).

  - a landmark with a photo and none on disk: download it;
  - GTADB replaced the photo (its timestamp differs from the one in data/photo_state.json): download it again -
    GTADB also reuses the ids of deleted landmarks, so an old file can show a different object;
  - the landmark is gone, has no in-game photo any more, or is tagged L1..L8 (screenshots from leaked material,
    never published here): delete the file;
  - GTADB took the leak tag off a landmark but its photo is older than the game (data/leak_seen.json remembers every
    landmark that ever carried the tag): still leaked material, not published until GTADB replaces the photo.
"""
import io, json, os, re, sys, urllib.error, urllib.parse, urllib.request
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
out = os.path.join(HERE, '..', '..', 'docs', 'photos')
state_path = os.path.join(HERE, 'data', 'photo_state.json')
G = json.load(open(os.path.join(HERE, 'data', 'gtadb_landmarks.json'), encoding='utf8'))
state = json.load(open(state_path, encoding='utf8')) if os.path.exists(state_path) else {}     # landmark id -> photo timestamp
leak = re.compile(r'^l\d+$')
RELEASE = 1795046400        # 2026-11-19 UTC, the day the game came out: an older photo cannot be an in-game screenshot
seen_path = os.path.join(HERE, 'data', 'leak_seen.json')
leak_seen = set(json.load(open(seen_path, encoding='utf8'))) if os.path.exists(seen_path) else set()
leak_seen |= {k for k, it in G.items() if any(leak.match(t) for t in (it[6] or []))}
json.dump(sorted(leak_seen, key=lambda k: int(k[1:])), open(seen_path, 'w', encoding='utf8'), separators=(',', ':'))
BASE = 'https://raw.githubusercontent.com/rolux/gtadb.org/HEAD/map/photos/6/'
limit = int(sys.argv[1]) if len(sys.argv) > 1 else 400


def stamp(it):      # when GTADB last changed the in-game photo (0: none)
    return it[8][1] if len(it) > 8 and isinstance(it[8], list) and len(it[8]) > 1 else 0


def wanted(key, it):
    return bool(isinstance(it[2], list) and it[2]) and not any(leak.match(t) for t in (it[6] or [])) \
        and not (key in leak_seen and stamp(it) < RELEASE)


removed = 0
for fn in sorted(os.listdir(out)):
    key = fn[:-4]
    if fn.endswith('.jpg') and re.fullmatch(r'L\d+', key) and not (key in G and wanted(key, G[key])):
        os.remove(os.path.join(out, fn)); state.pop(key, None); removed += 1

n = refreshed = fail = left = 0
for key, it in G.items():
    if not wanted(key, it):
        continue
    dst = os.path.join(out, f'{key}.jpg')
    have = os.path.exists(dst)
    if have and key not in state:       # a file from before the timestamps were recorded: taken as current
        state[key] = stamp(it)
    if have and state[key] == stamp(it):
        continue
    if n + refreshed >= limit:
        left += 1
        continue
    try:
        raw = urllib.request.urlopen(BASE + urllib.parse.quote(f'{key},ig.jpg'), timeout=60).read()
        im = Image.open(io.BytesIO(raw)).convert('RGB')
        if max(im.size) > 960:
            im.thumbnail((960, 960), Image.LANCZOS)
        im.save(dst, 'JPEG', quality=80, optimize=True, progressive=True)
        state[key] = stamp(it)
        if have:
            refreshed += 1
        else:
            n += 1
    except Exception as e:      # a missing photo must never break the data update
        fail += 1
        if have and isinstance(e, urllib.error.HTTPError) and e.code == 404:     # replaced upstream by nothing we can fetch
            os.remove(dst); state.pop(key, None); removed += 1
for key in [k for k in state if not os.path.exists(os.path.join(out, f'{k}.jpg'))]:
    del state[key]
json.dump(dict(sorted(state.items(), key=lambda kv: int(kv[0][1:]))), open(state_path, 'w', encoding='utf8'), separators=(',', ':'))
print(f'new photos: {n}, refreshed: {refreshed}, removed: {removed}, failed: {fail}' + (f', left for the next run: {left}' if left else ''))
