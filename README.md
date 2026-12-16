# script_move_videos_and-sub

This script moves videos into folders by matching their names. It is useful when you download many videos with the same name by using thumbnail downloaders. It works with our **YouTube-Thumbnail-Folder-Icon** program.

## Warning: this program MOVES your files

The program does **not** copy files. It takes each video out of the main folder and puts it into a subfolder. There is no automatic undo.

- Try it first on a copy of a small folder.
- Check the match list on screen before you press `A` (move all).
- Each run writes a log file (`move_log_YYYYMMDD_HHMMSS.txt`) inside the new folder, or in the scanned folder when the run makes no new folder. Each line shows the old path and the new path. Use it to move files back.

## Warning: do not run the `.bat` from a shared folder

`move_videos_part9.bat` holds its PowerShell part inside the same file. The `.bat` copies that part to a temporary `.ps1` file in your own temp folder and runs that file. It does not pass the text to `Invoke-Expression`. If the temp folder can not be used, the `.bat` shows an error message and stops. Use `move_videos.ps1` or the `.exe` instead.

A user who can change the `.bat` before you start it can change what it runs. Keep the `.bat` in a folder that only you can write to. Do not run it from a folder that other users share or can change.

## Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1. It is already installed on Windows.
- The `.exe` file is not signed. Windows SmartScreen may show a warning.

## How to use

1. Put the videos and their folders in one folder.
2. Put `move_videos.ps1` (or the `.exe`, or the `.bat`) in that same folder. The program reads that folder only.
3. Start the program in one of these ways:
   - Double-click `MinaHossam_MoveVideos.exe`.
   - Double-click `move_videos_part9.bat`.
   - Or run this in PowerShell:
     ```
     powershell -NoProfile -ExecutionPolicy Bypass -File .\move_videos.ps1
     ```
4. Choose which names to read:
   - `A` or Enter: all languages.
   - `R`: Arabic names only.
   - `E`: names without Arabic letters (English, Cyrillic, Chinese and others).
5. Read the match list. Then type the numbers to move:
   - `1,3,5` or `2-4` selects single items or a range. Arabic digits work too.
   - `A` moves every match. `Q` cancels.
   - `F` and `B` change the page when there is more than one page.
6. Read the last line. It shows how many files moved and where the log file is.

## What moves

- Videos with these extensions: `.mp4 .mkv .avi .mov .wmv .flv .webm .m4v`. To add `.ts`, add it to `$exts` in the script.
- Subtitle files with the same name move with their video. All subtitle formats in `$subExts` are included. A subtitle whose name has extra tags also moves, for example `[Arabic] Best Movies 2024 [site.com].srt`.
- Pictures move with the video too: `.jpg .jpeg .png .webp .bmp .gif .tif .tiff` (`$imgExts`).
- Other files with the same name (`.nfo`, ...) do not move. To move them, set `$MoveAllSameName = $true` in the script.
- A subtitle never moves without its video. If the video stays in the main folder, the subtitle stays too.
- A video with no matching folder gets a new folder named after it. The settings page turns this off.

## How the match works

A subtitle or a picture moves with the video in two cases: its name equals the video name (with up to two language tags), or its words reach the minimum score of the video name. The second case keeps tagged names together.

The score compares the words of the video name with the words of the folder name. A score of 100% means all words match on both sides. The default minimum is 75% (`$Threshold = 0.75`). Folders below the minimum are not offered.

## Changes in this version

The script changed in these parts:

- **Settings are saved.** Press `Save` on the Settings page and the values go to `settings.json` beside the program. The next start loads them. `Restore defaults` deletes the file. The last scanned folder is saved there too and shown when the window opens.
- **Dry run.** The `Dry run` button and the `-DryRun` switch show the plan and write `DRY` lines to the log. No file and no folder changes.
- **Progress and cancel.** The window has a progress bar and a `Cancel` button. The scan and the move run in the background, so the window keeps answering. Cancel stops a long scan within about two seconds; a file that is moving finishes first, and the rest stays put.
- **Full error count.** The window shows the total number of problems and how many more are in the log. The `Open log` button is enabled after any move.
- **Faster scan.** Each file's words are worked out once, and each video only checks the folders and files that share a word with it. A 400-video folder scans about 30 times slower than a 10-video folder (near linear), where the old full comparison never finished in five minutes on a shared-word folder.

- **Safe start from any folder.** The program finds its own folder first. If that fails, it uses the folder from the `.bat` file, then the folder of the `.exe`. Paths with spaces or an apostrophe now work.
- **No console needed.** If output goes to a file or a pipe, the program does not try to clear the screen or resize the window. The old `handle is invalid` error is gone.
- **New match score.** The score is now the average of two values: how much of the video name the folder covers, and how much of the folder name the video covers. The minimum is still 75%.
- **Subtitles follow only their video.** A subtitle file never moves when its video stays in the main folder. The same rule applies when the video is already in the target folder.
- **Log file.** Each run writes `move_log_YYYYMMDD_HHMMSS.txt` inside the new folder (or in the scanned folder when no new folder was made) with one line per file: `MOVED old -> new` or `FAILED old`. Use it to move files back.
- **Duplicate names.** When a file with the same name is already in the folder, the program says so before it moves anything.
- **Frame language filter.** Mode `E` now selects names with no Arabic letters. All other letters pass.
- **Extensions.** `.ts` is no longer in the default video list, because it is also a subtitle type. Add it to `$exts` if you need it.
- **Same code in two files.** The body of `move_videos.ps1` is the same as the PowerShell part of `move_videos_part9.bat`. Change both files together.
- **Window.** The program opens a WinForms window (it is part of PowerShell, so nothing to install). The window shows every match with a tick, so you can clear the rows you do not want before you move. Use `-Console` for the old text screen.
- **New folder.** A video with no matching folder now gets a new folder named after it, for example `CLAUDE CODE с нуля - Урок #1.mp4` goes into `CLAUDE CODE с нуля - Урок #1`. Tags in brackets are dropped. The settings page turns this on and off.
- **Settings.** The window has six values you can change:
  - the minimum match score
  - the video extensions
  - the picture extensions (empty = pictures do not move)
  - the same-name rule
  - the new-folder rule
  - the name-score rule for subtitles and pictures

  The scan uses the new values at once. See `ARCHITECTURE.md` for the split of the code.
- **Packaged `.exe`.** `MinaHossam_MoveVideos.exe` is rebuilt from this version (1.2.0.0). It has no console, so it always opens the window. It is not signed.

## Tests

`tests/Test-MoveVideos.ps1` checks every change above. It builds small folders in `%TEMP%`, runs the real program there, and checks the files on disk. It deletes the temp folder at the end.

Run it in PowerShell:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-MoveVideos.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Core.ps1
```

`tests/Test-Core.ps1` loads `src/Core` and checks one function per case. It needs no files on disk.

Each check prints `PASS` or `FAIL`. The last line shows the totals. The exit code is 0 when all checks pass and 1 when one fails.

The tests cover:

- a folder path with a space and an apostrophe, for the `.ps1` and for the `.bat`
- a start from another working directory
- no `handle is invalid` error when the screen output goes to a file
- the 100% score for a short folder name (the year no longer counts), and the reject of a 67% name
- a subtitle stays when its video stays
- a subtitle moves alone only into the folder that holds its video
- `.ts` files are not videos by default
- a duplicate name writes a `FAILED` line in the log
- the `E` and `R` language filters
- the window: it opens, scans, moves the ticked files, writes the log, and closes
- the settings page: it opens, shows 75, saves 60, and the next scan finds a 62% match
- a video with no matching folder: a new folder is made, the subtitle goes with it, and the log has a `MADE` line
- the text mode when the input or the output is redirected
- the same body in both script files, the file encodings, and the README warning

## Window

On a desktop, the program opens a window instead of the text screen. The window starts in the folder of the script.

- **Folder.** Press `Browse...` to read another folder.
- **Filter.** Choose all languages, Arabic only, or names without Arabic letters.
- **Scan.** The window lists each match with its folder, its score, and its extra files. Every row is ticked.
- **Choose.** Clear the ticks of the rows you do not want. `Check all` and `Uncheck all` help you.
- **Move checked.** The window asks you to confirm, then moves the ticked rows and shows the counts and the log path. A row with `new` in the Score column gets a new folder.
- **Open log.** It opens the log file of the last move. Use it to move files back.
- **Settings.** One window with the steps of the program on top, then two boxes of values: `Matching and moving` (the score and the three rules) and `File types` (the video and picture extensions). Press `Save`, then `Scan` again. The change lasts until you close the program.

The text mode still works. It is used when the input or the output goes to a file or a pipe, and on a computer with no desktop. You can force it:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\move_videos.ps1 -Console
```

The `.ps1` file takes `-Gui` to open the window even when the output is redirected.

The packaged `.exe` has no console window, so it always opens the window.

## Code layout

The code is split into small files. A build step joins them into the two shipped files. `ARCHITECTURE.md` tells how the program works and why each file exists.

- `src/Header.ps1`: the start of the script. Path setup.
- `src/Main.ps1`: the mode choice and the text mode.
- `src/Error.ps1`: the error box and the error text.
- `src/Core/Config.ps1`: the settings object.
- `src/Core/Names.ps1`: the name rules.
- `src/Core/Match.ps1`: the score and the companion files.
- `src/Core/Scan.ps1`: `Get-ScanResult`.
- `src/Core/Move.ps1`: the move and the log.
- `src/Ui/Window.ps1`: the window and its settings page.
- `src/Ui/Console.ps1`: the text screen.
- `src/Ui/Text.ps1`: the long texts.
- `build.ps1`: builds all three shipped files and draws the icon. It runs the three scripts below.
- `src/Build/Make-Icon.ps1`: draws `Mina.ico` (7 sizes, 16 to 256).
- `src/Build/Build-SingleFile.ps1`: builds `move_videos.ps1` and `move_videos_part9.bat`.
- `src/Build/Build-Exe.ps1`: builds the `.exe` and puts `Mina.ico` on it.

Do not edit `move_videos.ps1` or `move_videos_part9.bat` by hand. Change `src/`, then run:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1
```

The version of the `.exe` is `1.2.0.0`. To change it, run `build.ps1 -Version 1.3.0.0`.
To build only the two script files, run `build.ps1 -SkipExe`.

## The three files

- `move_videos.ps1`: the main script. It is built from `src/`.
- `move_videos_part9.bat`: the same body inside a `.bat` file. It is built from `src/`. Use the `.bat` also when the folder path has unusual characters. It runs its body from a temporary `.ps1` file in your temp folder.
- `MinaHossam_MoveVideos.exe`: a packaged copy of `move_videos.ps1`. It has the same behaviour.
