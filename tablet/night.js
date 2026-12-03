// SPDX-License-Identifier: AGPL-3.0-only
// The night hours as dates: plain functions of the time, so that they can be
// checked on their own (tests/night-math-test.js). Main.qml imports this file.
//
// A night is kept as [from, to] in minutes of the day ("22-7" is [1320, 420];
// "21:30-06:45" is [1290, 405]). It begins on a day at "from" and ends at
// "to", on the same day when "to" comes later, else on the next. When the
// weekend is longer, a night that ends on a Saturday or Sunday morning ends an
// hour later, also when that hour carries it past midnight. Dates are built
// from the calendar day and the minutes, so the hours of a day that changes to
// or from summer time stay the hours on the clock.

// "22-7" (whole hours) or "21:30-06:45": [from, to] in minutes; null for anything else.
function span(text) {
    const parts = /^(\d{1,2})(?::(\d{2}))?-(\d{1,2})(?::(\d{2}))?$/.exec(String(text))
    if (!parts)
        return null
    const fromHour = parseInt(parts[1]), toHour = parseInt(parts[3])
    const fromMinute = parts[2] ? parseInt(parts[2]) : 0, toMinute = parts[4] ? parseInt(parts[4]) : 0
    if (fromHour > 23 || toHour > 23 || fromMinute > 59 || toMinute > 59)
        return null
    const from = fromHour * 60 + fromMinute, to = toHour * 60 + toMinute
    return from === to ? null : [from, to]
}

// The night that begins on the given calendar day, as [start, end] in ms.
function interval(year, month, day, night, longer) {
    const start = new Date(year, month, day, 0, night[0])
    const endDay = night[1] > night[0] ? day : day + 1
    let end = new Date(year, month, endDay, 0, night[1])
    const weekday = end.getDay()
    if (longer && (weekday === 6 || weekday === 0))
        end = new Date(end.getFullYear(), end.getMonth(), end.getDate(), 0, night[1] + 60)
    return [start.getTime(), end.getTime()]
}

// Whether the time (ms) lies in a night: the one begun the day before, or that day's.
function isNight(now, night, longer) {
    if (!night)
        return false
    const date = new Date(now)
    for (const back of [-1, 0]) {
        const night_ = interval(date.getFullYear(), date.getMonth(), date.getDate() + back, night, longer)
        if (night_[0] <= now && now < night_[1])
            return true
    }
    return false
}

// When the next night ends after the time (ms): the night going on, or the
// next one; 7 o'clock the next morning when there are no night hours. Nights
// that overlap or touch (very long night hours with the weekend's extra hour)
// count as one: the end is where the dark really ends.
function nextEnd(now, night, longer) {
    const date = new Date(now)
    if (!night) {
        for (let ahead = 0; ahead < 3; ahead++) {
            const seven = new Date(date.getFullYear(), date.getMonth(), date.getDate() + ahead, 7, 0).getTime()
            if (seven > now)
                return seven
        }
    }
    const nights = []
    for (let ahead = -1; ahead <= 8; ahead++)
        nights.push(interval(date.getFullYear(), date.getMonth(), date.getDate() + ahead, night, longer))
    nights.sort((a, b) => a[0] - b[0])
    let end = nights[0][1]
    for (const next of nights.slice(1)) {
        if (next[0] <= end) {
            end = Math.max(end, next[1])
            continue
        }
        if (end > now)
            return end
        end = next[1]
    }
    return end
}

if (typeof module !== "undefined")
    module.exports = { span: span, interval: interval, isNight: isNight, nextEnd: nextEnd }
