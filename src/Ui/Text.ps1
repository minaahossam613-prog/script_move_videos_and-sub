# ================= Texts: the long messages of the window in one place =================

# The "How it works" page. It tells the same steps for the window and the text mode.
function Get-HowItWorksText {
@'
How the program works

1. Find the folder
The program reads the folder that holds the script or the .exe. The .bat file
passes its own folder. The program never moves itself.

2. Choose which names to read
A = all names, R = names with Arabic letters, E = names without Arabic letters.

3. Read the folder
It lists the subfolders and the video files in the main folder. A video is a file
with one of the video extensions set on the Settings page.

4. Score each video against each subfolder
The name is split into words. Arabic letter variants are unified and diacritics are
removed. Quality words (1080p, x264, ...) and years (2024) do not count in the score,
so The.Movie.2024.1080p.x264.mp4 scores like The Movie. The score has two halves: the
part of the video words found in the folder, and the part of the folder words found in
the video. The average is the score. The best folder wins. On a score tie, the folder
with more words wins. On an exact tie (same score and same word count) the program
asks you to pick one of the folders; nothing moves silently. A folder below the
minimum score is not used. If no folder reaches the minimum, the video gets a new
folder named after it. This is the "Make a folder" value on the Settings page.

5. Attach the files that belong to the video
Subtitles and pictures move with the video. A file belongs to the video in two ways:
  a) its name equals the video name, with up to two language tags allowed:
     Video.mp4 + Video.en.srt + Video.ar.forced.srt
  b) its words reach the minimum score of the video name, so tags do not stop it:
     [Arabic] Video [site.com].srt and Video.jpg move with Video.mp4
Rule (b) is the "Match by name score" value. Other files stay. The "Move every file"
value takes every file with the same name.

6. Handle subtitles left in the main folder
A subtitle with no video in the main folder is matched to a video that was moved
before. It moves only when that video sits in a subfolder. A subtitle never moves
while its video is still in the main folder.

7. Show the plan
The list shows the video, its folder, the score, and the extra file count.
In the window every row has a tick. In the text mode you type numbers such as
1,3,5 or 2-4. Nothing moves before you confirm.

8. Move
Each file moves with the Windows API (MoveFileExW) and a \\?\ long-path prefix,
so long names and names in other alphabets work. The program never overwrites:
a name that already exists in the target folder is an error, not a replace.
A video that fails keeps its subtitles beside it.
The Dry run button and the -DryRun switch show the plan and write DRY lines
to the log without touching any file. The Cancel button stops a scan or a move
between files; files already moved stay moved.

9. Write the log
The log move_log_YYYYMMDD_HHMMSS.txt goes inside the new folder that the run made.
When the run makes no new folder, it goes in the scanned folder.
One line per file: MOVED old -> new, or FAILED old -> new : reason.
Use the log to move files back by hand. There is no automatic undo.

10. Settings and the last folder
Settings are saved in settings.json beside the program when you press Save, and
loaded at the next start. Restore defaults deletes that file. The last scanned
folder is saved there too and shown when the window opens again.
'@
}

# The part of the Settings page that is not editable.
function Get-SettingsInfoText {
    $c = $script:Config
    $sameName = 'No (subtitle files only)'
    if ($c.MoveAllSameName) { $sameName = 'Yes (every file with the same name)' }
    $newFolder = 'No'
    if ($c.CreateFolder) { $newFolder = 'Yes (named after the video)' }
    $matchByName = 'No (same name only)'
    if ($c.MatchCompanions) { $matchByName = 'Yes (tags are allowed)' }
@"
$($c.SubExts.Count) subtitle formats move with a video. Language filter: A = all names, R = Arabic letters, E = no Arabic letters.
Log: move_log_YYYYMMDD_HHMMSS.txt inside the new folder (or in the scanned folder if no new folder was made), one line per file (MOVED or FAILED).
"@
}
