; Fast Bresenham line for our computer's bitmap (320x200), clipped per
; pixel. C interface: set lmode (0=or,1=clear,2=xor), then call
; __fastcall__ line(x0,y0,x1,y1). rowlo/rowhi hold the bitmap address of each
; row: a table the assembler works out, as chapter 17's draw.s does for
; its LINE_LOW and LINE_HIGH. Unlike the C64, a row here is 40 consecutive
; bytes, so a byte is x / 8, not x & ~7.

        .export _line, _aline, _lx0, _ly0, _lx1, _ly1, _lmode
        .import incsp6
        .importzp ptr1, sp

BITMAP  = $A000         ; the pixels

        .bss
; Keep these in cc65 stack order for the adapter's copy loop.
_lx1:   .res 2
_ly0:   .res 2
_lx0:   .res 2
_ly1:   .res 2
_lmode: .res 1
dx:     .res 2
dy:     .res 2
err:    .res 2
cnt:    .res 2
sx:     .res 1
sy:     .res 1

        .rodata
; Where each of the 200 rows of pixels begins: BITMAP + 40 x its number.
; The assembler works these out, not the processor: .repeat writes the line
; between it and .endrepeat 200 times, with n = 0, 1, 2...
rowlo:
        .repeat 200, n
        .byte <(BITMAP + 40 * n)
        .endrepeat
rowhi:
        .repeat 200, n
        .byte >(BITMAP + 40 * n)
        .endrepeat

bitmask: .byte $80,$40,$20,$10,$08,$04,$02,$01
invmask: .byte $7f,$bf,$df,$ef,$f7,$fb,$fd,$fe
opcodes: .byte $1d,$3d,$5d              ; ora abs,x / and abs,x / eor abs,x
oplo:    .byte <bitmask,<invmask,<bitmask
ophi:    .byte >bitmask,>invmask,>bitmask

        .code
_line:
        ; __fastcall__: y1 in A/X, then x1, y0, x0 on the C stack.
        sta     _ly1
        stx     _ly1+1
        ldy     #5
@copy:  lda     (sp),y
        sta     _lx1,y
        dey
        bpl     @copy
        jsr     incsp6                  ; callee drops the stacked arguments
        ; Fall through to the existing renderer, which returns to C.
_aline:
        ldx     _lmode                  ; patch plot operation
        lda     opcodes,x
        sta     plotop
        lda     oplo,x
        sta     plotop+1
        lda     ophi,x
        sta     plotop+2

        ; dx = |x1-x0|, sx = sign
        ldx     #1
        sec
        lda     _lx1
        sbc     _lx0
        sta     dx
        lda     _lx1+1
        sbc     _lx0+1
        sta     dx+1
        bpl     @dxpos
        ldx     #$ff
        sec
        lda     #0
        sbc     dx
        sta     dx
        lda     #0
        sbc     dx+1
        sta     dx+1
@dxpos: stx     sx

        ; dy = |y1-y0|, sy = sign
        ldx     #1
        sec
        lda     _ly1
        sbc     _ly0
        sta     dy
        lda     _ly1+1
        sbc     _ly0+1
        sta     dy+1
        bpl     @dypos
        ldx     #$ff
        sec
        lda     #0
        sbc     dy
        sta     dy
        lda     #0
        sbc     dy+1
        sta     dy+1
@dypos: stx     sy

        ; dx >= dy ?
        lda     dx
        cmp     dy
        lda     dx+1
        sbc     dy+1
        bcs     xmajor
        jmp     ymajor

; ---------------------------------------------------------------- x major
xmajor:
        lda     dx
        sta     cnt
        lda     dx+1
        sta     cnt+1
        lsr     a
        sta     err+1
        lda     dx
        ror     a
        sta     err
@loop:  jsr     plot
        lda     cnt
        bne     @dec
        lda     cnt+1
        beq     @done
        dec     cnt+1
@dec:   dec     cnt
        jsr     stepx
        sec                             ; err -= dy
        lda     err
        sbc     dy
        sta     err
        lda     err+1
        sbc     dy+1
        sta     err+1
        bpl     @loop
        clc                             ; err += dx
        lda     err
        adc     dx
        sta     err
        lda     err+1
        adc     dx+1
        sta     err+1
        jsr     stepy
        jmp     @loop
@done:  rts

; ---------------------------------------------------------------- y major
ymajor:
        lda     dy
        sta     cnt
        lda     dy+1
        sta     cnt+1
        lsr     a
        sta     err+1
        lda     dy
        ror     a
        sta     err
@loop:  jsr     plot
        lda     cnt
        bne     @dec
        lda     cnt+1
        beq     @done
        dec     cnt+1
@dec:   dec     cnt
        jsr     stepy
        sec                             ; err -= dx
        lda     err
        sbc     dx
        sta     err
        lda     err+1
        sbc     dx+1
        sta     err+1
        bpl     @loop
        clc                             ; err += dy
        lda     err
        adc     dy
        sta     err
        lda     err+1
        adc     dy+1
        sta     err+1
        jsr     stepx
        jmp     @loop
@done:  rts

; ---------------------------------------------------------------- helpers
stepx:  lda     sx
        bmi     @neg
        inc     _lx0
        bne     @r
        inc     _lx0+1
@r:     rts
@neg:   lda     _lx0
        bne     @n1
        dec     _lx0+1
@n1:    dec     _lx0
        rts

stepy:  lda     sy
        bmi     @neg
        inc     _ly0
        bne     @r
        inc     _ly0+1
@r:     rts
@neg:   lda     _ly0
        bne     @n1
        dec     _ly0+1
@n1:    dec     _ly0
        rts

plot:   lda     _ly0+1                  ; 0 <= y < 200
        bne     pout
        ldy     _ly0
        cpy     #200
        bcs     pout
        lda     _lx0+1                  ; 0 <= x < 320
        beq     pok
        cmp     #1
        bne     pout
        lda     _lx0
        cmp     #64
        bcs     pout
pok:    lda     _lx0+1      ; x has nine bits: the ninth, 0 or 1, into the carry,
        lsr     a
        lda     _lx0
        ror     a           ; and from there into the top of the low byte
        lsr     a
        lsr     a           ; x / 8: which byte of the row, 0 to 39
        clc
        adc     rowlo,y
        sta     ptr1
        lda     rowhi,y
        adc     #0
        sta     ptr1+1
        lda     _lx0
        and     #7
        tax
        ldy     #0
        lda     (ptr1),y
plotop: ora     bitmask,x               ; self-modified
        sta     (ptr1),y
pout:   rts
