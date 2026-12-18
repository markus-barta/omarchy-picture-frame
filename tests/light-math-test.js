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
        in_illuminance_calibscale: gain }))
        fs.writeFileSync(path.join(dir, file), String(value))
    const read = (file) => fs.readFileSync(path.join(dir, file), "utf8")
    return { lux: read("in_illuminance_input"), both: read("in_illuminance_both_raw"),
        time: read("in_illuminance_integration_time"), gain: read("in_illuminance_calibscale") }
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
check("resolution mode has hysteresis", Light.sample(sensor(0, 30, 19000), room, 1).mode === "raw"
    && Light.sample(sensor(0, 30, 19000), calibrated, 1).mode === "lux")
check("a mixed-resolution pair uses both raw channels without mixing units",
    Light.combine([covered, calibrated]).value === room.value)
const doubled = Light.sample(sensor(0, 10, 38000, "0.2"), room, 1)
check("doubled integration time leaves relative light unchanged", near(doubled.value, room.value))
check("legacy milliseconds are normalised like seconds", near(Light.sample(sensor(0, 10, 38000, "200"), room, 1).value, room.value))
check("changed channel gain leaves relative light unchanged", near(Light.sample(sensor(0, 10, 38000, "0.1", "2"), room, 1).value, room.value))
check("missing optional exposure attributes still allow raw", Light.sample(sensor(0, 10, 19000, "", ""), null, 1).value === room.value)
check("invalid exposure does not turn raw-mode light into coarse lux", Light.sample(sensor(0, 10, 19000, "0"), room, 1) === null)
const sat = Light.sample(sensor(0, 10, 65535), room, 1)
check("16-bit saturation is bright and finite", sat.saturated && sat.value > room.value && isFinite(sat.value))
check("saturated exposure change cannot cause a dark step", Light.sample(sensor(0, 10, 65535, "0.2"), sat, 1).value === sat.value)
check("out of range raw counts clamp rather than wrap", Light.sample(sensor(0, 10, 99999), null, 1).value === sat.value)
check("zero is valid darkness", Light.sample(sensor(0, 0, 0), room, 1).value === 0)
check("invalid readings never propagate NaN or Infinity", Light.sample(sensor(0, "NaN", "Infinity"), room, 1) === null
    && Light.combine([null, null]).value === -1 && isNaN(Light.number("10garbage"))
    && Light.sample(sensor(0, 10, 19000, "1e-320"), room, 1) === null)
check("screen leakage alone stays dark across the physical backlight range", [0.55, 0.7, 1].every((backlight) =>
    Light.sample(sensor(0, 0, 64 * backlight), room, backlight).value === 0))
check("relative meter is finite, bounded, and logarithmic", Light.level(0, "raw") === 0
    && Light.level(65535, "raw") === 1 && Light.level(1000, "raw") > 0.5)

const qml = fs.readFileSync(path.join(app, "Main.qml"), "utf8")
// Extract the shipped JS bodies, not another implementation of the control.
function body(name) {
    const match = new RegExp("    function " + name + "\\([^)]*\\) \\{[\\s\\S]*?\\n    \\}").exec(qml)
    if (!match) throw new Error("missing function " + name)
    return match[0]
}
const active = /readonly property bool autoActive: ([\s\S]*?)\n    property bool autoOn/.exec(qml)[1]
const c = vm.createContext({ Date: { now: () => 100000 }, Math, isNaN,
    lightValue: room.value, lightMode: "raw", lightReadAt: 100000, lightSweeps: 2, autoFreshAfter: 1,
    autoLog: NaN, autoTarget: -1, autoMoving: false, autoGlided: false, autoStep: 0.25,
    brightnessAt: 0.7, brightnessKnown: true, brightnessMax: 2047, floorAt: 0.55,
    lightSensors: [0, 4], nightNow: false, nightDark: false, batteryCritical: false, railHeld: false,
    prefs: { brightnessAuto: true, brightnessPace: 2, autoRefLux: 100, autoRefMode: "lux",
        autoDay: 0.7, autoNeeded: false, autoLast: 0.7, nightBlackAt: -1 },
    setBrightness(value) { c.brightnessAt = value }, applyBrightness() {} })
vm.runInContext(body("autoTick"), c)
const tick = (n = 1) => { for (let i = 0; i < n; i++) vm.runInContext("autoTick()", c) }
const allowed = () => vm.runInContext(active, c)
tick()
check("legacy lux anchor rebases into raw units without an output jump", c.prefs.autoRefMode === "raw"
    && c.prefs.autoRefLux === room.value && c.brightnessAt === 0.7)
c.lightValue = 4700
const steps = []
for (let i = 0; i < 160; i++) { tick(); steps.push(c.brightnessAt) }
check("raw cover glides down with existing pace and capped steps", c.brightnessAt > 0.33 && c.brightnessAt < 0.37
    && steps.every((value, i) => value <= (i ? steps[i - 1] : 0.7) && (i ? steps[i - 1] : 0.7) - value <= 0.0750001))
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
c.lightMode = "lux"; c.lightValue = 100; tick()
check("a switch back to usable lux has no jump", c.brightnessAt === reached && c.prefs.autoRefMode === "lux")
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
check("auto availability disappears without a reading", !vm.runInContext('remoteHas("brightness_auto")', c)
    && !vm.runInContext('takeSetting("brightness_auto", false)', c))
c.lightValue = 100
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
