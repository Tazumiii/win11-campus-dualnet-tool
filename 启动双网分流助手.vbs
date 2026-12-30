Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
psScript = fso.BuildPath(fso.BuildPath(scriptDir, "scripts"), "DualNet-GUI.ps1")
extraArgs = ""
If WScript.Arguments.Count > 0 Then
    For i = 0 To WScript.Arguments.Count - 1
        extraArgs = extraArgs & " " & WScript.Arguments(i)
    Next
End If
cmd = "powershell.exe -STA -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & psScript & """" & extraArgs
shell.Run cmd, 0, False
