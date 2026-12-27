; FAT32 read-only root-directory support for the chapter 66 computer.
;
; Adapted from tinylib65/fat32/fat32.s and fat32/findfile.s by Matthias
; Waldorf: https://github.com/tius/tinylib65/tree/d5ac4dcce34c8f1c865d90d1aeab96a46d3eb302
; The upstream sector, FAT-chain and directory-iterator algorithms are retained,
; but its 65C02 instructions and software-stack calling convention are replaced
; by NMOS 6502 code and direct memory arguments.  The FPGA SD controller replaces
; tinylib65's SPI driver.  MBR partition types $0B and $0C and superfloppies are
; accepted.  Only the root directory and short (8.3) names are exposed, as in the
; upstream code; long-name entries are skipped, not decoded.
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
;
; Public API (all calls return C=1 for success, C=0 for failure/end):
;
;   fat32_init         Mount the first FAT32 partition, or a superfloppy.
;   fat32_openrootdir  Restart root enumeration.  FAT_INDEX is not changed.
;   fat32_readdir      Return the next visible short entry.  A is its one-based
;                      index and fat32_dirent points at its 32 bytes.  C=0 with
;                      FAT_ERROR=0 means the normal end of the directory.
;                      Deleted, LFN, hidden, system and volume-label entries do
;                      not receive indices.  At most 255 entries are indexed.
;   fat32_find_index   FAT_INDEX (1..255) selects an entry from the root.
;                      On success fat32_dirent points at it and A=FAT_INDEX.
;   fat32_open         Open the entry currently addressed by fat32_dirent.
;                      FAT_SIZE receives its 32-bit size.  Directories may be
;                      opened for inspection but cannot be loaded.
;   fat32_loadfile     Load the opened file at FAT_DEST.  On success FAT_DEST
;                      points just past the bytes loaded and FAT_SIZE is kept.
;   fat32_load_index   Find FAT_INDEX in the root, reject a directory, check the
;                      complete destination range, then load it at FAT_DEST.
;
; A returned entry must be printed or copied before another FAT32 call: the next
; sector read reuses fat32_buffer.  These routines are not reentrant.  Public
; calls preserve X and Y; A and flags are return values.  FAT_ERROR is zero on
; success and normal directory end, and otherwise holds one of the codes below.
; A also holds the error on failure (except that readdir's normal end returns 0).
;
; Destination safety: loading is limited to $0300-$7DFF, with the byte after the
; file no later than $7E00.  Thus monitor state, the stack, I/O, ROM and the sector buffer cannot
; be overwritten.  The whole range is checked before the first byte is written.
; A card or malformed-chain failure during loading can still leave a partial file
; in that validated range.  FAT_DEST is advanced as bytes are written.
;
; Zero page: $30-$6D (62 bytes), disjoint from the monitor ($00-$09), its old
; filesystem ($0A-$2A), keyboard ($E0...), and console ($F0...).  The only other
; RAM is the aligned 512-byte buffer at $7E00-$7FFF.  No BSS linker allocation is
; required, so this file can be included directly by the monitor like filesys.s.

        .setcpu "6502"

SD_DATA         = $8030
SD_STATE        = $8031             ; bit 7: a sector byte is ready
SD_START        = $8032
SD_SECTOR       = $8033             ; through $8036, little endian

; Upstream module state, kept in the same order and with the same names.
fat32_dirent            = $30     ; 2: address of current directory entry
loaded_sector           = $32     ; 4: sector currently in fat32_buffer
fat_begin_lba           = $36     ; 4: first sector of the FAT
cluster_begin_lba       = $3A     ; 4: first sector of cluster 2
root_dir_first_cluster  = $3E     ; 4: first cluster of the root directory
sectors_per_cluster     = $42     ; 1
next_cluster            = $43     ; 4: next cluster in the current chain
next_sector             = $47     ; 4: next sector in the current cluster
sectors_pending         = $4B     ; 1: sectors left in this cluster
remaining_bytes         = $4C     ; 4: bytes left in the opened file

FAT_INDEX               = $50     ; input to find/load; 1-based root index
FAT_DEST                = $51     ; 2: input load address, then current address
FAT_ERROR               = $53     ; output: FAT32_ERR_*
FAT_SIZE                = $54     ; 4: output size of the opened file
fat32_partition_lba     = $58     ; 4: first LBA of the mounted filesystem
fat32_ptr               = $5C     ; 2: sector/copy pointer
fat32_wait              = $5E     ; 3: SD timeout down-counter
fat32_entry_index       = $61     ; current enumeration index
fat32_mounted           = $62     ; nonzero after a successful mount
fat32_cache_valid       = $63     ; loaded_sector is meaningful when nonzero
fat32_return_a          = $64     ; preserves A while public calls restore X/Y
fat32_tmp               = $65
fat32_fat_size          = $66     ; 4: sectors in one FAT, for cluster bounds
fat32_chain_left        = $6A     ; 2: corrupt-chain loop guard
fat32_chunk             = $6C     ; 2: bytes to copy from this sector

fat32_buffer            = $7E00   ; 512 bytes, page aligned
FAT_RAM_FIRST           = $0300     ; preserve monitor input and saved state below
FAT_RAM_END             = fat32_buffer ; one past the last loadable byte

FAT32_ERR_NONE          = 0
FAT32_ERR_SD            = $10     ; controller did not supply a sector in time
FAT32_ERR_MBR           = $20     ; upstream error base
FAT32_ERR_PARTITION     = $21
FAT32_ERR_BPB           = $22
FAT32_ERR_NOT_MOUNTED   = $23
FAT32_ERR_NOT_FOUND     = $24
FAT32_ERR_DIRECTORY     = $25
FAT32_ERR_TOO_LARGE     = $26     ; file is 64 KiB or larger
FAT32_ERR_BOUNDS        = $27     ; destination outside $0300-$7DFF/file too near end
FAT32_ERR_CHAIN         = $28     ; bad, reserved, out-of-range or premature cluster
FAT32_ERR_INDEX         = $29     ; index zero, or more than 255 visible entries

; Master boot record and BPB offsets (upstream names retained).
MBR_PARTITION_TABLE     = 446
MBR_TYPE_CODE           = MBR_PARTITION_TABLE + 4
MBR_LBA_BEGIN           = MBR_PARTITION_TABLE + 8
BPB_BYTSPERSEC          = $0B
BPB_SECPERCLUS          = $0D
BPB_RSVDSECCNT          = $0E
BPB_NUMFATS             = $10
BPB_FATSZ32             = $24
BPB_ROOTCLUS            = $2C

; Directory entry offsets.
DIR_NAME                = $00
DIR_ATTR                = $0B
DIR_FSTCLUSHI           = $14
DIR_FSTCLUSLO           = $1A
DIR_FILESIZE            = $1C

        .export fat32_init, fat32_openrootdir, fat32_readdir
        .export fat32_find_index, fat32_open, fat32_loadfile, fat32_load_index
        .export FAT_INDEX, FAT_DEST, FAT_ERROR, FAT_SIZE
        .export fat32_dirent, fat32_buffer
        .export FAT32_ERR_NONE, FAT32_ERR_SD, FAT32_ERR_MBR
        .export FAT32_ERR_PARTITION, FAT32_ERR_BPB, FAT32_ERR_NOT_MOUNTED
        .export FAT32_ERR_NOT_FOUND, FAT32_ERR_DIRECTORY, FAT32_ERR_TOO_LARGE
        .export FAT32_ERR_BOUNDS, FAT32_ERR_CHAIN, FAT32_ERR_INDEX

        .segment "CODE"

; Long branches, with module-specific names so including this file cannot clash
; with the monitor's own branch helpers.
.macro FAT_BCC target
        bcs :+
        jmp target
:
.endmacro
.macro FAT_BCS target
        bcc :+
        jmp target
:
.endmacro
.macro FAT_BEQ target
        bne :+
        jmp target
:
.endmacro
.macro FAT_BNE target
        beq :+
        jmp target
:
.endmacro

; The public entry points preserve X and Y without using 65C02 PHX/PHY.  Internal
; callers use the private implementations so that the shared return byte is not
; nested or overwritten.

fat32_init:
        txa
        pha
        tya
        pha
        jsr _init
        jmp _public_return

fat32_openrootdir:
        txa
        pha
        tya
        pha
        jsr _openrootdir
        jmp _public_return

fat32_readdir:
        txa
        pha
        tya
        pha
        jsr _readdir
        jmp _public_return

fat32_find_index:
        txa
        pha
        tya
        pha
        jsr _find_index
        jmp _public_return

fat32_open:
        txa
        pha
        tya
        pha
        jsr _open
        jmp _public_return

fat32_loadfile:
        txa
        pha
        tya
        pha
        jsr _loadfile
        jmp _public_return

fat32_load_index:
        txa
        pha
        tya
        pha
        jsr _load_index
        jmp _public_return

_public_return:
        sta fat32_return_a
        pla
        tay
        pla
        tax
        lda fat32_return_a
        rts

; ---------------------------------------------------------------------------
; Mount.  Unlike upstream, no sd_init call is needed: the FPGA controller brings
; the card up itself.  A valid BPB in sector zero selects superfloppy mode;
; otherwise the four primary MBR entries are searched for type $0B or $0C.

_init:
        lda #0
        sta fat32_mounted
        sta fat32_cache_valid
        sta FAT_ERROR
        sta fat32_partition_lba
        sta fat32_partition_lba+1
        sta fat32_partition_lba+2
        sta fat32_partition_lba+3
        sta next_sector
        sta next_sector+1
        sta next_sector+2
        sta next_sector+3
        jsr _load_sector
        FAT_BCC _init_return
        jsr _validate_bpb
        bcs _init_geometry       ; sector zero is itself a FAT32 boot sector

        jsr _check_signature
        FAT_BNE _init_bad_mbr

        ldy #0
_init_partition_loop:
        lda fat32_buffer+MBR_TYPE_CODE,y
        cmp #$0C                 ; FAT32 with LBA (upstream type)
        beq _init_found_partition
        cmp #$0B                 ; FAT32 with CHS addressing is common too
        beq _init_found_partition
        tya
        clc
        adc #16
        tay
        cpy #64
        bne _init_partition_loop
        lda #FAT32_ERR_PARTITION
        jmp _init_fail

_init_found_partition:
        lda fat32_buffer+MBR_LBA_BEGIN,y
        sta fat32_partition_lba
        sta next_sector
        iny
        lda fat32_buffer+MBR_LBA_BEGIN,y
        sta fat32_partition_lba+1
        sta next_sector+1
        iny
        lda fat32_buffer+MBR_LBA_BEGIN,y
        sta fat32_partition_lba+2
        sta next_sector+2
        iny
        lda fat32_buffer+MBR_LBA_BEGIN,y
        sta fat32_partition_lba+3
        sta next_sector+3
        jsr _load_sector
        FAT_BCC _init_return
        jsr _validate_bpb
        bcc _init_bad_bpb

_init_geometry:
        ; fat_begin_lba = cluster_begin_lba = partition_lba + reserved sectors.
        clc
        lda fat32_partition_lba
        adc fat32_buffer+BPB_RSVDSECCNT
        sta fat_begin_lba
        sta cluster_begin_lba
        lda fat32_partition_lba+1
        adc fat32_buffer+BPB_RSVDSECCNT+1
        sta fat_begin_lba+1
        sta cluster_begin_lba+1
        lda fat32_partition_lba+2
        adc #0
        sta fat_begin_lba+2
        sta cluster_begin_lba+2
        lda fat32_partition_lba+3
        adc #0
        sta fat_begin_lba+3
        sta cluster_begin_lba+3
        bcs _init_bad_bpb       ; 32-bit LBA arithmetic must not wrap

        ; cluster_begin_lba += number_of_FATs * sectors_per_FAT.
        ldy fat32_buffer+BPB_NUMFATS
_init_skip_fats:
        clc
        lda cluster_begin_lba
        adc fat32_buffer+BPB_FATSZ32
        sta cluster_begin_lba
        lda cluster_begin_lba+1
        adc fat32_buffer+BPB_FATSZ32+1
        sta cluster_begin_lba+1
        lda cluster_begin_lba+2
        adc fat32_buffer+BPB_FATSZ32+2
        sta cluster_begin_lba+2
        lda cluster_begin_lba+3
        adc fat32_buffer+BPB_FATSZ32+3
        sta cluster_begin_lba+3
        bcs _init_bad_bpb
        dey
        bne _init_skip_fats

        lda #1
        sta fat32_mounted
        lda #0
        sta FAT_ERROR
        sec
_init_return:
        rts

_init_bad_mbr:
        lda #FAT32_ERR_MBR
        jmp _init_fail
_init_bad_bpb:
        lda #FAT32_ERR_BPB
_init_fail:
        sta FAT_ERROR
        clc
        rts

; Check the signature and the fields on which the reader relies.  C=1 means a
; usable FAT32 BPB.  This deliberately accepts either one or two FATs.
_validate_bpb:
        jsr _check_signature
        FAT_BNE _validate_bad
        lda fat32_buffer+BPB_BYTSPERSEC
        FAT_BNE _validate_bad
        lda fat32_buffer+BPB_BYTSPERSEC+1
        cmp #2
        FAT_BNE _validate_bad

        lda fat32_buffer+BPB_SECPERCLUS
        FAT_BEQ _validate_bad
        cmp #$81                ; NMOS has no BHI: $81 or more is invalid
        FAT_BCS _validate_bad
        sta sectors_per_cluster
        sec
        sbc #1
        sta fat32_tmp
        lda sectors_per_cluster
        and fat32_tmp            ; a power of two has no bits in common with n-1
        FAT_BNE _validate_bad

        lda fat32_buffer+BPB_RSVDSECCNT
        ora fat32_buffer+BPB_RSVDSECCNT+1
        FAT_BEQ _validate_bad
        lda fat32_buffer+BPB_NUMFATS
        FAT_BEQ _validate_bad
        cmp #3
        FAT_BCS _validate_bad

        lda fat32_buffer+BPB_FATSZ32
        sta fat32_fat_size
        ora fat32_buffer+BPB_FATSZ32+1
        ora fat32_buffer+BPB_FATSZ32+2
        ora fat32_buffer+BPB_FATSZ32+3
        FAT_BEQ _validate_bad
        lda fat32_buffer+BPB_FATSZ32+1
        sta fat32_fat_size+1
        lda fat32_buffer+BPB_FATSZ32+2
        sta fat32_fat_size+2
        lda fat32_buffer+BPB_FATSZ32+3
        sta fat32_fat_size+3

        lda fat32_buffer+BPB_ROOTCLUS
        sta root_dir_first_cluster
        lda fat32_buffer+BPB_ROOTCLUS+1
        sta root_dir_first_cluster+1
        lda fat32_buffer+BPB_ROOTCLUS+2
        sta root_dir_first_cluster+2
        lda fat32_buffer+BPB_ROOTCLUS+3
        sta root_dir_first_cluster+3
        and #$F0
        FAT_BNE _validate_bad    ; FAT32 cluster numbers are 28-bit: byte 3 is $00-$0F
        lda root_dir_first_cluster+3
        cmp #$0F
        bne _validate_root_number
        lda root_dir_first_cluster+2
        cmp #$FF
        bne _validate_root_number
        lda root_dir_first_cluster+1
        cmp #$FF
        bne _validate_root_number
        lda root_dir_first_cluster
        cmp #$F0                 ; $0FFFFFF0-$0FFFFFFF: reserved/bad/EOC
        FAT_BCS _validate_bad
_validate_root_number:
        lda root_dir_first_cluster+3
        ora root_dir_first_cluster+2
        ora root_dir_first_cluster+1
        bne _validate_root_ok
        lda root_dir_first_cluster
        cmp #2                   ; clusters zero and one are never data clusters
        FAT_BCC _validate_bad
_validate_root_ok:
        sec
        rts
_validate_bad:
        clc
        rts

_check_signature:
        lda fat32_buffer+$1FE
        cmp #$55
        bne _signature_done
        lda fat32_buffer+$1FF
        cmp #$AA
_signature_done:
        rts

; ---------------------------------------------------------------------------
; Root iterator.  This is the upstream _begindir/fat32_readdir algorithm, with
; explicit errors and an index assigned only when an entry is actually returned.

_openrootdir:
        lda fat32_mounted
        bne _openroot_mounted
        lda #FAT32_ERR_NOT_MOUNTED
        jmp _set_error
_openroot_mounted:
        lda root_dir_first_cluster
        sta next_cluster
        lda root_dir_first_cluster+1
        sta next_cluster+1
        lda root_dir_first_cluster+2
        sta next_cluster+2
        lda root_dir_first_cluster+3
        sta next_cluster+3
        jsr _begindir
        lda #0
        sta fat32_entry_index
        sta FAT_ERROR
        sec
        rts

_begindir:
        lda #0
        sta sectors_pending       ; force _seek_next_cluster
        lda #0
        sta fat32_dirent
        lda #>(fat32_buffer+512)
        sta fat32_dirent+1        ; force the first sector read
        lda #$FF
        sta fat32_chain_left
        sta fat32_chain_left+1    ; bounded even if a corrupt FAT contains a cycle
        rts

_readdir:
_readdir_loop:
        clc
        lda fat32_dirent
        adc #32
        sta fat32_dirent
        lda fat32_dirent+1
        adc #0
        sta fat32_dirent+1
        cmp #>(fat32_buffer+512)
        bcc _readdir_gotdata
        jsr _read_next_sector
        bcc _readdir_end_or_error
        lda #<fat32_buffer
        sta fat32_dirent
        lda #>fat32_buffer
        sta fat32_dirent+1

_readdir_gotdata:
        ldy #DIR_NAME
        lda (fat32_dirent),y
        beq _readdir_normal_end
        cmp #$E5
        beq _readdir_loop
        ldy #DIR_ATTR
        lda (fat32_dirent),y
        sta fat32_tmp
        and #$3F
        cmp #$0F                 ; long-file-name entry
        beq _readdir_loop
        lda fat32_tmp
        and #$0E                 ; hidden, system, or volume label
        bne _readdir_loop

        inc fat32_entry_index
        beq _readdir_too_many    ; wrapped after index 255
        lda fat32_entry_index
        sec
        rts

_readdir_too_many:
        lda #FAT32_ERR_INDEX
        jmp _set_error
_readdir_end_or_error:
        lda FAT_ERROR
        bne _readdir_error_return
_readdir_normal_end:
        lda #0
        sta FAT_ERROR
        clc
        rts
_readdir_error_return:
        clc
        rts

; Find a one-based root index.  Enumeration, not the on-disk position, defines
; the index, so hidden/LFN/deleted entries cannot make list and load disagree.
_find_index:
        lda fat32_mounted
        bne _find_mounted
        lda #FAT32_ERR_NOT_MOUNTED
        jmp _set_error
_find_mounted:
        lda FAT_INDEX
        bne _find_begin
        lda #FAT32_ERR_INDEX
        jmp _set_error
_find_begin:
        jsr _openrootdir
        bcc _find_return
_find_loop:
        jsr _readdir
        bcc _find_not_found_or_error
        cmp FAT_INDEX
        bne _find_loop
        sec
_find_return:
        rts
_find_not_found_or_error:
        lda FAT_ERROR
        bne _find_error_return
        lda #FAT32_ERR_NOT_FOUND
        sta FAT_ERROR
_find_error_return:
        lda FAT_ERROR
        clc
        rts

; Open the current entry, as in upstream fat32_open.  _begindir also initializes
; the sector iterator used by both directories and files.
_open:
        lda fat32_mounted
        bne _open_mounted
        lda #FAT32_ERR_NOT_MOUNTED
        jmp _set_error
_open_mounted:
        ldy #DIR_FILESIZE
        lda (fat32_dirent),y
        sta remaining_bytes
        sta FAT_SIZE
        iny
        lda (fat32_dirent),y
        sta remaining_bytes+1
        sta FAT_SIZE+1
        iny
        lda (fat32_dirent),y
        sta remaining_bytes+2
        sta FAT_SIZE+2
        iny
        lda (fat32_dirent),y
        sta remaining_bytes+3
        sta FAT_SIZE+3

        ldy #DIR_FSTCLUSLO
        lda (fat32_dirent),y
        sta next_cluster
        iny
        lda (fat32_dirent),y
        sta next_cluster+1
        ldy #DIR_FSTCLUSHI
        lda (fat32_dirent),y
        sta next_cluster+2
        iny
        lda (fat32_dirent),y
        and #$0F
        sta next_cluster+3
        jsr _begindir
        lda #0
        sta FAT_ERROR
        sec
        rts

_load_index:
        jsr _find_index
        bcc _load_index_return
        ldy #DIR_ATTR
        lda (fat32_dirent),y
        and #$10
        beq _load_index_file
        lda #FAT32_ERR_DIRECTORY
        jmp _set_error
_load_index_file:
        jsr _open
        bcc _load_index_return
        jsr _loadfile
_load_index_return:
        rts

; Load the complete opened file.  Upstream's 16-bit file-size restriction is
; tightened to the actual RAM below the sector buffer, and checked before I/O.
_loadfile:
        lda fat32_mounted
        bne _load_mounted
        lda #FAT32_ERR_NOT_MOUNTED
        jmp _set_error
_load_mounted:
        lda remaining_bytes+2
        ora remaining_bytes+3
        beq _load_size_fits
        lda #FAT32_ERR_TOO_LARGE
        jmp _set_error
_load_size_fits:
        lda FAT_DEST+1
        cmp #>FAT_RAM_FIRST
        bcc _load_bad_bounds
        cmp #>FAT_RAM_END
        bcs _load_bad_bounds

        ; Compute one-past-the-end and require it to be <= $7E00.
        clc
        lda FAT_DEST
        adc remaining_bytes
        sta fat32_ptr
        lda FAT_DEST+1
        adc remaining_bytes+1
        sta fat32_ptr+1
        bcs _load_bad_bounds
        cmp #>FAT_RAM_END
        bcc _load_room
        bne _load_bad_bounds
        lda fat32_ptr
        beq _load_room
_load_bad_bounds:
        lda #FAT32_ERR_BOUNDS
        jmp _set_error
_load_room:
        lda remaining_bytes
        ora remaining_bytes+1
        beq _load_success       ; an empty file needs no valid first cluster

_load_next_file_sector:
        jsr _read_next_sector
        bcs _load_have_sector
        lda FAT_ERROR
        bne _load_error_return
        lda #FAT32_ERR_CHAIN    ; file size says more data than the chain holds
        jmp _set_error

_load_have_sector:
        ; chunk = min(512, remaining_bytes).  Size was checked to 16 bits above.
        lda #0
        sta fat32_chunk
        lda #2
        sta fat32_chunk+1
        lda remaining_bytes+1
        cmp #2
        bcs _load_chunk_ready
        lda remaining_bytes
        sta fat32_chunk
        lda remaining_bytes+1
        sta fat32_chunk+1
_load_chunk_ready:
        ; remaining_bytes -= chunk before copying, leaving a stable chunk count.
        sec
        lda remaining_bytes
        sbc fat32_chunk
        sta remaining_bytes
        lda remaining_bytes+1
        sbc fat32_chunk+1
        sta remaining_bytes+1
        lda #<fat32_buffer
        sta fat32_ptr
        lda #>fat32_buffer
        sta fat32_ptr+1
        ldy #0

_load_copy_loop:
        lda fat32_chunk
        ora fat32_chunk+1
        beq _load_sector_copied
        lda (fat32_ptr),y
        sta (FAT_DEST),y
        lda fat32_chunk
        bne _load_chunk_low
        dec fat32_chunk+1
_load_chunk_low:
        dec fat32_chunk
        iny
        bne _load_copy_loop
        inc fat32_ptr+1
        inc FAT_DEST+1
        jmp _load_copy_loop

_load_sector_copied:
        ; Y is the byte offset within the current destination page.  Fold it
        ; into FAT_DEST so the public pointer is exact after a partial sector.
        tya
        clc
        adc FAT_DEST
        sta FAT_DEST
        bcc _load_destination_normalized
        inc FAT_DEST+1
_load_destination_normalized:
        lda remaining_bytes
        ora remaining_bytes+1
        bne _load_next_file_sector
_load_success:
        lda #0
        sta FAT_ERROR
        sec
        rts
_load_error_return:
        lda FAT_ERROR
        clc
        rts

; ---------------------------------------------------------------------------
; Sector and FAT-chain internals, adapted from upstream _read_next_sector and
; _seek_next_cluster.  All sectors pass through fat32_buffer; this keeps card
; streaming simple and makes the cache valid for both FAT and data sectors.

_read_next_sector:
        lda sectors_pending
        bne _read_current_sector
        jsr _seek_next_cluster
        bcc _read_next_return
_read_current_sector:
        jsr _load_sector
        bcc _read_next_return
        inc next_sector
        bne _read_advanced
        inc next_sector+1
        bne _read_advanced
        inc next_sector+2
        bne _read_advanced
        inc next_sector+3
_read_advanced:
        dec sectors_pending
        sec
_read_next_return:
        rts

_seek_next_cluster:
        ; End-of-chain is $0FFFFFF8-$0FFFFFFF.  Reserved/bad values are errors,
        ; not silently treated as a normal end as in the minimal upstream code.
        lda next_cluster+3
        and #$F0
        FAT_BNE _chain_bad       ; only the low 28 bits are a cluster number
        lda next_cluster+3
        cmp #$0F
        bne _chain_not_special
        lda next_cluster+2
        cmp #$FF
        bne _chain_not_special
        lda next_cluster+1
        cmp #$FF
        bne _chain_not_special
        lda next_cluster
        cmp #$F8
        FAT_BCS _chain_normal_end
        cmp #$F0
        FAT_BCS _chain_bad
_chain_not_special:
        lda next_cluster+3
        ora next_cluster+2
        ora next_cluster+1
        bne _chain_number_ok
        lda next_cluster
        cmp #2
        FAT_BCC _chain_bad
_chain_number_ok:
        lda fat32_chain_left
        ora fat32_chain_left+1
        FAT_BEQ _chain_bad
        lda fat32_chain_left
        bne _chain_guard_low
        dec fat32_chain_left+1
_chain_guard_low:
        dec fat32_chain_left

        ; FAT sector offset = cluster / 128 (upstream cluster*2/256).
        lda next_cluster
        asl a
        lda next_cluster+1
        rol a
        sta next_sector
        lda next_cluster+2
        rol a
        sta next_sector+1
        lda next_cluster+3
        rol a
        sta next_sector+2
        lda #0
        sta next_sector+3

        ; A cluster's FAT entry must lie within the first FAT.
        lda next_sector+3
        cmp fat32_fat_size+3
        bcc _chain_fat_in_range
        FAT_BNE _chain_bad
        lda next_sector+2
        cmp fat32_fat_size+2
        bcc _chain_fat_in_range
        FAT_BNE _chain_bad
        lda next_sector+1
        cmp fat32_fat_size+1
        bcc _chain_fat_in_range
        FAT_BNE _chain_bad
        lda next_sector
        cmp fat32_fat_size
        FAT_BCS _chain_bad
_chain_fat_in_range:
        clc
        lda next_sector
        adc fat_begin_lba
        sta next_sector
        lda next_sector+1
        adc fat_begin_lba+1
        sta next_sector+1
        lda next_sector+2
        adc fat_begin_lba+2
        sta next_sector+2
        lda next_sector+3
        adc fat_begin_lba+3
        sta next_sector+3
        FAT_BCS _chain_bad
        jsr _load_sector
        bcc _chain_return

        ; Data sector = (cluster-2)*sectors_per_cluster + cluster_begin_lba.
        sec
        lda next_cluster
        sbc #2
        sta next_sector
        lda next_cluster+1
        sbc #0
        sta next_sector+1
        lda next_cluster+2
        sbc #0
        sta next_sector+2
        lda next_cluster+3
        sbc #0
        sta next_sector+3
        lda sectors_per_cluster
_chain_multiply:
        lsr a
        bcs _chain_multiplied
        asl next_sector
        rol next_sector+1
        rol next_sector+2
        rol next_sector+3
        FAT_BCS _chain_bad
        jmp _chain_multiply
_chain_multiplied:
        clc
        lda next_sector
        adc cluster_begin_lba
        sta next_sector
        lda next_sector+1
        adc cluster_begin_lba+1
        sta next_sector+1
        lda next_sector+2
        adc cluster_begin_lba+2
        sta next_sector+2
        lda next_sector+3
        adc cluster_begin_lba+3
        sta next_sector+3
        FAT_BCS _chain_bad
        lda sectors_per_cluster
        sta sectors_pending

        ; Read the following cluster from the FAT sector still in the buffer.
        lda #<fat32_buffer
        sta fat32_ptr
        lda #>fat32_buffer
        sta fat32_ptr+1
        lda next_cluster
        and #$7F
        asl a
        asl a
        tay                       ; C from the second ASL selects the second page
        bcc _chain_fat_pointer_ready
        inc fat32_ptr+1
_chain_fat_pointer_ready:
        lda (fat32_ptr),y
        sta next_cluster
        iny
        lda (fat32_ptr),y
        sta next_cluster+1
        iny
        lda (fat32_ptr),y
        sta next_cluster+2
        iny
        lda (fat32_ptr),y
        and #$0F                  ; clear the four reserved FAT-entry bits
        sta next_cluster+3
        sec
_chain_return:
        rts

_chain_normal_end:
        lda #0
        sta FAT_ERROR
        clc
        rts
_chain_bad:
        lda #FAT32_ERR_CHAIN
        jmp _set_error

; Load next_sector into fat32_buffer unless it is already cached.  The four LBA
; bytes are written low first to $8033-$8036, then any write to $8032 starts it.
_load_sector:
        lda fat32_cache_valid
        beq _load_sector_card
        lda next_sector
        cmp loaded_sector
        bne _load_sector_card
        lda next_sector+1
        cmp loaded_sector+1
        bne _load_sector_card
        lda next_sector+2
        cmp loaded_sector+2
        bne _load_sector_card
        lda next_sector+3
        cmp loaded_sector+3
        bne _load_sector_card
        sec
        rts

_load_sector_card:
        lda #0
        sta fat32_cache_valid
        lda next_sector
        sta SD_SECTOR
        lda next_sector+1
        sta SD_SECTOR+1
        lda next_sector+2
        sta SD_SECTOR+2
        lda next_sector+3
        sta SD_SECTOR+3
        lda #0
        sta SD_START              ; the value written is immaterial
        sta fat32_wait
        sta fat32_wait+1
        lda #$40
        sta fat32_wait+2
_load_wait:
        lda SD_STATE
        bmi _load_ready
        dec fat32_wait
        bne _load_wait
        dec fat32_wait+1
        bne _load_wait
        dec fat32_wait+2
        bne _load_wait
        lda #FAT32_ERR_SD
        jmp _set_error

_load_ready:
        lda #<fat32_buffer
        sta fat32_ptr
        lda #>fat32_buffer
        sta fat32_ptr+1
        ldy #0
_load_copy_sector:
        lda SD_DATA
        sta (fat32_ptr),y
        iny
        bne _load_copy_sector
        inc fat32_ptr+1
        lda fat32_ptr+1
        cmp #>(fat32_buffer+512)
        bne _load_copy_sector

        lda next_sector
        sta loaded_sector
        lda next_sector+1
        sta loaded_sector+1
        lda next_sector+2
        sta loaded_sector+2
        lda next_sector+3
        sta loaded_sector+3
        lda #1
        sta fat32_cache_valid
        sec
        rts

_set_error:
        sta FAT_ERROR
        clc
        rts

