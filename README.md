# omarchy-picture-frame

A picture frame for a Linux tablet. It shows the photos of one public iCloud
shared album full screen, one after the other.

Built for [Omarchy A](https://github.com/OrchardLinux/omarchy-a) (Arch Linux
on an iPad), where it runs on an iPad mini 4. It has only been tried there.

- No Apple ID on the tablet: the album is read through its public web link.
- No root and no extra packages on Omarchy A: it uses the Qt 6 and Python
  that are already installed and lives in the user's home.
- The album is mirrored into a folder, so the frame keeps running without
  network.

## Controls

| Touch | Does |
| --- | --- |
| Tap the left or right edge, or swipe | Previous or next photo |
| Tap a dark screen at night | Wakes the frame for the wake time (see Nacht) |
| Tap the middle | The bar: previous, pause or play, next, the album, leave this photo out, the moon, settings, quit. Quit takes a hold of 2 s, so that a small hand can't end the frame with a tap: a ring fills around the button meanwhile, and a tap only shows "Zum Beenden halten" in the line under the bar; the same goes for "Bilderrahmen beenden" at the foot of the settings. Leaving a photo out asks where: "Nur auf diesem Gerät" (this frame only, taken by itself after 5 s) or "Auf allen Geräten" (every frame in the house, through the server); "Rückgängig" takes it back for a few seconds more. The moon starts the night now, dark until the morning, also outside the night hours; a tap ends it (outside the night hours the frame then stays light), and during a wake in the night hours the moon sends the frame back into the night. Under it a quiet line, as on the e-ink frame, with the place in the album, when the next photo comes ("nächstes um 15:42", for a wait of a minute or more), the battery (percent, the time left while on battery, the time to full while charging, told once the charge has risen for three minutes), the room's light where the tablet has a light sensor ("Licht 182 lx") and when the album was last synced. The battery and the light each have a small meter, to see at a glance how full the battery is (green while charging, red when low) and how bright the room is (a dark room a quarter, daylight full). A tap on the battery or the light opens their history: both over a span to choose (1 minute to 48 hours; every minute is kept for 49 hours in `history.json` in the frame's state folder, every reading of the last 15 minutes in memory), and each light sensor live, twice a second, with its address and raw counts, to see where it sits and how it reacts. At the right edge a brightness rail: drag up for brighter. |

With names given at install (`--names "Anna,Ben"`), the bar also shows
those names: a tap sets a name on the photo on screen, a second takes it off.
The names set on a photo stand beside its date ("Mai 2026 · Anna & Ben"), or
alone where the date is off. There can be six names, of up to 24 characters
each. They are kept on the tablet only.

As on the e-ink frame, a quiet mark stands at the top right only while something is wrong that the frame cannot put right by itself: a struck-out cloud when its server has not answered for ten minutes, struck-out arrows when the last album sync failed, and "nicht gekoppelt" while it waits to be accepted by its server. On battery at 5 % or less, "Bitte laden" stands over the photo and the show stands still until the tablet charges.

The rail reads in percent of the backlight, full at the top. The controls stay
visible however dark you set the photo: the backlight never goes below 55 %.
Lower on the rail it stays there and the photo itself is darkened on screen.

Settings (the controls look like those the server shows for its frames:
a few choices side by side, presets as dots on a line with "Eigene" for any
other value, the night on a band from noon to noon, sliders and switches):

| Group | Setting | Choices |
| --- | --- | --- |
| Wiedergabe (playback) | Wechsel (change) | Off, or every 5 s to 15 min; "Eigene" (custom) any time from 5 s to 24 hours with − and + (held, they go faster). Tapped while it is off, Eigene starts the show again at the time set. |
| | Reihenfolge (order) | Random, or by date |
| | Übergang (transition) | None, fade, slide, zoom, flip, random |
| | Bewegung (motion) | Off, or a slow zoom while the photo is up (Ken Burns), weak, medium or strong (up to 1.25, 1.6 or 2.3 times). "Mehr" opens its own sheet, see below. |
| Darstellung (display) | Anzeige (fit) | Fit, or fill the screen. Filling shows the part around the faces where they are known (see Faces); otherwise it keeps the upper part of a tall photo, where heads usually are. |
| | Helligkeit (brightness) | Automatisch (follows the room's light, where there is a light sensor) or Von Hand (by hand). In automatic mode the brightness rail still works: where it is set is the brightness wanted at that light, and the frame follows from there by the square root of the light's change (a quarter of the light gives half the brightness). Small changes of the light are let be; larger ones glide. |
| | Anpassung (pace) | 2, 3, 5 or 10 s: how long automatic brightness takes to follow a change of the light; darker takes half again as long |
| | Ausrichtung (orientation) | 0°, 90°, 180°, 270° |
| Datum (date) | Anzeigen (show) | Off, year, month or day the photo was taken, small in a corner |
| | Dezent (faint) | Shows the date at half strength |
| | Auf dem Foto (on the photo) | How the date, the number and the marks at the top right sit on the photo, as on the e-ink frame: Verlauf (a dark fade at the bottom, the default), Weich (a soft outline), Kontur (a crisp outline), Grau (a grey band behind them) or Weiß (a white plate with dark letters). |
| | Nummer (number) | Off, "#15" or "15/196": the photo's place in the whole album, small in the other corner. It is counted as the server counts it for the e-ink frame (by the day taken, then by the album's id for the photo), so a photo has the same number on both frames and keeps it whatever is shown and in which order. |
| Nacht (night) | Nachtstunden (night hours) | A switch, and the hours 21–6, 22–7, 23–7 or 23–8, shown on a band from noon to noon. Off, the band is dim and shows the hours the switch turns on: the last ones in force, else 23–7. A tap on hours while it is off turns it on with them. |
| | Nachts (at night) | Dimmed, or dark: the screen off, the show and the slow zoom standing still, the album sync resting. On battery the night is always dark. In the morning the black fades out over a minute and the show goes on. |
| | Wecken (wake) | How long a tap keeps the frame awake in a dark night: 5, 10 or 30 minutes, until the morning, or "Eigene" from 1 to 240 minutes. Every touch extends it; next, previous and resume from the server wake it too. |
| | Wochenende (weekend) | Saturday and Sunday mornings one hour longer |
| | Helligkeit (brightness) | The position on the brightness rail during a dimmed night, or a wake: a slider from 0 to 50 % |
| Album | Abgleich (sync) | Sync now, and the result of the last sync |
| | Auswahl (choice) | Which photos are shown; "Mehr" opens its own sheet, see below |

The choice sheet limits the photos to a time: the last 30 or 90 days, 12
months or 2 years; this year or last year; this month or the days around
today's date, both from any year; or the years you pick. A time without a
photo in it shows all photos, and the sheet says so. The photos you left out
are reached from there too; hold one for 2 s to show it again, where it was
left out (on this frame, or on all of them); a tap only says "Zum Zeigen
halten". With a server (see Remote control) the
frame tells it each photo left out or shown again, and takes the server's own
lists: a photo left out on all devices at another frame is left out here
too, and one shown again at the server comes back.

With names set up, the sheet also offers to show only the photos that carry
one of them ("mit Anna"), alone or within the time chosen. Take that name off
a photo while it is on screen and the photo stays until the bar closes, so a
slip is put right with a second tap; then the show goes on without it.

The Ken Burns sheet:

| Setting | Choices |
| --- | --- |
| Stärke (strength) | Off, weak, medium, strong |
| Ziel (target) | Augen (eyes): where faces are known, a ride towards the eyes, which move towards the middle while the photo grows; without faces a random point, half as far. Bildmitte (centre): the photo grows about its middle. Zufall (random): towards a point picked at random. |
| Gesichter im Bild halten (keep faces in view) | The ride ends before an eye, a nose or a mouth would reach the edge. Off: the full strength on every photo, faces may be cut. |
| Richtung (direction) | In, out, or both in turns |
| Dauer (duration) | 3, 5 or 10 s, half or all of the time a photo is shown, or "Eigene": any number of seconds up to 120 with the stepper. A ride shorter than that time ends and the photo stands. |
| Sanft anfahren (ease) | The ride starts and ends softly instead of at one speed |

At the foot of the settings stands the name of the release that is
installed, with its version in small; a tap shows what each release brought.

The texts on screen are German.

Where a sensor's lux reading is too coarse, automatic brightness follows its
raw all-light channel instead. An integer reading of 20 lx or less selects
raw where available. Once a sensor has shown coarse lux, it stays on raw
while that channel is available; fractional lux demonstrates finer resolution
and returns it to lux. Once fractional precision is seen, exact integer
readings also stay in lux. Overflow lux (65 535 or more) and lux while raw is
clipped are discarded. This is a resolution check: sysfs has no general flag
proving calibration. The raw channel is normalized to 100 ms integration and
gain 1 using the driver's integration-time and calibscale attributes (seconds,
or legacy milliseconds; missing attributes use 100 ms and gain 1). The brighter
sensor counts. If one needs raw, all sensors with raw channels are compared
in those units. A dropped sample holds its sensor's last good reading for up
to 2.5 seconds; repeated failures do not extend that time.

For ct821 and tsl2581/tsl2583 sensors, full scale is 1024 counts per 2.7 ms
integration cycle, capped at 65 535; other drivers retain the 16-bit fallback.
The overflow lux value also marks clipping before the channel reaches full
scale. Clipping is bright and a longer exposure cannot turn it into darkness.
The bar says, for example, “Licht 50 % des Messbereichs”: the raw light as a linear
share of that sensor's available range at the current exposure and gain,
after the screen-light allowance. About 19 000 counts at 100 ms shows 50 %
on ct821; covering it to about 5 000 counts shows 13 %. Full light reaches
100 %. This describes the sensor's range, rather than a percentage of the
room or of the backlight. The history keeps relative readings separately
from lux. Both paths use the same logarithmic smoothing, square root response,
hand-set wish, dead band and capped glide. Changing units converts the anchor
using the raw and lux values from the same sweep, preserving the wish. If no
usable pair exists, the output holds until a pair can be read. Raw anchors
are stored separately in `autoRefRaw`; `autoRefLux` remains lux for rollback.
The earlier raw-in-lux setting is migrated after Settings finishes loading,
without changing the other saved settings. Remote automatic-brightness
availability remains advertised once a sensor has been found in this run.
A small allowance for the screen's own light (64 normalized counts at full
physical backlight, proportional below that) prevents very low readings from
feeding back into brightness. The existing backlight floor, night and
low-battery priorities still apply; dark-room leakage beyond that allowance
needs device testing.

The orientation setting exists because display rotation does not work on
every tablet under Omarchy A: the app turns its own picture instead.

The album button opens the whole album as small pictures, oldest first, in
one list to scroll; the years at the foot jump to where a year begins. The
photo on screen is framed and the list opens where it is; tap any picture to
go there. Months and years show in one of three ways: a line with the name of
the month, a box in the run of the pictures, or pictures only with the year
beside the row it begins in. The pictures come in three sizes.

The list scrolls smoothly because the sync keeps a small square copy of every
photo (in `~/.cache/picture-frame/thumbs`, made with `vipsthumbnail` where
that is installed). Without those the list shows the photos themselves, which
is slower.

Nothing else is shown on the photo, with one exception: on battery below
20 % a small battery mark appears in a corner.

With a keyboard: Left and Right, Up and Down (brightness), Space (change on
or off), Return (bar, then settings), Esc, `N` night hours, `A` album (in it: left and right scroll, `V` the
view, `Z` the size), `R` turn, `H` leave out, `U` take that back, `L` the list of
those, `F` fit or fill, `D` date, `E` transition, `M` motion, `S` sync.

## The album

In the Photos app, open the shared album's settings and switch on
"Public Website" (or choose "Anyone with the link" in its sharing options).
Both `https://www.icloud.com/sharedalbum/#<token>` and the newer
`https://photos.icloud.com/shared/album/<id>` links work. A bare legacy token
also works. Anyone with the link can see the album, so treat it like a
password. It is stored only in `~/.config/picture-frame/config.json` on the
tablet.

To change albums, replace the `album` value in that JSON file with the full
new public link, keeping the other settings. Run
`systemctl --user start picture-frame-sync.service` on the tablet or wait
for the next scheduled sync. The link chooses the interface. Videos
are skipped. The previous photos stay until the new listing is complete
and at least 90% of its usable photos are present; a failed or empty listing
keeps the existing photos. Remaining downloads are retried on the next sync.
For the same album, photos no longer listed are removed even if a download fails.

In der Fotos-App in den Albumeinstellungen „Öffentliche Website“ aktivieren
oder in den Freigabeoptionen „Alle mit dem Link“ wählen. Unterstützt werden
die bisherigen Links `https://www.icloud.com/sharedalbum/#<token>` (auch der
Token allein) und die neuen Links `https://photos.icloud.com/shared/album/<id>`.
Den Link wie ein Passwort behandeln: Jeder mit dem Link kann das Album sehen.
Zum Wechseln in `~/.config/picture-frame/config.json` auf dem Tablet den Wert
von `album` durch den vollständigen neuen Link ersetzen; die anderen Werte
beibehalten. Danach auf dem Tablet
`systemctl --user start picture-frame-sync.service` ausführen oder den nächsten
Abgleich abwarten. Videos werden ausgelassen. Die bisherigen Fotos bleiben, bis das
neue Album vollständig gelesen und mindestens 90 % seiner nutzbaren Fotos
vorhanden sind. Bei einem Lesefehler oder einer leeren Antwort bleiben die
Fotos erhalten. Fehlende Downloads werden beim nächsten Abgleich erneut
versucht. Beim selben Album werden nicht mehr enthaltene Fotos auch dann
entfernt, wenn ein Download fehlschlägt.

## Versions

A release is what `install.sh` puts on a tablet from the main branch. Its
version is an INSPR calendar version, `YYMMDDhhmmss.0.0`: the second, in UTC,
at which it was reserved, also the name of its git tag with a `v` in front.
`tools/release.py reserve <draft.json>` reserves one and writes `VERSION`,
`release-notes/<version>.json` (what the release brought, frozen) and the two
files the frame shows from, `tablet/version/release.json` and `notes.json`;
`tools/release.py check` fails if they disagree. How a version is drawn
(every part at its own strength, the date tinted) comes from
`tablet/version/calendar-version-display.json`, a copy of the file of that
name in [inspr-modules](https://github.com/inspr-at/inspr-modules);
`tablet/version/display-pin.json` says which copy, and a new one needs that
file changed.

The history the frame shows goes back further than its versions. What was
built before the first release is kept in
`history/before-the-first-release.json`: milestones of the main branch, each
with its commit and that commit's second. They are not releases. They carry no
version, and none is given to them after the fact, since a version is reserved
once, when its release is made. The frame lists them below the releases, under
"Vor der ersten Version". `tools/release.py notes` writes the frame's history
anew from the frozen files.

## History

The frame began late on 1 December 2026 with a small wish: an old iPad mini 4,
freshly running Omarchy A, should show one shared album, change the photo by
itself, and go back and forth. It ran on the tablet that evening and was
published here the same night; most of what it can do came the day after.

| When (UTC) | Commit | What |
| --- | --- | --- |
| 2026-12-01 22:18 | `d0be821` | First commit: the sync job, the slideshow with its bar and settings, the install over ssh |
| 2026-12-01 22:24 | `ce8452c` | Free software under AGPL-3.0-only |
| 2026-12-01 22:58 | `c955679` | Battery, brightness, night hours, a sparing Ken Burns |
| 2026-12-02 07:32 | `0bb2835` | Faces kept in view; the date fades with the photo |
| 2026-12-02 07:49 | `393e39d` | The album as small pictures |
| 2026-12-02 09:36 | `0239f76` | Larger controls, the brightness rail, the settings as cards |
| 2026-12-02 10:48 | `fb7f466` | First release, `261202104754.0.0`: the ride towards the eyes, the album to scroll, the time range, the version history |
| 2026-12-02 11:50 | `e706634` | `261202114944.0.0`: names on photos |
| 2026-12-02 12:08 | `59e732b` | `261202120811.0.0`: the choice by name |

From the first release on, `release-notes/` holds what each release brought.

## Install

From a computer that reaches the tablet over ssh:

```sh
git clone https://github.com/markus-barta/omarchy-picture-frame
cd omarchy-picture-frame
./install.sh tablet@172.16.42.1 'https://www.icloud.com/sharedalbum/#...'
```

`tablet@172.16.42.1` is an Omarchy A tablet on its USB cable. The frame
starts right away and from then on with every login. The first sync downloads
the whole album; photos appear as they arrive.

Update later with `./install.sh tablet@172.16.42.1` (the album link on the
tablet is kept). For another album, run it with the new link.

Needs on the tablet: Qt 6 with `qml6` (qt6-declarative), Python 3, systemd
user services, a wlroots compositor. Omarchy A has all of these.

### Faces (optional)

```sh
./install.sh tablet@172.16.42.1 --faces
```

With `--faces` the tablet also finds the faces in the photos, so that the
slow zoom and the cropping keep them in view. Everything happens on the
tablet; no photo leaves it.

- It downloads OpenCV from PyPI into a Python environment of its own,
  `~/.local/share/picture-frame-faces` (about 170 MB there). Without `--faces`
  nothing is downloaded and the frame works as before.
- After each sync, new photos are looked at once, at the lowest priority, in
  all four quarter turns (babies get photographed lying down). On an iPad
  mini 4 the first pass over 196 photos took a minute and a half. The result is
  `~/.local/state/picture-frame/focus.json`.
- With several people in a photo the zoom turns about the middle of all
  eyes, and it goes no further than every face stays on screen.

## What runs

| Part | What it does |
| --- | --- |
| `frame-sync.py` | Mirrors the album into `~/Pictures/frame`: downloads new photos, removes those that left the album. Python standard library only. |
| `picture-frame-sync.timer` | Runs the sync 45 s after login and 15 minutes after each run |
| `picture-frame-sync.path` | Runs the sync when the frame asks for it |
| `frame-faces.py`, `picture-frame-faces.service` | Optional: finds the faces in new photos after a sync |
| `Main.qml` and the other `.qml` files | The slideshow, run by `qml6` |
| `picture-frame.service` | Keeps the slideshow running; `picture-frame start` and `stop` drive it |
| `frame-remote.py`, `picture-frame-remote.service` | Optional: fetches commands from a server and reports how the frame stands, see "Remote control" |
| `frame-selftest.py`, `picture-frame-selftest.timer` | The frame's own long tests every night at 01:30, on mains power only, sandboxed, see "Nightly self-test"; `picture-frame-selftest-now.service` starts them by hand |

On the tablet:

| What | Where |
| --- | --- |
| App | `~/.local/share/picture-frame/` |
| Album link | `~/.config/picture-frame/config.json` |
| Slideshow settings | `~/.config/picture-frame/frame.conf` |
| Copies of them, one from before each install (the last twenty) | `~/.config/picture-frame/kept/` |
| Photos | `~/Pictures/frame/` |
| Logs | `journalctl --user -u picture-frame.service -u picture-frame-sync.service` |

While the frame runs, the tablet does not go to sleep: when the frame starts,
it tells Omarchy's shell to stay awake. It checks again 30 s and 2 minutes
later, and asks again if the shell lost it. All of that goes through the
shell's own command, because the shell can miss a stay-awake mark file that is
removed and created again within a moment. The frame writes the file itself
only when no shell is running at all. When the frame is quit on purpose (the
hold-to-exit), it lets the tablet idle again.

A stop by the system (an install, a restart, `picture-frame stop`) or a crash
leaves the tablet awake, since a restart normally follows. If the frame then
stays stopped, the tablet stays awake until the frame runs again or idle is
allowed by hand. `frame-supervise.py` runs the slideshow and keeps these rules;
its header explains them.

## Remote control (optional)

The frame takes no connections from outside. If a server for it exists, the
frame asks that server: `frame-remote.py` fetches commands and reports how the
frame stands. Without a server named, or with the server away, the frame runs
exactly as without this.

```sh
./install.sh tablet@<address> --remote http://server:8080/api/v2/clients/<name>
./install.sh tablet@<address> --remote none        # take it away again
```

No token is copied by hand. At its first start with a server the frame makes
up a token of its own and a code of six digits, and asks the server to be let
in. The code stands at the foot of the frame's settings ("Koppeln · 482 913")
until whoever runs the server has compared it there and accepted. From then on
the token is kept on the tablet in `~/.config/picture-frame/remote.json`, a
file for its owner only. Naming the server again starts a new pairing.

- **Commands**: next, previous, pause, resume, "night_now" (dark until the
  morning, as the moon in the bar), "sync" (fetch the album now), and "set"
  for settings. They
  act within about a second. The server hands a command out for thirty
  seconds; once the frame has fetched it, it is good for twenty more. One
  that was not fetched or not taken in that time is dropped, not made up
  for later.
- **Settings stay the frame's own.** The server keeps none for it: it shows
  what the frame reports, and a change made at the server comes as the
  command "set" with the settings to change: the interval, the order, fit or
  fill, the date and its strength, how the date, number and marks sit on the photo, the photo number, the transition, the slow
  zoom and its options, the time range of the photos (and the years picked),
  the night hours, their style, the wake and the weekend, the night's
  brightness, the brightness of the day, the orientation. Automatic brightness
  is offered as `brightness_auto: [false, true]` in the existing settings
  capabilities when a light reading and backlight are available;
  its current mode is reported in settings. The current brightness remains
  in `brightness`; no ambient-light field or new wire format is added.
  The frame tells the
  server what it takes for each: a list of values, or a range with presets to
  offer (any interval from 5 s to 24 h, night hours in quarter hours, a wake
  of 1 to 240 minutes, a night brightness up to a half, a slow zoom of 1 to
  120 s), and which of a "set" it did not take. So there is nothing to settle between two sides: whoever changes a
  setting, at the frame or through the server, changes the one value there
  is. The server keeps a change for thirty seconds: after a short break in
  the connection it still arrives, and the frame then has twenty seconds to
  take it. One the frame could not fetch in those thirty seconds does not
  arrive, and is not made up for later.
- **Photos left out.** Each photo left out at the frame, or shown again, is a
  request to the server, with where (this frame, or all): the frame keeps
  every request, oldest first, until the server has taken it, so none is
  lost while the server is away, however many there are, and sends them in
  order. The server keeps the lists of the photos left out on all frames
  and on each one, and sends them back with every answer to a report and
  to the long poll, under a revision; it wakes the long poll when they
  change, so a photo shown again at the server comes back on the frame
  within moments. The frame keeps the newest lists it has, by photo id, and
  works out what it leaves out from them and the requests the server has
  not taken yet, as the server will apply them, each time either changes.
  A request counts as taken only together with lists that came after it,
  so the frame never drops one while it still holds lists from before it
  (with a server that sends no lists, after a minute). A photo is matched
  by its id, the file name without the ending, so a photo that comes as a
  PNG, or only later, is left out all the same. Taking a leaving-out back
  asks the server to show the photo again where that leaving-out put it,
  not wherever else it is left out meanwhile. Photos left out before there
  was a choice count as left out on all frames and are sent once, every one
  of them. The photos left out are also kept in the settings in the form
  of the earlier releases, so that going back to one keeps them.
- **What leaves the tablet**: the file name of the photo on screen and the day
  it was taken, the place in the show, playing or paused, when the next
  photo comes, how the screen is lit and what holds the frame still (a dark
  night, or the battery at 5 % or less), the settings, the battery and the
  release; and the photos left out or shown again, by file name without
  the ending, with where. Not the album link, and no names of people.
- The slideshow itself never talks to a network. The client hands things over
  through two small files in `~/.local/state/picture-frame/remote/`; the
  slideshow looks at them once a second. Into `inbox.json` the client
  writes the commands, the pairing code, since when the server has not
  answered, the requests the server has taken (`hide_done`) and the
  server's lists of the photos left out (`hidden`: `rev`, `all`, `device`,
  from the answers to the reports and to the long poll, which the server
  wakes when they change; only a newer `rev` is taken);
  into `state.json` the slideshow writes how it stands and its requests
  (`hide_queue`: `id`, `photo`, `scope`, `on`). Fields one side does not
  know are passed over. Nothing from the server is used unchecked.

What the client and the server say to each other, in short: `POST <url>/pair`
to be let in; `GET <url>/commands?wait=30`, held by the server until there is
a command; `POST <url>/state` with how the frame stands, answered with the
lists of the photos left out; `POST <url>/hide` and `POST <url>/unhide` with
`{"photo": "<id>", "scope": "device" | "all"}`. JSON over HTTP, the
token as `Authorization: Bearer`. The server's side of this is not part of
this repository.

## Remove

On the tablet:

```sh
sh ~/.local/share/picture-frame/remove.sh
```

This stops the services, takes the autostart line and the launcher entry away
and moves the app folder and the tests aside. Photos and settings stay.

## Good to know

- The album interface is Apple's own web interface for shared albums. It is
  not documented and can change.
- One listing of the album took about 30 seconds on Apple's side in our
  tests, so a sync takes at least that long.
- The sync only deletes files it named itself, and only after a listing that
  returned photos. A failed or empty answer never empties the folder.
- The slideshow draws on the GPU when the session does. A systemd user service
  does not see the session's graphics settings by itself, so
  `picture-frame start` hands a fixed list of them over. Without them it
  falls back to software drawing and needs about twice the memory.
- Ken Burns motion is drawn in a dozen steps a second, not at the screen's
  rate. On the iPad mini 4 the whole tablet then drew about 0.5 W more than
  with a still photo; drawn at the screen's rate it was about 3 W more.
- Brightness is set by writing the backlight in `/sys` directly, which needs
  the user to be allowed to (group `video` on Omarchy A). Without that, or
  without a battery, those controls do not appear. The iPad mini 4's light
  sensor (a CT821 on its third I2C bus) has no entry in Omarchy A's device
  tree yet (a patch is proposed upstream), so Linux does not see it without
  it. Where a light sensor shows up as an IIO device
  (`/sys/bus/iio/devices/iio:device*/in_illuminance_input`), also after the
  frame started, the bar's line shows the room's light and automatic
  brightness can follow it; the night hours work either way.

## Tests

The long tests in `tests/` start the frame without a screen: `harness.qml`
runs `Main.qml` offscreen in `qml6` and steps through it (waits, the bar, a
call of one of its functions, a tap on a control of the settings and a look at
what it shows, and real presses held as long as a test needs them, through
QtTest's `TestEvent`), while each test plays the outside world with
its own settings, a stand-in battery and backlight, and commands through the
remote control's hand-over files. They wait on real time, up to about six
minutes a test. Python tests check the remote client's and the sync's
own logic without Qt, including both album link formats against synthetic
answers without accessing iCloud.

```sh
python3 tests/make-photos.py ~/frame-test-photos      # stand-in photos (needs Pillow)
FRAME_PHOTOS=~/frame-test-photos tests/run.sh quick   # or night night2 battery barline wallclock python pictures, or all
```

`tests/run.sh` prints each test's output and ends non-zero on any `FAIL`
line, a test that ends non-zero, a crash, a timeout, or fewer `ok` lines
than the test has checks. Every run of the app goes through the helpers in
`tests/frame-env.sh` (`app_start`, `app_hold`, `app_stop`, `app_wait`): a run
must end with `harness: done` and exit 0, either after its steps or when the
test ends it on purpose through the harness's `stop=` file, and says so. Any
other end (a crash or signal, the harness's own time limit, a hang, an app
that quits or does not load) prints `FAIL <test> (<run>): the app ended with
<status> (<reason>)`, and the test ends with exit 1. A run that the frame is
meant to end itself (a hold on its quit) is waited for with `app_wait_quit`
instead: exit 0 with `frame: quit` in its log, before the harness is done. It needs Linux (`/proc/uptime`), Qt 6 with `qml6`, `qt6-svg` and the QtTest module of `qt6-declarative`, and Python 3;
`remote-client-test.py` also needs a user other than root. The folders come
from the environment; the defaults are the tablet's:

| Variable | What | Default |
| --- | --- | --- |
| `FRAME_APP` | The app under test | `tablet/` of this checkout |
| `FRAME_PHOTOS` | The photos, only read | `/home/tablet/Pictures/frame` |
| `FRAME_TEST_DIR` | A folder per test run: settings, state, logs, pictures | `~/.cache/frame-tests` |
| `FRAME_HARNESS` | The folder with `harness.qml` | `tests/` |
| `FRAME_R7` | Release 7's app, for the test that settings survive a new version | taken from tag `v261203065627.0.0` |
| `FRAME_BEFORE` | The revision whose app draws the "before" pictures of the group `pictures` | the last release tag before `HEAD` |

On the tablet, copy `tests/` there and run the scripts with the staged app
folder as first argument, e.g. `tests/night-test.sh <app folder>`.
The quick group's `settings-migration-test.sh` loads synthetic settings from
releases `261209125245.0.0` and `261218095812.0.0`, starts each twice, and
checks that the new raw anchor key preserves the wish and every other saved
setting. Its fixtures include non-default photo labels and display choices;
the tablet's own settings are not used. Quoted and unquoted Qt INI strings
are decoded before comparing their exact contents, including tag order and
escaping. The history test also checks each discovered sensor's folder and
holds a battery tap across a light update before releasing it.

GitHub Actions (`.github/workflows/long-tests.yml`) runs every group in an
Arch Linux container on each push to main, daily, and by hand, with 60
stand-in photos from `make-photos.py`: plain colours and gradients, named and
dated like an album's. On a failure the test folders are kept as artifacts.
The group `pictures`, only in a run started by hand, draws the settings
sheets with the app of an earlier revision (the input `before`, by default the
last release tag before the commit) and with the commit's own, at both
rotations, and keeps them as the artifact `sheet-pictures`
(`before-rot0-settings.png`, `after-rot0-settings.png`, …). It fails when the
two apps are the same files, as the pictures would then show no change.
`tests/smoke-test.sh` is not run there: it starts the new build on a copy of
the frame's own settings file, so it needs the tablet.

### Nightly self-test

The tablet also runs the long tests itself, every night at 01:30, for the
timing of its own hardware: `tests/run.sh night night2 battery barline
wallclock quick` against the installed app and the frame's own photos (only
read). `install.sh` packs and checks the tests and release 7's app on the Mac
(`tools/archive-check.sh`) and puts them with the app into
`~/.local/share/picture-frame/selftest/`. Before anything on the tablet changes
it stops the self-test there (`tablet/quiesce.sh`), so no run of an older
version goes on while its files are replaced. `picture-frame-selftest.timer`
starts `frame-selftest.py`, behind everything else. Each test runs the app with
settings, state, battery and backlight folders of its own, so the frame on
screen is not touched.

The run is sandboxed by its systemd unit, so it cannot write, change or delete
anything that lasts:

- HOME and `/run/user` are read-only for it (`ProtectHome=read-only`,
  `PrivateUsers=yes`); `frame-selftest.py` refuses to run where HOME is
  writable (exit 7);
- `/tmp`, `/var/tmp` and `/dev/shm` are tmpfs of its own (300 MB, 16 MB, 64 MB),
  gone with the service, however it ends; the tests write into
  `/tmp/frame-selftest`, and get a HOME and XDG folders of their own there;
- it may use 500 MB of memory and no swap; if the whole tablet runs short, the
  kernel prefers it to the frame when it must end a process
  (`OOMScoreAdjust=500`: a preference, not a promise); and a crash stores no
  core (`LimitCORE=0`).

`tests/sandbox-test.sh` checks all of this on the tablet, from the unit files'
own lines, and that each line matters (mutants without it fail). It needs the
user's systemd, so it runs in the group `tablet`, not in CI or the night.

It runs only:

- from 01:00 to 04:00: a night missed is not made up in the morning, also not
  when the tablet slept through 01:30 and the timer fires at the wake;
- on mains power, read from `/sys/class/power_supply`: the cable's supply
  online, else a battery that is not discharging; what cannot be read counts as
  no power. The power is read again every 20 s, and without it every process
  of the run is stopped (SIGTERM, SIGKILL 10 s later): the tablet must not run
  empty;
- with at least 250 MB free in its `/tmp` and 800 MB of memory available on the
  tablet (its 500 MB and 300 MB kept for the frame); otherwise `room`, exit 4.

The whole output and a summary line go to the journal:

```sh
journalctl --user -u picture-frame-selftest.service -g "self-test summary"
```

The summary (`self-test summary: {...}`) says when, which release, the exit
code, a line per test (ok, FAIL, checks, seconds), the FAIL lines, what the
power and the room read, and `stopped` when it did not run or was stopped:
`window` (exit 0), `power` (exit 3), `room` (exit 4) or `signal`. Nothing of a
run stays on the tablet but its lines in the journal, which keeps them as long
as its own limits allow (on the tablet about half a day). To run it by hand, at
any hour (with `--now`; still only on mains power and with room):

```sh
systemctl --user start picture-frame-selftest-now.service
```

## Credits

The date caption is set in Cormorant Garamond Italic by Christian Thalmann,
shipped in `tablet/fonts/` under the SIL Open Font License
(`tablet/fonts/OFL.txt`).

The icons are from [Lucide](https://lucide.dev), shipped in `tablet/icons/`
under the ISC licence (`tablet/icons/LICENSE-lucide.txt`), with the stroke
colour and width changed for this app.

Faces are found with the YuNet model by Shiqi Yu and others, from the OpenCV
model zoo, shipped in `tablet/models/` under the MIT licence
(`tablet/models/LICENSE-yunet.txt`).

## Licence

Copyright (C) 2026 Markus Barta

This program is free software: you can redistribute it and/or modify it under
the terms of the GNU Affero General Public License, version 3, as published by
the Free Software Foundation (AGPL-3.0-only). It comes without any warranty.
The full text is in [LICENSE](LICENSE).

The font in `tablet/fonts/`, the icons in `tablet/icons/` and the model in
`tablet/models/` are not part of that: they stay under their own licences, see
above.
