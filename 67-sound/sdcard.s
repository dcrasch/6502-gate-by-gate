; Chapter 67 shares chapter 66's entire bootmon65 ROM, including the
; read-only FAT32 loader and the keyboard and console routines.
; Sound is controlled by programs loaded from the card, not by the ROM.
CHAPTER_SOUND = 1
        .include "../66-read-sdcard/sdcard.s"
