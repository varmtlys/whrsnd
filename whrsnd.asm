; whrsnd на ассемблере x64 (MASM): сидит в трее и показывает, какое приложение издало звук.
; Сборка: build.cmd. Проверка: whrsnd.exe --test (код выхода 0 = ок, 1 = не поймали звук, 2 = ошибка в языках).
; Поведение повторяет whrsnd.cs из ветки dev; меню здесь родное, Windows сама рисует его тему.
OPTION CASEMAP:NONE

includelib kernel32.lib
includelib user32.lib
includelib gdi32.lib
includelib advapi32.lib
includelib shell32.lib
includelib ole32.lib
includelib dwmapi.lib
includelib version.lib
includelib winmm.lib
includelib comctl32.lib

; ============ Макросы ============

; Кадр процедуры: сохраняет все регистры, которые нельзя портить, и оставляет место под 12 аргументов вызова.
; Локальные переменные лежат ниже rbp, пятый и следующие аргументы - с [rbp+68h].
begin MACRO bytes:=<0>
    push rbp
    .pushreg rbp
    push rbx
    .pushreg rbx
    push rsi
    .pushreg rsi
    push rdi
    .pushreg rdi
    push r12
    .pushreg r12
    push r13
    .pushreg r13
    push r14
    .pushreg r14
    push r15
    .pushreg r15
    mov rbp, rsp
    .setframe rbp, 0
    sub rsp, ((bytes + 15) AND -16) + 68h
    .allocstack ((bytes + 15) AND -16) + 68h
    .endprolog
ENDM

finish MACRO
    lea rsp, [rbp]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rdi
    pop rsi
    pop rbx
    pop rbp
    ret
ENDM

q1 EQU <QWORD PTR [rbp-8]>
q2 EQU <QWORD PTR [rbp-16]>
q3 EQU <QWORD PTR [rbp-24]>
q4 EQU <QWORD PTR [rbp-32]>
d5 EQU <DWORD PTR [rbp-40]>
d6 EQU <DWORD PTR [rbp-48]>
arg5 EQU <DWORD PTR [rbp+68h]>
arg6 EQU <DWORD PTR [rbp+70h]>

setreg MACRO r64, r32, arg
    IF @InStr(1, <arg>, <ADDR >)
        lea r64, @SubStr(<arg>, 6)
    ELSEIF (OPATTR(arg)) AND 10h
        IF (TYPE arg) EQ 8
            IFDIFI <r64>, <arg>
                mov r64, arg
            ENDIF
        ELSE
            IFDIFI <r32>, <arg>
                mov r32, arg
            ENDIF
        ENDIF
    ELSEIF (OPATTR(arg)) AND 4
        IF (arg) EQ 0
            xor r32, r32
        ELSE
            mov r64, arg
        ENDIF
    ELSEIF (TYPE arg) EQ 8
        mov r64, arg
    ELSE
        mov r32, arg
    ENDIF
ENDM

setstk MACRO off, arg
    IF @InStr(1, <arg>, <ADDR >)
        lea r10, @SubStr(<arg>, 6)
        mov QWORD PTR [rsp+off], r10
    ELSEIF (OPATTR(arg)) AND 10h
        IF (TYPE arg) EQ 8
            mov QWORD PTR [rsp+off], arg
        ELSE
            mov DWORD PTR [rsp+off], arg
        ENDIF
    ELSEIF (OPATTR(arg)) AND 4
        mov QWORD PTR [rsp+off], arg
    ELSEIF (TYPE arg) EQ 8
        mov r10, arg
        mov QWORD PTR [rsp+off], r10
    ELSE
        mov r10d, arg
        mov QWORD PTR [rsp+off], r10
    ENDIF
ENDM

; Останавливает сборку, если аргумент читает регистр, который уже занят предыдущими.
intact MACRO arg, regs:VARARG
    FOR reg, <regs>
        IF @InStr(1, <arg>, <reg>)
            .ERR <argument register is already overwritten>
        ENDIF
    ENDM
ENDM

setargs MACRO args:VARARG
    LOCAL n
    n = 0
    FOR arg, <args>
        IF n GE 4
            setstk %(20h + (n - 4) * 8), arg
        ENDIF
        n = n + 1
    ENDM
    n = 0
    FOR arg, <args>
        IF n EQ 0
            setreg rcx, ecx, arg
        ELSEIF n EQ 1
            intact <arg>, rcx, ecx
            setreg rdx, edx, arg
        ELSEIF n EQ 2
            intact <arg>, rcx, ecx, rdx, edx
            setreg r8, r8d, arg
        ELSEIF n EQ 3
            intact <arg>, rcx, ecx, rdx, edx, r8
            setreg r9, r9d, arg
        ENDIF
        n = n + 1
    ENDM
ENDM

; inv Функция, аргументы... : число, регистр, память или ADDR x.
; Сначала заполняется стек (через r10), потом rcx, rdx, r8, r9 по порядку.
inv MACRO fn:REQ, args:VARARG
    IFNB <args>
        setargs args
    ENDIF
    EXTERNDEF fn:PROC
    call fn
ENDM

; com объект, номер метода в vtable, аргументы...
com MACRO obj:REQ, index:REQ, args:VARARG
    IFNB <args>
        setargs obj, args
    ELSE
        setargs obj
    ENDIF
    mov rax, [rcx]
    call QWORD PTR [rax + index * 8]
ENDM

wchars MACRO text
    FORC c, <text>
        DW "&c"
    ENDM
ENDM

wstr MACRO label_, text
    label_ LABEL WORD
    wchars <text>
    DW 0
ENDM

guid MACRO label_, a, b, c, d:VARARG
    label_ DD a
    DW b, c
    DB d
ENDM

; ============ Константы и структуры ============

HKCU         EQU 0FFFFFFFF80000001h
MAX_PACKS    EQU 128
MAX_HISTORY  EQU 10
MAX_SHOWN    EQU 4
MAX_MANAGERS EQU 32
MAX_HEARD    EQU 64
POLL_MS      EQU 100        ; частота опроса
SILENCE_MS   EQU 3000       ; сколько тишины нужно, чтобы звук считался новым
REFRESH_MS   EQU 2000       ; как часто искать новые устройства

WM_SOUND     EQU 8001h
WM_TRAY      EQU 8002h
TIMER_POPUP  EQU 1
TIMER_TIP    EQU 2

ID_HISTORY   EQU 100
ID_LANG      EQU 200
ID_THEME     EQU 400
ID_CORNER    EQU 410
ID_AUTOSTART EQU 420
ID_MUTE      EQU 421
ID_ABOUT     EQU 430
ID_RESTART   EQU 440
ID_EXIT      EQU 441

NAME_LEN     EQU 120

EV STRUCT
    pid      DWORD ?        ; 0 = системный звук
    hour     DWORD ?
    minute   DWORD ?
    second   DWORD ?
    app      WORD 128 DUP (?)
    exe      WORD 128 DUP (?)   ; для системного звука - активное окно
    parents  WORD 512 DUP (?)
    path     WORD 1024 DUP (?)
EV ENDS

PE32 STRUCT                 ; PROCESSENTRY32W
    bytes    DWORD ?
    usage    DWORD ?
    pid      DWORD ?
    pad1     DWORD ?
    heap     QWORD ?
    module   DWORD ?
    threads  DWORD ?
    parent   DWORD ?
    pri      DWORD ?
    flags    DWORD ?
    exe      WORD 260 DUP (?)
    pad2     DWORD ?
PE32 ENDS

HEARD STRUCT
    tick     QWORD ?        ; 0 = место свободно
    pid      DWORD ?
    pad1     DWORD ?
HEARD ENDS

RECT STRUCT
    left     DWORD ?
    top      DWORD ?
    right    DWORD ?
    bottom   DWORD ?
RECT ENDS

; ============ Строки ============

; Ключ языкового пакета: номер K_ключ и строка в таблице keyTable.
KEYS SEGMENT READONLY ALIGN(8) 'CONST'
keyTable LABEL QWORD
KEYS ENDS

.const
keyNo = 0
defkey MACRO k
    K_&k = keyNo
    keyNo = keyNo + 1
    wstr s_&k, <k>
    KEYS SEGMENT
    DQ s_&k
    KEYS ENDS
ENDM

defkey name
defkey no_sounds
defkey recent_sounds
defkey show_in_folder
defkey theme
defkey theme_system
defkey theme_light
defkey theme_dark
defkey language
defkey language_system
defkey autostart
defkey mute_popups
defkey popup_corner
defkey corner_top_left
defkey corner_top_right
defkey corner_bottom_left
defkey corner_bottom_right
defkey about
defkey restart
defkey exit
defkey tray_tip
defkey system_sound
defkey active_window
defkey started_by
defkey process_exited
defkey autostart_error
defkey autostart_missing
KEY_COUNT = keyNo

PACK STRUCT
    culture  WORD 88 DUP (?)
    strs     QWORD KEY_COUNT DUP (?)
PACK ENDS

wstr sMutex, <whrsnd-single-instance>
wstr sClass, <whrsnd>
wstr sRegKey, <Software\whrsnd>
wstr sThemesKey, <Software\Microsoft\Windows\CurrentVersion\Themes\Personalize>
wstr sSystemLight, <SystemUsesLightTheme>
wstr sAppsLight, <AppsUseLightTheme>
wstr sLanguage, <Language>
wstr sTheme, <Theme>
wstr sCorner, <Corner>
wstr sSystem, <system>
wstr sLight, <light>
wstr sDark, <dark>
wstr sTopLeft, <top_left>
wstr sTopRight, <top_right>
wstr sBottomLeft, <bottom_left>
wstr sBottomRight, <bottom_right>
wstr sTest, <--test>
wstr sLangDir, <\lang\>
wstr sIniMask, <*.ini>
wstr sEn, <en>
wstr sTaskbar, <TaskbarCreated>
wstr sTooltips, <tooltips_class32>
wstr sUxtheme, <uxtheme.dll>
wstr sShortcut, <\whrsnd.lnk>
wstr sExplorerExe, <explorer.exe>
wstr sFxSound, <FxSound>        ; эквалайзер переигрывает чужой звук, сам он не источник
wstr sExplorer, <explorer>
wstr sServices, <services>
wstr sSvchost, <svchost>
wstr sTranslation, <\VarFileInfo\Translation>
wstr sPt, <pt>
wstr sPtBr, <pt-BR>
wstr sZhHans, <zh-Hans>
wstr sZhCn, <zh-CN>
wstr sSvSe, <sv-SE>
wstr sTestName, <Test>
wstr sAgain, <Again>
wstr uReleases, <https://github.com/varmtlys/whrsnd/releases>
wstr uAuthor, <https://github.com/varmtlys>
wstr uMail, <mailto:varmtlys@gmail.com>
wstr uRepo, <https://github.com/varmtlys/whrsnd>
wstr uLicense, <https://github.com/varmtlys/whrsnd/blob/HEAD/LICENSE>
wstr tAuthor, <Ildar Latypov>
wstr tMail, <varmtlys@gmail.com>
wstr tRepo, <github.com/varmtlys/whrsnd>
wstr tLicense, <MIT License>
sEmpty    DW 0
sArrow    DW ' ',2190h,' ',0
sBlank    DW 10,10,0
sDing     DW '%','W','I','N','D','I','R','%','\','M','e','d','i','a','\','d','i','n','g','.','w','a','v',0
fTip      DW 'w','h','r','s','n','d',':',' ','%','s',0
fVersion  DW 'w','h','r','s','n','d',' ','%','s',0
fHistory  DW '%','0','2','u',':','%','0','2','u',':','%','0','2','u',' ',' ',' ','%','s',' ',' ','(','%','s',')',0
fColon    DW '%','s',':',' ','%','s',0
fColon3   DW '%','s',':',' ','%','s',':',' ','%','s',0
fPid      DW '%','s',',',' ','P','I','D',' ','%','u',0
fStarted  DW 10,'%','s',':',' ','%','s',0
fNote     DW 266Ah,' ','%','s',10,'%','s',0
fTwoLines DW '%','s',10,'%','s',0
fLangItem DW '%','s',' ','(','L','a','n','g','u','a','g','e',')',0
fSelect   DW '/','s','e','l','e','c','t',',','"','%','s','"',0
fDescr    DW '\','S','t','r','i','n','g','F','i','l','e','I','n','f','o','\','%','0','8','x','\'
          DW 'F','i','l','e','D','e','s','c','r','i','p','t','i','o','n',0

ALIGN 8
themeValues  DQ sSystem, sLight, sDark
cornerValues DQ sTopLeft, sTopRight, sBottomLeft, sBottomRight
aboutTexts   DQ versionText, tAuthor, tMail, tRepo, tLicense
aboutUrls    DQ uReleases, uAuthor, uMail, uRepo, uLicense
ABOUT_COUNT  EQU 5

; --- Windows Core Audio и ярлыки ---
guid CLSID_DeviceEnumerator, 0BCDE0395h, 0E52Fh, 0467Ch, 08Eh,03Dh,0C4h,057h,092h,091h,069h,02Eh
guid IID_DeviceEnumerator,   0A95664D2h, 09614h, 04F35h, 0A7h,046h,0DEh,08Dh,0B6h,036h,017h,0E6h
guid IID_SessionManager2,    077AA99A0h, 01BD6h, 0484Fh, 08Bh,0C7h,02Ch,065h,04Ch,09Ah,09Bh,06Fh
guid IID_SessionControl2,    0BFB7FF88h, 07239h, 04FC9h, 08Fh,0A2h,007h,0C9h,050h,0BEh,09Ch,06Dh
guid IID_Meter,              0C02216F6h, 08C67h, 04B5Bh, 09Dh,000h,0D0h,008h,0E7h,03Eh,000h,064h
guid CLSID_ShellLink,        000021401h, 00000h, 00000h, 0C0h,000h,000h,000h,000h,000h,000h,046h
guid IID_ShellLinkW,         0000214F9h, 00000h, 00000h, 0C0h,000h,000h,000h,000h,000h,000h,046h
guid IID_PersistFile,        00000010Bh, 00000h, 00000h, 0C0h,000h,000h,000h,000h,000h,000h,046h
; номера методов в vtable
QueryInterface            EQU 0
Release                   EQU 2
EnumAudioEndpoints        EQU 3
Collection_GetCount       EQU 3
Collection_Item           EQU 4
Device_Activate           EQU 3
Manager_GetSessions       EQU 5
Sessions_GetCount         EQU 3
Sessions_GetSession       EQU 4
Control_GetProcessId      EQU 14
Control_IsSystemSounds    EQU 15
Meter_GetPeakValue        EQU 3
Link_SetPath              EQU 20
Persist_Save              EQU 6

threshold REAL4 0.001       ; порог слышимости

; ============ Данные ============
.data
ALIGN 8
logFont   DD -13, 0, 0, 0, 400
          DB 0, 0, 0, 1, 0, 0, 0, 0
          wchars <Segoe UI>
          DW 24 DUP (0)
ALIGN 8
toolInfo  DD 72, 0A0h                   ; TTF_TRACK | TTF_ABSOLUTE
toolHwnd  DQ 0, 1, 0, 0, 0
toolText  DQ sEmpty, 0, 0
initCtl   DD 8, 4                       ; ICC_BAR_CLASSES: подсказки
popupFlags DD 800h                      ; DT_NOPREFIX, для письма справа налево ещё DT_RIGHT | DT_RTLREADING
; Испорченный пакет для самопроверки: годны только name и restart.
brokenPack LABEL WORD
          wchars <name=Test>
          DW 10
          wchars <musor>
          DW 10
          wchars <=x>
          DW 10
          wchars <exit=>
          DW 10
          wchars <theme=>
          DW 0FFFDh, 10
          wchars <restart=Again>
          DW 0

.data?
ALIGN 8
hInst      QWORD ?
hHeap      QWORD ?
hMain      QWORD ?              ; одно окно: и всплывашка, и приёмник сообщений трея
hTip       QWORD ?
hFont      QWORD ?
hIcons     QWORD 2 DUP (?)      ; белая и чёрная
hCaught    QWORD ?
pSetMode   QWORD ?
pFlush     QWORD ?
curPack    QWORD ?
english    QWORD KEY_COUNT DUP (?)
brokenStrs QWORD KEY_COUNT DUP (?)
order      QWORD MAX_PACKS DUP (?)      ; пакеты по алфавиту
managers   QWORD MAX_MANAGERS DUP (?)
nPacks     DWORD ?
nManagers  DWORD ?
nShown     DWORD ?
histCount  DWORD ?
histTotal  DWORD ?              ; сколько звуков было всего
menuTotal  DWORD ?              ; то же на момент открытия меню
menuOpen   DWORD ?
tipId      DWORD ?
rtl        DWORD ?
paused     DWORD ?
restarting DWORD ?
testPid    DWORD ?              ; не 0 = самопроверка
wmTaskbar  DWORD ?
colBack    DWORD ?
colFore    DWORD ?
ALIGN 8
msg        QWORD 6 DUP (?)
heardList  HEARD MAX_HEARD DUP (<>)     ; только для потока Watcher
peCur      PE32 <>                      ; только для потока Watcher
peParent   PE32 <>                      ; только для потока Watcher
history    EV MAX_HISTORY DUP (<>)      ; [0] = самый новый
shown      EV MAX_SHOWN DUP (<>)        ; [0] = самый старый
packs      PACK MAX_PACKS DUP (<>)
ALIGN 8
nid        BYTE 976 DUP (?)             ; NOTIFYICONDATAW
findData   BYTE 592 DUP (?)             ; WIN32_FIND_DATAW
exePath    WORD 1024 DUP (?)
langDir    WORD 1100 DUP (?)
filePath   WORD 1400 DUP (?)
lnkPath    WORD 400 DUP (?)
setBuf     WORD 64 DUP (?)
versionText WORD 128 DUP (?)
errBuf     WORD 512 DUP (?)
detailBuf  WORD 2100 DUP (?)
joinBuf    WORD 2200 DUP (?)
lineBuf    WORD 1100 DUP (?)
itemBuf    WORD 2300 DUP (?)
popupText  WORD 4300 DUP (?)

.code

; ============ Мелочи ============

isspace_ MACRO reg, yes
    cmp reg, 20h
    jbe yes
    cmp reg, 0A0h
    je yes
    cmp reg, 3000h
    je yes
ENDM

; rcx = строка -> rax = она же без пробелов по краям (конец обрезается на месте)
Trim PROC
    mov rax, rcx
skip:
    movzx edx, WORD PTR [rax]
    test edx, edx
    jz done
    isspace_ edx, isSpace
    jmp toEnd
isSpace:
    add rax, 2
    jmp skip
toEnd:
    mov rcx, rax
findEnd:
    add rcx, 2
    cmp WORD PTR [rcx], 0
    jne findEnd
cut:
    movzx edx, WORD PTR [rcx-2]
    isspace_ edx, cutOne
done:
    ret
cutOne:
    sub rcx, 2
    mov WORD PTR [rcx], 0
    jmp cut
Trim ENDP

; rcx, rdx = строки -> eax = 1, если равны побайтно
StrEq PROC
next:
    movzx eax, WORD PTR [rcx]
    cmp ax, WORD PTR [rdx]
    jne differ
    add rcx, 2
    add rdx, 2
    test eax, eax
    jnz next
    mov eax, 1
    ret
differ:
    xor eax, eax
    ret
StrEq ENDP

; то же без учёта регистра
StrEqI PROC FRAME
    begin
    mov rsi, rdx
    inv CompareStringOrdinal, rcx, -1, rsi, -1, 1
    cmp eax, 2
    sete al
    movzx eax, al
    finish
StrEqI ENDP

; rcx = куда, rdx = откуда, r8d = байт
CopyBytes PROC
    push rsi
    push rdi
    mov rdi, rcx
    mov rsi, rdx
    mov ecx, r8d
    rep movsb
    pop rdi
    pop rsi
    ret
CopyBytes ENDP

; ecx = байт -> rax = обнулённая память или 0
Alloc PROC FRAME
    begin
    mov ebx, ecx
    inv HeapAlloc, hHeap, 8, rbx
    finish
Alloc ENDP

; rcx = память
Free PROC FRAME
    begin
    mov rbx, rcx
    inv HeapFree, hHeap, 0, rbx
    finish
Free ENDP

; rcx = COM-объект или 0
ReleaseCom PROC FRAME
    begin
    test rcx, rcx
    jz none
    com rcx, Release
none:
    finish
ReleaseCom ENDP

; ecx = код ошибки -> rax = текст от Windows
ErrorText PROC FRAME
    begin
    mov ebx, ecx
    mov WORD PTR errBuf, 0
    inv FormatMessageW, 1200h, 0, ebx, 0, ADDR errBuf, 512, 0
    lea rax, errBuf
    finish
ErrorText ENDP

; rcx = UTF-8, edx = байт -> rax = строка UTF-16 в куче или 0
Widen PROC FRAME
    begin
    mov rsi, rcx
    mov ebx, edx
    cmp ebx, 3
    jb noBom
    mov eax, [rsi]
    and eax, 0FFFFFFh
    cmp eax, 0BFBBEFh
    jne noBom
    add rsi, 3
    sub ebx, 3
noBom:
    lea ecx, [rbx*2+2]
    call Alloc
    mov rdi, rax
    test rax, rax
    jz done
    test ebx, ebx
    jz done
    ; испорченные байты превращаются в U+FFFD, такие строки отбросит ParsePack
    inv MultiByteToWideChar, 65001, 0, rsi, ebx, rdi, ebx
done:
    mov rax, rdi
    finish
Widen ENDP

; ecx = номер ресурса RCDATA -> rax = строка UTF-16 в куче
ResourceText PROC FRAME
    begin
    mov ebx, ecx
    inv FindResourceW, 0, rbx, 10
    mov rsi, rax
    inv SizeofResource, 0, rsi
    mov ebx, eax
    inv LoadResource, 0, rsi
    inv LockResource, rax
    inv Widen, rax, ebx
    finish
ResourceText ENDP

; rcx = путь -> rax = текст файла UTF-16 в куче или 0
FileText PROC FRAME
    begin 48
    xor edi, edi
    inv CreateFileW, rcx, 80000000h, 7, 0, 3, 0, 0
    mov rbx, rax
    cmp rax, -1
    je done
    inv GetFileSize, rbx, 0
    mov r12d, eax
    cmp eax, 1000000            ; языковой пакет таким не бывает
    ja close
    lea ecx, [r12+1]
    call Alloc
    mov rsi, rax
    test rax, rax
    jz close
    mov d5, 0
    inv ReadFile, rbx, rsi, r12d, ADDR d5, 0
    test eax, eax
    jz freeRaw
    inv Widen, rsi, d5
    mov rdi, rax
freeRaw:
    inv Free, rsi
close:
    inv CloseHandle, rbx
done:
    mov rax, rdi
    finish
FileText ENDP

; ============ Настройки ============

; rcx = имя, rdx = буфер на 64 знака -> строка из реестра или пустая
GetSetting PROC FRAME
    begin 48
    mov rsi, rcx
    mov rbx, rdx
    mov WORD PTR [rbx], 0
    mov d5, 128
    inv RegGetValueW, HKCU, ADDR sRegKey, rsi, 2, 0, rbx, ADDR d5
    test eax, eax
    jz done
    mov WORD PTR [rbx], 0
done:
    finish
GetSetting ENDP

; rcx = имя, rdx = значение
SetSetting PROC FRAME
    begin
    mov rsi, rcx
    mov rbx, rdx
    inv lstrlenW, rbx
    lea edi, [rax*2+2]
    inv RegSetKeyValueW, HKCU, ADDR sRegKey, rsi, 1, rbx, edi
    finish
SetSetting ENDP

; rcx = имя, rdx = таблица значений, r8d = сколько их, r9d = номер по умолчанию -> eax = номер или -1
SettingIndex PROC FRAME
    begin 128
    mov rsi, rdx
    mov ebx, r8d
    mov r12d, r9d
    inv GetSetting, rcx, ADDR [rbp-128]
    cmp WORD PTR [rbp-128], 0
    je done
    xor r12d, r12d
next:
    inv StrEq, ADDR [rbp-128], QWORD PTR [rsi+r12*8]
    test eax, eax
    jnz done
    inc r12d
    cmp r12d, ebx
    jb next
    mov r12d, -1
done:
    mov eax, r12d
    finish
SettingIndex ENDP

; rcx = имя в ключе тем Windows, edx = значение по умолчанию -> eax
ThemeDword PROC FRAME
    begin 48
    mov rsi, rcx
    mov ebx, edx
    mov d5, 4
    inv RegGetValueW, HKCU, ADDR sThemesKey, rsi, 10h, 0, ADDR d6, ADDR d5
    test eax, eax
    jnz done
    mov ebx, d6
done:
    mov eax, ebx
    finish
ThemeDword ENDP

ThemeIndex PROC FRAME
    begin
    inv SettingIndex, ADDR sTheme, ADDR themeValues, 3, 0
    finish
ThemeIndex ENDP

; -> eax = 1, если нужна тёмная тема
ThemeDark PROC FRAME
    begin
    call ThemeIndex
    cmp eax, 2
    je dark
    test eax, eax
    jnz light
    inv ThemeDword, ADDR sAppsLight, 1
    test eax, eax
    jnz light
dark:
    mov eax, 1
    jmp done
light:
    xor eax, eax
done:
    finish
ThemeDark ENDP

; -> eax: 0 top_left, 1 top_right, 2 bottom_left, 3 bottom_right (бит 0 = справа, бит 1 = снизу)
CornerIndex PROC FRAME
    begin
    inv SettingIndex, ADDR sCorner, ADDR cornerValues, 4, 3
    and eax, 3                  ; неизвестное значение (-1) = правый нижний
    finish
CornerIndex ENDP

; ============ Языки ============
; Пакет = lang\<код культуры>.ini рядом с программой, строки "ключ=значение" в UTF-8.
; Отсутствующие и испорченные строки берутся из английского пакета, встроенного в exe.

; rcx = номер строки -> rax = текст на текущем языке
Tr PROC
    mov rax, curPack
    mov rax, [rax + PACK.strs + rcx*8]
    test rax, rax
    jnz done
    lea rax, english
    mov rax, [rax + rcx*8]
    test rax, rax
    jnz done
    lea rax, keyTable
    mov rax, [rax + rcx*8]
done:
    ret
Tr ENDP

; rcx = текст пакета (портится), rdx = таблица указателей на строки
ParsePack PROC FRAME
    begin
    mov rsi, rcx
    mov r12, rdx
line:
    cmp WORD PTR [rsi], 0
    je done
    mov rbx, rsi
scan:
    movzx eax, WORD PTR [rsi]
    test eax, eax
    jz lineEnd
    add rsi, 2
    cmp eax, 10
    jne scan
    mov WORD PTR [rsi-2], 0
lineEnd:
    inv Trim, rbx
    mov rbx, rax
    cmp WORD PTR [rbx], '#'
    je line
    mov rdi, rbx
findEq:
    movzx eax, WORD PTR [rdi]
    test eax, eax
    jz line
    cmp eax, '='
    je haveEq
    add rdi, 2
    jmp findEq
haveEq:
    cmp rdi, rbx
    je line
    mov WORD PTR [rdi], 0
    inv Trim, ADDR [rdi+2]
    mov rdi, rax
    ; пусто, битая кодировка или явно не подпись меню
    xor ecx, ecx
check:
    movzx eax, WORD PTR [rdi+rcx*2]
    test eax, eax
    jz checked
    cmp eax, 0FFFDh
    je line
    inc ecx
    cmp ecx, 200
    ja line
    jmp check
checked:
    test ecx, ecx
    jz line
    inv Trim, rbx
    mov rbx, rax
    xor r13d, r13d
findKey:
    lea rax, keyTable
    inv StrEq, rbx, QWORD PTR [rax+r13*8]
    test eax, eax
    jnz store
    inc r13d
    cmp r13d, KEY_COUNT
    jb findKey
    jmp line
store:
    mov [r12+r13*8], rdi
    jmp line
done:
    finish
ParsePack ENDP

; rcx = код, rdx = текст пакета или 0 (тогда встроенный английский)
AddPack PROC FRAME
    begin
    mov ebx, nPacks
    cmp ebx, MAX_PACKS          ; ponytail: лишние пакеты не видны, для большего числа поднять MAX_PACKS
    jae done
    mov r12, rdx
    imul edi, ebx, SIZEOF PACK
    lea rax, packs
    add rdi, rax
    lea rax, order
    mov [rax+rbx*8], rdi
    inc nPacks
    mov rsi, rcx
    inv lstrcpynW, ADDR [rdi].PACK.culture, rsi, 86
    test r12, r12
    jz builtIn
    inv ParsePack, r12, ADDR [rdi].PACK.strs
    jmp done
builtIn:
    inv CopyBytes, ADDR [rdi].PACK.strs, ADDR english, SIZEOF english
done:
    finish
AddPack ENDP

; rcx = пакет -> rax = название для меню
PackName PROC
    mov rax, [rcx].PACK.strs[K_name * 8]
    test rax, rax
    jnz done
    lea rax, [rcx].PACK.culture
done:
    ret
PackName ENDP

; rcx = код -> rax = пакет или 0
FindPack PROC FRAME
    begin
    mov rsi, rcx
    xor ebx, ebx
next:
    cmp ebx, nPacks
    jae none
    lea rax, order
    mov rdi, [rax+rbx*8]
    inc ebx
    inv StrEqI, ADDR [rdi].PACK.culture, rsi
    test eax, eax
    jz next
    mov rax, rdi
    jmp done
none:
    xor eax, eax
done:
    finish
FindPack ENDP

; rcx = имя культуры -> rax = пакет: pt-BR -> pt -> английский
ForCulture PROC FRAME
    begin 384
    mov rdx, rcx
    inv lstrcpynW, ADDR [rbp-192], rdx, 86
next:
    cmp WORD PTR [rbp-192], 0
    je fallback
    inv FindPack, ADDR [rbp-192]
    test rax, rax
    jnz done
    mov WORD PTR [rbp-384], 0
    inv GetLocaleInfoEx, ADDR [rbp-192], 6Dh, ADDR [rbp-384], 86    ; LOCALE_SPARENT
    inv lstrcpynW, ADDR [rbp-192], ADDR [rbp-384], 86
    jmp next
fallback:
    inv FindPack, ADDR sEn
done:
    finish
ForCulture ENDP

; Язык из настроек, иначе язык Windows
ChooseLanguage PROC FRAME
    begin 240
    inv GetSetting, ADDR sLanguage, ADDR setBuf
    inv FindPack, ADDR setBuf
    test rax, rax
    jnz found
    mov WORD PTR [rbp-240], 0
    inv GetUserDefaultUILanguage
    movzx eax, ax
    inv LCIDToLocaleName, eax, ADDR [rbp-240], 86, 0
    inv ForCulture, ADDR [rbp-240]
found:
    mov curPack, rax
    mov rbx, rax
    mov d5, 0
    inv GetLocaleInfoEx, ADDR [rbx].PACK.culture, 20000070h, ADDR d5, 2    ; LOCALE_IREADINGLAYOUT, 1 = справа налево
    mov popupFlags, 800h
    xor eax, eax
    cmp d5, 1
    jne done
    mov popupFlags, 20802h
    inc eax
done:
    mov rtl, eax
    finish
ChooseLanguage ENDP

LoadLanguages PROC FRAME
    begin
    inv ResourceText, 10
    inv ParsePack, rax, ADDR english
    inv ResourceText, 11
    inv Trim, rax
    inv wsprintfW, ADDR versionText, ADDR fVersion, rax

    ; langDir = папка программы + \lang\
    inv lstrcpynW, ADDR langDir, ADDR exePath, 1024
    lea rdi, langDir
    mov rbx, rdi
slash:
    movzx eax, WORD PTR [rdi]
    add rdi, 2
    cmp eax, '\'
    jne notSlash
    lea rbx, [rdi-2]
notSlash:
    test eax, eax
    jnz slash
    inv lstrcpyW, rbx, ADDR sLangDir
    inv lstrcpyW, ADDR filePath, ADDR langDir
    inv lstrcatW, ADDR filePath, ADDR sIniMask
    inv FindFirstFileW, ADDR filePath, ADDR findData
    mov r12, rax
    cmp rax, -1
    je noFiles
nextFile:
    test DWORD PTR findData, 10h        ; папка
    jnz skipFile
    inv lstrcpyW, ADDR filePath, ADDR langDir
    inv lstrcatW, ADDR filePath, ADDR findData[44]
    inv FileText, ADDR filePath
    mov rsi, rax
    test rax, rax
    jz skipFile
    inv CutExtension, ADDR findData[44]
    inv AddPack, ADDR findData[44], rsi
skipFile:
    inv FindNextFileW, r12, ADDR findData
    test eax, eax
    jnz nextFile
    inv FindClose, r12
noFiles:
    inv FindPack, ADDR sEn
    test rax, rax
    jnz haveEnglish
    inv AddPack, ADDR sEn, 0
haveEnglish:

    ; сортировка вставками по названию
    mov ebx, 1
outer:
    cmp ebx, nPacks
    jae sorted
    mov edi, ebx
inner:
    lea rsi, order
    lea rsi, [rsi+rdi*8]
    inv PackName, QWORD PTR [rsi-8]
    mov r12, rax
    inv PackName, QWORD PTR [rsi]
    mov r13, rax
    inv CompareStringEx, ADDR sEmpty, 1, r12, -1, r13, -1, 0, 0, 0
    cmp eax, 3
    jne inserted
    mov rax, [rsi]
    xchg rax, [rsi-8]
    mov [rsi], rax
    dec edi
    jnz inner
inserted:
    inc ebx
    jmp outer
sorted:
    call ChooseLanguage
    finish
LoadLanguages ENDP

; rcx = имя файла: отрезает последнее расширение на месте
CutExtension PROC
    xor eax, eax
next:
    movzx edx, WORD PTR [rcx]
    test edx, edx
    jz done
    cmp edx, '.'
    cmove rax, rcx
    add rcx, 2
    jmp next
done:
    test rax, rax
    jz none
    mov WORD PTR [rax], 0
none:
    ret
CutExtension ENDP

; ============ Текст о звуке ============
; Собирается при показе, чтобы история тоже переводилась при смене языка.

; rcx = EV -> rax = название источника
EvTitle PROC FRAME
    begin
    mov rbx, rcx
    mov ecx, K_system_sound
    cmp [rbx].EV.pid, 0
    je translate
    lea rax, [rbx].EV.app
    cmp WORD PTR [rax], 0
    jne done
    lea rax, [rbx].EV.exe
    cmp WORD PTR [rax], 0
    jne done
    mov ecx, K_process_exited
translate:
    call Tr
done:
    finish
EvTitle ENDP

; rcx = EV -> rax = подробности (одна или две строки, в detailBuf)
EvDetail PROC FRAME
    begin
    mov rbx, rcx
    lea rsi, [rbx].EV.exe
    cmp WORD PTR [rsi], 0
    jne haveName
    inv Tr, K_process_exited
    mov rsi, rax
haveName:
    cmp [rbx].EV.pid, 0
    jne process
    inv Tr, K_active_window
    inv wsprintfW, ADDR detailBuf, ADDR fColon, rax, rsi
    jmp done
process:
    inv wsprintfW, ADDR detailBuf, ADDR fPid, rsi, [rbx].EV.pid
    cmp WORD PTR [rbx].EV.parents, 0
    je done
    mov edi, eax
    inv Tr, K_started_by
    mov r12, rax
    lea rcx, detailBuf
    lea rcx, [rcx+rdi*2]
    inv wsprintfW, rcx, ADDR fStarted, r12, ADDR [rbx].EV.parents
done:
    lea rax, detailBuf
    finish
EvDetail ENDP

; rcx = текст -> rax = он же одной строкой через запятую
JoinLines PROC
    lea r8, joinBuf
    mov rax, r8
next:
    movzx edx, WORD PTR [rcx]
    add rcx, 2
    cmp edx, 10
    jne plain
    mov WORD PTR [r8], ','
    add r8, 2
    mov edx, ' '
plain:
    mov [r8], dx
    add r8, 2
    test edx, edx
    jnz next
    ret
JoinLines ENDP

; ============ Поиск источника звука (отдельный поток) ============

Watcher PROC FRAME
    begin
    inv CoInitializeEx, 0, 0
    xor r14d, r14d              ; когда снова искать устройства
again:
    inv GetTickCount64
    cmp rax, r14
    jb poll
    lea r14, [rax+REFRESH_MS]   ; подхватываем подключённые наушники и т.п.
    call CloseManagers
    call OpenManagers
poll:
    xor r12d, r12d
next:
    cmp r12d, nManagers
    jae rest
    lea rax, managers
    inv PollManager, QWORD PTR [rax+r12*8]
    inc r12d
    jmp next
rest:
    inv Sleep, POLL_MS
    jmp again
Watcher ENDP

CloseManagers PROC FRAME
    begin
next:
    mov ebx, nManagers
    test ebx, ebx
    jz done
    dec ebx
    mov nManagers, ebx
    lea rax, managers
    inv ReleaseCom, QWORD PTR [rax+rbx*8]
    jmp next
done:
    finish
CloseManagers ENDP

; Ошибки пропускаем: через REFRESH_MS устройства всё равно открываются заново.
OpenManagers PROC FRAME
    begin 48
    mov q1, 0
    mov q2, 0
    mov d5, 0
    inv CoCreateInstance, ADDR CLSID_DeviceEnumerator, 0, 23, ADDR IID_DeviceEnumerator, ADDR q1
    test eax, eax
    js done
    com q1, EnumAudioEndpoints, 0, 1, ADDR q2       ; eRender, DEVICE_STATE_ACTIVE
    test eax, eax
    js done
    com q2, Collection_GetCount, ADDR d5
    xor ebx, ebx
next:
    cmp ebx, d5
    jae done
    cmp nManagers, MAX_MANAGERS
    jae done
    mov q3, 0
    mov q4, 0
    com q2, Collection_Item, ebx, ADDR q3
    inc ebx
    test eax, eax
    js next
    com q3, Device_Activate, ADDR IID_SessionManager2, 23, 0, ADDR q4
    mov esi, eax
    inv ReleaseCom, q3
    test esi, esi
    js next
    mov eax, nManagers
    lea rcx, managers
    mov rdx, q4
    mov [rcx+rax*8], rdx
    inc nManagers
    jmp next
done:
    inv ReleaseCom, q2
    inv ReleaseCom, q1
    finish
OpenManagers ENDP

; rcx = IAudioSessionManager2: сообщает о каждом процессе, который звучит прямо сейчас
PollManager PROC FRAME
    begin 64
    mov rbx, rcx
    mov q1, 0
    mov d5, 0
    com rbx, Manager_GetSessions, ADDR q1
    test eax, eax
    js done
    com q1, Sessions_GetCount, ADDR d5
    xor r12d, r12d
next:
    cmp r12d, d5
    jae done
    mov q2, 0
    com q1, Sessions_GetSession, r12d, ADDR q2
    inc r12d
    test eax, eax
    js next
    mov q3, 0
    mov q4, 0
    mov d6, 0
    com q2, QueryInterface, ADDR IID_Meter, ADDR q3
    test eax, eax
    js release_
    com q3, Meter_GetPeakValue, ADDR d6
    movss xmm0, REAL4 PTR [rbp-48]
    comiss xmm0, threshold
    jb release_
    com q2, QueryInterface, ADDR IID_SessionControl2, ADDR q4
    test eax, eax
    js release_
    mov d6, 0
    com q4, Control_IsSystemSounds          ; 0 = да
    test eax, eax
    jz heard_
    com q4, Control_GetProcessId, ADDR d6
heard_:
    inv Heard_, d6
release_:
    inv ReleaseCom, q4
    inv ReleaseCom, q3
    inv ReleaseCom, q2
    jmp next
done:
    inv ReleaseCom, q1
    finish
PollManager ENDP

; ecx = pid, который сейчас звучит. После SILENCE_MS тишины звук считается новым.
Heard_ PROC FRAME
    begin
    mov ebx, ecx
    inv GetTickCount64
    mov rsi, rax
    lea r12, [rax-SILENCE_MS]       ; всё, что раньше, уже забыто
    lea rdi, heardList
    xor r13d, r13d                  ; свободное место
    mov ecx, MAX_HEARD
next:
    cmp [rdi].HEARD.tick, r12
    jb free_
    cmp [rdi].HEARD.pid, ebx
    jne skip
    mov [rdi].HEARD.tick, rsi       ; продолжает звучать
    jmp done
free_:
    mov r13, rdi
skip:
    add rdi, SIZEOF HEARD
    dec ecx
    jnz next
    test r13, r13                   ; ponytail: больше 64 звучащих программ сразу не запоминаем
    jz done
    mov [r13].HEARD.tick, rsi
    mov [r13].HEARD.pid, ebx
    inv Describe, ebx
done:
    finish
Heard_ ENDP

; ecx = pid: собирает EV и отдаёт его окну
Describe PROC FRAME
    begin 64
    mov r12d, ecx
    inv Alloc, SIZEOF EV
    test rax, rax
    jz done
    mov rbx, rax
    mov [rbx].EV.pid, r12d
    inv GetLocalTime, ADDR [rbp-32]
    movzx eax, WORD PTR [rbp-24]
    mov [rbx].EV.hour, eax
    movzx eax, WORD PTR [rbp-22]
    mov [rbx].EV.minute, eax
    movzx eax, WORD PTR [rbp-20]
    mov [rbx].EV.second, eax
    inv CreateToolhelp32Snapshot, 2, 0
    mov r13, rax
    test r12d, r12d
    jnz haveId
    ; Windows не сообщает, кто попросил системный звук; активное окно - лучшая подсказка.
    mov d5, 0
    inv GetForegroundWindow
    inv GetWindowThreadProcessId, rax, ADDR d5
    mov r12d, d5
    test r12d, r12d
    jz send
haveId:
    inv FindProcess, r13, r12d, ADDR peCur
    test eax, eax
    jz named
    inv lstrcpynW, ADDR [rbx].EV.exe, ADDR peCur.exe, NAME_LEN
named:
    cmp [rbx].EV.pid, 0
    je send
    inv StrEqI, ADDR [rbx].EV.exe, ADDR sFxSound
    test eax, eax
    jnz drop
    inv PathOf, r12d, ADDR [rbx].EV.path
    inv DescriptionOf, ADDR [rbx].EV.path, ADDR [rbx].EV.app
    inv Parents_, r13, r12d, ADDR [rbx].EV.parents
send:
    cmp testPid, 0
    jne selfTest_
    inv PostMessageW, hMain, WM_SOUND, 0, rbx       ; память освободит окно
    test eax, eax
    jnz close
    jmp drop
selfTest_:
    mov eax, testPid
    cmp eax, [rbx].EV.pid
    jne drop
    inv SetEvent, hCaught
drop:
    inv Free, rbx
close:
    inv CloseHandle, r13
done:
    finish
Describe ENDP

; rcx = снимок процессов, edx = pid, r8 = PE32 -> eax = 1, если найден; имя уже без .exe
FindProcess PROC FRAME
    begin
    mov rbx, rcx
    mov esi, edx
    mov rdi, r8
    mov [rdi].PE32.bytes, SIZEOF PE32
    inv Process32FirstW, rbx, rdi
next:
    test eax, eax
    jz done
    cmp [rdi].PE32.pid, esi
    je found
    inv Process32NextW, rbx, rdi
    jmp next
found:
    inv CutExtension, ADDR [rdi].PE32.exe
    mov eax, 1
done:
    finish
FindProcess ENDP

; ecx = pid -> rax = время запуска или 0
StartOf PROC FRAME
    begin 48
    mov q1, 0
    mov r8d, ecx
    inv OpenProcess, 1000h, 0, r8d
    test rax, rax
    jz done
    mov rbx, rax
    inv GetProcessTimes, rbx, ADDR q1, ADDR q2, ADDR q3, ADDR q4
    inv CloseHandle, rbx
done:
    mov rax, q1
    finish
StartOf ENDP

; ecx = pid, rdx = буфер на 1024 знака
PathOf PROC FRAME
    begin 48
    mov rsi, rdx
    mov r8d, ecx
    inv OpenProcess, 1000h, 0, r8d      ; QUERY_LIMITED_INFORMATION: работает и для процессов администратора
    test rax, rax
    jz done
    mov rbx, rax
    mov d5, 1024
    inv QueryFullProcessImageNameW, rbx, 0, rsi, ADDR d5
    test eax, eax
    jnz close
    mov WORD PTR [rsi], 0
close:
    inv CloseHandle, rbx
done:
    finish
PathOf ENDP

; rcx = путь, rdx = буфер на 128 знаков: описание файла, например "Google Chrome"
DescriptionOf PROC FRAME
    begin 48
    mov rsi, rcx
    mov rdi, rdx
    cmp WORD PTR [rsi], 0
    je done
    inv GetFileVersionInfoSizeW, rsi, ADDR d5
    test eax, eax
    jz done
    mov r12d, eax
    inv Alloc, r12d
    test rax, rax
    jz done
    mov rbx, rax
    inv GetFileVersionInfoW, rsi, 0, r12d, rbx
    test eax, eax
    jz freeInfo
    inv VerQueryValueW, rbx, ADDR sTranslation, ADDR q1, ADDR d5
    test eax, eax
    jz usual
    cmp d5, 4
    jb usual
    mov rax, q1
    mov eax, [rax]
    rol eax, 16                         ; язык и кодовая страница
    inv DescriptionIn, rbx, eax, rdi
    test eax, eax
    jnz freeInfo
usual:
    inv DescriptionIn, rbx, 040904B0h, rdi
    test eax, eax
    jnz freeInfo
    inv DescriptionIn, rbx, 040904E4h, rdi
    test eax, eax
    jnz freeInfo
    inv DescriptionIn, rbx, 04090000h, rdi
freeInfo:
    inv Free, rbx
done:
    finish
DescriptionOf ENDP

; rcx = сведения о версии, edx = язык и кодовая страница, r8 = буфер -> eax = 1, если нашлось
DescriptionIn PROC FRAME
    begin 384
    mov rbx, rcx
    mov rdi, r8
    mov r8d, edx
    inv wsprintfW, ADDR [rbp-128], ADDR fDescr, r8d
    mov QWORD PTR [rbp-136], 0
    mov DWORD PTR [rbp-144], 0
    inv VerQueryValueW, rbx, ADDR [rbp-128], ADDR [rbp-136], ADDR [rbp-144]
    test eax, eax
    jz none
    cmp DWORD PTR [rbp-144], 0
    je none
    inv lstrcpynW, ADDR [rbp-384], QWORD PTR [rbp-136], NAME_LEN
    inv Trim, ADDR [rbp-384]
    cmp WORD PTR [rax], 0
    je none
    inv lstrcpyW, rdi, rax
    mov eax, 1
    jmp done
none:
    xor eax, eax
done:
    finish
DescriptionIn ENDP

; Цепочка родителей: для node/python важнее, кто их запустил.
; rcx = снимок процессов, edx = pid, r8 = буфер на 512 знаков
Parents_ PROC FRAME
    begin
    mov rbx, rcx
    mov esi, edx
    mov rdi, r8
    mov r12d, 4                         ; сколько имён осталось
    mov r13d, 32                        ; и сколько шагов, на случай кольца
next:
    dec r13d
    js done
    inv FindProcess, rbx, esi, ADDR peCur
    test eax, eax
    jz done
    inv FindProcess, rbx, peCur.parent, ADDR peParent
    test eax, eax
    jz done
    cmp peParent.pid, 0
    je done
    inv StartOf, peParent.pid
    mov r14, rax
    inv StartOf, esi
    cmp r14, rax
    ja done                             ; PID родителя уже занят другим процессом
    inv StrEq, ADDR peParent.exe, ADDR sExplorer
    test eax, eax
    jnz done
    inv StrEq, ADDR peParent.exe, ADDR sServices
    test eax, eax
    jnz done
    inv StrEq, ADDR peParent.exe, ADDR sSvchost
    test eax, eax
    jnz done
    mov esi, peParent.pid
    inv StrEq, ADDR peParent.exe, ADDR peCur.exe
    test eax, eax
    jnz next
    cmp WORD PTR [rdi], 0
    je first
    inv lstrcatW, rdi, ADDR sArrow
first:
    mov WORD PTR peParent.exe[(NAME_LEN - 1) * 2], 0
    inv lstrcatW, rdi, ADDR peParent.exe
    dec r12d
    jnz next
done:
    finish
Parents_ ENDP

; ============ Всплывашка ============
; Одно окошко в углу. Не системное уведомление: оно само издаёт звук.

; Показывает popupText в выбранном углу
Display PROC FRAME
    begin 48
    mov colBack, 0F9F9F9h
    mov colFore, 01B1B1Bh
    call ThemeDark
    test eax, eax
    jz light
    mov colBack, 202020h
    mov colFore, 0FFFFFFh
light:
    inv SetWindowTextW, hMain, ADDR popupText       ; для программ чтения с экрана
    ; размер по тексту
    mov QWORD PTR [rbp-16], 0
    mov QWORD PTR [rbp-8], 0
    inv GetDC, hMain
    mov rbx, rax
    inv SelectObject, rbx, hFont
    mov rsi, rax
    mov eax, popupFlags
    or eax, 400h                                    ; DT_CALCRECT
    inv DrawTextW, rbx, ADDR popupText, -1, ADDR [rbp-16], eax
    inv SelectObject, rbx, rsi
    inv ReleaseDC, hMain, rbx
    mov r14d, [rbp-16].RECT.right
    add r14d, 28
    mov r15d, [rbp-16].RECT.bottom
    add r15d, 26
    ; место
    inv SystemParametersInfoW, 30h, 0, ADDR [rbp-32], 0     ; SPI_GETWORKAREA
    call CornerIndex
    mov r12d, [rbp-32].RECT.left
    add r12d, 16
    test eax, 1
    jz atLeft
    mov r12d, [rbp-32].RECT.right
    sub r12d, r14d
    sub r12d, 16
atLeft:
    mov r13d, [rbp-32].RECT.top
    add r13d, 16
    test eax, 2
    jz atTop
    mov r13d, [rbp-32].RECT.bottom
    sub r13d, r15d
    sub r13d, 16
atTop:
    inv SetWindowPos, hMain, -1, r12d, r13d, r14d, r15d, 50h    ; TOPMOST, NOACTIVATE | SHOWWINDOW
    inv RedrawWindow, hMain, 0, 0, 101h             ; сразу, иначе мелькнёт прошлый текст
    inv SetTimer, hMain, TIMER_POPUP, 5000, 0
    finish
Display ENDP

ClearPopup PROC FRAME
    begin
    inv KillTimer, hMain, TIMER_POPUP
    mov nShown, 0
    inv ShowWindow, hMain, 0
    finish
ClearPopup ENDP

; rcx = EV
AddPopup PROC FRAME
    begin
    mov rsi, rcx
    lea rdi, shown
    cmp nShown, MAX_SHOWN
    jb room
    inv CopyBytes, rdi, ADDR [rdi + SIZEOF EV], (MAX_SHOWN - 1) * SIZEOF EV
    dec nShown
room:
    mov eax, nShown
    inc nShown
    imul eax, eax, SIZEOF EV
    add rax, rdi
    inv CopyBytes, rax, rsi, SIZEOF EV
    lea rsi, popupText
    xor ebx, ebx
next:
    inv EvDetail, rdi
    mov r12, rax
    inv EvTitle, rdi
    inv wsprintfW, rsi, ADDR fNote, rax, r12
    lea rsi, [rsi+rax*2]
    add rdi, SIZEOF EV
    inc ebx
    cmp ebx, nShown
    jae ready
    inv lstrcpyW, rsi, ADDR sBlank
    add rsi, 4
    jmp next
ready:
    call Display
    finish
AddPopup ENDP

; Пример на новом месте сразу после выбора угла
Preview PROC FRAME
    begin
    mov nShown, 0
    inv Tr, K_popup_corner
    mov rsi, rax
    call CornerIndex
    lea ecx, [rax+K_corner_top_left]
    call Tr
    inv wsprintfW, ADDR popupText, ADDR fNote, rsi, rax
    call Display
    finish
Preview ENDP

PaintPopup PROC FRAME
    begin 112
    inv BeginPaint, hMain, ADDR [rbp-80]
    mov rbx, rax
    inv GetClientRect, hMain, ADDR [rbp-96]
    inv CreateSolidBrush, colBack
    mov rsi, rax
    inv FillRect, rbx, ADDR [rbp-96], rsi
    inv DeleteObject, rsi
    inv SelectObject, rbx, hFont
    mov rsi, rax
    inv SetBkMode, rbx, 1
    inv SetTextColor, rbx, colFore
    add [rbp-96].RECT.left, 14
    add [rbp-96].RECT.top, 12
    sub [rbp-96].RECT.right, 14
    inv DrawTextW, rbx, ADDR popupText, -1, ADDR [rbp-96], popupFlags
    inv SelectObject, rbx, rsi
    inv EndPaint, hMain, ADDR [rbp-80]
    finish
PaintPopup ENDP

; rcx = EV из кучи
OnSound PROC FRAME
    begin
    mov rbx, rcx
    mov r12d, MAX_HISTORY - 1
    lea rdi, history[(MAX_HISTORY - 1) * SIZEOF EV]
shift:
    inv CopyBytes, rdi, ADDR [rdi - SIZEOF EV], SIZEOF EV
    sub rdi, SIZEOF EV
    dec r12d
    jnz shift
    inv CopyBytes, rdi, rbx, SIZEOF EV
    inc histTotal
    cmp histCount, MAX_HISTORY
    jae full
    inc histCount
full:
    cmp paused, 0
    jne quiet
    inv AddPopup, rbx
quiet:
    inv Free, rbx
    finish
OnSound ENDP

; ============ Трей ============

; ecx = 0 добавить, 1 обновить
UpdateTray PROC FRAME
    begin
    mov ebx, ecx
    lea rdi, nid
    mov DWORD PTR [rdi], SIZEOF nid
    mov rax, hMain
    mov [rdi+8], rax
    mov DWORD PTR [rdi+16], 1
    mov DWORD PTR [rdi+20], 7                   ; сообщения, значок, подсказка
    mov DWORD PTR [rdi+24], WM_TRAY
    ; Чёрный контур для светлой панели задач, белый для тёмной. Не зависит от темы, выбранной в меню.
    inv ThemeDword, ADDR sSystemLight, 0
    cmp eax, 1
    sete al
    movzx eax, al
    lea rcx, hIcons
    mov rax, [rcx+rax*8]
    mov [rdi+32], rax
    inv Tr, K_tray_tip
    inv wsprintfW, ADDR lineBuf, ADDR fTip, rax
    inv lstrcpynW, ADDR [rdi+40], ADDR lineBuf, 128
    inv Shell_NotifyIconW, ebx, rdi
    finish
UpdateTray ENDP

; ============ Меню ============

; Тема родных меню Windows. Функции без имени, но ими пользуется сам Проводник; если их нет, меню останется светлым.
ApplyMenuTheme PROC FRAME
    begin
    cmp pSetMode, 0
    je done
    cmp pFlush, 0
    je done
    call ThemeDark
    mov ecx, 3                                  ; ForceLight
    sub ecx, eax                                ; ForceDark = 2
    call pSetMode
    call pFlush
done:
    finish
ApplyMenuTheme ENDP

; rcx = меню, edx = флаги MF_*, r8 = номер или подменю, r9 = текст
AddItem PROC FRAME
    begin
    mov rbx, rcx
    mov esi, edx
    mov rdi, r8
    lea rcx, itemBuf
next:
    movzx eax, WORD PTR [r9]
    add r9, 2
    cmp eax, 9                                  ; табуляция отделила бы конец строки к правому краю
    jne notTab
    mov eax, ' '
notTab:
    mov [rcx], ax
    add rcx, 2
    cmp eax, '&'
    jne single
    mov [rcx], ax                               ; && = обычный знак &
    add rcx, 2
single:
    test eax, eax
    jnz next
    inv AppendMenuW, rbx, esi, rdi, ADDR itemBuf
    finish
AddItem ENDP

; Подменю, где отмечен один вариант.
; rcx = меню, edx = строка-заголовок, r8d = первая строка вариантов, r9d = сколько их, arg5 = отмеченный, arg6 = первый номер
AddChoice PROC FRAME
    begin
    mov rbx, rcx
    mov esi, edx
    mov r12d, r8d
    mov r13d, r9d
    inv CreatePopupMenu
    mov rdi, rax
    xor r14d, r14d
next:
    lea ecx, [r12+r14]
    call Tr
    mov r9, rax
    xor edx, edx
    cmp r14d, arg5
    sete dl
    shl edx, 3                                  ; MF_CHECKED
    mov r8d, arg6
    add r8d, r14d
    inv AddItem, rdi, edx, r8, r9
    inc r14d
    cmp r14d, r13d
    jb next
    inv Tr, rsi
    inv AddItem, rbx, 10h, rdi, rax             ; MF_POPUP
    finish
AddChoice ENDP

; Меню собирается заново при каждом открытии, поэтому галочки и тема всегда актуальны.
ShowMenu PROC FRAME
    begin 48
    cmp menuOpen, 0
    jne done
    mov menuOpen, 1
    mov eax, histTotal
    mov menuTotal, eax
    call ApplyMenuTheme
    inv CreatePopupMenu
    mov rbx, rax

    ; последние звуки
    mov ecx, K_no_sounds
    cmp histCount, 0
    je header
    mov ecx, K_recent_sounds
header:
    call Tr
    inv AddItem, rbx, 1, 0, rax                 ; MF_GRAYED
    xor r12d, r12d
    lea rsi, history
nextSound:
    cmp r12d, histCount
    jae soundsDone
    inv EvDetail, rsi
    inv JoinLines, rax
    mov rdi, rax
    inv EvTitle, rsi
    inv wsprintfW, ADDR lineBuf, ADDR fHistory, [rsi].EV.hour, [rsi].EV.minute, [rsi].EV.second, rax, rdi
    lea r8d, [r12+ID_HISTORY]
    inv AddItem, rbx, 0, r8, ADDR lineBuf
    add rsi, SIZEOF EV
    inc r12d
    jmp nextSound
soundsDone:
    inv AppendMenuW, rbx, 800h, 0, 0            ; MF_SEPARATOR

    ; языки
    inv GetSetting, ADDR sLanguage, ADDR setBuf
    inv CreatePopupMenu
    mov rdi, rax
    inv Tr, K_language_system
    xor edx, edx
    cmp WORD PTR setBuf, 0
    sete dl
    shl edx, 3
    inv AddItem, rdi, edx, ID_LANG, rax
    xor r12d, r12d
nextLanguage:
    lea rax, order
    mov rsi, [rax+r12*8]
    inv StrEqI, ADDR [rsi].PACK.culture, ADDR setBuf
    lea r14d, [rax*8]
    inv PackName, rsi
    lea r8d, [r12+ID_LANG+1]
    inv AddItem, rdi, r14d, r8, rax
    inc r12d
    cmp r12d, nPacks
    jb nextLanguage
    ; Слово Language остаётся в любом языке, чтобы можно было вернуться из незнакомого.
    inv Tr, K_language
    mov rsi, rax
    mov rcx, curPack
    inv StrEqI, ADDR [rcx].PACK.culture, ADDR sEn
    test eax, eax
    jnz languageTitle
    inv wsprintfW, ADDR lineBuf, ADDR fLangItem, rsi
    lea rsi, lineBuf
languageTitle:
    inv AddItem, rbx, 10h, rdi, rsi

    call ThemeIndex
    inv AddChoice, rbx, K_theme, K_theme_system, 3, eax, ID_THEME
    call CornerIndex
    inv AddChoice, rbx, K_popup_corner, K_corner_top_left, 4, eax, ID_CORNER

    call FindShortcut
    lea r14d, [rax*8]
    inv Tr, K_autostart
    inv AddItem, rbx, r14d, ID_AUTOSTART, rax
    mov r14d, paused
    shl r14d, 3
    inv Tr, K_mute_popups
    inv AddItem, rbx, r14d, ID_MUTE, rax
    inv AppendMenuW, rbx, 800h, 0, 0

    ; о программе
    inv CreatePopupMenu
    mov rdi, rax
    xor r12d, r12d
nextAbout:
    lea rax, aboutTexts
    mov r9, [rax+r12*8]
    lea r8d, [r12+ID_ABOUT]
    inv AddItem, rdi, 0, r8, r9
    inc r12d
    cmp r12d, ABOUT_COUNT
    jb nextAbout
    inv Tr, K_about
    inv AddItem, rbx, 10h, rdi, rax
    inv Tr, K_restart
    inv AddItem, rbx, 0, ID_RESTART, rax
    inv Tr, K_exit
    inv AddItem, rbx, 0, ID_EXIT, rax

    inv GetCursorPos, ADDR q1
    inv SetForegroundWindow, hMain              ; иначе меню не закроется щелчком мимо
    mov edx, rtl
    shl edx, 15                                 ; TPM_LAYOUTRTL
    or edx, 102h                                ; TPM_RETURNCMD | TPM_RIGHTBUTTON
    mov r8d, DWORD PTR [rbp-8]
    mov r9d, DWORD PTR [rbp-4]
    inv TrackPopupMenuEx, rbx, edx, r8d, r9d, hMain, 0
    mov r12d, eax
    inv PostMessageW, hMain, 0, 0, 0
    inv DestroyMenu, rbx                        ; вместе с подменю
    call HideTip
    mov menuOpen, 0
    inv OnCommand, r12d
done:
    finish
ShowMenu ENDP

; ecx = номер выбранного пункта
OnCommand PROC FRAME
    begin
    mov ebx, ecx
    cmp ebx, ID_HISTORY
    jb done
    cmp ebx, ID_LANG
    jb openFolder
    cmp ebx, ID_THEME
    jb setLanguage
    cmp ebx, ID_CORNER
    jb setTheme
    cmp ebx, ID_AUTOSTART
    jb setCorner
    je autostart
    cmp ebx, ID_MUTE
    je mute
    cmp ebx, ID_RESTART
    jb openUrl
    jne quit
    mov restarting, 1
quit:
    inv DestroyWindow, hMain
    jmp done

openFolder:
    inv HistoryFor, ebx
    test rax, rax
    jz done
    inv wsprintfW, ADDR lineBuf, ADDR fSelect, ADDR [rax].EV.path
    inv ShellExecuteW, 0, 0, ADDR sExplorerExe, ADDR lineBuf, 0, 1
    jmp done

setLanguage:
    lea rdx, sEmpty
    sub ebx, ID_LANG
    jz saveLanguage
    lea rax, order
    mov rdx, [rax+rbx*8-8]
    lea rdx, [rdx].PACK.culture
saveLanguage:
    inv SetSetting, ADDR sLanguage, rdx
    call ChooseLanguage
    inv UpdateTray, 1
    jmp done

setTheme:
    lea rax, themeValues
    inv SetSetting, ADDR sTheme, QWORD PTR [rax+rbx*8-ID_THEME*8]
    jmp done

setCorner:
    lea rax, cornerValues
    inv SetSetting, ADDR sCorner, QWORD PTR [rax+rbx*8-ID_CORNER*8]
    call Preview
    jmp done

autostart:
    call ToggleAutostart
    jmp done

mute:
    xor paused, 1
    jmp done

openUrl:
    lea rax, aboutUrls
    mov rsi, [rax+rbx*8-ID_ABOUT*8]
    inv ShellExecuteW, 0, 0, rsi, 0, 0, 1
    cmp rax, 32
    ja done
    inv GetLastError                            ; например, нет почтовой программы
    inv ErrorText, eax
    inv wsprintfW, ADDR lineBuf, ADDR fTwoLines, rsi, rax
    inv MessageBoxW, 0, ADDR lineBuf, ADDR sClass, 0
done:
    finish
OnCommand ENDP

; ecx = номер пункта истории -> rax = EV с известным путём или 0.
; Пока меню открыто, могли прозвучать новые звуки и сдвинуть историю.
HistoryFor PROC
    lea eax, [rcx-ID_HISTORY]
    add eax, histTotal
    sub eax, menuTotal
    cmp eax, histCount
    jae none
    imul eax, eax, SIZEOF EV
    lea rcx, history
    add rax, rcx
    cmp WORD PTR [rax].EV.path, 0
    jne done
none:
    xor eax, eax
done:
    ret
HistoryFor ENDP

; Подсказка с путём к файлу. ecx = слово wParam сообщения WM_MENUSELECT
OnMenuSelect PROC FRAME
    begin
    mov ebx, ecx
    call HideTip
    test ebx, 100000h                           ; MF_POPUP: это подменю или меню закрыто
    jnz done
    movzx ebx, bx
    cmp ebx, ID_HISTORY
    jb done
    cmp ebx, ID_LANG
    jae done
    mov tipId, ebx
    inv SetTimer, hMain, TIMER_TIP, 500, 0
done:
    finish
OnMenuSelect ENDP

HideTip PROC FRAME
    begin
    inv KillTimer, hMain, TIMER_TIP
    inv SendMessageW, hTip, 411h, 0, ADDR toolInfo      ; TTM_TRACKACTIVATE
    finish
HideTip ENDP

ShowTip PROC FRAME
    begin 48
    inv KillTimer, hMain, TIMER_TIP
    inv HistoryFor, tipId
    test rax, rax
    jz done
    lea rbx, [rax].EV.path
    inv Tr, K_show_in_folder
    inv wsprintfW, ADDR lineBuf, ADDR fTwoLines, rbx, rax
    lea rax, lineBuf
    mov toolText, rax
    inv SendMessageW, hTip, 439h, 0, ADDR toolInfo      ; TTM_UPDATETIPTEXTW
    inv GetCursorPos, ADDR q1
    mov eax, DWORD PTR [rbp-4]
    add eax, 20
    shl eax, 16
    mov ax, WORD PTR [rbp-8]
    inv SendMessageW, hTip, 412h, 0, rax                ; TTM_TRACKPOSITION
    inv SendMessageW, hTip, 411h, 1, ADDR toolInfo
    inv SetWindowPos, hTip, -1, 0, 0, 0, 0, 13h         ; поверх меню
done:
    finish
ShowTip ENDP

; ============ Автозапуск: ярлык в папке автозагрузки ============

; Заполняет lnkPath -> eax = 1, если ярлык есть
FindShortcut PROC FRAME
    begin
    mov WORD PTR lnkPath, 0
    inv SHGetFolderPathW, 0, 7, 0, 0, ADDR lnkPath      ; CSIDL_STARTUP
    inv lstrcatW, ADDR lnkPath, ADDR sShortcut
    inv GetFileAttributesW, ADDR lnkPath
    cmp eax, -1
    setne al
    movzx eax, al
    finish
FindShortcut ENDP

ToggleAutostart PROC FRAME
    begin 48
    call FindShortcut
    test eax, eax
    jz create
    inv DeleteFileW, ADDR lnkPath
    test eax, eax
    jnz done
    inv GetLastError
    mov ebx, eax
    jmp failed
create:
    mov q1, 0
    mov q2, 0
    inv CoCreateInstance, ADDR CLSID_ShellLink, 0, 1, ADDR IID_ShellLinkW, ADDR q1
    mov ebx, eax
    test eax, eax
    js failed
    com q1, Link_SetPath, ADDR exePath
    com q1, QueryInterface, ADDR IID_PersistFile, ADDR q2
    mov ebx, eax
    test eax, eax
    js release_
    com q2, Persist_Save, ADDR lnkPath, 1
    mov ebx, eax
release_:
    inv ReleaseCom, q2
    inv ReleaseCom, q1
    test ebx, ebx
    js failed
    call FindShortcut
    test eax, eax
    jnz done
    inv Tr, K_autostart_error
    mov rsi, rax
    inv Tr, K_autostart_missing
    inv wsprintfW, ADDR lineBuf, ADDR fColon3, rsi, rax, ADDR lnkPath
    jmp show
failed:
    inv Tr, K_autostart_error
    mov rsi, rax
    inv ErrorText, ebx
    inv wsprintfW, ADDR lineBuf, ADDR fColon, rsi, rax
show:
    inv MessageBoxW, 0, ADDR lineBuf, ADDR sClass, 0
done:
    finish
ToggleAutostart ENDP

; ============ Окно и запуск ============

WndProc PROC FRAME
    begin
    mov rbx, rcx
    mov esi, edx
    mov r12, r8
    mov r13, r9
    cmp esi, WM_SOUND
    je sound
    cmp esi, WM_TRAY
    je trayMsg
    cmp esi, 0Fh                ; WM_PAINT
    je paint
    cmp esi, 113h               ; WM_TIMER
    je timer
    cmp esi, 202h               ; WM_LBUTTONUP
    je hide
    cmp esi, 205h               ; WM_RBUTTONUP
    je hide
    cmp esi, 11Fh               ; WM_MENUSELECT
    je menuSelect
    cmp esi, 1Ah                ; WM_SETTINGCHANGE, в том числе смена темы Windows
    je settings
    cmp esi, 2                  ; WM_DESTROY
    je destroy
    test esi, esi
    jz default
    cmp esi, wmTaskbar          ; Проводник перезапустился, значок пропал
    je taskbar
default:
    inv DefWindowProcW, rbx, esi, r12, r13
    jmp done
sound:
    inv OnSound, r13
    jmp zero
trayMsg:
    cmp r13d, 205h
    jne zero
    call ShowMenu
    jmp zero
paint:
    call PaintPopup
    jmp zero
timer:
    cmp r12d, TIMER_TIP
    je tip
hide:
    call ClearPopup
    jmp zero
tip:
    call ShowTip
    jmp zero
menuSelect:
    inv OnMenuSelect, r12d
    jmp zero
settings:
    inv UpdateTray, 1
    jmp zero
taskbar:
    inv UpdateTray, 0
    jmp zero
destroy:
    inv PostQuitMessage, 0
zero:
    xor eax, eax
done:
    finish
WndProc ENDP

CreateWindows PROC FRAME
    begin 96
    ; WNDCLASSEXW
    lea rdi, [rbp-80]
    xor eax, eax
    mov ecx, 20
    rep stosd
    mov DWORD PTR [rbp-80], 80
    lea rax, WndProc
    mov [rbp-72], rax
    mov rax, hInst
    mov [rbp-56], rax
    inv LoadCursorW, 0, 32512
    mov [rbp-40], rax
    lea rax, sClass
    mov [rbp-16], rax
    inv RegisterClassExW, ADDR [rbp-80]
    ; NOACTIVATE | TOOLWINDOW | TOPMOST, WS_POPUP
    inv CreateWindowExW, 08000088h, ADDR sClass, ADDR sClass, 80000000h, 0, 0, 0, 0, 0, 0, hInst, 0
    mov hMain, rax
    mov d5, 2                                   ; скруглённые углы Windows 11
    inv DwmSetWindowAttribute, hMain, 33, ADDR d5, 4
    inv RegisterWindowMessageW, ADDR sTaskbar
    mov wmTaskbar, eax

    ; шрифт 10 пунктов
    inv GetDC, 0
    mov rbx, rax
    inv GetDeviceCaps, rbx, 90
    inv MulDiv, 10, eax, 72
    neg eax
    mov logFont, eax
    inv ReleaseDC, 0, rbx
    inv CreateFontIndirectW, ADDR logFont
    mov hFont, rax

    ; значки
    inv GetSystemMetrics, 49
    mov esi, eax
    xor ebx, ebx
nextIcon:
    lea edx, [rbx+2]
    inv LoadImageW, hInst, rdx, 1, esi, esi, 0
    lea rcx, hIcons
    mov [rcx+rbx*8], rax
    inc ebx
    cmp ebx, 2
    jb nextIcon

    ; подсказка для пунктов истории
    inv InitCommonControlsEx, ADDR initCtl
    inv CreateWindowExW, 8, ADDR sTooltips, 0, 80000003h, 0, 0, 0, 0, hMain, 0, hInst, 0
    mov hTip, rax
    mov rax, hMain
    mov toolHwnd, rax
    inv SendMessageW, hTip, 432h, 0, ADDR toolInfo      ; TTM_ADDTOOLW
    inv SendMessageW, hTip, 418h, 0, 1200               ; TTM_SETMAXTIPWIDTH: разрешает переносы строк

    ; SetPreferredAppMode и FlushMenuThemes
    inv LoadLibraryExW, ADDR sUxtheme, 0, 800h
    mov rbx, rax
    test rax, rax
    jz done
    inv GetProcAddress, rbx, 135
    mov pSetMode, rax
    inv GetProcAddress, rbx, 136
    mov pFlush, rax
done:
    finish
CreateWindows ENDP

; -> eax = 1, если среди аргументов есть --test
IsTest PROC FRAME
    begin 48
    xor ebx, ebx
    mov d5, 0
    inv GetCommandLineW
    inv CommandLineToArgvW, rax, ADDR d5
    test rax, rax
    jz done
    mov rsi, rax
    mov edi, 1
next:
    cmp edi, d5
    jae done
    inv StrEq, QWORD PTR [rsi+rdi*8], ADDR sTest
    or ebx, eax
    inc edi
    jmp next
done:
    mov eax, ebx
    finish
IsTest ENDP

; rcx = культура, rdx = ожидаемый код пакета -> eax = 1, если совпало
CultureIs PROC FRAME
    begin
    mov rsi, rdx
    call ForCulture
    test rax, rax
    jz done
    inv StrEqI, ADDR [rax].PACK.culture, rsi
done:
    finish
CultureIs ENDP

LanguagesOk PROC FRAME
    begin
    inv ParsePack, ADDR brokenPack, ADDR brokenStrs
    lea rbx, brokenStrs
    mov rcx, [rbx+K_name*8]
    test rcx, rcx
    jz bad
    inv StrEq, rcx, ADDR sTestName
    test eax, eax
    jz bad
    mov rcx, [rbx+K_restart*8]
    test rcx, rcx
    jz bad
    inv StrEq, rcx, ADDR sAgain
    test eax, eax
    jz bad
    mov rax, [rbx+K_exit*8]
    or rax, [rbx+K_theme*8]
    jnz bad
    inv CultureIs, ADDR sPtBr, ADDR sPt
    test eax, eax
    jz bad
    inv CultureIs, ADDR sZhCn, ADDR sZhHans
    test eax, eax
    jz bad
    inv CultureIs, ADDR sSvSe, ADDR sEn
    test eax, eax
    jz bad
    ; во всех пакетах есть все строки
    xor esi, esi
nextPack:
    lea rax, order
    mov rdi, [rax+rsi*8]
    xor ecx, ecx
nextKey:
    cmp [rdi+PACK.strs+rcx*8], 0
    je bad
    inc ecx
    cmp ecx, KEY_COUNT
    jb nextKey
    inc esi
    cmp esi, nPacks
    jb nextPack
    mov eax, 1
    jmp done
bad:
    xor eax, eax
done:
    finish
LanguagesOk ENDP

; -> eax = код выхода
SelfTest PROC FRAME
    begin
    call LanguagesOk
    test eax, eax
    mov ebx, 2
    jz done
    inv GetCurrentProcessId
    mov testPid, eax
    inv CreateEventW, 0, 1, 0, 0
    mov hCaught, rax
    inv CreateThread, 0, 0, ADDR Watcher, 0, 0, 0
    inv Sleep, 500
    inv ExpandEnvironmentStringsW, ADDR sDing, ADDR filePath, 1024
    inv PlaySoundW, ADDR filePath, 0, 20002h        ; SND_FILENAME | SND_NODEFAULT, ждёт конца
    inv WaitForSingleObject, hCaught, 2000
    xor ebx, ebx
    test eax, eax
    setnz bl
done:
    mov eax, ebx
    finish
SelfTest ENDP

start PROC FRAME
    begin
    inv GetModuleHandleW, 0
    mov hInst, rax
    inv GetProcessHeap
    mov hHeap, rax
    inv GetModuleFileNameW, 0, ADDR exePath, 1024
    call LoadLanguages
    call IsTest
    test eax, eax
    jz normal
    call SelfTest
    inv ExitProcess, eax
normal:
    inv CreateMutexW, 0, 1, ADDR sMutex
    mov rbx, rax
    inv GetLastError
    cmp eax, 183                                    ; уже запущена
    je quit
    inv CoInitializeEx, 0, 2
    call CreateWindows
    inv UpdateTray, 0
    inv CreateThread, 0, 0, ADDR Watcher, 0, 0, 0
nextMessage:
    inv GetMessageW, ADDR msg, 0, 0, 0
    cmp eax, 0
    jle stopped
    inv TranslateMessage, ADDR msg
    inv DispatchMessageW, ADDR msg
    jmp nextMessage
stopped:
    inv Shell_NotifyIconW, 2, ADDR nid
    ; Только после освобождения мьютекса, иначе новая копия решит, что она вторая.
    inv CloseHandle, rbx
    cmp restarting, 0
    je quit
    inv ShellExecuteW, 0, 0, ADDR exePath, 0, 0, 1
quit:
    inv ExitProcess, 0
start ENDP

END
