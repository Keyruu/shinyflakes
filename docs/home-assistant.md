# How devices reach Home Assistant

[Open the interactive walkthrough](https://shinyflakes.keyruu.de/#/view/homeAssistantGuide/).
Choose **Open details → Properties** on a service for configuration snippets
and source links.

[![The Sonoff dongle handles Zigbee and the ZBT-2 handles Thread. Home Assistant exposes Voice PE players to Music Assistant.](https://shinyflakes.keyruu.de/home-assistant.png)](https://shinyflakes.keyruu.de/#/view/homeAssistantGuide/)

## From a temperature reading to an entity

Suppose a paired Zigbee sensor reports **21 °C**. How does Home Assistant
know what that number means and where to display it?

1. The sensor sends a Zigbee report to the **Sonoff Zigbee 3.0 USB Dongle Plus**,
   the coordinator attached to `glass`.
   [Zigbee2MQTT](../modules/aspects/services/home-assistant/zigbee2mqtt.nix)
   translates the report and publishes the reading under the `zigbee2mqtt`
   base topic.
2. [Mosquitto](../modules/aspects/services/home-assistant/mqtt.nix) forwards
   messages to subscribers. **Discovery** tells Home Assistant what entity to
   create and which topic to watch. **State** carries the reading. Discovery
   doesn't need to repeat for every temperature change.
3. With its MQTT integration connected, [Home Assistant](../modules/aspects/services/home-assistant/home-assistant.nix)
   updates the temperature entity. A dashboard can display the new value, and
   an automation can react to it.

If the entity never appears, check the MQTT integration and discovery first.
If the entity exists but its value is stale, check whether Zigbee2MQTT received
a fresh report and whether the broker delivered the state message.

### Why the broker address matters

Zigbee2MQTT runs on the broker's container network and uses `mqtt://mqtt`.
The second `mqtt` is a network alias. Home Assistant runs on the host network
instead. Its MQTT integration needs a reachable address for the broker's
published port **1883**. Don't assume the container alias resolves there.

## Which paths bypass Mosquitto?

| Path | How Home Assistant gets updates |
| --- | --- |
| Matter over Thread | The **Home Assistant Connect ZBT-2** handles Thread radio traffic over USB on `glass`. The [OpenThread border router](../modules/aspects/services/home-assistant/openthread.nix) routes IPv6 packets. [Matter Server](../modules/aspects/services/home-assistant/matter.nix) handles paired devices and reports their state to the Matter integration. Matter over Wi-Fi or Ethernet skips the Thread router. |
| ESPHome · Voice PE | **Home Assistant Voice Preview Edition** devices connect directly to Home Assistant via the ESPHome native API as voice satellites and media players. The [ESPHome dashboard](../modules/aspects/services/home-assistant/esphome.nix) can build custom firmware but does not relay the connection. |

## How Music Assistant finds the Voice PE speakers

[Music Assistant](../modules/aspects/services/home-assistant/music-assistant/default.nix)
connects to Home Assistant through its **Home Assistant player provider**.
Select the Voice PE media player entities there to make them playback targets.
The devices connect to Home Assistant first; they don't pair directly with
Music Assistant. The arrows show player control, not the audio stream.

## What Nix configures

The [Home Assistant aspect](../modules/aspects/services/home-assistant/home-assistant.nix)
on [glass](../modules/hosts/glass/default.nix) includes all seven services.
Nix maps the Sonoff dongle into Zigbee2MQTT and the ZBT-2 into OpenThread.
It also configures networking and Zigbee2MQTT discovery. Device pairing and
player selection happen in the apps. The temperature and contact sensors
are examples.
