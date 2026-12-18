# Weather Station

A KUAL extension for a jailbroken **Kindle Paperwhite 1 (firmware 5.6.1.1)**. Once an hour it
shows the weather and what to wear, drawn with a Lego minifigure. It runs entirely on the
Kindle: there is no server and no computer involved.

- **Data**: Open-Meteo (free, no API key).
- **Drawing**: FBInk, on a white `758 × 1024` portrait screen.
- **Battery**: after each update it turns Wi-Fi off, sets the hardware clock (RTC) to wake it in
  one hour and suspends the Kindle.

<img src="docs/kindle-paperwhite-v2.jpg" alt="Weather Station running on a jailbroken Kindle Paperwhite" width="380">

*Running on a Kindle Paperwhite 1: current weather, what to wear for the next 12 hours, and the
next 7 days.*

## Install

1. You need **KUAL** and **FBInk**. If the Meteo Alarm Kindle app already works on your Kindle,
   you already have both.
2. Copy the `weather-station` folder to `/mnt/us/extensions/` (shown as `extensions/` when
   the Kindle is connected over USB).
3. Optional: put a modern static ARM `curl` (and `fbink`) in `weather-station/bin/`.
   - With a modern `curl`, the app uses HTTPS.
   - Without one, it uses the Kindle's own `curl` over plain HTTP, as Meteo Alarm Kindle does.
   - It also looks for `fbink`/`curl` in `extensions/meteo-alarm-kindle-ro/bin`,
     `extensions/meteoalarmkindle/bin`, `/mnt/us/libkh/bin` and `/mnt/us/usbnet/bin`.
4. Open **KUAL → Weather Station → Start weather**.

## Using it

- The screen updates by itself **on the hour** (8:00, 9:00, 10:00 ...). In between, the Kindle is asleep.
- **Press the power button** to wake it. A **☰** button then appears at the top right for 60 seconds.
  It opens **Settings**:
  - City: pick the country first (A to Z, two columns), then the city (A to Z, two columns).
    About 90 cities in 44 countries, Milan is the default.
  - View (also the **SHOW DAILY / SHOW WEEKLY** button under the figure, visible only while the
    Kindle is awake): **Weekly** (default) or **Daily**. Weekly shows the hours +4 and +8 at the top right and
    the next 7 days at the bottom. Daily shows tomorrow and the day after (max and min) at the top
    right, and every 3 hours (next 21 hours) at the bottom. Both put the rain chance and the rain in
    mm under every column, with the temperature curve.
  - Celsius / Fahrenheit.
  - Orientation: **Normal** or **Upside down (180°)**, for when the Kindle is mounted the other way
    round: upside down, the power button ends up at the top instead of the bottom, easier to reach
    on a stand. The whole screen turns (text and icons too), touches are mirrored to match,
    and the choice is remembered. The panel is put back upright when the app closes; if the Kindle
    cannot rotate the framebuffer, the option falls back to Normal.
  - Refresh now.
  - Close app: returns to the normal Kindle home screen (the only way out of the app).
  - **Frontlight**: a slider at the bottom of Settings, with a moon at the far left (off) and a sun
    at the far right (maximum). Swipe or tap along it. The level is remembered.
- If you don't tap anything for 60 seconds, the buttons disappear and the Kindle goes back to
  sleep until the next update on the hour.
- **The frontlight is always switched off before the Kindle sleeps** (it saves battery) and only
  comes on again, at the level you chose with the slider, after a power-button wake. Closing the
  app restores the level the Kindle had when the app started.
- **KUAL → Stop and return to Kindle** also stops the app. It only helps if the app is running
  while KUAL is visible; normally **Settings → Close app** is the way out.

## The screen

- **Top bar**: city, `Updated HH:MM` (the time of the last download, not a live clock) and the
  battery level. The ☰ button appears over the battery level after a power-button wake.
- **Now**: description and wind, feels-like temperature and humidity (left); weather icon and
  temperature (center); the next two 3-hour slots (right).
- **What to wear (next 12 hours)**: the Lego figure in the middle and four items, two on each
  side, chosen from the average feels-like temperature and the rain over the next 12 hours.
- **Next 7 days**: day, icon, chance of rain and rain in mm (weekly), then a temperature graph
  from edge to edge. In Daily the columns are every 3 hours and the mm is the rain in those 3 hours.
  It starts at the current temperature on the left edge and passes through each day's maximum;
  the maximum is written above the curve, the minimum in white below it.

| Outfit (figure) | When | Items |
|---|---|---|
| cold | feels below 6 °C, dry | beanie, neck warmer, winter coat, mittens |
| cold | feels below 6 °C, rain / snow | beanie, umbrella, winter coat, boots / beanie, mittens, winter coat, boots |
| rain | rain likely (≥ 50 % or ≥ 1 mm), 6–17 °C | umbrella, hoodie, raincoat, boots |
| rain | rain likely, 18 °C and above | umbrella, T-shirt, raincoat, sneakers |
| mild | 6–11 °C, dry | scarf, sweater, light jacket, jeans |
| mild | 12–17 °C, dry | cap, shirt, light jacket, sneakers |
| warm | 18–23 °C, dry | sunglasses, T-shirt, jeans, sneakers |
| warm | 24 °C and above, dry | sun hat, sunscreen, shorts, sandals (sunny) / sunglasses, T-shirt, shorts, sandals |

With a 25–49 % chance of rain, an umbrella replaces the second item in the mild and 18–23 °C
outfits.

| Weekly | Daily | Settings |
|---|---|---|
| <img src="docs/weekly.png" alt="Weekly view" width="230"> | <img src="docs/daily.png" alt="Daily view" width="230"> | <img src="docs/settings.png" alt="Settings panel" width="230"> |
| The next 7 days, plus the hours +4 and +8 | Tomorrow and the day after, every 3 hours | City, unit, view, orientation, refresh, close |

## Files

```text
weather-station/
├── config.xml, menu.json   KUAL entries
├── scripts/dashboard.sh    the app (POSIX sh, BusyBox)
├── cities.txt              city list: Name|Country|lat|lon|POSIX timezone
├── user.conf               created on the Kindle: your city, unit, view, orientation and frontlight level
├── dashboard.log           created on the Kindle: what happened (kept short)
├── fonts/                  Liberation Sans (SIL Open Font License)
├── icons/                  weather, lego, clothes and ui PNGs
├── docs/                   the photo used in this README
├── generate_assets.py      makes every PNG (developer machine, Pillow)
└── tools/                  computer-only preview: fake_fbink.py, preview.sh
```

To add a city, copy a line in `cities.txt` and change the name, country, coordinates and
timezone.

## Changing the artwork

```sh
pip install pillow
python3 generate_assets.py
```

## Preview on a computer

`tools/preview.sh` runs the real `dashboard.sh` with a fake `fbink` that draws into a PNG.

```sh
PYTHON=python3 tools/preview.sh dash.png                 # dashboard, live forecast
PYTHON=python3 tools/preview.sh buttons.png buttons      # after a power-button wake
PYTHON=python3 tools/preview.sh settings.png settings
PYTHON=python3 tools/preview.sh countries.png countries 0   # country picker, page 1
PYTHON=python3 tools/preview.sh cities.png cities 0 Italy # city picker for a country
MDW_VIEW=day PYTHON=python3 tools/preview.sh daily.png     # the Daily view instead of Weekly
MDW_ROTATE=1 PYTHON=python3 tools/preview.sh upside.png   # as seen with Upside down (180°)
```

## If something does not work

Look in `dashboard.log` first.

- **The Kindle does not sleep, or does not wake up every hour.**
  - The app tries the RTC wake alarm (`/sys/class/rtc/rtc1`, then `rtc0`), then powerd's
    `rtcWakeup`, and suspends with `echo mem > /sys/power/state`.
  - If suspending is refused, it stays awake and still updates every hour. In that case a tap
    anywhere shows the buttons. This uses more battery.
- **"No forecast yet"**: Wi-Fi did not connect within 45 s, or the download failed 3 times. The
  last good forecast stays on screen, marked `offline`.
- **Taps land in the wrong place**: the app assumes the Paperwhite's touch panel reports screen
  pixels in portrait, as Meteo Alarm Kindle does.

## Credits

The idea came from a Reddit post, "Instead of collecting dust, Claude makes your old Kindle useful
again"
([r/kindlejailbreak](https://www.reddit.com/r/kindlejailbreak/comments/1xsk971/instead_of_collecting_dust_claude_makes_your_old/)):
an old reader put back to use, with a quiet e-ink layout — one big temperature, one icon, the week
along the bottom. That is where this project started.

The technical base is [Meteo Alarm Kindle](https://github.com/viorelrb-alt/meteo-alarm-kindle-ro)
(MIT, by viorelrb-alt). Its code was already proven on exactly this device, a Kindle Paperwhite 1
with firmware 5.6.1.1, so the fragile parts were known to work; the rest — interface, clothing
advice, views, Settings, rotation — is new. Meteo Alarm Kindle is itself built on
[rekindle](https://github.com/Chaozhuang22/rekindle) by Chaozhuang22.

**Nuts and bolts**: FBInk by NiLuJe, [Open-Meteo](https://open-meteo.com) for the forecast,
Liberation Sans for the text, KUAL. The code was written with Claude, like the two projects above.
