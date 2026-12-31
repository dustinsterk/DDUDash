# DDUDash

A Bosch DDU 10 style dash for the Garw IC7 (800x480). It keeps session low and high peaks where the real unit shows lap times.

![Main page](docs/main-page.png)

| Second page | Settings menu | Alarm |
|---|---|---|
| ![Second page](docs/second-page.png) | ![Settings menu](docs/settings-menu.png) | ![Coolant alarm](docs/alarm.png) |

The pictures were drawn on a computer with example data.

## What it shows

- **Main page:** IAT or oil temp, coolant, lambda or AFR, fuel, RPM, gear, speed, and session LOW / HIGH peaks.
- **Second page:** exact sensor readings, battery, oil pressure, odometer, trip and tyres. Tyres need IC7 firmware 6.03 or later and tyre sensors.
- **Shift lights** that flash at SHIFT RPM.
- **Alarm box** under the gear when a reading passes its limit.

## Install

1. Keep a copy of the dash files you have now.
2. Copy `DDUDash.qml` and the whole `assets` folder to the IC7. `docs` and `tools` aren't needed.
3. Check it with the car parked before you drive.

## Controls

| Button | Menu closed | Menu open |
|---|---|---|
| Left / Right | Change page | Move between settings |
| Up | Open the menu | Raise the value, or save and close on EXIT & SAVE |
| Down | Hold to reset the peaks | Lower the value |

## Settings worth checking first

- **SHIFT RPM** and **RPM LIMIT:** set these for your engine.
- **TEMP INPUT:** choose whether the sensor is labelled IAT or oil temp. Each has its own limits.
- **BATTERY OFFSET:** corrects a voltage that reads high or low, by up to 2.0 V.
- **OIL PRESS UNITS:** set to OFF if you have no oil pressure sensor.
- **FUEL HIGH:** the sender reading that counts as a full tank.

## Credits

Several features come from [Dustin's version](https://github.com/dustinsterk/DDUDash). This is a hobby project and isn't connected with Bosch. The font licences are in `assets`.
