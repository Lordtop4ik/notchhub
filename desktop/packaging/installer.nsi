Target amd64-unicode
ManifestDPIAware true
RequestExecutionLevel user
!include "version.nsh"
!include "MUI2.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!define APP "NotchHub Desktop"
!define EXE "notchhub-desktop.exe"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\NotchHubDesktop"
!define MUI_ICON "notchhub.ico"
!define MUI_UNICON "notchhub.ico"

Name "${APP}"
OutFile "NotchHub-Desktop-${VERSION}-x64.exe"
InstallDir "$LOCALAPPDATA\Programs\NotchHub Desktop"
SetCompressor /SOLID lzma
ShowInstDetails nevershow
ShowUninstDetails nevershow

!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\${EXE}"
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "Russian"

LangString ClosePanel ${LANG_ENGLISH} "Quit NotchHub Desktop before continuing."
LangString ClosePanel ${LANG_RUSSIAN} "Закройте NotchHub Desktop, чтобы продолжить."

Function .onInit
    ${IfNot} ${RunningX64}
    ${OrIfNot} ${AtLeastWin10}
        MessageBox MB_OK|MB_ICONSTOP "NotchHub Desktop requires Windows 10 or 11 (x64)." /SD IDOK
        Abort
    ${EndIf}
FunctionEnd

!macro CheckRunning
    IfFileExists "$INSTDIR\${EXE}" 0 ready
    ClearErrors
    FileOpen $0 "$INSTDIR\${EXE}" a
    IfErrors locked
    FileClose $0
    Goto ready
    locked:
        MessageBox MB_OK|MB_ICONSTOP "$(ClosePanel)" /SD IDOK
        Abort
    ready:
!macroend

Section "NotchHub Desktop"
    SetShellVarContext current
    !insertmacro CheckRunning
    SetOutPath "$INSTDIR"
    File /r "app\*"
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    CreateShortcut "$SMPROGRAMS\NotchHub Desktop.lnk" "$INSTDIR\${EXE}"
    WriteRegStr HKCU "${KEY}" "DisplayName" "${APP}"
    WriteRegStr HKCU "${KEY}" "DisplayVersion" "${VERSION}"
    WriteRegStr HKCU "${KEY}" "Publisher" "NotchHub"
    WriteRegStr HKCU "${KEY}" "DisplayIcon" "$INSTDIR\${EXE}"
    WriteRegStr HKCU "${KEY}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "${KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegDWORD HKCU "${KEY}" "NoModify" 1
    WriteRegDWORD HKCU "${KEY}" "NoRepair" 1
SectionEnd

Section "Uninstall"
    SetShellVarContext current
    !insertmacro CheckRunning
    !include "uninstall.nsh"
    Delete "$SMPROGRAMS\NotchHub Desktop.lnk"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
    DeleteRegKey HKCU "${KEY}"
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "NotchHubDesktop"
SectionEnd
