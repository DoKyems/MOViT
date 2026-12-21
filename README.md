# MOViT · 3D Sports Motion Analysis

**When did your knee bend most during a turn?** Scrub through a recording in MOViT and watch the video, 3D pose and joint-angle plots move together. Compare two attempts at the same point in the movement, then save a note for your next session.

[**Open the web app**](https://movit3d.com/)　·　[**Get MOViT for iOS**](https://apps.apple.com/kr/app/movit/id6842790304)　·　[Reproduce the graph](#reproduce-the-graph)　·　[Explore the iOS build](#inside-the-repository)

![Two synthetic clips at 2.00 seconds. The reference knee angle is 159.3 degrees and the practice angle is 141.2 degrees.](docs/motion.svg)

*From the simulator’s synthetic clips. The blue leg bends more at 2.00 s. The dashed line follows the reference clip. [View the calculation](docs/motion.mjs).*

## Review a session

- **Track one athlete.** Choose a sport, load a video and select the person to follow.
- **Check a frame.** Pause at a turn or landing and rotate the 3D view. The joint angles stay tied to the pose as the camera moves.
- **Compare attempts.** Review a practice clip alongside a reference and look for differences in timing or range of motion.

<table>
<tr>
<td width="33%" align="center"><a href="docs/start.png"><img width="230" src="docs/start.png" alt="MOViT sport picker with eight sports" /></a></td>
<td width="34%" align="center"><a href="docs/records.png"><img width="230" src="docs/records.png" alt="Ski practice library with two example recordings" /></a></td>
<td width="33%" align="center"><a href="docs/practice-note.png"><img width="230" src="docs/practice-note.png" alt="Practice note linked to a ski recording" /></a></td>
</tr>
<tr>
<td align="center"><b>01　Choose a sport</b></td>
<td align="center"><b>02　Find a session</b></td>
<td align="center"><b>03　Record a cue</b></td>
</tr>
</table>

*Sample sessions in the Korean iPhone interface. Select a screen to enlarge it.*

## From video to joint angles

I built MOViT for iOS and the web. I integrated person detection and tracking with 3D pose estimation, computed joint angles from smoothed pose sequences, and synchronized the plots with video and 3D playback.

| Stage | What happens |
| :--- | :--- |
| **Detection and tracking** | The selected athlete is followed across frames. |
| **Pose estimation** | A hosted service estimates 3D joint positions. The resulting sequence is smoothed before measurement. |
| **Measurement** | For the knee, the hip, knee and ankle form two vectors. Their angle in 3D can differ from what you see in the 2D video. |
| **Playback** | A shared timestamp connects the source frame, the 3D view and the point on the graph. |

## Reproduce the graph

Run this standalone example with Node.js 18 or later. It uses the same synthetic joint coordinates as the simulator fixture and requires no app account, GPU or external packages.

```sh
git clone https://github.com/DoKyems/MOViT.git
cd MOViT
node docs/motion.mjs
```

```text
Reference 2.00 s 159.3°
Practice 2.00 s 141.2°
```

The [script](docs/motion.mjs) writes [docs/motion.svg](docs/motion.svg). It computes the interior angle at the left knee for 36 samples per clip at 12 Hz. A straight leg measures 180°. This example illustrates the geometry using synthetic coordinates, without running the production pose model.

## Inside the repository

This repository contains the packaged iOS client, simulator fixtures and build workflows. The production inference service, model weights and users’ recordings stay outside the repository.

| File | Where to look |
| :--- | :--- |
| [movit-ios.zip](movit-ios.zip) | Xcode project in `App/App.xcodeproj`, bundled web assets in `App/App/public/` and native Capacitor plugins in `NativePlugins/` |
| [movit-simulator-tools.zip](movit-simulator-tools.zip) | Synthetic poses in `ios-qa/fixture.py`, sample video and simulator interaction tests |
| [GitHub Actions](.github/workflows/) | iPhone build checks and TestFlight distribution |
| [codemagic.yaml](codemagic.yaml) | Codemagic build configuration |

<details>
<summary><b>Compile the iOS client without signing</b> · macOS and Xcode</summary>

From a fresh checkout, run these commands at the repository root. Xcode needs access to its Swift package dependencies.

```sh
unzip -q movit-ios.zip -d release
xcodebuild -project release/App/App.xcodeproj -scheme App \
  -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

This checks compilation. Running the full analysis experience requires the hosted service. The package on `main` can differ from the current App Store release.

</details>
