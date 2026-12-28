; bootmon65, a minimal CBM-style machine language monitor.
; Copyright (c) 1978-2025 Matthias Waldorf, https://tius.org
; MIT license; see LICENSE in this directory.
;
; Adapted from mon.s and handlers.s at
; https://github.com/tius/bootmon65/tree/4f1223acf25de8e666f47d49bc94ca1c10e7546c
; for the chapter's NMOS 6502. Keyboard, video and UART I/O are provided by
; sdcard.s instead of the tiny65's VIA. No XMEM.
; Reset enters the monitor immediately; the v command edits the four RAM
; hooks, not the hardware reset vector. S2 still counts in FAST by default.

        .scope bootmon

; The monitor uses $01-$09; FAT may use $10-$DF as working zero page. Below
; $0300 the line fits before BASIC's $0280 USR vector, and the saved state and
; hooks sit after it. The writable RAM for loaded programs begins at $0300.
w0      = $01           ; next address for memory commands, two bytes
value   = $03           ; parsed number, two bytes
limit   = $05           ; end address for clear, two bytes
byteval = $07           ; fill byte, or SD file index
scratch = $08           ; row count, flag byte, or register/vector index

input_buffer = $0200    ; up to 127 characters plus a 0
max_line     = 127

mon_pc       = $0290    ; saved processor state for R/G
mon_s        = mon_pc+2
mon_a        = mon_pc+3 ; A, X, Y and SP must be contiguous
mon_x        = mon_a+1
mon_y        = mon_a+2
mon_sp       = mon_a+3
stopped      = mon_a+4  ; nonzero when G should resume an interrupted program
signature    = mon_a+5  ; 'b' for BRK, 'i' for IRQ
serial_echo  = mon_a+6
line_length  = mon_a+7
line_cursor  = mon_a+8
irq_hook     = $02A0    ; IRQ and BRK hooks get A and X saved above the IRQ frame
brk_hook     = irq_hook+2
nmi_hook     = irq_hook+4
mon_hook     = irq_hook+6

        .segment "CODE"

reset:  sei
        cld
        ldx #$FF
        txs
        lda #0
        sta LEDS
        sta FAST
        sta mon_a
        sta mon_x
        sta mon_y
        sta stopped
        sta mon_pc
        sta w0
        lda #$03
        sta mon_pc+1    ; default entry point: start of program RAM
        sta w0+1
        lda #$FD
        sta mon_sp      ; leave two stack slots for an RTS back to the monitor
        lda #$24
        sta mon_s       ; unused status bit set, IRQ disabled
        lda #1
        sta serial_echo
        ldx #7
@hooks: lda default_hooks,x
        sta irq_hook,x
        dex
        bpl @hooks
        jsr no_keys
        lda #$E6
        jsr clear
        ldx #0
@title: lda title,x
        beq prompt
        jsr put
        inx
        bne @title

; The input line is mixed case, echoed as typed. E 0 turns off only the UART
; echo; the local keyboard still has a visible line and the cursor still blinks.
; Left/right move within the line; Up/Down go to its start/end. Printable keys
; insert at the cursor, and Backspace/Delete remove the preceding character.
prompt: lda #'.'
        jsr put
        lda #0
        sta line_cursor
        sta line_length
@key:   jmp @key_loop

; Read a key here so the long editing branches below stay within range.
@key_loop:
        jsr get
        ldy line_cursor
        cmp #13
        bne :+
        jmp @return
:       cmp #27
        bne :+
        jmp @cancel
:       cmp #KEY_LEFT
        bne :+
        jmp @left
:       cmp #KEY_RIGHT
        bne :+
        jmp @right
:       cmp #KEY_UP
        bne :+
        jmp @home
:       cmp #KEY_DOWN
        bne :+
        jmp @end
:       cmp #8
        bne :+
        jmp @erase
:       cmp #127
        beq @erase
        bcs @key
        cmp #' '
        bcc @key
        ldx line_length
        cpx #max_line
        bne :+
        jmp @key
:
        pha
        ; Make room for one character by shifting the tail to the right.
@insert:
        cpx line_cursor
        beq @store
        lda input_buffer-1,x
        sta input_buffer,x
        dex
        jmp @insert
@store: pla
        sta input_buffer,y
        inc line_length
        inc line_cursor
        jsr draw_tail
        jsr rewind_tail
        jmp @key
@left:  cpy #0
        bne :+
        jmp @key
:
        dec line_cursor
        lda #8
        jsr echo
        jmp @key
@right: cpy line_length
        bne :+
        jmp @key
:
        lda input_buffer,y
        inc line_cursor
        jsr echo
        jmp @key
        ; Rewind from the current cursor to the start of the input line.
@home:
        ldy line_cursor
        bne :+
        jmp @key
:
        dec line_cursor
        lda #8
        jsr echo
        jmp @home
@end:   jsr draw_tail
        sty line_cursor
        jmp @key
@erase: cpy #0
        bne :+
        jmp @key
:
        dec line_cursor
        lda #8
        jsr echo
        ; Slide characters left to fill the hole, then erase the old end.
@remove:
        cpy line_length
        beq @removed
        lda input_buffer,y
        sta input_buffer-1,y
        iny
        bne @remove
@removed:
        dec line_length
        ldy line_cursor
        jsr draw_tail
        lda #' '
        jsr echo
        iny
        jsr rewind_tail
        jmp @key
@cancel:
        jsr draw_tail
        lda #'\'
        jsr echo
        jsr newline
        jmp prompt
@return:
        jsr draw_tail
        lda #0
        sta input_buffer,y
        jsr newline
        ldy #0
@read:  jsr input_spaces
        bne :+
        jmp prompt
:
        iny
        cmp #'.'        ; let the user paste a line that includes the prompt
        beq @read
        cmp #'A'
        bcc @dispatch
        cmp #'Z'+1
        bcs @dispatch
        ora #$20
@dispatch:
        jsr dispatch
        jmp prompt

; Redraw from Y to the end of the line, leaving Y at the last screen position.
; Rewind after an edit so the blinking cursor lands back at the edit point.
draw_tail:
        cpy line_length
        beq @done
        lda input_buffer,y
        jsr echo
        iny
        bne draw_tail
@done:  rts

rewind_tail:
        cpy line_cursor
        beq @done
        lda #8
        jsr echo
        dey
        jmp rewind_tail
@done:  rts

echo:   ldx serial_echo
        beq @local
        jmp put
@local: jmp print

; The NMOS CPU has no JMP (table,X). Push the command address minus one, so
; RTS enters the command with the prompt's own return address still in place.
dispatch:
        ldx #command_letters_end-command_letters-1
@loop:  cmp command_letters,x
        beq @found
        dex
        bpl @loop
        jmp (mon_hook)
@found: txa
        asl a
        tax
        lda command_handlers+1,x
        pha
        lda command_handlers,x
        pha
        rts

cmd_help:
        ldx #0
@loop:  lda help,x
        beq @done
        jsr put
        inx
        bne @loop
@done:  rts

mon_err:
        lda #'?'
        jsr put
        jmp newline

; The memory command defaults to 64 bytes and continues at the last address.
; An explicit end is inclusive, with a maximum of 256 bytes per command.
cmd_m:  jsr input_spaces
        beq @default
        jsr input_addr
        bcc @error
        jsr input_spaces
        beq @default
        jsr input_word
        bcc @error
        jsr input_spaces
        bne @error
        sec
        lda value
        sbc w0
        tax
        lda value+1
        sbc w0+1
        bcc @error
        bne @max
        inx
        jmp @rows
@max:   ldx #0          ; 0 here means 256 bytes
        beq @rows
@default:
        ldx #64
@rows:  txa
        beq @eight
        cmp #9
        bcc print_mem_row
@eight: sec
        sbc #8
        tax
        lda #8
        jsr print_mem_row
        jmp @rows
@error: jmp mon_err

; Like upstream, I prints sixteen rows of instruction bytes, not mnemonics.
cmd_i:  jsr input_spaces
        beq @show
        jsr input_addr
        bcc @error
        jsr input_spaces
        bne @error
@show:  ldx #16
@loop:  ldy #0
        lda (w0),y
        tay
        lda instruction_size,y
        jsr print_mem_row
        dex
        bne @loop
        rts
@error: jmp mon_err

; Print A bytes, using ':' rows that are valid input for the write command.
; Advance the current address by that number. Keep X.
print_mem_row:
        sta scratch
        lda #':'
        jsr put
        jsr print_space
        lda w0+1
        jsr hex
        lda w0
        jsr hex
        ldy #0
@data:  jsr print_space
        lda (w0),y
        jsr hex
        iny
        cpy scratch
        bne @data
        tya
        clc
        adc w0
        sta w0
        bcc @done
        inc w0+1
@done:  jmp newline

cmd_c:  jsr input_addr
        bcc @error
        jsr input_word
        bcc @error
        sta limit
        lda value+1
        sta limit+1
        sec
        lda limit
        sbc w0
        lda limit+1
        sbc w0+1
        bcc @error      ; end before start
        lda #0
        sta byteval
        jsr input_spaces
        beq @fill
        jsr input_byte
        bcc @error
        sta byteval
        jsr input_spaces
        bne @error
@fill:  lda byteval
        ldy #0
        sta (w0),y
        lda w0
        cmp limit
        bne @advance
        lda w0+1
        cmp limit+1
        bne @advance
        jmp advance_addr
@advance:
        jsr advance_addr
        jmp @fill
@error: jmp mon_err

cmd_colon:
        jsr input_addr
        bcc @error
@next:  jsr input_spaces
        beq @done
        jsr input_byte
        bcc @error
        ldx #0
        sta (w0,x)      ; indexed indirect with X=0 keeps the line offset in Y
        jsr advance_addr
        jmp @next
@done:  rts
@error: jmp mon_err

cmd_r:  jsr input_spaces
        beq cmd_r_dspl
        jsr input_pc
        bcc @error
        jsr input_spaces
        beq cmd_r_dspl
        jsr input_flags
        bcc @error
        sta mon_s
        lda #0
        sta scratch
@next:  jsr input_spaces
        beq cmd_r_dspl
        jsr input_byte
        bcc @error
        ldx scratch
        sta mon_a,x
        inc scratch
        cpx #3
        bne @next
        jsr input_spaces
        beq cmd_r_dspl
@error: jmp mon_err

cmd_r_dspl:
        ldx #0
@title: lda register_header,x
        beq @print
        jsr put
        inx
        bne @title
@print: lda #'r'
        jsr put
        jsr print_space
        lda mon_pc+1
        jsr hex
        lda mon_pc
        jsr hex
        jsr print_space
        lda mon_s
        sta scratch
        ldx #8
@bit:   asl scratch
        lda #'0'
        adc #0
        jsr put
        dex
        bne @bit
@reg:   jsr print_space
        lda mon_a,x
        jsr hex
        inx
        cpx #4
        bne @reg
        jmp newline

cmd_v:  lda #0
        sta scratch
@next:  jsr input_spaces
        beq @show
        jsr input_word
        bcc @error
        ldx scratch
        sta irq_hook,x
        lda value+1
        sta irq_hook+1,x
        inx
        inx
        stx scratch
        cpx #8
        bne @next
        jsr input_spaces
        bne @error
@show:  ldx #0
@title: lda vector_header,x
        beq @print
        jsr put
        inx
        bne @title
@print: lda #'v'
        jsr put
        ldx #0
@vec:   jsr print_space
        lda irq_hook+1,x
        jsr hex
        lda irq_hook,x
        jsr hex
        inx
        inx
        cpx #8
        bne @vec
        jmp newline
@error: jmp mon_err

; G restores the saved register frame using RTI. In a fresh run, also give a
; normal RTS somewhere to return. If stopped by an interrupt, retain the
; interrupted stack so G can resume a subroutine in place.
cmd_g:  jsr input_spaces
        beq @run
        jsr input_pc
        bcc @error
        jsr input_spaces
        bne @error
@run:   sei
        ldx mon_sp
        txs
        lda stopped
        bne @restore
        inx
        lda #<(run_return-1)
        sta $0100,x
        inx
        lda #>(run_return-1)
        sta $0100,x
@restore:
        lda mon_pc+1
        pha
        lda mon_pc
        pha
        lda mon_s
        pha
        lda mon_a
        ldx mon_x
        ldy mon_y
        rti
@error: jmp mon_err

run_return:
        php
        sta mon_a
        stx mon_x
        sty mon_y
        pla
        sta mon_s
        tsx
        dex
        dex
        stx mon_sp
        ldx #$FF
        txs
        sei
        cld
        lda #0
        sta stopped
        jsr newline
        jmp prompt

cmd_e:  jsr input_spaces
        beq @show
        jsr input_byte
        bcc @error
        cmp #2
        bcs @error
        sta byteval
        jsr input_spaces
        bne @error
        lda byteval
        sta serial_echo
@show:  lda #'e'
        jsr put
        jsr print_space
        lda serial_echo
        jsr hex
        jmp newline
@error: jmp mon_err

; FAT command ABI: list has no arguments; load gets A = 1-based root entry
; index, X/Y = destination low/high. The FAT reader handles all its output.
cmd_l:  jsr input_spaces
        beq @list
        jsr input_byte
        bcc @error
        beq @error
        sta byteval
        jsr input_word
        bcc @error
        jsr input_spaces
        bne @error
        lda byteval
        ldx value
        ldy value+1
        jmp fat_load_cmd
@list:  jmp fat_list_cmd
@error: jmp mon_err

; IRQ/BRK test the pushed status after saving A and X. Do the stack indexing
; in X so it wraps inside page one, even when the program's SP is near 0.
irq:    pha
        txa
        pha
        tsx
        inx
        inx
        inx
        lda $0100,x
        and #$10
        bne @brk
        jmp (irq_hook)
@brk:   jmp (brk_hook)

nmi:    jmp (nmi_hook)
nmi_count:
        inc FAST
        rti

mon_irq:
        lda #'i'
        bne trap
mon_brk:
        lda #'b'
trap:   cld             ; NMOS interrupts leave the program's decimal mode set
        sta signature
        sty mon_y
        pla
        sta mon_x
        pla
        sta mon_a
        pla
        sta mon_s
        pla
        sta mon_pc
        pla
        sta mon_pc+1
        tsx
        stx mon_sp
        lda #1
        sta stopped
        lda signature
        cmp #'b'
        bne @show
        ; Match bootmon65: a software breakpoint resumes at opcode + 1.
        lda mon_pc
        bne :+
        dec mon_pc+1
:       dec mon_pc
@show:  jsr newline
        lda signature
        jsr put
        lda #'*'
        jsr put
        jsr newline
        jsr cmd_r_dspl
        jmp prompt

; Read numbers from the input buffer at Y. Leave Y at the first delimiter.
; Both byte and word readers return carry clear if missing or invalid.
input_byte:
        jsr input_hex
        cmp #1
        bcc input_fail
        cmp #3
        bcs input_fail
        lda value
        sec
        rts
input_word:
        jsr input_hex
        cmp #1
        bcc input_fail
        cmp #5
        bcs input_fail
        lda value
        sec
        rts
input_fail:
        clc
        rts

input_addr:
        jsr input_word
        bcc :+
        sta w0
        lda value+1
        sta w0+1
:       rts

input_pc:
        jsr input_word
        bcc :+
        sta mon_pc
        lda value+1
        sta mon_pc+1
:       rts

input_hex:
        jsr input_spaces
        lda #0
        sta value
        sta value+1
        ldx #0
@decode:
        lda input_buffer,y
        ; Woz monitor-style digit decoding, also used by upstream bootmon65.
        eor #$30
        cmp #10
        bcc @digit
        and #$DF
        adc #$A8
        cmp #$FA
        bcc @done
        and #$0F
@digit: .repeat 4
        asl value
        rol value+1
        .endrepeat
        ora value
        sta value
        iny
        inx
        bne @decode
@done:  txa
        rts

input_flags:
        jsr input_spaces
        lda #0
        sta value
        ldx #0
@bit:   lda input_buffer,y
        eor #$30
        cmp #2
        bcs @done
        lsr a
        rol value
        iny
        inx
        bne @bit
@done:  cpx #1
        bcc input_fail
        cpx #9
        bcs input_fail
        lda value
        sec
        rts

input_spaces:
        lda input_buffer,y
        cmp #' '
        bne @done
        iny
        bne input_spaces
@done:  cmp #0
        rts

advance_addr:
        inc w0
        bne :+
        inc w0+1
:       rts

print_space:
        lda #' '
        jmp put

        .segment "RODATA"

command_handlers:
        .word cmd_e-1, cmd_r-1, cmd_v-1, cmd_g-1, cmd_m-1, cmd_colon-1
        .word cmd_c-1, cmd_i-1, cmd_l-1, cmd_help-1
        .word ::xmodem_upload-1, ::xmodem_download-1
command_letters:
        .byte "ervgm:cil?ud"
command_letters_end:
        .assert command_letters-command_handlers = 2*(command_letters_end-command_letters), error, "monitor dispatch table size"

default_hooks:
        .word mon_irq, mon_brk, nmi_count, mon_err

title:  .byte "Our Own 6502, Gate by Gate", 13, 10
.ifdef CHAPTER_SOUND
        .byte "Chapter 67: Sound", 13, 10
.else
        .byte "Chapter 66: Reading the SD Card", 13, 10
.endif
        .byte "bootmon65 - type ? for help", 13, 10, 0

register_header:
        .byte "   pc  nv-bdizc ac xr yr sp", 13, 10, 0
vector_header:
        .byte "  irq  brk  nmi  mon", 13, 10, 0
help:   .byte "e [0|1]", 13, 10
        .byte "r [pc flags ac xr yr sp]", 13, 10
        .byte "v [irq brk nmi mon]", 13, 10
        .byte "g [addr]", 13, 10
        .byte "m [addr [end]]", 13, 10
        .byte ": addr dd ...", 13, 10
        .byte "c addr end [dd]", 13, 10
        .byte "i [addr]", 13, 10
        .byte "l [index addr] (list/load SD)", 13, 10
        .byte "u addr (XMODEM upload)", 13, 10
        .byte "d start end (XMODEM download)", 13, 10, 0

; Length by opcode for the implemented NMOS 6502 instruction set. Undefined
; bytes are single-byte NOPs in this CPU; BRK counts as one (see mon_brk).
instruction_size:
        .byte 1,2,1,1,1,2,2,1,1,2,1,1,1,3,3,1 ; $0x
        .byte 2,2,1,1,1,2,2,1,1,3,1,1,1,3,3,1 ; $1x
        .byte 3,2,1,1,2,2,2,1,1,2,1,1,3,3,3,1 ; $2x
        .byte 2,2,1,1,1,2,2,1,1,3,1,1,1,3,3,1 ; $3x
        .byte 1,2,1,1,1,2,2,1,1,2,1,1,3,3,3,1 ; $4x
        .byte 2,2,1,1,1,2,2,1,1,3,1,1,1,3,3,1 ; $5x
        .byte 1,2,1,1,1,2,2,1,1,2,1,1,3,3,3,1 ; $6x
        .byte 2,2,1,1,1,2,2,1,1,3,1,1,1,3,3,1 ; $7x
        .byte 1,2,1,1,2,2,2,1,1,1,1,1,3,3,3,1 ; $8x
        .byte 2,2,1,1,2,2,2,1,1,3,1,1,1,3,1,1 ; $9x
        .byte 2,2,2,1,2,2,2,1,1,2,1,1,3,3,3,1 ; $Ax
        .byte 2,2,1,1,2,2,2,1,1,3,1,1,3,3,3,1 ; $Bx
        .byte 2,2,1,1,2,2,2,1,1,2,1,1,3,3,3,1 ; $Cx
        .byte 2,2,1,1,1,2,2,1,1,3,1,1,1,3,3,1 ; $Dx
        .byte 2,2,1,1,2,2,2,1,1,2,1,1,3,3,3,1 ; $Ex
        .byte 2,2,1,1,1,2,2,1,1,3,1,1,1,3,3,1 ; $Fx

        .endscope
