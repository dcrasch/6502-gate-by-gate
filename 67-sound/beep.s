; Chapter 67: a loadable sound example. BEEP.BIN is linked at $0300; the
; monitor loads it from the production fs.img with "l 03 0300" and starts it
; with "g 0300". It plays
; one 440 Hz square-wave tone for about 100 ms, then returns to the monitor.
;
;   $8040  phase increment low byte
;   $8041  phase increment high byte
;   $8042  volume (0 is silence)
;
; The phase counts around 48,000 times a second, so the increment is
; round(440 * 65536 / 48000) = 601 = $0259.

SOUND_LO  = $8040
SOUND_HI  = $8041
SOUND_VOL = $8042
COUNT     = $2B          ; scratch, clear of the monitor and keyboard

        .segment "CODE"

start:  lda #$59
        sta SOUND_LO
        lda #$02
        sta SOUND_HI
        lda #64         ; about half volume: 64 * 128 = 8192
        sta SOUND_VOL

        lda #4
        sta COUNT
outer:  ldx #245
x_loop: ldy #0
y_loop: dey
        bne y_loop
        dex
        bne x_loop
        dec COUNT
        bne outer

        lda #0
        sta SOUND_VOL   ; silence before returning
        sta SOUND_HI
        sta SOUND_LO
        rts

; The delay is 1,260,317 CPU cycles, including its loop setup: 100.03 ms at
; 12.6 MHz. Each of four outer turns runs 245 X loops of 256 Y loops.
