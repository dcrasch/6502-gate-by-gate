; Checksum XMODEM (128-byte blocks), adapted from tinylib65 at
; https://github.com/tius/tinylib65/tree/d5ac4dcce34c8f1c865d90d1aeab96a46d3eb302/xmodem
; Copyright (c) 1978-2025 Matthias Waldorf, https://tius.org
; MIT license; see LICENSE in this directory.
;
; Use the FPGA UART directly: the monitor's console echo and display must not
; see the binary protocol. Reuse the command line for the upload payload once
; parsing is complete. Neither direction touches the SD buffer.

        .scope xmodem

SOH     = $01
EOT     = $04
ACK     = $06
NAK     = $15
CAN     = $18
PAD     = $1A
RETRIES = 10

ptr     = bootmon::w0      ; current RAM address, advanced only on success
last    = bootmon::limit   ; inclusive end address for download
buffer  = bootmon::input_buffer
block   = $02A8            ; immediately after the monitor's RAM hooks
incoming = block+1
tries   = block+2
sum     = block+3
length  = block+4          ; unpadded length of this download block
wait_lo = block+5
wait_hi = block+6

        .segment "CODE"

command_error:
        jmp bootmon::mon_err

; u start: all 128 bytes of each accepted block (including padding) must fit.
upload: jsr read_start
        bcc command_error
        jsr bootmon::input_spaces
        bne command_error
        jsr block_fits
        bcs command_error
        lda #0
        sta block
        ldy #RETRIES
        sty tries
        lda #NAK
@reply: jsr send
        jsr receive_wait
        bcc @retry
        cmp #EOT
        beq @eot
        cmp #CAN
        beq command_error
        cmp #SOH
        bne @retry
        jsr read_block
        bcc @retry
        lda incoming
        cmp block
        bne @next
        ; An ACK may have been lost. ACK a valid duplicate without copying.
        lda block
        bne @ack
        beq @retry
@next:  ldx block
        inx
        cpx incoming
        bne @retry
        jsr block_fits
        bcs abort_transfer
        ldy #0
@copy:  lda buffer,y
        sta (ptr),y
        iny
        bpl @copy
        tya                     ; advance by a whole block ($80)
        jsr advance
        inc block
@ack:   lda #RETRIES
        sta tries
        lda #ACK
        bne @reply
@retry: dec tries
        beq abort_transfer
        lda #NAK
        bne @reply
@eot:   lda #ACK
        jsr send
        lda block               ; like upstream, report blocks in hexadecimal
        jsr hex
        jmp newline

abort_transfer:
        lda #CAN
        jsr send
        jsr send
        jmp command_error

; Read a whole SOH packet before rejecting a bad header or checksum, so the
; sender has finished transmitting before we ask for a retry. C=1 if valid.
read_block:
        jsr receive_wait
        bcc @done
        sta incoming
        jsr receive_wait
        bcc @done
        eor #$FF
        pha
        ldy #0
        sty sum
@data:  jsr receive_wait
        bcc @short
        sta buffer,y
        clc
        adc sum
        sta sum
        iny
        bpl @data
        jsr receive_wait
        bcc @short
        cmp sum
        bne @bad
        pla
        cmp incoming
        beq @done
        clc
@done:  rts
@bad:   clc
@short: pla
        rts

; d start end: send an inclusive RAM range, padding the last block with $1A.
download:
        jsr read_start
        bcc @invalid
        jsr bootmon::input_word
        bcc @invalid
        sta last
        lda bootmon::value+1
        cmp #>FAT_RAM_END
        bcs @invalid
        sta last+1
        jsr bootmon::input_spaces
        bne @invalid
        jsr size_block
        bcc @invalid            ; end before start
        lda #1
        sta block
        jsr reset_tries
@start: jsr receive_wait
        bcc @no_start
        cmp #CAN
        beq @invalid
        cmp #NAK
        beq @packet
@no_start:
        dec tries
        bne @start
        jmp abort_transfer

@packet:
        jsr reset_tries
@send:  jsr send_block
        jsr receive_wait
        bcc @retry
        cmp #CAN
        beq @invalid
        cmp #ACK
        beq @next
@retry: dec tries
        bne @send
        jmp abort_transfer
@next:  lda length
        jsr advance
        inc block
        jsr size_block
        bcs @packet
        jsr reset_tries
@eot:   lda #EOT
        jsr send
        jsr receive_wait
        bcc @retry_eot
        cmp #ACK
        beq @done
        cmp #CAN
        beq @invalid
@retry_eot:
        dec tries
        bne @eot
        jmp abort_transfer
@invalid:
        jmp command_error
@done:  rts

send_block:
        lda #SOH
        jsr send
        lda block
        jsr send
        eor #$FF
        jsr send
        ldy #0
        sty sum
@data:  lda #PAD
        cpy length
        bcs :+
        lda (ptr),y
:       jsr send
        clc
        adc sum
        sta sum
        iny
        bpl @data
        lda sum
        jmp send

; Set length to min(last - ptr + 1, 128), or return C=0 if last < ptr.
size_block:
        sec
        lda last
        sbc ptr
        tax
        lda last+1
        sbc ptr+1
        bcc @done
        bne @full
        cpx #128
        bcs @full
        inx
        bne @save
@full:  ldx #128
@save:  stx length
        sec
@done:  rts

read_start:
        jsr bootmon::input_addr
        bcc @done
        lda ptr+1
        cmp #>FAT_RAM_FIRST
        bcc @done
        cmp #>FAT_RAM_END
        bcs @invalid
        sec
@done:  rts
@invalid:
        clc
        rts

block_fits:
        clc
        lda ptr
        adc #127
        lda ptr+1
        adc #0
        cmp #>FAT_RAM_END       ; C=1 if the last byte would be out of bounds
        rts

advance:
        clc
        adc ptr
        sta ptr
        bcc :+
        inc ptr+1
:       rts

reset_tries:
        lda #RETRIES
        sta tries
        rts

; About three seconds at 12.6 MHz. Keep Y (packet offset); return C=1 and
; A=byte on success, or C=0 on timeout. Same UART status bit as receive.
receive_wait:
        lda #0
        sta wait_lo
        sta wait_hi
        ldx #48
@poll:  bit STATUS
        bmi @ready
        inc wait_lo
        bne @poll
        inc wait_hi
        bne @poll
        dex
        bne @poll
        clc
        rts
@ready: lda SERIAL
        sec
        rts

        .endscope

xmodem_upload   = xmodem::upload
xmodem_download = xmodem::download
