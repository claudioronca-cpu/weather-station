#!/bin/sh
# Preview the Kindle screens on a computer (needs python3 with Pillow and internet for live data).
#
#   tools/preview.sh OUT.png [dash|buttons|settings|cities [PAGE]]
#
# Environment: MDW_JSON=forecast.json uses a saved Open-Meteo answer instead of downloading one;
# PYTHON=/path/to/python picks the interpreter; MDW_BATT sets the battery percentage shown;
# MDW_VIEW=day|week forces a dashboard view (default: the saved setting);
# MDW_ROTATE=1 turns the finished image upside down, like the Orientation setting does on the Kindle.
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=$1
shift
WORK=${MDW_STATE:-$(mktemp -d)}
mkdir -p "$WORK/bin"
cat >"$WORK/bin/fbink" <<EOF
#!/bin/sh
exec "${PYTHON:-python3}" -I "$HERE/tools/fake_fbink.py" "\$@"
EOF
chmod +x "$WORK/bin/fbink"
rm -f "$WORK/canvas.png"
PATH="$WORK/bin:$PATH" MDW_PREVIEW=1 MDW_STATE="$WORK" MDW_BATT=${MDW_BATT:-85} \
	FAKE_FBINK_CANVAS="$WORK/canvas.png" sh "$HERE/scripts/dashboard.sh" render "$@"
cp "$WORK/canvas.png" "$OUT"
if [ "${MDW_ROTATE:-0}" = 1 ]; then
	"${PYTHON:-python3}" -I -c 'import sys; from PIL import Image; im = Image.open(sys.argv[1]); im.rotate(180).save(sys.argv[1])' "$OUT"
fi
echo "wrote $OUT"
