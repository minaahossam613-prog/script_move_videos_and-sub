# ================= Window mode (WinForms, inside PowerShell) =================
function Show-Gui {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()

    Load-Settings
    $script:cancelRequested = $false
    $script:closingAfterStop = $false
    $script:bgHandle = $null   # plan 3.3: the background scan/move handle (null when idle)
    $script:workTimer = $null

    $ui = @{}
    $script:ui = $ui
    $script:lastScan = $null
    $script:lastLog = $null

    $font      = New-Object Drawing.Font('Segoe UI', 9)
    $boldFont  = New-Object Drawing.Font('Segoe UI', 15, [Drawing.FontStyle]::Bold)
    $gray      = [Drawing.Color]::FromArgb(92, 100, 112)
    $darkBlue  = [Drawing.Color]::FromArgb(24, 45, 74)

    $form = New-Object Windows.Forms.Form
    $form.Text          = 'Move Videos and Subtitles'
    $form.ClientSize    = New-Object Drawing.Size(964, 620)
    $form.MinimumSize   = New-Object Drawing.Size(800, 540)
    $form.StartPosition = 'CenterScreen'
    $form.Font          = $font
    $form.BackColor     = [Drawing.Color]::FromArgb(246, 247, 249)
    # The window uses Mina.ico beside the script, or the icon inside the .exe.
    try {
        $icoFile = Join-Path $PSScriptRoot 'Mina.ico'
        $exeName = [IO.Path]::GetFileNameWithoutExtension([Windows.Forms.Application]::ExecutablePath)
        if (Test-Path -LiteralPath $icoFile) { $form.Icon = New-Object Drawing.Icon $icoFile }
        elseif ($exeName -ne 'powershell') { $form.Icon = [Drawing.Icon]::ExtractAssociatedIcon([Windows.Forms.Application]::ExecutablePath) }
    } catch {}
    $ui.Form = $form

    $title = New-Object Windows.Forms.Label
    $title.Text      = 'Move Videos and Subtitles'
    $title.Font      = $boldFont
    $title.ForeColor = $darkBlue
    $title.AutoSize  = $true
    $title.Location  = New-Object Drawing.Point(12, 8)
    $form.Controls.Add($title)

    $sub = New-Object Windows.Forms.Label
    $sub.Text      = 'Videos go into the folder that matches their name. A subtitle moves only with its video.'
    $sub.ForeColor = $gray
    $sub.AutoSize  = $true
    $sub.Location  = New-Object Drawing.Point(14, 40)
    $form.Controls.Add($sub)

    $lblFolder = New-Object Windows.Forms.Label
    $lblFolder.Text     = 'Folder:'
    $lblFolder.AutoSize = $true
    $lblFolder.Location = New-Object Drawing.Point(14, 78)
    $form.Controls.Add($lblFolder)

    $txtFolder = New-Object Windows.Forms.TextBox
    $txtFolder.Location = New-Object Drawing.Point(78, 75)
    $txtFolder.Size     = New-Object Drawing.Size(784, 25)
    $txtFolder.Anchor   = 'Top,Left,Right'
    $txtFolder.Text     = [string]$env:BATDIR
    $lastFolder = Get-LastFolder
    if ($lastFolder -and (Test-Path -LiteralPath $lastFolder -PathType Container)) { $txtFolder.Text = $lastFolder }
    $ui.TxtFolder = $txtFolder
    $form.Controls.Add($txtFolder)

    $btnBrowse = New-Object Windows.Forms.Button
    $btnBrowse.Text     = 'Browse...'
    $btnBrowse.Location = New-Object Drawing.Point(870, 74)
    $btnBrowse.Size     = New-Object Drawing.Size(82, 28)
    $btnBrowse.Anchor   = 'Top,Right'
    $ui.BtnBrowse = $btnBrowse
    $form.Controls.Add($btnBrowse)

    $grpMode = New-Object Windows.Forms.GroupBox
    $grpMode.Text     = 'Which video names should be read?'
    $grpMode.Location = New-Object Drawing.Point(14, 112)
    $grpMode.Size     = New-Object Drawing.Size(470, 58)
    $form.Controls.Add($grpMode)

    $rbAll = New-Object Windows.Forms.RadioButton
    $rbAll.Text     = 'All languages'
    $rbAll.AutoSize = $true
    $rbAll.Location = New-Object Drawing.Point(14, 24)
    $rbAll.Checked  = $true
    $grpMode.Controls.Add($rbAll)
    $ui.RbAll = $rbAll

    $rbArabic = New-Object Windows.Forms.RadioButton
    $rbArabic.Text     = 'Arabic only'
    $rbArabic.AutoSize = $true
    $rbArabic.Location = New-Object Drawing.Point(140, 24)
    $grpMode.Controls.Add($rbArabic)
    $ui.RbArabic = $rbArabic

    $rbOther = New-Object Windows.Forms.RadioButton
    $rbOther.Text     = 'Non-Arabic only'
    $rbOther.AutoSize = $true
    $rbOther.Location = New-Object Drawing.Point(260, 24)
    $grpMode.Controls.Add($rbOther)
    $ui.RbOther = $rbOther

    $btnScan = New-Object Windows.Forms.Button
    $btnScan.Text     = 'Scan'
    $btnScan.Location = New-Object Drawing.Point(498, 124)
    $btnScan.Size     = New-Object Drawing.Size(120, 34)
    $btnScan.Font     = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
    $ui.BtnScan = $btnScan
    $form.Controls.Add($btnScan)

    $lblInfo = New-Object Windows.Forms.Label
    $lblInfo.Location = New-Object Drawing.Point(14, 180)
    $lblInfo.Size     = New-Object Drawing.Size(936, 34)
    $lblInfo.Anchor   = 'Top,Left,Right'
    $lblInfo.ForeColor = $gray
    $lblInfo.Text     = 'Choose a folder, then press Scan.'
    $ui.LblInfo = $lblInfo
    $form.Controls.Add($lblInfo)

    $lv = New-Object Windows.Forms.ListView
    $lv.Location      = New-Object Drawing.Point(14, 220)
    $lv.Size          = New-Object Drawing.Size(936, 300)
    $lv.Anchor        = 'Top,Bottom,Left,Right'
    $lv.View          = 'Details'
    $lv.CheckBoxes    = $true
    $lv.FullRowSelect = $true
    $lv.HideSelection = $false
    $lv.HeaderStyle   = 'Nonclickable'
    $lv.BackColor     = [Drawing.Color]::White
    [void]$lv.Columns.Add('Video', 330)
    [void]$lv.Columns.Add('Folder', 300)
    [void]$lv.Columns.Add('Score', 70)
    [void]$lv.Columns.Add('Extra', 80)
    $ui.Lv = $lv
    $lv.Add_MouseClick({
        param($sender, $e)
        if ($e.Button -ne 'Left') { return }
        if ($e.X -lt 28) { return }   # the tick box: let the user tick or untick without opening the picker
        $hit = $lv.HitTest($e.Location)
        if (-not $hit -or -not $hit.Item) { return }
        $it = $hit.Item.Tag
        if ($it -and $it.Tie) { & $script:ui.TiePick $hit.Item }
    })
    $form.Controls.Add($lv)

    $bannerTimer = New-Object Windows.Forms.Timer
    $bannerTimer.Interval = 150
    $bannerTimer.Add_Tick({
        if ($script:ui.ProgressBar -and $bannerTimer.Enabled) {
            $u = $script:ui
            try { $u.ProgressBar.PerformStep() } catch {}
        }
    })
    $bannerTimer.Enabled = $false
    $ui.ProgressTimer = $bannerTimer

    # Plan 3.3: the worker timer. It reads the background token (done/total) and
    # paints the bar, so the window keeps answering while the scan/move runs.
    $workTimer = New-Object Windows.Forms.Timer
    $workTimer.Interval = 100
    $script:workTimer = $workTimer
    $ui.WorkTimer = $workTimer
    $workTimer.Add_Tick({
        $h = $script:bgHandle
        if (-not $h) { return }
        $u = $script:ui
        try {
            $tok = $h.Token
            if ($tok.Total -gt 0) {
                if ($u.ProgressBar.Maximum -ne $tok.Total) { $u.ProgressBar.Maximum = $tok.Total }
                $u.ProgressBar.Value = [math]::Min([int]$tok.Done, $u.ProgressBar.Maximum)
            }
            $res = Get-BackgroundResult $h
            if (-not $res.Finished) { return }
            # The worker is done. Stop the poll timer and hand the result to the closer.
            # When the user closed the window, skip the result message and close.
            $workTimer.Stop()
            $closer = $script:bgCloser
            $script:bgHandle = $null
            $script:bgCloser = $null
            if (-not $script:closingAfterStop) {
                if ($closer) { & $closer $res $h }
            } else {
                try { $form.Close() } catch {}
            }
        } catch {}
    })

    $prog = New-Object Windows.Forms.ProgressBar
    $prog.Location = New-Object Drawing.Point(14, 506)
    $prog.Size     = New-Object Drawing.Size(936, 16)
    $prog.Anchor   = 'Bottom,Left,Right'
    $prog.Minimum  = 0
    $prog.Maximum  = 100
    $prog.Value    = 0
    $ui.ProgressBar = $prog
    $form.Controls.Add($prog)

    $lblStatus = New-Object Windows.Forms.Label
    $lblStatus.Location  = New-Object Drawing.Point(14, 528)
    $lblStatus.Size      = New-Object Drawing.Size(936, 20)
    $lblStatus.Anchor    = 'Bottom,Left,Right'
    $lblStatus.ForeColor = $darkBlue
    $lblStatus.Text      = 'Ready.'
    $ui.LblStatus = $lblStatus
    $form.Controls.Add($lblStatus)

    $btnAll = New-Object Windows.Forms.Button
    $btnAll.Text     = 'Check all'
    $btnAll.Location = New-Object Drawing.Point(14, 556)
    $btnAll.Size     = New-Object Drawing.Size(96, 32)
    $btnAll.Anchor   = 'Bottom,Left'
    $ui.BtnAll = $btnAll
    $form.Controls.Add($btnAll)

    $btnNone = New-Object Windows.Forms.Button
    $btnNone.Text     = 'Uncheck all'
    $btnNone.Location = New-Object Drawing.Point(118, 556)
    $btnNone.Size     = New-Object Drawing.Size(106, 32)
    $btnNone.Anchor   = 'Bottom,Left'
    $ui.BtnNone = $btnNone
    $form.Controls.Add($btnNone)

    $btnMove = New-Object Windows.Forms.Button
    $btnMove.Text     = 'Move checked'
    $btnMove.Location = New-Object Drawing.Point(232, 556)
    $btnMove.Size     = New-Object Drawing.Size(120, 32)
    $btnMove.Anchor   = 'Bottom,Left'
    $btnMove.Font     = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
    $ui.BtnMove = $btnMove
    $form.Controls.Add($btnMove)

    $btnLog = New-Object Windows.Forms.Button
    $btnLog.Text     = 'Open log'
    $btnLog.Location = New-Object Drawing.Point(360, 556)
    $btnLog.Size     = New-Object Drawing.Size(96, 32)
    $btnLog.Anchor   = 'Bottom,Left'
    $btnLog.Enabled  = $false
    $ui.BtnLog = $btnLog
    $form.Controls.Add($btnLog)

    $btnDry = New-Object Windows.Forms.Button
    $btnDry.Text     = 'Dry run'
    $btnDry.Location = New-Object Drawing.Point(464, 556)
    $btnDry.Size     = New-Object Drawing.Size(110, 32)
    $btnDry.Anchor   = 'Bottom,Left'
    $ui.BtnDry = $btnDry
    $form.Controls.Add($btnDry)

    $btnCancel = New-Object Windows.Forms.Button
    $btnCancel.Text     = 'Cancel'
    $btnCancel.Location = New-Object Drawing.Point(582, 556)
    $btnCancel.Size     = New-Object Drawing.Size(84, 32)
    $btnCancel.Anchor   = 'Bottom,Left'
    $btnCancel.Enabled  = $false
    $ui.BtnCancel = $btnCancel
    $form.Controls.Add($btnCancel)

    $btnClose = New-Object Windows.Forms.Button
    $btnClose.Text     = 'Close'
    $btnClose.Location = New-Object Drawing.Point(868, 556)
    $btnClose.Size     = New-Object Drawing.Size(82, 32)
    $btnClose.Anchor   = 'Bottom,Right'
    $ui.BtnClose = $btnClose
    $form.Controls.Add($btnClose)

    $btnSettings = New-Object Windows.Forms.Button
    $btnSettings.Text     = 'Settings'
    $btnSettings.Location = New-Object Drawing.Point(764, 556)
    $btnSettings.Size     = New-Object Drawing.Size(96, 32)
    $btnSettings.Anchor   = 'Bottom,Right'
    $ui.BtnSettings = $btnSettings
    $form.Controls.Add($btnSettings)

    # ---- actions ----
    # Starts one background job and finishes $closer(result, handle) on the UI thread
    # when the worker ends. The window stays alive in between (plan 3.3).
    $startBg = {
        param($workBody, $planValue, $pathValue, $modeValue, $dryRunValue, $closer)
        $u = $script:ui
        if ($script:bgHandle) { return }
        try {
            $h = Start-BackgroundWork $workBody $planValue $pathValue $modeValue $dryRunValue
        } catch {
            [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Move Videos', 'OK', 'Error') | Out-Null
            return
        }
        $script:bgHandle = $h
        $script:bgCloser = $closer
        $u.BtnCancel.Enabled = $true
        $script:workTimer.Start()
    }
    $ui.StartBg = $startBg

    $closeScan = {
        param($res, $h)
        $u = $script:ui
        $u.BtnScan.Enabled = $true
        $u.BtnBrowse.Enabled = $true
        $u.BtnCancel.Enabled = $false
        try { Stop-BackgroundWork $h } catch {}
        if ($res.Error) {
            $u.LblInfo.Text = ''
            if ($res.Error -match 'cancelled') {
                $u.LblStatus.Text = 'Scan cancelled. Nothing moved.'
            } else {
                $u.LblStatus.Text = 'Could not read the folder.'
                [Windows.Forms.MessageBox]::Show($res.Error, 'Move Videos', 'OK', 'Error') | Out-Null
            }
            return
        }
        $scan = $null
        if ($res.Output -and @($res.Output).Count -ge 1) { $scan = @($res.Output)[0] }
        if (-not $scan) {
            $u.LblStatus.Text = 'Could not read the folder.'
            $u.LblInfo.Text = ''
            return
        }
        $script:lastScan = $scan
        foreach ($item in $scan.Plan) {
            $extra = ''
            if ($item.IsSub) { $extra = 'sub only' } elseif ($item.Extra.Count -gt 0) { $extra = '+' + $item.Extra.Count }
            $scoreText = [string]$item.Score + '%'
            if ($item.IsNew) { $scoreText = 'new' }
            elseif ($item.Tie) { $scoreText = 'tie' }   # plan 2.2: click the row to pick a folder
            $row = New-Object Windows.Forms.ListViewItem([string]$item.Video.Name)
            [void]$row.SubItems.Add([string]$item.Folder.Name)
            [void]$row.SubItems.Add($scoreText)
            [void]$row.SubItems.Add($extra)
            $row.Tag = $item
            $row.Checked = $true
            [void]$u.Lv.Items.Add($row)
        }
        $u.LblInfo.Text = "Folder: $($scan.Path)`r`nVideos read: $($scan.Videos)   |   Skipped by filter: $($scan.Skipped)   |   Folders: $($scan.Folders)   |   Subtitle files: $($scan.SubFiles) (will move: $($scan.SubWillMove))"
        Set-LastFolder $scan.Path
        try { Save-Settings } catch {}
        $newCount = @($scan.Plan | Where-Object { $_.IsNew }).Count
        $newText = ''
        if ($newCount -gt 0) { $newText = " $newCount new folder(s) will be made." }
        if ($scan.Plan.Count -eq 0) {
            $u.LblStatus.Text = 'Nothing to move.'
        } elseif ($scan.NoMatch.Count -gt 0) {
            $u.LblStatus.Text = "$($scan.Plan.Count) match(es) ready.$newText $($scan.NoMatch.Count) video(s) have no matching folder. Clear the ticks you do not want, then press Move checked."
        } else {
            $u.LblStatus.Text = "$($scan.Plan.Count) match(es) ready.$newText Clear the ticks you do not want, then press Move checked."
        }
    }

    $onScan = {
        $u = $script:ui
        $path = $u.TxtFolder.Text.Trim()
        if (-not $path) {
            [Windows.Forms.MessageBox]::Show('Choose a folder first.', 'Move Videos', 'OK', 'Warning') | Out-Null
            return
        }
        if ($script:bgHandle) { return }
        # Plan 5.5: a sensitive folder needs an explicit Yes before the scan starts.
        if (Test-SensitiveFolder $path) {
            $warn = "This folder is sensitive:`r`n`r`n$path`r`n`r`nIt is the Windows folder, a drive root, or the user folder.`r`nScan it anyway?"
            $answer = [Windows.Forms.MessageBox]::Show($warn, 'Move Videos', 'YesNo', 'Warning')
            if ($answer -ne 'Yes') { return }
        }
        $mode = 'A'
        if ($u.RbArabic.Checked) { $mode = 'R' } elseif ($u.RbOther.Checked) { $mode = 'E' }
        $u.BtnScan.Enabled = $false
        $u.BtnBrowse.Enabled = $false
        $u.Lv.Items.Clear()
        $u.LblStatus.Text = 'Reading the folder...'
        $u.ProgressBar.Value = 0
        $u.ProgressBar.Maximum = 100
        & $script:ui.StartBg $script:ScanWorkBody $null $path $mode $false $closeScan
    }

    $onTiePick = {
        param($row)
        $item = $row.Tag
        if (-not $item.Tie) { return }
        $names = @($item.TieFolders | ForEach-Object { $_.Name })
        $dlg = New-Object Windows.Forms.Form
        $dlg.Text = 'Two folders match. Pick one.'
        $dlg.StartPosition = 'CenterParent'
        $dlg.FormBorderStyle = 'FixedDialog'
        $dlg.MaximizeBox = $false
        $dlg.MinimizeBox = $false
        $dlg.ClientSize = New-Object Drawing.Size(420, 110)
        $dlg.Font = $script:ui.Form.Font
        $lst = New-Object Windows.Forms.ListBox
        $lst.Location = New-Object Drawing.Point(12, 12)
        $lst.Size = New-Object Drawing.Size(396, 52)
        foreach ($n in $names) { [void]$lst.Items.Add($n) }
        $lst.SelectedIndex = 0
        $dlg.Controls.Add($lst)
        $btnOk = New-Object Windows.Forms.Button
        $btnOk.Text = 'Pick this folder'
        $btnOk.Size = New-Object Drawing.Size(140, 30)
        $btnOk.Location = New-Object Drawing.Point(12, 72)
        $dlg.Controls.Add($btnOk)
        $script:tiePicked = $null
        $btnOk.Add_Click({
            if ($lst.SelectedIndex -ge 0) { $script:tiePicked = $item.TieFolders[$lst.SelectedIndex] }
            $dlg.DialogResult = 'OK'
            $dlg.Close()
        })
        $lst.Add_DoubleClick({ if ($lst.SelectedIndex -ge 0) { $script:tiePicked = $item.TieFolders[$lst.SelectedIndex] }; $dlg.DialogResult = 'OK'; $dlg.Close() })
        [void]$dlg.ShowDialog($script:ui.Form)
        $dlg.Dispose()
        if ($script:tiePicked) {
            $item.Folder = $script:tiePicked
            $item.Tie = $false
            $item.TieFolders = @()
            $row.SubItems[1].Text = [string]$item.Folder.Name
            $row.SubItems[2].Text = [string]$item.Score + '%'
        }
    }
    $onBrowse = {
        $u = $script:ui
        $dlg = New-Object Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Folder with the videos and their folders'
        $dlg.ShowNewFolderButton = $false
        if ($u.TxtFolder.Text -and (Test-Path -LiteralPath $u.TxtFolder.Text)) { $dlg.SelectedPath = $u.TxtFolder.Text }
        if ($dlg.ShowDialog() -eq 'OK') {
            $u.TxtFolder.Text = $dlg.SelectedPath
            & $script:ui.Scan
        }
        $dlg.Dispose()
    }

    $makeMove = {
        param($dryRun)
        $u = $script:ui
        if (-not $script:lastScan) {
            [Windows.Forms.MessageBox]::Show('Press Scan first.', 'Move Videos', 'OK', 'Information') | Out-Null
            return
        }
        $chosen = @()
        $tiedRows = @()
        foreach ($row in $u.Lv.Items) {
            if (-not $row.Checked) { continue }
            if ($row.Tag.Tie) { $tiedRows += $row } else { $chosen += $row.Tag }
        }
        if ($tiedRows.Count -gt 0) {
            # Ask for a folder for each tied row before anything moves. The user can also cancel.
            foreach ($tiedRow in $tiedRows) {
                & $script:ui.TiePick $tiedRow
                if ($tiedRow.Tag.Tie) {
                    # still tied: the user closed the picker without a pick, so stop and move nothing
                    return
                }
                $chosen += $tiedRow.Tag
            }
        }
        if ($chosen.Count -eq 0) {
            [Windows.Forms.MessageBox]::Show('No file is ticked.', 'Move Videos', 'OK', 'Information') | Out-Null
            return
        }
        if ($dryRun) {
            $u.BtnDry.Enabled = $false
            $u.LblStatus.Text = 'Checking without moving...'
            $u.ProgressBar.Value = 0
            $u.ProgressBar.Maximum = 100
            $closeDry = {
                param($res, $hh)
                $uu = $script:ui
                $uu.BtnDry.Enabled = $true
                $uu.BtnCancel.Enabled = $false
                $errText = $null
                if ($res.Error) { $errText = $res.Error } else {
                    try { Stop-BackgroundWork $hh } catch {}
                }
                if ($errText) {
                    [Windows.Forms.MessageBox]::Show($errText, 'Move Videos', 'OK', 'Error') | Out-Null
                    return
                }
                $rr = $null
                if ($res.Output -and @($res.Output).Count -ge 1) { $rr = @($res.Output)[0] }
                if (-not $rr) {
                    [Windows.Forms.MessageBox]::Show('No result from the check.', 'Move Videos', 'OK', 'Error') | Out-Null
                    return
                }
                $planned = $rr.Ok + $rr.ExtraOk
                $msg = "Dry run: nothing moved.`r`n`r`nPlanned videos: $($rr.Ok)   Planned extra files: $($rr.ExtraOk)"
                if ($rr.Cancelled) { $msg += "`r`n`r`nCancelled before the end. $planned file(s) were planned before the stop." }
                if ($rr.LogPath) {
                    $msg += "`r`n`r`nPlan log (DRY lines): $($rr.LogPath)"
                    $script:lastLog = $rr.LogPath
                    $uu.BtnLog.Enabled = $true
                }
                [Windows.Forms.MessageBox]::Show($msg, 'Move Videos', 'OK', 'Information') | Out-Null
            }
            & $script:ui.StartBg $script:MoveWorkBody $chosen $script:lastScan.Path 'A' $true $closeDry
            return
        }
        $answer = [Windows.Forms.MessageBox]::Show(
            "Move $($chosen.Count) item(s)?`r`n`r`nThis MOVES the files. There is no automatic undo.`r`nUse the log file to move them back.",
            'Move Videos', 'YesNo', 'Warning')
        if ($answer -ne 'Yes') { return }
        $u.BtnMove.Enabled = $false
        $u.LblStatus.Text = 'Moving...'
        $u.ProgressBar.Value = 0
        $u.ProgressBar.Maximum = 100
        $closeMove = {
            param($res, $hh)
            $uu = $script:ui
            $uu.BtnMove.Enabled = $true
            $uu.BtnCancel.Enabled = $false
            if ($res.Error) {
                try { Stop-BackgroundWork $hh } catch {}
                [Windows.Forms.MessageBox]::Show($res.Error, 'Move Videos', 'OK', 'Error') | Out-Null
                return
            }
            try { Stop-BackgroundWork $hh } catch {}
            $rr = $null
            if ($res.Output -and @($res.Output).Count -ge 1) { $rr = @($res.Output)[0] }
            if (-not $rr) {
                [Windows.Forms.MessageBox]::Show('No result from the move.', 'Move Videos', 'OK', 'Error') | Out-Null
                return
            }
            $msg = "Videos moved: $($rr.Ok)   Failed: $($rr.Fail)`r`nSubtitle/extra files moved: $($rr.ExtraOk)   Failed: $($rr.ExtraFail)"
            if ($rr.Cancelled) { $msg += "`r`n`r`nCancelled: the files after the stop stay where they are." }
            if ($rr.LogPath) {
                $msg += "`r`n`r`nLog file: $($rr.LogPath)"
                $script:lastLog = $rr.LogPath
                $uu.BtnLog.Enabled = $true
            }
            if ($rr.Errors -and $rr.Errors.Count -gt 0) {
                $totalErr = $rr.Errors.Count
                $shown = @($rr.Errors | Select-Object -First 8)
                $lines = @($shown | ForEach-Object { "$($_.File): $($_.Message)" })
                $msg += "`r`n`r`nProblems ($totalErr total):`r`n" + ($lines -join "`r`n")
                if ($totalErr -gt $shown.Count) { $msg += "`r`n... and $($totalErr - $shown.Count) more. The full list is in the log." }
            }
            [Windows.Forms.MessageBox]::Show($msg, 'Move Videos', 'OK', 'Information') | Out-Null
            & $script:ui.Scan
        }
        & $script:ui.StartBg $script:MoveWorkBody $chosen $script:lastScan.Path 'A' $false $closeMove
    }
    $onMove = { & $makeMove $false }
    $onDry = { & $makeMove $true }
    $onCancel = {
        $script:cancelRequested = $true
        if ($script:bgHandle) { Request-Cancel $script:bgHandle.Token }
        if ($script:ui.LblStatus) { $script:ui.LblStatus.Text = 'Cancelling...' }
    }

    $onCheckAll = {
        foreach ($row in $script:ui.Lv.Items) { $row.Checked = $true }
    }
    $onCheckNone = {
        foreach ($row in $script:ui.Lv.Items) { $row.Checked = $false }
    }
    $onOpenLog = {
        if ($script:lastLog -and (Test-Path -LiteralPath $script:lastLog)) {
            try { Start-Process -FilePath $script:lastLog } catch {
                [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Move Videos', 'OK', 'Error') | Out-Null
            }
        }
    }
    # Safe close button: ask to stop the work and let FormClosing handle it.
    $onClose = { $script:ui.Form.Close() }

    # Settings window: the steps in the top box, the editable values below it.
    $onSettings = {
        $dlg = New-Object Windows.Forms.Form
        $dlg.Text            = 'Settings'
        $dlg.ClientSize      = New-Object Drawing.Size(820, 630)
        $dlg.StartPosition   = 'CenterParent'
        $dlg.FormBorderStyle = 'FixedDialog'
        $dlg.MaximizeBox     = $false
        $dlg.MinimizeBox     = $false
        $dlg.Font            = $script:ui.Form.Font
        $dlg.BackColor       = [Drawing.Color]::FromArgb(246, 247, 249)

        $mono  = New-Object Drawing.Font('Consolas', 9)
        $small = New-Object Drawing.Font('Segoe UI', 8)
        $gray  = [Drawing.Color]::FromArgb(92, 100, 112)

        $grpHow = New-Object Windows.Forms.GroupBox
        $grpHow.Text     = 'How it works'
        $grpHow.Location = New-Object Drawing.Point(12, 10)
        $grpHow.Size     = New-Object Drawing.Size(796, 266)
        $dlg.Controls.Add($grpHow)

        $txtHow = New-Object Windows.Forms.TextBox
        $txtHow.Multiline  = $true
        $txtHow.ReadOnly   = $true
        $txtHow.TabStop    = $false
        $txtHow.ScrollBars = 'Vertical'
        $txtHow.WordWrap   = $false
        $txtHow.Location   = New-Object Drawing.Point(12, 22)
        $txtHow.Size       = New-Object Drawing.Size(772, 232)
        $txtHow.Font       = $mono
        $txtHow.BackColor  = [Drawing.Color]::White
        $txtHow.Text       = Get-HowItWorksText
        $grpHow.Controls.Add($txtHow)

        # Two boxes: the rules on the left, the file types on the right.
        $grpSet = New-Object Windows.Forms.GroupBox
        $grpSet.Text     = 'Values'
        $grpSet.Location = New-Object Drawing.Point(12, 284)
        $grpSet.Size     = New-Object Drawing.Size(796, 282)
        $dlg.Controls.Add($grpSet)

        $grpRule = New-Object Windows.Forms.GroupBox
        $grpRule.Text     = 'Matching and moving'
        $grpRule.Location = New-Object Drawing.Point(14, 22)
        $grpRule.Size     = New-Object Drawing.Size(378, 190)
        $grpSet.Controls.Add($grpRule)

        $lblScore = New-Object Windows.Forms.Label
        $lblScore.Text     = 'Minimum match score (1-100):'
        $lblScore.AutoSize = $true
        $lblScore.Location = New-Object Drawing.Point(14, 31)
        $grpRule.Controls.Add($lblScore)

        $txtScore = New-Object Windows.Forms.TextBox
        $txtScore.Location = New-Object Drawing.Point(204, 28)
        $txtScore.Size     = New-Object Drawing.Size(64, 25)
        $txtScore.Text     = [string][int]($script:Config.Threshold * 100)
        $grpRule.Controls.Add($txtScore)

        $chkMatch = New-Object Windows.Forms.CheckBox
        $chkMatch.Text     = 'Match subtitles and pictures by name score'
        $chkMatch.AutoSize = $true
        $chkMatch.Location = New-Object Drawing.Point(14, 62)
        $chkMatch.Checked  = [bool]$script:Config.MatchCompanions
        $grpRule.Controls.Add($chkMatch)

        $chkSame = New-Object Windows.Forms.CheckBox
        $chkSame.Text     = 'Move every file with the same name'
        $chkSame.AutoSize = $true
        $chkSame.Location = New-Object Drawing.Point(14, 90)
        $chkSame.Checked  = [bool]$script:Config.MoveAllSameName
        $grpRule.Controls.Add($chkSame)

        $chkNew = New-Object Windows.Forms.CheckBox
        $chkNew.Text     = 'Make a folder when no folder matches'
        $chkNew.AutoSize = $true
        $chkNew.Location = New-Object Drawing.Point(14, 118)
        $chkNew.Checked  = [bool]$script:Config.CreateFolder
        $grpRule.Controls.Add($chkNew)

        $lblRuleHint = New-Object Windows.Forms.Label
        $lblRuleHint.Text     = 'With the name-score rule, a subtitle or a picture keeps its video even when its name has tags, for example [Arabic] ... [site.com].srt.'
        $lblRuleHint.AutoSize = $false
        $lblRuleHint.Size     = New-Object Drawing.Size(350, 44)
        $lblRuleHint.Location = New-Object Drawing.Point(14, 144)
        $lblRuleHint.Font     = $small
        $lblRuleHint.ForeColor = $gray
        $grpRule.Controls.Add($lblRuleHint)

        $grpType = New-Object Windows.Forms.GroupBox
        $grpType.Text     = 'File types'
        $grpType.Location = New-Object Drawing.Point(404, 22)
        $grpType.Size     = New-Object Drawing.Size(378, 190)
        $grpSet.Controls.Add($grpType)

        $lblExts = New-Object Windows.Forms.Label
        $lblExts.Text     = 'Video extensions:'
        $lblExts.AutoSize = $true
        $lblExts.Location = New-Object Drawing.Point(14, 26)
        $grpType.Controls.Add($lblExts)

        $txtExts = New-Object Windows.Forms.TextBox
        $txtExts.Location = New-Object Drawing.Point(14, 48)
        $txtExts.Size     = New-Object Drawing.Size(350, 25)
        $txtExts.Text     = ($script:Config.Exts -join ' ')
        $grpType.Controls.Add($txtExts)

        $lblImg = New-Object Windows.Forms.Label
        $lblImg.Text     = 'Picture extensions (empty = pictures do not move):'
        $lblImg.AutoSize = $true
        $lblImg.Location = New-Object Drawing.Point(14, 84)
        $grpType.Controls.Add($lblImg)

        $txtImg = New-Object Windows.Forms.TextBox
        $txtImg.Location = New-Object Drawing.Point(14, 106)
        $txtImg.Size     = New-Object Drawing.Size(350, 25)
        $txtImg.Text     = ($script:Config.ImgExts -join ' ')
        $grpType.Controls.Add($txtImg)

        $lblTypeHint = New-Object Windows.Forms.Label
        $lblTypeHint.Text     = 'Write the values with a space between them. You can write a value with or without the dot.'
        $lblTypeHint.AutoSize = $false
        $lblTypeHint.Size     = New-Object Drawing.Size(350, 44)
        $lblTypeHint.Location = New-Object Drawing.Point(14, 144)
        $lblTypeHint.Font     = $small
        $lblTypeHint.ForeColor = $gray
        $grpType.Controls.Add($lblTypeHint)

        $lblSaveInfo = New-Object Windows.Forms.Label
        $lblSaveInfo.Text      = 'Press Save, then Scan again.'
        $lblSaveInfo.AutoSize  = $true
        $lblSaveInfo.Location  = New-Object Drawing.Point(16, 238)
        $lblSaveInfo.ForeColor = $gray
        $grpSet.Controls.Add($lblSaveInfo)

        $btnSave = New-Object Windows.Forms.Button
        $btnSave.Text     = 'Save'
        $btnSave.Size     = New-Object Drawing.Size(94, 32)
        $btnSave.Location = New-Object Drawing.Point(688, 230)
        $btnSave.Font     = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
        $grpSet.Controls.Add($btnSave)

        $btnReset = New-Object Windows.Forms.Button
        $btnReset.Text     = 'Restore defaults'
        $btnReset.Size     = New-Object Drawing.Size(150, 32)
        $btnReset.Location = New-Object Drawing.Point(530, 230)
        $grpSet.Controls.Add($btnReset)

        $lblInfo = New-Object Windows.Forms.Label
        $lblInfo.Text      = Get-SettingsInfoText
        $lblInfo.AutoSize  = $false
        $lblInfo.Size      = New-Object Drawing.Size(672, 34)
        $lblInfo.Location  = New-Object Drawing.Point(16, 576)
        $lblInfo.Font      = New-Object Drawing.Font('Segoe UI', 8.25)
        $lblInfo.ForeColor = $gray
        $dlg.Controls.Add($lblInfo)

        $onSave = {
            $pct = 0
            if (-not [int]::TryParse($txtScore.Text.Trim(), [ref]$pct) -or $pct -lt 1 -or $pct -gt 100) {
                [Windows.Forms.MessageBox]::Show('The score must be a whole number from 1 to 100.', 'Settings', 'OK', 'Warning') | Out-Null
                return
            }
            $list = @($txtExts.Text -split '[\s,;]+' | Where-Object { $_ } | ForEach-Object {
                $e = $_.ToLower()
                if (-not $e.StartsWith('.')) { $e = '.' + $e }
                $e
            })
            if ($list.Count -eq 0) {
                [Windows.Forms.MessageBox]::Show('Type at least one video extension, for example .mp4 .mkv', 'Settings', 'OK', 'Warning') | Out-Null
                return
            }
            $imgList = @($txtImg.Text -split '[\s,;]+' | Where-Object { $_ } | ForEach-Object {
                $i = $_.ToLower()
                if (-not $i.StartsWith('.')) { $i = '.' + $i }
                $i
            })
            $script:Config.Threshold       = $pct / 100
            $script:Config.Exts            = @($list)
            $script:Config.ImgExts         = @($imgList)
            $script:Config.MoveAllSameName = [bool]$chkSame.Checked
            $script:Config.CreateFolder    = [bool]$chkNew.Checked
            $script:Config.MatchCompanions = [bool]$chkMatch.Checked
            try { Save-Settings } catch {}
            $lblSaveInfo.Text = 'Saved. The next Scan uses these values.'
        }
        $btnSave.Add_Click($onSave)

        $onReset = {
            Remove-SettingsFile
            Reset-ConfigToDefaults
            $txtScore.Text = [string][int](0.75 * 100)
            $txtExts.Text = ($script:Config.Exts -join ' ')
            $txtImg.Text = ($script:Config.ImgExts -join ' ')
            $chkMatch.Checked = [bool]$script:Config.MatchCompanions
            $chkSame.Checked = [bool]$script:Config.MoveAllSameName
            $chkNew.Checked = [bool]$script:Config.CreateFolder
            $lblSaveInfo.Text = 'Defaults restored. Press Save, then Scan again.'
        }
        $btnReset.Add_Click($onReset)

        $btnOk = New-Object Windows.Forms.Button
        $btnOk.Text     = 'Close'
        $btnOk.Size     = New-Object Drawing.Size(90, 30)
        $btnOk.Location = New-Object Drawing.Point(714, 578)
        $btnOk.Anchor   = 'Bottom,Right'
        $btnOk.Add_Click({ $dlg.Close() })
        $dlg.Controls.Add($btnOk)
        $dlg.AcceptButton = $btnSave
        $dlg.CancelButton = $btnOk
        # Start with the cursor in the score box, so the long text is not shown as selected.
        $dlg.Add_Shown({ $txtScore.Select() })

        [void]$dlg.ShowDialog($script:ui.Form)
        $dlg.Dispose()
    }

    $ui.Scan = $onScan
    $ui.TiePick = $onTiePick
    $btnScan.Add_Click($onScan)
    $btnBrowse.Add_Click($onBrowse)
    $btnMove.Add_Click($onMove)
    $btnAll.Add_Click($onCheckAll)
    $btnNone.Add_Click($onCheckNone)
    $btnLog.Add_Click($onOpenLog)
    $btnDry.Add_Click($onDry)
    $btnCancel.Add_Click($onCancel)
    $btnSettings.Add_Click($onSettings)
    $btnClose.Add_Click($onClose)
    # Safe close: while background work runs, one click asks to stop the work and
    # keeps the window open (the close is cancelled). The work stops within about
    # a second, the poll timer then closes the window itself. A further click
    # while stopping just waits.
    # The window must never close with the worker still in the middle of a move,
    # because the log writer would never flush its last lines.
    $closeForm = {
        param($sender, $e)
        if ($script:bgHandle) {
            $script:closingAfterStop = $true
            Request-Cancel $script:bgHandle.Token
            $e.Cancel = $true
            try { $script:ui.LblStatus.Text = 'Stopping the work...' } catch {}
        }
    }
    $form.Add_FormClosing($closeForm)

    $form.AcceptButton = $btnScan

    [void]$form.ShowDialog()
    $form.Dispose()
}

