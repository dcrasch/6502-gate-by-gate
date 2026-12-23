/* Chapter 64: an emulator for the computer of chapter 23, in software: not
** our gates, but the same memory map, so the same rom.hex runs. The 6502 itself is the
** core of sim65, from cc65, unchanged, in sim65/ (see sim65/LICENSE). This
** file gives it the memory and the serial link, which is your terminal.
**
**   $0000-$7FFF   RAM
**   $8000         the six LEDs (kept, and read back)
**   $8010         the serial link: read, the key typed; write, to the terminal
**   $8011         bit 7 at 1: a key waits. Bit 6 is always 0: sending takes no time
**   $8020/$8021   the keyboard's module: with --window, the keys of the
**                 window, as frames of the CH9350; without, never anything
**   $9C00-$BFFF   the picture: with --window, shown; without, only kept
**   $C000-$FFFF   ROM, from rom.hex
**
**   emu [--window] [--run program.bin] [--keys text] [rom.hex]
**
**   --window   open a window: the picture, at the board's speed (12.6 million
**              cycles a second), and a USB keyboard. The terminal stays the
**              serial link. F12 is button S2, F11 is S1; close the window
**              to leave.
**   --run      put a program for the RAM at $0300, and type 0300R to the
**              monitor.
**   --keys     type this text to the monitor at the start, over the serial
**              link; \r in it is Return. --keys 'D000R\r\r\r' starts the
**              BASIC and answers its two questions.
**   For tests: --frames N leaves after N pictures, --shot file.bmp writes
**   the last one, --type text presses those keys in the window (< and >
**   are the arrows left and right), each held down for --hold N pictures.
**
**   In the terminal:
**   Ctrl-C   button S2 (NMI): stops a BASIC program
**   Ctrl-R   button S1: reset
**   Ctrl-X   leave
*/
#include <SDL.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>

#include "6502.h"
#include "memory.h"
#include "peripherals.h"
#include "error.h"
#include "paravirt.h"
#include "trace.h"

/* What the core of sim65 expects to find around it. */
uint8_t Mem[0x10000];
Sim65Peripherals Peripherals;
uint8_t TraceMode = TRACE_DISABLED;
void PrintTraceNMI (void) {}
void PrintTraceIRQ (void) {}
void PrintTraceInstruction (void) {}
void ParaVirtHooks (CPURegs* R) { (void) R; }

/* The terminal. */
static struct termios Saved;
static int IsTerminal;

static void Restore (void)
{
    if (IsTerminal) {
        tcsetattr (STDIN_FILENO, TCSANOW, &Saved);
    }
}

static void Leave (int Code)
{
    fflush (stdout);
    if (IsTerminal) {
        fputs ("\r\n", stderr);
    }
    exit (Code);                /* Restore runs: atexit */
}

void Error (const char* Format, ...)
{
    va_list ap;
    Restore ();
    va_start (ap, Format);
    fputs ("\nemu: ", stderr);
    vfprintf (stderr, Format, ap);
    fputc ('\n', stderr);
    va_end (ap);
    exit (1);
}

void Warning (const char* Format, ...)
{
    va_list ap;
    va_start (ap, Format);
    fputs ("\r\nemu: ", stderr);
    vfprintf (stderr, Format, ap);
    fputs ("\r\n", stderr);
    va_end (ap);
}

/* The keys typed, waiting for the 6502 to read them. The board keeps one;
** we keep many, so that a pasted text or a file loses nothing.
*/
static uint8_t Keys[4096];
static unsigned Head, Count;
static int Ended;               /* stdin has nothing more to give */
static unsigned Idle;           /* reads of $8011 that found no key, in a row */
static int Window;              /* --window: a picture and a keyboard */

/* The queue of the keyboard's module (queue.v): 255 bytes wait at most. */
static uint8_t Queue[256];
static uint8_t QIn, QOut;

static void KeyboardFrame (const uint8_t* Report)
/* 57 AB 01 and the keyboard's eight bytes, if the whole frame fits. */
{
    static const uint8_t Header[3] = { 0x57, 0xAB, 0x01 };
    int I;
    if ((uint8_t) (QOut - QIn - 1) < 11) {
        return;
    }
    for (I = 0; I < 3; ++I) {
        Queue[QIn++] = Header[I];
    }
    for (I = 0; I < 8; ++I) {
        Queue[QIn++] = Report[I];
    }
}

static void Listen (int Timeout)
/* Take what has been typed, waiting at most Timeout milliseconds for it. */
{
    struct pollfd P = { STDIN_FILENO, POLLIN, 0 };
    uint8_t Buf[256];
    ssize_t N, I;

    if (Ended || Count > sizeof (Keys) - sizeof (Buf)) {
        if (Timeout > 0 && Count == 0) {
            usleep (Timeout * 1000);
        }
        return;
    }
    fflush (stdout);
    if (poll (&P, 1, Timeout) <= 0) {
        return;
    }
    N = read (STDIN_FILENO, Buf, sizeof (Buf));
    if (N <= 0) {
        Ended = 1;
        return;
    }
    for (I = 0; I < N; ++I) {
        uint8_t C = Buf[I];
        if (IsTerminal && C == 0x18) {          /* Ctrl-X */
            Leave (0);
        } else if (IsTerminal && C == 0x03) {   /* Ctrl-C: S2 */
            NMIRequest ();
        } else if (IsTerminal && C == 0x12) {   /* Ctrl-R: S1 */
            Head = Count = 0;
            Reset ();
        } else {
            if (C == '\n') {
                C = '\r';                       /* a file's end of line is Return */
            }
            Keys[(Head + Count++) % sizeof (Keys)] = C;
        }
    }
}

uint8_t MemReadByte (uint16_t Addr)
{
    if (Addr < 0x8000 || Addr >= 0x9C00) {
        return Mem[Addr];       /* RAM, picture, ROM */
    }
    switch (Addr) {
        case 0x8000:
            return Mem[Addr];
        case 0x8010:
            if (Count > 0) {
                uint8_t C = Keys[Head];
                Head = (Head + 1) % sizeof (Keys);
                --Count;
                Idle = 0;
                return C;
            }
            return 0;
        case 0x8011:
            if (Count == 0) {
                /* The program waits for a key: so do we, without burning
                ** the processor of the host. With no terminal, the end of
                ** the file is the end of the session.
                ** send reads $8011 too, before each character: only many
                ** reads in a row, with nothing written, are a wait.
                */
                if (Window) {
                    return 0x00;        /* the window's loop listens */
                }
                ++Idle;
                if (Ended && Idle > 1000) {
                    Leave (0);
                }
                Listen (Idle > 1000 ? 5 : 0);
            }
            return Count > 0 ? 0x80 : 0x00;
        case 0x8020:
            return QIn != QOut ? Queue[QOut++] : 0;
        case 0x8021:
            return QIn != QOut ? 0x80 : 0x00;
    }
    return 0;                   /* nobody lives there */
}

void MemWriteByte (uint16_t Addr, uint8_t Val)
{
    if (Addr < 0x8000 || (Addr >= 0x9C00 && Addr < 0xC000)) {
        Mem[Addr] = Val;
    } else if (Addr == 0x8000) {
        Mem[Addr] = Val & 0x3F;
    } else if (Addr == 0x8010) {
        putchar (Val);
        Idle = 0;
    }
}

uint16_t MemReadWord (uint16_t Addr)
{
    return MemReadByte (Addr) | (MemReadByte (Addr + 1) << 8);
}

void MemWriteWord (uint16_t Addr, uint16_t Val)
{
    MemWriteByte (Addr, Val & 0xFF);
    MemWriteByte (Addr + 1, Val >> 8);
}

uint16_t MemReadZPWord (uint8_t Addr)
{
    return MemReadByte (Addr) | (MemReadByte ((uint8_t) (Addr + 1)) << 8);
}

static void LoadRom (const char* Name)
/* rom.hex: 16,384 lines, one byte in hexadecimal on each. */
{
    unsigned Byte, N = 0;
    FILE* F = fopen (Name, "r");
    if (F == NULL) {
        Error ("cannot open %s: make program, in chapter 23, builds it", Name);
    }
    while (fscanf (F, "%x", &Byte) == 1) {
        if (N >= 0x4000) {
            Error ("%s: more than 16,384 bytes", Name);
        }
        Mem[0xC000 + N++] = Byte;
    }
    fclose (F);
    if (N != 0x4000) {
        Error ("%s: %u bytes, not 16,384", Name, N);
    }
}

static void LoadProgram (const char* Name)
/* A program for the RAM, at $0300, and the line that runs it. */
{
    size_t N;
    FILE* F = fopen (Name, "rb");
    if (F == NULL) {
        Error ("cannot open %s", Name);
    }
    N = fread (Mem + 0x0300, 1, 0x8000 - 0x0300, F);
    if (N == 0 || fgetc (F) != EOF) {
        Error ("%s: empty, or too long for the RAM from $0300", Name);
    }
    fclose (F);
    memcpy (Keys, "0300R\r", 6);
    Count = 6;
}

static void TypeKeys (const char* Text)
/* --keys: the text into the queue of keys typed; \r and \n are Return. */
{
    for (; *Text != '\0' && Count < sizeof (Keys); ++Text) {
        uint8_t C = *Text;
        if (C == '\\' && (Text[1] == 'r' || Text[1] == 'n')) {
            C = '\r';
            ++Text;
        } else if (C == '\n') {
            C = '\r';
        }
        Keys[Count++] = C;
    }
}

/* The sixteen colors: palette.hex. */
static const uint32_t Palette[16] = {
    0x000000, 0xFFFFFF, 0x68372B, 0x70A4B2, 0x6F3D86, 0x588D43, 0x352879, 0xB8C76F,
    0x6F4F25, 0x433900, 0x9A6759, 0x444444, 0x6C6C6C, 0x9AD284, 0x6C5EB5, 0x959595
};

#define WIDE    320
#define HIGH    240             /* 200 lines of picture, 20 of border above and below */
#define CYCLES  (12600000 / 60) /* the board's cycles in a sixtieth of a second */

static uint32_t Pixels[WIDE * HIGH];

static void Draw (void)
/* What display.v does: a bit for each pixel, two colors for each cell. */
{
    int X, Y;
    for (Y = 0; Y < HIGH; ++Y) {
        for (X = 0; X < WIDE; ++X) {
            unsigned Color = 14;        /* the border: light blue */
            if (Y >= 20 && Y < 220) {
                int Line = Y - 20;
                uint8_t Byte  = Mem[0xA000 + Line * 40 + X / 8];
                uint8_t Cell  = Mem[0x9C00 + (Line / 8) * 40 + X / 8];
                Color = (Byte & (0x80 >> (X & 7))) ? Cell >> 4 : Cell & 0x0F;
            }
            Pixels[Y * WIDE + X] = 0xFF000000 | Palette[Color];
        }
    }
}

/* The keys down in the window, as the keyboard reports them: SDL's scancodes
** are the key codes of the USB.
*/
static uint8_t Report[8];

static void Key (unsigned Code, int Down)
{
    int I;
    if (Code >= 224 && Code <= 231) {           /* Ctrl, Shift, Alt...: a bit each */
        uint8_t Bit = 1 << (Code - 224);
        Report[0] = Down ? (Report[0] | Bit) : (Report[0] & ~Bit);
    } else if (Code < 4 || Code > 221) {
        return;
    } else {
        for (I = 2; I < 8; ++I) {
            if (Report[I] == Code) {            /* up: the others close ranks */
                memmove (Report + I, Report + I + 1, 7 - I);
                Report[7] = 0;
                break;
            }
        }
        if (Down) {
            for (I = 2; I < 8 && Report[I] != 0; ++I) {}
            if (I == 8) {
                return;                         /* six keys are down already */
            }
            Report[I] = Code;
        }
    }
    KeyboardFrame (Report);
}

static void RunWindow (long Frames, const char* Shot, const char* Type, unsigned Hold)
{
    SDL_Window* W;
    SDL_Renderer* R;
    SDL_Texture* T;
    SDL_Event E;
    long Frame = 0;
    unsigned Typed = 0;
    Uint64 Next;

    if (SDL_Init (SDL_INIT_VIDEO) != 0) {
        Error ("SDL: %s", SDL_GetError ());
    }
    SDL_SetHint (SDL_HINT_RENDER_SCALE_QUALITY, "nearest");
    W = SDL_CreateWindow ("Our Own 6502", SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
                          WIDE * 3, HIGH * 3, SDL_WINDOW_RESIZABLE);
    R = W ? SDL_CreateRenderer (W, -1, 0) : NULL;
    if (R == NULL) {
        Error ("SDL: %s", SDL_GetError ());
    }
    SDL_RenderSetLogicalSize (R, WIDE, HIGH);
    T = SDL_CreateTexture (R, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, WIDE, HIGH);

    Next = SDL_GetTicks64 ();
    for (;;) {
        unsigned Done = 0;

        while (SDL_PollEvent (&E)) {
            if (E.type == SDL_QUIT) {
                goto out;
            } else if (E.type == SDL_KEYDOWN && E.key.keysym.scancode == SDL_SCANCODE_F12) {
                NMIRequest ();
            } else if (E.type == SDL_KEYDOWN && E.key.keysym.scancode == SDL_SCANCODE_F11) {
                Reset ();
            } else if ((E.type == SDL_KEYDOWN && !E.key.repeat) || E.type == SDL_KEYUP) {
                Key (E.key.keysym.scancode, E.type == SDL_KEYDOWN);
            }
        }
        /* --type: a key goes down for Hold pictures, then up for three,
        ** once the program has had two seconds to start.
        */
        if (Type != NULL && Frame >= 120 && Type[Typed / (Hold + 3)] != '\0') {
            char C = Type[Typed / (Hold + 3)];
            SDL_Scancode Code = C == '<' ? SDL_SCANCODE_LEFT :
                                C == '>' ? SDL_SCANCODE_RIGHT : SDL_GetScancodeFromKey (C);
            if (Typed % (Hold + 3) == 0) {
                Key (Code, 1);
            } else if (Typed % (Hold + 3) == Hold) {
                Key (Code, 0);
            }
            ++Typed;
        }
        Listen (0);

        while (Done < CYCLES) {
            Done += ExecuteInsn ();
        }

        Draw ();
        SDL_UpdateTexture (T, NULL, Pixels, WIDE * sizeof (Pixels[0]));
        SDL_RenderClear (R);
        SDL_RenderCopy (R, T, NULL, NULL);
        SDL_RenderPresent (R);
        fflush (stdout);

        if (Frames > 0 && ++Frame >= Frames) {
            break;
        }
        ++Frame;
        Next += 1000 / 60;
        if (Frames == 0) {                      /* a test does not wait */
            Uint64 Now = SDL_GetTicks64 ();
            if (Now < Next) {
                SDL_Delay ((Uint32) (Next - Now));
            } else if (Now > Next + 200) {
                Next = Now;                     /* too far behind: start counting again */
            }
        }
    }
out:
    if (Shot != NULL) {
        SDL_Surface* S = SDL_CreateRGBSurfaceWithFormatFrom (Pixels, WIDE, HIGH, 32,
                                 WIDE * sizeof (Pixels[0]), SDL_PIXELFORMAT_ARGB8888);
        Draw ();
        if (S == NULL || SDL_SaveBMP (S, Shot) != 0) {
            Error ("%s: %s", Shot, SDL_GetError ());
        }
    }
    SDL_Quit ();
    Leave (0);
}

int main (int argc, char* argv[])
{
    unsigned Since = 0;
    const char* Rom = "rom.hex";
    const char* Program = NULL;
    const char* Shot = NULL;
    const char* Typed = NULL;
    const char* Type = NULL;
    long Frames = 0;
    unsigned Hold = 3;
    int I;

    for (I = 1; I < argc; ++I) {
        if (strcmp (argv[I], "--window") == 0) {
            Window = 1;
        } else if (strcmp (argv[I], "--run") == 0 && I + 1 < argc) {
            Program = argv[++I];
        } else if (strcmp (argv[I], "--keys") == 0 && I + 1 < argc) {
            Typed = argv[++I];
        } else if (strcmp (argv[I], "--frames") == 0 && I + 1 < argc) {
            Frames = atol (argv[++I]);
        } else if (strcmp (argv[I], "--shot") == 0 && I + 1 < argc) {
            Shot = argv[++I];
        } else if (strcmp (argv[I], "--hold") == 0 && I + 1 < argc) {
            Hold = atoi (argv[++I]);
            if (Hold < 1) {
                Hold = 1;
            }
        } else if (strcmp (argv[I], "--type") == 0 && I + 1 < argc) {
            Type = argv[++I];
        } else if (argv[I][0] == '-') {
            Error ("usage: emu [--window] [--run program.bin] [--keys text] [rom.hex]");
        } else {
            Rom = argv[I];
        }
    }

    LoadRom (Rom);
    if (Program != NULL) {
        LoadProgram (Program);
    }
    if (Typed != NULL) {
        TypeKeys (Typed);
    }

    IsTerminal = isatty (STDIN_FILENO);
    if (IsTerminal) {
        struct termios Raw;
        tcgetattr (STDIN_FILENO, &Saved);
        Raw = Saved;
        cfmakeraw (&Raw);
        /* The computer sends a carriage return and a line feed itself. */
        Raw.c_oflag = Saved.c_oflag & ~ONLCR;
        tcsetattr (STDIN_FILENO, TCSANOW, &Raw);
        fputs ("Ctrl-C: S2 (break)   Ctrl-R: S1 (reset)   Ctrl-X: leave\r\n", stderr);
    }
    atexit (Restore);

    Reset ();
    if (Window) {
        RunWindow (Frames, Shot, Type, Hold);
    }
    for (;;) {
        ExecuteInsn ();
        /* While a program runs, nothing reads $8011: look for Ctrl-C now
        ** and then all the same.
        */
        if (++Since >= 20000) {
            Since = 0;
            if (IsTerminal) {
                Listen (0);
            }
        }
    }
}
