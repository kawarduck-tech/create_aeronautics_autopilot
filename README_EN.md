Here is an English translation of the README:

---

# ✈️ FMS V15.21 — Autopilot and Flight Management System for CC: Tweaked

Onboard Flight Management System (FMS) written in Lua for Minecraft (**ComputerCraft / CC: Tweaked** + **Valkyrien Skies / Clockwork / Create**).

The system provides a full autonomous flight cycle: automatic takeoff, en-route navigation, ballistic cargo drop, glideslope approach and landing, and encrypted communication with the ground control station.

---

## 🌟 Key Features

* **Full flight automation:** Takeoff (`TAKEOFF RUN`), climb and cruise altitude hold (`CRUISE`), turn-around loops on a miss, calculation of the Top of Descent (`ToD`), and glideslope landing.
* **Smooth PWM control:** Pulse-width modulation of the redstone signal for elevators and ailerons — eliminates sharp oscillation and accounts for the craft's inertia.
* **Two navigation modes (GPS):**
  * `TABLES` — autonomous triangulation using 3 navigation tables and 3 ground beacons, with roll and pitch compensation of the hull.
  * `REDNET` — receiving coordinates from GPS infrastructure over the `AIR_TRAFFIC` channel.
* **Ballistic computer:** Automatic calculation of the cargo drop point based on speed, altitude above the target terrain, and fall time.
* **Primary Flight Display (PFD):** Attitude indicator, roll/pitch scales, heading tape with drift, variometer, Estimated Time of Arrival (`ETA`) calculation, and touch controls (mirrored to an external monitor).
* **Secure channel with the GCS:** Encrypted telemetry transmission to the tablet and remote reception of routes/commands via `passkey`.
* **Onboard FM radio:** Background playback of a DFPWM stream via HTTP or Rednet (`RADIO_FM`).

---

## 🛠 Onboard Build Requirements

Connect the following blocks to the **Advanced Computer**:

| Component | Side / Connection | Purpose |
| :--- | :--- | :--- |
| **Wireless / Ender Modem** | Strictly **`bottom`** | Communication with the GCS, GPS network and radio |
| **Gimbal Sensor** | Wired network / adjacent | Reads roll and pitch |
| **Altitude Sensor** | Wired network / adjacent | Altimeter |
| **Velocity Sensor** | Wired network / adjacent | Ground speed sensor |
| **2x Redstone Relay** | Wired network / PC sides | Control of control surfaces, thrust and drop |
| **Advanced Monitor** | *(Optional)* Adjacent / network | External touchscreen PFD display |
| **Speaker** | *(Optional)* Adjacent / network | Glideslope audio and FM radio |
| **3x Navigation Table** | *(Optional)* Network / adjacent | Needed only for autonomous GPS (`TABLES`) |

---

## ⚙️ Installation and First Launch

1. Save the script to the onboard computer as `startup.lua` (or into the `startup/` folder).
2. Reboot the computer (`reboot`). On first launch, a `/navi/` folder with config templates is created automatically and the **Calibration Wizard** opens.

### Onboard Calibration (`[CAL]` / `S` key)
1. **Step 1 (Assign 6 relays):** One by one, select the device and side for the `PITCH UP`, `PITCH DOWN`, `ROLL LEFT`, `ROLL RIGHT`, `THROTTLE`, `ACTION RELAY` channels. Test each channel with the `[TEST SPACE]` button.
2. **Step 2 (Gyroscope axes):**
   * Bank the aircraft **to the right (>15°)** — the system will determine the axis orientation itself;
   * Confirm the right roll (`[CONFIRM ROLL]`);
   * Pitch the nose up and confirm the pitch (`[CONFIRM PITCH]`).
3. **Step 3 (Auto taxi run on the runway):** Place the aircraft on a long straight runway. After confirming step 2.3, the craft **automatically applies throttle `13`**, accelerates to measure the heading correction (`yawOffset`), checks the aileron direction (`invSteer`) and reboots.

---

## 🧭 Configuring Autonomous GPS in `TABLES` Mode (`[GPS]` menu / `G` key)

**`TABLES`** mode allows the aircraft to compute its coordinates and heading fully autonomously from 3 ground beacons (without a `REDNET` server connection).

### 1. Preparing Beacons and Tables
1. Place **3 Magnetite blocks** in the world in the shape of a wide triangle (not on a single straight line!) and record the exact coordinates (`X`, `Z`) of each block.
2. Bind **3 compasses** (one to each magnetite).
3. Connect **3 navigation tables** to the onboard computer and insert one bound compass into each.

### 2. Step-by-Step Setup in the `[GPS]` Menu (`G` key)
1. **Enable tables mode:** Press **`[M:MODE]`** (`M`) to switch the source to **`TABLES`**.
2. **Enter beacon coordinates:** Press **`[C:BEACONS]`** (`C`) and enter `X` and `Z` for Beacon 1 (`B1`), Beacon 2 (`B2`) and Beacon 3 (`B3`) one by one. The computer counts beacons in order from the lowest id to the highest — it is recommended to place the compasses looking at the magnetites corresponding to the coordinate in [C:BEACONS].
3. **Find the table order (`[T:ORDER]` / `T`):**
   * Since the computer does not know in advance which table holds the compass for `B1`, `B2` and `B3`, press **`[T:ORDER]`** (`T`) to cycle through all 6 combinations (`[1-2-3]`, `[1-3-2]`, etc.).
   * Stop at the combination where the computed coordinates (`CALC X, Z`) **match your actual F3 coordinates** on the runway.
   * *If none of the 6 combinations gives correct coordinates:* press **`[F:YAW]`** (`F`) to invert the sign of the table angles and cycle through the 6 `[T:ORDER]` variants again.
4. **Set the aircraft nose to the heading (`[H:HDG+90]` / `H`):**
   * Look at the computed heading in the GPS menu and compare it with the actual direction of the aircraft nose.
   * Press **`[H:HDG+90]`** (`H`), rotating the reading in steps of `90°`, until the heading on screen matches — if the aircraft faces -x it should read 270 degrees; if +z, it should read 0/360.
5. **Set turn attitude compensation (`[GPS-P]`, `[GPS-R]`, `[GPS-SW]`):**
   * During roll and pitch the navigation tables tilt with the hull, which distorts the bearing.
   * On the ground or in the air, bank the aircraft slightly (or check in a test turn): when tilted, the **`CALC X, Z`** coordinates **must not "drift"** sideways.
   * If coordinates shift during roll/pitch: toggle **`[GPS-SW]`** (swaps the tilt axes for the tables) and select the signs of **`[GPS-P]`** and **`[GPS-R]`** so that coordinates stay put when rocking the wings.
6. **Save settings:** Press **`[SAVE&EXIT]`** (`Enter` or `G`).

---

## 🖥️ Controls and Hotkeys

| Key | On-screen Button | Action |
| :---: | :---: | :--- |
| **`A`** | `[AP:READY]` | Enable / disable autopilot |
| **`T`** | `[ROUTE]` | Load `/navi/route.txt` and start flying the route |
| **`PageUp` / `PageDown`** | `[-]` / `[+]` | Change cruise altitude (`±10` from keyboard / `±20` from screen) |
| **`Arrows`** | `[<]` / `[>]` | Select destination airfield / runway |
| **`G`** | `[GPS]` | Open the navigation and beacon setup menu |
| **`S`** | `[CAL]` | Launch the calibration wizard |
| **`Q`** | — | Exit the program (resetting all relays) |
| — | `[FM]` | Enable / disable the onboard radio |
| — | `[RST]` | Reboot the onboard computer |

---

## 📁 Configuration Files (`/navi/`)

### 1. `/navi/runways.txt` — Airfield database
CSV format (one line per runway):
```csv
x1, z1, x2, z2, RUNWAY_NAME, runway_altitude
```
*Example:*
```csv
120, -450, 120, -200, AIRBASE_NORTH, 68
```
> *Note: `(x1, z1)` — the runway threshold (touchdown point), `(x2, z2)` — the far threshold that sets the landing heading direction.*

### 2. `/navi/route.txt` — Route and cargo drop
CSV format (one line per waypoint):
```csv
x, z, relay_name, signal_strength(0-15), target_terrain_altitude
```
*Example:*
```csv
1500, 2400, rCustom, 15, 72
1800, 2600, none, 0, -1
```
> *Note: If terrain altitude is set to `-1`, the system uses the altitude of the currently selected runway. After passing the last waypoint, the aircraft automatically switches to return and landing mode.*

### 3. `/navi/map.txt` — Glideslope thrust map
Engine RPM settings depending on airfield altitude above sea level:
```csv
runway_altitude, base_thrust, correction_step, minimum_thrust
```
*Default example:*
```csv
60, 11, 2, 10
100, 12, 2, 11
200, 14, 1, 13
```

### 4. `/navi/relay_config.txt` — System config
Generated automatically during calibration. Contains relay bindings, gyroscope corrections, `tabletID` (default `32`) and a unique 4-digit `passkey` for communication with the ground control station.

---

## 📡 GCS Communication Protocol (Rednet)

* **Telemetry (aircraft $\rightarrow$ `tabletID` tablet):** transmitted every tick in encrypted form (character shift by `passkey`) in the format:
  `Roll, Pitch, Track, Alt, Speed, X, Z, Mode, Target, Thrust`
* **Control commands (`"uav_commands"` protocol):**
  * `START_ROUTE_MODE` — load a `points` array and start the route;
  * `SET_TARGET_AIRPORT` — change the runway by `name` field and begin the approach;
  * `FORCE_DISABLE_AP` — emergency autopilot disable and reset of all relays.
  * ---



## 📱 Ground Control Station — GCS Tablet (`GCS.lua`)

Installed on an **Advanced Pocket Computer** with a wireless modem. Allows tracking aircraft telemetry, changing the landing airfield and uploading routes in flight.

### Pairing with the Aircraft
1. After calibrating the aircraft, open `/navi/relay_config.txt` on the onboard PC (command `edit /navi/relay_config.txt`) and note your 4-digit **`passkey`**, and find out the onboard computer ID (command `id`).
2. On the tablet go to the **`3.SETUP`** tab (press `3` or click) and set:
   * **`[ID]`** — the onboard computer ID;
   * **`[KEY]`** — your 4-digit `passkey` from the aircraft.
3. *(Optional)* Copy `/navi/runways.txt` from the aircraft to the tablet to select airfields by name.

### Tablet Tabs and Controls
* **`1.PRIB` (Instruments and flight):**
  * Displays attitude indicator, roll (`R`), pitch (`P`), heading (`H`), altitude (`ALT`), speed (`SPD`), thrust (`THR`) and current coordinates (`X, Z`).
  * **`Left` / `Right` arrows** — select the landing airfield, **`Enter`** — send the landing command (`SET_TARGET_AIRPORT`).
  * **`[START]`** — send the route loaded on the tablet to the aircraft and start executing it (`START_ROUTE_MODE`).
* **`2.NAVI` (Route):** View the waypoint list and aircraft coordinates.
* **`3.SETUP` (Settings and waypoint editor):** Communication setup (`ID`, `KEY`), adding new route waypoints (`+ ADD WP` with coordinates, drop relay and terrain altitude) and clearing the route (`CLR`).
* **`Backspace` (Emergency reset):** Instantly disables the onboard autopilot and cuts throttle to zero (`FORCE_DISABLE_AP`).

---

## 📡 Ground Radar (`Beacon_on ground.lua`)

Used for triangulation and broadcasting aircraft coordinates to the `AIR_TRAFFIC` network when **`GPS: REDNET`** mode is selected.

### Main Requirements and Build
* **On the aircraft:** Install a **Magnetite** block with **Compasses** bound to it.
* **Ground stations (at least 2–4 towers):**
  * Connect a **Navigation Table** to an **Advanced Computer**.
  * Install an **Ender Modem** strictly **below** the computer.
  * Place a bound compass inside the navigation table.
  * **Load the chunks** (Chunk Loader) for each station so the connection is maintained regardless of distance.

### Setup
1. Choose the role at startup: **`1` — BRAIN** (master tower, one per network) or **`2` — SENSOR** (bearing sensor).
2. Set the navigation table coordinates (`X`, `Z`), the shared `passkey` and the master computer ID.
3. To reset parameters use the **`R`** key.


---

## ⛽ Fuel Computer and Auto-Refueling (`autofuel.lua`)

Onboard fuel consumption controller and automatic aircraft refueling. Calculates remaining flight time based on engine count, monitors the APU, and automatically cuts fuel supply during ground refueling.

### Build Requirements
Connect to the computer:
* **Monitor (`monitor`)** — required (shows `= ENGINE LOG =` indication).
* **Fuel tank (`chest` or `barrel`)** — required (main supply of solid fuel or lava buckets).
* **APU (`portable_engine`)** — *(optional)* to track remaining auxiliary power unit runtime.
* **Speaker (`speaker`)** — *(optional)* for audible alarm on low fuel (< 20 minutes of flight).
* **Redstone flow control:**
  * **`top`** — sends a signal to the external fuel feed into the chest during refueling;
  * **`bottom`** — opens the fuel supply from the chest to the main engines in flight.

### Controls and Indication
* **`+` (`=`) / `-`** — set the number of main engines on board (default `9`, saved to `/navi/engine_count.dat`).
* **`R`** — start / stop refueling mode (`STATUS: REFUELING`):
  1. Pressing **`R`** makes the computer signal **`top`** (enables fuel feed) and closes **`bottom`** (cuts supply to engines).
  2. As soon as fuel stops coming in (chest full or base depleted), the system **automatically** stops refueling (`top = false`) and opens the supply to the engines (`bottom = true`).
* **Color indication:**
  * **Green** (`RUNNING`) — normal flight;
  * **Blue** (`REFUELING`) — refueling in progress;
  * **Red + siren** (`LOW FUEL`) — less than 20 minutes of fuel remaining.

---

## ✅ Pre-Flight Check

Before pressing **`A` (`[AP:READY]`)** for the first time, be sure to check 5 items:

1. **GPS coordinate check (`G` / `[GPS]`):**
   * Make sure the computed coordinates on screen (`G: X, Z` or `T: X, Z`) **match your F3 coordinates** to within 1–2 blocks.
   * If coordinates jump or don't match — check chunk loading of the ground radar (`REDNET`) or the table order (`TABLES`).
2. **Heading check (compass and aircraft nose):**
   * Compare the track angle `Y` in the top line of the screen with the aircraft nose direction:
     * Nose **South (`+Z`)** $\rightarrow$ **`0°` / `360°`**
     * Nose **West (`-X`)** $\rightarrow$ **`270°`**
     * Nose **North (`-Z`)** $\rightarrow$ **`180°`**
     * Nose **East (`+X`)** $\rightarrow$ **`90°`**
   * *Note: exact heading and drift are correctly determined in motion during acceleration.*
3. **Recording your runway in `/navi/runways.txt`:**
   * Do not leave the template runway `TEMPLATE (0, 0 -> 100, 100)`!
   * Stand at the **touchdown point (runway start)**, record `x1, z1` and altitude `Y`, then taxi to the **runway end** and record `x2, z2`.
   * Select your runway on the main screen with the **`[<]` / `[>]`** arrows before takeoff.
4. **Gyroscope and control surface check via attitude indicator (PFD):**
   * Look at the artificial horizon on screen (pilot's eye view):
     * **Bank the aircraft right** — the right edge of the brown "ground" on the instrument should rise (the horizon line tilts left), and the `R` value should be positive (`+`).
     * **Pitch the nose up** — the blue "sky" should occupy most of the screen, the pitch scale should move up, and the `P` value should become positive (`+`).
   * *If the instrument works in reverse or confuses roll with pitch:* open the **`G` (`[GPS]`)** menu and correct the axes with **`[R:ROLL]`**, **`[P:PITCH]`** or **`[X:SWAP]`**, then check control surface deflection.

5. **Clear runway and altitude margin:**
   * Align the aircraft exactly on the runway centerline at the takeoff end. Make sure there are no mountains or tall structures ahead on the acceleration and climb path (`runway_altitude + 70` blocks).
---

## 🔧 Troubleshooting

| Problem | Possible Cause | Solution |
| :--- | :--- | :--- |
| **Startup error / no connection to tablet and beacons** | Wireless modem connected on the wrong side of the PC | Move the modem strictly to the **`bottom`** of the onboard computer and reboot it (`reboot`). |
| **Aircraft immediately rolls or dives after takeoff** | Swapped relay sides or gyroscope axis signs | Restart calibration (**`S`** / `[CAL]`). Make sure in Step 2.2 you hold a **right roll**, and in Step 2.3 a **nose-up** attitude. |
| **After takeoff the aircraft flies "sideways" or in the opposite direction** | Incorrect heading correction (`yawOffset`) or aileron inversion | Place the craft on a long straight runway and redo Step 3 of calibration (runway taxi run). Make sure the speed during the run reaches $\ge 5$ blocks/s. |
| **In `TABLES` mode coordinates "drift" during turns** | Navigation table tilt compensation not configured | Open the **`G`** (`[GPS]`) menu, toggle **`[GPS-SW]`** and find the combination of **`[GPS-P]`** and **`[GPS-R]`** where coordinates stay fixed during roll. |
| **In `REDNET` mode coordinates freeze or don't update** | Chunks with radar towers unloaded or `passkey` mismatch | Install Chunk Loaders on all stations running `Beacon_on ground.lua` and check that the `passkey` on the towers and the aircraft match. |
| **Aircraft lands off the runway or approaches from the opposite side** | Runway start and end swapped in `/navi/runways.txt` | Check the coordinate order: `(x1, z1)` — **touchdown point** (where the aircraft lands), `(x2, z2)` — **far threshold** (where the nose points during landing). |
| **Undershoot or overshoot on glideslope (speed too high/low)** | Unsuitable thrust for the current airfield altitude | Edit `/navi/map.txt`, increasing or decreasing `base_thrust` and `minimum_thrust` for your runway altitude. |
| **Cargo drops before or after the target** | Actual ground altitude at the drop point not specified | In `/navi/route.txt`, set the fifth parameter to the exact terrain `Y` altitude under the target instead of `-1`. |

## 📥 Quick In-Game Installation (`wget`)

To install the scripts (`plane_pc.lua`, `GCS.lua`, `Beacon_on ground.lua`, `autofuel.lua`) in the Minecraft computer terminal, use direct links to the raw files from the GitHub repository and reboot the system with the `reboot` command.
