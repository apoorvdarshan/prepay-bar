# Prepay Bar

Your Gemini API prepaid credit in the Mac menu bar, with an alert before it runs out.

```sh
npm install -g prepay-bar
prepay-bar
```

This installs the signed and notarized app from
[GitHub Releases](https://github.com/apoorvdarshan/prepay-bar/releases) into Applications, after checking its SHA-256.
Newer npm versions may ask you to allow the install script. If the app is not there afterwards, run `prepay-bar install`.

| Command | What it does |
| --- | --- |
| `prepay-bar` | Opens the app |
| `prepay-bar install` | Installs or updates the app |
| `prepay-bar uninstall` | Removes the app and keeps its settings |
| `prepay-bar version` | Shows the versions |

Needs macOS 14 or later and Chrome (or another Chromium browser) signed in to
[AI Studio](https://aistudio.google.com/billing). The app reads that browser's Google sign-in to see your balance:
read [Privacy](https://github.com/apoorvdarshan/prepay-bar#privacy) first.

MIT licensed. Not affiliated with or endorsed by Google.
