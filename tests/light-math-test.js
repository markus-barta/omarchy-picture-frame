// SPDX-License-Identifier: AGPL-3.0-only
// Actual light math and QML controller, with fake sysfs and a deterministic
// clock. QML binding/timer and worker integration are covered offscreen.
const fs = require("fs"), path = require("path"), os = require("os"), vm = require("vm")
const app = path.resolve(process.argv[2] || path.join(__dirname, "../tablet"))
const Light = require(path.join(app, "light.js"))
const root = fs.mkdtempSync(path.join(os.tmpdir(), "frame-light-"))
let failed = 0
function check(name, ok) {
    console.log((ok ? "ok   " : "FAIL ") + name)
    if (!ok) failed++
}
const near = (a, b, delta = 1e-8) => Math.abs(a - b) < delta
function sensor(n, lux, both, time = "0.1", gain = "1") {
    const dir = path.join(root, "iio:device" + n)
    fs.mkdirSync(dir, { recursive: true })
    for (const [file, value] of Object.entries({ in_illuminance_input: lux,
        in_illuminance_both_raw: both, in_illuminance_integration_time: time,
        in_illuminance_calibscale: gain, name: "ct821" }))
        fs.writeFileSync(path.join(dir, file), String(value))
    const read = (file) => fs.readFileSync(path.join(dir, file), "utf8")
    return { lux: read("in_illuminance_input"), both: read("in_illuminance_both_raw"),
        time: read("in_illuminance_integration_time"), gain: read("in_illuminance_calibscale"), name: read("name") }
}
const room = Light.sample(sensor(0, 10, 19000), null, 1)
check("coarse integer lux with raw selects relative light", room.mode === "raw" && room.value === 18936)
const covered = Light.sample(sensor(4, 3, 5000), null, 1)
check("brighter raw sensor wins when one is shaded", Light.combine([covered, room]).value === room.value)
check("raw is smooth even while lux does not move", Light.sample(sensor(0, 10, 19057), room, 1).value - room.value === 57)
const calibrated = Light.sample(sensor(0, "10.25", 19000), room, 1)
check("fractional usable lux takes the calibrated path", calibrated.mode === "lux" && calibrated.value === 10.25)
check("fine lux remains lux at an exact integer crossing", Light.sample(sensor(0, 10, 19000), calibrated, 1).mode === "lux")
check("well resolved integer lux stays lux", Light.sample(sensor(0, 100, 19000), null, 1).mode === "lux")
check("coarse sensor stays raw above 40 lx", Light.sample(sensor(0, 100, 19000), room, 1).mode === "raw")
check("resolution mode has hysteresis", Light.sample(sensor(0, 30, 19000), room, 1).mode === "raw"
    && Light.sample(sensor(0, 30, 19000), calibrated, 1).mode === "lux")
check("a mixed-resolution pair uses both raw channels without mixing units",
    Light.combine([covered, calibrated]).value === room.value)
const doubled = Light.sample(sensor(0, 10, 38000, "0.2"), room, 1)
check("doubled integration time leaves relative light unchanged", near(doubled.value, room.value))
check("legacy milliseconds are normalised like seconds", near(Light.sample(sensor(0, 10, 38000, "200"), room, 1).value, room.value))
check("changed channel gain leaves relative light unchanged", near(Light.sample(sensor(0, 10, 9500, "0.1", "0.5"), room, 1).value, room.value))
check("missing optional exposure attributes still allow raw", Light.sample(sensor(0, 10, 19000, "", ""), null, 1).value === room.value)
check("invalid exposure does not turn raw-mode light into coarse lux", Light.sample(sensor(0, 10, 19000, "0"), room, 1) === null)
const sat = Light.sample(sensor(0, 65535, 34000), room, 1)
check("lux overflow at 34000 counts stays raw and clips bright", sat.mode === "raw" && sat.lux === -1 && sat.saturated && sat.value > 37000 && isFinite(sat.value))
check("saturated exposure change cannot cause a dark step", Light.sample(sensor(0, 65535, 65000, "0.4"), sat, 1).value === sat.value)
check("raw clipping invalidates fractional lux", Light.sample(sensor(0, 100.25, 38000), calibrated, 1).mode === "raw")
check("unknown drivers keep their 16-bit range", Light.clipLevel(0.1, "other") === 65535)
check("exposure determines ct821 clipping", near(Light.clipLevel(0.1, "ct821"), 1024 * 0.1 / 0.0027))
check("out of range raw counts clamp rather than wrap", Light.sample(sensor(0, 10, 99999), null, 1).value === sat.value)
check("zero is valid darkness", Light.sample(sensor(0, 0, 0), room, 1).value === 0)
check("invalid readings never propagate NaN or Infinity", Light.sample(sensor(0, "NaN", "Infinity"), room, 1) === null
    && Light.combine([null, null]).value === -1 && isNaN(Light.number("10garbage"))
    && Light.sample(sensor(0, 10, 19000, "1e-320"), room, 1) === null)
check("screen leakage alone stays dark across the physical backlight range", [0.55, 0.7, 1].every((backlight) =>
    Light.sample(sensor(0, 0, 64 * backlight), room, backlight).value === 0))
check("relative meter reaches full at the real clip level", Light.level(0, "raw", sat.clipValue) === 0
    && Light.level(sat.value, "raw", sat.clipValue) === 1)
check("covering sensors gives a clear meter drop", Light.level(room.value, "raw", room.clipValue) > 0.49
    && Light.level(covered.value, "raw", covered.clipValue) < 0.14)
const held = Light.hold(room, null, 1000)
check("one dropped bright sample holds its value", Light.combine([Light.hold(null, held, 2500), covered]).value === room.value)
check("repeated dropouts expire rather than renew", Light.hold(null, held, 3501) === null
    && Light.hold(null, held, 999) === null)

const qml = fs.readFileSync(path.join(app, "Main.qml"), "utf8")
// Extract the shipped JS bodies, not another implementation of the control.
function body(name) {
    const match = new RegExp("    function " + name + "\\([^)]*\\) \\{[\\s\\S]*?\\n    \\}").exec(qml)
    if (!match) throw new Error("missing function " + name)
    return match[0]
}
const active = /readonly property bool autoActive: ([\s\S]*?)\n    property bool autoOn/.exec(qml)[1]
// Exercise the shipped sequential reader and its exposure consistency guard.
let now = 1000, unstable = false, timeReads = 0
const reads = vm.createContext({ Light, Date: { now: () => now }, Math,
    lightRead: 1, lightSweeps: 0, lightSamples: {}, lightPair: { raw: -1, lux: -1 },
    nightDark: false, batteryCritical: false, floorAt: .55, brightnessAt: 1,
    noteReading() {},
    readSlow(file, then) {
        if (!file.startsWith(root + path.sep))
            throw new Error("sensor read outside the fake tree: " + file)
        const name = path.basename(file)
        if (unstable && name === "in_illuminance_integration_time" && ++timeReads === 2)
            return then("0.2")
        let text = ""
        try { text = fs.readFileSync(file, "utf8") }
        catch (error) {
            if (error.code !== "ENOENT") throw error
        }
        then(text)
    }
})
vm.runInContext(body("readLightFiles") + "\n" + body("readLux"), reads)
sensor(0, 10, 19000); sensor(4, 3, 5000)
const sensors = [0, 4].map((n) => ({ dir: path.join(root, "iio:device" + n) }))
reads.sensors = sensors
vm.runInContext("readLux(sensors, 0, [], 1)", reads)
check("shipped reader pairs both units and reads the sensor's clip range", reads.lightValue === room.value
    && reads.lightPair.raw === room.value && reads.lightPair.lux === 10 && reads.lightClip === room.clipValue)
unstable = true; timeReads = 0; now = 2500
vm.runInContext("readLux(sensors, 0, [], 1)", reads)
check("exposure change mid-read holds the brighter sensor for a short dropout", reads.lightValue === room.value)
timeReads = 0; now = 3501
vm.runInContext("readLux(sensors, 0, [], 1)", reads)
check("shipped reader expires a failed sensor and uses the remaining one", reads.lightValue === covered.value)
unstable = false; sensor(0, 65535, 34000); sensor(4, 65535, 34000); now = 4000
vm.runInContext("readLux(sensors, 0, [], 1)", reads)
check("overflow sweeps retain the latest complete same-sweep conversion pair", reads.lightMode === "raw"
    && reads.lightValue === sat.value && reads.lightPair.raw === covered.value && reads.lightPair.lux === 3)

// Discovery and the history's live reader must use the same fake base,
// including a third sensor arriving while two others already answer.
Object.assign(reads, { lightBase: root, lightLooking: false, lightSearch: 0,
    lightSamples: {}, lightOpening: 1, lightLive: {}, lightAsking: {} })
vm.runInContext(["searchLight", "findLight", "readLightLive"].map(body).join("\n"), reads)
sensor(0, 3, 5552); sensor(4, 2, 1200)
vm.runInContext("searchLight()", reads)
check("shipped discovery confines both sensors to the fake base", reads.lightSensors.length === 2
    && reads.lightSensors.every((one) => one.dir.startsWith(root + path.sep)))
sensor(2, 50, 20000)
vm.runInContext("searchLight()", reads)
check("shipped rediscovery finds a later brighter fake sensor", reads.lightSensors.length === 3
    && reads.lightValue === 19936)
vm.runInContext("readLightLive()", reads)
check("history live reads use all three fake sensor folders", Object.keys(reads.lightLive).length === 3
    && reads.lightLive[path.join(root, "iio:device2")].both === 20000
    && Object.keys(reads.lightAsking).length === 0)

for (const version of ["261209125245.0.0", "261218095812.0.0"]) {
    const text = fs.readFileSync(path.join(__dirname, "fixtures/auto-settings-" + version + ".conf"), "utf8")
    const stored = Object.fromEntries(text.split("\n").filter((line) => /^[a-zA-Z]\w*=/.test(line))
        .map((line) => { const at = line.indexOf("="); return [line.slice(0, at), JSON.parse(line.slice(at + 1))] }))
    const context = vm.createContext({ prefs: Object.assign({ autoRefRaw: -1, autoRefMode: "lux" }, stored) })
    vm.runInContext(body("migrateLightAnchor") + "\nmigrateLightAnchor()", context)
    const migrated = version === "261218095812.0.0", prefs = context.prefs
    check(version + " anchor migrates without touching unrelated saved keys",
        Object.keys(stored).every((key) => key === "autoRefLux" && migrated || prefs[key] === stored[key])
        && prefs.autoRefRaw === (migrated ? stored.autoRefLux : -1)
        && prefs.autoRefLux === (migrated ? -1 : stored.autoRefLux))
    const once = JSON.stringify(prefs)
    vm.runInContext("migrateLightAnchor()", context)
    check(version + " migration is idempotent and rollback never reads raw as lux", JSON.stringify(prefs) === once
        && (prefs.autoRefLux === -1 || prefs.autoRefLux === 10))
}
check("Qt Settings refreshes its loaded snapshot before anchor migration",
    body("afterLoad").indexOf("prefs.starts += 1") < body("afterLoad").indexOf("migrateLightAnchor()"))
const c = vm.createContext({ prefsLoaded: true, lightPair: Light.combine([room]), lightFound: true, Date: { now: () => 100000 }, Math, isNaN,
    lightValue: room.value, lightMode: "raw", lightReadAt: 100000, lightSweeps: 2, autoFreshAfter: 1,
    autoLog: NaN, autoTarget: -1, autoMoving: false, autoGlided: false, autoStep: 0.25,
    brightnessAt: 0.716, brightnessKnown: true, brightnessMax: 2047, floorAt: 0.55,
    lightSensors: [0, 4], nightNow: false, nightDark: false, batteryCritical: false, railHeld: false,
    prefs: { brightnessAuto: true, brightnessPace: 2, autoRefLux: 10, autoRefRaw: -1, autoRefMode: "lux",
        autoDay: 0.716, autoNeeded: false, autoLast: 0.716, nightBlackAt: -1 },
    setBrightness(value) { c.brightnessAt = value }, applyBrightness() {} })
vm.runInContext(body("autoTick"), c)
const tick = (n = 1) => { for (let i = 0; i < n; i++) vm.runInContext("autoTick()", c) }
const allowed = () => vm.runInContext(active, c)
tick()
check("legacy lux anchor converts to separate raw units without changing the wish", c.prefs.autoRefMode === "raw"
    && near(c.prefs.autoRefRaw, room.value) && c.prefs.autoRefLux === 10 && c.brightnessAt === 0.716)
c.lightValue = 4700
const steps = []
for (let i = 0; i < 160; i++) { tick(); steps.push(c.brightnessAt) }
check("raw cover glides down with existing pace and capped steps", c.brightnessAt > 0.33 && c.brightnessAt < 0.37
    && steps.every((value, i) => value <= (i ? steps[i - 1] : 0.716) && (i ? steps[i - 1] : 0.716) - value <= 0.0750001))
const settled = c.brightnessAt
c.lightValue *= 1.003; tick(80)
check("measured 0.3 percent raw noise stays inside hysteresis", Math.abs(c.brightnessAt - settled) < 0.006)
c.lightValue = 0; tick(300)
check("darkness respects the existing automatic minimum", near(c.brightnessAt, 0.12))
const low = c.brightnessAt
c.lightValue = sat.value; c.lightReadAt = 80000; tick(100)
check("stale readings cannot drive the backlight", c.brightnessAt === low)
c.lightReadAt = 100000; tick(200)
check("saturation glides to the top without exceeding the rail", c.brightnessAt <= 1 && c.brightnessAt > 0.99)
const reached = c.brightnessAt
c.lightPair = { raw: sat.value, lux: 100.25 }; c.lightMode = "lux"; c.lightValue = 100.25; tick()
check("a switch back to usable lux has no jump", Math.abs(c.brightnessAt - reached) < 0.006 && c.prefs.autoRefMode === "lux" && c.prefs.autoDay === 0.716)
c.lightMode = "raw"; c.lightValue = sat.value; tick()
check("unit round trip preserves both the wish and raw anchor", c.prefs.autoDay === 0.716 && near(c.prefs.autoRefRaw, room.value))
c.lightValue = room.value; tick(300)
check("returning to room light restores the original wish", Math.abs(c.brightnessAt - 0.716) < 0.006)
const beforeGap = c.brightnessAt
c.lightMode = "lux"; c.lightValue = 100.25; c.lightPair = { raw: -1, lux: 100.25 }; tick()
check("a missing conversion pair holds output without changing the wish or mode", c.brightnessAt === beforeGap
    && c.prefs.autoDay === 0.716 && c.prefs.autoRefMode === "raw")
c.prefs.autoNeeded = true; c.prefs.autoDay = .4; c.lightPair = { raw: room.value, lux: 100.25 }; tick()
check("a pending hand wish anchors in the new units and leaves the raw key separate", c.prefs.autoDay === .4
    && c.prefs.autoRefLux === 100.25 && near(c.prefs.autoRefRaw, room.value) && c.brightnessAt === .4)
check("automatic daytime control is available", allowed())
for (const [name, value] of [["nightNow", true], ["nightDark", true], ["batteryCritical", true], ["railHeld", true]]) {
    c[name] = value
    check(name + " retains priority over auto", !allowed())
    c[name] = false
}
c.prefs.brightnessAuto = false
check("manual mode retains priority over auto", !allowed())

vm.runInContext(["autoWish", "setBrightnessAuto", "remoteHas", "fitsChoice", "takeSetting", "writeBrightness"].map(body).join("\n"), c)
c.remoteChoices = { brightness_auto: [false, true] }
check("remote auto setting uses the existing boolean choice", vm.runInContext('takeSetting("brightness_auto", true)', c)
    && c.prefs.brightnessAuto && c.prefs.autoNeeded && c.prefs.autoDay === c.brightnessAt)
check("remote auto setting rejects non-boolean values", !vm.runInContext('takeSetting("brightness_auto", "true")', c))
c.lightValue = -1
check("auto availability survives a failed sweep", vm.runInContext('remoteHas("brightness_auto")', c)
    && vm.runInContext('takeSetting("brightness_auto", false)', c))
c.lightSensors = [];
check("auto remains advertised after sensor rediscovery fails", vm.runInContext('remoteHas("brightness_auto")', c))
c.lightFound = false
check("auto is unavailable before any sensor is found", !vm.runInContext('remoteHas("brightness_auto")', c))
c.lightValue = 100
c.brightnessAt = 1
c.backlightDir = "/fake/backlight"
c.brightnessRaw = 2047
c.XMLHttpRequest = function() { this.open = () => {}; this.send = (text) => { c.written = Number(text) } }
c.batteryCritical = true
const wish = c.prefs.autoDay
vm.runInContext("writeBrightness()", c)
check("Bitte laden still caps output at a twelfth and keeps the wish", c.written === 170
    && c.prefs.lowBatteryAt === c.brightnessAt && c.prefs.autoDay === wish)
c.written = -1; c.nightDark = true
vm.runInContext("writeBrightness()", c)
check("dark night prevents brightness writes even on a critical battery", c.written === -1)
c.nightDark = false; c.batteryCritical = false
vm.runInContext("writeBrightness()", c)
check("charging restores the requested output", c.written === 2047 && c.prefs.lowBatteryAt === -1)
process.exit(failed ? 1 : 0)
