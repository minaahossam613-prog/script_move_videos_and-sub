# script_move_videos_and-sub

This script moves videos into folders by matching their names. It is useful when you download many videos with the same name by using thumbnail downloaders. It works with our **YouTube-Thumbnail-Folder-Icon** program.

## Warning: this program MOVES your files

The program does **not** copy files. It takes each video out of the main folder and puts it into a subfolder. There is no automatic undo.

- Try it first on a copy of a small folder.
- Check the match list on screen before you press `A` (move all).
- Each run writes a log file (`move_log_YYYYMMDD_HHMMSS.txt`) in the same folder. Each line shows the old path and the new path. Use it to move files back.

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
- Subtitle files with the same name move with their video. All subtitle formats in `$subExts` are included.
- Other files with the same name (images, `.nfo`, ...) do not move. To move them, set `$MoveAllSameName = $true` in the script.
- A subtitle never moves without its video. If the video stays in the main folder, the subtitle stays too.

## How the match works

The score compares the words of the video name with the words of the folder name. A score of 100% means all words match on both sides. The default minimum is 75% (`$Threshold = 0.75`). Folders below the minimum are not offered.

## Changes in this version

The script changed in these parts:

- **Safe start from any folder.** The program finds its own folder first. If that fails, it uses the folder from the `.bat` file, then the folder of the `.exe`. Paths with spaces or an apostrophe now work.
- **No console needed.** If output goes to a file or a pipe, the program does not try to clear the screen or resize the window. The old `handle is invalid` error is gone.
- **New match score.** The score is now the average of two values: how much of the video name the folder covers, and how much of the folder name the video covers. The minimum is still 75%.
- **Subtitles follow only their video.** A subtitle file never moves when its video stays in the main folder. The same rule applies when the video is already in the target folder.
- **Log file.** Each run writes `move_log_YYYYMMDD_HHMMSS.txt` with one line per file: `MOVED old -> new` or `FAILED old`. Use it to move files back.
- **Duplicate names.** When a file with the same name is already in the folder, the program says so before it moves anything.
- **Frame language filter.** Mode `E` now selects names with no Arabic letters. All other letters pass.
- **Extensions.** `.ts` is no longer in the default video list, because it is also a subtitle type. Add it to `$exts` if you need it.
- **Same code in two files.** The body of `move_videos.ps1` is the same as the PowerShell part of `move_videos_part9.bat`. Change both files together.
- **Window.** The program opens a WinForms window (it is part of PowerShell, so nothing to install). The window shows every match with a tick, so you can clear the rows you do not want before you move. Use `-Console` for the old text screen.
- **Packaged `.exe`.** `MinaHossam_MoveVideos.exe` is rebuilt from this version (1.1.0.0). It has no console, so it always opens the window. It is not signed.

## Tests

`tests/Test-MoveVideos.ps1` checks every change above. It builds small folders in `%TEMP%`, runs the real program there, and checks the files on disk. It deletes the temp folder at the end.

Run it in PowerShell:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-MoveVideos.ps1
```

Each check prints `PASS` or `FAIL`. The last line shows the totals. The exit code is 0 when all checks pass and 1 when one fails.

The tests cover:

- a folder path with a space and an apostrophe, for the `.ps1` and for the `.bat`
- a start from another working directory
- no `handle is invalid` error when the screen output goes to a file
- the 83% score for a short folder name, and the reject of a 71% name
- a subtitle stays when its video stays
- a subtitle moves alone only into the folder that holds its video
- `.ts` files are not videos by default
- a duplicate name writes a `FAILED` line in the log
- the `E` and `R` language filters
- the window: it opens, scans, moves the ticked files, writes the log, and closes
- the text mode when the input or the output is redirected
- the same body in both script files, the file encodings, and the README warning

## Window

On a desktop, the program opens a window instead of the text screen. The window starts in the folder of the script.

- **Folder.** Press `Browse...` to read another folder.
- **Filter.** Choose all languages, Arabic only, or names without Arabic letters.
- **Scan.** The window lists each match with its folder, its score, and its extra files. Every row is ticked.
- **Choose.** Clear the ticks of the rows you do not want. `Check all` and `Uncheck all` help you.
- **Move checked.** The window asks you to confirm, then moves the ticked rows and shows the counts and the log path.
- **Open log.** It opens the log file of the last move. Use it to move files back.

The text mode still works. It is used when the input or the output goes to a file or a pipe, and on a computer with no desktop. You can force it:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\move_videos.ps1 -Console
```

The `.ps1` file takes `-Gui` to open the window even when the output is redirected.

The packaged `.exe` has no console window, so it always opens the window.

## The three files

- `move_videos.ps1`: the main script.
- `move_videos_part9.bat`: the same script inside a `.bat` file. Use the `.bat` also when the folder path has unusual characters.
- `MinaHossam_MoveVideos.exe`: a packaged copy of `move_videos.ps1`. It has the same behaviour.
