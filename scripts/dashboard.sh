#!/bin/sh
# Weather Station: weather and "what to wear" dashboard for the Kindle Paperwhite 1.
# KUAL extension, POSIX sh (BusyBox), FBInk for drawing, Open-Meteo for the forecast.
#
#   dashboard.sh start   fork the main loop into the background (used by KUAL)
#   dashboard.sh run     the main loop in the foreground
#   dashboard.sh stop    stop the loop and give the screen back to the Kindle
#
# Cycle: Wi-Fi on -> fetch -> Wi-Fi off -> draw -> RTC alarm for the next full hour -> suspend.
# Waking the Kindle with the power button shows ☰ (settings) and ✕ (close) for IDLE_SECONDS.

# --- settings ------------------------------------------------------------------------------------

IDLE_SECONDS=60    # after a power-button wake: seconds without a tap before sleeping again
WIFI_WAIT=45       # seconds to wait for Wi-Fi to connect
FETCH_TRIES=3      # forecast download attempts per update
TAP_QUIET=1        # ignore taps for this many seconds after a full screen refresh
LIGHT_MAX=24       # highest frontlight level (Paperwhite: 0-24); 0 is off

# KUAL starts actions with an almost empty PATH: set the system one before running any command
# (as Meteo Alarm Kindle does), or dirname, date, setsid, stop/start framework are not found.
PATH="/usr/sbin:/usr/bin:/sbin:/bin:/mnt/us/libkh/bin${PATH:+:$PATH}"
export PATH

DIR=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
[ -f "$DIR/scripts/dashboard.sh" ] || DIR=/mnt/us/extensions/weather-station
STATE=${MDW_STATE:-/tmp/weather-station}
LOG=$DIR/dashboard.log
USER_CONF=$DIR/user.conf
FR=$DIR/fonts/LiberationSans-Regular.ttf
FB=$DIR/fonts/LiberationSans-Bold.ttf
ICONS=$DIR/icons

# Reuse binaries from this extension first, then from the Meteo Alarm Kindle app or other common
# Kindle hack locations.
PATH="$DIR/bin:/mnt/us/extensions/meteo-alarm-kindle-ro/bin:/mnt/us/extensions/meteoalarmkindle/bin:$PATH:/mnt/us/usbnet/bin:/mnt/us/bin"
export PATH

mkdir -p "$STATE"
# First sign of life: every call leaves a line, even if something later fails.
echo "$(date '+%Y-%m-%d %H:%M:%S') called: $0 $* (cwd $(pwd))" >>"$LOG" 2>/dev/null

# --- small helpers -------------------------------------------------------------------------------

log() {
	echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >>"$LOG"
}

trim_log() {
	if [ -f "$LOG" ] && [ "$(wc -l <"$LOG")" -gt 400 ]; then
		tail -n 300 "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"
	fi
}

# next_update: epoch of the next update, always just after a full hour (8:00, 9:00, 10:00 ...).
# The hour boundaries of the epoch are the local ones in every time zone of cities.txt (whole-hour
# offsets). The +55 makes a wake a little before the hour count as that hour's update.
next_update() {
	echo $((($(date +%s) + 55) / 3600 * 3600 + 3600 + 5))
}

nap() {
	usleep 300000 2>/dev/null || sleep 1
}


preview() {
	[ -n "$MDW_PREVIEW" ]
}

# --- user settings (city, unit) ------------------------------------------------------------------

load_settings() {
	CITY=Milan UNIT=C LIGHT=0 VIEW=week ORIENT=0
	[ -f "$USER_CONF" ] && . "$USER_CONF"
	case $LIGHT in '' | *[!0-9]*) LIGHT=0 ;; esac
	[ "$LIGHT" -gt "$LIGHT_MAX" ] && LIGHT=$LIGHT_MAX
	case $ORIENT in 0 | 1) ;; *) ORIENT=0 ;; esac
	line=$(grep -v '^#' "$DIR/cities.txt" | grep "^$CITY|" | head -n 1)
	[ -z "$line" ] && line=$(grep -v '^#' "$DIR/cities.txt" | head -n 1)
	IFS='|' read -r CITY COUNTRY LAT LON CITY_TZ <<EOF
$line
EOF
	[ "$UNIT" = F ] || UNIT=C
	[ "$VIEW" = day ] || VIEW=week
	# Preview only: tools/preview.sh can force a view without touching user.conf.
	[ "$MDW_PREVIEW" = 1 ] && case ${MDW_VIEW:-} in day | week) VIEW=$MDW_VIEW ;; esac
}

save_settings() {
	printf 'CITY="%s"\nUNIT="%s"\nLIGHT="%s"\nVIEW="%s"\nORIENT="%s"\n' "$CITY" "$UNIT" "$LIGHT" "$VIEW" "$ORIENT" >"$USER_CONF"
}

# list_countries / list_cities COUNTRY: the picker lists, one name per line, A to Z
list_countries() {
	grep -v '^#' "$DIR/cities.txt" | grep '|' | cut -d'|' -f2 | LC_ALL=C sort -u
}

list_cities() {
	grep -v '^#' "$DIR/cities.txt" | grep '|' | awk -F'|' -v c="$1" '$2 == c { print $1 }' | LC_ALL=C sort
}

# --- screen geometry: a 758x1024 canvas scaled to the real screen ---------------------------------

layout_init() {
	CW=758 CH=1024
	eval "$(fbink -e 2>/dev/null | tr ';' '\n' | grep -e '^viewWidth=' -e '^viewHeight=')"
	SCR_W=${viewWidth:-758}
	SCR_H=${viewHeight:-1024}
	S=$((SCR_W * 1000 / CW))
	[ $((SCR_H * 1000 / CH)) -lt "$S" ] && S=$((SCR_H * 1000 / CH))
	OX=$(((SCR_W - CW * S / 1000) / 2))
	OY=$(((SCR_H - CH * S / 1000) / 2))
}

px_x() { echo $((OX + $1 * S / 1000)); }
px_y() { echo $((OY + $1 * S / 1000)); }
px_len() {
	v=$(($1 * S / 1000))
	[ "$v" -lt 1 ] && v=1
	echo "$v"
}

# --- drawing (nothing reaches the panel until fb_full / fb_area) ----------------------------------

fb_clear() {
	fbink -q -b -k >/dev/null 2>&1
}

# fb_full: flashing full refresh (clears ghosting)
fb_full() {
	fbink -q -f -s >/dev/null 2>&1
	date +%s >"$STATE/refreshed"
}

# fb_area TOP LEFT WIDTH HEIGHT: refresh one rectangle without a flash
fb_area() {
	fbink -q -s top="$(px_y "$1")",left="$(px_x "$2")",width="$(px_len "$3")",height="$(px_len "$4")" >/dev/null 2>&1
}

# rect TOP LEFT WIDTH HEIGHT COLOR (BLACK, GRAY1..GRAYE, WHITE)
rect() {
	fbink -q -b -B "$5" -k top="$(px_y "$1")",left="$(px_x "$2")",width="$(px_len "$3")",height="$(px_len "$4")" >/dev/null 2>&1
}

# frame TOP LEFT WIDTH HEIGHT: white box with a 2 px black outline
frame() {
	rect "$1" "$2" "$3" "$4" BLACK
	rect $(($1 + 2)) $(($2 + 2)) $(($3 - 4)) $(($4 - 4)) WHITE
}

# img FILE X Y W H
img() {
	[ -f "$1" ] || { log "missing image $1"; return 0; }
	fbink -q -b -g file="$1",x="$(px_x "$2")",y="$(px_y "$3")",w="$(px_len "$4")",h="$(px_len "$5")" >/dev/null 2>&1
}

# txt FONT PX TOP LEFT TEXT [COLOR]: left-aligned text
txt() {
	fbink -q -b -O -C "${6:-BLACK}" -t regular="$1",px="$(px_len "$2")",top="$(px_y "$3")",left="$(px_x "$4")" -- "$5" >/dev/null 2>&1
}

# ctxt FONT PX TOP X0 X1 TEXT [COLOR]: text centered between X0 and X1
ctxt() {
	fbink -q -b -O -m -C "${7:-BLACK}" -t regular="$1",px="$(px_len "$2")",top="$(px_y "$3")",left="$(px_x "$4")",right="$((SCR_W - $(px_x "$5")))" -- "$6" >/dev/null 2>&1
}

# inv_ctxt FONT PX TOP X0 X1 TEXT: like ctxt, in the inverse of what is underneath (white on
# the black graph). FBInk's overlay mode (-o); -C WHITE text did not show on the Kindle.
inv_ctxt() {
	fbink -q -b -o -m -t regular="$1",px="$(px_len "$2")",top="$(px_y "$3")",left="$(px_x "$4")",right="$((SCR_W - $(px_x "$5")))" -- "$6" >/dev/null 2>&1
}

message() {
	fb_clear
	ctxt "$FB" 40 440 0 758 "$1"
	[ -n "$2" ] && ctxt "$FR" 26 500 0 758 "$2" GRAY5
	fb_full
}

# --- Kindle system --------------------------------------------------------------------------------

ui_off() {
	preview && return 0
	lipc-set-prop com.lab126.powerd preventScreenSaver 1 >/dev/null 2>&1
	lipc-set-prop com.lab126.pillow disableEnablePillow disable >/dev/null 2>&1
	stop framework >/dev/null 2>&1
	sleep 3
	lipc-set-prop com.lab126.pillow disableEnablePillow disable >/dev/null 2>&1
}

ui_on() {
	preview && return 0
	# Put the panel back upright before handing the screen to the framework.
	restore_panel_orientation
	# Close app: switch the standby timer off so the screen stays on while the framework
	# restarts (it can take up to a minute), and show a plain "please wait" screen.
	lipc-set-prop com.lab126.powerd preventScreenSaver 1 >/dev/null 2>&1
	message "Please wait up to 1 min"
	# Let the normal standby timer run again once the framework has had time to come up.
	( sleep 60; lipc-set-prop com.lab126.powerd preventScreenSaver 0 >/dev/null 2>&1 ) >/dev/null 2>&1 &
	lipc-set-prop com.lab126.cmd wirelessEnable 1 >/dev/null 2>&1
	lipc-set-prop com.lab126.pillow disableEnablePillow enable >/dev/null 2>&1
	start framework >/dev/null 2>&1
}

# Upside-down option: the e-ink driver rotates the panel, so everything FBInk draws (text, images
# and rectangles) turns with it. On mxcfb Kindles (Touch, Paperwhite and newer) the rotation lives
# in .../fb0/rotate. Panels are mounted sideways, so upright portrait is usually 1 or 3, not 0:
# the opposite way round is always two quarter-turns away, (current + 2) mod 4. Legacy einkfb
# Kindles (K3, K4) take an absolute orientation_t through /proc/eink_fb/update_display
# (14 1 = inverted portrait, 14 0 = normal). Touches are mirrored separately in interactive(),
# since the touch panel keeps reporting coordinates in the upright frame.
ROTATE_SAVE=$STATE/rotation
rotate_init() {
	[ "$ROTATE_INIT" = 1 ] && return 0
	ROTATE_FILE="" ROTATE_BASE=0
	for f in /sys/class/graphics/fb0/rotate \
		/sys/devices/platform/mxc_epdc_fb/graphics/fb0/rotate \
		/sys/devices/platform/imx_epdc_fb/graphics/fb0/rotate; do
		[ -w "$f" ] || continue
		ROTATE_FILE=$f
		v=$(cat "$f" 2>/dev/null)
		case $v in '' | *[!0-9]*) v=0 ;; esac
		ROTATE_BASE=$((v & 3))
		ROTATE_INIT=1
		log "rotate: $ROTATE_FILE (base $ROTATE_BASE)"
		return 0
	done
	# No sysfs rotation: legacy einkfb may still offer it through procfs.
	[ -w /proc/eink_fb/update_display ] || return 1
	ROTATE_INIT=1
	log "rotate: /proc/eink_fb/update_display"
	return 0
}

# set_panel_orientation upside-down|normal: turn the panel. Returns 1 if the device cannot.
set_panel_orientation() {
	preview && return 0
	rotate_init || return 1
	if [ -n "$ROTATE_FILE" ]; then
		case $1 in
		upside-down) v=$(((ROTATE_BASE + 2) & 3)) ;;
		*) v=$ROTATE_BASE ;;
		esac
		echo "$v" >"$ROTATE_FILE" 2>/dev/null || return 1
		# Read it back where the driver allows it: a successful echo is not proof it took.
		r=$(cat "$ROTATE_FILE" 2>/dev/null)
		case $r in '' | *[!0-9]*) return 0 ;; esac
		[ $((r & 3)) -eq "$v" ] || return 1
		return 0
	fi
	[ -w /proc/eink_fb/update_display ] || return 1
	case $1 in
	upside-down) echo 14 1 >/proc/eink_fb/update_display 2>/dev/null ;;
	*) echo 14 0 >/proc/eink_fb/update_display 2>/dev/null ;;
	esac
}

# restore_panel_orientation: back to the upright rotation. If the app stopped without cleaning up
# (it died while upside down), the saved rotation tells a fresh "stop" command how to undo it.
restore_panel_orientation() {
	preview && return 0
	if [ "$ROTATE_INIT" != 1 ] && [ -f "$ROTATE_SAVE" ]; then
		rotate_init
		b=$(cat "$ROTATE_SAVE" 2>/dev/null)
		case $b in '' | *[!0-9]*) ;; *) ROTATE_BASE=$((b & 3)) ;; esac
	fi
	[ "$ROTATE_INIT" = 1 ] && set_panel_orientation normal >/dev/null 2>&1
	ORIENT_ACTIVE=0
	rm -f "$ROTATE_SAVE"
}

# apply_orientation: follow the ORIENT setting. ORIENT_ACTIVE is 1 only when the panel really
# turned, so drawing and touch handling stay in sync if a device cannot rotate.
apply_orientation() {
	if [ "$ORIENT" = 1 ]; then
		if set_panel_orientation upside-down; then
			ORIENT_ACTIVE=1
			preview || echo "$ROTATE_BASE" >"$ROTATE_SAVE"
			return 0
		fi
		set_panel_orientation normal >/dev/null 2>&1
		ORIENT_ACTIVE=0
		rm -f "$ROTATE_SAVE"
		log "orientation: upside down not supported"
		return 1
	fi
	set_panel_orientation normal >/dev/null 2>&1
	ORIENT_ACTIVE=0
	rm -f "$ROTATE_SAVE"
	return 0
}

# Frontlight: the app keeps it off while the Kindle sleeps (the firmware does not do that once
# the framework is stopped) and lights it at the user's level only after a power-button wake.
light_get() {
	lipc-get-prop com.lab126.powerd flIntensity 2>/dev/null
}

# light_set LEVEL (0..LIGHT_MAX): through powerd; if that does not take, straight to sysfs.
light_set() {
	preview && return 0
	lipc-set-prop com.lab126.powerd flIntensity "$1" >/dev/null 2>&1 ||
		lipc-set-prop -i com.lab126.powerd flIntensity "$1" >/dev/null 2>&1
	[ "$(light_get)" = "$1" ] && return 0
	for lb in /sys/class/backlight/*; do
		[ -w "$lb/brightness" ] || continue
		lm=$(cat "$lb/max_brightness" 2>/dev/null)
		echo $(($1 * ${lm:-255} / LIGHT_MAX)) >"$lb/brightness" 2>/dev/null && log "light: $1 via $lb"
	done
}

battery() {
	[ -n "$MDW_BATT" ] && { echo "$MDW_BATT"; return; }
	b=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
	[ -z "$b" ] && b=$(cat /sys/devices/system/yoshi_battery/yoshi_battery0/battery_capacity 2>/dev/null | tr -d '%')
	echo "$b"
}

wifi_on() {
	preview && return 0
	lipc-set-prop com.lab126.cmd wirelessEnable 1 >/dev/null 2>&1
	n=0
	while [ "$n" -lt "$WIFI_WAIT" ]; do
		[ "$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)" = CONNECTED ] && { sleep 2; return 0; }
		sleep 1
		n=$((n + 1))
	done
	log "wifi: not connected after ${WIFI_WAIT}s"
	return 1
}

wifi_off() {
	preview && return 0
	lipc-set-prop com.lab126.cmd wirelessEnable 0 >/dev/null 2>&1
}

# --- weather -------------------------------------------------------------------------------------

fetch_weather() {
	if [ -n "$MDW_JSON" ]; then
		cp "$MDW_JSON" "$STATE/forecast.json"
		return 0
	fi
	# Today plus the 7 days of the bottom graph; hourly data only for the next 24 hours.
	q="latitude=$LAT&longitude=$LON&timezone=auto&forecast_days=8&forecast_hours=24"
	q="$q&current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"
	q="$q&hourly=temperature_2m,apparent_temperature,precipitation_probability,precipitation,weather_code,is_day"
	q="$q&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum"
	t=0
	while [ "$t" -lt "$FETCH_TRIES" ]; do
		t=$((t + 1))
		# The firmware's 2012 curl cannot do modern TLS: HTTPS only with a curl from bin/,
		# plain HTTP otherwise (Open-Meteo answers both).
		if [ -x "$DIR/bin/curl" ]; then
			"$DIR/bin/curl" -s -f -k -L -m 30 -o "$STATE/forecast.tmp" "https://api.open-meteo.com/v1/forecast?$q" ||
				"$DIR/bin/curl" -s -f -L -m 30 -o "$STATE/forecast.tmp" "http://api.open-meteo.com/v1/forecast?$q"
		else
			curl -s -f -L -m 30 -o "$STATE/forecast.tmp" "http://api.open-meteo.com/v1/forecast?$q"
		fi
		if [ -s "$STATE/forecast.tmp" ] && grep -q '"hourly"' "$STATE/forecast.tmp"; then
			mv "$STATE/forecast.tmp" "$STATE/forecast.json"
			return 0
		fi
		log "fetch: attempt $t failed"
		[ "$t" -lt "$FETCH_TRIES" ] && sleep 10
	done
	return 1
}

# parse_weather JSON UNIT: shell assignments for everything the screens show.
# Open-Meteo returns one line of JSON whose sections hold flat arrays; awk splits them.
parse_weather() {
	tr -d '\n\r' <"$1" | awk -v unit="$2" -v view="$3" '
	function sect(s, name,   i, t) {
		i = index(s, "\"" name "\":{"); if (!i) return ""
		t = substr(s, i + length(name) + 4); return substr(t, 1, index(t, "}") - 1)
	}
	function val(sec, key,   i, t, j) {
		i = index(sec, "\"" key "\":"); if (!i) return ""
		t = substr(sec, i + length(key) + 3); j = match(t, /[,}]/); if (j) t = substr(t, 1, j - 1)
		gsub(/"/, "", t); return t
	}
	function arr(sec, key, a,   i, t) {
		i = index(sec, "\"" key "\":["); if (!i) return 0
		t = substr(sec, i + length(key) + 4); t = substr(t, 1, index(t, "]") - 1)
		gsub(/"/, "", t); return split(t, a, ",")
	}
	function rnd(x) { x += 0; return (x < 0) ? -int(-x + 0.5) : int(x + 0.5) }
	# dval: the number the screen shows for a temperature (same unit and rounding as deg).
	function dval(c) { return (unit == "F") ? rnd(c * 9 / 5 + 32) : rnd(c) }
	function deg(c,   v) { v = dval(c); return (v == 0) ? "0" : v "" }
	function icon(c, d) {
		c += 0
		if (c <= 1) return d ? "sun" : "moon"
		if (c == 2) return d ? "partly" : "cloud"
		if (c == 3) return "cloud"
		if (c == 45 || c == 48) return "fog"
		if ((c >= 71 && c <= 77) || c == 85 || c == 86) return "snow"
		if (c >= 95) return "storm"
		return "rain"
	}
	function sev(c,   i) {
		i = icon(c, 1)
		return (i == "storm") ? 6 : (i == "snow") ? 5 : (i == "rain") ? 4 : (i == "fog") ? 3 : (i == "cloud") ? 2 : (i == "partly") ? 1 : 0
	}
	function desc(c, d) {
		c += 0
		if (c == 0) return d ? "Sunny" : "Clear"
		if (c == 1) return d ? "Mostly sunny" : "Mostly clear"
		if (c == 2) return "Partly cloudy"
		if (c == 3) return "Cloudy"
		if (c == 45 || c == 48) return "Fog"
		if (c >= 51 && c <= 55) return "Drizzle"
		if (c == 56 || c == 57) return "Freezing drizzle"
		if (c == 61) return "Light rain"
		if (c == 63) return "Rain"
		if (c == 65) return "Heavy rain"
		if (c == 66 || c == 67) return "Freezing rain"
		if (c == 71) return "Light snow"
		if (c == 73) return "Snow"
		if (c == 75) return "Heavy snow"
		if (c == 77) return "Snow grains"
		if (c >= 80 && c <= 82) return "Showers"
		if (c == 85 || c == 86) return "Snow showers"
		if (c == 95) return "Thunderstorm"
		if (c >= 96) return "Storm with hail"
		return "Unknown"
	}
	function wday(y, m, d,   t) {
		# Sakamoto: 0 = Sunday
		split("0 3 2 5 0 3 5 1 4 6 2 4", t, " ")
		if (m < 3) y--
		return substr("SunMonTueWedThuFriSat", 3 * ((y + int(y / 4) - int(y / 100) + int(y / 400) + t[m] + d) % 7) + 1, 3)
	}
	function out(k, v) { gsub(/\047/, "", v); printf "%s=\047%s\047\n", k, v }
	{ s = s $0 }
	END {
		cur = sect(s, "current"); hr = sect(s, "hourly"); dy = sect(s, "daily")
		if (cur == "" || hr == "") { print "WX_OK=0"; exit }
		ctime = val(cur, "time"); cday = val(cur, "is_day") + 0; ccode = val(cur, "weather_code")
		out("WX_OK", 1)
		out("CUR_T", deg(val(cur, "temperature_2m")))
		out("CUR_FEEL", deg(val(cur, "apparent_temperature")))
		out("CUR_HUM", rnd(val(cur, "relative_humidity_2m")))
		w = val(cur, "wind_speed_10m")
		out("CUR_WIND", (unit == "F") ? rnd(w * 0.621) " mph" : rnd(w) " km/h")
		out("CUR_ICON", icon(ccode, cday))
		out("CUR_DESC", desc(ccode, cday))

		n = arr(hr, "time", ht); arr(hr, "temperature_2m", htmp); arr(hr, "apparent_temperature", happ)
		arr(hr, "precipitation_probability", hpp); arr(hr, "precipitation", hpr)
		arr(hr, "weather_code", hcode); arr(hr, "is_day", hday)
		key = substr(ctime, 1, 13) ":00"; idx = 1
		for (i = 1; i <= n; i++) if (ht[i] == key) { idx = i; break }

		dn = arr(dy, "time", dtime)
		arr(dy, "temperature_2m_max", dmax); arr(dy, "temperature_2m_min", dmin)
		arr(dy, "precipitation_probability_max", dpp); arr(dy, "weather_code", dcode)
		arr(dy, "precipitation_sum", dpr)

		# Top right, two slots. Weekly view: the hours 4 and 8 after the current one. Daily view:
		# tomorrow and the day after, with the maximum and the minimum.
		for (k = 0; k < 2; k++) {
			if (view == "day") {
				j = k + 2; if (j > dn) j = dn
				split(dtime[j], ymd, "-")
				out("H" k "_HOUR", wday(ymd[1] + 0, ymd[2] + 0, ymd[3] + 0))
				out("H" k "_T", deg(dmax[j])); out("H" k "_MIN", deg(dmin[j]))
				out("H" k "_PP", rnd(dpp[j])); out("H" k "_ICON", icon(dcode[j], 1))
			} else {
				j = idx + 4 * (k + 1); if (j > n) j = n
				out("H" k "_HOUR", substr(ht[j], 12, 5))
				out("H" k "_T", deg(htmp[j])); out("H" k "_MIN", "")
				out("H" k "_PP", rnd(hpp[j])); out("H" k "_ICON", icon(hcode[j], hday[j] + 0))
			}
		}

		# Next 12 hours: what to wear.
		fsum = 0; fn = 0; wpp = 0; wmm = 0; worst = -1
		for (j = idx; j < idx + 12 && j <= n; j++) {
			fsum += happ[j]; fn++
			if (hpp[j] + 0 > wpp) wpp = hpp[j] + 0
			wmm += hpr[j]
			if (sev(hcode[j]) > worst || worst < 0) { worst = sev(hcode[j]); wcode = hcode[j] }
		}
		feel = fn ? fsum / fn : 15
		snowy = (icon(wcode, 1) == "snow")
		wet = (wpp >= 50 || wmm >= 1)
		maybe = (wpp >= 25)
		sunny = (sev(wcode) <= 1)
		# Four items: the first two go left of the figure (head, neck, hands), the last two right.
		if (feel < 6) {
			outfit = "cold"
			if (snowy) items = "beanie mittens coat boots"
			else if (wet) items = "beanie umbrella coat boots"
			else items = "beanie neckwarmer coat mittens"
		} else if (wet) {
			outfit = "rain"
			items = (feel < 18) ? "umbrella hood raincoat boots" : "umbrella tshirt raincoat sneakers"
		} else if (feel < 12) {
			outfit = "mild"; items = maybe ? "scarf umbrella jacket jeans" : "scarf sweater jacket jeans"
		} else if (feel < 18) {
			outfit = "mild"; items = maybe ? "cap umbrella jacket sneakers" : "cap shirt jacket sneakers"
		} else if (feel < 24) {
			outfit = "warm"; items = maybe ? "umbrella tshirt jeans sneakers" : "glasses tshirt jeans sneakers"
		} else {
			outfit = "warm"
			items = sunny ? "sunhat sunscreen shorts sandals" : "glasses tshirt shorts sandals"
		}
		out("OUTFIT", outfit); out("ITEMS", items)

		out("D0_MAX", deg(dmax[1])); out("D0_MIN", deg(dmin[1]))

		# Bottom: seven columns centered at 75 + 101.3 k on the 758 px canvas. Weekly view: the next
		# 7 days (maximum above the curve, minimum below). Daily view: every 3 hours from the
		# current one (temperature above the curve). The graph runs edge to edge through the
		# current temperature (x 0), the column values, and the last value again (x 758); warmer
		# is higher, between y 880 and 935.
		nd = 0
		if (view == "day") {
			for (k = 0; k < 7; k++) {
				j = idx + 3 * (k + 1); if (j > n) break
				out("W" k "_DAY", substr(ht[j], 12, 5))
				out("W" k "_ICON", icon(hcode[j], hday[j] + 0)); out("W" k "_PP", rnd(hpp[j]))
				# Rain in the 3 hours ending at this column.
				mm = 0
				for (q = j - 2; q <= j; q++) if (q >= 1) mm += hpr[q] + 0
				out("W" k "_MM", rnd(mm) "")
				out("W" k "_MAX", deg(htmp[j])); out("W" k "_MIN", "")
				nd++; gt[nd] = dval(htmp[j])
			}
		} else {
			for (k = 0; k < 7 && k + 2 <= dn; k++) {
				j = k + 2
				split(dtime[j], ymd, "-")
				out("W" k "_DAY", wday(ymd[1] + 0, ymd[2] + 0, ymd[3] + 0))
				out("W" k "_ICON", icon(dcode[j], 1)); out("W" k "_PP", rnd(dpp[j]))
				out("W" k "_MM", rnd((dpr[j] == "") ? 0 : dpr[j] + 0) "")
				out("W" k "_MAX", deg(dmax[j])); out("W" k "_MIN", deg(dmin[j]))
				nd++; gt[nd] = dval(dmax[j])
			}
		}
		out("W_N", nd)
		if (nd) {
			gx[0] = 0; gt[0] = dval(val(cur, "temperature_2m"))
			for (k = 0; k < nd; k++) gx[k + 1] = int(75 + 101.3 * k + 0.5)
			gx[nd + 1] = 758; gt[nd + 1] = gt[nd]
			lo = hi = gt[0]
			for (k = 1; k <= nd + 1; k++) { if (gt[k] < lo) lo = gt[k]; if (gt[k] > hi) hi = gt[k] }
			pts = ""
			for (k = 0; k <= nd + 1; k++) {
				y = (hi > lo) ? 935 - (gt[k] - lo) / (hi - lo) * 55 : 907
				pts = pts " " gx[k] ":" int(y + 0.5)
				if (k >= 1 && k <= nd) out("W" (k - 1) "_Y", int(y + 0.5))
			}
			out("GRAPH", substr(pts, 2))
		}
	}'
}

label() {
	case $1 in
	beanie) echo "Beanie" ;; neckwarmer) echo "Neck warmer" ;; coat) echo "Winter coat" ;;
	mittens) echo "Mittens" ;; pants) echo "Warm pants" ;; boots) echo "Boots" ;;
	umbrella) echo "Umbrella" ;; hood) echo "Hoodie" ;; raincoat) echo "Raincoat" ;;
	sweater) echo "Sweater" ;; cap) echo "Cap" ;; scarf) echo "Scarf" ;;
	jacket) echo "Light jacket" ;; shirt) echo "Shirt" ;; jeans) echo "Jeans" ;;
	sneakers) echo "Sneakers" ;; glasses) echo "Sunglasses" ;; sunhat) echo "Sun hat" ;;
	tshirt) echo "T-shirt" ;; sunscreen) echo "Sunscreen" ;; shorts) echo "Shorts" ;;
	sandals) echo "Sandals" ;; *) echo "$1" ;;
	esac
}

# do_update: Wi-Fi on, fetch, Wi-Fi off, remember the time of the last good fetch.
do_update() {
	log "update: $CITY ($LAT, $LON)"
	if wifi_on && fetch_weather; then
		TZ=$CITY_TZ date +%H:%M >"$STATE/updated"
		echo "$CITY" >"$STATE/fetched_city"
		rm -f "$STATE/offline"
		log "update: ok"
	else
		touch "$STATE/offline"
		log "update: failed, showing the last forecast"
	fi
	wifi_off
}

# --- screens -------------------------------------------------------------------------------------

draw_dashboard() {
	fb_clear
	if [ ! -s "$STATE/forecast.json" ]; then
		message "No forecast yet" "Check the Wi-Fi; retrying in one hour."
		return
	fi
	parse_weather "$STATE/forecast.json" "$UNIT" "$VIEW" >"$STATE/wx.env"
	. "$STATE/wx.env"
	if [ "$WX_OK" != 1 ]; then
		message "Forecast unreadable" "Retrying in one hour."
		return
	fi
	upd="Updated $(cat "$STATE/updated" 2>/dev/null)"
	[ -f "$STATE/offline" ] && upd="$upd · offline"

	# Status bar
	txt "$FB" 26 16 28 "$CITY"
	ctxt "$FR" 22 19 220 538 "$upd" GRAY5
	draw_battery
	rect 60 20 718 2 GRAY9

	# Now: description and details (left), icon and temperature (center), next hours (right)
	ctxt "$FB" 32 118 20 272 "$CUR_DESC"
	ctxt "$FR" 23 165 20 272 "Wind $CUR_WIND" GRAY3
	ctxt "$FB" 30 266 20 272 "Feels like ${CUR_FEEL}°"
	ctxt "$FR" 23 312 20 272 "Humidity $CUR_HUM%" GRAY3
	img "$ICONS/weather/$CUR_ICON.png" 310 92 145 115
	ctxt "$FB" 112 212 276 490 "${CUR_T}°"
	k=0
	while [ "$k" -lt 2 ]; do
		eval "hh=\$H${k}_HOUR ht=\$H${k}_T hm=\$H${k}_MIN hp=\$H${k}_PP hi=\$H${k}_ICON"
		x0=$((496 + k * 116))
		ctxt "$FR" 25 98 "$x0" $((x0 + 116)) "$hh" GRAY3
		img "$ICONS/weather/${hi}_sm.png" $((x0 + 36)) 134 44 44
		ctxt "$FR" 24 182 "$x0" $((x0 + 116)) "$hp%" GRAY3
		ctxt "$FB" 30 266 "$x0" $((x0 + 116)) "${ht}°"
		[ -n "$hm" ] && ctxt "$FR" 25 306 "$x0" $((x0 + 116)) "${hm}°" GRAY3
		k=$((k + 1))
	done

	# What to wear (next 12 hours): the figure in the middle, two items on each side
	rect 382 20 246 2 GRAYA
	rect 382 492 246 2 GRAYA
	rect 574 20 246 2 GRAYA
	rect 574 492 246 2 GRAYA
	img "$ICONS/lego/lego_$OUTFIT.png" 292 352 175 245
	i=0
	for it in $ITEMS; do
		case $i in 0) x=20 ;; 1) x=146 ;; 2) x=494 ;; *) x=620 ;; esac
		img "$ICONS/clothes/$it.png" $((x + 27)) 420 72 72
		ctxt "$FR" 20 500 "$x" $((x + 126)) "$(label "$it")"
		i=$((i + 1))
	done

	# The next 7 days, with rain and the temperature graph along the bottom edge
	k=0
	while [ "$k" -lt "${W_N:-0}" ]; do
		eval "wd=\$W${k}_DAY wi=\$W${k}_ICON wp=\$W${k}_PP wm=\$W${k}_MM"
		cx=$(((750 + k * 1013) / 10))
		ctxt "$FR" 25 640 $((cx - 50)) $((cx + 50)) "$wd" GRAY3
		img "$ICONS/weather/${wi}_sm.png" $((cx - 22)) 674 44 44
		ctxt "$FR" 24 724 $((cx - 50)) $((cx + 50)) "$wp%" GRAY3
		ctxt "$FR" 24 768 $((cx - 50)) $((cx + 50)) "$wm mm" GRAY3
		k=$((k + 1))
	done
	[ -n "$GRAPH" ] && draw_graph
	k=0
	while [ "$k" -lt "${W_N:-0}" ]; do
		eval "wx=\$W${k}_MAX wn=\$W${k}_MIN wy=\$W${k}_Y"
		cx=$(((750 + k * 1013) / 10))
		ctxt "$FB" 30 $((wy - 44)) $((cx - 50)) $((cx + 50)) "${wx}°"
		[ -n "$wn" ] && inv_ctxt "$FB" 23 $((wy + 22)) $((cx - 50)) $((cx + 50)) "${wn}°"
		k=$((k + 1))
	done

	fb_full
}

# The graph: black from the curve down to the bottom edge, drawn as one grayscale PGM image
# (awk writes the bytes, with a soft edge). GRAPH holds the curve points "x:y ..." on the
# canvas; between them the curve is a smooth cubic. If the image cannot be made, plain black
# strips draw the same shape.
GRAPH_TOP=860

# graph_curve pgm|strips: the PGM image, or "top left width height" lines of black strips
graph_curve() {
	LC_ALL=C awk -v pts="$GRAPH" -v w="$CW" -v h="$((CH - GRAPH_TOP))" -v top="$GRAPH_TOP" -v mode="$1" '
	BEGIN {
		n = split(pts, p, " ")
		for (i = 1; i <= n; i++) { split(p[i], q, ":"); X[i] = q[1] + 0; Y[i] = q[2] - top }
		# slopes: centered differences, one-sided at the ends
		for (i = 1; i <= n; i++) {
			a = (i > 1) ? i - 1 : i; b = (i < n) ? i + 1 : i
			M[i] = (Y[b] - Y[a]) / (X[b] - X[a])
		}
		s = 1
		for (x = 0; x < w; x++) {
			xc = x + 0.5
			while (s < n - 1 && xc > X[s + 1]) s++
			d = X[s + 1] - X[s]; t = (xc - X[s]) / d
			if (t < 0) t = 0; if (t > 1) t = 1
			t2 = t * t; t3 = t2 * t
			C[x] = (2 * t3 - 3 * t2 + 1) * Y[s] + (t3 - 2 * t2 + t) * d * M[s] + (-2 * t3 + 3 * t2) * Y[s + 1] + (t3 - t2) * d * M[s + 1]
		}
		if (mode == "strips") {
			for (x = 0; x < w; x += 6) { m = (x + 3 < w) ? x + 3 : w - 1; y = int(C[m] + 0.5); print top + y, x, 6, h - y }
			exit
		}
		printf "P5\n%d %d\n255\n", w, h
		for (y = 0; y < h; y++) {
			row = ""
			for (x = 0; x < w; x++) {
				c = C[x] - y   # how much of this pixel lies above the curve (0..1 = white part)
				if (c >= 1) v = 255; else if (c <= 0) v = 1; else v = int(1 + 254 * c)
				row = row sprintf("%c", v)
			}
			printf "%s", row
		}
	}'
}

draw_graph() {
	gh=$((CH - GRAPH_TOP))
	graph_curve pgm >"$STATE/graph.pgm"
	size=$(wc -c <"$STATE/graph.pgm" | tr -d ' ')
	head=$(printf 'P5\n%d %d\n255\n' "$CW" "$gh" | wc -c | tr -d ' ')
	if [ "$size" = $((head + CW * gh)) ] && fbink -q -b -g file="$STATE/graph.pgm",x="$(px_x 0)",y="$(px_y "$GRAPH_TOP")",w="$(px_len "$CW")",h="$(px_len "$gh")" >/dev/null 2>&1; then
		return 0
	fi
	log "graph: image failed (size $size), drawing strips"
	graph_curve strips | while read -r gt gl gw gg; do
		rect "$gt" "$gl" "$gw" "$gg" BLACK
	done
}

draw_battery() {
	batt=$(battery)
	[ -n "$batt" ] && ctxt "$FR" 22 19 600 738 "$batt%" GRAY5
}

# The ☰ button sits over the battery level at the right end of the status bar while it is shown.
BTN_Y=3 BTN_S=54
# The "SHOW DAILY / SHOW WEEKLY" button sits centered on the bottom lines of the clothing area.
draw_buttons() {
	rect 0 590 168 "$((BTN_Y + BTN_S + 1))" WHITE
	img "$ICONS/ui/btn_menu.png" 690 "$BTN_Y" "$BTN_S" "$BTN_S"
	fb_area 0 590 168 $((BTN_Y + BTN_S + 1))
	if [ "$VIEW" = day ]; then cta="SHOW WEEKLY"; else cta="SHOW DAILY"; fi
	frame 550 269 220 48
	ctxt "$FB" 26 560 269 489 "$cta"
	fb_area 546 265 228 56
}

hide_buttons() {
	rect 0 590 168 "$((BTN_Y + BTN_S + 1))" WHITE
	draw_battery
	fb_area 0 590 168 $((BTN_Y + BTN_S + 1))
	rect 546 265 228 56 WHITE
	img "$ICONS/lego/lego_$OUTFIT.png" 292 352 175 245
	fb_area 546 265 228 56
}

# Frontlight slider at the bottom of the Settings screen: a moon at the far left (off) and a sun
# at the far right (maximum). Touches at or below SLIDER_Y (canvas) control it, the icons included.
SLIDER_Y=968 SL_TOP=972 SL_H=52 SL_X0=84 SL_X1=674
slider_paint() {
	kx=$((SL_X0 + LIGHT * (SL_X1 - SL_X0) / LIGHT_MAX))
	rect "$SL_TOP" 0 758 "$SL_H" WHITE
	img "$ICONS/weather/moon_sm.png" 20 974 44 44
	img "$ICONS/weather/sun_sm.png" 694 974 44 44
	rect 995 "$SL_X0" $((SL_X1 - SL_X0)) 3 GRAY9
	[ "$kx" -gt "$SL_X0" ] && rect 994 "$SL_X0" $((kx - SL_X0)) 5 BLACK
	rect 983 $((kx - 6)) 12 32 BLACK
}

draw_slider() {
	slider_paint
	fb_area "$SL_TOP" 0 758 "$SL_H"
}

# set_slider X: the level for a finger at canvas X (the track's ends and the icons are 0 and max)
set_slider() {
	if [ "$1" -le "$SL_X0" ]; then
		lv=0
	else
		lv=$((($1 - SL_X0) * LIGHT_MAX + (SL_X1 - SL_X0) / 2))
		lv=$((lv / (SL_X1 - SL_X0)))
	fi
	[ "$lv" -gt "$LIGHT_MAX" ] && lv=$LIGHT_MAX
	[ "$lv" = "$LIGHT" ] && return 0
	LIGHT=$lv
	light_set "$LIGHT"
	save_settings
	log "light: $LIGHT"
	draw_slider
}

SET_Y=150 SET_H=120
draw_settings() {
	fb_clear
	txt "$FB" 40 56 40 "Settings"
	img "$ICONS/ui/btn_close.png" 674 64 64 64
	if [ "$UNIT" = F ]; then unit_txt="Fahrenheit (°F) · tap for Celsius"; else unit_txt="Celsius (°C) · tap for Fahrenheit"; fi
	if [ "$VIEW" = day ]; then view_txt="Daily: next 2 days, every 3 hours · tap for Weekly"; else view_txt="Weekly: next 7 days · tap for Daily"; fi
	if [ "$ORIENT_ERR" = 1 ]; then
		orient_txt="Not supported by this Kindle"
	elif [ "$ORIENT" = 1 ]; then
		orient_txt="Upside down (180°) · tap for normal"
	else
		orient_txt="Normal · tap for upside down (180°)"
	fi
	r=0
	for row in "City|$CITY, $COUNTRY ›" "Temperature|$unit_txt" "View|$view_txt" "Orientation|$orient_txt" "Refresh now|Download the forecast again" "Close app|Return to the Kindle home screen"; do
		y=$((SET_Y + r * SET_H))
		frame "$y" 20 718 $((SET_H - 16))
		txt "$FB" 32 $((y + 16)) 44 "${row%%|*}"
		txt "$FR" 24 $((y + 58)) 44 "${row#*|}" GRAY4
		r=$((r + 1))
	done
	ctxt "$FR" 22 940 0 758 "Back to the weather after $IDLE_SECONDS seconds without a tap" GRAY6
	slider_paint
	fb_full
}

# Pickers (country, then city): two columns of 10 rows, A to Z down each column, 20 per page.
PAGE_ROWS=10 PAGE_SIZE=20 LIST_Y=124 ROW_H=76 NAV_Y=906 COL_W=359
# page_rows: rows per column on the current page (the names split evenly over two columns)
page_rows() {
	m=$((total - PAGE * PAGE_SIZE))
	[ "$m" -gt "$PAGE_SIZE" ] && m=$PAGE_SIZE
	echo $(((m + 1) / 2))
}
# draw_list TITLE SELECTED: draws the names of $STATE/list on page $PAGE
draw_list() {
	total=$(wc -l <"$STATE/list" | tr -d ' ')
	pages=$(((total + PAGE_SIZE - 1) / PAGE_SIZE))
	fb_clear
	txt "$FB" 40 40 40 "$1"
	ctxt "$FR" 22 54 470 738 "Page $((PAGE + 1)) of $pages" GRAY5
	pr=$(page_rows)
	i=0
	while [ "$i" -lt "$PAGE_SIZE" ]; do
		n=$((PAGE * PAGE_SIZE + i))
		[ "$n" -ge "$total" ] && break
		name=$(sed -n "$((n + 1))p" "$STATE/list")
		col=$((i / pr)) r=$((i % pr))
		x=$((20 + col * COL_W)) y=$((LIST_Y + r * ROW_H))
		rect "$y" "$x" 339 1 GRAYB
		[ "$name" = "$2" ] && rect $((y + 12)) "$x" 8 $((ROW_H - 24)) BLACK
		txt "$FB" 28 $((y + 22)) $((x + 18)) "$name"
		i=$((i + 1))
	done
	for col in 0 1; do
		rows=$((total - PAGE * PAGE_SIZE - col * pr))
		[ "$rows" -gt "$pr" ] && rows=$pr
		[ "$rows" -gt 0 ] && rect $((LIST_Y + rows * ROW_H)) $((20 + col * COL_W)) 339 1 GRAYB
	done
	frame "$NAV_Y" 20 232 90
	frame "$NAV_Y" 263 232 90
	frame "$NAV_Y" 506 232 90
	ctxt "$FB" 28 $((NAV_Y + 28)) 20 252 "‹ Previous"
	ctxt "$FB" 28 $((NAV_Y + 28)) 263 495 "Back"
	ctxt "$FB" 28 $((NAV_Y + 28)) 506 738 "Next ›"
	fb_full
}

# list_page NAME: the page of $STATE/list that holds NAME
list_page() {
	pos=$(grep -n -x -F "$1" "$STATE/list" | head -n 1 | cut -d: -f1)
	echo $(((${pos:-1} - 1) / PAGE_SIZE))
}

draw_countries() {
	list_countries >"$STATE/list"
	draw_list "Choose a country" "$COUNTRY"
}

draw_cities() {
	list_cities "$PICK" >"$STATE/list"
	draw_list "$PICK" "$CITY"
}

# --- touch ---------------------------------------------------------------------------------------

touch_device() {
	dev=$(awk '
		/^N: Name=/ { name = tolower($0) }
		/^H: Handlers=/ && name ~ /cyttsp|touch|zforce/ {
			if (match($0, /event[0-9]+/)) { print substr($0, RSTART, RLENGTH); exit }
		}' /proc/bus/input/devices 2>/dev/null)
	echo "/dev/input/${dev:-event0}"
}

# Position of the first touch-down in the 16-byte input events of $1 ("x y", empty if none).
touch_xy() {
	LC_ALL=C tr '\000\377\005' '\377\376\006' <"$1" | LC_ALL=C awk -v 'RS=\005' '
		function b(p,  r) { r = o[substr($0, p, 1)]; return (r == 255) ? 0 : r }
		BEGIN { for (n = 1; n < 256; n++) o[sprintf("%c", n)] = n }
		{
			for (i = 0; i + 16 <= length($0); i += 16) {
				t = b(i + 9) + 256 * b(i + 10); c = b(i + 11) + 256 * b(i + 12); v = b(i + 13) + 256 * b(i + 14)
				if (t == 3 && c == 53) x = v
				if (t == 3 && c == 54) y = v
				if (t == 1 && c == 330 && v == 1) d = 1
			}
		}
		# touch-down: "x y"; finger still moving (a swipe): "M x"
		END { if (d && x != "" && y != "") print x, y; else if (!d && x != "") print "M", x }'
}

# Background reader: appends "x y" for each tap to $STATE/taps. It sleeps with the Kindle.
touch_reader() {
	tdev=$(touch_device)
	log "touch: $tdev"
	while :; do
		dd if="$tdev" bs=16 count=8 of="$STATE/touch.bin" >/dev/null 2>&1 || sleep 1
		xy=$(touch_xy "$STATE/touch.bin")
		[ -n "$xy" ] && echo "$xy" >>"$STATE/taps"
	done
}

# in_box X Y LEFT TOP WIDTH HEIGHT
in_box() {
	[ "$1" -ge "$3" ] && [ "$1" -lt $(($3 + $5)) ] && [ "$2" -ge "$4" ] && [ "$2" -lt $(($4 + $6)) ]
}

# handle_tap X Y (canvas coordinates); sets ACTION to quit when the app should close.
handle_tap() {
	tx=$1 ty=$2
	ACTION=""
	case $SCREEN in
	dash)
		if in_box "$tx" "$ty" 640 0 118 80; then
			SCREEN=settings
			draw_settings
		elif in_box "$tx" "$ty" 259 540 240 70; then
			if [ "$VIEW" = day ]; then VIEW=week; else VIEW=day; fi
			save_settings
			log "view: $VIEW"
			# Same loading screen as at startup: the switch is quick, but without it the old
			# view stays up until the full refresh and the tap looks lost.
			message "Weather Station" "Getting the forecast..."
			draw_dashboard
			draw_buttons
		fi
		;;
	settings)
		if in_box "$tx" "$ty" 660 0 98 140; then
			SCREEN=dash
			draw_dashboard
			draw_buttons
		elif [ "$ty" -ge "$SET_Y" ] && [ "$ty" -lt $((SET_Y + 6 * SET_H)) ]; then
			case $(((ty - SET_Y) / SET_H)) in
			0)
				SCREEN=countries
				list_countries >"$STATE/list"
				PAGE=$(list_page "$COUNTRY")
				draw_countries
				;;
			1)
				if [ "$UNIT" = F ]; then UNIT=C; else UNIT=F; fi
				save_settings
				log "unit: $UNIT"
				draw_settings
				;;
			2)
				if [ "$VIEW" = day ]; then VIEW=week; else VIEW=day; fi
				save_settings
				log "view: $VIEW"
				draw_settings
				;;
			3)
				if [ "$ORIENT" = 1 ]; then ORIENT=0; else ORIENT=1; fi
				if apply_orientation; then
					ORIENT_ERR=0
				else
					ORIENT=0
					ORIENT_ERR=1
					apply_orientation
				fi
				save_settings
				log "orientation: $ORIENT"
				draw_settings
				;;
			4)
				message "Updating..." "$CITY, $COUNTRY"
				do_update
				NEXT=$(next_update)
				SCREEN=dash
				draw_dashboard
				draw_buttons
				;;
			5) ACTION=quit ;;
			esac
		fi
		;;
	countries | cities)
		total=$(wc -l <"$STATE/list" | tr -d ' ')
		pages=$(((total + PAGE_SIZE - 1) / PAGE_SIZE))
		if [ "$ty" -ge "$NAV_Y" ] && [ "$ty" -lt $((NAV_Y + 90)) ]; then
			if [ "$tx" -lt 258 ]; then
				PAGE=$(((PAGE + pages - 1) % pages))
			elif [ "$tx" -lt 501 ]; then
				if [ "$SCREEN" = cities ]; then
					SCREEN=countries
					list_countries >"$STATE/list"
					PAGE=$(list_page "$PICK")
					draw_countries
				else
					SCREEN=settings
					draw_settings
				fi
				return
			else
				PAGE=$(((PAGE + 1) % pages))
			fi
			if [ "$SCREEN" = cities ]; then
				draw_list "$PICK" "$CITY"
			else
				draw_list "Choose a country" "$COUNTRY"
			fi
		elif [ "$ty" -ge "$LIST_Y" ] && [ "$ty" -lt $((LIST_Y + PAGE_ROWS * ROW_H)) ]; then
			col=0
			[ "$tx" -ge $((20 + COL_W)) ] && col=1
			pr=$(page_rows)
			[ $(((ty - LIST_Y) / ROW_H)) -ge "$pr" ] && return
			n=$((PAGE * PAGE_SIZE + col * pr + (ty - LIST_Y) / ROW_H))
			[ "$n" -ge "$total" ] && return
			name=$(sed -n "$((n + 1))p" "$STATE/list")
			if [ "$SCREEN" = countries ]; then
				PICK=$name SCREEN=cities
				list_cities "$PICK" >"$STATE/list"
				PAGE=0
				[ "$PICK" = "$COUNTRY" ] && PAGE=$(list_page "$CITY")
				draw_cities
			else
				CITY=$name
				save_settings
				load_settings
				log "city: $CITY"
				message "Updating..." "$CITY, $COUNTRY"
				do_update
				NEXT=$(next_update)
				SCREEN=dash
				draw_dashboard
				draw_buttons
			fi
		fi
		;;
	esac
}

# interactive: after a power-button wake. Returns 1 when the user closed the app.
interactive() {
	log "wake: by the user"
	SCREEN=dash SL=0
	light_set "$LIGHT"
	draw_buttons
	: >"$STATE/taps"
	last=$(date +%s)
	while :; do
		now=$(date +%s)
		[ $((now - last)) -ge "$IDLE_SECONDS" ] && break
		if [ -s "$STATE/taps" ]; then
			lines=$(cat "$STATE/taps")
			: >"$STATE/taps"
			rf=$(cat "$STATE/refreshed" 2>/dev/null)
			quiet=0
			[ $((now - ${rf:-0})) -le "$TAP_QUIET" ] && quiet=1
			mx="" tapped=""
			# "x y" is a touch-down; "M x" follows while the finger moves. A touch that starts in
			# the slider area at the bottom of Settings drags the frontlight slider.
			while read -r ta tb rest; do
				if [ "$ta" = M ]; then
					if [ "$SL" = 1 ] && [ -n "$tb" ]; then
						if [ "$ORIENT_ACTIVE" = 1 ]; then
							mx=$(((SCR_W - tb - OX) * 1000 / S))
						else
							mx=$(((tb - OX) * 1000 / S))
						fi
					fi
				elif [ -n "$tb" ] && [ "$quiet" = 0 ]; then
					# Upside down: the panel is rotated 180°, so mirror the raw touch first.
					if [ "$ORIENT_ACTIVE" = 1 ]; then
						cx=$(((SCR_W - ta - OX) * 1000 / S))
						cy=$(((SCR_H - tb - OY) * 1000 / S))
					else
						cx=$((($ta - OX) * 1000 / S))
						cy=$((($tb - OY) * 1000 / S))
					fi
					if [ "$SCREEN" = settings ] && [ "$cy" -ge "$SLIDER_Y" ]; then
						SL=1 mx=$cx
					else
						SL=0
						[ -z "$tapped" ] && tapped="$cx $cy"
					fi
				fi
			done <<LINES
$lines
LINES
			if [ -n "$mx" ]; then
				set_slider "$mx"
				last=$(date +%s)
			fi
			if [ -n "$tapped" ]; then
				log "tap $tapped on $SCREEN"
				handle_tap $tapped
				SL=0
				: >"$STATE/taps"
				last=$(date +%s)
				[ "$ACTION" = quit ] && return 1
			fi
		fi
		nap
	done
	if [ "$SCREEN" = dash ]; then
		hide_buttons
	else
		SCREEN=dash
		draw_dashboard
	fi
	return 0
}

# --- sleep ---------------------------------------------------------------------------------------

rtc_dev() {
	for r in /sys/class/rtc/rtc1 /sys/class/rtc/rtc0; do
		[ -w "$r/wakealarm" ] && { echo "$r"; return 0; }
	done
	return 1
}

# sleep_until EPOCH: hardware sleep until EPOCH. Sets WAKE to "timer" or "user".
# When the Kindle cannot suspend, it waits awake and a tap counts as a user wake.
sleep_until() {
	WAKE=timer
	secs=$(($1 - $(date +%s)))
	[ "$secs" -le 5 ] && return 0
	if preview; then
		return 0
	fi
	light_set 0
	# Let the e-ink panel finish its last refresh first. A full refresh flashes black, then
	# white; suspending in the middle froze the screen on black.
	sleep "${SETTLE_SECONDS:-4}"
	secs=$(($1 - $(date +%s)))
	[ "$secs" -le 5 ] && return 0
	t0=$(date +%s)
	rtc=$(rtc_dev)
	if [ -n "$rtc" ]; then
		echo 0 >"$rtc/wakealarm"
		if [ -r "$rtc/since_epoch" ]; then
			echo $(($(cat "$rtc/since_epoch") + secs)) >"$rtc/wakealarm"
		else
			echo "+$secs" >"$rtc/wakealarm"
		fi
	else
		lipc-set-prop -i com.lab126.powerd rtcWakeup "$secs" >/dev/null 2>&1
	fi
	log "sleep: ${secs}s (rtc ${rtc:-powerd})"
	sync
	if echo mem >/sys/power/state 2>/dev/null; then
		el=$(($(date +%s) - t0))
		if [ "$el" -ge 5 ]; then
			[ $(($(date +%s) + 30)) -lt "$1" ] && WAKE=user
			return 0
		fi
	fi
	# Suspend refused or aborted at once: stay awake until the deadline, watching for taps.
	log "sleep: suspend failed, waiting awake"
	: >"$STATE/taps"
	while [ "$(date +%s)" -lt "$1" ]; do
		if [ -s "$STATE/taps" ]; then
			WAKE=user
			: >"$STATE/taps"
			return 0
		fi
		sleep 2
	done
}

# --- main ----------------------------------------------------------------------------------------

cleanup() {
	[ -n "$TOUCH_PID" ] && kill "$TOUCH_PID" 2>/dev/null
	rtc=$(rtc_dev) && echo 0 >"$rtc/wakealarm" 2>/dev/null
	case $LIGHT_ORIG in '' | *[!0-9]*) ;; *) light_set "$LIGHT_ORIG" ;; esac
	rm -f "$STATE/pid"
	log "stop"
	ui_on
	exit 0
}

run() {
	trim_log
	echo $$ >"$STATE/pid"
	log "start (pid $$)"
	load_settings
	LIGHT_ORIG=$(light_get)
	# Ignore HUP (KUAL closing) before stopping the framework; TERM still stops the app.
	trap '' HUP
	ui_off
	layout_init
	trap cleanup TERM INT
	apply_orientation || { ORIENT=0; ORIENT_ERR=1; save_settings; }
	message "Weather Station" "Getting the forecast..."
	touch_reader &
	TOUCH_PID=$!
	NEXT=0
	while :; do
		if [ "$(date +%s)" -ge $((NEXT - 30)) ]; then
			do_update
			NEXT=$(next_update)
			draw_dashboard
		fi
		sleep_until "$NEXT"
		if [ "$WAKE" = user ]; then
			interactive || break
		fi
	done
	cleanup
}

stop_running() {
	pid=$(cat "$STATE/pid" 2>/dev/null)
	if [ -n "$pid" ] && kill "$pid" 2>/dev/null; then
		log "stop requested"
	else
		ui_on
	fi
}

# Preview on a computer with a fake fbink (see tools/preview.sh): draw one screen and exit.
render() {
	load_settings
	layout_init
	[ -s "$STATE/forecast.json" ] && [ "$(cat "$STATE/fetched_city" 2>/dev/null)" = "$CITY" ] && [ -z "$MDW_JSON" ] || do_update
	case $1 in
	settings) draw_settings ;;
	countries) PAGE=${2:-0}; draw_countries ;;
	cities) PAGE=${2:-0}; PICK=${3:-$COUNTRY}; draw_cities ;;
	buttons) draw_dashboard; draw_buttons ;;
	*) draw_dashboard ;;
	esac
}

# say TEXT: one line on screen with FBInk, or with the firmware's eips when FBInk is missing.
say() {
	fbink -q -m -y -6 -- "$1" >/dev/null 2>&1 || eips 2 36 "$1" >/dev/null 2>&1
}

# diag: what the app finds on this Kindle, on screen and in diag.txt (for troubleshooting).
diag() {
	out=$DIR/diag.txt
	{
		echo "Weather Station diagnostics $(date '+%Y-%m-%d %H:%M')"
		echo "script: $0  dir: $DIR  cwd: $(pwd)"
		echo "firmware: $(cat /etc/prettyversion.txt 2>/dev/null | head -n 1)"
		for c in fbink eips curl lipc-set-prop; do
			p=$(command -v "$c" 2>/dev/null)
			echo "$c: ${p:-MISSING}"
		done
		# Applets may work without showing up in command -v: try running them.
		echo "setsid works: $(setsid true >/dev/null 2>&1 && echo yes || echo NO)"
		echo "usleep works: $(usleep 1 >/dev/null 2>&1 && echo yes || echo NO)"
		echo "fbink version: $(fbink -h 2>&1 | head -n 1)"
		echo "curl version: $(curl -V 2>&1 | head -n 1)"
		echo "bin/curl: $([ -x "$DIR/bin/curl" ] && echo yes || echo no)"
		echo "rtc: $(rtc_dev || echo none)"
		echo "log writable: $(touch "$LOG" 2>/dev/null && echo yes || echo NO)"
		echo "running pid: $(cat "$STATE/pid" 2>/dev/null || echo none)"
		echo "wifi: $(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)"
		echo "frontlight: powerd $(light_get) sysfs $(cat /sys/class/backlight/*/brightness 2>/dev/null | tr '\n' ' ')"
		echo "fb rotate: $(cat /sys/class/graphics/fb0/rotate 2>/dev/null || echo n/a) writable: $([ -w /sys/class/graphics/fb0/rotate ] && echo yes || echo no)"
		echo "last log lines:"
		tail -n 6 "$LOG" 2>/dev/null
	} >"$out" 2>&1
	n=0
	while IFS= read -r l && [ "$n" -lt 22 ]; do
		l=$(printf '%s' "$l" | cut -c1-46)
		fbink -q -y $((14 + n)) -- "$l" >/dev/null 2>&1 || eips 1 $((14 + n)) "$l" >/dev/null 2>&1
		n=$((n + 1))
	done <"$out"
}

case $1 in
diag) diag ;;
start)
	if [ -f "$STATE/pid" ] && kill -0 "$(cat "$STATE/pid")" 2>/dev/null; then
		say "Weather Station is already running"
		exit 0
	fi
	say "Starting Weather Station..."
	# setsid: a session of our own. Stopping the framework (in ui_off) also ends KUAL, and with
	# it every process KUAL started; without setsid that killed the app at once.
	trim_log
	# setsid is called directly, as Meteo Alarm Kindle does: on the Kindle it can be a BusyBox
	# applet that `command -v` does not report, and there is no nohup. Only if setsid really is
	# missing (exit 127) does the app run without it, ignoring the hang-up signal.
	(
		setsid sh "$DIR/scripts/dashboard.sh" run
		[ $? = 127 ] && { trap '' HUP; exec sh "$DIR/scripts/dashboard.sh" run; }
	) >>"$LOG" 2>&1 </dev/null &
	;;
run) run ;;
stop) stop_running ;;
render) shift; render "$@" ;;
*) echo "usage: $0 start|run|stop" >&2; exit 1 ;;
esac
