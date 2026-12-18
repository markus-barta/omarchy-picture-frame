// SPDX-License-Identifier: AGPL-3.0-only
// IIO has no generic calibration-valid flag. Prefer lux unless its integer
// quantum reaches 5% (<= 20 lx). Once coarse lux was seen, only fractional
// lux proves finer resolution while raw exists. This is not a calibration flag.
function number(text) {
    if (text === undefined || text === null || String(text).trim() === "")
        return NaN
    const value = Number(text)
    return isFinite(value) && value >= 0 ? value : NaN
}

// IIO normally reports seconds; older drivers report milliseconds. Use a
// fixed 100 ms / gain 1 reference, including over restarts. calibscale is
// the channel gain on drivers exposing it alongside both_raw.
function exposure(text) {
    const value = number(text)
    return value > 1 ? value / 1000 : value
}

function clipLevel(time, name) {
    // tsl2583/ct821: 1024 counts per 2.7 ms cycle, capped by 16 bits.
    // Other IIO drivers need not share this integration-time limit.
    return /^(ct821|tsl258[13])$/.test(String(name).trim())
        ? Math.min(65535, 1024 * time / 0.0027) : 65535
}

function sample(reading, previous, backlight) {
    const lux = number(reading.lux), both = number(reading.both)
    const time = reading.time === "" ? 0.1 : exposure(reading.time)
    const gain = reading.gain === "" ? 1 : number(reading.gain)
    const rawGood = isFinite(both) && time > 0 && gain > 0
    if (rawGood && !isFinite(0.1 / time / gain))
        return null
    const clip = clipLevel(time, reading.name)
    const saturated = rawGood && (both >= clip || lux >= 65535)
    const luxGood = isFinite(lux) && lux < 65535 && !saturated
    if (!rawGood && !luxGood)
        return null
    // Fine-resolution drivers may omit decimal zeroes at a whole lux.
    const fineLux = (previous && previous.fineLux) || (luxGood && lux !== Math.floor(lux))
    const coarseLux = !fineLux && ((previous && previous.coarseLux) || (luxGood && lux <= 20))
    const coarse = luxGood && coarseLux
    if (!rawGood && isFinite(both) && coarse && previous && previous.mode === "raw")
        return null
    const mode = rawGood && (!luxGood || coarse) ? "raw" : "lux"
    // Clipping is bright, never a wrap to dark. Lux overflow starts early.
    // While clipped, a longer exposure must not make the light fall.
    let raw = rawGood ? (saturated ? clip : Math.min(clip, both)) * 0.1 / time / gain : -1
    if (saturated && previous && previous.raw >= 0)
        raw = Math.max(raw, previous.raw)
    if (!isFinite(raw))
        return null
    // A conservative allowance for light leaking from the screen: 64 counts
    // at the reference exposure and full physical backlight, not the rail's
    // veiled photo brightness. No learning from a possibly bright room.
    const floor = 64 * Math.max(0, Math.min(1, backlight))
    const value = mode === "raw" ? Math.max(0, raw - floor) : lux
    return { mode: mode, value: value, lux: luxGood ? lux : -1,
             raw: raw, rawValue: rawGood ? Math.max(0, raw - floor) : -1,
             clipValue: rawGood ? Math.max(1, clip * 0.1 / time / gain - floor) : -1,
             time: reading.time, gain: reading.gain, name: reading.name,
             fineLux: fineLux, coarseLux: coarseLux, saturated: saturated }
}

// One short dropout may not let a shaded sensor replace the brighter one.
// A held sample keeps its original timestamp, so repeated failures expire.
function hold(sample, previous, now) {
    if (sample !== null)
        return Object.assign({}, sample, { at: now })
    return previous && now >= previous.at && now - previous.at <= 2500 ? previous : null
}

function combine(samples) {
    const good = samples.filter((one) => one !== null)
    // Never compare relative counts to lux. If any sensor needs raw, use
    // the raw-capable sensors together; otherwise use the brightest lux.
    const mode = good.some((one) => one.mode === "raw") ? "raw" : "lux"
    const raws = good.filter((one) => one.rawValue >= 0)
    const raw = raws.reduce((best, one) => !best || one.rawValue > best.rawValue ? one : best, null)
    const luxes = good.filter((one) => one.lux >= 0)
    const lux = luxes.length ? Math.max.apply(null, luxes.map((one) => one.lux)) : -1
    return { mode: mode, value: mode === "raw" ? (raw ? raw.rawValue : -1) : lux,
             raw: raw ? raw.rawValue : -1, lux: lux, clip: raw ? raw.clipValue : 65535 }
}

function level(value, mode, clip) {
    return value < 0 ? 0 : Math.max(0, Math.min(1, mode === "raw"
        ? value / (clip > 0 ? clip : 65535) : Math.log(1 + value) / Math.log(10001)))
}

if (typeof module !== "undefined")
    module.exports = { number: number, exposure: exposure, sample: sample, combine: combine,
        level: level, hold: hold, clipLevel: clipLevel }
