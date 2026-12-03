# Claude Design Studio

A native macOS app for making designs with Claude. You describe what you want, Claude builds it as HTML, and you see the result live in the app.

It can make prototypes, presentations, wireframes, documents, flyers and motion pieces. Results export to PDF, a zipped HTML project, or PowerPoint.

It runs on top of the [Claude Code](https://docs.claude.com/en/docs/claude-code) CLI, so you need that installed and signed in.

![Home screen](docs/screenshots/home.png)

A product sheet (document) with its chat on the left:

![Document project](docs/screenshots/document.png)

A mobile app prototype in the phone preview:

![Mobile app project](docs/screenshots/mobile-app.png)

## Download

Built versions are on the [Releases](../../releases) page.

A Windows client is planned. It doesn't exist yet.

## Requirements

- macOS 15 or later
- Claude Code installed and signed in

## Build from source

You need Swift 6 (Xcode 16 or later, or the command line tools).

```
cd mac
./build.sh
```

This builds the app and installs it to `/Applications/Design Studio.app`.

Sign-in through One-Auth needs credentials that aren't in this repo. Copy `mac/oneauth.env.example` to `mac/oneauth.env` and fill it in. Without it the app still builds, but that sign-in won't work.

## Layout

- `mac/Sources/DesignStudio` – the app (SwiftUI)
- `mac/Skills` – built-in skills Claude reads before building a design

## License

Apache License 2.0, see [LICENSE](LICENSE). Some of the built-in skills are adapted from [Open Design](https://github.com/nexu-io/open-design), also Apache 2.0, see [mac/Skills/NOTICE.md](mac/Skills/NOTICE.md).
