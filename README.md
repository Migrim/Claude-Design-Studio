![Claude Design Studio](docs/banner.gif)

> [!WARNING]
> **macOS may say the app "can't be opened" or "can't be verified".** Design Studio isn't signed with an Apple Developer ID or notarized yet, so Gatekeeper blocks the first launch. It is safe to open once you've decided to trust it:
> **right-click the app → Open → Open**, or go to **System Settings → Privacy & Security → Open Anyway**.
> From Terminal: `xattr -dr com.apple.quarantine "/Applications/Design Studio.app"`. You only need to do this once.

A native macOS app for making designs with Claude. You describe what you want, Claude builds it as HTML, and you see the result live in the app.

It can make prototypes, presentations, wireframes, documents, flyers, motion pieces, shader backgrounds and 3D scenes.

Features:

- Edit mode, inline comments and tweak sliders for refining a design without a prompt
- Design systems built from a codebase, a website or your own files, with a component library
- Site capture: colours, type and assets from a live page
- Slash commands in the chat (`/export`, `/model`, `/compact`, `/polish`, `/help` and more)
- A Library for designs, design systems and assets (fonts, images, components), with drag-to-select and a thumbnail size slider
- Light and dark mode, with your choice of accent colour
- Updates inside the app (Design Studio → Check for Updates…)
- Optional encrypted cloud sync between Macs (needs One-Auth, see below)

Export formats:

- PDF, zipped HTML project, standalone HTML, and an offline site with fonts and images included
- PowerPoint, editable or as slide images
- PNG, JPG and WEBP, for a whole design or a single element
- MP4, GIF, animated PNG and ProRes video
- 3D: GLB, USDZ, Blender, transparent cutouts and turntable video
- Handoff to Claude Code

It runs on top of the [Claude Code](https://docs.claude.com/en/docs/claude-code) CLI

![Home screen](docs/screenshots/home.png)

A 3D scene Claude built, with live controls on the right:

![3D scene](docs/demo-3d.gif)

A mobile app prototype in the phone preview:

![Mobile app project](docs/screenshots/mobile-app.png)

Pinning comments on a design, which Claude then applies:

![Comments on a design](docs/screenshots/comments.png)

## Download

Built versions are on the [Releases](../../releases) page. Unzip, drag **Design Studio** to `/Applications` and open it. If macOS blocks it, see the note at the top.

After that the app updates itself: it checks in the background, and **Design Studio → Check for Updates…** does it on demand. Turn the automatic check off in Settings → General → Updates.

A Windows client is planned. It doesn't exist yet.

## Requirements

- macOS 15 or later
- Claude Code installed and signed in
- Optional: `brew install webp` for WEBP export; Blender for the Blender export

## Build from source

You need Swift 6 (Xcode 16 or later, or the command line tools).

```
cd mac
./build.sh
```

This builds the app and installs it to `/Applications/Design Studio.app`.

Sign-in through One-Auth needs credentials that aren't in this repo. Copy `mac/oneauth.env.example` to `mac/oneauth.env` and fill it in. Without it the app still builds, but that sign-in won't work.

## Releasing an update

For maintainers. You need the [GitHub CLI](https://cli.github.com) (`brew install gh && gh auth login`) and the update-signing key in your login Keychain (made once with Sparkle's `generate_keys`).

1. Create `mac/updater.env` (it is gitignored) with two lines: `UPDATE_REPO=owner/repo`, the public GitHub repo the releases go to, and `SU_PUBLIC_KEY=…`, the public half of the signing key (`generate_keys` prints it).
2. Raise the number in `mac/VERSION`.
3. Run `mac/release.sh "What changed"`. It builds, zips and signs the app, then publishes the zip and `appcast.xml` as a GitHub release. Installed copies pick it up at their next check.

Back up the signing key (Keychain Access, or `generate_keys -x`). Without it installed copies can never update.

## Layout

- `mac/Sources/DesignStudio` – the app (SwiftUI)
- `mac/Skills` – built-in skills Claude reads before building a design
- `mac/release.sh`, `mac/build.sh` – publish an update, build and install the app
- `docs` – README images

## License

Apache License 2.0, see [LICENSE](LICENSE). Some of the built-in skills are adapted from [Open Design](https://github.com/nexu-io/open-design), also Apache 2.0, see [mac/Skills/NOTICE.md](mac/Skills/NOTICE.md).
