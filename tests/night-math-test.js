// SPDX-License-Identifier: AGPL-3.0-only
// The night arithmetic of tablet/night.js on its own, in the frame's time
// zone: quarter hours, nights across midnight, the weekend's extra hour (also
// when it carries the end past midnight), nights within one day, no night
// hours, the days that change to and from summer time, and nights that overlap.
// usage: node night-math-test.js <path to tablet/night.js>
process.env.TZ = "Europe/Vienna"
const Night = require(require("path").resolve(process.argv[2]))
let failed = 0
function check(what, got, want) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    if (!ok) failed++
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : "  | got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
}
const at = (y, mo, d, h, mi) => new Date(y, mo - 1, d, h, mi || 0).getTime()
const text = (ms) => { const d = new Date(ms); return d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0") + " " + String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0") }
// 2026-12-03 is a Thursday; 2026-12-05 Saturday, 2026-12-06 Sunday.
check("span: whole hours and quarter hours", [Night.span("22-7"), Night.span("21:30-06:45"), Night.span("off"), Night.span("7-7"), Night.span("24-7")], [[1320, 420], [1290, 405], null, null, null])
const n217 = Night.span("21-7")
check("21-7, Thursday 22:00: night, ends Friday 07:00", [Night.isNight(at(2026, 12, 3, 22), n217, false), text(Night.nextEnd(at(2026, 12, 3, 22), n217, false))], [true, "2026-12-04 07:00"])
check("21-7, Thursday 20:59: no night; the next end is Friday 07:00", [Night.isNight(at(2026, 12, 3, 20, 59), n217, false), text(Night.nextEnd(at(2026, 12, 3, 20, 59), n217, false))], [false, "2026-12-04 07:00"])
check("21-7, weekend longer, Saturday 07:30: still night, ends 08:00", [Night.isNight(at(2026, 12, 5, 7, 30), n217, true), text(Night.nextEnd(at(2026, 12, 5, 7, 30), n217, true))], [true, "2026-12-05 08:00"])
check("21-7, weekend longer, Friday 07:30: day (a Friday morning is no weekend)", Night.isNight(at(2026, 12, 4, 7, 30), n217, true), false)
const late = Night.span("22:00-23:30")
check("22:00-23:30, weekend longer, Sunday 22:15: ends Monday 00:30, not Monday 23:30", text(Night.nextEnd(at(2026, 12, 6, 22, 15), late, true)), "2026-12-07 00:30")
check("22:00-23:30, weekend longer, Monday 00:15: still the Sunday night", Night.isNight(at(2026, 12, 7, 0, 15), late, true), true)
check("22:00-23:30, weekend longer, Monday 23:45: day (it ends at 23:30 on Mondays)", Night.isNight(at(2026, 12, 7, 23, 45), late, true), false)
const q = Night.span("21:30-06:45")
check("21:30-06:45: 21:29 day, 21:30 night, 06:44 night, 06:45 day",
      [Night.isNight(at(2026, 12, 3, 21, 29), q, false), Night.isNight(at(2026, 12, 3, 21, 30), q, false), Night.isNight(at(2026, 12, 4, 6, 44), q, false), Night.isNight(at(2026, 12, 4, 6, 45), q, false)],
      [false, true, true, false])
const early = Night.span("1-6")
check("1-6 (within one day): 00:30 day, 03:00 night, ends 06:00", [Night.isNight(at(2026, 12, 3, 0, 30), early, false), Night.isNight(at(2026, 12, 3, 3), early, false), text(Night.nextEnd(at(2026, 12, 3, 3), early, false))], [false, true, "2026-12-03 06:00"])
check("no night hours: no night; the next end is 07:00", [Night.isNight(at(2026, 12, 3, 23), null, false), text(Night.nextEnd(at(2026, 12, 3, 23), null, false)), text(Night.nextEnd(at(2026, 12, 3, 6), null, false))], [false, "2026-12-04 07:00", "2026-12-03 07:00"])
const n227 = Night.span("22-7")
check("22-7 across the change to summer time (2026-03-29): ends 07:00 on the clock, 7 h later", [text(Night.nextEnd(at(2026, 3, 28, 23), n227, false)), (Night.nextEnd(at(2026, 3, 28, 23), n227, false) - at(2026, 3, 28, 23)) / 3600000], ["2026-03-29 07:00", 7])
check("22-7 across the change back (2026-10-25): ends 07:00 on the clock", [text(Night.nextEnd(at(2026, 10, 24, 23), n227, false)), (Night.nextEnd(at(2026, 10, 24, 23), n227, false) - at(2026, 10, 24, 23)) / 3600000], ["2026-10-25 07:00", 9])
const long = Night.span("0:30-0")
check("0:30-0:00, weekend longer, Saturday 00:45: the nights overlap to one; it ends Monday 00:00, where the dark ends",
      [text(Night.nextEnd(at(2026, 12, 5, 0, 45), long, true)), Night.isNight(at(2026, 12, 6, 23, 59), long, true), Night.isNight(at(2026, 12, 7, 0, 0), long, true)],
      ["2026-12-07 00:00", true, false])
check("0:30-0:00 on a weekday: each night on its own, ending at midnight", text(Night.nextEnd(at(2026, 12, 2, 12), long, false)), "2026-12-03 00:00")
process.exit(failed ? 1 : 0)
