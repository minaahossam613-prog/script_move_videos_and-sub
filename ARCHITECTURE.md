# The structure of the program

This file describes how the program works, and how the code is split today.
The split is done. `move_videos.ps1` and `move_videos_part9.bat` are now build
output. Change the files in `src/`, then run `src/Build/Build-SingleFile.ps1`.

## Part 1 - How the program works today

One file, `move_videos.ps1`, runs in five stages. The window and the text mode use
the same two functions, so both modes do the same work.

```
start
  |
  +-- path setup      env:BATDIR, env:BATFILE (script / .bat / .exe folder)
  +-- mode choice     -Console, -Gui, .exe name, or real console?
  |
  +-- Get-ScanResult  (README: "How the match works")
  |     1. list the subfolders and the video files
  |     2. build the token list of each folder name
  |     3. score every video against every folder, keep the best
  |     4. keep a match only when score >= $Threshold (0.75)
  |     5. attach same-name subtitle files to each video
  |     6. move a leftover subtitle only to a folder that holds its video
  |     7. return one object: Plan, NoMatch, counts
  |
  +-- user choice     window: ticks in the list
  |                   text:   numbers, ranges, A, Q, F, B
  |
  +-- Invoke-Move     MoveFileExW with the \\?\ long-path prefix
  |                   no overwrite, one log line per file
  |
  +-- log             move_log_YYYYMMDD_HHMMSS.txt in the new folder (else in the scanned folder)
```

### Blocks inside the file today

| Lines (about) | Block | Used by |
| --- | --- | --- |
| 1-60 | path setup, console detection, mode choice | both |
| 60-190 | banner, `Wait-Key`, `Read-LineAnim`, `Normalize-Input`, `Parse-Selection` | text mode |
| 190-240 | settings (`$Threshold`, `$exts`, `$subExts`, `$MoveAllSameName`) | both |
| 240-330 | name rules: `Normalize-Text`, `Get-Tokens`, `Get-MatchScore`, `Test-Lang`, `Get-Key`, `Get-Stems`, `Get-Companions` | both |
| 330-490 | `Get-ScanResult` | both |
| 490-600 | `Get-LongPath`, `Move-Long`, `Start-Log`, `Write-Log`, `Invoke-Move` | both |
| 600-790 | `Show-Gui` (window, list, buttons, settings) | window |
| 790-849 | text mode: steps 1-5, error box, close | text mode |

### Problems of one file

1. The window and the text mode share one scope, so a change in one mode can break the other.
2. The `.bat` carries a copy of the body. Every edit must be copied to both files.
3. No test can load one function alone. The tests run the whole program in a temp folder.
4. The settings are loose variables in the middle of the code.
5. The file is 849 lines, so a reader cannot see the flow at once.

## Part 2 - The structure today

Small files, one job per file. A build step joins them into the one file that ships,
so the `.bat`, the `.exe` and the tests keep their current form.

```
build.ps1                draws Mina.ico, then runs both build steps below, in order
src/
  Header.ps1             param block, path setup, console window size
  Main.ps1               console detection, mode choice, text mode
  Error.ps1              the catch block: error box or error line
  Core/
    Config.ps1           one $script:Config object: score, extensions, sub extensions, same-name rule
    Names.ps1            Normalize-Text, Get-Tokens, Get-Key, Get-Stems, Get-FolderName
    Match.ps1            Get-MatchScore, Test-Lang, Get-Companions
    Scan.ps1             Get-ScanResult  (returns the plan object, no printing)
    Move.ps1             Get-LongPath, New-FolderLong, Move-Long, Start-Log, Write-Log, Invoke-Move
  Ui/
    Console.ps1          banner, Wait-Key, Read-LineAnim, Parse-Selection, Show-Plan
    Window.ps1           Show-Gui, settings page
    Text.ps1             the long texts of the window (how it works, settings info)
  Build/
    Make-Icon.ps1        draws Mina.ico in the root (the window and the .exe use it)
    Build-SingleFile.ps1 writes move_videos.ps1 and move_videos_part9.bat in the root
    Build-Exe.ps1        runs ps2exe on move_videos.ps1 with Mina.ico
tests/
  Test-MoveVideos.ps1    the end-to-end tests
  Test-Core.ps1          loads Core/*, checks one function per case, no files on disk
```

The build writes the two shipped files in the repository root, because the tests,
the `.exe` build and the README use those paths.

### Rules for the split

1. A function in `Core/` prints nothing. It returns objects. Only `Ui/` prints.
2. A function in `Core/` takes its input as parameters. No `$env:` reads and no globals,
   except the log path, which becomes a parameter or a small log object.
3. `Scan` and `Move` do not know about the window or the console.
4. Every text the user sees is in `Ui/Text.ps1`, so the window and the text mode say the same thing.
5. The order of the join is fixed: Config, Names, Match, Scan, Move, Ui, Main.
6. `Build-SingleFile.ps1` writes the `.ps1` with a BOM and CRLF, and the `.bat` without a BOM and with CRLF.
   The current test that compares both bodies stays true.

## Part 3 - The steps that were done

Each step ended with a green test run. Steps 1 to 7 are done. Step 8 is done, but
the settings are not saved between runs.

1. **Add the build step.** Move the current file to `src/Main.ps1` unchanged.
   `Build-SingleFile.ps1` must produce exactly today's `move_videos.ps1` and `.bat` (byte compare).
   No behaviour change.
2. **Pull out `Core/Names.ps1` and `Core/Match.ps1`.** Pure functions, no state.
   Add `tests/Test-Core.ps1` with one case per function.
3. **Pull out `Core/Config.ps1`.** The four settings become one object with defaults.
   The scan and the move take the object as a parameter. The window shows its values (see Part 4).
4. **Pull out `Core/Scan.ps1` and `Core/Move.ps1`.** Keep `Get-ScanResult` and `Invoke-Move`
   as the only two names the UI calls.
5. **Pull out `Ui/Console.ps1` and `Ui/Window.ps1`.** `Main.ps1` becomes about 20 lines.
6. **Pull out `Ui/Text.ps1`.** One place for every message and for the "How it works" page.
7. **Add `Build-Exe.ps1`.** The exe build command lives in one file, so the version is not typed by hand.
8. **Optional: make the settings editable in the window.** The settings page writes the values of
   `$Config` and the scan reads them. Then rebuild the `.bat`, the `.ps1` and the `.exe`.

### Test plan per step

| Step | Check |
| --- | --- |
| 1 | byte compare of the built files with today's files |
| 2, 3, 4 | `Test-Core.ps1` plus the current 66 checks |
| 5, 6 | the current window test (it opens, scans, moves, closes) |
| 7 | the exe starts and its version is correct |
| 8 | one window test that changes the score and moves a file |

### Risks

- **The `.bat` copy.** A build step removes the hand copy. Until then, change both files together.
- **The `.exe` name check.** `$env:BATFILE -like '*.exe'` must stay in `Main.ps1`.
- **Global state.** `$script:logPath` and `$script:ui` are globals today. Steps 2 and 5 remove them.
- **Error style.** `$ErrorActionPreference = 'Stop'` at the top of the body must stay first,
  because both the `.bat` split and the tests use it as the start mark.

## Part 4 - The settings window

The window has a `Settings` button. It opens a window with two pages:

- **How it works**: the nine stages above, in short sentences.
- **Settings**: the minimum score, the video extensions and the same-name rule are
  editable. The subtitle formats, the language filter and the log name are shown
  for information.

`Save` writes the three values to `$script:Config`. The next `Scan` reads them.
The values are not saved between runs: a new start uses the defaults of
`Core/Config.ps1`. To keep a value for every run, change the default line there
and rebuild.
