; Chapter 24: the program of the board reads the SD card. The card holds its
; data in sectors of 512 bytes; this program reads the first sector of the
; card, and writes the first ten of its bytes on the screen, each as two
; hexadecimal digits. On a card that has been prepared with a known pattern
; (see the README: 0, 1, 2 ... 255, then again), the line says
;
;   First sector: 00 01 02 03 04 05 06 07 08 09
;
; While the card is coming up, which takes a second, the LEDs show its state:
; bit 7 lights when a byte waits to be read, bit 6 while the card is busy,
; and bits 1 and 0 say what kind of card it is. A card that does not answer,
; or is not there, is given a few seconds, and then the screen says so.
;
; Everything written on the screen also goes to the Mac, on the serial link
; from chapter 19. Button S1 is the reset: the screen is cleared, the card is
; brought up again, and we start again. Button S2 (NMI) does nothing.

SD_DATA   = $8030       ; read: the next byte of the sector; reading takes it
SD_STATE  = $8031       ; bit 7 at 1: a byte waits; bit 6 at 1: the card is busy
SD_START  = $8032       ; write: read the first sector of the card

LEDS      = $8000       ; a byte stored at this address appears on the LEDs

; The program's variables, in page zero.
COUNT     = $20         ; three bytes, one off for each moment we wait

        .segment "CODE"

; The font begins the ROM, at $C000, as in chapter 18.
        .include "font.s"

; The table of jumps from chapter 19, just after the font: a program sent by
; the Mac calls the console and the serial link here, at addresses that stay.
        .assert * = $C2F8, error, "the table of jumps must begin at $C2F8"
        jmp clear       ; $C2F8
        jmp print       ; $C2FB
        jmp receive     ; $C2FE
        jmp send        ; $C301

        .include "console.s"
        .include "serial.s"

        .segment "CODE"         ; console.s ends in RODATA: back to CODE

reset:  ldx #$FF
        txs             ; S = $FF: the stack begins at $01FF, empty
        lda #0
        sta LEDS
        lda #$E6        ; light blue ink, blue paper, as in chapters 17 to 23
        jsr clear
        ldx #0
title:  lda TEXT,x
        beq read        ; a 0 ends the text
        jsr out
        inx
        bne title

; Ask for the first sector, then wait for it. The reader brings the card up on
; its own, before the first sector can come; until then the state says busy.
; The waiting is counted, so that a card that never answers does not leave us
; here for ever.
read:   lda #0
        sta SD_START    ; read the first sector of the card
        sta COUNT
        sta COUNT+1
        lda #64
        sta COUNT+2     ; a few seconds, at 12.6 million cycles a second
wait:   lda SD_STATE
        sta LEDS        ; the state of the card, on the LEDs
        bmi have        ; bit 7 at 1: the sector has come
        jsr tick        ; one off the count
        bcc wait        ; the count has not run out
        jmp no_card

; The first ten bytes of the sector, two hexadecimal digits each, a space
; between. Reading SD_DATA takes the byte; the next one comes up in its place.
have:   and #$03
        sta LEDS        ; the kind of card: 3 is SDHCv2
        ldx #0
ten:    lda SD_DATA
        jsr hex
        inx
        cpx #10
        beq ten_end     ; no space after the last byte
        lda #' '
        jsr out
        jmp ten
ten_end:
        jsr line_end
        jmp stop

; The card did not answer: say so.
no_card:
        ldx #0
say:    lda NO_CARD,x
        beq stop
        jsr out
        inx
        bne say

stop:   jmp stop        ; nothing more to do: wait for the reset

; tick: one off the three-byte count in COUNT. The carry is set when it runs
; out, and clear while there is still time. A, X and Y come back as they were.
tick:   dec COUNT
        bne still
        dec COUNT+1
        bne still
        dec COUNT+2
        bne still
        sec             ; all three at 0: the card has had long enough
        rts
still:  clc
        rts

; line_end: a carriage return and a line feed.
line_end:
        lda #13
        jsr out
        lda #10
        jmp out

; hex: the byte in A, as two hexadecimal digits. A is changed; X and Y are not.
hex:    pha
        lsr
        lsr
        lsr
        lsr
        jsr digit       ; the four high bits
        pla
        and #$0F        ; then the four low bits
digit:  cmp #10
        bcc decimal
        adc #'A' - 10 - 1       ; 10 to 15: A to F (the carry is 1 here: one less)
        jmp out
decimal: adc #'0'       ; 0 to 9 (the carry is 0 here)

; out: the character in A, on the screen and to the Mac. A, X and Y come
; back as they were.
out:    jsr print
        jmp send

; nmi: button S2. Nothing to do.
nmi:    rti

        .segment "RODATA"

TEXT:   .byte "Our Own 6502, Gate by Gate", 13, 10
        .byte "Chapter 24: Reading the SD Card", 13, 10
        .byte 13, 10
        .byte "First sector: ", 0
NO_CARD:
        .byte "No card answers.", 13, 10, 0

        .segment "VECTORS"
        .word nmi       ; $FFFA: NMI, button S2
        .word reset     ; $FFFC: the reset, button S1, and switching on
        .word reset     ; $FFFE: IRQ and BRK: nothing asks for IRQ; a BRK starts again
