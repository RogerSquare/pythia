# Pythia

Play your PC's games on Apple Vision Pro and iPhone. Pythia opens on your Steam library instead of
a desktop: pick a game, the PC starts it, and it plays on a big screen in your room. SteamVR games
fill the headset.

![DOGWALK on a curved screen in a living room, and on an open iPhone Duo in front of it](docs/images/hero.webp)

The PC runs [Pythia Host](https://github.com/RogerSquare/pythia-host). Other hosts that speak the
Moonlight protocol, such as [Sunshine](https://github.com/LizardByte/Sunshine) and
[Apollo](https://github.com/ClassicOldSong/Apollo), can stream to it too, without the parts that
need Pythia Host.

> [!NOTE]
> **This is in testing.** The plan is to sell Pythia on the App Store for a one-time price. The
> source stays open, and you can build it yourself.

## What it does

- **On Vision Pro:** a flat or curved screen as big as you like, with a 360-degree place around you
  if you want one.
- **SteamVR games**, through Apple's Foveated Streaming and NVIDIA CloudXR. Play with PlayStation
  VR2 Sense controllers or bare hands (hands are still being worked on).
- **On iPhone and iPhone Duo:** the same library and games on a screen, laid out for each.
- **Controllers:** the ones the system supports, Joy-Con pairs, and the 2026 Steam Controller, which
  Pythia reads by itself.
- **A small gauge while you play**, with the frame rate and the PC's load. In VR it opens when you
  look at it.

![Inside a VR barbershop, Pythia's panel shows the frame rate, the PC's load and the controller settings](docs/images/vr-panel.jpg)

![The Controllers page draws both PlayStation VR2 Sense controllers and lights up what is pressed](docs/images/controllers.jpg)

## What you need

| | |
|---|---|
| **Vision Pro** | visionOS 26 or later. VR games need 26.4 |
| **iPhone** | iOS 27 or later |
| **PC** | Windows 11 with Pythia Host. VR games need an NVIDIA RTX 40 or 50 series card |

## Build it

You need a Mac with Xcode 27 and the visionOS and iOS SDKs.

```sh
git clone https://github.com/RogerSquare/pythia.git
cd pythia
tools/setup.sh          # fetches SDL and Opus, downloads XcodeGen, makes the Xcode project
tools/mbuild.sh sim     # Vision Pro app, for the simulator
tools/mbuild.sh phone   # iPhone app, for the simulator
```

To run it on your own device, open `Pythia.xcodeproj`, choose your team under Signing, and change
the bundle identifier. The Vision Pro app asks for two of Apple's capabilities, Low Latency
Streaming and Foveated Streaming, which your team needs to have. Run `tools/setup.sh` again after
changing `project.yml` or adding files.

| Path | What it is |
|---|---|
| `Pythia/` | The Vision Pro app, and what both apps share |
| `PythiaPhone/` | The iPhone app's own screens |
| `Limelight/` | The streaming core, from Moonlight for iOS |
| `moonlight-common/` | Moonlight's protocol library |
| `Vendor/` | SDL and Opus, built from source |

## Privacy

Pythia has no accounts, ads or analytics. It talks to the PCs you pair, and fetches covers of games
you have not installed from Steam. A log for finding faults can be switched on under Settings, then
About. It goes to your own PC.

## Licence and credits

GPL-3.0: see [LICENSE.txt](LICENSE.txt). [NOTICE.md](NOTICE.md) lists everything Pythia is built on
and what was changed.

Thank you to the people behind [Moonlight](https://github.com/moonlight-stream/moonlight-ios),
[moonlight-ios-vision](https://github.com/RikuKunMS2/moonlight-ios-vision),
[NeoMoonlight](https://github.com/NeoVectorX/NeoMoonlight) and tht7's curved screen.

The pictures come from Apple's Vision Pro simulator, not from a headset. The phone is a 3D render:
[iPhone Duo model](https://sketchfab.com/3d-models/iphone-duo-3d-model-by-pikkme-studio-d2ca6bff92c141d1b1c5759b19d533e0)
by Pikkme Studio, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), re-posed with new
screens. The game is DOGWALK by [Blender Studio](https://studio.blender.org). The barbershop, from
Blender Studio's *Agent 327* ([CC BY](https://www.blender.org/download/demo-files/)), stands in for
a VR game.

Pythia is an independent project. It is not affiliated with Apple, Valve, NVIDIA, Sony, Nintendo or
the Moonlight project.
