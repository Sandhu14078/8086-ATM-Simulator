; 8086 ATM Simulator
; Original authors: Muhammad Ahad Ali and Mohammad Hikman
; Standalone 8086 EXE. Open this file directly in EMU8086.
.MODEL SMALL
.STACK 100h

INITIAL_BALANCE EQU 10000
CASH_UNIT EQU 100
PIN_SIZE EQU 4
AMOUNT_DIGITS EQU 5
LOGIN_TRIES EQU 3
RADIX EQU 10
WORD_MAX EQU 0FFFFh
KEY_ENTER EQU 13
KEY_BACK EQU 8
BELL EQU 7
MASK_CHAR EQU '*'
TEXT_MODE EQU 3
COLS EQU 80
FIELD_ROW EQU 12
FIELD_COL EQU 36
BODY_ATTR EQU 1Fh        ; white on blue
ACCENT_ATTR EQU 1Bh      ; bright cyan on blue
OK_ATTR EQU 1Ah          ; bright green on blue
ERR_ATTR EQU 1Ch         ; bright red on blue
BORDER_TL EQU 201        ; double-line CP437 box
BORDER_TR EQU 187
BORDER_BL EQU 200
BORDER_BR EQU 188
BORDER_H EQU 205
BORDER_V EQU 186
FRAME_L EQU 3
FRAME_R EQU 76
FRAME_TOP EQU 1
FRAME_BOTTOM EQU 23
INNER_WIDTH EQU 72
TITLE_ROW EQU 5
PROMPT_ROW EQU 9
MESSAGE_ROW EQU 15
TOTAL_ROW EQU 17
STATUS_ROW EQU 21
WAIT_TICKS EQU 12      ; emulator-speed-dependent delay

; Text layout (zero-based rows and columns) and packed BIOS coordinates.
BRAND_ROW EQU 2
HEADER_RULE EQU 3
FOOTER_RULE EQU 20
DETAIL_ROW EQU 7
ACCOUNT_ROW EQU 8
OPTION_TOP EQU 11
OPTION_MID EQU 14
OPTION_LOW EQU 17
OPTION_L EQU 13
OPTION_R EQU 46
INFO_ROW EQU 13
HINT_ROW EQU 18
BALANCE_COL EQU 27
ATTEMPTS_COL EQU 28
UNIT_COL EQU 30
SCREEN_END EQU 184Fh
BODY_START EQU 0404h
BODY_END EQU 134Bh
HELP_START EQU 1504h
HELP_END EQU 154Bh
; Function values placed in AH, or AX where AL supplies a fixed argument.
READ_KEY EQU 00h
CURSOR_SHAPE EQU 01h
CURSOR_POS EQU 02h
WRITE_STRING EQU 1300h   ; BIOS writes ES:BP, one colour, keeps cursor in place
WRITE_ATTR EQU 09h
FILL_WINDOW EQU 0600h
TTY_BASE EQU 0E00h
HIDDEN_CURSOR EQU 2000h
VISIBLE_CURSOR EQU 0607h
DOS_EXIT_OK EQU 4C00h

.DATA
balance dw INITIAL_BALANCE
stored_pin db '1234'     ; four ASCII digits, including leading zeroes
holder_name db 'Demo checking account',0
masked_account db 'Account  **** **** 0001',0
pin_entry db PIN_SIZE dup (0)
new_pin db PIN_SIZE dup (0)
amount_text db AMOUNT_DIGITS dup (0)
tries_left db LOGIN_TRIES
brand db '8086   /   ATM SIMULATOR',0
welcome db 'Welcome',0
session_note db 'This demo uses a single account in memory.',0
opening_hint db 'Use the number keys to select a transaction.',0
reset_hint db 'Changes last until you close this session.',0
start_help db 'Press any key to start',0
login_title db 'Account access',0
login_prompt db 'Please enter your PIN',0
pin_help db '4 digits   |   Backspace edits   |   Enter submits',0
amount_help db '1-5 digits   |   Backspace edits   |   Enter submits',0
attempt_label db 'Attempts remaining',0
login_bad db 'PIN rejected',0
blocked db 'Card blocked',0
blocked_note db 'Three failed entries. This session is closed.',0
end_help db 'Press any key to close',0
next_help db 'Press any key to continue',0
processing db 'Processing, please wait...',0
menu_title db 'Choose a transaction',0
opt1 db '[1]  Check balance',0
opt2 db '[2]  Deposit',0
opt3 db '[3]  Withdraw',0
opt4 db '[4]  Change PIN',0
opt5 db '[5]  Exit',0
menu_help db 'Press a number from 1 to 5',0
bad_choice db 'Choose a valid menu number (1-5).',0
balance_title db 'Balance inquiry',0
balance_label db 'Balance   PKR ',0
deposit_title db 'Deposit',0
withdraw_title db 'Withdrawal',0
deposit_prompt db 'Enter the deposit amount in PKR',0
withdraw_prompt db 'Enter the withdrawal amount in PKR',0
unit_label db 'Cash unit   PKR ',0
bad_amount db 'Enter a whole amount from 1 to 65535.',0
full db 'Deposit exceeds the account limit of 65535.',0
low_funds db 'Insufficient balance.',0
bad_unit db 'Use a multiple of the displayed cash unit.',0
deposited db 'Deposit successful.',0
withdrawn db 'Withdrawal successful.',0
change_title db 'Change PIN',0
old_prompt db 'Enter your current PIN',0
new_prompt db 'Choose a different four-digit PIN',0
confirm_prompt db 'Re-enter the new PIN',0
old_bad db 'Current PIN rejected.',0
new_bad db 'The new PIN must contain exactly four digits.',0
same_bad db 'Choose a PIN different from the current PIN.',0
mismatch db 'Confirmation does not match the new PIN.',0
changed db 'PIN changed successfully.',0
exit_title db 'End this session?',0
exit_prompt db 'Press Y to exit or N to return to the menu.',0
exit_help db 'Y = exit   |   N = return',0
exit_bad db 'Please select Y or N.',0
bye_title db 'Session closed',0
bye_note db 'Thank you for using the ATM simulator.',0
invalid_hint db '! Invalid suffix: Backspace to edit or Enter to reject.',0

; Ready-to-draw frame rows. All four contain 74 visible cells.
frame_top_text db BORDER_TL, INNER_WIDTH dup (BORDER_H), BORDER_TR
frame_bottom_text db BORDER_BL, INNER_WIDTH dup (BORDER_H), BORDER_BR
frame_rule_text db BORDER_V, INNER_WIDTH dup (BORDER_H), BORDER_V
frame_side_text db BORDER_V, INNER_WIDTH dup (' '), BORDER_V
number_text db 6 dup (0) ; maximum grouped number is 65,535

.CODE
; Initialize DS/ES and run one authenticated session.
; Entry: DOS EXE loader supplies SS:SP. Ends via INT 21h/4Ch. Uses AX,BX,DX,SI,DS,ES,flags.
main PROC
    mov ax, @data      ; segment relocation supplied by the EXE loader
    mov ds, ax
    mov es, ax         ; string comparisons and copies use ES:DI
    cld                ; string pointers must move forward
    call video_start
    call draw_frame
    lea si, welcome
    call new_view
    lea si, session_note
    mov dh, PROMPT_ROW
    mov bl, BODY_ATTR
    call center_text
    lea si, opening_hint
    mov dh, FIELD_ROW
    mov bl, ACCENT_ATTR
    call center_text
    lea si, reset_hint
    mov dh, OPTION_MID
    mov bl, BODY_ATTR
    call center_text
    lea si, start_help
    mov dh, STATUS_ROW
    mov bl, BODY_ATTR
    call center_text
    call wait_key
    call authenticate
    jnc main_menu      ; carry means the third attempt failed
    jmp main_close
main_menu:
    call draw_menu
    mov ah, READ_KEY        ; BIOS waits for a key, ASCII in AL
    int 16h
    cmp al, '1'
    jne main_test2
    call do_balance
    jmp main_menu
main_test2:
    cmp al, '2'
    jne main_test3
    call do_deposit
    jmp main_menu
main_test3:
    cmp al, '3'
    jne main_test4
    call do_withdraw
    jmp main_menu
main_test4:
    cmp al, '4'
    jne main_test5
    call do_change_pin
    jmp main_menu
main_test5:
    cmp al, '5'
    je main_exit
    lea si, bad_choice
    call error_wait
    jmp main_menu
main_exit:
    call confirm_exit
    jnc main_menu      ; N returns to the same account
main_close:
    call video_restore
    mov ax, DOS_EXIT_OK      ; DOS terminate with return code 0
    int 21h
main ENDP

; Select the documented 80x25 ATM canvas and hide the hardware cursor.
; In/out: none. Uses AX,CX,flags. No video-mode query is needed.
video_start PROC
    mov ax, TEXT_MODE  ; mode 03h selects an 80x25 screen and page zero
    int 10h
    mov ah, CURSOR_SHAPE
    mov cx, HIDDEN_CURSOR      ; hide cursor; accepted keys are drawn explicitly
    int 10h
    ret
video_start ENDP

; Leave a standard, cleared 80x25 DOS text screen with a visible cursor.
; In/out: none. Uses AX,BX,CX,DX,flags. Both normal and blocked exits call here.
video_restore PROC
    mov ax, TEXT_MODE  ; mode set clears the screen and returns to page zero
    int 10h
    mov ah, CURSOR_SHAPE
    mov cx, VISIBLE_CURSOR      ; standard visible cursor, scan lines 6 and 7
    int 10h
    mov ah, CURSOR_POS
    xor bh, bh         ; page zero
    xor dx, dx         ; home position (row 0, column 0)
    int 10h
    ret
video_restore ENDP

; Write a repeated glyph at a coordinate without advancing the logical pen.
; In: AL glyph, BL colour, DH row, DL column, CX count. Preserves AX,BX,CX,DX; flags scratch.
paint PROC
    push ax
    push bx
    push cx
    push dx
    push ax            ; cursor service needs AH; retain the glyph
    mov ah, CURSOR_POS
    xor bh, bh         ; ATM always draws on page zero
    int 10h
    pop ax
    mov ah, WRITE_ATTR        ; BIOS write character and attribute, repeated CX times
    int 10h
    pop dx
    pop cx
    pop bx
    pop ax
    ret
paint ENDP

; Draw the permanent border one row per BIOS call, then draw the masthead.
; In/out: none. Uses AX,BX,CX,DX,SI and flags; called at startup.
draw_frame PROC
    mov ax, FILL_WINDOW
    mov bh, BODY_ATTR
    xor cx, cx
    mov dx, SCREEN_END
    int 10h
    mov bl, ACCENT_ATTR
    mov dh, FRAME_TOP
    mov cx, FRAME_R - FRAME_L + 1
frame_row:
    lea si, frame_side_text
    cmp dh, FRAME_TOP
    jne frame_check_bottom
    lea si, frame_top_text
    jmp frame_write
frame_check_bottom:
    cmp dh, FRAME_BOTTOM
    jne frame_check_rule
    lea si, frame_bottom_text
    jmp frame_write
frame_check_rule:
    cmp dh, HEADER_RULE
    je frame_rule
    cmp dh, FOOTER_RULE
    jne frame_write
frame_rule:
    lea si, frame_rule_text
frame_write:
    mov dl, FRAME_L
    call write_run
    inc dh
    cmp dh, FRAME_BOTTOM
    jbe frame_row
    lea si, brand
    mov dh, BRAND_ROW
    call center_text
    ret
draw_frame ENDP

; Send a string to the video BIOS in one call. ES = DS throughout the ATM.
; In: DS:SI text, CX length, BL colour, DH/DL row/column. Out: DL after text.
; Preserves AX,BX,CX,SI,BP,DH. Flags scratch.
write_run PROC
    push ax
    push bx
    push cx
    push dx
    push bp
    mov bp, si         ; BIOS takes the string address in ES:BP
    xor bh, bh         ; display page zero
    mov ax, WRITE_STRING
    int 10h
    pop bp
    pop dx
    pop cx
    add dl, cl         ; all labels fit on a single 80-column line
    pop bx
    pop ax
    ret
write_run ENDP

; Count bytes before the zero terminator. No visible output during the scan.
; In: DS:SI string, ES=DS. Out: CX length. Preserves AX,DI. DF cleared.
text_length PROC
    push ax
    push di
    mov di, si
    xor al, al
    mov cx, WORD_MAX
    cld
    repne scasb        ; search ES:DI for zero, decrementing CX per byte
    not cx             ; number of bytes scanned, including terminator
    dec cx
    pop di
    pop ax
    ret
text_length ENDP

; Draw a complete zero-terminated label at the pen in one video call.
; In: DS:SI string, DH/DL row/column, BL colour. Out: DL after label.
; Preserves AX,BX,CX,SI,DI,BP,DH. Flags scratch.
write_text PROC
    push cx
    call text_length
    call write_run
    pop cx
    ret
write_text ENDP

; Measure once and draw the full label at the centered column.
; In: DS:SI string, DH row, BL colour. Registers preserved. Flags scratch.
center_text PROC
    push cx
    push dx
    call text_length
    mov dl, COLS
    sub dl, cl
    shr dl, 1          ; starting column = (80 - length) / 2
    call write_run
    pop dx
    pop cx
    ret
center_text ENDP

; Clear only the changing body and the help text inside the frame.
; In/out: none. Preserves AX,BX,CX,DX; flags scratch.
clear_body PROC
    push ax
    push bx
    push cx
    push dx
    mov ax, FILL_WINDOW
    mov bh, BODY_ATTR
    mov cx, BODY_START      ; body starts at row 4, column 4
    mov dx, BODY_END      ; through row 19, column 75
    int 10h
    mov ax, FILL_WINDOW
    mov cx, HELP_START      ; help row 21, column 4
    mov dx, HELP_END
    int 10h
    pop dx
    pop cx
    pop bx
    pop ax
    ret
clear_body ENDP

; Clear the previous view and draw a centered title.
; In: DS:SI title. Uses BL,DH,flags. Other registers preserved.
new_view PROC
    call clear_body
    mov dh, TITLE_ROW
    mov bl, ACCENT_ATTR
    call center_text
    ret
new_view ENDP

; Wait for a single BIOS key and discard it.
; No inputs or outputs. Preserves AX. Flags scratch.
wait_key PROC
    push ax
    mov ah, READ_KEY        ; BIOS waits for a key, ASCII in AL
    int 16h
    pop ax
    ret
wait_key ENDP

; Signal an error with a BIOS teletype bell.
; In/out: none. Preserves AX,BX; flags scratch. Audible output depends on host.
beep PROC
    push ax
    push bx
    mov ax, TTY_BASE + BELL
    xor bh, bh
    int 10h
    pop bx
    pop ax
    ret
beep ENDP

; Busy-wait briefly at the emulator's configured speed.
; No inputs or outputs. Preserves CX. LOOP leaves flags unchanged.
delay PROC
    push cx
    mov cx, WAIT_TICKS
delay_spin:
    loop delay_spin
    pop cx
    ret
delay ENDP

; Replace input with a brief processing view.
; No inputs or outputs. Preserves BX,DX,SI; flags scratch.
transition PROC
    push bx
    push dx
    push si
    call clear_body
    lea si, processing
    mov dh, FIELD_ROW
    mov bl, ACCENT_ATTR
    call center_text
    call delay
    pop si
    pop dx
    pop bx
    ret
transition ENDP

; Show a red error, sound the bell and wait for acknowledgement.
; In: DS:SI error text. Uses BL,DH,SI,flags.
error_wait PROC
    call clear_body
    mov bl, ERR_ATTR
    mov dh, MESSAGE_ROW
    call center_text
    call beep
    lea si, next_help
    mov dh, STATUS_ROW
    mov bl, BODY_ATTR
    call center_text
    call wait_key
    ret
error_wait ENDP

; Format an unsigned word in decimal, with a thousands separator.
; In: AX value, DH/DL pen, BL colour. Out: DL after last digit. Preserves AX,BX,CX,SI,DH; flags scratch.
print_number PROC
    push ax
    push bx
    push cx
    push si
    push di
    mov di, dx         ; DIV needs DX, save the pen
    mov si, RADIX
    xor cx, cx         ; digit count
pn_divide:
    xor dx, dx         ; DX:AX is the unsigned dividend
    div si             ; quotient AX, remainder DX
    push dx            ; remainders arrive least significant first
    inc cx
    test ax, ax
    jnz pn_divide
    mov dx, di
    lea di, number_text
pn_emit:
    pop ax
    add al, '0'
    mov [di], al       ; build the whole number before displaying it
    inc di
    dec cx
    jz pn_done
    cmp cx, 3          ; insert one comma before the last three digits
    jne pn_emit
    mov byte ptr [di], ','
    inc di
    jmp pn_emit
pn_done:
    lea si, number_text
    mov cx, di
    sub cx, si         ; number of output characters
    call write_run
    pop di
    pop si
    pop cx
    pop bx
    pop ax
    ret
print_number ENDP

; Print the account balance as PKR and grouped decimal digits.
; In: DH row. Uses AX,BL,DL,SI,flags.
show_balance PROC
    mov dl, BALANCE_COL
    mov bl, BODY_ATTR
    lea si, balance_label
    call write_text
    mov ax, balance
    call print_number
    ret
show_balance ENDP

; Draw a two-column transaction menu with account identity.
; No inputs or outputs. Uses BL,DX,SI,flags.
draw_menu PROC
    lea si, menu_title
    call new_view
    lea si, holder_name
    mov dh, DETAIL_ROW
    mov bl, BODY_ATTR
    call center_text
    lea si, masked_account
    mov dh, ACCOUNT_ROW
    mov bl, ACCENT_ATTR
    call center_text
    mov bl, BODY_ATTR
    lea si, opt1
    mov dh, OPTION_TOP
    mov dl, OPTION_L
    call write_text
    lea si, opt2
    mov dh, OPTION_MID
    mov dl, OPTION_L
    call write_text
    lea si, opt3
    mov dh, OPTION_TOP
    mov dl, OPTION_R
    call write_text
    lea si, opt4
    mov dh, OPTION_MID
    mov dl, OPTION_R
    call write_text
    lea si, opt5
    mov dh, OPTION_LOW
    mov dl, OPTION_L
    call write_text
    lea si, menu_help
    mov dh, STATUS_ROW
    mov bl, ACCENT_ATTR
    call center_text
    ret
draw_menu ENDP

; Edit a bounded numeric field; retain the rejected suffix length separately.
; In: DS:DI buffer, CX capacity, BH=1 masks digits, BH=0 echoes. Out: AX count, CF=1 invalid. Preserves BX,CX,DX,SI,DI; other flags scratch.
read_field PROC
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    mov bp, cx         ; logical capacity
    xor si, si         ; count rejected keystrokes after the valid prefix
    xor cx, cx         ; count accepted digits; DI points to next slot
    mov dh, FIELD_ROW
    mov dl, FIELD_COL
    mov bl, BODY_ATTR
rf_key:
    xor ah, ah
    int 16h            ; AL includes zero for extended keys
    cmp al, KEY_ENTER
    jne rf_not_enter
    jmp rf_finish      ; explicit near jump for assemblers with short Jcc
rf_not_enter:
    cmp al, KEY_BACK
    je rf_erase
    test si, si
    jnz rf_tail
    cmp al, '0'
    jb rf_mark
    cmp al, '9'
    ja rf_mark
    cmp cx, bp
    jae rf_mark        ; never write beyond the buffer
    mov [di], al
    inc di
    cmp bh, 0
    je rf_echo
    mov al, MASK_CHAR
rf_echo:
    push cx
    mov cx, 1
    call paint
    pop cx
    inc cx
    inc dl
    jmp rf_key
rf_mark:
    push bx
    push cx
    push si
    mov bl, ERR_ATTR
    mov al, '!'
    mov cx, 1
    call paint
    lea si, invalid_hint
    mov dh, HINT_ROW
    mov bl, ERR_ATTR
    call center_text
    mov dh, FIELD_ROW
    call beep
    pop si
    pop cx
    pop bx
rf_tail:
    cmp si, WORD_MAX   ; saturate instead of wrapping to a valid prefix
    je rf_key
    inc si
    jmp rf_key
rf_erase:
    test si, si
    jz rf_prefix
    cmp si, WORD_MAX   ; extreme input locks this field invalid until Enter
    je rf_key
    dec si
    jnz rf_key
    push dx
    push cx
    mov dh, HINT_ROW
    mov dl, FRAME_L + 1
    mov al, ' '
    mov cx, INNER_WIDTH
    call paint
    pop cx
    pop dx
    jmp rf_blank
rf_prefix:
    jcxz rf_key
    dec di
    dec cx
    dec dl
rf_blank:
    push cx
    mov al, ' '
    mov cx, 1
    call paint
    pop cx
    jmp rf_key
rf_finish:
    mov ax, cx         ; length alone never authorizes a rejected suffix
    test si, si
    jnz rf_bad
    test ax, ax
    jz rf_bad
    clc
    jmp rf_return
rf_bad:
    stc
rf_return:
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret
read_field ENDP

; Read exactly four decimal characters, retaining leading zeroes.
; In: DS:DI destination. Out: CF clear valid, set invalid; AX length. Preserves BX,CX,DI.
read_pin_masked PROC
    push bx
    push cx
    mov bh, 1
    mov cx, PIN_SIZE
    call read_field
    jc rpm_done
    cmp ax, PIN_SIZE
    je rpm_valid
    stc
    jmp rpm_done
rpm_valid:
    clc
rpm_done:
    pop cx
    pop bx
    ret
read_pin_masked ENDP

; Compare all four PIN bytes in order.
; In: DS:SI and ES:DI PINs. Out: ZF=1 equal, ZF=0 different. Preserves CX,SI,DI; DF cleared.
compare_pin PROC
    push cx
    push si
    push di
    mov cx, PIN_SIZE
    cld
    repe cmpsb         ; stop at first mismatch or after four matches
    pop di
    pop si
    pop cx
    ret
compare_pin ENDP

; Present a PIN prompt, then collect a masked entry.
; In: DS:SI title, DS:BX prompt, DS:DI destination. Out: CF validation, AX length. Uses BX,DX,SI.
pin_screen PROC
    push bx            ; new_view uses BL for the title colour
    call new_view
    pop si             ; recover the prompt pointer as SI
    mov dh, PROMPT_ROW
    mov bl, BODY_ATTR
    call center_text
    lea si, pin_help
    mov dh, STATUS_ROW
    mov bl, ACCENT_ATTR
    call center_text
    call read_pin_masked
    ret
pin_screen ENDP

; Authenticate before showing the menu; consume a try per failed submission.
; In: initialized memory. Out: CF clear authenticated, set blocked. Uses AX,BX,DX,SI,DI,flags.
authenticate PROC
auth_again:
    lea si, login_title
    lea bx, login_prompt
    lea di, pin_entry
    call pin_screen
    jc auth_reject
    lea si, stored_pin
    call compare_pin
    jne auth_reject
    call transition
    clc
    ret
auth_reject:
    dec tries_left
    call clear_body
    call beep
    cmp tries_left, 0
    je auth_blocked
    lea si, login_bad
    mov dh, PROMPT_ROW
    mov bl, ERR_ATTR
    call center_text
    jmp auth_count
auth_blocked:
    lea si, blocked
    mov dh, TITLE_ROW
    mov bl, ERR_ATTR
    call center_text
    lea si, blocked_note
    mov dh, PROMPT_ROW
    mov bl, ERR_ATTR
    call center_text
auth_count:
    mov dh, INFO_ROW
    mov dl, ATTEMPTS_COL
    mov bl, ERR_ATTR
    lea si, attempt_label
    call write_text
    inc dl
    xor ax, ax
    mov al, tries_left
    call print_number
    lea si, next_help
    mov dh, STATUS_ROW
    mov bl, BODY_ATTR
    call center_text
    call wait_key
    cmp tries_left, 0
    jne auth_retry
    stc
    ret
auth_retry:
    jmp auth_again
authenticate ENDP

; Read and convert a positive decimal input into an unsigned word.
; In: none. Out: AX amount, CF clear on success; CF set on error, AX unspecified. Preserves BX,CX,DX,SI,DI.
read_amount PROC
    push bx
    push cx
    push dx
    push si
    push di
    xor bh, bh
    mov cx, AMOUNT_DIGITS
    lea di, amount_text
    call read_field
    jc ra_bad
    mov cx, ax         ; number of digits to consume
    lea si, amount_text
    xor ax, ax         ; running value
    mov bx, RADIX
ra_digit:
    mul bx             ; DX:AX = old value x 10
    test dx, dx
    jnz ra_bad         ; product itself exceeded one word
    mov dl, [si]       ; DH is zero after the successful test
    sub dl, '0'
    add ax, dx
    jc ra_bad          ; adding the last digit can overflow too
    inc si
    loop ra_digit
    test ax, ax
    jz ra_bad
    clc
    jmp ra_done
ra_bad:
    stc
ra_done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret
read_amount ENDP

; Draw the deposit or withdrawal form, including its cash unit when applicable.
; In: DS:SI title, DS:DI prompt, AX=0 deposit or nonzero withdrawal. Out: AX amount and CF from read_amount. Uses BX,DX,SI.
amount_screen PROC
    call new_view
    test ax, ax
    jz as_prompt
    mov bl, ACCENT_ATTR
    mov dh, DETAIL_ROW
    mov dl, UNIT_COL
    lea si, unit_label
    call write_text
    mov ax, CASH_UNIT
    call print_number
as_prompt:
    mov si, di
    mov dh, PROMPT_ROW
    mov bl, BODY_ATTR
    call center_text
    lea si, amount_help
    mov dh, STATUS_ROW
    mov bl, ACCENT_ATTR
    call center_text
    call read_amount
    ret
amount_screen ENDP

; Display transaction status with the current committed balance.
; In: SI title, DI message, BL colour. Uses AX,BX,DX,SI,flags.
money_result PROC
    push bx
    call transition
    call new_view
    pop bx
    mov si, di
    mov dh, OPTION_TOP
    call center_text
    cmp bl, ERR_ATTR
    jne mr_total
    call beep
mr_total:
    mov dh, TOTAL_ROW
    call show_balance
    lea si, next_help
    mov dh, STATUS_ROW
    mov bl, ACCENT_ATTR
    call center_text
    call wait_key
    ret
money_result ENDP

; Display the currently committed unsigned balance.
; No inputs/outputs. Uses AX,BX,DX,SI,flags.
do_balance PROC
    call transition
    lea si, balance_title
    call new_view
    lea si, masked_account
    mov dh, PROMPT_ROW
    mov bl, ACCENT_ATTR
    call center_text
    mov dh, INFO_ROW
    call show_balance
    lea si, next_help
    mov dh, STATUS_ROW
    mov bl, BODY_ATTR
    call center_text
    call wait_key
    ret
do_balance ENDP

; Validate a deposit and commit only if the unsigned sum fits.
; In/out: balance in memory. Uses AX,BX,DX,SI,DI,flags.
do_deposit PROC
    lea si, deposit_title
    lea di, deposit_prompt
    xor ax, ax
    call amount_screen
    jc dep_invalid
    add ax, balance    ; compute proposed total in a register
    jc dep_full        ; CF tests the unsigned limit before any store
    mov balance, ax
    lea di, deposited
    mov bl, OK_ATTR
    jmp dep_result
dep_invalid:
    lea di, bad_amount
    jmp dep_error
dep_full:
    lea di, full
dep_error:
    mov bl, ERR_ATTR
dep_result:
    lea si, deposit_title
    call money_result
    ret
do_deposit ENDP

; Check denomination and available funds, then debit once.
; In/out: balance in memory. Uses AX,BX,DX,SI,DI,flags. CASH_UNIT must be nonzero.
do_withdraw PROC
    lea si, withdraw_title
    lea di, withdraw_prompt
    mov ax, 1
    call amount_screen
    jc wd_invalid
    mov bx, ax         ; preserve amount across DIV
    xor dx, dx
    mov di, CASH_UNIT
    div di             ; remainder in DX
    test dx, dx
    jnz wd_unit
    mov ax, balance
    cmp ax, bx
    jb wd_low          ; unsigned balance < requested cash
    sub ax, bx
    mov balance, ax
    lea di, withdrawn
    mov bl, OK_ATTR
    jmp wd_result
wd_invalid:
    lea di, bad_amount
    jmp wd_error
wd_unit:
    lea di, bad_unit
    jmp wd_error
wd_low:
    lea di, low_funds
wd_error:
    mov bl, ERR_ATTR
wd_result:
    lea si, withdraw_title
    call money_result
    ret
do_withdraw ENDP

; Verify the old PIN, then commit one matching, different replacement.
; In/out: stored_pin in memory. Uses AX,BX,CX,DX,SI,DI,flags.
do_change_pin PROC
    lea si, change_title
    lea bx, old_prompt
    lea di, pin_entry
    call pin_screen
    jc cp_old_bad
    lea si, stored_pin
    call compare_pin
    jne cp_old_bad
    lea si, change_title
    lea bx, new_prompt
    lea di, new_pin
    call pin_screen
    jc cp_new_bad
    lea si, stored_pin
    call compare_pin
    je cp_same
    lea si, change_title
    lea bx, confirm_prompt
    lea di, pin_entry
    call pin_screen
    jc cp_mismatch
    lea si, new_pin
    call compare_pin
    jne cp_mismatch
    lea di, stored_pin
    mov cx, PIN_SIZE
    cld
    rep movsb          ; copy four bytes only after all checks pass
    call transition
    lea si, change_title
    call new_view
    lea si, changed
    mov dh, MESSAGE_ROW
    mov bl, OK_ATTR
    call center_text
    lea si, next_help
    mov dh, STATUS_ROW
    mov bl, BODY_ATTR
    call center_text
    call wait_key
    ret
cp_old_bad:
    lea si, old_bad
    jmp cp_reject
cp_new_bad:
    lea si, new_bad
    jmp cp_reject
cp_same:
    lea si, same_bad
    jmp cp_reject
cp_mismatch:
    lea si, mismatch
cp_reject:
    call transition
    call error_wait
    ret
do_change_pin ENDP

; Process Y/N; N resumes the menu and Y displays goodbye.
; No inputs. Out: CF=1 exit, CF=0 resume. Uses AX,BX,DX,SI,flags.
confirm_exit PROC
ce_prompt:
    lea si, exit_title
    call new_view
    lea si, exit_prompt
    mov dh, OPTION_TOP
    mov bl, BODY_ATTR
    call center_text
    lea si, exit_help
    mov dh, STATUS_ROW
    mov bl, ACCENT_ATTR
    call center_text
    xor ah, ah
    int 16h
    cmp al, 'n'
    je ce_no
    cmp al, 'N'
    je ce_no
    cmp al, 'y'
    je ce_yes
    cmp al, 'Y'
    je ce_yes
    lea si, exit_bad
    call error_wait
    jmp ce_prompt
ce_no:
    clc
    ret
ce_yes:
    call transition
    lea si, bye_title
    call new_view
    lea si, bye_note
    mov dh, FIELD_ROW
    mov bl, OK_ATTR
    call center_text
    lea si, end_help
    mov dh, STATUS_ROW
    mov bl, BODY_ATTR
    call center_text
    call wait_key
    stc
    ret
confirm_exit ENDP

END main
