# HS110 Smart Plugs – a KDE Plasma 6 widget

A panel widget to switch, time and monitor **TP-Link HS110** (and HS100) smart plugs on
your local network, without the Kasa app or any cloud account.

- On/off switch for each plug, any number of plugs
- Live power draw, how long the plug has been on, and energy used in the current on-period (HS110 only)
- **Timers:** "switch on for 30 min", or "switch off after 2 h" on a running plug. The countdown is
  stored **in the plug itself**, so it still fires if your computer sleeps, crashes or is switched off
- Optional default on-time per plug, so a heater turned on from the switch always has a limit
- Optional confirmation before switching on and/or off, per plug (useful for equipment that must
  not lose power by accident)
- Per-plug name, IP address and icon; add, remove and reorder plugs in the settings
- Panel badge with the number of plugs that are on; a summary of every plug in the tooltip

## Requirements

- KDE Plasma 6
- Python 3 (standard library only)
- Plugs reachable on TCP port 9999 that still speak TP-Link's original local protocol (see
  [Limitations](#limitations))

## Installation

```sh
git clone https://github.com/sergiodavies/HS110Plasmoid.git
cd HS110Plasmoid
./build.sh                                            # creates hs110plugs-<version>.plasmoid
kpackagetool6 -t Plasma/Applet -i hs110plugs-*.plasmoid
```

Then right-click the panel → **Add Widgets…** → **HS110 Smart Plugs**, and open the widget's
settings to enter your plugs' IP addresses. Give the plugs fixed addresses (a DHCP reservation
on your router) so the widget keeps finding them.

To upgrade an existing install:

```sh
git pull && ./build.sh
kpackagetool6 -t Plasma/Applet -u hs110plugs-*.plasmoid
```

If an upgrade adds new settings, Plasma has to be restarted before they can be saved. The widget
detects this, shows a red **!** on its icon, and displays the command to run:

```sh
systemctl --user restart plasma-plasmashell
```

To remove the widget: `kpackagetool6 -t Plasma/Applet -r io.github.sergiodavies.hs110plugs`

## How it works

The widget calls a small helper, [`package/contents/code/hs110.py`](package/contents/code/hs110.py),
which implements the protocol documented by
[softScheck/tplink-smartplug](https://github.com/softScheck/tplink-smartplug): JSON commands
over TCP port 9999, obfuscated with an XOR "autokey" cipher (initial key 171) and a 4-byte
length prefix. All plugs are polled in parallel; an unreachable plug times out after 2 seconds.

The helper can also be used on its own from the command line:

```sh
hs110.py status 10.0.0.9 10.0.0.10     # JSON status of one or more plugs
hs110.py set 10.0.0.9 on 1800          # switch on, switch off again after 30 minutes
hs110.py set 10.0.0.9 off              # cancel any countdown and switch off
hs110.py timer 10.0.0.9 600            # switch off in 10 minutes (0 cancels the countdown)
```

Notes on what is shown:

- **On-time** comes from the plug's `on_time` counter, so it is correct even if the plug was
  switched on by another program. It restarts if the plug itself reboots (e.g. after a power cut).
- **Energy** is the difference in the plug's cumulative energy meter since the widget first saw
  the plug on. If the plug was already on when the widget started, the label says
  "measured since HH:MM" rather than presenting it as the whole on-period.
- When a timer is set with a time limit, the helper reads the countdown back from the plug; if the
  plug did not keep it, the plug is switched off again rather than being left on indefinitely.

## Limitations

- **Firmware.** Some newer TP-Link firmware disables the unencrypted port-9999 protocol in favour
  of an authenticated one. This widget does not support that. If your plugs work with
  `tplink_smartplug.py` from softScheck, they will work here; keeping the plugs off the
  internet prevents firmware updates from changing this.
- **No authentication.** The local protocol has none: anything on your network can switch these
  plugs. Put them on a network segment you trust.
- **Countdown display.** Some firmware does not report the time remaining on a countdown. The
  widget then shows the end time it set itself, or just "off-timer set" if the countdown was set
  elsewhere.
- **Safety.** Timers and remote switching are a convenience, not a safety device. Do not rely on
  them for appliances that would be dangerous if left on or switched on unexpectedly.

## Licence

[Creative Commons Attribution-NonCommercial-ShareAlike 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/)
(CC BY-NC-SA 4.0) – see [LICENSE](LICENSE).

- **Attribution:** credit the author and link to this repository and the licence.
- **NonCommercial:** no commercial use, of this widget or of any version derived from it.
- **ShareAlike:** if you share a modified version, it must be under this same licence.

You are free to use, study, modify and share the widget for any non-commercial purpose.
Because a Plasma widget is distributed as its QML and Python source, modified versions remain
readable by anyone who receives them. If you publish a modified version, please also publish its
source in a public repository.

This is a source-available licence: because it excludes commercial use, it is not "open source"
in the sense of the Open Source Initiative's definition. For commercial use, contact the author.

The protocol implementation follows the documentation published by softScheck GmbH in
[tplink-smartplug](https://github.com/softScheck/tplink-smartplug) (Apache-2.0); no code from
that project is included.
