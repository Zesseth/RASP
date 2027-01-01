# RASP
Reaper Archiving System Project

A Lua plugin for Reaper DAW that provides automatic project versioning with full media backup.

## Features (v0.2)

- **Dockable UI** - Native Reaper interface
- **Auto-versioning** - Saves a full project copy into a new version folder
- **Dual Saving Mode** - Choose between Native (Reaper dialog) or Auto (fully automated)
- **Conflict Handling** - Smart handling when version folder already exists
- **Linux support** - Tested on Debian Linux

## Requirements

### Required
- **Reaper DAW** v6.0 or newer (tested with v7.x)
- **Operating System**: Linux (Debian)

### Recommended
No extensions or additional software needed.

> **Note:** Windows is not supported. Archiving relies on `cp` and `rm` shell commands which are not available on Windows.

## Project Structure

```
RASP/
├── RASP.lua              # Main entry point
├── modules/
│   ├── config.lua        # Settings & ExtState
│   ├── file_operations.lua   # File copying
│   ├── gui.lua           # User interface
│   └── versioning.lua    # Version logic
└── docs/
    └── installation.md   # Setup guide
```

## Quick Start

1. Copy `RASP/` folder to Reaper's `Scripts/` directory
2. In Reaper: Actions → Load ReaScript → Select `RASP.lua`
3. Run the script to open RASP window
4. Select saving method (Native/Auto)
5. Click "Create New Version" to version your project

See [installation guide](docs/installation.md) for detailed instructions.

## Version Format

```
MyProject/MyProject.rpp            → Original
MyProject_v001/MyProject_v001.rpp  → Version 1
MyProject_v002/MyProject_v002.rpp  → Version 2
```

---

## Versioning Guide

### Saving Method Selection

RASP provides two methods for creating new versions. You can switch between them using the **Native / Auto** toggle in the Versioning section.

<!-- TODO: Add screenshot of versioning section with switch -->

### Native Mode

Opens Reaper's built-in "Save As" dialog.

**When to use:**
- You want full control over save location
- You need to manually select which media to copy
- You're familiar with Reaper's "Copy all media" options

**How it works:**
1. Click "Create New Version"
2. Reaper's Save As dialog opens
3. Choose location and enable "Copy all media into project directory"
4. Save

**Console output:**
```
RASP: Opening Save As dialog...
   💡 Tip: Enable 'Copy all media into project directory' for safe versioning
```

### Auto Mode

Fully automated versioning that saves the complete project into a new version folder.

**When to use:**
- You want fast, reliable versioning without a dialog

**Note:** Auto mode does **not** copy media files — ReaScript exposes no API for Reaper's "Copy all media into project directory". Media references are saved unchanged, so a new version can still point at media in older folders. Use Native mode when you need a self-contained folder.

**How it works:**
1. Click "Create New Version"
2. RASP automatically:
   - Calculates next version number (v001 → v002)
   - Creates new folder `ProjectName_v002/`
   - Saves the full project as `ProjectName_v002/ProjectName_v002.rpp` and switches to it
   - Leaves media files where they are (references unchanged)

**Console output (success):**
```
RASP: Creating version _v002...
   📁 Target: /home/user/Projects/MySong_v002
✅ RASP: Version created successfully!
   📄 Project: MySong_v002.rpp
   📂 Location: /home/user/Projects/MySong_v002
```

**Console output (error):**
```
❌ RASP Error: Save failed: project file not found at /home/user/Projects/MySong_v002/MySong_v002.rpp
```

### Conflict Handling

If the target version folder already exists, RASP shows a dialog with three options:

| Option | Result |
|--------|--------|
| **Yes** (Increment version) | Skips to the next available version number |
| **No** (Overwrite) | Saves into the existing folder |
| **Cancel** (Do nothing) | Aborts, no changes made |

### Media References and Archiving Safety

Reaper projects can have media references that are:
- **Absolute paths** - Point to specific locations on disk
- **Relative paths** - Point relative to project file location

Because Auto mode does not copy media, a new version can still reference media inside older version folders. To prevent data loss, archiving:

1. Skips any version folder that a retained or open project references
2. Keeps the source folder when the archived copy still references source paths
3. Materializes symlinks when copying, so archived folders stay self-contained

Use **Native mode** with "Copy all media into project directory" when you want each version folder to be fully self-contained.

---

## Roadmap

### Version 0.1 ✅
- RASP UI / plugin to Reaper
- Auto version from RASP UI
- Increment version number when versioning

### Version 0.2 ✅
- Safe versioning: increment version and save automatically using Reaper's native save
- Native/Auto mode selection (Auto = fully automated, Native = opens Reaper's Save As dialog)
- Conflict handling when version folder already exists (overwrite / increment / do nothing)
- Archive current project versions to a local drive
- UI for archiving with configurable "versions to keep" count

### Version 0.3 (planned)
- Archive current project to Backblaze B2 cloud storage
- Restore project from Backblaze B2 archive

### Version 0.4 (planned)
- Configuration for Reaper media folder path
- Find all Reaper projects from configured media folder
- Select which projects to archive and how many versions to keep per project

### Future
- Additional cloud storage destinations (Amazon S3, Azure Blob Storage, Storj)
- Windows support (no plans currently — archiving requires shell commands unavailable on Windows)
    
