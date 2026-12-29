# Notices

Pythia is free software: you can redistribute it and/or modify it under the
terms of the GNU General Public License as published by the Free Software
Foundation, version 3. It is distributed without any warranty. The full licence
text is in `LICENSE.txt`.

Pythia is a derivative work. The projects below keep their own histories, in
their own repositories.

## Derived from

- **Moonlight for iOS/tvOS** by the Moonlight Game Streaming Project (Cameron
  Gutman, Diego Waxemberg and contributors), GPL-3.0.
  https://github.com/moonlight-stream/moonlight-ios
  The streaming core in `Limelight/` comes from this project.
- **moonlight-ios-vision** by RikuKunMS2, GPL-3.0: the first visionOS port.
  https://github.com/RikuKunMS2/moonlight-ios-vision
- Curved display work by **tht7**, GPL-3.0.
  https://github.com/tht7/moonlight-ios-vision
- **NeoMoonlight** by NeoVectorX, GPL-3.0: the fork this repository started
  from (commit 99ba763, v12.2).
  https://github.com/NeoVectorX/NeoMoonlight

Changes were made for Pythia from 2026-12-19 on. In summary: the iOS and tvOS targets and the NeoMoonlight front end were
removed, the build was moved to XcodeGen with dependencies built from source for
visionOS, audio output was ported from SDL2 to SDL3, and a new SwiftUI front end
was added under `Pythia/` and `PythiaPhone/`, where every
file is new except these four:

- `Pythia/AppDelegate.h` and `Pythia/AppDelegate.m`, from Moonlight for iOS by
  way of NeoMoonlight, changed.
- `Pythia/Pythia-Bridging-Header.h`, started from Moonlight for iOS's bridging
  header, changed.
- `Pythia/ControllerBatteryState.swift`, from NeoMoonlight, not changed.

Other files that came from those projects and were changed: `Limelight/Input/Controller.h`, `Limelight/Input/ControllerSupport.h`, `Limelight/Input/ControllerSupport.m`, `Limelight/Input/StreamView.m`, `Limelight/Network/AppAssetManager.m`, `Limelight/Network/AppListResponse.m`, `Limelight/Network/DiscoveryManager.m`, `Limelight/Network/HttpManager.h`, `Limelight/Network/HttpManager.m`, `Limelight/Stream/Connection.h`, `Limelight/Stream/Connection.m`, `Limelight/Stream/StreamManager.m`, `Limelight/Stream/VideoDecoderRenderer.h`, `Limelight/Stream/VideoDecoderRenderer.m`, `Limelight/TemporaryApp.swift`, `moonlight-common/moonlight-common-c/src/AudioStream.c`, `moonlight-common/moonlight-common-c/src/Limelight.h`, `moonlight-common/moonlight-common-c/src/PlatformSockets.c`, `moonlight-common/moonlight-common-c/src/PlatformSockets.h`, `moonlight-common/moonlight-common-c/src/VideoStream.c`.

## Bundled and linked components

| Component | Licence | Source |
|---|---|---|
| moonlight-common-c | GPL-3.0 | https://github.com/moonlight-stream/moonlight-common-c |
| ENet (inside moonlight-common-c) | MIT | https://github.com/cgutman/enet |
| Opus | BSD 3-Clause | https://github.com/xiph/opus |
| SDL3 | zlib | https://github.com/libsdl-org/SDL |
| OpenSSL (Swift package by Marcin Krzyzanowski) | Apache-2.0 | https://github.com/krzyzanowskim/OpenSSL |
| swift-collections | Apache-2.0 | https://github.com/apple/swift-collections |
| X1Kit | MIT | https://github.com/cgutman/X1Kit |
| Roboto font | Apache-2.0 | https://fonts.google.com/specimen/Roboto |
