; Monitor commands for the tinylib65-derived FAT32 reader in fat32.s.
; Include after bootmon65/monitor.s and bootmon65/fat32.s.  put, hex and newline
; are supplied by sdcard.s.  The command ABI is the local monitor's cmd_l ABI:
; fat_list_cmd has no arguments; fat_load_cmd gets A=index, X/Y=destination.
;
; MIT License
;
; Copyright (c) 1978-2025 Matthias Waldorf, https://tius.org
;
; Permission is hereby granted, free of charge, to any person obtaining a copy
; of this software and associated documentation files (the "Software"), to deal
; in the Software without restriction, including without limitation the rights
; to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
; copies of the Software, and to permit persons to whom the Software is
; furnished to do so, subject to the following conditions:
;
; The above copyright notice and this permission notice shall be included in all
; copies or substantial portions of the Software.
;
; THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
; IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
; FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
; AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
; LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
; OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
; SOFTWARE.

        .setcpu "6502"
        .export fat_list_cmd, fat_load_cmd
        .segment "CODE"

fat_list_cmd:
        jsr fat32_init
        bcc fat_command_error
        jsr fat32_openrootdir
        bcc fat_command_error
fat_list_next:
        jsr fat32_readdir
        bcc fat_list_end
        jsr hex                   ; one-based index, exactly as load selects it
        lda #' '
        jsr put
        ldy #0
fat_list_name:
        lda (fat32_dirent),y
        jsr put                   ; upstream short name: all eleven bytes
        iny
        cpy #11
        bne fat_list_name
        ldy #DIR_ATTR
        lda (fat32_dirent),y
        and #$10
        beq fat_list_line_end
        lda #'/'
        jsr put
fat_list_line_end:
        jsr newline
        jmp fat_list_next
fat_list_end:
        lda FAT_ERROR
        bne fat_command_error
        rts

fat_load_cmd:
        sta FAT_INDEX
        stx FAT_DEST
        sty FAT_DEST+1
        jsr fat32_init
        bcc fat_command_error
        jsr fat32_load_index
        bcc fat_command_error
        ldx #<fat_loaded_text
        lda #>fat_loaded_text
        jsr fat_say
        lda FAT_SIZE+1            ; range checking guarantees a 16-bit size here
        jsr hex
        lda FAT_SIZE
        jsr hex
        jmp newline

; Print a specific, useful error rather than bootmon65's generic question mark.
fat_command_error:
        lda FAT_ERROR
        cmp #FAT32_ERR_SD
        beq fat_error_sd
        cmp #FAT32_ERR_NOT_FOUND
        beq fat_error_not_found
        cmp #FAT32_ERR_DIRECTORY
        beq fat_error_directory
        cmp #FAT32_ERR_TOO_LARGE
        beq fat_error_too_large
        cmp #FAT32_ERR_BOUNDS
        beq fat_error_bounds
        cmp #FAT32_ERR_INDEX
        beq fat_error_index
        cmp #FAT32_ERR_NOT_MOUNTED
        beq fat_error_not_mounted
        ldx #<fat_fs_text
        lda #>fat_fs_text
        jmp fat_error_say
fat_error_sd:
        ldx #<fat_sd_text
        lda #>fat_sd_text
        jmp fat_error_say
fat_error_not_found:
        ldx #<fat_not_found_text
        lda #>fat_not_found_text
        jmp fat_error_say
fat_error_directory:
        ldx #<fat_directory_text
        lda #>fat_directory_text
        jmp fat_error_say
fat_error_too_large:
        ldx #<fat_too_large_text
        lda #>fat_too_large_text
        jmp fat_error_say
fat_error_bounds:
        ldx #<fat_bounds_text
        lda #>fat_bounds_text
        jmp fat_error_say
fat_error_index:
        ldx #<fat_index_text
        lda #>fat_index_text
        jmp fat_error_say
fat_error_not_mounted:
        ldx #<fat_not_mounted_text
        lda #>fat_not_mounted_text
fat_error_say:
        jsr fat_say
        jmp newline

; A=high and X=low address of a zero-terminated string.  fat32_ptr is scratch
; after every public FAT call, and console output preserves Y.
fat_say:
        stx fat32_ptr
        sta fat32_ptr+1
        ldy #0
fat_say_loop:
        lda (fat32_ptr),y
        beq fat_say_done
        jsr put
        iny
        bne fat_say_loop
fat_say_done:
        rts

        .segment "RODATA"
fat_loaded_text:       .byte "LOADED ", 0
fat_sd_text:           .byte "? No card", 0
fat_not_found_text:    .byte "? Not found", 0
fat_directory_text:    .byte "? Directory", 0
fat_too_large_text:    .byte "? Too big", 0
fat_bounds_text:       .byte "? Address: use 0300-7DFF", 0
fat_index_text:        .byte "? Bad index", 0
fat_not_mounted_text:  .byte "? Not mounted", 0
fat_fs_text:           .byte "? FAT32 filesystem", 0
