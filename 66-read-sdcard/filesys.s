; Chapter 66: the filesystem on the SD card, and the monitor's LOAD and DIR
; commands. The card begins, at sector 0, with Lee Davison's filesystem for the
; 6502 (https://6502.org/users/mycorner/6502/filesys/). Everything in it is at
; an offset of 16 bits, so the whole image is at most 64 kilobytes, 128 sectors.
;
; A header is:
;
;   flags, length low, length high, name ... 0
;
; Bit 6 of the flags says the payload is a directory, bit 7 says the entry is
; deleted. The length is little endian and counts the payload's bytes. A
; directory's payload is a list of little-endian 16-bit offsets of the headers
; of its entries. A file's payload begins right after the name's 0.
;
; The root is the header at offset 0. It is a directory and its name is empty,
; so its payload begins at offset 4.
;
; LOAD reads the path from LINE, from the first slash to the Return, and
; matches names case for case. It reads a header's length before copying the
; bytes, so a file that would go past $8000 leaves the RAM as it was.
;
; The reader works at absolute offsets. fs_seek loads the sector that holds an
; offset and takes the bytes before it; fs_get then reads in order, loading
; the next sector by itself when the 512 bytes of the current one are gone.

; Page zero: the monitor uses $00 to $09, the console $F0 on, the keyboard
; $E0 on, so these are free.
FS_POS   = $0A          ; the offset of the next byte, two bytes
FS_LEFT  = $0C          ; bytes still unread in the loaded sector, two bytes
FS_SECTOR = $0E         ; the sector now loaded
PATHPTR  = $0F          ; where in LINE the path component is, two bytes
DIR_POS  = $11          ; the directory payload's offset, two bytes
DIR_LEFT = $13          ; bytes left in the directory payload, two bytes
ENTRY_PTR = $15         ; the offset of an entry's header, two bytes
ENTRY_FLAGS = $17       ; its flags byte
ENTRY_LEN = $18         ; its payload length, two bytes
FOUND_POS = $1A         ; the file's payload offset, two bytes
FOUND_LEN = $1C         ; the file's payload length, two bytes
HCHAR    = $1E          ; a character from a header
DEST     = $1F          ; LOAD: where the bytes go, two bytes
FS_SKIP  = $21          ; bytes to pass before the wanted one, two bytes
WAIT     = $23          ; turns to wait for a sector, three bytes
SAVED_LEN = $26         ; LOAD: the length to print, two bytes
SUM_LOW  = $28          ; two more bytes
GBYTE    = $2A          ; the byte fs_get read, while its registers come back
ERR_NONE = 0
ERR_NOTFOUND = 1
ERR_NOCARD = 2
ERR_FS = 3
ERR_DIR = 4

        .segment "CODE"

; fs_seek: load the sector that holds the offset in FS_POS, and pass the bytes
; before it, so that FS_POS is where the next fs_get reads. Carry set: the
; card did not answer. X and Y come back as they were.
fs_seek:
        txa
        pha
        tya
        pha
        lda FS_POS+1
        lsr a           ; offset / 512: the high byte, halved
        jsr fs_load_sector
        bcs seek_done
        lda #0
        sta FS_LEFT
        lda #2
        sta FS_LEFT+1   ; 512 bytes left to read of the sector
        lda FS_POS
        sta FS_SKIP
        lda FS_POS+1
        and #1
        sta FS_SKIP+1   ; the offset within the sector, 0 to 511
seek_skip:
        lda FS_SKIP
        ora FS_SKIP+1
        beq seek_done_clear
        lda SD_DATA     ; pass one byte
        lda FS_SKIP
        bne seek_skip_low
        dec FS_SKIP+1
seek_skip_low:
        dec FS_SKIP
        lda FS_LEFT
        bne seek_left_low
        dec FS_LEFT+1
seek_left_low:
        dec FS_LEFT
        jmp seek_skip
seek_done_clear:
        clc
seek_done:
        pla
        tay
        pla
        tax
        rts

; fs_load_sector: ask for the sector whose number is in A, and wait until its
; bytes wait to be read. Carry set: the card did not answer in time. X and Y
; come back as they were.
fs_load_sector:
        sta FS_SECTOR   ; before X and Y wait on the stack
        sta SD_SECTOR
        txa
        pha
        tya
        pha
        lda #0
        sta SD_START
        lda #0
        sta WAIT
        sta WAIT+1
        lda #64
        sta WAIT+2      ; a moment of seconds at the board's speed
load_wait:
        lda SD_STATE
        bmi load_ready  ; bit 7: the sector has come
        dec WAIT
        bne load_wait
        dec WAIT+1
        bne load_wait
        dec WAIT+2
        bne load_wait
        sec
        bcs load_done
load_ready:
        clc
load_done:
        pla
        tay
        pla
        tax
        rts

; fs_get: read the byte at FS_POS and step on. Carry set: the card did not
; answer; A is then not the byte. X and Y come back as they were.
fs_get:
        txa
        pha
        tya
        pha
        lda FS_LEFT
        ora FS_LEFT+1
        bne get_have
        inc FS_SECTOR
        lda FS_SECTOR
        jsr fs_load_sector
        bcs get_done
        lda #0
        sta FS_LEFT
        lda #2
        sta FS_LEFT+1
get_have:
        lda SD_DATA
        sta GBYTE       ; while the counters and the registers move
        inc FS_POS
        bne get_pos
        inc FS_POS+1
get_pos:
        lda FS_LEFT
        bne get_left_low
        dec FS_LEFT+1
get_left_low:
        dec FS_LEFT
        clc
get_done:
        pla
        tay
        pla
        tax
        lda GBYTE
        rts

; fs_find: find the path in (PATHPTR), which begins with a slash and ends at
; the Return in LINE. Carry clear: FOUND_POS and FOUND_LEN hold the file's
; payload. Carry set: A holds one of the ERR_ codes; for ERR_DIR, FOUND_POS and
; FOUND_LEN hold the directory's payload. Names are matched case for case,
; deleted entries and files where a directory is needed are passed, and the
; first match wins.
fs_find:
        ldy #0
        lda (PATHPTR),y
        cmp #'/'
        LONG_BNE find_fs
        ; past the leading slash
        inc PATHPTR
        bne find_root
        inc PATHPTR+1
find_root:
        ; Read the root header at offset 0. It must be an undelated directory;
        ; its empty name is the 0 right after its length.
        lda #0
        sta FS_POS
        sta FS_POS+1
        jsr fs_seek
        LONG_BCS find_nocard
        jsr fs_get
        LONG_BCS find_nocard
        sta HCHAR
        and #$40
        LONG_BEQ find_fs
        lda HCHAR
        LONG_BMI find_fs     ; the root cannot be deleted
        jsr fs_get
        LONG_BCS find_nocard
        sta DIR_LEFT
        jsr fs_get
        LONG_BCS find_nocard
        sta DIR_LEFT+1
        jsr fs_get      ; the root's name must end at once
        LONG_BCS find_nocard
        cmp #0
        LONG_BNE find_fs
        lda FS_POS
        sta DIR_POS
        lda FS_POS+1
        sta DIR_POS+1
        lda DIR_LEFT     ; find_dir uses ENTRY_LEN for any directory
        sta ENTRY_LEN
        lda DIR_LEFT+1
        sta ENTRY_LEN+1
        ldy #0
        lda (PATHPTR),y
        cmp #13
        LONG_BEQ find_dir    ; the path is just "/": the root directory

; One path component: look through the directory whose payload is DIR_POS,
; DIR_LEFT bytes long.
find_component:
        lda DIR_LEFT+1
        bne comp_enough
        lda DIR_LEFT
        cmp #2
        LONG_BCC find_notfound
comp_enough:
        lda DIR_POS
        sta FS_POS
        lda DIR_POS+1
        sta FS_POS+1
        jsr fs_seek
        LONG_BCS find_nocard
        jsr fs_get      ; the entry's header offset, low byte
        LONG_BCS find_nocard
        sta ENTRY_PTR
        jsr fs_get      ; and high byte
        LONG_BCS find_nocard
        sta ENTRY_PTR+1
        lda DIR_POS     ; on to the next pointer
        clc
        adc #2
        sta DIR_POS
        lda DIR_POS+1
        adc #0
        sta DIR_POS+1
        lda DIR_LEFT
        sec
        sbc #2
        sta DIR_LEFT
        lda DIR_LEFT+1
        sbc #0
        sta DIR_LEFT+1
        ; Read the entry's header.
        lda ENTRY_PTR
        sta FS_POS
        lda ENTRY_PTR+1
        sta FS_POS+1
        jsr fs_seek
        LONG_BCS find_nocard
        jsr fs_get
        LONG_BCS find_nocard
        sta ENTRY_FLAGS
        jsr fs_get
        LONG_BCS find_nocard
        sta ENTRY_LEN
        jsr fs_get
        LONG_BCS find_nocard
        sta ENTRY_LEN+1
        lda ENTRY_FLAGS
        LONG_BMI find_component      ; deleted: look at the next entry
        ldy #0
comp_char:
        jsr fs_get
        LONG_BCS find_nocard
        sta HCHAR
        lda (PATHPTR),y
        cmp #'/'
        LONG_BEQ comp_end
        cmp #13
        LONG_BEQ comp_end
        cmp HCHAR
        LONG_BNE find_component      ; another name
        iny
        jmp comp_char
comp_end:
        lda HCHAR
        LONG_BNE find_component      ; the header's name goes on past this part
        lda (PATHPTR),y
        cmp #13
        LONG_BEQ comp_final
        ; A slash: the path goes on. It must be a directory.
        iny
        lda (PATHPTR),y
        cmp #13
        LONG_BEQ comp_trailing
        lda ENTRY_FLAGS
        and #$40
        LONG_BEQ find_component      ; a file: this path cannot go through it
        ; FS_POS now points at the directory's payload.
        lda FS_POS
        sta DIR_POS
        lda FS_POS+1
        sta DIR_POS+1
        lda ENTRY_LEN
        sta DIR_LEFT
        lda ENTRY_LEN+1
        sta DIR_LEFT+1
        tya             ; Y is past the slash
        clc
        adc PATHPTR
        sta PATHPTR
        lda PATHPTR+1
        adc #0
        sta PATHPTR+1
        jmp find_component
comp_trailing:
        lda ENTRY_FLAGS
        and #$40
        LONG_BNE find_dir
        jmp find_notfound
comp_final:
        lda ENTRY_FLAGS
        and #$40
        LONG_BNE find_dir
        lda FS_POS
        sta FOUND_POS
        lda FS_POS+1
        sta FOUND_POS+1
        lda ENTRY_LEN
        sta FOUND_LEN
        lda ENTRY_LEN+1
        sta FOUND_LEN+1
        clc
        rts
find_notfound:
        lda #ERR_NOTFOUND
        sec
        rts
find_nocard:
        lda #ERR_NOCARD
        sec
        rts
find_fs:
        lda #ERR_FS
        sec
        rts
find_dir:
        lda FS_POS
        sta FOUND_POS
        lda FS_POS+1
        sta FOUND_POS+1
        lda ENTRY_LEN
        sta FOUND_LEN
        lda ENTRY_LEN+1
        sta FOUND_LEN+1
        lda #ERR_DIR
        sec
        rts

; ---------------------------------------------------------------------------
; LOAD: the command. Y points just after LOAD.

load_cmd:
        jsr number
        ldx DIGITS
        LONG_BEQ load_syntax
        cmp #'/'
        LONG_BNE load_syntax
        ; The destination must be RAM: $0200 to $7FFF.
        lda VALUE
        sta DEST
        lda VALUE+1
        sta DEST+1
        lda DEST+1
        cmp #2
        bcc load_syntax
        cmp #$80
        bcs load_syntax
        ; PATHPTR is the slash in LINE.
        tya
        clc
        adc #<LINE
        sta PATHPTR
        lda #>LINE
        adc #0
        sta PATHPTR+1
        jsr fs_find
        bcs load_error
        ; The file must end by $8000.
        lda DEST
        clc
        adc FOUND_LEN
        sta SUM_LOW
        lda DEST+1
        adc FOUND_LEN+1
        bcs load_too_big
        cmp #$80
        bcc load_room
        bne load_too_big
        lda SUM_LOW
        bne load_too_big
load_room:
        lda FOUND_LEN
        sta SAVED_LEN
        lda FOUND_LEN+1
        sta SAVED_LEN+1
        lda FOUND_POS
        sta FS_POS
        lda FOUND_POS+1
        sta FS_POS+1
        jsr fs_seek
        bcs load_nocard
        ldy #0
load_copy:
        lda FOUND_LEN
        ora FOUND_LEN+1
        beq load_finished
        jsr fs_get
        bcs load_nocard
        sta (DEST),y
        inc DEST
        bne load_dest
        inc DEST+1
load_dest:
        lda FOUND_LEN
        bne load_len_low
        dec FOUND_LEN+1
load_len_low:
        dec FOUND_LEN
        jmp load_copy
load_finished:
        ldx #<LOADED_TEXT
        lda #>LOADED_TEXT
        jsr say
        lda SAVED_LEN+1
        jsr hex
        lda SAVED_LEN
        jsr hex
        jmp newline
load_syntax:
        ldx #<WRONG_TEXT
        lda #>WRONG_TEXT
        jmp fs_say
load_too_big:
        ldx #<TOO_BIG_TEXT
        lda #>TOO_BIG_TEXT
        jmp fs_say
load_nocard:
        ldx #<NO_CARD_TEXT
        lda #>NO_CARD_TEXT
        jmp fs_say
load_error:
        cmp #ERR_NOTFOUND
        beq load_notfound
        cmp #ERR_NOCARD
        beq load_nocard
        cmp #ERR_DIR
        beq load_directory
        ldx #<FS_ERROR_TEXT
        lda #>FS_ERROR_TEXT
        jmp fs_say
load_notfound:
        ldx #<NOT_FOUND_TEXT
        lda #>NOT_FOUND_TEXT
        jmp fs_say
load_directory:
        ldx #<DIRECTORY_TEXT
        lda #>DIRECTORY_TEXT
fs_say:
        jsr say
        jmp newline

; ---------------------------------------------------------------------------
; DIR, and its other name LS: list a directory. Y points past the command.
; Without a path it lists the root. A line that names a file says
; "? Not a directory"; one that names no entry says "? Not found".

dir_cmd:
        jsr spaces
        lda LINE,y
        cmp #13
        beq dir_root
        cmp #'/'
        bne dir_syntax
        tya
        clc
        adc #<LINE
        sta PATHPTR
        lda #>LINE
        adc #0
        sta PATHPTR+1
        jmp dir_find
dir_root:
        lda #<ROOT_PATH
        sta PATHPTR
        lda #>ROOT_PATH
        sta PATHPTR+1
dir_find:
        jsr fs_find
        bcs dir_error
        jmp dir_notdir      ; a file, not a directory
dir_error:
        cmp #ERR_DIR
        beq dir_list
        cmp #ERR_NOTFOUND
        beq dir_notfound
        cmp #ERR_NOCARD
        beq dir_nocard
dir_fs:
        ldx #<FS_ERROR_TEXT
        lda #>FS_ERROR_TEXT
        jmp fs_say
dir_syntax:
        ldx #<WRONG_TEXT
        lda #>WRONG_TEXT
        jmp fs_say
dir_notfound:
        ldx #<NOT_FOUND_TEXT
        lda #>NOT_FOUND_TEXT
        jmp fs_say
dir_nocard:
        ldx #<NO_CARD_TEXT
        lda #>NO_CARD_TEXT
        jmp fs_say
dir_notdir:
        ldx #<NOT_DIR_TEXT
        lda #>NOT_DIR_TEXT
        jmp fs_say

; The directory to list is FOUND_POS, FOUND_LEN. Each pointer in its payload
; leads to a header: print the name, then a slash for a directory or the
; four hexadecimal digits of a file's length.
dir_list:
        lda FOUND_POS
        sta DIR_POS
        lda FOUND_POS+1
        sta DIR_POS+1
        lda FOUND_LEN
        sta DIR_LEFT
        lda FOUND_LEN+1
        sta DIR_LEFT+1
dir_next:
        lda DIR_LEFT
        ora DIR_LEFT+1
        LONG_BEQ dir_done
        lda DIR_LEFT+1
        bne dir_entry
        lda DIR_LEFT
        cmp #2
        LONG_BCC dir_bad
dir_entry:
        lda DIR_POS
        sta FS_POS
        lda DIR_POS+1
        sta FS_POS+1
        jsr fs_seek
        LONG_BCS dir_nocard
        jsr fs_get      ; the entry's header offset, low byte
        LONG_BCS dir_nocard
        sta ENTRY_PTR
        jsr fs_get      ; and high byte
        LONG_BCS dir_nocard
        sta ENTRY_PTR+1
        lda DIR_POS     ; on to the next pointer
        clc
        adc #2
        sta DIR_POS
        lda DIR_POS+1
        adc #0
        sta DIR_POS+1
        lda DIR_LEFT
        sec
        sbc #2
        sta DIR_LEFT
        lda DIR_LEFT+1
        sbc #0
        sta DIR_LEFT+1
        ; Read the entry's header.
        lda ENTRY_PTR
        sta FS_POS
        lda ENTRY_PTR+1
        sta FS_POS+1
        jsr fs_seek
        LONG_BCS dir_nocard
        jsr fs_get
        LONG_BCS dir_nocard
        sta ENTRY_FLAGS
        jsr fs_get
        LONG_BCS dir_nocard
        sta ENTRY_LEN
        jsr fs_get
        LONG_BCS dir_nocard
        sta ENTRY_LEN+1
        lda ENTRY_FLAGS
        LONG_BMI dir_next       ; deleted: look at the next entry
        ldy #0
dir_name:
        jsr fs_get
        LONG_BCS dir_nocard
        beq dir_name_done
        jsr put
        iny
        bne dir_name
        jmp dir_bad             ; no 0 at the end of the name
dir_name_done:
        lda ENTRY_FLAGS
        and #$40
        beq dir_file
        lda #'/'
        jsr put
        jmp dir_line_end
dir_file:
        lda #' '
        jsr put
        lda ENTRY_LEN+1
        jsr hex
        lda ENTRY_LEN
        jsr hex
dir_line_end:
        jsr newline
        jmp dir_next
dir_bad:
        jmp dir_fs
dir_done:
        rts

; say: write the 0-ended text at the address in A (high byte) and X (low).
; It uses PATHPTR for the address. A and X are changed.
say:    stx PATHPTR
        sta PATHPTR+1
        ldy #0
say_loop:
        lda (PATHPTR),y
        beq say_done
        jsr put
        iny
        bne say_loop
say_done:
        rts

        .segment "RODATA"
WRONG_TEXT:     .byte "?", 0
NOT_FOUND_TEXT: .byte "? Not found", 0
NO_CARD_TEXT:   .byte "? No card", 0
TOO_BIG_TEXT:   .byte "? Too big", 0
DIRECTORY_TEXT: .byte "? Directory", 0
NOT_DIR_TEXT:   .byte "? Not a directory", 0
FS_ERROR_TEXT:  .byte "? Filesystem", 0
LOADED_TEXT:    .byte "LOADED ", 0
ROOT_PATH:      .byte "/", 13, 0
