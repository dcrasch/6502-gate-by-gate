; Chapter 67: the YM2149 example. It plays a 106-second excerpt of the
; ym2149-rs example examples/ym/Great.ym on the JT49 YM2149 core, through
; the two addresses in ym2149.v:
;
;   $8050  choose a YM2149 register (0 to 15)
;   $8051  write that register
;
; The card image holds this program linked at $0280:
;
;   LOAD 0280 /ym2149.bin
;   0280R
;
; The register data is ym2149_data.bin, made from Great.ym by
; tools/ym2149_regs.py. Each frame is a list of changed registers:
;   register number (0..13), value, ... , $FF ends the frame.
; Empty frames are just $FF. The music has 50 frames a second, so the
; player writes one frame and then waits about 20 ms.

YM_ADDR = $8050
YM_DATA = $8051

SND_VOL     = $8042
SND_INC_HI  = $8041
SND_INC_LO  = $8040

PTRL = $2C
PTRH = $2D

        .segment "CODE"

start:  lda #0
        sta SND_VOL     ; take over from the built-in Ode to Joy
        sta SND_INC_HI
        sta SND_INC_LO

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
        lda #8          ; and set the three channel volumes to 0
        sta YM_ADDR
        lda #0
        sta YM_DATA
        lda #9
        sta YM_ADDR
        sta YM_DATA
        lda #10
        sta YM_ADDR
        sta YM_DATA
        rts             ; back to the monitor

; About 252,061 CPU cycles: X = 196 times an inner loop of 255 turns of Y,
; plus the small overhead. At 12.6 MHz that is a shade over 20 ms, 50 Hz.
frame_delay:
        ldx #196
outer:
        ldy #0
inner:
        dey
        bne inner
        dex
        bne outer
        rts

ym_data:
        .incbin "ym2149_data.bin"
ym_data_end:
