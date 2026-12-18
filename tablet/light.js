// SPDX-License-Identifier: AGPL-3.0-only
// IIO has no generic calibration-valid flag. Prefer lux unless its integer
// quantum reaches 5% (<= 20 lx); raw mode stays until > 40 lx or fractional
// lux demonstrates finer resolution. This detects resolution, not calibration.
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

function sample(reading, previous, backlight) {
    const lux = number(reading.lux), both = number(reading.both)
    const time = reading.time === "" ? 0.1 : exposure(reading.time)
    const gain = reading.gain === "" ? 1 : number(reading.gain)
    const rawGood = isFinite(both) && time > 0 && gain > 0
    const luxGood = isFinite(lux)
    if (!rawGood && !luxGood)
        return null
    const wasRaw = previous && previous.mode === "raw"
    // Fine-resolution drivers may omit decimal zeroes at a whole lux.
    const fineLux = (previous && previous.fineLux) || (luxGood && lux !== Math.floor(lux))
    const coarse = luxGood && !fineLux && lux <= (wasRaw ? 40 : 20)
    if (wasRaw && !rawGood && (!luxGood || coarse))
        return null
    const mode = rawGood && (!luxGood || coarse) ? "raw" : "lux"
    // Both channels are 16-bit. Clipping is bright, never a wrap to dark.
    // While clipped, a longer exposure must not make the light fall.
    const saturated = rawGood && both >= 65535
    let raw = rawGood ? Math.min(65535, both) * 0.1 / time / gain : -1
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
             time: reading.time, gain: reading.gain, fineLux: fineLux, saturated: saturated }
}

function combine(samples) {
    const good = samples.filter((one) => one !== null)
    // Never compare relative counts to lux. If any sensor needs raw, use
    // the raw-capable sensors together; otherwise use the brightest lux.
    const mode = good.some((one) => one.mode === "raw") ? "raw" : "lux"
    const values = mode === "raw" ? good.filter((one) => one.rawValue >= 0).map((one) => one.rawValue)
        : good.map((one) => one.value)
    return { mode: mode, value: values.length ? Math.max.apply(null, values) : -1 }
}

function level(value, mode) {
    return value < 0 ? 0 : Math.max(0, Math.min(1,
        Math.log(1 + value) / Math.log(mode === "raw" ? 65536 : 10001)))
}

if (typeof module !== "undefined")
    module.exports = { number: number, exposure: exposure, sample: sample, combine: combine, level: level }
