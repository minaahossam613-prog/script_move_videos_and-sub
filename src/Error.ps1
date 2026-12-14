
} catch {
    $errText = $_.Exception.Message
    if ($consoleWindow -eq [IntPtr]::Zero) {
        # window-only build: tell the user with a box, there is no console to print to
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [Windows.Forms.MessageBox]::Show($errText, 'Move Videos - Error', 'OK', 'Error') | Out-Null
        } catch {}
    } else {
        Write-Host "`nError: $errText" -ForegroundColor Red
        try { Read-Host "Press Enter to close" } catch {}
    }
}
