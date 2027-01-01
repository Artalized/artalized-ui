# Troubleshooting the client

Known problems when building, testing or driving the client, with their causes and fixes.

## Flutter `integration_test` hangs or "did not complete [E]" on Android

### Symptom

Running a full-app Flutter integration suite on the Android emulator hangs and
then fails the whole file at once:

```
00:00 +0: PipelineMonitorScreen TC-001 ... navigates from pipeline list ...
06:00 +0: PipelineMonitorScreen TC-001 ... - did not complete [E]
06:00 +0: (tearDownAll) - did not complete [E]
Some tests failed.
No tests were found.
```

Often followed by a flutter_tools crash deleting its own listener temp dir:

```
unhandled error during finalization of test:
PathNotFoundException: Deletion failed, path = '/tmp/flutter_tools.XXXXX/flutter_test_listener.YYYYY'
```

Afterwards `flutter devices` and `adb devices` show **no Android device**. A
related variant is device-selection failing outright:

```
More than one device connected; please specify a device with the '-d <deviceId>' flag
...
No devices are connected.
```

Short, direct-screen suites (for example `integration_test/node_detail_test.dart`,
which pumps a screen directly with a fake service) usually pass on Android,
because they finish before the emulator dies.

### Root cause

The Android emulator is being OOM-killed or thrashed to death **mid-run by host
memory pressure** — not a code, test-logic, or networking bug.

- `flutter test integration_test/` compiles the test (including the in-test
  `MockServer`, which binds `HttpServer.bind(InternetAddress.loopbackIPv4, 0)`)
  into the app and runs it **in-process on the device**. The app reaches
  `MockServer` over the device's own loopback, so `localhost`-vs-`10.0.2.2`
  routing is **not** the problem.
- The real differentiator is run duration. Full-app suites (for example
  `integration_test/pipeline_monitor_test.dart`) boot `ArtalizedApp`, start a
  `MockServer`, and navigate via `pumpAndSettle` over minutes — long enough for
  the emulator to be killed under memory pressure. When the device disappears,
  the test hangs waiting for it (~6 min), then flutter_tools crashes because its
  `/tmp/flutter_tools.*` listener dir is already gone (the `PathNotFoundException`
  is a symptom of the dead device, not the cause).
- An API-36 AVD wants roughly 2-4 GiB. When the host is memory-saturated — swap
  fully exhausted, with competing heavy workloads (other projects' emulators,
  Chrome, multiple editor instances) — the AVD does not get it.

### Diagnose

```bash
flutter devices        # Android device missing after a failed run?
adb devices            # empty list confirms the emulator is gone
free -h                # swap fully used + low free RAM = the smoking gun
ps -eo rss,comm --sort=-rss | head -15   # what is eating memory
```

### Fix

- **Preferred:** run full-app integration suites on the **Linux desktop target**,
  which executes the app natively (no second OS to host, far less memory) and is
  stable and fast:

  ```bash
    flutter test integration_test/pipeline_monitor_test.dart -d linux
  ```

  This is the target prior verification used. Pure widget tests
  (`flutter test test/`) need no device; short direct-screen integration tests
  run fine on Android.

- **If you specifically need the Android emulator:** free host memory first
  (close other projects' emulators, extra Chrome/editor windows), then relaunch
  the AVD:

  ```bash
  flutter emulators                       # list defined AVDs
  flutter emulators --launch <avd-id>     # e.g. Medium_Phone_API_36.1
  ```

  With swap already exhausted, launching a 2-4 GiB emulator can OOM-kill other
  running work — confirm there is real headroom in `free -h` first.

---

## Typing does nothing in the running Flutter app (driver-enabled entrypoint)

### Symptom

Every text field in the running desktop app ignores the keyboard. Clicking a
field focuses it — the field paints its focused border and a blinking caret —
but no characters ever appear, in that field or any other. The pipelines-overview
filter is the usual place this is first noticed:

```
click "Filter by name or pack"   -> caret appears, field is focused
type "demo"                      -> field stays empty, list does not filter
```

Everything else works normally, which is what makes this so misleading:

- Mouse clicks, navigation, tab switching and buttons all respond.
- `ui_driver.py enter-text` writes into the very same field successfully.
- Automated integration tests covering the field pass.

### Root cause

The app was launched through the **driver-enabled entrypoint**,
`test_driver/mcp_app.dart` — directly, or via `tools/mcp/app_launcher.py
launch`, which always uses it.

That entrypoint calls `enableFlutterDriverExtension()`. Flutter driver's text
entry emulation defaults to **on**, and it registers a fake handler on the
`flutter/textinput` platform channel. Real hardware keystrokes reach a text
field through that same channel, so they are swallowed before any field sees
them. Focus is unaffected, which is why the caret still appears.

This also explains the two observations that most often send the investigation
in the wrong direction:

- **The driver can still type.** `enter-text` feeds the *emulated* input
  directly, so agent-driven verification stays green while a human at the
  keyboard sees a completely dead app.
- **It looks like an environment fault.** Focus works and clicks work; only text
  input is dead. That profile invites misattribution to window-manager focus
  stealing, `XTEST`, remote-desktop keyboard forwarding, or an input method —
  none of which are involved.

`app_launcher.py` is unsuitable for a human-driven demo for a second, independent
reason: it always runs the app under `xvfb-run`, on a headless display nobody
can see.

### Diagnose

Check which entrypoint the running app was launched with:

```bash
ps aux | grep -- "-t .*\.dart" | grep -v grep
```

`-t test_driver/mcp_app.dart` in the output confirms this issue. The
complementary check: if `python3 tools/mcp/ui_driver.py enter-text --text demo`
puts text in the field that your keyboard cannot, text entry emulation is on.

### Fix

For anything a human drives — a demo, sign-off, or manual exploration — launch
the **real** entrypoint instead, which registers no driver extension:

```bash
# Offline demo variant, in-memory fakes, no server required
flutter run -d linux -t lib/main_demo.dart

# Or the real-server variant
flutter run -d linux -t lib/main.dart
```

Reserve `tools/mcp/app_launcher.py launch` for agent-driven verification, where
the driver extension is the point and `enter-text` is how text gets typed.

These `flutter run` commands are for a human at the keyboard. An agent never
starts them on the user's display; when it needs real keystrokes in the real
entrypoint, it runs that entrypoint offscreen with `scripts/offscreen-ui.sh
start` and types with `scripts/offscreen-ui.sh type` (see
[Rendering offscreen and simulating input](test.md#rendering-offscreen-and-simulating-input)).

If you must keep the driver attached and still type by hand, turn the emulation
off on the live app. There is no `ui_driver.py` subcommand for it, so issue the
raw driver command:

```python
import sys
sys.path.insert(0, "tools/mcp")
from ui_driver import McpUiDriver

with McpUiDriver() as driver:
    driver.driver("set_text_entry_emulation", {"enabled": "false"})
```

---

## Driver `tap` times out on a widget the finder can clearly see

### Symptom

A `ui_driver.py tap` on a widget near the right edge of the app — the pipelines
table's trailing Run icon is the usual victim — fails after its full timeout:

```
ERROR: Driver command 'tap' failed: Timed out waiting for Flutter Driver response.
```

Nothing happens in the app, and the app's own log records the matching
`FlutterDriverExtension: Timeout while executing tap: TimeoutException`.

What makes this so confusing is that every diagnostic says the widget is fine:

- `wait-for` on the same finder resolves immediately.
- `get_offset` returns a real center point.
- `get_diagnostics_tree` shows a live, enabled widget with a non-null `onPressed`.
- Other buttons on the same screen tap instantly.

### Root cause

Geometry, not the driver. `tools/mcp/app_launcher.py` opens the app window at
1440x900 inside a 1280x1024 Xvfb screen, so anything near the right edge of the
window — a table's trailing action column, for instance — sits **outside the
physical screen**. The tap is dispatched at coordinates that are never hit, and
the command waits out its timeout.

The finder machinery is unaffected because it works on the element tree, which is
why every read-only probe succeeds and only `tap` fails. This is also why the
failure looks like a frame-sync problem and invites a long detour into
`set_frame_sync`, which is not involved.

### Diagnose

```bash
# app window size vs. the Xvfb screen it lives on
DISPLAY=<app display> xdotool search --name artalized_ui \
  | while read w; do DISPLAY=<app display> xdotool getwindowgeometry $w; done
DISPLAY=<app display> xdpyinfo | grep dimensions
```

A window wider than the screen, plus a target near its right edge, confirms it.

### Fix

Resize the app window on its own display before driving it, then retry the tap:

```bash
DISPLAY=<app display> xdotool windowsize <window-id> 1200 850
```

Assert on the resulting state (`ui_driver.py keys`, `get_text`) rather than on
the tap command's return value — a tap that times out has not necessarily failed
to act, and one that returns has not necessarily produced the state you want.

---
