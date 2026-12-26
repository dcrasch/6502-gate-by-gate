; Chapter 67: a short tune for the sound device, loaded from the card at
; $0300 and run with 0300R. It plays a few bars of "Ode to Joy", then turns
; the volume down and returns to the monitor.
;
; The three sound registers are the same ones the monitor can use:
;   $8040  phase increment low byte
;   $8041  phase increment high byte
;   $8042  volume (0 is silence)
;
; The increment is round(frequency * 65536 / 48000), so the 16-bit phase
; counts around 48,000 times a second and bit 15 makes the square wave.

SOUND_LO = $8040
SOUND_HI = $8041
SOUND_VOL = $8042
COUNT    = $2B          ; a scratch byte, clear of the monitor and keyboard

        .segment "CODE"

start:  ldx #0
play:   lda NOTES,x
        beq finished
        sta SOUND_LO
        lda NOTES+1,x
        sta SOUND_HI
        lda #64         ; about half volume: 64 * 128 = 8192
        sta SOUND_VOL
        txa
        pha             ; keep our place in the note table
        lda NOTES+2,x
        tax             ; X = how many delay sweeps
        jsr delay
        pla
        tax
        inx
        inx
        inx
        jmp play

finished:
        lda #0
        sta SOUND_VOL   ; silence
        sta SOUND_HI
        sta SOUND_LO
        rts             ; back to the monitor's prompt

; delay: A sweeps of an inner loop. One sweep is about 26 ms at 12.6 MHz,
; so the note lengths in NOTES are in sweeps.
delay:  sta COUNT
outer:  lda COUNT
        beq done
        dec COUNT
        ldx #$FF
one:    ldy #$FF
inner:  dey
        bne inner
        dex
        bne one
        jmp outer
done:   rts

; Each entry is: increment low, increment high, number of delay sweeps.
; The 0 at the end says there are no more notes.
NOTES:
        .byte $C2, $01,  8      ; E4
        .byte $C2, $01,  8      ; E4
        .byte $DD, $01,  8      ; F4
        .byte $17, $02,  8      ; G4
        .byte $17, $02,  8      ; G4
        .byte $DD, $01,  8      ; F4
        .byte $C2, $01,  8      ; E4
        .byte $91, $01,  8      ; D4
        .byte $65, $01,  8      ; C4
        .byte $65, $01,  8      ; C4
        .byte $91, $01,  8      ; D4
        .byte $C2, $01,  8      ; E4
        .byte $C2, $01, 12      ; E4
        .byte $91, $01,  4      ; D4
        .byte $91, $01, 12      ; D4
        .byte 0
