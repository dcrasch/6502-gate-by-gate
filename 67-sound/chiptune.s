; Chapter 67: a loadable YM2149 chiptune example. CHIPTUNE.BIN is linked at
; $0300; the monitor loads it from the production fs.img with "l 04 0300"
; and starts it with "g 0300".
; It plays 5,000 frames (100 seconds) of examples/Great.ym at 50 Hz, mutes
; the chip, and returns to the monitor.
;
;   $8050  choose a YM2149 register (0 to 15)
;   $8051  write that register
;
; tools/ym2149_regs.py makes chiptune_data.bin. Each frame contains only the
; registers that changed: register number (0..13), value, ..., then $FF.
; Empty frames are just $FF. The player writes one frame every about 20 ms.

YM_ADDR = $8050
YM_DATA = $8051

SND_VOL    = $8042
SND_INC_HI = $8041
SND_INC_LO = $8040

PTRL = $2C
PTRH = $2D

        .segment "CODE"

start:  cld             ; bootmon's editable status may have decimal mode set
        lda #0
        sta SND_VOL     ; keep the square-wave device silent
        sta SND_INC_HI
        sta SND_INC_LO

        ; The stream omits writes whose value is still zero. Clear every
        ; register represented in the stream so replay does not depend on
        ; the chip's previous contents. This also stops any earlier sound.
        ldx #0
clear:  stx YM_ADDR
        sta YM_DATA
        inx
        cpx #14
        bne clear

        lda #<ym_data
        sta PTRL
        lda #>ym_data
        sta PTRH

frame:  ldy #0
next_reg:
        lda (PTRL),y
        cmp #$FF
        beq frame_end
        sta YM_ADDR     ; select the register
        iny
        lda (PTRL),y
        sta YM_DATA     ; write its value
        iny
        bne next_reg    ; frames are much shorter than 256 bytes
frame_end:
        iny             ; skip the $FF end marker
        tya
        clc
        adc PTRL
        sta PTRL
        bcc no_carry
        inc PTRH
no_carry:
        jsr frame_delay

        lda PTRL
        cmp #<ym_data_end
        bne more
        lda PTRH
        cmp #>ym_data_end
        beq finished
more:   jmp frame

finished:
        lda #7          ; mixer: turn all tone and noise off
        sta YM_ADDR
        lda #$3F
        sta YM_DATA
        lda #0          ; and set the three channel volumes to 0
        ldx #8
mute:   stx YM_ADDR
        sta YM_DATA
        inx
        cpx #11
        bne mute
        rts

; About 251,670 CPU cycles: 196 inner loops of 256 turns of Y. At 12.6 MHz
; that is just under 20 ms, so the complete frame runs at approximately 50 Hz.
frame_delay:
        ldx #196
delay_outer:
        ldy #0
delay_inner:
        dey
        bne delay_inner
        dex
        bne delay_outer
        rts

ym_data:
        .incbin "chiptune_data.bin"
ym_data_end:
