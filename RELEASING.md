# LaunchLab Releasing

Private source repo:
`DankeQT-Tech/Launchlab`

Public download repo:
`DankeQT-Tech/LaunchLab-release`

First-time setup:

```bash
npm install
```

Build a clean local release zip:

```bash
npm run release:build
```

Publish the latest public GitHub release:

```bash
npm run release:publish
```

The publish script:

- builds a clean package with comments removed
- creates `LaunchLab.zip`
- creates `LaunchLab-v<version>.zip`
- uploads both to the public release repo
- updates the latest release link

Public links:

- Release page: `https://github.com/DankeQT-Tech/LaunchLab-release/releases/latest`
- Direct download: `https://github.com/DankeQT-Tech/LaunchLab-release/releases/latest/download/LaunchLab.zip`
