; Chapter 66 ROM: the chapter's console and keyboard, Matthias Waldorf's
; bootmon65 monitor, and the FAT32 reader. The CPU is an NMOS 6502.

        .setcpu "6502"

LEDS    = $8000
FAST    = $00           ; each NMI (S2) adds one; BASIC uses this for STOP

        .segment "CODE"
        .include "font.s"

; The font starts at $C000. The public entry points immediately after it
; are unchanged from chapter 22, so existing programs can still use them.
        .assert FONT = $C000, lderror, "the font must begin at $C000"
        .assert * = $C2F8, lderror, "the jump table must begin at $C2F8"
        jmp clear       ; $C2F8: set screen colors / clear bitmap (A)
        jmp print       ; $C2FB: write a character to the screen (A)
        jmp receive     ; $C2FE: wait for a byte from serial (returns A)
        jmp send        ; $C301: send a byte over serial (A)
        jmp get         ; $C304: read a character from keyboard or serial
        jmp put         ; $C307: write a character to screen and serial

        .include "console.s"
        .include "serial.s"
        .include "keyboard.s"
        .include "typing.s"

        .segment "CODE"
get:    jmp typed
put:    jsr print
        jmp send

; Shared monitor and FAT32 output helpers. put and hex preserve X and Y.
newline:
        lda #13
        jsr put
        lda #10
        jmp put

hex:    pha
        lsr a
        lsr a
        lsr a
        lsr a
        jsr nibble
        pla
        and #$0F
nibble: cmp #10
        bcc @digit
        adc #'A' - 10 - 1   ; CMP set carry
        jmp put
@digit: adc #'0'            ; CMP cleared carry
        jmp put

        .include "bootmon65/monitor.s"
        .include "bootmon65/fat32.s"
        .include "bootmon65/fat32_commands.s"
        .include "bootmon65/xmodem.s"

        .segment "VECTORS"
        .word bootmon::nmi
        .word bootmon::reset
        .word bootmon::irq
