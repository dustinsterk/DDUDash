/*****************************************************************************
**  GTDash.qml  —  Bosch Motorsport DDU 10 Black & Blue Edition (SINGLE-FILE build)
**
**  Pixel-perfect Bosch Motorsport DDU 10 digital dash cluster with exact
**  black & electric blue color styling, 9000 RPM tachometer arc with cyan/yellow/red
**  staging (Yellow @ 8000 RPM, Red @ 8500 RPM, All LEDs lit @ 8750 RPM max),
**  tight left TEMPS section (IAT, Coolant, AFR) with numbers tucked close to bars,
**  right PEAKS section (Peak RPM, Max Speed, Peak IAT, Peak Lambda/AFR) spaced
**  well away from the rev sweep, vertically aligned Fuel & Speed pods.
**
**  Pure QtQuick 2.7 core (no QtGraphicalEffects / Controls) for full IC7 (Qt 5.12)
**  hardware compatibility. Single background Canvas for static chrome; declarative
**  GPU scene-graph nodes for all dynamic animated readouts.
**
**     Up                  open the settings menu
**     Left / Right        move between settings
**     Up / Down           change the selected value (hold to ramp, 250 RPM steps)
**     Down (Hold)         reset peak telemetry memory
**     EXIT row + Up       save to config path & close
**     Left / Right        with the menu closed on the DDU 10 layout: change page
*****************************************************************************/
import QtQuick 2.7
import FileIO 1.0

Item {
    id: root
    width: 800; height: 480

    // ---- data interface (real rpmtest field names, dot-notation) ----------
    property var d: (typeof rpmtest !== 'undefined') ? rpmtest : null
    property real rpm:       d ? d.rpmdata          : 0
    property real speed:     d ? d.speeddata        : 0      // km/h
    property real peakRpm:   0      // session high-water marks
    property real peakRpmMin:  1e9   // session low-water mark
    property real peakSpeed: 0      // km/h canonical -> reset on power cycle / hold-down
    property real peakSpeedMin: 1e9  // session min speed
    property real peakOilTemp:     -1e9   // session max, C canonical (IAT)
    property real peakOilTempMin:   1e9   // session min, C canonical (IAT)
    property real peakCoolant:     -1e9   // session max, C canonical
    property real peakOilPressMax: -1e9   // session max, PSI canonical
    property real peakOilPressMin:  1e9   // session min, PSI canonical
    property real peakAfrMax:      -1e9   // session max, AFR canonical
    property real peakAfrMin:       1e9   // session min, AFR canonical

    onSpeedChanged:     { if (speed > peakSpeed)   peakSpeed   = speed; if (speed < peakSpeedMin && speed > 0) peakSpeedMin = speed; }
    onOiltempChanged:   { if (oiltemp > peakOilTemp) peakOilTemp = oiltemp; if (oiltemp < peakOilTempMin) peakOilTempMin = oiltemp; }
    onWatertempChanged: if (watertemp > peakCoolant) peakCoolant = watertemp
    onAfrChanged:       { if (afr > peakAfrMax) peakAfrMax = afr;
                          if (afr < peakAfrMin) peakAfrMin = afr; }

    function resetPeaks() {
        peakRpm         = rpm;
        peakRpmMin      = rpm;
        peakSpeed       = speed;
        peakSpeedMin    = speed;
        peakOilTemp     = oiltemp;
        peakOilTempMin  = oiltemp;
        peakCoolant     = watertemp;
        peakOilPressMax = oilpress;
        peakOilPressMin = (rpm > 500) ? oilpress : 1e9;
        peakAfrMax      = afr;
        peakAfrMin      = afr;
    }

    property real watertemp: d ? d.watertempdata    : 0      // °C (native)
    property real fuelRaw:   d ? d.fueldata         : 0      // sender % (0..100)
    // FUEL HIGH = the sender reading for a full tank, so that reading shows 100%
    property real fuel:      Math.max(0, Math.min(100, fuelRaw * 100 / Math.max(1, fuelHigh)))
    property real odometer:  d ? (d.odometer0data    / 10) : 0   // km
    property real tripmeter: d ? (d.tripmileage0data / 10) : 0   // km (real so TRIP shows a decimal)
    property int  gearpos:   d ? d.geardata         : 0      // 0=N, 1..8=gears, 9=P, 10=R
    property int  inputs:    d ? d.inputsdata       : 0      // bitmask of telltales / buttons
    // turn-signal telltales mirror the flasher-relay bits (0x40 left / 0x80 right)
    // directly (no dash-side blink timer) so the arrows light/darken in sync with
    // the bulb -- refreshed each 40 ms by the input poll (evalEdges).
    property bool tLeftActive:  false
    property bool tRightActive: false

    property real oiltemp:   d ? d.oiltempdata      : 0      // °C (oil temp)
    property real oilpress:  d ? (d.oilpressuredata * 14.5038) : 0  // native BAR -> PSI
    property real oilPressShown: 0
    Behavior on oilPressShown { SmoothedAnimation { velocity: 60 } }
    onOilpressChanged: { oilPressShown = oilpress;
                         if (oilpress > peakOilPressMax) peakOilPressMax = oilpress;
                         if (rpm > 500 && oilpress < peakOilPressMin) peakOilPressMin = oilpress; }   // engine running only

    property real afr:       d ? (d.o2data * 14.7)  : 0      // native lambda -> AFR
    // BATTERY OFFSET corrects the IC7's voltage reading to match a meter at the battery;
    // it is applied here, so the readout and the HIGH/LOW warnings all use it
    property real batteryRaw: d ? d.batteryvoltagedata : 0    // volts, as reported
    property real battery:   batteryRaw > 0 ? batteryRaw + batteryOffset : 0
    property real batteryShown: 0

    // ---- TIRES (TPMS, IC7 firmware 6.03+) ------------------------------------
    //  The IC7 app provides a global "tpms" object from 6.03. Older firmware has no
    //  such object, so it is looked up the same safe way as rpmtest: tp is null there
    //  and every tire reading falls back to "--". Tire order 0 FL, 1 FR, 2 RL, 3 RR.
    //  pressures[] are kPa gauge (-1 = no value yet), temperatures[] are deg C.
    property var tp: (typeof tpms !== 'undefined') ? tpms : null
    readonly property bool tpmsAvail: tp !== null && tp !== undefined
    readonly property bool tpmsLive:  tpmsAvail && tp.source !== "off"
    property int tireShow:       2     // 0 = OFF, 1 = ON, 2 = AUTO (only when TPMS data exists)
    property int tirePressUnits: 0     // 0 = PSI, 1 = BAR
    property int tireTempUnits:  0     // 0 = deg C, 1 = deg F
    property int tireTempCold:  40     // deg C: tire shows blue (cold) below this
    property int tireTempHot:   90     // deg C: tire shows orange (hot) above this; green in between
    readonly property color tireColCold: accent        // follows the RED / GREEN / BLUE accent
    readonly property color tireColOk:   "#00e640"
    readonly property color tireColHot:  "#ff8800"
    function tireTempBand(i) {    // -1 cold, 0 in window, 1 hot
        var c = tireArr("temperatures", i, 0);
        return c < root.tireTempCold ? -1 : (c > root.tireTempHot ? 1 : 0);
    }
    function fmtTireTemp(c) {
        return Math.round(root.tireTempUnits === 1 ? (c * 9/5 + 32) : c) + (root.tireTempUnits === 1 ? " F" : " C");
    }
    readonly property bool showTires: tireShow === 1 || (tireShow === 2 && tpmsLive)
    function tireArr(name, i, def) {
        if (!root.tpmsAvail) return def;
        var a = root.tp[name];
        return (a && a.length > i && a[i] !== undefined) ? a[i] : def;
    }
    function tirePressText(i) {
        var kpa = tireArr("pressures", i, -1);
        if (!root.tpmsLive || kpa < 0) return "--";
        return root.tirePressUnits === 1 ? (kpa / 100).toFixed(2) : (kpa * 0.145038).toFixed(1);
    }
    function tireTempText(i) {
        if (!root.tpmsLive || tireArr("pressures", i, -1) < 0 || tireArr("statuses", i, 0) === 0) return "";
        var c = tireArr("temperatures", i, 0);
        return Math.round(root.tireTempUnits === 1 ? (c * 9/5 + 32) : c) + (root.tireTempUnits === 1 ? "\u00B0F" : "\u00B0C");
    }

    // =======================================================================
    //  SETTABLE CONFIG (37 variables, persisted to disk)
    // =======================================================================
    property int  rpmredline: 8750     // SHIFT RPM (calibrated 8750 max limit)
    property int  rpmmax:     9000     // RPM LIMIT (full scale 9000 RPM, integer 250 steps)
    property int  rpmDamp:    3        // RPM DAMPING (1..10)

    // Bosch DDU 10 Black & Blue default palette (0 / 180 / 255)
    property int  red:   0
    property int  green: 180
    property int  blue:  255

    property int  speedunits: 1        // 0 = km/h, 1 = mph
    property int  distunits:  2        // 0 = km, 1 = miles, 2 = AUTO (follow speed)
    property int  tempunits:  0        // 0 = °C, 1 = °F

    property real coolantHigh:   110   // °C
    property real coolantLow:    60    // °C
    property int  fuelHigh:      100   // sender % that reads as a full tank (100 = no scaling)
    property int  fuelLow:       15    // %
    property int  fuelDamp:      3
    property real oilTempHigh:   130   // °C
    property real oilTempLow:    40    // °C
    property int  oilTempUnits:  0     // 0 = °C, 1 = °F, 2 = OFF
    property real oilPressHigh:  90    // PSI
    property real oilPressLow:   15    // PSI
    property int  oilPressUnits: 0     // 0 = PSI, 1 = BAR, 2 = OFF
    property real batteryHigh:   14.8
    property real batteryLow:    11.8
    property real batteryOffset: 0.0     // volts added to the reading (-2.0 .. +2.0)
    property real afrHigh:       1.02   // Lambda limits
    property real afrLow:        0.82
    property int  nightlight:    100
    property int  afrSource:     1     // 0 = AFR, 1 = LAMBDA, 2 = OFF

    // ACCENT colour from the RED / GREEN / BLUE settings (default 0/180/255 = the DDU cyan)
    readonly property color accent: Qt.rgba(red / 255, green / 255, blue / 255, 1)
    readonly property color accentLabel: Qt.rgba((red + (255 - red) * 0.3) / 255, (green + (255 - green) * 0.3) / 255, (blue + (255 - blue) * 0.3) / 255, 1)
    function hex2(v) { var h = Math.max(0, Math.min(255, Math.round(v))).toString(16); return h.length < 2 ? "0" + h : h; }
    readonly property string accentHex: "#" + hex2(red) + hex2(green) + hex2(blue)
    onAccentHexChanged: if (typeof bg !== 'undefined') bg.requestPaint()

    // RPM ZONES follow SHIFT RPM (defaults 8750 -> yellow 8000, red 8500, as before)
    readonly property int rpmYellow: rpmredline - 750
    readonly property int rpmRed:    rpmredline - 250
    onRpmredlineChanged: if (typeof bg !== 'undefined') bg.requestPaint()
    onRpmmaxChanged:     if (typeof bg !== 'undefined') bg.requestPaint()

    readonly property real afrShown: afrSource === 1 ? afr / 14.7 : afr

    readonly property bool showOilTemp:  oilTempUnits  <= 1
    readonly property bool showOilPress: oilPressUnits !== 2
    readonly property bool showCoolant:  tempunits     !== 2
    readonly property bool showAfr:      afrSource     !== 2
    readonly property bool showPeak:     true
    property bool showPeakGauge:     true
    property int  peakGaugePosition: 2
    property bool peakShowRpm:      true
    property bool peakShowSpeed:    true
    property bool peakShowAfr:      true
    property bool peakShowOilTemp:  true
    property bool peakShowOilPress: true
    property bool peakShowCoolant:  true

    // Units conversion helpers
    readonly property int distUnitsEff: (distunits === 2) ? speedunits : distunits   // AUTO (2) follows the speed unit
    readonly property real distFactor: distUnitsEff === 0 ? 1.0 : 0.621371
    readonly property string distUnit: distUnitsEff === 0 ? " KM" : " MI"
    readonly property real speedFactor: speedunits === 0 ? 1.0 : 0.621371
    readonly property string speedUnit: speedunits === 0 ? "kph" : "mph"

    function fmtTemp(cVal, u) {
        if (cVal <= -1e8) return "--";
        var v = (u === 1) ? (cVal * 9/5 + 32) : cVal;
        return Math.round(v) + (u === 1 ? "\u00B0F" : "\u00B0C");
    }
    // number only (PEAKS table): the unit is already on the LIVE oil-pressure row
    function fmtPressNum(psiVal, u) {
        if (psiVal <= -1e8) return "--";
        return (u === 1) ? (psiVal / 14.5038).toFixed(1) : String(Math.round(psiVal));
    }
    function fmtPress(psiVal, u) {
        if (psiVal <= -1e8) return "--";
        var v = (u === 1) ? (psiVal / 14.5038) : psiVal;
        return (u === 1) ? v.toFixed(1) + " BAR" : Math.round(v) + " PSI";
    }

    // Spring damping & needle response
    readonly property real springVal: 3.5 + (11 - Math.max(1, Math.min(10, root.rpmDamp))) * 2.2
    readonly property real springDamp: 0.30 + springVal * 0.025
    property real rpmDisplay: 0
    Behavior on rpmDisplay { SpringAnimation { spring: root.springVal; damping: root.springDamp; epsilon: 1 } }
    onRpmChanged: { rpmDisplay = rpm; if (rpm > peakRpm) peakRpm = rpm; if (rpm > 0 && rpm < peakRpmMin) peakRpmMin = rpm; }

    // Power-on self-test sweep
    property bool  selfTest: true
    property real  sweepRpm: 0
    property real  settle:   0
    readonly property real rpmShown: selfTest ? (sweepRpm * (1 - settle) + rpmDisplay * settle) : rpmDisplay
    readonly property real sweepFrac: Math.max(0, Math.min(1, sweepRpm / Math.max(1, rpmmax)))

    SequentialAnimation {
        id: bootSweep; running: false
        NumberAnimation { target: root; property: "sweepRpm"; from: 0; to: root.rpmmax; duration: 850; easing.type: Easing.OutCubic }
        PauseAnimation  { duration: 200 }
        NumberAnimation { target: root; property: "settle";   from: 0; to: 1;            duration: 700; easing.type: Easing.InOutCubic }
        ScriptAction    { script: root.selfTest = false }
    }

    // Fuel smoothing
    readonly property real fuelVel: Math.max(8.0, 75.0 - (fuelDamp - 1) * 8.0)
    property real fuelDisplay: 0
    Behavior on fuelDisplay { SmoothedAnimation { velocity: root.fuelVel } }
    // ---- trimmed-mean (median-window) fuel filter --------------------------
    //  Ring buffer of raw samples, sorted each tick; only the CENTER slice is
    //  averaged, so slosh spikes/dropouts sort to the ends and get discarded
    //  (no matching opposite transient needed to cancel them). fuelDamp sets the
    //  window: 0 = raw/off, 1 -> 6 samples (~1.5s) ... 9 -> 30 (~7.5s). The
    //  filtered value feeds the smooth glide above.
    property var  fuelBuf: []
    readonly property int fuelWin: (fuelDamp <= 0) ? 1 : (3 + fuelDamp * 3)
    property real fuelFiltered: 0
    function fuelSampleTick() {
        if (fuelDamp <= 0) return;                             // raw mode: filter idle
        var b = root.fuelBuf;
        b.push(root.fuel);
        while (b.length > root.fuelWin) b.shift();
        root.fuelBuf = b;
        var n = b.length;
        var a = b.slice().sort(function(x, y){ return x - y; });
        var center = Math.max(1, Math.round(n * 0.4));   // keep ~40% of the window
        var trim = Math.floor((n - center) / 2);         // drop the low/high ends
        var sum = 0, cnt = 0;
        for (var i = trim; i < n - trim; i++) { sum += a[i]; cnt++; }
        root.fuelFiltered = cnt > 0 ? sum / cnt : a[Math.floor(n / 2)];
    }
    Timer { interval: 250; repeat: true; running: root.fuelDamp > 0; onTriggered: root.fuelSampleTick() }
    onFuelFilteredChanged: fuelDisplay = fuelFiltered
    readonly property real fuelLevel: (fuelDamp <= 0) ? fuel : fuelDisplay
    readonly property real fuelBarFrac: selfTest ? (sweepFrac * (1 - settle) + (fuelLevel / 100) * settle) : fuelLevel / 100

    property bool overrev: rpmShown >= rpmRed
    property bool engineOff: !selfTest && Math.round(rpmShown) < 1
    property bool placementSwap: false
    property bool hideTachNums: false
    property int  layout: 0        // LAYOUT: 0 = CLASSIC, 1 = DDU 10 (genuine product page)
    property int  dduPage: 0       // DDU 10 layout: 0 = TEMP / PEAKS, 1 = SENSORS / TRIP
    property int  vShift: 0        // V-SHIFT: move whole dash up/down (tall-driver aid), +/-40px
    property bool hideShiftLights: false
    property int  speedShown: (speedunits === 0) ? Math.round(speed) : Math.round(speed * 0.621371)

    property string gearLabel: {
        switch (gearpos) {
            case 0: return "N";
            case 9: return "P";
            case 10: return "R";
            default: return (gearpos >= 1 && gearpos <= 8) ? String(gearpos) : "N";
        }
    }

    // Bundled font
    FontLoader { id: uiFontR; source: "assets/DejaVuSans.ttf"
        onStatusChanged: if (status === FontLoader.Ready && typeof bg !== 'undefined') bg.requestPaint() }
    FontLoader { id: uiFontB; source: "assets/DejaVuSans-Bold.ttf" }
    // Canvas ctx.font needs the family QUOTED ("DejaVu Sans"); QML Text.font.family needs it UNQUOTED.
    readonly property string ff:       (uiFontR.status === FontLoader.Ready && uiFontR.name !== "") ? ('"' + uiFontR.name + '"') : "sans-serif"
    readonly property string menuFont: (uiFontR.status === FontLoader.Ready && uiFontR.name !== "") ? uiFontR.name : "sans-serif"

    // Debounce & Blink timers
    property bool blinkOn: true
    Timer { interval: 400; repeat: true; running: true; onTriggered: root.blinkOn = !root.blinkOn }
    Timer {
        interval: 350; repeat: true; running: true
        onTriggered: {
            if (root.batteryShown === 0 || Math.abs(root.battery - root.batteryShown) >= 0.08)
                root.batteryShown = root.battery;
        }
    }

    // =======================================================================
    //  STATIC BACKGROUND CANVAS (Painted once on boot & setting changes)
    // =======================================================================
    Item { id: dashView          // live-preview source (wraps the dash)
        anchors.fill: parent
        Item { id: dashShift
            anchors.fill: parent
            transform: Translate { y: root.vShift }   // V-SHIFT lives here so the preview shows it

    Item { id: classicFace       // LAYOUT = CLASSIC
        anchors.fill: parent
        visible: root.layout === 0

    Canvas {
        id: bg
        anchors.fill: parent
        renderTarget: Canvas.FramebufferObject

        onPaint: {
            var ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);

            // 1. Deep Matte Pitch Black Screen
            ctx.fillStyle = "#000000";
            ctx.fillRect(0, 0, width, height);

            var cx = 400, cy = 215;

            // 2. Symmetrical Angular Cyber Framing Brackets
            // Left Cyber Bracket (over TEMP): x 35 -> 210 -> (245, 138)
            ctx.lineWidth = 1.5;
            ctx.strokeStyle = "#0d3a63";
            ctx.beginPath();
            ctx.moveTo(35, 104);
            ctx.lineTo(210, 104);
            ctx.lineTo(245, 138);
            ctx.stroke();

            // Left glowing cyan accent pip
            ctx.strokeStyle = root.accentHex;
            ctx.lineWidth = 2.0;
            ctx.beginPath();
            ctx.moveTo(35, 104);
            ctx.lineTo(90, 104);
            ctx.stroke();

            // Right Cyber Bracket (over PEAKS): (555, 138) -> 590 -> 765
            ctx.lineWidth = 1.5;
            ctx.strokeStyle = "#0d3a63";
            ctx.beginPath();
            ctx.moveTo(555, 138);
            ctx.lineTo(590, 104);
            ctx.lineTo(765, 104);
            ctx.stroke();

            // Right glowing cyan accent pip
            ctx.strokeStyle = root.accentHex;
            ctx.lineWidth = 2.0;
            ctx.beginPath();
            ctx.moveTo(710, 104);
            ctx.lineTo(765, 104);
            ctx.stroke();

            // Symmetrical Horizontal Dividers (y: 278)
            ctx.lineWidth = 1.0;
            ctx.strokeStyle = "#091e32";
            ctx.beginPath(); ctx.moveTo(35, 288); ctx.lineTo(225, 288); ctx.stroke();
            ctx.beginPath(); ctx.moveTo(575, 288); ctx.lineTo(765, 288); ctx.stroke();

            // 3. Central Tachometer Baseline Circular Track (9000 RPM Scale)
            var rIn = 108, rOut = 134;
            var aStart = 140 * Math.PI / 180;
            var aEnd   = 400 * Math.PI / 180;

            // Dark Baseline Groove
            ctx.beginPath();
            ctx.arc(cx, cy, (rIn + rOut)/2, aStart, aEnd, false);
            ctx.lineWidth = rOut - rIn;
            ctx.strokeStyle = "#071626";
            ctx.stroke();

            // Inner and Outer Track Borders
            ctx.lineWidth = 1.2;
            ctx.strokeStyle = "#0f3659";
            ctx.beginPath(); ctx.arc(cx, cy, rIn, aStart, aEnd, false); ctx.stroke();
            ctx.beginPath(); ctx.arc(cx, cy, rOut, aStart, aEnd, false); ctx.stroke();

            // Full Scale Numbers 0..9 (9000 RPM) & Radial Tick Marks
            var maxK = Math.max(1, Math.round(root.rpmmax / 1000));   // RPM LIMIT sets the scale
            ctx.font = "bold 18px " + root.ff;
            ctx.textAlign = "center";
            ctx.textBaseline = "middle";

            for (var k = 0; k <= maxK; k++) {
                var frac = k / maxK;
                var deg = 140 + frac * 260;
                var rad = deg * Math.PI / 180;
                var cos = Math.cos(rad);
                var sin = Math.sin(rad);

                var tickRpm = k * 1000;
                var isRed = tickRpm >= root.rpmRed;
                var isYellow = tickRpm >= root.rpmYellow && tickRpm < root.rpmRed;

                // Major tick line
                ctx.lineWidth = 1.8;
                ctx.strokeStyle = isRed ? "#ff3344" : (isYellow ? "#ffcc00" : "#ffffff");
                ctx.beginPath();
                ctx.moveTo(cx + (rOut + 2) * cos, cy + (rOut + 2) * sin);
                ctx.lineTo(cx + (rOut + 11) * cos, cy + (rOut + 11) * sin);
                ctx.stroke();

                // Scale numbers (0, 1, 2, 3, 4, 5, 6, 7, 8, 9)
                if (!root.hideTachNums) {
                    var tx = cx + (rOut + 24) * cos;
                    var ty = cy + (rOut + 24) * sin;
                    ctx.fillStyle = isRed ? "#ff5555" : (isYellow ? "#ffdd44" : "#e1f0ff");
                    ctx.fillText(String(k), tx, ty);
                }

                // Minor 500 RPM ticks
                if (k < maxK) {
                    var mDeg = 140 + (frac + 0.5/maxK) * 260;
                    var mRad = mDeg * Math.PI / 180;
                    var mRpm = (k + 0.5) * 1000;
                    ctx.lineWidth = 1.0;
                    ctx.strokeStyle = (mRpm >= root.rpmRed) ? "#cc2233" : ((mRpm >= root.rpmYellow) ? "#c8a200" : "#406585");
                    ctx.beginPath();
                    ctx.moveTo(cx + (rOut + 2) * Math.cos(mRad), cy + (rOut + 2) * Math.sin(mRad));
                    ctx.lineTo(cx + (rOut + 7) * Math.cos(mRad), cy + (rOut + 7) * Math.sin(mRad));
                    ctx.stroke();
                }
            }

            // 4. Lower Gear Conical Runway
            var rwTopL = 352, rwTopR = 448, rwTopY = 260;
            var rwBotL = 312, rwBotR = 488, rwBotY = 416;

            ctx.beginPath();
            ctx.moveTo(rwTopL, rwTopY);
            ctx.lineTo(rwBotL, rwBotY);
            ctx.lineTo(rwBotR, rwBotY);
            ctx.lineTo(rwTopR, rwTopY);
            ctx.closePath();
            var rwGrad = ctx.createLinearGradient(cx, rwTopY, cx, rwBotY);
            rwGrad.addColorStop(0, "#05182c");
            rwGrad.addColorStop(1, "#01060e");
            ctx.fillStyle = rwGrad;
            ctx.fill();

            // Left & Right Glowing Cyan Runway Rails
            ctx.lineWidth = 2.0;
            ctx.strokeStyle = root.accentHex;
            ctx.beginPath(); ctx.moveTo(rwTopL, rwTopY); ctx.lineTo(rwBotL, rwBotY); ctx.stroke();
            ctx.beginPath(); ctx.moveTo(rwTopR, rwTopY); ctx.lineTo(rwBotR, rwBotY); ctx.stroke();

            // Bottom Runway Base Bar
            ctx.lineWidth = 1.2;
            ctx.strokeStyle = "#0e3557";
            ctx.beginPath(); ctx.moveTo(rwBotL, rwBotY); ctx.lineTo(rwBotR, rwBotY); ctx.stroke();

            // 5. Center RPM Hub Disc
            ctx.beginPath();
            ctx.arc(cx, cy, 68, 0, 2 * Math.PI, false);
            ctx.fillStyle = "#040b15";
            ctx.fill();
            ctx.lineWidth = 1.5;
            ctx.strokeStyle = "#0e3455";
            ctx.stroke();

            // Hub top cyan arc accent
            ctx.beginPath();
            ctx.arc(cx, cy, 68, 200 * Math.PI / 180, 340 * Math.PI / 180, false);
            ctx.lineWidth = 2.0;
            ctx.strokeStyle = root.accentHex;
            ctx.stroke();

            // 6. Bosch Motorsport Lower Left Branding Tag
            ctx.font = "bold 11px " + root.ff;
            ctx.fillStyle = "#4a6c8c";
            ctx.textAlign = "left";
            ctx.fillText("Motorsport", 24, 468);
        }
    }

    // =======================================================================
    //  TOP BEZEL LED SHIFT LIGHT BAR (10 LEDs: 6 Green, 2 Yellow, 2 Red)
    //  Staged: Green < 8000, Yellow @ 8000..8500, Red @ 8500..8750 (All ON @ 8750)
    // =======================================================================
    Item {
        id: topShiftLeds
        anchors.top: parent.top; anchors.topMargin: 36   // dropped ~0.5cm to clear the dash cowl
        anchors.horizontalCenter: parent.horizontalCenter
        width: 320; height: 16
        visible: !root.hideShiftLights

        // Sequential proportional shift bar:
        // first green segment starts at 50% of the configured redline,
        // then the bar fills green -> yellow -> red as RPM rises.
        Row {
            anchors.centerIn: parent
            spacing: 8
            Repeater {
                model: 10
                Rectangle {
                    width: 20; height: 9; radius: 4.5

                    readonly property real startFrac: 0.50
                    readonly property real spanFrac: 0.50
                    readonly property real segmentFrac: (index + 1) / 10.0
                    readonly property real rpmThreshold:
                        root.rpmredline * (startFrac + spanFrac * segmentFrac)

                    readonly property bool lit:
                        root.selfTest || (root.rpmShown >= rpmThreshold)

                    readonly property color segmentColor:
                        index < 6 ? "#00e640"
                        : index < 8 ? "#ffcc00"
                        : "#ff2233"

                    color: lit ? segmentColor : "#071622"
                    border.color: lit ? "#ffffff" : "#0d283c"
                    border.width: 1
                    opacity: lit ? 1.0 : 0.4

                    Rectangle {
                        visible: parent.lit
                        anchors.centerIn: parent
                        width: 24; height: 13; radius: 6
                        color: parent.segmentColor
                        opacity: 0.35
                    }
                }
            }
        }
    }

    // Side Warning Pills (3 Left, 3 Right)
    Item {
        id: sideLeds
        anchors.fill: parent
        // Left 3
        Repeater {
            model: 3
            Rectangle {
                x: 14; y: 142 + index * 32
                width: 16; height: 7; radius: 3.5
                color: root.accent
                border.color: root.accentLabel
                border.width: 1
                opacity: 0.9
            }
        }
        // Right 3
        Repeater {
            model: 3
            Rectangle {
                x: 770; y: 142 + index * 32
                width: 16; height: 7; radius: 3.5
                color: root.accent
                border.color: root.accentLabel
                border.width: 1
                opacity: 0.9
            }
        }
    }

    // =======================================================================
    //  TACHOMETER ACTIVE SWEEP LAYER (0..9000 RPM, Cyan/Yellow/Red Staging)
    // =======================================================================
    Item {
        id: tachSweep
        anchors.fill: parent
        readonly property real activeMaxRpm: Math.max(1000, Math.round(root.rpmmax / 1000) * 1000)
        property int tickCount: Math.floor(activeMaxRpm / 80) + 1

        Repeater {
            model: tachSweep.tickCount
            delegate: Item {
                readonly property int    v:        index * 80
                readonly property bool   isRed:    v >= root.rpmRed
                readonly property bool   isYellow: v >= root.rpmYellow && v < root.rpmRed
                readonly property bool   lit:      v <= root.rpmShown + 20
                readonly property real   angleDeg: 140 + (v / tachSweep.activeMaxRpm) * 260
                readonly property real   aRad:     angleDeg * Math.PI / 180
                readonly property real   ri:       109
                readonly property real   ro:       133
                readonly property real   rmid:     (ri + ro) / 2
                readonly property real   cxg:      400 + rmid * Math.cos(aRad)
                readonly property real   cyg:      215 + rmid * Math.sin(aRad)
                readonly property color  litCol:   isRed ? "#ff2a3b" : (isYellow ? "#ffcc00" : root.accent)

                // Glow Band behind active spokes
                Rectangle {
                    width: 12; height: 26; radius: 5
                    antialiasing: true
                    color: parent.litCol
                    opacity: parent.lit ? (parent.isRed ? 0.32 : (parent.isYellow ? 0.28 : 0.22)) : 0
                    x: parent.cxg - width / 2; y: parent.cyg - height / 2
                    transformOrigin: Item.Center
                    rotation: parent.angleDeg + 90
                }
                // Solid Active Arc Spoke
                Rectangle {
                    width: 3.5; height: 24; radius: 1.5
                    antialiasing: true
                    color: parent.litCol
                    opacity: parent.lit ? 1.0 : 0
                    x: parent.cxg - width / 2; y: parent.cyg - height / 2
                    transformOrigin: Item.Center
                    rotation: parent.angleDeg + 90
                }
            }
        }

        // Leading Edge White Needle Ray
        Item {
            id: tachNeedle
            property real curAngle: 140 + (root.rpmShown / tachSweep.activeMaxRpm) * 260
            property real nRad: curAngle * Math.PI / 180
            x: 400 + 126 * Math.cos(nRad)
            y: 215 + 126 * Math.sin(nRad)
            visible: !root.engineOff

            Rectangle {
                anchors.centerIn: parent
                width: 4.5; height: 34; radius: 2
                color: root.overrev ? "#ff4444" : (root.rpmShown >= root.rpmYellow ? "#ffdd44" : "#ffffff")
                transformOrigin: Item.Center
                rotation: tachNeedle.curAngle + 90
                Rectangle {
                    anchors.centerIn: parent
                    width: 10; height: 38; radius: 4
                    color: root.overrev ? "#ff4444" : (root.rpmShown >= root.rpmYellow ? "#ffcc00" : root.accent)
                    opacity: 0.45
                }
            }
        }
    }

    // =======================================================================
    //  CENTER HUB (RPM Digit Readout + GEAR in Lower Runway)
    // =======================================================================
    Item {
        id: centerHub
        anchors.fill: parent

        // Central Big White RPM
        Text {
            id: rpmText
            anchors.horizontalCenter: parent.horizontalCenter
            y: 184
            text: root.engineOff ? "----" : String(Math.round(root.rpmShown / 10) * 10)
            color: root.engineOff ? "#3d546e" : (root.overrev ? (root.blinkOn ? "#ff4040" : "#ffffff") : (root.rpmShown >= root.rpmYellow ? "#ffea4a" : "#ffffff"))
            font.family: root.menuFont; font.bold: true; font.pixelSize: 38
            font.letterSpacing: 1
        }
        Text {
            anchors.top: rpmText.bottom; anchors.topMargin: -4
            anchors.horizontalCenter: parent.horizontalCenter
            text: "rpm"
            color: root.engineOff ? "#3d546e" : root.accentLabel
            font.family: root.menuFont; font.bold: true; font.pixelSize: 15
        }

        // Giant Gear Character in Runway
        Text {
            id: gearText
            anchors.horizontalCenter: parent.horizontalCenter
            y: 308
            text: root.gearLabel
            color: "#ffffff"
            font.family: root.menuFont; font.bold: true; font.pixelSize: 68
        }
        Text {
            anchors.top: gearText.bottom; anchors.topMargin: -6
            anchors.horizontalCenter: parent.horizontalCenter
            text: "GEAR"
            color: root.accentLabel
            font.family: root.menuFont; font.bold: true; font.pixelSize: 12
            font.letterSpacing: 1
        }
    }

    // =======================================================================
    //  LEFT SECTION: TEMP (IAT, COOLANT, AFR) & FUEL POD
    //  Tucked tightly to left (x: 35..235) with numbers snug beside the bars
    // =======================================================================
    Item {
        id: leftSection
        x: 35; y: 0; width: 200; height: 480

        // Header: LIVE
        Text {
            x: 0; y: 84
            text: "LIVE"
            color: "#ffffff"
            font.family: root.menuFont; font.bold: true; font.pixelSize: 15
            font.letterSpacing: 1
        }

        // LIVE rows sit in a Column, so a gauge turned OFF closes up (no gap).
        // 180 px wide so the values clear the bracket line and the tach numbers.
        Column {
            x: 0; y: 112; width: 200

        // -------------------------------------------------------------
        // Row 1: IAT (Intake Air Temp / oiltempdata)
        // -------------------------------------------------------------
        Item {
            width: 200; height: 41
            visible: root.showOilTemp

            Text {
                x: 0; y: 3; width: 110
                text: "OIL TEMP"
                color: root.accentLabel
                font.family: root.menuFont; font.bold: true; font.pixelSize: 13
            }

            // Snug 90px Segmented Bar (8 Segments)
            Item {
                x: 0; y: 22; width: 180; height: 13
                Rectangle {
                    anchors.fill: parent
                    color: "#051322"; border.color: "#0d3659"; border.width: 1; radius: 2
                }

                readonly property real valFrac: {
                    var f = (root.oiltemp - root.oilTempLow) / Math.max(1, root.oilTempHigh - root.oilTempLow);
                    var realF = Math.max(0, Math.min(1, f));
                    return root.selfTest ? (root.sweepFrac * (1 - root.settle) + realF * root.settle) : realF;
                }
                readonly property int activeSegs: Math.round(valFrac * 8)

                Row {
                    anchors.centerIn: parent
                    spacing: 2
                    Repeater {
                        model: 8
                        Rectangle {
                            width: 20; height: 9; radius: 1
                            readonly property bool isLit: index < parent.parent.activeSegs
                            readonly property bool isWarn: root.oiltemp >= root.oilTempHigh
                            color: isLit ? (isWarn ? "#ff3344" : root.accent) : "#081829"
                            border.color: isLit ? "#ffffff" : "transparent"
                            border.width: (isLit && index === parent.parent.activeSegs - 1) ? 1 : 0
                        }
                    }
                }
            }

            // Numeric Value readout positioned right beside bar
            Text {
                x: 80; y: -1; width: 100
                text: fmtTemp(root.oiltemp, root.oilTempUnits)
                color: (root.oiltemp >= root.oilTempHigh) ? "#ff4444" : "#ffffff"
                font.family: root.menuFont; font.bold: true; font.pixelSize: 18
                horizontalAlignment: Text.AlignRight
            }
        }

        // -------------------------------------------------------------
        // Row 2: COOLANT (Watertemp data)
        // -------------------------------------------------------------
        Item {
            width: 200; height: 41
            visible: root.showCoolant

            Text {
                x: 0; y: 3; width: 110
                text: "COOLANT"
                color: root.accentLabel
                font.family: root.menuFont; font.bold: true; font.pixelSize: 13
            }

            // Snug 90px Segmented Bar (8 Segments)
            Item {
                x: 0; y: 22; width: 180; height: 13
                Rectangle {
                    anchors.fill: parent
                    color: "#051322"; border.color: "#0d3659"; border.width: 1; radius: 2
                }

                readonly property real valFrac: {
                    var f = (root.watertemp - root.coolantLow) / Math.max(1, root.coolantHigh - root.coolantLow);
                    var realF = Math.max(0, Math.min(1, f));
                    return root.selfTest ? (root.sweepFrac * (1 - root.settle) + realF * root.settle) : realF;
                }
                readonly property int activeSegs: Math.round(valFrac * 8)

                Row {
                    anchors.centerIn: parent
                    spacing: 2
                    Repeater {
                        model: 8
                        Rectangle {
                            width: 20; height: 9; radius: 1
                            readonly property bool isLit: index < parent.parent.activeSegs
                            readonly property bool isWarn: root.watertemp >= root.coolantHigh
                            color: isLit ? (isWarn ? "#ff3344" : root.accent) : "#081829"
                            border.color: isLit ? "#ffffff" : "transparent"
                            border.width: (isLit && index === parent.parent.activeSegs - 1) ? 1 : 0
                        }
                    }
                }
            }

            // Numeric Value readout
            Text {
                x: 80; y: -1; width: 100
                text: fmtTemp(root.watertemp, root.tempunits)
                color: (root.watertemp >= root.coolantHigh) ? "#ff4444" : "#ffffff"
                font.family: root.menuFont; font.bold: true; font.pixelSize: 18
                horizontalAlignment: Text.AlignRight
            }
        }

        // -------------------------------------------------------------
        // Row 3: OIL PRESSURE (0 .. OIL PRESS HIGH; red below LOW with the engine
        // running, or above HIGH). Hidden when OIL PRESS UNITS is OFF.
        // -------------------------------------------------------------
        Item {
            width: 200; height: 41
            visible: root.showOilPress
            readonly property bool warn: (!root.engineOff && root.oilpress < root.oilPressLow) || root.oilpress > root.oilPressHigh

            Text {
                x: 0; y: 3; width: 110
                text: "OIL PRESS"
                color: root.accentLabel
                font.family: root.menuFont; font.bold: true; font.pixelSize: 13
            }
            Item {
                x: 0; y: 22; width: 180; height: 13
                Rectangle {
                    anchors.fill: parent
                    color: "#051322"; border.color: "#0d3659"; border.width: 1; radius: 2
                }
                readonly property real valFrac: {
                    var realF = Math.max(0, Math.min(1, root.oilPressShown / Math.max(1, root.oilPressHigh)));
                    return root.selfTest ? (root.sweepFrac * (1 - root.settle) + realF * root.settle) : realF;
                }
                readonly property int activeSegs: Math.round(valFrac * 8)
                Row {
                    anchors.centerIn: parent
                    spacing: 2
                    Repeater {
                        model: 8
                        Rectangle {
                            width: 20; height: 9; radius: 1
                            readonly property bool isLit: index < parent.parent.activeSegs
                            color: isLit ? (parent.parent.parent.warn ? "#ff3344" : root.accent) : "#081829"
                            border.color: isLit ? "#ffffff" : "transparent"
                            border.width: (isLit && index === parent.parent.activeSegs - 1) ? 1 : 0
                        }
                    }
                }
            }
            Text {
                x: 80; y: -1; width: 100
                text: fmtPress(root.oilPressShown, root.oilPressUnits)
                color: parent.warn ? "#ff4444" : "#ffffff"
                font.family: root.menuFont; font.bold: true; font.pixelSize: 18
                horizontalAlignment: Text.AlignRight
            }
        }

        // -------------------------------------------------------------
        // Row 4: AFR / LAMBDA (O2 data)
        // -------------------------------------------------------------
        Item {
            width: 200; height: 41
            visible: root.showAfr

            Text {
                x: 0; y: 3; width: 110
                text: root.afrSource === 1 ? "LAMBDA" : "AFR"
                color: root.accentLabel
                font.family: root.menuFont; font.bold: true; font.pixelSize: 13
            }

            // Snug 90px Segmented Bar (8 Segments)
            Item {
                x: 0; y: 22; width: 180; height: 13
                Rectangle {
                    anchors.fill: parent
                    color: "#051322"; border.color: "#0d3659"; border.width: 1; radius: 2
                }

                readonly property real valFrac: {
                    var l = root.afr / 14.7;
                    // Fixed Lambda scale: 0.80 left, 1.00 centre, 1.20 right.
                    // Warning limits remain configurable separately.
                    var f = (l - 0.80) / 0.40;
                    var realF = Math.max(0, Math.min(1, f));
                    return root.selfTest ? (root.sweepFrac * (1 - root.settle) + realF * root.settle) : realF;
                }
                readonly property int activeSegs: Math.round(valFrac * 8)

                Row {
                    anchors.centerIn: parent
                    spacing: 2
                    Repeater {
                        model: 8
                        Rectangle {
                            width: 20; height: 9; radius: 1
                            readonly property bool isLit: index < parent.parent.activeSegs
                            readonly property bool isWarn: {
                                var curL = root.afr / 14.7;
                                return curL < root.afrLow || curL > root.afrHigh;
                            }
                            color: isLit ? (isWarn ? "#ff3344" : root.accent) : "#081829"
                        }
                    }
                }
            }

            // Numeric Value readout
            Text {
                x: 80; y: -1; width: 100
                text: root.afrSource === 1 ? (root.afr / 14.7).toFixed(2) : root.afr.toFixed(1)
                color: "#ffffff"
                font.family: root.menuFont; font.bold: true; font.pixelSize: 18
                horizontalAlignment: Text.AlignRight
            }
        }

        }

        // -------------------------------------------------------------
        // Lower-Left: FUEL Pod (Exact Vertical Alignment with SPEED at y: 290)
        // -------------------------------------------------------------
        Item {
            id: fuelPod
            x: 0; y: 298; width: 200; height: 124

            Text {
                anchors.top: parent.top; anchors.topMargin: 0
                anchors.horizontalCenter: parent.horizontalCenter
                text: "FUEL"
                color: "#ffffff"
                font.family: root.menuFont; font.bold: true; font.pixelSize: 14
                font.letterSpacing: 1
            }

            // Circular Fuel Gauge Pod
            Item {
                id: fuelRing
                anchors.top: parent.top; anchors.topMargin: 20
                anchors.horizontalCenter: parent.horizontalCenter
                width: 78; height: 78

                // Dark circular background
                Rectangle {
                    anchors.fill: parent; radius: 39
                    color: "#040e1a"; border.color: "#0c2b48"; border.width: 1.5
                }

                // Sweeping Arc spokes for Fuel Ring
                Repeater {
                    model: 24
                    Rectangle {
                        readonly property real deg: 135 + (index / 24) * 270
                        readonly property real rad: deg * Math.PI / 180
                        readonly property bool lit: index < Math.round(root.fuelBarFrac * 24)
                        readonly property bool warn: root.fuelLevel < root.fuelLow
                        width: 4; height: 8; radius: 1
                        color: lit ? (warn ? "#ff3344" : root.accent) : "#071728"
                        x: 39 + 30 * Math.cos(rad) - width/2
                        y: 39 + 30 * Math.sin(rad) - height/2
                        transformOrigin: Item.Center
                        rotation: deg + 90
                    }
                }

                // Inner Pod Cutout
                Rectangle {
                    anchors.centerIn: parent
                    width: 48; height: 48; radius: 24
                    color: "#030a14"
                    border.color: "#0a2238"; border.width: 1
                }

                // Center Percentage Text
                Text {
                    anchors.centerIn: parent
                    text: Math.round(root.fuelLevel) + "%"
                    color: (root.fuelLevel < root.fuelLow) ? "#ff5555" : "#ffffff"
                    font.family: root.menuFont; font.bold: true; font.pixelSize: 15
                }
            }
        }
    }

    // =======================================================================
    //  RIGHT SECTION: PEAKS (RPM, SPEED, IAT, LAMBDA) & SPEED POD
    //  Spaced safely away from tach sweep at x: 565..765
    // =======================================================================
    Item {
        id: rightSection
        x: 565; y: 0; width: 200; height: 480

        // Header: PEAKS (Matching TEMP)
        Text {
            x: 0; y: 84
            text: "PEAKS"
            color: "#ffffff"
            font.family: root.menuFont; font.bold: true; font.pixelSize: 15
            font.letterSpacing: 1
        }

        // -------------------------------------------------------------
        // -------------------------------------------------------------
        // PEAKS TABLE: Label | MIN | MAX  (compact, no bars)
        // -------------------------------------------------------------
        Item {
            id: peakTable
            x: 0; y: 108; width: 200; height: 140

            // Column headers
            Text { x: 20;  y: 0; text: "";      color: root.accentLabel; font.family: root.menuFont; font.bold: true; font.pixelSize: 8 }
            Text { x: 80; y: -2; text: "LOW";   color: root.accentLabel; font.family: root.menuFont; font.bold: true; font.pixelSize: 10; horizontalAlignment: Text.AlignRight; width: 60 }
            Text { x: 140; y: -2; text: "HIGH";  color: root.accentLabel; font.family: root.menuFont; font.bold: true; font.pixelSize: 10; horizontalAlignment: Text.AlignRight; width: 60 }

            // Divider
            Rectangle { x: 0; y: 12; width: 200; height: 1; color: "#0d3659" }

            // Rows sit in a Column, so a row turned OFF closes up (no gap)
            Column {
                id: peakRows
                x: 0; y: 16; width: 200
                Item {
                    width: 200; height: 20
                // Row 1: RPM
                Text { x: 0;  y: 2; text: "RPM";  color: root.accentLabel; font.family: root.menuFont; font.bold: true; font.pixelSize: 13 }
                Text {
                    x: 80; y: 1; width: 60
                    text: root.peakRpmMin < 1e8 ? String(Math.round(root.peakRpmMin)) : "--"
                    color: "#8aa5c7"; font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    horizontalAlignment: Text.AlignRight
                }
                Text {
                    x: 140; y: 1; width: 60
                    text: root.peakRpm > 0 ? String(Math.round(root.peakRpm)) : "--"
                    color: "#ffffff"; font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    horizontalAlignment: Text.AlignRight
                }
                    Rectangle { x: 0; y: 18; width: 200; height: 1; color: "#051322" }
                }
                Item {
                    width: 200; height: 20
                // Row 2: SPEED
                Text { x: 0;  y: 2; text: "SPEED"; color: root.accentLabel; font.family: root.menuFont; font.bold: true; font.pixelSize: 13 }
                Text {
                    x: 80; y: 1; width: 60
                    text: root.peakSpeedMin < 1e8 ? String(Math.round(root.speedunits === 0 ? root.peakSpeedMin : root.peakSpeedMin * 0.621371)) : "--"
                    color: "#8aa5c7"; font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    horizontalAlignment: Text.AlignRight
                }
                Text {
                    x: 140; y: 1; width: 60
                    text: root.peakSpeed > 0 ? String(Math.round(root.speedunits === 0 ? root.peakSpeed : root.peakSpeed * 0.621371)) : "--"
                    color: "#ffffff"; font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    horizontalAlignment: Text.AlignRight
                }
                    Rectangle { x: 0; y: 18; width: 200; height: 1; color: "#051322" }
                }
                Item {
                    width: 200; height: 20
                    visible: root.showOilTemp
                // Row 3: IAT
                Text { x: 0;  y: 2; text: "OIL TEMP";  color: root.accentLabel; font.family: root.menuFont; font.bold: true; font.pixelSize: 13 }
                Text {
                    x: 80; y: 1; width: 60
                    text: root.peakOilTempMin < 1e8 ? fmtTemp(root.peakOilTempMin, root.oilTempUnits) : "--"
                    color: "#8aa5c7"; font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    horizontalAlignment: Text.AlignRight
                }
                Text {
                    x: 140; y: 1; width: 60
                    text: root.peakOilTemp > -1e8 ? fmtTemp(root.peakOilTemp, root.oilTempUnits) : "--"
                    color: (root.peakOilTemp >= root.oilTempHigh) ? "#ff4444" : "#ffffff"
                    font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    horizontalAlignment: Text.AlignRight
                }
                    Rectangle { x: 0; y: 18; width: 200; height: 1; color: "#051322" }
                }
                Item {
                    width: 200; height: 20
                    visible: root.showOilPress
                    Text { x: 0;  y: 2; text: "OIL PRESS"; color: root.accentLabel; font.family: root.menuFont; font.bold: true; font.pixelSize: 13 }
                    Text {
                        x: 80; y: 1; width: 60
                        text: root.peakOilPressMin < 1e8 ? fmtPressNum(root.peakOilPressMin, root.oilPressUnits) : "--"
                        color: (root.peakOilPressMin < root.oilPressLow) ? "#ff4444" : "#8aa5c7"
                        font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                        horizontalAlignment: Text.AlignRight
                    }
                    Text {
                        x: 140; y: 1; width: 60
                        text: root.peakOilPressMax > -1e8 ? fmtPressNum(root.peakOilPressMax, root.oilPressUnits) : "--"
                        color: (root.peakOilPressMax > root.oilPressHigh) ? "#ff4444" : "#ffffff"
                        font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                        horizontalAlignment: Text.AlignRight
                    }
                    Rectangle { x: 0; y: 18; width: 200; height: 1; color: "#051322" }
                }
                Item {
                    width: 200; height: 20
                    visible: root.showAfr
                // Row 4: λ / AFR
                Text { x: 0;  y: 2; text: root.afrSource === 1 ? "\u03BB" : "AFR"; color: root.accentLabel; font.family: root.menuFont; font.bold: true; font.pixelSize: 13 }
                Text {
                    x: 80; y: 1; width: 60
                    text: root.peakAfrMin < 1e8 ? (root.afrSource === 1 ? (root.peakAfrMin / 14.7).toFixed(2) : root.peakAfrMin.toFixed(1)) : "--"
                    color: "#8aa5c7"; font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    horizontalAlignment: Text.AlignRight
                }
                Text {
                    x: 140; y: 1; width: 60
                    text: root.peakAfrMax > -1e8 ? (root.afrSource === 1 ? (root.peakAfrMax / 14.7).toFixed(2) : root.peakAfrMax.toFixed(1)) : "--"
                    color: "#ffffff"; font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    horizontalAlignment: Text.AlignRight
                }
                    Rectangle { x: 0; y: 18; width: 200; height: 1; color: "#051322" }
                }
            }

            // Bottom divider
            Rectangle { x: 0; y: peakRows.y + peakRows.height - 2; width: 200; height: 1; color: "#0d3659" }
        }


        // -------------------------------------------------------------
        // TIRES: top-down car, a tire at each corner, pressure + temp beside it.
        // Tire colour by temperature: blue cold, green in window, orange hot (dimmed while
        // last-known); grey not heard, flashing red pressure alarm;
        // yellow edge + small battery icon = sensor battery low (CAN receiver only).
        // Body edge amber on tpms.warning.
        // -------------------------------------------------------------
        Item {
            id: tirePanel
            x: 20; y: peakTable.y + peakRows.y + peakRows.height + 2; width: 184; height: 58
            visible: root.showTires

            // car body
            Rectangle {
                id: tireCar
                x: 79; y: 1; width: 26; height: 56; radius: 9
                color: "#051322"
                border.color: (root.tpmsLive && root.tp.warning) ? (root.blinkOn ? "#ffaa00" : "#0d3659") : "#0d3659"
                border.width: 1.5
                Rectangle { x: 5; y: 11; width: 16; height: 8; radius: 2; color: "#0a2a48" }   // windscreen
                Rectangle { x: 5; y: 41; width: 16; height: 6; radius: 2; color: "#081f36" }   // rear screen
            }
            Text {   // shown only when the tire view is forced ON without TPMS data
                anchors.horizontalCenter: tireCar.horizontalCenter
                y: 21; visible: !root.tpmsLive
                text: "NO\nTPMS"; horizontalAlignment: Text.AlignHCenter; lineHeight: 0.85
                color: "#2d618c"; font.family: root.menuFont; font.bold: true; font.pixelSize: 6
            }

            Repeater {
                model: 4
                Item {
                    readonly property bool isRight: index % 2 === 1
                    readonly property bool isRear:  index >= 2
                    readonly property int  st:  root.tireArr("statuses", index, 0)
                    readonly property bool alarm: root.tpmsLive && root.tireArr("alarms", index, 0) > 0
                    // sensor battery low is only reported by the CAN receiver
                    readonly property bool lowBatt: root.tpmsLive && root.tp.source === "can"
                                                    && root.tireArr("lowBatteries", index, false) === true
                    readonly property bool hasP: root.tpmsLive && root.tireArr("pressures", index, -1) >= 0
                    // temperature band colour: blue cold, green in the window, orange hot
                    readonly property int band: hasP ? root.tireTempBand(index) : 0
                    readonly property color tempCol: band < 0 ? root.tireColCold : (band > 0 ? root.tireColHot : root.tireColOk)
                    readonly property color stateCol:
                        !root.tpmsLive ? "#081829"
                        : alarm        ? "#ff3344"
                        : st === 3     ? "#4a5a6c"
                        : !hasP        ? "#081829"
                        :                tempCol
                    readonly property color textCol:
                        alarm ? "#ff4444" : (st === 3 ? "#5f7389" : (st === 1 ? "#8aa5c7" : "#ffffff"))

                    // tire
                    Rectangle {
                        x: parent.isRight ? 103 : 74
                        y: parent.isRear ? 36 : 6
                        width: 7; height: 17; radius: 2
                        color: parent.stateCol
                        border.color: parent.lowBatt ? "#ffcc00" : "transparent"
                        border.width: parent.lowBatt ? 1.5 : 0
                        opacity: (parent.alarm && !root.blinkOn) ? 0.35 : ((parent.st === 1 && !parent.alarm) ? 0.55 : 1.0)
                    }
                    // pressure
                    Text {
                        x: parent.isRight ? 115 : 0; width: 54
                        y: parent.isRear ? 30 : 0
                        horizontalAlignment: parent.isRight ? Text.AlignLeft : Text.AlignRight
                        text: root.tirePressText(index)
                        color: parent.hasP ? parent.textCol : "#3d546e"
                        font.family: root.menuFont; font.bold: true; font.pixelSize: 14
                    }
                    // low sensor battery: small yellow battery on the temp line, outer edge
                    Item {
                        visible: parent.lowBatt
                        x: parent.isRight ? 170 : 0
                        y: (parent.isRear ? 46 : 16) + 3
                        width: 13; height: 6
                        Rectangle { x: 0; y: 0; width: 11; height: 6; radius: 1; color: "transparent"
                                    border.color: "#ffcc00"; border.width: 1.5 }               // body
                        Rectangle { x: 11; y: 2; width: 2; height: 2; color: "#ffcc00" }        // nub
                        Rectangle { x: 2; y: 2; width: 2; height: 2; color: "#ffcc00" }         // low charge
                    }
                    // temperature
                    Text {
                        x: parent.isRight ? 115 : 0; width: 54
                        y: parent.isRear ? 46 : 16
                        horizontalAlignment: parent.isRight ? Text.AlignLeft : Text.AlignRight
                        text: root.tireTempText(index)
                        color: parent.alarm ? "#ff7777" : (parent.st === 3 ? "#5f7389"
                               : (parent.band < 0 ? root.accentLabel : (parent.band > 0 ? "#ffaa44" : "#8aa5c7")))
                        font.family: root.menuFont; font.bold: true; font.pixelSize: 10
                    }
                }
            }
            // pressure unit tag under the car
            Text {
                anchors.horizontalCenter: tireCar.horizontalCenter; y: 24
                visible: root.tpmsLive
                text: root.tirePressUnits === 1 ? "BAR" : "PSI"
                color: "#2d618c"; font.family: root.menuFont; font.bold: true; font.pixelSize: 7
            }
        }

        // -------------------------------------------------------------
        // Bottom-Right: SPEED Pod (Exact Vertical Alignment with FUEL at y: 290)
        // -------------------------------------------------------------
        Item {
            id: speedPod
            x: 0; y: 298; width: 200; height: 124

            Text {
                anchors.top: parent.top; anchors.topMargin: 0
                anchors.horizontalCenter: parent.horizontalCenter
                text: "SPEED"
                color: root.accentLabel
                font.family: root.menuFont; font.bold: true; font.pixelSize: 14
                font.letterSpacing: 1
            }

            // Giant Speed Digits
            Text {
                id: speedDigits
                anchors.top: parent.top; anchors.topMargin: 16
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.engineOff ? "---" : String(root.speedShown)
                color: root.engineOff ? "#3d546e" : "#ffffff"
                font.family: root.menuFont; font.bold: true; font.pixelSize: 62
            }

            // Speed Unit (mph / kph)
            Text {
                anchors.top: speedDigits.bottom; anchors.topMargin: -6
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.speedUnit
                color: root.accentLabel
                font.family: root.menuFont; font.bold: true; font.pixelSize: 14
            }
        }
    }

    // =======================================================================
    //  BOTTOM BAR: BATTERY, TELLTALES, ODO / TRIP
    // =======================================================================
    Item {
        id: bottomBar
        anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right
        height: 52

        // Battery Voltage (Left)
        Item {
            x: 24; y: 14; width: 120; height: 26
            readonly property bool warn: root.batteryShown < root.batteryLow || root.batteryShown > root.batteryHigh

            // Battery Outline Icon
            Rectangle {
                x: 0; y: 3; width: 26; height: 15; color: "transparent"
                border.color: parent.warn ? "#ff4444" : root.accent; border.width: 1.5; radius: 1
            }
            Rectangle {
                x: 26; y: 7; width: 3; height: 7
                color: parent.warn ? "#ff4444" : root.accent
            }
            // Battery Voltage Text
            Text {
                x: 36; y: -2
                text: root.batteryShown > 0 ? root.batteryShown.toFixed(1) + "V" : "--.-V"
                color: parent.warn ? "#ff6666" : "#ffffff"
                font.family: root.menuFont; font.bold: true; font.pixelSize: 18
            }
        }

        // Telltale Icon Row (Center)
        Row {
            anchors.horizontalCenter: parent.horizontalCenter; anchors.verticalCenter: parent.verticalCenter
            spacing: 10
            Repeater {
                model: [
                    { src: "high_beam",            bit: 0x10 },
                    { src: "sidelight",            bit: 0x800 },
                    { src: "rear_fog",             bit: 0x08 },
                    { src: "brake_warning",        bit: 0x8000100 },
                    { src: "oil_pressure_warning", bit: 0x200 },
                    { src: "battery_warning",      bit: 0x02 },
                    { src: "seatbelt_warning",     bit: 0x400 },
                    { src: "abs_warning",          bit: 0x20000 },
                    { src: "tc_warning",           bit: 0x10000 },
                    { src: "mil_warning",          bit: 0x40000 },
                    { src: "airbag_warning",       bit: 0x8000 },
                    { src: "door_open",            bit: 0x4000 }
                ]
                Item {
                    height: 20
                    width: ttImg.width
                    readonly property bool isTc: modelData.src === "tc_warning"
                    readonly property bool tcOff: (root.inputs & 0x10000000) !== 0
                    Image {
                        id: ttImg
                        source: "assets/" + modelData.src + ".png"
                        height: 20
                        width: Math.min(32, implicitHeight > 0 ? 20 * implicitWidth / implicitHeight : 28)
                        fillMode: Image.PreserveAspectFit; smooth: true; antialiasing: true
                        opacity: (root.selfTest || (root.inputs & modelData.bit) || (parent.isTc && parent.tcOff)) ? 1.0 : 0.18
                    }
                }
            }
        }

        // Odometer & Trip (Right)
        Item {
            anchors.right: parent.right; anchors.rightMargin: 24
            anchors.verticalCenter: parent.verticalCenter
            width: 170; height: 38

            Text {
                anchors.right: parent.right; y: 0
                text: "ODO " + Math.floor(root.odometer * root.distFactor) + root.distUnit
                color: "#c9d6ee"; font.family: root.menuFont; font.bold: true; font.pixelSize: 14
            }
            Text {
                anchors.right: parent.right; y: 19
                text: "TRIP " + (Math.floor(root.tripmeter * root.distFactor * 10) / 10).toFixed(1) + root.distUnit
                color: "#8aa5c7"; font.family: root.menuFont; font.bold: true; font.pixelSize: 14
            }
        }
    }
    // ---- turn-signal arrows (top corners), blinking with the flasher relay ----
    // Inside the dash so they move with V-SHIFT, dim with NIGHTLIGHT and show in the
    // preview; 38 px tall so they clear the LIVE / PEAKS headers below them.
    Image {   // left indicator (inputsdata 0x40)
        source: "assets/left_indicator.png"
        x: 36; y: 38; height: 38; fillMode: Image.PreserveAspectFit; smooth: true
        visible: root.tLeftActive
    }
    Image {   // right indicator (inputsdata 0x80)
        source: "assets/right_indicator.png"
        anchors.right: parent.right; anchors.rightMargin: 36
        y: 38; height: 38; fillMode: Image.PreserveAspectFit; smooth: true
        visible: root.tRightActive
    }
    }   // end classicFace

    // =======================================================================
    //  LAYOUT = DDU 10: the genuine DDU 10 product page. Loaded only when
    //  selected; Left / Right (menu closed) switches to a second page with the
    //  live figures, odometer, trip and tires.
    // =======================================================================
    Loader {
        anchors.fill: parent
        active: root.layout === 1
        sourceComponent: Component {
          Item {
            id: ddu
            // =======================================================================
            //  ALARMS  (DDU 10 style: opaque box in front of the page, one message at
            //  a time, several active alarms rotate every 1.5 s)
            // =======================================================================
            readonly property bool booting: root.selfTest      // logo and lamp check during the power-on test
            readonly property bool engineRunning: !booting && root.rpm > 400

            // Quantico is the closest free match to the DDU 10 lettering, Sarpanch to its gear digit
            FontLoader { id: uiFontQ; source: "assets/Quantico-Regular.ttf" }
            FontLoader { id: uiFontS; source: "assets/Sarpanch-SemiBold.ttf" }
            readonly property string uiFont:   uiFontQ.status === FontLoader.Ready ? uiFontQ.name : "sans-serif"
            readonly property string gearFont: uiFontS.status === FontLoader.Ready ? uiFontS.name : "sans-serif"
            function fmtDeg(cVal, u) { return Math.round(u === 1 ? cVal * 9/5 + 32 : cVal) + "\u00B0"; }

            // Shift point has a small hysteresis so the LEDs and arc don't chatter
            property bool shiftNow: false
            function checkShift() {
                if (root.rpmDisplay >= root.rpmredline) shiftNow = true;
                else if (root.rpmDisplay < root.rpmredline - 100) shiftNow = false;
            }
            readonly property real rpmIn: root.rpmDisplay
            onRpmInChanged: checkShift()
            // rpm digits refresh at 10 Hz so they stay readable; the arc runs every frame
            property int rpmDigits: 0
            Timer { interval: 100; repeat: true; running: true; onTriggered: ddu.rpmDigits = Math.max(0, Math.round(root.rpmDisplay)) }
            readonly property var alarms: {
                var a = [];
                if (!engineRunning) return a;
                if ((root.inputs & 0x200) !== 0)      a.push("OIL PRESSURE");
                if (root.watertemp >= root.coolantHigh)    a.push("COOLANT " + root.fmtTemp(root.watertemp, root.tempunits));
                if (root.showOilTemp && root.oiltemp >= root.oilTempHigh) a.push("OIL TEMP " + root.fmtTemp(root.oiltemp, root.oilTempUnits));
                if (root.batteryShown > 0 && (root.batteryShown < root.batteryLow || root.batteryShown > root.batteryHigh))
                    a.push("BATTERY " + root.batteryShown.toFixed(1) + "V");
                for (var i = 0; i < 4; i++)
                    if (root.tpmsLive && root.tireArr("alarms", i, 0) > 0) { a.push("TIRE PRESSURE"); break; }
                return a;
            }
            readonly property bool alarmActive: alarms.length > 0
            property int alarmSlot: 0
            Timer { interval: 1500; repeat: true; running: ddu.alarms.length > 1; onTriggered: ddu.alarmSlot++ }

            // =======================================================================
            //  STATIC ARTWORK (rendered by tools/make_assets.py)
            //  Everything below shares its geometry: dial centre 400,246
            // =======================================================================
            Rectangle { anchors.fill: parent; color: "#000000" }
            Image { source: "assets/ddu_face.png"; width: 800; height: 480 }

            // =======================================================================
            //  LEDS  (10 top in 2-6-2 groups, 5 each side)
            //  Top: 6 green, 2 yellow, 2 red from 50 % of SHIFT RPM; all flash at it
            // =======================================================================
            property bool flashOn: true
            Timer {
                interval: 70; repeat: true; running: ddu.shiftNow
                onTriggered: ddu.flashOn = !ddu.flashOn
                onRunningChanged: ddu.flashOn = true
            }

            Repeater {
                model: 10
                Item {
                    visible: !root.hideShiftLights
                    readonly property real cx: 400 + (index - 4.5) * 37 + (index < 2 ? -31 : index > 7 ? 31 : 0)
                    x: cx - 22
                    y: 42 + Math.pow((cx - 400) / 198, 2) * 6 - 14
                    width: 44; height: 28
                    readonly property bool lit: ddu.booting
                        || (root.rpmDisplay >= root.rpmredline * (0.5 + 0.05 * (index + 1)) && ddu.flashOn)
                        || (ddu.shiftNow && ddu.flashOn)
                    Rectangle { anchors.centerIn: parent; width: 22; height: 8; radius: 1; color: "#3a3b42"; visible: !parent.lit }
                    Image {
                        visible: parent.lit
                        source: "assets/ddu_led_" + (index < 6 ? "green" : index < 8 ? "yellow" : "red") + ".png"
                    }
                }
            }
            Repeater {   // side LEDs: steady blue as on the DDU 10, all flash red on an alarm
                model: 10
                Item {
                    readonly property bool onLeft: index < 5
                    readonly property int  row:  index % 5
                    readonly property bool blue: row >= (onLeft ? 3 : 2)
                    readonly property bool lit:  ddu.alarmActive ? root.blinkOn : (blue || ddu.booting)
                    x: (onLeft ? 21 : 779) - 22
                    y: 130 + row * 31 - 14
                    width: 44; height: 28
                    Rectangle { anchors.centerIn: parent; width: 22; height: 7; radius: 1; color: "#3a3b42"; visible: !parent.lit }
                    Image { visible: parent.lit; source: ddu.alarmActive ? "assets/ddu_led_red.png" : "assets/ddu_led_blue.png" }
                }
            }

            // =======================================================================
            //  SHARED PARTS
            // =======================================================================
            // Smooth ring sector: one half-ring texture turned under two fixed clips,
            // so the sweep costs four quads and no repaint. Starts at 135 deg.
            Component {
                id: ringSweep
                Item {
                    property real   sweep: 0          // degrees, 0..360
                    property string art:   ""
                    property real   size:  0
                    width: 0; height: 0
                    rotation: 135; transformOrigin: Item.TopLeft
                    Item {
                        x: -width / 2; y: 0; width: parent.size; height: parent.size / 2; clip: true
                        Image {
                            source: parent.parent.art; y: -height / 2
                            width: parent.parent.size; height: width
                            smooth: true; antialiasing: true
                            visible: parent.parent.sweep > 0
                            rotation: Math.min(182, parent.parent.sweep) - 180
                        }
                    }
                    Item {
                        x: -width / 2; y: -height; width: parent.size; height: parent.size / 2; clip: true
                        visible: parent.sweep > 180
                        Image {
                            source: parent.parent.art; y: 0
                            width: parent.parent.size; height: width
                            smooth: true; antialiasing: true
                            rotation: parent.parent.sweep - 180
                        }
                    }
                }
            }

            // =======================================================================
            //  TACHOMETER  (0..RPM LIMIT over 270 deg)
            // =======================================================================
            Item {
                id: tach
                x: 400; y: 246
                readonly property real sweep: Math.max(0, Math.min(1, root.rpmDisplay / Math.max(1, root.rpmmax))) * 270

                Loader {
                    sourceComponent: ringSweep
                    onLoaded: {
                        item.size = 280;
                        item.sweep = Qt.binding(function() { return tach.sweep; });
                        item.art = Qt.binding(function() { return ddu.shiftNow ? "assets/ddu_arc_red.png" : "assets/ddu_arc_blue.png"; });
                    }
                }
                Item {   // white pointer on the leading edge
                    rotation: 135 + tach.sweep; transformOrigin: Item.TopLeft
                    Image { source: "assets/ddu_needle.png"; x: 69; y: -4; smooth: true; antialiasing: true }
                }

                Repeater {   // major ticks each 1000 rpm, minor each 250
                    model: Math.floor(root.rpmmax / 250) + 1
                    Item {
                        readonly property bool major: index % 4 === 0
                        rotation: 135 + index * 250 / root.rpmmax * 270; transformOrigin: Item.TopLeft
                        Rectangle {
                            x: parent.major ? 129 : 131; y: -height / 2
                            width: parent.major ? 11 : 6; height: parent.major ? 3 : 1.5
                            color: "#f4f7fa"; antialiasing: true
                        }
                    }
                }
                Repeater {
                    model: root.hideTachNums ? 0 : Math.floor(root.rpmmax / 1000) + 1
                    Text {
                        readonly property real a: (135 + index * 1000 / root.rpmmax * 270) * Math.PI / 180
                        x: 153 * Math.cos(a) - width / 2; y: 153 * Math.sin(a) - height / 2
                        text: index; color: "#f4f7fa"
                        font.family: ddu.uiFont; font.pixelSize: 16
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.left; y: -51
                    text: ddu.rpmDigits; color: "#ffffff"
                    font.family: ddu.uiFont; font.pixelSize: 35
                }
                Text {
                    anchors.horizontalCenter: parent.left; y: -14
                    text: "rpm"; color: "#ffffff"
                    font.family: ddu.uiFont; font.pixelSize: 22
                }
            }

            Text {   // gear, narrowed to the DDU 10 digit shape
                id: gearText
                anchors.horizontalCenter: parent.horizontalCenter
                y: 341 - height / 2
                text: root.gearLabel; color: "#ffffff"
                font.family: ddu.gearFont; font.weight: Font.DemiBold; font.pixelSize: 124
                transform: Scale { origin.x: gearText.width / 2; xScale: 0.82 }
            }

            // =======================================================================
            //  FUEL + SPEED (shown on every page)
            // =======================================================================
            Text { x: 72; y: 301; text: "FUEL"; color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 16 }
            Item {
                id: fuelGauge
                x: 156; y: 364
                readonly property bool warn: root.fuelLevel < root.fuelLow
                readonly property real sweep: Math.max(0, Math.min(100, root.fuelLevel)) / 100 * 280
                Loader {
                    sourceComponent: ringSweep
                    onLoaded: {
                        item.size = 112;
                        item.sweep = Qt.binding(function() { return fuelGauge.sweep; });
                        item.art = Qt.binding(function() { return fuelGauge.warn ? "assets/ddu_fuel_red.png" : "assets/ddu_fuel_blue.png"; });
                    }
                }
                Item {
                    rotation: 135 + fuelGauge.sweep; transformOrigin: Item.TopLeft
                    Image { source: "assets/ddu_needle.png"; x: 30; y: -3; width: 24; height: 6; smooth: true; antialiasing: true }
                }
                Row {
                    anchors.horizontalCenter: parent.left
                    y: -15
                    Text { id: fuelNum; text: Math.round(root.fuelLevel); color: fuelGauge.warn ? "#ff5a5a" : "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 24 }
                    Text { anchors.baseline: fuelNum.baseline; text: "%"; color: fuelNum.color; font.family: ddu.uiFont; font.pixelSize: 14 }
                }
            }

            Text { x: 594; y: 301; text: "SPEED"; color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 16 }
            Text {
                anchors.horizontalCenter: speedUnitText.horizontalCenter; y: 326
                text: root.speedShown; color: "#ffffff"
                font.family: ddu.uiFont; font.pixelSize: 52
            }
            Text { id: speedUnitText; x: 643 - width / 2; y: 382; text: root.speedUnit; color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 22 }

            // =======================================================================
            //  PAGE 1 LEFT: TEMP bars (oil, coolant) and live lambda
            // =======================================================================
            Text {
                x: 66; y: 66
                text: root.dduPage === 0 ? "TEMP" : "SENSORS"
                color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 17
            }

            Repeater {
                model: [ { kind: "oil", y: 115 }, { kind: "coolant", y: 170 }, { kind: "lambda", y: 225 } ]
                Item {
                    id: bar
                    x: 92; y: modelData.y; width: 142; height: 24
                    readonly property bool oil: modelData.kind === "oil"
                    readonly property bool lam: modelData.kind === "lambda"
                    visible: root.dduPage === 0 && (oil ? root.showOilTemp : lam ? root.showAfr : true)
                    // lambda runs on a fixed 0.80 .. 1.20 scale; its limits only set the warning
                    readonly property real val:  lam ? root.afr / 14.7 : oil ? root.oiltemp     : root.watertemp
                    readonly property real low:  lam ? 0.80            : oil ? root.oilTempLow  : root.coolantLow
                    readonly property real high: lam ? 1.20            : oil ? root.oilTempHigh : root.coolantHigh
                    readonly property real frac: Math.max(0, Math.min(1, (val - low) / (lam ? 0.40 : Math.max(1, high - low))))
                    readonly property bool warn: lam ? ddu.engineRunning && (val < root.afrLow || val > root.afrHigh) : val >= high

                    Text {
                        readonly property bool sym: bar.lam && root.afrSource === 1
                        visible: bar.lam
                        anchors.right: parent.left; anchors.rightMargin: sym ? 11 : 8; anchors.verticalCenter: parent.verticalCenter
                        text: sym ? "\u03BB" : "AFR"
                        color: "#ffffff"; font.family: sym ? root.menuFont : ddu.uiFont; font.pixelSize: sym ? 22 : 14
                    }
                    Image {
                        visible: !bar.lam
                        source: bar.oil ? "assets/ddu_oil.png" : "assets/ddu_thermo.png"
                        anchors.right: parent.left; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                    }

                    Repeater {   // soft glow above and below the rails
                        model: 2
                        Rectangle {
                            x: -4; width: bar.width + 8; height: 8
                            y: index === 0 ? -6 : bar.height - 2
                            opacity: 0.5
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#00104060" }
                                GradientStop { position: 0.5; color: bar.warn ? "#90801020" : "#90106a94" }
                                GradientStop { position: 1.0; color: "#00104060" }
                            }
                        }
                    }
                    Rectangle { x: -2; y: -2; width: parent.width + 4; height: 1; color: bar.warn ? "#ff7a7a" : "#7fd0ee" }
                    Rectangle { x: -2; y: parent.height + 1; width: parent.width + 4; height: 1; color: bar.warn ? "#ff7a7a" : "#7fd0ee" }
                    Repeater {
                        model: 28
                        Rectangle {
                            x: index * 5.2; y: 1; width: 2; height: 22
                            color: index / 27 <= bar.frac ? (bar.warn ? "#ff3038" : "#1e90e6") : "#0a2f4a"
                        }
                    }
                    Rectangle { x: parent.width * bar.frac - 4; y: -7; width: 8; height: 38; radius: 3; color: bar.warn ? "#ff3038" : "#22b4ee"; opacity: 0.4 }
                    Rectangle { x: parent.width * bar.frac - 2; y: -6; width: 4; height: 36; color: bar.warn ? "#ffd0d0" : "#a8ecff" }
                    Text { x: -1; y: 29; text: bar.lam ? ddu.peakAfrText(0.80 * 14.7) : "C"; color: "#d5dde4"; font.family: ddu.uiFont; font.pixelSize: 9 }
                    Text { anchors.right: parent.right; y: 29; text: bar.lam ? ddu.peakAfrText(1.20 * 14.7) : "H"; color: "#d5dde4"; font.family: ddu.uiFont; font.pixelSize: 9 }
                    Text {   // live reading
                        visible: bar.lam
                        anchors.horizontalCenter: parent.horizontalCenter; y: 29
                        text: ddu.peakAfrText(root.afr); color: bar.warn ? "#ff5a5a" : "#ffffff"
                        font.family: ddu.uiFont; font.pixelSize: 16
                    }
                }
            }

            // =======================================================================
            //  PAGE 1 RIGHT: PEAKS, in the DDU 10 lap-times panel
            // =======================================================================
            Text {
                anchors.right: parent.right; anchors.rightMargin: 58; y: 66
                text: root.dduPage === 0 ? "PEAKS" : "TRIP"
                color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 17
            }

            function peakAfrText(v) { return root.afrSource === 1 ? (v / 14.7).toFixed(2) : v.toFixed(1); }
            function peakSpeedText(v) { return String(Math.round(v * root.speedFactor)); }

            Item {
                anchors.fill: parent
                visible: root.dduPage === 0
                Text { x: 636; width: 46; y: 99; horizontalAlignment: Text.AlignRight; text: "LOW";  color: "#4cc4ee"; font.family: ddu.uiFont; font.pixelSize: 10 }
                Text { x: 690; width: 58; y: 99; horizontalAlignment: Text.AlignRight; text: "HIGH"; color: "#4cc4ee"; font.family: ddu.uiFont; font.pixelSize: 10 }
                Repeater {
                    model: 4     // fixed rows; only the texts rebind as values move
                    Item {
                        readonly property var r: index === 0 ? ({ label: "RPM",   cy: 133,
                          lo: root.peakRpmMin < 1e8 ? String(Math.round(root.peakRpmMin)) : "--",
                          hi: root.peakRpm > 0 ? String(Math.round(root.peakRpm)) : "--", warn: false })
                            : index === 1 ? ({ label: "SPEED", cy: 172,
                          lo: root.peakSpeedMin < 1e8 ? ddu.peakSpeedText(root.peakSpeedMin) : "--",
                          hi: root.peakSpeed > 0 ? ddu.peakSpeedText(root.peakSpeed) : "--", warn: false })
                            : index === 2 ? ({ label: "OIL",   cy: 211,
                          lo: root.peakOilTempMin < 1e8 ? ddu.fmtDeg(root.peakOilTempMin, root.oilTempUnits) : "--",
                          hi: root.peakOilTemp > -1e8 ? ddu.fmtDeg(root.peakOilTemp, root.oilTempUnits) : "--",
                          warn: root.peakOilTemp >= root.oilTempHigh })
                            : ({ label: root.afrSource === 1 ? "LAMBDA" : "AFR", cy: 251,
                          lo: root.peakAfrMin < 1e8 ? ddu.peakAfrText(root.peakAfrMin) : "--",
                          hi: root.peakAfrMax > -1e8 ? ddu.peakAfrText(root.peakAfrMax) : "--", warn: false })
                        y: r.cy
                        Text { x: 588; anchors.verticalCenter: parent.top; text: r.label; color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 13 }
                        Text { x: 632; width: 50; anchors.verticalCenter: parent.top; horizontalAlignment: Text.AlignRight; text: r.lo; color: "#4cc4ee"; font.family: ddu.uiFont; font.pixelSize: 14 }
                        Text { x: 688; width: 60; anchors.verticalCenter: parent.top; horizontalAlignment: Text.AlignRight; text: r.hi; color: r.warn ? "#ff5a5a" : "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 20 }
                    }
                }
            }

            // =======================================================================
            //  PAGE 2: live sensor figures, odometer and trip (Left / Right to switch)
            // =======================================================================
            Item {
                anchors.fill: parent
                visible: root.dduPage === 1
                Repeater {
                    model: 5     // fixed rows; only the texts rebind as values move
                    Item {
                        readonly property var r: index === 0 ? ({ label: "OIL TEMP", show: root.showOilTemp, val: root.fmtTemp(root.oiltemp, root.oilTempUnits),    warn: root.oiltemp >= root.oilTempHigh })
                            : index === 1 ? ({ label: "COOLANT", show: true,             val: root.fmtTemp(root.watertemp, root.tempunits),     warn: root.watertemp >= root.coolantHigh })
                            : index === 2 ? ({ label: "OIL PRESS", show: root.showOilPress, val: root.fmtPress(root.oilPressShown, root.oilPressUnits),
                                               warn: (ddu.engineRunning && root.oilpress < root.oilPressLow) || root.oilpress > root.oilPressHigh })
                            : index === 3 ? ({ label: root.afrSource === 1 ? "LAMBDA" : "AFR", show: root.showAfr, val: ddu.peakAfrText(root.afr),
                          warn: ddu.engineRunning && (root.afr / 14.7 < root.afrLow || root.afr / 14.7 > root.afrHigh) })
                            : ({ label: "BATTERY", show: true, val: root.batteryShown > 0 ? root.batteryShown.toFixed(1) + "V" : "--",
                          warn: root.batteryShown > 0 && (root.batteryShown < root.batteryLow || root.batteryShown > root.batteryHigh) })
                        y: 118 + index * 35
                        visible: r.show
                        Text { x: 66; anchors.verticalCenter: parent.top; text: r.label; color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 13 }
                        Text { x: 146; width: 84; anchors.verticalCenter: parent.top; horizontalAlignment: Text.AlignRight; text: r.val; color: r.warn ? "#ff5a5a" : "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 19 }
                    }
                }
                Text { x: 588; y: 133 - height / 2; text: "ODO"; color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 13 }
                Text { x: 628; width: 120; y: 133 - height / 2; horizontalAlignment: Text.AlignRight; text: Math.floor(root.odometer * root.distFactor) + root.distUnit; color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 17 }
                Text { x: 588; y: 172 - height / 2; text: "TRIP"; color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 13 }
                Text { x: 628; width: 120; y: 172 - height / 2; horizontalAlignment: Text.AlignRight; text: (Math.floor(root.tripmeter * root.distFactor * 10) / 10).toFixed(1) + root.distUnit; color: "#4cc4ee"; font.family: ddu.uiFont; font.pixelSize: 17 }

                Repeater {   // tires: FL FR / RL RR, coloured as in the classic view
                    model: root.showTires ? 4 : 0
                    Item {
                        x: 588 + (index % 2) * 84; y: 198 + (index >= 2 ? 40 : 0); width: 76; height: 36
                        readonly property bool alarm: root.tpmsLive && root.tireArr("alarms", index, 0) > 0
                        readonly property bool known: root.tpmsLive && root.tireArr("pressures", index, -1) >= 0
                        readonly property bool stale: root.tireArr("statuses", index, 0) === 3
                        readonly property int  band:  known ? root.tireTempBand(index) : 0
                        Rectangle {
                            x: 0; y: 5; width: 6; height: 26; radius: 2
                            color: parent.alarm ? "#ff3344" : (!parent.known || parent.stale) ? "#4a5a6c"
                                 : parent.band < 0 ? root.tireColCold : parent.band > 0 ? root.tireColHot : root.tireColOk
                            opacity: parent.alarm && !root.blinkOn ? 0.35 : 1
                        }
                        Text { x: 13; y: 0;  text: root.tirePressText(index); color: parent.alarm ? "#ff5a5a" : parent.known && !parent.stale ? "#ffffff" : "#5f7389"; font.family: ddu.uiFont; font.pixelSize: 17 }
                        Text { x: 13; y: 20; text: root.tireTempText(index);  color: "#4cc4ee"; font.family: ddu.uiFont; font.pixelSize: 11 }
                    }
                }
            }

            // =======================================================================
            //  STARTUP LOGO, then the telltales in front of it for their bulb check
            // =======================================================================
            Rectangle {
                x: 40; y: 62; width: 720; height: 418; color: "#000000"
                visible: ddu.booting
                Image { source: "assets/ddu_splash.png"; anchors.horizontalCenter: parent.horizontalCenter; y: 136 }
            }

            Row {   // telltales: dark until lit, like the DDU 10 bezel
                anchors.horizontalCenter: parent.horizontalCenter; y: 448
                spacing: 10
                Repeater {
                    model: [
                        { src: "high_beam",            bit: 0x10 },
                        { src: "sidelight",            bit: 0x800 },
                        { src: "rear_fog",             bit: 0x08 },
                        { src: "brake_warning",        bit: 0x8000100 },
                        { src: "oil_pressure_warning", bit: 0x200 },
                        { src: "battery_warning",      bit: 0x02 },
                        { src: "seatbelt_warning",     bit: 0x400 },
                        { src: "abs_warning",          bit: 0x20000 },
                        { src: "tc_warning",           bit: 0x10000 | 0x10000000 },   // active or switched off
                        { src: "mil_warning",          bit: 0x40000 },
                        { src: "airbag_warning",       bit: 0x8000 },
                        { src: "door_open",            bit: 0x4000 }
                    ]
                    Image {
                        source: "assets/" + modelData.src + ".png"
                        height: 22
                        width: Math.min(32, implicitHeight > 0 ? 22 * implicitWidth / implicitHeight : 28)
                        fillMode: Image.PreserveAspectFit; smooth: true
                        opacity: (ddu.booting || (root.inputs & modelData.bit) !== 0) ? 1 : 0
                    }
                }
            }

            Rectangle {   // alarm box
                x: 307; y: 397; width: 186; height: 38; radius: 3
                visible: ddu.alarmActive
                color: root.blinkOn ? "#d8101c" : "#5a060c"
                border.color: "#ffffff"; border.width: 1.5
                Text {
                    anchors.centerIn: parent
                    text: ddu.alarmActive ? ddu.alarms[ddu.alarmSlot % ddu.alarms.length] : ""
                    color: "#ffffff"; font.family: ddu.uiFont; font.pixelSize: 18
                }
            }

            Image {   // turn signals, small enough to clear the panel headers
                source: "assets/left_indicator.png"
                x: 48; y: 32; height: 30; fillMode: Image.PreserveAspectFit; smooth: true
                visible: root.tLeftActive
            }
            Image {
                source: "assets/right_indicator.png"
                anchors.right: parent.right; anchors.rightMargin: 48
                y: 32; height: 30; fillMode: Image.PreserveAspectFit; smooth: true
                visible: root.tRightActive
            }
          }
        }
    }
        }   // end dashShift
        // ---- NIGHTLIGHT dimmer: inside dashView so it shows in the preview; brightness %
        Rectangle {
            anchors.fill: parent
            color: "#000000"
            opacity: (100 - root.nightlight) / 100 * 0.8
            visible: root.nightlight < 100
        }
    }   // ---- end dashView (live-preview source)

    // =======================================================================
    //  FILEIO & CONFIG PERSISTENCE
    // =======================================================================
    FileIO { id: cfg; source: root.cfgPath }
    property string cfgPath: "/opt/IC7/screen_configs/DDUDash.txt"
    property var cfgCandidates: [
        "/opt/Garw_IC7/screen_configs/DDUDash.txt",
        "/opt/IC7/screen_configs/DDUDash.txt",
        "/home/root/DDUDash.txt"
    ]

    function rline(i) {
        cfg.openforreading();
        var s = cfg.readopenfile(i);
        cfg.close();
        return s;
    }
    function resolveCfgPath() {
        var i, s;
        for (i = 0; i < root.cfgCandidates.length; i++) {
            root.cfgPath = root.cfgCandidates[i];
            s = rline(0);
            if (s !== "" && s !== undefined && s !== null) return;
        }
        for (i = 0; i < root.cfgCandidates.length; i++) {
            root.cfgPath = root.cfgCandidates[i];
            saveConfig();
            s = rline(0);
            if (s !== "" && s !== undefined && s !== null) return;
        }
        root.cfgPath = root.cfgCandidates[root.cfgCandidates.length - 1];
    }
    // Config is stored as key=value lines (hand-editable, order-independent). An
    // older positional DDUDash.txt is detected (no "=") and read once, then rewritten
    // in the new format on the next save, so existing files migrate.
    function loadConfig() {
        function pI(s, def) { return (s !== "" && s !== undefined && s !== null) ? parseInt(s)   : def; }
        function pF(s, def) { return (s !== "" && s !== undefined && s !== null) ? parseFloat(s) : def; }
        var map = {}, any = false, sawEq = false, i, s, eq;
        for (i = 0; i < 60; i++) {
            s = rline(i);
            if (s === "" || s === undefined || s === null) break;
            any = true;
            eq = String(s).indexOf("=");
            if (eq > 0) { sawEq = true; map[String(s).slice(0, eq).trim()] = String(s).slice(eq + 1).trim(); }
        }
        if (!any) return false;
        if (sawEq) {
            function gI(k, def) { return (k in map) ? pI(map[k], def) : def; }
            function gF(k, def) { return (k in map) ? pF(map[k], def) : def; }
            function gB(k, def) { return (k in map) ? (pI(map[k], def ? 1 : 0) !== 0) : def; }
            root.red            = gI("red",            root.red);
            root.green          = gI("green",          root.green);
            root.blue           = gI("blue",           root.blue);
            root.rpmredline     = gI("rpmredline",     root.rpmredline);
            root.rpmmax         = gI("rpmmax",         root.rpmmax);
            root.rpmDamp        = gI("rpmDamp",        root.rpmDamp);
            root.speedunits     = gI("speedunits",     root.speedunits);
            root.distunits      = gI("distunits",      root.distunits);
            root.coolantHigh    = gF("coolantHigh",    root.coolantHigh);
            root.coolantLow     = gF("coolantLow",     root.coolantLow);
            root.tempunits      = gI("tempunits",      root.tempunits);
            root.fuelHigh       = gI("fuelHigh",       root.fuelHigh);
            root.fuelLow        = gI("fuelLow",        root.fuelLow);
            root.fuelDamp       = gI("fuelDamp",       root.fuelDamp);
            root.oilTempHigh    = gF("oilTempHigh",    root.oilTempHigh);
            root.oilTempLow     = gF("oilTempLow",     root.oilTempLow);
            root.oilTempUnits   = gI("oilTempUnits",   root.oilTempUnits);
            root.oilPressHigh   = gF("oilPressHigh",   root.oilPressHigh);
            root.oilPressLow    = gF("oilPressLow",    root.oilPressLow);
            root.oilPressUnits  = gI("oilPressUnits",  root.oilPressUnits);
            root.batteryHigh    = gF("batteryHigh",    root.batteryHigh);
            root.batteryLow     = gF("batteryLow",     root.batteryLow);
            root.layout         = gI("layout", root.layout) === 1 ? 1 : 0;
            root.batteryOffset  = Math.round(Math.max(-2, Math.min(2, gF("batteryOffset", root.batteryOffset))) * 10) / 10;
            root.afrHigh        = gF("afrHigh",        root.afrHigh);
            root.afrLow         = gF("afrLow",         root.afrLow);
            root.nightlight     = gI("nightlight",     root.nightlight);
            root.afrSource      = gI("afrSource",      root.afrSource);
            root.placementSwap     = gB("placementSwap",     root.placementSwap);
            root.hideTachNums      = gB("hideTachNums",      root.hideTachNums);
            root.hideShiftLights   = gB("hideShiftLights",   root.hideShiftLights);
            root.showPeakGauge     = gB("showPeakGauge",     root.showPeakGauge);
            root.peakGaugePosition = gI("peakGaugePosition", root.peakGaugePosition);
            root.peakShowRpm       = gB("peakShowRpm",       root.peakShowRpm);
            root.peakShowSpeed     = gB("peakShowSpeed",     root.peakShowSpeed);
            root.peakShowAfr       = gB("peakShowAfr",       root.peakShowAfr);
            root.peakShowOilTemp   = gB("peakShowOilTemp",   root.peakShowOilTemp);
            root.peakShowOilPress  = gB("peakShowOilPress",  root.peakShowOilPress);
            root.peakShowCoolant   = gB("peakShowCoolant",   root.peakShowCoolant);
            root.vShift         = gI("vShift",         root.vShift);
            root.tireShow       = Math.max(0, Math.min(2, gI("tireShow",       root.tireShow)));
            root.tirePressUnits = gI("tirePressUnits", root.tirePressUnits) === 1 ? 1 : 0;
            root.tireTempUnits  = gI("tireTempUnits",  root.tireTempUnits)  === 1 ? 1 : 0;
            root.tireTempCold   = Math.max(0,  Math.min(80,  gI("tireTempCold", root.tireTempCold)));
            root.tireTempHot    = Math.max(root.tireTempCold + 5, Math.min(150, gI("tireTempHot", root.tireTempHot)));
            return true;
        }
        // ---- migration: no "=" seen -> read the old positional schema once ----
        root.red          = pI(rline(0),   root.red);
        root.green        = pI(rline(1),   root.green);
        root.blue         = pI(rline(2),   root.blue);
        root.rpmredline   = pI(rline(3),   root.rpmredline);
        root.rpmmax       = pI(rline(4),   root.rpmmax);
        root.rpmDamp      = pI(rline(5),   root.rpmDamp);
        root.speedunits   = pI(rline(6),   root.speedunits);
        root.distunits    = pI(rline(7),   root.distunits);
        root.coolantHigh  = pF(rline(8),   root.coolantHigh);
        root.coolantLow   = pF(rline(9),   root.coolantLow);
        root.tempunits    = pI(rline(10),  root.tempunits);
        root.fuelHigh     = pI(rline(11),  root.fuelHigh);
        root.fuelLow      = pI(rline(12),  root.fuelLow);
        root.fuelDamp     = pI(rline(13),  root.fuelDamp);
        root.oilTempHigh  = pF(rline(14),  root.oilTempHigh);
        root.oilTempLow   = pF(rline(15),  root.oilTempLow);
        root.oilTempUnits = pI(rline(16),  root.oilTempUnits);
        root.oilPressHigh = pF(rline(17),  root.oilPressHigh);
        root.oilPressLow  = pF(rline(18),  root.oilPressLow);
        root.oilPressUnits= pI(rline(19),  root.oilPressUnits);
        root.batteryHigh  = pF(rline(20),  root.batteryHigh);
        root.batteryLow   = pF(rline(21),  root.batteryLow);
        root.afrHigh      = pF(rline(22),  root.afrHigh);
        root.afrLow       = pF(rline(23),  root.afrLow);
        root.nightlight   = pI(rline(24),  root.nightlight);
        root.afrSource    = pI(rline(25),  root.afrSource);
        root.placementSwap    = pI(rline(26), root.placementSwap ? 1 : 0) !== 0;
        root.hideTachNums     = pI(rline(27), root.hideTachNums ? 1 : 0) !== 0;
        root.hideShiftLights  = pI(rline(28), root.hideShiftLights ? 1 : 0) !== 0;
        root.showPeakGauge    = pI(rline(29), root.showPeakGauge ? 1 : 0) !== 0;
        root.peakGaugePosition= pI(rline(30), root.peakGaugePosition);
        root.peakShowRpm      = pI(rline(31), root.peakShowRpm      ? 1 : 0) !== 0;
        root.peakShowSpeed    = pI(rline(32), root.peakShowSpeed    ? 1 : 0) !== 0;
        root.peakShowAfr      = pI(rline(33), root.peakShowAfr      ? 1 : 0) !== 0;
        root.peakShowOilTemp  = pI(rline(34), root.peakShowOilTemp  ? 1 : 0) !== 0;
        root.peakShowOilPress = pI(rline(35), root.peakShowOilPress ? 1 : 0) !== 0;
        root.peakShowCoolant  = pI(rline(36), root.peakShowCoolant  ? 1 : 0) !== 0;
        root.vShift           = pI(rline(37), root.vShift);
        return true;
    }
    function saveConfig() {
        try {
            var out =
                "red="              + root.red                    + "\n" +
                "green="            + root.green                  + "\n" +
                "blue="             + root.blue                   + "\n" +
                "rpmredline="       + root.rpmredline             + "\n" +
                "rpmmax="           + root.rpmmax                 + "\n" +
                "rpmDamp="          + root.rpmDamp                + "\n" +
                "speedunits="       + root.speedunits             + "\n" +
                "distunits="        + root.distunits              + "\n" +
                "coolantHigh="      + root.coolantHigh.toFixed(1) + "\n" +
                "coolantLow="       + root.coolantLow.toFixed(1)  + "\n" +
                "tempunits="        + root.tempunits              + "\n" +
                "fuelHigh="         + root.fuelHigh               + "\n" +
                "fuelLow="          + root.fuelLow                + "\n" +
                "fuelDamp="         + root.fuelDamp               + "\n" +
                "oilTempHigh="      + root.oilTempHigh.toFixed(1) + "\n" +
                "oilTempLow="       + root.oilTempLow.toFixed(1)  + "\n" +
                "oilTempUnits="     + root.oilTempUnits           + "\n" +
                "oilPressHigh="     + root.oilPressHigh.toFixed(1)+ "\n" +
                "oilPressLow="      + root.oilPressLow.toFixed(1) + "\n" +
                "oilPressUnits="    + root.oilPressUnits          + "\n" +
                "batteryHigh="      + root.batteryHigh.toFixed(1) + "\n" +
                "batteryLow="       + root.batteryLow.toFixed(1)  + "\n" +
                "batteryOffset="    + root.batteryOffset.toFixed(1) + "\n" +
                "afrHigh="          + root.afrHigh.toFixed(2)     + "\n" +
                "afrLow="           + root.afrLow.toFixed(2)      + "\n" +
                "nightlight="       + root.nightlight             + "\n" +
                "afrSource="        + root.afrSource              + "\n" +
                "placementSwap="    + (root.placementSwap ? 1 : 0)    + "\n" +
                "hideTachNums="     + (root.hideTachNums ? 1 : 0)     + "\n" +
                "hideShiftLights="  + (root.hideShiftLights ? 1 : 0)  + "\n" +
                "showPeakGauge="    + (root.showPeakGauge ? 1 : 0)    + "\n" +
                "peakGaugePosition="+ root.peakGaugePosition          + "\n" +
                "peakShowRpm="      + (root.peakShowRpm ? 1 : 0)      + "\n" +
                "peakShowSpeed="    + (root.peakShowSpeed ? 1 : 0)    + "\n" +
                "peakShowAfr="      + (root.peakShowAfr ? 1 : 0)      + "\n" +
                "peakShowOilTemp="  + (root.peakShowOilTemp ? 1 : 0)  + "\n" +
                "peakShowOilPress=" + (root.peakShowOilPress ? 1 : 0) + "\n" +
                "peakShowCoolant="  + (root.peakShowCoolant ? 1 : 0)  + "\n" +
                "vShift="           + root.vShift                 + "\n" +
                "layout="           + root.layout                 + "\n" +
                "tireShow="         + root.tireShow               + "\n" +
                "tirePressUnits="   + root.tirePressUnits         + "\n" +
                "tireTempUnits="    + root.tireTempUnits          + "\n" +
                "tireTempCold="     + root.tireTempCold           + "\n" +
                "tireTempHot="      + root.tireTempHot            + "\n";
            cfg.open();
            cfg.writetoopenfile(out);
            cfg.close();
        } catch (e) { console.log("DDUDash: could not write config (" + e + ")"); }
    }

    Component.onCompleted: {
        if (root.d) { try { root.d.DISABLE_WARNING_OVERLAY = "YES_WARNINGS_HANDLED_LOCALLY"; } catch (e) {} }
        resolveCfgPath();
        if (!loadConfig()) saveConfig();
        root.rpmmax     = Math.max(6000, Math.min(12000, Math.round(root.rpmmax / 1000) * 1000));
        root.rpmredline = Math.max(2000, Math.min(12000, root.rpmredline));
        fuelDisplay = fuel;
        fuelFiltered = fuel;   // seed the trimmed-mean filter
        oilPressShown = oilpress;
        bootSweep.start();
    }

    // =======================================================================
    //  D-PAD INPUT & SETTINGS MENU SYSTEM (250 RPM integer steps)
    // =======================================================================
    function udp()    { return (root.d && root.d.udp_packetdata !== undefined) ? root.d.udp_packetdata : 0; }
    function dUp()    { return ((root.inputs & 0x20) !== 0)       || ((udp() & 0x01) !== 0); }
    function dDown()  { return ((root.inputs & 0x2000) !== 0)     || ((udp() & 0x02) !== 0); }
    function dLeft()  { return ((root.inputs & 0x20000000) !== 0) || ((udp() & 0x04) !== 0); }
    function dRight() { return ((root.inputs & 0x40000000) !== 0) || ((udp() & 0x08) !== 0); }

    property bool menuOpen: false
    property int  sel: 0
    property int  settingsRev: 0
    property real pulse: 0
    property bool pUp: false
    property bool pDown: false
    property bool pLeft: false
    property bool pRight: false
    property int  upHold: 0
    property int  downHold: 0
    property bool upArmed: false
    property bool downArmed: false

    readonly property var menuRows: [
        { k: "red",           label: "RED" },
        { k: "green",         label: "GREEN" },
        { k: "blue",          label: "BLUE" },
        { k: "rpmredline",    label: "SHIFT RPM" },
        { k: "rpmmax",        label: "RPM LIMIT" },
        { k: "rpmDamp",       label: "RPM DAMPING" },
        { k: "speedunits",    label: "SPEED UNITS" },
        { k: "distunits",     label: "DIST UNITS" },
        { k: "coolantHigh",   label: "COOLANT HIGH" },
        { k: "coolantLow",    label: "COOLANT LOW" },
        { k: "tempunits",     label: "COOLANT UNITS" },
        { k: "fuelHigh",      label: "FUEL HIGH" },
        { k: "fuelLow",       label: "FUEL LOW" },
        { k: "fuelDamp",      label: "FUEL DAMP" },
        { k: "oilTempHigh",   label: "OIL TEMP HIGH" },
        { k: "oilTempLow",    label: "OIL TEMP LOW" },
        { k: "oilTempUnits",  label: "OIL TEMP UNITS" },
        { k: "oilPressHigh",  label: "OIL PRESS HIGH" },
        { k: "oilPressLow",   label: "OIL PRESS LOW" },
        { k: "oilPressUnits", label: "OIL PRESS UNITS" },
        { k: "batteryHigh",   label: "BATTERY HIGH" },
        { k: "batteryLow",    label: "BATTERY LOW" },
        { k: "batteryOffset", label: "BATTERY OFFSET" },
        { k: "afrHigh",       label: "AFR HIGH" },
        { k: "afrLow",        label: "AFR LOW" },
        { k: "afrSource",     label: "AFR DISPLAY" },
        { k: "tireShow",      label: "TIRES" },
        { k: "tirePressUnits",label: "TIRE PRESS UNITS" },
        { k: "tireTempUnits", label: "TIRE TEMP UNITS" },
        { k: "tireTempCold",  label: "TIRE TEMP COLD" },
        { k: "tireTempHot",   label: "TIRE TEMP HOT" },
        { k: "nightlight",    label: "NIGHTLIGHT" },
        { k: "vshift",        label: "V-SHIFT" },
        { k: "layout",        label: "LAYOUT" },
        { k: "exit",          label: "EXIT & SAVE" }
    ]

    // limits are stored in C / PSI and shown in the unit selected for that gauge
    function limTemp(c, u)  { return u === 1 ? Math.round(c * 9/5 + 32) + " F" : Math.round(c) + " C"; }
    function limPress(psi)  { return root.oilPressUnits === 1 ? (psi / 14.5038).toFixed(2) + " BAR" : Math.round(psi) + " PSI"; }

    function getVal(k) {
        if (k === "layout")        return root.layout === 1 ? "DDU 10" : "CLASSIC";
        if (k === "red")           return String(root.red);
        if (k === "green")         return String(root.green);
        if (k === "blue")          return String(root.blue);
        if (k === "rpmredline")    return String(Math.round(root.rpmredline));
        if (k === "rpmmax")        return String(Math.round(root.rpmmax));
        if (k === "rpmDamp")       return String(root.rpmDamp);
        if (k === "speedunits")    return root.speedunits === 0 ? "KM/H" : "MPH";
        if (k === "distunits")     return root.distunits === 0 ? "KM" : (root.distunits === 1 ? "MILES" : "AUTO");
        if (k === "coolantHigh")   return root.limTemp(root.coolantHigh, root.tempunits);
        if (k === "coolantLow")    return root.limTemp(root.coolantLow,  root.tempunits);
        if (k === "tempunits")     return root.tempunits === 0 ? "CELSIUS" : "FAHRENHEIT";
        if (k === "fuelHigh")      return String(root.fuelHigh) + " %";
        if (k === "fuelLow")       return String(root.fuelLow) + " %";
        if (k === "fuelDamp")      return String(root.fuelDamp);
        if (k === "oilTempHigh")   return root.limTemp(root.oilTempHigh, root.oilTempUnits);
        if (k === "oilTempLow")    return root.limTemp(root.oilTempLow,  root.oilTempUnits);
        if (k === "oilTempUnits")  return root.oilTempUnits === 0 ? "CELSIUS" : root.oilTempUnits === 1 ? "FAHRENHEIT" : "OFF";
        if (k === "oilPressHigh")  return root.limPress(root.oilPressHigh);
        if (k === "oilPressLow")   return root.limPress(root.oilPressLow);
        if (k === "oilPressUnits") return root.oilPressUnits === 0 ? "PSI" : root.oilPressUnits === 1 ? "BAR" : "OFF";
        if (k === "batteryHigh")   return root.batteryHigh.toFixed(1) + " V";
        if (k === "batteryLow")    return root.batteryLow.toFixed(1) + " V";
        if (k === "batteryOffset") return (root.batteryOffset > 0 ? "+" : "") + root.batteryOffset.toFixed(1) + " V";
        if (k === "afrHigh")       return root.afrHigh.toFixed(2);
        if (k === "afrLow")        return root.afrLow.toFixed(2);
        if (k === "afrSource")     return root.afrSource === 0 ? "AFR" : root.afrSource === 1 ? "LAMBDA" : "OFF";
        if (k === "tireShow")      return root.tireShow === 0 ? "OFF" : (root.tireShow === 1 ? "ON" : "AUTO");
        if (k === "tirePressUnits") return root.tirePressUnits === 1 ? "BAR" : "PSI";
        if (k === "tireTempUnits") return root.tireTempUnits === 1 ? "FAHRENHEIT" : "CELSIUS";
        if (k === "tireTempCold")  return root.fmtTireTemp(root.tireTempCold);
        if (k === "tireTempHot")   return root.fmtTireTemp(root.tireTempHot);
        if (k === "nightlight")    return String(root.nightlight) + " %";
        if (k === "vshift")        return (root.vShift > 0 ? "+" : "") + root.vShift + " px";
        if (k === "exit")          return "UP TO SAVE";
        return "";
    }

    function modVal(k, dir) {
        if (k === "red")           root.red = Math.max(0, Math.min(255, root.red + dir * 5));
        else if (k === "green")    root.green = Math.max(0, Math.min(255, root.green + dir * 5));
        else if (k === "blue")     root.blue = Math.max(0, Math.min(255, root.blue + dir * 5));
        else if (k === "rpmredline") root.rpmredline = Math.round(Math.max(2000, Math.min(12000, root.rpmredline + dir * 250)));
        else if (k === "rpmmax")   { root.rpmmax = Math.max(6000, Math.min(12000, Math.round(root.rpmmax / 1000) * 1000 + dir * 1000)); bg.requestPaint(); }
        else if (k === "rpmDamp")  root.rpmDamp = Math.max(1, Math.min(10, root.rpmDamp + dir));
        else if (k === "speedunits") root.speedunits = root.speedunits === 0 ? 1 : 0;
        else if (k === "distunits")  root.distunits = ((root.distunits + dir) % 3 + 3) % 3;
        else if (k === "coolantHigh") root.coolantHigh = Math.max(60, Math.min(140, root.coolantHigh + dir));
        else if (k === "coolantLow")  root.coolantLow = Math.max(20, Math.min(90, root.coolantLow + dir));
        else if (k === "tempunits")   root.tempunits = root.tempunits === 0 ? 1 : 0;
        else if (k === "fuelHigh")    root.fuelHigh = Math.max(50, Math.min(100, root.fuelHigh + dir * 5));
        else if (k === "fuelLow")     root.fuelLow = Math.max(5, Math.min(40, root.fuelLow + dir));
        else if (k === "fuelDamp")    root.fuelDamp = Math.max(0, Math.min(9, root.fuelDamp + dir));
        else if (k === "oilTempHigh") root.oilTempHigh = Math.max(70, Math.min(160, root.oilTempHigh + dir));
        else if (k === "oilTempLow")  root.oilTempLow = Math.max(20, Math.min(100, root.oilTempLow + dir));
        else if (k === "oilTempUnits") { root.oilTempUnits = (root.oilTempUnits + dir + 3) % 3; bg.requestPaint(); }
        else if (k === "oilPressHigh") root.oilPressHigh = Math.max(30, Math.min(150, root.oilPressHigh + dir * 5));
        else if (k === "oilPressLow")  root.oilPressLow = Math.max(5, Math.min(50, root.oilPressLow + dir));
        else if (k === "oilPressUnits") { root.oilPressUnits = (root.oilPressUnits + dir + 3) % 3; bg.requestPaint(); }
        else if (k === "batteryHigh") root.batteryHigh = Math.max(12.0, Math.min(16.0, root.batteryHigh + dir * 0.1));
        else if (k === "batteryLow")  root.batteryLow = Math.max(9.0, Math.min(13.0, root.batteryLow + dir * 0.1));
        else if (k === "batteryOffset") root.batteryOffset = Math.round(Math.max(-2, Math.min(2, root.batteryOffset + dir * 0.1)) * 10) / 10;
        else if (k === "afrHigh")     root.afrHigh = Math.max(0.8, Math.min(1.4, root.afrHigh + dir * 0.01));
        else if (k === "afrLow")      root.afrLow = Math.max(0.6, Math.min(1.2, root.afrLow + dir * 0.01));
        else if (k === "afrSource")   { root.afrSource = (root.afrSource + dir + 3) % 3; bg.requestPaint(); }
        else if (k === "tireShow")     root.tireShow = ((root.tireShow + dir) % 3 + 3) % 3;
        else if (k === "tirePressUnits") root.tirePressUnits = 1 - root.tirePressUnits;
        else if (k === "tireTempUnits")  root.tireTempUnits  = 1 - root.tireTempUnits;
        else if (k === "tireTempCold")   root.tireTempCold = Math.max(0, Math.min(Math.min(80, root.tireTempHot - 5), root.tireTempCold + dir));
        else if (k === "tireTempHot")    root.tireTempHot  = Math.max(root.tireTempCold + 5, Math.min(150, root.tireTempHot + dir));
        else if (k === "nightlight")   root.nightlight = Math.max(10, Math.min(100, root.nightlight + dir * 5));
        else if (k === "vshift")       root.vShift = Math.max(-40, Math.min(40, root.vShift + dir * 2));
        else if (k === "layout")       root.layout = 1 - root.layout;
        root.settingsRev++;
    }

    function helpText(k) {
        if (k === "red" || k === "green" || k === "blue") return "Accent colour (0-255) for the tach and highlights.";
        if (k === "rpmredline")    return "Shift point: all shift lights on. The tach turns yellow 750 below it and red 250 below it.";
        if (k === "rpmmax")        return "Full-scale RPM at the top of the tach (6000-12000, 1000 steps).";
        if (k === "rpmDamp")       return "Needle smoothing (1 = sharp, 10 = smooth).";
        if (k === "speedunits")    return "Speed readout units (KM/H or MPH).";
        if (k === "distunits")     return "ODO / TRIP units; AUTO follows the speed unit.";
        if (k === "coolantHigh")   return "Coolant warns above this temperature.";
        if (k === "coolantLow")    return "Coolant shown cold below this temperature.";
        if (k === "tempunits")     return "Coolant temperature units.";
        if (k === "fuelHigh")      return "Fuel sender reading for a full tank (shown as 100%). 100 = no scaling.";
        if (k === "fuelLow")       return "Low-fuel warning below this level.";
        if (k === "fuelDamp")      return "Fuel-gauge smoothing (0 = raw, 9 = smooth).";
        if (k === "oilTempHigh")   return "Oil-temperature warning above this.";
        if (k === "oilTempLow")    return "Oil shown cold below this temperature.";
        if (k === "oilTempUnits")  return "Oil-temperature units (or OFF).";
        if (k === "oilPressHigh")  return "Oil-pressure warning above this.";
        if (k === "oilPressLow")   return "Low oil-pressure warning below this.";
        if (k === "oilPressUnits") return "Oil-pressure units for the LIVE oil-pressure bar (or OFF to hide it).";
        if (k === "batteryHigh")   return "Battery warning above this voltage.";
        if (k === "batteryLow")    return "Battery warning below this voltage.";
        if (k === "batteryOffset") return "Added to the IC7's battery reading so it matches a meter at the battery (-2.0 to +2.0 V).";
        if (k === "afrHigh")       return "AFR warning above this (lean).";
        if (k === "afrLow")        return "AFR warning below this (rich).";
        if (k === "afrSource")     return "AFR readout: AFR, Lambda, or OFF.";
        if (k === "tireShow")      return "Tire pressure / temp view. AUTO shows it only when TPMS data is available (IC7 6.03+, receiver set in the IC7 TPMS settings).";
        if (k === "tirePressUnits") return "Tire pressure units (PSI or BAR).";
        if (k === "tireTempUnits") return "Tire temperature units.";
        if (k === "tireTempCold")  return "Tires show BLUE (cold) below this temperature, GREEN between cold and hot.";
        if (k === "tireTempHot")   return "Tires show ORANGE (hot) above this temperature. Pressure alarms still flash RED.";
        if (k === "nightlight")    return "Display brightness (100% = full bright).";
        if (k === "vshift")        return "Move the whole dash up / down for your seating height.";
        if (k === "layout")        return "CLASSIC, or DDU 10 to match the genuine Bosch page. On DDU 10, Left / Right with the menu closed changes page.";
        if (k === "exit")          return "Save all settings and close the menu.";
        return "";
    }

    function evalEdges() {
        var u = dUp(), d = dDown(), l = dLeft(), r = dRight();
        var roseU = u && !pUp, roseD = d && !pDown;
        var roseL = l && !pLeft, roseR = r && !pRight;

        if (d) {
            downHold++;
            if (downHold === 30 && !menuOpen) {
                resetPeaks();
            }
        } else {
            downHold = 0;
        }

        if (!menuOpen) {
            if (layout === 1 && (roseL || roseR)) dduPage = 1 - dduPage;
            if (roseU) {
                menuOpen = true;
                if (root.d) { try { root.d.settings_on_offdata = 1; } catch (e) {} }
            }
        } else {
            if (roseL) { sel = (sel - 1 + menuRows.length) % menuRows.length; }
            if (roseR) { sel = (sel + 1) % menuRows.length; }
            if (roseU) {
                if (menuRows[sel].k === "exit") {
                    saveConfig();
                    menuOpen = false;
                    if (root.d) { try { root.d.settings_on_offdata = 0; } catch (e) {} }
                } else {
                    modVal(menuRows[sel].k, 1);
                }
            }
            if (roseD) {
                modVal(menuRows[sel].k, -1);
            }
        }

        // mirror the flasher/bulb state (poll-driven; robust on backends that
        // don't emit change signals)
        root.tLeftActive  = ((root.inputs & 0x40) !== 0);
        root.tRightActive = ((root.inputs & 0x80) !== 0);
        pUp = u; pDown = d; pLeft = l; pRight = r;
    }

    Timer { interval: 30; repeat: true; running: true; onTriggered: evalEdges() }
    Connections {
        target: root.d
        ignoreUnknownSignals: true
        function onInputsdataChanged()     { root.evalEdges(); }
        function onUdp_packetdataChanged() { root.evalEdges(); }
    }

    // =======================================================================
    //  SETTINGS MENU OVERLAY
    // =======================================================================
    Rectangle {
        id: menuOverlay
        anchors.fill: parent
        visible: root.menuOpen
        color: "#f0020712"
        z: 999

        Rectangle {
            id: panel
            anchors.centerIn: parent
            width: 772; height: 452; radius: 6
            color: "#051120"; border.color: "#1eb8ff"; border.width: 1.5
            property int visibleRows: 11
            property int rowH: 30

            Text {
                anchors.top: parent.top; anchors.topMargin: 12
                anchors.horizontalCenter: parent.horizontalCenter
                text: "DDU 10 DASH SETTINGS"
                color: "#1eb8ff"; font.family: root.menuFont; font.bold: true
                font.pixelSize: 18; font.letterSpacing: 2
            }
            Rectangle { x: 24; y: 44; width: parent.width - 48; height: 2; color: "#1eb8ff"; opacity: 0.5 }

            // ----- LEFT: settings list -----
            ListView {
                id: menuList
                x: 20; y: 56
                width: 360; height: panel.visibleRows * panel.rowH
                clip: true
                interactive: false
                model: root.menuRows
                currentIndex: root.sel
                highlightMoveDuration: 0
                highlightRangeMode: ListView.ApplyRange
                preferredHighlightBegin: 5 * panel.rowH
                preferredHighlightEnd:   6 * panel.rowH
                delegate: Rectangle {
                    width: menuList.width; height: panel.rowH; radius: 3
                    readonly property bool isSelected: index === root.sel
                    color: isSelected ? "#0a3055" : (index % 2 === 0 ? "#030a14" : "transparent")
                    border.color: isSelected ? "#1eb8ff" : "transparent"; border.width: 1
                    Text {
                        anchors.left: parent.left; anchors.leftMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: parent.isSelected ? "#ffffff" : "#7aa6cd"
                        font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    }
                    Text {
                        anchors.right: parent.right; anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: { var dummy = root.settingsRev; return getVal(modelData.k); }
                        color: parent.isSelected ? "#1eb8ff" : "#d0e8ff"
                        font.family: root.menuFont; font.bold: true; font.pixelSize: 13
                    }
                }
            }
            Rectangle {   // scrollbar
                visible: menuList.contentHeight > menuList.height
                x: 386; y: 56; width: 4; height: panel.visibleRows * panel.rowH
                radius: 2; color: "#102840"
                Rectangle { x: 0; width: 4; radius: 2; color: "#1eb8ff"
                    y: parent.height * menuList.visibleArea.yPosition
                    height: Math.max(24, parent.height * menuList.visibleArea.heightRatio) }
            }

            // ----- RIGHT: live preview of the running dash + per-row help -----
            Text { x: 406; y: 42; text: "LIVE PREVIEW"; color: "#4a7a9e"
                   font.family: root.menuFont; font.bold: true; font.pixelSize: 12; font.letterSpacing: 1 }
            Rectangle {
                x: 406; y: 58; width: 344; height: 206
                color: "#02060c"; border.color: "#1eb8ff"; border.width: 1; radius: 4; clip: true
                ShaderEffectSource {
                    anchors.fill: parent; anchors.margins: 1
                    sourceItem: dashView
                    live: root.menuOpen
                    hideSource: false
                }
            }
            Text {   // per-row help
                x: 406; y: 278; width: 344; wrapMode: Text.WordWrap
                text: root.helpText(root.menuRows[root.sel].k)
                color: "#cfe0f5"; font.family: root.menuFont; font.pixelSize: 14
            }

            Text {
                anchors.bottom: parent.bottom; anchors.bottomMargin: 12
                anchors.horizontalCenter: parent.horizontalCenter
                text: "\u25C0 \u25B6 MOVE   \u25B2 \u25BC CHANGE   EXIT ROW + \u25B2 SAVE"
                color: "#4a7a9e"; font.family: root.menuFont; font.bold: true; font.pixelSize: 11
            }
        }
    }
}
