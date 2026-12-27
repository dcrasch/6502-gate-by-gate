; sys.s: the small pieces of the machine that the tessel program needs on its
; own. It reads the keyboard through the CH9350's queue, as chapter 21's
; keyboard.s does, and the serial link as chapter 22's typing.s reads the Mac:
; a character typed on the Mac is a key too. It starts the monitor again on
; request.
;
;   getkey()   wait for a key to be pressed, and give its character in A.
;              A key that has no character (the modifiers, Caps Lock, F1...)
;              is never given. The four arrow keys give KEY_LEFT and friends
;              (tessel.c), which the monitor's own tables leave out. A key
;              held down gives its character again, if it is one of those
;              that repeat on a C64: the arrows, the space bar and the two
;              keys that delete.
;   kbhit()    A is 1 if a new key with a character has arrived, else 0. It
;              leaves the key in the state: a later getkey() will give it.
;   flush()    forget every key, throw away the bytes that wait, and start a
;              fresh frame; used before a clean redraw.
;   restart()  start the monitor again, through the reset vector at $FFFC.
;
; The keyboard's module sends frames: 57 AB 01, then a report of the keyboard
; (a byte of modifier bits, then the codes of up to six keys held down; 0 is
; no key; a code of 1 in the first place means "too many keys"). Frames 57 AB
; 02 (the mouse) and 57 AB 80 (a state) are skipped. A key gives its
; character when it goes down.
;
; A byte that arrives on the serial link is a key as well: its character is
; the byte itself, and it is sent back (echoed) at once, so that whoever
; typed it can tell that it was read. The computer keeps only one byte while
; it is busy, so tools/send.py waits for each character to come back before
; it sends the next. '<' and '>' give the left and right arrows, as --type
; does in the emulator of chapter 64.
;
; A key held down repeats as in chapter 22's typing.s: after half a second,
; then twenty times a second, until it comes up or another key goes down.
; Nothing in the computer counts time, so getkey counts the turns of its
; loop while it waits: time starts at minus a number of turns and counts up
; to zero. Time only passes inside getkey: not while the program draws.
;
; poll() reads what waits in the queue without blocking, and it keeps its
; place between calls, so it sees a whole frame even when the bytes of the
; frame arrive one at a time.

KEYBOARD = $8020        ; read: the first byte in the queue; reading takes it
QUEUE    = $8021        ; bit 7 at 1: at least one byte waits
SERIAL   = $8010        ; read: the byte the Mac sent; write: a byte to the Mac
STATUS   = $8011        ; bit 7 at 1: a byte has arrived; bit 6 at 1: one is going out

; The loop that waits in getkey takes 27 cycles a turn, and the processor
; does 12,600,000 cycles a second.
TURNS   = 12600000 / 27 ; 466,666 turns a second
FIRST   = TURNS / 2     ; half a second before a key held down repeats
AGAIN   = TURNS / 20    ; then twenty times a second

KEY_RIGHT = $80
KEY_LEFT  = $81
KEY_DOWN  = $82
KEY_UP    = $83

        .export _getkey, _kbhit, _flush, _restart

        .bss
st:      .res 1         ; 0: seek 57; 1: seek AB; 2: seek the kind; 3: the payload
n:       .res 1         ; bytes of the payload still to come
iscode:  .res 1         ; 1: the payload is a report of the keyboard, in keys
kpos:    .res 1         ; where the next byte of that report goes
keys:    .res 8         ; the report being read
pressed: .res 6         ; the keys down that have already given their character
held:    .res 1         ; the key that repeats while it stays down; 0: none
time:    .res 3         ; turns of the wait, counting up to zero

        ; Put the cycle-counted wait loop before the size-varying C code
        ; so changes to the program do not move it across a page boundary.
        .segment "LOWCODE"

; getkey: the next character typed, in A. X and Y are not preserved.
_getkey:
        jsr poll
        bcs got         ; a new character, in A
wait:   bit STATUS
        bmi _getkey     ; a byte from the Mac has arrived: read it
        bit QUEUE
        bmi _getkey     ; a byte has arrived: read it and look again
        lda held
        beq wait        ; no key that repeats is held down: only wait
        inc time        ; one more turn: time + 1, on three bytes
        bne wait
        inc time+1
        bne wait
        inc time+2
        bne wait
        .assert >* = >wait, error, "the loop must stay in one page: a branch to another page takes a cycle more"
        lda #<(-AGAIN)  ; time is back to zero: the key gives its character
        sta time        ; again, and again a twentieth of a second later
        lda #>(-AGAIN)
        sta time+1
        lda #^(-AGAIN)
        sta time+2
        lda held
        jmp character
got:    rts

        .code

; kbhit: 1 while a new character waits, without blocking.
_kbhit: jsr poll
        lda #0
        bcc nohit
        lda #1
nohit:  rts

; flush: forget every key, throw away the bytes that wait, start afresh.
_flush: ldx #0
        stx st
        stx n
        stx iscode
        stx kpos
        stx held        ; nothing repeats
        txa
        ldx #5
zero:   sta pressed,x
        dex
        bpl zero
drain:  bit QUEUE
        bpl drained
        lda KEYBOARD    ; take the byte, and do nothing with it
        jmp drain
drained: rts

; restart: the monitor, from the reset vector.
_restart:
        jmp ($FFFC)

; mac: a byte typed on the Mac, if one has arrived. Carry set: its character,
; in A; the byte is sent back at once (echoed), and < and > give the left and
; right arrows. Carry clear: nothing has arrived. X and Y are not touched.
mac:    bit STATUS
        bpl @none
        lda SERIAL      ; take the byte: bit 7 of STATUS goes back to 0
@busy:  bit STATUS
        bvs @busy       ; the byte before is still going out
        sta SERIAL      ; echo it, as the monitor does
        cmp #'<'
        beq @left
        cmp #'>'
        beq @right
        sec
        rts
@left:  lda #KEY_LEFT
        sec
        rts
@right: lda #KEY_RIGHT
        sec
        rts
@none:  clc
        rts

; poll: read the bytes that wait, and give back the next new character.
; Carry set: a newly pressed key with a character, in A. Carry clear: nothing
; yet. The place in the frame is kept in st, n, iscode and kpos.
poll:   jsr mac         ; a byte from the Mac, if one waits: a character
        bcc loop
        rts             ; carry set: a character from the Mac, in A
loop:   bit QUEUE
        bmi @byte       ; a byte waits
        clc             ; none: nothing new
        rts
@byte:  lda KEYBOARD    ; take the byte
        ldx st
        beq @seek
        dex
        beq @ab
        dex
        beq @type
        jmp @data

; seek: a byte that is not (yet) part of a frame must be 57 to begin one.
@seek:  cmp #$57
        bne loop        ; not a start: skip it
        lda #1
        sta st
        jmp loop

; ab: after a 57, the next byte must be AB; anything else starts over. A
; stray 57 here begins a (possible) frame, so it is not thrown away.
@ab:    cmp #$AB
        beq @gotab
        cmp #$57
        beq @seek57
        lda #0
        sta st
        jmp loop
@seek57: lda #1
        sta st
        jmp loop
@gotab: lda #2
        sta st
        jmp loop

; type: what the frame carries. 01: the keyboard, 8 bytes. 02: the mouse,
; 4 bytes. 80: a state, 1 byte. Anything else: nothing more that we know.
@type:  cmp #$01
        bne @try2
        lda #8          ; eight bytes into keys
        sta n
        lda #1
        sta iscode
        jmp @payload
@try2:  cmp #$02
        bne @try80
        lda #4          ; four bytes, skipped
        sta n
        jmp @skip
@try80: cmp #$80
        bne @unknown
        lda #1          ; one byte, skipped
        sta n
@skip:  lda #0
        sta iscode
@payload:
        lda #3
        sta st
        lda #0
        sta kpos
        jmp loop
@unknown:
        lda #0          ; seek the next frame
        sta st
        jmp loop

; data: one byte of the payload. Keyboard bytes go into keys in order; the
; bytes of the other kinds are dropped.
@data:  ldx iscode
        beq @drop
        ldx kpos
        sta keys,x
        inc kpos
@drop:  dec n
        beq @over
        jmp loop
@over:  lda #0          ; the frame is over: look for the next one
        sta st
        sta kpos
        ldx iscode
        bne @proc
        jmp loop         ; a frame we skip says nothing
@proc:  jsr procreport  ; carry set: a new character, in A
        bcc @none
        rts
@none:  jmp loop        ; nothing new in this report

; procreport: a report of the keyboard is complete in keys. Carry set: a
; newly pressed key has a character, in A (Z clear). Carry clear: nothing.
procreport:
        lda keys+2
        cmp #1
        beq @roll       ; 01: too many keys down, the report tells nothing
        jsr forget      ; the keys that came up leave pressed
@look:  jsr fresh       ; carry set: a newly pressed key, its character in A
        bcc @roll       ; no new key
        beq @look       ; a new key with no character: keep looking
        rts             ; A is the character, the carry is set
@roll:  clc
        rts

; forget: the keys that have come up leave pressed. If it was the key held
; down, nothing repeats any more.
forget: ldy #5
gone:   lda pressed,y
        beq kept        ; an empty place
        ldx #7
still:  cmp keys,x
        beq kept        ; still down
        dex
        cpx #1
        bne still
        cmp held        ; it has come up
        bne notheld
        lda #0
        sta held
notheld: lda #0
        sta pressed,y
kept:   dey
        bpl gone
        rts

; fresh: is a key of the report down that has not given its character yet?
; Carry set: yes; it is now in pressed, and A holds its character, 0 if it
; has none (Z tells which). Carry clear: no new key.
fresh:  ldx #2          ; the codes of the keys are keys+2 to keys+7
news:   lda keys,x
        cmp #4
        bcc older       ; 0: no key (1 to 3 are not keys)
        ldy #5
search: cmp pressed,y
        beq older       ; this key has already given its character
        dey
        bpl search
        ldy #0          ; a new key: into the first free place of pressed
place:  ldx pressed,y   ; LDX: the key code stays in A
        beq here        ; there is always one place
        iny
        bne place
here:   sta pressed,y
        ldx #0
        stx held        ; a new key: the one before repeats no more,
        ldx #REPEATING - 1
which:  cmp REPEATS,x
        beq repeats
        dex
        bpl which
        bmi once        ; and this one does not either
repeats: sta held       ; this one does, from now on
        ldx #<(-FIRST)
        stx time
        ldx #>(-FIRST)
        stx time+1
        ldx #^(-FIRST)
        stx time+2
once:   jsr character
        sec             ; a new key
        rts
older:  inx
        cpx #8
        bne news
        clc             ; no new key
        rts

; character: the character of the key whose code is in A, from the table; 0
; if it has none. Z tells which. Shift and AltGr are ignored: the program
; wants no capital letters and no AltGr characters.
character:
        cmp #101
        bcs nochar      ; past the table
        tax
        lda PLAIN,x
        rts
nochar: lda #0
        rts

        .rodata

; The keys that repeat, by their USB codes: the four arrows, the space bar,
; Backspace and Delete. On a C64 they are the cursor keys, SPACE and INST/DEL.
REPEATS: .byte $4F, $50, $51, $52, $2C, $2A, $4C
REPEATING = * - REPEATS

; One byte for each USB key code from 0 to 100, for the key alone: the same
; table as the monitor's US layout, but the four arrows give the program's
; codes, where the monitor gives none.
PLAIN:  .byte 0, 0, 0, 0                        ; 00-03: no key; three errors
        .byte "abcdefghijklmnopqrstuvwxyz"      ; 04-1D: the letters
        .byte "1234567890"                      ; 1E-27: the digits
        .byte 13, 27, 8, 0, ' '                 ; 28-2C: Return, Escape, Backspace, Tab, the space bar
        .byte 45, 61, 91, 93, 92, 92, 59, 39, 96, 44, 46, 47   ; 2D-38: - = [ ] \ \ ; ' ` , . /
        .res  19, 0                             ; 39-4B: Caps Lock, F1 to F12, and others
        .byte 127                               ; 4C: Delete
        .byte 0, 0                              ; 4D-4E: End, PageDown
        .byte KEY_RIGHT, KEY_LEFT, KEY_DOWN, KEY_UP   ; 4F-52: the four arrows
        .res  17, 0                             ; 53-63: the keypad and others
        .byte '<'                               ; 64: a key that other keyboards have
