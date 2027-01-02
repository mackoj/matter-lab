# Matter Lab

An app for iPhone, iPad and Mac that tries [swift-matter](https://github.com/mackoj/swift-matter) on real
[Matter](https://csa-iot.org/all-solutions/matter/) devices: add them, command them, and see everything they say.

<img src="docs/add.png" width="240" alt="Adding a device: its code, and the devices ready on the network"> <img src="docs/device.png" width="240" alt="A color light with its switch, its sliders and its clusters">

- **Add** a device with its digits or its QR code, and see which ones on the network wait to be added.
- **Use** it: lights in white and in color, plugs, and temperature, humidity, contact and occupancy sensors, followed live.
- **Inspect** it: every endpoint, cluster and attribute, by name, whatever the device is.
- **Share** it with another app, or remove it.
- **Let AI agents use it**, on the Mac: lights and plugs, for the agents you allow.
- **Report** what went wrong: a log with timings, and an export of what a device says, without what identifies your home.

## Try it with a real device

1. Open `MatterLab.xcodeproj` and run it on your Mac. For an iPhone, first create `App/Local.xcconfig`, which Git
   ignores, with the line `DEVELOPMENT_TEAM = <your team>`.
2. Allow access to the local network when the system asks.
3. In the app that controls the device now, turn on pairing mode. In Apple Home: the accessory's settings, then *Turn On
   Pairing Mode*. It shows a code, which works for some minutes.
4. In Matter Lab, *Add a device*, and type that code. The device then obeys both apps.

A device fresh from its box can't be added directly yet: swift-matter has no Bluetooth setup. Matter Lab accepts any
device, genuine or not, and says so. Both are on the [roadmap](https://github.com/users/mackoj/projects/3).

> [!NOTE]
> Before you delete the app, remove the devices in it. Otherwise each keeps Matter Lab as an owner, until you remove it
> from the device's list of connected services, or reset the device.

## Try it without one

```
swift run lab-light
```

This is a color lamp with a temperature and a contact sensor, in the terminal. Its code is `34970112332`.

## Let an AI agent use your devices

On the Mac, *AI agents* in the toolbar opens a [Model Context Protocol](https://modelcontextprotocol.io) server while
the app runs. It is off until you turn it on. *Copy the command for Claude Code* gives what to paste in a terminal; any
other client needs the address and the token.

An agent can list the devices, read them, turn lights and plugs on and off, and set brightness and color. It can't add,
remove or share a device. Only programs on the same Mac that have the token get in, and the log shows each command.

## How it is made

`App/` only opens the window. Everything else is the `LabFeature` package target, where `swift test` runs it against a
lamp in the same process, over real sockets. `scripts/ui-test.sh` drives the app in a simulator against `lab-light`.

`BonjourDiscovery` finds devices with the system's Bonjour. An iPhone app then needs no multicast entitlement, unlike
with swift-matter's own `MulticastDiscovery`.

The server for AI agents is made with the [Swift SDK for MCP](https://github.com/modelcontextprotocol/swift-sdk), which
only the Mac's app contains. `scripts/make-icon.sh` draws the icon.

`MatterLab.xcodeproj` is generated from `project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen), and committed.

## Requirements

Built with Xcode 27.3; macOS 15 or iOS 18 to run it.

## License

[MIT](LICENSE). The names of clusters and device types come from swift-matter, which makes them from the Matter
SDK, under the Apache License 2.0: see [NOTICE](NOTICE). Matter Lab is not certified by, or affiliated with, the Connectivity Standards Alliance.
