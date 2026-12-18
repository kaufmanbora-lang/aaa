#!/usr/bin/env bash
# Refresh the open data sources and rebuild docs/data/markers.json. Safe to run repeatedly.
#   Open GTA 6 Map (CC BY 4.0)  -> data/openmap_locations.json, data/openmap_removed.json
#   gtadb.org (CC BY 4.0)       -> data/gtadb_landmarks.json (+ landmark photos: new, replaced and withdrawn ones)
#   community mirror of the IGN map (dablon/gta-vi-strategic-map) -> new rows in data/ign_snapshot.json
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; DATA="$HERE/data"; TMP="$(mktemp -d)"
fetch() {   # url, destination: replace the file only if the download is valid JSON of a sane size
  if curl -fsSL --retry 3 -m 180 "$1" -o "$TMP/f.json" && python3 - "$TMP/f.json" "$2" <<'PY'
import json, os, sys
new = json.load(open(sys.argv[1], encoding='utf8'))
old = os.path.getsize(sys.argv[2]) if os.path.exists(sys.argv[2]) else 0
assert os.path.getsize(sys.argv[1]) > old * 0.6, 'download is much smaller than the current file'
PY
  then mv "$TMP/f.json" "$2"; echo "updated $(basename "$2")"; else echo "kept old $(basename "$2") (download failed or looked wrong)"; fi
}
RAW=https://raw.githubusercontent.com
fetch "$RAW/fbritoferreira/gta6/HEAD/public/data/locations.json" "$DATA/openmap_locations.json"
fetch "$RAW/fbritoferreira/gta6/HEAD/public/data/removed.json"   "$DATA/openmap_removed.json"
fetch "$RAW/rolux/gtadb.org/HEAD/map/data/6/landmarks.json"      "$DATA/gtadb_landmarks.json"
if curl -fsSL --retry 2 -m 120 "$RAW/dablon/gta-vi-strategic-map/HEAD/public/discovered.json" -o "$TMP/mirror.json"; then
  python3 "$HERE/snapshot_sources.py" --mirror "$TMP/mirror.json" || echo "mirror sync skipped"
fi
python3 "$HERE/fetch_photos.py" || echo "photo sync skipped"
python3 "$HERE/fetch_shots.py" || echo "screenshot sync skipped"
# cars found in guides are matched against the refreshed map again, so a spot the open maps have just added is not pinned twice
if python3 "$HERE/build_data.py" --no-cars >/dev/null 2>&1 && cp "$HERE/extras_cars.json" "$TMP/cars_prev.json" && python3 "$HERE/make_cars.py" >"$TMP/cars.txt" 2>&1; then
  tail -1 "$TMP/cars.txt"
  python3 - "$TMP/cars_prev.json" "$HERE/extras_cars.json" <<'PY'
# REVIEW lines: research pins that appeared, vanished or moved in this run. A new pin at a generic-sounding place is usually a wrong anchor.
import json, sys
old, new = ({e['id']: e for e in json.load(open(p, encoding='utf8')) if e.get('id')} for p in sys.argv[1:3])
where = lambda e: dict(e.get('f') or []).get('Привязка на карте', '')
for i, e in new.items():
    if i not in old:
        print('REVIEW new car pin :', i, e['n'], '@', where(e), (e['x'], e['y']))
    elif abs(e['x'] - old[i]['x']) > 60 or abs(e['y'] - old[i]['y']) > 60:
        print('REVIEW moved car pin:', i, e['n'], (old[i]['x'], old[i]['y']), '->', (e['x'], e['y']), '@', where(e))
for i, e in old.items():
    if i not in new:
        print('REVIEW car pin gone :', i, e['n'], '@', where(e), '(merged into a map pin, or lost its place)')
# guide entries attached to an existing map pin carry no id: report the ones that came loose or attached anew
mo, mn = ({(e['n'], e.get('merge_any') or e.get('merge')) for e in json.load(open(p, encoding='utf8')) if not e.get('id')} for p in sys.argv[1:3])
for nm, tgt in sorted(mo - mn):
    print('REVIEW car merge gone:', nm, '->', tgt, '(the guide entry no longer matches this map pin; see extras_cars_skipped.json)')
for nm, tgt in sorted(mn - mo):
    print('REVIEW new car merge :', nm, '->', tgt)
PY
else
  [ -f "$TMP/cars_prev.json" ] && cp "$TMP/cars_prev.json" "$HERE/extras_cars.json"
  echo "car re-match skipped (make_cars.py failed) - previous extras_cars.json kept"; tail -3 "$TMP/cars.txt" 2>/dev/null
fi
python3 "$HERE/build_data.py"
rm -rf "$TMP"
